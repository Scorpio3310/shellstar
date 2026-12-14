import Foundation

/// How the app itself sets a harness up for an engine that has no launcher of its own for it, or one that
/// would change the person's own settings of that harness. Every recipe works through the harness's
/// environment and arguments, and through files in the app's own folder: none writes a file of the
/// harness's, and none holds the engine's key, which only the environment of the chat carries.
enum Recipe {
    /// The ways of asking an engine for a reply that the harnesses use.
    struct Wires: OptionSet, Sendable, Hashable {
        let rawValue: Int
        /// Anthropic's Messages API, `/v1/messages`: Claude Code.
        static let messages = Wires(rawValue: 1 << 0)
        /// OpenAI's Responses API, `/v1/responses`: Codex, which takes no other.
        static let responses = Wires(rawValue: 1 << 1)
        /// OpenAI's chat completions, `/v1/chat/completions`: OpenCode, Pi and Copilot CLI.
        static let chat = Wires(rawValue: 1 << 2)
        static let all: Wires = [.messages, .responses, .chat]
        /// As the settings folder keeps them.
        var names: [String] {
            [(Wires.messages, "messages"), (.responses, "responses"), (.chat, "chat")].filter { contains($0.0) }.map(\.1)
        }
    }

    /// What an engine offers a harness.
    struct Target: Equatable, Sendable {
        /// Its address without `/v1`: `http://127.0.0.1:11434`.
        var base: String
        /// What the harness shows the engine as.
        var name: String
        /// The ways it answers.
        var wires: Wires = .all
        /// The key it asks for. Empty when it asks for none.
        var key = ""
        var openAI: String { base + "/v1" }
    }

    /// The name of the provider each harness is told about.
    static let provider = "shellstar"
    /// The variable that carries the key to a harness that reads it by the variable's name.
    static let keyVariable = "SHELLSTAR_ENGINE_KEY"
    /// What a harness that must send some key sends to an engine that asks for none.
    static let noKey = "shellstar"
    /// Pi's extension, in the app's folder: it registers the provider that `piVariable` describes.
    static let piFile = "pi-provider.js", piVariable = "SHELLSTAR_PI_PROVIDER"
    static let piExtension = """
        // Shellstar's provider for one Pi run: the engine the chat was started on, as SHELLSTAR_PI_PROVIDER describes it.
        // Nothing is written to Pi's own settings.
        export default function (pi) {
          const provider = JSON.parse(process.env.\(piVariable) || "null");
          if (provider) pi.registerProvider("\(provider)", provider);
        }

        """

    /// The harnesses a recipe can start, given what the engine answers, or why not. The reason goes in a line of
    /// `launch list` that ends in a bracket, so it has none of its own.
    static func refusal(_ tool: String, target: Target) -> String? {
        let name = Harness.named(tool).name
        switch tool {
        case "claude":
            return target.wires.contains(.messages) ? nil
                : "\(name) needs Anthropic's Messages API at /v1/messages, which \(target.name) does not answer."
        case "codex":
            return target.wires.contains(.responses) ? nil
                : "\(name) needs OpenAI's Responses API at /v1/responses, which \(target.name) does not answer."
        case "opencode", "pi":
            return target.wires.contains(.chat) ? nil
                : "\(name) needs chat completions at /v1/chat/completions, which \(target.name) does not answer."
        case "copilot":
            if !target.key.isEmpty {
                return "\(name) reads a provider's key only from its own file, and \(appName) keeps the key in the Keychain alone."
            }
            return target.wires.isDisjoint(with: [.chat, .responses]) ? "\(name) needs chat completions or OpenAI's Responses API." : nil
        default:
            return "\(name) can be set up only by changing its own settings files, which \(appName) leaves alone."
        }
    }

    /// The plan for a harness that `refusal` lets through. `context` is the model's context window,
    /// `models` every model the engine lists with its window, and `folder` the app's own folder.
    static func plan(_ launch: EngineRun.Launch, target: Target, context: Int?, models: [(id: String, limit: Int?)],
                     folder: URL, environment: [String: String]) throws -> EngineRun.Plan {
        let model = launch.model
        let key = target.key.isEmpty ? noKey : target.key
        switch launch.tool {
        case "claude":
            return claude(launch, target: target, context: context, environment: environment)
        case "codex":
            // Codex's provider for this run only, by `-c`: its own config.toml stays as it is.
            var arguments = ["-c", "model_provider=" + toml(provider),
                             "-c", "model_providers.\(provider).name=" + toml(target.name),
                             "-c", "model_providers.\(provider).base_url=" + toml(target.openAI),
                             "-c", "model_providers.\(provider).wire_api=" + toml("responses"),
                             "-c", "model_providers.\(provider).env_key=" + toml(keyVariable)]
            if let context { arguments += ["-c", "model_context_window=\(context)"] }
            arguments += ["-m", model] + launch.words
            return EngineRun.Plan(program: "codex", arguments: arguments, environment: [keyVariable: key])
        case "opencode":
            // OpenCode reads a configuration of this run from the variable, over its own files. The chat may
            // have one already, with the app's browser in it, so the provider is added to that.
            var config = (environment[BrowserWiring.opencodeVariable].flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
            var providers = config["provider"] as? [String: Any] ?? [:]
            var entry: [String: Any] = ["name": model, "tool_call": true]
            if let context { entry["limit"] = ["context": context, "output": EngineRun.output(context)] }
            providers[provider] = ["npm": "@ai-sdk/openai-compatible", "name": target.name,
                                   "options": ["baseURL": target.openAI, "apiKey": key], "models": [model: entry]] as [String: Any]
            config["provider"] = providers
            config["model"] = provider + "/" + model
            let data = try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys, .withoutEscapingSlashes])
            return EngineRun.Plan(program: "opencode", arguments: ["-m", provider + "/" + model] + launch.words,
                                  environment: [BrowserWiring.opencodeVariable: String(decoding: data, as: UTF8.self)])
        case "pi":
            // Pi learns of a provider from its own models.json or from an extension. The extension is the app's,
            // and what it registers comes in a variable, so Pi's own files stay as they are.
            let file = folder.appendingPathComponent(piFile)
            try write(Data(piExtension.utf8), to: file)
            var entry: [String: Any] = ["id": model, "name": model, "reasoning": false, "input": ["text"],
                                        "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0]]
            if let context { entry["contextWindow"] = context; entry["maxTokens"] = EngineRun.output(context) }
            let described: [String: Any] = ["name": target.name, "baseUrl": target.openAI, "api": "openai-completions",
                                            "apiKey": "$" + keyVariable, "models": [entry]]
            let data = try JSONSerialization.data(withJSONObject: described, options: [.sortedKeys, .withoutEscapingSlashes])
            return EngineRun.Plan(program: "pi", arguments: ["-e", file.path, "--model", provider + "/" + model] + launch.words,
                                  environment: [piVariable: String(decoding: data, as: UTF8.self), keyVariable: key])
        case "copilot":
            // Copilot CLI reads its providers from the file the variable names, in place of its own providers.json.
            // The file is the app's, one for each engine's address, and lists every model with its window.
            var entries: [[String: Any]] = []
            for item in models {
                var entry: [String: Any] = ["id": item.id, "provider": provider, "capabilities": ["supports": ["vision": false]]]
                if let limit = item.limit {
                    entry["maxPromptTokens"] = limit
                    entry["maxContextWindowTokens"] = limit
                    entry["maxOutputTokens"] = EngineRun.output(limit)
                }
                entries.append(entry)
            }
            let wire = target.wires.contains(.responses) ? "responses" : "completions"
            let registry: [String: Any] = ["providers": [["name": provider, "type": "openai", "baseUrl": target.openAI, "wireApi": wire]],
                                           "models": entries]
            let data = try JSONSerialization.data(withJSONObject: registry, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            let file = folder.appendingPathComponent("copilot-providers-\(digest(target.base)).json")
            try write(data, to: file)
            // Its older variables would name another provider, and a model of its own another model.
            let removed = environment.keys.filter { $0.hasPrefix("COPILOT_PROVIDER_") || $0 == "COPILOT_MODEL" }.sorted()
            return EngineRun.Plan(program: "copilot", arguments: ["--model", provider + "/" + model] + launch.words,
                                  environment: ["COPILOT_PROVIDERS_CONFIG": file.path], removed: removed)
        default:
            throw EngineRun.Refusal(refusal(launch.tool, target: target) ?? "\(launch.tool) can't be set up for \(target.name).")
        }
    }

    /// Claude Code through its environment alone, as oMLX sets it up, with every tier on the chosen model unless
    /// the launch names others, and with a reply limit that the context window has room for.
    static func claude(_ launch: EngineRun.Launch, target: Target, context: Int?, environment: [String: String]) -> EngineRun.Plan {
        let model = launch.model
        var tiers: [String: String] = [:], crossSession = false
        var index = 0
        while index < launch.options.count {
            let word = launch.options[index]
            if ["--opus", "--sonnet", "--haiku"].contains(word), index + 1 < launch.options.count {
                tiers[String(word.dropFirst(2))] = launch.options[index + 1]
                index += 2
                continue
            }
            if word == "--cross-session" { crossSession = true }
            index += 1
        }
        var values = ["ANTHROPIC_BASE_URL": target.base, "ANTHROPIC_AUTH_TOKEN": target.key.isEmpty ? noKey : target.key,
                      "ANTHROPIC_API_KEY": "", "ANTHROPIC_MODEL": model,
                      "ANTHROPIC_DEFAULT_OPUS_MODEL": tiers["opus"] ?? model, "ANTHROPIC_DEFAULT_SONNET_MODEL": tiers["sonnet"] ?? model,
                      "ANTHROPIC_DEFAULT_HAIKU_MODEL": tiers["haiku"] ?? model,
                      "CLAUDE_CODE_SUBAGENT_MODEL": tiers["haiku"] ?? tiers["sonnet"] ?? tiers["opus"] ?? model,
                      "CLAUDE_CODE_ATTRIBUTION_HEADER": "0", "CLAUDE_CODE_AUTO_MODE_SERVER": "0",
                      // A local model may take minutes to load and to read a long prompt.
                      "API_TIMEOUT_MS": "3000000"]
        if crossSession {
            // Messages between sessions need the traffic the switch below turns off: only the rest goes.
            for name in ["DISABLE_AUTOUPDATER", "DISABLE_ERROR_REPORTING", "DISABLE_FEEDBACK_COMMAND",
                         "CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY"] { values[name] = "1" }
        } else {
            values["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
        }
        if let context {
            values["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] = String(context)
            // Claude Code warns at its start about a window outside these.
            if (100_000 ... 1_000_000).contains(context) { values["CLAUDE_CODE_AUTO_COMPACT_WINDOW"] = String(context) }
            if (environment["CLAUDE_CODE_MAX_OUTPUT_TOKENS"] ?? "").isEmpty {
                values["CLAUDE_CODE_MAX_OUTPUT_TOKENS"] = String(EngineRun.output(context))
            }
        }
        var words = launch.words
        // As oMLX starts it: a plan's classifier would wait longer for a local model than it may, and a language
        // server that joins mid-chat changes the tools at the head of the prompt, which is then read again.
        if !words.contains(where: { $0 == "--settings" || $0.hasPrefix("--settings=") }) {
            words = ["--settings", #"{"useAutoModeDuringPlan":false}"#] + words
        }
        if !words.contains(where: { $0 == "--disallowedTools" || $0 == "--disallowed-tools" }) {
            words = ["--disallowedTools", "LSP"] + words
        }
        // A cloud provider chosen in the chat's environment would win over the address.
        return EngineRun.Plan(program: "claude", arguments: words, environment: values,
                              removed: ["CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"])
    }

    /// A TOML basic string. JSON's escapes are TOML's for these characters, but a slash stays as it is.
    static func toml(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\t": result += "\\t"
            case "\r": result += "\\r"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7f { result += String(format: "\\u%04X", scalar.value) }
                else { result.unicodeScalars.append(scalar) }
            }
        }
        return result + "\""
    }

    /// Twelve hex digits that tell one address from another in a file's name.
    static func digest(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(String(hash, radix: 16).suffix(12))
    }

    /// Writes a file of the app's own, readable by its owner alone, whole or not at all.
    static func write(_ data: Data, to file: URL) throws {
        if (try? Data(contentsOf: file)) == data { return }
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporary = file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).\(getpid())")
        guard fm.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        _ = try fm.replaceItemAt(file, withItemAt: temporary)
    }
}
