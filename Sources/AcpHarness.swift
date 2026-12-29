import Foundation

/// What the app knows of each harness that it drives over ACP, the Agent Client Protocol (see `AcpEngine`): its modes
/// in words that say what each does, and the app's mode each is nearest to. The agent says its own modes as a session
/// begins; these are for the chat before then, and for words where the agent's say too little, as Hermes Agent's,
/// whose modes are about edits alone while it runs commands without asking.
enum AcpHarness {
    private static let copilotModes = "https://agentclientprotocol.com/protocol/session-modes#"

    /// The modes the harness offers, as the app knows them, in its order. Empty for a harness that is not driven over
    /// ACP, or that has none.
    static func modes(_ harness: String) -> [ChatModeOption] {
        known[harness] ?? []
    }

    /// A mode the agent offers, in the app's words where it knows the mode, else in the agent's. The app knows a harness's
    /// modes by their ids, as its recorded sessions say them, and never guesses from a name what another one does: an
    /// "auto" may be the mode that never asks, and a "yolo" one that does.
    static func mode(_ id: String, name: String, description: String?, harness: String) -> ChatModeOption {
        if let known = known[harness]?.first(where: { $0.id == id }) { return known }
        let named = name.isEmpty || name == id ? ChatPermissionMode.title(id) : name
        return ChatModeOption(id: id, name: named, description: description.flatMap { $0.isEmpty ? nil : $0 }, nearest: nil)
    }

    // MARK: How far a mode goes

    /// The app's modes from the one that goes least far without asking to the one that goes furthest.
    static let reaches: [ChatPermission] = [.plan, .ask, .acceptEdits, .auto, .bypass]

    /// How far a mode goes without asking, as its place in `reaches`: one of the harness's, by the app's mode it is
    /// nearest to, or one of the app's. Nil for a mode the app does not know, which may go as far as any.
    static func reach(_ permission: ChatPermission, in modes: [ChatModeOption], harness: String) -> Int? {
        let own = modes.first { $0.id == permission.rawValue } ?? known[harness]?.first { $0.id == permission.rawValue }
        let nearest = own.map(\.nearest) ?? (reaches.contains(permission) ? permission : nil)
        return nearest.flatMap { reaches.firstIndex(of: $0) }
    }
    /// The mode a chat goes on in when its agent has none like the chat's and runs in one that may ask less, or that the
    /// app does not know: of the ones it offers that the app knows, the one nearest below the chat's.
    static func fallback(_ permission: ChatPermission, in modes: [ChatModeOption], harness: String) -> ChatModeOption? {
        let most = reach(permission, in: modes, harness: harness) ?? 0
        return modes.compactMap { mode in reach(mode.permission, in: modes, harness: harness).map { (mode, $0) } }
            .filter { $0.1 <= most }.max { $0.1 < $1.1 }?.0
    }
    /// What a chat says of modes that the app does not know, once it is in one it knows, or after the agent went to one.
    static func modeUnknown(_ harness: String, _ names: [String], stays: String) -> String {
        "This version of \(Harness.named(harness).name) has " + (names.count == 1 ? "a mode" : "modes") + " that Shellstar doesn’t know ("
            + names.joined(separator: ", ") + "), so the chat is in \(stays), which asks as much or more than the one you chose."
    }
    static func modeStrayed(_ harness: String, _ name: String) -> String {
        "\(Harness.named(harness).name) changed to \(name), a mode that Shellstar doesn’t know. It may ask less than the one you chose."
    }

    /// A mode by the name the composer's menu gives it.
    static func modeName(_ permission: ChatPermission, in modes: [ChatModeOption], harness: String) -> String {
        modes.first { $0.id == permission.rawValue }?.name ?? ChatPermissionMode.named(permission, harness: harness).title
    }

    /// Why a chat does not start when its agent can't be put in the chat's mode, and runs in one that may ask less:
    /// as the person's own settings for the harness may begin it in one that never asks.
    static func modeRefused(_ harness: String, chosen: String, running: String?, why: String?) -> ChatSetupProblem {
        let name = Harness.named(harness).name
        let said = why.map { ": " + $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))) } ?? ""
        return ChatSetupProblem(
            title: "\(name) can’t start in \(chosen)",
            words: (running.map { "\(name) runs in \($0)" } ?? "\(name) doesn’t say which mode it runs in") + " and couldn’t be put "
                + "in \(chosen)\(said). Shellstar doesn’t start a chat in a mode that may ask less than the one you chose.",
            advice: "Choose another mode for the chat, or change the mode \(name)’s own settings start it in, then send the message again.")
    }

    /// Why a chat does not start when its agent runs another model than the chat's and can't be put on it: as a session
    /// gone on with keeps the model it had, which may be a cloud provider's.
    static func modelRefused(_ harness: String, chosen: String, running: String?, why: String?) -> ChatSetupProblem {
        let name = Harness.named(harness).name
        let said = why.map { ": " + $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))) } ?? ""
        return ChatSetupProblem(
            title: "\(name) can’t run \(chosen)",
            words: (running.map { "\(name) runs \($0)" } ?? "\(name) runs another model") + " in this conversation and couldn’t be put on "
                + "\(chosen)\(said). Shellstar doesn’t send your message to a model other than the one you chose, which may not run on this Mac.",
            advice: "Choose another model for the chat, or open the conversation in \(name)’s terminal and change its model there, then send the message again.")
    }
    /// Why a conversation can't be gone on with that ran before on a model the agent can't start now, as a cloud
    /// provider's without its key: Goose and Oh My Pi start that one as they load it, before it can be put on the chat's.
    /// In their terminals it goes on with the chat's model. Nil for words that say something else.
    static func earlierRefused(_ harness: String, _ words: String) -> ChatSetupProblem? {
        guard let said = words.firstMatch(of: /^(?:Failed to get provider while loading ACP session: (?<why>.+)|(?<model>Could not restore model .+))/),
              let why = said.output.why ?? said.output.model else { return nil }
        let name = Harness.named(harness).name
        return ChatSetupProblem(
            title: "\(name) can’t open this conversation",
            words: "It ran before on a model that \(name) can’t start now: \(why.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))).",
            advice: "Open the conversation in \(name)’s terminal and send a message there. It goes on with this chat’s model, and opens here after that.")
    }
    /// Why OpenCode 1's chat can't start where it was given no port: it works through a server of its own, looks for it at
    /// its usual port, and a chat that is held has that one shut (`LocalServices.shut`). The app gives version 1 a port, and
    /// 2 has no word for one: so another OpenCode answered before the start than the one that started, as with a script that
    /// chooses the version by a file the chat may not read. Nil for words that say something else.
    static func serverLost(_ harness: String, version: String, _ words: String) -> ChatSetupProblem? {
        guard harness == "opencode", version.hasPrefix("1."), words.contains("OpenCode service failure") else { return nil }
        return ChatSetupProblem(
            title: "OpenCode can’t reach its own server",
            words: "OpenCode \(version) started, and got no answer from the server it works through on this Mac.",
            advice: "That happens when this Mac has more than one OpenCode and another version answered before the start. “which -a opencode” in the Terminal app lists them.")
    }
    /// Why a harness's start may take minutes, in words, and nil where nothing holds it up: OpenCode 1 with plugins or tools of
    /// the person's own waits for its library (see `OpenCodePackage`), before its first answer and again before the
    /// conversation. It goes on by itself then, and so does the chat: it is no version that the Chat view can't follow.
    static func fetching(_ harness: String, folder: String, base: [String: String] = env, version: String? = OpenCodePackage.version) -> String? {
        guard harness == "opencode", OpenCodePackage.fetches(folder: folder, base: base, version: version) else { return nil }
        return "OpenCode is still fetching its plugin library from npm, for the plugins or tools of your own. Without internet it gives up after some minutes, and the chat goes on by itself."
    }
    /// How long such a start may take, and how long before the chat says why.
    static let fetchPatience = Duration.seconds(900), fetchLull = Duration.seconds(8)

    /// What a chat says once of an agent that doesn't say which model it runs.
    static func modelUnsaid(_ harness: String) -> String {
        "\(Harness.named(harness).name) doesn’t say which model it runs, so Shellstar can’t confirm that it is the one this chat shows."
    }

    // MARK: Starting it

    /// The harnesses the app drives over ACP in the Chat view.
    static let harnesses: Set<String> = ["copilot", "qwen", "vibe", "omp", "goose", "opencode", "hermes"]

    /// The words that start the harness as an ACP agent on its standard input and output, as they go after "--".
    /// Mistral Vibe's agent is a program of its own, `vibe-acp`, and Hermes Agent's `hermes acp`, which their
    /// recipes and the launcher start for the word "acp" (see `EngineRecipes` and `acp_shim` in the launcher).
    /// Oh My Pi asks before each tool, as the other agents do, and the session's mode says when not to.
    static func words(_ harness: String) -> [String] {
        switch harness {
        case "copilot": ["--acp", "--stdio"]
        case "qwen": ["--acp"]
        case "omp": ["--mode", "acp", "--approval-mode", "always-ask"]
        case "goose", "opencode", "vibe", "hermes": ["acp"]
        default: []
        }
    }

    /// The words that start the harness in its terminal in the mode the chat had in the Chat view, where its terminal
    /// has an option for it: Copilot CLI's `--mode`, Qwen Code's `--approval-mode`, Mistral Vibe's `--approval-policy`
    /// and OpenCode's `--agent`. The chat's permission is the agent's own mode, or one of the app's, which goes as the
    /// mode nearest to it. Oh My Pi, Goose and Hermes Agent start in their own default.
    static func terminalWords(_ harness: String, permission: ChatPermission) -> [String] {
        let known = modes(harness)
        guard let mode = known.first(where: { $0.id == permission.rawValue })?.id
                ?? known.first(where: { $0.nearest == permission })?.id else { return [] }
        let words: [String]
        switch harness {
        case "copilot":
            let word = mode.hasPrefix(copilotModes) ? String(mode.dropFirst(copilotModes.count)) : mode
            words = word == "agent" ? [] : ["--mode", word]
        case "qwen": words = ["--approval-mode", mode]
        case "vibe": words = ["--approval-policy", mode]
        case "opencode": words = ["--agent", mode]
        default: words = []
        }
        return words.allSatisfy(ChatHistory.plain) ? words : []
    }

    // MARK: What it says

    /// The model on the chat's engine that one of the agent's models runs, or nil for one the engine does not
    /// serve, such as Copilot's Auto, OpenCode's own free models and Mistral's. Each harness names the engine's model
    /// in its own way: by its provider ("shellstar/…", "omlx/…", Hermes Agent's "custom:…"), by Mistral Vibe's alias
    /// for the address and model (whose name is the model), or as Qwen Code does, "$runtime|openai|…(openai)". Goose
    /// lists the models it knows of its provider, which are no engine's, beside the one it runs, `current`. An "omlx" beside
    /// the app's own provider among `listed` is one of the person's, on whatever server they gave it, and not the chat's.
    static func engineModel(_ id: String, name: String, harness: String, current: String? = nil, listed: [String] = []) -> String? {
        switch harness {
        case "goose":
            return id == current ? id : nil
        case "vibe":
            return id.hasPrefix(Recipe.provider + "-") || id.hasPrefix("omlx-") ? (name.isEmpty ? nil : name) : nil
        case "qwen":
            guard id.hasPrefix("$runtime|"), let last = id.split(separator: "|").last else { return nil }
            var model = String(last)
            if model.hasSuffix(")"), let open = model.lastIndex(of: "(") { model = String(model[..<open]) }
            return model.isEmpty ? nil : model
        default:
            if id.hasPrefix("omlx/"), listed.contains(where: { $0.hasPrefix(Recipe.provider + "/") }) { return nil }
            let model = bare(model: id)
            return model != id && !model.isEmpty ? model : nil
        }
    }

    /// A model without the providers before its name. Hermes Agent 1.0 names one of a named custom provider by both:
    /// "custom:omlx:<model>".
    private static func bare(model id: String) -> String {
        let prefixes = [Recipe.provider + "/", "omlx/", "custom:", "omlx:", Recipe.provider + ":"]
        var model = Substring(id)
        while let prefix = prefixes.first(where: { model.hasPrefix($0) }) { model = model.dropFirst(prefix.count) }
        return String(model)
    }

    /// Whether an agent's model, by the name the engine has for it (`engineModel`), is the engine's `model`, whose own
    /// name may begin as a provider's does ("omlx/…").
    static func same(_ said: String, _ model: String) -> Bool {
        said.lowercased() == model.lowercased() || bare(model: said).lowercased() == bare(model: model).lowercased()
    }

    /// The agent's id for a model of the chat's engine that it does not list, by the form of the one it runs: Goose
    /// takes any by its name, and lists the running one alone of an engine's; Hermes Agent lists a custom endpoint's running
    /// one alone. Nil where there is none to go by, and for Mistral Vibe, whose aliases can't be made up.
    static func modelID(_ model: String, like current: String?, harness: String) -> String? {
        switch harness {
        case "goose":
            return model
        case "vibe":
            return nil
        default:
            guard let current, let running = engineModel(current, name: "", harness: harness, current: current) else { return nil }
            if harness == "qwen" {
                guard let bar = current.lastIndex(of: "|"), let end = current.lastIndex(of: "(") else { return nil }
                return String(current[...bar]) + model + current[end...]
            }
            return String(current.dropLast(running.count)) + model
        }
    }

    /// The providers under which a harness runs the chat's engine, by the ids of its `provider` option, the one to put a
    /// session on first. Goose keeps a session's provider with it, and one from its terminal may be a cloud's; its recipe
    /// sets the engine up as OpenAI's, and "goose" is the one its recipe names. Nil for a harness whose models say it.
    static func engineProviders(_ harness: String) -> [String]? { harness == "goose" ? ["openai", "goose"] : nil }

    /// How the agent takes a message while a turn runs, seen in the VM on 27 December 2026 with Copilot CLI 1.0.129, Qwen Code
    /// 0.30.3, Mistral Vibe 3.2.4 and 3.2.9, Oh My Pi 19.7.0, Goose 1.63.0, OpenCode 1.19.6 and 2.6.7, and Hermes Agent 1.0.4. In each of
    /// these ways the model's next request has all that the one before had, and the message after it.
    enum Adding: Equatable, Sendable {
        /// A second prompt joins the turn (OpenCode). Both are answered at its end.
        case joins
        /// A request of its own for it, with the run's id (Goose), and a message of the person's said back as the model reads it.
        case steers
        /// A prompt that begins with /steer, answered at once (Hermes Agent). It takes words alone.
        case command
        /// The agent asks the app for what waits, after each step (Qwen Code).
        case asks
        /// It has no way: a second prompt is refused (Mistral Vibe) or cancels the turn (Copilot CLI, Oh My Pi). So the prompt is
        /// cancelled once a step has ended, and the message goes in its place. What the step did stays, and the model reads the same
        /// as if the agent had taken the message itself: Vibe's own terminal has it so.
        case between
    }
    static func adding(_ harness: String, version: String = "") -> Adding {
        switch harness {
        // OpenCode 2 refuses a second prompt (2.6.7).
        case "opencode": version.hasPrefix("1.") || version.isEmpty ? .joins : .between
        case "goose": .steers
        case "hermes": .command
        case "qwen": .asks
        default: .between
        }
    }
    /// Goose's id of its run, where an update of the session says it: null once none goes on.
    static func run(_ update: AcpJSON) -> AcpJSON? { update["_meta"]?["goose"]?["activeRunId"] }
    /// Whether Goose says a message of the person's back that it was given while it worked.
    static func steered(_ update: AcpJSON) -> Bool { update["_meta"]?["goose"]?["steer"]?.bool == true }
    /// Hermes Agent's word that it has the message, or that a Stop kept it from the model, which it says in the reply. The composer has it then.
    static func addedWords(_ harness: String, _ text: String) -> Bool {
        harness == "hermes" && ["\u{23E9} Steer queued for the active turn: ", "Your /steer was not sent because the turn was stopped: "].contains(where: text.hasPrefix)
    }

    /// Words an agent says in its reply that only say the turn was stopped, which the column says already: Copilot
    /// CLI's "Info: Operation cancelled by user", glued to the reply it cut short.
    static func stopWords(_ harness: String, _ text: String) -> Bool {
        harness == "copilot" && text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
            .caseInsensitiveCompare("Info: Operation cancelled by user") == .orderedSame
    }

    /// A tool call's title as the card shows it.
    static func title(_ text: String) -> String? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? nil : line
    }

    /// The same, without what the row's verb says already: Qwen Code's tool before a colon ("ReadFile: notes.txt",
    /// "WriteFile: Writing to notes.txt") and a command's purpose after it in brackets, as its input has it; Goose's
    /// tool before a middle dot ("shell · ls"). OpenCode asks for a file outside the project by its folder's name.
    static func title(_ text: String, harness: String, tool: String?, input: AcpJSON?) -> String? {
        guard var line = title(text) else { return nil }
        switch harness {
        case "qwen":
            if let colon = line.range(of: ": "), line[..<colon.lowerBound].allSatisfy({ $0.isLetter || $0.isNumber }),
               line.first?.isUppercase == true {
                let rest = line[colon.upperBound...].trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { line = rest.hasPrefix("Writing to ") ? String(rest.dropFirst("Writing to ".count)) : rest }
            }
            if let purpose = input?["description"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !purpose.isEmpty,
               line.hasSuffix(" (\(purpose))") {
                line = String(line.dropLast(purpose.count + 3))
            }
        case "opencode":
            if let file = input?["filepath"]?.string, let folder = input?["parentDir"]?.string, line == folder { line = file }
        case "goose":
            if let tool, !tool.isEmpty, line.hasPrefix(tool + " · "), line.count > tool.count + 3 {
                line = String(line.dropFirst(tool.count + 3))
            }
        default:
            break
        }
        return title(line)
    }

    /// Whether a title says only what the row's verb says of a call about a file: its kind or its tool's name, as
    /// Qwen Code's first "Edit" and Goose's "edit". Its file says more, once the agent names it.
    static func bare(_ title: String, tool: String?, kind: ChatToolCall.Kind?) -> Bool {
        let said = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Mistral Vibe calls a tool whose call it refused by its own name for it: "file_system.edit".
        if let tool = tool?.lowercased(), !tool.isEmpty, tool.wholeMatch(of: /[a-z_]+/) != nil, said.wholeMatch(of: /[a-z_]+\.[a-z_]+/) != nil, said.hasSuffix("." + tool) { return true }
        let words: [String] = switch kind {
        case .edit?: ["edit", "delete", "move", "write"]
        case .read?: ["read"]
        default: []
        }
        return !words.isEmpty && (words.contains(said) || said == tool?.lowercased())
    }

    /// Whether the `size` an agent's usage says is the model's context window, which the line under the chat counts the
    /// conversation against. Mistral Vibe's is where it compacts the conversation, and Copilot CLI's what is left of
    /// the window after room for the reply: parts of the window, which the line would say beside the model's whole
    /// window in the composer ("6K of 69K" by "128K"). For them the line says the model's window, as for Claude Code,
    /// which compacts before its window is full too.
    static func sizeIsWindow(_ harness: String) -> Bool { !["vibe", "copilot"].contains(harness) }
    /// Whether `usage_update` counts the newest request's prompt alone. OpenCode's and Oh My Pi's is that request's input, and Copilot CLI
    /// counts before it asks. The others' has the reply in it (all tried with a model that thinks, 28 December 2026).
    static func countsPrompt(_ harness: String) -> Bool { ["opencode", "omp", "copilot"].contains(harness) }

    /// An option of a permission request in the app's words, as the card's buttons are in Title Case. Nil where the
    /// app's own words for its kind say it: an option named by its id alone, as Goose's are ("allow_once"), and "Allow
    /// once", "Always allow", "Reject" and the like. A refusal that is remembered is "Always Deny", as the app's Deny
    /// is for this once. The rest in Title Case, with a session called a chat as the app does ("Allow This Command for
    /// This Chat", Mistral Vibe's "Allow for remainder of this session (this exact command)"), and what follows a colon
    /// as the agent wrote it (Qwen Code's "Always Allow in This Project: echo *").
    static func label(_ name: String?, id: String, kind: ChatApprovalChoice.Kind) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name != id else {
            return kind == .rejectAlways ? "Always Deny" : nil
        }
        let plain = name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
        switch kind {
        case .allowOnce where ["allow", "allow once", "approve", "approve once", "yes", "once"].contains(plain): return nil
        case .allowAlways where ["always allow", "allow always", "always"].contains(plain): return nil
        case .rejectOnce where ["deny", "reject", "reject once", "deny once", "no", "decline", "cancel"].contains(plain): return nil
        case .rejectAlways where ["always deny", "always reject", "reject always", "deny always", "never"].contains(plain): return "Always Deny"
        default: break
        }
        var head = name, tail = ""
        if let colon = name.range(of: ": ") { head = String(name[..<colon.lowerBound]); tail = String(name[colon.lowerBound...]) }
        var words = head.lowercased()
        for (said, meant) in [("allow for remainder of this session (this exact command)", "allow this command for this chat"),
                              ("always allow (this exact command)", "always allow this command"),
                              ("for remainder of this session", "for this chat"), ("in this session", "for this chat"),
                              ("for this session", "for this chat"), ("for the session", "for this chat"),
                              ("in project", "in this project"), ("for user", "in all projects")]
        where words.contains(said) {
            words = words.replacingOccurrences(of: said, with: meant)
        }
        // A word the agent wrote with a capital inside it keeps it ("OpenCode").
        let kept = Dictionary(head.split(separator: " ").map { (String($0).lowercased(), String($0)) }) { first, _ in first }
        let minor: Set<String> = ["a", "an", "the", "and", "or", "for", "in", "on", "at", "to", "by", "of", "as", "with"]
        // What is in quotes is the agent's command or path, as it wrote it (Mistral Vibe's `starting with "touch"`).
        let quotes: [Character: Character] = ["\"": "\"", "“": "”", "‘": "’", "'": "'", "`": "`"]
        var closing: Character?
        let titled = words.split(separator: " ").enumerated().map { index, word -> String in
            let word = String(word)
            let own = kept[word] ?? word
            if let close = closing {
                if own.last == close || own.dropLast().last == close { closing = nil }
                return own
            }
            if let open = own.first, let close = quotes[open] {
                if own.count == 1 || !(own.dropFirst().contains(close)) { closing = close }
                return own
            }
            if own.dropFirst().contains(where: \.isUppercase) { return own }
            if index > 0, minor.contains(word) { return word }
            guard let first = word.firstIndex(where: \.isLetter) else { return word }
            return word.replacingCharacters(in: first...first, with: word[first].uppercased())
        }
        return titled.joined(separator: " ") + tail
    }

    /// Whether an answer that is remembered is for every project of the person's: Qwen Code's "Always Allow for user: echo *".
    static func everywhere(_ name: String?, id: String?) -> Bool {
        id == "proceed_always_user" || name?.lowercased().hasPrefix("always allow for user") == true
    }

    /// The tool's name, where the agent says it: Qwen Code's `_meta.toolName`, Mistral Vibe's `_meta.tool_name`,
    /// Goose's `_meta.goose.toolCall.toolName`, Oh My Pi's `name`.
    static func toolName(_ update: AcpJSON) -> String? {
        let meta = update["_meta"]
        return meta?["toolName"]?.string ?? meta?["tool_name"]?.string ?? meta?["goose"]?["toolCall"]?["toolName"]?.string
            ?? update["name"]?.string
    }

    /// The tool that starts an agent, by OpenCode's name for it, and whether a call's input is one's: what kind of agent, and
    /// what it is to do. Copilot CLI, whose tool has the same name, says only the input too.
    static let starting = "task"
    static func starts(_ input: AcpJSON?) -> Bool {
        (input?["subagent_type"]?.string ?? input?["agent_type"]?.string) != nil && (input?["prompt"]?.string != nil || input?["description"]?.string != nil)
    }

    /// What Hermes Agent sets subagents to do: it says the tool in the title of the call alone, "delegate_task: 2 tasks: Look at … | Test …", and calls it a command.
    static func delegated(_ update: AcpJSON, _ harness: String) -> String? {
        guard harness == "hermes", let title = update["title"]?.string, title.hasPrefix("delegate_task: ") else { return nil }
        let tasks = title.dropFirst("delegate_task: ".count).trimmingCharacters(in: .whitespacesAndNewlines)
        // The same tool looks after those at work: "list", "stop sa-0-a2db8145".
        let words = tasks.split(separator: " ", maxSplits: 2)
        if let first = words.first, ["list", "steer", "stop", "continue"].contains(first), words.count == 1 || words[1].hasPrefix("sa-") { return nil }
        return tasks.isEmpty ? nil : TerminalText.plain(tasks, limit: 200)
    }

    /// The questions of a permission request that is Qwen Code's way to ask them (`ask_user_question`), as parts.
    static func question(_ call: AcpJSON) -> [ChatQuestion.Part]? {
        let meta = call["_meta"]
        guard meta?["qwenInteractionKind"]?.string == "user_question" || meta?["toolName"]?.string == "ask_user_question" else { return nil }
        let asked = call["rawInput"]?["questions"]?.array ?? meta?["qwenQuestions"]?.array ?? []
        return asked.compactMap { question in
            guard let text = question["question"]?.string, !text.isEmpty else { return nil }
            let header = question["header"]?.string
            return ChatQuestion.Part(header: header?.isEmpty == false ? header : nil, text: text,
                                     choices: (question["options"]?.array ?? []).compactMap { option in
                                         option["label"]?.string.map { label in
                                             let detail = option["description"]?.string
                                             return ChatQuestion.Choice(label: label, detail: detail?.isEmpty == false ? detail : nil)
                                         }
                                     },
                                     multiple: question["multiSelect"]?.bool ?? false)
        }
    }

    /// The to-do list a tool writes, for an agent that keeps it as a tool's input (OpenCode's `todowrite`) rather
    /// than as the session's plan.
    static func todos(tool: String, input: AcpJSON) -> [ChatTodo]? {
        // Some models write the list as a text. The harness refuses it, and what the model meant is plain all the same.
        let given = input["todos"]?.array ?? input["todos"]?.string.flatMap { (try? JSONDecoder().decode(AcpJSON.self, from: Data($0.utf8)))?.array }
        guard let list = given, !list.isEmpty, list.allSatisfy({ $0["content"]?.string != nil }) else { return nil }
        return Acp.todos(.array(list))
    }

    /// The changes an edit made, for an agent that sends no diff with it: from the diff in its raw output (Oh My
    /// Pi's), else from what its input says to write or to replace (Goose's, Oh My Pi's write). A file written whole
    /// is new only where `existed` says it was not there as the call began; else it was written over.
    static func diffs(input: AcpJSON?, output: AcpJSON?, existed: (String) -> Bool? = { _ in nil }) -> [DiffModel] {
        let path = input.flatMap(path) ?? output?["details"]?["resolvedPath"]?.string
        if let text = output?["details"]?["diff"]?.string, !text.isEmpty {
            let parsed = DiffModel.parse(text, path: path)
            if !parsed.isEmpty { return parsed }
        }
        guard let input, let path else { return [] }
        if let content = (input["content"] ?? input["file_text"])?.string {
            return [DiffModel.writing(content, path: path, existed: existed(path))]
        }
        for (old, new) in [("before", "after"), ("old_string", "new_string"), ("oldString", "newString"), ("old_str", "new_str")] {
            if let before = input[old]?.string, let after = input[new]?.string, before != after {
                return [DiffModel.replacing(before, with: after, path: path)]
            }
        }
        return []
    }

    /// The file a tool's input is about.
    static func path(_ input: AcpJSON) -> String? {
        for key in ["path", "file_path", "filePath", "fileName"] {
            if let path = input[key]?.string, path.hasPrefix("/") { return path }
        }
        return nil
    }

    private static let hermesCommands = "Runs commands without asking, unless it thinks them dangerous, and tools of your MCP servers in any case."

    /// Whether the agent is told to cancel a turn a second time when the first did not end it soon. OpenCode's agent
    /// cancels by aborting the session in its own server, which now and then fails ("failed to abort ACP backing
    /// session") while the turn goes on; asked again, it aborts what runs by then. The program is ended only after that.
    static func cancelsAgain(_ harness: String) -> Bool { harness == "opencode" }

    /// Whether the turn that runs is cancelled before the agent's program is ended. Goose (1.63.0) goes on with a command that was
    /// cut off: in its mode "auto" it runs the command again as soon as the next message goes, and in the others it asks the model
    /// about it by itself as the conversation is opened. One that was cancelled it leaves alone. Hermes Agent (1.0.4) runs a command in
    /// a session of its own, which lives on when the agent is ended: a cancel ends it, and without one the next message waited until it
    /// was through.
    static func cancelsBeforeEnd(_ harness: String) -> Bool { ["goose", "hermes"].contains(harness) }

    /// What the agent's program gets in its environment for the Chat view, over what the chat's launch gives it, for a
    /// chat in `folder`. OpenCode's agents run commands and edit files without asking by default: its configuration
    /// of this run has them ask, as the composer's mode says, over the person's own rules (`OpenCodeRules`). The
    /// configuration the launch has already, with the app's browser in it, keeps the rest. One that the app cannot
    /// read stops the chat from starting, as OpenCode would then not ask. The person's shell files run after this:
    /// the same configuration, in a variable of the app's, lets the helper make it again over what they set.
    ///
    /// Oh My Pi goes on with a conversation only where every model it ran on is still there ("Could not restore model"),
    /// and its recipe registers the chat's alone: the ones that `session` ran on before are named for the recipe.
    static func environment(_ harness: String, existing: [String: String], folder: String, session: String? = nil,
                            places: AcpHistory.Places = AcpHistory.Places(), version: String? = OpenCodePackage.version) throws -> [String: String] {
        if harness == "omp", let session {
            let models = AcpHistory.ompModels(session, folder: folder, in: places.omp)
            return models.isEmpty ? [:] : [Recipe.ompEarlierVariable: try Recipe.text(models)]
        }
        guard harness == "opencode" else { return [:] }
        let variable = BrowserWiring.opencodeVariable
        let asks = OpenCodePackage.later(version)
        guard let config = OpenCodeRules.config(existing: existing[variable], files: OpenCodeRules.files(folder: folder, environment: existing),
                                                environment: existing, childrenAsk: asks) else { throw ChatEngineError.setup(OpenCodeRules.unreadable) }
        return [variable: config, OpenCodeRules.ownVariable: config].merging(asks ? [OpenCodeRules.asksVariable: "1"] : [:]) { one, _ in one }
    }

    /// What to know of a harness's agent before the first message, said once as a new conversation begins in the
    /// Chat view. Hermes Agent's modes are about edits alone: none makes it ask before a command, and neither does any
    /// setting of its own (`approvals.mode` is manual, smart or off, for the commands it thinks dangerous), so Ask
    /// First asks before edits there.
    static func caveat(_ harness: String) -> String? {
        harness == "hermes" ? "Hermes Agent asks before it edits files, in its Default mode. " + hermesCommands : nil
    }

    private static let known: [String: [ChatModeOption]] = [
        "copilot": [
            ChatModeOption(id: copilotModes + "agent", name: "Agent", description: "Asks before it changes files or runs commands", nearest: .ask),
            ChatModeOption(id: copilotModes + "plan", name: "Plan", description: "Plans first, and asks before it acts", nearest: .plan),
            ChatModeOption(id: copilotModes + "autopilot", name: "Autopilot", description: "Never asks, and works on until the task is done", nearest: .bypass),
        ],
        "qwen": [
            ChatModeOption(id: "plan", name: "Plan", description: "Reads and plans, and changes nothing", nearest: .plan),
            ChatModeOption(id: "default", name: ChatPermissionMode.askFirst, description: "Asks before each edit and each command", nearest: .ask),
            ChatModeOption(id: "auto-edit", name: ChatPermissionMode.acceptEdits, description: "Edits files without asking, asks before commands", nearest: .acceptEdits),
            ChatModeOption(id: "auto", name: "Auto", description: "Qwen Code decides what needs asking", nearest: .auto),
            ChatModeOption(id: "yolo", name: ChatPermissionMode.neverAsk, description: "YOLO: never asks before it acts", nearest: .bypass),
        ],
        "vibe": [
            ChatModeOption(id: "ask", name: ChatPermissionMode.askFirst, description: "Asks before each tool it runs", nearest: .ask),
            ChatModeOption(id: "accept-edits", name: "Accept Edits", description: "Edits files without asking, and asks for the rest", nearest: .acceptEdits),
            ChatModeOption(id: "auto-approve", name: ChatPermissionMode.neverAsk, description: "Auto Approve: never asks before it acts", nearest: .bypass),
        ],
        "omp": [
            ChatModeOption(id: "default", name: ChatPermissionMode.askFirst, description: "Asks before it acts", nearest: .ask),
            ChatModeOption(id: "plan", name: "Plan", description: "Reads and drafts a plan, and changes nothing", nearest: .plan),
        ],
        "goose": [
            ChatModeOption(id: "approve", name: ChatPermissionMode.askFirst, description: "Approve: asks before each tool it runs", nearest: .ask),
            ChatModeOption(id: "smart_approve", name: "Smart Approve", description: "Asks only before tools it thinks sensitive", nearest: .auto),
            ChatModeOption(id: "auto", name: ChatPermissionMode.neverAsk, description: "Auto: never asks before it acts", nearest: .bypass),
        ],
        "opencode": [
            ChatModeOption(id: "build", name: "Build", description: "Asks before edits, commands, web pages and MCP", nearest: .ask),
            ChatModeOption(id: "plan", name: "Plan", description: "Reads and plans, and changes nothing", nearest: .plan),
        ],
        "hermes": [
            ChatModeOption(id: "default", name: ChatPermissionMode.askFirst, description: "Asks before edits, not before most commands", nearest: .ask),
            ChatModeOption(id: "accept_edits", name: "Accept Edits", description: "Edits and most commands run without asking", nearest: .acceptEdits),
            ChatModeOption(id: "dont_ask", name: "Don't Ask", description: "Edits and most commands run, sensitive files ask", nearest: .auto),
        ],
    ]
}
