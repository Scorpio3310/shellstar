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

    private static let never = "Never asks before it acts"
    private static let hermesCommands = "Runs commands without asking, unless it thinks them dangerous."

    private static let known: [String: [ChatModeOption]] = [
        "copilot": [
            ChatModeOption(id: copilotModes + "agent", name: "Agent", description: "Asks before it changes files or runs commands", nearest: .ask),
            ChatModeOption(id: copilotModes + "plan", name: "Plan", description: "Plans first, and asks before it acts", nearest: .plan),
            ChatModeOption(id: copilotModes + "autopilot", name: "Autopilot", description: "Never asks, and works on until the task is done", nearest: .bypass),
        ],
        "qwen": [
            ChatModeOption(id: "plan", name: "Plan", description: "Reads and plans, and changes nothing", nearest: .plan),
            ChatModeOption(id: "default", name: "Default", description: "Asks before each edit and each command", nearest: .ask),
            ChatModeOption(id: "auto-edit", name: "Auto Edit", description: "Edits files without asking, and asks for commands", nearest: .acceptEdits),
            ChatModeOption(id: "auto", name: "Auto", description: "Qwen Code decides what needs asking", nearest: .auto),
            ChatModeOption(id: "yolo", name: "YOLO", description: never, nearest: .bypass),
        ],
        "vibe": [
            ChatModeOption(id: "ask", name: "Ask", description: "Asks before each tool it runs", nearest: .ask),
            ChatModeOption(id: "accept-edits", name: "Accept Edits", description: "Edits files without asking, and asks for the rest", nearest: .acceptEdits),
            ChatModeOption(id: "auto-approve", name: "Auto Approve", description: never, nearest: .bypass),
        ],
        "omp": [
            ChatModeOption(id: "default", name: "Default", description: "Asks before it acts", nearest: .ask),
            ChatModeOption(id: "plan", name: "Plan", description: "Reads and drafts a plan, and changes nothing", nearest: .plan),
        ],
        "goose": [
            ChatModeOption(id: "approve", name: "Approve", description: "Asks before each tool it runs", nearest: .ask),
            ChatModeOption(id: "smart_approve", name: "Smart Approve", description: "Asks only before tools it thinks sensitive", nearest: .auto),
            ChatModeOption(id: "auto", name: "Auto", description: never, nearest: .bypass),
        ],
        "opencode": [
            ChatModeOption(id: "build", name: "Build", description: "Asks before it changes files or runs commands", nearest: .ask),
            ChatModeOption(id: "plan", name: "Plan", description: "Reads and plans, and changes nothing", nearest: .plan),
        ],
        "hermes": [
            ChatModeOption(id: "default", name: "Default", description: "Asks before edits. " + hermesCommands, nearest: .ask),
            ChatModeOption(id: "accept_edits", name: "Accept Edits", description: "Edits project files without asking. " + hermesCommands, nearest: .acceptEdits),
            ChatModeOption(id: "dont_ask", name: "Don't Ask", description: "Edits files without asking, but for sensitive ones. " + hermesCommands, nearest: .auto),
        ],
    ]
}
