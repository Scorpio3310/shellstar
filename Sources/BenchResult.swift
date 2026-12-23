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
    /// Whether the Mac has a lid, which puts it to sleep when it is closed with no display attached.
    static let lid: Bool = {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0) != nil
    }()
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
        /// As `BenchSetup.effort` and `toolCheck`, of this model.
        var effort: String? = nil
        var toolCheck: String? = nil
        /// The Patience its tasks had, and how much slower than the reference speed it was taken to be, where Patience
        /// went by each model's speed. Nil where the person chose one for all, and in a result from before that.
        var patience: Double? = nil
        var slowness: Double? = nil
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
    /// What `model` does when a harness asks for no effort, in the engine's words: "on" where it thinks, "off" where it
    /// doesn't, or a level. Nil where the engine doesn't say.
    var effort: String? = nil
    /// What came of asking `model` for one tool call before the runs: "called", or "none" and "text" where it made none,
    /// or wrote it as text that the engine didn't read. Nil where it wasn't asked, or the answer said neither.
    var toolCheck: String? = nil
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

        /// The suite of before 1.0.1, called Classic. No run begins with it any more. It stays in the app for its results: to say
        /// what their tasks are, whether these are still the same, and to go on with one that was stopped.
        static let classic = "core"
        /// The suite of tasks meant to be harder, which nobody has measured yet.
        static let hard = "hard"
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
        /// "speed" where the app chose Patience by the model's measured speed, `BenchPlan.patience(slowness:)`. Nil where
        /// the person chose it, and in a result from before that. With several models `patience` is then the largest, and
        /// `setup.models` has each one's.
        var patienceBy: String? = nil
        /// How many times slower than the reference speed the model was, the slowest of several, when Patience was chosen
        /// by it. Nil where that wasn't known.
        var slowness: Double? = nil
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
    /// Where its tasks came from and the rules it ran by: their hashes, the prompt, Patience and the limits. Nil in a
    /// result from before Shellstar recorded them.
    var provenance: BenchProvenance?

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
        // A harness that was left out on a model has only the runs it had made there before.
        let pairs = harnesses.reduce(0) { count, harness in count + models.count { !leftOut(harness.id, on: $0) } }
        let before = leftOut ? Set(counted.filter { leftOut($0.harness, on: model(of: $0)) }.map(cell(of:))).count : 0
        return suite.tasks.filter { !left.contains($0) }.map(repeats(of:)).reduce(0, +) * pairs + before
    }
    var done: Int { Set(counted.map(cell(of:))).count }

    /// The version a run's harness had: its own, or in a result from before runs kept it the one the result began with.
    func version(of run: BenchRun) -> String? { run.version ?? harnesses.first { $0.id == run.harness }?.version }
    func engineVersion(of run: BenchRun) -> String? { run.engineVersion ?? setup.version }
    /// The versions a harness's runs that count were made with, each with how many, in the order they came. More than
    /// one where the harness changed between them.
    func versions(of harness: String) -> [(version: String, runs: Int)] { Self.grouped(runs(of: harness).compactMap(version(of:))) }
    var engineVersions: [(version: String, runs: Int)] { Self.grouped(counted.compactMap(engineVersion(of:))) }
    private static func grouped(_ versions: [String]) -> [(version: String, runs: Int)] {
        versions.reduce(into: []) { found, version in
            if let index = found.firstIndex(where: { $0.version == version }) { found[index].runs += 1 } else { found.append((version, 1)) }
        }
    }
    /// A harness's version as the exports say it: "1.10.0", or "1.10.0 and 1.11.0" where it changed.
    func versionText(of harness: String) -> String? {
        let ran = versions(of: harness).map(\.version)
        return ran.isEmpty ? harnesses.first { $0.id == harness }?.version : BenchAdvisor.list(ran)
    }
    var engineVersionText: String? { engineVersions.isEmpty ? setup.version : BenchAdvisor.list(engineVersions.map(\.version)) }
}

// MARK: The store

/// Results live in Shellstar's settings folder, one small private file each. Their logs and copies stay in Caches.
struct BenchArchive: Sendable {
    let folder: URL
    /// Moves a file to the Trash. The checks hand in their own, so that none of their files lands in the person's.
    var recycle: @Sendable (URL) throws -> Void = { try fm.trashItem(at: $0, resultingItemURL: nil) }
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
    /// How many results there are, those that do not read too.
    var count: Int { ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }.count }
    func load(_ id: String) -> BenchResult? {
        guard Self.valid(id), let data = try? Data(contentsOf: file(id)) else { return nil }
        return try? Self.decoder.decode(BenchResult.self, from: data)
    }
    /// Every result that reads, the newest first. A file that does not read is passed over.
    func all() -> [BenchResult] {
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.compactMap { load(String($0.dropLast(5))) }.sorted { $0.started > $1.started }
    }
    /// Moves a result to the Trash, from where the Finder puts it back. False where there is no Trash, and the result
    /// stays: a benchmark can be hours of work, so removing it for good is asked about first.
    func trash(_ id: String) -> Bool {
        guard Self.valid(id) else { return false }
        guard fm.fileExists(atPath: file(id).path) else { return true }
        guard (try? recycle(file(id))) != nil else { return false }
        // Its runs' notes go with it, and never stay behind alone.
        let notes = notes(id)
        if fm.fileExists(atPath: notes.path), (try? recycle(notes)) == nil { try? fm.removeItem(at: notes) }
        return true
    }
    /// Removes a result for good.
    func delete(_ id: String) throws {
        guard Self.valid(id), fm.fileExists(atPath: file(id).path) else { return }
        try fm.removeItem(at: file(id))
        try? fm.removeItem(at: notes(id))
    }
}

// MARK: Statistics

/// Each task weighs the same: a rate is the mean over tasks of the share of each task's runs that solved it, and two
/// harnesses are compared task by task. The repeats of one task are not independent of each other (Miller, "Adding
/// Error Bars to Evals", arXiv 2411.00640), so the task, not the run, is what the intervals and the tests count.
enum BenchStats {
    /// The Wilson 95% interval of a success rate: honest at small counts, where ±√(p(1−p)/n) is not.
    static func wilson(_ successes: Int, of total: Int, z: Double = 1.96) -> (low: Double, high: Double)? {
        guard total > 0, successes >= 0, successes <= total else { return nil }
        return wilson(rate: Double(successes) / Double(total), n: Double(total), z: z)
    }
    /// The same of a rate over a count of runs that need not be whole, as an effective sample size is.
    static func wilson(rate p: Double, n: Double, z: Double = 1.96) -> (low: Double, high: Double)? {
        guard n > 0, n.isFinite, p >= 0, p <= 1 else { return nil }
        let z2 = z * z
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

    // MARK: Student's t

    /// The regularized incomplete beta function I_x(a, b), by its continued fraction (Numerical Recipes, 6.4).
    static func incompleteBeta(_ x: Double, _ a: Double, _ b: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        func fraction(_ a: Double, _ b: Double, _ x: Double) -> Double {
            let tiny = 1e-300
            var c = 1.0, d = 1 - (a + b) * x / (a + 1)
            if abs(d) < tiny { d = tiny }
            d = 1 / d
            var h = d
            for m in 1 ... 400 {
                let m = Double(m)
                var step = m * (b - m) * x / ((a + 2 * m - 1) * (a + 2 * m))
                d = 1 + step * d; if abs(d) < tiny { d = tiny }
                c = 1 + step / c; if abs(c) < tiny { c = tiny }
                d = 1 / d
                h *= d * c
                step = -(a + m) * (a + b + m) * x / ((a + 2 * m) * (a + 2 * m + 1))
                d = 1 + step * d; if abs(d) < tiny { d = tiny }
                c = 1 + step / c; if abs(c) < tiny { c = tiny }
                d = 1 / d
                let change = d * c
                h *= change
                if abs(change - 1) < 1e-15 { break }
            }
            return h
        }
        let front = exp(lgamma(a + b) - lgamma(a) - lgamma(b) + a * log(x) + b * log(1 - x))
        return x < (a + 1) / (a + b + 2) ? front * fraction(a, b, x) / a : 1 - front * fraction(b, a, 1 - x) / b
    }
    /// Student's t distribution with `df` degrees of freedom: the chance of a value below `t`.
    static func studentCDF(_ t: Double, df: Double) -> Double {
        let tail = 0.5 * incompleteBeta(df / (df + t * t), df / 2, 0.5)
        return t >= 0 ? 1 - tail : tail
    }
    /// The t that leaves `1 − level` above it, by bisection: 2.228 for 10 degrees of freedom at 0.975. Nil below one
    /// degree of freedom.
    static func studentQuantile(_ level: Double = 0.975, df: Int) -> Double? {
        guard df >= 1, level > 0.5, level < 1 else { return nil }
        var low = 0.0, high = 1000.0
        for _ in 0 ..< 200 {
            let middle = (low + high) / 2
            if studentCDF(middle, df: Double(df)) < level { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }

    // MARK: Rates by task

    /// One task's runs that count, and how many of them solved it.
    struct Tally: Equatable, Sendable {
        var runs: Int
        var solved: Int
        var share: Double { runs > 0 ? Double(solved) / Double(runs) : 0 }
    }
    /// The runs that count, by task (or by what `key` says: a task on a model, where a row spans several).
    static func tally(_ runs: [BenchRun], key: (BenchRun) -> String = { $0.task }) -> [String: Tally] {
        var tallies: [String: Tally] = [:]
        for run in runs where run.outcome.counts {
            tallies[key(run), default: Tally(runs: 0, solved: 0)].runs += 1
            if run.outcome == .passed { tallies[key(run)]!.solved += 1 }
        }
        return tallies
    }
    /// The success rate: the mean over tasks of each one's share solved, so that each task weighs the same however
    /// often it ran. Of `only` those tasks, where given. Nil without a task.
    static func rate(_ tallies: [String: Tally], only: Set<String>? = nil) -> Double? {
        let keys = tallies.keys.filter { only?.contains($0) ?? true }.sorted()
        guard !keys.isEmpty else { return nil }
        return keys.map { tallies[$0]!.share }.reduce(0, +) / Double(keys.count)
    }

    /// The 95% interval of a rate by task, with the task as the cluster: a Wilson interval on the Korn–Graubard
    /// effective sample size, as Inspect AI does for clustered scores.
    ///
    ///     p̂     = (1/T) Σₜ p̂ₜ                       T tasks, N runs, p̂ₜ = cₜ/nₜ
    ///     V̂     = (1/T²) Σₜ (p̂ₜ − p̂)²               the variance of p̂ by cluster (CR0)
    ///     n*    = min(N, p̂(1 − p̂) / V̂)              N when V̂ = 0
    ///     n*df  = n* · (t(N−1) / t(T−1))²            Korn & Graubard (1998), t at 0.975
    ///     Wilson(p̂, n*df) at z = 1.96
    ///
    /// When every task ran once, T = N, V̂ = p̂(1 − p̂)/N, n*df = N: the Wilson interval of the runs, as before.
    /// Repeats of a task that agree with each other count as one task, not as several runs. Deterministic: no
    /// bootstrap. Nil with no run, or with one task run several times, where the spread over tasks is unknown.
    static func interval(_ tallies: [String: Tally], z: Double = 1.96) -> (low: Double, high: Double)? {
        let shares = tallies.keys.sorted().map { tallies[$0]! }.filter { $0.runs > 0 }.map(\.share)
        let tasks = shares.count, runs = tallies.values.map(\.runs).reduce(0, +)
        guard tasks > 0, runs > 0, let p = rate(tallies) else { return nil }
        if tasks == runs { return wilson(rate: p, n: Double(runs), z: z) }
        guard tasks >= 2, let outer = studentQuantile(df: runs - 1), let inner = studentQuantile(df: tasks - 1) else { return nil }
        let variance = shares.map { ($0 - p) * ($0 - p) }.reduce(0, +) / Double(tasks * tasks)
        var effective = variance > 0 ? p * (1 - p) / variance : Double(runs)
        effective = min(effective, Double(runs))
        effective *= (outer / inner) * (outer / inner)
        return wilson(rate: p, n: effective, z: z)
    }

    // MARK: Two harnesses, task by task

    /// How sure a difference is: a tie unless the tasks say otherwise. With one run of each task, a gap of fewer than
    /// three tasks is never called, nor any gap over fewer than `fewestTasks` tasks.
    enum Confidence: String, Equatable, Sendable, Codable { case tie, likely, clear }
    struct Comparison: Equatable, Sendable {
        /// Two harnesses, or two models.
        var a: String
        var b: String
        /// Tasks both ran on which a solved a larger share of its runs than b, and a smaller.
        var wins: Int
        var losses: Int
        /// The exact sign-flip permutation test over tasks, two-sided.
        var p: Double
        var confidence: Confidence
        /// The tasks both ran: what is compared.
        var tasks = 0
        /// The mean over those tasks of a's share solved less b's, d̄, its standard error sd(d)/√n, and its 95% t
        /// interval. Nil below two tasks.
        var mean = 0.0
        var se: Double?
        var low: Double?
        var high: Double?
        /// The differences added up, in tasks: 2 is two tasks' worth.
        var gap: Double { mean * Double(tasks) }
    }
    /// The fewest tasks over which a sign-flip test can say p < 0.05: six, all won by one side (2/64). Over fewer, as
    /// Quick's four tasks, no gap in success can be called however many times each runs.
    static let fewestTasks = 6

    static func confidence(gap: Double, tasks: Int, p: Double, repeated: Bool) -> Confidence {
        let gap = abs(gap) + 1e-9
        guard tasks >= fewestTasks, gap >= 3 || repeated else { return .tie }
        if p < 0.05 { return .clear }
        return p <= 0.25 && gap >= 2 ? .likely : .tie
    }
    /// The exact two-sided sign-flip permutation test of differences: of every way to flip the signs of the nonzero
    /// ones, the share whose sum is at least as far from zero. Over 2ⁿ patterns up to 20 differences; above that, a
    /// Monte Carlo of 100,000 patterns from a fixed seed, (hits + 1) / (100,000 + 1). With differences of ±1 it is the
    /// exact sign test.
    static func signFlip(_ differences: [Double]) -> Double {
        let values = differences.filter { abs($0) > 1e-12 }
        guard !values.isEmpty else { return 1 }
        let observed = abs(values.reduce(0, +)) - 1e-9
        if values.count <= 20 {
            // Gray code: each pattern flips one sign of the one before, so the sum changes by one term.
            var sum = values.reduce(0, +), positive = [Bool](repeating: true, count: values.count), hits = 0
            let patterns = 1 << values.count
            for index in 0 ..< patterns {
                if index > 0 {
                    let flip = index.trailingZeroBitCount
                    sum += positive[flip] ? -2 * values[flip] : 2 * values[flip]
                    positive[flip].toggle()
                }
                if abs(sum) >= observed { hits += 1 }
            }
            return Double(hits) / Double(patterns)
        }
        var state: UInt64 = 0x5EED_B3AC_2024_1100
        func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        let draws = 100_000
        var hits = 0
        for _ in 0 ..< draws {
            var sum = 0.0, bits = 0 as UInt64
            for (index, value) in values.enumerated() {
                if index % 64 == 0 { bits = next() }
                sum += bits & 1 == 1 ? value : -value
                bits >>= 1
            }
            if abs(sum) >= observed { hits += 1 }
        }
        return Double(hits + 1) / Double(draws + 1)
    }
    /// Two cells over the tasks both ran: dₜ = p̂ₜ(a) − p̂ₜ(b), their mean with a 95% t interval, and the sign-flip test.
    static func paired(_ a: String, _ b: String, _ mine: [String: Tally], _ theirs: [String: Tally]) -> Comparison {
        let keys = Set(mine.keys).intersection(theirs.keys).sorted()
        let differences = keys.map { mine[$0]!.share - theirs[$0]!.share }
        let n = differences.count
        let mean = n > 0 ? differences.reduce(0, +) / Double(n) : 0
        var se: Double?, low: Double?, high: Double?
        if n >= 2, let t = studentQuantile(df: n - 1) {
            let deviation = (differences.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(n - 1)).squareRoot()
            se = deviation / Double(n).squareRoot()
            low = mean - t * se!
            high = mean + t * se!
        }
        let p = signFlip(differences)
        // Repeated: some task ran more than once, so a gap of a share of a task means something.
        let repeated = keys.contains { mine[$0]!.runs > 1 || theirs[$0]!.runs > 1 }
        return Comparison(a: a, b: b, wins: differences.filter { $0 > 1e-12 }.count, losses: differences.filter { $0 < -1e-12 }.count,
                          p: p, confidence: confidence(gap: mean * Double(n), tasks: n, p: p, repeated: repeated), tasks: n,
                          mean: mean, se: se, low: low, high: high)
    }
    /// What a cell's runs are matched by: the task, and the model where the runs span several.
    private static func key(_ result: BenchResult, model: String?) -> (BenchRun) -> String {
        model == nil && result.matrix ? { result.model(of: $0) + "|" + $0.task } : { $0.task }
    }
    /// Two harnesses on the same model, task by task. A nil model pairs each task on each model with the other
    /// harness's on the same model.
    static func compare(_ a: String, _ b: String, in result: BenchResult, model: String? = nil) -> Comparison {
        let key = key(result, model: model)
        return paired(a, b, tally(result.runs(of: a, model: model), key: key), tally(result.runs(of: b, model: model), key: key))
    }
    /// Two models with one harness, task by task: what the same harness made of each.
    static func compareModels(_ a: String, _ b: String, harness: String, in result: BenchResult) -> Comparison {
        paired(a, b, tally(result.runs(of: harness, model: a)), tally(result.runs(of: harness, model: b)))
    }
    /// The tasks every row ran: what a ranking of them compares. Rows that ran nothing are passed over.
    static func common(_ rows: [BenchSummary]) -> Set<String> {
        let tried = rows.filter { !$0.perTask.isEmpty }
        guard let first = tried.first else { return [] }
        return tried.dropFirst().reduce(Set(first.perTask.keys)) { $0.intersection($1.perTask.keys) }
    }

    // MARK: pass^k and pass@k

    /// pass^k and pass@k of one cell, by the unbiased estimator of each task, averaged over its tasks.
    struct PassK: Equatable, Sendable {
        var k: Int
        /// pass^k: the chance that k runs of a task all solve it, C(c, k) / C(n, k).
        var all: Double
        /// pass@k: the chance that at least one of k runs solves it, 1 − C(n − c, k) / C(n, k).
        var any: Double
        var tasks: Int
    }
    /// C(a, k) / C(n, k), without the factorials: Π (a − i) / (n − i).
    static func chooseRatio(_ a: Int, _ n: Int, _ k: Int) -> Double {
        guard a >= k else { return 0 }
        return (0 ..< k).reduce(1.0) { $0 * Double(a - $1) / Double(n - $1) }
    }
    /// pass^k and pass@k for k runs. Nil unless every task ran at least k times: a task run fewer times says nothing
    /// of k in a row, and leaving it out would weigh the rest.
    static func passK(_ tallies: [String: Tally], k: Int) -> PassK? {
        let list = tallies.keys.sorted().map { tallies[$0]! }
        guard k >= 1, !list.isEmpty, list.allSatisfy({ $0.runs >= k }) else { return nil }
        let all = list.map { chooseRatio($0.solved, $0.runs, k) }.reduce(0, +) / Double(list.count)
        let any = list.map { 1 - chooseRatio($0.runs - $0.solved, $0.runs, k) }.reduce(0, +) / Double(list.count)
        return PassK(k: k, all: all, any: any, tasks: list.count)
    }
    /// pass^k for the largest k every task allows, at least 2. Nil when some task ran once.
    static func passK(_ tallies: [String: Tally]) -> PassK? {
        guard let fewest = tallies.values.map(\.runs).min(), fewest >= 2 else { return nil }
        return passK(tallies, k: fewest)
    }
    /// Why pass^k is not shown, where some task ran more than once and another ran fewer times: "pass^3 needs
    /// every task run 3 times; 6 of 8 ran once". Nil where it is shown, or no task ran twice.
    static func passKNote(_ tallies: [String: Tally]) -> String? {
        guard let most = tallies.values.map(\.runs).max(), most >= 2, passK(tallies) == nil else { return nil }
        let fewer = tallies.values.filter { $0.runs < 2 }.count
        return "pass^\(most) needs every task run \(most) times; \(fewer) of \(tallies.count) ran once"
    }

    // MARK: Before a run

    /// The variances a plan's power is reckoned from: ω², how much the gap between two harnesses varies from task
    /// to task, and σ², how much one harness's runs of one task vary, p(1 − p). Measured, where earlier results of
    /// the suite on this Mac have them, else the defaults.
    struct Variances: Equatable, Sendable {
        var between = 0.06
        var within = 0.15
        var measured = false
    }
    /// ω² and σ² from earlier results of a suite: σ² is the mean of nₜ/(nₜ − 1) · p̂ₜ(1 − p̂ₜ) over each harness's tasks
    /// run twice or more; ω² is the spread of dₜ between each two harnesses on a model, less the part their runs add,
    /// 2σ²/K. A figure that comes out 0, as of tasks all solved by all, says nothing, and the default stays.
    static func variances(_ history: [BenchResult], suite: String) -> Variances {
        var found = Variances()
        var within: [Double] = [], spreads: [(spread: Double, runs: Double)] = []
        for result in history where result.suite.id == suite {
            for model in result.models {
                let cells = result.harnesses.map { tally(result.runs(of: $0.id, model: model)) }.filter { !$0.isEmpty }
                for cell in cells {
                    for task in cell.values where task.runs >= 2 {
                        within.append(Double(task.runs) / Double(task.runs - 1) * task.share * (1 - task.share))
                    }
                }
                for (index, mine) in cells.enumerated() {
                    for theirs in cells.dropFirst(index + 1) {
                        let keys = Set(mine.keys).intersection(theirs.keys).sorted()
                        guard keys.count >= 2 else { continue }
                        let differences = keys.map { mine[$0]!.share - theirs[$0]!.share }
                        let mean = differences.reduce(0, +) / Double(keys.count)
                        let spread = differences.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(keys.count - 1)
                        let runs = keys.map { Double(mine[$0]!.runs + theirs[$0]!.runs) / 2 }.reduce(0, +) / Double(keys.count)
                        spreads.append((spread, runs))
                    }
                }
            }
        }
        if !within.isEmpty, case let sigma = within.reduce(0, +) / Double(within.count), sigma > 0 {
            found.within = sigma
            found.measured = true
        }
        if !spreads.isEmpty {
            let omega = spreads.map { max(0, $0.spread - 2 * found.within / $0.runs) }.reduce(0, +) / Double(spreads.count)
            if omega > 0 {
                found.between = omega
                found.measured = true
            }
        }
        return found
    }
    /// The smallest gap in success, as a share, that a run of `tasks` tasks each run `repeats` times tells from chance
    /// four times in five at p < 0.05: δ ≈ (1.96 + 0.84) · √((ω² + 2σ²/K) / n).
    static func smallestGap(tasks: Int, repeats: Int, variances: Variances = Variances()) -> Double? {
        guard tasks > 0, repeats > 0 else { return nil }
        return min(1, 2.8 * ((variances.between + 2 * variances.within / Double(repeats)) / Double(tasks)).squareRoot())
    }
    /// The plan's power in a sentence: "With 8 tasks run 3 times, only gaps of about 40 points can be told from
    /// chance. More tasks help more than more runs."
    static func power(tasks: Int, repeats: Int, variances: Variances = Variances()) -> String {
        guard tasks > 0, repeats > 0 else { return "" }
        let what = "With \(tasks) \(tasks == 1 ? "task" : "tasks") run " + (repeats == 1 ? "once" : "\(repeats) times")
        guard let gap = tellableGap(tasks: tasks, repeats: repeats, variances: variances) else {
            return what + ", no gap in success can be told from chance. More tasks help more than more runs."
        }
        return what + ", only gaps in success of about \(Int((gap * 100 / 5).rounded() * 5)) points or more can be told from chance. "
            + "More tasks help more than more runs."
    }

    // MARK: Runs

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
    /// The tasks that tell no harness apart: those every harness solved every time on every model, and those no run
    /// solved. In the suite's order. Only of a result that compares something: two harnesses, or two models.
    static func uniform(_ result: BenchResult) -> (solved: [String], unsolved: [String]) {
        guard result.harnesses.count > 1 || result.matrix else { return ([], []) }
        let left = Set(result.skipped.map(\.task))
        var solved: [String] = [], unsolved: [String] = []
        for task in result.suite.tasks where !left.contains(task) {
            let runs = result.counted.filter { $0.task == task }
            // Every harness on every model ran it: one that has not yet may still tell them apart.
            let cells = Set(runs.map { result.model(of: $0) + "|" + $0.harness })
            guard cells.count == result.harnesses.count * result.models.count else { continue }
            if runs.allSatisfy({ $0.outcome == .passed }) { solved.append(task) }
            else if runs.allSatisfy({ $0.outcome != .passed }) { unsolved.append(task) }
        }
        return (solved, unsolved)
    }

    /// Whether a run's last reply ended at the limit its harness had asked for, and after how many tokens where that is
    /// known. A result from before runs kept it has the stream's word and what the requests asked for.
    static func cutOff(_ run: BenchRun) -> (is: Bool, tokens: Int?) {
        if let cut = run.cut { return (true, cut) }
        guard BenchTrace.cutOff(run.stop) else { return (false, nil) }
        return (true, run.sampling?.first { ($0.tools ?? 0) > 0 && $0.maxTokens != nil }?.maxTokens)
    }
    /// The same in words: "Its last reply was cut off at 32,768 tokens".
    static func cutOff(_ tokens: Int?) -> String {
        "Its last reply was cut off" + (tokens.map { " at " + $0.formatted(.number.locale(Locale(identifier: "en_US"))) + " tokens" } ?? " at its limit")
    }

    /// Whether the model answered in words alone. An old result has no calls for a run whose harness didn't tell them: only
    /// where nothing was changed either is it known.
    static func wordsOnly(_ run: BenchRun) -> Bool { run.outcome == .failed && run.tools.calls == 0 && run.diff?.files == 0 }
    /// Whether the engine broke the reply off at a tool call that nobody could read, as oMLX says it.
    static func unread(_ run: BenchRun) -> Bool { run.error?.lowercased().contains("unrecoverable tool call") == true }
    /// How a run's error begins where the engine broke the reply off, for whatever reason. The engine's own words follow.
    static let brokenOff = "The engine broke off the model's reply: "

    /// Why a run did not pass, in the words a person choosing a harness uses. In the order they are told.
    enum Failure: String, CaseIterable, Sendable {
        case cut = "reply cut off"
        case crashed = "crashed"
        case limit = "out of time or turns"
        case memory = "stopped by the memory guard"
        case broke = "broke what worked"
        case words = "never used a tool"
        case unread = "unreadable tool call"
        case brokenOff = "reply broken off by the engine"
        case gaveUp = "changed nothing"
        case tools = "tool errors"
        case wrong = "wrong fix"
    }
    /// A run's reason for not passing, the first that fits. Nil for a run that passed or never reached the model.
    static func failure(_ run: BenchRun) -> Failure? {
        // A result from before has OpenCode's as crashed: its reason is what it is.
        if [.failed, .crashed].contains(run.outcome) {
            if cutOff(run).is { return .cut }
            if unread(run) { return .unread }
            if run.error?.hasPrefix(brokenOff) == true { return .brokenOff }
        }
        switch run.outcome {
        case .passed, .infra: return nil
        case .crashed, .unstarted: return .crashed
        case .timeout: return .limit
        case .memory: return .memory
        default: break
        }
        if run.limit != nil { return .limit }
        if wordsOnly(run) { return .words }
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
    /// Success is the rate over the tasks every pair ran.
    static func front(_ rows: [BenchSummary]) -> [BenchSummary] {
        let tried = rows.filter { $0.total > 0 }
        let solving = tried.filter { $0.passed > 0 }
        guard !solving.isEmpty else { return [] }
        let common = common(tried)
        func rate(_ row: BenchSummary) -> Double { row.rate(over: common) ?? 0 }
        return solving.filter { row in
            !solving.contains { other in
                other.id != row.id && rate(other) >= rate(row) - 1e-9 && (other.perSolved ?? .infinity) <= (row.perSolved ?? .infinity)
                    && (rate(other) > rate(row) + 1e-9 || (other.perSolved ?? .infinity) < (row.perSolved ?? .infinity))
            }
        }
        .sorted { (rate($0), -($0.perSolved ?? .infinity)) > (rate($1), -($1.perSolved ?? .infinity)) }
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
    /// Each task's runs that count and those that solved it, by task, or by model and task in a row of every model.
    var perTask: [String: BenchStats.Tally] = [:]
    /// The 95% interval of `rate`, clustered by task.
    var bounds: Bounds?
    struct Bounds: Equatable, Sendable {
        var low: Double
        var high: Double
    }
    var interval: (low: Double, high: Double)? { bounds.map { ($0.low, $0.high) } }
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
    /// Of these, those the model worked on, read anew or written, and those that came from the engine's cache.
    var worked: Double?
    var cachedTokens: Double?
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
    /// pass^k and pass@k for the largest k every task ran, where that is 2 or more.
    var passK: BenchStats.PassK?
    /// Why pass^k is not shown, where some tasks ran more often than others: "pass^3 needs every task run 3 times…".
    var passKNote: String?
    /// Why the runs that did not pass failed, most first: "3 wrong fix, 1 out of time or turns". Empty when all passed.
    var failed = ""

    var id: String { model.map { $0 + "|" + harness } ?? harness }
    /// The success rate: the mean over its tasks of each one's share of runs solved. Each task weighs the same,
    /// however often it ran. Nil without a run.
    var rate: Double? { BenchStats.rate(perTask) }
    /// The rate over some of its tasks: those every row compared ran.
    func rate(over tasks: Set<String>) -> Double? { BenchStats.rate(perTask, only: tasks) }
    /// The tasks it ran, and the fewest and most runs of one.
    var tasks: Int { perTask.count }
    var fewestRuns: Int { perTask.values.map(\.runs).min() ?? 0 }
    var mostRuns: Int { perTask.values.map(\.runs).max() ?? 0 }
    /// Seconds per task solved, counting the time of the runs that failed: success against speed in one figure, as a
    /// person who tries again feels it. Each task weighs the same, as in `rate`. Nil when it solved nothing.
    var perSolved: Double? { passed > 0 ? once.map { $0.wall / $0.solved } ?? wall / Double(passed) : nil }
    var tokensPerSolved: Double? {
        guard passed > 0, let tokens else { return nil }
        return once.map { $0.tokens / $0.solved } ?? tokens / Double(passed)
    }
    /// The same of the tokens the model worked on, which is what a harness costs, and of those from the cache, which cost next to
    /// nothing: together they are mostly the same prompt read again.
    var workedPerSolved: Double? {
        guard passed > 0, let worked else { return nil }
        return once.map { $0.worked / $0.solved } ?? worked / Double(passed)
    }
    var cachedPerSolved: Double? {
        guard passed > 0, let cachedTokens else { return nil }
        return once.map { $0.cached / $0.solved } ?? cachedTokens / Double(passed)
    }
    /// The seconds, tokens and tasks solved as if each task had run once, by the means of its runs. Only where some
    /// tasks ran more often than others, as after Repeat the Close Calls, which repeats those that go either way.
    var once: Once?
    struct Once: Equatable, Sendable {
        var wall = 0.0
        var tokens = 0.0
        var worked = 0.0
        var cached = 0.0
        var solved = 0.0
    }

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
            // A task on two models is two tasks.
            func task(_ run: BenchRun) -> String { model == nil && result.matrix ? result.model(of: run) + "|" + run.task : run.task }
            row.perTask = BenchStats.tally(runs, key: task)
            row.bounds = BenchStats.interval(row.perTask).map { Bounds(low: $0.low, high: $0.high) }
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
            row.crashes = runs.filter(\.outcome.crash).count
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
            row.worked = row.tokens == nil ? nil : served.map { Double($0.worked) }.reduce(0, +)
            row.cachedTokens = row.tokens == nil ? nil : served.map { Double($0.cached) }.reduce(0, +)
            if row.fewestRuns < row.mostRuns {
                row.once = runs.reduce(into: BenchSummary.Once()) { once, run in
                    let share = 1 / Double(row.perTask[task(run)]?.runs ?? 1)
                    once.wall += run.wall * share
                    once.tokens += Double(run.server.map { $0.prompt + $0.completion } ?? 0) * share
                    once.worked += Double(run.server?.worked ?? 0) * share
                    once.cached += Double(run.server?.cached ?? 0) * share
                    once.solved += run.outcome == .passed ? share : 0
                }
            }
            let measured = runs.filter { $0.regression != nil }, broke = measured.filter { ($0.regression ?? 0) > 0 }
            row.measured = measured.count
            row.regressions = broke.count
            row.brokenTests = broke.compactMap(\.regression).reduce(0, +)
            row.brokeBuild = broke.filter { $0.verdict.tests == 0 }.count
            // A task whose aim is a failing test says nothing by its tests ending red, nor by their ending green.
            let uses = runs.compactMap(\.testUse).filter { $0.aimsRed != true }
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
            if model != nil || !result.matrix {
                row.passK = BenchStats.passK(row.perTask)
                row.passKNote = BenchStats.passKNote(row.perTask)
            }
            return row
        }
    }
}

// MARK: Words

enum BenchFormat {
    /// "1 task", "4 tasks".
    static func tasks(_ count: Int) -> String { count == 1 ? "1 task" : "\(count) tasks" }
    /// What a program said, as a sentence among others.
    static func sentence(_ words: String) -> String { words.last.map { ".!?…".contains($0) } ?? true ? words : words + "." }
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
    /// The tokens a task solved took: "12K, 310K cached", those the model worked on first.
    static func worked(_ row: BenchSummary) -> String {
        tokens(row.workedPerSolved) + (row.cachedPerSolved.map { $0 >= 1 ? ", \(tokens($0)) cached" : "" } ?? "")
    }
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
    /// A share as a whole percentage: "92%", "–".
    static func share(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "–" }
        return "\(Int((value * 100).rounded()))%"
    }
    /// A row's interval: "88–100%", "–".
    static func interval(_ row: BenchSummary) -> String {
        row.interval.map { "\(Int(($0.low * 100).rounded()))–\(Int(($0.high * 100).rounded()))%" } ?? "–"
    }
    /// The runs of a task: "3", or "1–3" where tasks ran unevenly.
    static func runs(fewest: Int, most: Int) -> String { fewest == most ? "\(most)" : "\(fewest)–\(most)" }
    /// What a row's rate is over: "11 tasks, 3 runs each", "8 tasks, 1–3 runs each".
    static func scope(_ row: BenchSummary) -> String {
        let runs = runs(fewest: row.fewestRuns, most: row.mostRuns)
        return "\(row.tasks) \(row.tasks == 1 ? "task" : "tasks"), \(runs) \(runs == "1" ? "run" : "runs") each"
    }
    /// Runs left out for setup problems: "", "1 run left out (setup)".
    static func leftOut(_ row: BenchSummary) -> String {
        row.setup == 0 ? "" : "\(row.setup) \(row.setup == 1 ? "run" : "runs") left out (setup)"
    }
}

// MARK: Export

enum BenchExport {
    enum Kind: String, CaseIterable, Sendable { case csv, json, markdown, harbor, swebench
        /// The file's extension; Harbor's job is a folder, which has none.
        var fileExtension: String {
            switch self {
            case .markdown: "md"
            case .harbor: ""
            case .swebench: "json"
            default: rawValue
            }
        }
        var title: String {
            switch self {
            case .csv: "CSV"
            case .json: "JSON"
            case .markdown: "Markdown"
            case .harbor: "Harbor Job Folder"
            case .swebench: "SWE-bench Report"
            }
        }
        /// Whether it is a folder of files, not one file.
        var folder: Bool { self == .harbor }
    }

    /// `installed` as the window has it, so that a result that did not record whether its suite was a preview is
    /// marked as the window marks it. Harbor's job folder gives its job's `result.json`.
    static func text(_ result: BenchResult, as kind: Kind, installed: [String: String] = [:]) -> String {
        // Of the person's own tasks: figures alone, and nothing of the kinds that would hold their code.
        if result.suite.own { return OwnExport.text(result, as: kind) ?? "" }
        let text = switch kind {
        case .csv: csv(result)
        case .json: String(decoding: (try? BenchArchive.encoder.encode(placeless(result))) ?? Data(), as: UTF8.self)
        case .markdown: markdown(result, installed: installed)
        case .harbor: String(decoding: harbor(result)["result.json"] ?? Data(), as: UTF8.self)
        case .swebench: String(decoding: swebench(result), as: UTF8.self)
        }
        return nameless(text)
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
                      "done_while_red", "elided", "loops", "solved_at_s", "harness_version", "engine_version"].joined(separator: ",")]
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
                                 number(run.solvedAt), result.version(of: run), result.engineVersion(of: run)]
            lines.append(cells.map(field).joined(separator: ","))
        }
        lines.append("")
        // The rate is the mean over tasks of each one's share solved, its interval clustered by task; pass^k and
        // pass@k are shares, by the unbiased estimator.
        lines.append(["harness", "version", "passed", "runs", "rate", "interval_low", "interval_high", "median_s_passed", "median_s_all",
                      "prompt_per_task", "cached_per_task", "completion_per_task", "requests_per_task", "invalid_per_task",
                      "edit_failed_per_task", "retries", "timeouts", "crashes", "memory", "setup", "cold_start_s",
                      "cold_start_prompt", "model_peak_bytes", "mac_peak_bytes", "pressure",
                      "model", "s_per_solved", "tokens_per_solved", "runs_with_regressions", "tests_broken", "broke_build",
                      "runs_tests_known", "ran_tests", "ended_green", "done_while_red", "harness_peak_bytes", "pass_k", "pass_all_k",
                      "pass_any_k", "pass_k_tasks", "tasks", "runs_per_task", "worked_per_solved", "cached_per_solved"].joined(separator: ","))
        for row in BenchSummary.make(result) {
            // A harness that has no run that counts solved nothing and failed at nothing: its fields are empty, and "runs" says 0.
            let version = result.versionText(of: row.harness), ran = row.total > 0
            let cells: [Any?] = [row.harness, version, ran ? row.passed : nil, row.total, number(row.rate), number(row.interval?.low),
                                 number(row.interval?.high), number(row.medianPassed), number(row.medianAll), number(row.prompt),
                                 number(row.cached), number(row.completion), number(row.requests), number(row.invalid),
                                 number(row.editFailed), ran ? row.retries : nil, ran ? row.timeouts : nil, ran ? row.crashes : nil, ran ? row.memoryErrors : nil, row.setup,
                                 number(row.coldStart?.seconds), row.coldStart?.promptTokens, row.modelPeak, row.macPeak, ran ? row.pressure : nil,
                                 row.model ?? result.setup.model, number(row.perSolved), number(row.tokensPerSolved),
                                 row.measured > 0 ? row.regressions : nil, row.measured > 0 ? row.brokenTests : nil,
                                 row.measured > 0 ? row.brokeBuild : nil, ran ? row.testKnown : nil, row.testKnown > 0 ? row.tested : nil,
                                 row.testKnown > 0 ? row.green : nil, row.testKnown > 0 ? row.doneWhileRed : nil, row.harnessPeak,
                                 row.passK?.k, number(row.passK?.all), number(row.passK?.any), row.passK?.tasks, row.tasks,
                                 row.tasks > 0 ? BenchFormat.runs(fewest: row.fewestRuns, most: row.mostRuns) : nil, number(row.workedPerSolved), number(row.cachedPerSolved)]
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
            text += "- Engine: \(result.setup.engine)" + (result.engineVersionText.map { " (\($0))" } ?? "")
                + ", models " + BenchAdvisor.list(each) + ", each loaded in its turn\n"
        } else {
            text += "- Engine: \(result.setup.engine)" + (result.engineVersionText.map { " (\($0))" } ?? "")
                + ", model \(result.setup.model)" + (result.setup.window.map { ", \(Catalog.size($0)) context" } ?? "") + "\n"
        }
        text += "- Suite: \(result.suite.title) v\(result.suite.version)" + (result.suite.tier.map { ", \($0.title) tier" } ?? "")
            + (result.suite.isPreview(installed: installed) ? " (Preview)" : "") + ", \(BenchFormat.tasks(result.suite.tasks.count)), "
            + "\(result.settings.repeats) \(result.settings.repeats == 1 ? "repeat" : "repeats"), \(result.patienceWords.prefix(1).lowercased() + result.patienceWords.dropFirst())\n"
        if let close = result.settings.closeCalls, !close.isEmpty {
            text += "- Close calls, run \(result.settings.repeats + BenchPlan.closeCallRepeats) times: " + close.joined(separator: ", ") + "\n"
        }
        if result.state != .finished {
            text += "- State: \(result.state.rawValue), \(result.done) of \(result.planned) runs done, so the figures are partial\n"
        }
        text += "- Harnesses: " + result.harnesses.map { $0.name + (result.versionText(of: $0.id).map { " \($0)" } ?? "") }.joined(separator: ", ") + "\n"
        text += disclosure(result, installed: installed)
        text += "- Date: \(result.started.formatted(.iso8601.year().month().day()))\n\n"
        if result.matrix {
            text += "| Harness | " + models.joined(separator: " | ") + " |\n"
            text += "| --- |" + String(repeating: " --- |", count: models.count) + "\n"
            for harness in result.harnesses {
                let cells = models.map { model -> String in
                    guard let row = BenchSummary.make(result, model: model).first(where: { $0.harness == harness.id }), row.total > 0 else { return "–" }
                    return "\(BenchFormat.share(row.rate)) (\(BenchFormat.interval(row))), \(BenchFormat.duration(row.perSolved)) per solved"
                }
                text += "| \(harness.name) | " + cells.joined(separator: " | ") + " |\n"
            }
            text += "\n"
        }
        for model in result.matrix ? models.map(Optional.some) : [nil] {
            if let model { text += "## \(model)\n\n" }
            let rows = BenchSummary.make(result, model: model)
            // Solved is the mean over tasks of each one's share of runs solved; beside it what it is over, the runs it
            // counts and those left out for setup problems, and pass^k where every task ran k times.
            let passing = rows.contains { $0.passK != nil }
            text += "| Harness | Solved | 95% interval | Tasks × runs | Runs solved | Left out |" + (passing ? " pass^k |" : "")
                + " Median time (passed) | Time per solved | Tokens per solved | Broke tests | Ran tests | Invalid calls / task | Failed edits / task | Cold start | Peak model memory | Peak harness memory |\n"
            text += "| --- | --- | --- | --- | --- | --- |" + (passing ? " --- |" : "") + " --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n"
            for row in rows {
                let cold = row.coldStart?.ok == false ? "failed"
                    : row.coldStart.flatMap(\.seconds).map { BenchFormat.duration($0) + (row.coldStart?.promptTokens.map { ", \(BenchFormat.tokens($0)) tokens" } ?? "") } ?? "–"
                let scope = row.tasks > 0 ? "\(row.tasks) × \(BenchFormat.runs(fewest: row.fewestRuns, most: row.mostRuns))" : "–"
                let away = result.leftOut(row.harness, on: row.model ?? result.setup.model)
                let left = [away ? "After its warm-up" : "", row.setup > 0 ? "\(row.setup) setup" : ""].filter { !$0.isEmpty }.joined(separator: ", ")
                var pass = ""
                if passing {
                    pass = row.passK.map { all in
                        "pass^\(all.k) \(BenchFormat.share(all.all))" + (abs(all.any - all.all) > 0.005 ? ", pass@\(all.k) \(BenchFormat.share(all.any))" : "")
                    } ?? "–"
                    pass += " | "
                }
                text += "| \(row.name) | \(BenchFormat.share(row.rate)) | \(BenchFormat.interval(row)) | \(scope) | \(row.total > 0 ? "\(row.passed)/\(row.total)" : "–") | \(left.isEmpty ? "None" : left) | \(pass)"
                    + "\(BenchFormat.duration(row.medianPassed)) | "
                    + "\(BenchFormat.duration(row.perSolved)) | \(BenchFormat.worked(row)) | \(BenchFormat.broke(row)) | \(BenchFormat.tested(row)) | "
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
        text += "\n" + methods(result) + "\n"
        return text
    }

    /// How the figures were made, in one paragraph: the metric, the tasks and runs, the interval, the test, patience,
    /// what was left out, and the versions and models.
    static func methods(_ result: BenchResult) -> String {
        let rows = BenchSummary.make(result).filter { $0.total > 0 }
        let tasks = Set(rows.flatMap { $0.perTask.keys.map { $0.components(separatedBy: "|").last ?? $0 } }).count
        let fewest = rows.map(\.fewestRuns).min() ?? 0, most = rows.map(\.mostRuns).max() ?? 0
        let runs = BenchFormat.runs(fewest: fewest, most: most)
        var text = "Methods: Solved is the mean over tasks of the share of each task's runs that solved it, so that each task weighs the same; "
            + "\(tasks) \(tasks == 1 ? "task" : "tasks"), \(runs) \(runs == "1" ? "run" : "runs") of each per harness"
            + (result.matrix ? " and model" : "") + ". "
        text += "The 95% interval is a Wilson interval on the Korn–Graubard effective sample size, with the task as the cluster and t on "
            + "\(max(tasks - 1, 1)) degrees of freedom (as Inspect AI does; Miller, arXiv 2411.00640); with one run of each task it is the Wilson interval of the runs. "
        text += "Two harnesses are compared over the tasks both ran, by the mean difference of their shares with a 95% t interval and an exact sign-flip "
            + "permutation test over tasks; the best is ranked over the tasks every harness ran, and no gap is called over fewer than \(BenchStats.fewestTasks) tasks. "
        if rows.contains(where: { $0.passK != nil }) { text += "pass^k and pass@k are the unbiased estimates, for k the fewest runs of a task. " }
        text += "\(result.patienceWords), up to \(result.settings.maxTurns) turns. "
        let setup = result.runs.filter { $0.outcome == .infra }.count
        let lost = Set(result.runs.filter { $0.outcome == .infra }.map(result.cell(of:))).subtracting(result.counted.map(result.cell(of:))).count
        text += setup == 0 ? "No run was left out for a setup problem" : "\(setup) \(setup == 1 ? "run was" : "runs were") left out for setup problems"
            + (lost > 0 ? ", and \(lost) \(lost == 1 ? "run of a harness has" : "runs of a harness have") none that counts in \(lost == 1 ? "its" : "their") place" : "")
        let left = result.skipped.filter { result.suite.tasks.contains($0.task) }
        text += left.isEmpty ? ". " : "; \(left.count) of the suite's \(result.suite.tasks.count) tasks did not run, as this Mac lacks what they need. "
        text += "Suite \(result.suite.title) v\(result.suite.version)" + (result.suite.tier.map { ", \($0.title) tier" } ?? "") + "; "
            + result.harnesses.map { $0.name + (result.versionText(of: $0.id).map { " \($0)" } ?? "") }.joined(separator: ", ")
            + "; \(result.setup.engine)" + (result.engineVersionText.map { " \($0)" } ?? "")
            + "; " + (result.matrix ? "models " : "model ") + BenchAdvisor.list(result.models) + "."
        return text
    }
}

// MARK: The advisor

/// What the results say, in plain words, by fixed rules over the stored figures. It speaks only where the data
/// supports it, and says how sure it is.
struct BenchAdvice: Equatable, Sendable, Identifiable {
    enum Kind: String, Sendable {
        case best, cost, models, pair, power, repeats, reliability, health, regressions, tests, crashes, overhead, tools, memory, limits, stale
        /// Runs on a hot Mac or on battery, whose times say less.
        case conditions
        /// A harness or the engine that changed its version between the runs, so that its figures are of two.
        case mixed
        /// A harness whose tasks were not run on a model, as its warm-up failed or the model called no tool.
        case leftOut
        /// A harness's tool that failed every time it was called, so that its figures are of a harness without it.
        case dead
        /// The kinds that decide, in the order the card shows them before Show All: the winner on each model, what was left out, a version
        /// that changed on the way, what broke, who ran the tests, the prompt read before each task, and why a gap can't be called.
        static let lead: [Kind] = [.best, .dead, .leftOut, .mixed, .regressions, .tests, .overhead, .power, .crashes]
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
        advice += dead(result)
        advice += mixed(result)
        if let power = power(result) { advice.append(power) }
        advice += repeated(result, each)
        if let health = health(result) { advice.append(health) }
        advice += crashes(result, pooled)
        advice += regressions(pooled)
        advice += tests(pooled)
        if let first = each.first, let overhead = overhead(result, first.1, model: result.matrix ? first.0 : nil) { advice.append(overhead) }
        for (model, rows) in each { advice += tools(rows, model: result.matrix ? model : nil) }
        if let memory = memory(result, pooled) { advice.append(memory) }
        advice += limits(result, pooled)
        advice += stale(result, installed: installed)
        advice += comparability(result, installed: installed)
        return result.suite.own ? OwnNote.advice(advice, for: result) : advice
    }

    /// The tools that never worked, a line for each harness, with what they said: only that tells whose fault it was. The
    /// reader has to know it before anything else about that harness.
    static func dead(_ result: BenchResult) -> [BenchAdvice] {
        let tools = Dictionary(grouping: BenchStats.deadTools(result), by: \.harness)
        return result.harnesses.compactMap { harness in
            guard let dead = tools[harness.id], !dead.isEmpty else { return nil }
            let calls = dead.reduce(0) { $0 + $1.calls }, error = dead.compactMap(\.error).first.map { " (" + $0.prefix(80) + ")" } ?? ""
            let what = dead.count == 1 && dead[0].tool == "search" ? "search" : "\(list(dead.map(\.tool).sorted()))"
            let line = "\(harness.name)'s \(what) failed every time, in \(calls) calls\(error), so it worked without."
            return BenchAdvice(kind: .dead, text: line + " A tool that never works is seldom the model's fault: read \(harness.name)'s figures with that in mind.", line: line)
        }
    }

    /// The winner on a model: by the rate over the tasks every harness ran there, then by time. Each gap behind it is
    /// told by the test over the tasks both ran.
    private static func best(_ result: BenchResult, _ rows: [BenchSummary], model: String) -> BenchAdvice? {
        let common = BenchStats.common(rows)
        func rate(_ row: BenchSummary) -> Double { row.rate(over: common) ?? 0 }
        let ranked = rows.sorted { (rate($0), -($0.medianPassed ?? .infinity)) > (rate($1), -($1.medianPassed ?? .infinity)) }
        let of = result.matrix ? model : nil
        guard let first = ranked.first, first.passed > 0 else {
            // Runs that crashed say nothing of the model. When nothing else ran, what crashed them is the advice.
            guard rows.contains(where: { $0.crashes < $0.total }) else { return nil }
            return BenchAdvice(kind: .best, text: "No harness solved a task with \(model). A larger model may be needed.", model: of,
                               line: "No harness solved a task. A larger model may be needed.")
        }
        // "of 8 tasks", "of 11 tasks run 3 times": what the rates are over.
        let tasks = common.count
        let counts = rows.flatMap { row in common.compactMap { row.perTask[$0]?.runs } }
        let runs = BenchFormat.runs(fewest: counts.min() ?? 1, most: counts.max() ?? 1)
        let over = "of \(tasks) \(tasks == 1 ? "task" : "tasks")" + (runs == "1" ? "" : " run \(runs) times")
        let median = first.medianPassed.map { (runs == "1" ? "" : ",") + " in a median \(BenchFormat.duration($0))" } ?? ""
        var text = "With \(model), \(first.name) solved \(BenchFormat.share(rate(first))) \(over)" + median + "."
        guard ranked.count > 1 else {
            return BenchAdvice(kind: .best, text: text, confidence: nil, harness: first.harness, model: of,
                               line: "\(first.name) solved \(BenchFormat.share(rate(first))) \(over)\(median).")
        }
        let comparisons = ranked.dropFirst().map { BenchStats.compare(first.harness, $0.harness, in: result, model: result.matrix ? model : nil) }
        // Those that solved as much as the first: a tie, which the line says as such, with who was quicker.
        let level = ranked.dropFirst().filter { abs(rate($0) - rate(first)) < 1e-9 }
        let ties = ranked.dropFirst().filter { row in rate(row) < rate(first) - 1e-9 && comparisons.first { $0.b == row.harness }?.confidence == .tie }
        let behind = ranked.dropFirst().filter { row in rate(row) < rate(first) - 1e-9 && comparisons.first { $0.b == row.harness }?.confidence != .tie }
        let confidence = ties.isEmpty && level.isEmpty
            ? (comparisons.allSatisfy { $0.confidence == .clear } ? .clear : .likely) : BenchStats.Confidence.tie
        if !level.isEmpty {
            // "Claude Code solved 50% as well, in a median 3 min 42 s." "OpenCode and Pi each solved 100% as well."
            text += " " + list(level.map(\.name)) + (level.count == 1 ? " solved" : " each solved") + " \(BenchFormat.share(rate(first))) as well"
                + (level.count == 1 ? (level[0].medianPassed.map { ", in a median \(BenchFormat.duration($0))" } ?? "") : "") + "."
        }
        if !ties.isEmpty {
            text += " " + list(ties.map { "\($0.name) (\(BenchFormat.share(rate($0))))" }) + (ties.count == 1 ? " is" : " are")
                + " not clearly behind: over \(tasks) tasks, that is a tie."
        }
        if !behind.isEmpty {
            text += " " + list(behind.map { "\($0.name) solved \(BenchFormat.share(rate($0)))" }) + "."
        }
        // The nearest behind, task by task: the mean gap, its interval and how likely it is by chance.
        if let next = ranked.dropFirst().first(where: { rate($0) < rate(first) - 1e-9 }), let gap = comparisons.first(where: { $0.b == next.harness }) {
            text += " " + said(gap, first.name, next.name)
        }
        let all = Set(rows.flatMap(\.perTask.keys))
        if all.count > tasks {
            let out = all.count - tasks
            text += " \(out) of the \(all.count) tasks did not run with every harness and \(out == 1 ? "is" : "are") left out of this."
        }
        // The rates are in the grid and the table: the line says who, how quickly, and who is too close to call.
        // Every task of each one named: a row level with the first may have more runs that count, one whose setup
        // problem ran again, or a result that stopped before its runs were done.
        let every = ([first] + level).allSatisfy { $0.passed == $0.total }
        let share = BenchFormat.share(rate(first)) + " of the " + (all.count > tasks ? "\(tasks) tasks that every harness ran" : "tasks")
        var line: String
        if level.isEmpty {
            // "The most" only where that is clear: a likely gap is wrong in up to one case in five.
            line = "\(first.name) solved \(every ? "every task" : confidence == .clear ? "the most" : share)" + (first.medianPassed.map { ", in a median \(BenchFormat.duration($0))" } ?? "")
        } else {
            // "Codex and Claude Code solved every task; Codex took a median 1 min 30 s, Claude Code 3 min 42 s."
            // As above, "the most" only where every other is clearly behind.
            let apart = !behind.isEmpty && ties.isEmpty && behind.allSatisfy { row in comparisons.first { $0.b == row.harness }?.confidence == .clear }
            line = list(([first] + level).map(\.name)) + (every ? " solved every task" : apart ? " solved the most" : " each solved \(share)")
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

    /// A gap task by task, with every figure: "Task by task, Pi solved 25 points more than OpenCode (95% interval −3 to
    /// 53 points, p = 0.13 by a sign-flip test over 8 tasks)."
    static func said(_ gap: BenchStats.Comparison, _ a: String, _ b: String) -> String {
        func points(_ value: Double) -> String {
            let whole = Int((value * 100).rounded())
            return whole < 0 ? "−\(-whole)" : "\(whole)"
        }
        var text = "Task by task, \(a) solved \(points(abs(gap.mean))) points \(gap.mean >= 0 ? "more" : "less") than \(b)"
        var figures: [String] = []
        if let low = gap.low, let high = gap.high { figures.append("95% interval \(points(low)) to \(points(high)) points") }
        figures.append((gap.p < 0.001 ? "p < 0.001" : String(format: "p = %.2g", gap.p)) + " by a sign-flip test over \(gap.tasks) \(gap.tasks == 1 ? "task" : "tasks")")
        text += " (" + figures.joined(separator: ", ") + ")."
        return text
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
        var line = per + "nobody can be said to be quicker."
        if let gap = BenchStats.timeGap(result), let last = rows.first(where: { $0.harness == gap.slowest }), let first = rows.first(where: { $0.harness == gap.quickest }) {
            if gap.sure {
                text += String(format: " Over the %d tasks that all of them ran, %@ took %.1f× as long as %@: harnesses that are alike differ as much less than one time in twenty.", gap.tasks, last.name, gap.ratio, first.name)
                line = per + String(format: "%@ took %.1f× as long as %@", last.name, gap.ratio, first.name)
                let pairs = slower(result, last.harness, than: first.harness)
                if pairs.tasks >= 3 {
                    let on = "longer on \(pairs.slower) of \(pairs.tasks) tasks"
                    text += " Task by task, \(last.name) took \(on), by the median of the runs that passed."
                    line += ", and " + on
                }
                line += "."
            } else {
                text += " \(gap.tasks) \(gap.tasks == 1 ? "task is" : "tasks are") too few to say that one takes longer: harnesses that are alike differ as much more than one time in twenty."
                line = per + "\(gap.tasks == 1 ? "1 task is" : "\(gap.tasks) tasks are") too few to say who is quicker."
            }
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
            // Over the tasks it ran on every model.
            let common = BenchStats.common(rows)
            func rate(_ row: BenchSummary) -> Double { row.rate(over: common) ?? 0 }
            let ranked = rows.sorted { (rate($0), -($0.perSolved ?? .infinity)) > (rate($1), -($1.perSolved ?? .infinity)) }
            let first = ranked[0]
            guard first.passed > 0, let best = first.model else {
                sentences.append("\(harness.name) solved no task on any of the models.")
                none.append(harness.name)
                continue
            }
            var text = "\(harness.name) solved most on \(best), \(BenchFormat.share(rate(first))) of \(common.count) \(common.count == 1 ? "task" : "tasks")"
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
                text += "; on \(model) \(BenchFormat.share(rate(row))), \(verdict)"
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
        let common = BenchStats.common(rows.filter { $0.total > 0 })
        func solved(_ row: BenchSummary) -> String { "\(BenchFormat.share(row.rate(over: common))) of \(common.count) \(common.count == 1 ? "task" : "tasks")" }
        func said(_ row: BenchSummary) -> String {
            "\(row.name) on \(row.model ?? "") (\(solved(row)), \(BenchFormat.duration(row.perSolved)) per task solved)"
        }
        func named(_ row: BenchSummary) -> String { "\(row.name) on \(ordinal(row.model ?? "", in: result))" }
        if front.count == 1 {
            return BenchAdvice(kind: .pair, text: "No pair solved more in less time than \(first.name) on \(model): \(solved(first)), "
                               + "\(BenchFormat.duration(first.perSolved)) per task solved.", harness: first.harness,
                               line: "No pair solved more in less time than \(named(first)).")
        }
        let names = front.map(named)
        return BenchAdvice(kind: .pair, text: "No one pair is best at both: " + list(front.map(said)) + ". Each solved more, or took less time, than every other.",
                           line: "No pair beats " + names.dropLast().joined(separator: ", ") + " or " + names.last! + " at both success and time.")
    }

    /// Too few tasks to call a gap in success, said plainly: what such a run is good for, and what would do. The test is
    /// over tasks, so no number of repeats makes up for too few of them.
    private static func power(_ result: BenchResult) -> BenchAdvice? {
        var most = 0, compared = false
        for model in result.models {
            let ids = result.harnesses.map(\.id).filter { !result.runs(of: $0, model: model).isEmpty }
            for (index, a) in ids.enumerated() {
                for b in ids.dropFirst(index + 1) {
                    compared = true
                    most = max(most, BenchStats.compare(a, b, in: result, model: model).tasks)
                }
            }
        }
        for harness in result.harnesses where result.matrix {
            for (index, a) in result.models.enumerated() {
                for b in result.models.dropFirst(index + 1) {
                    compared = true
                    most = max(most, BenchStats.compareModels(a, b, harness: harness.id, in: result).tasks)
                }
            }
        }
        guard compared, most > 0, most < BenchStats.fewestTasks else { return nil }
        let what = "\(most) \(most == 1 ? "task" : "tasks")"
        return BenchAdvice(kind: .power, text: "With \(what), no gap in success can be called, however often each runs: the test is over tasks, and it takes "
                           + "at least \(BenchStats.fewestTasks) that one solved more often than the other. What this run tells is time, tokens, broken "
                           + "tests and tool fit. To tell success apart, run Standard or Full: more tasks help more than more runs.",
                           line: "With \(what), no gap in success can be called, however often they run: run Standard or Full for that.")
    }

    /// What the repeats add: that the close calls were run again, and pass^3, the tasks solved every time, on each model.
    private static func repeated(_ result: BenchResult, _ each: [(String, [BenchSummary])]) -> [BenchAdvice] {
        var advice: [BenchAdvice] = []
        if let close = result.settings.closeCalls, !close.isEmpty {
            let times = result.settings.repeats + BenchPlan.closeCallRepeats
            let others = result.settings.repeats == 1 ? "once" : "\(result.settings.repeats) times"
            advice.append(BenchAdvice(kind: .repeats, text: "The close calls were run \(times) times: \(close.count) of the \(result.suite.tasks.count) tasks, "
                                      + "where the harnesses disagreed or a run solved part. The others ran \(others). Each task weighs the same "
                                      + "in the rates however often it ran, and pass^k needs every task run k times: Repeat Every Task keeps them even.",
                                      line: "The close calls ran \(times) times (\(close.count) of \(result.suite.tasks.count) tasks), the others \(others); "
                                      + "each task still weighs the same."))
        }
        for (model, rows) in each {
            // The same k for each: the fewest runs any of them has of every task.
            let ready = rows.filter { $0.passK != nil }
            guard let k = ready.compactMap(\.passK?.k).min(), ready.count == rows.count || ready.count > 1 else { continue }
            let reliable = ready.compactMap { row in BenchStats.passK(row.perTask, k: k).map { (row, $0) } }
                .sorted { ($0.1.all, $0.0.rate ?? 0) > ($1.1.all, $1.0.rate ?? 0) }
            let parts = list(reliable.map { "\($0.0.name) \(BenchFormat.share($0.1.all))" })
            let tasks = reliable.map(\.1.tasks).max() ?? 0
            var text = (result.matrix ? "On \(model), tasks" : "Tasks") + " solved in all \(k) of \(k) runs (pass^\(k)), by the unbiased estimate over "
                + "\(tasks) \(tasks == 1 ? "task" : "tasks"): " + parts + "."
            // pass@k where it says more than pass^k: a task solved some of the time.
            let some = reliable.filter { $0.1.any - $0.1.all > 0.005 }
            if !some.isEmpty {
                text += " In at least one of \(k) (pass@\(k)): " + list(some.map { "\($0.0.name) \(BenchFormat.share($0.1.any))" }) + "."
            }
            advice.append(BenchAdvice(kind: .reliability, text: text, model: result.matrix ? model : nil,
                                      line: "Solved in all \(k) runs (pass^\(k)): " + parts + "."))
        }
        return advice
    }

    /// Tasks that tell no harness apart: solved by every harness every time, on every model, or by none ever.
    private static func health(_ result: BenchResult) -> BenchAdvice? {
        let (solved, unsolved) = BenchStats.uniform(result)
        guard !solved.isEmpty || !unsolved.isEmpty else { return nil }
        let ran = result.suite.tasks.filter { task in !result.skipped.contains { $0.task == task } }.count
        let several = result.harnesses.count > 1
        let who = several ? "by every harness " : ""
        let on = result.matrix ? " on every model" : ""
        let apart = several ? "no harness" : "no model"
        func count(_ tasks: [String]) -> String {
            tasks.count == ran && ran > 1 ? "All \(ran) tasks were" : "\(tasks.count) \(tasks.count == 1 ? "task was" : "tasks were")"
        }
        // "4 tasks were solved by every harness every time: they tell no harness apart."
        var line: String
        if unsolved.isEmpty {
            line = count(solved) + " solved \(who)every time\(on)"
        } else if solved.isEmpty {
            line = count(unsolved) + " solved by none" + (several ? " of the harnesses" : "") + on
        } else {
            line = count(solved) + " solved \(who)every time\(on), and \(unsolved.count) by none"
        }
        line += (solved.count + unsolved.count == 1 ? ": it tells " : ": they tell ") + apart + " apart."
        var text = line
        if !solved.isEmpty { text += " Solved every time: " + list(solved) + "." }
        if !unsolved.isEmpty { text += " Never solved: " + list(unsolved) + "." }
        text += " They raise every rate alike, and the test over tasks passes over them."
        return BenchAdvice(kind: .health, text: text, line: line)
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
            guard let server = run.server, server.reading > 0 else { return nil }
            return (Double(max(0, server.prompt - server.cached)), server.reading)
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
            if pairs.count >= 2, let slow = BenchStats.median(pairs.map(\.0)), let fast = BenchStats.median(pairs.map(\.1)), fast > 0, slow / fast >= 1.3,
               let gap = BenchStats.timeGap(result, model: model), gap.sure, gap.slowest == heaviest.0.harness {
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
            if let reason = result.runs(of: row.harness).last(where: \.outcome.crash)?.error {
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

    /// What changed its version between the runs of a result that was gone on with: its figures are of both.
    private static func mixed(_ result: BenchResult) -> [BenchAdvice] {
        func advice(_ name: String, _ ran: [(version: String, runs: Int)], _ whose: String) -> BenchAdvice? {
            guard ran.count > 1 else { return nil }
            let each = list(ran.map { "\($0.version) (\($0.runs) \($0.runs == 1 ? "run" : "runs"))" })
            return BenchAdvice(kind: .mixed, text: "\(name) changed between the runs: \(each). \(whose) figures are of \(ran.count == 2 ? "both" : "all \(ran.count)") versions together. "
                               + "Run it again to measure one.", line: "\(name) changed between the runs: \(each).")
        }
        return result.harnesses.compactMap { advice($0.name, result.versions(of: $0.id), "Its") }
            + [advice(result.setup.engine, result.engineVersions, "The")].compactMap { $0 }
    }

    static func stale(_ result: BenchResult, installed: [String: String]) -> [BenchAdvice] {
        var advice: [BenchAdvice] = []
        for harness in result.harnesses {
            guard let then = result.versions(of: harness.id).last?.version ?? harness.version, let now = installed[harness.id], now != then else { continue }
            advice.append(BenchAdvice(kind: .stale, text: "\(harness.name) changed since this result (\(then) → \(now)). Run it again to compare."))
        }
        if let then = result.engineVersions.last?.version ?? result.setup.version, let now = installed["engine"], now != then {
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

    /// The last verdict in one line, for Settings: "With Qwen3-Coder-30B: Pi 88% in 3 min, OpenCode 75%, Claude Code 75%, 14 Dec".
    /// A result of several models says its first model's, and how many more it ran on.
    static func verdict(_ result: BenchResult) -> String {
        let model = result.models[0]
        let tried = BenchSummary.make(result, model: result.matrix ? model : nil).filter { $0.total > 0 }
        let common = BenchStats.common(tried)
        func rate(_ row: BenchSummary) -> Double { row.rate(over: common) ?? 0 }
        let rows = tried.sorted { (rate($0), -($0.medianPassed ?? .infinity)) > (rate($1), -($1.medianPassed ?? .infinity)) }
        guard !rows.isEmpty else { return "" }
        let parts = rows.enumerated().map { index, row in
            "\(row.name) \(BenchFormat.share(rate(row)))" + (index == 0 ? row.medianPassed.map { " in \(BenchFormat.duration($0))" } ?? "" : "")
        }
        let more = result.models.count - 1
        return "With \(model)" + (more > 0 ? " (and \(more) more \(more == 1 ? "model" : "models"))" : "") + ": "
            + parts.joined(separator: ", ") + ", " + BenchFormat.day(result.started)
    }
}
