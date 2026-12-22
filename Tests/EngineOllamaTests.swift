import Foundation

extension Tests {
    static let ollamaTags = #"""
    {"models":[
      {"name":"qwen3:0.6b","size":522653767,"details":{"family":"qwen3","context_length":40960},"capabilities":["completion","tools","thinking"]},
      {"name":"gemma4:31b","size":19000000000,"details":{"family":"gemma4","context_length":131072},"capabilities":["completion","vision"]},
      {"name":"nomic-embed-text:latest","size":274302450,"details":{"family":"nomic-bert","context_length":2048},"capabilities":["embedding"]},
      {"name":"old:latest","size":1000,"details":{"family":"bert"}}
    ]}
    """#
    static let ollamaRunning = #"""
    {"models":[{"name":"qwen3:0.6b","size":1937778933,"size_vram":1937778933,"context_length":16384,"expires_at":"2026-12-14T14:43:33-08:00"}]}
    """#

    static func ollama(_ temp: URL) async throws {
        // MARK: Where Ollama is
        check(OllamaEngine.address([:]).absoluteString == "http://127.0.0.1:11434"
              && OllamaEngine.address(["OLLAMA_HOST": "0.0.0.0"]).absoluteString == "http://127.0.0.1:11434"
              && OllamaEngine.address(["OLLAMA_HOST": "127.0.0.1:12345"]).absoluteString == "http://127.0.0.1:12345"
              && OllamaEngine.address(["OLLAMA_HOST": "http://localhost:11500"]).absoluteString == "http://localhost:11500"
              && OllamaEngine.address(["OLLAMA_HOST": "studio.example.com:11434"]).absoluteString == "http://127.0.0.1:11434"
              && ["0.0.0.0:11500", ":11500", "[::]:11500", "http://0.0.0.0:11500"].allSatisfy {
                  OllamaEngine.address(["OLLAMA_HOST": $0]).absoluteString == "http://127.0.0.1:11500" },
              "Ollama is asked where OLLAMA_HOST says when that is this Mac, and at its usual port otherwise")

        // MARK: Its models and their context windows
        let tags = Data(ollamaTags.utf8), running = Data(ollamaRunning.utf8)
        var list = try OllamaEngine.read(tags: tags, running: running, tool: "opencode", server: nil)
        check(list.state == .ready && list.engine == "Ollama" && list.models.map(\.id) == ["qwen3:0.6b", "gemma4:31b"],
              "Ollama's chat models are listed, the loaded one first, and embedding models are left out")
        let small = list.model("qwen3:0.6b"), large = list.model("gemma4:31b")
        check(small?.loaded == true && small?.limit == 16384 && small?.estimated == false && small?.footprint == 1937778933
              && large?.loaded == false && large?.limit == 16384 && large?.estimated == true && large?.size == 19000000000
              && list.used == 1937778933 && list.ceiling == nil && list.issue.isEmpty,
              "A loaded model shows the context it was given; that hints at what the others get, until they load")
        list = try OllamaEngine.read(tags: tags, running: running, tool: "claude", server: nil)
        check(list.models.allSatisfy { $0.reason == "Requires 48K" } && list.model("qwen3:0.6b")?.blocked == true && list.model("gemma4:31b")?.blocked == false
              && list.issue.contains("Ollama most likely gives a 16K context window, and Claude Code needs 48K")
              && list.issue.contains("OLLAMA_CONTEXT_LENGTH"),
              "Claude Code is held to 48K, and the window says why and what to change; a window only guessed warns and blocks nothing")
        list = try OllamaEngine.read(tags: tags, running: Data(#"{"models":[]}"#.utf8), tool: "claude", server: nil, graphics: 11 << 30)
        check(list.model("gemma4:31b")?.limit == 4096 && list.model("gemma4:31b")?.blocked == false && list.model("qwen3:0.6b")?.blocked == true && list.model("gemma4:31b")?.estimated == true
              && list.issue.contains("Ollama most likely gives a 4K context window"),
              "With nothing loaded, the window is Ollama's own default for this Mac's memory, and said to be an estimate; "
              + "a model trained for less than Claude Code needs is no guess")
        list = try OllamaEngine.read(tags: tags, running: Data(#"{"models":[]}"#.utf8), tool: "claude", server: 65536)
        check(list.model("gemma4:31b")?.limit == 65536 && list.model("gemma4:31b")?.blocked == false
              && list.model("qwen3:0.6b")?.limit == 40960 && list.model("qwen3:0.6b")?.blocked == true && list.issue.isEmpty,
              "A server the app started has the window it was given, and a model trained for less keeps its own")
        // A model's own num_ctx is what Ollama runs it at, whatever the server's window (QA round 7, R7-2).
        check(OllamaEngine.ownContext("num_ctx                        8192\nstop                           \"<|im_end|>\"") == 8192
              && OllamaEngine.ownContext("stop \"<|im_end|>\"") == nil && OllamaEngine.ownContext(nil) == nil,
              "A model's own num_ctx is read from the parameters /api/show lists")
        list = try OllamaEngine.read(tags: tags, running: Data(#"{"models":[]}"#.utf8), tool: "opencode", server: 65536,
                                     own: ["gemma4:31b": 8192, "qwen3:0.6b": 500_000], graphics: 11 << 30)
        check(list.model("gemma4:31b")?.limit == 8192 && list.model("gemma4:31b")?.estimated == false
              && list.model("qwen3:0.6b")?.limit == 40960 && list.model("qwen3:0.6b")?.estimated == false,
              "A model that sets its own context has it, no more than it was trained for, also before it loads")
        list = try OllamaEngine.read(tags: tags, running: running, tool: "opencode", server: nil, own: ["qwen3:0.6b": 16384], graphics: 11 << 30)
        check(list.model("qwen3:0.6b")?.limit == 16384 && list.model("gemma4:31b")?.limit == 4096 && list.model("gemma4:31b")?.estimated == true,
              "A loaded model that runs at its own context says nothing of the server's window")
        check(OllamaEngine.standardContext(graphics: 22 << 30) == 4096 && OllamaEngine.standardContext(graphics: 24 << 30) == 32768
              && OllamaEngine.standardContext(graphics: 46 << 30) == 32768 && OllamaEngine.standardContext(graphics: 48 << 30) == 262144
              && OllamaEngine.graphicsMemory > 0 && OllamaEngine.graphicsMemory <= ProcessInfo.processInfo.physicalMemory,
              "Ollama's default window follows the graphics processor's share of the memory, as Ollama has it")

        // MARK: The server, as a stand-in on a port of its own
        let stub = try StubServer()
        defer { stub.stop() }
        let dir = temp.appendingPathComponent("ollama")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let engine = OllamaEngine(base: URL(string: "http://127.0.0.1:\(stub.port)")!, helper: "/nowhere/Launcher", folder: dir)
        check(await engine.catalog(for: "claude").state == .invalid && stub.asked.withLock { $0 } == ["GET /api/version"],
              "A server that is not Ollama is not taken for one")
        stub.answers.withLock {
            $0["GET /api/version"] = (200, #"{"version":"0.40.22"}"#)
            $0["GET /api/tags"] = (200, ollamaTags)
            $0["GET /api/ps"] = (200, ollamaRunning)
            $0["POST /api/show"] = (200, #"{"parameters":"num_ctx                        8192\nstop                           \"<|im_end|>\""}"#)
            $0["POST /api/generate"] = (200, #"{"model":"gemma4:31b","done":true,"done_reason":"load"}"#)
        }
        stub.asked.withLock { $0 = [] }
        let found = await engine.catalog(for: "opencode")
        check(found.state == .ready && found.models.count == 2 && found.engine == "Ollama"
              && stub.asked.withLock { $0 } == ["GET /api/version", "GET /api/tags", "GET /api/ps", "POST /api/show", "POST /api/show"]
              && found.model("gemma4:31b")?.limit == 8192,
              "Ollama is asked for its version, its models, the loaded ones and each chat model's own context, and for nothing that only oMLX has")
        stub.asked.withLock { $0 = [] }
        _ = await engine.catalog(for: "opencode")
        check(stub.asked.withLock { $0 } == ["GET /api/version", "GET /api/tags", "GET /api/ps"],
              "A model's own context is asked once, until the model changes")
        try Data("\(getpid()) 65536 \(stub.port)\n".utf8).write(to: dir.appendingPathComponent(OllamaEngine.note))
        check(engine.started() == 65536, "A server this app started is known by its note while its process runs")
        try Data("999999 65536 \(stub.port)\n".utf8).write(to: dir.appendingPathComponent(OllamaEngine.note))
        check(engine.started() == nil, "A note whose process is gone says nothing")
        stub.asked.withLock { $0 = [] }
        stub.bodies.withLock { $0 = [] }
        let loaded = await engine.change(.load, "gemma4:31b"), unloaded = await engine.change(.unload, "gemma4:31b")
        let bodies = stub.bodies.withLock { $0 }.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        check(loaded == .done && unloaded == .done && stub.asked.withLock { $0 } == ["POST /api/generate", "POST /api/generate"]
              && bodies.count == 2 && bodies[0]["model"] as? String == "gemma4:31b" && bodies[0]["keep_alive"] as? Int == -1
              && bodies[1]["keep_alive"] as? Int == 0, "A load keeps the model until it is unloaded, and an unload keeps it no time")
        stub.answers.withLock { $0["POST /api/generate"] = (500, #"{"error":"model requires more system memory (24 GiB) than is available (12 GiB)"}"#) }
        check(await engine.change(.load, "gemma4:31b") == .failed("Ollama: model requires more system memory (24 GiB) than is available (12 GiB)"),
              "What Ollama says of a load it refuses is shown")
        stub.answers.withLock { $0["POST /api/generate"] = (404, #"{"error":"model 'x' not found"}"#) }
        let missing = await engine.change(.load, "x"), spared = await engine.change(.unload, "x")
        check(missing == .failed("Ollama no longer has this model.") && spared == .done,
              "A model that is gone cannot be loaded, and needs no unloading")
        let busy = await engine.activity(), pace = await engine.pace()
        check(busy == nil && pace == nil && engine.speeds().isEmpty
              && !engine.has(.livePace) && !engine.has(.busy) && !engine.has(.history) && engine.has(.loadUnload) && engine.has(.start),
              "Ollama says nothing of the requests in flight or of its speed")
        let gone = OllamaEngine(base: URL(string: "http://127.0.0.1:1")!, helper: "/nowhere", folder: dir)
        check(await gone.catalog(for: "claude").message == "Ollama is not running", "An Ollama that is not running is offline, by name")

        // MARK: The status bar without what Ollama does not say
        let items = StatusItem.line(launched: "qwen3:0.6b", facts: nil, catalog: found)
        check(items.map(\.kind) == [.model, .context, .modelMemory].filter { kind in items.contains { $0.kind == kind } }
              && items.first { $0.kind == .modelMemory }?.text == "1.8 GB" && !items.contains { $0.kind == .speed || $0.kind == .prefill },
              "The status bar shows the model and its memory, and leaves out the speeds Ollama does not give")

        // MARK: How a harness starts on it
        let parsed = EngineRun.Launch.parse(["claude", "--model", "qwen3:0.6b", "--opus", "big", "--", "--resume", "abc"])
        check(parsed == EngineRun.Launch(tool: "claude", model: "qwen3:0.6b", options: ["--opus", "big"], words: ["--resume", "abc"])
              && EngineRun.Launch.parse(["claude"]) == nil && EngineRun.Launch.parse(["claude", "--model", "-x"]) == nil,
              "A launch is read as omlx-cli takes it")
        let bin = dir.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["ollama", "claude", "opencode"] {
            let file = bin.appendingPathComponent(name)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        let values = ["PATH": bin.path + ":/usr/bin:/bin", "HOME": dir.path, "SHELLSTAR_OLLAMA": bin.appendingPathComponent("ollama").path]
        let listed = Harness.parse(EngineRun.list(engine) { EngineRun.find($0, in: values) })
        let codex = listed.first { $0.id == "codex" }, hermes = listed.first { $0.id == "hermes" }
        check(listed.map(\.id) == Harness.known.map(\.id) && listed[0].usable && codex?.installed == false && codex?.unavailable == ""
              && hermes?.unavailable == "Hermes Agent can be set up only by changing its own settings files, which \(appName) leaves alone."
              && listed.filter { !$0.unavailable.isEmpty }.map(\.id).sorted() == ["hermes", "openclaw"],
              "Ollama lists every harness: those it starts as found on the PATH, the others with why it cannot")
        check(EngineRun.output(16384) == 4096 && EngineRun.output(49152) == 12288 && EngineRun.output(262144) == 32000
              && EngineRun.output(2048) == 1024, "A reply may take a quarter of the context window, and no more than 32,000 tokens")
        try FileManager.default.removeItem(at: dir.appendingPathComponent(OllamaEngine.note))
        stub.answers.withLock {
            $0["GET /api/ps"] = (200, #"{"models":[{"name":"gemma4:31b","size":21000000000,"context_length":65536}]}"#)
        }
        let step = await EngineRun.step(["launch", "claude", "--model", "gemma4:31b", "--", "--resume", "abc"], engine: engine,
                                        store: Store(dir), environment: values)
        guard case .become(let program, let arguments, let environment) = step else { check(false, "A launch on Ollama becomes a program"); return }
        check(program == bin.appendingPathComponent("ollama").path
              && arguments == ["launch", "claude", "--model", "gemma4:31b", "--", "--resume", "abc"]
              && environment["CLAUDE_CODE_MAX_OUTPUT_TOKENS"] == "16384" && environment["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] == "65536" && environment["API_TIMEOUT_MS"] == "3000000"
              && environment["OLLAMA_HOST"] == "127.0.0.1:\(stub.port)" && environment["HOME"] == dir.path,
              "Claude Code starts through Ollama's own launcher, with its context window and a reply limit for it, and never with --yes")
        // A workflow's agents all ask the one engine: how many at once goes by the Mac's memory and what the engine says it answers.
        let gigabyte: UInt64 = 1 << 30
        check([16, 32, 48, 64, 96].map { EngineRun.agents(memory: $0 * gigabyte) } == [1, 1, 2, 2, 4] && EngineRun.agents(memory: 96 * gigabyte, places: 1) == 1
              && EngineRun.agents(memory: 96 * gigabyte, places: 2) == 2 && EngineRun.agents(memory: 16 * gigabyte, places: 8) == 1 && EngineRun.agents(memory: 96 * gigabyte, places: 0) == 1
              && environment[EngineRun.agentsVariable] == String(EngineRun.agents()),
              "Claude Code is told how many of a workflow's agents work at once: \(environment[EngineRun.agentsVariable] ?? "nothing")")
        // What the person's shell files say: a cloud provider for work, which would win over Ollama, and a reply limit.
        var theirs = values
        for name in ClaudeSettings.providers { theirs[name] = "1" }
        theirs["AWS_BEARER_TOKEN_BEDROCK"] = "for their own programs"
        theirs["CLAUDE_CODE_MAX_OUTPUT_TOKENS"] = "5000"
        theirs[EngineRun.agentsVariable] = "9"
        if case .become(_, _, let environment) = await EngineRun.step(["launch", "claude", "--model", "gemma4:31b"], engine: engine,
                                                                      store: Store(dir), environment: theirs) {
            check(ClaudeSettings.providers.allSatisfy { environment[$0] == nil } && environment["AWS_BEARER_TOKEN_BEDROCK"] != nil
                  && environment["CLAUDE_CODE_MAX_OUTPUT_TOKENS"] == "5000" && environment[EngineRun.agentsVariable] == "9",
                  "On Ollama no cloud provider wins over the chat's model, and the person's own limits stay")
        } else { check(false, "A launch with the person's own variables becomes a program") }
        // A model for each tier, from the folder's launch options, which Ollama's launcher has no word for.
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: bin.appendingPathComponent("claude"))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bin.appendingPathComponent("claude").path)
        if case .become(let program, _, let environment) = await EngineRun.step(["launch", "claude", "--model", "gemma4:31b", "--haiku", "qwen3:4b"],
                                                                                engine: engine, store: Store(dir), environment: values) {
            check(program == bin.appendingPathComponent("claude").path && environment["ANTHROPIC_DEFAULT_HAIKU_MODEL"] == "qwen3:4b"
                  && environment["ANTHROPIC_DEFAULT_OPUS_MODEL"] == "gemma4:31b" && environment["ANTHROPIC_BASE_URL"] == "http://127.0.0.1:\(stub.port)",
                  "On Ollama a folder's --haiku reaches Claude Code: \(environment["ANTHROPIC_DEFAULT_HAIKU_MODEL"] ?? "nothing")")
        } else { check(false, "A launch with a model for each tier becomes a program") }
        check(EngineRun.listening("::1", 11434) == "[::1]:11434" && EngineRun.listening("127.0.0.1", 1) == "127.0.0.1:1",
              "OLLAMA_HOST has an IPv6 address in brackets")
        let refused = await EngineRun.step(["launch", "claude", "--model", "qwen3:0.6b"], engine: engine, store: Store(dir), environment: values)
        check(refused == .say("qwen3:0.6b is unavailable on Ollama: Requires 48K.", 1), "A model too small for the harness is refused")
        let other = await EngineRun.step(["launch", "hermes", "--model", "gemma4:31b"], engine: engine, store: Store(dir), environment: values)
        check(other == .say(hermes?.unavailable ?? "-", 1), "A harness Ollama cannot start is refused, and says why")
        let absent = await EngineRun.step(["launch", "codex", "--model", "gemma4:31b"], engine: engine, store: Store(dir), environment: values)
        check(absent == .say("Codex is not installed.", 127), "A harness that is not on the PATH is not started")
        // Copilot CLI in a benchmark run, as the app's helper starts it there: at the proxy, with the run's token in a
        // providers file in the run's own folder. In a chat, with no key, its file is the app's.
        let copilot = bin.appendingPathComponent("copilot"), runHome = dir.appendingPathComponent("bench-run/home/copilot")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: copilot)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: copilot.path)
        var inRun = values
        inRun[BenchEngine.proxyVariable] = "http://127.0.0.1:\(stub.port)"
        inRun[Recipe.keyVariable] = "tok-run"
        inRun["COPILOT_HOME"] = runHome.path
        let benched = await EngineRun.step(["launch", "copilot", "--model", "gemma4:31b", "--", "-p", "x"], engine: engine,
                                           store: Store(dir), environment: inRun)
        let runFile = runHome.appendingPathComponent("providers.json")
        let written = (try? JSONSerialization.jsonObject(with: Data(contentsOf: runFile))) as? [String: Any]
        let provider = (written?["providers"] as? [[String: Any]])?.first
        let chatted = await EngineRun.step(["launch", "copilot", "--model", "gemma4:31b"], engine: engine, store: Store(dir), environment: values)
        guard case .become(let copilotProgram, let copilotWords, let copilotValues) = benched,
              case .become(_, _, let chatValues) = chatted else { check(false, "Copilot CLI starts on Ollama, in a run and in a chat"); return }
        check(copilotProgram == copilot.path && copilotWords.suffix(4) == ["--model", "shellstar/gemma4:31b", "-p", "x"]
              && copilotValues["COPILOT_PROVIDERS_CONFIG"] == runFile.path && provider?["bearerToken"] as? String == "tok-run"
              && provider?["baseUrl"] as? String == "http://127.0.0.1:\(stub.port)/v1"
              && (try? FileManager.default.attributesOfItem(atPath: runFile.path)[.posixPermissions] as? Int) == 0o600
              && chatValues["COPILOT_PROVIDERS_CONFIG"]?.hasPrefix(dir.path + "/copilot-providers-") == true,
              "In a benchmark run the helper starts Copilot CLI at the proxy with the run's token in a file of the run's own folder")
        // A window that is only an estimate: the model is loaded first, and the harness gets the window Ollama then says.
        stub.asked.withLock { $0 = [] }
        stub.bodies.withLock { $0 = [] }
        stub.answers.withLock { $0["GET /api/ps"] = (200, #"{"models":[]}"#); $0["POST /api/generate"] = (200, #"{"done":true}"#) }
        stub.queued.withLock {
            $0["GET /api/ps"] = [(200, #"{"models":[]}"#), (200, #"{"models":[{"name":"qwen3:0.6b","size":1937778933,"context_length":16384}]}"#)]
        }
        // The model has changed since, with a digest of its own, and sets no context now: it is asked about again.
        stub.answers.withLock {
            $0["GET /api/tags"] = (200, ollamaTags.replacingOccurrences(of: #""name":"qwen3:0.6b","#, with: #""name":"qwen3:0.6b","digest":"sha256:b2","#))
            $0["POST /api/show"] = (200, #"{"parameters":"stop                           \"<|im_end|>\""}"#)
        }
        let first = await EngineRun.step(["launch", "opencode", "--model", "qwen3:0.6b"], engine: engine, store: Store(dir), environment: values)
        guard case .become(_, _, let given) = first else { check(false, "OpenCode starts on Ollama"); return }
        check(stub.asked.withLock { $0 }.contains("POST /api/show") && stub.asked.withLock { $0 }.contains("POST /api/generate") && !stub.bodies.withLock { $0 }.contains { $0.contains("keep_alive") }
              && given[BrowserWiring.opencodeVariable]?.contains(#""context":16384"#) == true,
              "A model whose window is an estimate is loaded before the harness starts, which is told the window Ollama gave it")
    }
}
