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
    var coldStart: BenchColdStart?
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
    }
    struct Settings: Equatable, Sendable, Codable {
        var repeats: Int
        var patience: Double
        var order = "rotated"
        var maxTurns: Int
        var keeping = BenchSandbox.Keeping.week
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
    /// Every cell, as many as were planned.
    var planned: Int { suite.tasks.count * harnesses.count * settings.repeats }
    var done: Int { Set(runs.filter(\.outcome.counts).map(\.id)).count }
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
    /// tasks is never called.
    enum Confidence: String, Equatable, Sendable, Codable { case tie, likely, clear }
    struct Comparison: Equatable, Sendable {
        var a: String
        var b: String
        /// Pairs of the same task and repeat where one passed and the other did not.
        var wins: Int
        var losses: Int
        var p: Double
        var confidence: Confidence
    }
    static func compare(_ a: String, _ b: String, in result: BenchResult) -> Comparison {
        var wins = 0, losses = 0
        let theirs = Dictionary(result.runs(of: b).map { ("\($0.task)/\($0.repeat)", $0) }, uniquingKeysWith: { $1 })
        for run in result.runs(of: a) {
            guard let other = theirs["\(run.task)/\(run.repeat)"] else { continue }
            if run.outcome == .passed && other.outcome != .passed { wins += 1 }
            if run.outcome != .passed && other.outcome == .passed { losses += 1 }
        }
        let p = signTest(wins, losses), gap = abs(wins - losses)
        var confidence = Confidence.tie
        if gap >= 3 || result.settings.repeats > 1 {
            if p < 0.05 { confidence = .clear } else if p <= 0.25 && gap >= 2 { confidence = .likely }
        }
        return Comparison(a: a, b: b, wins: wins, losses: losses, p: p, confidence: confidence)
    }
}

/// One harness's row of the summary table.
struct BenchSummary: Equatable, Sendable, Identifiable {
    var harness: String
    var name: String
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
    var largestPrompt: Int?
    var firstPrompt: Int?
    var score: Double?

    var id: String { harness }
    var rate: Double? { total > 0 ? Double(passed) / Double(total) : nil }

    static func make(_ result: BenchResult) -> [BenchSummary] {
        result.harnesses.map { harness in
            let runs = result.runs(of: harness.id), all = result.runs.filter { $0.harness == harness.id }
            var row = BenchSummary(harness: harness.id, name: harness.name)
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
            row.coldStart = harness.coldStart
            row.modelPeak = runs.compactMap(\.memory.modelPeak).max()
            row.macPeak = runs.compactMap(\.memory.macPeak).max()
            let levels = ["normal", "warning", "critical"]
            row.pressure = runs.map(\.memory.pressure).max { (levels.firstIndex(of: $0) ?? 0) < (levels.firstIndex(of: $1) ?? 0) } ?? "normal"
            row.largestPrompt = runs.compactMap(\.largestPrompt).max()
            row.firstPrompt = harness.coldStart?.promptTokens ?? BenchStats.median(runs.compactMap(\.firstPrompt).map(Double.init)).map { Int($0) }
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
}

// MARK: Export

enum BenchExport {
    enum Kind: String, CaseIterable, Sendable { case csv, json, markdown
        var fileExtension: String { self == .markdown ? "md" : rawValue }
        var title: String { self == .csv ? "CSV" : self == .json ? "JSON" : "Markdown" }
    }

    static func text(_ result: BenchResult, as kind: Kind) -> String {
        switch kind {
        case .csv: csv(result)
        case .json: String(decoding: (try? BenchArchive.encoder.encode(result)) ?? Data(), as: UTF8.self)
        case .markdown: markdown(result)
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
                      "contended", "files_changed", "lines_added", "lines_removed", "error"].joined(separator: ",")]
        for run in result.runs {
            let cells: [Any?] = [run.task, run.harness, run.repeat, run.order, run.outcome.rawValue, run.score.map { String(format: "%.3f", $0) },
                                 run.verdict.tests, run.verdict.total, run.verdict.editedTests, number(run.wall), number(run.firstReply),
                                 number(run.server?.prefill), number(run.server?.generation), run.server?.requests, run.server?.prompt,
                                 run.server?.cached, run.server?.completion, run.reported.calls, run.reported.input, run.reported.cacheRead,
                                 run.reported.output, run.firstPrompt, run.largestPrompt, run.tools.calls, run.tools.invalid,
                                 run.tools.editFailed, run.tools.commandFailed, run.tools.denied, run.retries, run.compactions, run.turns,
                                 run.stop, run.limit, run.memory.modelPeak, run.memory.harnessPeak, run.memory.macPeak, run.memory.pressure,
                                 run.memory.swapGrowth, run.thermal, run.contended, run.diff?.files, run.diff?.added, run.diff?.removed, run.error]
            lines.append(cells.map(field).joined(separator: ","))
        }
        lines.append("")
        lines.append(["harness", "version", "passed", "runs", "rate", "wilson_low", "wilson_high", "median_s_passed", "median_s_all",
                      "prompt_per_task", "cached_per_task", "completion_per_task", "requests_per_task", "invalid_per_task",
                      "edit_failed_per_task", "retries", "timeouts", "crashes", "memory", "setup", "cold_start_s",
                      "cold_start_prompt", "model_peak_bytes", "mac_peak_bytes", "pressure"].joined(separator: ","))
        for row in BenchSummary.make(result) {
            let version = result.harnesses.first { $0.id == row.harness }?.version
            let cells: [Any?] = [row.harness, version, row.passed, row.total, number(row.rate), number(row.interval?.low),
                                 number(row.interval?.high), number(row.medianPassed), number(row.medianAll), number(row.prompt),
                                 number(row.cached), number(row.completion), number(row.requests), number(row.invalid),
                                 number(row.editFailed), row.retries, row.timeouts, row.crashes, row.memoryErrors, row.setup,
                                 number(row.coldStart?.seconds), row.coldStart?.promptTokens, row.modelPeak, row.macPeak, row.pressure]
            lines.append(cells.map(field).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The summary table, and the Mac, the model and the versions: ready for an issue or a post.
    static func markdown(_ result: BenchResult) -> String {
        var text = "# Harness Benchmark: \(result.setup.model)\n\n"
        text += "- Mac: \(result.mac.chip), \(result.mac.memoryGB) GB, macOS \(result.mac.macOS)"
            + (result.mac.power == "battery" ? ", on battery" : "") + (result.mac.lowPower ? ", Low Power Mode" : "") + "\n"
        text += "- Engine: \(result.setup.engine)" + (result.setup.version.map { " (\($0))" } ?? "")
            + ", model \(result.setup.model)" + (result.setup.window.map { ", \(Catalog.size($0)) context" } ?? "") + "\n"
        text += "- Suite: \(result.suite.title) v\(result.suite.version), \(result.suite.tasks.count) tasks, "
            + "\(result.settings.repeats) \(result.settings.repeats == 1 ? "repeat" : "repeats"), patience \(String(format: "%g", result.settings.patience))×\n"
        if result.state != .finished {
            text += "- State: \(result.state.rawValue), \(result.done) of \(result.planned) runs done, so the figures are partial\n"
        }
        text += "- Harnesses: " + result.harnesses.map { $0.name + ($0.version.map { " \($0)" } ?? "") }.joined(separator: ", ") + "\n"
        text += "- Date: \(result.started.formatted(.iso8601.year().month().day()))\n\n"
        text += "| Harness | Passed | 95% interval | Median time (passed) | Prompt / task | Output / task | Requests / task | Invalid calls / task | Failed edits / task | Cold start | Peak model memory |\n"
        text += "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n"
        for row in BenchSummary.make(result) {
            let interval = row.interval.map { String(format: "%.0f–%.0f%%", $0.low * 100, $0.high * 100) } ?? "–"
            let cold = row.coldStart.flatMap(\.seconds).map { BenchFormat.duration($0) + (row.coldStart?.promptTokens.map { ", \(BenchFormat.tokens($0)) tokens" } ?? "") } ?? "–"
            text += "| \(row.name) | \(row.passed)/\(row.total) | \(interval) | \(BenchFormat.duration(row.medianPassed)) | "
                + "\(BenchFormat.tokens(row.prompt)) | \(BenchFormat.tokens(row.completion)) | \(row.requests.map { String(format: "%.0f", $0) } ?? "–") | "
                + "\(row.invalid.map { String(format: "%.1f", $0) } ?? "–") | \(row.editFailed.map { String(format: "%.1f", $0) } ?? "–") | "
                + "\(cold) | \(BenchFormat.memory(row.modelPeak)) |\n"
        }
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
    enum Kind: String, Sendable { case best, crashes, overhead, tools, memory, limits, stale }
    var kind: Kind
    var text: String
    var confidence: BenchStats.Confidence?
    /// The harness it recommends, for a button that makes it the project's.
    var harness: String?
    var id: String { kind.rawValue + text }
}

enum BenchAdvisor {
    /// `installed` gives each harness's version on this Mac now, and the engine's and the suite's, to say what changed.
    static func advise(_ result: BenchResult, installed: [String: String] = [:]) -> [BenchAdvice] {
        let rows = BenchSummary.make(result).filter { $0.total > 0 }
        var advice: [BenchAdvice] = []
        if let best = best(result, rows) { advice.append(best) }
        advice += crashes(result, rows)
        if let overhead = overhead(result, rows) { advice.append(overhead) }
        advice += tools(rows)
        if let memory = memory(result, rows) { advice.append(memory) }
        advice += limits(result, rows)
        advice += stale(result, installed: installed)
        return advice
    }

    private static func best(_ result: BenchResult, _ rows: [BenchSummary]) -> BenchAdvice? {
        let ranked = rows.sorted { ($0.passed, -($0.medianPassed ?? .infinity)) > ($1.passed, -($1.medianPassed ?? .infinity)) }
        guard let first = ranked.first, first.passed > 0 else {
            // Runs that crashed say nothing of the model. When nothing else ran, what crashed them is the advice.
            guard rows.contains(where: { $0.crashes < $0.total }) else { return nil }
            return BenchAdvice(kind: .best, text: "No harness solved a task with \(result.setup.model). A larger model may be needed.")
        }
        let tasks = first.total
        var text = "With \(result.setup.model), \(first.name) solved \(first.passed) of \(tasks)"
            + (first.medianPassed.map { " in a median \(BenchFormat.duration($0))" } ?? "") + "."
        guard ranked.count > 1 else { return BenchAdvice(kind: .best, text: text, confidence: nil, harness: first.harness) }
        let comparisons = ranked.dropFirst().map { BenchStats.compare(first.harness, $0.harness, in: result) }
        let ties = ranked.dropFirst().filter { row in comparisons.first { $0.b == row.harness }?.confidence == .tie }
        let behind = ranked.dropFirst().filter { row in comparisons.first { $0.b == row.harness }?.confidence != .tie }
        let confidence = ties.isEmpty ? (comparisons.allSatisfy { $0.confidence == .clear } ? .clear : .likely) : BenchStats.Confidence.tie
        if !ties.isEmpty {
            text += " " + list(ties.map { "\($0.name) (\($0.passed))" }) + (ties.count == 1 ? " is" : " are")
                + " not clearly behind: with \(tasks) runs each, that is a tie."
        }
        if !behind.isEmpty {
            text += " " + list(behind.map { "\($0.name) solved \($0.passed)" }) + "."
        }
        return BenchAdvice(kind: .best, text: text, confidence: confidence, harness: confidence == .tie ? nil : first.harness)
    }

    private static func overhead(_ result: BenchResult, _ rows: [BenchSummary]) -> BenchAdvice? {
        // The prefill speed the engine measured, over every run: prompt tokens it read, not those from its cache.
        let read = result.counted.compactMap { run -> (Double, Double)? in
            guard let server = run.server, server.prefill > 0 else { return nil }
            return (Double(max(0, server.prompt - server.cached)), server.prefill)
        }
        let speed = read.isEmpty ? nil : read.map(\.0).reduce(0, +) / read.map(\.1).reduce(0, +)
        let prompts = rows.compactMap { row in row.firstPrompt.map { (row, $0) } }.sorted { $0.1 > $1.1 }
        guard let heaviest = prompts.first, heaviest.1 >= 2000 else { return nil }
        var text = "\(heaviest.0.name) sends a \(BenchFormat.tokens(heaviest.1))-token prompt before any task"
        if let speed, speed > 0 {
            text += ": \(BenchFormat.duration(Double(heaviest.1) / speed)) at this model's prefill of \(Int(speed.rounded())) tok/s"
        }
        text += "."
        if let lightest = prompts.last, lightest.0.harness != heaviest.0.harness, Double(heaviest.1) >= 1.5 * Double(lightest.1) {
            text += " \(lightest.0.name) sends \(BenchFormat.tokens(lightest.1))."
            // Speed on the tasks both solved, so that a faster failure does not count.
            let mine = Dictionary(result.runs(of: heaviest.0.harness).filter { $0.outcome == .passed }.map { ("\($0.task)/\($0.repeat)", $0.wall) }, uniquingKeysWith: { $1 })
            let pairs = result.runs(of: lightest.0.harness).filter { $0.outcome == .passed }.compactMap { run in
                mine["\(run.task)/\(run.repeat)"].map { ($0, run.wall) }
            }
            if pairs.count >= 2, let slow = BenchStats.median(pairs.map(\.0)), let fast = BenchStats.median(pairs.map(\.1)), fast > 0, slow / fast >= 1.3 {
                text += String(format: " On the tasks both solved, %@ took %.1f× as long.", heaviest.0.name, slow / fast)
            }
        }
        return BenchAdvice(kind: .overhead, text: text, confidence: .clear)
    }

    private static func tools(_ rows: [BenchSummary]) -> [BenchAdvice] {
        let troubled = rows.filter { ($0.invalid ?? 0) + ($0.editFailed ?? 0) >= 1 }.sorted { ($0.invalid ?? 0) + ($0.editFailed ?? 0) > ($1.invalid ?? 0) + ($1.editFailed ?? 0) }
        guard let worst = troubled.first else { return [] }
        let invalid = Int(((worst.invalid ?? 0) * Double(worst.total)).rounded()), failed = Int(((worst.editFailed ?? 0) * Double(worst.total)).rounded())
        var parts: [String] = []
        if invalid > 0 { parts.append("\(invalid) malformed tool \(invalid == 1 ? "call" : "calls")") }
        if failed > 0 { parts.append("\(failed) \(failed == 1 ? "edit" : "edits") that did not apply") }
        var text = "With this model, \(worst.name) made " + parts.joined(separator: " and ") + " in \(worst.total) \(worst.total == 1 ? "run" : "runs")."
        if let cleanest = rows.min(by: { ($0.invalid ?? 0) + ($0.editFailed ?? 0) < ($1.invalid ?? 0) + ($1.editFailed ?? 0) }),
           cleanest.harness != worst.harness {
            let count = Int((((cleanest.invalid ?? 0) + (cleanest.editFailed ?? 0)) * Double(cleanest.total)).rounded())
            text += " \(cleanest.name) made \(count == 0 ? "none" : String(count)): its tools suit this model better."
        }
        return [BenchAdvice(kind: .tools, text: text, confidence: .clear)]
    }

    private static func memory(_ result: BenchResult, _ rows: [BenchSummary]) -> BenchAdvice? {
        let pressed = result.counted.filter { $0.memory.pressure != "normal" }.count
        let largest = rows.compactMap(\.largestPrompt).max()
        var parts: [String] = []
        if let peak = rows.compactMap(\.macPeak).max(), pressed > 0 {
            parts.append("The Mac used up to \(BenchFormat.memory(peak)) of \(result.mac.memoryGB) GB, with memory pressure in \(pressed) \(pressed == 1 ? "run" : "runs").")
        }
        if let largest, let window = result.setup.window, largest * 2 <= window {
            parts.append("No run used more than \(Chat.size(largest)) of the \(Catalog.size(window)) context window: a smaller window would leave room.")
        }
        let guard_ = result.counted.filter { $0.outcome == .memory }.count
        if guard_ > 0 { parts.insert("\(result.setup.engine)'s memory guard stopped \(guard_) \(guard_ == 1 ? "run" : "runs").", at: 0) }
        guard !parts.isEmpty else { return nil }
        return BenchAdvice(kind: .memory, text: parts.joined(separator: " "), confidence: .clear)
    }

    /// A harness whose runs crashed: a crash says something of the harness or of how it was started, not of the
    /// model, so it is named apart, with the reason its last crashed run gave.
    private static func crashes(_ result: BenchResult, _ rows: [BenchSummary]) -> [BenchAdvice] {
        rows.filter { $0.crashes > 0 }.map { row in
            let every = row.crashes == row.total
            var text = every ? "\(row.name) crashed in \(row.total == 1 ? "its run" : "all \(row.total) runs")"
                : "\(row.name) crashed in \(row.crashes) of \(row.total) runs"
            if let reason = result.runs(of: row.harness).last(where: { $0.outcome == .crashed })?.error {
                text += (row.crashes == 1 ? ", saying: " : ", the last saying: ") + reason.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            }
            text += every ? ". Its tasks were not tried, so this says nothing of the model. The run's details and its Event Log show why."
                : ". The run's details and its Event Log show why."
            return BenchAdvice(kind: .crashes, text: text)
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
        if let suite = installed["suite"], suite != String(result.suite.version) {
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
    static func verdict(_ result: BenchResult) -> String {
        let rows = BenchSummary.make(result).filter { $0.total > 0 }.sorted { ($0.passed, -($0.medianPassed ?? .infinity)) > ($1.passed, -($1.medianPassed ?? .infinity)) }
        guard !rows.isEmpty else { return "" }
        let parts = rows.enumerated().map { index, row in
            "\(row.name) \(row.passed)/\(row.total)" + (index == 0 ? row.medianPassed.map { " in \(BenchFormat.duration($0))" } ?? "" : "")
        }
        return "With \(result.setup.model): " + parts.joined(separator: ", ") + ", " + BenchFormat.day(result.started)
    }
}
