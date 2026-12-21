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

    var id: String { name }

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
