import AppKit
import Foundation
import SwiftUI
import Synchronization

/// Check Setup: each check's verdict from stand-ins, the tool-call test's request and how its answers read, the names read
/// from Codex's and OpenCode's files, the window's model, and the menu item. Nothing here asks a real engine.
extension Tests {
    static func checkSetup(_ temp: URL) async throws {
        try checkSetupVerdicts()
        try await checkSetupProbe()
        try checkSetupFiles(temp)
        try await checkSetupModel(temp)
        try await checkSetupMenu(temp)
    }

    nonisolated static let checkGigabyte: UInt64 = 1 << 30

    // MARK: Verdicts

    private static func checkSetupVerdicts() throws {
        let codex = try Catalog.parse(list, tool: "codex", settings: LocalSettings(), defaultID: large)
        let claude = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let omlx = FakeEngine(kind: .omlx, answer: { _ in codex })
        let ollama = FakeEngine(kind: .ollama, answer: { _ in codex })
        let unloaded = "Qwen4-35B-A3B-Dflash2"

        // The engine.
        let here = Checks.place(local: true, port: 8000, host: nil)
        let up = Checks.engine(.ready, name: "oMLX", place: here, elapsed: .milliseconds(3), version: "0.9.2")
        check(up.verdict == .passed && up.title == "oMLX answers" && up.detail == "On this Mac, port 8000, in 3 ms." && up.value == "0.9.2",
              "Check Setup: an engine that answers passes, with where it is, how fast it answered and its version")
        let down = Checks.engine(.offline, name: "oMLX", place: here, elapsed: .seconds(1), version: nil)
        check(down.verdict == .attention && down.title == "oMLX does not answer"
              && down.detail == "Nothing answers on port 8000 of this Mac. Start oMLX, then check again." && down.value.isEmpty,
              "Check Setup: an engine that does not answer is to look at, and no version is made up")
        check(Checks.engine(.timeout, name: "Ollama", place: Checks.place(local: true, port: nil, host: nil), elapsed: .seconds(10), version: nil).title
              == "Ollama is not responding"
              && Checks.engine(.auth, name: "oMLX", place: here, elapsed: .zero, version: nil).detail == "Check the oMLX API key."
              && Checks.engine(.ready, name: "Custom Endpoint", place: Checks.place(local: false, port: 443, host: "models.example.com"),
                               elapsed: .milliseconds(1240), version: nil).detail == "At models.example.com, in 1.2 s.",
              "Check Setup: a busy engine, a refused key and an endpoint elsewhere each say so")

        // The model.
        let loaded = Checks.model(medium, in: codex, harness: "Codex", engine: "oMLX", loads: true)
        check(loaded.verdict == .passed && loaded.title == "\(medium) is loaded" && loaded.value == "17 of 48 GB" && loaded.actions.isEmpty,
              "Check Setup: the project's model is loaded, with the memory the engine says it takes")
        let idle = Checks.model(unloaded, in: codex, harness: "Codex", engine: "oMLX", loads: true)
        check(idle.verdict == .passed && idle.title == "\(unloaded) is not loaded" && idle.actions == [.load(unloaded)]
              && idle.value == "needs 15 of 48 GB",
              "Check Setup: a model on disk is fine, and offers Load")
        check(Checks.model("gone", in: codex, harness: "Codex", engine: "oMLX", loads: true).verdict == .attention
              && Checks.model("", in: codex, harness: "Codex", engine: "oMLX", loads: true).title == "No model is chosen"
              && Checks.model("mini", in: claude, harness: "Claude Code", engine: "oMLX", loads: true).detail == "Requires 48K.",
              "Check Setup: a model the engine does not have, none at all, or one too small for the harness is to look at")

        // The tool-call test.
        let model = codex.model(medium)!, idleModel = codex.model(unloaded)!
        func tools(_ result: ToolProbe.Result?, _ model: Model = model, loads: Bool = true) -> CheckRow {
            Checks.toolCalls(result, model: model, engine: "oMLX", harness: "Codex", route: .responses, loads: loads)
        }
        check(tools(.called).verdict == .passed && tools(.called).title == "Tool calls work"
              && tools(.called).detail == "The model called a test tool and oMLX read the call: harnesses can run commands and edit files.",
              "Check Setup: a tool call the engine parsed passes")
        check(tools(nil, idleModel).verdict == .unchecked && tools(nil, idleModel).actions == [.loadAndTest(unloaded)]
              && tools(nil, idleModel, loads: false).actions == [.test],
              "Check Setup: a model that is not loaded is not tested, and offers Load and Test, or Test where the engine says nothing of loading")
        let text = tools(.text)
        check(text.verdict == .attention && text.title == "oMLX did not read the model's tool call" && text.explanation.contains("/v1/responses")
              && text.explanation.contains("Nothing of yours was in it."),
              "Check Setup: a call that came back as text is to look at, and Explain says what the test sent")
        check(tools(.malformed("its arguments are not valid JSON")).detail == "oMLX read a call, but its arguments are not valid JSON."
              && tools(.noCall).title == "The model did not call the test tool" && tools(.truncated).verdict == .unchecked
              && tools(.refused(404, "Not Found")).detail == "It does not answer at /v1/responses, which Codex uses."
              && tools(.refused(400, "Model does not support tools")).detail == "HTTP 400: Model does not support tools."
              && tools(.timeout).title == "The test got no answer in 60 seconds" && tools(.unreachable).verdict == .unchecked,
              "Check Setup: a malformed call, no call, a cut reply, an error, a timeout and no connection each say so")

        // The context window: what the harness is told against what the engine gives.
        func window(_ tool: String = "codex", _ engine: any Engine = omlx, _ catalog: Catalog = codex, _ id: String = medium, options: String = "",
                    claude: [ClaudeOverride] = [], files: [HarnessFile] = []) -> Checks.Window? {
            Checks.window(tool: tool, engine: engine, catalog: catalog, model: id, options: options, claude: claude, files: files)
        }
        check(window() == Checks.Window(told: 262144, given: 262144, source: .engine),
              "Check Setup: by default oMLX tells Codex the window it gives the model")
        let larger = try require(window(options: "--search -c model_context_window=1048576"), "a larger window in the options")
        let row = Checks.window(larger, harness: "Codex", engine: "oMLX", loaded: true, project: true)
        check(larger == Checks.Window(told: 1048576, given: 262144, source: .options) && row.verdict == .attention
              && row.title == "Codex expects a larger window than the model has"
              && row.detail == "Codex is set to 1M; oMLX loaded the model with 256K. Long chats will fail instead of compacting."
              && row.fixes == [.launchOptions, .window(262144)] && row.explanation.hasPrefix("Codex is told the model holds a 1M window")
              && row.explanation.hasSuffix("Codex's own config.toml is not changed."),
              "Check Setup: Codex told a larger window than the model was loaded with is to look at, with Use 256K in the launch options")
        let smaller = try require(window(options: "--config=model_context_window=131_072"), "a smaller window in the options")
        check(Checks.window(smaller, harness: "Codex", engine: "oMLX", loaded: true, project: true).detail
              == "Codex is set to 128K; oMLX gives the model 256K. It compacts at half the window."
              && Checks.window(smaller, harness: "Codex", engine: "oMLX", loaded: true, project: false).fixes.isEmpty,
              "Check Setup: a smaller window says it compacts early, and new projects have no launch options to fix it in")
        let codexFile = HarnessFile(harness: "codex", file: home + "/.codex/config.toml", project: false, keys: ["model_context_window"])
        let profiled = HarnessFile(harness: "codex", file: home + "/.codex/config.toml", project: false, keys: ["profiles.long.model_context_window"])
        check(window(options: "-c model_context_window=big") == nil && window(files: [codexFile]) == nil
              && window("codex", ollama, files: [codexFile]) == Checks.Window(told: 262144, given: 262144, source: .engine)
              && window("codex", ollama, files: [profiled]) == nil,
              "Check Setup: a window whose value is not known leaves the row out: an unreadable option, or Codex's config.toml where nothing sets one over it")
        check(window("claude", ollama, claude) == nil && window("codex", ollama, codex, unloaded) == nil && window("qwen", ollama) == nil
              && window("claude", omlx, claude, large, claude: [ClaudeOverride(file: "/x", place: .user, keys: ["CLAUDE_CODE_MAX_CONTEXT_TOKENS"])]) == nil,
              "Check Setup: Ollama's own launch of Claude Code, a window that is a guess until loaded, Qwen Code and Claude Code's own window setting leave the row out")
        var tiered = LocalSettings()
        tiered.roles = [("Haiku", medium)]
        let claudeTiers = try Catalog.parse(list, tool: "claude", settings: tiered, defaultID: large)
        let tier = try require(window("claude", omlx, claudeTiers, large), "a tier model's smaller window")
        let tierRow = Checks.window(tier, harness: "Claude Code", engine: "oMLX", loaded: true, project: true)
        check(tier == Checks.Window(told: 262144, given: 1048576, source: .tier(role: "Haiku", model: medium, options: false))
              && tierRow.detail == "Claude Code is set to 256K; oMLX gives the model 1M. It compacts at a quarter of the window."
              && tierRow.fixes.isEmpty && tierRow.explanation.hasSuffix("Choose a Haiku model with a larger window in oMLX's settings."),
              "Check Setup: Claude Code on oMLX gets its smallest tier's window, which is said, with no fix outside oMLX")
        let named = try require(window("claude", omlx, claude, large, options: "--haiku \(medium)"), "a tier in the options")
        check(named.source == .tier(role: "Haiku", model: medium, options: true)
              && Checks.window(named, harness: "Claude Code", engine: "oMLX", loaded: true, project: true).fixes == [.launchOptions],
              "Check Setup: a tier model named in the launch options counts, and the launch options are offered")
        check(Checks.codexOptions("--search -c model_context_window=1048576 --config=model_context_window=1 -c 'model=\"x y\"'", window: 262144)
              == "--search -c 'model=\"x y\"' -c model_context_window=262144"
              && Checks.codexWindow("-c model_context_window=1 -cmodel_context_window=2") == .set(2) && Checks.codexWindow("--search") == .absent,
              "Check Setup: Use 256K replaces every window setting in the options with one, and keeps the rest")

        // Memory.
        let gb = checkGigabyte
        let fits = try require(Checks.memory(model, catalog: codex, engine: "oMLX", used: 42 * gb, total: 64 * gb), "the memory row")
        check(fits.verdict == .passed && fits.title == "Fits in memory"
              && fits.detail == "It takes 17 of 64 GB, and 22 GB of the Mac's memory is free. Its cache, which grows with a chat, is not counted.",
              "Check Setup: a loaded model's memory against the Mac's, and the cache is said not to be counted")
        let swapped = try require(Checks.memory(model, catalog: codex, engine: "oMLX", used: 14 * gb, total: 15 * gb), "the memory row of a Mac with less memory")
        check(swapped.verdict == .attention && swapped.title == "Larger than the Mac's memory"
              && swapped.detail == "It takes 17 GB, and the Mac has 15 GB. macOS swaps to keep it loaded, which makes every reply slow.",
              "Check Setup: a loaded model larger than the Mac's memory is to look at, not \"17 of 15 GB\"")
        var limited = codex
        limited.ceiling = 10 * Int(gb)
        check(Checks.memory(idleModel, catalog: codex, engine: "oMLX", used: 60 * gb, total: 64 * gb)?.title == "Needs more memory than is free"
              && Checks.memory(idleModel, catalog: limited, engine: "oMLX", used: 20 * gb, total: 64 * gb)?.detail
                == "The model needs 15 GB; oMLX allows its models 10 GB."
              && Checks.memory(idleModel, catalog: codex, engine: "oMLX", used: 20 * gb, total: 64 * gb)?.verdict == .passed
              && Checks.memory(codex.model("mini")!, catalog: codex, engine: "oMLX", used: nil, total: 0) == nil,
              "Check Setup: a model that would not fit is to look at, one that fits passes, and without figures there is no row")

        // The harnesses and their files.
        let update = Checks.harness(Harness.named("codex"), installed: "0.177.4", newest: "0.180.0", engine: omlx, settings: "", project: true)
        check(update.verdict == .update && update.title == "Codex 0.180.0 is out" && update.detail == "You have 0.177.4." && update.actions == [.update("codex")],
              "Check Setup: a newer harness is an update, with Update…")
        let newest = Checks.harness(Harness.named("codex"), installed: "0.180.0", newest: "0.180.0", engine: omlx,
                                    settings: "No settings file of its own changes where its chats go.", project: true)
        var missing = Harness.named("codex")
        missing.installed = false
        check(newest.verdict == .passed && newest.title == "Codex 0.180.0" && newest.value == "Installed"
              && newest.detail == "Newer than 0.179.0, which this Shellstar was checked with. No settings file of its own changes where its chats go."
              && Checks.harness(missing, installed: nil, newest: nil, engine: omlx, settings: "", project: true).title == "Codex is not installed"
              && Checks.harness(Harness.named("hermes"), installed: "1.0.3", newest: nil, engine: ollama, settings: "", project: true).title
                == "Hermes Agent can't run on Ollama",
              "Check Setup: the newest installed harness passes; one not installed, or one the engine can't start, is to look at")
        func files(_ keys: Set<String>, _ harness: String = "codex", project: Bool = false, engine: any Engine = omlx) -> [CheckRow] {
            let file = harness == "codex" ? (project ? "/p/.codex/config.toml" : home + "/.codex/config.toml")
                : (project ? "/p/opencode.json" : home + "/.config/opencode/opencode.json")
            return Checks.files([HarnessFile(harness: harness, file: file, project: project, keys: keys)], harness: harness, engine: engine)
        }
        let profile = files(["profile", "profiles.work.model_provider", "model_provider"])
        check(profile.count == 1 && profile[0].title == "~/.codex/config.toml sets a profile with its own model_provider"
              && profile[0].detail == "Codex may send this project's chats to another server than oMLX."
              && profile[0].actions == [.reveal(home + "/.codex/config.toml"), .open(home + "/.codex/config.toml")],
              "Check Setup: a chosen profile that names a provider is to look at, with Show in Finder and Open")
        check(files(["model_provider", "model_providers.omlx.base_url", "profiles.work.model_provider"]).isEmpty
              && files(["model_context_window"], engine: ollama).isEmpty
              && files(["model_context_window"]).first?.detail == "Codex may use another context window than oMLX gives the model."
              && files(["model_auto_compact_token_limit"], project: true, engine: ollama).first?.title
                == ".codex/config.toml in this project sets model_auto_compact_token_limit",
              "Check Setup: Codex's keys that the launch sets over are left alone, and those it does not are said")
        check(files(["model", "provider.omlx.options.baseURL"], "opencode", project: true).first?.title
                == "opencode.json in this project sets provider.omlx.options.baseURL and model"
              && files(["model"], "opencode").isEmpty && files(["model"], "opencode", project: true, engine: ollama).isEmpty
              && files(["small_model"], "opencode").first?.detail == "OpenCode may send some requests, such as a chat's title, to another model.",
              "Check Setup: OpenCode's project model and provider on oMLX, and a small model anywhere, are said")
        check(Checks.claude([ClaudeOverride(file: home + "/.claude/settings.json", place: .user, keys: ["ANTHROPIC_BASE_URL"], local: false)], engine: "oMLX")
              .first?.title == "~/.claude/settings.json sets ANTHROPIC_BASE_URL (not this Mac)",
              "Check Setup: Claude Code's settings files are read as the project's details read them")

        // This Mac.
        check(Checks.pressure(.normal, used: 42 * gb, total: 64 * gb).value == "42 of 64 GB"
              && Checks.pressure(.warning, used: nil, total: 64 * gb).verdict == .attention
              && Checks.pressure(.critical, used: nil, total: 64 * gb).title == "Memory pressure is critical",
              "Check Setup: memory pressure, as macOS says it")
        check(Checks.block(nil) == nil && Checks.block(.held)?.verdict == .passed
              && Checks.block(.failed("The sandbox did not hold: could reach 192.0.2.1."))?.detail == "The sandbox did not hold: could reach 192.0.2.1.",
              "Check Setup: Block Internet's trial shows once it has been tried, and not before")

        // The summary.
        let subject = CheckSubject(path: "/p/design-system", name: "design-system", tool: "codex", kind: .omlx, model: medium, options: "")
        let report = CheckReport(subject: subject, engine: "oMLX", sections: [
            CheckSection(title: "Engine", rows: [up, loaded]), CheckSection(title: "Model", rows: [tools(.called), row, fits]),
            CheckSection(title: "Harnesses", rows: [update] + profile), CheckSection(title: "This Mac", rows: [tools(nil, idleModel)])], at: Date())
        check(report.headline == "2 things to look at"
              && report.tally == "4 checks passed · 1 update · 1 not checked · checked for design-system with Codex on oMLX",
              "Check Setup: the summary counts what is to look at, what passed, the updates and what was not checked")
    }

    private static func require<Value>(_ value: Value?, _ what: String) throws -> Value {
        guard let value else { fatalError("FAILED: Check Setup found no \(what)") }
        return value
    }

    // MARK: The tool-call test

    private static func checkSetupProbe() async throws {
        check(ToolProbe.route(for: "claude", kind: .omlx) == .messages && ToolProbe.route(for: "codex", kind: .ollama) == .responses
              && ToolProbe.route(for: "copilot", kind: .omlx) == .responses && ToolProbe.route(for: "copilot", kind: .endpoint, wires: [.chat]) == .chat
              && ToolProbe.route(for: "opencode", kind: .omlx) == .chat && ToolProbe.route(for: "pi", kind: .ollama) == .chat,
              "Check Setup: the test goes the way the project's harness asks")
        let sent = try JSONSerialization.jsonObject(with: ToolProbe.body(.chat, model: "m")) as? [String: Any] ?? [:]
        let function = ((sent["tools"] as? [[String: Any]])?.first?["function"] as? [String: Any])
        check(Set(sent.keys) == ["model", "max_tokens", "stream", "messages", "tools", "tool_choice"] && sent["max_tokens"] as? Int == 1024
              && (sent["messages"] as? [[String: Any]])?.map { $0["content"] as? String } == [ToolProbe.prompt]
              && function?["name"] as? String == "shellstar_check",
              "Check Setup: the test is one fixed prompt with one test tool and a small limit, and nothing else")
        func chat(_ message: String, finish: String = "stop") -> Data {
            Data(#"{"choices":[{"message":\#(message),"finish_reason":"\#(finish)"}]}"#.utf8)
        }
        let call = #"{"content":null,"tool_calls":[{"type":"function","function":{"name":"shellstar_check","arguments":"{\"word\":\"ready\"}"}}]}"#
        check(ToolProbe.read(.chat, code: 200, data: chat(call, finish: "tool_calls")) == .called
              && ToolProbe.read(.chat, code: 200, data: chat(call.replacingOccurrences(of: #"{\"word\":\"ready\"}"#, with: "{word: ready"))) == .malformed("its arguments are not valid JSON")
              && ToolProbe.read(.chat, code: 200, data: chat(call.replacingOccurrences(of: "shellstar_check", with: "bash"))) == .malformed("it named a tool that was not offered")
              && ToolProbe.read(.chat, code: 200, data: chat(#"{"content":"<tool_call>\n{\"name\": \"shellstar_check\", \"arguments\": {}}\n</tool_call>"}"#)) == .text
              && ToolProbe.read(.chat, code: 200, data: chat(#"{"content":"{\"name\":\"shellstar_check\",\"parameters\":{}}"}"#)) == .text
              && ToolProbe.read(.chat, code: 200, data: chat(#"{"content":"Ready."}"#)) == .noCall
              && ToolProbe.read(.chat, code: 200, data: chat(#"{"content":""}"#, finish: "length")) == .truncated
              && ToolProbe.read(.chat, code: 400, data: Data(#"{"error":{"message":"Model does not support\n tools"}}"#.utf8)) == .refused(400, "Model does not support tools")
              && ToolProbe.read(.chat, code: 404, data: Data(#"{"detail":"Not Found"}"#.utf8)) == .refused(404, "Not Found")
              && ToolProbe.read(.chat, code: 200, data: Data("not json".utf8)) == .malformed("its answer is not JSON"),
              "Check Setup: chat completions: a parsed call, a malformed one, one in the text, none, a cut reply and an error")
        check(ToolProbe.read(.messages, code: 200, data: Data(#"{"content":[{"type":"text","text":"Sure."},{"type":"tool_use","name":"shellstar_check","input":{"word":"ready"}}],"stop_reason":"tool_use"}"#.utf8)) == .called
              && ToolProbe.read(.messages, code: 200, data: Data(#"{"content":[{"type":"text","text":"<function=shellstar_check>"}],"stop_reason":"end_turn"}"#.utf8)) == .text
              && ToolProbe.read(.responses, code: 200, data: Data(#"{"output":[{"type":"reasoning"},{"type":"function_call","name":"shellstar_check","arguments":"{\"word\":\"ready\"}"}],"status":"completed"}"#.utf8)) == .called
              && ToolProbe.read(.responses, code: 200, data: Data(#"{"output":[{"type":"reasoning"}],"status":"incomplete"}"#.utf8)) == .truncated,
              "Check Setup: Anthropic's Messages and OpenAI's Responses answers read the same way")

        let server = try StubServer()
        defer { server.stop() }
        let base = "http://127.0.0.1:\(server.port)"
        server.answers.withLock {
            $0["POST /v1/chat/completions"] = (200, String(decoding: chat(call, finish: "tool_calls"), as: UTF8.self))
            $0["POST /v1/responses"] = (200, #"{"output":[],"status":"completed"}"#)
        }
        server.delays.withLock { $0["POST /v1/responses"] = 2 }
        let called = await ToolProbe.send(ToolProbe.Request(base: base, key: "probe-key", route: .chat, model: "m", patience: 5))
        let body = server.bodies.withLock { $0.last } ?? ""
        check(called == .called && server.asked.withLock { $0 } == ["POST /v1/chat/completions | Authorization: Bearer probe-key"]
              && (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? NSDictionary)
                == (try? JSONSerialization.jsonObject(with: ToolProbe.body(.chat, model: "m")) as? NSDictionary),
              "Check Setup: the test is sent once, to the engine's own address with its key, and carries only the fixed request")
        let slow = await ToolProbe.send(ToolProbe.Request(base: base, key: "", route: .responses, model: "m", patience: 0.5))
        let nowhere = await ToolProbe.send(ToolProbe.Request(base: "http://127.0.0.1:1", key: "", route: .chat, model: "m", patience: 2))
        let elsewhere = await ToolProbe.send(ToolProbe.Request(base: "http://example.com", key: "", route: .chat, model: "m"))
        check(slow == .timeout && nowhere == .unreachable && elsewhere == .unreachable && server.asked.withLock { $0.count } == 2,
              "Check Setup: a test that gets no answer in time, or no connection, says so, and another computer is not asked unless confirmed")
        check(EngineVersion.read(Data(#"{"version":"0.9.2","active_requests":0}"#.utf8)) == "0.9.2"
              && EngineVersion.read(Data(#"{"version":"v0.14.1"}"#.utf8)) == "0.14.1"
              && EngineVersion.read(Data(#"{"version":"<b>new</b>"}"#.utf8)) == nil && EngineVersion.read(Data("{}".utf8)) == nil,
              "Check Setup: the engine's version is shown only as it says it, and only when it looks like one")
    }

    // MARK: The harnesses' files

    private static func checkSetupFiles(_ temp: URL) throws {
        let root = temp.appendingPathComponent("check-setup-files")
        let codex = root.appendingPathComponent("codex"), project = root.appendingPathComponent("project")
        try fm.createDirectory(at: codex, withIntermediateDirectories: true)
        try fm.createDirectory(at: project.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        let toml = #"""
            # A comment = not a key
            model = "gpt"
            profile = "work"
            notes = """
            model_provider = "inside a string"
            """
            short = """one line"""
            [profiles.work]
            model_provider = "elsewhere"
            "quoted" = 1
            [model_providers.omlx]
            base_url = 'http://192.0.2.7:9/v1'
            [[mcp.tools]]
            name = "a"
            a.b . c = 2
            """#
        try Data(toml.utf8).write(to: codex.appendingPathComponent("config.toml"))
        let file = try require(HarnessConfigs.read(codex.appendingPathComponent("config.toml"), harness: "codex", project: false), "Codex's file")
        check(file.keys == ["model", "profile", "notes", "short", "profiles.work.model_provider", "profiles.work.quoted",
                            "model_providers.omlx.base_url", "mcp.tools.name", "mcp.tools.a.b.c"],
              "Check Setup: Codex's config.toml is read for the names of its keys, under their tables, and not inside strings")
        let jsonc = """
            {
              // OpenCode's file may have comments
              "model": "omlx/secret-model",
              "provider": { "omlx": { "options": { "baseURL": "http://192.0.2.7:9/v1", "apiKey": "sk-secret" } } },
              "small_model": "other/small",
            }
            """
        try Data(jsonc.utf8).write(to: project.appendingPathComponent("opencode.jsonc"))
        let open = try require(HarnessConfigs.read(project.appendingPathComponent("opencode.jsonc"), harness: "opencode", project: true), "OpenCode's file")
        check(open.keys == ["model", "provider", "provider.omlx", "provider.omlx.options", "provider.omlx.options.baseURL",
                            "provider.omlx.options.apiKey", "small_model"] && open.name == "opencode.jsonc in this project"
              && !open.keys.contains { $0.contains("secret") || $0.contains("192.0.2") },
              "Check Setup: OpenCode's file is read for its keys alone, comments and all, and no value is kept")
        // A pipe where the file should be would keep a read waiting; a file too large is not one of theirs.
        check(mkfifo(project.appendingPathComponent(".codex/config.toml").path, 0o600) == 0, "Check Setup: a pipe for the test")
        try Data(repeating: 0x20, count: HarnessConfigs.largest + 1).write(to: project.appendingPathComponent("opencode.json"))
        let found = HarnessConfigs.codexFiles(project: project.path, root: codex).compactMap { HarnessConfigs.read($0.0, harness: "codex", project: $0.1) }
            + HarnessConfigs.openCodeFiles(project: project.path, config: root.appendingPathComponent("none")).compactMap {
                HarnessConfigs.read($0.0, harness: "opencode", project: $0.1) }
        check(found.map(\.file) == [codex.appendingPathComponent("config.toml").path, project.appendingPathComponent("opencode.jsonc").path],
              "Check Setup: the person's file and the project's are found, and a pipe or a file too large is not read")
    }

    // MARK: The window's model

    private static func checkSetupModel(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("check-setup")
        let app = root.appendingPathComponent("app").path, site = root.appendingPathComponent("site").path
        for path in [app, site] { try fm.createDirectory(atPath: path, withIntermediateDirectories: true) }
        let current = Shared(try Catalog.parse(list, tool: "codex", settings: LocalSettings(), defaultID: large))
        let log = EngineLog()
        let engine = FakeEngine(kind: .omlx, answer: { tool in current.get().adapted(to: tool) }, log: log)
        let store = Store(root.appendingPathComponent("settings"))
        var services = inert
        let versions = Shared<(String?, String?)>((nil, nil))
        services.version = { _, _ in versions.get().0 }
        services.newest = { _ in versions.get().1 }
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { await $0.catalog(for: $1) },
                                services: services, engines: { _, _ in engine })
        state.projects = [Project(path: app), Project(path: site)]
        state.uses = [app: "codex", site: "claude"]
        state.saved = [app: medium, site: large]
        state.path = app

        let sent = Shared<[ToolProbe.Request]>([]), answer = Shared<ToolProbe.Result>(.called), loads = Shared<[String]>([])
        let health = Shared<Catalog.State>(.ready), files = Shared<[HarnessFile]>([]), trial = Shared<NetworkBlock.Trial?>(nil)
        var probes = CheckProbes()
        probes.fence = { .held }
        probes.health = { _ in (health.get(), .milliseconds(3)) }
        probes.version = { _ in "0.9.2" }
        probes.request = { _, tool, model in ToolProbe.Request(base: "http://127.0.0.1:1", key: "", route: ToolProbe.route(for: tool, kind: .omlx), model: model) }
        probes.toolCall = { request in
            sent.update { $0.append(request) }
            return answer.get()
        }
        let loadedOn = Shared<[String]>([])
        probes.load = { engine, id in
            loads.update { $0.append(id) }
            loadedOn.update { $0.append(engine.identity) }
            current.update { $0.mark(id, loaded: true) }
            return .done
        }
        probes.memory = { (42 * checkGigabyte, 64 * checkGigabyte, .normal) }
        probes.claudeSettings = { _ in [] }
        probes.files = { _ in files.get() }
        probes.trial = { trial.get() }
        let model = CheckSetupModel(state: state, probes: probes)
        let opened = Shared<[String]>([])
        model.reveal = { path in opened.update { $0.append("reveal " + path) } }
        model.open = { path in opened.update { $0.append("open " + path) } }
        var fronted = 0
        model.front = { fronted += 1 }
        func row(_ id: String) -> CheckRow? { model.report?.rows.first { $0.id == id } }
        func idle() async {
            for _ in 0 ..< 250 {
                if model.acting == nil && !model.running { return }
                try? await Task.sleep(for: .milliseconds(20))
            }
            fatalError("FAILED: Check Setup did not finish its checks")
        }

        // A loaded model: the test is sent once, the way Codex asks.
        check(model.subject == CheckSubject(path: app, name: "app", tool: "codex", kind: .omlx, model: medium, options: "") && model.label == "app · Codex",
              "Check Setup checks the selected project, with its harness, engine and model")
        model.start()
        await idle()
        check(sent.get().map(\.route) == [.responses] && sent.get().map(\.model) == [medium] && row("tools")?.verdict == .passed
              && row("engine")?.detail == "On this Mac, in 3 ms." && row("model")?.title == "\(medium) is loaded"
              && row("window")?.title == "Codex knows the model's window" && row("memory")?.verdict == .passed
              && row("harness-codex")?.title == "Codex is installed" && row("pressure")?.verdict == .passed && row("block") == nil && row("fence")?.verdict == .passed,
              "Check Setup: a loaded model is sent the test once, through the Responses API Codex uses, and every check passes")
        check(model.report?.headline == "Everything checks out"
              && model.report?.tally == "8 checks passed · checked for app with Codex on oMLX"
              && model.report?.sections.map(\.title) == ["Engine", "Model", "Harnesses", "This Mac"],
              "Check Setup: the summary says everything checks out, for what and with what")

        // A model that is not loaded is never sent the test, until Load and Test.
        let unloaded = "Qwen4-35B-A3B-Dflash2"
        state.saved[app] = unloaded
        model.start()
        await idle()
        check(sent.get().count == 1 && row("tools")?.verdict == .unchecked && row("tools")?.actions == [.loadAndTest(unloaded)]
              && row("model")?.actions == [.load(unloaded)] && loads.get().isEmpty && model.report?.tally.contains("1 not checked") == true,
              "Check Setup never sends the test to a model that is not loaded, and loads none by itself")
        model.perform(.loadAndTest(unloaded))
        await idle()
        check(loads.get() == [unloaded] && sent.get().map(\.model) == [medium, unloaded] && row("tools")?.verdict == .passed
              && row("model")?.title == "\(unloaded) is loaded" && state.catalog.model(unloaded)?.loaded == true,
              "Check Setup: Load and Test loads the model, then sends the test, and the window's list knows it is loaded")

        // The answers the test can get.
        state.saved[app] = medium
        for (result, verdict) in [(ToolProbe.Result.text, CheckVerdict.attention), (.malformed("its arguments are not valid JSON"), .attention),
                                  (.noCall, .attention), (.truncated, .unchecked)] {
            answer.set(result)
            model.start()
            await idle()
            check(row("tools")?.verdict == verdict && row("tools") == Checks.toolCalls(result, model: current.get().model(medium), engine: "oMLX",
                                                                                         harness: "Codex", route: .responses, loads: true),
                  "Check Setup: a tool call that is \(result) is shown as such")
        }
        answer.set(.called)

        // A mismatched window, and its fix in the project's launch options.
        state.keepOptions("--search -c model_context_window=1048576", path: app, harness: "codex")
        await state.settled()
        model.start()
        await idle()
        check(row("window")?.verdict == .attention && row("window")?.fixes == [.launchOptions, .window(262144)]
              && model.report?.headline == "1 thing to look at",
              "Check Setup: a window in the launch options larger than the model's is one thing to look at")
        model.expanded.insert("window")
        model.perform(.window(262144))
        await idle()
        check(store.launchOptions()["codex:" + app] == "--search -c model_context_window=262144"
              && row("window")?.verdict == .passed && model.expanded.isEmpty && model.report?.headline == "Everything checks out",
              "Check Setup: Use 256K keeps the project's options with the model's window, and the check passes")
        model.perform(.launchOptions)
        check(fronted == 1 && state.screen == .options && state.optionsDraft == "--search -c model_context_window=262144",
              "Check Setup: Open Launch Options shows the project's options in the main window")
        state.show(.projects)

        // An engine that does not answer: nothing else that needs it is asked.
        health.set(.offline)
        let before = sent.get().count, asked = log.all.count
        model.start()
        await idle()
        check(row("engine")?.title == "oMLX does not answer" && row("model")?.verdict == .unchecked && row("tools")?.verdict == .unchecked
              && sent.get().count == before && !log.all.dropFirst(asked).contains { $0.hasPrefix("catalog") }
              && model.report?.tally.contains("2 not checked") == true,
              "Check Setup: with the engine down, the model and the test are not checked, and nothing is sent")
        health.set(.ready)

        // Files of the harness's own, and Block Internet's trial.
        let config = home + "/.codex/config.toml"
        files.set([HarnessFile(harness: "codex", file: config, project: false, keys: ["profile", "profiles.work.model_provider"])])
        trial.set(.held)
        model.start()
        await idle()
        check(row("file-" + config)?.verdict == .attention && row("harness-codex")?.detail == "Its version could not be read."
              && row("block")?.title == "Block Internet holds",
              "Check Setup: a file of Codex's that can send chats elsewhere is shown under it, and Block Internet's trial under the Mac")
        model.perform(.reveal(config))
        model.perform(.open(config))
        check(opened.get() == ["reveal " + config, "open " + config], "Check Setup: Show in Finder and Open hand the file to Finder, and nothing else")
        files.set([])
        trial.set(nil)

        // Another project, and another harness for one.
        model.choose(path: site)
        await idle()
        check(model.subject.tool == "claude" && model.subject.model == large && sent.get().last?.route == .messages && model.label == "site · Claude Code",
              "Check Setup: another project is checked with its own harness and model, the test sent the way Claude Code asks")
        model.choose(path: site, tool: "opencode")
        await idle()
        check(model.subject.tool == "opencode" && sent.get().last?.route == .chat && model.report?.tally.hasSuffix("with OpenCode on oMLX") == true,
              "Check Setup: a project can be checked with another harness")

        // From a chat that runs on another engine than its project's: that engine and the chat's model, until a project is chosen.
        let their = "qwen3:8b"
        let elsewhere = FakeEngine(kind: .ollama, answer: { _ in
            Catalog(state: .ready, models: [Model(id: their, alias: "", loaded: false, loading: false, favorite: false, limit: 65_536, reason: "", blocked: false, estimated: false)])
        })
        model.show(path: app, tool: "pi", chat: CheckedChat(engine: elsewhere, model: their))
        await idle()
        check(model.report?.engine == "Ollama" && model.subject.model == their && model.subject.kind == .ollama && row("model")?.actions == [.load(their)]
              && model.report?.tally.hasSuffix("for app with Pi on Ollama") == true,
              "Check Setup: for a chat on another engine it checks that one and the chat's model: \(model.report?.tally ?? "-")")
        model.perform(.load(their))
        await idle()
        check(loadedOn.get().last == elsewhere.identity && loads.get().last == their && model.report?.engine == "Ollama", "Check Setup: Load is that engine's, and it is checked again")
        model.choose(path: app, tool: "pi")
        await idle()
        check(model.report?.engine == "oMLX" && model.subject.model == medium, "Check Setup: the project, chosen, is checked with its own engine and model")

        // A newer harness: Update… asks in the main window, as the project's own Update… does.
        versions.set(("0.177.4", "0.180.0"))
        model.choose(path: app)
        await idle()
        check(row("harness-codex")?.verdict == .update && row("harness-codex")?.actions == [.update("codex")]
              && model.report?.tally.contains("1 update") == true,
              "Check Setup: a newer version of the project's harness is an update")
        model.perform(.update("codex"))
        check(fronted == 2 && state.path == app && state.updateRequest?.id == "codex",
              "Check Setup: Update… brings the main window forward and asks there before anything runs")
        state.cancelUpdate()
    }

    // MARK: Where it opens

    private static func checkSetupMenu(_ temp: URL) async throws {
        final class Target: NSObject { @objc func run(_ sender: NSMenuItem) {} }
        let menus = MainMenu.make(target: Target(), action: #selector(Target.run(_:)), browser: { nil })
        let window = menus.bar.items.first { $0.title == "Window" }?.submenu
        let item = window?.items.first { $0.title == "Check Setup…" }
        check(item?.action == #selector(AppDelegate.showCheckSetup(_:)) && item?.keyEquivalent == "k"
              && item?.keyEquivalentModifierMask == [.command, .shift]
              && window.map { $0.items.firstIndex { $0.title == "Check Setup…" } == ($0.items.firstIndex { $0.title == NetworkHistoryWindow.menuTitle } ?? -2) + 1 } == true,
              "Window › Check Setup… is under Network History…, with ⇧⌘K")
        func all(_ menu: NSMenu) -> [NSMenuItem] { menu.items + menu.items.compactMap(\.submenu).flatMap(all) }
        let same = all(menus.bar).filter { $0.keyEquivalent.lowercased() == "k" && $0.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control]) == [.command, .shift] }
        check(same.count == 1 && !BrowserMenus.keys.contains { $0.key == "k" && $0.modifiers == [.command, .shift] },
              "No other menu item, and no key the browser's page gets first, has ⇧⌘K")
        check([TurnError.Cause.memory, .connection, .server].allSatisfy(ChatStopBar.offersCheck),
              "A chat that stopped by itself because of the engine's server, connection or memory offers Check Setup…")

        let root = temp.appendingPathComponent("check-setup-menu")
        try fm.createDirectory(at: root.appendingPathComponent("app"), withIntermediateDirectories: true)
        let codex = try Catalog.parse(list, tool: "codex", settings: LocalSettings(), defaultID: large)
        let engine = FakeEngine(kind: .omlx, answer: { $0 == "codex" ? codex : codex.adapted(to: $0) })
        let state = PickerState(store: Store(root.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .offline) }, services: inert, engines: { _, _ in engine })
        let app = root.appendingPathComponent("app").path
        state.projects = [Project(path: app)]
        state.uses = [app: "codex"]
        let delegate = AppDelegate(forceWindow: true, state: state)
        var fronted: [NSWindow] = []
        delegate.front = { window, _ in fronted.append(window) }
        var probes = CheckProbes()
        probes.fence = { .held }
        probes.health = { _ in (.offline, .milliseconds(1)) }
        probes.version = { _ in nil }
        probes.toolCall = { _ in fatalError("Unexpected test request") }
        probes.load = { _, _ in fatalError("Unexpected load") }
        probes.memory = { (nil, 64 * checkGigabyte, .normal) }
        probes.claudeSettings = { _ in [] }
        probes.files = { _ in [] }
        probes.trial = { nil }
        delegate.checkProbes = probes
        state.openCheckSetup(app, "codex", nil)
        guard let shown = delegate.checkSetupWindow, let model = delegate.checkSetupModel else { fatalError("FAILED: Check Setup… opens its window") }
        defer { shown.contentViewController = nil; shown.close() }
        let minimum = shown.contentMinSize
        delegate.showCheckSetup(nil)
        await model.settled()
        check(fronted.count == 2 && fronted.allSatisfy { $0 === shown } && shown.title == CheckSetupWindow.title && !shown.isVisible
              && shown.frameAutosaveName == CheckSetupWindow.autosave && shown.styleMask.contains(.resizable)
              && minimum == CheckSetupWindow.minimum && model.subject.path == app && model.subject.tool == "codex",
              "A stopped chat's Check Setup… and Window › Check Setup… open one window that can be made larger, which remembers its frame")
    }

    // MARK: Pictures

    /// The window in light and dark, with Codex's window that does not match the model's open beneath its row.
    static func renderCheckSetup(_ store: Store) throws {
        _ = NSApplication.shared
        func turn(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
        let codex = try Catalog.parse(list, tool: "codex", settings: LocalSettings(), defaultID: large)
        let engine = FakeEngine(kind: .omlx, answer: { $0 == "codex" ? codex : codex.adapted(to: $0) })
        var services = inert
        services.version = { _, _ in "0.177.4" }
        services.newest = { _ in "0.180.0" }
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected launch during render") }, chats: { _ in [] },
                                fetch: { _, _ in fatalError("Unexpected request during render") }, services: services, engines: { _, _ in engine })
        let project = home + "/Sites/design-system"
        state.projects = [Project(path: project), Project(path: home + "/Sites/shellstar")]
        state.uses = [project: "codex"]
        state.saved = [project: medium]
        state.keepOptions("-c model_context_window=1048576", path: project, harness: "codex")
        let saved = Date().addingTimeInterval(5)
        while state.extras["codex:" + project] == nil && Date() < saved { turn(0.05) }
        var probes = CheckProbes()
        probes.fence = { .held }
        probes.health = { _ in (.ready, .milliseconds(3)) }
        probes.version = { _ in "0.9.2" }
        probes.request = { _, tool, model in ToolProbe.Request(base: "http://127.0.0.1:1", key: "", route: ToolProbe.route(for: tool, kind: .omlx), model: model) }
        probes.toolCall = { _ in .called }
        probes.load = { _, _ in fatalError("Unexpected load during render") }
        probes.memory = { (42 * checkGigabyte, 64 * checkGigabyte, .normal) }
        probes.claudeSettings = { _ in [] }
        probes.files = { _ in [HarnessFile(harness: "codex", file: home + "/.codex/config.toml", project: false,
                                           keys: ["profile", "profiles.work.model_provider"])] }
        probes.trial = { .held }
        for (name, appearance) in [("Light", NSAppearance(named: .aqua)), ("Dark", NSAppearance(named: .darkAqua))] {
            let model = CheckSetupModel(state: state, probes: probes)
            model.choose(path: project)
            let deadline = Date().addingTimeInterval(10)
            while (model.running || model.report?.busy != false) && Date() < deadline { turn(0.05) }
            check(model.report?.headline == "2 things to look at" && model.report?.rows.first { $0.id == "window" }?.verdict == .attention,
                  "Check Setup's picture has the window that does not match, and the file to look at · " + name)
            model.expanded.insert("window")
            let window = CheckSetupWindow.make(model: model, appearance: appearance, size: CGSize(width: 780, height: 980))
            defer { window.contentViewController = nil; window.close() }
            let view = window.contentView!
            view.layoutSubtreeIfNeeded()
            turn(0.3)
            window.displayIfNeeded()
            turn(0.3)
            window.displayIfNeeded()
            view.layoutSubtreeIfNeeded()
            let output = view.superview ?? view
            guard let rep = output.bitmapImageRepForCachingDisplay(in: output.bounds) else { fatalError("FAILED: No picture of Check Setup") }
            appearance?.performAsCurrentDrawingAppearance { output.cacheDisplay(in: output.bounds, to: rep) }
            guard let data = rep.representation(using: .png, properties: [:]) else { fatalError("FAILED: No PNG of Check Setup") }
            precondition(data.count > 9000)
            try data.write(to: URL(fileURLWithPath: "build/Preview-CheckSetup-\(name).png"))
            print("PASS  Rendered build/Preview-CheckSetup-\(name).png")
        }
    }
}
