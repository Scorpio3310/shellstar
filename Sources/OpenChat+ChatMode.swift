import Foundation

/// Moving a chat between its terminal and the Chat view (see `ChatSurface`). Each move ends the program that runs, as
/// closing the chat does, and then goes on with the same conversation in the other mode, by its id.
extension OpenChat {
    /// What a chat that is being moved says to whoever asks something of it that would start another program.
    static let stillMoving = "This chat is still moving. Try again in a moment."

    /// The conversation's id, as far as the chat knows it in either mode.
    var conversationID: String? { conversation?.session ?? session }

    /// Why the chat cannot move to `surface` now, in words for the person. Nil when it can.
    func refusal(to surface: ChatSurface) -> String? {
        // The terminal or the program of the move before is still being ended, and the move would start another.
        if moving != nil { return OpenChat.stillMoving }
        return ChatSurface.refusal(to: surface, from: self.surface, harness: harness, mode: mode, session: conversationID)
    }

    /// Whether a reply is being written, or waits for the person: ending the program now loses it.
    var replying: Bool {
        guard !over else { return false }
        // A first message that waits for the engine has begun no reply (see ChatTurns.swift).
        if let conversation { return conversation.busy || conversation.opening && conversation.held == nil }
        // One that has not worked on a turn in this run writes none: it may ask whether the folder is trusted.
        return running && ContextPanel.busy(activity) && worked
    }
    /// Whether one may be, as far as anyone can tell: the person has written to a harness that says nothing of its turns
    /// in its terminal.
    var mayReply: Bool { running && conversation == nil && activity == nil && wrote }
    /// The person, or another run in the chat, took back the move that waits for the reply's end.
    func stay() {
        leaving?.cancel()
        leaving = nil
        if movesLater { movesLater = false }
    }

    /// Ends the chat's terminal and goes on with its conversation in the Chat view. The conversation's turns so far
    /// are read from the harness's records once the terminal's programs have gone, and the harness then starts again
    /// on it, resumed by its id. One the harness had not written down yet, as a new Claude Code chat before its first
    /// message, is begun in the Chat view under the same id instead: there is nothing to go on with. So is a Codex one
    /// whose conversation the app never found, which had no message (see `ChatSurface.beginsUnknown`), under the id
    /// its new thread gets.
    func switchToChat() async -> ChatSwitch {
        if let reason = refusal(to: .chat) { return .refused(reason) }
        let id = conversationID
        guard id != nil || ChatSurface.beginsUnknown.contains(tool) else { return .refused("The conversation is not known.") }
        // Before the terminal ends: a conversation that another program writes stays where it is.
        if let id, let writer = chatMode.writing?(self, id) { return .refused(writer) }
        moving = .chat
        defer { moving = nil }
        let retired = discard(), retire = chatMode.retire
        let ending = Task { @MainActor in if let retire { await retire(retired) } }
        let controller = conversation(id)
        // Two programs on one conversation lose each other's messages: the next one waits for the terminal's to go.
        controller.hold(until: ending)
        let note = ChatSurface.prefill(harness)
        controller.note(note)
        enterChat(controller, resting: false)
        let arrival = Task {
            await ending.value
            let written = if let id { await recorded(id) } else { false }
            await readHistory(into: controller)
            if !written {
                controller.recorded = false
                controller.note(nil)
            }
            return written
        }
        // A message sent meanwhile waits for the turns so far, and for whether there is a conversation to go on with.
        controller.arrive(Task { _ = await arrival.value })
        let written = await arrival.value
        // The chat may have been closed meanwhile.
        guard conversation === controller else { return .refused("The chat was closed before it could move.") }
        controller.begin()
        return .switched(note: written ? note : nil)
    }

    /// Ends the chat's program in the Chat view and goes on with its conversation in a new terminal in the same row, or
    /// begins a new one there when the harness had not written this one down: no message went in the Chat view either.
    /// Until the program has gone the chat is about to run, and not over: nothing offers to go on with it meanwhile, a
    /// quit asks about it and keeps it, and no other chat opens its conversation.
    func switchToTerminal() async -> ChatSwitch {
        if let reason = refusal(to: .terminal) { return .refused(reason) }
        // Before the column goes.
        let program = process, stood = conversation?.rows.place
        guard let id = conversationID, let controller = leaveChat(for: .terminal) else { return .refused("The conversation is not known.") }
        moving = .terminal
        defer { moving = nil }
        if let release = chatMode.release { await release(controller) } else { await controller.end() }
        // The chat may have been closed meanwhile.
        guard phase == .starting else { return .refused("The chat was closed before it could move.") }
        leftChatView = ChatLeft(of: controller, session: id, stood: stood)
        let written = await recorded(id)
        guard phase == .starting else { return .refused("The chat was closed before it could move.") }
        leftChat()
        // A program that nothing ends still has the conversation, and two on one lose each other's messages.
        if let program, await !ProcessTree.end(ProcessTree.targets(for: program), grace: .zero).isEmpty {
            return .refused("\(harness.name) has not ended, so the chat was not opened in the terminal. Resume goes on with it there.")
        }
        await chatMode.resume(self, written ? id : nil, ChatSurface.terminalWords(tool, permission: controller.permission, effort: controller.effort,
                                                                                    ultracode: controller.ultracodeChosen == true))
        let notes = [written ? ChatSurface.prefill(harness) : nil,
                     ChatSurface.raised(harness, effort: controller.effort, ultracode: controller.ultracodeChosen == true)].compactMap { $0 }
        return .switched(note: notes.isEmpty ? nil : notes.joined(separator: " "))
    }

    /// Begins a new chat's conversation in the Chat view, with no terminal first. Claude Code's is given its id as it
    /// begins, as a chat moved there before its first message is (see `ChatSurface.named`); another harness's says its own.
    /// The conversation of a chat that was written on a project's page goes on (see `draftInChat`).
    func beginInChat() {
        guard phase == .starting, mode == .new, ChatSurface.begins(tool), conversation == nil || conversation?.page != nil else { return }
        let controller = conversation ?? unwritten()
        controller.page = nil
        enterChat(controller, resting: false)
        controller.begin()
    }
    /// Gives a new chat its conversation without starting anything: a project's page holds it, with the composer the
    /// person writes the first message in. `begin` is asked by whatever would start the harness.
    func draftInChat(_ begin: @escaping @MainActor () -> Void) {
        guard conversation == nil, phase == .starting, mode == .new, ChatSurface.offered(tool) else { return }
        let controller = unwritten()
        controller.page = begin
        enterChat(controller, resting: true)
    }
    /// A controller for a conversation that has not begun: nothing is written down yet, and there is nothing to read.
    private func unwritten() -> ChatSessionController {
        let controller = conversation(ChatSurface.named.contains(tool) ? UUID().uuidString.lowercased() : nil)
        controller.recorded = false
        controller.load(nil)
        return controller
    }

    /// A chat from the last time the app ran that was in Chat mode: its turns show, read from the harness's records,
    /// and nothing runs until a message is sent.
    func restInChat() {
        guard conversation == nil, ChatSurface.offered(tool), mode != .update else { return }
        // Its harness had not begun the conversation when the app quit: the message that waited for that begins it.
        guard let id = session else { return enterChat(unwritten(), resting: true) }
        let controller = conversation(id)
        enterChat(controller, resting: true)
        let arrival = Task {
            if await !recorded(id) { controller.recorded = false }
            else if await chatMode.unsaid?(self, id) == true { controller.recorded = false }
            await readHistory(into: controller)
            // It comes back in the mode it was left in, Never Ask too, and says so once (code review 2).
            if controller.permissionMode.title == ChatPermissionMode.neverAsk, controller.notice == nil {
                controller.note(ChatPermissionMode.stillNeverAsk)
            }
        }
        // A message sent meanwhile waits in the queue for the turns so far, as after a move from the terminal, but never for good:
        // read later than this, they come in before its turn (`ChatSessionController.load`).
        let limit = chatMode.longestReading, (over, ends) = AsyncStream<Never>.makeStream()
        Task { await arrival.value; ends.finish() }
        Task { try? await Task.sleep(for: limit); ends.finish() }
        controller.arrive(Task { for await _ in over {} })
    }

    /// Begins the program of a chat from last time whose turns only its program says, as an ACP agent's, once the chat
    /// is shown: it says them again, and nothing is sent (see `ChatSessionController.asleep`). Not while another program
    /// has the conversation open: the chat says where instead, and stays as it is.
    func wakeInChat() {
        guard let controller = conversation, controller.asleep, let id = controller.session, chatMode.asksFirst?(self) != true else { return }
        if let writer = chatMode.writing?(self, id) { return controller.note(writer) }
        controller.wake()
    }

    /// A controller for the conversation, whose engines the app makes. One back from its terminal begins in the mode it
    /// left the Chat view in, until its records say another: an ACP agent's records are read by the agent alone. What
    /// the person took back in the Review sheet stays taken back, and the harness is still told of it; and what the
    /// column showed stays, where the records or the harness say less of it.
    private func conversation(_ id: String?) -> ChatSessionController {
        let left = leftChatView.flatMap { $0.session == id ? $0 : nil }
        let permission = left?.permission ?? (chatMode.unasked?(self) == true ? .inFolder : nil)
        let controller = ChatSessionController(harness: tool, folder: folder, model: model, permission: permission, session: id) { [weak self] start in
            guard let self else { throw ChatEngineError.notRunning }
            // A conversation that another program has open since, here or outside the app, is not opened a second time.
            if let resumed = start.resume, let writer = self.chatMode.writing?(self, resumed) { throw ChatEngineError.refused(writer) }
            return try self.chatMode.engine(self, start)
        }
        // And one that another program opened after this chat did takes no more messages here.
        controller.writers = { [weak self] session in
            guard let self else { return nil }
            return self.chatMode.writing?(self, session)
        }
        controller.gate = chatMode.trust
        controller.checking = { [weak self, weak controller] in
            guard let self, let controller else { return nil }
            return self.chatMode.checker?(self, controller)
        }
        controller.checker = controller.checking()
        controller.thinks = { [weak self] model in self.flatMap { $0.chatMode.thinks?($0, model) } }
        controller.keptTo = { [weak self] in self.flatMap { $0.chatMode.keptTo?($0) } }
        controller.naming = { [weak self] ref in self.flatMap { $0.chatMode.naming?($0, ref) } }
        controller.fetching = { [tool, folder] in AcpHarness.fetching(tool, folder: folder) }
        controller.startRefusal = { [weak self] in
            guard let self, let ask = self.chatMode.startRefusal else { return nil }
            return await ask(self)
        }
        controller.beforeNext = { [weak self] in
            guard let self else { return }
            await self.chatMode.beforeNext?(self)
        }
        controller.brings = { [weak self] in self.flatMap { $0.chatMode.model?($0) } }
        if let keeping = chatMode.keeping { controller.keeping = keeping(self) }
        controller.line = chatMode.turns.map { ChatLinePlace(turns: $0, chat: self.id) }
        controller.watch.asks = { [weak self] in self.flatMap { $0.chatMode.asks?($0) } }
        controller.watch.runs = { [weak controller] in controller.map { ChatNow.of($0.transcript.openTurn, folder: $0.folder) != nil } ?? false }
        controller.lost = { [weak self] loss in
            guard let self else { return }
            self.chatMode.lost?(self, loss)
        }
        controller.movedOn = { [weak self] old, new in if let self { self.chatMode.movedOn?(self, old, new) } }
        controller.undo.moved = { [weak self] in if let self { self.chatMode.moved?(self) } }
        controller.undo.name = { [weak self] in self.map { $0.title.isEmpty ? $0.tool : $0.title } ?? "Another chat" }
        if let left {
            controller.reverted = left.reverted
            controller.untold = left.untold
            controller.keep(left)
        }
        // What the composer held when the chat went to its terminal.
        if let held = heldComposer {
            heldComposer = nil
            held.restore(into: controller)
        }
        return controller
    }

    /// Reads the conversation's turns away from the main actor and shows them, unless the chat has left Chat mode since.
    /// A conversation back from its terminal goes on in the mode it left the Chat view in, where the terminal only had
    /// the nearest to that one (see `ChatSurface.returning`).
    private func readHistory(into controller: ChatSessionController) async {
        guard let id = controller.session else { controller.load(nil); return }
        let read = chatMode.history, harness = tool, place = folder
        var history = await Task.detached { read(harness, place, id) }.value
        guard conversation === controller else { return }
        if harness == "codex", let said = history?.permission {
            let now = CodexAppServerEngine.unkept(said, kept: fm.fileExists(atPath: Fence.cacheFolder(for: place, harness: harness).path))
            // Back from its terminal in the fence, which has one sandbox for every mode: the mode it left in.
            history?.permission = now != said ? leftChatView.flatMap { $0.session == id ? $0.permission : nil } ?? now : now
        }
        if let left = leftChatView, left.session == id, let mode = left.permission, let said = history?.permission {
            history?.permission = ChatSurface.returning(said, left: mode, harness: harness)
        }
        controller.load(history)
    }

    /// Whether the harness has written the conversation down, asked away from the main actor.
    private func recorded(_ id: String) async -> Bool {
        let ask = chatMode.recorded, harness = tool, place = folder
        return await Task.detached { ask(harness, place, id) }.value
    }
}

extension ChatLeft {
    /// All that a conversation has in the Chat view as it goes. `stood`: where the person was, asked before the column went.
    @MainActor init(of controller: ChatSessionController, session: String, stood: ChatRowTable.Place?) {
        self.init(session: session, permission: controller.permission, marks: controller.marks,
                  reverted: controller.reverted, untold: controller.untold,
                  turns: controller.turns, seen: controller.seen, took: controller.took, thought: controller.thought,
                  figures: controller.meter.figures, ultracode: controller.ultracodeChosen,
                  rows: controller.rows, folds: controller.folds, stood: stood, seam: controller.seam,
                  endSeen: controller.knownEnd)
    }
}
