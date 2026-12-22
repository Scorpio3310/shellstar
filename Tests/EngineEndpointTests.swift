import Foundation
import Synchronization

/// A Keychain of the checks' own, in memory: nothing is ever written to the login keychain.
final class MemoryKeys: KeyStore, Sendable {
    let keys = Mutex<[String: String]>([:])
    func key(for account: String) -> String? { keys.withLock { $0[account] } }
    func read(_ account: String) -> EndpointKeyWord { key(for: account).map(EndpointKeyWord.has) ?? .none }
    func set(_ key: String, for account: String) -> Bool {
        keys.withLock { $0[account] = key.isEmpty ? nil : key }
        return true
    }
}

extension Tests {
    /// llama-server in its router mode, as it answered in a VM: one model loaded with a 16K window, one on disk, and one
    /// on disk that is asked for a longer window than it was trained for, which the server cuts to the trained length.
    static let llamaModels = #"""
    {"data":[
      {"id":"Qwen3-0.6B-Q8_0","object":"model","owned_by":"llamacpp",
       "status":{"value":"loaded","args":["llama-server","--host","127.0.0.1","--ctx-size","16384","--model","/m/Qwen3-0.6B-Q8_0.gguf"]},
       "meta":{"n_ctx":16384,"n_ctx_train":40960,"size":633495552}},
      {"id":"Qwen3-30B-A3B-Q4_K_M","object":"model","owned_by":"llamacpp",
       "status":{"value":"unloaded","args":["llama-server","--ctx-size","65536"]}},
      {"id":"Qwen3-1.7B-Q8_0","object":"model","owned_by":"llamacpp","context_length":40960,
       "status":{"value":"unloaded","args":["llama-server","--ctx-size","49152","--flash-attn","on"]}}
    ],"object":"list"}
    """#
    /// LM Studio's own model list: a chat model loaded with a 16K window, another on disk, and an embedding model.
    static let lmstudioModels = #"""
    {"models":[
      {"type":"llm","key":"qwen3-0.6b","size_bytes":639446688,"max_context_length":40960,
       "loaded_instances":[{"id":"qwen3-0.6b","config":{"context_length":16384}}]},
      {"type":"llm","key":"gemma-4-31b","size_bytes":19000000000,"max_context_length":131072,"loaded_instances":[]},
      {"type":"embedding","key":"text-embedding-nomic","size_bytes":84000000,"loaded_instances":[]}
    ]}
    """#

    static func endpoint(_ temp: URL) async throws {
        let keys = MemoryKeys()
        EndpointKeys.current = keys

        // MARK: The address
        check(EndpointSettings.address("127.0.0.1:8080/v1/")?.absoluteString == "http://127.0.0.1:8080"
              && EndpointSettings.address(" http://localhost:1234 ")?.absoluteString == "http://localhost:1234"
              && EndpointSettings.address("https://studio.example.com/v1")?.absoluteString == "https://studio.example.com"
              && EndpointSettings.address("http://studio.lan:8080/api")?.absoluteString == "http://studio.lan:8080/api",
              "An address is taken with or without http:// and /v1, and keeps a path of its own")
        check(["", "ftp://127.0.0.1", "http://user:secret@127.0.0.1:8080", "http://127.0.0.1:8080/?key=1",
               "http://127.0.0.1:8080/#x", "http://127.0.0.1:99999", "http://", "127.0.0.1 8080"]
                .allSatisfy { EndpointSettings.address($0) == nil },
              "An address with a name and password, a query, another scheme or a port that cannot be is refused")
        var settings = EndpointSettings(url: "http://127.0.0.1:8080")
        check(settings.loopback && settings.allowed, "An endpoint on this Mac needs no confirmation")
        settings.url = "http://studio.lan:8080"
        check(!settings.loopback && !settings.allowed, "An endpoint on another computer is not used until the person agrees")
        settings.confirmed = settings.origin
        check(settings.allowed && settings.confirmed == "http://studio.lan:8080", "Once agreed, it is used")
        settings.url = "http://elsewhere.lan:8080"
        check(!settings.allowed, "An agreement holds for its own host, not for the next one typed")
        settings.url = "http://studio.lan:9090"
        check(!settings.allowed, "Nor for another port of the same host, which may be another server")
        settings.url = "https://studio.lan:8080"
        check(!settings.allowed && !settings.plaintext, "Nor for another scheme")
        settings.url = "http://studio.lan"
        check(settings.origin == "http://studio.lan:80" && EndpointSettings(url: "https://studio.lan/v1").origin == "https://studio.lan:443",
              "A port left out is the scheme's own")
        let plain = EndpointSettings(url: "http://studio.lan:8080"), sealed = EndpointSettings(url: "https://studio.lan:8443")
        check(plain.plaintext && !sealed.plaintext && !EndpointSettings(url: "http://127.0.0.1:8080").plaintext
              && EndpointSettings.question(plain).contains("http, not https, so they and the endpoint's key travel unencrypted")
              && !EndpointSettings.question(sealed).contains("unencrypted") && EndpointSettings.question(sealed).contains("to studio.lan."),
              "Before plain http to another computer the question says plainly that the prompts and the key travel unencrypted")

        // MARK: The key stays in the Keychain
        let store = Store(temp.appendingPathComponent("endpoint-settings"))
        let secret = "sk-endpoint-\(UUID().uuidString)"
        let saved = EndpointSettings(url: "127.0.0.1:8080/v1", preset: .llama, wires: ["messages", "chat"])
        try store.saveEndpoint(saved)
        check(keys.set(secret, for: saved.account) && EndpointSettings.read(store) == saved,
              "The endpoint's address and what it was found to be are kept in the settings folder")
        let files = try FileManager.default.subpathsOfDirectory(atPath: store.dir.path)
        let everything = files.compactMap { try? String(contentsOf: store.dir.appendingPathComponent($0), encoding: .utf8) }.joined()
        check(!everything.contains(secret) && !everything.contains("sk-"), "The key is never written to the settings folder")
        _ = await EndpointKeys.answer(saved.account)
        let made = EndpointEngine.make(store: store)
        check(made.key == secret && made.kind == .endpoint && made.name == "Custom Endpoint" && made.target?.key == secret
              && made.target?.wires == [.messages, .chat] && made.target?.name == "llama-server"
              && made.target?.base == "http://127.0.0.1:8080" && !made.identity.contains(secret),
              "The engine takes its key from the Keychain, for its own address, and names it nowhere else")
        let elsewhere = await EndpointKeys.answer("http://other:8080")
        check(elsewhere == .none, "A key goes to no other address than its own")
        try store.saveEndpoint(nil)
        check(EndpointSettings.read(store) == nil && EndpointEngine.make(store: store).target == nil,
              "Without an address there is nothing to start harnesses on")
        let nowhere = Harness.parse(EngineRun.list(EndpointEngine.make(store: store)) { _ in "/bin/true" })
        check(nowhere.filter { !$0.unavailable.isEmpty }.map(\.id).sorted() == ["hermes", "openclaw"],
              "Without an address, the harnesses that have no recipe are still listed as not available")
        try Data(#"{"url":"http://127.0.0.1:8081"}"#.utf8).write(to: store.file(EndpointSettings.file))
        check(EndpointSettings.read(store) == EndpointSettings(url: "http://127.0.0.1:8081"),
              "A file with the address alone, written by hand, is read")
        try store.saveEndpoint(nil)

        // MARK: Looking at a server, as a stand-in on a port of its own
        let stub = try StubServer()
        defer { stub.stop() }
        let here = EndpointSettings(url: "http://127.0.0.1:\(stub.port)")
        stub.answers.withLock {
            $0["GET /v1/models"] = (200, llamaModels)
            $0["GET /props"] = (200, #"{"default_generation_settings":{"n_ctx":16384},"build_info":"b12977"}"#)
            $0["POST /v1/messages"] = (400, #"{"error":{"message":"messages must not be empty"}}"#)
            $0["POST /v1/chat/completions"] = (400, #"{"error":{"message":"messages must not be empty"}}"#)
        }
        var found = await EndpointEngine.examine(here, key: "local-key")
        check(found.state == .ready && found.preset == .llama && found.wires == [.messages, .chat]
              && found.models == ["Qwen3-0.6B-Q8_0", "Qwen3-30B-A3B-Q4_K_M", "Qwen3-1.7B-Q8_0"],
              "llama-server is recognized, and the ways it answers are found: a way it lacks says 404")
        let asked = stub.asked.withLock { $0 }
        check(asked.first == "GET /v1/models | Authorization: Bearer local-key" && asked.contains("POST /v1/responses | Authorization: Bearer local-key"),
              "The key goes along with every request")
        check(stub.bodies.withLock { $0 } == ["[]", "[]", "[]"], "Each way is sent an empty list, which starts no reply")

        // MARK: The benchmark window looks at an endpoint that has not been looked at
        // Its address alone, as a file written by hand has it, or one saved while the server did not answer.
        let benchStore = Store(temp.appendingPathComponent("endpoint-bench"))
        try benchStore.setEngine(.endpoint)
        try Data(#"{"url":"http://127.0.0.1:\#(stub.port)"}"#.utf8).write(to: benchStore.file(EndpointSettings.file))
        let benchPicker = PickerState(store: benchStore, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) },
                                      services: inert)
        let benchArchive = BenchArchive(folder: temp.appendingPathComponent("endpoint-bench-results"))
        let benchCoordinator = BenchCoordinator(runner: BenchRunner(engine: inertEngine), archive: benchArchive)
        benchCoordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh"]) }
        let benchModel = BenchWindowModel(coordinator: benchCoordinator, archive: benchArchive, suites: [], state: benchPicker)
        let unasked = benchModel.offers.first { $0.id == "claude" }?.reason ?? ""
        await benchModel.look()
        await benchPicker.settled()
        let looked = benchModel.offers.first { $0.id == "claude" }?.reason ?? ""
        check(unasked.hasSuffix("does not answer.") && !looked.contains("does not answer") && EndpointSettings.read(benchStore)?.preset == .llama
              && EndpointSettings.read(benchStore)?.wires == ["messages", "chat"],
              "The benchmark window looks at an endpoint known by its address alone, as a chat does, so its harnesses are not "
              + "all refused before it was asked: \(unasked) → \(looked)")
        stub.asked.withLock { $0 = [] }
        stub.answers.withLock {
            $0["GET /props"] = nil
            $0["GET /v1/models"] = (200, #"{"data":[{"id":"qwen3-0.6b","object":"model"}]}"#)
            $0["GET /api/v1/models"] = (200, lmstudioModels)
            $0["POST /v1/messages"] = (200, #"{"error":"Unexpected endpoint or method. (POST /v1/messages)"}"#)
            $0["POST /v1/responses"] = (400, #"{"error":"model is required"}"#)
        }
        found = await EndpointEngine.examine(here, key: "")
        check(found.preset == .lmstudio && found.wires == [.responses, .chat] && !stub.asked.withLock { $0 }.contains { $0.contains("Authorization") },
              "LM Studio is recognized, and a way it says in words that it lacks is left out; without a key none is sent")
        stub.answers.withLock { $0["GET /api/v1/models"] = nil; $0["GET /v1/models"] = (401, #"{"error":"unauthorized"}"#) }
        check(await EndpointEngine.examine(here, key: "wrong").state == .auth, "A refused key is said to be the key")
        stub.asked.withLock { $0 = [] }
        let away = EndpointSettings(url: "http://192.0.2.1:9")
        check(await EndpointEngine.examine(away, key: "").state == .localOnly && stub.asked.withLock { $0 }.isEmpty,
              "Another computer is not asked anything before the person agrees")
        let remote = EndpointEngine(settings: away, key: "", helper: "/nowhere", live: EndpointLive())
        let unconfirmed = await remote.catalog(for: "opencode")
        check(unconfirmed.state == .localOnly && unconfirmed.message == "Confirm the endpoint's address in Settings" && remote.target == nil,
              "Until then the window says where to agree, and no harness is set up for it")

        // MARK: Its models
        var list = EndpointEngine.read(models: Data(llamaModels.utf8), tool: "claude", preset: .llama)
        let small = list.model("Qwen3-0.6B-Q8_0"), large = list.model("Qwen3-30B-A3B-Q4_K_M")
        check(list.state == .ready && list.engine == "Custom Endpoint"
              && small?.loaded == true && small?.limit == 16384 && small?.size == 633495552 && small?.blocked == true
              && small?.reason == "Requires 48K" && large?.loaded == false && large?.limit == 65536 && large?.blocked == false
              && large?.estimated == false && large?.availability == "On disk",
              "llama-server's models show the window each is given, and Claude Code's minimum holds")
        let capped = list.model("Qwen3-1.7B-Q8_0")
        check(capped?.limit == 40960 && capped?.blocked == true && capped?.reason == "Requires 48K",
              "A window asked longer than the model was trained for is the trained length, as llama-server gives it")
        let yarn = EndpointEngine.read(models: Data(#"""
            {"data":[{"id":"Qwen3-0.6B-Q8_0","context_length":40960,"status":{"value":"unloaded","args":["llama-server",
             "--ctx-size","49152","--rope-scaling","yarn","--override-kv","qwen3.context_length=int:65536,qwen3.x=bool:true"]}}]}
            """#.utf8), tool: "claude", preset: .llama).model("Qwen3-0.6B-Q8_0")
        check(yarn?.limit == 49152 && yarn?.blocked == false, "A trained length set on the server's command line, as for YaRN, is the one it goes by")
        list = EndpointEngine.read(models: Data(#"{"data":[{"id":"mlx-community/Qwen3-4B"},{"id":"-x"}]}"#.utf8), tool: "claude", preset: .generic)
        check(list.models.map(\.id) == ["mlx-community/Qwen3-4B"] && list.models[0].availability == "Available"
              && list.models[0].limit == nil && !list.models[0].blocked
              && list.issue.contains("does not say how long a context window") && list.issue.contains("48K"),
              "A server that says only ids has its models available, and the window says what to check")
        list = EndpointEngine.read(lmstudio: Data(lmstudioModels.utf8), tool: "opencode")
        check(list.models.map(\.id) == ["qwen3-0.6b", "gemma-4-31b"] && list.model("qwen3-0.6b")?.limit == 16384
              && list.model("qwen3-0.6b")?.loaded == true && list.model("gemma-4-31b")?.limit == OllamaEngine.context
              && list.model("gemma-4-31b")?.size == 19000000000,
              "LM Studio's chat models show their size, and one on disk the window the app loads it with")

        // MARK: Loading, unloading, and what each kind of server can do
        check(EndpointEngine(settings: here, key: "", helper: "", live: EndpointLive()).capabilities.isEmpty,
              "A server of an unknown kind gets no Load or Unload, no memory and no speed")
        var llama = here
        llama.preset = .llama
        let router = EndpointEngine(settings: llama, key: "", helper: "", live: EndpointLive())
        check(router.capabilities.contains(.loadUnload) && router.capabilities.contains(.livePace)
              && !router.capabilities.contains(.memory) && !router.capabilities.contains(.start),
              "llama-server loads and unloads and says how fast it writes, but sets no memory limit and is not started by the app")
        stub.bodies.withLock { $0 = [] }
        stub.asked.withLock { $0 = [] }
        stub.answers.withLock { $0["POST /models/load"] = (200, #"{"success":true}"#); $0["POST /models/unload?wait=1"] = (400, #"{"error":{"message":"model is not loaded"}}"#) }
        let arrived = llamaModels.replacingOccurrences(of: #""value":"unloaded""#, with: #""value":"loaded""#)
        stub.queued.withLock { $0["GET /v1/models"] = [(200, arrived)] }
        check(await router.change(.load, "Qwen3-30B-A3B-Q4_K_M") == .done
              && stub.bodies.withLock { $0 } == [#"{"model":"Qwen3-30B-A3B-Q4_K_M"}"#],
              "llama-server's router loads a model by its id")
        check(await router.change(.unload, "Qwen3-30B-A3B-Q4_K_M") == .failed("llama-server: model is not loaded"),
              "What it says when it refuses is shown")
        let kept = stub.answers.withLock { $0 }
        stub.answers.withLock {
            $0["POST /models/load"] = (404, #"{"error":{"code":404,"message":"File Not Found","type":"not_found_error"}}"#)
            $0["GET /v1/models"] = (200, #"{"object":"list","data":[{"id":"qwen3-1.7b","object":"model","owned_by":"llamacpp"}]}"#)
        }
        let served = await router.change(.load, "qwen3-1.7b"), other = await router.change(.load, "gemma-4-31b")
        stub.answers.withLock { $0 = kept }
        check(served == .done && other == .failed("llama-server: File Not Found"),
              "A llama-server of one model, without a router, has the model it serves loaded already, and no other")
        var studio = here
        studio.preset = .lmstudio
        let lms = EndpointEngine(settings: studio, key: "", helper: "", live: EndpointLive())
        stub.bodies.withLock { $0 = [] }
        stub.answers.withLock {
            $0["GET /api/v1/models"] = (200, lmstudioModels)
            $0["POST /api/v1/models/load"] = (200, #"{"status":"loaded"}"#)
            $0["POST /api/v1/models/unload"] = (200, #"{"instance_id":"qwen3-0.6b"}"#)
        }
        let loaded = await lms.change(.load, "qwen3-0.6b"), unloaded = await lms.change(.unload, "qwen3-0.6b")
        let sent = stub.bodies.withLock { $0 }
        check(loaded == .done && unloaded == .done && sent.count == 2
              && sent[0].contains(#""context_length":40960"#) && sent[0].contains(#""model":"qwen3-0.6b""#)
              && sent[1] == #"{"instance_id":"qwen3-0.6b"}"#,
              "LM Studio loads a model with as long a window as it takes up to the app's, and unloads each of its instances")
        check(await EndpointEngine(settings: here, key: "", helper: "", live: EndpointLive()).change(.load, "x")
                == .failed("Custom Endpoint does not load or unload models on request."),
              "A server of an unknown kind is not asked to load anything")

        // MARK: What it is doing
        stub.answers.withLock {
            $0["GET /v1/models"] = (200, llamaModels)
            $0["GET /slots?model=Qwen3-0.6B-Q8_0"] = (200, #"[{"id":0,"is_processing":true,"next_token":{"n_decoded":40}},{"id":1,"is_processing":false}]"#)
        }
        check(await router.activity() == 1, "llama-server's slots say how many replies are under way")
        _ = await router.pace()
        stub.answers.withLock { $0["GET /slots?model=Qwen3-0.6B-Q8_0"] = (200, #"[{"id":0,"is_processing":true,"next_token":{"n_decoded":120}}]"#) }
        try await Task.sleep(for: .milliseconds(500))
        let pace = await router.pace()?["Qwen3-0.6B-Q8_0"]?.generation ?? 0
        check(pace > 40 && pace < 200, "Two looks at the slots make a speed, by the model that writes")
        stub.answers.withLock { $0["GET /slots?model=Qwen3-0.6B-Q8_0"] = (501, #"{"error":{"code":501,"message":"This server does not support slots endpoint.","type":"not_supported_error"}}"#) }
        let (busy, places, speeds) = await (router.activity(), router.places(), router.pace())
        check(busy == nil && places == nil && speeds == nil, "A llama-server started with --no-slots doesn't say what is under way, which isn't that nothing is")
        check(await EndpointEngine(settings: here, key: "", helper: "", live: EndpointLive()).pace() == nil,
              "A server that does not say leaves the speed out")
        let live = EndpointLive(), now = Date()
        _ = live.rates(["a": 10], at: now)
        check(live.rates(["a": 30, "b": 5], at: now.addingTimeInterval(2)) == ["a": Pace(generation: 10)]
              && live.rates(["a": 30], at: now.addingTimeInterval(4)).isEmpty
              && live.rates(["a": 0], at: now.addingTimeInterval(5)).isEmpty && live.rates(["a": 7], at: now.addingTimeInterval(6)).isEmpty
              && live.rates(["a": 30], at: now.addingTimeInterval(7)) == ["a": Pace(generation: 23)],
              "A model that wrote nothing since the last look has no speed")
    }
}
