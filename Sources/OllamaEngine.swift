import Foundation
import Synchronization

/// Ollama, through its own HTTP API on this Mac.
///
/// It has no live speeds, no history of them and no count of the requests in flight. Its context window
/// is the server's, one for every model unless a model sets its own, and a prompt longer than that is
/// cut without a word: so the window shows the context a model has, and holds a harness to its minimum.
struct OllamaEngine: Engine {
    /// Where it listens.
    let base: URL
    /// This app's helper, which sets each harness up for Ollama.
    let helper: String
    /// The settings folder, where a server this app started is noted with its context window.
    let folder: URL
    /// The key a benchmark run gives the benchmark's proxy, which stands in for Ollama there. Ollama asks for none.
    var token = ""
    /// Whether it is the benchmark's proxy in front of Ollama: Ollama's own launcher could not give the proxy its key.
    var proxied: Bool { !token.isEmpty }
    var kind: EngineKind { .ollama }
    var name: String { kind.name }
    var capabilities: EngineCapabilities { [.details, .loadUnload, .memory, .start] }
    var source: URL { URL(string: "https://ollama.com/download")! }
    var runner: [String] { [helper, "--run", kind.rawValue] }
    var identity: String { kind.rawValue + " " + base.absoluteString }
    func port() -> Int? { base.port }
    /// Ollama answers all three ways of asking, and asks for no key.
    var target: Recipe.Target? {
        var text = base.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return Recipe.Target(base: text, name: name, key: token)
    }

    static let standardPort = 11434
    /// The context window a server this app starts gets: what the hungriest harness asks for.
    static let context = Harness.known.compactMap(\.minimum).max() ?? 64 * 1024
    /// The file that notes a server this app started: its process and its context window.
    static let note = "ollama-server"

    /// Where Ollama listens, read from `OLLAMA_HOST` as Ollama reads it. One that names another machine is
    /// not followed: the app talks to this Mac only. `SHELLSTAR_OLLAMA_URL` names another, for the checks.
    static func address(_ values: [String: String] = env) -> URL {
        if let named = values["SHELLSTAR_OLLAMA_URL"], let url = URL(string: named), url.host != nil { return url }
        var text = (values["OLLAMA_HOST"] ?? "").trimmingCharacters(in: .whitespaces)
        if !text.isEmpty && !text.contains("://") { text = "http://" + text }
        if let url = URL(string: text), let host = url.host, ["127.0.0.1", "localhost", "::1"].contains(host) {
            return URL(string: "http://\(host == "::1" ? "[::1]" : host):\(url.port ?? standardPort)")!
        }
        return URL(string: "http://127.0.0.1:\(standardPort)")!
    }
    static func make(store: Store) -> OllamaEngine {
        OllamaEngine(base: address(), helper: Engines.helper, folder: store.dir)
    }

    /// Where the `ollama` program is: `SHELLSTAR_OLLAMA`, the `PATH`, the usual places, then inside Ollama's app.
    static func program(_ values: [String: String] = env) -> String? {
        if let named = values["SHELLSTAR_OLLAMA"], named.hasPrefix("/") { return fm.isExecutableFile(atPath: named) ? named : nil }
        let path = (values["PATH"] ?? "").split(separator: ":").map(String.init)
        let usual = ["/opt/homebrew/bin", "/usr/local/bin", "/Applications/Ollama.app/Contents/Resources",
                     home + "/Applications/Ollama.app/Contents/Resources"]
        return (path + usual).map { ($0 as NSString).appendingPathComponent("ollama") }.first { fm.isExecutableFile(atPath: $0) }
    }
    func present() -> Bool { OllamaEngine.program() != nil }

    // MARK: Models

    private struct Tags: Decodable {
        struct Entry: Decodable {
            struct Details: Decodable { let family: String?; let context_length: Int? }
            let name: String
            let size: Double?
            let digest: String?
            let details: Details?
            let capabilities: [String]?
        }
        let models: [Entry]
    }
    private struct Shown: Decodable { let parameters: String? }
    /// The context each model sets for itself, by its name and digest, as `/api/show` said it: asked once a model, and
    /// again only when the model changes. Nil for one that sets none.
    private static let own = Mutex<[String: Int?]>([:])

    /// A model's own context, `PARAMETER num_ctx` in its Modelfile, from the parameters `/api/show` lists one a line.
    /// Ollama runs the model at it whatever the server's window, and a chat's requests set none.
    static func ownContext(_ parameters: String?) -> Int? {
        for line in (parameters ?? "").split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace)
            if words.count == 2, words[0] == "num_ctx", let value = Int(words[1]), value > 0 { return value }
        }
        return nil
    }

    /// Ollama says which models answer a chat. Without that word, a model of an embedding family is left out.
    private static func chats(_ entry: Tags.Entry) -> Bool {
        if let can = entry.capabilities { return can.contains("completion") }
        return !["bert", "nomic-bert"].contains(entry.details?.family ?? "")
    }

    /// The models' own contexts (`ownContext`), each asked of `/api/show` the first time the model is seen.
    private func ownContexts(_ tags: Data, link: ServerLink) async -> [String: Int] {
        let list = (try? JSONDecoder().decode(Tags.self, from: tags).models) ?? []
        var found: [String: Int] = [:]
        for entry in list where printable(entry.name) && !entry.name.hasPrefix("-") && Self.chats(entry) {
            let key = entry.name + "@" + (entry.digest ?? entry.size.map { "\($0)" } ?? "")
            if let known = Self.own.withLock({ $0[key] }) {
                if let known { found[entry.name] = known }
                continue
            }
            let body = try? JSONSerialization.data(withJSONObject: ["model": entry.name])
            guard let (code, data) = try? await link.send("/api/show", method: "POST", body: body), code == 200 else { continue }
            let value = Self.ownContext((try? JSONDecoder().decode(Shown.self, from: data))?.parameters)
            Self.own.withLock { $0[key] = .some(value) }
            if let value { found[entry.name] = value }
        }
        return found
    }
    private struct Running: Decodable {
        struct Entry: Decodable { let name: String; let size: Double?; let context_length: Int? }
        let models: [Entry]
    }

    /// The context window of the server, when this app started it and it still runs.
    func started() -> Int? {
        guard let text = try? String(contentsOf: folder.appendingPathComponent(OllamaEngine.note), encoding: .utf8) else { return nil }
        let parts = text.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        guard parts.count == 3, parts[2] == base.port, parts[0] > 1, kill(pid_t(parts[0]), 0) == 0 else { return nil }
        return parts[1]
    }

    /// What Ollama gives a model that sets no context of its own when its server was started without
    /// `OLLAMA_CONTEXT_LENGTH`. Ollama goes by the memory of the graphics processor, which on a Mac is the
    /// memory it may use of the Mac's.
    static func standardContext(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Int {
        let gigabytes = Double(memory) / 1_073_741_824 * 0.75
        return gigabytes < 24 ? 4096 : gigabytes < 48 ? 32768 : 262144
    }

    /// The models, from `/api/tags` and `/api/ps`. `server` is the server's context window when it is known, and `own` the
    /// context each model that sets one runs at (`ownContext`).
    static func read(tags: Data, running: Data, tool: String, server known: Int?, own: [String: Int] = [:],
                     memory: UInt64 = ProcessInfo.processInfo.physicalMemory) throws -> Catalog {
        let harness = Harness.named(tool)
        let list = try JSONDecoder().decode(Tags.self, from: tags).models
        let loaded = (try? JSONDecoder().decode(Running.self, from: running).models) ?? []
        // A loaded model with less context than it was trained for runs at the server's window, unless it sets its own.
        let seen = loaded.compactMap { entry -> Int? in
            guard own[entry.name] == nil, let context = entry.context_length,
                  let trained = list.first(where: { $0.name == entry.name })?.details?.context_length, context < trained else { return nil }
            return context
        }.max()
        let server = known ?? seen, estimated = server == nil
        let window = server ?? standardContext(memory: memory)
        var items: [Model] = [], ids = Set<String>()
        for entry in list where printable(entry.name) && !entry.name.hasPrefix("-") && ids.insert(entry.name).inserted {
            guard chats(entry) else { continue }
            let running = loaded.first { $0.name == entry.name }
            let trained = entry.details?.context_length.flatMap { $0 > 0 ? $0 : nil }
            // A model's own context is what Ollama loads it with, no more than it was trained for.
            let set = own[entry.name].map { size in trained.map { min($0, size) } ?? size }
            let limit = running?.context_length.flatMap { $0 > 0 ? $0 : nil } ?? set ?? trained.map { min($0, window) } ?? window
            var reason = "", blocked = false
            if let floor = harness.minimum, limit < floor {
                blocked = true
                reason = "Requires " + Catalog.size(floor)
            }
            let size = entry.size.flatMap { $0 >= 1 && $0 < 1e15 ? Int($0) : nil }
            items.append(Model(id: entry.name, alias: "", loaded: running != nil, loading: false, favorite: false, limit: limit,
                               reason: reason, blocked: blocked, estimated: running == nil && set == nil && (estimated || trained == nil),
                               size: size, footprint: running?.size.flatMap { $0 >= 1 && $0 < 1e15 ? Int($0) : nil },
                               traits: ModelTraits.ollama(entry.capabilities, family: entry.details?.family)))
        }
        items.sort { ($0.blocked ? 0 : 2) + ($0.loaded ? 1 : 0) > ($1.blocked ? 0 : 2) + ($1.loaded ? 1 : 0) }
        var catalog = Catalog(state: items.isEmpty ? .empty : .ready, models: items, tool: tool, engine: EngineKind.ollama.name)
        catalog.used = items.compactMap { $0.loaded ? $0.footprint : nil }.reduce(0, +)
        // Every model a harness could use runs at the server's window, and a longer prompt is cut without a word.
        if let floor = harness.minimum, window < floor {
            catalog.issue = "Ollama \(estimated ? "most likely gives" : "gives") a \(Catalog.size(window)) context window, and \(harness.name) needs "
                + "\(Catalog.size(floor)). Ollama cuts longer prompts without saying so. Set Context length in Ollama's settings to 64K or more, or quit "
                + "Ollama and start it from \(appName), which gives \(Catalog.size(context)). A server started by hand takes OLLAMA_CONTEXT_LENGTH."
        }
        return catalog
    }

    func catalog(for tool: String) async -> Catalog {
        guard let link = ServerLink(base: base, token: token) else { return Catalog(state: .localOnly, engine: name) }
        defer { link.close() }
        do {
            let (code, _) = try await link.send("/api/version")
            if [401, 403].contains(code) { return Catalog(state: .auth, engine: name) }
            guard code == 200 else { return Catalog(state: .invalid, engine: name) }
            let (listed, tags) = try await link.send("/api/tags")
            guard listed == 200 else { return Catalog(state: .invalid, engine: name) }
            let (_, running) = try await link.send("/api/ps")
            let own = await ownContexts(tags, link: link)
            return try OllamaEngine.read(tags: tags, running: running, tool: tool, server: started(), own: own)
        } catch is DecodingError {
            return Catalog(state: .invalid, engine: name)
        } catch { return Catalog(state: Catalog.failure(error), engine: name) }
    }

    func health() async -> Catalog.State {
        guard let link = ServerLink(base: base, token: token, wait: 10, total: 10) else { return .localOnly }
        defer { link.close() }
        do {
            let (code, _) = try await link.send("/api/version")
            return [401, 403].contains(code) ? .auth : code == 200 ? .ready : .invalid
        } catch { return Catalog.failure(error) }
    }

    /// A load asks for an empty answer from the model, which Ollama loads for it, and keeps it until it is
    /// unloaded or a chat's request asks for another time. An unload asks it to keep the model no time at all.
    func change(_ change: Catalog.Change, _ id: String) async -> Outcome {
        let patience: TimeInterval = change == .load ? 1800 : 15
        guard let link = ServerLink(base: base, token: token, wait: patience, total: patience) else { return .failed(Catalog(state: .localOnly, engine: name).message) }
        defer { link.close() }
        let body = try? JSONSerialization.data(withJSONObject: ["model": id, "keep_alive": change == .load ? -1 : 0])
        do {
            let (code, data) = try await link.send("/api/generate", method: "POST", body: body)
            if code == 200 { return .done }
            if code == 404 { return change == .unload ? .done : .failed("Ollama no longer has this model.") }
            if let said = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String, printable(said) {
                return .failed("Ollama: " + String(said.prefix(280)))
            }
            return .failed("Ollama could not \(change.rawValue) this model (HTTP \(code)).")
        } catch { return .failed(Catalog(state: Catalog.failure(error), engine: name).message) }
    }
    func activity() async -> Int? { nil }
    func pace() async -> [String: Pace]? { nil }
    func speeds() -> [String: Speed] { [:] }
    func recent() -> [String: Speed] { [:] }
}
