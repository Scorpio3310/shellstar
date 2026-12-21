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
        check(window.modelsQuestion?.models == ["small:8b"], "Compare Models does not suggest it")
    }
}
