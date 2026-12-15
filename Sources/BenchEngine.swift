import Foundation
import SQLite3

/// Token and time totals of the engine's own count: what it served, whoever asked.
struct BenchUsage: Equatable, Sendable, Codable {
    var requests = 0
    var prompt = 0
    var completion = 0
    var cached = 0
    /// Seconds spent reading prompts, and writing replies.
    var prefill = 0.0
    var generation = 0.0

    static func - (a: BenchUsage, b: BenchUsage) -> BenchUsage {
        BenchUsage(requests: a.requests - b.requests, prompt: a.prompt - b.prompt, completion: a.completion - b.completion,
                   cached: a.cached - b.cached, prefill: a.prefill - b.prefill, generation: a.generation - b.generation)
    }
    var isEmpty: Bool { requests == 0 && prompt == 0 && completion == 0 }
}

/// What the benchmark needs of the engine on this Mac that serves the model, and nothing more: how a harness is started on a
/// model, loading and unloading, whether it is busy, the model's memory, and the engine's own count of tokens.
/// `make` fills it in from the app's `Engine`: a harness starts through the engine's command with `omlx-cli`'s
/// interface, as a chat does. Only oMLX keeps a count of tokens and says what its models take; another engine says
/// nil there, and a result then names what is missing.
struct BenchEngine: Sendable {
    /// Its name, as results and the window say it.
    var name: String
    /// Where harnesses reach it on this Mac. The sandbox lets a run talk to this port and no other.
    var port: Int?
    /// The command that starts a harness on a model, up to and with the `--` after which the harness's own words
    /// go. Nil when this engine cannot start that harness.
    var launch: @Sendable (_ tool: String, _ model: String) -> [String]?
    /// How the harness names the model when it is asked for it in its own words: OpenCode's `-m omlx/M`.
    var reference: @Sendable (_ tool: String, _ model: String) -> String
    /// The models and their state, measured against what a harness needs.
    var catalog: @Sendable (_ tool: String) async -> Catalog
    var load: @Sendable (String) async -> Outcome
    var unload: @Sendable (String) async -> Outcome
    /// Requests it is answering or holding. Nil when it does not say.
    var busy: @Sendable () async -> Int?
    /// The memory its models take now, in bytes. Nil when it does not say.
    var memory: @Sendable () async -> Int?
    /// Its own count since a moment, over every model. Nil when it keeps none, or it cannot be read now.
    var usage: @Sendable (_ since: Date) -> BenchUsage?
    /// Its version, for the result. Nil when it does not say.
    var version: @Sendable () async -> String?
    /// Whether it runs on this Mac. The sandbox lets a run reach this Mac's port alone, so one on another computer
    /// cannot be measured.
    var local = true

    /// The app's engine of the moment. oMLX's own figures come from its usage history and its admin routes.
    static func make(_ engine: any Engine, settings: @escaping @Sendable () -> LocalSettings? = { try? LocalSettings.load() },
                     history: URL = Usage.database) -> BenchEngine {
        if let omlx = engine as? OMLXEngine { return .omlx(cli: omlx.cli, settings: settings, history: history) }
        let loads = engine.has(.loadUnload)
        return BenchEngine(
            name: engine.name,
            port: engine.port(),
            launch: { tool, model in
                guard Harness.valid(tool), printable(model), !model.hasPrefix("-"), EngineRun.refusal(tool, on: engine) == nil else { return nil }
                return engine.runner + ["launch", tool, "--model", model, "--"]
            },
            // The app's recipes name their provider for every harness that is told one.
            reference: { _, model in Recipe.provider + "/" + model },
            catalog: { await engine.catalog(for: $0) },
            // An engine that loads on the first request has nothing to be asked first.
            load: { loads ? await engine.change(.load, $0) : .done },
            unload: { loads ? await engine.change(.unload, $0) : .done },
            busy: { await engine.activity() },
            memory: { nil },
            usage: { _ in nil },
            version: { nil },
            local: engine.local)
    }

    /// oMLX: its command-line tool starts harnesses as chats do, and its usage history is the count of tokens.
    static func omlx(cli: String, settings: @escaping @Sendable () -> LocalSettings? = { try? LocalSettings.load() },
                     history: URL = Usage.database) -> BenchEngine {
        BenchEngine(
            name: "oMLX",
            port: settings()?.port,
            launch: { tool, model in
                guard Harness.valid(tool), printable(model), !model.hasPrefix("-") else { return nil }
                // Claude Code's background and sub-agent calls go to the same model as its main one, so that
                // nothing waits for a second model to load and every token is counted against this one.
                let tiers = Harness.named(tool).tiered ? ["--haiku", model, "--sonnet", model, "--opus", model] : []
                return [cli, "launch", tool, "--model", model] + tiers + ["--"]
            },
            reference: { _, model in "omlx/" + model },
            catalog: { await Catalog.fetch($0) },
            load: { await Catalog.change(.load, $0) },
            unload: { await Catalog.change(.unload, $0) },
            busy: { await Catalog.activity() },
            memory: { await BenchEngine.omlxMemory(settings: settings()) },
            usage: { BenchEngine.totals(at: history, since: $0) },
            version: { await BenchEngine.omlxVersion(cli: cli) })
    }

    /// Every model's totals in the hours since `since` began, from oMLX's usage history, read only.
    static func totals(at url: URL, since: Date) -> BenchUsage? {
        let hour = Int64(since.timeIntervalSince1970) / 3600 * 3600
        return Usage.consult(url) { database -> BenchUsage? in
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let query = """
                SELECT SUM(requests), SUM(prompt_tokens), SUM(completion_tokens), SUM(cached_tokens),
                       SUM(prefill_seconds), SUM(generation_seconds)
                FROM model_usage_hourly WHERE timestamp_hour >= ?1
                """
            guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else { return nil }
            sqlite3_bind_int64(statement, 1, hour)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return BenchUsage(requests: Int(sqlite3_column_int64(statement, 0)), prompt: Int(sqlite3_column_int64(statement, 1)),
                              completion: Int(sqlite3_column_int64(statement, 2)), cached: Int(sqlite3_column_int64(statement, 3)),
                              prefill: sqlite3_column_double(statement, 4), generation: sqlite3_column_double(statement, 5))
        }
    }

    /// `model_memory_used` from `/admin/api/activity`, the figure oMLX's own window shows: the whole process while
    /// its memory guard runs, else what its models take.
    static func memory(_ data: Data) -> Int? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let used = (json["model_memory_used"] as? NSNumber)?.doubleValue, used.isFinite, used >= 0, used < 1e15 else { return nil }
        return Int(used)
    }
    static func omlxMemory(settings: LocalSettings?) async -> Int? {
        guard let settings, let data = await Catalog.admin("/admin/api/activity", settings: settings) else { return nil }
        return memory(data)
    }
    /// What `omlx-cli --version` prints: "omlx 0.8.6rc2" and the like.
    static func omlxVersion(cli: String) async -> String? {
        guard let text = await BenchProcess.output([cli, "--version"], environment: env),
              let line = text.split(whereSeparator: \.isNewline).last?.trimmingCharacters(in: .whitespaces),
              printable(line), line.count <= 60 else { return nil }
        return line
    }
}

/// The engine's count of one run: taken before it starts, and after it ends once the engine has written it all down.
enum BenchLedger {
    /// oMLX writes its history every few seconds. After a run, the totals are read until they have held still this
    /// long, and no longer than `patience`.
    static let still: Duration = .seconds(6)
    static let patience: Duration = .seconds(20)

    /// The totals once they stop changing. Nil when the engine keeps none.
    @concurrent static func settled(_ read: @escaping @Sendable () -> BenchUsage?, still: Duration = still,
                                    patience: Duration = patience, step: Duration = .milliseconds(500)) async -> BenchUsage? {
        let clock = ContinuousClock(), began = clock.now
        var last = read(), since = clock.now
        guard last != nil else { return nil }
        while clock.now - began < patience {
            try? await Task.sleep(for: step)
            let now = read()
            if now != last { last = now; since = clock.now }
            else if clock.now - since >= still { break }
        }
        return last
    }
}
