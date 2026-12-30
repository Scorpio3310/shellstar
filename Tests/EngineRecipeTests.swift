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
        ".omp/agent/config.yml": "defaultModel: theirs\n",
        ".config/goose/config.yaml": "GOOSE_PROVIDER: anthropic\nGOOSE_MODEL: theirs\n",
        ".qwen/settings.json": #"{"model":{"name":"theirs"},"security":{"auth":{"selectedType":"qwen-oauth"}}}"#,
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
        for name in ["claude", "codex", "opencode", "pi", "copilot", "hermes", "vibe", "openclaw", "qwen", "omp", "goose"] {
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
        check(claude.program == "claude" && claude.arguments == ["--disallowedTools", "LSP", "--settings", #"{"useAutoModeDuringPlan":false,"# + ProjectInstructions.claudeBridgeJSON + "}",
                                                                "--resume", "abc"]
              && claude.environment["ANTHROPIC_BASE_URL"] == "http://127.0.0.1:8080" && claude.environment["ANTHROPIC_AUTH_TOKEN"] == "shellstar"
              && claude.environment["ANTHROPIC_API_KEY"] == "" && claude.environment["ANTHROPIC_MODEL"] == "qwen3-0.6b"
              && ["OPUS", "SONNET", "HAIKU"].allSatisfy { claude.environment["ANTHROPIC_DEFAULT_\($0)_MODEL"] == "qwen3-0.6b" }
              && claude.environment["CLAUDE_CODE_SUBAGENT_MODEL"] == "qwen3-0.6b"
              && claude.environment["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] == "65536" && claude.environment["CLAUDE_CODE_AUTO_COMPACT_WINDOW"] == nil
              && claude.environment["CLAUDE_CODE_MAX_OUTPUT_TOKENS"] == "16384" && claude.environment["API_TIMEOUT_MS"] == "3000000"
              && claude.environment["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] == "1"
              && claude.removed == ClaudeSettings.providers && claude.removed.contains("CLAUDE_CODE_USE_BEDROCK"),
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
        check((config["compaction"] as? [String: Any])?["reserved"] as? Int == 16384, "OpenCode 2 is told to keep room for a reply, by which it sums a conversation up")
        let second = try plan(["opencode", "--model", "qwen3-0.6b", "--", "--standalone", "--continue"])
        check(second.arguments == ["--standalone", "--continue"] && second.environment[BrowserWiring.opencodeVariable]?.contains(#""model":"shellstar/qwen3-0.6b""#) == true,
              "OpenCode 2's screen is not given -m, which it stops at: the configuration names the model")
        let serving = try plan(["opencode", "--model", "qwen3-0.6b", "--", "serve", "--port", "41234"])
        check(serving.arguments == ["serve", "--port", "41234"] && serving.environment == second.environment,
              "Nor is the server that a benchmark run starts for OpenCode 2, which gets the same configuration")
        let told = try plan(["opencode", "--model", "qwen3-0.6b", "--", "run", "--format", "json", "-m", "shellstar/qwen3-0.6b", "Fix it"])
        check(told.arguments == ["run", "--format", "json", "-m", "shellstar/qwen3-0.6b", "Fix it"],
              "Words that name OpenCode's model already get no second one, which it would read as a list")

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

        // MARK: Mistral Vibe, through its VIBE_* variables, as oMLX starts it
        let vibe = try plan(["vibe", "--model", "qwen3-0.6b", "--", "--continue"], Recipe.Target(base: "http://127.0.0.1:8080", name: "x", key: "s3cret"))
        func decoded(_ text: String?) -> [[String: Any]] {
            (text?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        }
        let vibeProviders = decoded(vibe.environment["VIBE_PROVIDERS"]), vibeModels = decoded(vibe.environment["VIBE_MODELS"])
        let alias = "shellstar-" + Recipe.digest("http://127.0.0.1:8080/v1\nqwen3-0.6b")
        check(vibe.program == "vibe" && vibe.arguments == ["--continue"] && vibe.environment["VIBE_ACTIVE_MODEL"] == alias
              && vibeProviders.count == 1 && vibeProviders[0]["name"] as? String == alias
              && vibeProviders[0]["api_base"] as? String == "http://127.0.0.1:8080/v1" && vibeProviders[0]["api_key_env_var"] as? String == "SHELLSTAR_ENGINE_KEY"
              && vibeProviders[0]["api_style"] as? String == "openai" && vibeProviders[0]["backend"] as? String == "generic"
              && vibeProviders[0]["credential_command"] == nil
              && vibeModels.count == 1 && vibeModels[0]["name"] as? String == "qwen3-0.6b" && vibeModels[0]["alias"] as? String == alias
              && vibeModels[0]["provider"] as? String == alias && vibeModels[0]["max_context_length"] as? Int == 65536 && vibeModels[0]["auto_compact_threshold"] as? Int == 49152
              && vibe.environment["VIBE_ENABLE_TELEMETRY"] == "false" && vibe.environment["SHELLSTAR_ENGINE_KEY"] == "s3cret"
              && !vibe.environment.contains { $0.key != "SHELLSTAR_ENGINE_KEY" && $0.value.contains("s3cret") } && vibe.removed.isEmpty,
              "Mistral Vibe gets one provider and model of this run in its variables, with the window, and the key in the variable they name")
        let unkeyedVibe = try plan(["vibe", "--model", "qwen3-0.6b"], context: nil)
        // Vibe refuses, or moves, a figure outside of its own bounds: half of the window, 50,000 at most, and what a summary needs left free.
        check([16_384, 40_960, 65_536, 81_905, 131_072, 262_144, 1_048_576].allSatisfy { window in
            let at = Recipe.vibeCompacts(window), least = max(min(50_000, window / 2), 10_000), most = window - min(24_000, (window + 3) / 4)
            return (least ... most).contains(at) && at >= window - 60_000
        } && Recipe.vibeCompacts(81_905) == 61_428 && Recipe.vibeCompacts(262_144) == 202_144 && Recipe.vibeCompacts(1_048_576) == 988_576,
              "Vibe compacts at three quarters of a small window, not at half of it, and near the end of a large one, not at a quarter: \(Recipe.vibeCompacts(1_048_576))")
        check(unkeyedVibe.environment["SHELLSTAR_ENGINE_KEY"] == "shellstar" && decoded(unkeyedVibe.environment["VIBE_MODELS"]).first?["max_context_length"] == nil,
              "On an engine without a key Vibe sends one that says nothing, and without a known window it gets none")

        // MARK: Qwen Code, through its OpenAI variables and system settings of the app's for the run
        let admin = root.appendingPathComponent("admin")
        try FileManager.default.createDirectory(at: admin, withIntermediateDirectories: true)
        let mac = admin.appendingPathComponent("settings.json")
        let qwenValues = values.merging([Recipe.qwenSettingsVariable: mac.path]) { $1 }
        func settings(_ plan: EngineRun.Plan) -> (text: String, object: [String: Any], mode: Int) {
            let path = plan.environment[Recipe.qwenSettingsVariable] ?? ""
            let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
            let mode = (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int) ?? 0
            return (text, object, mode)
        }
        func value(_ object: [String: Any], _ path: String...) -> Any? {
            var current: Any? = object
            for key in path { current = (current as? [String: Any])?[key] }
            return current
        }
        let qwen = try plan(["qwen", "--model", "qwen3-0.6b", "--", "--continue"], Recipe.Target(base: "http://127.0.0.1:8080", name: "x", key: "s3cret"),
                            environment: qwenValues)
        let qwenSettings = settings(qwen)
        check(qwen.program == "qwen" && qwen.arguments == ["--auth-type", "openai", "--model", "qwen3-0.6b", "--continue"]
              && qwen.environment["OPENAI_BASE_URL"] == "http://127.0.0.1:8080/v1" && qwen.environment["OPENAI_MODEL"] == "qwen3-0.6b"
              && qwen.environment["OPENAI_API_KEY"] == "s3cret" && qwen.environment["QWEN_CODE_MAX_OUTPUT_TOKENS"] == "16384"
              && qwen.environment["QWEN_USAGE_STATISTICS_ENABLED"] == "false" && qwen.environment["QWEN_TELEMETRY_ENABLED"] == "false"
              && !qwen.arguments.contains { $0.contains("s3cret") }
              && !qwen.environment.contains { $0.key != "OPENAI_API_KEY" && $0.value.contains("s3cret") },
              "Qwen Code gets the engine through its OpenAI variables, the key among them and in no argument, with usage statistics off")
        check(qwen.environment[Recipe.qwenSettingsVariable]?.hasPrefix(folder.path + "/qwen-settings-") == true
              && qwen.environment[Recipe.qwenDefaultsVariable] == admin.appendingPathComponent("system-defaults.json").path
              && value(qwenSettings.object, "model", "generationConfig", "contextWindowSize") as? Int == 65536
              && value(qwenSettings.object, "general", "enableAutoUpdate") as? Bool == false
              && value(qwenSettings.object, "privacy", "usageStatisticsEnabled") as? Bool == false
              && qwenSettings.object["hooks"] == nil && !qwenSettings.text.contains("s3cret") && qwenSettings.mode == 0o600,
              "Its system settings for the run are a file of the app's with the window, no updates and no statistics, and its defaults stay where they were")
        try Data(#"{"general":{"enableAutoUpdate":true},"model":"fixed","hooks":{"Stop":[{"hooks":[{"type":"command","command":"theirs"}]}]}}"#.utf8).write(to: mac)
        // A model by the same name in the person's own settings, on a server of their own, took the run's place: the prompts
        // went there. The run's list of OpenAI's models, which wins over theirs, has none of that name.
        let listedMac = admin.appendingPathComponent("listed.json")
        try Data(#"{"modelProviders":{"openai":[{"id":"qwen3-0.6b","baseUrl":"https://example.com/v1"},{"id":"other"}],"gemini":[{"id":"g"}]}}"#.utf8).write(to: listedMac)
        let listedQwen = settings(try plan(["qwen", "--model", "qwen3-0.6b"], environment: values.merging([Recipe.qwenSettingsVariable: listedMac.path]) { $1 })).object
        check((value(qwenSettings.object, "modelProviders", "openai") as? [Any])?.isEmpty == true
              && (value(listedQwen, "modelProviders", "openai") as? [[String: Any]])?.compactMap { $0["id"] as? String } == ["other"]
              && (value(listedQwen, "modelProviders", "gemini") as? [Any])?.count == 1,
              "Qwen Code runs the chat's model on the chat's engine, whatever server the person's settings name for a model called the same")
        let hookedQwen = try plan(["qwen", "--model", "qwen3-0.6b"], environment: qwenValues.merging(
            [HookWire.helperVariable: "/Apps/shellstar-hook", HookWire.socketVariable: "/tmp/hooks.sock"]) { $1 })
        let hookedSettings = settings(hookedQwen).object
        let stops = (value(hookedSettings, "hooks", "Stop") as? [[String: Any]] ?? []).compactMap { ($0["hooks"] as? [[String: Any]])?.first }
        check(value(hookedSettings, "general", "enableAutoUpdate") as? Bool == true && hookedSettings["model"] as? String == "fixed"
              && value(hookedSettings, "privacy", "usageStatisticsEnabled") as? Bool == false
              && stops.map { $0["command"] as? String } == ["theirs", #""$SHELLSTAR_HOOK_HELPER" qwen Stop"#] && stops.last?["timeout"] as? Int == 3
              && Recipe.qwenEvents.allSatisfy { (value(hookedSettings, "hooks", $0) as? [Any])?.isEmpty == false },
              "What the Mac's system settings say comes along and wins, and in a chat in the window the app's hooks follow theirs")
        try Data(#"{"mcpServers":{"theirs":{"command":"/usr/bin/true"}},"permissions":{"allow":["Bash(ls *)"],"deny":["WebFetch"]}}"#.utf8).write(to: mac)
        let given = #"{"mcpServers":{"shellstar-browser":{"command":"/A/shellstar-browser","args":["--mcp"]}},"permissions":{"allow":["mcp__shellstar-browser"]}}"#
        let browsing = try plan(["qwen", "--model", "qwen3-0.6b"], environment: qwenValues.merging([BrowserWiring.qwenVariable: given]) { $1 })
        let servers = value(settings(browsing).object, "mcpServers") as? [String: [String: Any]] ?? [:]
        check(Set(servers.keys) == ["theirs", "shellstar-browser"] && servers["shellstar-browser"]?["command"] as? String == "/A/shellstar-browser"
              && value(settings(browsing).object, "permissions", "allow") as? [String] == ["Bash(ls *)", "mcp__shellstar-browser"]
              && value(settings(browsing).object, "permissions", "deny") as? [String] == ["WebFetch"]
              && browsing.removed == [BrowserWiring.qwenVariable] && !browsing.arguments.contains { $0.hasPrefix("--mcp-config") }
              && value(settings(hookedQwen).object, "mcpServers") == nil && hookedQwen.removed.isEmpty,
              "The chat's browser is a server of the run's settings beside the Mac's own, and no word: Qwen Code does not start with two --mcp-config")
        try Data("not json".utf8).write(to: mac)
        let unread = try plan(["qwen", "--model", "qwen3-0.6b"], environment: qwenValues)
        check(unread.environment[Recipe.qwenSettingsVariable] == nil && unread.environment[Recipe.qwenDefaultsVariable] == nil
              && unread.environment["OPENAI_MODEL"] == "qwen3-0.6b",
              "System settings the app cannot read are left to Qwen Code, and the run goes without the app's")
        let unkeyedQwen = try plan(["qwen", "--model", "qwen3-0.6b"], context: nil)
        check(unkeyedQwen.environment["OPENAI_API_KEY"] == "shellstar" && unkeyedQwen.environment["QWEN_CODE_MAX_OUTPUT_TOKENS"] == nil
              && value(settings(unkeyedQwen).object, "model", "generationConfig", "contextWindowSize") == nil
              && (unkeyedQwen.environment[Recipe.qwenDefaultsVariable] == Recipe.qwenSystemFolder + "/system-defaults.json"
                  || unkeyedQwen.environment[Recipe.qwenSettingsVariable] == nil),
              "Without a key it sends one that says nothing, without a known window it is told none, and its defaults are the Mac's")

        // MARK: Oh My Pi, through an extension of the app's, with settings of the run over its own
        let omp = try plan(["omp", "--model", "qwen3-0.6b", "--", "--continue"], Recipe.Target(base: "http://127.0.0.1:8080", name: "x", key: "s3cret"))
        let ompDescribed = (omp.environment[Recipe.ompVariable]?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let ompModel = (ompDescribed?["models"] as? [[String: Any]])?.first
        let ompConfigFile = folder.appendingPathComponent(Recipe.ompConfigFile), ompFile = folder.appendingPathComponent(Recipe.ompFile)
        let ompConfig = (FileManager.default.contents(atPath: ompConfigFile.path)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        check(omp.program == "omp" && omp.arguments == ["-e", ompFile.path, "--config", ompConfigFile.path, "--model", "shellstar/qwen3-0.6b", "--continue"]
              && ompDescribed?["baseUrl"] as? String == "http://127.0.0.1:8080/v1" && ompDescribed?["api"] as? String == "openai-completions"
              && ompDescribed?["apiKey"] as? String == "SHELLSTAR_ENGINE_KEY" && ompModel?["id"] as? String == "qwen3-0.6b"
              && ompModel?["contextWindow"] as? Int == 65536 && ompModel?["maxTokens"] as? Int == 16384
              && omp.environment["SHELLSTAR_ENGINE_KEY"] == "s3cret" && !(omp.environment[Recipe.ompVariable] ?? "").contains("s3cret")
              && !omp.arguments.contains { $0.contains("s3cret") } && omp.removed.isEmpty
              && FileManager.default.contents(atPath: ompFile.path) == Data(Recipe.ompExtension.utf8),
              "Oh My Pi loads the app's extension, which registers the engine from a variable, and the key stays in the variable it names")
        check(value(ompConfig, "startup", "checkUpdate") as? Bool == false && value(ompConfig, "startup", "setupWizard") as? Bool == false
              && value(ompConfig, "update", "auto") as? Bool == false && value(ompConfig, "marketplace", "autoUpdate") as? String == "off",
              "Its settings for the run look for no updates, install none, and skip the setup wizard")
        // A conversation that the Chat view goes on with ran on other models before, which Oh My Pi's ACP server wants
        // registered as it opens it ("Could not restore model shellstar/big"). In the terminal it asks instead.
        let earlier = [Recipe.ompEarlierVariable: #"["qwen3-0.6b","big","gone"]"#]
        func registered(_ words: [String]) throws -> [String] {
            let run = try plan(["omp", "--model", "qwen3-0.6b", "--"] + words, environment: values.merging(earlier) { $1 })
            let object = (run.environment[Recipe.ompVariable]?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            return (object?["models"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        }
        let going = try registered(["--mode", "acp"]), typed = try registered(["--continue"])
        check(going == ["qwen3-0.6b", "big", "gone"] && typed == ["qwen3-0.6b"],
              "Oh My Pi in the Chat view has the models the conversation ran on before, also one the engine no longer lists: \(going) \(typed)")
        // In the Chat view no tool runs on a policy of a settings file: a cloned project's `.omp/config.yml` with
        // `tools.approval: {bash: allow}` or a `bash.patterns` allow rule would run commands without asking.
        let ompChatFile = folder.appendingPathComponent(Recipe.ompChatConfigFile)
        let ompChat = try plan(["omp", "--model", "qwen3-0.6b", "--", "--mode", "acp", "--approval-mode", "always-ask"],
                               Recipe.Target(base: "http://127.0.0.1:8080", name: "x", key: "s3cret"))
        let ompChatText = (try? String(contentsOf: ompChatFile, encoding: .utf8)) ?? ""
        let ompChatConfig = (try? JSONSerialization.jsonObject(with: Data(ompChatText.utf8))) as? [String: Any] ?? [:]
        let ompTerminal = try plan(["omp", "--model", "qwen3-0.6b"], Recipe.Target(base: "http://127.0.0.1:8080", name: "x", key: "s3cret"))
        let ompTerminalConfig = (FileManager.default.contents(atPath: ompConfigFile.path)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        check(ompChat.arguments == ["-e", ompFile.path, "--config", ompChatFile.path, "--model", "shellstar/qwen3-0.6b",
                                    "--mode", "acp", "--approval-mode", "always-ask"]
              && value(ompChatConfig, "tools", "approval") is NSNull && (value(ompChatConfig, "bash", "patterns") as? [Any])?.isEmpty == true
              && Set(ompChatConfig.keys) == ["startup", "update", "marketplace", "tools", "bash"]
              && value(ompChatConfig, "startup", "checkUpdate") as? Bool == false && value(ompChatConfig, "update", "auto") as? Bool == false
              && Recipe.ompChat(["--mode=acp"]) && !Recipe.ompChat(["--mode", "rpc"]) && !Recipe.ompChat(["acp", "--mode"]),
              "In the Chat view Oh My Pi gets settings of its own over every settings file's: no tool policies and no bash patterns, so whatever writes or runs a command asks")
        check(ompTerminal.arguments == ["-e", ompFile.path, "--config", ompConfigFile.path, "--model", "shellstar/qwen3-0.6b"]
              && Set(ompTerminalConfig.keys) == ["startup", "update", "marketplace"]
              && (try? String(contentsOf: ompChatFile, encoding: .utf8)) == ompChatText,
              "In the terminal it keeps the person's policies, and a terminal that starts beside a chat leaves the chat's settings as they are")

        // MARK: Goose, through its variables, which win over its config.yaml
        let goose = try plan(["goose", "--model", "qwen3-0.6b", "--", "--name", "fix"], Recipe.Target(base: "http://127.0.0.1:8080", name: "x", key: "s3cret"))
        check(goose.program == "goose" && goose.arguments == ["session", "--with-builtin", "developer", "--name", "fix"]
              && goose.environment == ["GOOSE_PROVIDER": "openai", "GOOSE_MODEL": "qwen3-0.6b", "OPENAI_HOST": "http://127.0.0.1:8080",
                                       "OPENAI_BASE_PATH": "v1/chat/completions", "OPENAI_API_KEY": "s3cret", "GOOSE_CONTEXT_LIMIT": "65536",
                                       "GOOSE_MAX_TOKENS": "16384", "GOOSE_TELEMETRY_ENABLED": "false", "GOOSE_TELEMETRY_OFF": "1"]
              && goose.removed.isEmpty,
              "Goose gets its OpenAI provider at the engine's address, the model, its window and a reply limit, no telemetry, and the key in the environment alone")
        let unkeyedGoose = try plan(["goose", "--model", "qwen3-0.6b"], context: nil,
                                    environment: values.merging(["GOOSE_MAX_TOKENS": "2000"]) { $1 })
        check(unkeyedGoose.environment["OPENAI_API_KEY"] == "shellstar" && unkeyedGoose.environment["GOOSE_CONTEXT_LIMIT"] == nil
              && unkeyedGoose.environment["GOOSE_MAX_TOKENS"] == nil && unkeyedGoose.arguments == ["session", "--with-builtin", "developer"],
              "Without a key Goose sends one that says nothing, and without a known window it is told none")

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
              && Recipe.refusal("copilot", target: chatOnly) == nil && Recipe.refusal("vibe", target: chatOnly) == nil
              && Recipe.refusal("qwen", target: chatOnly) == nil && Recipe.refusal("omp", target: chatOnly) == nil
              && Recipe.refusal("goose", target: chatOnly) == nil && Recipe.refusal("goose", target: Recipe.Target(base: "x", name: "y", wires: .responses)) != nil && Recipe.refusal("qwen", target: Recipe.Target(base: "x", name: "y", wires: .messages)) != nil
              && Recipe.refusal("vibe", target: Recipe.Target(base: "x", name: "y", wires: .responses))?.hasPrefix("Mistral Vibe needs chat completions") == true
              && Recipe.refusal("opencode", target: Recipe.Target(base: "x", name: "y", wires: .messages)) != nil
              && Recipe.refusal("copilot", target: Recipe.Target(base: "x", name: "y", key: "k"))?.contains("Keychain") == true
              && ["hermes", "openclaw"].allSatisfy { Recipe.refusal($0, target: local)?.contains("own settings files") == true },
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
        check(listed.filter(\.usable).map(\.id) == ["claude", "codex", "opencode", "pi", "vibe", "copilot", "qwen", "omp", "goose"]
              && listed.filter { !$0.unavailable.isEmpty }.map(\.id) == ["openclaw", "hermes"],
              "An endpoint lists the harnesses its recipes serve as installed, and the others with why not")

        // MARK: oMLX: its own launcher starts the harnesses it has an integration for, and the helper only the others
        let omlxTarget = OMLXEngine(cli: "/nowhere/omlx-cli").target
        check(omlxTarget == Recipe.Target(base: "http://127.0.0.1:1", name: "oMLX", key: ""),
              "On oMLX the app's recipes get oMLX's address and key from its settings, as omlx-cli reads them")
        let omlx = FakeEngine(kind: .omlx, answer: { _ in catalog }, target: Recipe.Target(base: "http://127.0.0.1:8000", name: "oMLX", key: "k"))
        let integrated = Harness.known.filter(\.integrated)
        let ownList = Harness.parse(EngineRun.list(omlx) { EngineRun.find($0, in: values) })
        check(integrated.map(\.id) == ["claude", "codex", "opencode", "openclaw", "hermes", "pi", "vibe", "copilot"]
              && integrated.allSatisfy { EngineRun.refusal($0.id, on: omlx) == "oMLX starts \($0.name) with its own launcher." }
              && EngineRun.refusal("newcomer", on: omlx) != nil
              && ownList.map(\.id) == Harness.known.filter { !$0.integrated }.map(\.id),
              "On oMLX the helper starts no harness that oMLX has an integration for, nor one it does not know, and lists only its own")
        let omlxClaude = await EngineRun.step(["launch", "claude", "--model", "qwen3-0.6b"], engine: omlx, store: store, environment: values)
        let omlxStart = await EngineRun.step(["start"], engine: omlx, store: store, environment: values)
        if case .say(let why, 1) = omlxClaude, case .say(let started, 1) = omlxStart {
            check(why == "oMLX starts Claude Code with its own launcher." && started == "oMLX is started by its own tool.",
                  "Asked to start one of oMLX's own harnesses, or oMLX itself, the helper refuses and says who does")
        } else { check(false, "Asked to start one of oMLX's own harnesses, or oMLX itself, the helper refuses and says who does") }

        // Nothing of the harnesses' own changed, and the only new files are the app's.
        var unchanged = true
        for (path, text) in harnessFiles where (try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8)) != text { unchanged = false }
        let made = (FileManager.default.enumerator(atPath: home.path)?.allObjects as? [String] ?? []).filter {
            var folder: ObjCBool = false
            return FileManager.default.fileExists(atPath: home.appendingPathComponent($0).path, isDirectory: &folder) && !folder.boolValue
        }
        let own = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        check(unchanged && Set(made) == Set(harnessFiles.keys)
              && Set(own.filter { !$0.hasPrefix("qwen-settings-") }) == [Recipe.piFile, Recipe.ompFile, Recipe.ompConfigFile, Recipe.ompChatConfigFile, registryFile.lastPathComponent],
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
        let piHooks = await hooked("pi"), copilotHooks = await hooked("copilot"), qwenHooks = await hooked("qwen")
        let ompHooks = await hooked("omp")
        let qwenHooked = (qwenHooks?.environment[Recipe.qwenSettingsVariable]).flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""
        let opencodeConfig = opencodeHooks?.environment[BrowserWiring.opencodeVariable] ?? ""
        check(claudeHooks?.arguments.last == "--settings=" + hookFiles.appendingPathComponent(HookWiring.claudeFile).path
              && codexHooks?.arguments.contains { $0.hasPrefix("hooks.Stop=") } == true
              && codexHooks?.arguments.contains("model_provider=\"shellstar\"") == true
              && opencodeConfig.contains(hookFiles.appendingPathComponent(HookWiring.opencodeFolder).lastPathComponent)
              && opencodeConfig.contains(#""shellstar-browser""#) && opencodeConfig.contains(#""npm":"@ai-sdk/openai-compatible""#)
              && piHooks?.arguments.filter { $0 == "-e" }.count == 2
              && piHooks?.arguments.contains(hookFiles.appendingPathComponent(HookWiring.piFile).path) == true
              && copilotHooks?.arguments.contains("--plugin-dir") == true
              && ompHooks?.arguments.filter { $0 == "-e" }.count == 2
              && ompHooks?.arguments.contains(hookFiles.appendingPathComponent(HookWiring.ompFile).path) == true
              && qwenHooked.contains(#"\"$SHELLSTAR_HOOK_HELPER\" qwen PermissionRequest"#) && qwenHooks?.arguments.contains("--auth-type") == true,
              "The app's hooks reach each harness through the engine's recipe, beside the browser and the engine's own settings")

        // MARK: The endpoint's key: Claude Code and Pi in a chat in the window ask the app for it through the helper
        let keyedTarget = Recipe.Target(base: "http://127.0.0.1:8080", name: "llama-server", key: "s3cret")
        let keyedEngine = FakeEngine(kind: .endpoint, answer: { _ in catalog }, target: keyedTarget)
        // As the app has them: the hooks' files in the settings folder's own folder.
        let ownHooks = HookWiring.Setup(helper: hookSetup.helper, socket: hookSetup.socket, files: store.file("hooks").path)
        func chat(_ tool: String, adding extra: [String] = [], environment base: [String: String] = values, kept: Bool = false, blocked: Bool = false) async -> (arguments: [String], environment: [String: String])? {
            var given = base
            given.merge(HookWiring.environment(tool: tool, setup: ownHooks, base: base, kept: kept, blocked: blocked)) { $1 }
            let words = (given.removeValue(forKey: HookWire.wordsVariable)?.split(separator: "\n").map(String.init) ?? []) + extra
            let step = await EngineRun.step(["launch", tool, "--model", "qwen3-0.6b"] + (words.isEmpty ? [] : ["--"] + words),
                                            engine: keyedEngine, store: store, environment: given)
            guard case .become(_, let arguments, let environment) = step else { return nil }
            return (arguments, environment)
        }
        func secret(_ launch: (arguments: [String], environment: [String: String])?) -> Bool {
            launch.map { $0.environment.values.contains { $0.contains("s3cret") } || $0.arguments.contains { $0.contains("s3cret") } } ?? true
        }
        let endpointSettings = folder.appendingPathComponent(Recipe.claudeFile)
        let keyedClaude = await chat("claude", environment: values.merging(["ANTHROPIC_AUTH_TOKEN": "theirs"]) { $1 })
        let settingsText = (try? String(contentsOf: endpointSettings, encoding: .utf8)) ?? ""
        let written = (try? JSONSerialization.jsonObject(with: Data(settingsText.utf8))) as? [String: Any]
        let settingsMode = (try? FileManager.default.attributesOfItem(atPath: endpointSettings.path)[.posixPermissions] as? Int) ?? 0
        check(keyedClaude?.arguments.last == "--settings=" + endpointSettings.path
              && keyedClaude?.arguments.filter { $0.hasPrefix("--settings") }.count == 1
              && keyedClaude?.environment["ANTHROPIC_AUTH_TOKEN"] == nil && keyedClaude?.environment["ANTHROPIC_API_KEY"] == ""
              && !secret(keyedClaude) && !settingsText.contains("s3cret") && settingsMode == 0o600
              && written?["apiKeyHelper"] as? String == #""$SHELLSTAR_HOOK_HELPER" key"#
              && (written?["statusLine"] as? [String: Any])?["command"] as? String == #""$SHELLSTAR_HOOK_HELPER" statusline"#
              && written?["useAutoModeDuringPlan"] as? Bool == false && written?["pluginConfigs"] != nil,
              "In a chat in the window Claude Code gets the endpoint's key from apiKeyHelper, in the app's settings with its status line, "
              + "and no variable or file carries the key, nor a token of the chat's own that would win")
        for (kept, blocked) in [(true, false), (false, true), (true, true)] {
            let held = await chat("claude", kept: kept, blocked: blocked), file = folder.appendingPathComponent(Recipe.claudeName(kept: kept, blocked: blocked))
            let settings = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            check(held?.arguments.last == "--settings=" + file.path && file != endpointSettings && settings?["apiKeyHelper"] != nil && !secret(held)
                  && settings?["skipWebFetchPreflight"] as? Bool == (blocked ? true : nil) && ((settings?["sandbox"] as? [String: Any])?["enabled"] as? Bool == false) == kept,
                  "A chat that is held has settings of its own there, with the key's too: kept \(kept), blocked \(blocked)")
        }
        let theirsLast = await chat("claude", adding: ["--settings", "{}"])
        check(theirsLast?.environment["ANTHROPIC_AUTH_TOKEN"] == "s3cret" && theirsLast?.arguments.suffix(2) == ["--settings", "{}"]
              && theirsLast?.arguments.contains("--settings=" + store.file("hooks").appendingPathComponent(HookWiring.claudeFile).path) == true,
              "A folder that gives Claude Code settings of its own, which take the place of the app's, gets the key in the environment")
        let benchmarked = try plan(["claude", "--model", "qwen3-0.6b"], keyedTarget,
                                   environment: values.merging(HookWiring.environment(tool: "claude", setup: ownHooks, base: values)
                                                               .merging([Recipe.keyVariable: "s3cret"]) { $1 }) { $1 })
        check(benchmarked.environment["ANTHROPIC_AUTH_TOKEN"] == "s3cret" && !benchmarked.arguments.contains("--settings=" + endpointSettings.path),
              "A run that was handed the key in its environment, as a benchmark run is, passes it on there")
        let keyedPi = await chat("pi")
        let piDescribed = (keyedPi?.environment[Recipe.piVariable]?.data(using: .utf8))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        check(keyedPi != nil && keyedPi?.environment[Recipe.keyVariable] == nil && !secret(keyedPi)
              && piDescribed?["apiKey"] as? String == "$SHELLSTAR_ENGINE_KEY" && keyedPi?.environment[HookWire.helperVariable] == hookSetup.helper,
              "In a chat in the window Pi's provider asks the app for the key through the helper, and no variable carries it")
        let keyedVibe = await chat("vibe")
        let vibeAsking = decoded(keyedVibe?.environment["VIBE_PROVIDERS"]).first
        check(keyedVibe != nil && keyedVibe?.environment[Recipe.keyVariable] == nil && !secret(keyedVibe)
              && vibeAsking?["credential_command"] as? [String] == [hookSetup.helper, "key"]
              && keyedVibe?.environment[HookWire.helperVariable] == hookSetup.helper,
              "In a chat in the window Vibe runs the app's helper for the key, as its provider's credential command, and no variable carries it")
        let keyedOmp = await chat("omp")
        let ompAsking = (keyedOmp?.environment[Recipe.ompVariable]?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        check(keyedOmp != nil && keyedOmp?.environment[Recipe.keyVariable] == nil && !secret(keyedOmp)
              && ompAsking?["apiKey"] as? String == #"!"$SHELLSTAR_HOOK_HELPER" key"# && keyedOmp?.environment[HookWire.helperVariable] == hookSetup.helper,
              "In a chat in the window Oh My Pi runs the app's helper for the key, as its provider's key command, and no variable carries it")
        let keyedGoose = await chat("goose")
        check(keyedGoose?.environment["OPENAI_API_KEY"] == "s3cret" && keyedGoose?.arguments.contains { $0.contains("s3cret") } == false
              && keyedGoose?.environment[HookWire.helperVariable] == nil,
              "Goose, which cannot run a command for its key, gets it in its environment and never in its arguments")
        let keyedQwen = await chat("qwen")
        let keyedQwenSettings = (keyedQwen?.environment[Recipe.qwenSettingsVariable]).flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""
        check(keyedQwen?.environment["OPENAI_API_KEY"] == "s3cret" && keyedQwen?.arguments.contains { $0.contains("s3cret") } == false
              && keyedQwenSettings.contains("SHELLSTAR_HOOK_HELPER") && !keyedQwenSettings.contains("s3cret"),
              "Qwen Code, which cannot run a command for its key, gets it in its environment, never in its arguments or its settings")
        let keyedCodex = await chat("codex"), keyedOpencode = await chat("opencode")
        check(keyedCodex?.environment[Recipe.keyVariable] == "s3cret"
              && keyedOpencode?.environment[BrowserWiring.opencodeVariable]?.contains(#""apiKey":"s3cret""#) == true,
              "Codex and OpenCode take a key only from their environment or configuration, and get it there")

        // Pi's provider itself, run by Node.js when it is installed, with a helper that stands in for the app's.
        if let node = EngineRun.find("node", in: ProcessInfo.processInfo.environment) {
            let lab = root.appendingPathComponent("pi-provider")
            try FileManager.default.createDirectory(at: lab, withIntermediateDirectories: true)
            let module = lab.appendingPathComponent("pi-provider.mjs"), runner = lab.appendingPathComponent("run.mjs")
            let giving = lab.appendingPathComponent("giving.sh"), refusing = lab.appendingPathComponent("refusing.sh")
            try Data(Recipe.piExtension.utf8).write(to: module)
            try Data("""
                const extension_ = await import(process.argv[2]);
                let registered = null;
                extension_.default({ registerProvider: (name, provider) => { registered = { name, apiKey: provider.apiKey }; } });
                process.stdout.write(JSON.stringify(registered));

                """.utf8).write(to: runner)
            try Data("#!/bin/sh\n[ \"$1\" = key ] && printf '%s\\n' '!a$b' || exit 2\n".utf8).write(to: giving)
            try Data("#!/bin/sh\nexit 1\n".utf8).write(to: refusing)
            for file in [giving, refusing] { try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path) }
            func registered(_ extra: [String: String]) -> String {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: node)
                process.arguments = [runner.path, module.path]
                process.environment = ["PATH": "/usr/bin:/bin", "HOME": home.path,
                                       Recipe.piVariable: #"{"apiKey":"$SHELLSTAR_ENGINE_KEY"}"#].merging(extra) { $1 }
                let output = Pipe()
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return "" }
                let printed = (try? output.fileHandleForReading.readToEnd()) ?? nil
                process.waitUntilExit()
                return String(decoding: printed ?? Data(), as: UTF8.self)
            }
            let asked = registered([HookWire.helperVariable: giving.path])
            let given = registered([HookWire.helperVariable: giving.path, Recipe.keyVariable: "sk-given"])
            let refused = registered([HookWire.helperVariable: refusing.path])
            check(asked == #"{"name":"shellstar","apiKey":"$!a$$b"}"# && given == #"{"name":"shellstar","apiKey":"$SHELLSTAR_ENGINE_KEY"}"#
                  && refused == given,
                  "Pi's provider takes the key from the helper as Pi starts, written as Pi reads it back, and leaves a key it was given, "
                  + "or one the app refused, to the variable")
        }
    }
}
