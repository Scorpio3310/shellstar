import CryptoKit
import Foundation
import Synchronization
import SwiftUI

// What makes two results comparable, as labs and leaderboards ask: the settings each harness sent the model, where the
// tasks came from, whether the run kept the standard rules, the conditions it ran in, and the standard formats to
// export it in. The budget itself is the proxy's (`BenchProxy.limit(turns:)`), and the split of failures by fault the
// runner's (`BenchRunner.outcome`).

// MARK: Sampling settings

/// What a request for a model's reply asked of its sampling, read from the request's body on its way through the proxy:
/// the model, the temperature, top-p and top-k, the most tokens of the reply, whether it streams, the thinking or
/// reasoning it asked for, and how many tools it offered. Nothing else of the body is read or kept: no message, no
/// prompt, no tool's name or description, no key. A word is kept only when it is one of a few letters, as `medium`;
/// anything else is left out. A setting the request did not name is nil: the engine's default applied.
struct BenchSampling: Equatable, Hashable, Sendable, Codable {
    var model: String?
    var temperature: Double?
    var topP: Double?
    var topK: Int?
    /// `max_tokens`, `max_completion_tokens` or `max_output_tokens`, whichever it named.
    var maxTokens: Int?
    var stream: Bool?
    /// Anthropic's `thinking`: its `type` ("enabled", "disabled", "adaptive") and its `budget_tokens`.
    var thinking: String?
    var thinkingBudget: Int?
    /// The effort it asked for, by the name each API has for it: OpenAI's `reasoning.effort` or `reasoning_effort`,
    /// Anthropic's `output_config.effort`. "minimal", "low", "medium", "high".
    var reasoning: String?
    /// `enable_thinking`, as Qwen's chat templates take it, on its own or in `chat_template_kwargs`.
    var enableThinking: Bool?
    /// How many tools it offered the model.
    var tools: Int?
    /// In a run's summary, how many of its requests asked for these settings. Nil in a request's own record.
    var requests: Int?

    init(model: String? = nil, temperature: Double? = nil, topP: Double? = nil, topK: Int? = nil, maxTokens: Int? = nil,
         stream: Bool? = nil, thinking: String? = nil, thinkingBudget: Int? = nil, reasoning: String? = nil,
         enableThinking: Bool? = nil, tools: Int? = nil, requests: Int? = nil) {
        self.model = model
        self.temperature = temperature
        self.topP = topP
        self.topK = topK
        self.maxTokens = maxTokens
        self.stream = stream
        self.thinking = thinking
        self.thinkingBudget = thinkingBudget
        self.reasoning = reasoning
        self.enableThinking = enableThinking
        self.tools = tools
        self.requests = requests
    }

    /// Reads a request's body, the named keys alone, as Anthropic's Messages, OpenAI's chat completions and Responses
    /// and the completions name them.
    init(request object: [String: Any]) {
        model = (object["model"] as? String).map { BenchParser.line($0, 120) }
        temperature = Self.number(object["temperature"], in: 0 ... 100)
        topP = Self.number(object["top_p"], in: 0 ... 1)
        topK = Self.whole(object["top_k"])
        maxTokens = Self.whole(object["max_tokens"]) ?? Self.whole(object["max_completion_tokens"]) ?? Self.whole(object["max_output_tokens"])
        stream = Self.flag(object["stream"])
        if let thinking = object["thinking"] as? [String: Any] {
            self.thinking = Self.word(thinking["type"])
            thinkingBudget = Self.whole(thinking["budget_tokens"])
        }
        reasoning = Self.word((object["reasoning"] as? [String: Any])?["effort"]) ?? Self.word(object["reasoning_effort"])
            ?? Self.word((object["output_config"] as? [String: Any])?["effort"])
        enableThinking = Self.flag(object["enable_thinking"]) ?? Self.flag((object["chat_template_kwargs"] as? [String: Any])?["enable_thinking"])
        tools = (object["tools"] as? [Any])?.count
    }

    private static func number(_ value: Any?, in range: ClosedRange<Double>) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), range.contains(number.doubleValue) else { return nil }
        return number.doubleValue
    }
    private static func whole(_ value: Any?) -> Int? { number(value, in: 0 ... 1e9).map { Int($0) } }
    private static func flag(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }
    /// A setting's word: a few lower-case letters, digits, dashes or underscores. Anything else is not kept.
    private static func word(_ value: Any?) -> String? {
        guard let text = (value as? String)?.lowercased(), (1 ... 24).contains(text.count),
              text.unicodeScalars.allSatisfy({ ("a" ... "z").contains($0) || ("0" ... "9").contains($0) || $0 == "-" || $0 == "_" }) else { return nil }
        return text
    }

    /// The distinct settings of a run's requests, the most asked first, each with how many asked for it. Nil when the
    /// proxy read none, as where the run reached the engine directly.
    static func distinct(_ records: [BenchProxy.Record]) -> [BenchSampling]? {
        let asked = records.compactMap(\.sampling)
        return asked.isEmpty ? nil : merged(asked.map { ($0, 1) })
    }
    /// Settings that are the same added together, the most asked first, eight at most.
    static func merged(_ items: [(BenchSampling, Int)]) -> [BenchSampling] {
        var counts: [BenchSampling: Int] = [:], order: [BenchSampling] = []
        for (item, count) in items {
            var key = item
            key.requests = nil
            if counts[key] == nil { order.append(key) }
            counts[key, default: 0] += count
        }
        return order.enumerated().sorted { (counts[$0.element] ?? 0, -$0.offset) > (counts[$1.element] ?? 0, -$1.offset) }
            .prefix(8).map { _, key in
                var item = key
                item.requests = counts[key]
                return item
            }
    }

    /// The effort a run asked for: that of the settings most of its requests named, or "off" where they turned thinking
    /// off. Nil where they named none: the model's own then applied.
    static func effort(_ items: [BenchSampling]?) -> String? {
        guard let main = items?.first else { return nil }
        return main.reasoning ?? (main.thinking == "disabled" || main.enableThinking == false ? "off" : nil)
    }

    /// The settings it named, in words: "temperature 1, max tokens 32,000 and reasoning medium". Nil when it named none:
    /// the engine's defaults applied. The model and the tools are not in it.
    var settings: String? {
        var parts: [String] = []
        if let temperature { parts.append("temperature " + String(format: "%g", temperature)) }
        if let topP { parts.append("top-p " + String(format: "%g", topP)) }
        if let topK { parts.append("top-k \(topK)") }
        if let maxTokens { parts.append("max tokens " + Self.grouped(maxTokens)) }
        switch thinking {
        case "enabled": parts.append("thinking on" + (thinkingBudget.map { " with a budget of \(Self.grouped($0)) tokens" } ?? ""))
        case "disabled": parts.append("thinking off")
        case "adaptive": parts.append("adaptive thinking")
        case let word?: parts.append("thinking " + word)
        case nil: if let enableThinking { parts.append(enableThinking ? "thinking on" : "thinking off") }
        }
        if let reasoning { parts.append("reasoning " + reasoning) }
        return parts.isEmpty ? nil : BenchAdvisor.list(parts)
    }
    /// "14 tools", "1 tool", "no tools". Nil when it named none.
    var toolCount: String? { tools.map { $0 == 0 ? "no tools" : $0 == 1 ? "1 tool" : "\($0) tools" } }

    /// "32,000": the same in every language, for a file that is shared.
    static func grouped(_ value: Int) -> String {
        let digits = String(value.magnitude)
        var text = ""
        for (index, digit) in digits.enumerated() {
            if index > 0, (digits.count - index) % 3 == 0 { text += "," }
            text.append(digit)
        }
        return (value < 0 ? "-" : "") + text
    }

    /// What a harness sent over some of its runs, in one sentence: "Codex sent temperature 1, max tokens 32,000 and
    /// reasoning medium, with 14 tools." The settings most of its requests asked for, then how many asked otherwise.
    /// Nil when no run recorded any.
    static func sentence(_ name: String, runs: [BenchRun]) -> String? {
        // The model is the result's own: what sets harnesses apart is the rest. Streaming is how, not what, it asks.
        let all = runs.compactMap(\.sampling).flatMap { $0 }.map { item -> (BenchSampling, Int) in
            var kept = item
            kept.model = nil
            kept.stream = nil
            return (kept, item.requests ?? 1)
        }
        let settings = merged(all)
        guard let main = settings.first else { return nil }
        let total = all.map(\.1).reduce(0, +)
        var text = main.settings.map { "\(name) sent \($0)" } ?? "\(name) named no sampling setting, so the engine's defaults applied"
        if let tools = main.toolCount { text += main.settings == nil ? "; it offered \(tools)" : ", with \(tools)" }
        text += "."
        let others = total - (main.requests ?? 0)
        if others > 0, let next = settings.dropFirst().first {
            text += " \(others) of its \(total) requests asked otherwise, as " + (next.settings ?? "no sampling setting")
                + (next.tools != main.tools ? (next.toolCount.map { " with \($0)" } ?? "") : "") + "."
        }
        return text
    }

    /// A run's settings for its detail: those most of its requests asked for, the tools, and how many asked otherwise.
    /// "temperature 1, max tokens 32,000 and reasoning medium, 14 tools, in 12 of 13 requests". Nil when none recorded.
    static func detail(_ items: [BenchSampling]) -> String? {
        guard let main = items.first else { return nil }
        let total = items.compactMap(\.requests).reduce(0, +), mine = main.requests ?? 0
        var parts = [main.settings ?? "no sampling setting named, so the engine's defaults"]
        if let tools = main.toolCount { parts.append(tools) }
        var text = parts.joined(separator: ", ")
        if total > mine { text += ", in \(mine) of its \(total) requests" }
        return text
    }

    /// The settings with the names the APIs give them, for an export.
    var fields: [String: Any] {
        var fields: [String: Any] = [:]
        fields["model"] = model
        fields["temperature"] = temperature
        fields["top_p"] = topP
        fields["top_k"] = topK
        fields["max_tokens"] = maxTokens
        fields["stream"] = stream
        fields["thinking"] = thinking
        fields["thinking_budget_tokens"] = thinkingBudget
        fields["reasoning_effort"] = reasoning
        fields["enable_thinking"] = enableThinking
        fields["tools"] = tools
        fields["requests"] = requests
        return fields
    }
}

// MARK: Provenance

/// Where a result's tasks came from, and the rules it ran by: each task's hash as it ships, the suite's, the words
/// around every instruction, Patience and the limits. Two results compare only when their hashes match: a task
/// edited without a new version of its suite changes its hash.
struct BenchProvenance: Equatable, Sendable, Codable {
    struct Task: Equatable, Sendable, Codable {
        var id: String
        /// SHA-256 of the task's folder as it ships: `instruction.md`, `task.json`, `repo/` and `tests/`.
        var sha256: String
        /// The task's limit of requests to the model, and its time limit in seconds before Patience.
        var maxTurns: Int
        var timeout: Int
    }
    /// SHA-256 of the whole suite as it ships: its `suite.json` and each of its tasks' hashes, in its order.
    var suite: String
    /// The tasks that ran.
    var tasks: [Task]
    /// The words each harness got, with the task's instruction and the run's word in their places.
    var prompt: String
    /// How the run's word is made.
    var nonce: String
    var patience: Double
    /// Where the limit of turns was kept: "proxy", the same for every harness; "harness", by the harnesses that take
    /// one, where runs reached the engine directly.
    var turns: String

    /// The parts of a task's folder that make it: what the agent gets, what scores it, and its settings. The reference
    /// solutions and notes beside them are not, as no run sees them.
    static let parts = ["instruction.md", "task.json", "repo", "tests"]
    /// What the operating system or Python adds to a folder, which the build leaves out of the app.
    static func made(_ name: String) -> Bool { name == ".DS_Store" || name == "__pycache__" || name.hasSuffix(".pyc") }

    /// SHA-256 over files, sorted by their paths' bytes: for each, its path relative to `folder`, a zero byte, its size
    /// in decimal, a zero byte, and its bytes. A link counts as the path it names. Nil when a file can't be read.
    static func digest(_ folder: URL, parts: [String]) -> String? {
        var files: [(path: String, url: URL)] = []
        for part in parts {
            let top = folder.appendingPathComponent(part)
            var directory: ObjCBool = false
            guard fm.fileExists(atPath: top.path, isDirectory: &directory) else { continue }
            guard directory.boolValue else {
                files.append((part, top))
                continue
            }
            guard let walker = fm.enumerator(atPath: top.path) else { return nil }
            while let relative = walker.nextObject() as? String {
                let name = (relative as NSString).lastPathComponent
                let type = walker.fileAttributes?[.type] as? FileAttributeType
                if made(name) {
                    if type == .typeDirectory { walker.skipDescendants() }
                    continue
                }
                if type == .typeDirectory { continue }
                files.append((part + "/" + relative, top.appendingPathComponent(relative)))
            }
        }
        files.sort { Array($0.path.utf8).lexicographicallyPrecedes(Array($1.path.utf8)) }
        var hasher = SHA256()
        for file in files {
            let content: Data
            if let target = try? fm.destinationOfSymbolicLink(atPath: file.url.path) {
                content = Data(("link:" + target).utf8)
            } else {
                guard let data = try? Data(contentsOf: file.url) else { return nil }
                content = data
            }
            hasher.update(data: Data(file.path.utf8) + [0] + Data(String(content.count).utf8) + [0])
            hasher.update(data: content)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
    static func hash(task folder: URL) -> String? { digest(folder, parts: parts) }
    /// The suite's hash and each of its tasks', by the task's name. Nil when its `suite.json` or a task can't be read.
    static func hash(suite folder: URL) -> (suite: String, tasks: [String: String])? {
        struct File: Decodable { let tasks: [String] }
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("suite.json")),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        var tasks: [String: String] = [:]
        var hasher = SHA256()
        hasher.update(data: Data("suite.json".utf8) + [0] + Data(String(data.count).utf8) + [0])
        hasher.update(data: data)
        for id in file.tasks {
            guard BenchSuite.name(id), let task = hash(task: folder.appendingPathComponent(id)) else { return nil }
            tasks[id] = task
            hasher.update(data: Data(id.utf8) + [0] + Data(task.utf8) + [10])
        }
        return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), tasks)
    }

    /// The provenance of a run of a suite's tasks, read now. Nil when its folder can't be read.
    @concurrent static func make(_ suite: BenchSuite, patience: Double, proxy: Bool) async -> BenchProvenance? {
        guard let whole = hash(suite: suite.folder) else { return nil }
        var tasks: [Task] = []
        for task in suite.tasks {
            guard let sha = whole.tasks[task.id] ?? hash(task: task.folder) else { return nil }
            tasks.append(Task(id: task.id, sha256: sha, maxTurns: task.maxTurns, timeout: task.timeout))
        }
        return BenchProvenance(suite: whole.suite, tasks: tasks, prompt: BenchTask.prompt("{instruction}", nonce: "{nonce}"),
                               nonce: "six hexadecimal digits, new for every run", patience: patience, turns: proxy ? "proxy" : "harness")
    }

    /// The tasks whose hashes differ between two provenances, of those in both.
    func changed(_ other: BenchProvenance) -> [String] {
        let theirs = Dictionary(other.tasks.map { ($0.id, $0.sha256) }, uniquingKeysWith: { $1 })
        return tasks.filter { task in theirs[task.id].map { $0 != task.sha256 } ?? false }.map(\.id)
    }

    /// The hashes of the suites in this app, as `installed` carries them to the window and the exports:
    /// `sha256:<suite>` and `sha256:<suite>/<task>`. Read once per suite folder: the app's suites do not change.
    @concurrent static func shipped(_ suites: [BenchSuite]) async -> [String: String] {
        var found: [String: String] = [:]
        for suite in suites {
            let key = suite.folder.standardizedFileURL.path
            let known = read.withLock { $0[key] }
            guard let hashes = known ?? hash(suite: suite.folder) else { continue }
            if known == nil { read.withLock { $0[key] = hashes } }
            found["sha256:" + suite.id] = hashes.suite
            for (task, sha) in hashes.tasks { found["sha256:\(suite.id)/\(task)"] = sha }
        }
        return found
    }
    private static let read = Mutex<[String: (suite: String, tasks: [String: String])]>([:])

    /// "1a2b3c4d": enough of a hash to tell two apart at a glance.
    static func short(_ sha: String) -> String { String(sha.prefix(8)) }

    /// Whether a result keeps the standard rules, and why, for the mark beside its facts. Standard: Patience 1×, or as the
    /// model's speed asks for by the app's own rule (`BenchPlan.patience(slowness:)`), the limit of turns kept by the
    /// proxy for every harness, and every task's hash the one of the suite in this app.
    /// Nil until the window has read this app's hashes.
    static func standing(_ result: BenchResult, installed: [String: String]) -> BenchStanding? {
        // The person's own tasks are nobody's standard.
        guard !result.suite.own, installed.keys.contains(where: { $0.hasPrefix("sha256:") }) else { return nil }
        guard let provenance = result.provenance else {
            return BenchStanding(standard: false, why: "Custom: this result is from before Shellstar recorded its tasks' hashes, "
                                 + "so it can't be checked against the tasks in this app.")
        }
        var reasons: [String] = []
        if result.settings.patience != 1, !result.bySpeed {
            reasons.append("Patience was \(BenchPlan.times(result.settings.patience)), chosen by hand; Standard goes by the model's speed on this Mac.")
        }
        if provenance.turns != "proxy" {
            reasons.append("Its runs reached the engine without the benchmark's proxy, so not every harness had the same limit of turns.")
        }
        if installed["sha256:" + result.suite.id] == nil {
            reasons.append("Its suite, \(result.suite.title) v\(result.suite.version), is not in this app.")
        } else {
            let differ = provenance.tasks.filter { installed["sha256:\(result.suite.id)/\($0.id)"] != $0.sha256 }.map(\.id)
            if differ.count == provenance.tasks.count, !differ.isEmpty {
                reasons.append("Its tasks differ from those in this app.")
            } else if !differ.isEmpty {
                reasons.append(BenchAdvisor.list(differ) + (differ.count == 1 ? " differs" : " differ") + " from the task in this app.")
            }
        }
        guard reasons.isEmpty else { return BenchStanding(standard: false, why: "Custom: " + reasons.joined(separator: " ")) }
        return BenchStanding(standard: true, why: "Standard: \(result.patienceWords), the same limit of turns for every harness, kept by the proxy, "
                             + "and every task as it ships in this app (suite \(short(provenance.suite))).")
    }
}

/// Whether a result keeps the standard rules: what the mark beside its facts says, and its tooltip.
struct BenchStanding: Equatable, Sendable {
    var standard: Bool
    var why: String
    var title: String { standard ? "Standard" : "Custom" }
}

/// The small mark beside a result's facts: Standard or Custom, with why in its tooltip.
struct BenchStandingMark: View {
    let standing: BenchStanding

    var body: some View {
        Text(standing.title)
            .font(.caption.weight(.medium))
            .foregroundStyle(standing.standard ? Color.green : Color.secondary)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(standing.standard ? Color.green.opacity(0.5) : Color.secondary.opacity(0.4)))
            .help(standing.why)
            .accessibilityLabel(standing.why)
    }
}

extension BenchRunDetail {
    /// Whether the run is in the figures, where that is not plain: a setup problem is not, a harness that did not
    /// start is, as a failure.
    static func counted(_ run: BenchRun) -> String? {
        switch run.outcome {
        case .infra: "No: the engine or the setup failed, not the harness. A run that meets this is tried once more."
        case .unstarted: "Yes, as a failed run: the harness itself failed before it asked the model anything."
        default: nil
        }
    }
    /// The Mac's state, where it says the run's time says less: hot, or on battery.
    static func conditions(_ run: BenchRun) -> String? {
        var parts: [String] = []
        if ["serious", "critical"].contains(run.thermal) { parts.append("The Mac was hot (\(run.thermal))") }
        if run.power == "battery" { parts.append(parts.isEmpty ? "The Mac ran on battery" : "on battery") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ") + ": macOS slows it then, so this run's time says less."
    }
}

// MARK: What the advice adds

extension BenchAdvisor {
    /// What decides how far a result can be compared, beside its figures: runs on a hot Mac or on battery, whose times
    /// say less, and tasks that differ from this app's though the suite's version is the same.
    static func comparability(_ result: BenchResult, installed: [String: String]) -> [BenchAdvice] {
        var advice: [BenchAdvice] = []
        advice += leftOut(result)
        if let limits = limits(of: [result]) { advice.append(BenchAdvice(kind: .limits, text: limits)) }
        if let conditions = conditions(result) { advice.append(conditions) }
        // A suite's version says when its tasks change; a hash that differs at the same version says it too.
        if let provenance = result.provenance, let now = installed["sha256:" + result.suite.id], provenance.suite != now,
           installed["suite:" + result.suite.id].map({ $0 == String(result.suite.version) }) ?? true {
            let id = result.suite.id
            let differ = provenance.tasks.filter { task in installed["sha256:\(id)/\(task.id)"].map { $0 != task.sha256 } ?? true }.map(\.id)
            let hashes = "(suite \(BenchProvenance.short(provenance.suite)), here \(BenchProvenance.short(now)))"
            advice.append(BenchAdvice(kind: .stale, text: differ.isEmpty
                ? "Its suite differs from the one in this app, though both are \(result.suite.title) v\(result.suite.version) \(hashes); "
                    + "the tasks it ran are the same."
                : "\(list(differ)) \(differ.count == 1 ? "differs" : "differ") from \(differ.count == 1 ? "the task" : "the tasks") in this app, "
                    + "though both are \(result.suite.title) v\(result.suite.version) \(hashes): it can't be compared with a new result."))
        }
        return advice
    }

    /// Runs on a Mac that ran hot or on its battery: macOS slows the chip then, so their times say less. They are
    /// counted as any other; the advice says how many, and whose.
    static func conditions(_ result: BenchResult) -> BenchAdvice? {
        let runs = result.counted
        let hot = runs.filter { ["serious", "critical"].contains($0.thermal) }, battery = runs.filter { $0.power == "battery" }
        guard !hot.isEmpty || !battery.isEmpty else { return nil }
        /// "Claude Code 2, Pi 1", or "Claude Code on Qwen3-8B 2" in a result of several models.
        func whose(_ runs: [BenchRun]) -> String {
            var counts: [String: Int] = [:], order: [String] = []
            for run in runs {
                let name = result.name(of: run.harness) + (result.matrix ? " on " + result.model(of: run) : "")
                if counts[name] == nil { order.append(name) }
                counts[name, default: 0] += 1
            }
            return order.map { "\($0) \(counts[$0] ?? 0)" }.joined(separator: ", ")
        }
        func many(_ count: Int) -> String { count == 1 ? "1 run" : "\(count) runs" }
        var parts: [String] = []
        if !hot.isEmpty { parts.append("\(many(hot.count)) ran while the Mac was hot (\(whose(hot)))") }
        if !battery.isEmpty { parts.append("\(hot.isEmpty ? many(battery.count) : String(battery.count)) on battery (\(whose(battery)))") }
        var short: [String] = []
        if !hot.isEmpty { short.append("\(many(hot.count)) ran hot") }
        if !battery.isEmpty { short.append("\(hot.isEmpty ? many(battery.count) : String(battery.count)) on battery") }
        return BenchAdvice(kind: .conditions, text: list(parts) + ": macOS slows the Mac then, so their times say less. They count as any other run.",
                           line: list(short) + ": their times say less.")
    }
}

// MARK: Exports

extension BenchExport {
    /// The rules the result ran by, for the Markdown's list: the budget, what each harness sent, the prompt, where the
    /// tasks came from, and what was left out of the figures. Empty for a result from before they were recorded.
    static func disclosure(_ result: BenchResult, installed: [String: String] = [:]) -> String {
        var text = ""
        if let provenance = result.provenance {
            let turns = Set(provenance.tasks.map(\.maxTurns)).sorted()
            let limit = turns.count > 1 ? "\(turns.first!) to \(turns.last!)" : turns.first.map(String.init) ?? "–"
            text += provenance.turns == "proxy"
                ? "- Budget: \(limit) requests to the model per task for every harness, kept by the benchmark's proxy, and each task's time limit "
                    + "at Patience \(String(format: "%g", provenance.patience))×\n"
                : "- Budget: limits of turns kept by the harnesses that take one, \(limit) per task, as the runs reached the engine without the proxy; "
                    + "each task's time limit at Patience \(String(format: "%g", provenance.patience))×\n"
            text += "- Prompt: each task's instruction, then \"\(BenchTask.suffix)\" and \"Run \" with \(provenance.nonce)\n"
            var tasks = "- Tasks: suite sha256 `\(BenchProvenance.short(provenance.suite))`, each task's in the JSON export"
            if let standing = BenchProvenance.standing(result, installed: installed) { tasks += "; " + standing.why }
            text += tasks + "\n"
        }
        let sent = result.harnesses.compactMap { harness in BenchSampling.sentence(harness.name, runs: result.runs(of: harness.id)) }
        if !sent.isEmpty { text += "- Sampling: " + sent.joined(separator: " ") + "\n" }
        let left = result.runs.filter { $0.outcome == .infra }.count, unstarted = result.counted.filter { $0.outcome == .unstarted }.count
        if left + unstarted > 0 {
            var parts: [String] = []
            if left > 0 { parts.append("\(left) \(left == 1 ? "run" : "runs") failed by the engine or the setup, left out after one more try") }
            if unstarted > 0 { parts.append("\(unstarted) \(unstarted == 1 ? "run" : "runs") whose harness did not start, counted as failed") }
            text += "- Failures by fault: " + parts.joined(separator: "; ") + "\n"
        }
        return text
    }

    // MARK: Harbor

    /// Harbor's job folder, by each file's path in it: a folder per trial with its `result.json`, and the job's
    /// `result.json` with the mean reward per agent and its errors. The field names are Harbor's
    /// (`harbor/models/trial/result.py`, `harbor/models/job/result.py`). A trial is a cell's last run: one that met a
    /// setup problem and ran again counts once, its first try as a retry.
    static func harbor(_ result: BenchResult) -> [String: Data] {
        let dataset = "shellstar-\(result.suite.id)@\(result.suite.version)"
        let checksums = Dictionary((result.provenance?.tasks ?? []).map { ($0.id, $0.sha256) }, uniquingKeysWith: { $1 })
        let cells = finals(result)
        var files: [String: Data] = [:]
        struct Eval {
            var trials = 0, errors = 0
            var rewards: [String: [Double]] = [:]
            var rewardStats: [String: [String: [String]]] = [:]
            var exceptions: [String: [String]] = [:]
        }
        var evals: [String: Eval] = [:], order: [String] = []
        var input: Int?, cache: Int?, output: Int?, errored = 0, last = result.started
        for run in cells {
            let model = result.model(of: run)
            let place = result.models.firstIndex(of: model) ?? 0
            let name = "\(run.task)__\(run.harness)" + (result.matrix ? "__m\(place + 1)" : "") + "__r\(run.repeat)"
            let agentEnd = run.started.addingTimeInterval(run.wall), verifyEnd = agentEnd.addingTimeInterval(run.verdict.seconds)
            last = max(last, verifyEnd)
            var rewards: [String: Any]?
            if run.outcome.counts {
                var given: [String: Any] = ["reward": run.outcome == .passed ? 1 : 0]
                for group in ["target", "keep"] {
                    if let found = run.verdict.group(group), found.total > 0 { given[group] = Double(found.tests) / Double(found.total) }
                }
                rewards = given
            }
            let exception = exceptionType(run)
            var trial: [String: Any] = [
                "schema_version": 1, "id": uuid(result.id + "/" + name), "task_name": run.task, "trial_name": name, "trial_uri": name,
                "task_id": ["path": "\(result.suite.id)/\(run.task)"], "source": dataset, "task_checksum": checksums[run.task] ?? "",
                "config": ["trial_name": name, "timeout_multiplier": result.settings.patience,
                           "agent": ["name": run.harness, "model_name": model,
                                     "kwargs": ["max_turns": result.provenance?.tasks.first { $0.id == run.task }?.maxTurns ?? result.settings.maxTurns]]],
                "agent_info": ["name": run.harness, "version": result.version(of: run) ?? "unknown",
                               "model_info": ["name": model, "provider": result.setup.engine]],
                "started_at": stamp(run.started), "finished_at": stamp(verifyEnd),
                "agent_execution": ["started_at": stamp(run.started), "finished_at": stamp(agentEnd)],
                "verifier": run.outcome.counts ? ["started_at": stamp(agentEnd), "finished_at": stamp(verifyEnd)] : NSNull(),
                "verifier_result": rewards.map { ["rewards": $0] } ?? NSNull(),
                "exception_info": exception.map { type in
                    ["exception_type": type, "exception_message": run.error ?? run.outcome.title, "exception_traceback": "",
                     "occurred_at": stamp(agentEnd)] as [String: Any]
                } ?? NSNull(),
            ]
            var context: [String: Any] = ["cost_usd": NSNull(), "metadata": [
                "outcome": run.outcome.rawValue, "limit": run.limit ?? NSNull(), "requests": run.server?.requests ?? NSNull(),
                "sampling": (run.sampling ?? []).map(\.fields), "thermal": run.thermal, "power": run.power ?? NSNull(),
            ] as [String: Any]]
            if let server = run.server {
                context["n_input_tokens"] = server.prompt
                context["n_cache_tokens"] = server.cached
                context["n_output_tokens"] = server.completion
                input = (input ?? 0) + server.prompt
                cache = (cache ?? 0) + server.cached
                output = (output ?? 0) + server.completion
            }
            trial["agent_result"] = context
            files[name + "/result.json"] = json(trial)

            // The job's figures, per agent and model, as Harbor keys them: "<agent>__<model>__<dataset>".
            let key = "\(run.harness)__\(model)__\(dataset)"
            if evals[key] == nil { order.append(key) }
            var eval = evals[key] ?? Eval()
            if let rewards {
                eval.trials += 1
                for (reward, value) in rewards {
                    let number = (value as? Double) ?? Double(value as? Int ?? 0)
                    eval.rewards[reward, default: []].append(number)
                    let said = value is Int ? String(value as! Int) : String(describing: number)
                    eval.rewardStats[reward, default: [:]][said, default: []].append(name)
                }
            }
            if let exception {
                eval.errors += 1
                errored += 1
                eval.exceptions[exception, default: []].append(name)
            }
            evals[key] = eval
        }
        var stats: [String: Any] = [:]
        for key in order {
            guard let eval = evals[key] else { continue }
            // Harbor's mean, key by key: of every trial with a valid reward, and of target and keep where a task has them.
            let means = eval.rewards.mapValues { $0.reduce(0, +) / Double(max($0.count, 1)) }
            stats[key] = ["n_trials": eval.trials, "n_errors": eval.errors, "metrics": means.isEmpty ? [] : [means], "pass_at_k": [String: Any](),
                          "reward_stats": eval.rewardStats, "exception_stats": eval.exceptions] as [String: Any]
        }
        let job: [String: Any] = [
            "schema_version": 1, "id": uuid(result.id), "started_at": stamp(result.started),
            "updated_at": stamp(result.finished ?? last), "finished_at": result.finished.map(stamp) ?? NSNull(),
            "n_total_trials": result.runnable,
            "stats": ["n_completed_trials": cells.count, "n_errored_trials": errored, "n_running_trials": 0,
                      "n_pending_trials": max(result.runnable - cells.count, 0), "n_cancelled_trials": 0,
                      "n_retries": result.runs.count - cells.count, "evals": stats,
                      "n_input_tokens": input ?? NSNull(), "n_cache_tokens": cache ?? NSNull(), "n_output_tokens": output ?? NSNull(),
                      "cost_usd": NSNull()] as [String: Any],
        ]
        files["result.json"] = json(job)
        return files
    }

    /// Harbor's name for how a run ended, where it did not end of itself: its time limit, its limit of turns, a crash,
    /// a harness that did not start, the engine's memory guard, or the infrastructure. Nil for a run that ended of itself.
    static func exceptionType(_ run: BenchRun) -> String? {
        switch run.outcome {
        case .infra: return "InfrastructureError"
        case .unstarted: return "AgentStartError"
        case .crashed: return run.limit == "turns" ? "AgentTurnLimitError" : "NonZeroAgentExitCodeError"
        case .memory: return "EngineMemoryGuardError"
        case .timeout: return "AgentTimeoutError"
        case .passed, .failed:
            return run.limit == "time" ? "AgentTimeoutError" : run.limit == "turns" ? "AgentTurnLimitError" : nil
        }
    }

    /// Each cell's run that stands for it: the last that counts, else the last setup problem. In the order they ran.
    static func finals(_ result: BenchResult) -> [BenchRun] {
        var last: [String: BenchRun] = [:], order: [String] = []
        for run in result.runs {
            let cell = result.cell(of: run)
            if last[cell] == nil { order.append(cell) }
            if run.outcome.counts || last[cell].map({ !$0.outcome.counts }) ?? true { last[cell] = run }
        }
        return order.compactMap { last[$0] }
    }

    // MARK: SWE-bench

    /// A report of SWE-bench's shape (`swebench/harness/reporting.py`) for each harness on each model and each repeat:
    /// its tasks resolved, unresolved, with an error, and with an empty patch, the run that changed nothing, as their
    /// lists of ids and counts. Errors are runs the infrastructure failed, and stay in the total, as SWE-bench keeps
    /// them; they are also among the infrastructure's failures, with the reason.
    static func swebench(_ result: BenchResult) -> Data {
        let cells = Dictionary(finals(result).map { (result.cell(of: $0), $0) }, uniquingKeysWith: { $1 })
        let skipped = Set(result.skipped.map(\.task))
        var harnesses: [String: Any] = [:]
        for model in result.models {
            for harness in result.harnesses {
                var repeats: [[String: Any]] = []
                for number in 1 ... result.mostRepeats {
                    let tasks = result.suite.tasks.filter { result.repeats(of: $0) >= number }
                    var resolved: [String] = [], unresolved: [String] = [], errors: [String] = [], empty: [String] = []
                    var incomplete: [String] = [], submitted: [String] = [], reasons: [String: String] = [:]
                    for task in tasks {
                        guard !skipped.contains(task), let run = cells["\(model)|\(task)/\(harness.id)/\(number)"] else {
                            incomplete.append(task)
                            continue
                        }
                        submitted.append(task)
                        if !run.outcome.counts {
                            errors.append(task)
                            reasons[task] = run.error ?? run.outcome.title
                        } else if run.outcome == .passed {
                            resolved.append(task)
                        } else if (run.diff?.files ?? (run.outcome == .unstarted ? 0 : nil)) == 0 {
                            empty.append(task)
                        } else if run.verdict.total == nil {
                            errors.append(task)
                        } else {
                            unresolved.append(task)
                        }
                    }
                    let infra = errors.filter { reasons[$0] != nil }
                    let completed = resolved + unresolved
                    repeats.append([
                        "repeat": number, "schema_version": 2,
                        "total_instances": tasks.count, "submitted_instances": submitted.count, "completed_instances": completed.count,
                        "resolved_instances": resolved.count, "unresolved_instances": unresolved.count,
                        "infra_failure_instances": infra.count, "ambiguous_failure_instances": 0, "empty_patch_instances": empty.count,
                        "error_instances": errors.count, "completed_ids": completed.sorted(), "incomplete_ids": incomplete.sorted(),
                        "empty_patch_ids": empty.sorted(), "submitted_ids": submitted.sorted(), "resolved_ids": resolved.sorted(),
                        "unresolved_ids": unresolved.sorted(), "infra_failure_ids": infra.sorted(), "ambiguous_failure_ids": [String](),
                        "failure_reasons": reasons, "error_ids": errors.sorted(),
                    ])
                }
                let version = harness.version.map { $0 as Any } ?? NSNull()
                harnesses["\(harness.id)__\(model)"] = ["harness": harness.id, "harness_version": version, "model_name_or_path": model,
                                                        "repeats": repeats] as [String: Any]
            }
        }
        let report: [String: Any] = [
            "schema_version": 2, "run_id": result.id, "dataset": "shellstar-\(result.suite.id)@\(result.suite.version)",
            "tier": result.suite.tier?.rawValue ?? NSNull(), "suite_sha256": result.provenance?.suite ?? NSNull(),
            "patience": result.settings.patience, "harnesses": harnesses,
        ]
        return json(report)
    }

    // MARK: Writing

    static func json(_ object: Any) -> Data {
        ((try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data())
            + Data("\n".utf8)
    }
    /// A moment as Harbor writes one: ISO 8601 in UTC, with milliseconds.
    static func stamp(_ date: Date) -> String { date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
    /// A UUID made from a name, the same every time: SHA-256's first 16 bytes, marked as version 5.
    static func uuid(_ name: String) -> String {
        var bytes = Array(SHA256.hash(data: Data(name.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let cuts = [8, 12, 16, 20].map { hex.index(hex.startIndex, offsetBy: $0) }
        return [hex[..<cuts[0]], hex[cuts[0] ..< cuts[1]], hex[cuts[1] ..< cuts[2]], hex[cuts[2] ..< cuts[3]], hex[cuts[3]...]].joined(separator: "-")
    }

    /// Writes an export's files into a folder, making it and the folders in it. Files of the same names are replaced;
    /// nothing else in the folder is touched.
    static func write(_ files: [String: Data], to folder: URL) {
        for (path, data) in files {
            guard BenchSuite.relative(path) else { continue }
            let url = folder.appendingPathComponent(path)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// The files of an export, by their paths in the folder or file the person chooses: one file for each kind but
    /// Harbor's, which is a folder.
    static func files(_ result: BenchResult, as kind: Kind, installed: [String: String] = [:]) -> [String: Data] {
        if result.suite.own { return [:] }
        return switch kind {
        case .harbor: harbor(result).mapValues { Data(nameless(String(decoding: $0, as: UTF8.self)).utf8) }
        case .swebench: ["results.json": Data(text(result, as: kind).utf8)]
        default: ["result." + kind.fileExtension: Data(text(result, as: kind, installed: installed).utf8)]
        }
    }
}
