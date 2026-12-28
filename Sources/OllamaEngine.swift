import Foundation
import Metal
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
    /// not followed: the app talks to this Mac only. One that listens on every address, as `0.0.0.0:11500` or
    /// `:11500`, listens on this Mac's too, at that port. `SHELLSTAR_OLLAMA_URL` names another, for the checks.
    static func address(_ values: [String: String] = env) -> URL {
        if let named = values["SHELLSTAR_OLLAMA_URL"], let url = URL(string: named), url.host != nil { return url }
        var text = (values["OLLAMA_HOST"] ?? "").trimmingCharacters(in: .whitespaces)
        if text.hasPrefix(":") { text = "0.0.0.0" + text }
        if !text.isEmpty && !text.contains("://") { text = "http://" + text }
        for everywhere in ["://0.0.0.0", "://[::]"] { text = text.replacingOccurrences(of: everywhere, with: "://127.0.0.1") }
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
            /// A cloud model's: Ollama keeps only its name and sends every request on to this host.
            let remote_model: String?
            let remote_host: String?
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

    /// Whether a model's name alone says that it runs in Ollama's cloud, by the tag they all carry. Ollama takes the tag in any letters, and
    /// the name with blanks around it.
    static func cloud(_ name: String) -> Bool {
        let low = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let colon = low.lastIndex(of: ":"), low.first.map({ $0.isLetter || $0.isNumber || $0 == "_" }) == true,
              low.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-./:".contains($0)) }) else { return false }
        let tag = low[low.index(after: colon)...]
        return tag == "cloud" || tag.hasSuffix("-cloud") && !tag.contains("/")
    }
    /// A model's name in the one way to write it, for all the ways that Ollama takes for the same: blanks around it, capitals, its own
    /// registry in front, a word behind that the model is on this Mac, and no tag for the latest.
    static func plain(_ name: String) -> String {
        var low = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if low.hasSuffix(":local") { low.removeLast(6) }
        if let scheme = low.range(of: "://") { low = String(low[scheme.upperBound...]) }
        for front in ["registry.ollama.ai/", "library/"] where low.hasPrefix(front) { low.removeFirst(front.count) }
        return low.split(separator: "/").last?.contains(":") == true ? low : low + ":latest"
    }

    /// Where a cloud model runs, "ollama.com" unless Ollama says another host. Nil for one on this Mac.
    private static func remote(_ entry: Tags.Entry) -> String? {
        let host = entry.remote_host.flatMap { $0.isEmpty ? nil : $0 }
        guard host != nil || entry.remote_model?.isEmpty == false else { return nil }
        guard let host else { return "ollama.com" }
        let name = URL(string: host.contains("://") ? host : "https://" + host)?.host ?? host
        return printable(name) ? name : "ollama.com"
    }

    /// The models' own contexts (`ownContext`), each asked of `/api/show` the first time the model is seen.
    private func ownContexts(_ tags: Data, link: ServerLink) async -> [String: Int] {
        let list = (try? JSONDecoder().decode(Tags.self, from: tags).models) ?? []
        var found: [String: Int] = [:]
        for entry in list where printable(entry.name) && !entry.name.hasPrefix("-") && Self.chats(entry) && Self.remote(entry) == nil {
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
        struct Entry: Decodable { let name: String; let size, size_vram: Double?; let context_length: Int? }
        let models: [Entry]
    }

    /// The context window of the server, when this app started it and it still runs.
    func started() -> Int? {
        guard let text = try? String(contentsOf: folder.appendingPathComponent(OllamaEngine.note), encoding: .utf8) else { return nil }
        let parts = text.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        guard parts.count == 3, parts[2] == base.port, parts[0] > 1, kill(pid_t(parts[0]), 0) == 0 else { return nil }
        return parts[1]
    }

    /// How much of a loaded model is outside graphics memory, in percent, as `ollama ps` counts it. Nil for none, and for an
    /// Ollama that doesn't say.
    static func outside(size: Double?, graphics: Double?) -> Int? {
        guard let size, size > 0, let graphics, graphics >= 0, graphics < size else { return nil }
        let percent = Int(((size - graphics) / size * 100).rounded())
        return percent > 0 ? percent : nil
    }

    /// The part of the Mac's memory its graphics processor may use, as Metal says it: about two thirds of a small
    /// Mac's and more of a large one's. Without that word, two thirds.
    static let graphicsMemory: UInt64 = MTLCreateSystemDefaultDevice().map(\.recommendedMaxWorkingSetSize).flatMap { $0 > 0 ? $0 : nil }
        ?? ProcessInfo.processInfo.physicalMemory / 3 * 2

    /// What Ollama gives a model that sets no context of its own when its server was started without
    /// `OLLAMA_CONTEXT_LENGTH`, by the memory of the graphics processor. It gives a model less when that does not fit.
    static func standardContext(graphics: UInt64 = graphicsMemory) -> Int {
        let gigabytes = Double(graphics) / 1_073_741_824
        return gigabytes < 23 ? 4096 : gigabytes < 47 ? 32768 : 262144
    }

    /// The models, from `/api/tags` and `/api/ps`. `server` is the server's context window when it is known, and `own` the
    /// context each model that sets one runs at (`ownContext`). Without either, an unloaded model's window is a guess:
    /// Ollama gives each model as much as fits. A guess warns and never keeps a model from being chosen: the launch
    /// loads the model and then knows (see `EngineRun.step`).
    static func read(tags: Data, running: Data, tool: String, server known: Int?, own: [String: Int] = [:],
                     graphics: UInt64 = graphicsMemory) throws -> Catalog {
        let harness = Harness.named(tool)
        let list = try JSONDecoder().decode(Tags.self, from: tags).models
        let loaded = (try? JSONDecoder().decode(Running.self, from: running).models) ?? []
        // A loaded model with less context than it was trained for hints at the server's window, unless it sets its own.
        let seen = loaded.compactMap { entry -> Int? in
            guard own[entry.name] == nil, let context = entry.context_length,
                  let trained = list.first(where: { $0.name == entry.name })?.details?.context_length, context < trained else { return nil }
            return context
        }.max()
        let window = known ?? seen ?? standardContext(graphics: graphics)
        var items: [Model] = [], ids = Set<String>()
        for entry in list where printable(entry.name) && !entry.name.hasPrefix("-") && ids.insert(entry.name).inserted {
            guard chats(entry) else { continue }
            let running = loaded.first { $0.name == entry.name }
            let trained = entry.details?.context_length.flatMap { $0 > 0 ? $0 : nil }
            if let remote = remote(entry) {
                let short = harness.minimum.map { floor in trained.map { $0 < floor } ?? false } ?? false
                items.append(Model(id: entry.name, alias: "", loaded: false, loading: false, favorite: false, limit: trained,
                                   reason: short ? "Requires " + Catalog.size(harness.minimum ?? 0) : "Prompts go to " + remote, blocked: short,
                                   estimated: false, remote: remote, traits: ModelTraits.ollama(entry.capabilities, family: entry.details?.family)))
                continue
            }
            // A model's own context is what Ollama loads it with, no more than it was trained for.
            let set = own[entry.name].map { size in trained.map { min($0, size) } ?? size }
            let limit = running?.context_length.flatMap { $0 > 0 ? $0 : nil } ?? set ?? trained.map { min($0, window) } ?? window
            let estimated = running == nil && set == nil && (known == nil || trained == nil)
            var reason = "", blocked = false
            if let floor = harness.minimum, limit < floor {
                blocked = !estimated || (trained ?? floor) < floor
                reason = "Requires " + Catalog.size(floor)
            }
            let size = entry.size.flatMap { $0 >= 1 && $0 < 1e15 ? Int($0) : nil }
            items.append(Model(id: entry.name, alias: "", loaded: running != nil, loading: false, favorite: false, limit: limit,
                               reason: reason, blocked: blocked, estimated: estimated,
                               size: size, footprint: running?.size.flatMap { $0 >= 1 && $0 < 1e15 ? Int($0) : nil },
                               outside: outside(size: running?.size, graphics: running?.size_vram),
                               traits: ModelTraits.ollama(entry.capabilities, family: entry.details?.family)))
        }
        // The cloud models come after the Mac's own, so that none is the first choice.
        func rank(_ model: Model) -> Int { model.blocked ? 0 : model.cloud ? 1 : model.loaded ? 3 : 2 }
        items.sort { rank($0) > rank($1) }
        var catalog = Catalog(state: items.isEmpty ? .empty : .ready, models: items, tool: tool, engine: EngineKind.ollama.name)
        // All that is loaded, an embedding model too, which the list of chat models leaves out.
        catalog.used = loaded.compactMap { $0.size.flatMap { $0 >= 1 && $0 < 1e15 ? Int($0) : nil } }.reduce(0, +)
        catalog.unlisted = loaded.count { running in !items.contains { $0.id == running.name } }
        // Every model a harness could use runs at the server's window, and a longer prompt is cut without a word.
        if let floor = harness.minimum, window < floor, items.contains(where: { !$0.cloud }) {
            catalog.issue = "Ollama \(known == nil ? "most likely gives" : "gives") a \(Catalog.size(window)) context window, and \(harness.name) needs "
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

    /// The person's Load keeps the model until it is unloaded, whatever requests come after. An unload asks Ollama to
    /// keep it no time at all.
    func change(_ change: Catalog.Change, _ id: String) async -> Outcome { await ask(change, id, keep: change == .load ? -1 : 0) }
    /// For a chat, Ollama keeps the model as long as it keeps any: five minutes after the last request, unless it is told otherwise.
    func prepare(_ id: String) async -> Outcome { await ask(.load, id, keep: nil) }
    /// A load asks for an empty answer from the model, which Ollama loads for it.
    private func ask(_ change: Catalog.Change, _ id: String, keep: Int?) async -> Outcome {
        let patience: TimeInterval = change == .load ? 1800 : 15
        guard let link = ServerLink(base: base, token: token, wait: patience, total: patience) else { return .failed(Catalog(state: .localOnly, engine: name).message) }
        defer { link.close() }
        var asked: [String: Any] = ["model": id]
        if let keep { asked["keep_alive"] = keep }
        let body = try? JSONSerialization.data(withJSONObject: asked)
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
    /// `/api/ps` has a model from the moment its program is up, before it is all read from the disk. Ollama takes a name without its
    /// tag for the latest.
    func holds(_ names: [String]) async -> Bool? {
        guard let link = ServerLink(base: base, token: token) else { return nil }
        defer { link.close() }
        guard let (code, data) = try? await link.send("/api/ps"), code == 200, let running = try? JSONDecoder().decode(Running.self, from: data) else { return nil }
        let known = names + names.map { $0 + ":latest" }
        return running.models.contains { known.contains($0.name) }
    }
    func activity() async -> Int? { nil }
    func pace() async -> [String: Pace]? { nil }
    func speeds() -> [String: Speed] { [:] }
    func recent() -> [String: Speed] { [:] }
}
