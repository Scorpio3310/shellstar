import Foundation

// What one model can do, for everything that depends on it: the recipes that set a harness up for it
// (`EngineRecipes.swift`), the composer's badges and its warning before pictures go to a model that cannot see them,
// and the Chat view's capabilities (`ChatCapabilities.following`). The engine says what it knows of each model
// (`ModelTraits`, filled in where each engine's list is read); what it does not say is guessed from the model's
// family by its name, and said to be a guess; the rest stays unknown.

/// What an engine says of a model's abilities, where it says anything. Nil: it does not say.
struct ModelTraits: Equatable, Sendable {
    /// Takes pictures: oMLX's `vlm` models, Ollama's "vision", LM Studio's `vision`.
    var vision: Bool?
    /// Calls tools: Ollama's "tools", LM Studio's `trained_for_tool_use`.
    var tools: Bool?
    /// Thinks before it answers: oMLX's `thinking_default` and reasoning levels, Ollama's "thinking".
    var thinking: Bool?
    /// Its thinking can be turned off: oMLX's "off" level.
    var switchable: Bool?
    /// Whether it thinks when nobody asks it to or not to: oMLX's `thinking_default`.
    var unasked: Bool?
    /// The reasoning efforts it takes, in the engine's words, least first. "off" and "on" are not efforts.
    var efforts: [String] = []
    /// The most it writes in one reply, as the engine allows.
    var output: Int?
    /// Its architecture as the engine names it, such as oMLX's `qwen3_moe` or Ollama's `gemma3`. Empty when it does not say.
    var family = ""

    var empty: Bool { self == ModelTraits() }

    /// oMLX's reasoning levels: "off" makes thinking switchable, "on" a switch without efforts, the rest efforts.
    static func omlx(type: String?, family: String?, thinking: Bool?, levels: [String]?, output: Int?) -> ModelTraits {
        var traits = ModelTraits()
        if let type { traits.vision = type == "vlm" ? true : type == "llm" ? false : nil }
        traits.family = family ?? ""
        let levels = levels ?? []
        traits.efforts = levels.filter { $0 != "off" && $0 != "on" }
        if !levels.isEmpty || thinking != nil {
            traits.thinking = !levels.isEmpty || thinking == true
            traits.switchable = levels.contains("off")
        }
        traits.unasked = thinking
        traits.output = output.flatMap { $0 > 0 ? $0 : nil }
        return traits
    }

    /// Ollama's list of words for a model: "completion", "vision", "tools", "thinking", "embedding".
    static func ollama(_ capabilities: [String]?, family: String?) -> ModelTraits {
        var traits = ModelTraits(family: family ?? "")
        guard let capabilities else { return traits }
        traits.vision = capabilities.contains("vision")
        traits.tools = capabilities.contains("tools")
        traits.thinking = capabilities.contains("thinking")
        return traits
    }

    /// What an OpenAI-compatible server or LM Studio adds to a model of its list: a `type` of "vlm", and `capabilities`
    /// as words ("vision", "multimodal", "tool_use", "tools") or as LM Studio's switches (`vision`, `trained_for_tool_use`,
    /// `reasoning`). llama-server has an `architecture` with the `input_modalities`.
    static func listed(_ entry: [String: Any]) -> ModelTraits {
        var traits = ModelTraits()
        if entry["type"] as? String == "vlm" { traits.vision = true }
        if let words = entry["capabilities"] as? [String] {
            if words.contains("vision") || words.contains("multimodal") { traits.vision = true }
            if words.contains("tool_use") || words.contains("tools") { traits.tools = true }
            if words.contains("thinking") || words.contains("reasoning") { traits.thinking = true }
        } else if let switches = entry["capabilities"] as? [String: Any] {
            if let vision = switches["vision"] as? Bool { traits.vision = vision }
            if let tools = switches["trained_for_tool_use"] as? Bool { traits.tools = tools }
            if let reasoning = switches["reasoning"] as? Bool { traits.thinking = reasoning }
            // LM Studio's own list: the settings its thinking takes, "off" among them where it can be turned off.
            if let reasoning = switches["reasoning"] as? [String: Any], let options = reasoning["allowed_options"] as? [String] {
                traits.thinking = options.contains { $0 != "off" }
                traits.switchable = options.contains("off")
            }
        }
        // llama-server says what each model reads. Of one that is not loaded, "text" alone can also mean that it can't tell.
        if traits.vision == nil, let reads = (entry["architecture"] as? [String: Any])?["input_modalities"] as? [String], !reads.isEmpty {
            traits.vision = reads.contains("image") ? true : entry["meta"] is [String: Any] ? false : nil
        }
        return traits
    }
}

/// One model's abilities as the app uses them, each with where it came from.
struct ModelProfile: Equatable, Sendable {
    /// Where a fact came from: the engine said it, the model's family says it, or nothing does.
    enum Source: String, Equatable, Sendable {
        case engine, family, unknown
        /// As the badges' help says it.
        var word: String {
            switch self {
            case .engine: "the engine says so"
            case .family: "guessed from the model's name"
            case .unknown: "not known"
            }
        }
    }
    struct Fact<Value: Equatable & Sendable>: Equatable, Sendable {
        var value: Value?
        var source: Source
        static var unknown: Fact { Fact(value: nil, source: .unknown) }
    }
    /// Whether and how it thinks before it answers.
    enum Thinking: String, Equatable, Sendable {
        /// It does not think.
        case none
        /// It always thinks: DeepSeek R1, QwQ, gpt-oss.
        case always
        /// It thinks unless told not to: Qwen3, GLM 4.5.
        case switchable
    }
    /// How the model writes its thinking, where it writes it in its text rather than the engine taking it out.
    enum Style: String, Equatable, Sendable {
        /// `<think>…</think>`.
        case tags
        /// OpenAI's harmony channels, `<|channel|>analysis`: gpt-oss.
        case harmony
        case unknown
    }

    /// The engine's id for it.
    var id: String
    var vision = Fact<Bool>.unknown
    var tools = Fact<Bool>.unknown
    var thinking = Fact<Thinking>.unknown
    var style = Style.unknown
    /// The reasoning efforts it takes, in the engine's words, least first. Empty when none are known.
    var efforts: [String] = []
    /// Its context window, and the most it writes in one reply, as far as they are known.
    var context: Int?
    var output: Int?

    /// It takes pictures, as far as anything says.
    var sees: Bool { vision.value == true }
    /// It thinks, always or unless told not to.
    var reasons: Bool { thinking.value == .always || thinking.value == .switchable }

    /// The profile of a model as the engine lists it, with what its family says where the engine says nothing.
    init(id: String, traits: ModelTraits = ModelTraits(), context: Int? = nil) {
        self.id = id
        self.context = context.flatMap { $0 > 0 ? $0 : nil }
        output = traits.output
        efforts = traits.efforts
        let guess = ModelFamily.guess(id + " " + traits.family)
        vision = traits.vision.map { Fact(value: $0, source: .engine) } ?? guess.vision.map { Fact(value: $0, source: .family) } ?? .unknown
        tools = traits.tools.map { Fact(value: $0, source: .engine) } ?? guess.tools.map { Fact(value: $0, source: .family) } ?? .unknown
        if let thinks = traits.thinking {
            // An engine that says the model thinks but not whether that can be turned off, as Ollama, leaves it to the
            // family; a family that would not think says nothing then.
            let kind: Thinking
            switch (thinks, traits.switchable) {
            case (false, _): kind = .none
            case (true, true?): kind = .switchable
            case (true, false?): kind = .always
            case (true, nil): kind = guess.thinking == .switchable ? .switchable : .always
            }
            thinking = Fact(value: kind, source: .engine)
        } else if let kind = guess.thinking {
            thinking = Fact(value: kind, source: .family)
        }
        style = guess.style
        if efforts.isEmpty, thinking.value != Thinking.none { efforts = guess.efforts }
    }

    /// The profile of a model of the engine's list, or of a name the list does not have, by its family alone.
    static func of(_ id: String, in catalog: Catalog) -> ModelProfile {
        guard let model = catalog.model(id) else { return ModelProfile(id: id) }
        return ModelProfile(id: model.id, traits: model.traits, context: model.limit)
    }
    /// The profile of every model of the list.
    static func all(_ catalog: Catalog) -> [ModelProfile] {
        catalog.models.map { ModelProfile(id: $0.id, traits: $0.traits, context: $0.limit) }
    }

    // MARK: What the composer shows

    /// A mark beside the model's name in the composer. The model menu says it in words (`words`).
    struct Badge: Equatable, Sendable, Identifiable {
        enum Kind: String, Equatable, Sendable { case vision, blind, thinking, tools, window }
        var kind: Kind
        /// An SF Symbol, or nil for a badge that is its text alone ("128K").
        var symbol: String?
        var text: String
        /// What it says, for the pointer that rests on it and for VoiceOver.
        var help: String
        var id: Kind { kind }
    }

    /// Eye for a model that sees, eye with a slash for one known not to, brain for one that thinks, hammer for one known
    /// to call tools, and its window. A fact that nothing says has no badge.
    var badges: [Badge] {
        var marks: [Badge] = []
        switch vision.value {
        case true?: marks.append(Badge(kind: .vision, symbol: "eye", text: "Vision", help: "Sees pictures: \(vision.source.word)"))
        case false?: marks.append(Badge(kind: .blind, symbol: "eye.slash", text: "No vision",
                                        help: "Can't see pictures: \(vision.source.word)"))
        case nil: break
        }
        if reasons {
            let how = thinking.value == .switchable ? "Thinks before it answers, unless thinking is turned off" : "Always thinks before it answers"
            marks.append(Badge(kind: .thinking, symbol: "brain", text: "Thinking", help: how + ": \(thinking.source.word)"))
        }
        if tools.value == true {
            marks.append(Badge(kind: .tools, symbol: "hammer", text: "Tools", help: "Calls tools: \(tools.source.word)"))
        }
        if let context {
            marks.append(Badge(kind: .window, symbol: nil, text: StatusItem.window(context), help: "Context window of \(context.formatted(.number.locale(Locale(identifier: "en_US")))) tokens"))
        }
        return marks
    }

    /// What it can do, in words, for the line under its name: "sees pictures, thinks, calls tools". What nothing says is left
    /// out, and one known not to see pictures says that.
    var words: String {
        [vision.value == true ? "sees pictures" : nil, reasons ? "thinks" : nil, tools.value == true ? "calls tools" : nil,
         vision.value == false ? "can’t see pictures" : nil].compactMap { $0 }.joined(separator: ", ")
    }

    /// What sending pictures to this model comes to.
    enum Pictures: Equatable, Sendable {
        /// It sees them.
        case seen
        /// Nothing says whether it does: they go, and may be dropped or refused.
        case unsure(String)
        /// It cannot see them: the engine refuses them, or the harness drops them without a word.
        case blind(String)

        var warning: String? {
            switch self {
            case .seen: nil
            case .unsure(let words), .blind(let words): words
            }
        }
    }

    /// Whether pictures the person is about to send reach a model that sees them, and the line above the composer when
    /// not: "qwen3-coder can't see images", "qwen3-coder may not see images".
    var pictures: Pictures {
        switch vision.value {
        case true?: .seen
        case false?: .blind("\(id) can't see images")
        case nil: .unsure("\(id) may not see images")
        }
    }
}

extension ChatCapabilities {
    /// What the harness can do with this model: no pictures for a model known not to see them. A model that nothing says
    /// of keeps them, with the composer's warning (`ModelProfile.pictures`).
    func following(_ profile: ModelProfile) -> ChatCapabilities {
        var can = self
        if profile.vision.value == false { can.images = false }
        return can
    }
}

extension PickerState {
    /// The profile of the model a chat runs on, from the list of the chat's engine, and from the model's family alone while
    /// that is not known.
    func profile(of chat: OpenChat, model: String? = nil) -> ModelProfile {
        let id = model ?? chat.conversation?.model ?? chat.model
        // A chat from last time has no engine until it goes on, which it does on the one chosen now: what that one's
        // list says of the model holds for it meanwhile, its window too.
        return ModelProfile.of(id, in: catalog(of: chat))
    }

    /// What a chat in the Chat view can do with its model now: its harness's capabilities, and pictures only for a model
    /// that may see them. The composer asks this rather than the conversation's own `capabilities`.
    func capabilities(of chat: OpenChat) -> ChatCapabilities {
        (chat.conversation?.capabilities ?? .standard(chat.tool)).following(profile(of: chat))
    }
}

/// What a model's name says of it, for engines that do not say. Names are matched in lower case, with the engine's
/// architecture after them where it gives one: "qwen3-coder-30b-a3b-instruct qwen3_moe".
enum ModelFamily {
    struct Guess: Equatable, Sendable {
        var vision: Bool?
        var tools: Bool?
        var thinking: ModelProfile.Thinking?
        var style = ModelProfile.Style.unknown
        var efforts: [String] = []
    }

    /// The models known to see no pictures, each by the versions that are out and were made for text alone. A newer one of
    /// the same family may see, as Qwen3.5, Kimi K2.5 and Devstral Small 2 do where the ones before did not, so a version
    /// that is not here says nothing: a model is not called blind for its family's name. Nor for its architecture, which a
    /// newer model can share with an older one: these are looked for in its own name alone.
    private static let sightless = [
        #"qwen-?2\.5"#,
        // Qwen3 and its sizes ("qwen3-8b", "qwen3-1.7b", "qwen3-4bit"), and not "qwen3.8" or "qwen3-5-9b".
        #"^(?!.*qwen-?3(\.\d|-\d(?![\d.]*b))).*qwen-?3(?!\d)"#,
        "qwq", "deepseek-r1", #"deepseek-v3(\.[12])?(?![.\d])"#, "deepseek-coder", #"glm-?4\.[567](?!\d)"#,
        #"gpt-oss(-safeguard)?[-:](20b|120b)"#, #"minimax-(text-01|m1|m2(\.[157])?)(?![.\d])"#, #"kimi-k2(?![.\d]|-\d(?!\d))"#,
        #"devstral-(small|medium)-25(05|07)"#, #"nemotron-(nano-(9b|12b)|3-(nano|super))|llama-3\.[13]-nemotron"#,
        #"granite-?(3\.[0-3]|4(\.0)?)(?![.\d])"#, #"phi-?4(?![.\d])"#, #"codestral[-:](22b|mamba|25\d\d)"#, #"starcoder2?(?!\d)"#,
    ]

    static func guess(_ name: String) -> Guess {
        let text = name.lowercased().replacingOccurrences(of: "_", with: "-")
        let own = String(text.prefix { $0 != " " })
        func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }
        var guess = Guess()

        // Pictures. A name that says vision says it plainly; families that see without saying so are listed.
        if has("-vl", "vl-", " vl", "vlm", "vision", "llava", "pixtral", "smolvlm", "moondream", "minicpm-v", "internvl",
               "-omni", "kimi-vl", "multimodal", "deepseek-ocr", "paligemma", "idefics")
            || text.range(of: #"glm-?4\.\d+v"#, options: .regularExpression) != nil
            || text.range(of: #"gemma-?3(?!-?(1b|270m))|gemma-?3n|gemma-?4"#, options: .regularExpression) != nil
            || has("llama-4", "llama4", "mistral-small-3.1", "mistral-small-3.2", "mistral-small-2503", "mistral-small-2506",
                   "magistral-small-2509", "magistral-medium-2509") {
            guess.vision = true
        } else if sightless.contains(where: { own.range(of: $0, options: .regularExpression) != nil }) {
            guess.vision = false
        }

        // Thinking, and how it is written.
        if has("gpt-oss") {
            guess.thinking = .always
            guess.style = .harmony
            guess.efforts = ["low", "medium", "high"]
        } else if has("thinking", "qwq", "deepseek-r1", "-r1-", "-r1", "r1-distill", "magistral", "phi-4-reasoning",
                      "phi-4-mini-reasoning", "exaone-deep", "minimax-m2", "olmo-3-think", "-think") {
            guess.thinking = .always
            guess.style = .tags
        } else if has("coder", "instruct-2507", "devstral", "codestral", "starcoder") {
            guess.thinking = ModelProfile.Thinking.none
        } else if has("qwen3", "glm-4.5", "glm-4.6", "glm-4.7", "glm-5", "deepseek-v3.1", "deepseek-v3.2", "deepseek-v4",
                      "hunyuan-a13b", "seed-oss", "granite-4", "nemotron-3", "nemotron-nano") {
            guess.thinking = .switchable
            guess.style = .tags
        } else if has("gemma", "llama", "mistral", "phi-3", "qwen2", "granite") {
            guess.thinking = ModelProfile.Thinking.none
        }

        // Tools: today's coding and agent families are made for them.
        if has("qwen2.5", "qwen3", "gpt-oss", "devstral", "glm-4", "glm-5", "kimi-k2", "minimax-m2", "mistral-small", "magistral",
               "llama-3.1", "llama-3.3", "llama-4", "deepseek-v3", "deepseek-v4", "granite-4", "nemotron", "hermes", "seed-oss") {
            guess.tools = true
        }
        return guess
    }
}
