import Foundation
import Synchronization

/// A model that Splash can be started with here.
struct SplashModel: Codable, Equatable, Sendable {
    /// `OWNER/REPO`, or a GGUF's `OWNER/REPO:VARIANT`.
    var id: String
    /// What its files take on the disk.
    var bytes: Int?
    /// Where it lies, for one that Splash has not installed itself: in oMLX's folder.
    var folder: String?
    /// Where its draft lies, for such a one: the small model by which Splash writes faster. Nil where Splash finds it by itself.
    var draft: String?
    /// The name of its draft, where such a one has none on this Mac: Splash fetches none for it, and doesn't start.
    var lacks: String?
    /// The most memory that Splash is to take for it, in GB, beside what other engines hold.
    var room: Int?
    /// It has experts, of which Splash keeps as many in memory as fit and reads the others from the disk: such a model runs with less than its size.
    var streams: Bool?
    /// The context window that the person chose for it, and the whole one that it was made for, where that is known. Without a choice Splash gives it what
    /// the memory holds, which is little for a model whose experts it reads from the disk.
    var context: Int?, window: Int?

    /// The windows to choose from beside Splash's own choice: two that an agent can work with, and the whole one where it is longer.
    var contexts: [Int] {
        let usual = [128 << 10, 256 << 10].filter { $0 <= window ?? .max }
        return usual + [window].compactMap { $0 }.filter { $0 > 256 << 10 }
    }
}

/// Splash, through its program and its server's HTTP API on this Mac.
///
/// Its server has one model, so this engine lists what Splash could be started with, and a load is a start (`SplashServer`): it runs, as far
/// as the app is concerned, from the moment its program is there.
struct SplashEngine: Engine {
    /// The app's own folder.
    let folder: URL
    /// This app's helper, which sets each harness up for Splash.
    let helper: String
    /// A chat's own way to it, with the key that opens that alone (`EngineDoor`). Whoever has it reaches the server and nothing else.
    var door: (base: URL, key: String)?
    /// Where Splash is, for the checks. Nil: looked for.
    var given: SplashSite?
    /// What `/status` said last, for the speed between two looks.
    var live = EndpointLive()
    /// The most memory that its next start is to take, in GB, beside what other engines hold (`SplashRoom`).
    var room: Int?

    var kind: EngineKind { .splash }
    var name: String { kind.name }
    var capabilities: EngineCapabilities { door == nil ? [.details, .loadUnload, .memory, .busy, .livePace] : [.details] }
    var source: URL { URL(string: "https://github.com/incoai/splash")! }
    var runner: [String] { [helper, "--run", kind.rawValue] }
    /// The same whichever model it has and at whichever port: the app sees to both.
    var identity: String { kind.rawValue }
    var site: SplashSite { given ?? SplashSite.found(folder) }

    static func make(store: Store) -> SplashEngine { SplashEngine(folder: store.dir, helper: Engines.helper) }
    func present() -> Bool { site.program != nil || SplashServer.current(site) != nil }
    var base: URL { door?.base ?? SplashServer.current(site)?.base ?? URL(string: "http://127.0.0.1:\(SplashServer.port(site))")! }
    func port() -> Int? { base.port }
    /// All three ways of asking are there, and no key is asked for. It runs no tool itself, and refuses a request that offers one of the
    /// model's server.
    var target: Recipe.Target? {
        var target = Recipe.Target(base: "http://127.0.0.1:\(port() ?? SplashServer.ports.lowerBound)", name: name, key: door?.key ?? "")
        target.splash = true
        return target
    }

    /// It has no server now, and nothing is wrong.
    var idle: Bool { door == nil && site.program != nil && SplashServer.current(site) == nil }

    // MARK: Models

    func catalog(for tool: String) async -> Catalog {
        if let door {
            guard let link = ServerLink(base: door.base, token: door.key) else { return Catalog(state: .localOnly, engine: name) }
            defer { link.close() }
            guard let said = await SplashSaid.ask(link) else { return Catalog(state: .offline, engine: name) }
            return Self.read([], server: SplashServer(pid: 0, port: door.base.port ?? 0, model: said.id, phase: .ready), said: said, status: nil, known: [:], tool: tool)
        }
        let site = site, server = SplashServer.current(site)
        guard site.program != nil || server != nil else { return Catalog(state: .offline, engine: name) }
        let listed = await SplashShelf.shared.models(site)
        var said: SplashSaid?, status: SplashStatus?
        if let server, [.ready, .recovering].contains(server.phase), let base = server.base, let link = ServerLink(base: base) {
            defer { link.close() }
            said = await SplashSaid.ask(link)
            if let said, said.id == server.model { await SplashShelf.shared.learned(said, site) }
            if said != nil { status = await SplashStatus.ask(link) }
        }
        return Self.read(listed, server: server, said: said, status: status, known: await SplashShelf.shared.known(site), tool: tool)
    }

    /// The models that Splash could be started with, and what is known of the one that runs. Of any other its window is what Splash gave it
    /// last, which it reckons anew at each start by the memory that is free.
    static func read(_ listed: [SplashModel], server: SplashServer?, said: SplashSaid?, status: SplashStatus?, known: [String: SplashSaid], tool: String) -> Catalog {
        let harness = Harness.named(tool)
        var all = listed
        // Whatever runs is there to be used, whether or not Splash lists it.
        if let server, !all.contains(where: { $0.id == server.model }) { all.insert(SplashModel(id: server.model), at: 0) }
        var items: [Model] = [], ids = Set<String>()
        for entry in all where printable(entry.id) && !entry.id.isEmpty && !entry.id.hasPrefix("-") && ids.insert(entry.id).inserted {
            let here = server?.model == entry.id, now = here ? said : nil, learned = now ?? known[entry.id]
            let limit = learned?.context ?? entry.context
            var model = Model(id: entry.id, alias: "", loaded: here && now != nil && status?.released != true,
                              loading: here && (server?.phase.comes == true || server?.phase == .recovering || status?.restoring == true), favorite: false,
                              limit: limit, reason: "", blocked: false, estimated: now == nil, size: entry.bytes)
            if model.loading { model.since = server?.since }
            if model.loaded { model.footprint = status?.held }
            model.traits = learned?.traits ?? ModelTraits()
            if let floor = harness.minimum, let limit, limit < floor { (model.blocked, model.reason) = (now != nil, "Requires " + Catalog.size(floor)) }
            if let server, !server.own, !server.phase.fails {
                if !here { (model.blocked, model.reason) = (true, "Your own Splash runs another model") }
                else if server.base == nil { (model.blocked, model.reason) = (true, "It doesn’t listen at 127.0.0.1") }
                else if server.phase == .ready, said?.keyed == true { (model.blocked, model.reason) = (true, "It wants a key: set it as Custom Endpoint") }
            }
            items.append(model)
        }
        func rank(_ model: Model) -> Int { model.loaded || model.loading ? 2 : model.blocked ? 0 : 1 }
        items = items.enumerated().sorted { (-rank($0.element), $0.offset) < (-rank($1.element), $1.offset) }.map(\.element)
        var catalog = Catalog(state: items.isEmpty ? .empty : .ready, models: items, tool: tool, engine: EngineKind.splash.name)
        catalog.used = status?.held ?? 0
        return catalog
    }

    /// One that is stopped starts by itself with the next message, and is no trouble.
    func health() async -> Catalog.State {
        guard let server = SplashServer.current(site) else { return site.program == nil ? .offline : .ready }
        guard server.phase == .ready, let base = server.base else { return .ready }
        guard let link = ServerLink(base: base, wait: 10, total: 10) else { return .localOnly }
        defer { link.close() }
        do { return try await link.send("/health").0 == 200 ? .ready : .invalid } catch { return Catalog.failure(error) }
    }

    // MARK: Loading and unloading

    /// A load starts Splash with the model, after the one before it has stopped. An unload stops the server, or asks one that the app didn't
    /// start to give its memory back.
    func change(_ change: Catalog.Change, _ id: String) async -> Outcome {
        let site = site, server = SplashServer.running(site).first
        if change == .load {
            if let server, server.model == id, server.phase == .ready, let base = server.base, let link = ServerLink(base: base, wait: 1800, total: 1800) {
                // It is there, and may have let its weights go meanwhile.
                defer { link.close() }
                return await SplashStatus.ask(link)?.released == true ? await SplashStatus.wake(id, link) : .done
            }
            return await SplashStarts.shared.bring(await model(id), site)
        }
        guard let server, server.model == id else { return .done }
        if server.own { return await SplashStarts.shared.stop(site) ? .done : .failed("Splash did not stop. Try again.") }
        guard let base = server.base, let link = ServerLink(base: base, wait: 15, total: 15) else { return .failed(Catalog(state: .localOnly, engine: name).message) }
        defer { link.close() }
        return await SplashStatus.release(link)
    }
    /// For a chat: one whose model has only gone to rest is there, and its message wakes it.
    func prepare(_ id: String) async -> Outcome {
        await stands(id) ? .done : await SplashStarts.shared.bring(await model(id), site)
    }
    /// Starts it anew with the same model, which has another context window by now.
    func again(_ id: String) async -> Outcome {
        guard await SplashStarts.shared.stop(site) else { return .failed("Splash did not stop. Try again.") }
        return await prepare(id)
    }
    /// What is known of a model for its start.
    func model(_ id: String) async -> SplashModel {
        var model = await SplashShelf.shared.models(site).first { $0.id == id } ?? SplashModel(id: id)
        model.room = room
        return model
    }
    /// Whether the server that runs now has this model and answers.
    func stands(_ id: String) async -> Bool {
        guard door == nil else { return true }
        let site = site
        return await Task.detached { SplashServer.running(site).first.map { $0.model == id && $0.base != nil && [.ready, .recovering].contains($0.phase) } ?? false }.value
    }
    /// Whether its model has given its memory back, and would load it again with the next message.
    func rests() async -> Bool { await status().map { $0.released && !$0.restoring } ?? false }
    /// The memory that the app's own server was started with, in GB. Nil where that planned for the whole Mac.
    var planned: Int? { SplashNote.read(site.folder)?.room }
    /// The app's word to its helper that it starts Splash itself, for a chat in its window.
    static let keptVariable = "SHELLSTAR_SPLASH_KEPT"
    /// For the helper, as it is about to become a harness: waits until Splash has the model, and starts it with that where nobody else does.
    /// The server then ends with the harness. Says why there will be none.
    func arrives(_ id: String, kept: Bool, pause: Duration = .milliseconds(300), patience: Duration = .seconds(1800)) async -> String? {
        if await here(id) { return nil }
        // In a terminal the person sees why nothing happens yet. In the Chat view the window says it.
        if isatty(STDERR_FILENO) == 1 { fputs("  Splash is loading \(id)…\n", stderr) }
        guard kept || door != nil else {
            var next = self
            switch await SplashRoom.of(await model(id), beside: SplashRoom.held(Store(folder))) {
            case .draft(let draft): return "Splash writes \(id) with a small second model, \(draft), which isn’t on this Mac. This gets it: hf download \(draft)"
            case .full(let held): return SplashRoom.words(id, held)
            case .free(let room): next.room = room
            // Nobody can be asked here, and it runs.
            case .tight(let room, _): next.room = room
            }
            return switch await next.prepare(id) {
            case .done: nil
            case .failed(let words): words
            case .pending: "Splash was given another model meanwhile."
            }
        }
        let began = ContinuousClock.now, before = SplashNote.read(folder), since = Date().timeIntervalSince1970 - 60
        while began.duration(to: .now) < patience {
            try? await Task.sleep(for: pause)
            if await here(id) { return nil }
            // The app won't start it, and nobody has said that it is to all the same.
            if let refused = SplashRefusal.read(folder), refused.model == id, refused.at.timeIntervalSince1970 > since { return refused.words }
            // The app's own server for it has ended, and said why.
            if let note = SplashNote.read(folder), note.model == id, note != before || Double(note.started) / 1_000_000 > since, case .failed(let failure)? = SplashServer.phase(note.port, of: note.pid, in: site.runtime) {
                return failure.words(id, log: site.log)
            }
        }
        return "Splash did not get \(id) ready."
    }
    /// Whether it answers with this model now, asked by its own address or by the chat's door.
    private func here(_ id: String) async -> Bool {
        guard let door else { return await stands(id) }
        guard let link = ServerLink(base: door.base, token: door.key) else { return false }
        defer { link.close() }
        return await SplashSaid.ask(link)?.id == id
    }
    /// Why the last start of this model failed, as Splash's record says it. Said once.
    func failure(_ id: String) -> SplashFailure? { SplashGate.failed(id, site.folder) }
    func holds(_ names: [String]) async -> Bool? {
        guard let server = SplashServer.current(site), names.contains(server.model) else { return false }
        guard server.phase == .ready, let status = await status() else { return server.phase == .ready ? nil : false }
        return !status.released
    }

    // MARK: What it is doing

    func status() async -> SplashStatus? {
        guard door == nil, let server = SplashServer.current(site), server.phase == .ready, let base = server.base, let link = ServerLink(base: base, wait: 1, total: 2) else { return nil }
        defer { link.close() }
        return await SplashStatus.ask(link)
    }
    func activity() async -> Int? {
        guard SplashServer.current(site)?.phase == .ready else { return 0 }
        return await status()?.requests.count
    }
    func pace() async -> [String: Pace]? {
        // One that doesn't run writes nothing. That is an answer: nobody has to wait for one.
        guard SplashServer.current(site)?.phase == .ready else { return [:] }
        return await status()?.pace(live)
    }
    /// What it does for a chat's turn. While it starts, its record says so.
    func turn() async -> EngineTurnActivity? {
        guard let server = SplashServer.current(site) else { return nil }
        guard server.phase == .ready else {
            return server.phase.fails || server.phase == .ending ? nil : EngineTurnActivity(loading: .init(seconds: server.since.map { max(0, Date().timeIntervalSince($0)) }))
        }
        return await status()?.turn
    }
    func speeds() -> [String: Speed] { [:] }
    func recent() -> [String: Speed] { [:] }
}

/// What a server of Splash's says of its model in `/v1/models`.
struct SplashSaid: Codable, Equatable, Sendable {
    var id = ""
    var context: Int?
    var vision: Bool?
    var thinks: Bool?
    /// Its thinking can be turned off.
    var off: Bool?
    var efforts: [String] = []
    /// It wants a key, and says nothing else without.
    var keyed: Bool?

    var traits: ModelTraits {
        var traits = ModelTraits()
        traits.vision = vision
        // Splash answers every model's calls itself, in the model's own way of writing them.
        traits.tools = true
        traits.efforts = efforts
        if let thinks {
            traits.thinking = thinks || !efforts.isEmpty
            traits.switchable = off
            traits.unasked = thinks
        }
        return traits
    }
    static func read(_ entry: [String: Any]) -> SplashSaid? {
        guard entry["owned_by"] as? String == "splash", let id = entry["root"] as? String ?? entry["id"] as? String, printable(id), !id.isEmpty else { return nil }
        var said = SplashSaid(id: id)
        said.context = (entry["context_length"] as? Int ?? entry["max_model_len"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        said.vision = (entry["input_modalities"] as? [String]).map { $0.contains("image") } ?? entry["vision"] as? Bool
        if let reasoning = entry["reasoning"] as? [String: Any] {
            said.thinks = reasoning["thinks"] as? Bool
            said.off = reasoning["off"] as? Bool
            said.efforts = (reasoning["efforts"] as? [String] ?? []).filter(printable)
        }
        return said
    }
    /// The context window that a server of Splash's gives its model now: one of the app's or of the person's own.
    static func window(_ engine: any Engine) async -> Int? {
        let link = if let splash = engine as? SplashEngine { splash.door == nil ? ServerLink(base: splash.base) : nil } else { await (engine as? EndpointEngine)?.asked() }
        guard let link else { return nil }
        defer { link.close() }
        return await ask(link)?.context
    }
    static func ask(_ link: ServerLink) async -> SplashSaid? {
        guard let (code, data) = try? await link.send("/v1/models") else { return nil }
        if [401, 403].contains(code) { return SplashSaid(keyed: true) }
        guard code == 200, let list = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]] else { return nil }
        return list.lazy.compactMap(read).first
    }
}

/// What a server of Splash's says of itself in `/status`.
struct SplashStatus: Equatable, Sendable {
    struct Request: Equatable, Sendable {
        var id = 0
        /// "queued", "waiting_resources", "waiting_prefix", "prefill", "decode" or "waiting_mask".
        var phase = ""
        var prompt = 0, read = 0, written = 0
    }
    /// The requests it holds.
    var requests: [Request] = []
    /// The memory it takes for its model.
    var bytes: Int?
    /// It has given its model's memory back, as it does after ten minutes without a request, and loads it again with the next.
    var released = false
    var restoring = false
    /// The model that it has.
    var model = ""
    /// What it holds of this Mac's memory now. Nil where that is nothing.
    var held: Int? { released ? nil : bytes }

    static func read(_ data: Data) -> SplashStatus? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func count(_ value: Any?) -> Int { max(0, (value as? NSNumber)?.intValue ?? 0) }
        var status = SplashStatus()
        guard json["active_requests"] is [Any] || json["weights"] is [String: Any] else { return nil }
        status.requests = (json["active_requests"] as? [[String: Any]] ?? []).map {
            Request(id: count($0["id"]), phase: $0["phase"] as? String ?? "", prompt: count($0["prompt_tokens"]), read: count($0["prompt_processed"]), written: count($0["generated_tokens"]))
        }
        status.bytes = (json["memory_actual"] as? [String: Any]).map { count($0["current_bytes"]) }.flatMap { $0 > 0 ? $0 : nil }
        let weights = json["weights"] as? [String: Any]
        status.released = weights?["released"] as? Bool ?? false
        status.restoring = weights?["restoring"] as? Bool ?? false
        status.model = (json["instance"] as? [String: Any])?["model"] as? String ?? ""
        return status
    }
    static func ask(_ link: ServerLink) async -> SplashStatus? {
        guard let (code, data) = try? await link.send("/status"), code == 200 else { return nil }
        return read(data)
    }
    /// Has it load its weights again: any request does, and the shortest there is asks for one token.
    static func wake(_ id: String, _ link: ServerLink) async -> Outcome {
        let body = try? JSONSerialization.data(withJSONObject: ["model": id, "prompt": "a", "max_tokens": 1])
        do {
            let (code, data) = try await link.send("/v1/completions", method: "POST", body: body)
            return code == 200 ? .done : failure("load", code, data)
        } catch { return .failed(Catalog(state: Catalog.failure(error), engine: EngineKind.splash.name).message) }
    }
    /// Has it give its model's memory back. It keeps it while it answers somebody.
    static func release(_ link: ServerLink) async -> Outcome {
        do {
            let (code, data) = try await link.send("/v1/memory/release", method: "POST", body: Data("{}".utf8))
            return code == 200 ? .done : code == 409 ? .failed("Splash is busy with a request. Unload this model when that is done.") : failure("unload", code, data)
        } catch { return .failed(Catalog(state: Catalog.failure(error), engine: EngineKind.splash.name).message) }
    }
    private static func failure(_ act: String, _ code: Int, _ data: Data) -> Outcome {
        let said = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"], text = said as? String ?? (said as? [String: Any])?["message"] as? String
        if let text, printable(text), !text.isEmpty { return .failed("Splash: " + String(text.prefix(280))) }
        return .failed("Splash could not \(act) this model (HTTP \(code)).")
    }

    /// How fast the model writes and reads now, by what has come since the last look.
    func pace(_ live: EndpointLive, at now: Date = Date()) -> [String: Pace] {
        let written = requests.isEmpty ? [:] : [model: requests.map(\.written).reduce(0, +)]
        let prompts = requests.filter { $0.phase == "prefill" }.map { EndpointLive.Prompt(model: model, slot: $0.id, task: $0.id, read: $0.read) }
        return live.rates(written, at: now).merging(live.reading(prompts, at: now).mapValues { Pace(prompt: $0) }) { Pace(generation: $0.generation, prompt: $1.prompt) }
    }
    /// The same for the line under a chat's turn. Of several requests the one that is furthest on is taken, as with oMLX.
    var turn: EngineTurnActivity {
        var found = EngineTurnActivity()
        found.requests = requests.count
        if restoring || released && !requests.isEmpty { found.loading = .init() }
        if let reads = requests.filter({ $0.phase == "prefill" && $0.prompt > 0 }).max(by: { Double($0.read) / Double($0.prompt) < Double($1.read) / Double($1.prompt) }) {
            found.reading = .init(done: min(reads.read, reads.prompt), total: reads.prompt, prompt: reads.prompt, id: String(reads.id))
        }
        let waits = requests.count { ["queued", "waiting_resources", "waiting_prefix"].contains($0.phase) }
        if waits > 0 { found.queued = waits }
        if let writes = requests.filter({ ["decode", "waiting_mask"].contains($0.phase) }).max(by: { $0.written < $1.written }) { found.writing = .init(tokens: writes.written) }
        return found
    }
}

/// The models that Splash could be started with here, as they were listed last. `splash list` is a program that takes a moment, so what it
/// said is kept, in the app's folder too, and asked again when Splash's folder of models has changed, or after a while.
actor SplashShelf {
    static let shared = SplashShelf()
    private struct Kept: Codable, Equatable {
        var program = ""
        /// When Splash's folder of models changed last.
        var stamp = ""
        var at = Date.distantPast
        var models: [SplashModel] = []
        /// The drafts that were fetched for models of oMLX's folder.
        var drafts: [String: String]?
        /// The context windows that the person chose, by the model.
        var contexts: [String: Int]?
        /// Each kind of model that Splash knows, with the names of its drafts, its own first, and where Hugging Face's programs keep their files.
        var families: [SplashFamily]?
        var hub: String?
        /// What Splash said of each model as it last ran here.
        var known: [String: SplashSaid] = [:]
    }
    private static let file = "splash-models.json"
    /// How long a list stands where nothing says that it has changed.
    static let lasts: TimeInterval = 600
    private var kept: [String: Kept] = [:]
    private var asking: [String: Task<Void, Never>] = [:]

    private func read(_ site: SplashSite) -> Kept {
        if let known = kept[site.folder.path] { return known }
        let read = (try? Data(contentsOf: site.folder.appendingPathComponent(Self.file))).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
        kept[site.folder.path] = read
        return read
    }
    private func write(_ now: Kept, _ site: SplashSite) {
        kept[site.folder.path] = now
        if let data = try? JSONEncoder().encode(now) { try? data.write(to: site.folder.appendingPathComponent(Self.file), options: .atomic) }
    }
    func known(_ site: SplashSite) -> [String: SplashSaid] { read(site).known }
    func learned(_ said: SplashSaid, _ site: SplashSite) {
        var now = read(site)
        guard now.known[said.id] != said else { return }
        now.known[said.id] = said
        write(now, site)
    }

    func keep(context: Int?, for model: String, _ site: SplashSite) {
        var now = read(site)
        now.contexts = now.contexts ?? [:]
        now.contexts?[model] = context
        // What it was given the last time says nothing any more.
        now.known[model]?.context = nil
        write(now, site)
        Self.listed.withLock { listed in
            if let index = listed[site.folder.path]?.firstIndex(where: { $0.id == model }) { listed[site.folder.path]?[index].context = context }
        }
    }
    /// The models as they were listed last, for the panel, which doesn't wait.
    private static let listed = Mutex<[String: [SplashModel]]>([:])
    nonisolated static func model(_ id: String, _ site: SplashSite) -> SplashModel? { listed.withLock { $0[site.folder.path]?.first { $0.id == id } } }
    /// The window that a model was made for, and whether it has experts, from its own configuration. Nil where that says nothing.
    static func card(_ folder: URL) -> (window: Int?, experts: Bool?) {
        guard let json = (try? Data(contentsOf: folder.appendingPathComponent("config.json"))).flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any] else { return (nil, nil) }
        func count(_ name: String) -> Int? { json[name] as? Int ?? (json["text_config"] as? [String: Any])?[name] as? Int }
        let experts = ["num_experts", "num_local_experts", "n_routed_experts", "moe_num_experts"].compactMap(count).max()
        return (count("max_position_embeddings").flatMap { (4_096 ... 16 << 20).contains($0) ? $0 : nil }, experts.map { $0 > 1 })
    }

    func keep(draft path: String, for model: String, _ site: SplashSite) {
        var now = read(site)
        now.drafts = (now.drafts ?? [:]).merging([model: path]) { $1 }
        write(now, site)
    }

    /// Those that Splash has, then those that lie in oMLX's folders and that Splash itself suggests: so nobody downloads them twice.
    func models(_ site: SplashSite, folders: [URL]? = nil) async -> [SplashModel] {
        guard let program = site.program?.joined(separator: " ") else { return [] }
        let now = read(site), stamp = Self.stamp(site.models), first = now.program != program || now.at == .distantPast
        if first || now.stamp != stamp || Date().timeIntervalSince(now.at) > Self.lasts {
            let task = asking[site.folder.path] ?? Task { await ask(site, program) }
            asking[site.folder.path] = task
            // What was listed last stands until the answer is there.
            if first || now.stamp != stamp { await task.value }
        }
        let said = read(site), ids = Set(said.models.map(\.id)), folders = folders ?? LocalSettings.modelFolders()
        let all = (said.models + Self.beside(site, folders: folders).filter { !ids.contains($0.id) }.map { model in
            var model = model
            if let path = said.drafts?[model.id], fm.fileExists(atPath: path) { model.draft = path; return model }
            // Without Splash's word on its families nothing is said to be missing. Its start says it then.
            guard let family = SplashFamily.of(model.id, among: said.families ?? []) else { return model }
            switch family.draft(folders: folders, hub: said.hub) {
            case .folder(let path): model.draft = path
            case .hub: break
            case nil: model.lacks = family.drafts.first
            }
            return model
        }).map { model in
            var model = model
            model.context = said.contexts?[model.id]
            let card = Self.card(model.folder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? site.models.appendingPathComponent(model.id, isDirectory: true))
            model.window = card.window
            // Splash's own word on the family, else the model's on itself, else its name: "95B-A7B" has 7 of its 95 at work for a token.
            model.streams = SplashFamily.of(model.id, among: said.families ?? [])?.experts ?? card.experts ?? (model.id.firstMatch(of: /(?i)[0-9]b-a[0-9.]+b(?![a-z0-9])/) != nil)
            return model
        }
        Self.listed.withLock { $0[site.folder.path] = all }
        return all
    }
    private func ask(_ site: SplashSite, _ program: String) async {
        let stamp = Self.stamp(site.models)
        let said = await site.words(["list"]).asyncFlatMap { await Harness.output(of: $0, environment: site.environment, patience: .seconds(30)) }
        // Another Splash than the last time, or none before: what it knows of models is asked of it once.
        var kinds: (families: [SplashFamily], hub: String?)?
        if read(site).program != program || read(site).families == nil, let words = SplashFamily.words(site) {
            kinds = await Harness.output(of: words, environment: site.environment, patience: .seconds(30)).flatMap(SplashFamily.read)
        }
        asking[site.folder.path] = nil
        var now = read(site)
        if let kinds { (now.families, now.hub) = (kinds.families, kinds.hub) }
        // One that gave no answer is asked again, and not with every look.
        if let said { now.models = Self.parse(String(decoding: said.prefix(1 << 20), as: UTF8.self)) }
        (now.program, now.stamp, now.at) = (program, stamp, Date())
        write(now, site)
    }
    /// `splash list`: a model to a line, with its size and its commit. One with files missing can't start, and is left out.
    static func parse(_ text: String) -> [SplashModel] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let found = line.wholeMatch(of: /([A-Za-z0-9._-]+\/[A-Za-z0-9._-]+(?::[A-Za-z0-9._-]+)?)\s{2,}([0-9.]+) GB\s{2,}([0-9a-f]+(?:, [0-9a-f]+)*)(\s{2,}files missing)?\s*/), found.4 == nil else { return nil }
            return SplashModel(id: String(found.1), bytes: Double(found.2).map { Int($0 * 1e9) }.flatMap { $0 > 0 ? $0 : nil })
        }
    }
    /// When the folder of links to its models changed last, and each folder in it: a new model is a link in its maker's.
    static func stamp(_ folder: URL) -> String {
        let names = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        return ([folder] + names.map { folder.appendingPathComponent($0) }).compactMap { url in
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            return "\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
        }.joined(separator: " ")
    }

    /// The models of oMLX's folders that the installed Splash suggests by the same name: `OWNER/REPO` as two folders. GGUF files are never there.
    static func beside(_ site: SplashSite, folders: [URL]? = nil) -> [SplashModel] {
        let suggested = SplashSuggestion.all(site).map(\.id).filter { !$0.contains(":") }
        guard !suggested.isEmpty else { return [] }
        let folders = folders ?? LocalSettings.modelFolders()
        return suggested.compactMap { id in
            folders.lazy.map { $0.appendingPathComponent(id, isDirectory: true) }.first { fm.fileExists(atPath: $0.appendingPathComponent("config.json").path) }
                .map { SplashModel(id: id, bytes: weight($0), folder: $0.path) }
        }
    }
    private static let weights = Mutex<[String: Int]>([:])
    /// What a model's weights take. Its folder is read once.
    private static func weight(_ folder: URL) -> Int? {
        if let known = weights.withLock({ $0[folder.path] }) { return known }
        let sizes = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []).filter { $0.pathExtension == "safetensors" }
            .compactMap { try? $0.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize }
        let sum = sizes.reduce(0, +)
        guard sum > 0 else { return nil }
        weights.withLock { $0[folder.path] = sum }
        return sum
    }
}

private extension Optional where Wrapped: Sendable {
    func asyncFlatMap<Other>(_ act: (Wrapped) async -> Other?) async -> Other? {
        guard let self else { return nil }
        return await act(self)
    }
}

/// A model that Splash suggests: a line of its own list (`install/suggested-models.tsv`).
struct SplashSuggestion: Equatable, Sendable, Identifiable {
    var id: String
    /// The model's name, the same for each of its variants.
    var name: String
    /// The smallest Mac it is meant for, and what its download takes, both in GB.
    var memory: Int, size: Int
    var about: String

    static func all(_ site: SplashSite) -> [SplashSuggestion] {
        guard let file = site.root?.appendingPathComponent("install/suggested-models.tsv"), let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return parse(text)
    }
    static func parse(_ text: String) -> [SplashSuggestion] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard !line.hasPrefix("#"), parts.count == 5, let memory = Int(parts[2]), let size = Int(parts[3]), parts.allSatisfy(printable),
                  parts[0].wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*\/[A-Za-z0-9._-]+(:[A-Za-z0-9._-]+)?/) != nil else { return nil }
            return SplashSuggestion(id: parts[0], name: parts[1], memory: memory, size: size, about: parts[4])
        }
    }
    /// For each model the variant that is meant for the most memory this Mac has, best first, as Splash's own app chooses it.
    static func fitting(_ all: [SplashSuggestion], memory: Int) -> [SplashSuggestion] {
        var names: [String] = [], best: [String: SplashSuggestion] = [:]
        for each in all where each.memory <= memory {
            if !names.contains(each.name) { names.append(each.name) }
            if each.memory > best[each.name]?.memory ?? -1 { best[each.name] = each }
        }
        return names.compactMap { best[$0] }
    }
    /// This Mac's memory in GB, as Apple sells it.
    static let memory = Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())
}

extension Catalog {
    /// What `/status` says of the one model that a Splash of the person's own has: whether it is in memory now, and what it takes.
    mutating func tell(_ status: SplashStatus?) {
        guard let status else { return }
        for index in models.indices {
            models[index].served = false
            models[index].loaded = !status.released
            models[index].loading = status.restoring
            models[index].footprint = status.held
        }
        used = status.held ?? 0
    }
}

/// A kind of model that Splash knows, with the drafts that it writes such a one with: its own first, then those it had before.
///
/// Splash fetches the draft of a model that it installs. For a model that lies elsewhere it takes what is on this Mac, or doesn't start.
struct SplashFamily: Codable, Equatable, Sendable {
    var name: String
    var drafts: [String]
    /// Its models have experts, which Splash can read from the disk. Nil where the installed one doesn't say.
    var experts: Bool?

    /// Splash's own word on it, from its `install/families.py`: a program of a moment, which asks the internet nothing. It may word that otherwise in a
    /// later version: then nothing is known.
    static let question = """
        import json, sys
        sys.path.insert(0, sys.argv[1])
        from install import families
        try:
            from huggingface_hub.constants import HF_HUB_CACHE as hub
        except ImportError:
            hub = None
        try:
            report = families.option_report(json.loads(families.models.run_engine(["families"], "family report")))
            experts = [name for name, each in report.items() if "--expert-memory" not in each["unusable"]]
        except Exception:
            experts = None
        print(json.dumps({"hub": hub, "experts": experts, "families": [[f.name, f.draft_repo, *f.former_drafts] for f in families.FAMILIES]}))
        """
    static func words(_ site: SplashSite) -> [String]? {
        guard let root = site.root, let python = site.python else { return nil }
        return site.command([python, "-I", "-c", question, root.path])
    }
    static func read(_ data: Data) -> (families: [SplashFamily], hub: String?)? {
        // A shell may print a line of its own first.
        for line in String(decoding: data.prefix(1 << 20), as: UTF8.self).split(whereSeparator: \.isNewline).reversed() where line.hasPrefix("{") {
            guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let list = json["families"] as? [[String]] else { continue }
            let experts = json["experts"] as? [String]
            return (list.filter { $0.count > 1 && $0.dropFirst().allSatisfy(SplashServer.named) }
                .map { family in SplashFamily(name: family[0], drafts: Array(family.dropFirst()), experts: experts?.contains(family[0])) }, json["hub"] as? String)
        }
        return nil
    }
    /// The family of a model, by its name: each is called by its family's, or by that of the model the draft was made for. The longest counts.
    static func of(_ id: String, among all: [SplashFamily]) -> SplashFamily? {
        let name = (id.split(separator: "/").last ?? "").lowercased()
        func fits(_ family: SplashFamily) -> Int {
            ([family.name] + family.drafts.map { String($0.split(separator: "/").last ?? "").replacing(/(?i)-(dflash2|assistant)$/, with: "") })
                .map { $0.lowercased() }.filter { !$0.isEmpty && name.contains($0) }.map(\.count).max() ?? 0
        }
        return all.max { fits($0) < fits($1) }.flatMap { fits($0) > 0 ? $0 : nil }
    }
    enum Place: Equatable { case folder(String), hub }
    /// Where a draft for it lies: in one of oMLX's folders, or where Splash looks by itself. Its own goes before an older one.
    func draft(folders: [URL], hub: String?) -> Place? {
        func whole(_ folder: URL) -> Bool { ["config.json", "model.safetensors"].allSatisfy { fm.fileExists(atPath: folder.appendingPathComponent($0).path) } }
        for name in drafts {
            if let folder = folders.lazy.map({ $0.appendingPathComponent(name, isDirectory: true) }).first(where: whole) { return .folder(folder.path) }
            guard let hub else { continue }
            let kept = URL(fileURLWithPath: hub, isDirectory: true).appendingPathComponent("models--" + name.replacingOccurrences(of: "/", with: "--"), isDirectory: true)
            if let commit = (try? String(contentsOf: kept.appendingPathComponent("refs/main"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines), !commit.isEmpty, !commit.contains("/"),
               whole(kept.appendingPathComponent("snapshots/" + commit, isDirectory: true)) { return .hub }
        }
        return nil
    }
}

/// What stands between a model and Splash's start of it, looked at before the start.
///
/// Splash plans its memory as if it were alone on the Mac, whatever others hold: two that do so can have macOS freeze (docs/server.md there,
/// "Several servers"). So beside models of other engines it gets a limit, and where that is too little for its model it isn't started.
enum SplashRoom: Equatable {
    /// It can start, with this much memory at the most, in GB. Nil: as much as it likes.
    case free(Int?)
    /// It can start with this much, in GB, but only as it reads some of its experts from the disk, which is slower.
    case tight(Int, [Held])
    /// The other engines' models have to go first.
    case full([Held])
    /// Its draft is missing.
    case draft(String)

    /// A model in another engine's memory.
    struct Held: Equatable, Sendable { var kind: EngineKind, model: String, bytes: Int? }

    /// The most that models may take: what Metal recommends, and never more than nine tenths of the Mac's memory, which Splash keeps to by itself.
    /// A limit that it is told goes before that, so the app keeps to it, also where the person has raised Metal's.
    static let most = min(OllamaEngine.graphicsMemory, ProcessInfo.processInfo.physicalMemory / 10 * 9)

    static func of(_ model: SplashModel, beside held: [Held], mac: UInt64 = most) -> SplashRoom {
        if let draft = model.lacks { return .draft(draft) }
        guard !held.isEmpty else { return .free(nil) }
        let left = Int(clamping: mac) - held.compactMap(\.bytes).reduce(0, +), gigabyte = 1 << 30
        // Its weights, and room to read and to write. Of one whose size nobody knows Splash says itself whether it fits.
        let needs = model.bytes.map { $0 + $0 / 10 + gigabyte } ?? 8 * gigabyte
        if left >= needs { return .free(left / gigabyte) }
        // How little is enough Splash says only as it starts, and then in its own words. A quarter of the files, and 8 GB, is where asking makes sense.
        if model.streams == true, let bytes = model.bytes, left >= max(8 * gigabyte, bytes / 4) { return .tight(left / gigabyte, held) }
        return .full(held)
    }
    static func words(_ id: String, _ held: [Held]) -> String { "There isn’t enough memory for \(id) beside what other engines hold. " + freeing(held) }
    /// "Unloading Big-30B in oMLX frees 19.5 GB."
    static func freeing(_ held: [Held]) -> String {
        let engines = held.map(\.kind.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, bytes = held.compactMap(\.bytes).reduce(0, +)
        return "Unloading \(Phrase.list(held.map(\.model))) in \(Phrase.list(engines)) frees \(bytes > 0 ? Catalog.bytes(bytes) : "memory")."
    }
    static func held(_ kind: EngineKind, _ list: Catalog) -> [Held] { list.models.filter { $0.loaded && !$0.served && !$0.cloud }.map { Held(kind: kind, model: $0.id, bytes: $0.memory) } }
    /// What the other engines of this Mac hold, asked by the helper, which has no window that knows it.
    static func held(_ store: Store) async -> [Held] {
        var found: [Held] = []
        for kind in [EngineKind.omlx, .ollama] { found += held(kind, await Engines.make(kind, store: store).catalog(for: Harness.standard)) }
        return found
    }
}

/// The app's word to a harness that waits in a terminal for its model: it won't come, and why.
struct SplashRefusal: Codable, Equatable {
    var model: String, words: String, at: Date

    private static func file(_ folder: URL) -> URL { folder.appendingPathComponent("splash-refused.json") }
    static func read(_ folder: URL) -> SplashRefusal? { (try? Data(contentsOf: file(folder))).flatMap { try? JSONDecoder().decode(SplashRefusal.self, from: $0) } }
    static func clear(_ folder: URL) { try? fm.removeItem(at: file(folder)) }
    func write(_ folder: URL) { if let data = try? JSONEncoder().encode(self) { try? data.write(to: Self.file(folder), options: .atomic) } }
}
