import Foundation

/// The context popover's side of the window: what it shows of a chat, and what its buttons do.
extension PickerState {
    /// Whether the app works out what fills a chat's context: Claude Code's and Codex's, in their terminal or the Chat view.
    func measures(_ chat: OpenChat) -> Bool { ["claude", "codex"].contains(chat.tool) }

    /// The model's context window as the engine lists it, as the status bar has it. The list is of the selected project's
    /// engine: a chat on another engine keeps the window it had from it. In the Chat view the chat keeps the window its
    /// harness said, which is no word of the engine's.
    func listedWindow(_ chat: OpenChat) -> Int? {
        let facts = chat.conversation?.facts ?? chatFacts[chat.id]
        let sameEngine = (chat.engine ?? engine).identity == engine.identity
        return sameEngine ? StatusItem.model(launched: chat.model, facts: facts, catalog: catalog)?.limit
            : chat.conversation == nil ? chat.limit : nil
    }

    /// What the context popover shows for a chat: its report, else the status bar's tokens alone.
    func contextPanel(_ chat: OpenChat) -> ContextPanel {
        let facts = chat.conversation?.facts ?? chatFacts[chat.id]
        let known = StatusItem.model(launched: chat.model, facts: facts, catalog: catalog)
        let said = facts?.model ?? ""
        return ContextPanel.make(chatContext[chat.id], ContextPanel.Facts(
            tool: chat.tool, model: known?.id ?? (said.isEmpty ? chat.model : said), engine: (chat.engine ?? engine).name,
            engineWindow: listedWindow(chat), tokens: StatusItem.tokens(facts: facts, usage: chat.usage),
            folder: chat.folder, running: chat.running, chatMode: chat.conversation != nil,
            compacts: chat.conversation?.compacts ?? false,
            busy: ContextPanel.busy(chat.activity) || chat.conversation?.busy == true,
            memoryFile: ContextFiles.memory(chat.tool, folder: chat.folder), mcpFile: ContextFiles.mcp(chat.tool, folder: chat.folder)))
    }

    /// Compact in the popover: in the Chat view the harness compacts; in the terminal its command is typed into the chat's
    /// terminal, which gets the keyboard, for the person to send with Return, as Compact over a chat whose turn stopped does.
    func compactContext(_ chat: OpenChat) {
        guard chat.compactContext(), chat.conversation == nil else { return }
        // The command waits in the terminal for Return: an expanded browser gives the terminal back.
        browsers.expand(chat.id, false, keysInTerminal: false)
        if terminals.shown === chat { terminals.focus() }
    }
    /// Why New Chat from Summary cannot go on from this chat now, in words for the person. Nil when it can.
    func summaryRefusal(_ chat: OpenChat) -> String? {
        guard let conversation = chat.conversation else { return "Only a chat in the Chat view goes on from a summary." }
        guard ChatSurface.begins(chat.tool) else { return "\(chat.harness.name) cannot begin a chat in the Chat view." }
        guard available(chat.folder) else { return LauncherError.missing.rawValue }
        guard conversation.turns.contains(where: { !$0.items.isEmpty }) else { return "This chat has nothing to sum up yet." }
        return nil
    }
    /// New Chat from Summary, over a chat whose context is nearly full: a new chat of the same harness in the same
    /// folder, on the model it uses now, on its engine and with its Block Internet and Quiet, begins in the Chat view with
    /// what this one came to in its composer (`ChatSummary`), for the person to change or send. This one stays as it is.
    func newChatFromSummary(_ chat: OpenChat) {
        if let refusal = summaryRefusal(chat) { notice = refusal; return }
        guard let conversation = chat.conversation else { return }
        let text = ChatSummary.text(turns: conversation.turns, plan: conversation.plan, files: conversation.chatDiff.map(\.path),
                                    title: chat.title, harness: chat.harness.name)
        let switches = network.switches(of: chat.id)
        let model = conversation.model.isEmpty ? chat.model : conversation.model
        let begin = { [self] in
            let next = openInChat(in: chat.folder, model: model, tool: chat.tool, engine: chat.engine ?? engine, switches: switches)
            next.limit = chat.limit
            next.conversation?.draft = text
            started(in: chat.folder)
        }
        guard switches.blocked else { return begin() }
        // A chat that is kept off the internet starts only once the sandbox is known to hold here, as a new one does.
        enqueue {
            if let problem = await NetworkBlock.ready() { self.notice = problem; return }
            begin()
        }
    }
    /// MCP Settings…: the file the chat's harness keeps its MCP servers in (see `ContextFiles.mcp`).
    func openMCPSettings(_ chat: OpenChat) { openContextFile(ContextFiles.mcp(chat.tool, folder: chat.folder)) }
    /// Open CLAUDE.md, or Open AGENTS.md for Codex: the project's own memory file.
    func openMemoryFile(_ chat: OpenChat) { openContextFile(ContextFiles.memory(chat.tool, folder: chat.folder)) }
    private func openContextFile(_ path: String?) {
        guard let path else { notice = "That file is not there any more."; return }
        if !openFile(URL(fileURLWithPath: path)) { notice = "Could not open \(shortened(path))." }
    }
}
