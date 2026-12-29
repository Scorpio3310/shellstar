import Foundation

struct LocalSettings {
    var base = homeURL.appendingPathComponent(".omlx")
    var host = "127.0.0.1"
    var port = 8000
    var token = ""
    var roles: [(String,String)] = []
    var address: String { "http://\(host == "::1" ? "[::1]" : host):\(port)" }

    /// oMLX's folder and the settings file in it. The usage history is found beside that file, without opening it.
    static func location() -> (base: URL, file: URL) {
        var base = LocalSettings().base
        let bootstrap = homeURL.appendingPathComponent("Library/Application Support/oMLX/base-path")
        let path = env["OMLX_BASE_PATH"] ?? (try? String(contentsOf: bootstrap, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !path.isEmpty { base = URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }
        return (base, env["SHELLSTAR_OMLX_SETTINGS"].map { URL(fileURLWithPath: $0) } ?? base.appendingPathComponent("settings.json"))
    }

    /// Where oMLX looks for a web search, by its settings: only that is read of them. Nil where they don't say it in a way that is known.
    static func searches() -> String? {
        let json = (try? Data(contentsOf: location().file)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        return searches(json?["integrations"] as? [String: Any] ?? [:])
    }
    static func searches(_ integrations: [String: Any]) -> String? {
        switch integrations["web_search_provider"] as? String ?? "ddgs" {
        case "", "ddgs", "ddgs_custom": "DuckDuckGo and other search engines"
        case "duckduckgo": "DuckDuckGo"
        case "brave": "Brave Search"
        case "searxng": (integrations["web_search_searxng_url"] as? String).flatMap { URL(string: $0)?.host(percentEncoded: false) }.map { NetName.cut($0) }
        default: nil
        }
    }

    /// The folders in which oMLX looks for models, by its settings, or its own.
    static func modelFolders() -> [URL] {
        let (base, file) = location()
        let model = ((try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["model"] as? [String: Any]
        let said = (model?["model_dirs"] as? [String] ?? []) + [model?["model_dir"] as? String].compactMap { $0 }
        var found: [URL] = []
        for path in said.map({ ($0 as NSString).expandingTildeInPath }) + [base.appendingPathComponent("models").path] where path.hasPrefix("/") && !found.contains(where: { $0.path == path }) {
            found.append(URL(fileURLWithPath: path, isDirectory: true))
        }
        return found
    }

    static func load() throws -> LocalSettings {
        let (base, url) = location()
        return try read(url, base: base)
    }
    /// The settings in a file of the same form.
    static func read(_ url: URL, base: URL) throws -> LocalSettings {
        var settings = LocalSettings()
        settings.base = base
        guard fm.fileExists(atPath: url.path) else { return settings }
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String:Any]
        let server = json?["server"] as? [String:Any]
        let tls = (json?["tls"] as? [String:Any])?["enabled"] as? Bool ?? false
        let first = (server?["host"] as? String ?? "").components(separatedBy: ",")[0]
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !tls && !["","0.0.0.0","::","[::]"].contains(first) { settings.host = first }
        settings.port = server?["port"] as? Int ?? 8000
        settings.token = (json?["auth"] as? [String:Any])?["api_key"] as? String ?? ""
        let tiers = json?["claude_code"] as? [String:Any]
        for role in ["Opus", "Sonnet", "Haiku"] {
            if let id = tiers?[role.lowercased() + "_model"] as? String, printable(id) {
                settings.roles.append((role, id))
            }
        }
        return settings
    }
}

struct Model: Identifiable {
    var id: String
    var alias: String
    var loaded: Bool
    var loading: Bool
    var favorite: Bool
    var limit: Int?
    var reason: String
    var blocked: Bool
    var estimated: Bool
    /// The memory oMLX expects the model to take, in bytes.
    var size: Int? = nil
    /// What it takes right now. Known only while it is loaded.
    var footprint: Int? = nil
    /// How much of a loaded model is not in graphics memory, in percent: the processor runs that part, and slowly. Nil
    /// when all of it is there, and when the engine doesn't say.
    var outside: Int? = nil
    /// The same in words, for a model's row.
    var slowness: String { outside.map { "\($0)% on the processor, slow" } ?? "" }
    /// When the load in progress began, if oMLX said so in a clock this app can read.
    var since: Date? = nil
    /// Served by an engine that says nothing of loading: it answers with it whenever it is asked.
    var served = false
    /// The host that runs it, when the engine only passes requests on to it, as Ollama does with its cloud models:
    /// every prompt goes there.
    var remote: String? = nil
    var cloud: Bool { remote != nil }
    /// What the status bar and the composer's menu say of a model that runs elsewhere, in the place of its memory.
    static let elsewhere = "in the cloud"
    /// Why a chat with Block Internet cannot use it: the engine, which runs outside the chat's sandbox, would send its
    /// prompts out all the same. Nil for a model of this Mac's.
    var offlineRefusal: String? {
        remote.map { "\(id) runs at \($0), and Block Internet is on for this chat. Choose a model on this Mac, or turn Block Internet off." }
    }
    /// What the engine says it can do: see pictures, think, call tools (see `ModelProfile`).
    var traits = ModelTraits()
    /// Whether it takes pictures, as its engine's list says: oMLX's `vlm`, Ollama's and LM Studio's `vision`,
    /// llama-server's `multimodal`. Nil when the list does not say. One with `traits`, where it is kept.
    var vision: Bool? {
        get { traits.vision }
        set { traits.vision = newValue }
    }
    var memory: Int? { loaded ? footprint ?? size : size }
    var context: String { limit.map(Catalog.size) ?? "Unknown" }
    var availability: String { cloud ? "Cloud" : loading ? "Loading" : loaded ? "Loaded" : served ? "Available" : "On disk" }
    /// Its name in a menu: with why it cannot be chosen, when it cannot.
    var menuTitle: String { blocked ? "\(id) (\(reason))" : id }
    var note: String {
        if blocked { return reason }
        var result: [String] = []
        if estimated { result.append("estimated") }
        if !reason.isEmpty { result.append(reason) }
        return result.joined(separator: " · ")
    }
}

/// A number that decodes to nothing when it is not one. The memory figures are extras: a surprise in one
/// of them must not cost the whole model list.
private struct Loose: Decodable {
    let value: Double?
    init(from decoder: Decoder) { value = try? decoder.singleValueContainer().decode(Double.self) }
    var bytes: Int? { value.flatMap { $0 >= 1 && $0 < 1e15 ? Int($0) : nil } }
}
/// A value that decodes to nothing when it is not of its type.
private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) { value = try? decoder.singleValueContainer().decode(Value.self) }
}
private struct Entry: Decodable {
    let id: String
    let model_alias, model_type: String?
    let max_context_window: Int?
    let is_loading, loaded, is_favorite, is_hidden, is_helper: Bool?
    /// What the model can do, for its profile. Extras: one that does not read is nil, and the list still reads.
    let config_model_type: Lenient<String>?
    let thinking_default: Lenient<Bool>?
    let reasoning_levels: Lenient<[String]>?
    let max_tokens: Lenient<Int>?
    let estimated_size, resident_estimated_size, actual_size, loading_started_at: Loose?
}
private struct Status: Decodable {
    let models: [Entry]
    let final_ceiling, current_model_memory, load_seconds_per_gb_estimate: Loose?
}
private struct Health: Decodable { let status: String; let default_model: String? }
final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The only way this app talks to an engine: a loopback address, no proxy, no cache and no redirect.
/// Every request goes through here, so none of them can relax those rules. Only a custom endpoint that
/// the person has confirmed may be on another machine, and then it is said wherever the endpoint is shown.
struct ServerLink {
    /// The address, without a slash at its end: `http://127.0.0.1:8000`.
    let base: String
    let token: String
    private let session: URLSession
    static func loopback(_ host: String) -> Bool { ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host.lowercased()) }
    /// Nil when the settings point anywhere but this Mac.
    init?(_ settings: LocalSettings, wait: TimeInterval = 2, total: TimeInterval = 4) {
        guard ["127.0.0.1","localhost","::1"].contains(settings.host) else { return nil }
        self.init(base: URL(string: settings.address), token: settings.token, wait: wait, total: total)
    }
    /// Nil for an address that is not http or https with a port in range, and for any but this Mac unless `remote`.
    init?(base url: URL?, token: String = "", wait: TimeInterval = 2, total: TimeInterval = 4, remote: Bool = false) {
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host,
              remote || ServerLink.loopback(host), (1...65535).contains(url.port ?? (scheme == "https" ? 443 : 80)),
              url.query == nil, url.fragment == nil, url.user == nil else { return nil }
        let config = URLSessionConfiguration.ephemeral
        // No proxy, whatever the system's network settings say. Through one, a request for a server on
        // this Mac, and the key in it, could go to another machine first. No check covers this line:
        // a check cannot give the system a proxy.
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = wait
        config.timeoutIntervalForResource = total
        config.urlCache = nil
        session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        var text = url.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        base = text
        self.token = token
    }
    func close() { session.invalidateAndCancel() }
    func send(_ endpoint: String, method: String = "GET", authenticated: Bool = true, body: Data? = nil) async throws -> (Int, Data) {
        guard let url = URL(string: base + endpoint) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if authenticated && !token.isEmpty {
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (body, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, body)
    }
}

/// What oMLX answered when it was asked to load or unload a model.
enum Outcome: Equatable {
    case done
    /// oMLX first has to stop the replies in flight. The model goes a moment later.
    case pending
    case failed(String)
}

struct Catalog {
    enum State: String { case ready, loading, offline, timeout, auth, invalid, empty, localOnly, checking }
    /// The context window Claude Code needs from every model it uses.
    static let minimum = 48 * 1024
    var state: State
    var models: [Model] = []
    var defaultID = ""
    /// Why no model can be used, when one tier model is the cause.
    var issue = ""
    /// Why the engine got no key, when it wants one and there may be one.
    var trouble = ""
    /// The memory oMLX allows its models, in bytes. Nil when it sets no limit.
    var ceiling: Int? = nil
    /// What the loaded models take together.
    var used = 0
    /// The same, and at least what their rows say: the engine's own sum comes a little later than a model, and is of its file alone.
    var taken: Int { max(used, models.filter { $0.loaded && !$0.cloud }.compactMap(\.memory).reduce(0, +)) }
    /// Seconds per gigabyte, measured by oMLX on earlier loads. Nil until it has timed one.
    var loadRate: Double? = nil
    /// Loaded models that are not in the list: embeddings, helpers and hidden ones. They answer requests too.
    var unlisted = 0
    /// The harness whose needs the models were measured against.
    var tool = Harness.standard
    /// What oMLX answered, kept so that the same answer can be read again for another harness.
    /// Of oMLX's settings only the tier models are in it, and never its key.
    struct Source {
        var status: Data
        var roles: [(String, String)]
        var defaultID: String
    }
    var source: Source? = nil
    /// The name of the engine that answered, for the words about it.
    var engine = EngineKind.standard.name
    /// The same answer as another harness sees it: each has its own smallest context window, and
    /// only Claude Code has tier models. Nothing is asked of oMLX. Without an answer to read again,
    /// or when it no longer reads, this one stays.
    func adapted(to tool: String) -> Catalog {
        guard tool != self.tool, let source,
              var next = try? Catalog.read(source, tool: tool) else { return self }
        next.engine = engine
        // What this window changed since the answer came: a load or unload that oMLX confirmed.
        for model in models {
            guard let index = next.models.firstIndex(where: { $0.id == model.id }) else { continue }
            next.models[index].loaded = model.loaded
            next.models[index].loading = model.loading
            next.models[index].footprint = model.footprint
            next.models[index].since = model.since
        }
        return next
    }
    var message: String {
        switch state {
        case .ready: return "Online"
        case .loading: return "Loading models"
        case .offline: return "\(engine) is not running"
        case .timeout: return "\(engine) is not responding"
        case .auth: return trouble.isEmpty ? "Check the \(engine) API key" : trouble
        case .invalid:
            return engine == EngineKind.endpoint.name ? "Check the endpoint's address in Settings" : "Check \(engine) settings and server response"
        case .empty: return "\(engine) lists no chat model"
        case .localOnly:
            // Only the custom endpoint may be elsewhere, once the person has said that chats may go there.
            return engine == EngineKind.endpoint.name ? "Confirm the endpoint's address in Settings" : "Use a local \(engine) server"
        case .checking: return "Checking \(engine)"
        }
    }
    /// What an engine's loaded models take together, where it says that and sets no limit to hold it against. Nil otherwise,
    /// and with one loaded or none, whose own figure says it.
    var together: Int? { ceiling == nil && used > 0 && models.count(where: \.loaded) + unlisted > 1 ? used : nil }
    /// Whether a model's size here is that of its weights alone, as llama-server and LM Studio say it. What it takes with its
    /// context is far more: a small Qwen3 of 493 MB took 7.6 GB with 64K. Ollama and oMLX say all of it, and so does Splash of the model that runs.
    func weighs(_ model: Model) -> Bool {
        [EngineKind.splash.name, EngineKind.endpoint.name].contains(engine) && !(model.loaded && model.footprint != nil)
    }
    func model(_ id: String) -> Model? {
        guard !id.isEmpty else { return nil }
        return models.first { $0.id == id } ?? models.first { $0.alias == id }
    }
    static func size(_ n: Int) -> String {
        if n % 1048576 == 0 { return "\(n / 1048576)M" }
        if n % 1024 == 0 { return "\(n / 1024)K" }
        return n.formatted(.number.locale(Locale(identifier: "en_US")))
    }
    /// Memory in the binary units oMLX reports, so that the numbers match its own.
    static func bytes(_ n: Int) -> String {
        let gigabytes = Double(n) / 1073741824
        if gigabytes < 1 { return "\(Int((Double(n) / 1048576).rounded())) MB" }
        let text = String(format: "%.1f", gigabytes)
        return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + " GB"
    }
    /// A model alone can be larger than the limit. An unknown size or no limit counts as fitting.
    func fits(_ model: Model) -> Bool {
        guard let size = model.size, let ceiling else { return true }
        return size <= ceiling
    }
    /// "18.4 of 48 GB". The unit is said once when both share it.
    static func share(_ part: Int, of whole: Int) -> String {
        let text = bytes(part), limit = bytes(whole)
        return (text.hasSuffix(" GB") && limit.hasSuffix(" GB") ? String(text.dropLast(3)) : text) + " of " + limit
    }
    /// What a model takes while it is loaded and what it needs before, set against the limit when there is one.
    func memory(_ model: Model) -> String {
        guard let bytes = model.memory else { return "" }
        guard let ceiling else { return (model.loaded ? "" : "needs ") + Catalog.bytes(bytes) }
        if model.loaded { return Catalog.share(bytes, of: ceiling) }
        return "needs " + (fits(model) ? Catalog.share(bytes, of: ceiling) : Catalog.bytes(bytes) + ", limit " + Catalog.bytes(ceiling))
    }
    /// How long a load usually takes. Nil until oMLX has timed one, because a guess is not an estimate.
    func loadTime(_ model: Model) -> TimeInterval? {
        guard let size = model.size, let loadRate, loadRate > 0 else { return nil }
        return Double(size) / 1073741824 * loadRate
    }
    /// Seconds since boot. Python's monotonic clock reads the same counter on macOS.
    static var uptime: Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
    /// oMLX stamps a load with its monotonic clock. The server is on this Mac, so that clock can be read here too.
    /// A stamp that does not fit it is ignored, and the load counts from when the window first saw it.
    static func started(_ stamp: Double?, uptime: Double, now: Date) -> Date? {
        guard let stamp, (0 ... 3600).contains(uptime - stamp) else { return nil }
        return now.addingTimeInterval(stamp - uptime)
    }
    mutating func mark(_ id: String, loaded: Bool) {
        guard let index = models.firstIndex(where: { $0.id == id }) else { return }
        models[index].loaded = loaded
        models[index].loading = false
        if !loaded { (models[index].footprint, models[index].outside) = (nil, nil) }
    }
    /// A refused connection means nothing is listening. A timeout means something is, and is busy.
    static func failure(_ error: Error) -> State {
        (error as? URLError)?.code == .timedOut ? .timeout : .offline
    }

    static func healthState(code: Int, data: Data) -> Catalog {
        if [401,403].contains(code) { return Catalog(state: .auth) }
        guard let health = try? JSONDecoder().decode(Health.self, from: data) else { return Catalog(state: .invalid) }
        if [200,503].contains(code) && health.status == "loading" { return Catalog(state: .loading) }
        guard code == 200, health.status == "healthy" else { return Catalog(state: .invalid) }
        return Catalog(state: .ready, defaultID: health.default_model ?? "")
    }

    static func parse(_ data: Data, tool: String, settings: LocalSettings, defaultID: String,
                      uptime: Double = Catalog.uptime, now: Date = Date()) throws -> Catalog {
        try read(Source(status: data, roles: settings.roles, defaultID: defaultID), tool: tool, uptime: uptime, now: now)
    }
    // Mirror what oMLX asks of a model for each harness. The CLI remains responsible for setting the harness up.
    static func read(_ source: Source, tool: String, uptime: Double = Catalog.uptime, now: Date = Date()) throws -> Catalog {
        let data = source.status, defaultID = source.defaultID
        let harness = Harness.named(tool)
        // Tier models are Claude Code's. No other harness is held to them.
        let roles = harness.tiered ? source.roles : []
        let status = try JSONDecoder().decode(Status.self, from: data)
        let entries = status.models
        var byID: [String:Entry] = [:]
        for entry in entries {
            if let alias = entry.model_alias, printable(alias) { byID[alias] = entry }
            byID[entry.id] = entry
        }
        var items: [Model] = []
        var ids = Set<String>()
        for entry in entries where ["llm","vlm"].contains(entry.model_type ?? "llm")
            && entry.is_helper != true && entry.is_hidden != true {
            guard printable(entry.id), !entry.id.hasPrefix("-"), ids.insert(entry.id).inserted else { continue }
            var window = entry.max_context_window.flatMap { $0 > 0 ? $0 : nil }
            var reason = "", blocked = false, estimated = entry.loaded != true
            for (role, id) in roles {
                guard let tier = byID[id], let limit = tier.max_context_window, limit > 0 else {
                    estimated = true
                    continue
                }
                if tier.loaded != true { estimated = true }
                if limit < (window ?? Int.max) {
                    window = limit
                    reason = "\(role) limit"
                }
            }
            if let floor = harness.minimum, let limit = window, limit < floor {
                blocked = true
                reason = (reason.isEmpty ? "" : reason + " · ") + "Requires " + size(floor)
            }
            items.append(Model(id: entry.id, alias: entry.model_alias.flatMap { printable($0) ? $0 : nil } ?? "",
                loaded: entry.loaded == true, loading: entry.is_loading == true, favorite: entry.is_favorite == true,
                limit: window, reason: reason, blocked: blocked, estimated: estimated,
                // What this process will hold is what oMLX checks against its limit.
                size: entry.resident_estimated_size?.bytes ?? entry.estimated_size?.bytes,
                footprint: entry.loaded == true ? entry.actual_size?.bytes : nil,
                since: entry.is_loading == true ? started(entry.loading_started_at?.value, uptime: uptime, now: now) : nil,
                traits: ModelTraits.omlx(type: entry.model_type, family: entry.config_model_type?.value, thinking: entry.thinking_default?.value,
                                         levels: entry.reasoning_levels?.value, output: entry.max_tokens?.value)))
        }
        func priority(_ model: Model) -> Int {
            (model.blocked ? 0 : 8) + (model.loaded ? 4 : 0) + (model.favorite ? 2 : 0)
                + (model.id == defaultID ? 1 : 0)
        }
        items.sort { priority($0) > priority($1) }
        var catalog = Catalog(state: items.isEmpty ? .empty : .ready, models: items, defaultID: defaultID)
        catalog.ceiling = status.final_ceiling?.bytes
        catalog.used = status.current_model_memory?.bytes ?? 0
        catalog.loadRate = status.load_seconds_per_gb_estimate?.value.flatMap { $0 > 0 && $0 < 3600 ? $0 : nil }
        catalog.unlisted = entries.count { $0.loaded == true && !ids.contains($0.id) }
        // A tier model below the minimum blocks every model at once, so name it and say where to change it.
        if let floor = harness.minimum {
            for (role, id) in roles {
                guard let limit = byID[id]?.max_context_window, (1 ..< floor).contains(limit) else { continue }
                catalog.issue = "The \(role) model set in oMLX, \(id), has a \(size(limit)) context window, and \(harness.name) needs "
                    + "\(size(floor)). In oMLX settings, choose another \(role) model or raise that model's context window."
                break
            }
        }
        catalog.tool = tool
        catalog.source = source
        // What oMLX's launcher tells OpenCode of each model, whatever the harness here: see `OpenCodeLimit`.
        OpenCodeLimit.note(byID.compactMapValues { entry in
            entry.max_context_window.flatMap { $0 > 0 ? OpenCodeLimit.Window(context: $0, output: entry.max_tokens?.value) : nil }
        })
        return catalog
    }

    static func fetch(_ tool: String, settings: LocalSettings? = try? LocalSettings.load()) async -> Catalog {
        guard let settings else { return Catalog(state: .invalid) }
        guard let link = ServerLink(settings) else { return Catalog(state: .localOnly) }
        defer { link.close() }
        do {
            let (code, body) = try await link.send("/health", authenticated: false)
            let health = healthState(code: code, data: body)
            guard health.state == .ready else { return health }
            let (status, data) = try await link.send("/v1/models/status")
            if [401,403].contains(status) { return Catalog(state: .auth) }
            if status == 503 { return Catalog(state: .loading) }
            guard status == 200 else { return Catalog(state: .invalid) }
            return try parse(data, tool: tool, settings: settings, defaultID: health.defaultID)
        } catch is DecodingError {
            return Catalog(state: .invalid)
        } catch { return Catalog(state: failure(error)) }
    }

    /// Whether oMLX answers at all: `/health` alone, which takes no key. The watch over running chats asks this when
    /// the window has not asked lately. It waits longer than the window does, because nobody waits for it.
    static func health(settings: LocalSettings? = try? LocalSettings.load(), wait: TimeInterval = 10) async -> State {
        guard let settings else { return .invalid }
        guard let link = ServerLink(settings, wait: wait, total: wait) else { return .localOnly }
        defer { link.close() }
        do {
            let (code, body) = try await link.send("/health", authenticated: false)
            return healthState(code: code, data: body).state
        } catch { return failure(error) }
    }
    /// Whether an answer says that oMLX is there. One that refuses the key or says something odd is still an answer.
    static func answered(_ state: State) -> Bool { state != .offline && state != .timeout }

    // MARK: Loading and unloading

    enum Change: String { case load, unload }

    /// The text FastAPI puts in an error, cut to what a notice can show.
    static func detail(_ data: Data) -> String? {
        guard let text = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String else { return nil }
        let line = text.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.controlCharacters))
            .filter { !$0.isEmpty }.joined(separator: " ")
        return line.isEmpty ? nil : line.count > 280 ? line.prefix(279) + "…" : line
    }
    static func outcome(_ change: Change, code: Int, data: Data) -> Outcome {
        switch (change, code) {
        case (_, 200): return .done
        case (.unload, 202): return .pending
        // Not loaded is what an unload is for. A list that was a moment old asked for it.
        case (.unload, 400): return .done
        default: break
        }
        if [401,403].contains(code) { return .failed(Catalog(state: .auth).message) }
        if let said = detail(data) { return .failed(said) }
        switch code {
        case 404: return .failed("oMLX no longer has this model.")
        case 409: return .failed("oMLX is busy with this model. Try again in a moment.")
        case 507: return .failed("Not enough memory to load this model.")
        case 503: return .failed(Catalog(state: .loading).message)
        default: return .failed("oMLX could not \(change.rawValue) this model (HTTP \(code)).")
        }
    }
    /// Asks oMLX to load or unload one model. A load answers only once the model is in memory, which can take minutes.
    static func change(_ change: Change, _ id: String, settings: LocalSettings? = try? LocalSettings.load()) async -> Outcome {
        guard let settings else { return .failed(Catalog(state: .invalid).message) }
        let patience: TimeInterval = change == .load ? 1800 : 15
        // The route takes the id as one path segment, so a slash or a question mark in it must not start another.
        guard let link = ServerLink(settings, wait: patience, total: patience), let name = id.addingPercentEncoding(
            withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) else {
            return .failed(Catalog(state: .localOnly).message)
        }
        defer { link.close() }
        do {
            let (code, body) = try await link.send("/v1/models/\(name)/\(change.rawValue)", method: "POST")
            return outcome(change, code: code, data: body)
        } catch { return .failed(Catalog(state: failure(error)).message) }
    }
    /// The requests oMLX is answering or has in its queue, from `/api/status`. Nil when it does not say.
    static func activity(_ data: Data) -> Int? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let active = (json["active_requests"] as? NSNumber)?.intValue else { return nil }
        return max(0, active) + max(0, (json["waiting_requests"] as? NSNumber)?.intValue ?? 0)
    }
    static func activity(settings: LocalSettings? = try? LocalSettings.load()) async -> Int? {
        guard let settings, let link = ServerLink(settings) else { return nil }
        defer { link.close() }
        guard let (code, body) = try? await link.send("/api/status"), code == 200 else { return nil }
        return activity(body)
    }
    /// How fast each model works at this moment, from `/admin/api/activity`: the list oMLX keeps for
    /// its own live displays. A model that neither reads nor writes is left out. Nil when the answer
    /// is not that list, as from an oMLX that does not have it yet.
    static func pace(_ data: Data) -> [String: Pace]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = (json["active_models"] as? [String: Any])?["models"] as? [Any] else { return nil }
        var found: [String: Pace] = [:]
        for case let model as [String: Any] in models {
            guard let id = model["id"] as? String, !id.isEmpty else { continue }
            // One row for each request. A model that answers several at once is as fast as all of them together.
            func total(_ rows: String, _ rate: String) -> Double {
                ((model[rows] as? [Any]) ?? []).reduce(0) { sum, row in
                    let value = ((row as? [String: Any])?[rate] as? NSNumber)?.doubleValue ?? 0
                    return sum + (value.isFinite && value > 0 ? min(value, 1_000_000) : 0)
                }
            }
            let pace = Pace(generation: total("generating", "tokens_per_second"), prompt: total("prefilling", "speed"))
            if pace.working { found[id] = pace }
        }
        return found
    }
    /// The replies each model is writing at this moment, from the same list: for how long each has been written, and its
    /// tokens so far. Nothing of what they say. A model that writes none is left out. Nil when the answer is not that list.
    static func writing(_ data: Data) -> [String: [EngineReply]]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = (json["active_models"] as? [String: Any])?["models"] as? [Any] else { return nil }
        func number(_ value: Any?) -> Double? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite,
                  number.doubleValue >= 0 else { return nil }
            return number.doubleValue
        }
        var found: [String: [EngineReply]] = [:]
        for case let model as [String: Any] in models {
            guard let id = model["id"] as? String, !id.isEmpty else { continue }
            let replies = ((model["generating"] as? [Any]) ?? []).compactMap { row -> EngineReply? in
                guard let row = row as? [String: Any] else { return nil }
                return EngineReply(seconds: number(row["elapsed_seconds"]),
                                   tokens: number(row["generated_tokens"]).map { Int(min($0, Double(HookWire.mostTokens))) })
            }
            if !replies.isEmpty { found[id] = replies }
        }
        return found
    }
    static func writing(settings: LocalSettings? = try? LocalSettings.load()) async -> [String: [EngineReply]]? {
        guard let settings, let link = ServerLink(settings, wait: 1, total: 2) else { return nil }
        defer { link.close() }
        guard let (code, body) = try? await link.send("/admin/api/activity"), code == 200 else { return nil }
        return writing(body)
    }
    /// The body of a GET that oMLX answers with 200, through the same loopback link. Nil for anything else.
    static func admin(_ endpoint: String, settings: LocalSettings) async -> Data? {
        guard let link = ServerLink(settings, wait: 2, total: 3) else { return nil }
        defer { link.close() }
        guard let (code, body) = try? await link.send(endpoint), code == 200 else { return nil }
        return body
    }
    static func pace(settings: LocalSettings? = try? LocalSettings.load()) async -> [String: Pace]? {
        guard let settings, let link = ServerLink(settings, wait: 1, total: 2) else { return nil }
        defer { link.close() }
        guard let (code, body) = try? await link.send("/admin/api/activity"), code == 200 else { return nil }
        return pace(body)
    }
}
