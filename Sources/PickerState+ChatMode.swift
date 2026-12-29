import Foundation

/// A chat that is to move while a reply is being written: where to, and what the question says.
struct MoveRequest: Equatable {
    let chat: OpenChat.ID
    let surface: ChatSurface
    let harness: String
    /// The app knows that a reply is being written, and will know when it has ended.
    let known: Bool
    /// It waits for an answer of the person's.
    let asks: Bool
    /// The messages that wait in the Chat view for the reply's end.
    var queued = 0

    var title: String { known ? "Move when the reply ends?" : "Move this chat now?" }
    var words: String {
        (known ? "\(harness) is " + (asks ? "waiting for your answer" : "still replying") + ". Moving now stops the reply, and what it has written so far may be lost."
            : "\(harness) does not say when it is replying. If it is, moving stops the reply, and what it has written so far may be lost.")
            + (queued == 0 ? "" : " \(queued == 1 ? "Your queued message is" : "Your \(queued) queued messages are") not sent then: "
               + "\(queued == 1 ? "it waits" : "they wait") in the Chat view until the chat is back.")
    }
}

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
        // As the app's recipes register the model with the harness.
        host.thinks = { [weak self] chat, model in
            guard let self, self.catalog(of: chat).model(model) != nil else { return nil }
            return self.profile(of: chat, model: model).reasons
        }
        host.unasked = { [weak self] chat in self.map { let setting = $0.fence(of: chat); return setting.on && setting.unasked } ?? false }
        // A folder the person has not trusted yet is asked about before the harness runs anything of it.
        host.trust = .standard
        host.checker = { [weak self] chat, conversation in self?.checker(for: chat, conversation) }
        host.naming = { [browsers] chat, ref in browsers.name(ref, in: chat.id) }
        host.keptTo = { [weak self] chat in
            // As the run that goes on was started, not only as it is set: the switch in the mode menu counts, and so does a
            // chat that was started without it.
            guard let self, self.keeping(chat).on() else { return nil }
            let readable = [chat.folder] + self.fence(of: chat).also
            if LooseChats.is(chat.folder) { return KeptFiles(readable: readable, into: chat.folder) }
            // A project's folder is no place for copies. They go into the app's own, where only this conversation's count as
            // there: another's go with that one.
            let into = self.copies.folder(chat.folder, harness: chat.tool, session: chat.conversationID, chat: chat.id).path
            return KeptFiles(readable: readable + [into], into: into, tells: false, aside: true)
        }
        host.says = { [weak self] words in self?.notice = words }
        host.called = { [weak self] chat in self?.called(chat) }
        host.movedOn = { [weak self] in self?.movedOn($0, from: $1, to: $2) }
        host.startRefusal = { [weak self] chat in
            guard let self else { return nil }
            // A chat from the app's last run may still wait for what the Keychain says of it.
            await self.networks.ready()
            let runs = chat.madeOn ?? self.runs(chat)
            if let problem = await self.startProblem(chat.tool, self.network.next(chat.id), runs, self.modelNames(chat), for: chat, going: chat.conversation?.fresh == false ? chat.conversationID : nil) { return problem }
            // Its project went to an engine elsewhere while it rested, or nobody noted where it ran, as in an earlier version. The message is
            // given back, and nothing was sent.
            if let session = chat.conversationID, let talk = chat.conversation, !talk.fresh {
                let now = self.home(of: runs, model: talk.model, harness: chat.tool, session: session)
                if let host = now.host, !self.went(to: host, session: session, harness: chat.tool, row: chat) {
                    self.askGoesOn(session, at: host) { [weak self] in self?.note(home: now) }
                    return "As far as \(appName) knows, this chat hasn’t run at \(host), so nothing was sent. Say whether it may go there, then send the message again."
                }
            }
            // Before the look at its switches: the model may take minutes, and they may be switched meanwhile.
            (chat.splashPort, chat.told) = (nil, nil)
            if let bring = self.splash(chat) {
                if let why = await bring() { return why }
                (chat.splashPort, chat.told) = (runs.port(), await SplashSaid.window(runs))
            }
            // Switched since its engine was made: that one never starts, and the switch starts another.
            guard chat.madeWith.map({ $0 == self.network.next(chat.id) }) ?? true else { return "Its switches changed as it was starting. Send the message again." }
            // From here on it is the chat's own, whichever its project takes.
            if chat.engine == nil { chat.renew(engine: runs) }
            return nil
        }
        host.asks = { [weak self] chat in self?.asks(of: chat) }
        host.beforeNext = { [weak self] chat in
            await self?.settleOlder(chat)
            _ = await self?.switchWaiting(chat)
            // What a time away is to have, before the first message after the turn it began in.
            await chat.away?.beforeStart()
            if chat.away == nil { self?.awayPassed(chat) }
        }
        host.model = { [weak self] chat in self?.splash(chat) }
        host.asksFirst = { [weak self] chat in self?.network.older.contains(chat.id) == true }
        host.lost = { [weak self] chat, loss in self?.lost(chat, loss) }
        host.moved = { [weak self] _ in self?.filesMoved() }
        host.unsaid = { [weak self] chat, session in await self?.unsaid(chat, session) ?? false }
        host.resume = { [weak self] chat, id, words in
            // Another chat that starts at this moment comes first: a launch is not asked for twice.
            _ = await self?.finished(within: .seconds(5))
            // A chat closed while its program ended is not opened again, nor one that something else runs in by now.
            guard let self, self.terminals.chats.contains(where: { $0 === chat }), chat.over else { return }
            // One that moves once its reply has ended leaves the person on the project and the chat they went on to.
            let place = self.path, aside = self.terminals.shownID != chat.id
            guard self.adopt(chat) else { return }
            if let id {
                // The row keeps the conversation's title until the terminal gives it one of its own.
                self.launch("resume", chat: id, tool: chat.tool, topic: SidebarWords.given(chat) ?? "", words: words, replacing: chat)
            } else {
                self.launch("new", tool: chat.tool, words: words, replacing: chat)
            }
            if aside { self.goBack(to: place) }
            // The chat says that it moves until its terminal is there, or the window has said why it is not. An engine of its own may take
            // a few seconds to list its models.
            _ = await self.finished(within: .seconds(15))
        }
        return host
    }

    /// The model of a chat by every name its engine may file it under.
    func engineNames(_ id: String) -> [String] {
        guard let known = catalog.model(id) else { return [id] }
        return [known.id, known.alias, id].filter { !$0.isEmpty }
    }
    /// What can be asked of a chat's engine while its turn waits. Nil for a model on another computer or in a cloud: nobody here knows
    /// what it does, and nothing is asked.
    func asks(of chat: OpenChat) -> ChatTurnWatch.Asks? {
        let model = chat.conversation?.model ?? chat.model
        guard let engine = terminals.engine(chat), engine.local, !model.isEmpty else { return nil }
        let names = engineNames(model), id = chat.id
        let name = (engine as? EndpointEngine).map { $0.settings.preset == .generic ? "" : $0.settings.preset.name } ?? engine.name
        return ChatTurnWatch.Asks(sight: ChatEngineSight(way: engine.kind == .omlx ? .measured : .counted, name: name, key: (engine.line ?? engine.identity) + "\u{0}" + model,
                                                               thinks: catalog.model(model)?.traits.thinking),
                                  activity: { await EngineTurnActivity.read(engine, model: names) }, holds: { await engine.holds(names) },
                                  crowded: { [weak self] in self?.terminals.turns.beside(id) ?? false })
    }

    /// Whether nothing was ever said in a chat's conversation: the app's record, which takes in every conversation with a
    /// message, does not have it, and its harness does not either. Mistral Vibe keeps none before the first message, and
    /// makes the folder it keeps them in only with the first of all (Mistral Vibe 3.2, checked in the VM).
    private func unsaid(_ chat: OpenChat, _ session: String) async -> Bool {
        let look = stillThere, entry = ViewChat(folder: chat.folder, harness: chat.tool, session: session, title: "", time: .now)
        guard !viewChatRecord().contains(where: entry.same) else { return false }
        let folderless = chat.tool == "vibe"
        return await Task.detached {
            let found = look(entry)
            return found == .gone || folderless && found == .unknown
        }.value
    }

    /// Moves a chat to the other mode. The notice line says why it did not, or what to know now that it did. In the
    /// Chat view the conversation says that itself, over the composer, until the next turn has ended.
    func move(_ chat: OpenChat, to surface: ChatSurface) async {
        // Its program starts there: what only the person knows of an older chat is asked first. Cancelled, it stays where it is.
        if network.older.contains(chat.id) {
            await settleOlder(chat)
            guard !network.older.contains(chat.id) else { return }
        }
        // Whoever moves it is there.
        await chat.away?.ends()
        // The conversation that runs in the terminal at this moment: the harness may have begun another in the same
        // process since it was last asked, as after /clear.
        if surface == .chat, chat.surface == .terminal { await identify(chat) }
        carry(chat, to: surface)
        let outcome = surface == .chat ? await chat.switchToChat() : await chat.switchToTerminal()
        // What was asked of the chat while it moved can be asked again now.
        if chat.moving == nil, notice == OpenChat.stillMoving { notice = "" }
        switch outcome {
        case .refused(let reason): notice = reason
        case .switched(let note):
            if let note, surface == .terminal, terminals.shown === chat { notice = note }
            // What the move to the terminal said is said over the composer now, and once is enough.
            if surface == .chat, let note = ChatSurface.prefill(chat.harness), notice.hasPrefix(note) { notice = "" }
        }
    }

    /// Chat | Terminal and ⌘J. A move ends the program that runs, and with it a reply that is being written, which is
    /// lost: the person is asked first. While a move waits for the reply's end, the next press takes it back.
    func requestMove(_ chat: OpenChat, to surface: ChatSurface) {
        if chat.movesLater { return chat.stay() }
        guard surface != chat.surface else { return }
        guard chat.refusal(to: surface) == nil, chat.replying || chat.mayReply else {
            Task { await move(chat, to: surface) }
            return
        }
        let request = MoveRequest(chat: chat.id, surface: surface, harness: chat.harness.name, known: chat.replying,
                                  asks: SidebarMood.of(chat) == .waiting, queued: chat.conversation?.queued.count ?? 0)
        moveRequest = request
        guard request.known else { return }
        // Once the reply has ended there is nothing to lose any more, and the question goes: the chat moves, as asked.
        Task { [weak self, weak chat, wait = terminals.settling] in
            guard await Self.replied(chat, settling: wait, while: { self?.moveRequest == request }), let self, let chat else { return }
            moveRequest = nil
            if !chat.over { await move(chat, to: surface) }
        }
    }
    /// Waits for the end of the chat's reply, well or not, once no message that waited has begun another. False when it
    /// is no longer waited for.
    private static func replied(_ chat: OpenChat?, settling wait: Duration, while waiting: @MainActor () -> Bool) async -> Bool {
        while true {
            for await replying in Observations({ [weak chat] in chat?.replying ?? false }) where !replying { break }
            // A message that waited goes a moment later, and a harness may write its reply down after it says that it ended.
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, waiting(), let chat else { return false }
            if !chat.replying { return true }
        }
    }
    /// The answer names its request, because the question may have been taken down a moment before it arrives.
    func confirmMove(_ request: MoveRequest, now: Bool) {
        moveRequest = nil
        guard let chat = terminals.chats.first(where: { $0.id == request.chat }), chat.surface != request.surface else { return }
        if now { Task { await move(chat, to: request.surface) } } else { moveLater(chat, to: request.surface) }
    }
    func cancelMove() { moveRequest = nil }
    /// Moves the chat once its reply has ended, well or not, and no message that waited has begun another.
    private func moveLater(_ chat: OpenChat, to surface: ChatSurface) {
        chat.stay()
        chat.movesLater = true
        let wait = terminals.settling
        chat.leaving = Task { [weak self, weak chat] in
            let there: @MainActor () -> Bool = { [weak self, weak chat] in self?.terminals.chats.contains(where: { $0 === chat }) == true }
            guard await Self.replied(chat, settling: wait, while: there), let self, let chat else { return }
            chat.leaving = nil
            chat.movesLater = false
            // One that ended by itself meanwhile stays where it is and says so.
            if !chat.over { await self.move(chat, to: surface) }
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

    /// What was known of a row's context goes as something else runs in it. The count that goes across a move stays where the same
    /// conversation goes on with the same model, as in the terminal that it was carried to (`carry`): else it was gone before it was said.
    func leaveCounts(of chat: OpenChat, goesOn: Bool) {
        chatFacts[chat.id] = nil
        chatContext[chat.id] = nil
        rolloutContext[chat.id] = nil
        contextCounters[chat.id] = nil
        if !goesOn { carriedContext[chat.id] = nil }
    }

    /// Opens a new chat in the Chat view and shows it: no terminal runs first, and its harness begins the conversation
    /// there (see `OpenChat.beginInChat`). `fence`: Keep to This Folder as chosen for this chat alone. `draft`: the chat
    /// written on the project's page, which is that new chat unless the project's choices have changed since. `quietly`:
    /// for a task of Run Later. It is listed and not shown, and calls nobody. `trust`: a question of its own about the
    /// folder.
    func openInChat(in path: String, model: String, tool: String, engine: any Engine, switches: NetSwitches, fence: Fence.Setting? = nil,
                    draft: OpenChat? = nil, quietly: Bool = false, trust: ChatFolderGate? = nil) -> OpenChat {
        if !quietly { notice = "" }
        let held = draft.flatMap { $0.folder == path && $0.model == model && $0.tool == tool && $0.engine?.identity == engine.identity ? $0 : nil }
        let chat = held ?? OpenChat.conversing(folder: path, model: model, tool: tool, engine: engine, font: terminals.font, theme: terminals.theme)
        if let held {
            leaveDraft(held)
            // The text size and the colours may have changed since the page made it.
            held.setFont(terminals.font)
            held.setTheme(terminals.theme)
        }
        terminals.add(chat)
        // Its engine is made with the chat's switches, as it begins.
        network.set(chat.id, switches)
        network.unwatched.remove(chat.id)
        chat.fenceChoice = fence
        chat.unattended = quietly
        if let trust { chat.chatMode.trust = trust }
        if !quietly { terminals.show(chat, focus: true) }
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
    private func chatEngine(for chat: OpenChat, session: String?) throws -> any ChatEngine {
        let runs = self.runs(chat), switches = network.starting(chat.id), setup = self.setup
        (chat.madeWith, chat.madeOn) = (switches, runs)
        // This is the start that a switch of an ended chat waited for. Left there, it would count for a later one.
        networkRestarts[chat.id] = nil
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
            return AcpEngine(harness: tool, aliases: { [weak self] in await self?.aliases(on: runs, for: tool) ?? [:] },
                             cut: { tool == "opencode" && OpenCodeStore.cut($0, in: $1) },
                             first: { AcpHarness.fetching(tool, folder: $0.folder) == nil ? nil : AcpHarness.fetchPatience },
                             stops: HookWiring.active.map { URL(fileURLWithPath: $0.files, isDirectory: true).appendingPathComponent("vibe-stop", isDirectory: true) }, connect: { start, words in
                let launch = try ChatLaunch.make(mode: .new, path: start.folder, model: start.model, tool: tool, engine: runs,
                                                 switches: switches, fence: fence(), setup: setup)
                let browser = BrowserWiring.session(tool, launch: launch, setup: setup.browser())
                return .pipe(try run.start(browser.servers.isEmpty ? launch : launch.without(BrowserWire.wordsVariable), words: words,
                                           adding: try AcpHarness.environment(tool, existing: launch.values, folder: start.folder,
                                                                                          session: start.resume)), browser: browser)
            })
        case "pi":
            // Pi goes on with a conversation by its id on its command line, which the engine adds after the recipe's.
            return PiRpcEngine(files: files, connect: { start, words in
                let launch = try ChatLaunch.make(mode: .new, path: start.folder, model: start.model, tool: "pi", engine: runs,
                                                 switches: switches, fence: fence().going(on: start.resume), setup: setup)
                return .pipe(try run.start(launch, words: words), unasked: setup.browser()?.unasked == true)
            })
        default:
            throw ChatEngineError.unsupported("show \(chat.harness.name) in the Chat view")
        }
    }
}
