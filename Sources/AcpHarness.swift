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

    /// A mode the agent offers, in the app's words where it knows the mode, else in the agent's.
    static func mode(_ id: String, name: String, description: String?, harness: String) -> ChatModeOption {
        if let known = known[harness]?.first(where: { $0.id == id }) { return known }
        let named = name.isEmpty || name == id ? ChatPermissionMode.title(id) : name
        return ChatModeOption(id: id, name: named, description: description.flatMap { $0.isEmpty ? nil : $0 }, nearest: nearest(id))
    }

    /// The app's mode that a mode the app does not know comes nearest to, by its id.
    static func nearest(_ id: String) -> ChatPermission? {
        let word = id.lowercased()
        if word.contains("plan") { return .plan }
        if ["yolo", "bypass", "allow-all", "allow_all", "auto-approve", "auto_approve", "autopilot", "full"].contains(where: { word.contains($0) }) {
            return .bypass
        }
        if word.contains("accept") || word.contains("edit") { return .acceptEdits }
        if word.contains("auto") || word.contains("smart") || word.contains("dont") { return .auto }
        if ["default", "ask", "approve", "agent", "build", "manual", "normal"].contains(where: { word.contains($0) }) { return .ask }
        return nil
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
    /// lists the models it knows of its provider, which are no engine's, beside the one it runs, `current`.
    static func engineModel(_ id: String, name: String, harness: String, current: String? = nil) -> String? {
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
            // Hermes Agent 1.0 names a model of a named custom provider by both: "custom:omlx:<model>".
            let prefixes = [Recipe.provider + "/", "omlx/", "custom:", "omlx:", Recipe.provider + ":"]
            var model = Substring(id), stripped = false
            while let prefix = prefixes.first(where: { model.hasPrefix($0) }) { model = model.dropFirst(prefix.count); stripped = true }
            return stripped && !model.isEmpty ? String(model) : nil
        }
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
    /// tool before a middle dot ("shell · ls").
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
        case "goose":
            if let tool, !tool.isEmpty, line.hasPrefix(tool + " · "), line.count > tool.count + 3 {
                line = String(line.dropFirst(tool.count + 3))
            }
        default:
            break
        }
        return title(line)
    }

    /// Whether the `size` an agent's usage says is the model's context window, which the line under the chat counts the
    /// conversation against. Mistral Vibe's is where it compacts the conversation, and Copilot CLI's what is left of
    /// the window after room for the reply: parts of the window, which the line would say beside the model's whole
    /// window in the composer ("6K of 69K" by "128K"). For them the line says the model's window, as for Claude Code,
    /// which compacts before its window is full too.
    static func sizeIsWindow(_ harness: String) -> Bool { !["vibe", "copilot"].contains(harness) }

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
        let titled = words.split(separator: " ").enumerated().map { index, word -> String in
            let word = String(word)
            if let own = kept[word], own.dropFirst().contains(where: \.isUppercase) { return own }
            if index > 0, minor.contains(word) { return word }
            guard let first = word.firstIndex(where: \.isLetter) else { return word }
            return word.replacingCharacters(in: first...first, with: word[first].uppercased())
        }
        return titled.joined(separator: " ") + tail
    }

    /// The tool's name, where the agent says it: Qwen Code's `_meta.toolName`, Mistral Vibe's `_meta.tool_name`,
    /// Goose's `_meta.goose.toolCall.toolName`, Oh My Pi's `name`.
    static func toolName(_ update: AcpJSON) -> String? {
        let meta = update["_meta"]
        return meta?["toolName"]?.string ?? meta?["tool_name"]?.string ?? meta?["goose"]?["toolCall"]?["toolName"]?.string
            ?? update["name"]?.string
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
        guard let list = input["todos"]?.array, !list.isEmpty, list.allSatisfy({ $0["content"]?.string != nil }) else { return nil }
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

    private static let hermesCommands = "Runs commands without asking, unless it thinks them dangerous."

    /// Whether the agent is told to cancel a turn a second time when the first did not end it soon. OpenCode's agent
    /// cancels by aborting the session in its own server, which now and then fails ("failed to abort ACP backing
    /// session") while the turn goes on; asked again, it aborts what runs by then. The program is ended only after that.
    static func cancelsAgain(_ harness: String) -> Bool { harness == "opencode" }

    /// What the agent's program gets in its environment for the Chat view, over what the chat's launch gives it.
    /// OpenCode's Build agent, and the General one it hands tasks to, run commands and edit files without asking by
    /// default: its configuration of this run has them ask, as Build says it does, and has Plan ask before a command,
    /// as it changes nothing. They are each agent's own rules, which OpenCode reads after the defaults, its own and the
    /// person's, from every file; a top-level `permission` would come after Plan's refusal of edits, and undo it.
    /// The configuration the launch has already, with the app's browser in it, keeps the rest.
    static func environment(_ harness: String, existing: [String: String]) -> [String: String] {
        guard harness == "opencode" else { return [:] }
        let variable = BrowserWiring.opencodeVariable
        var config: [OrderedJSON.Member] = []
        if let text = existing[variable], !text.allSatisfy(\.isWhitespace) {
            // One that is not an object is left as it is, as the browser's wiring leaves it.
            guard case .object(let members)? = OrderedJSON.parse(text) else { return [:] }
            config = members
        }
        var agents: [OrderedJSON.Member] = []
        switch config[member: "agent"] {
        case nil: break
        case .object(let members)?: agents = members
        default: return [:]
        }
        for (name, tools) in opencodeAsks {
            var agent: [OrderedJSON.Member] = []
            if case .object(let members)? = agents[member: name] { agent = members }
            var rules: [OrderedJSON.Member] = []
            switch agent[member: "permission"] {
            case .object(let members)?: rules = members
            // OpenCode's own reading of the short form: one action for every tool.
            case .string(let action)?: rules = [.init("*", .string(action))]
            default: break
            }
            for tool in tools {
                rules.removeAll { $0.key == tool }
                rules.append(.init(tool, .string("ask")))
            }
            agent[member: "permission"] = .object(rules)
            agents[member: name] = .object(agent)
        }
        config[member: "agent"] = .object(agents)
        return [variable: OrderedJSON.object(config).text]
    }
    /// OpenCode's agents and the tools each asks before, in the Chat view: `edit` stands for every tool that writes.
    static let opencodeAsks: [(String, [String])] = [("build", ["edit", "bash"]), ("general", ["edit", "bash"]), ("plan", ["bash"])]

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
            ChatModeOption(id: "default", name: ChatPermissionMode.askFirst, description: "Qwen Code’s Default: asks before each edit and each command", nearest: .ask),
            ChatModeOption(id: "auto-edit", name: ChatPermissionMode.acceptEdits, description: "Qwen Code’s Auto Edit: edits files without asking, and asks for commands", nearest: .acceptEdits),
            ChatModeOption(id: "auto", name: "Auto", description: "Qwen Code decides what needs asking", nearest: .auto),
            ChatModeOption(id: "yolo", name: ChatPermissionMode.neverAsk, description: "Qwen Code’s YOLO: never asks before it acts", nearest: .bypass),
        ],
        "vibe": [
            ChatModeOption(id: "ask", name: ChatPermissionMode.askFirst, description: "Asks before each tool it runs", nearest: .ask),
            ChatModeOption(id: "accept-edits", name: "Accept Edits", description: "Edits files without asking, and asks for the rest", nearest: .acceptEdits),
            ChatModeOption(id: "auto-approve", name: ChatPermissionMode.neverAsk, description: "Vibe’s Auto Approve: never asks before it acts", nearest: .bypass),
        ],
        "omp": [
            ChatModeOption(id: "default", name: ChatPermissionMode.askFirst, description: "Asks before it acts", nearest: .ask),
            ChatModeOption(id: "plan", name: "Plan", description: "Reads and drafts a plan, and changes nothing", nearest: .plan),
        ],
        "goose": [
            ChatModeOption(id: "approve", name: ChatPermissionMode.askFirst, description: "Goose’s Approve: asks before each tool it runs", nearest: .ask),
            ChatModeOption(id: "smart_approve", name: "Smart Approve", description: "Asks only before tools it thinks sensitive", nearest: .auto),
            ChatModeOption(id: "auto", name: ChatPermissionMode.neverAsk, description: "Goose’s Auto: never asks before it acts", nearest: .bypass),
        ],
        "opencode": [
            ChatModeOption(id: "build", name: "Build", description: "Asks before it changes files or runs commands", nearest: .ask),
            ChatModeOption(id: "plan", name: "Plan", description: "Reads and plans, and changes nothing", nearest: .plan),
        ],
        "hermes": [
            ChatModeOption(id: "default", name: ChatPermissionMode.askFirst, description: "Asks before edits. " + hermesCommands, nearest: .ask),
            ChatModeOption(id: "accept_edits", name: "Accept Edits", description: "Edits project files without asking. " + hermesCommands, nearest: .acceptEdits),
            ChatModeOption(id: "dont_ask", name: "Don't Ask", description: "Edits files without asking, but for sensitive ones. " + hermesCommands, nearest: .auto),
        ],
    ]
}
