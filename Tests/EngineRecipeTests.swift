import Foundation

extension Tests {
    /// Every harness's own settings, as a person may have them. A recipe must leave each byte as it is.
    static let harnessFiles = [
        ".claude/settings.json": #"{"env":{"ANTHROPIC_MODEL":"theirs"}}"#,
        ".codex/config.toml": "model = \"gpt-theirs\"\nmodel_provider = \"openai\"\n",
        ".config/opencode/opencode.json": #"{"model":"anthropic/theirs"}"#,
        ".local/state/opencode/model.json": #"{"recent":[],"favorite":[]}"#,
        ".pi/agent/models.json": #"{"providers":{}}"#,
        ".pi/agent/settings.json": #"{"defaultProvider":"anthropic"}"#,
        ".copilot/providers.json": #"{"providers":[],"models":[]}"#,
        ".hermes/config.yaml": "model: theirs\n",
        ".vibe/config.toml": "active_model = \"theirs\"\n",
    ]

    static func recipes(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("recipes"), home = root.appendingPathComponent("home")
        let folder = root.appendingPathComponent("config"), bin = root.appendingPathComponent("bin")
        for item in [home, folder, bin] { try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true) }
        for (path, text) in harnessFiles {
            let file = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        for name in ["claude", "codex", "opencode", "pi", "copilot", "hermes", "vibe", "openclaw"] {
            let file = bin.appendingPathComponent(name)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        let local = Recipe.Target(base: "http://127.0.0.1:8080", name: "llama-server")
        let mcp = #"{"mcp":{"shellstar-browser":{"type":"local","command":["/Apps/helper","--mcp"]}}}"#
        let values = ["PATH": bin.path + ":/usr/bin:/bin", "HOME": home.path, "OPENCODE_CONFIG_CONTENT": mcp,
                      "COPILOT_PROVIDER_BASE_URL": "http://elsewhere", "COPILOT_MODEL": "gpt-theirs"]
        func plan(_ words: [String], _ target: Recipe.Target = local, context: Int? = 65536,
                  environment: [String: String] = values) throws -> EngineRun.Plan {
            guard let launch = EngineRun.Launch.parse(words) else { throw LauncherError.invalid }
            return try Recipe.plan(launch, target: target, context: context, models: [("qwen3-0.6b", 65536), ("big", nil)],
                                   folder: folder, environment: environment)
        }

        // MARK: Claude Code, through its environment
        var claude = try plan(["claude", "--model", "qwen3-0.6b", "--", "--resume", "abc"])
        check(claude.program == "claude" && claude.arguments == ["--disallowedTools", "LSP", "--settings", #"{"useAutoModeDuringPlan":false}"#,
                                                                "--resume", "abc"]
              && claude.environment["ANTHROPIC_BASE_URL"] == "http://127.0.0.1:8080" && claude.environment["ANTHROPIC_AUTH_TOKEN"] == "shellstar"
              && claude.environment["ANTHROPIC_API_KEY"] == "" && claude.environment["ANTHROPIC_MODEL"] == "qwen3-0.6b"
              && ["OPUS", "SONNET", "HAIKU"].allSatisfy { claude.environment["ANTHROPIC_DEFAULT_\($0)_MODEL"] == "qwen3-0.6b" }
              && claude.environment["CLAUDE_CODE_SUBAGENT_MODEL"] == "qwen3-0.6b"
              && claude.environment["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] == "65536" && claude.environment["CLAUDE_CODE_AUTO_COMPACT_WINDOW"] == nil
              && claude.environment["CLAUDE_CODE_MAX_OUTPUT_TOKENS"] == "16384" && claude.environment["API_TIMEOUT_MS"] == "3000000"
              && claude.environment["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] == "1"
              && claude.removed == ["CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"],
              "Claude Code gets the engine's address and the model for every tier, with its window and a reply that fits in it")
        claude = try plan(["claude", "--model", "big", "--opus", "huge", "--haiku", "tiny", "--cross-session", "--",
                           "--settings", "{}", "--disallowedTools", "Bash"], Recipe.Target(base: "http://127.0.0.1:8080", name: "x", key: "s3cret"),
                          context: 200_000, environment: ["CLAUDE_CODE_MAX_OUTPUT_TOKENS": "8000"])
        check(claude.arguments == ["--settings", "{}", "--disallowedTools", "Bash"] && claude.environment["ANTHROPIC_AUTH_TOKEN"] == "s3cret"
              && claude.environment["ANTHROPIC_DEFAULT_OPUS_MODEL"] == "huge" && claude.environment["ANTHROPIC_DEFAULT_SONNET_MODEL"] == "big"
              && claude.environment["ANTHROPIC_DEFAULT_HAIKU_MODEL"] == "tiny" && claude.environment["CLAUDE_CODE_SUBAGENT_MODEL"] == "tiny"
              && claude.environment["CLAUDE_CODE_AUTO_COMPACT_WINDOW"] == "200000" && claude.environment["CLAUDE_CODE_MAX_OUTPUT_TOKENS"] == nil
              && claude.environment["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] == nil && claude.environment["DISABLE_AUTOUPDATER"] == "1",
              "The tiers, the key, a session's messages and a person's own reply limit and settings are taken as given")

        // MARK: Codex, by -c for this run only
        let codex = try plan(["codex", "--model", "qwen3-0.6b", "--", "resume", "--last"], Recipe.Target(base: "http://127.0.0.1:8080", name: #"Mine "local""#))
        check(codex.program == "codex" && codex.arguments == [
                "-c", #"model_provider="shellstar""#, "-c", #"model_providers.shellstar.name="Mine \"local\"""#,
                "-c", #"model_providers.shellstar.base_url="http://127.0.0.1:8080/v1""#,
                "-c", #"model_providers.shellstar.wire_api="responses""#, "-c", #"model_providers.shellstar.env_key="SHELLSTAR_ENGINE_KEY""#,
                "-c", "model_context_window=65536", "-m", "qwen3-0.6b", "resume", "--last"]
              && codex.environment == ["SHELLSTAR_ENGINE_KEY": "shellstar"],
              "Codex gets a provider of this run, the Responses API and the window, and its key in a variable")
        check(Recipe.toml("a\\b\"c\n\u{1}/") == #""a\\b\"c\n\u0001/""#, "A TOML string escapes what it must, and no slash")

        // MARK: OpenCode, over the configuration the chat has
        let opencode = try plan(["opencode", "--model", "qwen3-0.6b", "--", "--continue"])
        let config = (opencode.environment["OPENCODE_CONFIG_CONTENT"]?.data(using: .utf8))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let provider = (config["provider"] as? [String: Any])?["shellstar"] as? [String: Any]
        let entry = (provider?["models"] as? [String: Any])?["qwen3-0.6b"] as? [String: Any]
        check(opencode.program == "opencode" && opencode.arguments == ["-m", "shellstar/qwen3-0.6b", "--continue"]
              && config["model"] as? String == "shellstar/qwen3-0.6b" && (config["mcp"] as? [String: Any])?["shellstar-browser"] != nil
              && provider?["npm"] as? String == "@ai-sdk/openai-compatible"
              && (provider?["options"] as? [String: Any])?["baseURL"] as? String == "http://127.0.0.1:8080/v1"
              && (entry?["limit"] as? [String: Any])?["context"] as? Int == 65536 && (entry?["limit"] as? [String: Any])?["output"] as? Int == 16384,
              "OpenCode's provider joins the browser in the configuration of this run")

        // MARK: Pi, through an extension of the app's
        let pi = try plan(["pi", "--model", "qwen3-0.6b", "--", "--skill", "/Apps/skill"], Recipe.Target(base: "http://127.0.0.1:8080", name: "x", key: "s3cret"))
        let extensionFile = folder.appendingPathComponent(Recipe.piFile)
        let described = (pi.environment[Recipe.piVariable]?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let mode = (try? FileManager.default.attributesOfItem(atPath: extensionFile.path)[.posixPermissions] as? Int) ?? 0
        check(pi.program == "pi" && pi.arguments == ["-e", extensionFile.path, "--model", "shellstar/qwen3-0.6b", "--skill", "/Apps/skill"]
              && (try? String(contentsOf: extensionFile, encoding: .utf8)) == Recipe.piExtension && mode == 0o600
              && described?["apiKey"] as? String == "$SHELLSTAR_ENGINE_KEY" && described?["baseUrl"] as? String == "http://127.0.0.1:8080/v1"
              && pi.environment["SHELLSTAR_ENGINE_KEY"] == "s3cret" && !(pi.environment[Recipe.piVariable] ?? "").contains("s3cret"),
              "Pi loads the app's extension, which registers the engine from a variable, and the key stays in the environment")

        // MARK: Copilot CLI, with a providers file of the app's
        let copilot = try plan(["copilot", "--model", "qwen3-0.6b"])
        let registryFile = folder.appendingPathComponent("copilot-providers-\(Recipe.digest(local.base)).json")
        let registry = (try? Data(contentsOf: registryFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let first = (registry?["providers"] as? [[String: Any]])?.first, models = registry?["models"] as? [[String: Any]] ?? []
        check(copilot.program == "copilot" && copilot.arguments == ["--model", "shellstar/qwen3-0.6b"]
              && copilot.environment == ["COPILOT_PROVIDERS_CONFIG": registryFile.path]
              && copilot.removed == ["COPILOT_MODEL", "COPILOT_PROVIDER_BASE_URL"]
              && first?["baseUrl"] as? String == "http://127.0.0.1:8080/v1" && first?["wireApi"] as? String == "responses" && first?["bearerToken"] == nil
              && models.map { $0["id"] as? String } == ["qwen3-0.6b", "big"] && models[0]["maxPromptTokens"] as? Int == 65536
              && models[1]["maxPromptTokens"] == nil,
              "Copilot CLI reads the engine's models from the app's file, in place of its own and of the variables that name another")

        // MARK: What an engine does not answer
        let chatOnly = Recipe.Target(base: "http://127.0.0.1:8082", name: "mlx-lm", wires: .chat)
        check(Recipe.refusal("claude", target: chatOnly) == "Claude Code needs Anthropic's Messages API at /v1/messages, which mlx-lm does not answer."
              && Recipe.refusal("codex", target: chatOnly)?.hasPrefix("Codex needs OpenAI's Responses API") == true
              && Recipe.refusal("opencode", target: chatOnly) == nil && Recipe.refusal("pi", target: chatOnly) == nil
              && Recipe.refusal("copilot", target: chatOnly) == nil
              && Recipe.refusal("opencode", target: Recipe.Target(base: "x", name: "y", wires: .messages)) != nil
              && Recipe.refusal("copilot", target: Recipe.Target(base: "x", name: "y", key: "k"))?.contains("Keychain") == true
              && ["hermes", "vibe", "openclaw"].allSatisfy { Recipe.refusal($0, target: local)?.contains("own settings files") == true },
              "A harness the engine cannot serve says which API it needs, and those set up only by their own files are not started")
        var refused = false
        do { _ = try plan(["hermes", "--model", "qwen3-0.6b"]) } catch is EngineRun.Refusal { refused = true }
        check(refused, "A recipe for a harness it cannot serve is refused")

        // MARK: Through the helper, as the Terminal menu and the window start it
        let catalog = Catalog(state: .ready, models: [Model(id: "qwen3-0.6b", alias: "", loaded: true, loading: false, favorite: false,
                                                            limit: 65536, reason: "", blocked: false, estimated: false)])
        let engine = FakeEngine(kind: .endpoint, answer: { _ in catalog }, target: local)
        let store = Store(folder)
        let step = await EngineRun.step(["launch", "codex", "--model", "qwen3-0.6b", "--", "--full-auto"], engine: engine, store: store,
                                        environment: values)
        if case .become(let program, let arguments, let environment) = step {
            check(program == bin.appendingPathComponent("codex").path && arguments.suffix(3) == ["-m", "qwen3-0.6b", "--full-auto"]
                  && arguments.contains("model_context_window=65536") && environment["SHELLSTAR_ENGINE_KEY"] == "shellstar"
                  && environment["HOME"] == home.path, "The helper becomes the harness, with the recipe's arguments and variables")
        } else { check(false, "The helper becomes the harness, with the recipe's arguments and variables") }
        let copied = await EngineRun.step(["launch", "copilot", "--model", "qwen3-0.6b"], engine: engine, store: store, environment: values)
        if case .become(_, _, let environment) = copied {
            check(environment["COPILOT_PROVIDER_BASE_URL"] == nil && environment["COPILOT_MODEL"] == nil && environment["COPILOT_PROVIDERS_CONFIG"] != nil,
                  "Variables that would send a harness elsewhere are taken out")
        } else { check(false, "Variables that would send a harness elsewhere are taken out") }
        // The endpoint's key: never from the Keychain, but from whoever started the helper, or from the app.
        check(EngineRun.key(store: store, environment: ["SHELLSTAR_ENGINE_KEY": "sk-given"]) == "sk-given"
              && EngineRun.key(store: store, environment: ["SHELLSTAR_ENGINE_KEY": Recipe.noKey]) == nil
              && EngineRun.key(store: store, environment: [:]) == nil,
              "The helper takes the endpoint's key from its environment or from the app, and without either it has none")
        let refusing = FakeEngine(kind: .endpoint, answer: { _ in Catalog(state: .auth, engine: "Custom Endpoint") }, target: local)
        let keyless = await EngineRun.step(["launch", "codex", "--model", "qwen3-0.6b"], engine: refusing, store: store, environment: values, keyless: true)
        let keyed = await EngineRun.step(["launch", "codex", "--model", "qwen3-0.6b"], engine: refusing, store: store, environment: values)
        if case .say(let text, 1) = keyless, case .say(let other, 1) = keyed {
            check(text == "Check the Custom Endpoint API key. " + EngineRun.keylessNote && other == "Check the Custom Endpoint API key",
                  "A refused key, when the app gave none, says that only chats in the window are given it")
        } else { check(false, "A refused key, when the app gave none, says that only chats in the window are given it") }
        let listed = Harness.parse(EngineRun.list(engine) { EngineRun.find($0, in: values) })
        check(listed.filter(\.usable).map(\.id) == ["claude", "codex", "opencode", "pi", "copilot"]
              && listed.filter { !$0.unavailable.isEmpty }.count == 3,
              "An endpoint lists the harnesses its recipes serve as installed, and the others with why not")

        // Nothing of the harnesses' own changed, and the only new files are the app's.
        var unchanged = true
        for (path, text) in harnessFiles where (try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8)) != text { unchanged = false }
        let made = (FileManager.default.enumerator(atPath: home.path)?.allObjects as? [String] ?? []).filter {
            var folder: ObjCBool = false
            return FileManager.default.fileExists(atPath: home.appendingPathComponent($0).path, isDirectory: &folder) && !folder.boolValue
        }
        let own = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        check(unchanged && Set(made) == Set(harnessFiles.keys) && own == [Recipe.piFile, registryFile.lastPathComponent],
              "No recipe touches a file of the harnesses': what they need is in their environment and in the app's own folder")

        // MARK: The app's hooks, as a chat in the window gives them, reach the harness on every engine
        let hookFiles = root.appendingPathComponent("hooks")
        try FileManager.default.createDirectory(at: hookFiles, withIntermediateDirectories: true)
        let hookSetup = HookWiring.Setup(helper: "/Apps/Shellstar.app/Contents/Helpers/shellstar-hook",
                                         socket: hookFiles.appendingPathComponent("hooks.sock").path, files: hookFiles.path)
        func hooked(_ tool: String) async -> (arguments: [String], environment: [String: String])? {
            // What ChatLaunch adds to the chat's environment, and the words the Terminal menu puts after "--".
            var given = values
            given.merge(HookWiring.environment(tool: tool, setup: hookSetup, base: values)) { $1 }
            let words = given.removeValue(forKey: HookWire.wordsVariable)?.split(separator: "\n").map(String.init) ?? []
            let step = await EngineRun.step(["launch", tool, "--model", "qwen3-0.6b"] + (words.isEmpty ? [] : ["--"] + words),
                                            engine: engine, store: store, environment: given)
            guard case .become(_, let arguments, let environment) = step,
                  environment[HookWire.socketVariable] == hookSetup.socket, environment[HookWire.helperVariable] == hookSetup.helper
            else { return nil }
            return (arguments, environment)
        }
        let claudeHooks = await hooked("claude"), codexHooks = await hooked("codex"), opencodeHooks = await hooked("opencode")
        let piHooks = await hooked("pi"), copilotHooks = await hooked("copilot")
        let opencodeConfig = opencodeHooks?.environment[BrowserWiring.opencodeVariable] ?? ""
        check(claudeHooks?.arguments.last == "--settings=" + hookFiles.appendingPathComponent(HookWiring.claudeFile).path
              && codexHooks?.arguments.contains { $0.hasPrefix("hooks.Stop=") } == true
              && codexHooks?.arguments.contains("model_provider=\"shellstar\"") == true
              && opencodeConfig.contains(hookFiles.appendingPathComponent(HookWiring.opencodeFile).lastPathComponent)
              && opencodeConfig.contains(#""shellstar-browser""#) && opencodeConfig.contains(#""npm":"@ai-sdk/openai-compatible""#)
              && piHooks?.arguments.filter { $0 == "-e" }.count == 2
              && piHooks?.arguments.contains(hookFiles.appendingPathComponent(HookWiring.piFile).path) == true
              && copilotHooks?.arguments.contains("--plugin-dir") == true,
              "The app's hooks reach each harness through the engine's recipe, beside the browser and the engine's own settings")
    }
}
