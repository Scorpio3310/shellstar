import Foundation

/// A command the person can give a chat in the Chat view, from the composer's `/` menu: one of the harness's own, a
/// prompt or a skill that goes to the model, or one the app answers with a panel of its own. Every engine says its
/// harness's commands in these words (`ChatEngine.commands`, `ChatEvent.commands`), so that the menu is the same for
/// all of them.
struct ChatCommand: Equatable, Hashable, Sendable, Identifiable {
    /// What choosing the command does.
    enum Kind: Hashable, Sendable {
        /// The harness runs it itself, or the engine does it with its program's own request (`ChatEngine.run`).
        case engine
        /// It becomes a prompt for the model: a custom command, a prompt file, a built-in that writes one.
        case prompt
        /// A skill, which the model runs.
        case skill
        /// The app shows its own panel or menu for it.
        case app(ChatPanel)
        /// Only the harness's terminal has it. Choosing it moves the chat to its terminal and types it there.
        case terminal
        /// A prompt the person kept (KeptPrompts.swift). Choosing it writes its words into the field, and sends nothing. It is
        /// none of the harness's: only the composer's list has it, never `ChatSessionController.commands`.
        case kept
    }
    /// Where the command comes from, as the harness says it.
    enum Source: String, Hashable, Sendable {
        /// The harness's own, or the app's.
        case builtIn
        /// The project's folder: `.claude/commands`, `.claude/skills`, `.agents/skills`.
        case project
        /// The person's own, for every project.
        case user
        case plugin
        /// One the harness installs with itself, such as Codex's system skills.
        case system
    }

    /// The name, without the slash.
    var name: String
    var description: String
    /// What may follow the name, in the harness's words: `[name]`, `<instructions>`. Empty for none.
    var argumentHint: String = ""
    /// Other names that run it, without the slash.
    var aliases: [String] = []
    var kind: Kind
    var source: Source = .builtIn
    /// Where a skill or a prompt file is, for an engine that passes it on by its path (Codex's `skill` input).
    var path: String? = nil
    /// A kept prompt's text, as far as its tooltip goes.
    var text = ""
    /// A kept prompt whose file can't be used: its row is grey, and its description says why.
    var unusable = false

    /// A harness can have the name of a kept prompt, and both stand in the list then.
    var id: String { kind == .kept ? "kept " + name : name }

    /// The line the harness takes for it, with what follows the name.
    func line(_ arguments: String = "") -> String {
        let words = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        return "/" + name + (words.isEmpty ? "" : " " + words)
    }
}

/// A panel or menu of the app's that a command opens instead of going to the harness (`ChatCommand.Kind.app`).
enum ChatPanel: String, Hashable, Sendable, CaseIterable {
    /// The composer's model menu.
    case model
    /// How much the model thinks, as the model's menu has it.
    case effort
    /// The rules the harness keeps for what it may do without asking, and the chat's mode.
    case permissions
    /// The harness's MCP servers, how each is doing.
    case mcp
    /// The skills the harness has.
    case skills
    /// The chat at a glance: harness, version, model, mode, folder.
    case status
    /// What the conversation takes of the context, and what it cost (the status bar's popover).
    case usage
    /// The project's earlier conversations of this harness.
    case resume
    /// A new name for the conversation.
    case rename
    /// A review of the changes, by the harness's own reviewer.
    case review
}

// MARK: How the menu shows a command

extension ChatCommand {
    /// The part of the `/` menu a command is listed in, in the menu's order.
    enum Group: Int, CaseIterable, Sendable, Comparable {
        case kept, conversation, settings, skills, terminal
        static func < (a: Group, b: Group) -> Bool { a.rawValue < b.rawValue }

        var title: String {
            switch self {
            case .kept: "Kept prompts"
            case .conversation: "Conversation"
            case .settings: "Settings"
            case .skills: "Skills and commands"
            case .terminal: "In Terminal"
            }
        }
    }

    /// What the tag on the right of its row says choosing it does. Nil for a command the harness runs itself.
    enum Tag: String, Sendable {
        case menu = "Menu", panel = "Panel", prompt = "Prompt", skill = "Skill", terminal = "Terminal"

        var symbol: String {
            switch self {
            case .menu: "chevron.up.chevron.down"
            case .panel: "rectangle.on.rectangle"
            case .prompt: "text.bubble"
            case .skill: "wand.and.stars"
            case .terminal: "terminal"
            }
        }
    }

    var tag: Tag? {
        switch kind {
        case .engine, .kept: nil
        case .prompt: .prompt
        case .skill: .skill
        case .app(let panel): panel == .model || panel == .effort ? .menu : .panel
        case .terminal: .terminal
        }
    }

    /// The commands about the conversation itself, in the order the menu lists them.
    static let conversationNames = ["compact", "clear", "new", "resume", "rename", "review", "context", "usage", "recap", "rewind",
                                    "goal", "loop", "fork", "export", "copy", "diff"]
    /// The commands that change how the harness works, in the menu's order.
    static let settingsNames = ["model", "permissions", "approvals", "mcp", "skills", "status", "effort", "fast", "config",
                                "output-style", "autocompact", "color", "focus", "reload-skills", "reload-plugins", "list-agents",
                                "auto-mode-setup", "agents", "hooks", "memory", "plugin", "add-dir", "statusline", "theme",
                                "personality", "experimental"]

    var group: Group {
        if kind == .kept { return .kept }
        if kind == .terminal { return .terminal }
        if case .prompt = kind { return .skills }
        if kind == .skill { return .skills }
        if Self.conversationNames.contains(name) { return .conversation }
        if Self.settingsNames.contains(name) { return .settings }
        if case .app = kind { return .settings }
        return .skills
    }

    /// Its symbol in the menu: one of its own for the harnesses' built-in commands, else its kind's.
    var symbol: String {
        if kind == .kept { return "bookmark" }
        if let own = Self.symbols[name] { return own }
        return switch kind {
        case .prompt: source == .project ? "folder" : "text.bubble"
        case .skill: "wand.and.stars"
        case .terminal: "terminal"
        case .app: "rectangle.on.rectangle"
        case .engine: "command"
        case .kept: "bookmark"
        }
    }

    static let symbols: [String: String] = [
        "compact": "arrow.down.right.and.arrow.up.left", "clear": "square.and.pencil", "new": "square.and.pencil",
        "resume": "clock.arrow.circlepath", "rename": "pencil", "review": "list.bullet.indent", "code-review": "list.bullet.indent",
        "security-review": "checkmark.shield", "context": "gauge.with.dots.needle.33percent", "usage": "chart.bar",
        "recap": "text.alignleft", "rewind": "arrow.uturn.backward", "goal": "flag", "loop": "repeat", "model": "cube",
        "permissions": "hand.raised", "approvals": "hand.raised", "mcp": "server.rack", "skills": "wand.and.stars",
        "status": "info.circle", "effort": "gauge.with.dots.needle.50percent", "fast": "hare", "config": "gearshape", "output-style": "textformat",
        "autocompact": "arrow.down.right.and.arrow.up.left", "color": "paintpalette", "focus": "scope",
        "reload-skills": "arrow.clockwise", "reload-plugins": "arrow.clockwise", "list-agents": "person.2",
        "init": "doc.badge.plus", "doctor": "stethoscope", "insights": "lightbulb", "release-notes": "doc.text",
        "login": "person.crop.circle", "logout": "rectangle.portrait.and.arrow.right", "hooks": "link", "memory": "brain.head.profile",
        "diff": "plus.forwardslash.minus", "fork": "arrow.triangle.branch", "export": "square.and.arrow.up",
    ]

    /// Whether it needs words after its name to do anything: its hint names one that is not optional, as `<model>`. Claude
    /// Code's /compact has "<optional custom summarization instructions>".
    var needsArguments: Bool { argumentHint.hasPrefix("<") && !argumentHint.contains("optional") || argumentHint.hasSuffix("=") }

    /// Whether `word` names it, by its name or an alias, without the slash.
    func named(_ word: String) -> Bool { name == word || aliases.contains(word) }
}

// MARK: The menu's list

extension ChatCommand {
    /// The `/` menu's list for a chat: what the engine says its harness has, with the app's own panels in place of the
    /// harness's commands that do the same, and those only the harness's terminal has. A harness's command the app
    /// answers itself keeps its description and aliases where the app has none of its own. Hidden ones are left out.
    static func menu(engine: [ChatCommand], harness: String, can: ChatCapabilities? = nil) -> [ChatCommand] {
        var list: [ChatCommand] = []
        var taken: Set<String> = []
        func add(_ command: ChatCommand) {
            guard !taken.contains(command.name), !hidden.contains(command.name), !command.name.hasPrefix("__") else { return }
            taken.insert(command.name)
            taken.formUnion(command.aliases)
            list.append(command)
        }
        let own = app(harness, can: can ?? .standard(harness), skills: engine.contains { $0.kind == .skill })
        for command in own {
            var command = command
            if let theirs = engine.first(where: { $0.named(command.name) }) {
                command.aliases = Array(Set(command.aliases + theirs.aliases).subtracting([command.name])).sorted()
            }
            // A harness that doesn't say what a chat used has the app's card for it.
            if command.name == "context" { command.aliases += ["usage", "cost"].filter { word in !engine.contains { $0.named(word) } } }
            add(command)
        }
        for command in engine { add(command) }
        for command in terminal(harness) where !engine.contains(where: { $0.named(command.name) }) { add(command) }
        // The harnesses' own commands in the app's words, short enough for the row (`shortest`).
        return list.map { command in
            guard command.source == .builtIn, command.kind != .terminal, let words = Self.own(command.name, harness: harness) else { return command }
            var command = command
            command.description = words
            return command
        }
    }

    /// The most characters a description of the app's own has, so that it fits its row.
    static let shortest = 32

    /// The app's words for a harness's built-in command, nil for one it has none for.
    static func own(_ name: String, harness: String) -> String? {
        if name == "init" {
            guard let file = instructions[harness] else { return nil }
            return ["Write \(file) for this project", "Write \(file)"].first { $0.count <= shortest }
        }
        return descriptions[name]
    }
    /// The file that each harness's /init writes the project's instructions into. One that is not here says its own words.
    static let instructions = [
        "claude": "CLAUDE.md", "codex": "AGENTS.md", "opencode": "AGENTS.md", "omp": "AGENTS.md", "qwen": "QWEN.md",
        "copilot": "copilot-instructions.md",
    ]
    static let descriptions: [String: String] = [
        "compact": "Summarize to free up context", "clear": "Start a new conversation", "new": "Start a new conversation",
        "goal": "Work until a condition is met", "usage": "Cost and plan usage", "code-review": "Review the diff or a PR for bugs",
        "loop": "Repeat a prompt on an interval", "reload-skills": "Pick up new or changed skills",
        "dataviz": "Chart and dashboard guidance", "update-config": "Change settings and hooks", "verify": "Try your change and report",
        "debug": "Turn on debug logging", "simplify": "Clean up the changed code", "batch": "Plan a large change in parallel",
        "fewer-permission-prompts": "Pre-approve safe commands", "doctor": "Check your setup and fix issues",
        "claude-api": "Build apps with the Claude API", "workflow-authoring": "Reference for workflow scripts",
        "run": "Run the app to see your change", "run-skill-generator": "Make a skill that runs the app",
        "plugin-authoring": "Write a Claude Code mod", "auto-mode-setup": "Teach auto mode your setup",
        "autocompact": "When to summarize on its own", "color": "Colour of the prompt bar", "config": "Set a setting by key",
        "output-style": "Choose an output style", "effort": "Set the model's effort", "fast": "Turn fast mode on or off",
        "focus": "Show only prompt and answer", "reload-plugins": "Turn on changed plugins",
        "security-review": "Review the branch for security", "insights": "Report on your sessions",
        "recap": "A one-line recap of the session", "list-agents": "Agents and sessions to message",
        "team-onboarding": "A guide for teammates", "deep-research": "Research a question in depth",
    ]

    /// Commands a harness lists that are no use in the Chat view: internal ones, and ones it says are gone.
    static let hidden: Set<String> = ["heapdump", "workflow-launch-exec", "agents"]

    /// The app's own panels for a harness, which take the place of its commands of the same name.
    /// Claude Code and Codex have all of them. Another harness has the ones it can do (`ChatCapabilities`): its
    /// modes, its earlier conversations, and its skills where it lists any; its MCP servers are its own settings'.
    static func app(_ harness: String, can: ChatCapabilities? = nil, skills: Bool = false) -> [ChatCommand] {
        let can = can ?? .standard(harness), own = harness == "claude" || harness == "codex"
        var list = [ChatCommand(name: "model", description: "Choose the model", kind: .app(.model))]
        if can.effort { list.append(ChatCommand(name: "effort", description: "Set the model's effort", argumentHint: "[level]", kind: .app(.effort))) }
        if own || can.modes {
            list.append(ChatCommand(name: "permissions", description: own ? "Allow, Ask and Deny rules" : "How far it goes without asking",
                                    aliases: harness == "codex" ? ["approvals"] : [], kind: .app(.permissions)))
        }
        if own { list.append(ChatCommand(name: "mcp", description: "MCP servers and their status", kind: .app(.mcp))) }
        if own || skills { list.append(ChatCommand(name: "skills", description: "Skills you can run", kind: .app(.skills))) }
        list.append(ChatCommand(name: "status", description: "Harness, version, model and mode", kind: .app(.status)))
        list.append(ChatCommand(name: "context", description: "What fills the context window", kind: .app(.usage)))
        if can.sessionList { list.append(ChatCommand(name: "resume", description: "Earlier conversations", kind: .app(.resume))) }
        list.append(ChatCommand(name: "rename", description: "Rename the conversation", argumentHint: "[name]", kind: .app(.rename)))
        if harness == "codex" {
            list.insert(ChatCommand(name: "review", description: "Review changes, branch or commit", kind: .app(.review)), at: 0)
        }
        return list
    }

    /// What only a harness's terminal has, which the Chat view moves the chat there for.
    static func terminal(_ harness: String) -> [ChatCommand] {
        let names: [(String, String)] = switch harness {
        case "claude": [("help", "Keys and commands"), ("memory", "Edit Claude's memory files"), ("hooks", "Manage hook configurations"),
                        ("plugin", "Manage plugins"), ("add-dir", "Add a working directory"), ("export", "Export the conversation"),
                        ("rewind", "Go back to an earlier point"), ("ide", "Connect to an IDE"), ("vim", "Vim editing mode"),
                        ("statusline", "Set up the status line"), ("tasks", "Background tasks"), ("release-notes", "What's new"),
                        ("privacy-settings", "Privacy settings"), ("login", "Sign in"), ("logout", "Sign out"),
                        ("terminal-setup", "Set up the terminal's keys"), ("upgrade", "Upgrade the plan"), ("sandbox", "Sandbox settings")]
        case "codex": [("diff", "Show the git diff"), ("fork", "Fork the conversation"), ("personality", "Choose how Codex talks"),
                       ("experimental", "Experimental features"), ("theme", "Syntax highlighting theme"), ("feedback", "Send feedback"),
                       ("login", "Sign in"), ("logout", "Sign out")]
        default: []
        }
        return names.map { ChatCommand(name: $0.0, description: $0.1, kind: .terminal) }
    }
}
