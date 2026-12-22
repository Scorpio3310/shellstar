import Foundation

/// Why a run failed, in the words a person would use, from what its result holds: how the harness ended, what it changed, and
/// what the hidden tests say. A figure that a result doesn't have, as one from before it was kept, is not guessed at.
enum BenchWhy {
    /// One sentence. Nil for a run that solved its task.
    static func line(_ run: BenchRun) -> String? {
        let files = run.diff?.files, nothing = files == 0
        switch run.outcome {
        case .passed: return nil
        case .infra: return "It could not start, which says nothing of the harness or the model."
        case .unstarted: return "The harness didn't start."
        case .memory: return "The engine ran out of memory."
        case .timeout: return "Ran out of time after \(BenchFormat.duration(run.wall))" + (nothing ? ", with nothing changed." : ".")
        case .failed, .crashed: break
        }
        let cut = BenchStats.cutOff(run)
        if cut.is { return BenchStats.cutOff(cut.tokens) + (nothing ? ", before it changed anything." : ".") }
        if BenchStats.unread(run) { return "It wrote a tool call that nobody could read, and the engine broke it off." }
        if run.error?.hasPrefix(BenchStats.brokenOff) == true { return "The engine broke off its reply" + (nothing ? ", before it changed anything." : ".") }
        if run.outcome == .crashed { return "The harness ended by itself." }
        if run.limit != nil { return "Used up its turns" + (nothing ? ", with nothing changed." : ".") }
        if run.verdict.tampered != nil { return "Its tests were tampered with, so none of them counted." }
        if BenchStats.wordsOnly(run) { return "Answered in words and never used a tool." }
        if nothing {
            let read = run.steps.count { $0.kind == .read }
            return read > 0 ? "Read \(count(read, "file")) and changed nothing." : "Changed nothing."
        }
        if run.verdict.timedOut { return "The hidden tests ran out of time on what it left." }
        let target = run.verdict.group("target"), broke = run.regression ?? 0
        guard let tests = run.verdict.tests, let total = run.verdict.total, total > 0 else {
            // One of the person's own tasks has their check, which says no score. Anything else says what is wrong with it.
            return run.verdict.problem.map(BenchFormat.sentence) ?? "The tests said no score."
        }
        if tests == 0, broke > 0 { return "After its change the project no longer works at all: no hidden test passes." }
        if run.tools.invalid + run.tools.editFailed >= 3 {
            let (calls, edits) = (run.tools.invalid, run.tools.editFailed)
            return edits >= calls ? "\(edits) of its edits did not apply." : "\(calls) of its tool calls were malformed."
        }
        if broke > 0 {
            let what = count(broke, "test") + " that passed before"
            return target?.complete == true ? "Did what was asked, but broke \(what)." : "Broke \(what)."
        }
        let (did, of) = target.map { ($0.tests, $0.total) } ?? (tests, total)
        if did > 0 { return "Did part of it: \(did) of \(of) hidden tests pass." }
        return (files.map { "Changed \(count($0, "file")), and none" } ?? "None") + " of the \(of) hidden tests for it \(files == nil ? "passes" : "pass")."
    }

    /// What it could have known, or said wrongly: beside the sentence. Nil where there is nothing to add.
    static func beside(_ run: BenchRun) -> String? {
        // Why the engine did, in its own words.
        if let error = run.error, error.hasPrefix(BenchStats.brokenOff), !BenchStats.unread(run) { return "It said: " + BenchFormat.sentence(String(error.dropFirst(BenchStats.brokenOff.count))) }
        guard run.outcome == .failed, !BenchStats.cutOff(run).is, run.diff?.files != 0, let use = run.testUse, use.aimsRed != true else { return nil }
        if use.doneWhileRed { return "It said it was done while the project's own tests failed." }
        if use.runs == 0 { return "It never ran the project's own tests." }
        return use.endedGreen == true ? "The project's own tests passed, so it couldn't tell." : nil
    }

    /// An outcome beside its reason where the two differ: a result from before a cut-off reply counted as Failed keeps
    /// what it says, "Crashed · its reply was cut off at 32,000 tokens".
    static func outcome(_ run: BenchRun) -> String {
        let cut = BenchStats.cutOff(run)
        guard run.outcome == .crashed, cut.is else { return run.outcome.title }
        return run.outcome.title + " · " + BenchStats.cutOff(cut.tokens).replacingOccurrences(of: "Its last reply", with: "its reply")
    }

    /// A hidden test's name in words: "test_x.CancelTest.test_the_lots_it_sent_go_back" is "The lots it sent go back", and
    /// "x.test.ts > a 429 is not tried again" is "A 429 is not tried again".
    static func test(_ id: String) -> String {
        var name = id
        if let range = id.range(of: " > ", options: .backwards) { name = String(id[range.upperBound...]) }
        else if !id.contains(" ") {
            name = id.split(whereSeparator: { $0 == "." || $0 == ":" || $0 == "/" }).last.map(String.init) ?? id
            // `test_it_works` in Python and Rust, `TestItWorks/a_case` in Go.
            if name.hasPrefix("test_") { name = String(name.dropFirst(5)) } else if name.hasPrefix("Test"), name.dropFirst(4).first?.isUppercase == true { name = String(name.dropFirst(4)) }
            if name.contains("_") { name = name.replacingOccurrences(of: "_", with: " ") } else { name = spaced(name) }
        }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? id : name.prefix(1).uppercased() + name.dropFirst()
    }
    /// "SweeperExpiresOldest" is "Sweeper expires oldest"; "HTTPServer" stays together.
    private static func spaced(_ name: String) -> String {
        var words: [String] = []
        for character in name {
            if character.isUppercase, let last = words.last?.last, last.isLowercase || last.isNumber { words.append(String(character)) }
            else if words.isEmpty { words = [String(character)] } else { words[words.count - 1].append(character) }
        }
        guard words.count > 1 else { return name }
        return ([words[0]] + words.dropFirst().map { $0.allSatisfy { !$0.isLowercase } ? $0 : $0.lowercased() }).joined(separator: " ")
    }

    /// The hidden tests that say what a run did not do, and what it broke, in words. Empty where it changed nothing, as every
    /// test then fails and says no more; and for a result without its tests by name.
    static func failing(_ run: BenchRun) -> (undone: [String], broken: [String]) {
        guard run.outcome != .passed, run.verdict.tampered == nil, run.diff?.files != 0, let results = run.verdict.results else { return ([], []) }
        let failed = results.filter { !$0.counts }
        return (failed.filter { $0.group != "keep" }.map { test($0.id) }, failed.filter { $0.group == "keep" }.map { test($0.id) })
    }
    /// Whether every test of what worked before still passes. Nil where the task has none, or the result doesn't say.
    static func kept(_ run: BenchRun) -> Bool? {
        guard run.diff?.files != 0, run.verdict.tampered == nil, let keep = run.verdict.group("keep"), keep.total > 0 else { return nil }
        return keep.complete
    }

    /// Why the runs of a cell failed, the most frequent first: "2 wrong fix, 1 out of time". The reason alone for one run.
    static func reasons(_ runs: [BenchRun]) -> String {
        let found = BenchStats.failures(runs)
        if found.count == 1, found[0].1 == 1 { return found[0].0.rawValue }
        return found.map { "\($0.1) \($0.0.rawValue)" }.joined(separator: ", ")
    }

    /// A step's words for the window. A result from before commands left out their folder's path may have nothing else.
    static func step(_ step: BenchStep) -> String {
        guard step.kind == .ran, let start = step.text.range(of: "Ran `") else { return step.text }
        let command = step.text[start.upperBound...]
        guard command.hasSuffix("…`"), command.contains("/Shellstar/Benchmark/") else { return step.text }
        return "Ran a command, of which only its folder was kept"
    }

    static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
}

/// What is said of the app's own tasks beside their tickets: the ability each asks for most, and the ticket in a sentence.
/// Its file lies beside the suites and not in the tasks, whose hashes say whether two results can be compared.
struct BenchWords: Equatable, Sendable {
    enum Ability: String, CaseIterable, Decodable, Sendable {
        case basics, cause, ticket, files, exact
        var title: String {
            switch self {
            case .basics: "First steps"
            case .cause: "Finds the cause"
            case .ticket: "Follows a long ticket"
            case .files: "Changes many files"
            case .exact: "Exact edits"
            }
        }
    }
    struct Entry: Equatable, Sendable, Decodable {
        var ability: Ability
        var ticket: String
    }
    var tasks: [String: Entry] = [:]
    subscript(_ task: String) -> Entry? { tasks[task] }

    static let file = "words.json"
    static let shipped = load(BenchSuite.shipped)
    static func load(_ root: URL?) -> BenchWords {
        guard let root, let data = try? Data(contentsOf: root.appendingPathComponent(file)),
              let tasks = try? JSONDecoder().decode([String: Entry].self, from: data) else { return BenchWords() }
        return BenchWords(tasks: tasks)
    }
}
