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

/// The files outside a run's folders that an engine's launcher writes as it starts a harness, which the run may
/// therefore write too, and the variables that point the harness at them. oMLX writes OpenCode's settings in the home
/// folder, whatever XDG_CONFIG_HOME says. The runner puts each file back as it was once the run is over, so that
/// nothing the run wrote there reaches the person's next session.
struct BenchOutside: Equatable, Sendable {
    var files: [String] = []
    var environment: [String: String] = [:]
}

/// What the benchmark needs of the engine on this Mac that serves the model, and nothing more: how a harness is started on a
/// model, loading and unloading, whether it is busy, the model's memory, and the engine's own count of tokens.
/// `make` fills it in from the app's `Engine`: a harness starts through the engine's command with `omlx-cli`'s
/// interface, as a chat does. Only oMLX keeps a count of tokens and says what its models take; another engine says
/// nil there, and a result then names what is missing.
struct BenchEngine: Sendable {
    /// Its name, as results and the window say it.
    var name: String
    /// Where harnesses reach it on this Mac: the benchmark's proxy, or with `SHELLSTAR_BENCH_DIRECT=1` for checks, the
    /// engine's own port. The sandbox lets a run talk to this port and no other.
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
    /// What a harness's start needs outside the run's own folders. See `BenchOutside`.
    var outside: @Sendable (_ tool: String) -> BenchOutside = { _ in BenchOutside() }
    /// Done before each run, outside the sandbox: a file of the app's own that the start reads is put in place.
    var prepare: @Sendable (_ tool: String) -> Void = { _ in }
    /// The benchmark's proxy, which runs reach the engine through: `port` is then its port, and `usage` its count of
    /// the requests it forwarded. Nil when runs reach the engine directly. See `BenchProxy`.
    var proxy: BenchProxy?
    /// The engine's own count of every client's requests, beside the proxy's of the run's own: oMLX's usage history,
    /// which then says whether another client used the engine during a run. Nil when the engine keeps none.
    var count: (@Sendable (_ since: Date) -> BenchUsage?)?

    /// Whether runs reach the engine without the proxy: only for checks, by `SHELLSTAR_BENCH_DIRECT=1`.
    static var direct: Bool { env["SHELLSTAR_BENCH_DIRECT"] == "1" }
    /// The variable that tells the app's helper, inside a run, where the proxy is.
    static let proxyVariable = "SHELLSTAR_BENCH_PROXY"

    /// The app's engine of the moment, behind a proxy of the benchmark's own: runs reach the proxy alone, and its count
    /// of tokens and time is the same on every engine. oMLX's model memory comes from its admin routes, which the app
    /// asks and a run can't, and its usage history says whether another client used it during a run.
    static func make(_ engine: any Engine, settings: @escaping @Sendable () -> LocalSettings? = { try? LocalSettings.load() },
                     history: URL = Usage.database, direct: Bool = BenchEngine.direct) -> BenchEngine {
        if let omlx = engine as? OMLXEngine { return .omlx(cli: omlx.cli, settings: settings, history: history, direct: direct) }
        let loads = engine.has(.loadUnload)
        let made = BenchEngine(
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
            local: engine.local,
            // The endpoint's key, which the app's own launcher takes from the app in a chat, it takes from the run's
            // environment here: a run is in no chat, and its sandbox keeps it from the app's socket.
            outside: { _ in
                guard let key = (engine as? EndpointEngine)?.key, !key.isEmpty else { return BenchOutside() }
                return BenchOutside(environment: [Recipe.keyVariable: key])
            },
            // The app's own launcher gives Pi its provider in a file of the app's, which a run cannot write.
            prepare: { tool in
                guard tool == "pi" else { return }
                try? Recipe.write(Data(Recipe.piExtension.utf8), to: Store().dir.appendingPathComponent(Recipe.piFile))
            })
        guard !direct, made.local, let port = made.port else { return made }
        let host: String, key: String, extra: Set<BenchProxy.Route>
        switch engine {
        case let ollama as OllamaEngine:
            (host, key, extra) = (ollama.base.host ?? "127.0.0.1", "", BenchProxy.ollama)
        case let endpoint as EndpointEngine:
            (host, key, extra) = (endpoint.settings.host, endpoint.key, BenchProxy.endpoint)
        default:
            (host, key, extra) = ("127.0.0.1", "", [])
        }
        return made.proxied(host: host, port: port, key: key, extra: extra) { proxy in
            // The app's helper, inside the run, asks the proxy in place of the engine, with the run's token as its key.
            { _ in BenchOutside(environment: [Recipe.keyVariable: proxy.token, proxyVariable: "http://127.0.0.1:\(proxy.port)"]) }
        }
    }

    /// The same engine behind a proxy of its own, which the runs reach in place of the engine: its port and its count
    /// are the proxy's. When the proxy can't listen, nothing can start: a run never reaches the engine directly.
    func proxied(host: String, port: Int, key: String, extra: Set<BenchProxy.Route>,
                 outside: (BenchProxy) -> @Sendable (String) -> BenchOutside) -> BenchEngine {
        var copy = self
        guard let proxy = try? BenchProxy(host: host, port: port, key: key, extra: extra) else {
            copy.port = nil
            copy.launch = { _, _ in nil }
            return copy
        }
        copy.proxy = proxy
        copy.port = proxy.port
        copy.usage = { proxy.usage(since: $0) }
        copy.outside = outside(proxy)
        return copy
    }

    /// oMLX: its command-line tool starts harnesses as chats do, and its usage history is the count of tokens.
    static func omlx(cli: String, settings: @escaping @Sendable () -> LocalSettings? = { try? LocalSettings.load() },
                     history: URL = Usage.database, direct: Bool = BenchEngine.direct) -> BenchEngine {
        let found = settings()
        let made = BenchEngine(
            name: "oMLX",
            port: found?.port,
            launch: { tool, model in
                guard Harness.valid(tool), printable(model), !model.hasPrefix("-") else { return nil }
                // Claude Code's background and sub-agent calls go to the same model as its main one, so that
                // nothing waits for a second model to load and every token is counted against this one.
                let tiers = Harness.named(tool).tiered ? ["--haiku", model, "--sonnet", model, "--opus", model] : []
                return [cli, "launch", tool, "--model", model] + tiers + ["--"]
            },
            reference: { _, model in "omlx/" + model },
            // The app's own requests, outside the runs, go to oMLX itself, by the same settings as the rest.
            catalog: { await Catalog.fetch($0, settings: settings()) },
            load: { await Catalog.change(.load, $0, settings: settings()) },
            unload: { await Catalog.change(.unload, $0, settings: settings()) },
            busy: { await Catalog.activity(settings: settings()) },
            memory: { await BenchEngine.omlxMemory(settings: settings()) },
            usage: { BenchEngine.totals(at: history, since: $0) },
            version: { await BenchEngine.omlxVersion(cli: cli) },
            outside: omlxOutside)
        guard !direct, let found, ServerLink.loopback(found.host) else { return made }
        // The proxy holds oMLX's key, which also opens its admin routes; a run gets the proxy's token. oMLX's launcher
        // asks the proxy for the server's health and the model's window, and points the harness at it.
        var proxied = made.proxied(host: found.host, port: found.port, key: found.token, extra: []) { _ in omlxOutside }
        guard let proxy = proxied.proxy else { return proxied }
        proxied.launch = { tool, model in
            guard var words = made.launch(tool, model) else { return nil }
            words.insert(contentsOf: ["--host", "127.0.0.1", "--port", String(proxy.port), "--api-key", proxy.token], at: 5)
            return words
        }
        // oMLX's own history still counts every client's requests: more there than through the proxy is another's.
        proxied.count = { BenchEngine.totals(at: history, since: $0) }
        return proxied
    }
    /// oMLX writes OpenCode's provider into `~/.config/opencode/opencode.json` before it starts it, as it does for a
    /// chat. OpenCode reads its other settings from the run's own folder, and that file from `OPENCODE_CONFIG`.
    @Sendable static func omlxOutside(_ tool: String) -> BenchOutside {
        guard tool == "opencode" else { return BenchOutside() }
        let file = home + "/.config/opencode/opencode.json"
        return BenchOutside(files: [file], environment: ["OPENCODE_CONFIG": file])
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
