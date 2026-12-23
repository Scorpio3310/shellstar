import Foundation
import Synchronization

// llama-server as it answers since it has a router that everybody gets: Tests/Fixtures/engines/llama-b13602.json, recorded on
// 2026-12-22 in a macOS 26 VM from the release b13602, on a small Qwen3 of 40K.
extension Tests {
    @MainActor static func engineLlama(_ temp: URL) async throws {
        let answers = try serverAnswers("llama-b13602")
        func said(_ note: String) -> String { answers.first { $0.note == note }?.answer ?? "" }

        // MARK: A server of one model
        let one = EndpointEngine.read(models: Data(said("one model, in memory").utf8), tool: "opencode", preset: .llama)
        check(one.models.count == 1 && one.models[0].loaded && one.models[0].availability == "Loaded" && one.models[0].limit == 40960
              && !one.models[0].estimated && one.memory(one.models[0]) == "493 MB",
              "A llama-server of one model has it in memory from its first answer on: \(one.models.map { "\($0.availability) \(one.memory($0))" })")
        let bar = StatusItem.line(launched: "qwen3-one", facts: nil, catalog: one)
        let size = bar.first { $0.kind == .modelMemory }
        check(size?.text == "493 MB" && size?.help.contains("weights") == true, "The bar under its chat says how large it is, and that this is its weights alone: \(size?.help ?? "-")")
        var own = one
        own.engine = EngineKind.ollama.name
        check(StatusItem.line(launched: "qwen3-one", facts: nil, catalog: own).first { $0.kind == .modelMemory }?.help == "Memory the model takes, as Ollama counts it",
              "Ollama's figure is all that a model takes, and is called so")
        let generic = EndpointEngine.read(models: Data(said("one model, in memory").utf8), tool: "opencode", preset: .generic)
        check(generic.models.first?.loaded == false && generic.models.first?.availability == "Available", "A server that isn't known to be one says nothing of loading")

        let dir = temp.appendingPathComponent("llama"), project = dir.appendingPathComponent("shop").path
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        EndpointKeys.current = MemoryKeys()
        defer { EndpointKeys.current = MemoryKeys() }
        let server = try StubServer()
        defer { server.stop() }
        server.answers.withLock { $0["GET /v1/models"] = (200, said("one model, in memory")) }
        let store = Store(dir.appendingPathComponent("settings"))
        try store.record(project, time: 1_700_000_000, limit: 15)
        try store.setEngine(.endpoint)
        try store.saveEndpoint(EndpointSettings(url: "http://127.0.0.1:\(server.port)", preset: .llama, wires: ["messages", "responses", "chat"]))
        try store.assign(project, model: "qwen3-one", engine: .endpoint)
        func window(_ store: Store) -> PickerState {
            var services = inert
            services.harnesses = { _, _ in Harness.known.map { var harness = $0; harness.installed = true; return harness } }
            let window = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, services: services, engines: { kind, store in
                if kind == .endpoint { return EndpointEngine.make(store: store) }
                return FakeEngine(kind: kind, answer: { _ in Catalog(state: .offline) })
            })
            window.reload()
            return window
        }
        let picker = window(store)
        if let shop = picker.projects.first(where: { $0.path == project }) { picker.select(shop) }
        picker.uses[project] = "opencode"
        await picker.survey()
        await picker.refresh()
        let word = ProjectWord.of(picker)
        check(word.text == "Model loaded" && word.button == nil, "The page doesn't say of a model in memory that it loads first, nor offers to load it: \(word.text), \(word.button ?? "-")")
        check(picker.chosen.map { picker.explanation($0) } == "Its weights take 493 MB of memory, and its context more", "Nor that 493 MB is all it takes: \(picker.chosen.map { picker.explanation($0) } ?? "-")")
        check(picker.chosen.map { !picker.loadable($0) && !picker.canChange($0) } == true, "It has neither Load nor Unload: its server has no way to do either")

        // MARK: An address saved while its server was down
        let late = Store(dir.appendingPathComponent("late"))
        try late.record(project, time: 1_700_000_000, limit: 15)
        try late.setEngine(.endpoint)
        try late.saveEndpoint(EndpointSettings(url: "http://127.0.0.1:\(server.port)"))
        server.answers.withLock {
            $0["GET /props"] = (200, #"{"default_generation_settings":{"n_ctx":40960},"build_info":"b13602"}"#)
            for path in ["messages", "responses", "chat/completions"] { $0["POST /v1/" + path] = (400, "{}") }
        }
        let waking = window(late)
        await waking.refresh()
        await waking.settled()
        check(EndpointSettings.read(late)?.preset == .llama && waking.engine.has(.livePace) && waking.engine.has(.loadUnload),
              "A server that was down when its address was saved is known for what it is once it answers: \(EndpointSettings.read(late)?.preset.name ?? "-")")
        // One that lists models and answers no way of asking isn't looked at with every list.
        let mute = try StubServer()
        defer { mute.stop() }
        mute.answers.withLock { $0["GET /v1/models"] = (200, #"{"data":[{"id":"m"}]}"#) }
        let muted = Store(dir.appendingPathComponent("mute"))
        try muted.setEngine(.endpoint)
        try muted.saveEndpoint(EndpointSettings(url: "http://127.0.0.1:\(mute.port)"))
        let still = window(muted)
        for _ in 0 ..< 3 { await still.refresh(); await still.settled() }
        let looks = mute.asked.withLock { $0.count { $0 == "GET /props" } }
        check(looks == 1, "A server that answers none of the ways is looked at once, not every few seconds: \(looks)")

        // MARK: The router loads in the background
        let split = EndpointEngine.read(models: Data(said("router: on disk").utf8), tool: "opencode", preset: .llama)
        check(split.model("Qwen3-split")?.limit == 20480 && split.model("Qwen3-split")?.estimated == true, "A window that two replies share is a guess until the model is loaded")
        let older = said("router: on disk").replacingOccurrences(of: #""context_length":20480"#, with: #""context_length":40960"#)
        let before = EndpointEngine.read(models: Data(older.utf8), tool: "opencode", preset: .llama).model("Qwen3-split")
        check(before?.limit == 40960 && before?.estimated == true, "The more so from a llama-server that says the trained length there")
        check(EndpointEngine.splits(["--parallel", "2"]) && EndpointEngine.splits(["-np", "4", "-c", "1"]) && !EndpointEngine.splits(["--parallel", "1"])
              && !EndpointEngine.splits(["--parallel", "4", "--kv-unified"]) && !EndpointEngine.splits(["--parallel"]) && !EndpointEngine.splits([]),
              "Several replies share a window only where llama-server is told to split it")

        let router = try StubServer()
        defer { router.stop() }
        router.answers.withLock {
            $0["GET /v1/models"] = (200, said("router: loaded, and one that failed"))
            $0["POST /models/load"] = (200, #"{"success":true}"#)
            $0["POST /models/unload?wait=1"] = (200, #"{"success":true}"#)
        }
        let loading = (200, said("router: loading"))
        let engine = EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:\(router.port)", preset: .llama, wires: ["messages", "responses", "chat"]),
                                    key: "", helper: "/nowhere", live: EndpointLive())
        router.queued.withLock { $0["GET /v1/models"] = [loading, loading] }
        let loaded = await engine.change(.load, "Qwen3-split")
        check(loaded == .done && router.queued.withLock { $0["GET /v1/models"]?.isEmpty == true }, "A load ends once the model is in memory, not when it has begun: \(loaded)")
        router.queued.withLock { $0["GET /v1/models"] = [loading] }
        let failed = await engine.change(.load, "broken")
        check(failed == .failed("llama-server could not load broken (exit status 1). What it printed says why."), "A model that did not load is said to have failed: \(failed)")
        router.answers.withLock { $0["POST /models/load"] = (400, said("loaded already")) }
        let twice = await engine.change(.load, "Qwen3-split")
        check(twice == .done, "A model that is loaded already is loaded: \(twice)")
        let gone = await engine.change(.unload, "Qwen3-split")
        check(gone == .done && router.asked.withLock { $0.last } == "POST /models/unload?wait=1", "An unload ends once the model is gone: the list has it as loaded until then")

        // A chat on a model of the router's that isn't loaded: its harness is told the window the model got.
        let bin = dir.appendingPathComponent("bin"), program = bin.appendingPathComponent("opencode")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        router.answers.withLock { $0["POST /models/load"] = (200, #"{"success":true}"#) }
        router.queued.withLock { $0["GET /v1/models"] = [(200, older), loading, loading] }
        let step = await EngineRun.step(["launch", "opencode", "--model", "Qwen3-split"], engine: engine, store: Store(dir.appendingPathComponent("run")),
                                        environment: ["PATH": bin.path + ":/usr/bin:/bin", "HOME": dir.path])
        guard case .become(_, _, let values) = step else { return check(false, "OpenCode starts on llama-server: \(step)") }
        let told = values.values.first { $0.contains("\"limit\"") } ?? ""
        check(told.contains(#""context":20480"#), "The harness is told the window that the model got, not the one its server was asked for: \(told.prefix(400))")

        // What isn't there to chat with.
        let others = #"{"data":[{"id":"a","status":{"value":"incomplete","args":[]}},{"id":"b","status":{"value":"downloading"}},"#
            + #"{"id":"c","architecture":{"output_modalities":["audio"]},"status":{"value":"unloaded"}},"#
            + #"{"id":"d","architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},"status":{"value":"unloaded"}},"#
            + #"{"id":"e","architecture":{"input_modalities":["text"],"output_modalities":["text"]},"status":{"value":"unloaded"}}]}"#
        let list = EndpointEngine.read(models: Data(others.utf8), tool: "opencode", preset: .llama)
        check(list.models.map(\.id) == ["d", "e"] && list.models[0].vision == true && list.models[1].vision == nil,
              "A model that is still being fetched, or only speaks, is not one to chat with; one that sees is known to: \(list.models.map(\.id))")

        // MARK: It goes in the middle of a reply
        for said in ["server is shutting down", "terminated", "terminated: other side closed (UND_ERR_SOCKET)", "Connection error.: connect ECONNREFUSED 127.0.0.1:18701", "read ECONNRESET", "socket hang up", "Connection error."] {
            check(TurnError.describe(said).map(TurnError.cause) == .connection, "A chat whose server went says that it did not answer, not to choose another model: \(said) → \(TurnError.describe(said) ?? "-")")
        }
        check(TurnError.describe("The tool was terminated by its owner").map(TurnError.cause) == .server, "Other words with \"terminated\" in them stay the server's")

        // MARK: LM Studio's own word on thinking
        let studio = try serverAnswers("lm-studio").first { $0.note == "nothing loaded" }?.answer ?? ""
        let traits = EndpointEngine.read(lmstudio: Data(studio.utf8), tool: "opencode").model("qwen3-0.6b")?.traits
        check(traits?.thinking == true && traits?.switchable == true, "LM Studio says that a model thinks, and that it can be told not to: \(String(describing: traits))")
        let always = ModelTraits.listed(["capabilities": ["reasoning": ["allowed_options": ["low", "medium", "high"], "default": "low"]]])
        check(always.thinking == true && always.switchable == false, "And of another that it always does")
    }
}
