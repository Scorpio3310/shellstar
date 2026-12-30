import CryptoKit
import Foundation

/// How the app itself sets a harness up for an engine that has no launcher of its own for it, or one that
/// would change the person's own settings of that harness. Every recipe works through the harness's
/// environment and arguments, and through files in the app's own folder: none writes a file of the
/// harness's, and none holds the engine's key. In a chat in the window a harness that can run a command for its key
/// asks the app for it through its helper (see `asks`); the other harnesses, and a benchmark run, get it in their
/// environment. Never in their arguments, which any program of the account can read. Copilot CLI reads a key only
/// from its providers file: a benchmark run's, which holds the run's token, is in the run's own folder.
enum Recipe {
    /// The ways of asking an engine for a reply that the harnesses use.
    struct Wires: OptionSet, Sendable, Hashable {
        let rawValue: Int
        /// Anthropic's Messages API, `/v1/messages`: Claude Code.
        static let messages = Wires(rawValue: 1 << 0)
        /// OpenAI's Responses API, `/v1/responses`: Codex, which takes no other.
        static let responses = Wires(rawValue: 1 << 1)
        /// OpenAI's chat completions, `/v1/chat/completions`: OpenCode, Pi, Oh My Pi, Mistral Vibe, Copilot CLI, Qwen Code
        /// and Goose.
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
        /// What the harness calls it, where it keeps that with a conversation.
        var provider = Recipe.provider
        /// The address by which a chat without a door knows it, where this is a door's (`EngineDoor`).
        var known: String?
        /// It has not answered yet: `wires` is empty for that, and says nothing of what it can do.
        var silent = false
        /// Splash: it has one model, whatever another is asked for, and refuses a request that offers the model a tool of the server's own, such as
        /// a search of the web.
        var splash = false
        var openAI: String { base + "/v1" }
    }

    /// The name of the provider each harness is told about.
    static let provider = "shellstar"
    /// The variable that carries the key to a harness that reads it by the variable's name.
    static let keyVariable = "SHELLSTAR_ENGINE_KEY"
    /// What a harness that must send some key sends to an engine that asks for none.
    static let noKey = "shellstar"
    /// Pi's extension, in the app's folder: it registers the provider that `piVariable` describes. The key is in
    /// `keyVariable` when the run was given it; in a chat in the window the extension asks the app for it through
    /// the app's helper, once, as Pi starts. Pi reads `$` and a leading `!` in a key as its own signs, so a key
    /// that has them is written as Pi reads it back.
    static let piFile = "pi-provider.js", piVariable = "SHELLSTAR_PI_PROVIDER"
    static let piExtension = #"""
        // Shellstar's provider for one Pi run: the engine the chat was started on, as SHELLSTAR_PI_PROVIDER describes it.
        // Nothing is written to Pi's own settings. In a chat in Shellstar's window the engine's key is in no variable:
        // Shellstar's helper asks Shellstar for it as Pi starts, and Shellstar answers only its own chats.
        import { execFileSync } from "node:child_process";

        export default function (pi) {
          const provider = JSON.parse(process.env.\#(piVariable) || "null");
          if (!provider) return;
          const helper = process.env.\#(HookWire.helperVariable);
          if (!process.env.\#(keyVariable) && helper) {
            try {
              const key = execFileSync(helper, ["key"], { encoding: "utf8", timeout: 10000, stdio: ["ignore", "pipe", "ignore"] }).trim();
              if (key) provider.apiKey = key.replace(/\$/g, "$$$$").replace(/^!/, "$$!");
            } catch {}
          }
          pi.registerProvider("\#(provider)", provider);
        }

        """#

    /// Oh My Pi's extension, in the app's folder: it registers the provider that `ompVariable` describes, as Pi's does.
    /// Oh My Pi resolves the provider's key itself: a name is a variable that holds it, and a leading "!" a command that
    /// it runs with the shell, which in a chat in the window asks the app.
    static let ompFile = "omp-provider.js", ompVariable = "SHELLSTAR_OMP_PROVIDER"
    /// The models that a conversation the Chat view goes on with ran on before, a JSON array of their ids, which the app
    /// names (`AcpHarness.environment`): Oh My Pi's ACP server opens a conversation only where its model is registered.
    static let ompEarlierVariable = "SHELLSTAR_OMP_EARLIER"
    static let ompExtension = #"""
        // Shellstar's provider for one Oh My Pi run: the engine the chat was started on, as SHELLSTAR_OMP_PROVIDER
        // describes it. Nothing is written to Oh My Pi's own settings. The key is the name of the variable that holds
        // it, or in a chat in Shellstar's window the command that asks Shellstar for it, which Oh My Pi runs itself.
        export default function (pi) {
          const provider = JSON.parse(process.env.\#(ompVariable) || "null");
          if (provider) pi.registerProvider("\#(provider)", provider);
        }

        """#
    /// Oh My Pi's settings for one run, over its own config.yml (`--config`): no update check, no updates of its own or
    /// of its plugins, and no setup wizard at its first start. The app says when a newer one is out. JSON is YAML, which
    /// the file is read as.
    static let ompConfigFile = "omp-config.yml"
    static var ompConfig: [String: Any] {
        ["startup": ["checkUpdate": false, "setupWizard": false], "update": ["auto": false], "marketplace": ["autoUpdate": "off"]]
    }
    /// The same for a chat in the Chat view (`--mode acp`), in a file of its own, so a terminal that starts beside it
    /// doesn't write over it: no tool runs because a settings file says so. A project's `.omp/config.yml`, which comes
    /// with a cloned repository, could otherwise allow `bash`, `write` or any other tool by name (`tools.approval`), or
    /// every command by a pattern (`bash.patterns`), and the chat would run them without asking. Tools whose names
    /// can't be known before, an MCP server's or an extension's, are allowed the same way, so no list of names would do:
    /// `null` and `[]` take the place of what the project and the person's own config.yml say, and each tool asks as
    /// `--approval-mode always-ask` has it. Read-only tools run, every tool that writes or runs a command asks, and one
    /// the person denies there asks in the chat instead. In the terminal Oh My Pi keeps the person's policies.
    static let ompChatConfigFile = "omp-chat-config.yml"
    static var ompChatConfig: [String: Any] {
        ompConfig.merging(["tools": ["approval": NSNull()], "bash": ["patterns": [Any]()]]) { $1 }
    }
    /// Whether Oh My Pi starts for the Chat view: its ACP server, `--mode acp`.
    static func ompChat(_ words: [String]) -> Bool {
        words.contains("--mode=acp") || zip(words, words.dropFirst()).contains { $0 == "--mode" && $1 == "acp" }
    }

    /// Claude Code's settings for a chat in the window on an engine with a key: the app's hooks' settings with
    /// `apiKeyHelper`, which asks the app for the key through its helper. In the app's folder.
    static let claudeFile = claudeName(kept: false, blocked: false)
    static func claudeName(kept: Bool, blocked: Bool) -> String { HookWiring.claudeName(kept: kept, blocked: blocked, "-endpoint-settings.json") }
    /// What Claude Code's `apiKeyHelper` runs: the app's helper, by the variable that names it in a chat with hooks.
    static let keyCommand = HookWiring.command + " key"

    /// Whether the harness asks the app for the key itself, through the app's helper, rather than being given it in
    /// its environment, where any program of the account can read it: in a chat in the window, which has the
    /// helper and the hook socket, on an engine with a key. Not when the key was handed in the environment, as it is
    /// to a benchmark run, which cannot reach the app.
    static func asks(_ target: Target, environment: [String: String]) -> Bool {
        guard !target.key.isEmpty else { return false }
        if let given = environment[keyVariable], !given.isEmpty, given != noKey { return false }
        return [HookWire.helperVariable, HookWire.socketVariable].allSatisfy { environment[$0]?.hasPrefix("/") == true }
    }

    /// The harnesses a recipe can start, given what the engine answers, or why not. The reason goes in a line of
    /// `launch list` that ends in a bracket, so it has none of its own. `benchmark`: for a run of the Harness Benchmark,
    /// whose key is the run's token for the benchmark's proxy, never the engine's own.
    /// `door`: the same for a chat with a door of its own, whose key opens that alone (`EngineDoor`).
    static func refusal(_ tool: String, target: Target, benchmark: Bool = false, door: Bool = false) -> String? {
        let name = Harness.named(tool).name, wires = target.silent ? .all : target.wires
        switch tool {
        case "claude":
            return wires.contains(.messages) ? nil
                : "\(name) needs Anthropic's Messages API at /v1/messages, which \(target.name) does not answer."
        case "codex":
            return wires.contains(.responses) ? nil
                : "\(name) needs OpenAI's Responses API at /v1/responses, which \(target.name) does not answer."
        case "opencode", "pi", "omp", "vibe", "qwen", "goose":
            return wires.contains(.chat) ? nil
                : "\(name) needs chat completions at /v1/chat/completions, which \(target.name) does not answer."
        case "copilot":
            if !target.key.isEmpty && !benchmark && !door {
                return "\(name) reads a provider's key only from its own file, and \(appName) keeps the key in the Keychain alone."
            }
            return wires.isDisjoint(with: [.chat, .responses]) ? "\(name) needs chat completions or OpenAI's Responses API." : nil
        case "hermes" where door:
            return hermesManaged ? "\(name) has settings on this Mac that an administrator keeps, and Block Internet needs a place among them." : nil
        default:
            return "\(name) can be set up only by changing its own settings files, which \(appName) leaves alone."
        }
    }

    /// The plan for a harness that `refusal` lets through. `context` is the model's context window,
    /// `models` every model the engine lists with its window, and `folder` the app's own folder. `profiles` say what
    /// the engine's models can do, as far as it says (see `ModelProfile`); a model without one is known by its family alone.
    /// `codex` is Codex's own instructions, for the catalog that tells Codex of the engine's models (see `CodexCatalog`).
    static func plan(_ launch: EngineRun.Launch, target: Target, context: Int?, models: [(id: String, limit: Int?)],
                     folder: URL, environment: [String: String], benchmark: Bool = false, door: URL? = nil, profiles: [ModelProfile] = [],
                     codex instructions: String? = nil, theirs: () -> [OrderedJSON] = { [] }) throws -> EngineRun.Plan {
        let model = launch.model
        let key = target.key.isEmpty ? noKey : target.key
        func profile(_ id: String, limit: Int?) -> ModelProfile {
            var found = profiles.first { $0.id == id } ?? ModelProfile(id: id)
            if let limit { found.context = limit }
            return found
        }
        let chosen = profile(model, limit: context)
        switch launch.tool {
        case "claude":
            return try claude(launch, target: target, context: context, environment: environment, folder: folder)
        case "codex":
            // Codex's provider for this run only, by `-c`: its own config.toml stays as it is.
            let provider = target.provider
            var arguments = ["-c", "model_provider=" + toml(provider),
                             "-c", "model_providers.\(provider).name=" + toml(target.name),
                             "-c", "model_providers.\(provider).base_url=" + toml(target.openAI),
                             "-c", "model_providers.\(provider).wire_api=" + toml("responses"),
                             "-c", "model_providers.\(provider).env_key=" + toml(keyVariable)]
            if target.splash { arguments += ["-c", "web_search=" + toml("disabled")] }
            if let context { arguments += ["-c", "model_context_window=\(context)"] }
            // The engine's models, so that Codex knows their windows, their pictures and their efforts, one file for each
            // engine's address. Without Codex's instructions there is none, and Codex starts on its fallback, as before.
            if let instructions {
                let all = models.map { profile($0.id, limit: $0.limit) }.filter { $0.id != model } + [chosen]
                let file = folder.appendingPathComponent(files(at: target.base)[0])
                let catalog = CodexCatalog.catalog(all, first: model, engine: target.name, instructions: instructions)
                try write(try JSONSerialization.data(withJSONObject: catalog, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), to: file)
                arguments += ["-c", "model_catalog_json=" + toml(file.path)]
            }
            arguments += ["-m", model] + launch.words
            return EngineRun.Plan(program: "codex", arguments: arguments, environment: [keyVariable: key])
        case "opencode":
            let provider = target.provider
            // OpenCode reads a configuration of this run from the variable, over its own files. The chat may
            // have one already, with the app's browser and the person's own rules in it, so the provider is added to
            // that, and the rest stays as it was written: OpenCode reads its permission rules in order, the last that
            // matches winning, so no object's members are put in another order.
            var config: [OrderedJSON.Member] = []
            if let existing = environment[BrowserWiring.opencodeVariable], case .object(let members)? = OpenCodeRules.parse(existing) {
                config = members
            }
            var providers: [OrderedJSON.Member] = []
            if case .object(let members)? = config[member: "provider"] { providers = members }
            func flag(_ value: Bool) -> OrderedJSON { .literal(value ? "true" : "false") }
            func words(_ list: [String]) -> OrderedJSON { .array(list.map(OrderedJSON.string)) }
            // Pictures go only to a model that sees them: OpenCode would send them to any other and have them refused.
            var entry: [OrderedJSON.Member] = [
                .init("name", .string(model)), .init("tool_call", flag(chosen.tools.value != false)), .init("reasoning", flag(chosen.reasons)),
                .init("attachment", flag(chosen.sees)),
                .init("modalities", .object([.init("input", words(chosen.sees ? ["text", "image"] : ["text"])), .init("output", words(["text"]))])),
            ]
            if let context {
                entry.append(.init("limit", .object([.init("context", .literal(String(context))),
                                                     .init("output", .literal(String(output(context, chosen))))])))
                OpenCodeLimit.reserve(output(context, chosen), in: &config, files: theirs())
            }
            providers[member: provider] = .object([
                .init("npm", .string("@ai-sdk/openai-compatible")), .init("name", .string(target.name)),
                .init("options", .object([.init("baseURL", .string(target.openAI)), .init("apiKey", .string(key))])),
                .init("models", .object([.init(model, .object(entry))])),
            ])
            config[member: "provider"] = .object(providers)
            config[member: "model"] = .string(provider + "/" + model)
            let data = Data(OrderedJSON.object(config).text.utf8)
            // Words that name the model already, as the benchmark's `run … -m` do, are not given a second: OpenCode
            // would read two as a list, and end with "e.split is not a function".
            // `opencode acp` takes no model of its own, and prints its help for one, and `opencode serve`, which a run of the
            // benchmark starts (`BenchHarness.served`), stops at it: the configuration names it.
            // Version 2's own screen has no such option either and stops at it. It is the one that is started with a server
            // of its own, or with one the person names (the launcher script's `opencode_shares`).
            let named = launch.words.contains { $0 == "-m" || $0 == "--model" || $0.hasPrefix("--model=") || $0 == "--standalone" || $0 == "--server" || $0.hasPrefix("--server=") }
                || ["acp", "serve"].contains(launch.words.first)
            return EngineRun.Plan(program: "opencode", arguments: (named ? [] : ["-m", provider + "/" + model]) + launch.words,
                                  environment: [BrowserWiring.opencodeVariable: String(decoding: data, as: UTF8.self)])
        case "pi":
            // Pi learns of a provider from its own models.json or from an extension. The extension is the app's,
            // and what it registers comes in a variable, so Pi's own files stay as they are.
            let file = folder.appendingPathComponent(piFile)
            try write(Data(piExtension.utf8), to: file)
            let described: [String: Any] = ["name": target.name, "baseUrl": target.openAI, "api": "openai-completions",
                                            "apiKey": "$" + keyVariable, "models": [piModel(chosen, context: context)]]
            let data = try JSONSerialization.data(withJSONObject: described, options: [.sortedKeys, .withoutEscapingSlashes])
            // In a chat in the window the extension asks the app for the key, which no variable then carries.
            let asking = asks(target, environment: environment)
            var values = [piVariable: String(decoding: data, as: UTF8.self)]
            if !asking { values[keyVariable] = key }
            return EngineRun.Plan(program: "pi", arguments: ["-e", file.path, "--model", provider + "/" + model] + launch.words,
                                  environment: values, removed: asking ? [keyVariable] : [])
        case "omp":
            return try omp(launch, target: target, context: context, folder: folder, environment: environment, profile: chosen) { id in
                let limit = models.first { $0.id == id }?.limit
                return piModel(profile(id, limit: limit), context: limit)
            }
        case "vibe":
            return try vibe(launch, target: target, context: context, environment: environment, profile: chosen)
        case "goose":
            return goose(launch, target: target, context: context, environment: environment)
        case "qwen":
            return try qwen(launch, target: target, context: context, folder: folder, environment: environment, profile: chosen)
        case "copilot":
            // Copilot CLI reads its providers from the file the variable names, in place of its own providers.json.
            // The file is the app's, one for each engine's address, and lists every model with its window.
            var entries: [[String: Any]] = []
            for item in models {
                // Pictures for a model that sees them, and the efforts of one that thinks, as oMLX's launcher writes them.
                let each = profile(item.id, limit: item.limit)
                var supports: [String: Any] = ["vision": each.sees]
                let efforts = each.efforts.filter { ["none", "minimal", "low", "medium", "high", "xhigh", "max"].contains($0) }
                if each.reasons, !efforts.isEmpty { supports["reasoning_effort"] = efforts }
                var entry: [String: Any] = ["id": item.id, "provider": provider, "capabilities": ["supports": supports]]
                if let limit = item.limit {
                    entry["maxPromptTokens"] = limit
                    entry["maxContextWindowTokens"] = limit
                    entry["maxOutputTokens"] = output(limit, each)
                }
                entries.append(entry)
            }
            let wire = target.wires.contains(.responses) ? "responses" : "completions"
            var described: [String: Any] = ["name": provider, "type": "openai", "baseUrl": target.openAI, "wireApi": wire]
            var file = folder.appendingPathComponent(files(at: target.base)[1])
            // A chat's key opens its own door alone, and the file goes with that.
            if door != nil, !target.key.isEmpty { described["bearerToken"] = target.key }
            if benchmark {
                // A benchmark run's key is its token, which opens the benchmark's proxy alone and only while it runs. It
                // goes in the file, as oMLX's launcher writes it, in the run's own Copilot folder, which the run alone reads.
                guard let home = environment["COPILOT_HOME"], home.hasPrefix("/") else {
                    throw EngineRun.Refusal("\(Harness.named("copilot").name) needs a folder of its own for the run's key.")
                }
                if !target.key.isEmpty { described["bearerToken"] = target.key }
                file = URL(fileURLWithPath: home).appendingPathComponent("providers.json")
            }
            let registry: [String: Any] = ["providers": [described], "models": entries]
            let data = try JSONSerialization.data(withJSONObject: registry, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try write(data, to: file)
            // Its older variables would name another provider, and a model of its own another model.
            let removed = environment.keys.filter { $0.hasPrefix("COPILOT_PROVIDER_") || $0 == "COPILOT_MODEL" }.sorted()
            return EngineRun.Plan(program: "copilot", arguments: ["--model", provider + "/" + model] + launch.words,
                                  environment: ["COPILOT_PROVIDERS_CONFIG": file.path], removed: removed)
        case "hermes":
            // Hermes Agent takes an administrator's settings over the person's from the folder that this names, and keeps them out of what it
            // saves: so its own config.yaml stays as it is. As oMLX's launcher writes it there. JSON is YAML too.
            guard let door else { throw EngineRun.Refusal(refusal(launch.tool, target: target) ?? "") }
            var chosenModel: [String: Any] = ["provider": "omlx", "default": model]
            if let context { chosenModel["context_length"] = context; chosenModel["max_tokens"] = output(context, chosen) }
            let managed: [String: Any] = ["model": chosenModel, "providers": ["omlx": ["name": target.name, "base_url": target.openAI, "api_key": key,
                                                                                         "api_mode": "chat_completions", "default_model": model]]]
            try write(try JSONSerialization.data(withJSONObject: managed, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), to: door.appendingPathComponent("config.yaml"))
            return EngineRun.Plan(program: "hermes", arguments: launch.words.last == "acp" ? ["acp"] : ["chat", "--tui", "-m", model] + launch.words,
                                  environment: ["HERMES_MANAGED_DIR": door.path])
        default:
            throw EngineRun.Refusal(refusal(launch.tool, target: target) ?? "\(launch.tool) can't be set up for \(target.name).")
        }
    }

    /// The files of the app's own that name an engine by its address: Codex's list of models, and Copilot CLI's providers.
    static func files(at base: String) -> [String] { ["codex-models-\(digest(base)).json", "copilot-providers-\(digest(base)).json"] }
    /// Whether somebody keeps Hermes Agent's settings on this Mac for everybody: those are not to be put aside.
    static var hermesManaged: Bool {
        !(env["HERMES_MANAGED_DIR"] ?? "").isEmpty || fm.fileExists(atPath: "/etc/hermes")
    }

    /// Claude Code through its environment, as oMLX sets it up, with every tier on the chosen model unless the launch
    /// names others, and with a reply limit that the context window has room for. The key is the exception: in a chat
    /// in the window it comes from `apiKeyHelper` in the settings the app gives Claude Code (see `asks`), unless the
    /// folder gives settings of its own, which take the place of the app's; then it is in the environment, as for a
    /// benchmark run. `folder` is the app's own, which holds the settings file.
    static func claude(_ launch: EngineRun.Launch, target: Target, context: Int?, environment: [String: String],
                       folder: URL? = nil) throws -> EngineRun.Plan {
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
        if target.splash { tiers = [:] }
        var words = launch.words
        // The app's hooks give their settings file as the last of the settings words, one word with "=". A folder's
        // own come after it, and win.
        var asking = false
        if let folder, asks(target, environment: environment) {
            func hooks(_ name: String) -> String { "--settings=" + folder.appendingPathComponent("hooks").appendingPathComponent(name).path }
            let last = words.lastIndex { $0 == "--settings" || $0.hasPrefix("--settings=") }
            // A chat that is kept to its folder has settings of its own, with the key in a file of its own too. So has a blocked one.
            let kinds = [(false, false), (true, false), (false, true), (true, true)]
            let mine = last.flatMap { last in kinds.first { words[last] == hooks(HookWiring.claudeName(kept: $0.0, blocked: $0.1)) } }
            if last == nil || mine != nil {
                let (kept, blocked) = mine ?? (false, false)
                guard let data = HookWiring.claude(key: keyCommand, kept: kept, blocked: blocked) else { throw CocoaError(.fileWriteUnknown) }
                let file = folder.appendingPathComponent(claudeName(kept: kept, blocked: blocked))
                try write(data, to: file)
                if let last { words[last] = "--settings=" + file.path } else { words.insert("--settings=" + file.path, at: 0) }
                asking = true
            }
        }
        var values = ["ANTHROPIC_BASE_URL": target.base, "ANTHROPIC_API_KEY": "", "ANTHROPIC_MODEL": model,
                      "ANTHROPIC_DEFAULT_OPUS_MODEL": tiers["opus"] ?? model, "ANTHROPIC_DEFAULT_SONNET_MODEL": tiers["sonnet"] ?? model,
                      "ANTHROPIC_DEFAULT_HAIKU_MODEL": tiers["haiku"] ?? model,
                      "CLAUDE_CODE_SUBAGENT_MODEL": tiers["haiku"] ?? tiers["sonnet"] ?? tiers["opus"] ?? model,
                      "CLAUDE_CODE_ATTRIBUTION_HEADER": "0", "CLAUDE_CODE_AUTO_MODE_SERVER": "0",
                      // A local model may take minutes to load and to read a long prompt.
                      "API_TIMEOUT_MS": "3000000"]
        // A token in the environment would win over the helper, the chat's own as well.
        if !asking { values["ANTHROPIC_AUTH_TOKEN"] = target.key.isEmpty ? noKey : target.key }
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
        // As oMLX starts it: a plan's classifier would wait longer for a local model than it may, and a language
        // server that joins mid-chat changes the tools at the head of the prompt, which is then read again. And AGENTS.md
        // is read beside CLAUDE.md, as in the app's own settings (`ProjectInstructions.claudeBridge`).
        if !words.contains(where: { $0 == "--settings" || $0.hasPrefix("--settings=") }) {
            words = ["--settings", #"{"useAutoModeDuringPlan":false,"# + ProjectInstructions.claudeBridgeJSON + "}"] + words
        }
        if !words.contains(where: { $0 == "--disallowedTools" || $0 == "--disallowed-tools" }) {
            words = ["--disallowedTools", target.splash ? "LSP,WebSearch" : "LSP"] + words
        }
        // A cloud provider chosen in the chat's environment would win over the address.
        return EngineRun.Plan(program: "claude", arguments: words, environment: values,
                              removed: ClaudeSettings.providers + (asking ? ["ANTHROPIC_AUTH_TOKEN"] : []))
    }

    /// Oh My Pi, which learns of a provider from its models.yml or from an extension, as Pi does. The extension is the
    /// app's, and what it registers comes in a variable, so Oh My Pi's own files stay as they are. Beside the chat's model
    /// it registers those the conversation ran on before (`ompEarlierVariable`), as `describe` has them, and no other: Oh My
    /// Pi may pick one of its models by itself for small tasks, which a local engine would have to load.
    static func omp(_ launch: EngineRun.Launch, target: Target, context: Int?, folder: URL, environment: [String: String],
                    profile: ModelProfile? = nil, describe: (String) -> [String: Any] = { piModel(ModelProfile(id: $0), context: nil) }) throws -> EngineRun.Plan {
        let model = launch.model
        let chat = ompChat(launch.words)
        let file = folder.appendingPathComponent(ompFile), config = folder.appendingPathComponent(chat ? ompChatConfigFile : ompConfigFile)
        try write(Data(ompExtension.utf8), to: file)
        try write(Data(try text(chat ? ompChatConfig : ompConfig).utf8), to: config)
        let entry = piModel(profile ?? ModelProfile(id: model, context: context), context: context)
        let named = environment[ompEarlierVariable].flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
        let earlier = chat ? named.filter { $0 != model }.map(describe) : []
        let asking = asks(target, environment: environment)
        let described: [String: Any] = ["baseUrl": target.openAI, "api": "openai-completions",
                                        "apiKey": asking ? "!" + keyCommand : keyVariable, "models": [entry] + earlier]
        var values = [ompVariable: try text(described)]
        if !asking { values[keyVariable] = target.key.isEmpty ? noKey : target.key }
        return EngineRun.Plan(program: "omp", arguments: ["-e", file.path, "--config", config.path, "--model", provider + "/" + model]
                                + launch.words, environment: values, removed: asking ? [keyVariable] : [])
    }

    /// Goose's words for a conversation that goes on. Goose keeps the extensions it began with and starts them again, and
    /// doesn't start at all when it is given another of the same name. So the chat's browser is left out where it is kept
    /// already. One kept with another path, as the app's from before it moved, won't start: this chat's gets the browser's
    /// other name.
    static func gooseWords(_ words: [String], environment: [String: String], sessions: URL = GooseStore.database) -> [String] {
        guard let at = words.firstIndex(of: "--with-extension"), at + 1 < words.count, words[at + 1].hasPrefix(BrowserWiring.server + ":"),
              let named = words.firstIndex(of: "--session-id"), named + 1 < words.count,
              let kept = GooseStore.program(of: BrowserWiring.server, in: words[named + 1], at: sessions) else { return words }
        var words = words
        if let helper = environment[BrowserWire.helperVariable], let socket = environment[BrowserWire.socketVariable], kept.first == helper, kept.contains(socket) {
            words.removeSubrange(at ... at + 1)
        } else { words[at + 1] = BrowserWiring.identifier + words[at + 1].dropFirst(BrowserWiring.server.count) }
        return words
    }

    /// Goose through its variables, which win over its config.yaml: its OpenAI provider at the engine's address, the model,
    /// its window and a reply limit, and no telemetry. The key is in its environment: Goose cannot run a command for one.
    /// `--with-builtin developer` gives it its tools when its own configuration has none; one that has them keeps its own.
    static func goose(_ launch: EngineRun.Launch, target: Target, context: Int?, environment: [String: String]) -> EngineRun.Plan {
        var values = ["GOOSE_PROVIDER": "openai", "GOOSE_MODEL": launch.model, "OPENAI_HOST": target.base,
                      "OPENAI_BASE_PATH": "v1/chat/completions", "OPENAI_API_KEY": target.key.isEmpty ? noKey : target.key,
                      // Goose's anonymous usage data, by either of the names it reads.
                      "GOOSE_TELEMETRY_ENABLED": "false", "GOOSE_TELEMETRY_OFF": "1"]
        if let context {
            values["GOOSE_CONTEXT_LIMIT"] = String(context)
            if (environment["GOOSE_MAX_TOKENS"] ?? "").isEmpty { values["GOOSE_MAX_TOKENS"] = String(EngineRun.output(context)) }
        }
        // `goose run`, as the benchmark starts it headless, takes the place of the session, and `goose acp`, as the
        // Chat view starts it, too, with the same tools.
        let words = gooseWords(launch.words, environment: environment)
        // So does a first message, which only `goose run` takes: with --interactive it goes on in the terminal.
        let arguments: [String] = switch words.first {
        case "run": words
        case _ where words.contains { $0.hasPrefix("--text=") }: ["run", "--with-builtin", "developer", "--interactive"] + words
        case "acp": ["acp", "--with-builtin", "developer"] + words.dropFirst()
        default: ["session", "--with-builtin", "developer"] + words
        }
        return EngineRun.Plan(program: "goose", arguments: arguments, environment: values)
    }

    /// The alias that oMLX's own launcher gives a model for Mistral Vibe: a digest of the address and the model, as Python writes the two.
    static func vibeOMLX(_ at: String, _ model: String) -> String {
        func written(_ text: String) -> String {
            "\"" + text.utf16.map { unit in
                switch unit {
                case 34: "\\\""
                case 92: "\\\\"
                case 32 ..< 127: String(UnicodeScalar(UInt8(unit)))
                default: String(format: "\\u%04x", unit)
                }
            }.joined() + "\""
        }
        let text = "[" + written(at) + ", " + written(model) + "]"
        return "omlx-" + SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16)
    }
    /// From how many tokens on Vibe compacts a conversation. By itself it keeps 60,000 tokens free, or in a small window half of it: with 80K it
    /// compacts at 41,000, of which its own prompt takes 26,000, so that a chat does little else. A quarter of the window is room enough for the
    /// summary (`threshold_bounds` in Vibe 3.2.9 asks for that, and for 24,000 at most). Vibe's own figure stays where it is the larger, but not its 256,000 at
    /// most: a chat with a window of a million would be cut at a quarter of what the bar says. Who wants less chooses a shorter window. The script has
    /// the same for oMLX's own start (`vibe_at`).
    static func vibeCompacts(_ context: Int) -> Int { max(context - (context + 3) / 4, context - 60_000) }
    /// Mistral Vibe through its `VIBE_*` variables, as oMLX starts it: one provider and one model for this run, over the
    /// person's own config.toml, which stays as it is. In a chat in the window Vibe runs the app's helper for the key (its
    /// provider's `credential_command`); otherwise the key is in the variable that `api_key_env_var` names.
    static func vibe(_ launch: EngineRun.Launch, target: Target, context: Int?, environment: [String: String],
                     profile: ModelProfile? = nil) throws -> EngineRun.Plan {
        let model = launch.model
        // Vibe picks a model by its alias, which here names the provider too: one for each address and model, as oMLX's. It keeps the alias
        // with a conversation and goes on with that model alone. So a door's chat has the one that the engine's own address gives: with
        // another at each start Vibe would fall back to a model of its own, and be put on this one by writing in the person's settings.
        let at = target.known.map { $0 + "/v1" } ?? target.openAI
        let alias = target.provider == "omlx" ? vibeOMLX(at, model) : provider + "-" + digest(at + "\n" + model)
        var described: [String: Any] = ["name": alias, "api_base": target.openAI, "api_key_env_var": keyVariable,
                                        "api_style": "openai", "backend": "generic"]
        let asking = asks(target, environment: environment)
        if asking, let helper = environment[HookWire.helperVariable] { described["credential_command"] = [helper, "key"] }
        var entry: [String: Any] = ["name": model, "provider": alias, "alias": alias, "display_name": model,
                                    "input_price": 0, "output_price": 0, "thinking": "off"]
        if let context {
            entry["max_context_length"] = context
            entry["auto_compact_threshold"] = vibeCompacts(context)
        }
        // Without a word, Vibe offers the model no pictures.
        if let sees = profile?.vision.value { entry["supports_images"] = sees }
        var values = ["VIBE_PROVIDERS": try text([described]), "VIBE_MODELS": try text([entry]), "VIBE_ACTIVE_MODEL": alias,
                      // Vibe sends its usage to Mistral unless told not to. A local model's chat has no business there.
                      "VIBE_ENABLE_TELEMETRY": "false"]
        if !asking { values[keyVariable] = target.key.isEmpty ? noKey : target.key }
        // Vibe's ACP agent, for the Chat view, is a program of its own, which takes no words: the variables say it all. So is the
        // one that ends what was left at work (`VibeLeft`).
        if let word = launch.words.first, [AcpHarness.words("vibe"), VibeLeft.words].contains([word]) {
            return EngineRun.Plan(program: "vibe-" + word, arguments: [], environment: values, removed: asking ? [keyVariable] : [])
        }
        return EngineRun.Plan(program: "vibe", arguments: launch.words, environment: values, removed: asking ? [keyVariable] : [])
    }

    /// Qwen Code's system settings file, which the app's settings for a run take the place of, and the system defaults
    /// it looks for beside that file.
    static let qwenSettingsVariable = "QWEN_CODE_SYSTEM_SETTINGS_PATH", qwenDefaultsVariable = "QWEN_CODE_SYSTEM_DEFAULTS_PATH"
    static let qwenSystemFolder = "/Library/Application Support/QwenCode"
    /// Qwen Code's hook events that the app reads.
    static let qwenEvents = ["UserPromptSubmit", "PermissionRequest", "PostToolUse", "PostToolUseFailure", "Stop", "StopFailure"]

    /// Qwen Code through its OpenAI variables, as its docs set up any OpenAI-compatible server, with the model's window,
    /// and in a chat in the window the app's hooks, in the system settings of this run. Those take the place of the Mac's
    /// system settings file, which an administrator may have written: what that file says comes along, and wins over the
    /// app's. The key is in its environment: Qwen Code cannot run a command for one.
    static func qwen(_ launch: EngineRun.Launch, target: Target, context: Int?, folder: URL,
                     environment: [String: String], profile: ModelProfile? = nil) throws -> EngineRun.Plan {
        let model = launch.model
        var values = ["OPENAI_BASE_URL": target.openAI, "OPENAI_MODEL": model, "OPENAI_API_KEY": target.key.isEmpty ? noKey : target.key,
                      // Usage statistics go to Qwen's servers unless they are switched off; telemetry only where it is set up.
                      "QWEN_USAGE_STATISTICS_ENABLED": "false", "QWEN_TELEMETRY_ENABLED": "false"]
        if let context, (environment["QWEN_CODE_MAX_OUTPUT_TOKENS"] ?? "").isEmpty {
            values["QWEN_CODE_MAX_OUTPUT_TOKENS"] = String(EngineRun.output(context))
        }
        // The Mac's system settings: where Qwen Code would read them, and its defaults beside them.
        let theirs = environment[qwenSettingsVariable].flatMap { $0.isEmpty ? nil : $0 } ?? qwenSystemFolder + "/settings.json"
        var settings: [String: Any] = [:]
        var readable = true
        if fm.fileExists(atPath: theirs) {
            if let data = fm.contents(atPath: theirs), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                settings = object
            } else {
                // One the app cannot read, Qwen Code reads as it always does, and the run goes without the app's settings.
                readable = false
            }
        }
        if readable {
            if let context { settings = setting(settings, ["model", "generationConfig", "contextWindowSize"], context) }
            // Qwen Code guesses from the model's name whether it sees pictures, and swaps them for a word where it thinks not.
            // The composer goes by what the engine says, and then by the app's families: so does this run.
            if let sees = profile?.vision.value {
                settings = setting(settings, ["model", "generationConfig", "modalities", "image"], sees)
            }
            // The app says when a newer one is out and updates it when asked, not in the middle of a chat.
            settings = setting(settings, ["general", "enableAutoUpdate"], false)
            settings = setting(settings, ["privacy", "usageStatisticsEnabled"], false)
            // A model by the same name in the person's own settings would be run where they say, on another server than the
            // chat's, in place of the variables above. System settings win over them: here OpenAI's list has none of that name.
            var providers = settings["modelProviders"] as? [String: Any] ?? [:]
            providers["openai"] = (providers["openai"] as? [[String: Any]] ?? []).filter { $0["id"] as? String != model }
            settings["modelProviders"] = providers
            // The chat's browser, beside the servers of the Mac's settings here and of the person's and the project's own.
            if let given = environment[BrowserWiring.qwenVariable],
               let browser = try? JSONSerialization.jsonObject(with: Data(given.utf8)) as? [String: Any] {
                settings["mcpServers"] = (settings["mcpServers"] as? [String: Any] ?? [:]).merging(browser["mcpServers"] as? [String: Any] ?? [:]) { $1 }
                if let allowed = (browser["permissions"] as? [String: Any])?["allow"] as? [String] {
                    var permissions = settings["permissions"] as? [String: Any] ?? [:]
                    permissions["allow"] = (permissions["allow"] as? [Any] ?? []) + allowed
                    settings["permissions"] = permissions
                }
            }
            if [HookWire.helperVariable, HookWire.socketVariable].allSatisfy({ environment[$0]?.hasPrefix("/") == true }) {
                var hooks = settings["hooks"] as? [String: Any] ?? [:]
                for event in qwenEvents {
                    let entry: [String: Any] = ["hooks": [["type": "command", "command": HookWiring.command + " qwen " + event,
                                                           "timeout": HookWiring.timeout]]]
                    hooks[event] = (hooks[event] as? [Any] ?? []) + [entry]
                }
                settings["hooks"] = hooks
            }
            let data = try JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys, .withoutEscapingSlashes])
            let file = folder.appendingPathComponent("qwen-settings-\(digest(String(decoding: data, as: UTF8.self))).json")
            try write(data, to: file)
            values[qwenSettingsVariable] = file.path
            // Qwen Code looks for its system defaults beside its system settings, unless told where they are.
            if (environment[qwenDefaultsVariable] ?? "").isEmpty {
                values[qwenDefaultsVariable] = ((theirs as NSString).deletingLastPathComponent as NSString).appendingPathComponent("system-defaults.json")
            }
        }
        return EngineRun.Plan(program: "qwen", arguments: ["--auth-type", "openai", "--model", model] + launch.words, environment: values,
                              removed: environment[BrowserWiring.qwenVariable] == nil ? [] : [BrowserWiring.qwenVariable])
    }

    /// The most a reply may take: a quarter of the window, as `EngineRun.output` says, and no more than the engine allows.
    static func output(_ context: Int, _ profile: ModelProfile) -> Int {
        let room = EngineRun.output(context)
        guard let most = profile.output, most > 0 else { return room }
        return min(room, max(1024, most))
    }

    /// The model as Pi and Oh My Pi register it: pictures and thinking where it has them, with the window and a reply limit.
    /// A model that thinks unless told not to is told through `chat_template_kwargs.enable_thinking`, which oMLX, llama.cpp,
    /// vLLM and LM Studio read; one that takes efforts alone, as gpt-oss, through `reasoning_effort`.
    static func piModel(_ profile: ModelProfile, context: Int?) -> [String: Any] {
        var entry: [String: Any] = ["id": profile.id, "name": profile.id, "reasoning": profile.reasons,
                                    "input": profile.sees ? ["text", "image"] : ["text"],
                                    "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0]]
        if let context { entry["contextWindow"] = context; entry["maxTokens"] = output(context, profile) }
        switch profile.thinking.value {
        case .switchable?: entry["compat"] = ["thinkingFormat": "qwen-chat-template"]
        case .always? where !profile.efforts.isEmpty: entry["compat"] = ["thinkingFormat": "openai"]
        default: break
        }
        return entry
    }

    /// `settings` with `value` at `path`, unless the settings have something there already: an administrator's wins.
    static func setting(_ settings: [String: Any], _ path: [String], _ value: Any) -> [String: Any] {
        guard let first = path.first else { return settings }
        var result = settings
        if path.count == 1 {
            if result[first] == nil { result[first] = value }
            return result
        }
        guard result[first] == nil || result[first] is [String: Any] else { return result }
        result[first] = setting(result[first] as? [String: Any] ?? [:], Array(path.dropFirst()), value)
        return result
    }

    /// JSON for a variable, the same text for the same content.
    static func text(_ object: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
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
