import Foundation

extension Tests {
    /// What each engine says of a model's abilities, what its family says where the engine says nothing, and the
    /// recipes, badges and capabilities that follow from them.
    static func modelProfiles(_ temp: URL) throws {
        // MARK: What the engines say
        let status = #"""
            {"models": [
              {"id": "Qwen3-VL-8B", "model_type": "vlm", "loaded": true, "max_context_window": 65536, "config_model_type": "qwen3_vl",
               "thinking_default": true, "reasoning_levels": ["off", "low", "high"], "max_tokens": 8192},
              {"id": "gpt-oss-20b", "model_type": "llm", "loaded": false, "max_context_window": 131072, "config_model_type": "gpt_oss",
               "thinking_default": null, "reasoning_levels": ["low", "medium", "high"], "max_tokens": "lots"},
              {"id": "plain", "model_type": "llm", "max_context_window": 32768, "reasoning_levels": [], "thinking_default": false}
            ]}
            """#
        let omlx = try Catalog.parse(Data(status.utf8), tool: "pi", settings: LocalSettings(), defaultID: "")
        let vl = ModelProfile.of("Qwen3-VL-8B", in: omlx), oss = ModelProfile.of("gpt-oss-20b", in: omlx), plain = ModelProfile.of("plain", in: omlx)
        check(vl.vision == .init(value: true, source: .engine) && vl.thinking == .init(value: .switchable, source: .engine)
              && vl.efforts == ["low", "high"] && vl.output == 8192 && vl.context == 65536,
              "oMLX: a vlm sees, an \"off\" level makes thinking switchable, and its efforts and reply limit come along")
        check(oss.vision == .init(value: false, source: .engine) && oss.thinking == .init(value: .always, source: .engine)
              && oss.efforts == ["low", "medium", "high"] && oss.output == nil && oss.style == .harmony,
              "oMLX: an llm sees nothing, levels without \"off\" always think, and a reply limit that is no number is passed over")
        check(plain.thinking == .init(value: ModelProfile.Thinking.none, source: .engine) && !plain.reasons && plain.efforts.isEmpty,
              "oMLX: a model that does not think by default and has no levels does not think")
        check(omlx.adapted(to: "claude").model("Qwen3-VL-8B")?.traits == omlx.model("Qwen3-VL-8B")?.traits,
              "The same answer read for another harness keeps what each model can do")

        let ollama = ModelTraits.ollama(["completion", "vision", "tools"], family: "gemma3")
        check(ollama.vision == true && ollama.tools == true && ollama.thinking == false && ollama.family == "gemma3"
              && ModelTraits.ollama(nil, family: nil).empty,
              "Ollama: its words for a model say what it sees, calls and thinks; an older Ollama that says nothing says nothing")
        let lmstudio = ModelTraits.listed(["type": "llm", "capabilities": ["vision": true, "trained_for_tool_use": false]])
        check(lmstudio.vision == true && lmstudio.tools == false && ModelTraits.listed(["type": "vlm"]).vision == true
              && ModelTraits.listed(["capabilities": ["completion", "multimodal"]]).vision == true && ModelTraits.listed([:]).empty,
              "LM Studio and OpenAI-compatible lists: a vlm or a vision switch sees")
        let tags = #"{"models":[{"name":"llava:7b","size":4,"details":{"family":"llama","context_length":4096},"capabilities":["completion","vision"]}]}"#
        let read = try OllamaEngine.read(tags: Data(tags.utf8), running: Data(#"{"models":[]}"#.utf8), tool: "pi", server: 32768)
        check(read.model("llava:7b")?.traits.vision == true, "Ollama's list carries each model's words into its profile")

        // MARK: What a family says
        func guessed(_ id: String) -> ModelProfile { ModelProfile(id: id) }
        check(guessed("qwen3-coder-30b-a3b-instruct").vision.value == false && guessed("qwen3-coder-30b-a3b-instruct").thinking.value == ModelProfile.Thinking.none
              && guessed("Qwen2.5-VL-7B-Instruct-4bit").vision == .init(value: true, source: .family)
              && guessed("gemma-3-27b-it").sees && !guessed("gemma-3-1b-it").sees
              && guessed("qwen3-8b").thinking.value == .switchable && guessed("deepseek-r1-distill-qwen-7b").thinking.value == .always
              && guessed("gpt-oss-120b").efforts == ["low", "medium", "high"] && guessed("Qwen3-30B-A3B-Instruct-2507").thinking.value == ModelProfile.Thinking.none
              && guessed("mystery-model").vision == .unknown && guessed("mystery-model").thinking == .unknown,
              "A model's name says what its family can do, and an unknown name says nothing")
        // Only a model known to see no pictures is called blind for its name: a newer one of its family says nothing.
        let known = ["qwen3-coder-30b-a3b-instruct", "Qwen3-8B", "Qwen3-1.7B-4bit", "qwen/qwen3-next-80b-a3b", "Qwen2.5-Coder-7B", "gpt-oss-20b", "gpt-oss:120b",
                     "QwQ-32B", "deepseek-r1-distill-qwen-7b", "DeepSeek-V3.2", "GLM-4.5-Air", "MiniMax-M2.5", "Kimi-K2-Instruct-0905", "devstral-small-2507",
                     "NVIDIA-Nemotron-3-Nano-30B", "granite-4.0-h-tiny", "phi-4-mini", "codestral-22b-v0.1", "starcoder2-15b"]
        let newer = ["Qwen3.8-27B-oQ4e-mtp", "Qwen3.5-9B", "Qwen3-5-9B", "Qwen4-35B-A3B", "Qwen4-Coder-30B", "Kimi-K2.5", "Kimi-K3", "Devstral-Small-2-24B", "gpt-oss-2-30b",
                     "DeepSeek-V4", "GLM-5", "MiniMax-M3", "NemoChonk-Nano-95B", "granite-docling-258m", "phi-5", "mystery-coder"]
        let missed = known.filter { guessed($0).vision != .init(value: false, source: .family) }, wronged = newer.filter { guessed($0).vision != .unknown }
        check(missed.isEmpty, "A model known to see no pictures is known by its name: \(missed)")
        check(wronged.isEmpty && newer.allSatisfy { !guessed($0).badges.contains { $0.kind == .blind } }, "A newer or an unknown one has no mark: \(wronged)")
        let shared = ModelProfile(id: "Qwen4-9B", traits: ModelTraits(family: "qwen3_moe"))
        check(shared.vision == .unknown && shared.reasons, "An architecture it shares with an older one does not call it blind")
        check(ModelProfile(id: "Qwen4-9B", traits: ModelTraits(vision: false)).badges.first?.kind == .blind, "The engine's own word does")
        check(ModelProfile(id: "x", traits: ModelTraits(vision: false), context: nil).vision.source == .engine
              && ModelProfile(id: "qwen2.5-vl", traits: ModelTraits(vision: false)).vision.value == false,
              "What the engine says wins over the family")

        // MARK: Badges, pictures, capabilities
        check(vl.badges.map(\.kind) == [.vision, .thinking, .tools, .window] && vl.badges.last?.text == "64K"
              && oss.badges.first?.kind == .blind && ModelProfile(id: "mystery").badges.isEmpty
              && ModelProfile(id: "m", traits: ModelTraits(tools: true)).badges.map(\.kind) == [.tools]
              && vl.badges[0].help == "Sees pictures: the engine says so",
              "Badges: eye, eye with a slash, brain, hammer and the window, each only when something says so")
        check(vl.pictures == .seen && oss.pictures == .blind("gpt-oss-20b can't see images")
              && ModelProfile(id: "mystery").pictures.warning == "mystery may not see images",
              "Pictures to a model that cannot see them, or may not, get a warning")
        check(!ChatCapabilities().following(oss).images && ChatCapabilities().following(vl).images
              && ChatCapabilities().following(ModelProfile(id: "mystery")).images,
              "The Chat view takes no pictures for a model known not to see them")

        // MARK: Recipes
        let folder = temp.appendingPathComponent("profile-recipes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = Recipe.Target(base: "http://127.0.0.1:8080", name: "llama-server")
        let profiles = ModelProfile.all(omlx)
        func plan(_ tool: String, _ model: String, codex: String? = nil, words: [String] = []) throws -> EngineRun.Plan {
            try Recipe.plan(EngineRun.Launch(tool: tool, model: model, words: words), target: target, context: omlx.model(model)?.limit,
                            models: omlx.models.map { ($0.id, $0.limit) }, folder: folder, environment: [:], profiles: profiles, codex: codex)
        }
        func object(_ text: String?) -> [String: Any] {
            (text?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        }
        let pi = (object(try plan("pi", "Qwen3-VL-8B").environment[Recipe.piVariable])["models"] as? [[String: Any]])?.first ?? [:]
        check(pi["input"] as? [String] == ["text", "image"] && pi["reasoning"] as? Bool == true && pi["maxTokens"] as? Int == 8192
              && (pi["compat"] as? [String: Any])?["thinkingFormat"] as? String == "qwen-chat-template",
              "Pi: a model that sees takes pictures, one that thinks thinks, switched through chat_template_kwargs, up to the engine's limit")
        let omp = (object(try plan("omp", "gpt-oss-20b").environment[Recipe.ompVariable])["models"] as? [[String: Any]])?.first ?? [:]
        check(omp["input"] as? [String] == ["text"] && omp["reasoning"] as? Bool == true
              && (omp["compat"] as? [String: Any])?["thinkingFormat"] as? String == "openai" && omp["maxTokens"] as? Int == 32000,
              "Oh My Pi: a model that always thinks with efforts is told by reasoning_effort, and sees nothing it cannot")
        let copilot = try plan("copilot", "Qwen3-VL-8B")
        let registry = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: copilot.environment["COPILOT_PROVIDERS_CONFIG"] ?? "")))) as? [String: Any]
        let entries = registry?["models"] as? [[String: Any]] ?? []
        func supports(_ id: String) -> [String: Any] {
            ((entries.first { $0["id"] as? String == id }?["capabilities"] as? [String: Any])?["supports"] as? [String: Any]) ?? [:]
        }
        check(supports("Qwen3-VL-8B")["vision"] as? Bool == true && supports("Qwen3-VL-8B")["reasoning_effort"] as? [String] == ["low", "high"]
              && supports("plain")["vision"] as? Bool == false && supports("plain")["reasoning_effort"] == nil,
              "Copilot CLI: each model sees as its profile says, and one that thinks gets its efforts")
        // What the app's own names say goes to Qwen Code as well, which guesses otherwise and swaps the picture for a word.
        for (model, sees) in [("gemma-3-27b", true), ("gpt-oss-20b", false), ("mystery", nil)] as [(String, Bool?)] {
            let settings = try Recipe.plan(EngineRun.Launch(tool: "qwen", model: model, words: []), target: target, context: nil, models: [], folder: folder, environment: [:],
                                           profiles: [ModelProfile(id: model)]).environment[Recipe.qwenSettingsVariable]
            let written = object(settings.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) })
            let image = (((written["model"] as? [String: Any])?["generationConfig"] as? [String: Any])?["modalities"] as? [String: Any])?["image"] as? Bool
            check(image == sees && ModelProfile(id: model).vision.value == sees, "Qwen Code is told whether \(model) sees as the composer has it: \(image.map(String.init) ?? "nothing")")
        }
        // Where a harness is told that a model nothing says of takes words alone, the composer withholds its pictures.
        func mystery(_ tool: String) throws -> EngineRun.Plan {
            try Recipe.plan(EngineRun.Launch(tool: tool, model: "mystery", words: []), target: target, context: nil, models: [("mystery", nil)], folder: folder, environment: [:],
                            profiles: [ModelProfile(id: "mystery")])
        }
        let told = [("pi", Recipe.piVariable), ("omp", Recipe.ompVariable)].filter { tool, variable in
            ((object(try? mystery(tool).environment[variable])["models"] as? [[String: Any]])?.first?["input"] as? [String]) == ["text"]
        }
        check(told.count == 2 && told.allSatisfy { ChatSessionController.seesWhenTold.contains($0.0) }, "Pi and Oh My Pi are told so, and get no picture that they would leave out: \(told.map(\.0))")
        let opencode = object(try plan("opencode", "Qwen3-VL-8B").environment[BrowserWiring.opencodeVariable])
        let opencodeModel = (((opencode["provider"] as? [String: Any])?["shellstar"] as? [String: Any])?["models"] as? [String: Any])?["Qwen3-VL-8B"] as? [String: Any]
        check(opencodeModel?["attachment"] as? Bool == true && (opencodeModel?["modalities"] as? [String: Any])?["input"] as? [String] == ["text", "image"]
              && opencodeModel?["reasoning"] as? Bool == true && opencodeModel?["tool_call"] as? Bool == true,
              "OpenCode: pictures and thinking for a model that has them")
        // OpenCode takes the last rule that matches: the person's rules keep their order, and so does every other key.
        let rules = #"{"permission":{"bash":{"*":"ask","git *":"allow","git push *":"deny","rm *":"deny"},"edit":"allow"},"#
            + #""mcp":{"z-server":{"type":"local"},"a-server":{"type":"local"}},"model":"mine/m","provider":{"z-own":{"npm":"x"}}}"#
        let ordered = try Recipe.plan(EngineRun.Launch(tool: "opencode", model: "Qwen3-VL-8B", words: []), target: target, context: 65536,
                                      models: omlx.models.map { ($0.id, $0.limit) }, folder: folder,
                                      environment: [BrowserWiring.opencodeVariable: rules], profiles: profiles)
        let written = ordered.environment[BrowserWiring.opencodeVariable] ?? ""
        let members: [String] = if case .object(let all)? = OrderedJSON.parse(written) { all.map(\.key) } else { [] }
        let providers: [String] = if case .object(let all)? = OrderedJSON.parse(written), case .object(let listed)? = all[member: "provider"] {
            listed.map(\.key)
        } else { [] }
        check(written.hasPrefix(#"{"permission":{"bash":{"*":"ask","git *":"allow","git push *":"deny","rm *":"deny"},"edit":"allow"},"#
                                + #""mcp":{"z-server":{"type":"local"},"a-server":{"type":"local"}},"model":"shellstar/Qwen3-VL-8B","#)
              && members == ["permission", "mcp", "model", "provider", "compaction"] && providers == ["z-own", "shellstar"]
              && written.contains(#""limit":{"context":65536,"output":"#),
              "OpenCode: the recipe puts its provider, its model and the room for a reply in, and the person's rules and every other key keep their order")
        let vibe = (try? JSONSerialization.jsonObject(with: Data((try plan("vibe", "gpt-oss-20b").environment["VIBE_MODELS"] ?? "").utf8))) as? [[String: Any]]
        check(vibe?.first?["supports_images"] as? Bool == false, "Mistral Vibe is told whether the model sees")

        // MARK: Codex's catalog
        let plainCodex = try plan("codex", "Qwen3-VL-8B")
        check(!plainCodex.arguments.contains { $0.hasPrefix("model_catalog_json=") }, "Codex without its instructions gets no catalog, as before")
        let codex = try plan("codex", "Qwen3-VL-8B", codex: "You are Codex.", words: ["app-server"])
        let path = codex.arguments.first { $0.hasPrefix("model_catalog_json=") }.map { String($0.dropFirst("model_catalog_json=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) } ?? ""
        let catalog = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path)))) as? [String: Any]
        let models = catalog?["models"] as? [[String: Any]] ?? []
        check(models.map { $0["slug"] as? String ?? "" } == ["Qwen3-VL-8B", "gpt-oss-20b", "plain"]
              && models[0]["base_instructions"] as? String == "You are Codex." && models[0]["input_modalities"] as? [String] == ["text", "image"]
              && models[0]["context_window"] as? Int == 65536 && models[0]["shell_type"] as? String == "shell_command"
              && (models[0]["supported_reasoning_levels"] as? [[String: Any]])?.compactMap { $0["effort"] as? String } == ["low", "high"]
              && models[2]["input_modalities"] as? [String] == ["text"] && (models[2]["supported_reasoning_levels"] as? [Any])?.isEmpty == true
              && codex.arguments.suffix(3) == ["-m", "Qwen3-VL-8B", "app-server"]
              && path.hasPrefix(folder.path) && path.contains(Recipe.digest(target.base)),
              "Codex: a catalog of the engine's models, the chat's first, with Codex's own instructions, windows, pictures and efforts")

        let old = Data(#"{"instructions":"Old words","input":[]}"#.utf8)
        let new = Data(#"{"input":[{"type":"message","role":"developer","content":[{"type":"input_text","text":"You are a coding agent"}]},{"type":"message","role":"developer","content":[{"type":"input_text","text":"<skills>"}]}]}"#.utf8)
        check(CodexCatalog.instructions(in: old) == "Old words" && CodexCatalog.instructions(in: new) == "You are a coding agent"
              && CodexCatalog.instructions(in: Data(#"{"input":[{"role":"user","content":"hi"}]}"#.utf8)) == nil
              && CodexCatalog.version("codex-cli 0.179.0").map { $0 >= CodexCatalog.oldest } == true
              && CodexCatalog.version("codex-cli 0.147.2").map { $0 >= CodexCatalog.oldest } == false && CodexCatalog.version("codex") == nil,
              "Codex's instructions are read from either shape of its request, and a Codex too old for a catalog gets none")
    }
}
