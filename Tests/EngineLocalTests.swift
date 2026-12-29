import Foundation
import Synchronization

// The engines as their servers really answer: Tests/Fixtures/engines, recorded on 2026-12-21 in a macOS 27 VM from
// llama-server b12977 (serving one model, still loading it, and as a router), mlx-lm 0.32.2, LM Studio and Ollama
// 0.40.22, each on a small Qwen3. Every entry has what was asked, with its body, and the status and body that came
// back; home folders read /Users/person, and long parts nothing reads (licenses, templates, ids) are left out.
extension Tests {
    struct ServerAnswer { var ask: String; var body: String; var code: Int; var answer: String; var note: String }
    static func serverAnswers(_ server: String) throws -> [ServerAnswer] {
        let data = try Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/engines/\(server).json"))
        return try (JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []).map { entry in
            let body = try entry["body"].map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) } ?? ""
            return ServerAnswer(ask: entry["ask"] as? String ?? "", body: body, code: entry["code"] as? Int ?? 0,
                            answer: entry["answer"] as? String ?? "", note: entry["note"] as? String ?? "")
        }
    }

    @MainActor static func engineLocal(_ temp: URL) async throws {
        try localWindows()
        try await localKeep(temp)
        try await localCloud(temp)
        try await localLook()
        try await localStudio(temp)
        try await localKey(temp)
        try await localSwitch(temp)
        try await localGap(temp)
        try await engineLlama(temp)
        try await serverMemory(temp)
    }

    /// Settings' look at each server: what it is and which ways it has, from the server's own answers.
    private static func localLook() async throws {
        /// A server that answers as recorded: each request the way it did for the look's empty list.
        func look(_ server: String, _ change: (inout [String: (Int, String)]) -> Void = { _ in }) async throws -> (EndpointExamination, [String]) {
            let stub = try StubServer()
            defer { stub.stop() }
            var answers: [String: (Int, String)] = [:]
            for entry in try serverAnswers(server) where answers[entry.ask] == nil && ["", "[]"].contains(entry.body) { answers[entry.ask] = (entry.code, entry.answer) }
            change(&answers)
            stub.answers.withLock { $0 = answers }
            let found = await EndpointEngine.examine(EndpointSettings(url: "http://127.0.0.1:\(stub.port)"), key: "")
            return (found, stub.bodies.withLock { $0 })
        }
        let all: Recipe.Wires = [.messages, .responses, .chat]
        for (server, preset, wires) in [("llama-server", EndpointPreset.llama, all), ("llama-router", .llama, all), ("lm-studio", .lmstudio, all),
                                        ("ollama", .generic, all), ("mlx-lm", .generic, [.chat])] {
            let (found, bodies) = try await look(server) {
                // Neither lists models here: mlx-lm was started on a folder, and Ollama's own list was recorded.
                if ["mlx-lm", "ollama"].contains(server) { $0["GET /v1/models"] = (200, #"{"object":"list","data":[{"id":"mlx-community/Qwen3-0.6B-8bit","object":"model"}]}"#) }
            }
            check(found.state == .ready && found.preset == preset && found.wires == wires && found.unsure.isEmpty && bodies.allSatisfy { $0 == "[]" }
                  && !EndpointEngine.finding(found).contains("can't") && !EndpointEngine.harnesses(found).isEmpty,
                  "\(server) refuses the empty list on each way it has and says 404 or its own words on the others: \(found.wires.names), \(EndpointEngine.finding(found))")
        }
        // The look before this one, a request without a model or messages.
        let old = try serverAnswers("llama-server").filter { $0.note.contains("without a model") } + serverAnswers("mlx-lm").filter { $0.note.contains("without a model") }
        check(old.count == 4 && old[0 ..< 3].allSatisfy { $0.code == 200 && $0.answer.contains(#"tokens":1"#) } && old[3].code == 404,
              "A request without a model made llama-server write, and mlx-lm say that it lacks the one way it has")
        check(EndpointEngine.way(old[0].code, Data(old[0].answer.utf8)) == .unsure, "An answer in place of a refusal says nothing for certain")

        let (loading, _) = try await look("llama-loading")
        check(loading.state == .loading && EndpointEngine.finding(loading) == "The server is still loading its model",
              "llama-server says 503 while it reads its model from the disk, and Settings says that")
        for (code, text, way) in [(401, "", EndpointEngine.Way.refusedKey), (403, "", .refusedKey), (404, "", .missing), (405, "", .missing), (501, "", .missing),
                                  (200, #"{"error":"Unexpected endpoint or method. (POST /v1/x)"}"#, .missing), (400, "", .there), (415, "", .there),
                                  (422, "", .there), (500, "", .there), (200, "{}", .unsure), (302, "", .unsure), (408, "", .unsure), (429, "", .unsure),
                                  (502, "", .unsure), (503, "", .unsure), (504, "", .unsure)] {
            check(EndpointEngine.way(code, Data(text.utf8)) == way, "An answer of \(code) to the empty list: \(way)")
        }
        let (taken, _) = try await look("mlx-lm") {
            $0 = ["GET /v1/models": (200, #"{"data":[{"id":"m"}]}"#), "POST /v1/messages": (200, "{}"), "POST /v1/responses": (200, "{}"), "POST /v1/chat/completions": (200, "{}")]
        }
        check(taken.state == .ready && taken.wires == all && taken.unsure == all && EndpointEngine.finding(taken).hasSuffix(" · 1 model · can't tell which harnesses work"),
              "A server that takes the empty list is not said to work, nor that no harness can use it: \(EndpointEngine.finding(taken))")
        let (refused, _) = try await look("llama-server") { $0["POST /v1/messages"] = (401, "{}"); $0["POST /v1/responses"] = (403, "{}") }
        check(refused.state == .auth && EndpointEngine.finding(refused) == "The server refused the key",
              "A server that lists its models to anyone and refuses the key on a request has refused the key")
        let asleep = try StubServer()
        defer { asleep.stop() }
        asleep.answers.withLock { answers in for entry in (try? serverAnswers("llama-loading")) ?? [] { answers[entry.ask] = (entry.code, entry.answer) } }
        let waking = EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:\(asleep.port)", preset: .llama), key: "", helper: "", live: EndpointLive())
        let list = await waking.catalog(for: "claude").state, health = await waking.health()
        check(list == .loading && health == .loading, "The window waits for it as for any engine that is loading")
        // Busy with a long prompt, a server may let a request wait: that says nothing of the way.
        let stub = try StubServer()
        defer { stub.stop() }
        stub.answers.withLock {
            $0["GET /v1/models"] = (200, #"{"data":[{"id":"m"}]}"#)
            for path in ["messages", "responses", "chat/completions"] { $0["POST /v1/" + path] = (400, "{}") }
        }
        stub.delays.withLock { $0["POST /v1/messages"] = 6 }
        let busy = await EndpointEngine.examine(EndpointSettings(url: "http://127.0.0.1:\(stub.port)"), key: "")
        check(busy.state == .ready && busy.wires == all && busy.unsure == [.messages], "A way that does not answer in time stays usable, and is not called sure")

        // Why nothing was reached.
        let lan = EndpointSettings(url: "https://studio.lan:8443"), home = EndpointSettings(url: "http://127.0.0.1:8080")
        func words(_ code: URLError.Code, _ settings: EndpointSettings) -> String {
            EndpointEngine.finding(EndpointExamination(state: .offline, trouble: EndpointEngine.trouble(URLError(code), settings)))
        }
        check(words(.serverCertificateUntrusted, lan) == "This Mac does not trust the server's certificate" && words(.notConnectedToInternet, lan).contains("Local Network")
              && words(.cannotConnectToHost, lan) == "Nothing answers at this address" && words(.notConnectedToInternet, home) == "Nothing answers at this address",
              "Settings says when it is the certificate or macOS that is in the way")
        for code in [URLError.Code.serverCertificateUntrusted, .secureConnectionFailed, .notConnectedToInternet] {
            check(Catalog.failure(URLError(code)) == .offline, "The state of a look that ended so has room for why (\(code.rawValue))")
        }
    }

    /// The windows Ollama's own lists come to.
    private static func localWindows() throws {
        let tags = try serverAnswers("ollama").first { $0.ask == "GET /api/tags" && $0.note == "with the copy" }?.answer ?? ""
        let running = try serverAnswers("ollama").first { $0.ask == "GET /api/ps" && $0.note == "the copy loaded" }?.answer ?? ""
        let list = try OllamaEngine.read(tags: Data(tags.utf8), running: Data(running.utf8), tool: "opencode", server: nil, own: ["qwen3:0.6b-32k": 32768],
                                         graphics: 11 << 30)
        check(list.model("qwen3:0.6b-32k")?.limit == 32768 && list.model("qwen3:0.6b-32k")?.estimated == false
              && list.model("qwen3:0.6b")?.limit == 4096 && list.model("qwen3:0.6b")?.estimated == true,
              "Ollama's own lists: a model with a num_ctx of its own runs at it, and says nothing of the others")

        // Ollama cuts an automatic window to what fits: a large model at 32K, while a small one gets all.
        let two = #"{"models":[{"name":"big:70b","size":42000000000,"capabilities":["completion"],"details":{"family":"llama","context_length":131072}},"#
            + #"{"name":"small:8b","size":5000000000,"capabilities":["completion"],"details":{"family":"llama","context_length":131072}}]}"#
        let cut = try OllamaEngine.read(tags: Data(two.utf8), running: Data(#"{"models":[{"name":"big:70b","size":48000000000,"context_length":32768}]}"#.utf8),
                                        tool: "claude", server: nil, graphics: 96 << 30)
        check(cut.model("big:70b")?.blocked == true && cut.model("small:8b")?.blocked == false && cut.model("small:8b")?.estimated == true
              && cut.issue.contains("most likely"), "One model cut on load leaves the others to choose, with a warning")
    }

    /// A chat on an LM Studio model that is not loaded: it is loaded first, with the window its harness is told.
    private static func localStudio(_ temp: URL) async throws {
        let studio = try serverAnswers("lm-studio").filter { $0.ask == "GET /api/v1/models" }
        let lists = studio.map { EndpointEngine.read(lmstudio: Data($0.answer.utf8), tool: "opencode").model("qwen3-0.6b") }
        check(lists.count == 3 && lists[0]?.loaded == false && lists[0]?.estimated == true && lists[1]?.limit == 8192 && lists[1]?.estimated == false
              && lists[2]?.limit == 32768 && lists[2]?.loaded == true,
              "LM Studio gives a model it loads for a request 8K, and one the app loads what it asks for: until then the window is an estimate")
        let dir = temp.appendingPathComponent("local-studio"), bin = dir.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let program = bin.appendingPathComponent("claude")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        let stub = try StubServer()
        defer { stub.stop() }
        stub.answers.withLock { $0["GET /api/v1/models"] = (200, lmstudioModels); $0["POST /api/v1/models/load"] = (200, #"{"status":"loaded"}"#) }
        let engine = EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:\(stub.port)", preset: .lmstudio, wires: ["messages", "responses", "chat"]),
                                    key: "", helper: "/nowhere", live: EndpointLive())
        let step = await EngineRun.step(["launch", "claude", "--model", "gemma-4-31b"], engine: engine, store: Store(dir),
                                        environment: ["PATH": bin.path + ":/usr/bin:/bin", "HOME": dir.path])
        guard case .become(_, _, let values) = step else { return check(false, "Claude Code starts on LM Studio: \(step)") }
        let sent = stub.bodies.withLock { $0 }.first { $0.contains("context_length") } ?? ""
        check(stub.asked.withLock { $0 }.contains { $0.contains("models/load") } && sent.contains(#""context_length":\#(OllamaEngine.context)"#)
              && values["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] == String(OllamaEngine.context),
              "LM Studio is asked to load the model with the window Claude Code is told, before it starts: \(sent)")
    }

    /// Load on a model's row keeps it in Ollama until Unload. A load for a chat leaves Ollama's own time as it is.
    private static func localKeep(_ temp: URL) async throws {
        let stub = try StubServer()
        defer { stub.stop() }
        stub.answers.withLock { $0["POST /api/generate"] = (200, #"{"done":true,"done_reason":"load"}"#) }
        let engine = OllamaEngine(base: URL(string: "http://127.0.0.1:\(stub.port)")!, helper: "/nowhere", folder: temp)
        let kept = await engine.change(.load, "a"), prepared = await engine.prepare("b")
        let sent = stub.bodies.withLock { $0 }
        check(kept == .done && prepared == .done && sent.count == 2 && sent[0].contains(#""keep_alive":-1"#) && sent[1] == #"{"model":"b"}"#,
              "The person's Load keeps a model until Unload, and a chat's keeps it as long as Ollama keeps any: \(sent)")
    }

    /// Ollama's cloud models: Ollama lists them beside its own and sends their requests on.
    @MainActor private static func localCloud(_ temp: URL) async throws {
        let tags = #"""
        {"models":[
          {"name":"gpt-oss:120b-cloud","remote_model":"gpt-oss:120b","remote_host":"https://ollama.com:443","size":384,
           "capabilities":["completion","tools"],"details":{"family":"gptoss","context_length":131072}},
          {"name":"small:8b","size":5000000000,"capabilities":["completion"],"details":{"family":"llama","context_length":131072}}]}
        """#
        let list = try OllamaEngine.read(tags: Data(tags.utf8), running: Data(#"{"models":[]}"#.utf8), tool: "claude", server: nil, graphics: 11 << 30)
        guard let cloud = list.model("gpt-oss:120b-cloud") else { return check(false, "Ollama's cloud model is listed") }
        check(cloud.cloud && cloud.remote == "ollama.com" && cloud.availability == "Cloud" && !cloud.loaded && !cloud.estimated && !cloud.blocked
              && cloud.memory == nil && cloud.reason == "Prompts go to ollama.com" && cloud.limit == 131072 && list.models.first?.id == "small:8b"
              && list.models.first?.cloud == false, "A cloud model reads Cloud and where its prompts go, never On disk, and comes after the Mac's own")
        check(cloud.offlineRefusal == "gpt-oss:120b-cloud runs at ollama.com, and Block Internet is on for this chat. Choose a model on this Mac, or turn Block Internet off."
              && list.models.first?.offlineRefusal == nil, "With Block Internet on it is refused, in words")
        let row = Checks.model(cloud.id, in: list, harness: "Claude Code", engine: "Ollama", loads: true)
        let tools = Checks.toolCalls(nil, model: cloud, engine: "Ollama", harness: "Claude Code", route: .messages, loads: true)
        check(row.title == "gpt-oss:120b-cloud runs at ollama.com" && row.actions.isEmpty && tools.detail.contains("would go to ollama.com") && tools.actions == [.test],
              "Check Setup says so too, and offers to load nothing")

        let dir = temp.appendingPathComponent("local-cloud")
        let store = Store(dir), one = dir.appendingPathComponent("one").path
        try FileManager.default.createDirectory(atPath: one, withIntermediateDirectories: true)
        try store.record(one, time: 1_700_000_000, limit: 15)
        try store.assign(one, engine: .ollama)
        let window = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, services: inert, engines: { kind, _ in FakeEngine(kind: kind, answer: { _ in list }) })
        window.reload()
        await window.refresh()
        check(window.engine.kind == .ollama && !window.canChange(cloud) && window.canChange(list.models[0])
              && window.facts(cloud) == ["Cloud", "Prompts go to ollama.com"]
              && window.explanation(cloud) == "Runs at ollama.com, not on this Mac: every prompt, file and reply of a chat goes there",
              "In the window it has no Load, and says that chats go elsewhere")
        window.fallback = "small:8b"
        check(window.page.modelsQuestion?.models == ["small:8b"], "Compare Models does not suggest it")
    }

    /// Two engines: one chosen while the other is still being asked, and a chat on the one the window does not show.
    @MainActor private static func localSwitch(_ temp: URL) async throws {
        let dir = temp.appendingPathComponent("local-switch"), store = Store(dir)
        let one = dir.appendingPathComponent("one").path, two = dir.appendingPathComponent("two").path
        for (index, path) in [two, one].enumerated() {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            try store.record(path, time: 1_700_000_000 + index, limit: 15)
        }
        try store.assign(two, engine: .ollama)
        @Sendable func answer(_ limit: Int) -> Catalog {
            Catalog(state: .ready, models: [Model(id: "qwen3", alias: "", loaded: true, loading: false, favorite: false, limit: limit, reason: "", blocked: false,
                                                  estimated: false, size: 9_000_000_000)])
        }
        // The first engine is slow to list its models at first, and each takes a while to look for the harnesses.
        let surveyed = Mutex<[String]>([]), slow = Mutex(true)
        var services = inert
        services.harnesses = { command, _ in
            surveyed.withLock { $0.append(command.joined(separator: " ").contains("ollama") ? "ollama" : "omlx") }
            try? await Task.sleep(for: .milliseconds(600))
            return Harness.known.map { var harness = $0; harness.installed = $0.id == "claude"; return harness }
        }
        let window = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { engine, _ in
            if engine.kind == .omlx, slow.withLock({ $0 }) { try? await Task.sleep(for: .seconds(3)) }
            var list = answer(engine.kind == .omlx ? 262144 : 32768)
            list.engine = engine.name
            return list
        }, services: services, engines: { kind, _ in FakeEngine(kind: kind, runner: ["/nowhere/" + kind.rawValue], answer: { _ in answer(1) }) })
        window.reload()
        window.select(window.projects.first { $0.path == one }!)
        window.attended = true
        window.begin()
        try await Task.sleep(for: .milliseconds(300))
        let start = ContinuousClock.now
        window.select(window.projects.first { $0.path == two }!)
        let shown = await until(.seconds(2)) { window.engine.kind == .ollama && window.catalog.state == .ready }
        check(shown && window.catalog.models.first?.limit == 32768, "Another engine is asked at once, not after the one before has answered: \(ContinuousClock.now - start)")
        check(await until(.seconds(5)) { window.listed?.contains(where: \.installed) == true } && surveyed.withLock { $0 }.contains("ollama"),
              "And its harnesses are listed, though the first engine's list was on its way: \(surveyed.withLock { $0 })")
        try await Task.sleep(for: .seconds(3))
        check(window.catalog.models.first?.limit == 32768 && window.catalog.engine == "Ollama", "The first engine's late answer changes nothing")
        // Over another project and back, as with the arrow keys.
        slow.withLock { $0 = false }
        window.select(window.projects.first { $0.path == one }!)
        try await Task.sleep(for: .milliseconds(100))
        window.select(window.projects.first { $0.path == two }!)
        try await Task.sleep(for: .milliseconds(900))
        check(await until(.seconds(4)) { window.listed?.contains(where: \.installed) == true }, "Passing over a project on another engine leaves the harnesses listed")

        window.optionsDraft = ""
        check(window.optionsPreview?.hasPrefix("ollama launch ") == true, "The launch options show the command of the project's engine: \(window.optionsPreview ?? "-")")

        // A chat that began on oMLX, while the window shows the Ollama project, which has a model of the same name.
        let chat = OpenChat.still(folder: one, model: "qwen3", mode: .new, phase: .running, title: "Fix it", engine: FakeEngine(kind: .omlx, answer: { _ in answer(262144) }))
        chat.limit = 262144
        window.terminals.add(chat)
        window.chatFacts[chat.id] = ChatFacts(model: "qwen3", effort: "", tokens: 40_000)
        window.recent = ["qwen3": Speed(generation: 77, prompt: nil)]
        let bar = window.status(of: chat)
        check(bar.first { $0.kind == .context }?.text == "39K of 256K" && !bar.contains { $0.kind == .speed || $0.kind == .modelMemory },
              "Its status bar keeps its own engine's window, with no speed or memory of the other's model: \(bar.map(\.text))")
        window.terminals.close(chat)
    }

    /// A new key for the endpoint, on a server that otherwise stays the same.
    @MainActor private static func localKey(_ temp: URL) async throws {
        EndpointKeys.current = MemoryKeys()
        defer { EndpointKeys.current = MemoryKeys() }
        let store = Store(temp.appendingPathComponent("local-key"))
        let stub = try StubServer()
        defer { stub.stop() }
        stub.answers.withLock { $0["GET /v1/models"] = (200, #"{"data":[{"id":"served-model"}]}"#); $0["POST /v1/chat/completions"] = (400, "{}") }
        try store.setEngine(.endpoint)
        let window = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, services: inert, engines: { kind, store in
            if kind == .endpoint { return EndpointEngine.make(store: store) }
            return FakeEngine(kind: kind, answer: { _ in Catalog(state: .offline) })
        })
        window.reload()
        _ = window.setEndpoint(address: "127.0.0.1:\(stub.port)", key: "sk-old")
        await window.settled()
        let before = window.engine.identity
        window.setEndpointKey("sk-new")
        await window.settled()
        stub.asked.withLock { $0 = [] }
        await window.refresh()
        check(stub.asked.withLock { $0 } == ["GET /v1/models | Authorization: Bearer sk-new"] && (window.engine as? EndpointEngine)?.key == "sk-new"
              && window.engine.identity != before && !window.engine.identity.contains("sk-"),
              "A key replaced in Settings is the one the window and new chats use at once, and no identity spells it: \(stub.asked.withLock { $0 })")
    }

    /// A model that runs with less context than its chat's harness counts on.
    @MainActor private static func localGap(_ temp: URL) async throws {
        @Sendable func model(_ limit: Int?, loaded: Bool = true, estimated: Bool = false) -> Model {
            Model(id: "qwen3", alias: "", loaded: loaded, loading: false, favorite: false, limit: limit, reason: "", blocked: false, estimated: estimated)
        }
        let studio = EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:1234", preset: .lmstudio), key: "", helper: "", live: EndpointLive())
        check(ContextGap.of(model: model(8192), told: 65536, harness: "claude", engine: studio)?.text
              == "LM Studio runs qwen3 with 8K of context, but Claude Code counts on 64K, so longer prompts are refused or cut. "
              + "Unload the model, then start a new chat.", "LM Studio loaded the model again with a window of its own: the chat says so")
        check(ContextGap.of(model: model(32768), told: 65536, harness: "opencode", engine: OMLXEngine(cli: "/nowhere"))?.remedy
              == "Raise its context in oMLX, then start a new chat.", "Where the engine has a setting for it, the note names that")
        check(ContextGap.of(model: model(65536), told: 65536, harness: "claude", engine: studio) == nil
              && ContextGap.of(model: model(65536), told: 62259, harness: "codex", engine: studio) == nil
              && ContextGap.of(model: model(60000), told: 65536, harness: "pi", engine: studio) == nil
              && ContextGap.of(model: model(8192, loaded: false), told: 65536, harness: "claude", engine: studio) == nil
              && ContextGap.of(model: model(8192, estimated: true), told: 65536, harness: "claude", engine: studio) == nil
              && ContextGap.of(model: model(nil), told: 65536, harness: "claude", engine: studio) == nil
              && ContextGap.of(model: model(8192), told: nil, harness: "claude", engine: studio) == nil,
              "Nothing is said of the same window, a harness that counts on less, a small difference, or a window not known")

        let store = Store(temp.appendingPathComponent("local-gap"))
        let window = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, services: inert,
                                 engines: { kind, _ in FakeEngine(kind: kind, answer: { _ in Catalog(state: .ready, models: [model(8192)]) }) })
        window.reload()
        await window.refresh()
        let fake = FakeChatEngine(), chat = OpenChat.still(folder: temp.path, model: "qwen3", mode: .new, phase: .running, title: "New chat", engine: window.engine)
        let conversation = ChatSessionController(harness: "claude", folder: temp.path, model: "qwen3", permission: .ask) { _ in fake }
        window.terminals.add(chat)
        chat.enterChat(conversation, resting: false)
        conversation.load(nil)
        conversation.begin()
        _ = await until { conversation.phase == .running }
        check(window.contextGap(of: chat) == nil, "Before a reply nothing is known of what the harness counts on")
        await fake.say(.turnStarted(id: "t"), .user(id: "u", ChatUserMessage(text: "Hi")), .text(id: "a", "Hello."), .usage(ChatUsage(context: 5000, window: 65536)))
        _ = await until { conversation.transcript.usage?.window == 65536 }
        check(window.contextGap(of: chat) == nil, "While the turn runs neither")
        await fake.say(.turnEnded(.endTurn, usage: ChatUsage(context: 5000, window: 65536)))
        check(await until { window.contextGap(of: chat)?.given == 8192 } && window.contextGap(of: chat)?.told == 65536,
              "After the first reply the model's real window is held against the one the harness said")
        window.terminals.close(chat)
    }
}
