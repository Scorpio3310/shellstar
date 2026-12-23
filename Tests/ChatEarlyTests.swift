import Foundation
import Synchronization

extension Tests {
    /// A message sent after a start of the app, before the chat's earlier turns are read from its harness's records: it waits for them in the
    /// queue, for so long at the most, and they come in before its turn whenever they are read. SHELLSTAR_TEST_ONLY=chatearly, and part of
    /// chatcommands.
    static func chatEarly(_ root: URL) async throws {
        chatEarlyPast()
        try await chatEarlyWindow(root)
    }

    private static func earlyTurn(_ id: String, _ words: String, began: Date? = nil) -> ChatTurn {
        ChatTurn(id: id, items: [ChatItem(id: id + "-u", content: .user(ChatUserMessage(text: words)))], stop: .endTurn, began: began)
    }

    private static func chatEarlyPast() {
        let run = Date(timeIntervalSince1970: 1_800_000_000), own = [earlyTurn("turn-1", "Go on")]
        func past(_ said: [ChatTurn], _ own: [ChatTurn]) -> [String] { ChatSessionController.past(said, before: run, own: own).map(\.id) }
        let timed = [earlyTurn("a", "Hello", began: run - 90), earlyTurn("b", "Go on", began: run - 60)]
        check(past(timed, own) == ["a", "b"] && past(timed + [earlyTurn("c", "Go on", began: run + 1)], own) == ["a", "b"] && past(timed + [earlyTurn("c", "Go on")], own) == ["a", "b"],
              "Of the records' turns, the run's own is left out by its time, or by its words while it has none; the same words said before stay")
        check(past([earlyTurn("a", "Hello"), earlyTurn("b", "Go on")], own) == ["a"] && past([earlyTurn("a", "Hello"), earlyTurn("b", "Hello")], own) == ["a", "b"] && past([], own).isEmpty
              && past([earlyTurn("a", "Hello"), earlyTurn("b", "Go on"), earlyTurn("c", "More")], own + [earlyTurn("turn-2", "More")]) == ["a"],
              "So it is in records without times")
    }

    @MainActor private static func chatEarlyWindow(_ root: URL) async throws {
        let (state, folder, store) = try await networkWaitWindow(root, "chat-early", plan: "exec cat\n")
        /// Whether the records are still being read, and what they say then.
        let reading = Mutex(true), records = Mutex<ChatHistory?>(ChatHistory(turns: [earlyTurn("old", "Hello", began: Date(timeIntervalSince1970: 1_700_000_000))]))
        defer { reading.withLock { $0 = false } }
        state.terminals.chatMode.history = { _, _, _ in
            while reading.withLock({ $0 }) { Thread.sleep(forTimeInterval: 0.01) }
            return records.withLock { $0 }
        }
        var engines: [UUID: FakeChatEngine] = [:]
        state.terminals.chatMode.engine = { chat, _ in
            let engine = FakeChatEngine(harness: chat.tool)
            engines[chat.id] = engine
            return engine
        }
        /// A chat of the Chat view from the last time the app ran, whose records take long.
        func back(_ tool: String = "claude", within limit: Duration = .seconds(60)) -> (OpenChat, ChatSessionController)? {
            reading.withLock { $0 = true }
            state.terminals.chatMode.longestReading = limit
            state.terminals.restore([KeptChat(folder: folder.path, harness: tool, model: large, session: UUID().uuidString.lowercased(), surface: .chat)])
            guard let chat = state.terminals.chats.last, let conversation = chat.conversation else { return nil }
            state.network.set(chat.id, NetSwitches())
            return (chat, conversation)
        }
        func write(_ words: String, in conversation: ChatSessionController) {
            conversation.draft = words
            Task { try? await conversation.enter() }
        }
        func sent(_ chat: OpenChat) async -> [String] { await engines[chat.id]?.asked.filter { $0.hasPrefix("send") } ?? [] }
        func turns(_ conversation: ChatSessionController) -> [String] { conversation.turns.map(\.id) }
        let soon = Duration.milliseconds(300)
        /// The reply ends, and the engine is the next chat's.
        func over(_ chat: OpenChat, _ conversation: ChatSessionController, then more: ChatEvent...) async {
            await engines[chat.id]?.say(.turnEnded(.endTurn, usage: nil))
            for event in more { await engines[chat.id]?.say(event) }
            _ = await networkWaitUntil { !conversation.busy }
        }

        // It waits where the person sees it, and the turns so far come first.
        guard let (chat, conversation) = back() else { return check(false, "A chat of the Chat view comes back") }
        write("Go on", in: conversation)
        let queued = await networkWaitUntil { conversation.queued.map(\.text) == ["Go on"] }
        try await Task.sleep(for: soon)
        check(queued && engines[chat.id] == nil && conversation.queued.count == 1 && !conversation.loaded && conversation.draft.isEmpty,
              "A message sent before the earlier turns are read stands in the queue, and nothing starts yet: \(conversation.queued.map(\.text)), \(conversation.phase)")
        // The app is quit in between: the words are kept with the chat.
        state.freeze()
        await state.settled()
        let row = store.openChats().first { $0.session == chat.session }?.composer
        let later = ChatSessionController(harness: "claude", folder: folder.path, model: large) { _ in FakeChatEngine() }
        row?.restore(into: later)
        check(later.queued.map(\.text) == ["Go on"], "A quit in between keeps it with the chat, and the next start has it over the field: \(String(describing: row))")
        state.thaw()
        reading.withLock { $0 = false }
        let went = await networkWaitUntil { await sent(chat) == ["send Go on"] && conversation.turns.count == 2 }
        check(went && turns(conversation) == ["old", "turn-1"] && conversation.seam == "old" && conversation.queued.isEmpty, "Once they are read it goes, and its turn stands after them: \(turns(conversation))")

        await over(chat, conversation)

        // Records that take longer than a message waits.
        guard let (slow, talk) = back(within: soon) else { return check(false, "Another comes back") }
        write("Go on", in: talk)
        let gone = await networkWaitUntil { await sent(slow) == ["send Go on"] && talk.turns.count == 1 }
        check(gone && !talk.loaded && turns(talk) == ["turn-1"], "Never for good: after the longest wait it goes without them: \(turns(talk)), \(talk.phase)")
        // By now the records have the run's own turn too.
        records.withLock { $0?.turns.append(earlyTurn("own", "Go on")) }
        reading.withLock { $0 = false }
        let came = await networkWaitUntil { talk.loaded }
        check(came && turns(talk) == ["old", "turn-1"] && talk.seam == "old" && talk.busy, "Read later, they come in before its turn, which is there once: \(turns(talk))")
        await over(slow, talk)
        write("And now", in: talk)
        let further = await networkWaitUntil { talk.turns.count == 3 }
        check(further && turns(talk) == ["old", "turn-1", "turn-2"], "and the chat goes on from there: \(turns(talk))")
        await over(slow, talk)

        // Cleared before they were read: they are another conversation's.
        guard let (third, wiped) = back(within: soon) else { return check(false, "A third comes back") }
        write("Go on", in: wiped)
        _ = await networkWaitUntil { wiped.turns.count == 1 }
        await over(third, wiped, then: .cleared(session: UUID().uuidString.lowercased()))
        _ = await networkWaitUntil { wiped.turns.isEmpty }
        reading.withLock { $0 = false }
        _ = await networkWaitUntil { wiped.loaded }
        check(wiped.loaded && !turns(wiped).contains("old"), "A chat that was cleared meanwhile doesn't get them back: \(turns(wiped))")

        // A harness that says its past turns again as it goes on.
        guard let (fourth, codex) = back("codex", within: soon) else { return check(false, "One of Codex comes back") }
        write("Go on", in: codex)
        _ = await networkWaitUntil { codex.turns.count == 1 }
        reading.withLock { $0 = false }
        _ = await networkWaitUntil { codex.loaded }
        check(codex.loaded && turns(codex) == ["turn-1"], "Codex says them itself, so they don't come twice: \(turns(codex))")
        await over(fourth, codex)

        // Nothing to read, or records that can't be.
        records.withLock { $0 = nil }
        guard let (none, bare) = back() else { return check(false, "One without records comes back") }
        write("Go on", in: bare)
        _ = await networkWaitUntil { bare.queued.count == 1 }
        reading.withLock { $0 = false }
        let free = await networkWaitUntil { await sent(none) == ["send Go on"] && bare.turns.count == 1 }
        check(free && bare.queued.isEmpty, "With nothing read, it goes as soon as that is known: \(turns(bare))")
        await over(none, bare)

        // The chat goes while it waits.
        guard let (closed, quiet) = back() else { return check(false, "The last comes back") }
        write("Go on", in: quiet)
        _ = await networkWaitUntil { quiet.queued.count == 1 }
        state.terminals.close(closed)
        reading.withLock { $0 = false }
        try await Task.sleep(for: soon)
        check(engines[closed.id] == nil, "A chat closed while its message waits starts nothing")
        state.terminals.leaving = true
        state.terminals.endAll()
        _ = await networkWaitUntil { !state.terminals.busy }
    }
}
