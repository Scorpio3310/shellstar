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
    func port() -> Int? { nil }
}

extension Tests {
    static func engines(_ temp: URL) async throws {
        try await engineStore(temp)
        try await engineWindow(temp)
        try await ollama(temp)
        try await recipes(temp)
        try await endpoint(temp)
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
        check(window.engine.kind == .omlx && window.catalog.message == "oMLX offline" && window.modelID == large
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
        let offline = Requirement.list(catalog: Catalog(state: .offline, engine: "Ollama"), listed: nil, standard: Harness.named("claude"),
                                       startable: false)
        check(offline[0].title == "Ollama" && offline[0].remedy == .none && offline[2].text == "Waiting for Ollama",
              "Get Started names the engine, and offers no start where the app cannot start it")
        check(UnloadRequest(id: "m", active: 1, engine: "Ollama").message.hasPrefix("Ollama is answering a request right now."),
              "The unload question names the engine")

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
