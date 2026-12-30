import Foundation
import SQLite3
import Synchronization

/// Token and time totals of the engine's own count: what it served, whoever asked.
struct BenchUsage: Equatable, Sendable, Codable {
    var requests = 0
    var prompt = 0
    var completion = 0
    var cached = 0
    /// Seconds spent reading prompts, and writing replies.
    var prefill = 0.0
    var generation = 0.0
    /// The part of `completion` that no reply reported: of replies cut off before their end, reckoned from what they had
    /// streamed. Nil where every reply said its own, and in a result from before it was kept, which left such tokens out.
    var streamed: Int?
    /// The part of `prefill` spent on prompts whose length no reply said, as theirs. Nil where there was none.
    var unread: Double?

    /// What the model worked on: the prompt it read anew, not from its cache, and what it wrote.
    var worked: Int { max(0, prompt - cached) + completion }
    /// Seconds spent reading the prompt tokens that are counted.
    var reading: Double { max(0, prefill - (unread ?? 0)) }

    static func - (a: BenchUsage, b: BenchUsage) -> BenchUsage {
        BenchUsage(requests: a.requests - b.requests, prompt: a.prompt - b.prompt, completion: a.completion - b.completion,
                   cached: a.cached - b.cached, prefill: a.prefill - b.prefill, generation: a.generation - b.generation,
                   streamed: a.streamed.map { $0 - (b.streamed ?? 0) }.flatMap { $0 > 0 ? $0 : nil },
                   unread: a.unread.map { $0 - (b.unread ?? 0) }.flatMap { $0 > 0 ? $0 : nil })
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

/// What one run's start needs beyond the engine's command, which `BenchEngine.prepare` puts in place outside the
/// sandbox: words that go after `launch`, and variables.
struct BenchStart: Equatable, Sendable {
    var words: [String] = []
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
    /// Done before each run, outside the sandbox, which lets a run write only to its own folders: what the start reads
    /// and the run can't write is put in place, a file of the app's own or one in the run's home folder. `window` is
    /// the model's context window, `environment` the run's. What it returns goes after `launch`, and into the run's
    /// environment.
    var prepare: @Sendable (_ tool: String, _ model: String, _ window: Int?, _ cell: BenchSandbox.Cell,
                            _ environment: [String: String]) async -> BenchStart = { _, _, _, _, _ in BenchStart() }
    /// Asks a loaded model for one tool call, outside the runs, and says what came of it (`ToolProbe`). Nil where the
    /// engine can't be asked, as in the checks: no question is then asked.
    var question: (@Sendable (_ model: String) async -> ToolProbe.Result)?
    /// How many tokens a second a loaded model writes, outside the runs (`BenchPace`). Nil as `question`, or untimed.
    var pace: (@Sendable (_ model: String) async -> Double?)?
    /// Seconds the question may take: a model that thinks first writes up to `ToolProbe.limit` tokens, a slow one for minutes.
    static let questionPatience = 240.0
    /// Files outside the run's folders that a run must not read: oMLX's settings, which hold its key.
    var secrets: [String] = []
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
        var made = BenchEngine(
            name: engine.name,
            port: engine.port(),
            launch: { tool, model in
                guard Harness.valid(tool), printable(model), !model.hasPrefix("-"),
                      BenchEngine.refusal(tool, on: engine, benchmark: !direct) == nil else { return nil }
                // OpenClaw starts with a config of the benchmark's own (see `openclawStart`).
                if tool == "openclaw" { return ["openclaw"] }
                return engine.runner + ["launch", tool, "--model", model, "--"]
            },
            // The app's recipes name their provider for every harness that is told one. Codex is told the model alone.
            reference: { tool, model in tool == "codex" ? model : Recipe.provider + "/" + model },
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
            // The app's own launcher gives Pi, Oh My Pi and Qwen Code files of the app's, which a run cannot write.
            // OpenClaw is told the proxy, or with `SHELLSTAR_BENCH_DIRECT=1` the engine itself, and the key the run has.
            prepare: { tool, model, window, cell, environment in
                if tool == "openclaw" {
                    let base = environment[proxyVariable] ?? engine.target?.base ?? ""
                    return BenchEngine.openclawStart(model: model, window: window, cell: cell, base: base, key: nil, environment: environment)
                }
                await BenchEngine.ready(tool, model, engine: engine, environment: environment)
                return BenchStart()
            })
        if made.local, let target = engine.target {
            let route: ToolProbe.Route = target.wires.contains(.chat) ? .chat : target.wires.contains(.messages) ? .messages : .responses
            let asking = BenchEngine.asking(base: target.base, key: target.key, route: route)
            made.question = asking.question
            made.pace = asking.pace
        }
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

    /// The two questions the app asks of a loaded model before its runs, at the engine itself.
    private static func asking(base: String, key: String, route: ToolProbe.Route)
        -> (question: @Sendable (String) async -> ToolProbe.Result, pace: @Sendable (String) async -> Double?) {
        @Sendable func request(_ model: String) -> ToolProbe.Request {
            ToolProbe.Request(base: base, key: key, route: route, model: model, patience: questionPatience)
        }
        return ({ await ToolProbe.send(request($0)) }, { await BenchPace.measure(request($0)) })
    }

    /// Why the benchmark can't start a harness on an engine other than oMLX, nil when it can: a chat's reason, but for
    /// OpenClaw, which the benchmark starts with a config of its own (see `openclawStart`) and which needs chat
    /// completions alone. `benchmark`: through the benchmark's proxy (see `EngineRun.refusal`).
    static func refusal(_ tool: String, on engine: any Engine, benchmark: Bool = false) -> String? {
        // It starts the server of one model after another's, and counts nothing that a run could be measured by.
        if engine.kind == .splash { return "The benchmark does not run on Splash yet" }
        guard tool == "openclaw" else { return EngineRun.refusal(tool, on: engine, benchmark: benchmark) }
        let name = engine.target?.name ?? engine.name
        return engine.target?.wires.contains(.chat) == true ? nil
            : "\(Harness.named(tool).name) needs chat completions at /v1/chat/completions, which \(name) does not answer."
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

    /// Writes the files of the app's own that its helper writes as it starts Pi, Oh My Pi or Qwen Code, before the
    /// run, which can't write them: the helper inside the run finds them as it would write them, and writes nothing.
    /// Copilot CLI's providers file, which goes in the run's own folder, is written here too, the same way.
    /// The start is worked out as the helper works it out, with the run's environment, and only its files are kept.
    @concurrent static func ready(_ tool: String, _ model: String, engine given: any Engine, environment: [String: String],
                                  folder: URL = Store().dir) async {
        // On oMLX only those its own launcher does not start: it writes theirs as it starts them.
        guard ["pi", "omp", "qwen", "copilot"].contains(tool), !(given.kind == .omlx && Harness.named(tool).integrated) else { return }
        let run = EngineRun.proxied(given, environment: environment)
        var engine = run ?? given
        if let endpoint = engine as? EndpointEngine { engine = await endpoint.examined() }
        let catalog = await engine.catalog(for: tool)
        guard catalog.state == .ready else { return }
        _ = EngineRun.plan(EngineRun.Launch(tool: tool, model: model), on: engine, context: catalog.model(model)?.limit,
                           models: catalog.models.map { ($0.id, $0.limit) }, folder: folder, environment: environment,
                           benchmark: run != nil)
    }

    /// oMLX: its command-line tool starts the harnesses it has an integration for as chats do, the app's helper the
    /// others, and its usage history is the count of tokens.
    static func omlx(cli: String, settings: @escaping @Sendable () -> LocalSettings? = { try? LocalSettings.load() },
                     history: URL = Usage.database, direct: Bool = BenchEngine.direct, helper: String = Engines.helper,
                     instructions: CodexInstructions = .shared) -> BenchEngine {
        let found = settings()
        // By the settings it was given, as every other request of the benchmark's to oMLX.
        let asking = found.flatMap { ServerLink.loopback($0.host) ? BenchEngine.asking(base: $0.address, key: $0.token, route: .chat) : nil }
        let made = BenchEngine(
            name: "oMLX",
            port: found?.port,
            launch: { tool, model in
                guard Harness.valid(tool), printable(model), !model.hasPrefix("-") else { return nil }
                // oMLX's integration for OpenClaw writes `~/.openclaw` and starts a gateway and OpenClaw's terminal
                // interface: OpenClaw starts with a config of the benchmark's own (see `openclawStart`).
                if tool == "openclaw" { return ["openclaw"] }
                // A harness oMLX has no integration for starts through the app's helper, with the app's recipe.
                guard Harness.named(tool).integrated else { return [helper, "--run", "omlx", "launch", tool, "--model", model, "--"] }
                // Claude Code's background and sub-agent calls go to the same model as its main one, so that
                // nothing waits for a second model to load and every token is counted against this one.
                let tiers = Harness.named(tool).tiered ? ["--haiku", model, "--sonnet", model, "--opus", model] : []
                return [cli, "launch", tool, "--model", model] + tiers + ["--"]
            },
            reference: { tool, model in tool == "codex" ? model : tool == "openclaw" ? Recipe.provider + "/" + model : "omlx/" + model },
            // The app's own requests, outside the runs, go to oMLX itself, by the same settings as the rest.
            catalog: { await Catalog.fetch($0, settings: settings()) },
            load: { await Catalog.change(.load, $0, settings: settings()) },
            unload: { await Catalog.change(.unload, $0, settings: settings()) },
            busy: { await Catalog.activity(settings: settings()) },
            memory: { await BenchEngine.omlxMemory(settings: settings()) },
            usage: { BenchEngine.totals(at: history, since: $0) },
            version: { await BenchEngine.omlxVersion(cli: cli) },
            outside: omlxOutside,
            prepare: { tool, model, window, cell, environment in
                // Without the proxy, for checks alone, OpenClaw asks oMLX itself, with its key.
                if tool == "openclaw" {
                    return BenchEngine.openclawStart(model: model, window: window, cell: cell, base: found?.address ?? "",
                                                     key: found?.token, environment: environment)
                }
                await BenchEngine.ready(tool, model, engine: OMLXEngine(cli: cli), environment: environment)
                return BenchStart()
            },
            question: asking?.question, pace: asking?.pace)
        guard !direct, let found, ServerLink.loopback(found.host) else { return made }
        // The proxy holds oMLX's key, which also opens its admin routes; a run gets the proxy's token, and never reads
        // oMLX's settings. oMLX's launcher and the app's helper read the run's own in their place, which name the
        // proxy and its token, and ask the proxy for the server's health and the model's window.
        var proxied = made.proxied(host: found.host, port: found.port, key: found.token, extra: []) { _ in { _ in BenchOutside() } }
        guard let proxy = proxied.proxy else { return proxied }
        proxied.secrets = [LocalSettings.location().file.path, found.base.appendingPathComponent("settings.json").path]
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        proxied.launch = { tool, model in
            // Codex starts with the app's own recipe and a catalog of the app's (see `codexStart`), and Copilot CLI and
            // OpenCode with the app's recipe (see `copilotStart` and `opencodeStart`).
            if ["codex", "copilot", "opencode"].contains(tool) { return made.launch(tool, model) == nil ? nil : [tool] }
            return made.launch(tool, model)
        }
        proxied.reference = { tool, model in tool == "opencode" ? Recipe.provider + "/" + model : made.reference(tool, model) }
        proxied.prepare = { tool, model, window, cell, environment in
            var start = BenchStart(environment: BenchEngine.omlxRun(cell, port: proxy.port, token: proxy.token))
            let inside = environment.merging(start.environment) { $1 }
            if tool == "codex" {
                let codex = await BenchEngine.codexStart(model: model, window: window, cell: cell, port: proxy.port, token: proxy.token,
                                                         environment: inside, instructions: instructions)
                start.words = codex.words
                start.environment.merge(codex.environment) { $1 }
            } else if tool == "copilot" {
                let copilot = BenchEngine.copilotStart(model: model, window: window, port: proxy.port, token: proxy.token, environment: inside)
                start.words = copilot.words
                start.environment.merge(copilot.environment) { $1 }
            } else if tool == "opencode" {
                start.environment.merge(BenchEngine.opencodeStart(model: model, window: window, port: proxy.port, token: proxy.token,
                                                                  environment: inside).environment) { $1 }
            } else if tool == "openclaw" {
                let openclaw = BenchEngine.openclawStart(model: model, window: window, cell: cell, base: "http://127.0.0.1:\(proxy.port)",
                                                         key: proxy.token, environment: inside)
                start.environment.merge(openclaw.environment) { $1 }
            } else {
                _ = await made.prepare(tool, model, window, cell, inside)
            }
            return start
        }
        // oMLX's own history still counts every client's requests: more there than through the proxy is another's.
        proxied.count = { BenchEngine.totals(at: history, since: $0) }
        return proxied
    }

    /// oMLX's settings for one run, in its own home folder, which name the proxy and its token: oMLX's launcher reads
    /// them by `OMLX_BASE_PATH`, as it reads `~/.omlx`, and the app's helper by the same. The variables that point at
    /// them, and those that would win over them.
    static func omlxRun(_ cell: BenchSandbox.Cell, port: Int, token: String) -> [String: String] {
        let folder = cell.home.appendingPathComponent("omlx"), file = folder.appendingPathComponent("settings.json")
        let settings: [String: Any] = ["version": "1.0", "server": ["host": "127.0.0.1", "port": port], "auth": ["api_key": token]]
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let data = try? JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys, .prettyPrinted]) {
            fm.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])
        }
        return ["OMLX_BASE_PATH": folder.path, "SHELLSTAR_OMLX_SETTINGS": file.path, "OMLX_HOST": "127.0.0.1", "OMLX_PORT": String(port)]
    }
    /// Copilot CLI on oMLX, as a chat on another engine starts it: the app's own recipe, at the proxy, with its providers
    /// file in the run's own COPILOT_HOME, which holds the run's token. oMLX's launcher tells Copilot to keep oMLX's
    /// reply limit free for a reply, and at oMLX's own settings that limit is the whole window, 32,768 of 32,768: Copilot
    /// then ends before it asks anything. The recipe keeps a quarter of the window, as Claude Code's limit does.
    static func copilotStart(model: String, window: Int?, port: Int, token: String, environment: [String: String]) -> BenchStart {
        let target = Recipe.Target(base: "http://127.0.0.1:\(port)", name: "oMLX", key: token)
        guard let plan = try? Recipe.plan(EngineRun.Launch(tool: "copilot", model: model), target: target, context: window,
                                          models: [(model, window)], folder: Store().dir, environment: environment,
                                          benchmark: true) else { return BenchStart() }
        return BenchStart(words: plan.arguments, environment: plan.environment)
    }

    /// OpenCode on oMLX, as a chat on another engine starts it: the app's own recipe, at the proxy, in the configuration
    /// OpenCode gets inline. oMLX's launcher writes its provider into the person's own `~/.config/opencode/opencode.json`
    /// and OpenCode then reads that file whole, with their instructions, servers and plugins, which no other harness of a
    /// run gets of theirs. So a run neither writes it nor reads it. The recipe keeps a quarter of the window for a reply.
    static func opencodeStart(model: String, window: Int?, port: Int, token: String, environment: [String: String]) -> BenchStart {
        let target = Recipe.Target(base: "http://127.0.0.1:\(port)", name: "oMLX", key: token)
        // The model is in the words that follow, and nothing of an inline configuration the app was opened with comes along.
        let clean = environment.filter { $0.key != BrowserWiring.opencodeVariable }
        guard let plan = try? Recipe.plan(EngineRun.Launch(tool: "opencode", model: model), target: target, context: window,
                                          models: [(model, window)], folder: Store().dir, environment: clean,
                                          benchmark: true) else { return BenchStart() }
        return BenchStart(environment: plan.environment)
    }

    // MARK: OpenClaw

    /// OpenClaw on every engine: neither oMLX's launcher nor the app's recipes start it headless. Its config is the
    /// benchmark's own, written before the run in the run's OpenClaw home, which `OPENCLAW_HOME` names (see
    /// `BenchHarness.folders`), where `openclaw agent exec` reads it: the one model, at `base`, which is the proxy, as
    /// oMLX's integration describes a model (`integrations/openclaw.py`), with its window and the room for a reply a
    /// chat leaves. The key is read from the run's environment by the variable's name, and is never in the file: `key`
    /// where the start gives it, else the key the run has, else a stand-in for an engine that asks for none.
    static func openclawStart(model: String, window: Int?, cell: BenchSandbox.Cell, base: String, key: String?,
                              environment: [String: String]) -> BenchStart {
        var entry: [String: Any] = ["id": model, "name": model, "reasoning": false, "input": ["text"],
                                    "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0]]
        if let window, window > 0 {
            entry["contextWindow"] = window
            entry["maxTokens"] = EngineRun.output(window)
        }
        // `${…}` is OpenClaw's own substitution from the environment, as it loads the file. Its other form for a key
        // from the environment, a SecretRef, asks its gateway first and says so on every start.
        let provider: [String: Any] = ["baseUrl": base + "/v1", "api": "openai-completions", "models": [entry],
                                       "apiKey": "${" + Recipe.keyVariable + "}"]
        let config: [String: Any] = ["models": ["mode": "replace", "providers": [Recipe.provider: provider]],
                                     "agents": ["defaults": ["model": ["primary": Recipe.provider + "/" + model]]]]
        let home = URL(fileURLWithPath: environment["OPENCLAW_HOME"] ?? cell.home.appendingPathComponent("openclaw").path)
        let folder = home.appendingPathComponent(".openclaw")
        if (try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil,
           let data = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            fm.createFile(atPath: folder.appendingPathComponent("openclaw.json").path, contents: data, attributes: [.posixPermissions: 0o600])
        }
        let given = key ?? environment[Recipe.keyVariable]
        return BenchStart(environment: [Recipe.keyVariable: given.flatMap { $0.isEmpty ? nil : $0 } ?? Recipe.noKey])
    }

    // MARK: Codex on oMLX

    /// Codex on oMLX, as a chat on another engine starts it: the app's own recipe, at the proxy, with a catalog of the
    /// app's in the run's own CODEX_HOME. The catalog gives the model the fields oMLX's own catalog gives it (its
    /// window, the shell tool Codex's local models use, output cut at 10,000 bytes, no apply_patch tool) and Codex's own
    /// instructions, read from Codex outside the sandbox once, as oMLX reads them. oMLX's launcher can't start Codex in
    /// a run: it writes its catalog to `~/.codex`, which a run can't write, and reads the instructions over a port of its
    /// own, which the sandbox closes. Without the instructions there is no catalog, and Codex runs on its defaults.
    @concurrent static func codexStart(model: String, window: Int?, cell: BenchSandbox.Cell, port: Int, token: String,
                                       environment: [String: String], instructions: CodexInstructions = .shared) async -> BenchStart {
        let target = Recipe.Target(base: "http://127.0.0.1:\(port)", name: "oMLX", key: token)
        guard let plan = try? Recipe.plan(EngineRun.Launch(tool: "codex", model: model), target: target, context: window, models: [],
                                          folder: Store().dir, environment: environment) else { return BenchStart() }
        var start = BenchStart(words: plan.arguments, environment: plan.environment)
        guard let text = await instructions.read(environment: environment) else { return start }
        let file = URL(fileURLWithPath: environment["CODEX_HOME"] ?? cell.home.appendingPathComponent("codex").path)
            .appendingPathComponent("shellstar-models.json")
        guard let data = try? JSONSerialization.data(withJSONObject: codexCatalog(model: model, window: window, instructions: text),
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              (try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)) != nil,
              fm.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return start }
        start.words += ["-c", "model_catalog_json=" + Recipe.toml(file.path)]
        return start
    }

    /// The catalog oMLX's launcher writes for Codex (`codex_model_catalog` in its `integrations/codex.py`), for the one
    /// model a run uses. Tests/BenchFixtures/codex-catalog-omlx.json is oMLX's for the same model.
    static func codexCatalog(model: String, window: Int?, instructions: String) -> [String: Any] {
        var entry: [String: Any] = [
            "slug": model, "display_name": model, "description": "Local model served by oMLX.", "visibility": "list",
            "supported_in_api": true, "priority": 0, "base_instructions": instructions, "shell_type": "shell_command",
            "supported_reasoning_levels": [Any](), "support_verbosity": false, "apply_patch_tool_type": NSNull(),
            "truncation_policy": ["mode": "bytes", "limit": 10_000], "experimental_supported_tools": [Any](),
            "include_apps_usage_instructions": false, "input_modalities": ["text"]]
        if let window, window > 0 { entry["context_window"] = window }
        return ["models": [entry]]
    }

    /// Codex's own instructions, which it sends with every request: read once, outside the sandbox, from a Codex that
    /// asks a listener of the app's on this Mac, with a home folder of its own and a model it does not know, so that it
    /// sends its default instructions, needs no login and keeps no session. The listener answers with an error, and
    /// Codex ends.
    final class CodexInstructions: Sendable {
        static let shared = CodexInstructions()
        private let found = Mutex<String?>(nil)
        let shell: ChatShell
        let program: String
        init(shell: ChatShell = .account, program: String = "codex") {
            self.shell = shell
            self.program = program
        }

        /// Read once in the app's life; asked again after it could not be read.
        func read(environment: [String: String]) async -> String? {
            if let known = found.withLock({ $0 }) { return known }
            let text = await probe(environment: environment)
            if let text { found.withLock { $0 = text } }
            return text
        }

        private func probe(environment: [String: String]) async -> String? {
            guard let listener = BenchListener() else { return nil }
            let home = fm.temporaryDirectory.appendingPathComponent("Shellstar-codex-probe-\(UUID().uuidString)")
            guard (try? fm.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else {
                listener.close()
                return nil
            }
            defer { try? fm.removeItem(at: home) }
            let provider = "model_providers." + Recipe.provider
            let words = [program, "exec", "--skip-git-repo-check",
                         "-c", "model_provider=" + Recipe.toml(Recipe.provider), "-c", provider + ".name=" + Recipe.toml("oMLX"),
                         "-c", provider + ".base_url=" + Recipe.toml("http://127.0.0.1:\(listener.port)/v1"),
                         "-c", provider + ".wire_api=" + Recipe.toml("responses"), "-c", provider + ".env_key=" + Recipe.toml(Recipe.keyVariable),
                         "-c", provider + ".request_max_retries=0", "-c", provider + ".stream_max_retries=0",
                         "-m", "shellstar-instructions-probe", "probe"]
            var values = environment
            values["CODEX_HOME"] = home.path
            values[Recipe.keyVariable] = "probe"
            async let body = listener.first(patience: 15)
            async let ran = BenchProcess.run([shell.path] + shell.arguments(words), environment: values, directory: home.path,
                                             patience: .seconds(25))
            let request = await body
            _ = await ran
            // Codex 0.179 sends them as the first developer message, not as `instructions`.
            return request.flatMap(CodexCatalog.instructions(in:))
        }
    }

    /// oMLX writes OpenCode's provider into `~/.config/opencode/opencode.json` before it starts it, as it does for a
    /// chat. OpenCode reads its other settings from the run's own folder, and that file from `OPENCODE_CONFIG`. Only without
    /// the proxy, for checks: behind it a run starts OpenCode by the app's recipe (see `opencodeStart`).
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
