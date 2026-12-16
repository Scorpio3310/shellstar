import Foundation
import IOKit.ps

/// The Mac a benchmark ran on: results from two Macs are not compared as if they were one.
struct BenchMac: Equatable, Sendable, Codable {
    var chip: String
    var memoryGB: Int
    var macOS: String
    /// "ac" or "battery". Nil when macOS does not say.
    var power: String?
    var lowPower: Bool

    static func current() -> BenchMac {
        func text(_ name: String) -> String? {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var buffer = [UInt8](repeating: 0, count: size)
            guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
            return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
        var memory: UInt64 = 0, size = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &memory, &size, nil, 0)
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return BenchMac(chip: text("machdep.cpu.brand_string") ?? "Mac", memoryGB: Int(memory >> 30),
                        macOS: "\(version.majorVersion).\(version.minorVersion)" + (version.patchVersion > 0 ? ".\(version.patchVersion)" : ""),
                        power: power(), lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
    /// Whether the Mac runs on its adapter or its battery. A Mac without a battery runs on power.
    static func power() -> String? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return nil }
        return source == kIOPSBatteryPowerValue ? "battery" : "ac"
    }
}

/// The engine and the model a benchmark ran on.
struct BenchSetup: Equatable, Sendable, Codable {
    /// One model of a benchmark that ran on several.
    struct Model: Equatable, Sendable, Codable {
        var id: String
        var window: Int?
        var sizeBytes: Int?
    }

    var engine: String
    var version: String?
    /// The model, or the first of `models`.
    var model: String
    var window: Int?
    var sizeBytes: Int?
    var unloadedOthers: Bool
    /// The figures this engine does not give, so that the window says so rather than showing nothing.
    var missing: [String] = []
    /// Every model it ran on, in order, where it ran on more than one. Nil in a result of schema 1, which ran on `model`.
    var models: [Model]?
}

/// One harness as it ran: its version, the words it was given, and its warm-up.
struct BenchHarnessRecord: Equatable, Sendable, Codable {
    var id: String
    var name: String
    var version: String?
    /// Its words, with the instruction as `<prompt>`.
    var args: [String]
    /// Its warm-up on the result's first model.
    var coldStart: BenchColdStart?
    /// Its warm-up on each model, by the model's id, where the result ran on more than one. Nil in a result of one
    /// model, whose warm-up is `coldStart`.
    var coldStarts: [String: BenchColdStart]?
}

/// A task left out of a run, and why: "Needs Node.js".
struct BenchSkip: Equatable, Sendable, Codable {
    var task: String
    var reason: String
}

/// A whole benchmark: what ran, where, and every run's figures. Written after every run, so that a crash or a quit
/// can go on at the next one. Figures that were not given are nil, never 0.
struct BenchResult: Equatable, Sendable, Codable, Identifiable {
    enum State: String, Equatable, Sendable, Codable { case running, paused, stopped, finished, failed }
    struct Suite: Equatable, Sendable, Codable {
        var id: String
        var version: Int
        var title: String
        var tasks: [String]
        /// The tier it ran, where the suite has tiers: `tasks` are that tier's. Nil for a suite without tiers.
        var tier: BenchTask.Tier? = nil
        /// True when the suite's tasks were still being checked against real models (`"preview"` in its suite.json).
        /// Nil in a result from before it was recorded: `isPreview` then asks the suites on this Mac.
        var preview: Bool? = nil

        /// The suite of before, kept for one release as Classic so that its results stay comparable.
        static let classic = "core"
        /// What the window calls it: the tier it ran, or Classic for the suite of before, whose Quick was three of
        /// its tasks.
        var label: String {
            if let tier { return tier.title }
            if id == Self.classic { return title == "Quick" ? "Classic Quick" : "Classic" }
            return title
        }
        /// Whether its results are a first look. `installed` maps `preview:<id>` to the version of a suite on this Mac
        /// that is still a preview, for results that did not record it.
        func isPreview(installed: [String: String] = [:]) -> Bool {
            preview ?? (installed["preview:" + id] == String(version))
        }
    }
    struct Settings: Equatable, Sendable, Codable {
        var repeats: Int
        var patience: Double
        var order = "rotated"
        var maxTurns: Int
        var keeping = BenchSandbox.Keeping.week
        /// The close calls, run `BenchPlan.closeCallRepeats` more times than `repeats` once the rest was done: the tasks
        /// where the harnesses disagreed or a run solved part. Nil until Repeat the Close Calls.
        var closeCalls: [String]? = nil
    }

    /// 2 since runs say their model and the hidden tests their groups. A result of schema 1 reads as one of schema 2
    /// whose new fields are all nil.
    var schema = 2
    var id: String
    var started: Date
    var finished: Date?
    var state = State.running
    /// What stopped it, when something did.
    var problem: String?
    var mac: BenchMac
    var setup: BenchSetup
    var suite: Suite
    var settings: Settings
    var harnesses: [BenchHarnessRecord]
    var skipped: [BenchSkip] = []
    var runs: [BenchRun] = []
    /// Whether the Mac got hot enough to slow down during it.
    var hot = false

    /// "2026-12-14T21-03-11Z-7f3a": sortable, and a file's name.
    static func identifier(_ date: Date = Date()) -> String {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime]
        return format.string(from: date).replacingOccurrences(of: ":", with: "-") + "-" + String(BenchTask.nonce().prefix(4))
    }

    /// The runs that count: setup problems are left out, and a cell run again after one counts once.
    var counted: [BenchRun] { runs.filter(\.outcome.counts) }
    func runs(of harness: String) -> [BenchRun] { counted.filter { $0.harness == harness } }
    func name(of harness: String) -> String { harnesses.first { $0.id == harness }?.name ?? Harness.named(harness).name }
    /// The model a run ran on: its own, or in a result of schema 1 the result's.
    func model(of run: BenchRun) -> String { run.model ?? setup.model }
    /// The models it ran on, in their order. A result of one model, schema 1's too, has that one.
    var models: [String] {
        guard let models = setup.models, !models.isEmpty else { return [setup.model] }
        return models.map(\.id)
    }
    /// Whether it ran on several models: harnesses as rows and models as columns.
    var matrix: Bool { models.count > 1 }
    /// The runs of one harness on one model that count. A nil model is every model.
    func runs(of harness: String, model: String?) -> [BenchRun] {
        counted.filter { $0.harness == harness && (model == nil || self.model(of: $0) == model) }
    }
    /// A run's cell with its model: the same task, harness and repeat on two models are two cells, though a run's
    /// own `id` is the same.
    func cell(of run: BenchRun) -> String { model(of: run) + "|" + run.id }
    /// How many times a task runs with each harness on each model: the close calls run twice more.
    func repeats(of task: String) -> Int {
        max(settings.repeats, 1) + (settings.closeCalls?.contains(task) == true ? BenchPlan.closeCallRepeats : 0)
    }
    /// The most times a task ran: the repeats, or more where the close calls were run again.
    var mostRepeats: Int { suite.tasks.map(repeats(of:)).max() ?? max(settings.repeats, 1) }
    /// A harness's warm-up on a model.
    func coldStart(of harness: String, model: String) -> BenchColdStart? {
        guard let record = harnesses.first(where: { $0.id == harness }) else { return nil }
        return record.coldStarts?[model] ?? (model == setup.model ? record.coldStart : nil)
    }
    /// Every cell, as many as were planned.
    var planned: Int { suite.tasks.map(repeats(of:)).reduce(0, +) * harnesses.count * models.count }
    /// The cells it can run: those of the tasks this Mac did not leave out.
    var runnable: Int {
        let left = Set(skipped.map(\.task))
        return suite.tasks.filter { !left.contains($0) }.map(repeats(of:)).reduce(0, +) * harnesses.count * models.count
    }
    var done: Int { Set(counted.map(cell(of:))).count }
}

// MARK: The store

/// Results live in Shellstar's settings folder, one small private file each. Their logs and copies stay in Caches.
struct BenchArchive: Sendable {
    let folder: URL
    init(_ store: Store = Store()) { folder = store.dir.appendingPathComponent("benchmark/results") }
    init(folder: URL) { self.folder = folder }

    func file(_ id: String) -> URL { folder.appendingPathComponent(id + ".json") }

    /// Dates as ISO 8601 with milliseconds: a result reads back as it was written.
    private static let precise = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(precise.format(date))
        }
        return encoder
    }()
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer(), text = try container.decode(String.self)
            if let date = (try? precise.parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text)) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a date: \(text)")
        }
        return decoder
    }()

    func save(_ result: BenchResult) throws {
        guard Self.valid(result.id) else { throw BenchSuite.Fault.invalid("\(result.id) is not a result's name.") }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = file(result.id)
        try Self.encoder.encode(result).write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    /// Letters, digits and dashes: a name that cannot leave the folder.
    static func valid(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 80 && id.unicodeScalars.allSatisfy { ("a" ... "z").contains($0) || ("A" ... "Z").contains($0) || ("0" ... "9").contains($0) || $0 == "-" }
    }
    func load(_ id: String) -> BenchResult? {
        guard Self.valid(id), let data = try? Data(contentsOf: file(id)) else { return nil }
        return try? Self.decoder.decode(BenchResult.self, from: data)
    }
    /// Every result that reads, the newest first. A file that does not read is passed over.
    func all() -> [BenchResult] {
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.compactMap { load(String($0.dropLast(5))) }.sorted { $0.started > $1.started }
    }
    func delete(_ id: String) {
        guard Self.valid(id) else { return }
        try? fm.removeItem(at: file(id))
    }
}

// MARK: Statistics

enum BenchStats {
    /// The Wilson 95% interval of a success rate: honest at small counts, where ±√(p(1−p)/n) is not.
    static func wilson(_ successes: Int, of total: Int, z: Double = 1.96) -> (low: Double, high: Double)? {
        guard total > 0, successes >= 0, successes <= total else { return nil }
        let n = Double(total), p = Double(successes) / n, z2 = z * z
        let centre = (p + z2 / (2 * n)) / (1 + z2 / n)
        let spread = z * ((p * (1 - p) / n + z2 / (4 * n * n)).squareRoot()) / (1 + z2 / n)
        return (max(0, centre - spread), min(1, centre + spread))
    }
    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted(), middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
    /// The two-sided exact sign test: how likely a split at least this uneven is, if both were as good.
    static func signTest(_ wins: Int, _ losses: Int) -> Double {
        let n = wins + losses
        guard n > 0 else { return 1 }
        let k = min(wins, losses)
        var tail = 0.0, choose = 1.0
        for i in 0 ... k {
            if i > 0 { choose = choose * Double(n - i + 1) / Double(i) }
            tail += choose
        }
        return min(1, 2 * tail / pow(2, Double(n)))
    }

    /// How sure a difference is: a tie unless the paired runs say otherwise. With one repeat, a gap of fewer than three
    /// tasks is never called, nor any gap in fewer than `fewestPairs` paired runs.
    enum Confidence: String, Equatable, Sendable, Codable { case tie, likely, clear }
    struct Comparison: Equatable, Sendable {
        /// Two harnesses, or two models.
        var a: String
        var b: String
        /// Pairs of the same task and repeat where one passed and the other did not.
        var wins: Int
        var losses: Int
        var p: Double
        var confidence: Confidence
        /// Every pair of the same task and repeat that both ran.
        var pairs = 0
    }
    /// The fewest paired runs in which an exact sign test can say p < 0.05: six, all won by one side. In fewer, as
    /// Quick's four tasks run once, no gap in success can be called, however it falls.
    static let fewestPairs = 6

    static func confidence(wins: Int, losses: Int, pairs: Int, repeated: Bool) -> Confidence {
        let p = signTest(wins, losses), gap = abs(wins - losses)
        guard pairs >= fewestPairs, gap >= 3 || repeated else { return .tie }
        if p < 0.05 { return .clear }
        return p <= 0.25 && gap >= 2 ? .likely : .tie
    }
    /// Two harnesses, task by task and repeat by repeat on the same model. A nil model pairs the runs of every model,
    /// each with the other harness's run on its own model.
    static func compare(_ a: String, _ b: String, in result: BenchResult, model: String? = nil) -> Comparison {
        func pair(_ run: BenchRun) -> String { "\(result.model(of: run))|\(run.task)/\(run.repeat)" }
        return paired(a, b, result.runs(of: a, model: model), result.runs(of: b, model: model), key: pair, in: result)
    }
    /// Two models with one harness, task by task and repeat by repeat: what the same harness made of each.
    static func compareModels(_ a: String, _ b: String, harness: String, in result: BenchResult) -> Comparison {
        paired(a, b, result.runs(of: harness, model: a), result.runs(of: harness, model: b), key: { "\($0.task)/\($0.repeat)" }, in: result)
    }
    private static func paired(_ a: String, _ b: String, _ mine: [BenchRun], _ theirs: [BenchRun], key: (BenchRun) -> String,
                               in result: BenchResult) -> Comparison {
        var wins = 0, losses = 0, pairs = 0
        let other = Dictionary(theirs.map { (key($0), $0) }, uniquingKeysWith: { $1 })
        for run in mine {
            guard let match = other[key(run)] else { continue }
            pairs += 1
            if run.outcome == .passed && match.outcome != .passed { wins += 1 }
            if run.outcome != .passed && match.outcome == .passed { losses += 1 }
        }
        let repeated = result.settings.repeats > 1 || result.settings.closeCalls != nil
        return Comparison(a: a, b: b, wins: wins, losses: losses, p: signTest(wins, losses),
                          confidence: confidence(wins: wins, losses: losses, pairs: pairs, repeated: repeated), pairs: pairs)
    }

    /// pass^k: of the tasks that ran k times, those solved every one of their first k times.
    struct PassAll: Equatable, Sendable {
        var solved: Int
        var tasks: Int
        var k: Int
    }
    /// pass^k of one harness's runs on one model. Nil when no task ran k times.
    static func passAll(_ runs: [BenchRun], k: Int = 3) -> PassAll? {
        var solved = 0, tasks = 0
        for (_, list) in Dictionary(grouping: runs, by: \.task) {
            let first = list.filter { $0.repeat <= k }
            guard Set(first.map(\.repeat)).count == k else { continue }
            tasks += 1
            if first.allSatisfy({ $0.outcome == .passed }) { solved += 1 }
        }
        return tasks > 0 ? PassAll(solved: solved, tasks: tasks, k: k) : nil
    }

    /// Whether a run that did not pass solved part of what was asked: some of the target group's tests, or, where the
    /// tests have no groups, some of them.
    static func partial(_ run: BenchRun) -> Bool {
        guard run.outcome != .passed else { return false }
        if let target = run.verdict.group("target") { return target.tests > 0 && target.tests < target.total }
        guard let score = run.score else { return false }
        return score > 0 && score < 1
    }
    /// The close calls: tasks where, on one model, one harness passed and another did not, where one harness passed
    /// on one model and not on another, or where a run solved part. A task that every harness solved, or none did,
    /// adds nothing to a comparison, so running it again buys little. In the suite's order.
    static func closeCalls(_ result: BenchResult) -> [String] {
        let left = Set(result.skipped.map(\.task))
        return result.suite.tasks.filter { task in
            guard !left.contains(task) else { return false }
            let runs = result.counted.filter { $0.task == task }
            if runs.contains(where: partial) { return true }
            func split(_ groups: [String: [BenchRun]]) -> Bool {
                groups.values.contains { group in
                    let passed = group.contains { $0.outcome == .passed }, failed = group.contains { $0.outcome != .passed }
                    return passed && failed
                }
            }
            return split(Dictionary(grouping: runs) { result.model(of: $0) + "|\($0.repeat)" })
                || split(Dictionary(grouping: runs) { $0.harness + "|\($0.repeat)" })
        }
    }

    /// Why a run did not pass, in the words a person choosing a harness uses. In the order they are told.
    enum Failure: String, CaseIterable, Sendable {
        case crashed = "crashed"
        case limit = "out of time or turns"
        case memory = "stopped by the memory guard"
        case broke = "broke what worked"
        case gaveUp = "changed nothing"
        case tools = "tool errors"
        case wrong = "wrong fix"
    }
    /// A run's reason for not passing, the first that fits. Nil for a run that passed or never reached the model.
    static func failure(_ run: BenchRun) -> Failure? {
        switch run.outcome {
        case .passed, .infra: return nil
        case .crashed: return .crashed
        case .timeout: return .limit
        case .memory: return .memory
        default: break
        }
        if run.limit != nil { return .limit }
        if let broke = run.regression, broke > 0 { return .broke }
        if let diff = run.diff, diff.files == 0 { return .gaveUp }
        if run.tools.invalid + run.tools.editFailed >= 3 { return .tools }
        return .wrong
    }
    /// The reasons of the runs that did not pass, most first: "3 wrong fix, 1 out of time or turns".
    static func failures(_ runs: [BenchRun]) -> [(Failure, Int)] {
        let counts = Dictionary(grouping: runs.compactMap(failure), by: { $0 }).mapValues(\.count)
        let found = Failure.allCases.enumerated().compactMap { index, reason in counts[reason].map { (index, reason, $0) } }
        return found.sorted { ($0.2, -$0.0) > ($1.2, -$1.0) }.map { ($0.1, $0.2) }
    }

    /// The pairs that no other beats at both: none solved more in less time per solved task. Pairs that solved
    /// nothing are on it only when none solved anything.
    static func front(_ rows: [BenchSummary]) -> [BenchSummary] {
        let tried = rows.filter { $0.total > 0 }
        let solving = tried.filter { $0.passed > 0 }
        guard !solving.isEmpty else { return [] }
        return solving.filter { row in
            !solving.contains { other in
                other.id != row.id && (other.rate ?? 0) >= (row.rate ?? 0) && (other.perSolved ?? .infinity) <= (row.perSolved ?? .infinity)
                    && ((other.rate ?? 0) > (row.rate ?? 0) || (other.perSolved ?? .infinity) < (row.perSolved ?? .infinity))
            }
        }
        .sorted { ($0.rate ?? 0, -($0.perSolved ?? .infinity)) > ($1.rate ?? 0, -($1.perSolved ?? .infinity)) }
    }
}

/// One harness's row of the summary table: on one model, or on every model of the result.
struct BenchSummary: Equatable, Sendable, Identifiable {
    var harness: String
    var name: String
    /// The model of a row of one of a result's several models. Nil for a result of one model, and for a row of every model.
    var model: String? = nil
    var passed = 0
    /// Runs that count: every outcome but setup problems.
    var total = 0
    var interval: (low: Double, high: Double)? { BenchStats.wilson(passed, of: total) }
    /// Seconds per task, over passed runs and over all that did not time out.
    var medianPassed: Double?
    var medianAll: Double?
    /// Per task, from the engine's count where it gives one.
    var prompt: Double?
    var cached: Double?
    var completion: Double?
    var requests: Double?
    /// Per task, from the harness's own stream.
    var invalid: Double?
    var editFailed: Double?
    var retries = 0
    var timeouts = 0
    var crashes = 0
    var memoryErrors = 0
    var setup = 0
    var turnLimits = 0
    var contended = 0
    var editedTests = 0
    var coldStart: BenchColdStart?
    var modelPeak: Int?
    var macPeak: Int?
    var pressure = "normal"
    /// Runs in which the Mac's memory pressure was above normal.
    var pressed = 0
    var largestPrompt: Int?
    var firstPrompt: Int?
    var score: Double?

    // What a person choosing a harness feels: time and tokens per task solved, what it broke, how it used the tests.
    /// Seconds of every run that counts, solved or not.
    var wall = 0.0
    /// Prompt and completion tokens of every run, from the engine's count. Nil where a run lacks it.
    var tokens: Double?
    /// Runs whose hidden tests say whether they broke what worked; of those, the runs that did, the tests they broke in
    /// all, and the runs after which no hidden test passed: the code no longer loaded or compiled.
    var measured = 0
    var regressions = 0
    var brokenTests = 0
    var brokeBuild = 0
    /// Runs whose use of the visible tests is known; of those, the runs that ran them, that ended with them green, and
    /// that said they were done while they were red.
    var testKnown = 0
    var tested = 0
    var green = 0
    var doneWhileRed = 0
    /// The harness and what it started, at their peak.
    var harnessPeak: Int?
    var elided = 0
    var loops = 0
    var compactions = 0
    /// pass^3, where tasks ran three times.
    var passAll: BenchStats.PassAll?
    /// Why the runs that did not pass failed, most first: "3 wrong fix, 1 out of time or turns". Empty when all passed.
    var failed = ""

    var id: String { model.map { $0 + "|" + harness } ?? harness }
    var rate: Double? { total > 0 ? Double(passed) / Double(total) : nil }
    /// Seconds per task solved, counting the time of the runs that failed: success against speed in one figure, as a
    /// person who tries again feels it. Nil when it solved nothing.
    var perSolved: Double? { passed > 0 ? wall / Double(passed) : nil }
    var tokensPerSolved: Double? { passed > 0 ? tokens.map { $0 / Double(passed) } : nil }

    /// A row per harness; for a result of several models, a row per model and harness, model by model. With a model
    /// given, that model's rows.
    static func make(_ result: BenchResult, model: String? = nil) -> [BenchSummary] {
        if model == nil, result.matrix { return result.models.flatMap { make(result, model: $0) } }
        return rows(result, model: model)
    }
    /// A row per harness over every model, for what a harness does whatever the model: its habits.
    static func pooled(_ result: BenchResult) -> [BenchSummary] { rows(result, model: nil) }

    private static func rows(_ result: BenchResult, model: String?) -> [BenchSummary] {
        result.harnesses.map { harness in
            let runs = result.runs(of: harness.id, model: model)
            let all = result.runs.filter { $0.harness == harness.id && (model == nil || result.model(of: $0) == model) }
            var row = BenchSummary(harness: harness.id, name: harness.name, model: model)
            row.total = runs.count
            row.passed = runs.filter { $0.outcome == .passed }.count
            row.medianPassed = BenchStats.median(runs.filter { $0.outcome == .passed }.map(\.wall))
            row.medianAll = BenchStats.median(runs.filter { $0.outcome != .timeout }.map(\.wall))
            func perTask(_ value: (BenchRun) -> Int?) -> Double? {
                let values = runs.compactMap(value)
                return values.count == runs.count && !values.isEmpty ? BenchStats.median(values.map(Double.init)) : nil
            }
            row.prompt = perTask { $0.server?.prompt }
            row.cached = perTask { $0.server?.cached }
            row.completion = perTask { $0.server?.completion }
            row.requests = perTask { $0.server?.requests }
            if !runs.isEmpty {
                row.invalid = Double(runs.map(\.tools.invalid).reduce(0, +)) / Double(runs.count)
                row.editFailed = Double(runs.map(\.tools.editFailed).reduce(0, +)) / Double(runs.count)
                row.score = runs.compactMap(\.score).isEmpty ? nil : runs.compactMap(\.score).reduce(0, +) / Double(runs.compactMap(\.score).count)
            }
            row.retries = runs.map(\.retries).reduce(0, +)
            row.timeouts = runs.filter { $0.outcome == .timeout }.count
            row.crashes = runs.filter { $0.outcome == .crashed }.count
            row.memoryErrors = runs.filter { $0.outcome == .memory }.count
            row.setup = all.filter { $0.outcome == .infra }.count
            row.turnLimits = runs.filter { $0.limit == "turns" }.count
            row.contended = runs.filter(\.contended).count
            row.editedTests = runs.filter(\.verdict.editedTests).count
            row.coldStart = result.coldStart(of: harness.id, model: model ?? result.setup.model)
            row.modelPeak = runs.compactMap(\.memory.modelPeak).max()
            row.macPeak = runs.compactMap(\.memory.macPeak).max()
            let levels = ["normal", "warning", "critical"]
            row.pressure = runs.map(\.memory.pressure).max { (levels.firstIndex(of: $0) ?? 0) < (levels.firstIndex(of: $1) ?? 0) } ?? "normal"
            row.pressed = runs.filter { $0.memory.pressure != "normal" }.count
            row.largestPrompt = runs.compactMap(\.largestPrompt).max()
            row.firstPrompt = row.coldStart?.promptTokens ?? BenchStats.median(runs.compactMap(\.firstPrompt).map(Double.init)).map { Int($0) }

            row.wall = runs.map(\.wall).reduce(0, +)
            let served = runs.compactMap(\.server)
            row.tokens = !runs.isEmpty && served.count == runs.count ? Double(served.map { $0.prompt + $0.completion }.reduce(0, +)) : nil
            let measured = runs.filter { $0.regression != nil }, broke = measured.filter { ($0.regression ?? 0) > 0 }
            row.measured = measured.count
            row.regressions = broke.count
            row.brokenTests = broke.compactMap(\.regression).reduce(0, +)
            row.brokeBuild = broke.filter { $0.verdict.tests == 0 }.count
            let uses = runs.compactMap(\.testUse)
            row.testKnown = uses.count
            row.tested = uses.filter { $0.runs > 0 }.count
            row.green = uses.filter { $0.endedGreen == true }.count
            row.doneWhileRed = uses.filter(\.doneWhileRed).count
            row.harnessPeak = runs.compactMap(\.memory.harnessPeak).max()
            row.elided = runs.compactMap(\.elided).reduce(0, +)
            row.loops = runs.compactMap(\.loops).reduce(0, +)
            row.compactions = runs.map(\.compactions).reduce(0, +)
            row.failed = BenchStats.failures(runs).map { "\($0.1) \($0.0.rawValue)" }.joined(separator: ", ")
            // pass^k is of one model's runs: a task's repeats on two models are not one task's.
            if model != nil || !result.matrix { row.passAll = BenchStats.passAll(runs) }
            return row
        }
    }
}

// MARK: Words

enum BenchFormat {
    /// "3 min 10 s", "42 s", "1 h 05 min".
    static func duration(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "–" }
        let whole = Int(seconds.rounded())
        if whole < 60 { return "\(whole) s" }
        if whole < 3600 { return "\(whole / 60) min" + (whole % 60 == 0 ? "" : " \(whole % 60) s") }
        return "\(whole / 3600) h " + String(format: "%02d min", (whole % 3600) / 60)
    }
    /// "18.6K", "412K", "1.2M", "950".
    static func tokens(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "–" }
        if value >= 1_000_000 { return String(format: "%.1fM", value / 1_000_000) }
        if value >= 10_000 { return String(format: "%.0fK", value / 1000) }
        if value >= 1000 { return String(format: "%.1fK", value / 1000) }
        return String(Int(value.rounded()))
    }
    static func tokens(_ value: Int?) -> String { tokens(value.map(Double.init)) }
    /// "21.5 GB", in the units of the disk, as Finder says sizes.
    static func bytes(_ value: Int?) -> String {
        guard let value else { return "–" }
        let gigabytes = Double(value) / 1_000_000_000
        return gigabytes >= 1 ? String(format: "%.1f GB", gigabytes) : String(format: "%.0f MB", Double(value) / 1_000_000)
    }
    /// "11.8 GB", in the units of memory, as Activity Monitor says it and the Mac's "12 GB" means.
    static func memory(_ value: Int?) -> String {
        guard let value else { return "–" }
        let gigabytes = Double(value) / 1_073_741_824
        return gigabytes >= 1 ? String(format: "%.1f GB", gigabytes) : String(format: "%.0f MB", Double(value) / 1_048_576)
    }
    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated)) }
    /// Runs that broke tests which passed before, of the runs that could tell: "None", "2 of 8", "–".
    static func broke(_ row: BenchSummary) -> String {
        guard row.measured > 0 else { return "–" }
        return row.regressions == 0 ? "None" : "\(row.regressions) of \(row.measured)"
    }
    /// Runs that ran the visible tests, of the runs that could tell, and of those how many ended with them green:
    /// "3/4 · 2 green", "Never", "–".
    static func tested(_ row: BenchSummary) -> String {
        guard row.testKnown > 0 else { return "–" }
        return row.tested == 0 ? "Never" : "\(row.tested)/\(row.testKnown) · \(row.green) green"
    }
    /// The models of a result in a few words: one, "A and B", or "A and 2 more".
    static func models(_ models: [String]) -> String {
        models.count <= 2 ? BenchAdvisor.list(models) : models[0] + " and \(models.count - 1) more"
    }
}

// MARK: Export

enum BenchExport {
    enum Kind: String, CaseIterable, Sendable { case csv, json, markdown
        var fileExtension: String { self == .markdown ? "md" : rawValue }
        var title: String { self == .csv ? "CSV" : self == .json ? "JSON" : "Markdown" }
    }

    /// `installed` as the window has it, so that a result that did not record whether its suite was a preview is
    /// marked as the window marks it.
    static func text(_ result: BenchResult, as kind: Kind, installed: [String: String] = [:]) -> String {
        switch kind {
        case .csv: csv(result)
        case .json: String(decoding: (try? BenchArchive.encoder.encode(result)) ?? Data(), as: UTF8.self)
        case .markdown: markdown(result, installed: installed)
        }
    }

    /// One row per run, then a summary per harness. Unknown figures are empty, not 0.
    static func csv(_ result: BenchResult) -> String {
        func field(_ value: Any?) -> String {
            guard let value else { return "" }
            let text = "\(value)"
            return text.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
        }
        func number(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "" }
        var lines = [["task", "harness", "repeat", "order", "outcome", "score", "tests_passed", "tests_total", "edited_tests", "wall_s",
                      "first_reply_s", "prefill_s", "generation_s", "server_requests", "server_prompt", "server_cached", "server_completion",
                      "reported_calls", "reported_input", "reported_cache_read", "reported_output", "first_prompt", "largest_prompt",
                      "tool_calls", "tool_invalid", "edit_failed", "command_failed", "denied", "retries", "compactions", "turns", "stop",
                      "limit", "model_peak_bytes", "harness_peak_bytes", "mac_peak_bytes", "pressure", "swap_growth_bytes", "thermal",
                      "contended", "files_changed", "lines_added", "lines_removed", "error",
                      "model", "target_passed", "target_total", "keep_passed", "keep_total", "regression", "test_runs", "ended_green",
                      "done_while_red", "elided", "loops", "solved_at_s"].joined(separator: ",")]
        for run in result.runs {
            let target = run.verdict.group("target"), keep = run.verdict.group("keep")
            let cells: [Any?] = [run.task, run.harness, run.repeat, run.order, run.outcome.rawValue, run.score.map { String(format: "%.3f", $0) },
                                 run.verdict.tests, run.verdict.total, run.verdict.editedTests, number(run.wall), number(run.firstReply),
                                 number(run.server?.prefill), number(run.server?.generation), run.server?.requests, run.server?.prompt,
                                 run.server?.cached, run.server?.completion, run.reported.calls, run.reported.input, run.reported.cacheRead,
                                 run.reported.output, run.firstPrompt, run.largestPrompt, run.tools.calls, run.tools.invalid,
                                 run.tools.editFailed, run.tools.commandFailed, run.tools.denied, run.retries, run.compactions, run.turns,
                                 run.stop, run.limit, run.memory.modelPeak, run.memory.harnessPeak, run.memory.macPeak, run.memory.pressure,
                                 run.memory.swapGrowth, run.thermal, run.contended, run.diff?.files, run.diff?.added, run.diff?.removed, run.error,
                                 result.model(of: run), target?.tests, target?.total, keep?.tests, keep?.total, run.regression,
                                 run.testUse?.runs, run.testUse?.endedGreen, run.testUse?.doneWhileRed, run.elided, run.loops,
                                 number(run.solvedAt)]
            lines.append(cells.map(field).joined(separator: ","))
        }
        lines.append("")
        lines.append(["harness", "version", "passed", "runs", "rate", "wilson_low", "wilson_high", "median_s_passed", "median_s_all",
                      "prompt_per_task", "cached_per_task", "completion_per_task", "requests_per_task", "invalid_per_task",
                      "edit_failed_per_task", "retries", "timeouts", "crashes", "memory", "setup", "cold_start_s",
                      "cold_start_prompt", "model_peak_bytes", "mac_peak_bytes", "pressure",
                      "model", "s_per_solved", "tokens_per_solved", "runs_with_regressions", "tests_broken", "broke_build",
                      "runs_tests_known", "ran_tests", "ended_green", "done_while_red", "harness_peak_bytes", "pass_k", "pass_k_solved",
                      "pass_k_tasks"].joined(separator: ","))
        for row in BenchSummary.make(result) {
            let version = result.harnesses.first { $0.id == row.harness }?.version
            let cells: [Any?] = [row.harness, version, row.passed, row.total, number(row.rate), number(row.interval?.low),
                                 number(row.interval?.high), number(row.medianPassed), number(row.medianAll), number(row.prompt),
                                 number(row.cached), number(row.completion), number(row.requests), number(row.invalid),
                                 number(row.editFailed), row.retries, row.timeouts, row.crashes, row.memoryErrors, row.setup,
                                 number(row.coldStart?.seconds), row.coldStart?.promptTokens, row.modelPeak, row.macPeak, row.pressure,
                                 row.model ?? result.setup.model, number(row.perSolved), number(row.tokensPerSolved),
                                 row.measured > 0 ? row.regressions : nil, row.measured > 0 ? row.brokenTests : nil,
                                 row.measured > 0 ? row.brokeBuild : nil, row.testKnown, row.testKnown > 0 ? row.tested : nil,
                                 row.testKnown > 0 ? row.green : nil, row.testKnown > 0 ? row.doneWhileRed : nil, row.harnessPeak,
                                 row.passAll?.k, row.passAll?.solved, row.passAll?.tasks]
            lines.append(cells.map(field).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The summary table, and the Mac, the models and the versions: ready for an issue or a post. A result of several
    /// models has the matrix first, then a table for each model.
    static func markdown(_ result: BenchResult, installed: [String: String] = [:]) -> String {
        let models = result.models
        var text = "# Harness Benchmark: \(BenchAdvisor.list(models))\n\n"
        text += "- Mac: \(result.mac.chip), \(result.mac.memoryGB) GB, macOS \(result.mac.macOS)"
            + (result.mac.power == "battery" ? ", on battery" : "") + (result.mac.lowPower ? ", Low Power Mode" : "") + "\n"
        if result.matrix {
            let each = (result.setup.models ?? []).map { $0.id + ($0.window.map { " (\(Catalog.size($0)) context)" } ?? "") }
            text += "- Engine: \(result.setup.engine)" + (result.setup.version.map { " (\($0))" } ?? "")
                + ", models " + BenchAdvisor.list(each) + ", each loaded in its turn\n"
        } else {
            text += "- Engine: \(result.setup.engine)" + (result.setup.version.map { " (\($0))" } ?? "")
                + ", model \(result.setup.model)" + (result.setup.window.map { ", \(Catalog.size($0)) context" } ?? "") + "\n"
        }
        text += "- Suite: \(result.suite.title) v\(result.suite.version)" + (result.suite.tier.map { ", \($0.title) tier" } ?? "")
            + (result.suite.isPreview(installed: installed) ? " (Preview)" : "") + ", \(result.suite.tasks.count) tasks, "
            + "\(result.settings.repeats) \(result.settings.repeats == 1 ? "repeat" : "repeats"), patience \(String(format: "%g", result.settings.patience))×\n"
        if let close = result.settings.closeCalls, !close.isEmpty {
            text += "- Close calls, run \(result.settings.repeats + BenchPlan.closeCallRepeats) times: " + close.joined(separator: ", ") + "\n"
        }
        if result.state != .finished {
            text += "- State: \(result.state.rawValue), \(result.done) of \(result.planned) runs done, so the figures are partial\n"
        }
        text += "- Harnesses: " + result.harnesses.map { $0.name + ($0.version.map { " \($0)" } ?? "") }.joined(separator: ", ") + "\n"
        text += "- Date: \(result.started.formatted(.iso8601.year().month().day()))\n\n"
        if result.matrix {
            text += "| Harness | " + models.joined(separator: " | ") + " |\n"
            text += "| --- |" + String(repeating: " --- |", count: models.count) + "\n"
            for harness in result.harnesses {
                let cells = models.map { model -> String in
                    guard let row = BenchSummary.make(result, model: model).first(where: { $0.harness == harness.id }), row.total > 0 else { return "–" }
                    return "\(row.passed)/\(row.total), \(BenchFormat.duration(row.perSolved)) per solved"
                }
                text += "| \(harness.name) | " + cells.joined(separator: " | ") + " |\n"
            }
            text += "\n"
        }
        for model in result.matrix ? models.map(Optional.some) : [nil] {
            if let model { text += "## \(model)\n\n" }
            text += "| Harness | Passed | 95% interval | Median time (passed) | Time per solved | Tokens per solved | Broke tests | Ran tests | Invalid calls / task | Failed edits / task | Cold start | Peak model memory | Peak harness memory |\n"
            text += "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n"
            for row in BenchSummary.make(result, model: model) {
                let interval = row.interval.map { String(format: "%.0f–%.0f%%", $0.low * 100, $0.high * 100) } ?? "–"
                let cold = row.coldStart?.ok == false ? "failed"
                    : row.coldStart.flatMap(\.seconds).map { BenchFormat.duration($0) + (row.coldStart?.promptTokens.map { ", \(BenchFormat.tokens($0)) tokens" } ?? "") } ?? "–"
                text += "| \(row.name) | \(row.passed)/\(row.total) | \(interval) | \(BenchFormat.duration(row.medianPassed)) | "
                    + "\(BenchFormat.duration(row.perSolved)) | \(BenchFormat.tokens(row.tokensPerSolved)) | \(BenchFormat.broke(row)) | \(BenchFormat.tested(row)) | "
                    + "\(row.invalid.map { String(format: "%.1f", $0) } ?? "–") | \(row.editFailed.map { String(format: "%.1f", $0) } ?? "–") | "
                    + "\(cold) | \(BenchFormat.memory(row.modelPeak)) | \(BenchFormat.memory(row.harnessPeak)) |\n"
            }
            let failed = BenchSummary.make(result, model: model).filter { !$0.failed.isEmpty }
            if !failed.isEmpty { text += "\nWhy runs failed: " + failed.map { "\($0.name), \($0.failed)" }.joined(separator: "; ") + ".\n" }
            text += "\n"
        }
        text.removeLast()
        let advice = BenchAdvisor.advise(result)
        if !advice.isEmpty { text += "\n" + advice.map { "- " + $0.text }.joined(separator: "\n") + "\n" }
        if !result.setup.missing.isEmpty { text += "\n\(result.setup.engine) does not give: " + result.setup.missing.joined(separator: ", ") + ".\n" }
        text += "\nMade with Shellstar's Harness Benchmark. Nothing left the Mac but the requests to the engine.\n"
        return text
    }
}

// MARK: The advisor

/// What the results say, in plain words, by fixed rules over the stored figures. It speaks only where the data
/// supports it, and says how sure it is.
struct BenchAdvice: Equatable, Sendable, Identifiable {
    enum Kind: String, Sendable {
        case best, cost, models, pair, power, repeats, reliability, regressions, tests, crashes, overhead, tools, memory, limits, stale
        /// The kinds that decide, in the order the card shows them before Show All: the winner on each model, what
        /// broke, who ran the tests, the prompt read before each task, and why a gap can't be called.
        static let lead: [Kind] = [.best, .regressions, .tests, .overhead, .power, .crashes]
    }
    var kind: Kind
    /// The whole sentence, naming all it speaks of: for the export, and the card's tooltip.
    var text: String
    var confidence: BenchStats.Confidence?
    /// The harness it recommends, for a button that makes it the project's.
    var harness: String?
    /// The model it is about, in a result of several: the card writes it once, over the items about it.
    var model: String? = nil
    /// The same in one short line, for the card: the model heads the line's group, and the grid and the table
    /// below give the counts.
    var line: String? = nil
    var id: String { kind.rawValue + text }
}

/// Items of the advice card under one heading: a model's, or (`model` nil) those of every model.
struct BenchAdviceGroup: Equatable, Identifiable {
    var model: String?
    var items: [BenchAdvice]
    var id: String { model ?? "" }
}

enum BenchAdvisor {
    /// How many items the card shows before Show All.
    static let leading = 5

    /// The few items that decide, in the order of `Kind.lead`; the first three items when none of them does.
    static func lead(_ advice: [BenchAdvice]) -> [BenchAdvice] {
        let ranked = advice.enumerated().compactMap { index, item in BenchAdvice.Kind.lead.firstIndex(of: item.kind).map { ($0, index, item) } }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }
        return ranked.isEmpty ? Array(advice.prefix(3)) : ranked.prefix(leading).map(\.2)
    }

    /// The card's items under their models, in the models' order, and those of every model last; within a group the
    /// deciding kinds first. Without `all`, only the `lead`.
    static func groups(_ advice: [BenchAdvice], models: [String], all: Bool) -> [BenchAdviceGroup] {
        let lead = Set(self.lead(advice).map(\.id))
        func group(_ item: BenchAdvice) -> Int { item.model.flatMap { models.firstIndex(of: $0) } ?? models.count }
        func rank(_ item: BenchAdvice) -> Int { BenchAdvice.Kind.lead.firstIndex(of: item.kind) ?? BenchAdvice.Kind.lead.count }
        let shown = advice.enumerated().filter { all || lead.contains($0.element.id) }
            .sorted { (group($0.element), rank($0.element), $0.offset) < (group($1.element), rank($1.element), $1.offset) }
        var groups: [BenchAdviceGroup] = []
        for (_, item) in shown {
            let model = item.model.flatMap { models.contains($0) ? $0 : nil }
            if groups.last?.model == model, !groups.isEmpty { groups[groups.count - 1].items.append(item) } else { groups.append(BenchAdviceGroup(model: model, items: [item])) }
        }
        return groups
    }

    /// "the first model", as the grid's columns go, for a line that does not repeat the model's name.
    static func ordinal(_ model: String, in result: BenchResult) -> String {
        let index = result.models.firstIndex(of: model) ?? 0
        let words = ["first", "second", "third", "fourth", "fifth", "sixth"]
        return index < words.count ? "the \(words[index]) model" : "model \(index + 1)"
    }

    /// `installed` gives each harness's version on this Mac now, and the engine's and the suite's, to say what changed.
    /// A result of several models is judged model by model, then model against model for each harness.
    static func advise(_ result: BenchResult, installed: [String: String] = [:]) -> [BenchAdvice] {
        var advice: [BenchAdvice] = []
        // The rows of each model: what a harness made of it. And the rows over every model: a harness's habits.
        let each = result.models.map { model in (model, BenchSummary.make(result, model: result.matrix ? model : nil).filter { $0.total > 0 }) }
        let pooled = BenchSummary.pooled(result).filter { $0.total > 0 }
        for (model, rows) in each {
            if let best = best(result, rows, model: model) { advice.append(best) }
            if !result.matrix, let cost = cost(rows, result) { advice.append(cost) }
        }
        if result.matrix {
            advice += models(result)
            if let pair = pair(result, each.flatMap(\.1)) { advice.append(pair) }
        }
        if let power = power(result) { advice.append(power) }
        advice += repeated(result, each)
        advice += crashes(result, pooled)
        advice += regressions(pooled)
        advice += tests(pooled)
        if let first = each.first, let overhead = overhead(result, first.1, model: result.matrix ? first.0 : nil) { advice.append(overhead) }
        for (model, rows) in each { advice += tools(rows, model: result.matrix ? model : nil) }
        if let memory = memory(result, pooled) { advice.append(memory) }
        advice += limits(result, pooled)
        advice += stale(result, installed: installed)
        return advice
    }

    private static func best(_ result: BenchResult, _ rows: [BenchSummary], model: String) -> BenchAdvice? {
        let ranked = rows.sorted { ($0.passed, -($0.medianPassed ?? .infinity)) > ($1.passed, -($1.medianPassed ?? .infinity)) }
        let of = result.matrix ? model : nil
        guard let first = ranked.first, first.passed > 0 else {
            // Runs that crashed say nothing of the model. When nothing else ran, what crashed them is the advice.
            guard rows.contains(where: { $0.crashes < $0.total }) else { return nil }
            return BenchAdvice(kind: .best, text: "No harness solved a task with \(model). A larger model may be needed.", model: of,
                               line: "No harness solved a task. A larger model may be needed.")
        }
        let tasks = first.total
        let median = first.medianPassed.map { " in a median \(BenchFormat.duration($0))" } ?? ""
        var text = "With \(model), \(first.name) solved \(first.passed) of \(tasks)" + median + "."
        guard ranked.count > 1 else {
            return BenchAdvice(kind: .best, text: text, confidence: nil, harness: first.harness, model: of, line: "\(first.name) solved \(first.passed) of \(tasks)\(median).")
        }
        let comparisons = ranked.dropFirst().map { BenchStats.compare(first.harness, $0.harness, in: result, model: result.matrix ? model : nil) }
        // Those that solved as many as the first: a tie, which the line says as such, with who was quicker.
        let level = ranked.dropFirst().filter { $0.passed == first.passed }
        let ties = ranked.dropFirst().filter { row in row.passed < first.passed && comparisons.first { $0.b == row.harness }?.confidence == .tie }
        let behind = ranked.dropFirst().filter { row in row.passed < first.passed && comparisons.first { $0.b == row.harness }?.confidence != .tie }
        let confidence = ties.isEmpty && level.isEmpty
            ? (comparisons.allSatisfy { $0.confidence == .clear } ? .clear : .likely) : BenchStats.Confidence.tie
        if !level.isEmpty {
            // "Claude Code solved 4 as well, in a median 3 min 42 s." "OpenCode and Pi each solved 8 as well."
            text += " " + list(level.map(\.name)) + (level.count == 1 ? " solved" : " each solved") + " \(first.passed) as well"
                + (level.count == 1 ? (level[0].medianPassed.map { ", in a median \(BenchFormat.duration($0))" } ?? "") : "") + "."
        }
        if !ties.isEmpty {
            text += " " + list(ties.map { "\($0.name) (\($0.passed))" }) + (ties.count == 1 ? " is" : " are")
                + " not clearly behind: with \(tasks) runs each, that is a tie."
        }
        if !behind.isEmpty {
            text += " " + list(behind.map { "\($0.name) solved \($0.passed)" }) + "."
        }
        // The counts are in the grid and the table: the line says who, how quickly, and who is too close to call.
        // Every task of each one named: a row level with the first on tasks solved may have more runs that count, one
        // whose setup problem ran again, or a result that stopped before its runs were done.
        let every = ([first] + level).allSatisfy { $0.passed == $0.total }
        var line: String
        if level.isEmpty {
            line = "\(first.name) solved \(every ? "every task" : "most")" + (median.isEmpty ? "" : "," + median)
        } else {
            // "Codex and Claude Code solved every task; Codex took a median 1 min 30 s, Claude Code 3 min 42 s."
            line = list(([first] + level).map(\.name)) + " solved \(every ? "every task" : "the most")"
            let timed = ([first] + level).compactMap { row in row.medianPassed.map { (row.name, BenchFormat.duration($0)) } }
            if level.count == 1, timed.count == 2 {
                line += "; \(timed[0].0) took a median \(timed[0].1), \(timed[1].0) \(timed[1].1)"
            } else if let quickest = timed.first {
                line += "; \(quickest.0) was quickest, in a median \(quickest.1)"
            }
        }
        line += ties.isEmpty ? "." : "; " + list(ties.map(\.name)) + (ties.count == 1 ? " is" : " are") + " too close to call."
        return BenchAdvice(kind: .best, text: text, confidence: confidence, harness: confidence == .tie ? nil : first.harness, model: of, line: line)
    }

    /// Success weighed against time: what each harness took per task it solved, counting the runs that failed, and
    /// on how many tasks the slowest took longer than the quickest, which says more than the ratio alone.
    private static func cost(_ rows: [BenchSummary], _ result: BenchResult) -> BenchAdvice? {
        let timed = rows.filter { $0.perSolved != nil }.sorted { $0.perSolved! < $1.perSolved! }
        guard timed.count >= 2 else { return nil }
        let none = rows.filter { $0.passed == 0 }.map(\.name)
        // Where no run failed, there is none to count.
        let failed = rows.contains { $0.passed < $0.total }
        var text = "Per task solved, " + (failed ? "counting the time of the runs that failed, " : "")
            + list(timed.enumerated().map { index, row in
                index == 0 ? "\(row.name) took \(BenchFormat.duration(row.perSolved))" : "\(row.name) \(BenchFormat.duration(row.perSolved))"
            })
        text += none.isEmpty ? "." : "; " + list(none) + " solved none."
        let per = "Per task solved, " + (failed ? "counting the runs that failed, " : "")
        var line = per + "the harnesses took about as long."
        if let first = timed.first, let last = timed.last, let fast = first.perSolved, let slow = last.perSolved, fast > 0, slow / fast >= 1.5 {
            text += String(format: " That is %.1f× between the quickest and the slowest.", slow / fast)
            line = per + String(format: "%@ took %.1f× as long as %@", last.name, slow / fast, first.name)
            let pairs = slower(result, last.harness, than: first.harness)
            if pairs.tasks >= 3 {
                let on = "longer on \(pairs.slower) of \(pairs.tasks) tasks"
                text += " Task by task, \(last.name) took \(on), by the median of the runs that passed."
                line += ", and " + on
            }
            line += "."
        }
        return BenchAdvice(kind: .cost, text: text, confidence: .clear, line: line)
    }

    /// On how many tasks one harness's runs that passed took longer than another's, by their medians: of the tasks
    /// both solved. Each task counts once, however long it is, so that one slow task does not decide it.
    static func slower(_ result: BenchResult, _ one: String, than other: String) -> (slower: Int, tasks: Int) {
        var slower = 0, tasks = 0
        for task in Set(result.counted.map(\.task)) {
            func time(_ harness: String) -> Double? {
                BenchStats.median(result.counted.filter { $0.task == task && $0.harness == harness && $0.outcome == .passed }.map(\.wall))
            }
            guard let mine = time(one), let theirs = time(other) else { continue }
            tasks += 1
            if mine > theirs { slower += 1 }
        }
        return (slower, tasks)
    }

    /// For each harness that ran on several models: the model it did best on, and how sure the gap to each other is.
    /// One item for all of them: the text gives each harness's counts, the line only where each did better and how surely.
    private static func models(_ result: BenchResult) -> [BenchAdvice] {
        var sentences: [String] = [], none: [String] = []
        var better: [(name: String, model: String, confidence: BenchStats.Confidence)] = []
        for harness in result.harnesses {
            let rows = result.models.compactMap { model in BenchSummary.make(result, model: model).first { $0.harness == harness.id } }
                .filter { $0.total > 0 }
            guard rows.count > 1 else { continue }
            let ranked = rows.sorted { ($0.passed, -($0.perSolved ?? .infinity)) > ($1.passed, -($1.perSolved ?? .infinity)) }
            let first = ranked[0]
            guard first.passed > 0, let best = first.model else {
                sentences.append("\(harness.name) solved no task on any of the models.")
                none.append(harness.name)
                continue
            }
            var text = "\(harness.name) solved most on \(best), \(first.passed) of \(first.total)"
            var sure: [BenchStats.Confidence] = []
            for row in ranked.dropFirst() {
                guard let model = row.model else { continue }
                let comparison = BenchStats.compareModels(best, model, harness: harness.id, in: result)
                sure.append(comparison.confidence)
                let verdict = switch comparison.confidence {
                case .clear: "clearly fewer"
                case .likely: "likely fewer"
                case .tie: "a tie"
                }
                text += "; on \(model) \(row.passed), \(verdict)"
            }
            sentences.append(text + ".")
            better.append((harness.name, best, sure.contains(.tie) ? .tie : sure.allSatisfy { $0 == .clear } ? .clear : .likely))
        }
        guard !sentences.isEmpty else { return [] }
        // "Every harness did better on the first model: likely for Pi and OpenCode, too close to call for Claude Code."
        var line = ""
        if !better.isEmpty {
            let wording = result.models.count == 2 ? "better" : "best"
            let byModel = result.models.map { model in (model, better.filter { $0.model == model }.map(\.name)) }.filter { !$0.1.isEmpty }
            let everyone = byModel.count == 1 && none.isEmpty && better.count > 1
            line = byModel.enumerated().map { index, group in
                index == 0 ? (everyone ? "Every harness" : list(group.1)) + " did \(wording) on \(ordinal(group.0, in: result))"
                    : list(group.1) + " on \(ordinal(group.0, in: result).replacingOccurrences(of: " model", with: ""))"
            }.joined(separator: ", ")
            let words: [(BenchStats.Confidence, String)] = [(.clear, "clearly"), (.likely, "likely"), (.tie, "too close to call")]
            let said = words.compactMap { confidence, word in
                let names = better.filter { $0.confidence == confidence }.map(\.name)
                return names.isEmpty ? nil : (word, names)
            }
            if said.count == 1, let only = said.first {
                line += ": " + only.0 + (better.count > 1 ? " for each" : "")
            } else {
                line += ": " + said.map { "\($0.0) for \(list($0.1))" }.joined(separator: ", ")
            }
            line += "."
        }
        if !none.isEmpty {
            line += (line.isEmpty ? "" : " ") + list(none) + " solved no task on \(result.models.count == 2 ? "either" : "any") model."
        }
        let sure = better.map(\.confidence)
        let confidence: BenchStats.Confidence = sure.contains(.tie) || sure.isEmpty ? .tie : sure.allSatisfy { $0 == .clear } ? .clear : .likely
        return [BenchAdvice(kind: .models, text: sentences.joined(separator: " "), confidence: confidence, line: line)]
    }

    /// The pairs of harness and model that no other beats at both success and time per task solved.
    private static func pair(_ result: BenchResult, _ rows: [BenchSummary]) -> BenchAdvice? {
        let front = BenchStats.front(rows)
        guard let first = front.first, let model = first.model else { return nil }
        func said(_ row: BenchSummary) -> String {
            "\(row.name) on \(row.model ?? "") (\(row.passed) of \(row.total), \(BenchFormat.duration(row.perSolved)) per task solved)"
        }
        func named(_ row: BenchSummary) -> String { "\(row.name) on \(ordinal(row.model ?? "", in: result))" }
        if front.count == 1 {
            return BenchAdvice(kind: .pair, text: "No pair solved more in less time than \(first.name) on \(model): \(first.passed) of \(first.total), "
                               + "\(BenchFormat.duration(first.perSolved)) per task solved.", harness: first.harness,
                               line: "No pair solved more in less time than \(named(first)).")
        }
        let names = front.map(named)
        return BenchAdvice(kind: .pair, text: "No one pair is best at both: " + list(front.map(said)) + ". Each solved more, or took less time, than every other.",
                           line: "No pair beats " + names.dropLast().joined(separator: ", ") + " or " + names.last! + " at both success and time.")
    }

    /// Too few paired runs to call a gap in success, said plainly: what such a run is good for, and what would do.
    private static func power(_ result: BenchResult) -> BenchAdvice? {
        var most = 0, compared = false
        for model in result.models {
            let ids = result.harnesses.map(\.id).filter { !result.runs(of: $0, model: model).isEmpty }
            for (index, a) in ids.enumerated() {
                for b in ids.dropFirst(index + 1) {
                    compared = true
                    most = max(most, BenchStats.compare(a, b, in: result, model: model).pairs)
                }
            }
        }
        for harness in result.harnesses where result.matrix {
            for (index, a) in result.models.enumerated() {
                for b in result.models.dropFirst(index + 1) {
                    compared = true
                    most = max(most, BenchStats.compareModels(a, b, harness: harness.id, in: result).pairs)
                }
            }
        }
        guard compared, most > 0, most < BenchStats.fewestPairs else { return nil }
        let tasks = Set(result.counted.map(\.task)).count, once = result.mostRepeats == 1
        let what = once ? "\(tasks) \(tasks == 1 ? "task" : "tasks") run once" : "\(most) paired runs"
        return BenchAdvice(kind: .power, text: "With \(what), no gap in success can be called: it takes at least \(BenchStats.fewestPairs) "
                           + "tasks that one solved and the other did not. What this run tells is time, tokens, broken tests and tool fit. "
                           + "To tell success apart, repeat the close calls, or run Standard with 3 repeats.",
                           line: "With \(what), no gap in success can be called: repeat the close calls, or run Standard 3 times.")
    }

    /// What the repeats add: that the close calls were run again, and pass^3, the tasks solved every time, on each model.
    private static func repeated(_ result: BenchResult, _ each: [(String, [BenchSummary])]) -> [BenchAdvice] {
        var advice: [BenchAdvice] = []
        if let close = result.settings.closeCalls, !close.isEmpty {
            let times = result.settings.repeats + BenchPlan.closeCallRepeats
            let others = result.settings.repeats == 1 ? "once" : "\(result.settings.repeats) times"
            advice.append(BenchAdvice(kind: .repeats, text: "The close calls were run \(times) times: \(close.count) of the \(result.suite.tasks.count) tasks, "
                                      + "where the harnesses disagreed or a run solved part. The others ran \(others), "
                                      + "so the rates weigh the close calls more.",
                                      line: "The close calls ran \(times) times (\(close.count) of \(result.suite.tasks.count) tasks), the others \(others): "
                                      + "the rates weigh them more."))
        }
        for (model, rows) in each {
            let reliable = rows.filter { $0.passAll != nil }.sorted { ($0.passAll!.solved, $0.passed) > ($1.passAll!.solved, $1.passed) }
            guard let k = reliable.first?.passAll?.k, reliable.count == rows.count || reliable.count > 1 else { continue }
            let parts = list(reliable.map { row in "\(row.name) \(row.passAll!.solved) of \(row.passAll!.tasks)" })
            advice.append(BenchAdvice(kind: .reliability, text: (result.matrix ? "On \(model), tasks" : "Tasks") + " solved in all \(k) of their runs (pass^\(k)): " + parts + ".",
                                      model: result.matrix ? model : nil, line: "Solved in all \(k) runs (pass^\(k)): " + parts + "."))
        }
        return advice
    }

    /// Runs that broke tests that passed before: the hidden keep group.
    private static func regressions(_ rows: [BenchSummary]) -> [BenchAdvice] {
        let measured = rows.filter { $0.measured > 0 }
        guard !measured.isEmpty else { return [] }
        let broke = measured.filter { $0.regressions > 0 }.sorted { ($0.regressions, $0.brokenTests) > ($1.regressions, $1.brokenTests) }
        guard !broke.isEmpty else {
            return measured.count > 1 ? [BenchAdvice(kind: .regressions, text: "No harness broke a test that passed before.", confidence: .clear)] : []
        }
        var sentences = broke.map { row in
            var text = "\(row.name) broke tests that passed before in \(row.regressions) of \(row.measured) runs, \(row.brokenTests) \(row.brokenTests == 1 ? "test" : "tests") in all"
            if row.brokeBuild > 0 { text += "; after \(row.brokeBuild == 1 ? "one" : String(row.brokeBuild)) of them no test passed at all, as if the code no longer loaded" }
            return text + "."
        }
        let clean = measured.filter { $0.regressions == 0 }.map(\.name)
        if !clean.isEmpty { sentences.append(list(clean) + " broke none.") }
        // "Claude Code broke tests that passed before in 2 of 16 runs, once every test; Pi and OpenCode broke none."
        let parts = broke.enumerated().map { index, row in
            let times = row.brokeBuild == 1 ? "once" : row.brokeBuild == 2 ? "twice" : "\(row.brokeBuild) times"
            return (index == 0 ? "\(row.name) broke tests that passed before in " : "\(row.name) in ")
                + "\(row.regressions) of \(row.measured) runs" + (row.brokeBuild > 0 ? ", \(times) every test" : "")
        }
        let line = parts.joined(separator: "; ") + (clean.isEmpty ? "." : "; " + list(clean) + " broke none.")
        return [BenchAdvice(kind: .regressions, text: sentences.joined(separator: " "), confidence: .clear, line: line)]
    }

    /// Test discipline: which harness ran the project's tests, ended with them green, or said it was done while red.
    private static func tests(_ rows: [BenchSummary]) -> [BenchAdvice] {
        let known = rows.filter { $0.testKnown > 0 }
            .sorted { (Double($0.tested) / Double($0.testKnown), $0.green) > (Double($1.tested) / Double($1.testKnown), $1.green) }
        guard !known.isEmpty else { return [] }
        let parts = known.enumerated().map { index, row in
            let them = index == 0 ? "the project's tests" : "them"
            guard row.tested > 0 else { return "\(row.name) never ran \(them)" }
            return "\(row.name) ran \(them) in \(row.tested) of \(row.testKnown) runs and ended green in \(row.green)"
        }
        var text = parts.joined(separator: "; ") + "."
        let red = known.filter { $0.doneWhileRed > 0 }
        if !red.isEmpty {
            text += " " + list(red.map { "\($0.name) in \($0.doneWhileRed) \($0.doneWhileRed == 1 ? "run" : "runs")" })
                + " said it was done while its own last test run was red."
        }
        // "Pi and OpenCode ran the tests every time, Claude Code never. OpenCode said it was done while they failed in 2 runs."
        let every = known.filter { $0.tested == $0.testKnown }.map(\.name), never = known.filter { $0.tested == 0 }.map(\.name)
        let some = known.filter { $0.tested > 0 && $0.tested < $0.testKnown }.map { "\($0.name) in \($0.tested) of \($0.testKnown) runs" }
        var said: [String] = []
        if !every.isEmpty { said.append(list(every) + " ran the tests every time") }
        if !some.isEmpty { said.append((every.isEmpty ? "Ran the tests: " : "") + list(some)) }
        if !never.isEmpty { said.append(said.isEmpty ? list(never) + " never ran the tests" : list(never) + " never") }
        var line = said.joined(separator: ", ") + "."
        if !red.isEmpty {
            line += " " + list(red.map { "\($0.name) in \($0.doneWhileRed) \($0.doneWhileRed == 1 ? "run" : "runs")" })
                + (red.count == 1 ? " said it was done while its tests were red." : " said they were done while their tests were red.")
        }
        return [BenchAdvice(kind: .tests, text: text, confidence: .clear, line: line)]
    }

    private static func overhead(_ result: BenchResult, _ rows: [BenchSummary], model: String?) -> BenchAdvice? {
        // The prefill speed the engine measured, over every run on the model: prompt tokens it read, not those from its cache.
        let read = result.counted.filter { model == nil || result.model(of: $0) == model }.compactMap { run -> (Double, Double)? in
            guard let server = run.server, server.prefill > 0 else { return nil }
            return (Double(max(0, server.prompt - server.cached)), server.prefill)
        }
        let speed = read.isEmpty ? nil : read.map(\.0).reduce(0, +) / read.map(\.1).reduce(0, +)
        let prompts = rows.compactMap { row in row.firstPrompt.map { (row, $0) } }.sorted { $0.1 > $1.1 }
        guard let heaviest = prompts.first, heaviest.1 >= 2000 else { return nil }
        var text = "\(heaviest.0.name) sends a \(BenchFormat.tokens(heaviest.1))-token prompt before any task"
        // "Claude Code reads 12K tokens before each task (27 s) to Pi's 1.3K, and took 3.0× as long on tasks both solved."
        var line = "\(heaviest.0.name) reads \(BenchFormat.tokens(heaviest.1)) tokens before each task"
        if let speed, speed > 0 {
            text += ": \(BenchFormat.duration(Double(heaviest.1) / speed)) at \(model.map { $0 + "'s" } ?? "this model's") prefill of \(Int(speed.rounded())) tok/s"
            line += " (\(BenchFormat.duration(Double(heaviest.1) / speed)))"
        }
        text += "."
        if let lightest = prompts.last, lightest.0.harness != heaviest.0.harness, Double(heaviest.1) >= 1.5 * Double(lightest.1) {
            text += " \(lightest.0.name) sends \(BenchFormat.tokens(lightest.1))."
            line += " to \(lightest.0.name)'s \(BenchFormat.tokens(lightest.1))"
            // Speed on the tasks both solved, so that a faster failure does not count.
            let mine = Dictionary(result.runs(of: heaviest.0.harness, model: model).filter { $0.outcome == .passed }.map { ("\($0.task)/\($0.repeat)", $0.wall) }, uniquingKeysWith: { $1 })
            let pairs = result.runs(of: lightest.0.harness, model: model).filter { $0.outcome == .passed }.compactMap { run in
                mine["\(run.task)/\(run.repeat)"].map { ($0, run.wall) }
            }
            if pairs.count >= 2, let slow = BenchStats.median(pairs.map(\.0)), let fast = BenchStats.median(pairs.map(\.1)), fast > 0, slow / fast >= 1.3 {
                text += String(format: " On the tasks both solved, %@ took %.1f× as long.", heaviest.0.name, slow / fast)
                line += String(format: ", and took %.1f× as long on tasks both solved", slow / fast)
            }
        }
        // Its time is the model's prefill: in a result of several, it is said under the model it was measured on.
        return BenchAdvice(kind: .overhead, text: text, confidence: .clear, model: model, line: line + ".")
    }

    private static func tools(_ rows: [BenchSummary], model: String?) -> [BenchAdvice] {
        let troubled = rows.filter { ($0.invalid ?? 0) + ($0.editFailed ?? 0) >= 1 }.sorted { ($0.invalid ?? 0) + ($0.editFailed ?? 0) > ($1.invalid ?? 0) + ($1.editFailed ?? 0) }
        guard let worst = troubled.first else { return [] }
        let invalid = Int(((worst.invalid ?? 0) * Double(worst.total)).rounded()), failed = Int(((worst.editFailed ?? 0) * Double(worst.total)).rounded())
        var parts: [String] = []
        if invalid > 0 { parts.append("\(invalid) malformed tool \(invalid == 1 ? "call" : "calls")") }
        if failed > 0 { parts.append("\(failed) \(failed == 1 ? "edit" : "edits") that did not apply") }
        let made = parts.joined(separator: " and ") + " in \(worst.total) \(worst.total == 1 ? "run" : "runs")"
        var text = "With \(model ?? "this model"), \(worst.name) made " + made + "."
        // "Claude Code made 16 malformed tool calls and 8 edits that did not apply in 8 runs; Pi made none."
        var line = "\(worst.name) made " + made
        if let cleanest = rows.min(by: { ($0.invalid ?? 0) + ($0.editFailed ?? 0) < ($1.invalid ?? 0) + ($1.editFailed ?? 0) }),
           cleanest.harness != worst.harness {
            let count = Int((((cleanest.invalid ?? 0) + (cleanest.editFailed ?? 0)) * Double(cleanest.total)).rounded())
            text += " \(cleanest.name) made \(count == 0 ? "none" : String(count)): its tools suit \(model ?? "this model") better."
            line += "; \(cleanest.name) made \(count == 0 ? "none" : String(count))"
        }
        return [BenchAdvice(kind: .tools, text: text, confidence: .clear, model: model, line: line + ".")]
    }

    private static func memory(_ result: BenchResult, _ rows: [BenchSummary]) -> BenchAdvice? {
        let pressed = result.counted.filter { $0.memory.pressure != "normal" }.count
        let largest = rows.compactMap(\.largestPrompt).max()
        var parts: [String] = [], lines: [String] = []
        if let peak = rows.compactMap(\.macPeak).max(), pressed > 0 {
            // Whose runs they were: a harness with more of them may look slower for it.
            let whose = rows.filter { $0.pressed > 0 }.map { "\($0.name) \($0.pressed)" }
            let each = rows.count > 1 && whose.count <= 4 ? " (" + whose.joined(separator: ", ") + ")" : ""
            parts.append("The Mac used up to \(BenchFormat.memory(peak)) of \(result.mac.memoryGB) GB, with memory pressure in \(pressed) \(pressed == 1 ? "run" : "runs")\(each). "
                         + "Runs under pressure may be slower, so their times say less.")
            lines.append("Memory pressure in \(pressed) \(pressed == 1 ? "run" : "runs")\(each), at up to \(BenchFormat.memory(peak)) of \(result.mac.memoryGB) GB.")
        }
        // Of one model only: a result of several has a window for each.
        if !result.matrix, let largest, let window = result.setup.window, largest * 2 <= window {
            parts.append("No run used more than \(Chat.size(largest)) of the \(Catalog.size(window)) context window: a smaller window would leave room.")
            lines.append("No run needed more than \(Chat.size(largest)) of the \(Catalog.size(window)) window: a smaller one would do.")
        }
        let guard_ = result.counted.filter { $0.outcome == .memory }.count
        if guard_ > 0 {
            parts.insert("\(result.setup.engine)'s memory guard stopped \(guard_) \(guard_ == 1 ? "run" : "runs").", at: 0)
            lines.insert(parts[0], at: 0)
        }
        guard !parts.isEmpty else { return nil }
        return BenchAdvice(kind: .memory, text: parts.joined(separator: " "), confidence: .clear, line: lines.joined(separator: " "))
    }

    /// A harness whose runs crashed: a crash says something of the harness or of how it was started, not of the
    /// model, so it is named apart, with the reason its last crashed run gave.
    private static func crashes(_ result: BenchResult, _ rows: [BenchSummary]) -> [BenchAdvice] {
        rows.filter { $0.crashes > 0 }.map { row in
            let every = row.crashes == row.total
            var text = every ? "\(row.name) crashed in \(row.total == 1 ? "its run" : "all \(row.total) runs")"
                : "\(row.name) crashed in \(row.crashes) of \(row.total) runs"
            // "Pi crashed in all 8 runs and tried no task: Error: unknown option --mode." Its whole reason is in the tooltip.
            var line = text + (every ? " and tried no task" : "")
            if let reason = result.runs(of: row.harness).last(where: { $0.outcome == .crashed })?.error {
                let said = reason.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
                text += (row.crashes == 1 ? ", saying: " : ", the last saying: ") + said
                let last = said.components(separatedBy: "It said: ").last ?? said
                line += ": " + (last.count > 70 ? String(last.prefix(69)) + "…" : last)
            }
            text += every ? ". Its tasks were not tried, so this says nothing of the model. The run's details and its Event Log show why."
                : ". The run's details and its Event Log show why."
            return BenchAdvice(kind: .crashes, text: text, line: line + ".")
        }
    }

    private static func limits(_ result: BenchResult, _ rows: [BenchSummary]) -> [BenchAdvice] {
        rows.compactMap { row in
            if row.turnLimits > 0 {
                return BenchAdvice(kind: .limits, text: "\(row.name) stopped at \(result.settings.maxTurns) turns in \(row.turnLimits) of \(row.total) runs. More turns may help.")
            }
            if row.timeouts * 4 >= row.total && row.timeouts > 0 {
                return BenchAdvice(kind: .limits, text: "\(row.name) ran out of time in \(row.timeouts) of \(row.total) runs. More Patience may help on this Mac.")
            }
            return nil
        }
    }

    private static func stale(_ result: BenchResult, installed: [String: String]) -> [BenchAdvice] {
        var advice: [BenchAdvice] = []
        for harness in result.harnesses {
            guard let then = harness.version, let now = installed[harness.id], now != then else { continue }
            advice.append(BenchAdvice(kind: .stale, text: "\(harness.name) changed since this result (\(then) → \(now)). Run it again to compare."))
        }
        if let then = result.setup.version, let now = installed["engine"], now != then {
            advice.append(BenchAdvice(kind: .stale, text: "\(result.setup.engine) changed since this result (\(then) → \(now))."))
        }
        // Each suite's own version, "suite:<id>"; "suite" alone is the version of whichever suite the caller means.
        if let suite = installed["suite:" + result.suite.id] ?? installed["suite"], suite != String(result.suite.version) {
            advice.append(BenchAdvice(kind: .stale, text: "The tasks changed since this result: it can't be compared with a new one."))
        }
        return advice
    }

    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        default: items.dropLast().joined(separator: ", ") + " and " + items.last!
        }
    }

    /// The last verdict in one line, for Settings: "With Qwen3-Coder-30B: Pi 7/8 in 3 min, OpenCode 6/8, Claude Code 6/8, 14 Dec".
    /// A result of several models says its first model's, and how many more it ran on.
    static func verdict(_ result: BenchResult) -> String {
        let model = result.models[0]
        let rows = BenchSummary.make(result, model: result.matrix ? model : nil).filter { $0.total > 0 }
            .sorted { ($0.passed, -($0.medianPassed ?? .infinity)) > ($1.passed, -($1.medianPassed ?? .infinity)) }
        guard !rows.isEmpty else { return "" }
        let parts = rows.enumerated().map { index, row in
            "\(row.name) \(row.passed)/\(row.total)" + (index == 0 ? row.medianPassed.map { " in \(BenchFormat.duration($0))" } ?? "" : "")
        }
        let more = result.models.count - 1
        return "With \(model)" + (more > 0 ? " (and \(more) more \(more == 1 ? "model" : "models"))" : "") + ": "
            + parts.joined(separator: ", ") + ", " + BenchFormat.day(result.started)
    }
}
