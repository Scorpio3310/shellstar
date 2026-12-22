import Foundation

/// Chat mode for the chats in the window (see `ChatSurface`): the engines their conversations run on, and the terminal
/// they go back to.
extension PickerState {
    /// What a chat in Chat mode needs of the app. Its engines start the harness as a chat in the window does, through the
    /// launcher script with the chat's engine and network switches. Going back to the terminal is Resume, by the
    /// conversation's id, in the same row, or New Chat there for a conversation the harness had not written down.
    func chatModeHost() -> ChatModeHost {
        var host = ChatModeHost()
        host.engine = { [weak self] chat, start in
            guard let self else { throw ChatEngineError.notRunning }
            return try self.chatEngine(for: chat, session: start.resume)
        }
        host.keeping = { [weak self] chat in self?.keeping(chat) ?? ChatKeeping() }
        host.unasked = { [weak self] chat in self.map { let setting = $0.fence(of: chat); return setting.on && setting.unasked } ?? false }
        // A folder the person has not trusted yet is asked about before the harness runs anything of it.
        host.trust = .standard
        host.lost = { [weak self] chat, loss in self?.lost(chat, loss) }
        host.resume = { [weak self] chat, id, words in
            // A chat closed while its program ended is not opened again.
            guard let self, self.terminals.chats.contains(where: { $0 === chat }), self.adopt(chat) else { return }
            guard let id else { self.launch("new", tool: chat.tool, words: words, replacing: chat); return }
            // The row keeps the conversation's title until the terminal gives it one of its own.
            self.launch("resume", chat: id, tool: chat.tool, topic: SidebarWords.own(chat) ?? "", words: words, replacing: chat)
        }
        return host
    }

    /// Moves a chat to the other mode. The notice line says why it did not, or what to know now that it did. In the
    /// Chat view the conversation says that itself, over the composer, until the next turn has ended.
    func move(_ chat: OpenChat, to surface: ChatSurface) async {
        // The conversation that runs in the terminal at this moment: the harness may have begun another in the same
        // process since it was last asked, as after /clear.
        if surface == .chat, chat.surface == .terminal { await identify(chat) }
        carry(chat, to: surface)
        let outcome = surface == .chat ? await chat.switchToChat() : await chat.switchToTerminal()
        switch outcome {
        case .refused(let reason): notice = reason
        case .switched(let note): if let note, surface == .terminal { notice = note }
        }
    }

    /// The count the status bar said stands across a move until the engine counts again in the Chat view, or a turn
    /// ends (see `terminalCount`): the Chat view's own as the chat goes to its terminal, where Mistral Vibe's and Qwen
    /// Code's say none and Copilot CLI's hooks say one only after a turn; the hooks' as it comes back, when they have
    /// counted since. Without it Copilot CLI's, Qwen Code's and Mistral Vibe's figure was gone after the terminal and
    /// back, until a turn ended (QA rounds 5 and 6, R11). Claude Code's and Codex's come from their records, read again.
    private func carry(_ chat: OpenChat, to surface: ChatSurface) {
        guard !measures(chat), surface != chat.surface else { return }
        if surface == .terminal {
            carriedContext[chat.id] = shownContext(chat)
        } else if let tokens = chat.usage?.context, tokens > 0 {
            let before = carriedContext[chat.id]
            carriedContext[chat.id] = ContextReport.total(tokens, window: chat.limit ?? before?.window ?? listedWindow(chat),
                                                          harnessWindow: chat.limit != nil || before?.harnessWindow == true, at: Date())
        }
    }

    /// Opens a new chat in the Chat view and shows it: no terminal runs first, and its harness begins the conversation
    /// there (see `OpenChat.beginInChat`). `fence`: Keep to This Folder as chosen for this chat alone.
    func openInChat(in path: String, model: String, tool: String, engine: any Engine, switches: NetSwitches, fence: Fence.Setting? = nil) -> OpenChat {
        notice = ""
        let chat = OpenChat.conversing(folder: path, model: model, tool: tool, engine: engine, font: terminals.font, theme: terminals.theme)
        terminals.add(chat)
        // Its engine is made with the chat's switches, as it begins.
        network.set(chat.id, switches)
        network.unwatched.remove(chat.id)
        chat.fenceChoice = fence
        terminals.show(chat, focus: true)
        chat.beginInChat()
        return chat
    }

    /// A new engine for a run of the chat's conversation. Its program starts as a terminal chat's does, through the
    /// launcher script, only on pipes, and gets what a terminal chat gets: the harness's hooks, the browser for agents
    /// and the chat's own proxy, with Block Internet and Quiet. The chat knows its processes by the program on pipes, as
    /// it knows a terminal's by its shell (see `ChatPipeRun`). The hooks then add only what a tool call was for, for the
    /// Network view: the engine's own events say the rest (see `OpenChat.hooked`).
    private func chatEngine(for chat: OpenChat, session: String?) throws -> any ChatEngine {
        let runs = chat.engine ?? engine, switches = network.switches(of: chat.id), setup = self.setup
        // The app's folder of files for the harnesses, where Pi's Chat view extension is written.
        let files = setup.hooks()?.files ?? store.file("hooks").path
        guard ChatSurface.offered(chat.tool) else { throw ChatEngineError.unsupported("show \(chat.harness.name) in the Chat view") }
        // Keep to This Folder: each start of the run is asked for with a word of its own, wherever the engine makes it.
        let kept = try fenceRun(in: chat.folder, tool: chat.tool, session: session, chat: chat, switches: switches)
        let fence: @Sendable () -> Fence.Word = { kept.map { .kept($0.ask()) } ?? .off }
        let run = chat.pipeRun()
        fenced(chat, by: kept)
        switch chat.tool {
        case "claude":
            return ClaudeStreamEngine { start, words in
                let launch = try ClaudeStreamEngine.launch(start, engine: runs, switches: switches, fence: fence(), setup: setup)
                return ClaudeStreamLink(try run.start(launch, words: words, adding: ClaudeStreamEngine.environment))
            }
        case "codex":
            // Codex goes on with a conversation through its app-server, which the engine asks, not on its command line.
            return CodexAppServerEngine(kept: kept != nil, connect: { start, words in
                let launch = try ChatLaunch.make(mode: .new, path: start.folder, model: start.model, tool: "codex", engine: runs,
                                                 switches: switches, fence: fence(), setup: setup)
                return .pipe(try run.start(launch, words: words))
            })
        case let tool where AcpHarness.harnesses.contains(tool):
            // An ACP agent goes on with a conversation by session/load, which the engine asks, not on its command line.
            // It starts its program again on a model its agent does not list (see `AcpEngine.setModel`), in the same run.
            return AcpEngine(harness: tool, aliases: { @MainActor [weak self] in
                // The agent may have a model by its alias, as Copilot CLI has oMLX's.
                Dictionary((self?.catalog.models ?? []).filter { !$0.alias.isEmpty }.map { ($0.alias, $0.id) }) { first, _ in first }
            }, connect: { start, words in
                let launch = try ChatLaunch.make(mode: .new, path: start.folder, model: start.model, tool: tool, engine: runs,
                                                 switches: switches, fence: fence(), setup: setup)
                return .pipe(try run.start(launch, words: words, adding: try AcpHarness.environment(tool, existing: launch.values, folder: start.folder)))
            })
        case "pi":
            // Pi goes on with a conversation by its id on its command line, which the engine adds after the recipe's.
            return PiRpcEngine(files: files, connect: { start, words in
                let launch = try ChatLaunch.make(mode: .new, path: start.folder, model: start.model, tool: "pi", engine: runs,
                                                 switches: switches, fence: fence(), setup: setup)
                return .pipe(try run.start(launch, words: words))
            })
        default:
            throw ChatEngineError.unsupported("show \(chat.harness.name) in the Chat view")
        }
    }
}
