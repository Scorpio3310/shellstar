import Foundation

/// Chat mode for the chats in the window (see `ChatSurface`): the engines their conversations run on, and the terminal
/// they go back to.
extension PickerState {
    /// What a chat in Chat mode needs of the app. Its engines start the harness as a chat in the window does, through the
    /// launcher script with the chat's engine and network switches. Going back to the terminal is Resume, by the
    /// conversation's id, in the same row, or New Chat there for a conversation the harness had not written down.
    func chatModeHost() -> ChatModeHost {
        var host = ChatModeHost()
        host.engine = { [weak self] chat, _ in
            guard let self else { throw ChatEngineError.notRunning }
            return try self.chatEngine(for: chat)
        }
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
    /// there (see `OpenChat.beginInChat`).
    func openInChat(in path: String, model: String, tool: String, engine: any Engine, switches: NetSwitches) -> OpenChat {
        notice = ""
        let chat = OpenChat.conversing(folder: path, model: model, tool: tool, engine: engine, font: terminals.font, theme: terminals.theme)
        terminals.add(chat)
        // Its engine is made with the chat's switches, as it begins.
        network.set(chat.id, switches)
        network.unwatched.remove(chat.id)
        terminals.show(chat, focus: true)
        chat.beginInChat()
        return chat
    }

    /// The ids of an engine's models by their aliases, which an agent may have them by, as Copilot CLI has oMLX's. The
    /// window's list is the selected project's engine's, and may not have come yet as a chat goes on: then the chat's own
    /// engine is asked.
    func aliases(on engine: any Engine, for tool: String) async -> [String: String] {
        let listed = engine.identity == self.engine.identity && catalog.state == .ready ? catalog : await fetch(engine, tool)
        return Dictionary(listed.models.filter { !$0.alias.isEmpty }.map { ($0.alias, $0.id) }) { first, _ in first }
    }

    /// A new engine for a run of the chat's conversation. Its program starts as a terminal chat's does, through the
    /// launcher script, only on pipes, and gets what a terminal chat gets: the harness's hooks, the browser for agents
    /// and the chat's own proxy, with Block Internet and Quiet. The chat knows its processes by the program on pipes, as
    /// it knows a terminal's by its shell (see `ChatPipeRun`). The hooks then add only what a tool call was for, for the
    /// Network view: the engine's own events say the rest (see `OpenChat.hooked`).
    private func chatEngine(for chat: OpenChat) throws -> any ChatEngine {
        let runs = chat.engine ?? engine, switches = network.switches(of: chat.id), setup = self.setup
        // The app's folder of files for the harnesses, where Pi's Chat view extension is written.
        let files = setup.hooks()?.files ?? store.file("hooks").path
        switch chat.tool {
        case "claude":
            let run = chat.pipeRun()
            return ClaudeStreamEngine { start, words in
                let launch = try ClaudeStreamEngine.launch(start, engine: runs, switches: switches, setup: setup)
                return ClaudeStreamLink(try run.start(launch, words: words, adding: ClaudeStreamEngine.environment))
            }
        case "codex":
            let run = chat.pipeRun()
            // Codex goes on with a conversation through its app-server, which the engine asks, not on its command line.
            return CodexAppServerEngine(connect: { start, words in
                let launch = try ChatLaunch.make(mode: .new, path: start.folder, model: start.model, tool: "codex", engine: runs,
                                                 switches: switches, setup: setup)
                return .pipe(try run.start(launch, words: words))
            })
        case let tool where AcpHarness.harnesses.contains(tool):
            let run = chat.pipeRun()
            // An ACP agent goes on with a conversation by session/load, which the engine asks, not on its command line.
            // It starts its program again on a model its agent does not list (see `AcpEngine.setModel`), in the same run.
            return AcpEngine(harness: tool, aliases: { [weak self] in await self?.aliases(on: runs, for: tool) ?? [:] }, connect: { start, words in
                let launch = try ChatLaunch.make(mode: .new, path: start.folder, model: start.model, tool: tool, engine: runs,
                                                 switches: switches, setup: setup)
                return .pipe(try run.start(launch, words: words, adding: try AcpHarness.environment(tool, existing: launch.values, folder: start.folder,
                                                                                                     session: start.resume)))
            })
        case "pi":
            let run = chat.pipeRun()
            // Pi goes on with a conversation by its id on its command line, which the engine adds after the recipe's.
            return PiRpcEngine(files: files, connect: { start, words in
                let launch = try ChatLaunch.make(mode: .new, path: start.folder, model: start.model, tool: "pi", engine: runs,
                                                 switches: switches, setup: setup)
                return .pipe(try run.start(launch, words: words))
            })
        default:
            throw ChatEngineError.unsupported("show \(chat.harness.name) in the Chat view")
        }
    }
}
