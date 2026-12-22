import Foundation
import Darwin
import Synchronization

// Done means checked: a project's own command, such as `npm test`, that runs after each turn that changed files, and
// says whether it passed. This file has the command and where it is kept, its run and what came of it, and the loop
// that sends a failure back to the model. Nothing here knows of a chat: `ChatChecker` joins it to one, `ChatCheckLine`
// draws it in the turn's card, and `CheckSheet` sets it up.
//
// "Checked" is a promise. It is kept by these rules:
//  - a run has passed only when its command was reached, ended by itself and ended with 0 (`CheckRunner.state`);
//  - it is green only when, besides, the chat changed none of the tests on the way to it (`CheckRun.clean`);
//  - what could not be started, was stopped or ran out of its time is none of the two, neither passed nor failed, and
//    is never sent to the model.

// MARK: The command

/// A project's check: one command, in the person's own words, and what is done with it.
///
/// The command is only ever what the person typed or accepted, and saved. The app reads a proposal from the project's
/// files (`CheckSuggestion`), but never a command: that is one of its own few words, chosen by which files are there.
///
/// To run one, use `CheckRunner.run`, which answers with a `CheckRun`. A folder's check is its repository's, so that
/// worktrees share it: ask `ProjectChecks` with the chat's folder, and it finds the owner.
struct ProjectCheck: Equatable, Hashable, Sendable, Codable {
    /// One line for the account's own shell.
    var command: String
    /// Off keeps the command and runs nothing by itself. Run Check runs it all the same: the person asked.
    var on = true
    /// How long it may take before it is stopped. Being stopped is no failure.
    var minutes = ProjectCheck.standardMinutes
    /// How many times a failure is sent back to the model by itself. 0: never.
    var tries = 0

    static let limits = [1, 5, 15, 30]
    static let standardMinutes = 5
    static let standardTries = 3
    static let mostTries = 10
    static let longest = 2_000

    init(command: String, on: Bool = true, minutes: Int = ProjectCheck.standardMinutes, tries: Int = 0) {
        self.command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        self.on = on
        self.minutes = minutes
        self.tries = tries
    }
    /// A file may leave out what is as it always was. The command it may not.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(command: try values.decode(String.self, forKey: .command),
                  on: try values.decodeIfPresent(Bool.self, forKey: .on) ?? true,
                  minutes: try values.decodeIfPresent(Int.self, forKey: .minutes) ?? ProjectCheck.standardMinutes,
                  tries: try values.decodeIfPresent(Int.self, forKey: .tries) ?? 0)
    }

    /// Whether the app could have written it. One that it could not have is no check: nothing of it runs. A character
    /// that does not show in the sheet would be a command that is not the one the person sees.
    var sound: Bool {
        printable(command) && command.count <= Self.longest && Self.limits.contains(minutes) && (0 ... Self.mostTries).contains(tries)
    }
    /// The command where a title has room for a few words only.
    var name: String { TerminalText.plain(command, limit: 40) }
}

/// `project-checks.json`: the checks by the folder of the project, a worktree's by its repository's.
///
/// `Store` keeps the file and holds its lock; what is in it is read and written here. An entry that makes no sense is no
/// check and stays in the file as it is, so that a slip in one does not cost another its check.
enum ProjectChecks {
    static let file = "project-checks.json"

    /// Every check that makes sense, or nil for a file that is there and can't be read: then nothing runs.
    static func read(_ file: URL) -> [String: ProjectCheck]? {
        guard let raw = raw(file) else { return nil }
        return raw.reduce(into: [:]) { found, entry in
            guard entry.key.hasPrefix("/"), let data = try? JSONSerialization.data(withJSONObject: entry.value, options: .fragmentsAllowed),
                  let check = try? JSONDecoder().decode(ProjectCheck.self, from: data), check.sound else { return }
            found[entry.key] = check
        }
    }
    private static func raw(_ file: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: file) else {
            return (try? fm.attributesOfItem(atPath: file.path)) == nil ? [:] : nil
        }
        if data.isEmpty { return [:] }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Writes one project's check, or takes it away with nil. For `Store`, which holds its lock meanwhile. A file that
    /// can't be read may be the only copy: it is set aside under another name first, as `Store` does with its others.
    static func write(_ check: ProjectCheck?, for path: String, in file: URL) throws {
        let owner = ProjectInstructions.owner(path)
        guard owner.hasPrefix("/"), printable(owner), check?.sound ?? true else { throw LauncherError.invalid }
        var values: [String: Any] = [:]
        if let known = raw(file) { values = known } else {
            let stem = file.deletingPathExtension().lastPathComponent + ".damaged-\(Int(Date().timeIntervalSince1970))"
            var copy = file.deletingLastPathComponent().appendingPathComponent(stem + ".json"), n = 1
            while fm.fileExists(atPath: copy.path) {
                n += 1
                copy = file.deletingLastPathComponent().appendingPathComponent("\(stem)-\(n).json")
            }
            try fm.moveItem(at: file, to: copy)
        }
        values[owner] = try check.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }
        try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: file, options: .atomic)
    }

    /// The check of the project that a folder is in: its own, or that of the repository a worktree belongs to.
    static func check(for path: String, in all: [String: ProjectCheck]) -> ProjectCheck? {
        all[path] ?? all[ProjectInstructions.owner(path)]
    }
}

// MARK: What the app proposes

extension ProjectCheck {
    /// The command as it runs inside Keep to This Folder. Swift's package manager builds in a sandbox of its own, macOS
    /// starts none inside another, and no variable tells it so: without this word nothing is built there. The fence is
    /// around the whole of it, so nothing is less held than before. The word goes right after `swift test`, as what follows
    /// the name of a program is that program's.
    static func boxed(_ command: String) -> String {
        let range = NSRange(command.startIndex..., in: command)
        return swift.stringByReplacingMatches(in: command, range: range, withTemplate: "$0 --disable-sandbox")
    }
    private static let swift = try! NSRegularExpression(pattern: #"(?<![\w.-])swift\s+(?:build|test|run|package)\b(?![^;&|()\n]*--disable-sandbox\b)"#)
}

/// A command that a project's files speak for, for the sheet to offer while its field is empty.
///
/// It is read as text and never run: it goes into the field when the person presses Use, and runs once they saved it or
/// pressed Try Now. The words are the app's own and none of the project's, so a cloned project can choose between
/// `npm test` and `cargo test`, but can't write a command.
struct CheckSuggestion: Equatable, Sendable {
    var command: String
    /// The file it was found in, by its name.
    var file: String

    static let largest = 512 * 1024

    static func find(in folder: String) -> CheckSuggestion? {
        let base = URL(fileURLWithPath: folder, isDirectory: true)
        func text(_ name: String) -> String? { CheckSuggestion.text(base.appendingPathComponent(name)) }
        func there(_ name: String) -> Bool { fm.fileExists(atPath: base.appendingPathComponent(name).path) }

        if let package = text("package.json"), let object = try? JSONSerialization.jsonObject(with: Data(package.utf8)) as? [String: Any],
           let script = (object["scripts"] as? [String: Any])?["test"] as? String,
           !script.allSatisfy(\.isWhitespace), !script.contains("no test specified") {
            return CheckSuggestion(command: manager(object["packageManager"] as? String, in: base) + " test", file: "package.json")
        }
        if there("Cargo.toml") { return CheckSuggestion(command: "cargo test", file: "Cargo.toml") }
        if there("Package.swift") { return CheckSuggestion(command: "swift test", file: "Package.swift") }
        if there("go.mod") { return CheckSuggestion(command: "go test ./...", file: "go.mod") }
        if let project = text("pyproject.toml"), project.contains("pytest") {
            let runner = there("uv.lock") ? "uv run " : there("poetry.lock") ? "poetry run " : ""
            return CheckSuggestion(command: runner + "pytest", file: "pyproject.toml")
        }
        for name in ["Makefile", "makefile", "GNUmakefile"] {
            guard let make = text(name) else { continue }
            // `test:` begins a target; `test := …` sets a variable.
            if make.split(whereSeparator: \.isNewline).contains(where: { $0.firstMatch(of: /^test\s*:(?!=)/) != nil }) {
                return CheckSuggestion(command: "make test", file: name)
            }
        }
        return nil
    }

    /// What runs a package's scripts here: what the package names, else whose lockfile is there, also at the top of the
    /// repository, where a workspace has the only one.
    private static func manager(_ named: String?, in folder: URL) -> String {
        // `bun test` is Bun's own test runner, and `bun run test` the package's script.
        let known = [("pnpm", "pnpm"), ("yarn", "yarn"), ("bun", "bun run"), ("npm", "npm")]
        if let named, let match = known.first(where: { named.hasPrefix($0.0 + "@") }) { return match.1 }
        let locks = [("pnpm-lock.yaml", "pnpm"), ("yarn.lock", "yarn"), ("bun.lock", "bun run"), ("bun.lockb", "bun run"), ("package-lock.json", "npm")]
        var places = [folder]
        if let top = Git.place(for: folder.path)?.top.standardizedFileURL.path {
            var place = folder.standardizedFileURL
            while place.path != top, place.path.hasPrefix(top + "/") {
                place.deleteLastPathComponent()
                places.append(place)
            }
        }
        for place in places {
            if let lock = locks.first(where: { fm.fileExists(atPath: place.appendingPathComponent($0.0).path) }) { return lock.1 }
        }
        return "npm"
    }

    /// A plain file's text. A pipe with a project file's name would hold whoever opens it for ever, so none is waited for.
    private static func text(_ file: URL) -> String? {
        let descriptor = open(file.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= largest,
              let data = try? handle.read(upToCount: largest) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: Which files are tests

/// Tells a project's tests from the rest of it by their paths. A chat that changed one may have made a check pass that
/// says nothing, so the pass is not green then. When in doubt a file is a test: a grey pass costs a look, and a green
/// one that isn't true costs the trust in all of them.
enum CheckTests {
    /// The words that make a folder or a file one of the tests', wherever they stand in its name.
    static let words: Set<String> = [
        "test", "tests", "testing", "testdata", "unittest", "unittests", "conftest", "spec", "specs", "snapshot", "snapshots", "snap",
        "e2e", "cy", "fixture", "fixtures", "mock", "mocks",
        // The runners' own settings, which say what runs: leaving a test out of them makes it pass as well.
        "jest", "vitest", "mocharc", "mocha", "karma", "playwright", "cypress", "pytest", "tox", "nox", "phpunit", "rspec", "nextest", "ava",
    ]
    /// The files that a command comes from, by the first word that names its program.
    static let sources: [String: [String]] = [
        "npm": ["package.json"], "npx": ["package.json"], "pnpm": ["package.json"], "yarn": ["package.json"], "bun": ["package.json"],
        "node": ["package.json"], "deno": ["deno.json", "deno.jsonc"],
        "cargo": ["Cargo.toml"], "swift": ["Package.swift"], "go": ["go.mod"],
        "make": ["Makefile", "makefile", "GNUmakefile"], "gmake": ["Makefile", "makefile", "GNUmakefile"], "just": ["justfile", "Justfile", ".justfile"],
        "pytest": ["pyproject.toml", "setup.cfg"], "python": ["pyproject.toml", "setup.cfg"], "python3": ["pyproject.toml", "setup.cfg"],
        "uv": ["pyproject.toml", "setup.cfg"], "poetry": ["pyproject.toml", "setup.cfg"], "rake": ["Rakefile"], "bundle": ["Rakefile", "Gemfile"],
        "mvn": ["pom.xml"], "gradle": ["build.gradle", "build.gradle.kts"], "gradlew": ["build.gradle", "build.gradle.kts"],
        "composer": ["composer.json"], "mix": ["mix.exs"], "task": ["Taskfile.yml", "Taskfile.yaml"],
    ]

    /// Those of the paths that are tests, or that the command itself comes from, in the order given and as given.
    static func among(_ paths: [String], folder: String, command: String) -> [String] {
        let words = command.split { !$0.isLetter && !$0.isNumber && !"._-/".contains($0) }.map(String.init)
        let programs = Set(words.map { ($0 as NSString).lastPathComponent })
        let own = Set(programs.flatMap { sources[$0] ?? [] })
        // A script of the project's that the command names: `./scripts/check.sh`, `bash check.sh`.
        let scripts = Set(words.filter { $0.contains(".") || $0.contains("/") }.map { inside($0, folder) })
        return paths.filter { path in
            let shown = inside(path, folder), name = (shown as NSString).lastPathComponent
            return own.contains(name) || scripts.contains(shown) || marked(shown)
        }
    }

    /// The part of a path that says what it is within the project: not the folders the project itself is in, one of
    /// which may well be called `tests`. A file outside the folder keeps what it does not share with it.
    private static func inside(_ path: String, _ folder: String) -> String {
        guard path.hasPrefix("/") else { return URL(fileURLWithPath: "/" + path).standardizedFileURL.path.dropFirst().description }
        let parts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        let base = URL(fileURLWithPath: folder).standardizedFileURL.pathComponents
        var shared = 0
        while shared < min(parts.count - 1, base.count), parts[shared] == base[shared] { shared += 1 }
        return parts.dropFirst(shared).filter { $0 != "/" }.joined(separator: "/")
    }

    /// Whether a folder or the name in the path has one of the words: `codes.test.ts`, `test_codes.py`,
    /// `CodesTests.swift`, `__snapshots__`. `latest.ts`, `contest.py` and `inspector.ts` have none.
    static func marked(_ path: String) -> Bool {
        path.split(separator: "/").contains { part in
            part.split { !$0.isLetter && !$0.isNumber }.contains { chunk in
                words.contains(chunk.lowercased()) || humps(chunk).contains { words.contains($0.lowercased()) }
            }
        }
    }
    /// `CodesUITests2` as Codes, UI, Tests and 2.
    private static func humps(_ chunk: Substring) -> [String] {
        var parts: [String] = [], part = "", previous: Character?
        let letters = Array(chunk)
        for (index, letter) in letters.enumerated() {
            if let last = previous {
                let next = index + 1 < letters.count ? letters[index + 1] : nil
                let begins = letter.isUppercase && (last.isLowercase || last.isNumber || last.isUppercase && next?.isLowercase == true)
                if begins || letter.isNumber != last.isNumber { parts.append(part); part = "" }
            }
            part.append(letter)
            previous = letter
        }
        return parts + [part]
    }
}

// MARK: One run

/// One run of a project's check and what came of it. Kept in memory only.
///
/// Ask `clean` before anything is called checked: it is the only one of these that promises. `state == .passed` alone
/// says that the command ended with 0, which it also does when the chat made the tests weaker.
struct CheckRun: Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// At work, or waiting for another check in the same folder while `began` is nil.
        case running
        /// The command was reached, ended by itself and ended with 0. That is all the app knows: "Passed", and never
        /// "works" or "correct".
        case passed
        /// It ended by itself with this status.
        case failed(Int32)
        /// It ran out of its time and was ended. Neither passed nor failed, and never sent to the model.
        case late
        /// The program that it needs is not there: its name. Never sent to the model.
        case missing(String)
        /// It did not start, or the app can't tell how it ended. Never sent to the model.
        case unstarted(Reason)
        case stopped(Stop)
    }
    /// Why a check did not run.
    enum Reason: Equatable, Sendable {
        /// The person has not said that they trust the folder.
        case untrusted
        /// The chat is kept to its folder, and the app can't prove that the check would be too. Why, in a sentence.
        case unfenced(String)
        /// The shell or the folder: why, in a sentence.
        case broken(String)
        /// A worktree has not got the packages that git leaves out, and its project has: the folder's name.
        case lacking(String)
        /// It starts a sandbox of its own, and macOS starts none inside the one the chat's programs are in.
        case nested
        /// It failed where the network is blocked for the chat, and what is blocked stopped it: the hosts that the chat's proxy
        /// refused it, none where it had no way out at all. A failure like this says nothing of the code.
        case blocked([String])
    }
    /// Who ended a run.
    enum Stop: Equatable, Sendable {
        /// The person, with Stop.
        case person
        /// The person sent a message: the files are about to change under it. The check runs after that turn.
        case message
        /// The chat was closed, or the sheet.
        case closed
    }

    let check: ProjectCheck
    /// What ran, where that is not the check's command word for word (`ProjectCheck.boxed`).
    var ran: String?
    var state = State.running
    /// When the command began. Nil while the check waits for another one in the same folder.
    var began: Date?
    /// How long the command took, in seconds.
    var took: TimeInterval = 0
    /// The end of what it printed, as plain text.
    var output = ""
    /// The tests that the chat changed on the way to this result, by their paths (see `CheckTests`).
    var tests: [String] = []

    init(_ check: ProjectCheck, state: State = .running, began: Date? = nil, took: TimeInterval = 0, output: String = "", tests: [String] = []) {
        self.check = check
        self.state = state
        self.began = began
        self.took = took
        self.output = output
        self.tests = tests
    }

    var running: Bool { state == .running }
    var failed: Bool { if case .failed = state { true } else { false } }
    /// The hosts that a run which failed was kept from (see `Reason.blocked`). Nil for every other run.
    var blocked: [String]? { if case .unstarted(.blocked(let hosts)) = state { hosts } else { nil } }
    /// Whether the check may be called passed without a word beside it: it passed, the chat changed no test on the way,
    /// and its own output does not say that something failed (`npm test; true` ends with 0 whatever happens).
    var clean: Bool { state == .passed && tests.isEmpty && !contradicted }
    /// It ended with 0, and its test runner's count says that tests failed.
    var contradicted: Bool { state == .passed && failures != nil }
    /// "3 failed" as a count and not as words of a test's name: "tries again after 3 failed logins".
    private var failures: String? {
        output.split(separator: "\n").suffix(40).compactMap { $0.firstMatch(of: /\b([1-9][0-9]*) failed\s*(?:$|[,;|()=]|in [0-9])/)?.1 }
            .last.map { $0 + " failed" }
    }

    /// "13 passed", "1 failed", "Passed", "Failed (exit 2)", "Stopped after 5 min".
    var words: String {
        switch state {
        case .running: ""
        case .passed: counted.flatMap { $0.tone == .good ? $0.text : nil } ?? "Passed"
        case .failed(let status): counted.flatMap { $0.tone == .bad ? $0.text : nil } ?? "Failed (exit \(status))"
        case .late: "Stopped after \(check.minutes) min"
        case .missing(let program): "\(program) was not found"
        case .unstarted(.untrusted): "This folder isn't trusted"
        case .unstarted(.unfenced): "Can't be kept to this folder"
        case .unstarted(.broken): "Could not start"
        case .unstarted(.nested): "Its own sandbox can't start here"
        case .unstarted(.lacking(let folder)): "\(folder) isn't here"
        case .unstarted(.blocked(let hosts)): Self.unreached(hosts)
        case .stopped(.message): "Stopped: you sent a message"
        case .stopped: "Stopped"
        }
    }
    /// More about it, for the line's help: why it did not run, or which tests changed.
    var detail: String? {
        switch state {
        case .unstarted(.untrusted): "Nothing runs in a folder before you trust it. A chat here asks as it starts."
        case .unstarted(.unfenced(let why)), .unstarted(.broken(let why)): why
        case .unstarted(.nested): "The command starts a sandbox of its own, and macOS starts none inside the one this chat’s programs run in. For a Swift package, add --disable-sandbox."
        case .unstarted(.lacking(let folder)): "Not checked: git leaves \(folder) out, so this worktree has none."
        case .unstarted(.blocked(let hosts)): (hosts.isEmpty ? "The internet is" : hosts.count == 1 ? "It is" : "They are") + " blocked here, so this failure says nothing of the code."
        case .passed where contradicted: "The command ended well, but it printed “\(failures ?? "")”."
        default: nil
        }
    }

    /// "Couldn't reach registry.npmjs.org and 2 more", "Had no internet".
    static func unreached(_ hosts: [String]) -> String {
        guard let first = hosts.first else { return "Had no internet" }
        return "Couldn't reach " + TerminalText.plain(first, limit: 40) + (hosts.count > 1 ? " and \(hosts.count - 1) more" : "")
    }

    /// What the test runner counted, where it says. Vitest and Jest count files, tests and snapshots on lines of their
    /// own, all as "n passed": the line of the tests is the one that is meant.
    var counted: ChatToolSummary? {
        let lines = output.split(separator: "\n").suffix(40)
        let tests = lines.filter { $0.drop { $0 == " " }.lowercased().hasPrefix("tests") }
        return ChatToolSummary.tests((tests.isEmpty ? Array(lines) : tests).joined(separator: "\n"))
            ?? (tests.isEmpty ? nil : ChatToolSummary.tests(lines.joined(separator: "\n")))
    }

    // MARK: Telling one failure from another

    /// The failure without what changes from run to run: numbers, times, and the folders in front of a file's name. Two
    /// runs that failed in the same way have the same one. The order of the lines is left out of it, as tests that run
    /// side by side say their lines in any order. Nil for a run that did not fail.
    var digest: String? {
        guard case .failed(let status) = state else { return nil }
        let text = Self.changing.reduce(output) { text, rule in
            rule.0.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rule.1)
        }
        let lines = Set(text.split(separator: "\n").map { $0.split(separator: " ").joined(separator: " ") }.filter { !$0.isEmpty })
        return Recipe.digest("\(status)\n" + lines.sorted().joined(separator: "\n"))
    }
    private static let changing: [(NSRegularExpression, String)] = [
        // The folders of a path, and of an address.
        (#"[^\s"'`(\[<{=,]*/"#, ""),
        // Addresses in memory, ids and hashes.
        (#"\b0x[0-9a-fA-F]+\b|\b[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\b|\b(?=[a-f]*[0-9])[0-9a-f]{7,64}\b"#, "#"),
        (#"[0-9]+([.,:][0-9]+)*"#, "#"),
        (#"#\s*(ns|µs|μs|us|ms|s|secs?|seconds?|m|mins?|minutes?|h)\b"#, "#"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }
}

// MARK: What the model is told

/// The message that sends a failure back. It is the app's, so the column shows a quiet line in its place and not a
/// bubble of the person's: `isOne` tells it by its words, also in a conversation read back from the harness's records.
enum CheckMessage {
    /// How much of the output's end goes with it.
    static let lines = 60, most = 6_000
    private static let rule = ". Fix the cause. Don't change or skip tests to make it pass. "
    private static let shown = "The end of its output:", silent = "It printed nothing."

    /// Nil for a run that did not fail: nothing else is ever sent.
    static func text(_ run: CheckRun) -> String? {
        guard case .failed(let status) = run.state else { return nil }
        let head = "The check \(quoted(run.ran ?? run.check.command)) failed (exit \(status))" + rule, end = end(run.output)
        guard !end.isEmpty else { return head + silent }
        // Longer than any row of backticks in the output, which could otherwise end the block and go on as the person.
        let fence = String(repeating: "`", count: max(3, ticks(end) + 1))
        return head + shown + "\n\n" + fence + "\n" + end + "\n" + fence
    }

    /// The last lines that fit whole. A line that is longer than all there is room for gives its own end.
    static func end(_ output: String) -> String {
        var kept: [Substring] = [], room = most
        for line in output.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines).reversed() {
            guard line.count <= room else {
                if kept.isEmpty { kept = [line.suffix(room)] }
                break
            }
            kept.append(line)
            room -= line.count + 1
            if room <= 0 { break }
        }
        return kept.reversed().joined(separator: "\n")
    }

    /// Whether a message is one of these: its words from the start, and its block as its end.
    static func isOne(_ message: String) -> Bool {
        let text = ChatUndo.parted(message).text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("The check `"), let found = text.firstRange(of: rule),
              text[..<found.lowerBound].firstMatch(of: /`+ failed \(exit [0-9]+\)$/) != nil else { return false }
        let rest = text[found.upperBound...]
        if rest == silent { return true }
        guard rest.hasPrefix(shown + "\n\n```") else { return false }
        let block = rest.dropFirst(shown.count + 2), fence = block.prefix { $0 == "`" }
        // Whatever stands after the block is someone's words.
        return block.hasSuffix("\n" + fence) && block.ranges(of: "\n" + fence).count == 1
    }

    private static func ticks(_ text: String) -> Int {
        var longest = 0, row = 0
        for character in text { row = character == "`" ? row + 1 : 0; longest = max(longest, row) }
        return longest
    }
    /// A command that has backticks of its own stands between two.
    private static func quoted(_ command: String) -> String {
        let row = ticks(command)
        guard row > 0 else { return "`" + command + "`" }
        let mark = String(repeating: "`", count: row + 1)
        return mark + " " + command + " " + mark
    }
}

// MARK: Going on until it passes

/// Says what comes after each run of a check: whether its failure goes back to the model, and when to stop. A plain
/// value, as `StuckWatch` is: it sends nothing and knows no chat, and the checks drive it with made-up runs.
///
/// How to use it:
///  - `begin(tries:)` when the person sends a message of their own: a new story, in which nothing was sent yet.
///  - `take(_:held:)` with each finished run that followed a turn. `.send(n)` asks for the n-th message to go
///    (`CheckMessage.text`); `.end(why)` says that the loop is over and the person is to be told once; `.rest` is all
///    else, such as a pass at the first run.
///  - `finish(_:)` when something other than a run ends it: see `End`. It answers whether a loop was going.
///  - `goOn(with:)` when the person asks for one more round (Keep Going, Send Failure Back).
///
/// It always ends. It goes on only from a failure, one message at a time, at most `tries` times, never twice from the
/// same failure, and never past the person: whatever they do ends it (`Hold`), and only they can begin it again.
struct CheckLoop: Equatable, Sendable {
    /// Why it stopped sending.
    enum End: Equatable, Sendable, CaseIterable {
        /// The check passed, and the chat changed no test on the way.
        case passed
        /// It passed, and is not green (`CheckRun.clean`): nothing goes on by itself from there, and nobody is told that
        /// it is done.
        case doubtful
        /// It still fails, and every try is used up.
        case tries
        /// A failure came back that an earlier try had met already.
        case same
        /// The person sent a message, has one in the queue, or is writing one.
        case message, queued, typing
        /// The person pressed Stop: the banner's, the check's or the turn's.
        case stopped
        /// The model's turn ended in an error.
        case turnFailed
        /// The model answered and changed nothing, so there is nothing new to check.
        case unchanged
        /// The chat may be going in circles within its turn (`StuckWatch`).
        case stuck
        /// The harness still has something at work in the background.
        case background
        /// The check ran out of its time.
        case late
        /// The check could not run: no program, no fence, no trust.
        case unstarted
        /// The check failed because of what is blocked for the chat.
        case blocked
        /// The message with the failure could not be sent.
        case unsent
        /// The check was switched off or taken away, or the chat closed.
        case gone
    }
    enum Next: Equatable, Sendable { case rest, send(Int), end(End) }
    /// What of the person's stands in the way of a message by itself.
    enum Hold: Equatable, Sendable { case queued, typing, stuck, background }

    /// The most messages by itself in one round. 0: it sends none.
    private(set) var tries: Int
    /// How many went in this round.
    private(set) var sent = 0
    /// Why the round is over. Nil while it goes, and before its first message.
    private(set) var end: End?
    /// The failures met since the person's message, by their digests.
    private var met: Set<String> = []

    init(tries: Int = 0) { self.tries = min(max(tries, 0), ProjectCheck.mostTries) }

    /// Between its first message and its end: the banner is there, and the chat is at work for the app. A single message
    /// that the person sent on with the button, without the switch in the sheet, is no loop.
    var going: Bool { tries > 0 && sent > 0 && end == nil }

    mutating func begin(tries: Int) { self = CheckLoop(tries: tries) }

    mutating func take(_ run: CheckRun, held: Hold? = nil) -> Next {
        guard end == nil else { return .rest }
        switch run.state {
        case .running: return .rest
        case .passed: return over(run.clean ? .passed : .doubtful)
        case .late: return over(.late)
        case .unstarted(.blocked): return over(.blocked)
        case .missing, .unstarted: return over(.unstarted)
        case .stopped(.message): return over(.message)
        case .stopped(.person): return over(.stopped)
        case .stopped(.closed): return over(.gone)
        case .failed: break
        }
        guard tries > 0, let digest = run.digest else { return .rest }
        if let held {
            switch held {
            case .queued: return over(.queued)
            case .typing: return over(.typing)
            case .stuck: return over(.stuck)
            case .background: return over(.background)
            }
        }
        guard met.insert(digest).inserted else { return over(.same) }
        guard sent < tries else { return over(.tries) }
        sent += 1
        return .send(sent)
    }

    /// Ends it from outside a run. Whether a loop was going, and so whether the person is to be told.
    @discardableResult
    mutating func finish(_ why: End) -> Bool {
        let was = going
        if end == nil { end = why }
        return was
    }

    /// One more round, as the person asked, from the failure that stands. The tries count afresh, and the failures from
    /// before are forgotten but this one: when it comes back, the round ends at once. With `tries` 0 this one message
    /// goes, and nothing after it by itself.
    mutating func goOn(with run: CheckRun) -> Next {
        guard let digest = run.digest else { return .rest }
        self = CheckLoop(tries: tries)
        met = [digest]
        sent = 1
        return .send(1)
    }

    private mutating func over(_ why: End) -> Next {
        let was = going
        end = why
        return was ? .end(why) : .rest
    }
}

// MARK: Running it

/// Ends a check from outside, once: the first who asks says why.
final class CheckStop: Sendable {
    private let why = Mutex<CheckRun.Stop?>(nil)
    func set(_ stop: CheckRun.Stop) { why.withLock { if $0 == nil { $0 = stop } } }
    var asked: CheckRun.Stop? { why.withLock { $0 } }
}

/// What a check has of the network.
enum CheckNet: Equatable, Sendable {
    /// All of it: nothing is blocked for the chat.
    case open
    /// What the chat has: its own proxy, which knows what is blocked for it.
    case proxy(ChatNetwork)
    /// This Mac alone: something is blocked, and there is no proxy of a chat's to ask.
    case shut
}

/// What a check runs inside, as the chat it belongs to does.
enum CheckFence: Equatable, Sendable {
    /// Nothing holds the chat, so nothing holds its check.
    case open
    /// The command that holds what comes after it (`Fence.command`, or Block Internet's), and the variables that go with
    /// it. The first word is the whole path of `sandbox-exec`, which runs nothing at all when it can't hold it.
    /// `net`: what it has of the network. `loose`: the sandbox keeps nothing from the disk (Block Internet's alone).
    case inside([String], environment: [String: String] = [:], net: CheckNet = .open, loose: Bool = false)
    /// The chat is held and the app can't prove that its check would be. Why, in a sentence. The check does not run.
    case unproved(String)

    /// Keep to This Folder's own fence, which has a cache of its own among its variables. Block Internet's sandbox alone
    /// has none, and keeps no program from writing anywhere.
    var keeps: Bool { if case .inside(_, let more, _, let loose) = self { !more.isEmpty && !loose } else { false } }
}

/// The folders in which a check runs now. Two checks in one folder would get in each other's way, so the second waits.
final class CheckLanes: Sendable {
    static let shared = CheckLanes()
    private let taken = Mutex<Set<String>>([])
    func take(_ folder: String) -> Bool { taken.withLock { $0.insert(folder).inserted } }
    func leave(_ folder: String) { taken.withLock { _ = $0.remove(folder) } }
}

/// Runs a project's check to its end, in the account's own shell, with no input, and says what came of it.
///
/// The whole tree of what it starts ends with it: at its own end, with a stop, when its time is up, and when the app
/// quits (`BenchProcess`, `BenchProcess.endAll`). `CI=1` tells test runners not to stay and watch.
struct CheckRunner: Sendable {
    /// An interactive login shell, as a chat's: Node and its like are often on the `PATH` only by what that reads. A
    /// plain login shell would say of an `npm` that the person uses every day that it was not found.
    var shell = ChatShell.account
    var environment: [String: String]
    var lanes = CheckLanes.shared
    /// How long a check may take. The checks of the app put less.
    var limit: @Sendable (ProjectCheck) -> Duration = { .seconds($0.minutes * 60) }
    /// How much of the output's end is kept, and how much of it may be on the disk at a time.
    var keeps = 128 * 1024, floods = 64 * 1024 * 1024

    /// `began` hears when the command starts, which is later than the call when another check runs in the folder.
    @concurrent func run(_ check: ProjectCheck, folder path: String, fence: CheckFence = .open, stop: CheckStop = CheckStop(),
                         began: @escaping @Sendable (Date) async -> Void = { _ in }) async -> CheckRun {
        var run = CheckRun(check)
        guard check.sound else { return CheckRun(check, state: .unstarted(.broken("The command can't be used as it is."))) }
        guard folder(path) else { return CheckRun(check, state: .unstarted(.broken(LauncherError.missing.rawValue))) }
        var held: [String] = [], variables = environment, net = CheckNet.open
        switch fence {
        case .open: break
        case .unproved(let why): return CheckRun(check, state: .unstarted(.unfenced(why)))
        case .inside(let command, let more, let given, _):
            // Nothing in front of the command means that nothing would hold it.
            guard command.first?.hasPrefix("/") == true else {
                return CheckRun(check, state: .unstarted(.unfenced("The app has no fence for this chat.")))
            }
            held = command
            variables.merge(more) { $1 }
            net = given
        }
        variables["CI"] = "1"

        let lane = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        while !lanes.take(lane) {
            if let why = stop.asked { return CheckRun(check, state: .stopped(why)) }
            try? await Task.sleep(for: .milliseconds(50))
            // A task that was cancelled no longer sleeps. Nobody waits for it either.
            if Task.isCancelled { return CheckRun(check, state: .stopped(.closed)) }
        }
        defer { lanes.leave(lane) }
        if let why = stop.asked { return CheckRun(check, state: .stopped(why)) }

        guard let output = CheckOutput(keeps: keeps, floods: floods) else {
            return CheckRun(check, state: .unstarted(.broken("There is no room for its output.")))
        }
        // The chat may have ended while this one waited for its place. Its proxy takes nobody after that.
        if case .proxy(let network) = net, network.stopped { net = .shut }
        var way: [String: String?] = [:]
        switch net {
        case .open: break
        case .proxy(let network): way = network.harnessEnvironment()
        // A proxy of the person's own on this Mac would be a way out.
        case .shut: for name in ChatNetwork.variables + ChatNetwork.bypassVariables + [ChatNetwork.nodeVariable] { way.updateValue(nil, forKey: name) }
        }
        for (name, value) in way { variables[name] = value }
        let mark = UUID().uuidString, clock = ContinuousClock(), start = clock.now
        let command = fence.keeps ? ProjectCheck.boxed(check.command) : check.command
        if command != check.command { run.ran = command }
        run.began = Date()
        let started: BenchProcess.Started
        var guest: UUID?
        do {
            started = try BenchProcess.spawn(FileMask.handing(held + [shell.path] + Self.arguments(command, mark: mark, shell: shell, way: way)),
                                             environment: variables, directory: path, output: output.descriptor, errors: output.descriptor, ready: { started in
                guard case .proxy(let network) = net, let entry = started.entry else { return }
                guest = network.admit(entry, as: NetChain.words(check.command.split(separator: " ").map(String.init), name: "check"))
            })
        } catch {
            return CheckRun(check, state: .unstarted(.broken((error as? LocalizedError)?.errorDescription ?? "The shell could not start.")))
        }
        await began(run.began ?? Date())
        let ending = await BenchProcess.wait(started, limit: limit(check), stop: { stop.asked != nil },
                                             tick: { output.tidy(mark) })
        // Whatever it left behind is nobody's from here on.
        let seen: ChatNetwork.Guest? = if case .proxy(let network) = net, let guest { network.dismiss(guest) } else { nil }
        run.took = (clock.now - start) / .seconds(1)
        let (reached, text) = output.end(mark)
        run.state = Self.state(ending, reached: reached, output: text, stop: stop.asked, held: !held.isEmpty)
        // What the start-up files said, when nothing else did, is no output of the command's.
        if reached { run.output = text }
        if let folder = Self.lacks(run, in: path) { run.state = .unstarted(.lacking(folder)) } else if let hosts = Self.blocked(run, net, seen) { run.state = .unstarted(.blocked(hosts)) }
        return run
    }

    /// The packages that a run in a worktree failed for want of: the folder that its project has and it has not. It says
    /// nothing of the code. Nil for every other run.
    static func lacks(_ run: CheckRun, in folder: String) -> String? {
        switch run.state {
        case .missing: break
        // Only where the output speaks of something that is not there. A project whose tests need no packages fails for itself.
        case .failed where run.output.firstMatch(of: /(?i)cannot find (?:module|package)|not found|no module named|no such module|(?:could not|cannot|can't) resolve/) != nil: break
        default: return nil
        }
        let project = ProjectInstructions.owner(folder)
        guard project != folder else { return nil }
        return (ProjectNeeds.names + ProjectNeeds.placed).first { ProjectNeeds.kind(project + "/" + $0) == .folder && ProjectNeeds.kind(folder + "/" + $0) == .nothing }
    }

    /// What a run that failed was kept from by what is blocked for its chat: the hosts that the chat's proxy refused it, or none
    /// where its own words say that it found no way out. Whether it would have failed without that too nobody can tell, so
    /// nothing is said of the code. Nil for every other run.
    /// `guest`: what the proxy saw of it.
    static func blocked(_ run: CheckRun, _ net: CheckNet, _ guest: ChatNetwork.Guest? = nil) -> [String]? {
        guard run.failed, net != .open else { return nil }
        // What macOS has not allowed the app is no block of the person's.
        var hosts: [String] = []
        for one in guest?.refused ?? [] where one.rule != .macos && !hosts.contains(one.host) { hosts.append(one.host) }
        if !hosts.isEmpty { return hosts }
        if run.output.firstMatch(of: offline) != nil { return [] }
        // The chat ended or started again meanwhile, and what went through its proxy was cut off.
        if case .proxy(let network) = net, network.stopped, guest?.used == true || run.output.contains(String(network.port)) { return [] }
        return nil
    }
    /// How programs say that a name was not looked up or a connection was not let out, those among them that ask no proxy.
    /// Not a refused connection: that is a server on this Mac that isn't running.
    private static var offline: Regex<Substring> { /(?i)(?:could(?:n't| not)|cannot|can't|failed to|unable to) (?:resolve|look ?up) (?:the )?host|ENOTFOUND|EAI_AGAIN|ENETUNREACH|EHOSTUNREACH|nodename nor servname|name resolution|name or service not known|no such host|network is (?:unreachable|down)|no route to host|hostname could not be found|connection appears to be offline|failed to lookup address|NSURLErrorDomain Code=-10(?:03|06|09)|connect[^\n]{0,80}(?:EPERM|operation not permitted)|(?:EPERM|operation not permitted)[^\n]{0,40}connect/ }

    /// The shell's arguments. The command is handed over as a parameter, so that nothing around it can change what it
    /// means. Before it, the shell prints `mark` on a line of its own: that is the proof that the command was reached at
    /// all, and where its output begins. A start-up file that ends the shell with `exit 0`, or puts another program in its
    /// place, would look like a check that passed. `way`: variables that hold whatever those files say, as a proxy of the
    /// person's own may be in them. Nil takes one out.
    static func arguments(_ command: String, mark: String, shell: ChatShell, way: [String: String?] = [:]) -> [String] {
        let fish = shell.name == "fish"
        if !way.isEmpty {
            // Values of the app's own: an address, hosts, a number.
            let words = way.sorted { $0.key < $1.key }.map { name, value in
                value.map { fish ? "set -gx \(name) '\($0)'" : "export \(name)='\($0)'" } ?? (fish ? "set -e \(name)" : "unset \(name)")
            }.joined(separator: "\n")
            return fish
                ? shell.flags + ["-c", "printf '\\n%s\\n' $argv[1]; and begin; eval $argv[3]; eval $argv[2]; end", "--", mark, command, words]
                : shell.flags + ["-c", "printf '\\n%s\\n' \"$1\" && { eval \"$3\"; eval \"set --\n$2\"; }", shell.name, mark, command, words]
        }
        return fish
            ? shell.flags + ["-c", "printf '\\n%s\\n' $argv[1]; and eval $argv[2]", "--", mark, command]
            : shell.flags + ["-c", "printf '\\n%s\\n' \"$1\" && eval \"set --\n$2\"", shell.name, mark, command]
    }

    /// What a run came to. "Passed" has one way in: the command was reached, nobody ended it, and it ended with 0.
    /// `output`: the command's, and when it was not reached, whatever the shell said instead. `held`: it ran in a sandbox.
    static func state(_ ending: BenchProcess.Ending, reached: Bool, output: String, stop: CheckRun.Stop?, held: Bool) -> CheckRun.State {
        if ending.stopped { return .stopped(stop ?? .person) }
        if ending.timedOut || ending.spent { return .late }
        guard reached else {
            let said = output.split(separator: "\n").last.map { TerminalText.plain(String($0), limit: 200) } ?? ""
            return .unstarted(.broken(said.isEmpty ? "The shell ended before the command began." : "The shell ended before the command began: " + said))
        }
        // The system could not say how it ended.
        guard ending.status >= 0 else { return .unstarted(.broken("The app can't tell how the command ended.")) }
        if ending.status == 0 { return .passed }
        if ending.status == 127, let program = missing(output) { return .missing(program) }
        // Nothing of the project failed, so the model has nothing to mend, and is told nothing.
        if held, output.contains("sandbox_apply: Operation not permitted") { return .unstarted(.nested) }
        return .failed(ending.status)
    }

    /// The program a shell did not find, in the words of zsh, bash, sh, dash, fish and env. A status of 127 alone does
    /// not say it: a program can end with it for reasons of its own.
    static func missing(_ output: String) -> String? {
        for line in output.split(separator: "\n").suffix(20).reversed() {
            guard let found = line.firstMatch(of: /command not found: (\S+)$/)?.1 ?? line.firstMatch(of: /(\S+): (?:command )?not found$/)?.1
                    ?? line.firstMatch(of: /Unknown command: (\S+)$/)?.1 ?? line.firstMatch(of: /(\S+): No such file or directory$/)?.1
                    ?? line.firstMatch(of: /no such file or directory: (\S+)$/)?.1 else { continue }
            let name = TerminalText.plain(String(found).trimmingCharacters(in: CharacterSet(charactersIn: "'\"`‘’“”:")), limit: 40)
            if !name.isEmpty { return name }
        }
        return nil
    }
}

/// What a check prints: a file without a name, so that nothing of it stays on the disk, of which the end is read.
///
/// A check that never stops printing would fill the disk. Once more than `floods` of the file is of no use, the disk gets
/// its room back, and nothing of the end is ever lost.
final class CheckOutput: Sendable {
    let descriptor: Int32
    private let keeps: Int, floods: Int
    /// What is gone from the file's beginning, and whether the command had been reached there.
    private struct Early { var freed = 0, reached = false }
    private let early = Mutex(Early())
    /// The disk gives room back in whole blocks.
    private static let block = 4096

    init?(keeps: Int, floods: Int) {
        let path = fm.temporaryDirectory.path + "/Shellstar-check-" + UUID().uuidString
        // Each write goes to the end of the file, wherever that is by then.
        descriptor = open(path, O_CREAT | O_EXCL | O_RDWR | O_APPEND | O_CLOEXEC, 0o600)
        self.keeps = keeps
        self.floods = floods
        unlink(path)
        if descriptor < 0 { return nil }
    }
    deinit { if descriptor >= 0 { close(descriptor) } }

    private var size: Int {
        var info = stat()
        return fstat(descriptor, &info) == 0 ? Int(info.st_size) : 0
    }
    private func read(from start: Int, count: Int) -> [UInt8] {
        let count = max(0, count)
        var bytes = [UInt8](repeating: 0, count: count), done = 0
        while done < count {
            let got = bytes.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress! + done, count - done, off_t(start + done)) }
            if got <= 0 { break }
            done += got
        }
        return Array(bytes[..<done])
    }
    /// Where the command's own output begins: after the line with the mark. Nil when it is not there. The shell's
    /// start-up files print before it, though never as much as is looked through.
    private func beginning(_ mark: String) -> Int? {
        Data(read(from: 0, count: min(size, 1024 * 1024))).range(of: Data("\n\(mark)\n".utf8))?.upperBound
    }

    /// Keeps the file from filling the disk. Asked now and then while the check runs. The room of what is not needed any
    /// more goes back to the disk, and the file stays as long as it is: were it cut, what the command prints at that very
    /// moment would be lost, and that may be the line that says what failed.
    func tidy(_ mark: String) {
        early.withLock { early in
            let end = (size - keeps) / Self.block * Self.block
            guard end - early.freed > floods else { return }
            if early.freed == 0 { early.reached = beginning(mark) != nil }
            var hole = fpunchhole_t(fp_flags: 0, reserved: 0, fp_offset: off_t(early.freed), fp_length: off_t(end - early.freed))
            if fcntl(descriptor, F_PUNCHHOLE, &hole) == 0 { early.freed = end }
        }
    }

    /// Whether the command was reached, and the end of what it printed as plain text. Of one that was not reached, the
    /// end of what the shell printed.
    func end(_ mark: String) -> (reached: Bool, text: String) {
        let early = early.withLock { $0 }, size = size
        let beginning = early.freed == 0 ? beginning(mark) : nil, first = beginning ?? early.freed, start = max(first, size - keeps)
        return (beginning != nil || early.freed > 0 && early.reached,
                Self.text(read(from: start, count: size - start), cut: early.freed > 0 || start > first))
    }

    /// Any bytes as text that can be shown and sent: whole lines and whole characters, a line that was written over
    /// again and again as it last was, and no colours, cursor moves or characters that can't be seen. `cut`: the first
    /// line may have lost its beginning.
    static func text(_ bytes: [UInt8], cut: Bool) -> String {
        var bytes = bytes[...]
        if cut {
            if let line = bytes.firstIndex(of: 0x0A), line + 1 < bytes.endIndex { bytes = bytes[(line + 1)...] } else {
                bytes = bytes.drop { $0 & 0xC0 == 0x80 }
            }
        }
        var lines = bytes.split(separator: 0x0A, omittingEmptySubsequences: false).map { raw -> String in
            let last = raw.split(separator: 0x0D).last { !$0.allSatisfy { $0 == 0x20 } } ?? raw[raw.endIndex...]
            return line(String(decoding: last, as: UTF8.self))
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.drop { $0.isEmpty }.joined(separator: "\n")
    }
    private static func line(_ text: String) -> String {
        let plain = DevServerWatch.plain(text.replacingOccurrences(of: "\t", with: "    ")).unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            // Marks that turn the direction around could make a line read as another one. The joiners belong to words.
            case .format: scalar.value == 0x200D || scalar.value == 0x200C
            case .privateUse, .surrogate, .unassigned, .lineSeparator, .paragraphSeparator: false
            default: true
            }
        }
        var line = String(String.UnicodeScalarView(plain))
        while line.last?.isWhitespace == true { line.removeLast() }
        return line
    }
}
