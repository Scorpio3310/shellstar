import Foundation

extension Tests {
    /// The composer's `/` menu: the commands each engine offers, how the menu finds and runs them, and the app's own
    /// panels for the ones a harness has only in its terminal. SHELLSTAR_TEST_ONLY=chatcommands runs these alone.
    static func chatCommands(_ root: URL) async throws {
        chatCommandLines()
        chatCommandTranscript()
        try await chatCommandDefaultRun()
    }

    /// The line a command makes for the harness, with what follows its name, trimmed.
    static func chatCommandLines() {
        let compact = ChatCommand(name: "compact", description: "Free up context", argumentHint: "<instructions>", kind: .engine)
        check(compact.line() == "/compact", "a command without arguments is its name after a slash")
        check(compact.line("  keep the tests \n") == "/compact keep the tests", "what follows the name is trimmed and goes after a space")
        check(compact.id == "compact", "a command is known by its name")
    }

    /// The transcript keeps the newest list an engine said, whole, and a subagent's list is not the chat's.
    static func chatCommandTranscript() {
        var chat = ChatTranscript(session: ChatSession(harness: "claude", folder: "/Users/person/project", model: "m", permission: .ask))
        check(chat.commands.isEmpty, "a chat has no commands until its engine says them")
        let first = [ChatCommand(name: "compact", description: "", kind: .engine),
                     ChatCommand(name: "greet", description: "", kind: .skill, source: .project)]
        chat.apply(.commands(first))
        check(chat.commands == first, "the engine's list is the chat's")
        chat.apply(.child(of: "agent", .commands([])))
        check(chat.commands == first, "a subagent's list does not replace the chat's")
        chat.apply(.commands([first[1]]))
        check(chat.commands.map(\.name) == ["greet"], "a new list replaces the one before, whole")
        check(chat.title == nil, "a conversation has no name until the harness gives it one")
        chat.apply(.title("  Fix the cart total \n"))
        chat.apply(.title(" "))
        chat.apply(.child(of: "agent", .title("Explore")))
        check(chat.title == "Fix the cart total", "the harness's name for the conversation, trimmed; an empty one or a subagent's changes nothing")
    }

    /// An engine that does nothing of its own with commands sends them as a message that begins with them, as the
    /// harness's terminal takes them.
    static func chatCommandDefaultRun() async throws {
        let engine = FakeChatEngine()
        check(engine.commands.isEmpty, "an engine says no commands unless it has some")
        try await engine.start(ChatStart(folder: "/Users/person/project", model: "m", permission: .ask))
        try await engine.run(ChatCommand(name: "hello", description: "", argumentHint: "[name]", kind: .prompt), arguments: "someone")
        check(await engine.asked.last == "send /hello someone", "a command goes to the harness as its line: \(await engine.asked)")
        await engine.stop()
    }
}
