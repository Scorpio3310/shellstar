import Foundation
import Synchronization

/// What a stand-in engine was asked, in order.
final class EngineLog: Sendable {
    let calls = Mutex<[String]>([])
    func note(_ call: String) { calls.withLock { $0.append(call) } }
    var all: [String] { calls.withLock { $0 } }
}

/// An engine that answers from what a check hands it, and notes what it was asked.
struct FakeEngine: Engine {
    var kind: EngineKind
    var capabilities: EngineCapabilities = [.details, .loadUnload]
    var runner: [String] = ["/nowhere/runner"]
    var answer: @Sendable (String) -> Catalog
    var log = EngineLog()
    var target: Recipe.Target? = nil
    var listening: @Sendable () -> Int? = { nil }
    var name: String { kind.name }
    var source: URL { URL(string: "https://example.com/engine")! }
    var identity: String { "fake-" + kind.rawValue }
    func present() -> Bool { true }
    func health() async -> Catalog.State { log.note("health"); return answer(Harness.standard).state }
    func catalog(for tool: String) async -> Catalog {
        log.note("catalog " + tool)
        var result = answer(tool)
        result.engine = name
        return result
    }
    func change(_ change: Catalog.Change, _ id: String) async -> Outcome { log.note("\(change.rawValue) \(id)"); return .done }
    func activity() async -> Int? { log.note("activity"); return 0 }
    func pace() async -> [String: Pace]? { log.note("pace"); return nil }
    func speeds() -> [String: Speed] { [:] }
    func recent() -> [String: Speed] { [:] }
    func port() -> Int? { listening() }
}

extension Tests {
    static func engines(_ temp: URL) async throws {
        try await engineStore(temp)
        try await engineWindow(temp)
        try await ollama(temp)
        try await recipes(temp)
        try modelProfiles(temp)
        try openCodeSearch(temp)
        try openCodeLimit(temp)
        try await endpoint(temp)
        try await engineChoice(temp)
        try await endpointYes(temp)
        try await chatHome(temp)
        try launchScript()
        try await engineLocal(temp)
        try await launchFenced(temp)
        try await launchStandIn(temp)
        try launchSearch(temp)
    }

    // MARK: A first start, on a Mac with one engine or another

    /// A window goes by the engine and the harness that are on the Mac, and only while nobody has chosen.
    static func firstEngine(_ temp: URL) async throws {
        let answers = Shared<[EngineKind: Catalog.State]>([:]), here = Shared<Set<EngineKind>>([])
        let engines: @Sendable (EngineKind, Store) -> any Engine = { kind, _ in
            FakeEngine(kind: kind, runner: ["/nowhere/" + kind.rawValue], answer: { tool in
                let state = answers.get()[kind] ?? .offline
                let small = Model(id: "qwen3:4b", alias: "", loaded: false, loading: false, favorite: false, limit: 65536, reason: "", blocked: false, estimated: false)
                return Catalog(state: state, models: state == .ready ? [small] : [], tool: tool, engine: kind.name)
            })
        }
        let list = Shared(Harness.known)
        var services = inert
        services.present = { here.get().contains($0.kind) }
        services.ollama = { $0.kind == .ollama && here.get().contains(.ollama) }
        services.health = { await $0.health() }
        // oMLX's own tool lists the harnesses, so without it there is no list; the app's helper has one for the others.
        services.harnesses = { command, _ in
            command.contains { $0.contains("/nowhere/omlx") } && !here.get().contains(.omlx) ? nil : list.get()
        }
        func open(_ name: String) async throws -> (Store, PickerState) {
            let store = Store(temp.appendingPathComponent("first-" + name))
            try FileManager.default.createDirectory(at: store.dir, withIntermediateDirectories: true)
            let window = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, services: services, engines: engines)
            window.reload()
            await window.settled()
            // The look for Ollama is a task of its own.
            for _ in 0 ..< 50 where here.get().contains(.ollama) && !window.ollamaThere { try await Task.sleep(for: .milliseconds(20)) }
            for _ in 0 ..< 5 { await Task.yield(); try await Task.sleep(for: .milliseconds(10)); await window.settled() }
            await window.refresh()
            return (store, window)
        }

        here.set([.ollama]); answers.set([.ollama: .ready])
        let (store, window) = try await open("ollama")
        check(window.defaultEngine == .ollama && window.engine.kind == .ollama && store.engine == .ollama
              && window.requirements.filter { $0.kind != .harness }.allSatisfy(\.met) && !window.lacksOnlyOMLX,
              "On a Mac with Ollama and no oMLX, new projects run on Ollama from the first start, and nothing asks for oMLX")
        window.setDefaultEngine(.omlx)
        await window.settled()
        await window.refresh()
        await window.survey()
        check(window.defaultEngine == .omlx && window.requirements[0].remedy == .download && window.lacksOnlyOMLX,
              "Where oMLX is chosen all the same, the row offers the Ollama that is there")
        window.setDefaultEngine(.ollama)
        await window.settled()
        window.resetSettings()
        for _ in 0 ..< 100 where store.engine != .ollama || window.defaultEngine != .ollama { try await Task.sleep(for: .milliseconds(20)); await window.settled() }
        check(window.defaultEngine == .ollama && store.engine == .ollama, "Reset to Defaults goes back to what a first start finds")

        // oMLX that is there, one that answers from somewhere else, and any choice made before keep oMLX.
        here.set([.ollama, .omlx])
        check(try await open("both").1.defaultEngine == .omlx, "With both on the Mac, oMLX stays the engine of new projects")
        here.set([.ollama]); answers.set([.ollama: .ready, .omlx: .ready])
        check(try await open("elsewhere").1.defaultEngine == .omlx, "And with an oMLX that answers without its app")
        answers.set([.ollama: .ready])
        let used = Store(temp.appendingPathComponent("first-used"))
        try FileManager.default.createDirectory(at: used.dir, withIntermediateDirectories: true)
        try used.assign("/tmp/first", model: "a-model")
        check(!used.choosesNoEngine, "A model chosen on oMLX is a choice of oMLX")
        check(try await open("used").1.defaultEngine == .omlx, "Whoever used oMLX before keeps it, also while it is not there")

        // Neither at first, and Ollama installed while the window is open.
        here.set([]); answers.set([:]); list.set([])
        let (later, waiting) = try await open("later")
        await waiting.survey()
        check(waiting.requirements[0].text == "Not installed" && waiting.requirements[0].remedy == .download && waiting.defaultEngine == .omlx,
              "With no engine at all the window says where to get one")
        here.set([.ollama]); answers.set([.ollama: .empty])
        list.set(Harness.known.map { var item = $0; item.installed = item.id == "codex"; return item })
        waiting.attended = true
        await waiting.noticeInstall()
        await waiting.settled()
        await waiting.survey()
        await waiting.settled()
        await waiting.refresh()
        check(later.engine == .ollama && waiting.requirements[2] == Requirement(kind: .models, text: "None yet", met: false, remedy: .model),
              "Ollama installed while the window is open is taken by itself, and without a model it says where they are")
        check(later.tool == "codex" && waiting.fallbackTool == "codex", "Where Claude Code is not installed and another harness is, new projects start with that one")
        let named = Store(temp.appendingPathComponent("first-named"))
        try FileManager.default.createDirectory(at: named.dir, withIntermediateDirectories: true)
        try named.setTool("pi")
        let (_, chosen) = try await open("named")
        await chosen.survey()
        await chosen.settled()
        check(named.tool == "pi" && chosen.fallbackTool == "pi", "A harness that was chosen stays, installed or not")
    }

    // MARK: The settings folder of today, read by a version with engines

    /// The files a person has from before there were engines: every choice must read the same, and none of
    /// them may change, whatever is chosen for another engine.
    static func engineStore(_ temp: URL) async throws {
        let dir = temp.appendingPathComponent("engine-fixture")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let one = "/Users/someone/Sites/app", two = "/Volumes/Work/Črna mapa"
        let fixture: [String: String] = [
            "project-models.json": "{\n  \"\(one)\" : \"\(large)\",\n  \"\(two)\" : \"\(medium)\"\n}",
            "project-harnesses.json": "{\n  \"\(two)\" : \"codex\"\n}",
            "project-options.json": "{\n  \"claude:\(one)\" : \"--permission-mode plan\"\n}",
            "recent-folders": "1700000100\t\(two)\n1700000000\t\(one)\n",
            "pinned-folders": "\(two)\n",
            "config": "MODEL=\(medium)\nTOOL=claude\n",
            "harness": "codex\n",
        ]
        for (name, text) in fixture { try Data(text.utf8).write(to: dir.appendingPathComponent(name)) }
        func bytes() -> [String: Data] {
            Dictionary(uniqueKeysWithValues: fixture.keys.map { ($0, (try? Data(contentsOf: dir.appendingPathComponent($0))) ?? Data()) })
        }
        let before = bytes()
        let store = Store(dir)
        check(store.engine == .omlx && store.engine(for: one) == .omlx && Store.models(.omlx) == "project-models.json",
              "Without an engine file every project is on oMLX, whose models file keeps its name")
        let projects = try store.projects().map(\.path).sorted()
        check(store.savedModels() == [one: large, two: medium] && store.savedModels(.omlx) == store.savedModels()
              && store.harnesses() == [two: "codex"] && store.launchOptions() == ["claude:\(one)": "--permission-mode plan"]
              && store.tool == "codex" && store.config["MODEL"] == medium && projects == [one, two].sorted(),
              "Every project, model, harness and option of today's settings reads as it did")
        check(store.savedModels(.ollama) == [:] && store.savedModels(.endpoint) == [:],
              "Another engine starts with no models of its own")

        try store.setEngine(.ollama)
        try store.assign(one, model: "qwen3:0.6b", engine: .ollama)
        check(store.engine == .ollama && store.savedModels(.ollama) == [one: "qwen3:0.6b"] && store.savedModels() == [one: large, two: medium],
              "A model chosen on Ollama is Ollama's, and oMLX's stay")
        let told = TerminalApp.snapshot(Catalog(state: .ready, engine: "Ollama"), store, engine: .ollama)
        check(told.contains("engine\tollama\tOllama\tollama") && told.contains("saved\t\(one)\tqwen3:0.6b")
              && !told.contains("saved\t\(one)\t\(large)"), "The Terminal menu is told the engine and that engine's models")
        let said = TerminalApp.snapshot(Catalog(state: .ready), store, engine: .omlx)
        check(said.contains("engine\tomlx\toMLX\tollama") && said.contains("saved\t\(one)\t\(large)"),
              "Asked for oMLX, it hears oMLX's models and that new projects are on Ollama")
        try store.setEngine(.omlx)
        check(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(Store.engine).path) && store.engine == .omlx,
              "Back on oMLX there is no engine file, as before there were engines")
        check(bytes() == before, "Switching engines and back leaves every file of today's settings byte for byte as it was")
        try Data("mlx-lm\n".utf8).write(to: dir.appendingPathComponent(Store.engine))
        check(store.engine == .omlx, "An engine file that names none the app knows is oMLX")
        try FileManager.default.removeItem(at: dir.appendingPathComponent(Store.engine))
        check(store.signature.count == Store(dir).signature.count && store.signature.count >= 20,
              "Every engine's models file and the engine file are watched for changes from the Terminal menu")
    }

    // MARK: Choosing the engine

    static func engineChoice(_ temp: URL) async throws {
        let keys = MemoryKeys()
        EndpointKeys.current = keys
        defer { EndpointKeys.current = MemoryKeys() }
        let dir = temp.appendingPathComponent("engine-choice")
        let one = dir.appendingPathComponent("one").path, two = dir.appendingPathComponent("two").path
        for path in [one, two] { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
        let store = Store(dir.appendingPathComponent("settings"))
        try store.record(one, time: 1_700_000_100, limit: 15)
        try store.record(two, time: 1_700_000_000, limit: 15)

        // In the settings folder, beside each project's harness.
        try store.assign(one, engine: .ollama)
        check(store.engine(for: one) == .ollama && store.engine(for: two) == .omlx && store.engines() == [one: .ollama],
              "A project's own engine is kept for it; the others run on the engine of new projects")
        let told = TerminalApp.snapshot(Catalog(state: .ready), store, engine: .omlx)
        check(told.contains("on\t\(one)\tollama") && !told.contains { $0.hasPrefix("on\t\(two)") },
              "The Terminal menu is told which folders run on an engine of their own")
        try Data(#"{"\#(two)": "mlx-lm"}"#.utf8).write(to: store.file(Store.engines))
        check(store.engines().isEmpty && store.engine(for: two) == .omlx, "An engine the app does not know is no choice")
        try FileManager.default.removeItem(at: store.file(Store.engines))

        try await firstEngine(temp)

        // The window: oMLX alone looks as it did; Settings › Engine and a project's own choice.
        let log = EngineLog()
        let engines: @Sendable (EngineKind, Store) -> any Engine = { kind, store in
            kind == .endpoint ? EndpointEngine.make(store: store)
                : FakeEngine(kind: kind, answer: { tool in
                    let local = Model(id: "local-\(kind.rawValue)", alias: "", loaded: true, loading: false, favorite: false, limit: 65536,
                                      reason: "", blocked: false, estimated: false)
                    return Catalog(state: .ready, models: [local], tool: tool, engine: kind.name)
                }, log: log)
        }
        let ollamaThere = Shared(false)
        var lookout = inert
        lookout.ollama = { engine in engine.kind == .ollama && ollamaThere.get() }
        let window = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, services: lookout, engines: engines)
        window.reload()
        window.select(window.projects.first { $0.path == two }!)
        await window.settled()
        check(window.defaultEngine == .omlx && window.engine.kind == .omlx && window.engineTitle(.omlx) == "oMLX"
              && window.engineTitle(.ollama) == "Ollama (Not Installed)" && window.engineTitle(.endpoint) == "Custom Endpoint (No Address)",
              "The Engine row is always there: with oMLX alone, Ollama not found and no endpoint, their names in it say so")
        ollamaThere.set(true)
        window.reload()
        await window.settled()
        check(window.engineTitle(.ollama) == "Ollama" && window.defaultEngine == .omlx && window.engine.kind == .omlx,
              "Once Ollama is found, the Engine row names it plainly, and the project stays on oMLX")
        window.setDefaultEngine(.ollama)
        await window.settled()
        check(store.engine == .ollama && window.engine.kind == .ollama && window.projectEngine == .ollama,
              "Settings › Engine sets the engine of new projects, and the shown project that has none of its own follows")
        window.pickEngine(.omlx)
        await window.settled()
        check(store.engines() == [two: .omlx] && window.engine.kind == .omlx && store.engine == .ollama,
              "A project's Engine row keeps its own engine, whatever new projects run on")
        window.select(window.projects.first { $0.path == one }!)
        await window.settled()
        check(window.engine.kind == .ollama, "Another project follows the engine of new projects")
        await window.refresh()
        window.pickModel("local-ollama")
        await window.settled()
        check(store.assignments(.ollama)[one] == "local-ollama" && store.assignments()[one] == nil && window.modelID == "local-ollama",
              "A model chosen on Ollama is kept as Ollama's, and never as oMLX's")
        window.resetSettings()
        await window.settled()
        check(store.engine == .omlx && !FileManager.default.fileExists(atPath: store.file(Store.engine).path)
              && store.engines() == [two: .omlx], "Reset to Defaults puts oMLX back for new projects; each project's own choice stays")

        // The custom endpoint, set in Settings: on this Mac at once, elsewhere only after a yes.
        let stub = try StubServer()
        defer { stub.stop() }
        stub.answers.withLock {
            $0["GET /v1/models"] = (200, #"{"data":[{"id":"served-model","object":"model"}]}"#)
            $0["POST /v1/chat/completions"] = (400, #"{"error":"messages must not be empty"}"#)
        }
        let secret = "sk-choice-\(UUID().uuidString)"
        check(!window.setEndpoint(address: "ftp://nowhere", key: "") && window.settingsNotice.hasPrefix("Type an address"),
              "An address that is not one is refused, and Settings says what one looks like")
        check(window.setEndpoint(address: "127.0.0.1:\(stub.port)/v1", key: secret), "An address on this Mac is taken at once")
        await window.settled()
        let saved = EndpointSettings.read(store)
        check(saved?.url == "127.0.0.1:\(stub.port)/v1" && saved?.preset == .generic && saved?.wires == ["chat"]
              && window.endpointKeyed && keys.key(for: "http://127.0.0.1:\(stub.port)") == secret
              && window.endpointFinding == "Custom Endpoint · 1 model · 7 harnesses"
              && window.endpointHarnesses == ["OpenCode", "Pi", "Mistral Vibe", "Copilot CLI", "Qwen Code", "Oh My Pi", "Goose"]
              && stub.asked.withLock { $0 }.allSatisfy { $0.hasSuffix("| Authorization: Bearer \(secret)") },
              "Saved, the endpoint is asked what it serves with its key, and Settings says which harnesses it can start")
        let files = try FileManager.default.subpathsOfDirectory(atPath: store.dir.path)
        check(!files.contains { (try? String(contentsOf: store.dir.appendingPathComponent($0), encoding: .utf8))?.contains(secret) == true },
              "The key is in the Keychain and in no file of the settings folder")
        window.pickEngine(.endpoint)
        await window.settled()
        await window.refresh()
        check(window.engine.kind == .endpoint && window.catalog.models.map(\.id) == ["served-model"]
              && !window.loadable, "A project on the endpoint shows its models, without Load or Unload")

        stub.asked.withLock { $0 = [] }
        let other = "sk-other-\(UUID().uuidString)"
        check(!window.setEndpoint(address: "http://studio.invalid:8080", key: other) && window.endpointQuestion?.host == "studio.invalid"
              && keys.key(for: "http://studio.invalid:8080") == nil && EndpointSettings.read(store) == saved,
              "An address on another computer waits for a yes, and nothing is kept or sent before it")
        window.endpointQuestion = nil
        window.confirmEndpoint()
        await window.settled()
        check(EndpointSettings.read(store) == saved && keys.key(for: "http://studio.invalid:8080") == nil,
              "A no keeps the endpoint as it was, and forgets the key typed with the address")
        _ = window.setEndpoint(address: "http://studio.invalid:8080", key: other)
        window.confirmEndpoint()
        await window.settled()
        check(EndpointSettings.read(store)?.confirmed == "http://studio.invalid:8080" && keys.key(for: "http://studio.invalid:8080") == other
              && window.endpointQuestion == nil, "A yes keeps the address for that server, with its own key")
        check(window.setEndpoint(address: "studio.invalid:8080/v1", key: ""), "The same server typed another way needs no new yes")
        await window.settled()
        check(!window.setEndpoint(address: "http://studio.invalid:9090", key: other) && window.endpointQuestion?.origin == "http://studio.invalid:9090"
              && keys.key(for: "http://studio.invalid:9090") == nil,
              "Another port of the same host asks again, and its key waits for the yes")
        window.endpointQuestion = nil
        window.setEndpoint(address: "", key: "")
        await window.settled()
        check(EndpointSettings.read(store) == nil && keys.key(for: "http://studio.invalid:8080") == other,
              "Removing the endpoint forgets its address; its key stays in the Keychain until it is removed")
        let first = Requirement.list(catalog: Catalog(state: .invalid, engine: "Custom Endpoint"), listed: nil, standard: Harness.named("opencode"))
        check(first[0].remedy == .configure && first[0].text == "Check the endpoint's address in Settings" && first[0].title == "Custom Endpoint",
              "Get Started on an endpoint without an address offers Settings")
        let silent = Requirement.list(catalog: Catalog(state: .offline, engine: "Custom Endpoint"), listed: nil, standard: Harness.named("opencode"),
                                      startable: false)
        check(silent[0].remedy == .configure && silent[0].text == "Does not answer" && silent[0].title == "Custom Endpoint",
              "Get Started on an endpoint that does not answer offers Settings, where its address is")
        // One that has never answered says nothing of the harnesses: none is refused for it, and each can be chosen.
        let quiet = EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:9"), key: "", helper: "", live: EndpointLive())
        let lists = Harness.parse(EngineRun.list(await quiet.examined()) { $0 == "claude" || $0 == "pi" ? "/bin/x" : nil })
        check(lists.filter(\.usable).map(\.id).sorted() == ["claude", "pi"] && lists.first { $0.id == "codex" }?.unavailable == "" && lists.first { $0.id == "hermes" }?.unavailable != "",
              "A silent endpoint refuses no harness it knows nothing against: \(lists.map { "\($0.id) \($0.installed) \($0.unavailable)" })")
        let welcome = Requirement.list(catalog: Catalog(state: .offline, engine: "Custom Endpoint"), listed: lists, standard: Harness.named("claude"), startable: false)
        check(welcome.map(\.text) == ["Does not answer", "Claude Code and 1 more", "Waiting for Custom Endpoint"] && welcome[1].met, "What a chat needs says that the server does not answer, and nothing against the harness: \(welcome.map(\.text))")
        check(EngineRun.refusal("claude", on: quiet) != nil, "One that answered, and has none of the ways, still refuses them")
        try store.setEngine(.omlx)
    }

    // MARK: The window on an engine

    static func engineWindow(_ temp: URL) async throws {
        let dir = temp.appendingPathComponent("engine-window")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let project = dir.appendingPathComponent("project").path
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        let store = Store(dir)
        try store.record(project, time: 1_700_000_000, limit: 15)
        try store.assign(project, model: large)
        try store.assign(project, model: "qwen3:0.6b", engine: .ollama)
        let ollamaLog = EngineLog(), omlxLog = EngineLog()
        let ready = Catalog(state: .ready, models: [Model(id: "qwen3:0.6b", alias: "", loaded: false, loading: false, favorite: false,
                                                          limit: 16384, reason: "", blocked: false, estimated: true)])
        let engines: @Sendable (EngineKind, Store) -> any Engine = { kind, _ in
            switch kind {
            case .ollama: FakeEngine(kind: .ollama, answer: { _ in ready }, log: ollamaLog)
            default: FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .offline) }, log: omlxLog)
            }
        }
        var services = inert
        services.load = { await $0.change(.load, $1) }
        let window = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, services: services, engines: engines)
        window.reload()
        await window.refresh()
        check(window.engine.kind == .omlx && window.catalog.message == "oMLX is not running" && window.modelID == large
              && omlxLog.all == ["catalog claude"] && ollamaLog.all.isEmpty,
              "The window asks the engine of the selected project for its models, and says oMLX's words for oMLX")
        try store.setEngine(.ollama)
        window.reload()
        check(window.engine.kind == .ollama && window.catalog.state == .checking && window.catalog.message == "Checking Ollama"
              && window.modelID == "qwen3:0.6b", "Another engine forgets the models of the last one and reads its own choices")
        await window.refresh()
        check(window.catalog.state == .ready && window.chosen?.id == "qwen3:0.6b" && ollamaLog.all == ["catalog claude"],
              "Ollama's models are the ones shown")
        window.toggleLoaded("qwen3:0.6b")
        let loaded = await until { ollamaLog.all.contains("load qwen3:0.6b") }
        check(loaded && !omlxLog.all.contains { $0.hasPrefix("load") },
              "A load goes to the project's engine")
        // A question asked on one engine and answered once the window shows another sends nothing to either.
        let heldLog = EngineLog(), otherLog = EngineLog()
        var busy = services
        busy.activity = { _ in 1 }
        busy.unload = { await $0.change(.unload, $1) }
        var marked = ready
        marked.mark("qwen3:0.6b", loaded: true)
        let inUse = marked
        let asking = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, services: busy, engines: { kind, _ in
            kind == .ollama ? FakeEngine(kind: .ollama, answer: { _ in inUse }, log: heldLog)
                : FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .offline) }, log: otherLog)
        })
        asking.reload()
        await asking.refresh()
        asking.toggleLoaded("qwen3:0.6b")
        _ = await until { asking.unloadRequest != nil }
        let question = asking.unloadRequest
        try store.setEngine(.omlx)
        asking.reload()
        asking.confirmUnload(question)
        await asking.settled()
        check(question != nil && asking.engine.kind == .omlx && !heldLog.all.contains { $0.hasPrefix("unload") }
              && !otherLog.all.contains { $0.hasPrefix("unload") } && asking.transitions.isEmpty,
              "An unload answered after the window went over to another engine is sent to neither")
        try store.setEngine(.ollama)
        let offline = Requirement.list(catalog: Catalog(state: .offline, engine: "Ollama"), listed: nil, standard: Harness.named("claude"),
                                       startable: false)
        check(offline[0].title == "Ollama" && offline[0].remedy == .none && offline[2].text == "Waiting for Ollama",
              "Get Started names the engine, and offers no start where the app cannot start it")
        check(UnloadRequest(id: "m", active: 1, engine: "Ollama").message.hasPrefix("Ollama is answering a request right now.")
              && UnloadRequest(id: "m", active: nil, engine: "Ollama", tells: false).message.hasPrefix("Ollama does not say whether"),
              "The unload question names the engine, and one that never says what it answers is not said to have kept quiet")

        // An engine that cannot load or unload on request, as a server of one model, has no such buttons.
        let endpointLog = EngineLog()
        let served = Catalog(state: .ready, models: [Model(id: "served", alias: "", loaded: false, loading: false, favorite: false,
                                                           limit: nil, reason: "", blocked: false, estimated: false)], engine: "Custom Endpoint")
        let plain = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, services: services, engines: { kind, _ in
            kind == .endpoint ? FakeEngine(kind: .endpoint, capabilities: [], answer: { _ in served }, log: endpointLog)
                : FakeEngine(kind: kind, answer: { _ in ready }, log: EngineLog())
        })
        try store.setEngine(.endpoint)
        plain.reload()
        await plain.refresh()
        let model = plain.catalog.models.first
        plain.toggleLoaded("served")
        try await Task.sleep(for: .milliseconds(200))
        check(plain.engine.kind == .endpoint && plain.catalog.state == .ready && !plain.loadable && model.map(plain.canChange) == false
              && !plain.can(.load) && !endpointLog.all.contains { $0.hasPrefix("load") },
              "Without loading on request there is no Load, by button, menu or key, and nothing is asked of the engine")
        try store.setEngine(.omlx)
    }
}
