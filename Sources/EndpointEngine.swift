import CryptoKit
import Foundation
import Synchronization

/// The kinds of server the custom endpoint recognizes, for what they can say beyond a list of model ids.
enum EndpointPreset: String, Codable, Sendable, CaseIterable {
    /// Any server with OpenAI's model list: mlx-lm, vLLM, Jan, LocalAI, Osaurus, exo and the like.
    case generic
    /// llama.cpp's llama-server: each model's context window, loading and unloading in its router mode, and
    /// the replies under way from `/slots`.
    case llama
    /// LM Studio: each model's context window and size, and loading with a context window of the app's choosing.
    case lmstudio
    /// Splash that the person started: its model's window and abilities, the replies under way, and its memory given back.
    case splash
    var name: String {
        switch self {
        case .generic: "Custom Endpoint"
        case .llama: "llama-server"
        case .lmstudio: "LM Studio"
        case .splash: "Splash"
        }
    }
}

/// Where the custom endpoint is, as the person set it in Settings. Its key is not here: the Keychain holds it.
struct EndpointSettings: Codable, Equatable, Sendable {
    /// The address as typed, e.g. `http://127.0.0.1:8080`. A `/v1` at its end is left out when it is used.
    var url: String
    /// The server the person agreed that chats may go to, when it is not this Mac: its scheme, host and port, as
    /// `origin` says them. Empty for this Mac. Never from the file, where any program could write it: see `EndpointYes`.
    var confirmed = ""
    /// The chat it is read for was started on another server (`EndpointYes.bars`).
    var barred = false
    /// What the server was found to be, and the ways it answers, when it was last examined.
    var preset = EndpointPreset.generic
    var wires: [String] = []

    static let file = "endpoint"
    private enum CodingKeys: String, CodingKey { case url, preset, wires }

    init(url: String, confirmed: String = "", preset: EndpointPreset = .generic, wires: [String] = []) {
        self.url = url
        self.confirmed = confirmed
        self.preset = preset
        self.wires = wires
    }
    /// A file with the address alone, as someone may write it by hand, is read with the rest as before an examination.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        url = try values.decode(String.self, forKey: .url)
        preset = (try? values.decodeIfPresent(EndpointPreset.self, forKey: .preset)) ?? .generic
        wires = (try? values.decodeIfPresent([String].self, forKey: .wires)) ?? []
    }

    /// The address the app asks, without a slash or `/v1` at its end. Nil for one that is not an http or https
    /// address of a host, or that carries a name, a password, a query or a fragment.
    static func address(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, printable(text), !text.contains(" ") else { return nil }
        if !text.contains("://") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        if text.lowercased().hasSuffix("/v1") { text.removeLast(3) }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              (1 ... 65535).contains(url.port ?? (scheme == "https" ? 443 : 80)) else { return nil }
        return url
    }
    var address: URL? { EndpointSettings.address(url) }
    var host: String { address?.host?.lowercased() ?? "" }
    /// The scheme, host and port, as `http://studio.lan:8080`: what a yes is given to. Another port of the same
    /// host may be another server, and https in place of http another way of sending.
    var origin: String {
        guard let address, let scheme = address.scheme?.lowercased() else { return "" }
        return scheme + "://" + host + ":" + String(address.port ?? (scheme == "https" ? 443 : 80))
    }
    /// What the person is asked before chats go to another computer. Over plain http it says that anyone on the way
    /// can read them, and the key.
    static func question(_ settings: EndpointSettings?) -> String {
        let host = settings?.host ?? "it"
        let base = "This address is not this Mac. Every prompt, file and reply of a chat on the custom endpoint goes over the network to \(host)."
        guard settings?.plaintext == true else { return base + " Use it only for a computer you trust." }
        return base + " The address is http, not https, so they and the endpoint's key travel unencrypted: anyone on the network between "
            + "can read them. Use it only for a computer you trust, on a network you trust."
    }
    /// Whether it is on this Mac.
    var loopback: Bool { address.map { ServerLink.loopback($0.host ?? "") } ?? true }
    /// Whether prompts, replies and the key would cross the network unencrypted: plain http to another computer.
    var plaintext: Bool { !loopback && address?.scheme?.lowercased() == "http" }
    /// Whether the app may talk to it: on this Mac, or at the scheme, host and port the person confirmed.
    var allowed: Bool { address != nil && !barred && (loopback || (!confirmed.isEmpty && confirmed == origin)) }
    var answers: Recipe.Wires {
        var result: Recipe.Wires = []
        for wire in wires {
            switch wire {
            case "messages": result.insert(.messages)
            case "responses": result.insert(.responses)
            case "chat": result.insert(.chat)
            default: break
            }
        }
        return result
    }
    /// The key's place in the Keychain: the address, so that a key goes to no other server than its own.
    var account: String { address?.absoluteString ?? "" }

    static func read(_ store: Store) -> EndpointSettings? {
        guard let data = try? Data(contentsOf: store.file(file)), var settings = try? JSONDecoder().decode(EndpointSettings.self, from: data) else { return nil }
        settings.barred = EndpointYes.bars(settings.origin)
        if !settings.loopback, EndpointYes.allows(settings.origin) { settings.confirmed = settings.origin }
        return settings
    }
}

/// What a look at an endpoint found.
struct EndpointExamination: Equatable, Sendable {
    var state: Catalog.State
    var preset = EndpointPreset.generic
    /// The ways harnesses may use: all but those the server said it does not have.
    var wires: Recipe.Wires = []
    /// Of those, the ones it neither refused nor said it lacks: whether they work shows only in a chat.
    var unsure: Recipe.Wires = []
    var models: [String] = []
    /// Why nothing was reached, where more is known than that.
    var trouble = ""
}

/// A server the person names by its address. The app asks it for model ids, and where it recognizes the server
/// as llama-server or LM Studio, for what those say beyond that. Harnesses are set up by the app's recipes, for
/// the ways of asking it was found to answer.
struct EndpointEngine: Engine {
    let settings: EndpointSettings
    let key: String
    let helper: String
    /// What `/slots` said last, for the speed between two looks.
    let live: EndpointLive
    /// Why there was no key as the engine was made, where there may be one (`EndpointKeyWord.trouble`).
    var keyless: String? = nil
    /// It was looked at for the first time and did not answer: nobody knows yet which harnesses can use it, and none is
    /// refused for that.
    var silent = false

    var kind: EngineKind { .endpoint }
    var name: String { kind.name }
    var capabilities: EngineCapabilities {
        switch settings.preset {
        case .generic: []
        case .llama: [.details, .loadUnload, .busy, .livePace]
        case .lmstudio: [.details, .loadUnload]
        case .splash: [.details, .loadUnload, .memory, .busy, .livePace]
        }
    }
    var source: URL { URL(string: "https://github.com/ggml-org/llama.cpp")! }
    var runner: [String] { [helper, "--run", kind.rawValue] }
    var local: Bool { settings.loopback }
    /// With a digest of the key, so that a new key makes a new engine: the window and new chats ask with it at once.
    var identity: String {
        let mark = key.isEmpty ? "" : SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return [kind.rawValue, settings.url, settings.confirmed, settings.preset.rawValue, settings.wires.joined(separator: ","), keyless ?? mark]
            .joined(separator: " ")
    }
    func present() -> Bool { true }
    func port() -> Int? { settings.address.flatMap { $0.port ?? ($0.scheme == "https" ? 443 : 80) } }
    var target: Recipe.Target? {
        guard let base = settings.address, settings.allowed else { return nil }
        return Recipe.Target(base: base.absoluteString, name: settings.preset.name, wires: settings.answers, key: key, silent: silent, splash: settings.preset == .splash)
    }

    static func make(store: Store) -> EndpointEngine {
        let settings = EndpointSettings.read(store) ?? EndpointSettings(url: "")
        // What is known at once: nothing waits here for the Keychain.
        let word = EndpointKeys.word(settings.account)
        var made = make(store: store, key: word.key)
        made.keyless = word.trouble
        return made
    }
    /// With a key from elsewhere: `--run`'s, which the app gave it. See `HookAsk`.
    static func make(store: Store, key: String) -> EndpointEngine {
        EndpointEngine(settings: EndpointSettings.read(store) ?? EndpointSettings(url: ""), key: key, helper: Engines.helper, live: EndpointLive())
    }

    /// The same endpoint, looked at now when it has not been: the ways it answers decide which harnesses can start.
    func examined() async -> EndpointEngine {
        guard settings.wires.isEmpty else { return self }
        let found = await EndpointEngine.examine(settings, key: key)
        guard found.state == .ready || found.state == .empty else {
            var same = self
            same.silent = true
            return same
        }
        var settings = settings
        settings.preset = found.preset
        settings.wires = found.wires.names
        return EndpointEngine(settings: settings, key: key, helper: helper, live: live, keyless: keyless)
    }
    /// The server wants a key, and has none or another.
    private var unkeyed: Catalog {
        var catalog = Catalog(state: .auth, engine: name)
        catalog.trouble = trouble ?? ""
        return catalog
    }

    /// Why there is no key, as it is by now. Nil for an engine that got its key from elsewhere.
    var trouble: String? { keyless == nil ? nil : EndpointKeys.word(settings.account).trouble }
    /// The key to ask the server with. A Keychain that is open answers at once, so that the first question after a start has
    /// the key too. A person whom macOS asks is not waited for: a server that needs no key answers without.
    private func known() async -> String {
        keyless == nil ? key : await EndpointKeys.answer(settings.account, within: .milliseconds(500)).key
    }

    private func link(wait: TimeInterval = 2, total: TimeInterval = 4) async -> ServerLink? {
        guard settings.allowed else { return nil }
        return ServerLink(base: settings.address, token: await known(), wait: wait, total: total, remote: !settings.loopback)
    }

    // MARK: Looking at it

    /// What one way of asking came to.
    enum Way: Equatable { case there, missing, refusedKey, unsure }

    /// Each way is sent an empty list, valid JSON that is no request: a server that has the way refuses it as it reads
    /// it, before it looks for a model or waits for its turn, and one that lacks the way says so with 404, or as
    /// LM Studio does, in words. (Seen on llama-server and its router, LM Studio, mlx-lm and Ollama, and in vLLM's
    /// source. A request without a model or messages made llama-server write a token, and mlx-lm drop its model and
    /// answer 404.) An answer that is neither says nothing, and neither does none.
    static let question = Data("[]".utf8)
    static func way(_ code: Int, _ answer: Data) -> Way {
        let text = String(decoding: answer.prefix(2048), as: UTF8.self)
        if [401, 403].contains(code) { return .refusedKey }
        if [404, 405, 501].contains(code) || text.contains("Unexpected endpoint") { return .missing }
        return code == 500 || (400 ..< 500).contains(code) && ![408, 429].contains(code) ? .there : .unsure
    }

    /// Finds what the server at an address is and which ways of asking it answers.
    static func examine(_ settings: EndpointSettings, key: String) async -> EndpointExamination {
        guard settings.address != nil else { return EndpointExamination(state: .invalid) }
        guard settings.allowed, let link = ServerLink(base: settings.address, token: key, wait: 4, total: 8, remote: !settings.loopback)
        else { return EndpointExamination(state: .localOnly) }
        defer { link.close() }
        do {
            let (code, data) = try await link.send("/v1/models")
            if [401, 403].contains(code) { return EndpointExamination(state: .auth) }
            if code == 503 { return EndpointExamination(state: .loading) }
            guard code == 200, let ids = modelIDs(data) else { return EndpointExamination(state: .invalid) }
            var result = EndpointExamination(state: ids.isEmpty ? .empty : .ready, models: ids)
            if (EndpointEngine.object(data)?["data"] as? [[String: Any]] ?? []).contains(where: { $0["owned_by"] as? String == "splash" }) {
                result.preset = .splash
            } else if let props = try? await link.send("/props"), let found = object(props.1),
               found["default_generation_settings"] != nil || found["build_info"] != nil {
                result.preset = .llama
            } else if let listed = try? await link.send("/api/v1/models"), listed.0 == 200, object(listed.1)?["models"] is [Any] {
                result.preset = .lmstudio
            }
            for (path, wire) in [("/v1/messages", Recipe.Wires.messages), ("/v1/responses", .responses), ("/v1/chat/completions", .chat)] {
                let answer = try? await link.send(path, method: "POST", body: question)
                switch answer.map({ way($0.0, $0.1) }) ?? .unsure {
                case .there: result.wires.insert(wire)
                case .missing: break
                // Some servers list their models to anyone and ask for the key only here.
                case .refusedKey: return EndpointExamination(state: .auth)
                case .unsure: result.wires.insert(wire); result.unsure.insert(wire)
                }
            }
            return result
        } catch { return EndpointExamination(state: Catalog.failure(error), trouble: trouble(error, settings)) }
    }

    /// What keeps this Mac from a server that may well be there: its certificate, or macOS, which asks before an app may
    /// reach the local network and then says only that there is no connection.
    static func trouble(_ error: Error, _ settings: EndpointSettings) -> String {
        switch (error as? URLError)?.code {
        case .serverCertificateUntrusted?, .serverCertificateHasUnknownRoot?, .serverCertificateHasBadDate?, .serverCertificateNotYetValid?:
            "This Mac does not trust the server's certificate"
        case .secureConnectionFailed?: "The server does not answer https at this address"
        case .notConnectedToInternet? where !settings.loopback:
            "No connection. For a computer on your network, allow \(appName) in System Settings › Privacy & Security › Local Network"
        default: ""
        }
    }

    /// The harnesses the app can start on what was found, by name.
    static func harnesses(_ found: EndpointExamination) -> [String] {
        guard found.state == .ready else { return [] }
        return Harness.known.filter { Recipe.refusal($0.id, target: Recipe.Target(base: "", name: "", wires: found.wires)) == nil }.map(\.name)
    }
    /// What Settings says of the server, in one line beside its address: the harnesses are counted, and named in its tooltip.
    static func finding(_ found: EndpointExamination) -> String {
        switch found.state {
        case .ready:
            let count = harnesses(found).count
            let models = found.models.count == 1 ? "1 model" : "\(found.models.count) models"
            if !found.unsure.isEmpty { return "\(found.preset.name) · \(models) · can't tell which harnesses work" }
            return "\(found.preset.name) · \(models) · " + (count == 0 ? "no harness can use it" : count == 1 ? "1 harness" : "\(count) harnesses")
        case .empty: return "\(found.preset.name) lists no models"
        case .auth: return found.trouble.isEmpty ? "The server refused the key" : "The server wants a key. " + found.trouble
        case .timeout: return "The server is not responding"
        case .loading: return "The server is still loading its model"
        case .offline: return found.trouble.isEmpty ? "Nothing answers at this address" : found.trouble
        case .localOnly: return "Not asked: chats may not go to this computer"
        default: return "No model list at this address"
        }
    }

    private static func object(_ data: Data) -> [String: Any]? { try? JSONSerialization.jsonObject(with: data) as? [String: Any] }
    private static func modelIDs(_ data: Data) -> [String]? {
        guard let list = object(data)?["data"] as? [[String: Any]] else { return nil }
        return list.compactMap { $0["id"] as? String }.filter { printable($0) && !$0.isEmpty && !$0.hasPrefix("-") }
    }

    // MARK: Its models

    func health() async -> Catalog.State {
        guard settings.address != nil else { return .invalid }
        guard let link = await link(wait: 10, total: 10) else { return .localOnly }
        defer { link.close() }
        do {
            let (code, _) = try await link.send("/v1/models")
            return [401, 403].contains(code) ? .auth : code == 200 ? .ready : code == 503 ? .loading : .invalid
        } catch { return Catalog.failure(error) }
    }

    func catalog(for tool: String) async -> Catalog {
        guard settings.address != nil else { return Catalog(state: .invalid, engine: name) }
        guard let link = await link() else { return Catalog(state: .localOnly, engine: name) }
        defer { link.close() }
        do {
            if settings.preset == .lmstudio {
                let (code, data) = try await link.send("/api/v1/models")
                if [401, 403].contains(code) { return unkeyed }
                guard code == 200 else { return Catalog(state: .invalid, engine: name) }
                return EndpointEngine.read(lmstudio: data, tool: tool)
            }
            let (code, data) = try await link.send("/v1/models")
            if [401, 403].contains(code) { return unkeyed }
            // llama-server answers so while it reads its model from the disk.
            if code == 503 { return Catalog(state: .loading, engine: name) }
            guard code == 200 else { return Catalog(state: .invalid, engine: name) }
            var catalog = EndpointEngine.read(models: data, tool: tool, preset: settings.preset)
            if settings.preset == .splash { catalog.tell(await SplashStatus.ask(link)) }
            return catalog
        } catch { return Catalog(state: Catalog.failure(error), engine: name) }
    }

    /// OpenAI's model list, with what llama-server adds to it: each model's state, its size and its context window,
    /// from the server's own figures or from the `--ctx-size` it starts the model with.
    /// The trained length that `--override-kv <arch>.context_length=int:N` sets, the last one given.
    static func trainedLength(_ args: [String]) -> Int? {
        var found: Int?
        for (flag, value) in zip(args, args.dropFirst()) where flag == "--override-kv" {
            for item in value.split(separator: ",") {
                guard let range = item.range(of: ".context_length=int:"), let length = Int(item[range.upperBound...]) else { continue }
                found = length
            }
        }
        return found
    }

    /// Whether llama-server is told to answer several requests at once, each in a part of the context (`--parallel 2`), and
    /// not all of them in the whole of it (`--kv-unified`), as it does by itself.
    static func splits(_ args: [String]) -> Bool {
        guard !args.contains("--kv-unified"), !args.contains("-kvu"),
              let at = args.lastIndex(where: { $0 == "--parallel" || $0 == "-np" }), at + 1 < args.count else { return false }
        return (Int(args[at + 1]) ?? 1) > 1
    }

    static func read(models data: Data, tool: String, preset: EndpointPreset) -> Catalog {
        let name = EngineKind.endpoint.name
        guard let list = object(data)?["data"] as? [[String: Any]] else { return Catalog(state: .invalid, engine: name) }
        let harness = Harness.named(tool)
        // llama-server lists its models in Ollama's words too, with what each takes: `multimodal` with a projector.
        var sight: [String: Bool] = [:]
        for entry in object(data)?["models"] as? [[String: Any]] ?? [] {
            guard let can = entry["capabilities"] as? [String] else { continue }
            for name in [entry["model"], entry["name"]].compactMap({ $0 as? String }) { sight[name] = can.contains("multimodal") || can.contains("vision") }
        }
        var items: [Model] = [], unknown = false, ids = Set<String>()
        for entry in list {
            guard let id = entry["id"] as? String, printable(id), !id.isEmpty, !id.hasPrefix("-"), ids.insert(id).inserted else { continue }
            let status = (entry["status"] as? [String: Any])?["value"] as? String
            // A download under way or cut off, and a model that writes no text: speech or decisions, as llama-server says.
            if let status, ["downloading", "incomplete"].contains(status) { continue }
            if let writes = (entry["architecture"] as? [String: Any])?["output_modalities"] as? [String], !writes.isEmpty, !writes.contains("text") { continue }
            let meta = entry["meta"] as? [String: Any]
            let args = (entry["status"] as? [String: Any])?["args"] as? [String] ?? []
            let given = args.firstIndex { $0 == "--ctx-size" || $0 == "-c" }
                .flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil }.flatMap { $0 > 0 ? $0 : nil }
            // A trained length given on the command line, as for YaRN, is the one the model is started with.
            let overridden = trainedLength(args)
            let trained = (meta?["n_ctx_train"] as? Int) ?? overridden ?? (entry["context_length"] as? Int)
            // llama-server gives a model no longer a window than it was trained for, whatever --ctx-size asks.
            let asked = given.map { given in trained.map { $0 > 0 ? min(given, $0) : given } ?? given }
            let window = (meta?["n_ctx"] as? Int) ?? asked ?? (entry["max_model_len"] as? Int)
            let limit = (window ?? trained).flatMap { $0 > 0 ? $0 : nil }
            if limit == nil { unknown = true }
            // A llama-server of one model has no state for it. It lists it once it is in memory, with what it holds.
            let only = preset == .llama && status == nil && meta != nil
            var reason = "", blocked = false
            if let floor = harness.minimum, let limit, limit < floor { blocked = true; reason = "Requires " + Catalog.size(floor) }
            let size = (meta?["size"] as? Int).flatMap { $0 > 0 ? $0 : nil }
            // Until it is loaded, the window of a model that several replies share is a guess: each gets its part of it.
            let shared = meta?["n_ctx"] == nil && splits(args)
            var model = Model(id: id, alias: "", loaded: status == "loaded" || only, loading: status == "loading", favorite: false, limit: limit,
                              reason: reason, blocked: blocked, estimated: limit != nil && (window == nil || shared), size: size)
            // Without a state of its own, a model the server lists is one it serves, and does not unload.
            model.served = status == nil
            model.traits = SplashSaid.read(entry)?.traits ?? ModelTraits.listed(entry)
            if model.traits.vision == nil { model.traits.vision = sight[id] }
            items.append(model)
        }
        var catalog = Catalog(state: items.isEmpty ? .empty : .ready, models: items, tool: tool, engine: name)
        if unknown, let floor = harness.minimum {
            catalog.issue = "\(preset.name) does not say how long a context window its models have. "
                + "\(harness.name) needs \(Catalog.size(floor)): set the server's context window to that or more."
        }
        return catalog
    }

    /// LM Studio's own list: chat models with their size, and the context window of a loaded one, else the most it takes.
    static func read(lmstudio data: Data, tool: String) -> Catalog {
        let name = EngineKind.endpoint.name
        guard let list = object(data)?["models"] as? [[String: Any]] else { return Catalog(state: .invalid, engine: name) }
        let harness = Harness.named(tool)
        var items: [Model] = []
        // A model that sees is "vlm" in its older lists, and an "llm" with `capabilities.vision` in its newer ones.
        for entry in list where ["llm", "vlm"].contains(entry["type"] as? String ?? "llm") {
            guard let id = entry["key"] as? String, printable(id), !id.isEmpty, !id.hasPrefix("-") else { continue }
            let instances = entry["loaded_instances"] as? [[String: Any]] ?? []
            let given = (instances.first?["config"] as? [String: Any])?["context_length"] as? Int
            let most = entry["max_context_length"] as? Int
            // A model the app loads is given the app's window, as far as it takes one that long. One that LM Studio loads
            // for a request gets a window of LM Studio's own, often 8K: so the launch has to load it first, as it does
            // for every window that is only an estimate.
            let limit = given ?? most.map { min($0, OllamaEngine.context) }
            var reason = "", blocked = false
            if let floor = harness.minimum, let limit, limit < floor { blocked = true; reason = "Requires " + Catalog.size(floor) }
            items.append(Model(id: id, alias: "", loaded: !instances.isEmpty, loading: false, favorite: false, limit: limit, reason: reason,
                               blocked: blocked, estimated: instances.isEmpty, size: (entry["size_bytes"] as? Int).flatMap { $0 > 0 ? $0 : nil },
                               traits: ModelTraits.listed(entry)))
        }
        return Catalog(state: items.isEmpty ? .empty : .ready, models: items, tool: tool, engine: name)
    }

    /// By LM Studio's list, or the one of llama-server's router. A server of one model has it for as long as it runs, and says no state.
    func holds(_ names: [String]) async -> Bool? {
        guard settings.preset != .generic, settings.loopback, let link = await link() else { return nil }
        defer { link.close() }
        if settings.preset == .splash { return await SplashStatus.ask(link).map { !$0.released } }
        guard let (code, data) = try? await link.send(settings.preset == .lmstudio ? "/api/v1/models" : "/v1/models"), code == 200 else { return nil }
        return EndpointEngine.holds(names, in: data, preset: settings.preset)
    }
    static func holds(_ names: [String], in data: Data, preset: EndpointPreset) -> Bool? {
        let list = object(data)?[preset == .lmstudio ? "models" : "data"] as? [[String: Any]] ?? []
        guard let entry = list.first(where: { names.contains($0[preset == .lmstudio ? "key" : "id"] as? String ?? "") }) else { return nil }
        if preset == .lmstudio { return (entry["loaded_instances"] as? [Any]).map { !$0.isEmpty } }
        return ((entry["status"] as? [String: Any])?["value"] as? String).map { $0 == "loaded" }
    }

    // MARK: Loading and unloading

    func change(_ change: Catalog.Change, _ id: String) async -> Outcome {
        let patience: TimeInterval = change == .load ? 1800 : 30
        guard let link = await link(wait: patience, total: patience) else { return .failed(Catalog(state: .localOnly, engine: name).message) }
        defer { link.close() }
        do {
            switch settings.preset {
            case .generic:
                return .failed("\(name) does not load or unload models on request.")
            // It has one model, which it loads again with any request.
            case .splash:
                return change == .load ? await SplashStatus.wake(id, link) : await SplashStatus.release(link)
            case .llama:
                // Its router answers a load at once and loads in the background: the list then says "loading". It answers an
                // unload at once too, unless it is asked to wait for the model to be gone.
                let body = try JSONSerialization.data(withJSONObject: ["model": id])
                let (code, data) = try await link.send(change == .load ? "/models/load" : "/models/unload?wait=1", method: "POST", body: body)
                if code == 200 { return change == .load ? try await arrival(of: id, link) : .done }
                // It refuses to load a model that is loaded or on its way, for another request or since the list was read.
                if code == 400, change == .load, let state = try? await routed(id, link)?["value"] as? String, ["loading", "loaded"].contains(state) {
                    return try await arrival(of: id, link)
                }
                // A server of one model has no router to ask, and the model it serves is loaded as long as it runs.
                if code == 404, change == .load, let listed = try? await link.send("/v1/models").1,
                   let models = EndpointEngine.object(listed)?["data"] as? [[String: Any]],
                   !models.contains(where: { $0["status"] != nil }), models.contains(where: { $0["id"] as? String == id }) {
                    return .done
                }
                return failure(change, code, data)
            case .lmstudio:
                if change == .load {
                    // LM Studio would load it with a window of its own choosing. The app asks for one long enough.
                    let (_, listed) = try await link.send("/api/v1/models")
                    let most = ((EndpointEngine.object(listed)?["models"] as? [[String: Any]])?
                        .first { $0["key"] as? String == id }?["max_context_length"] as? Int) ?? OllamaEngine.context
                    let body = try JSONSerialization.data(withJSONObject: ["model": id, "context_length": min(most, OllamaEngine.context)])
                    let (code, data) = try await link.send("/api/v1/models/load", method: "POST", body: body)
                    return code == 200 ? .done : failure(change, code, data)
                }
                let (_, listed) = try await link.send("/api/v1/models")
                let instances = ((EndpointEngine.object(listed)?["models"] as? [[String: Any]])?
                    .first { $0["key"] as? String == id }?["loaded_instances"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
                for instance in instances {
                    let body = try JSONSerialization.data(withJSONObject: ["instance_id": instance])
                    let (code, data) = try await link.send("/api/v1/models/unload", method: "POST", body: body)
                    if code != 200 { return failure(change, code, data) }
                }
                return .done
            }
        } catch { return .failed(Catalog(state: Catalog.failure(error), engine: name).message) }
    }
    /// The state of a model in the list of llama-server's router: its `value`, and `failed` with an `exit_code` once a load
    /// did not work. Nil when the list does not have it, or does not come.
    private func routed(_ id: String, _ link: ServerLink) async throws -> [String: Any]? {
        let (code, data) = try await link.send("/v1/models")
        guard code == 200, let list = EndpointEngine.object(data)?["data"] as? [[String: Any]] else { return nil }
        return list.first { $0["id"] as? String == id }?["status"] as? [String: Any]
    }
    /// What a load comes to that llama-server's router has begun: it is waited for, as every other engine's is, so that a
    /// chat learns the window the model got, and a person that it did not load. Ends when the server does.
    private func arrival(of id: String, _ link: ServerLink, every pause: Duration = .milliseconds(400)) async throws -> Outcome {
        let deadline = ContinuousClock.now + .seconds(1800)
        var absent = 0
        while ContinuousClock.now < deadline {
            switch try await routed(id, link) {
            case let state? where ["loaded", "sleeping"].contains(state["value"] as? String ?? ""): return .done
            case let state? where state["failed"] as? Bool == true:
                let status = (state["exit_code"] as? Int).map { " (exit status \($0))" } ?? ""
                return .failed("llama-server could not load \(id)\(status). What it printed says why.")
            case let state? where state["value"] as? String == "loading": absent = 0
            // Gone from its list, or unloaded again for another: a few looks, as the list may be a moment behind.
            default:
                absent += 1
                if absent > 5 { return .failed("llama-server did not load \(id).") }
            }
            try await Task.sleep(for: pause)
        }
        return .failed(Catalog(state: .timeout, engine: name).message)
    }
    private func failure(_ change: Catalog.Change, _ code: Int, _ data: Data) -> Outcome {
        let said = EndpointEngine.object(data)
        let text = (said?["error"] as? String) ?? ((said?["error"] as? [String: Any])?["message"] as? String)
        if let text, printable(text), !text.isEmpty { return .failed("\(settings.preset.name): " + String(text.prefix(280))) }
        return .failed("\(settings.preset.name) could not \(change.rawValue) this model (HTTP \(code)).")
    }

    // MARK: What it is doing

    /// llama-server's slots: how many replies are under way, and how many tokens each has written. In its router
    /// mode each loaded model has slots of its own.
    private func slots() async -> [String: [[String: Any]]]? {
        guard settings.preset == .llama, let link = await link(wait: 1, total: 2) else { return nil }
        defer { link.close() }
        guard let listed = try? await link.send("/v1/models"),
              let models = EndpointEngine.object(listed.1)?["data"] as? [[String: Any]] else { return nil }
        var result: [String: [[String: Any]]] = [:]
        // A router has a state for each model, and asks which model's slots are meant. A server of one model has one list.
        let router = models.contains { $0["status"] != nil }
        let asked = router ? models.filter { ($0["status"] as? [String: Any])?["value"] as? String == "loaded" }.compactMap { $0["id"] as? String }
            : [models.first?["id"] as? String ?? ""]
        for id in asked {
            guard let name = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))),
                  let answer = try? await link.send(router ? "/slots?model=" + name : "/slots"), answer.0 == 200,
                  let list = (try? JSONSerialization.jsonObject(with: answer.1)) as? [[String: Any]] else { continue }
            result[id] = list
        }
        // One started with --no-slots, or whose key doesn't open them, says nothing: that isn't "none under way".
        return result.isEmpty && !asked.isEmpty ? nil : result
    }
    /// The way to ask it, where the endpoint is a Splash that chats may go to.
    func asked() async -> ServerLink? { settings.preset == .splash ? await link() : nil }
    /// What Splash says of itself, where the endpoint is one.
    func splash() async -> SplashStatus? {
        guard settings.preset == .splash, let link = await link(wait: 1, total: 2) else { return nil }
        defer { link.close() }
        return await SplashStatus.ask(link)
    }
    func activity() async -> Int? {
        if settings.preset == .splash { return await splash()?.requests.count }
        guard let all = await slots() else { return nil }
        return all.values.joined().filter { $0["is_processing"] as? Bool == true }.count
    }
    /// The slots of llama-server. Where its router has several models loaded, those of the one with the fewest.
    func places() async -> Int? { await slots()?.values.map(\.count).filter { $0 > 0 }.min() }
    func pace() async -> [String: Pace]? {
        if settings.preset == .splash { return await splash()?.pace(live) }
        guard let all = await slots() else { return nil }
        var written: [String: Int] = [:], prompts: [EndpointLive.Prompt] = []
        for (id, list) in all {
            for slot in list where slot["is_processing"] as? Bool == true {
                let tokens = EndpointEngine.decoded(slot)
                written[id, default: 0] += tokens
                // Until the reply's first token, the slot reads its prompt.
                if tokens == 0, let read = slot["n_prompt_tokens_processed"] as? Int, read >= 0 {
                    prompts.append(EndpointLive.Prompt(model: id, slot: slot["id"] as? Int ?? 0, task: slot["id_task"] as? Int ?? 0, read: read))
                }
            }
        }
        let now = Date()
        return live.rates(written, at: now).merging(live.reading(prompts, at: now).mapValues { Pace(prompt: $0) }) {
            Pace(generation: $0.generation, prompt: $1.prompt)
        }
    }
    /// The tokens a slot has written of its reply. llama-server has put the count in an object and in a list.
    static func decoded(_ slot: [String: Any]) -> Int {
        if let next = slot["next_token"] as? [String: Any] { return next["n_decoded"] as? Int ?? 0 }
        if let next = slot["next_token"] as? [[String: Any]] { return next.compactMap { $0["n_decoded"] as? Int }.reduce(0, +) }
        return slot["n_decoded"] as? Int ?? 0
    }
    func speeds() -> [String: Speed] { [:] }
    func recent() -> [String: Speed] { [:] }
}

/// The counts of written tokens at the last look, so that two looks make a speed.
final class EndpointLive: Sendable {
    private let last = Mutex<(Date, [String: Int])?>(nil)
    /// Tokens a second for each model whose count grew since the last look. A model is named by its id, or by
    /// the empty string when the server serves one.
    func rates(_ counts: [String: Int], at now: Date) -> [String: Pace] {
        last.withLock { last in
            defer { last = (now, counts) }
            guard let (then, before) = last else { return [:] }
            let seconds = now.timeIntervalSince(then)
            guard seconds > 0.2 else { return [:] }
            var result: [String: Pace] = [:]
            for (id, count) in counts {
                // A reply that began since the last look wrote for only a part of the time between.
                guard let earlier = before[id], earlier > 0, count > earlier else { continue }
                result[id] = Pace(generation: Double(count - earlier) / seconds)
            }
            return result
        }
    }

    /// A prompt that a slot reads: its tokens so far, without those the cache held.
    struct Prompt { var model: String, slot: Int, task: Int, read: Int }
    private struct Read { var task: Int, read: Int, since: Date, speed: Double? }
    private let reads = Mutex<[String: Read]>([:])
    /// How fast each model reads, in tokens a second, over every prompt it is at. llama-server counts a prompt in batches of
    /// 2,048 tokens, which can take seconds each: so a batch is set against the time since the one before, and its speed
    /// stands until the next one. There is none until the first batch is through.
    func reading(_ prompts: [Prompt], at now: Date) -> [String: Double] {
        reads.withLock { reads in
            var next: [String: Read] = [:], result: [String: Double] = [:]
            for prompt in prompts {
                let key = prompt.model + "\n\(prompt.slot)"
                var known = Read(task: prompt.task, read: prompt.read, since: now, speed: nil)
                if let before = reads[key], before.task == prompt.task, prompt.read >= before.read {
                    let seconds = now.timeIntervalSince(before.since)
                    known = prompt.read > before.read && seconds > 0.2
                        ? Read(task: prompt.task, read: prompt.read, since: now, speed: Double(prompt.read - before.read) / seconds) : before
                }
                next[key] = known
                if let speed = known.speed { result[prompt.model, default: 0] += speed }
            }
            reads = next
            return result
        }
    }
}
