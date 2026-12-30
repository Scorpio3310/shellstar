import Foundation

/// The context popover's side of the window: what it shows of a chat, and what its buttons do.
extension PickerState {
    /// Whether the harness has a count of its own of what fills a chat's context, or records with its counts: Claude Code
    /// and Codex, in their terminal or the Chat view. For the others the app estimates it (see `filledContext`).
    func measures(_ chat: OpenChat) -> Bool { ["claude", "codex"].contains(chat.tool) }

    /// The model's context window as the engine lists it, as the status bar has it. The list is of the selected project's
    /// engine: a chat on another engine keeps the window it had from it. In the Chat view the chat keeps the window its
    /// harness said, which is no word of the engine's.
    func listedWindow(_ chat: OpenChat) -> Int? {
        // Its server may have started again with another since: the program goes by the one it was told.
        if let told = chat.told { return told }
        let facts = chat.conversation?.facts ?? chatFacts[chat.id]
        let sameEngine = (chat.engine ?? engine).identity == engine.identity
        return sameEngine ? StatusItem.model(launched: chat.model, facts: facts, catalog: catalog)?.limit
            : chat.conversation == nil ? chat.limit : nil
    }

    /// The context window of a chat in the Chat view of a harness other than Claude Code and Codex, which has no report
    /// of its own: the one the harness says its model has (Pi's model's, an ACP agent's `usage_update` size), else the
    /// one the app gives the harness for the model (its profile's). The engine's list may name a larger one, the most
    /// the model takes, which the harness does not use. `said`: the harness said it. Nil for Claude Code, Codex and a
    /// chat in its terminal.
    func harnessWindow(_ chat: OpenChat) -> (size: Int, said: Bool)? {
        guard let conversation = chat.conversation, !measures(chat) else { return nil }
        if let said = conversation.usage?.window, said > 0 { return (said, true) }
        return (chat.told ?? profile(of: chat).context).map { ($0, false) }
    }

    /// The context's popover opened over a chat, or closed. What fills the context of a chat in the terminal of a harness other than
    /// Claude Code and Codex is worked out from its records, which are read only then, and again every few seconds while it is open
    /// and the chat counts.
    func openedContext(_ chat: OpenChat, _ open: Bool) {
        contextOpen = open ? chat.id : contextOpen == chat.id ? nil : contextOpen
        contextLater?.cancel()
        (contextLater, contextReadAt) = (nil, nil)
        if open { measureContext(chat) } else { contextWeights[chat.id] = nil }
    }
    /// What the context popover shows for a chat: its report, else the status bar's tokens alone. Not `filled`: the count alone,
    /// for what only asks how full it is, at every draw.
    func contextPanel(_ chat: OpenChat, filled: Bool = true) -> ContextPanel {
        let facts = chat.conversation?.facts ?? chatFacts[chat.id]
        let known = StatusItem.model(launched: chat.model, facts: facts, catalog: catalog(of: chat))
        let said = facts?.model ?? "", tokens = StatusItem.tokens(facts: facts, usage: chat.usage)
        // The count and the window the status bar says too (see `shownContext`).
        return ContextPanel.make(filled ? filledContext(chat) : shownContext(chat), ContextPanel.Facts(
            tool: chat.tool, model: known?.id ?? (said.isEmpty ? chat.model : said), engine: (chat.engine ?? engine).name,
            engineWindow: listedWindow(chat), tokens: tokens,
            folder: chat.folder, running: chat.running, chatMode: chat.conversation != nil,
            compacts: chat.conversation?.compacts ?? false,
            busy: ContextPanel.busy(chat.activity) || chat.conversation?.busy == true, compacted: chat.conversation?.awaitsCount ?? false, reads: reads(chat, known),
            memoryFile: ContextFiles.memory(chat.tool, folder: chat.folder), mcpFile: ContextFiles.mcp(chat.tool, folder: chat.folder)))
    }

    /// How fast the chat's model reads, as its engine measured it in the last hours. Not said of a chat on another engine than the project's, nor
    /// of a speed the app only estimates.
    private func reads(_ chat: OpenChat, _ model: Model?) -> Double? {
        guard let model, chat.engine.map({ $0.identity == engine.identity }) ?? true, let speed = speed(model), !speed.about else { return nil }
        return speed.prompt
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
        guard conversation.turns.contains(where: { !$0.items.isEmpty }) else {
            return conversation.loaded ? "This chat has nothing to sum up yet." : "This chat’s messages are still being read. Try again in a moment."
        }
        return nil
    }
    /// New Chat from Summary, over a chat whose context is nearly full: a new chat of the same harness in the same
    /// folder, on the model it uses now, on its engine and with its Block Internet and Quiet, begins in the Chat view with
    /// what this one came to in its composer (`ChatSummary`), for the person to change or send. This one stays as it is.
    func newChatFromSummary(_ chat: OpenChat) {
        if let refusal = summaryRefusal(chat) { notice = refusal; return }
        guard let conversation = chat.conversation else { return }
        let text = ChatSummary.text(turns: conversation.turns, plan: conversation.plan, files: conversation.standing.map(\.path),
                                    title: chat.title, harness: chat.harness.name)
        // What an older chat had, its summary's has too.
        if network.older.contains(chat.id) { return askOlder(.row(chat.id), harness: chat.harness.name) { [self] in newChatFromSummary(chat) } }
        let switches = network.next(chat.id)
        let model = conversation.model.isEmpty ? chat.model : conversation.model
        let begin = { [self] in
            let next = openInChat(in: chat.folder, model: model, tool: chat.tool, engine: chat.engine ?? engine, switches: switches, fence: chat.fenceChoice)
            // Blocked for want of an answer, so is this one.
            if network.untold[chat.id] != nil { network.untold[next.id] = .init(new: true) }
            next.limit = chat.limit
            network.listed[next.id] = network.listed[chat.id]
            next.conversation?.draft = text
            started(in: chat.folder)
        }
        guard switches.enclosed else { return begin() }
        // A chat that is kept off the internet starts only once the sandbox is known to hold here, as a new one does.
        enqueue {
            if let problem = await self.startProblem(chat.tool, switches, chat.engine ?? self.engine, [model], for: chat) { self.notice = problem; return }
            begin()
        }
    }
    /// MCP Settings…: the file the chat's harness keeps its MCP servers in (see `ContextFiles.mcp`).
    func openMCPSettings(_ chat: OpenChat) { openContextFile(ContextFiles.mcp(chat.tool, folder: chat.folder)) }
    /// Instructions…: the Instructions sheet for the chat's folder, as the project page opens it.
    func openMemoryFile(_ chat: OpenChat) { showInstructions(chat.folder) }
    private func openContextFile(_ path: String?) {
        guard let path else { notice = "That file is not there any more."; return }
        if !openFile(URL(fileURLWithPath: path)) { notice = "Could not open \(shortened(path))." }
    }
}
