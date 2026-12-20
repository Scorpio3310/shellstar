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
            folder: chat.folder, running: chat.running, chatMode: chat.conversation != nil, busy: ContextPanel.busy(chat.activity),
            memoryFile: ContextFiles.memory(chat.tool, folder: chat.folder), mcpFile: ContextFiles.mcp(chat.tool, folder: chat.folder)))
    }

    /// Compact in the popover: types the harness's command into the chat's terminal and gives it the keyboard, for the
    /// person to send with Return, as Compact over a chat whose turn stopped does.
    func compactContext(_ chat: OpenChat) {
        guard chat.compactContext() else { return }
        // The command waits in the terminal for Return: an expanded browser gives the terminal back.
        browsers.expand(chat.id, false, keysInTerminal: false)
        if terminals.shown === chat { terminals.focus() }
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
