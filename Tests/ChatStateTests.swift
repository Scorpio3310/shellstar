import Foundation
import SQLite3
import Synchronization

/// What the checks of Chat mode note down, in order, from the stand-ins they hand the app.
@MainActor private final class ChatStateLog {
    var lines: [String] = []
    var starts: [ChatStart] = []
}

/// What the folder-trust checks count: engines made, questions asked, yeses kept.
@MainActor private final class FolderTrustLog {
    var made = 0, asks = 0
    var kept: [ChatFolderTrust] = []
}

/// One record of a harness's file, as one line of JSON.
private func record(_ object: [String: Any]) -> String {
    String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
}

extension Tests {
    /// A chat in Chat mode and how it meets the rest of the app: the controller over its engine, the states its row, the
    /// menu bar and the notifications follow, the move between its terminal and the Chat view, and its history read
    /// back without starting the harness. Part of SHELLSTAR_TEST_ONLY=chatmodel.
    static func chatState(_ root: URL) async throws {
        chatStateWords()
        chatStatePatch()
        try chatStateKept(root)
        try await chatStateSwitch(root)
        try await chatStateCommands(root)
        try await chatStateNight(root)
        try await chatStateFresh(root)
        try await chatStateCodexAskFirst(root)
        try await chatStateRevertsKept(root)
        try await chatStateShownKept(root)
        try await chatStateRecordTimes(root)
        try await chatStateKeptTurns(root)
        try await chatStateRoundTripNotes(root)
        try await chatStateAgainUnseen(root)
        try await chatStateTerminalWentOn(root)
        try await chatStateStoppedTimes(root)
        try await chatStateRefused()
        try await chatStateCodex(root)
        try chatStateClaudeHistory(root)
        try chatStateCodexHistory(root)
        try await chatStateRestored(root)
        try await chatStateKeptEnded(root)
        try await chatStateKeptMode(root)
        try await chatStateRestartWaits(root)
        try await chatStateMoving(root)
        try await chatStateLateStart(root)
        try await chatStateQueuedWhileStarting()
        try await chatStateContinue(root)
        try await chatStateReplay(root)
        try await chatStateJoined(root)
        try await chatStateCodexRestored(root)
        try await chatStatePipeRun(root)
        try await chatStateCodexFresh()
        try await chatStateBeginsInChat(root)
        chatStateSummary()
        try chatStateOutsideWriters(root)
        try await chatStateWriters()
        try await chatStateCompacts(root)
        try await chatStateWakes()
        try await chatStateLateWriter()
        try await chatStateHookTrust()
        try chatStateFolderRecords(root)
        try await chatStateFolderTrust()
        try await chatStateNeverAsk()
    }

    /// Waits until `done` holds, or `limit` has passed. Whether it held.
    private static func until(_ limit: Duration = .seconds(5), _ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while await !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    /// Chats that tell the checks what they would show and say, with nobody looking at them.
    private static func watched() -> (chats: OpenChats, notices: () -> [ChatNotice], badges: () -> [Int]) {
        final class Seen { var notices: [ChatNotice] = []; var badges: [Int] = [] }
        let seen = Seen(), chats = OpenChats()
        chats.effects = ChatEffects(active: { false }, bounce: {}, badge: { seen.badges.append($0) }, bell: { _ in },
                                    notify: { seen.notices.append($0) }, withdraw: { _ in })
        // The conversations these chats go on with are written down, unless a check says otherwise.
        chats.chatMode.recorded = { _, _, _ in true }
        return (chats, { seen.notices }, { seen.badges })
    }

    // MARK: The state of a run, in a terminal chat's words

    static func chatStateWords() {
        var state = ChatRunState()
        var chat = ChatTranscript(session: ChatSession(harness: "claude", folder: "/p", model: "m", permission: .ask))
        check(state.next(chat) == nil, "A program that has not said it runs says nothing of what it does")
        chat.apply(.session(id: "s", model: nil, permission: nil))
        let idle = state.next(chat)
        check(idle?.activity == .idle && idle?.reason == nil && state.next(chat) == nil, "Once it runs it is idle, and says so once")
        chat.apply(.turnStarted(id: "a"))
        check(state.next(chat)?.activity == .working, "A turn at work is working")
        chat.apply(.approval(id: "ask", ChatApproval(tool: nil, kind: .execute, summary: "Run npm test")))
        check(state.next(chat)?.activity == .waiting(ChatActivity.call(kind: "permission", message: "Run npm test")),
              "An approval is waiting for the person, in the words a terminal's request has")
        chat.apply(.approvalResolved(id: "ask", .chosen(.once)))
        check(state.next(chat)?.activity == .working, "Answered, it works again")
        chat.apply(.turnEnded(.maxTokens, usage: nil))
        let long = state.next(chat)
        check(long?.activity == .failed && long?.reason == ChatProblem.cut.title("Codex"),
              "A reply cut at the most the model may write stopped the turn")
        chat.apply(.turnStarted(id: "b"))
        _ = state.next(chat)
        chat.apply(.question(id: "q", ChatQuestion(parts: [ChatQuestion.Part(header: "File", text: "Which file?")])))
        check(state.next(chat)?.activity == .waiting(ChatActivity.call(kind: "question", message: "Which file?")),
              "A question is waiting for the person")
        chat.apply(.turnEnded(.cancelled, usage: nil))
        check(state.next(chat)?.activity == .idle, "A turn the person stopped leaves the chat idle, which tells nobody")
        chat.apply(.turnStarted(id: "c"))
        _ = state.next(chat)
        chat.apply(.turnEnded(.error(#"API Error: 500 {"error":{"message":"boom"}}"#), usage: nil))
        let failed = state.next(chat)
        check(failed?.activity == .failed && failed?.reason == "boom (500)", "A server's error is said in the app's words for it")
        chat.apply(.turnStarted(id: "d"))
        _ = state.next(chat)
        chat.apply(.turnEnded(.endTurn, usage: nil))
        check(state.next(chat)?.activity == .done && state.next(chat) == nil, "A turn that finished is done, once")
        for asks in [false, true] {
            chat.apply(.turnStarted(id: "clear"))
            if asks { chat.apply(.approval(id: "ask-2", ChatApproval(tool: nil, kind: .execute, summary: "Run npm test"))) }
            _ = state.next(chat)
            chat.apply(.cleared(session: "t"))
            check(state.next(chat)?.activity == .idle && state.next(chat) == nil, "A turn that went with its conversation leaves the chat idle, though nobody can say how it ended")
            chat.apply(.turnEnded(.endTurn, usage: nil))
            check(state.next(chat) == nil && chat.session.status == .idle, "And its end afterwards is no news")
        }
        chat.apply(.turnStarted(id: "e"))
        check(state.next(chat)?.activity == .working, "The next turn works as any other")
        chat.apply(.turnEnded(.endTurn, usage: nil))
        check(state.next(chat)?.activity == .done, "And is done")
    }

    /// A command of the harness's own that no model answers: afterwards the row, the queue and the engine are free.
    static func chatStateCommands(_ root: URL) async throws {
        let (chats, _, _) = watched()
        let engine = FakeChatEngine()
        chats.chatMode.engine = { _, _ in engine }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.retire = { _ in }
        let chat = OpenChat.still(folder: root.appendingPathComponent("shop").path, model: "demo-model", tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d")
        chats.add(chat)
        _ = await chat.switchToChat()
        guard let conversation = chat.conversation else { check(false, "The chat is in the Chat view"); return }
        _ = await until { chat.running }
        func works() -> Bool { chats.turns.facts().contains { $0.id == chat.id && $0.state != .resting } }
        // What Claude Code says after each, as it was seen to: /clear begins a new conversation, a failed one says why.
        let ends: [(String, [ChatEvent])] = [
            ("/clear", [.cleared(session: "aaaaaaaa-1111-4111-8111-111111111111"), .turnEnded(.endTurn, usage: nil)]),
            ("/compact", [.compaction(id: "c", ChatCompaction(automatic: false, before: 10, done: true)), .turnEnded(.endTurn, usage: nil)]),
            ("/context", [.notice(id: nil, ChatNote(level: .info, text: "## Context Usage")), .turnEnded(.endTurn, usage: nil)]),
            ("/nosuch", [.turnEnded(.endTurn, usage: nil)]),
            ("/clear", [.cleared(session: nil), .turnEnded(.endTurn, usage: nil)]),
            ("Do it", [.turnEnded(.error("API Error: 500"), usage: nil)])
        ]
        for (index, (words, events)) in ends.enumerated() {
            try await conversation.send(words)
            let began = await until { chat.activity == .working && works() }
            conversation.draft = "Next \(index)"
            conversation.queue()
            for event in events { await engine.say(event) }
            let went = await until { conversation.queued.isEmpty && conversation.lastMessage == "Next \(index)" }
            await engine.say(.text(id: "r\(index)", "Yes."), .turnEnded(.endTurn, usage: nil))
            let free = await until { chat.activity == .done && !works() && SidebarMood.of(chat) == .done }
            check(began && went && free, "After \(words) what was queued goes, and then the chat is done: \(began) \(went) \(free) \(chat.activity)")
            // And with nothing queued.
            try await conversation.send(words)
            _ = await until { chat.activity == .working }
            for event in events { await engine.say(event) }
            let rests = await until { chat.activity != .working && !works() && !conversation.busy && SidebarMood.of(chat) != .working }
            check(rests, "After \(words) alone the row, the menu bar's count and the engine's line are free: \(chat.activity)")
        }
        await conversation.end()
        chats.close(chat)
    }

    static func chatStatePatch() {
        let patch = """
            *** Begin Patch
            *** Add File: Tests/b.swift
            +let b = 1
            *** Update File: old.swift
            *** Move to: new.swift
            @@ func a()
            -let x = 1
            +let x = 2
             let y = 3
            @@
            -a
            +b
            *** Delete File: gone.swift
            *** End Patch
            """
        let files = CodexHistory.patch(patch)
        check(files.count == 3 && files[0].path == "Tests/b.swift" && files[0].created && files[0].hunks.first?.oldStart == 0
              && files[0].hunks.first?.lines == [DiffModel.Line(kind: .added, text: "let b = 1")],
              "A file a patch adds is new, its lines all added")
        check(files[1].path == "new.swift" && files[1].oldPath == "old.swift" && !files[1].numbered && files[1].hunks.count == 2
              && files[1].hunks[0].lines.map(\.kind) == [.removed, .added, .context] && files[1].added == 2 && files[1].removed == 2,
              "A file a patch moves goes by its new name, hunk by hunk, without the file's line numbers")
        check(files[2].path == "gone.swift" && files[2].deleted && files[2].hunks.isEmpty, "A file a patch deletes is deleted")
        let merged = ChatChanges.merged([DiffModel.replacing("a", with: "b", path: "x.swift", line: 3),
                                         DiffModel.writing("new\n", path: "y.swift"),
                                         DiffModel.replacing("b", with: "c", path: "x.swift")])
        check(merged.map(\.path) == ["x.swift", "y.swift"] && merged[0].hunks.count == 2 && !merged[0].numbered,
              "The changes to one file go together, in the order they were made")
    }

    /// The mode is kept with the chat for the next start, in a way older versions read past.
    static func chatStateKept(_ root: URL) throws {
        let id = "1f0e2d3c-4b5a-4968-8776-a5b4c3d2e1f0"
        let chat = KeptChat(folder: "/p", harness: "claude", model: "m", session: id, surface: .chat)
        let written = String(decoding: try JSONEncoder().encode(chat), as: UTF8.self)
        check(written.contains(#""surface":"chat""#) && (try? JSONDecoder().decode(KeptChat.self, from: Data(written.utf8))) == chat,
              "A chat in Chat mode is kept as one")
        let old = try JSONDecoder().decode(KeptChat.self, from: Data(#"{"folder":"/p","harness":"claude","model":"m"}"#.utf8))
        let later = try JSONDecoder().decode(KeptChat.self, from: Data(#"{"folder":"/p","harness":"claude","model":"m","surface":"split"}"#.utf8))
        check(old.surface == nil && later.surface == .terminal, "A chat kept before there was a Chat view, or by a later version, is in its terminal")
        check(chat.sound && !KeptChat(folder: "/p", harness: "openclaw", model: "m", session: "s", surface: .chat).sound
              && !KeptChat(folder: "/p", harness: "claude", model: "m", surface: .chat).sound,
              "Only a chat of a harness with a Chat view and a known conversation is kept in Chat mode")
        let store = Store(root.appendingPathComponent("chat-state-store"))
        try store.keep(chats: [chat, KeptChat(folder: "/q", harness: "codex", model: "m", session: id)])
        check(store.openChats() == [chat, KeptChat(folder: "/q", harness: "codex", model: "m", session: id)],
              "The next start has each chat in the mode it was in")
    }

    // MARK: Moving a chat

    /// A Claude Code chat moves from its terminal to the Chat view and back, and its row, the menu bar's counts, the
    /// Dock's number and the notifications follow the engine as they follow a terminal.
    static func chatStateSwitch(_ root: URL) async throws {
        let (chats, notices, badges) = watched()
        let log = ChatStateLog(), engine = FakeChatEngine()
        let id = "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d"
        chats.chatMode.engine = { _, start in
            log.lines.append("engine")
            log.starts.append(start)
            return engine
        }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.retire = { retired in
            log.lines.append("retire" + (retired.view == nil ? "" : " with its terminal"))
            try? await Task.sleep(for: .milliseconds(30))
            log.lines.append("retired")
        }
        let chat = OpenChat.still(folder: root.appendingPathComponent("shop").path, model: "demo-model", tool: "claude", mode: .resume,
                                  phase: .running, activity: .idle)
        chat.note(session: id)
        chats.add(chat)

        let moved = await chat.switchToChat()
        let note = ChatSurface.prefill(chat.harness)
        guard let conversation = chat.conversation else { check(false, "The chat moved to the Chat view"); return }
        check(moved == .switched(note: note) && note?.contains("rereads the whole conversation") == true && conversation.notice == note,
              "The move says that Claude Code reads the conversation again with the next message")
        check(await until { chat.running } && chat.surface == .chat && log.lines == ["retire with its terminal", "retired", "engine"]
              && log.starts.first == ChatStart(folder: chat.folder, model: "demo-model", permission: .ask, resume: id)
              && conversation.session == id && chat.session == id && SidebarMood.of(chat) == .running && SidebarWords.words(chat) == "Idle",
              "The terminal ends first, then the harness starts in the Chat view on the same conversation, resumed by its id")
        check(notices().isEmpty && !chat.attention, "Moving tells nobody")

        try await conversation.send("Fix the build")
        check(await until { chat.activity == .working } && SidebarMood.of(chat) == .working && ChatTally(chats.chats).working == 1
              && conversation.status == .working,
              "A turn at work shows as working in the row and in the menu bar")
        await engine.say(.approval(id: "ask-1", ChatApproval(tool: nil, kind: .execute, summary: "Run swift build")))
        check(await until { chat.attention } && SidebarMood.of(chat) == .waiting && badges().last == 1
              && notices().last?.subtitle == "Claude Code asks for permission" && notices().last?.body == "Run swift build"
              && conversation.pendingApproval?.id == "ask-1" && conversation.notice == note,
              "Waiting for an approval is waiting for you: the row, the Dock's number and a notification say so")
        try await conversation.approve("ask-1")
        check(await until { !chat.attention } && chat.activity == .working && badges().last == 0 && conversation.pendingApproval == nil,
              "Approved, the chat works again and its mark goes")

        await engine.say(.usage(ChatUsage(input: 100, cachedInput: 900, output: 50, context: 1050, window: 32768)))
        check(await until { chat.usage?.context == 1050 } && chat.usage == HookUsage(context: 1050, input: 1000, output: 50)
              && chat.limit == 32768 && !chat.crowded && conversation.facts == ChatFacts(model: "demo-model", tokens: 1050),
              "The engine's tokens feed the line under the chat: the context used, the window, and what the chat has read and written")
        await engine.say(.usage(ChatUsage(input: 10, cachedInput: 0, output: 10, context: 31_000, window: 32768)))
        check(await until { chat.usage?.context == 31_000 } && chat.crowded == StatusItem.crowded(tokens: 31_000, limit: 32768) && chat.crowded,
              "A context that is almost full is said as for a terminal")

        // The same failing command three times is going in circles, as the hooks would tell of a terminal.
        for call in 1 ... 3 {
            await engine.say(.toolStarted(id: "bash-\(call)", name: "Bash", kind: .execute, title: "swift build"),
                             .toolInput(id: "bash-\(call)", #"{"command":"swift build"}"#),
                             .toolFinished(id: "bash-\(call)", output: "error: no such module", failed: true))
        }
        check(await until { chat.stuck != nil } && chat.stuck?.count == 3 && SidebarMood.of(chat) == .stuck
              && notices().last?.subtitle == "Claude Code may be stuck",
              "Notice Stuck Chats sees the engine's tool calls")
        check(conversation.notice == nil, "The note about the move goes once the reply has begun, before the turn ends")

        await engine.say(.text(id: "reply", "Built."), .turnEnded(.endTurn, usage: ChatUsage(context: 2000)))
        check(await until { chat.activity == .done } && SidebarMood.of(chat) == .done && notices().last?.body == "Claude Code is done"
              && chat.usage?.context == 2000 && chat.usage?.input == 1010 && conversation.notice == nil,
              "A finished turn is done, as for a terminal, and the note about the move has gone")

        try await conversation.send("Again")
        _ = await until { chat.activity == .working }
        await engine.say(.turnEnded(.error(#"API Error: 500 {"error":{"message":"boom"}}"#), usage: nil))
        check(await until { chat.activity == .failed } && chat.trouble?.text == "boom (500)" && SidebarMood.of(chat) == .stopped
              && notices().last?.subtitle == "Claude Code stopped" && notices().last?.body == "boom (500)",
              "A turn that ended in an error stopped the chat, with the reason")

        try await conversation.send("Once more")
        _ = await until { chat.activity == .working }
        await conversation.stop()
        check(await until { chat.activity == .idle } && chat.trouble == nil && notices().last?.body == "boom (500)",
              "A turn the person stopped tells nobody")
        try await conversation.send("Add a file")
        _ = await until { chat.activity == .working }
        let written = chat.folder + "/a.swift"
        await engine.say(.toolStarted(id: "edit", name: "Write", kind: .edit, title: "a.swift"),
                         .toolUpdated(id: "edit", ChatToolUpdate(diffs: [DiffModel.writing("let a = 1\n", path: written)])),
                         .toolFinished(id: "edit", output: nil, failed: false))
        check(await until { conversation.turnDiff.count == 1 } && conversation.turnDiff.first?.path == written
              && conversation.changes.map(\.files.count) == [1] && conversation.chatDiff.map(\.path) == [written],
              "The Changes pane has this turn's files and the whole chat's")
        let draft = chat.insert("@a.swift")
        check(draft && conversation.draft == "@a.swift", "What the browser points at goes into the message being written")

        let before = notices().count
        chat.chatMode.resume = { _, id, _ in log.lines.append("resume \(id ?? "new"), \(conversation.running ? "still running" : "after it ended")") }
        let back = await chat.switchToTerminal(), asked = await engine.asked
        check(back == .switched(note: note) && asked.last == "stop" && chat.surface == .terminal && chat.conversation == nil
              && chat.over && chat.stop == nil && SidebarMood.of(chat) == .ended && notices().count == before,
              "Moving back ends the Chat view's program, quietly")
        check(log.lines.dropFirst(3) == ["resume \(id), after it ended"],
              "The terminal starts again on the same conversation once the Chat view's program has gone, and nothing else started meanwhile")
        _ = chats
    }

    /// A healthy night's work is no circle, or a task of Run Later would end by it: the tests after each edit. Codex names of an
    /// edit the file alone, so all six look the same but for what they changed.
    static func chatStateNight(_ root: URL) async throws {
        let (chats, _, _) = watched(), engine = FakeChatEngine()
        chats.chatMode.engine = { _, _ in engine }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.retire = { _ in }
        let chat = OpenChat.still(folder: root.appendingPathComponent("night").path, model: "demo-model", tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "2d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d")
        chats.add(chat)
        _ = await chat.switchToChat()
        guard let conversation = chat.conversation else { return check(false, "The chat moves to the Chat view") }
        _ = await until { conversation.phase == .running }
        try await conversation.send("Refactor it")
        _ = await until { chat.activity == .working }
        func tests(_ id: String) async {
            await engine.say(.toolStarted(id: id, name: "Bash", kind: .execute, title: "npm test"), .toolInput(id: id, #"{"command":"npm test"}"#),
                             .toolFinished(id: id, output: "12 passed in \(id.count).2 s", failed: false))
        }
        for round in 1 ... 6 {
            await engine.say(.toolStarted(id: "change-\(round)", name: "fileChange", kind: .edit, title: "a.ts"),
                             .toolInput(id: "change-\(round)", #"{"changes":[{"path":"a.ts","kind":"update"}]}"#),
                             .toolUpdated(id: "change-\(round)", ChatToolUpdate(diffs: [DiffModel.writing("let a = \(round)\n", path: chat.folder + "/a.ts")])),
                             .toolFinished(id: "change-\(round)", output: nil, failed: false))
            await tests("test-\(round)")
        }
        await engine.say(.toolStarted(id: "mark", name: "Read", kind: .read, title: "b.ts"), .toolFinished(id: "mark", output: "b", failed: false))
        check(await until { conversation.transcript.item("mark") != nil } && chat.circles == nil && chat.stuck == nil,
              "Six edits of one file and the same tests after each are no circle: a task of Run Later goes on")
        for round in 1 ... 4 { await tests("again-\(round)") }
        check(await until { chat.circles != nil } && chat.circles?.kind == .repeating && chat.circles?.count == 5, "The same tests five times with nothing done in between are one")
        chats.close(chat)
        _ = await until { !chats.busy }
    }

    /// A new Claude Code chat moved to the Chat view before its first message: Claude Code says the conversation's id as
    /// it starts, but has no transcript of it yet and refuses to go on with it. The Chat view begins it under the same
    /// id, and goes on with it once a message has gone. Moved back with no message, its terminal begins a new one.
    static func chatStateFresh(_ root: URL) async throws {
        let home = root.appendingPathComponent("fresh-claude-projects"), folder = root.appendingPathComponent("fresh").path
        let id = "4b3a2918-0f7e-4d6c-9b5a-1e2d3c4b5a69"
        let place = home.appendingPathComponent(Sessions.folderName(folder))
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        let transcript = place.appendingPathComponent(id + ".jsonl")
        let codex = root.appendingPathComponent("fresh-codex-home")
        check(!ChatSurface.recorded(harness: "claude", folder: folder, session: id, claude: home)
              && !ChatSurface.recorded(harness: "codex", folder: folder, session: id, codex: codex)
              && !ChatSurface.recorded(harness: "claude", folder: folder, session: "not-an-id", claude: home),
              "A Claude Code conversation with no transcript is not written down, nor a Codex thread with no rollout")
        let rollout = codex.appendingPathComponent("sessions/2026/12/20/rollout-2026-12-20T16-49-14-\(id).jsonl")
        try fm.createDirectory(at: rollout.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: rollout)
        check(ChatSurface.recorded(harness: "codex", folder: folder, session: id, codex: codex)
              && ChatSurface.recorded(harness: "openclaw", folder: folder, session: id, claude: home, codex: codex),
              "A Codex thread is written down once it has its rollout; another harness's is taken to be")
        try Data().write(to: transcript)
        check(!ChatSurface.recorded(harness: "claude", folder: folder, session: id, claude: home), "Nor is one with an empty transcript")
        try fm.removeItem(at: transcript)

        let (chats, _, _) = watched()
        let log = ChatStateLog()
        chats.chatMode.engine = { _, start in log.starts.append(start); return FakeChatEngine() }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.retire = { _ in }
        chats.chatMode.recorded = { ChatSurface.recorded(harness: $0, folder: $1, session: $2, claude: home) }
        chats.chatMode.resume = { _, id, words in log.lines.append("terminal \(id ?? "new"): \(words.joined(separator: " "))") }
        let chat = OpenChat.still(folder: folder, model: "demo-model", tool: "claude", phase: .running, activity: .idle)
        chat.note(session: id)
        chats.add(chat)

        let moved = await chat.switchToChat()
        guard let first = chat.conversation else { check(false, "A new chat moves to the Chat view"); return }
        check(moved == .switched(note: nil) && first.notice == nil, "There is nothing to read again, and the move says nothing of it")
        check(await until { chat.running }
              && log.starts == [ChatStart(folder: folder, model: "demo-model", permission: .ask, resume: nil, named: id)]
              && first.session == id && chat.session == id && !first.recorded,
              "Its harness begins the conversation in the Chat view under the id its terminal said, rather than resuming it: \(log.starts)")
        let back = await chat.switchToTerminal()
        check(back == .switched(note: nil) && log.lines == ["terminal new: --permission-mode default"] && chat.surface == .terminal,
              "Moved back before any message, its terminal begins a new conversation, in the mode the chat had")

        // Again, and a message goes: the conversation is written from then on.
        log.lines = []
        _ = await chat.switchToChat()
        guard let second = chat.conversation else { check(false, "It moves to the Chat view again"); return }
        _ = await until { chat.running }
        try await second.send("Hello")
        try "{}\n".write(to: transcript, atomically: true, encoding: .utf8)
        await second.restart()
        check(await until { log.starts.count == 3 && chat.running }
              && log.starts.last == ChatStart(folder: folder, model: "demo-model", permission: .ask, resume: id) && second.recorded,
              "Once a message has gone, the next program goes on with the conversation by its id: \(log.starts.last.map { "\($0)" } ?? "none")")
        let again = await chat.switchToTerminal()
        check(again == .switched(note: ChatSurface.prefill(chat.harness)) && log.lines == ["terminal \(id): --permission-mode default"],
              "Moved back then, its terminal goes on with it")
        check(ChatSurface.raised(chat.harness, effort: "low", ultracode: true) == "With Ultracode on it starts there at Extra High."
              && ChatSurface.raised(chat.harness, effort: "xhigh", ultracode: true) == nil && ChatSurface.raised(chat.harness, effort: "low", ultracode: false) == nil,
              "Ultracode takes the effort to Extra High in the terminal, and the move says so where that is a change")
        chats.close(chat)
        _ = await until { !chats.busy }
    }

    /// Never Ask chosen in a Claude Code chat that asks: Claude Code takes it only as it starts, so the chat starts it again
    /// on the same conversation, between turns.
    static func chatStateNeverAsk() async throws {
        let made = Mutex<[FakeChatEngine]>([])
        let conversation = ChatSessionController(harness: "claude", folder: "/someone/repo", model: "m") { _ in
            let engine = FakeChatEngine(harness: "claude", restartsFor: .bypass)
            made.withLock { $0.append(engine) }
            return engine
        }
        conversation.begin()
        _ = await until { conversation.running }
        try await conversation.send("Hello")
        _ = await until { conversation.busy }
        do { try await conversation.setPermission(.bypass); check(false, "Never Ask waits for the turn to end") } catch {
            check(error as? ChatEngineError == .refused("Never Ask starts Claude Code again. Wait for the turn to end, or stop it, then choose it again.")
                  && conversation.permission == .ask && made.withLock { $0.count } == 1,
                  "Never Ask in the middle of a turn is refused with what to do, and nothing is stopped")
        }
        let first = made.withLock { $0[0] }
        await first.say(.turnEnded(.endTurn, usage: nil))
        _ = await until { !conversation.busy }
        let session = conversation.session
        try await conversation.setPermission(.bypass)
        _ = await until { conversation.running && made.withLock { $0.count } == 2 }
        let engines = made.withLock { $0 }
        let starts = await engines.last?.starts ?? []
        check(engines.count == 2 && starts.count == 1 && starts.first?.permission == .bypass && starts.first?.resume == session && session != nil
              && conversation.permission == .bypass,
              "Between turns Claude Code starts again in Never Ask, on the same conversation")
        check(await !first.asked.contains { $0.hasPrefix("permission") }, "The program that asks is never sent the mode, which it would refuse")
        try await conversation.setPermission(.ask)
        check(await engines.last?.asked.contains("permission ask") == true && made.withLock { $0.count } == 2,
              "Back to asking needs no new start")
        await conversation.end()
    }

    /// Codex's terminal has no Ask First: a chat in it moves to its terminal in Read Only, and comes back in Ask First
    /// while the terminal stayed there.
    static func chatStateCodexAskFirst(_ root: URL) async throws {
        let (chats, _, _) = watched()
        let log = ChatStateLog(), id = "019b2c3d-4e5f-7a6b-8c7d-9e0f1a2b3c4d"
        let read = Mutex<ChatPermission?>(nil)
        chats.chatMode.engine = { _, start in log.starts.append(start); return FakeChatEngine(harness: "codex") }
        chats.chatMode.history = { _, _, _ in ChatHistory(turns: [], permission: read.withLock { $0 }) }
        chats.chatMode.retire = { _ in }
        chats.chatMode.resume = { _, id, words in log.lines.append("terminal \(id ?? "new"): \(words.joined(separator: " "))") }
        let chat = OpenChat.still(folder: root.appendingPathComponent("codex-ask").path, model: "demo-model", tool: "codex", mode: .resume,
                                  phase: .running, activity: .idle)
        chat.note(session: id)
        chats.add(chat)
        _ = await chat.switchToChat()
        guard let conversation = chat.conversation else { check(false, "The Codex chat moves to the Chat view"); return }
        _ = await until { chat.running }
        try await conversation.setPermission(.ask)
        _ = await chat.switchToTerminal()
        check(log.lines == ["terminal \(id): -a on-request -s read-only"], "Ask First starts Codex's terminal in Read Only: \(log.lines)")

        read.withLock { $0 = .plan }
        _ = await chat.switchToChat()
        check(await until { chat.running } && chat.conversation?.permission == .ask,
              "Back while the terminal was still in Read Only, it goes on in Ask First")
        _ = await chat.switchToTerminal()
        read.withLock { $0 = .bypass }
        _ = await chat.switchToChat()
        check(await until { chat.running } && chat.conversation?.permission == .bypass,
              "A mode the person chose in the terminal is the one it goes on in")
        chats.close(chat)
        _ = await until { !chats.busy }
    }

    /// QA round 3: a change taken back in the Review sheet came back as "1 file changed" after a move to the terminal
    /// and back, and after a relaunch. The strip is only for the turn that runs, and what was taken back stays so.
    static func chatStateRevertsKept(_ root: URL) async throws {
        let (chats, _, _) = watched()
        let engine = FakeChatEngine()
        chats.chatMode.engine = { _, _ in engine }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.retire = { _ in }
        chats.chatMode.resume = { _, _, _ in }
        let folder = root.appendingPathComponent("reverts-kept").path
        let chat = OpenChat.still(folder: folder, model: "demo-model", tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "4b1c2d3e-5f6a-4b7c-8d9e-0f1a2b3c4d5e")
        chats.add(chat)
        _ = await chat.switchToChat()
        guard let first = chat.conversation else { check(false, "The chat moves to the Chat view"); return }
        _ = await until { chat.running }

        // A turn edits the cart, and the strip over the composer says so while it runs.
        let cart = DiffModel(path: folder + "/src/cart.ts", hunks: [DiffModel.Hunk(oldStart: 1, newStart: 1, lines: [
            DiffModel.Line(kind: .removed, text: "const total = subtotal;"), DiffModel.Line(kind: .added, text: "const total = subtotal - discount;")])])
        try await first.send("Take the discount off")
        // Claude Code's plan in plan mode is written outside the project, in its own folder: no change of the project's.
        let plan = ChatChanges.plans() + "/quiet-otter.md"
        await engine.say(.toolStarted(id: "plan-1", name: "Write", kind: .edit, title: plan))
        await engine.say(.toolUpdated(id: "plan-1", ChatToolUpdate(diffs: [DiffModel.writing("# Plan\n", path: plan)])))
        await engine.say(.toolFinished(id: "plan-1", output: "", failed: false))
        await engine.say(.toolStarted(id: "edit-1", name: "Edit", kind: .edit, title: "src/cart.ts"))
        await engine.say(.toolUpdated(id: "edit-1", ChatToolUpdate(diffs: [cart])))
        await engine.say(.toolFinished(id: "edit-1", output: "", failed: false))
        check(await until { ChatChangesStrip.files(of: first).map(\.path) == [cart.path] } && first.standing.map(\.path) == [cart.path]
              && first.turnDiff.map(\.path) == [cart.path],
              "While the turn runs, the strip shows its change, and neither it nor Review the plan outside the project: \(first.standing.map(\.path))")
        // Taken back as Review's Revert File does, while the turn still runs: the strip leaves it out.
        first.reverted.formUnion(ChatRevert.keyed(cart).map(\.key))
        first.untold.append("src/cart.ts")
        check(ChatChangesStrip.files(of: first).isEmpty && first.standing.isEmpty, "A file taken back leaves the strip and the chat's changes")
        first.reverted = []
        await engine.say(.turnEnded(.endTurn, usage: nil))
        check(await until { first.status == .idle } && ChatChangesStrip.files(of: first).isEmpty,
              "Once the turn is over, the strip goes: the turn's card in the column says what it changed")
        first.reverted.formUnion(ChatRevert.keyed(cart).map(\.key))

        // To the terminal and back: a new conversation, read again, that still has the file taken back.
        _ = await chat.switchToTerminal()
        _ = await chat.switchToChat()
        guard let second = chat.conversation, second !== first else { check(false, "It moves to the Chat view again"); return }
        check(second.reverted == first.reverted && second.untold == ["src/cart.ts"] && ChatChangesStrip.files(of: second).isEmpty,
              "Back from the terminal, what was taken back stays taken back, and the harness is still to be told: \(second.reverted) \(second.untold)")
        chats.close(chat)
        _ = await until { !chats.busy }
    }

    /// A Codex reply the person stopped goes with the chat to its terminal and back: Codex says the turn again without
    /// the words that came, and the column keeps them, with when the turn ended and how long it took (QA round 4, LM4
    /// and N7).
    static func chatStateShownKept(_ root: URL) async throws {
        let (chats, _, _) = watched()
        let first = FakeChatEngine(harness: "codex")
        let again = SayingAgainEngine(harness: "codex", turns: [
            .turnStarted(id: "again-1"), .user(id: "again-1-user", ChatUserMessage(text: "Write a long story")), .turnEnded(.cancelled, usage: nil)])
        var engines: [any ChatEngine] = [first, again]
        chats.chatMode.engine = { _, _ in engines.isEmpty ? FakeChatEngine(harness: "codex") : engines.removeFirst() }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.retire = { _ in }
        chats.chatMode.resume = { _, _, _ in }
        let chat = OpenChat.still(folder: root.appendingPathComponent("shown-kept").path, model: "codex-model", tool: "codex", mode: .resume,
                                  phase: .running, activity: .idle)
        chat.note(session: "0a9b8c7d-6e5f-4a3b-9c2d-1e0f9a8b7c6e")
        chats.add(chat)
        _ = await chat.switchToChat()
        guard let before = chat.conversation else { check(false, "The chat moves to the Chat view"); return }
        _ = await until { chat.running }
        try await before.send("Write a long story")
        await first.say(.textDelta(id: "story", "word0 word1 word2"))
        await first.interrupt()
        let quiet = await until { before.status == .idle && before.turns.last.flatMap(ChatCopy.reply) == "word0 word1 word2" }
        guard quiet, let stopped = before.turns.last else { check(false, "The reply is stopped part way"); return }
        let ended = before.seen[stopped.id], took = before.took[stopped.id]
        check(ended != nil && took != nil, "The stopped turn has its time")

        _ = await chat.switchToTerminal()
        _ = await chat.switchToChat()
        guard let after = chat.conversation, after !== before else { check(false, "It moves to the Chat view again"); return }
        check(await until { after.turns.last?.id == "again-1" && after.turns.last.flatMap(ChatCopy.reply) == "word0 word1 word2" },
              "Back from the terminal, the stopped reply Codex did not keep is still there: \(after.turns.map { ($0.id, ChatCopy.reply($0) ?? "") })")
        check(after.turns.last?.stop == .cancelled && after.seen["again-1"] == ended && after.took["again-1"] == took,
              "It still says it was stopped, with its time under it")
        chats.close(chat)
        _ = await until { !chats.busy }
    }

    /// The times the records keep go under the replies read from them; and a turn the records say was stopped or failed
    /// still says so after the harness has said the turns again as it goes on (QA round 4, N7).
    static func chatStateRecordTimes(_ root: URL) async throws {
        let began = Date(timeIntervalSince1970: 1_797_800_000), ended = began.addingTimeInterval(41)
        let story = ChatTurn(id: "history-vibe-turn-1", items: [
            ChatItem(id: "history-vibe-1", content: .user(ChatUserMessage(text: "Write a long story"))),
            ChatItem(id: "history-vibe-2", content: .assistant(ChatText(text: "word0 word1", streaming: false)))], stop: .cancelled, began: began, ended: ended)
        let failed = ChatTurn(id: "history-vibe-turn-2", items: [
            ChatItem(id: "history-vibe-3", content: .user(ChatUserMessage(text: "Is the server up?")))], stop: .error("502: ECONNREFUSED"))
        // Mistral Vibe says the turns again as it goes on, as done ones.
        let engine = SayingAgainEngine(harness: "vibe", turns: [
            .turnStarted(id: "load-1"), .user(id: "load-1-user", ChatUserMessage(text: "Write a long story")),
            .text(id: "load-1-text", "word0 word1"), .turnEnded(.endTurn, usage: nil),
            .turnStarted(id: "load-2"), .user(id: "load-2-user", ChatUserMessage(text: "Is the server up?")), .turnEnded(.endTurn, usage: nil)])
        let controller = ChatSessionController(harness: "vibe", folder: root.path, model: "m", session: "7e6f1860-f0fe-4d6e-91ea-1822725548e6") { _ in engine }
        controller.load(ChatHistory(turns: [story, failed]))
        check(controller.seen[story.id] == began && controller.took[story.id] == 41 && controller.seen["history-vibe-1"] == began
              && controller.seen[failed.id] == nil,
              "A reply read from the records has the time they keep, and how long its turn took: \(String(describing: controller.seen[story.id]))")
        controller.begin()
        check(await until { controller.turns.map(\.id) == ["load-1", "load-2"] && controller.turns[0].stop == .cancelled }
              && controller.turns[1].stop == .error("502: ECONNREFUSED") && controller.seen["load-1"] == began && controller.took["load-1"] == 41,
              "Said again by the harness, the turns still say they were stopped or failed, with their times: \(controller.turns.map { ($0.id, $0.stop) })")
        check(ChatBlock.of(controller.turns).contains { if case .problem = $0 { true } else { false } }, "The failed turn keeps its error card")
        check(controller.seam == "load-2", "The mark for the last session stays under its last turn, by the id it has now: \(controller.seam ?? "none")")
        await controller.end()

        // "Earlier, from the last session" is about the app's start. What the harness starts again for, as Block Internet, leaves it
        // where it was: over what the person has written since.
        let resumed = ChatSessionController(harness: "claude", folder: root.path, model: "m", session: "7e6f1860-f0fe-4d6e-91ea-1822725548e7") { _ in FakeChatEngine(harness: "claude") }
        resumed.load(ChatHistory(turns: [story, failed]))
        check(resumed.seam == failed.id, "Opened after a start of the app, the mark is under the last turn")
        resumed.begin()
        _ = await until { resumed.phase == .running }
        try await resumed.send("And now?")
        check(await until { resumed.turns.count == 3 } && resumed.seam == failed.id, "The person writes on: \(resumed.seam ?? "none")")
        await resumed.restart()
        _ = await until { resumed.phase == .running }
        check(resumed.turns.count == 3 && resumed.seam == failed.id, "The harness started again, and the mark is where it was: \(resumed.seam ?? "none") of \(resumed.turns.map(\.id))")
        resumed.forget(from: "history-vibe-3")
        check(resumed.turns.map(\.id) == [story.id] && resumed.seam == story.id, "Gone back to before it, what is left is from before: \(resumed.seam ?? "none")")
        await resumed.end()
        let fresh = ChatSessionController(harness: "claude", folder: root.path, model: "m") { _ in FakeChatEngine(harness: "claude") }
        fresh.begin()
        _ = await until { fresh.phase == .running }
        try await fresh.send("Hello")
        await fresh.restart()
        _ = await until { fresh.phase == .running }
        check(!fresh.turns.isEmpty && fresh.seam == nil, "A chat of this run of the app has none, however often its harness starts")
        await fresh.end()
        let back = ChatSessionController(harness: "claude", folder: root.path, model: "m", session: "7e6f1860-f0fe-4d6e-91ea-1822725548e8") { _ in FakeChatEngine(harness: "claude") }
        back.keep(ChatLeft(session: "7e6f1860-f0fe-4d6e-91ea-1822725548e8", turns: [story]))
        back.load(ChatHistory(turns: [story, failed]))
        check(back.seam == nil && back.restoredTurn == failed.id, "Nor one that comes back from its terminal")
    }

    /// QA round 5, R1 and R2: Codex and Copilot keep no reply the person stopped, and Qwen no error, so after a relaunch
    /// only the mark was left. A quit keeps them with the chat (`KeptTurn`), and they go back over what the records and
    /// the harness say: as the chat opens, as the harness says the turns again, and for an agent whose turns only its
    /// program says, once it has.
    static func chatStateKeptTurns(_ root: URL) async throws {
        let (chats, _, _) = watched()
        let live = FakeChatEngine(harness: "codex")
        chats.chatMode.engine = { _, _ in live }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.retire = { _ in }
        let folder = root.appendingPathComponent("kept-turns").path, session = "0a9b8c7d-6e5f-4a3b-9c2d-1e0f9a8b7c70"
        let chat = OpenChat.still(folder: folder, model: "codex-model", tool: "codex", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: session)
        chats.add(chat)
        _ = await chat.switchToChat()
        guard let before = chat.conversation else { check(false, "The chat moves to the Chat view"); return }
        _ = await until { chat.running }
        try await before.send("Write a long story")
        await live.say(.textDelta(id: "story", "word0 word1 word2"))
        await live.interrupt()
        _ = await until { before.status == .idle }
        try await before.send("Is the server up?")
        await live.say(.turnEnded(.error("502 fake-chat: connect ECONNREFUSED"), usage: nil))
        _ = await until { before.status == .idle && before.turns.count == 2 }
        let kept = PickerState.lasting(chat) ?? []
        check(kept.map(\.prompt) == ["Write a long story", "Is the server up?"] && kept.first?.reply == "word0 word1 word2"
              && kept.first?.stop == "cancelled" && kept.first?.began != nil && kept.first?.ended != nil
              && kept.last?.stop == "error" && kept.last?.error == "502 fake-chat: connect ECONNREFUSED",
              "A quit keeps the stopped reply, the error and the times: \(kept)")
        let item = KeptChat(folder: folder, harness: "codex", model: "codex-model", session: session, surface: .chat, turns: kept)
        let store = Store(root.appendingPathComponent("kept-turns-store"))
        try store.keep(chats: [item])
        check(store.openChats() == [item], "They are written with the chat and read back")
        chats.close(chat)
        _ = await until { !chats.busy }

        // After the relaunch: Codex's records have the stopped turn's command and no words, and the failed one no error.
        let (again, _, _) = watched()
        var ran = ChatToolCall(name: "commandExecution", kind: .execute, title: "ls", inputState: .whole, status: .done)
        ran.output = "notes.md"
        let records = [
            ChatTurn(id: "r-1", items: [ChatItem(id: "ru-1", content: .user(ChatUserMessage(text: "Write a long story"))),
                                        ChatItem(id: "rc-1", content: .tool(ran))], stop: .cancelled),
            ChatTurn(id: "r-2", items: [ChatItem(id: "ru-2", content: .user(ChatUserMessage(text: "Is the server up?")))], stop: .endTurn)]
        // Codex says the turns again as it goes on, the same way.
        let saying = SayingAgainEngine(harness: "codex", turns: [
            .turnStarted(id: "s-1"), .user(id: "su-1", ChatUserMessage(text: "Write a long story")),
            .toolStarted(id: "sc-1", name: "commandExecution", kind: .execute, title: "ls"), .toolFinished(id: "sc-1", output: "notes.md", failed: false),
            .turnEnded(.cancelled, usage: nil),
            .turnStarted(id: "s-2"), .user(id: "su-2", ChatUserMessage(text: "Is the server up?")), .turnEnded(.endTurn, usage: nil)])
        again.chatMode.engine = { _, _ in saying }
        again.chatMode.history = { _, _, _ in ChatHistory(turns: records) }
        again.chatMode.retire = { _ in }
        again.restore(store.openChats())
        guard let restored = again.chats.first, let opened = restored.conversation else { check(false, "The chat comes back in the Chat view"); return }
        func reply(_ turns: [ChatTurn]) -> String? { turns.first.flatMap(ChatCopy.reply) }
        func failed(_ turns: [ChatTurn]) -> Bool { turns.last?.stop == .error("502 fake-chat: connect ECONNREFUSED") }
        check(await until { opened.loaded } && opened.turns.map(\.id) == ["r-1", "r-2"] && reply(opened.turns) == "word0 word1 word2"
              && failed(opened.turns) && opened.seen["r-1"] == kept.first?.began,
              "Reopened, the stopped reply is back after its command, the failed turn ends in its error, with the times: \(opened.turns.map { ($0.id, $0.stop) })")
        check(ChatBlock.of(opened.turns).contains { if case .problem = $0 { true } else { false } }, "The error card shows")
        opened.begin()
        check(await until { opened.turns.map(\.id) == ["s-1", "s-2"] && reply(opened.turns) == "word0 word1 word2" } && failed(opened.turns)
              && opened.turns[0].items.count == 3,
              "Said again by Codex, they still are: \(opened.turns.map { ($0.id, $0.items.map(\.id)) })")
        check(PickerState.lasting(restored) == kept, "And the next quit keeps the same")
        again.close(restored)
        _ = await until { !again.busy }

        // An agent whose records the app does not read, as Copilot's here: nothing shows until its program says the
        // turns, and then what was kept goes over them.
        let (agents, _, _) = watched()
        let copilot = SayingAgainEngine(harness: "copilot", turns: [
            .turnStarted(id: "p-1"), .user(id: "pu-1", ChatUserMessage(text: "Write a long story")), .turnEnded(.cancelled, usage: nil)])
        agents.chatMode.engine = { _, _ in copilot }
        agents.chatMode.history = { _, _, _ in nil }
        agents.chatMode.retire = { _ in }
        agents.restore([KeptChat(folder: folder, harness: "copilot", model: "m", session: "5c64551e-270e-4b2d-b02b-597ce3b2c9a1",
                                 surface: .chat, turns: [kept[0]])])
        guard let agent = agents.chats.first, let asleep = agent.conversation else { check(false, "The agent's chat comes back"); return }
        check(await until { asleep.loaded } && asleep.turns.isEmpty && asleep.asleep, "Nothing shows before its program says the turns")
        agent.wakeInChat()
        check(await until { asleep.turns.map(\.id) == ["p-1"] && reply(asleep.turns) == "word0 word1 word2" },
              "Once it has, the stopped reply is back: \(asleep.turns.map { ($0.id, ChatCopy.reply($0) ?? "") })")
        agents.close(agent)
        _ = await until { !agents.busy }
    }

    /// QA round 6, S1 and S3: back from the terminal, an ACP agent's records name its calls in words and ids of their
    /// own (Mistral Vibe's), and the agent says them again under the ids they had live, a denied one as failed. The
    /// notes of how the person answered, and the denial, go back over what the agent says.
    static func chatStateRoundTripNotes(_ root: URL) async throws {
        let (chats, _, _) = watched()
        let first = FakeChatEngine(harness: "vibe")
        let again = SayingAgainEngine(harness: "vibe", turns: [
            .turnStarted(id: "load-1"), .user(id: "load-1-user", ChatUserMessage(text: "Run them")),
            .toolStarted(id: "effect-1", name: "bash", kind: .execute, title: "bash: touch second.txt"), .toolFinished(id: "effect-1", output: "", failed: false),
            .toolStarted(id: "effect-2", name: "bash", kind: .execute, title: "bash: echo refused"),
            .toolFinished(id: "effect-2", output: "Tool execution denied", failed: true),
            .text(id: "load-1-text", "Done."), .turnEnded(.endTurn, usage: nil)])
        var engines: [any ChatEngine] = [first, again]
        chats.chatMode.engine = { _, _ in engines.isEmpty ? FakeChatEngine(harness: "vibe") : engines.removeFirst() }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.retire = { _ in }
        chats.chatMode.resume = { _, _, _ in }
        let chat = OpenChat.still(folder: root.appendingPathComponent("round-trip-notes").path, model: "m", tool: "vibe", mode: .resume,
                                  phase: .running, activity: .idle)
        chat.note(session: "7e6f1860-f0fe-4d6e-91ea-1822725548e7")
        chats.add(chat)
        _ = await chat.switchToChat()
        guard let before = chat.conversation else { check(false, "The chat moves to the Chat view"); return }
        _ = await until { chat.running }
        try await before.send("Run them")
        for event: ChatEvent in [
            .toolStarted(id: "effect-1", name: "bash", kind: .execute, title: "bash: touch second.txt"),
            .approval(id: "ask-1", ChatApproval(tool: "effect-1", kind: .execute, summary: "Run touch second.txt", options: [.once, .deny])),
            .approvalResolved(id: "ask-1", .chosen(.once)), .toolFinished(id: "effect-1", output: "", failed: false),
            .toolStarted(id: "effect-2", name: "bash", kind: .execute, title: "bash: echo refused"),
            .approval(id: "ask-2", ChatApproval(tool: "effect-2", kind: .execute, summary: "Run echo refused", options: [.once, .deny])),
            .approvalResolved(id: "ask-2", .chosen(.deny)), .toolFinished(id: "effect-2", output: "Tool execution denied", failed: true),
            .textDelta(id: "said", "Done."), .turnEnded(.endTurn, usage: nil),
        ] { await first.say(event) }
        func calls(_ turn: ChatTurn?) -> [String: ChatToolCall] {
            Dictionary((turn?.items ?? []).compactMap { item in if case .tool(let call) = item.content { (item.id, call) } else { nil } }) { $1 }
        }
        let live = await until { before.status == .idle && calls(before.turns.last)["effect-2"]?.denied == true }
        check(live, "Live, the refused call reads Denied")

        _ = await chat.switchToTerminal()
        // Mistral Vibe's records: its own ids for the calls, and its own words for them.
        let records = [ChatTurn(id: "vibe-turn-1", items: [
            ChatItem(id: "vibe-user-1", content: .user(ChatUserMessage(text: "Run them"))),
            ChatItem(id: "vibe-tool-call_fake0027", content: .tool(ChatToolCall(name: "file_system.bash", kind: .execute, title: "touch second.txt",
                                                                                inputState: .whole, status: .done))),
            ChatItem(id: "vibe-tool-call_fake0028", content: .tool(ChatToolCall(name: "file_system.bash", kind: .execute, title: "echo refused",
                                                                                inputState: .whole, status: .failed))),
            ChatItem(id: "vibe-said-1", content: .assistant(ChatText(text: "Done.", streaming: false)))], stop: .endTurn)]
        chats.chatMode.history = { _, _, _ in ChatHistory(turns: records) }
        _ = await chat.switchToChat()
        guard let after = chat.conversation, after !== before else { check(false, "It moves to the Chat view again"); return }
        func notes(_ turn: ChatTurn?) -> [String] {
            (turn?.items ?? []).compactMap { item in if case .approval(let approval) = item.content { "\(item.id) \(approval.tool ?? "")" } else { nil } }
        }
        let back = await until { after.turns.last?.id == "load-1" && notes(after.turns.last) == ["ask-1 effect-1", "ask-2 effect-2"] }
        let ids = after.turns.last?.items.map(\.id) ?? []
        check(back && ids.firstIndex(of: "ask-1") == ids.firstIndex(of: "effect-1").map { $0 + 1 }
              && ids.firstIndex(of: "ask-2") == ids.firstIndex(of: "effect-2").map { $0 + 1 },
              "Said again by the agent, each call has the note of the person's answer under it: \(ids)")
        let refused = calls(after.turns.last)["effect-2"]
        check(refused.map { $0.status == .failed && $0.denied } == true && refused.map(ChatToolWords.verb) == "Run"
              && refused.flatMap(ChatToolSummary.of)?.text == "Denied",
              "And the refused one reads Run … Denied, not Ran … Failed")
        chats.close(chat)
        _ = await until { !chats.busy }
    }

    /// The report of 29 December: back from the terminal, a finished Mistral Vibe chat was read anew and then ran once more before
    /// the person's eyes, its eighty steps one after the other with a Stop button, each time. The turns stay as they were from the
    /// first moment on, and what the harness says again takes their place at once.
    static func chatStateAgainUnseen(_ root: URL) async throws {
        struct Look: Hashable { var ids: Int, steps: Int, open: Bool, busy: Bool, loading: Bool }
        func look(_ chat: ChatSessionController) -> Look {
            Look(ids: chat.turns.count, steps: chat.items.count, open: chat.openTurn != nil, busy: chat.busy, loading: chat.turns.isEmpty)
        }
        func said(_ tag: String, _ turns: Int, steps: Int) -> [ChatEvent] {
            (1 ... turns).flatMap { turn -> [ChatEvent] in
                [.turnStarted(id: "\(tag)-\(turn)"), .user(id: "\(tag)-\(turn)-user", ChatUserMessage(text: "Task \(turn)"))]
                    + (1 ... steps).flatMap { step -> [ChatEvent] in
                        [.toolStarted(id: "\(tag)-\(turn)-\(step)", name: "bash", kind: .execute, title: "bash: step \(step)"), .toolFinished(id: "\(tag)-\(turn)-\(step)", output: "", failed: false)]
                    } + [.text(id: "\(tag)-\(turn)-text", "Done \(turn)."), .turnEnded(.endTurn, usage: nil)]
            }
        }
        let folder = root.appendingPathComponent("again-unseen").path
        for harness in ["vibe", "codex", "pi", "qwen", "claude"] {
            let (chats, _, _) = watched(), first = FakeChatEngine(harness: harness), again = SayingAgainEngine(harness: harness, turns: said("load", 2, steps: 6), pace: .milliseconds(8))
            var engines: [any ChatEngine] = [first, harness == "claude" ? FakeChatEngine(harness: harness) : again]
            chats.chatMode.engine = { _, _ in engines.isEmpty ? FakeChatEngine(harness: harness) : engines.removeFirst() }
            chats.chatMode.history = { _, _, _ in nil }
            chats.chatMode.resume = { _, _, _ in }
            // The terminal's program takes its time to go.
            chats.chatMode.retire = { _ in try? await Task.sleep(for: .milliseconds(120)) }
            let chat = OpenChat.still(folder: folder, model: "m", tool: harness, mode: .resume, phase: .running, activity: .idle)
            chat.note(session: "7e6f1860-f0fe-4d6e-91ea-18227255\(harness.count)8e7")
            chats.add(chat)
            _ = await chat.switchToChat()
            guard let before = chat.conversation else { check(false, "\(harness): the chat moves to the Chat view"); return }
            _ = await until { chat.running }
            for turn in 1 ... 2 {
                try await before.send("Task \(turn)")
                for step in 1 ... 6 { await first.say(.toolStarted(id: "live-\(turn)-\(step)", name: "bash", kind: .execute, title: "bash: step \(step)"), .toolFinished(id: "live-\(turn)-\(step)", output: "", failed: false)) }
                await first.say(.text(id: "live-\(turn)-text", "Done \(turn)."), .turnEnded(.endTurn, usage: nil))
                _ = await until { before.status == .idle && before.turns.count == turn && before.turns.last?.stop == .endTurn }
            }
            // The person has the work of the first turn open, a step of it, and a line of several steps.
            let old = before.turns.map(\.id)
            before.folds.flip(ChatWork.id(old[0]))
            before.folds.toggle("live-1-2")
            before.folds.run(["live-2-1", "live-2-2"], open: true)
            let whole = look(before), folds = before.folds, rows = before.rows
            check(whole.ids == 2 && whole.steps == 16 && !whole.open, "\(harness): two turns of six steps: \(whole)")
            _ = await chat.switchToTerminal()
            let told = before.turns
            chats.chatMode.history = { _, _, _ in Thread.sleep(forTimeInterval: 0.1); return ChatHistory(turns: told) }
            let move = Task { await chat.switchToChat() }
            var looks: Set<Look> = [], spoke = false
            _ = await until {
                guard let after = chat.conversation, after !== before else { return false }
                looks.insert(look(after))
                if after.rereads { spoke = true }
                return after.phase == .running && (harness == "claude" || after.turns.last?.id == "load-2")
            }
            _ = await move.value
            guard let after = chat.conversation else { check(false, "\(harness): it moves to the Chat view again"); return }
            let end = ContinuousClock.now + .milliseconds(150)
            while ContinuousClock.now < end { looks.insert(look(after)); try? await Task.sleep(for: .milliseconds(5)) }
            check(looks == [whole] && !spoke, "\(harness): back from the terminal the column has both turns whole from the first moment on, and nothing runs: \(looks)")
            check(after.turns.map(\.id) == (harness == "claude" ? before.turns.map(\.id) : ["load-1", "load-2"]) && !after.repeating, "\(harness): then they are the harness's own: \(after.turns.map(\.id))")
            check(after.rows === rows, "\(harness): the rows are the ones it had, with their heights")
            let (turn, step, line) = harness == "claude" ? (old[0], "live-1-2", "live-2-1") : ("load-1", "load-1-2", "load-2-1")
            check((harness != "claude" || after.folds == folds) && after.folds.shows(ChatWork.id(turn), standard: false) && after.folds.opens(step) && !after.folds.opens("load-1-3")
                  && after.folds.runs(line) && after.folds.chosen.count == 1, "\(harness): what was open is open, under the names it has now: \(after.folds)")
            // The next message goes on under them.
            if harness != "claude" {
                try await after.send("Task 3")
                check(await until { after.turns.count == 3 } && after.openTurn == after.turns.last?.id, "\(harness): and the next message is the third turn")
            }
            chats.close(chat)
            _ = await until { !chats.busy }
        }

        func chat(_ engine: any ChatEngine, _ turns: [ChatTurn]) -> ChatSessionController {
            let chat = ChatSessionController(harness: "vibe", folder: folder, model: "m", session: "7e6f1860-f0fe-4d6e-91ea-1822725548e8") { _ in engine }
            chat.load(turns.isEmpty ? nil : ChatHistory(turns: turns))
            return chat
        }
        let old = [ChatTurn(id: "old-1", items: [ChatItem(id: "old-1-user", content: .user(ChatUserMessage(text: "Task 1")))], stop: .endTurn)]

        // A chat from last time whose turns only its program says: it says that it reads them, and then they are there at once.
        let asleep = chat(SayingAgainEngine(harness: "vibe", turns: said("load", 3, steps: 4), pace: .milliseconds(5)), [])
        check(asleep.asleep, "Nothing of it is in the records")
        asleep.begin()
        check(asleep.rereads && !ChatOpening.shows(asleep), "It reads the conversation, and is no new chat")
        var counts: Set<Int> = []
        check(await until { counts.insert(asleep.turns.count); return asleep.turns.count == 3 } && counts == [0, 3] && !asleep.rereads && asleep.openTurn == nil, "All of it at once: \(counts.sorted())")
        await asleep.end()

        // What the harness asks now is shown at once, with what came before it.
        let asks = chat(SayingAgainEngine(harness: "vibe", turns: Array(said("load", 1, steps: 2).dropLast(2)) + [.approval(id: "ask", ChatApproval(tool: nil, kind: .execute, summary: "Run it"))], hangs: true), old)
        asks.begin()
        check(await until { asks.pendingApproval?.id == "ask" } && asks.turns.map(\.id) == ["load-1"], "A question isn't kept from the person: \(asks.turns.map(\.id))")
        await asks.end()

        // Cut short: the column keeps what it had; where it had nothing, it shows what came.
        let cut = SayingAgainEngine(harness: "vibe", turns: Array(said("load", 2, steps: 2).dropLast(3)), hangs: true), keeps = chat(cut, old)
        keeps.begin()
        _ = await until { keeps.phase != .resting }
        try? await Task.sleep(for: .milliseconds(60))
        await keeps.end()
        check(keeps.turns.map(\.id) == ["old-1"] && !keeps.rereads, "Its program ended before it had said all of it, and the turns are still there: \(keeps.turns.map(\.id))")
        let part = chat(SayingAgainEngine(harness: "vibe", turns: Array(said("load", 2, steps: 2).dropLast(3)), hangs: true), [])
        part.begin()
        try? await Task.sleep(for: .milliseconds(60))
        check(part.turns.isEmpty && part.rereads, "Half of it doesn't show")
        await part.end()
        check(part.turns.map(\.id) == ["load-1", "load-2"] && part.openTurn == nil && !part.rereads, "With nothing else to show, what came does: \(part.turns.map(\.id))")
        // It says all of it and is never there.
        let hangs = chat(SayingAgainEngine(harness: "vibe", turns: said("load", 2, steps: 2), hangs: true), [])
        hangs.patienceAgain = .milliseconds(80)
        hangs.begin()
        check(await until { hangs.turns.count == 2 } && hangs.phase == .running && !hangs.rereads, "A program that hangs after it doesn't keep it from the person")
        await hangs.end()

        // A line of the app's own under the turns meanwhile stays under them.
        let slow = chat(SayingAgainEngine(harness: "vibe", turns: said("load", 1, steps: 4), pace: .milliseconds(12)), old)
        slow.begin()
        slow.tell("Committed.")
        check(await until { slow.turns.contains { $0.id == "load-1" } }, "Said again")
        let lines = slow.items.compactMap { if case .notice(let note) = $0.content { note.text } else { nil } }
        check(lines == ["Committed."] && !slow.turns.contains { $0.id == "old-1" }, "The app's line is still there, once: \(lines) \(slow.turns.map(\.id))")
        await slow.end()
    }

    /// The person writes on in the terminal and comes back: what was said there is under the rest at once, and the column goes to it.
    static func chatStateTerminalWentOn(_ root: URL) async throws {
        func turn(_ tag: String, _ number: Int) -> ChatTurn {
            ChatTurn(id: "\(tag)-\(number)", items: [ChatItem(id: "\(tag)-\(number)-user", content: .user(ChatUserMessage(text: "Task \(number)"))),
                                                     ChatItem(id: "\(tag)-\(number)-text", content: .assistant(ChatText(text: "Done \(number).", streaming: false)))], stop: .endTurn)
        }
        func said(_ turns: Int) -> [ChatEvent] {
            (1 ... turns).flatMap { [.turnStarted(id: "load-\($0)"), .user(id: "load-\($0)-user", ChatUserMessage(text: "Task \($0)")), .text(id: "load-\($0)-text", "Done \($0)."), .turnEnded(.endTurn, usage: nil)] }
        }
        let session = "7e6f1860-f0fe-4d6e-91ea-1822725548e9"
        // `records`: the app reads the harness's; else only its program says what was said in the terminal.
        for records in [true, false] {
            let engine = SayingAgainEngine(harness: "vibe", turns: said(3), pace: .milliseconds(6))
            let back = ChatSessionController(harness: "vibe", folder: root.path, model: "m", session: session) { _ in engine }
            back.keep(ChatLeft(session: session, turns: [turn("live", 1), turn("live", 2)], stood: .row("live-1", by: 40)))
            check(back.turns.map(\.id) == ["live-1", "live-2"] && back.stood != nil && !back.loaded, "Before anything is read the column has what it had")
            let sends = back.sends
            back.load(records ? ChatHistory(turns: (1 ... 3).map { turn("read", $0) }) : nil)
            check(back.turns.count == (records ? 3 : 2) && back.sends == sends + (records ? 1 : 0) && (back.stood == nil) == records,
                  "\(records ? "Read, the third turn is there and the column goes to it" : "Unread, nothing moves yet"): \(back.turns.map(\.id)) \(back.sends - sends)")
            var counts: Set<Int> = []
            back.begin()
            check(await until { counts.insert(back.turns.count); return back.turns.last?.id == "load-3" }, "Its program has said it")
            check(counts == (records ? [3] : [2, 3]) && back.sends == sends + 1 && back.stood == nil && back.openTurn == nil,
                  "Said again, all three are there at once, and the column went to the newest once: \(counts.sorted()) \(back.sends - sends)")
            await back.end()
        }
        // Nothing was said there: the column stays where it was.
        let same = ChatSessionController(harness: "vibe", folder: root.path, model: "m", session: session) { _ in SayingAgainEngine(harness: "vibe", turns: said(2)) }
        same.keep(ChatLeft(session: session, turns: [turn("live", 1), turn("live", 2)], stood: .row("live-1", by: 40)))
        let sends = same.sends
        same.load(ChatHistory(turns: [turn("read", 1), turn("read", 2)]))
        same.begin()
        check(await until { same.turns.last?.id == "load-2" } && same.sends == sends && same.stood == .row("live-1", by: 40), "With nothing new nothing moves")
        await same.end()
        // Records that are read only once the program runs don't bring the same turns twice.
        let late = ChatSessionController(harness: "claude", folder: root.path, model: "m", session: session) { _ in FakeChatEngine(harness: "claude") }
        late.keep(ChatLeft(session: session, turns: [turn("live", 1), turn("live", 2)]))
        late.begin()
        _ = await until { late.phase == .running }
        late.load(ChatHistory(turns: [turn("read", 1), turn("read", 2)]))
        check(late.turns.map(\.id) == ["read-1", "read-2"], "Read late, each turn is there once: \(late.turns.map(\.id))")
        await late.end()
    }

    /// QA round 6, S5: Oh My Pi keeps the reply the person stopped, with its times, but does not say it again as it
    /// goes on. Reopened after a quit, the stopped reply has its time, before its program runs and after.
    static func chatStateStoppedTimes(_ root: URL) async throws {
        let asked = Date(timeIntervalSince1970: 1_797_847_684), stopped = asked.addingTimeInterval(1)
        func record(_ role: String, _ at: Date, _ text: String, stop: String? = nil) -> Substring {
            var message: [String: Any] = ["role": role, "timestamp": at.timeIntervalSince1970 * 1000, "content": [["type": "text", "text": text]]]
            if let stop { message["stopReason"] = stop }
            let line: [String: Any] = ["type": "message", "timestamp": at.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)), "message": message]
            return Substring(String(decoding: (try? JSONSerialization.data(withJSONObject: line)) ?? Data(), as: UTF8.self))
        }
        let lines = [record("user", asked.addingTimeInterval(-60), "Say hello"), record("assistant", asked.addingTimeInterval(-59), "Hello", stop: "stop"),
                     record("user", asked, "[slow] Write a long story"), record("assistant", stopped, "word0 word1 ", stop: "aborted")]
        let history = ChatHistory.of(AcpHistory.pi(lines, harness: "omp"), harness: "omp", folder: root.path)
        check(history.turns.last?.began == asked && history.turns.last?.ended == stopped && history.turns.last?.stop == .cancelled,
              "Oh My Pi's records give the stopped turn its times: \(history.turns.map { ($0.began, $0.ended, $0.stop) })")
        // As the quit kept it, with the times the app saw.
        let kept = KeptTurn(prompt: "[slow] Write a long story", reply: "word0 word1", stop: "cancelled", began: asked.addingTimeInterval(0.2),
                            ended: stopped.addingTimeInterval(0.2))
        let replay = SayingAgainEngine(harness: "omp", turns: [
            .turnStarted(id: "acp-1-turn-1"), .user(id: "acp-1-1", ChatUserMessage(text: "Say hello")), .text(id: "acp-1-2", "Hello"), .turnEnded(.endTurn, usage: nil),
            .turnStarted(id: "acp-1-turn-2"), .user(id: "acp-1-3", ChatUserMessage(text: "[slow] Write a long story")), .turnEnded(.endTurn, usage: nil)])
        let (chats, _, _) = watched()
        chats.chatMode.engine = { _, _ in replay }
        chats.chatMode.history = { _, _, _ in history }
        chats.chatMode.retire = { _ in }
        chats.restore([KeptChat(folder: root.appendingPathComponent("stopped-times").path, harness: "omp", model: "m",
                                session: "01a29812-8d10-73c3-9e69-2f61c7501b08", surface: .chat, turns: [kept])])
        guard let chat = chats.chats.first, let opened = chat.conversation else { check(false, "The chat comes back in the Chat view"); return }
        let read = await until { opened.loaded && opened.turns.count == 2 }
        let first = opened.turns.last
        check(read && first?.stop == .cancelled && first.flatMap(ChatCopy.reply) == "word0 word1" && first.flatMap { opened.seen[$0.id] } == asked
              && first.flatMap { opened.took[$0.id] } == 1,
              "Reopened, the stopped reply has the time its records keep: \(opened.turns.map { ($0.id, opened.seen[$0.id], opened.took[$0.id]) })")
        opened.begin()
        let said = await until { opened.turns.last?.id == "acp-1-turn-2" && opened.turns.last.flatMap(ChatCopy.reply) == "word0 word1" }
        check(said && opened.turns.last?.stop == .cancelled && opened.seen["acp-1-turn-2"] == asked && opened.took["acp-1-turn-2"] == 1,
              "Said again by Oh My Pi without the words, it still has them, and its time: \(opened.turns.map { ($0.id, opened.seen[$0.id], opened.took[$0.id]) })")
        chats.close(chat)
        _ = await until { !chats.busy }
    }

    /// A chat that cannot move says why, and stays as it was.
    static func chatStateRefused() async throws {
        let (chats, _, _) = watched()
        chats.chatMode.engine = { _, _ in FakeChatEngine() }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.retire = { _ in }
        let unknown = OpenChat.still(folder: "/p", model: "m", tool: "claude", phase: .running, activity: .working)
        chats.add(unknown)
        let refused = await unknown.switchToChat()
        check(refused == .refused("Claude Code has not said which conversation runs in this chat yet, so it could not go on in the Chat view. Try again once it has replied.")
              && unknown.running && unknown.surface == .terminal && unknown.activity == .working,
              "A chat whose conversation is not known yet does not move, and its terminal runs on")
        let other = OpenChat.still(folder: "/p", model: "m", tool: "openclaw", phase: .running)
        other.note(session: "s1")
        chats.add(other)
        check(await other.switchToChat() == .refused("OpenClaw has no Chat view yet. Its chats stay in their terminal.") && other.running,
              "A harness without a Chat view does not move")
        let update = OpenChat.still(folder: "/p", model: "", tool: "claude", mode: .update, phase: .running)
        check(update.refusal(to: .chat)?.hasPrefix("An update of Claude Code") == true, "An update does not move")
        check(await unknown.switchToTerminal() == .refused("This chat is in its terminal already."), "A chat in its terminal stays there")
    }

    /// Codex says a conversation's past turns again as it goes on with it: they take the place of the ones read from its
    /// records, and tell nobody anything.
    static func chatStateCodex(_ root: URL) async throws {
        let (chats, notices, _) = watched()
        let engine = FakeChatEngine(harness: "codex")
        let id = "0a9b8c7d-6e5f-4a3b-9c2d-1e0f9a8b7c6d"
        chats.chatMode.engine = { _, _ in engine }
        chats.chatMode.history = { _, _, _ in
            ChatHistory(turns: [ChatTurn(id: "from-the-file", items: [ChatItem(id: "p", content: .user(ChatUserMessage(text: "Earlier")))],
                                         stop: .endTurn)])
        }
        chats.chatMode.retire = { _ in }
        let chat = OpenChat.still(folder: root.appendingPathComponent("api").path, model: "codex-model", tool: "codex", mode: .resume,
                                  phase: .running)
        chat.note(session: id)
        chats.add(chat)
        check(await chat.switchToChat() == .switched(note: nil), "Codex says nothing about a move")
        guard let conversation = chat.conversation else { check(false, "The Codex chat moved"); return }
        check(await until { chat.running } && conversation.turns.map(\.id) == ["from-the-file"] && conversation.permission == .auto,
              "Its history shows from the records, and it runs as Codex does in its terminal")
        await engine.say(.turnStarted(id: "past-1"), .user(id: "past-1-user", ChatUserMessage(text: "Earlier")),
                         .text(id: "past-1-reply", "Sure."), .turnEnded(.endTurn, usage: nil))
        try await conversation.send("Next")
        check(await until { chat.activity == .working } && conversation.turns.map(\.id) == ["past-1", "turn-1"] && notices().isEmpty,
              "The turns Codex says again replace the records', and only the new turn counts as work")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        check(await until { chat.activity == .done } && notices().last?.body == "Codex is done", "A Codex turn that finished is done")
        chats.close(chat)
        check(await until { await engine.asked.last == "stop" }, "Closing a chat in Chat mode ends its program")
    }

    // MARK: History without a process

    static func chatStateClaudeHistory(_ root: URL) throws {
        let (project, home, id) = try claudeTranscript(root)
        guard let history = ChatHistory.read(harness: "claude", folder: project, session: id, claude: home) else {
            check(false, "A Claude Code transcript reads back")
            return
        }
        let turns = history.turns
        check(turns.map(\.id) == ["u-1", "cmd-1", "u-2", "u-3"] && turns.map(\.stop) == [.endTurn, .endTurn, .cancelled, .error(TurnError.connection)],
              "Each prompt begins a turn, and a /compact; an interrupted one was stopped, and one Claude Code answered with an error failed")
        let first = turns[0].items
        check(first.map(\.id) == ["u-1", "msg_1#0", "msg_1#1", "toolu_1", "toolu_2", "toolu_3", "msg_4#0"],
              "The person's words, the reply's blocks named as the stream names them, the tool calls and the plan; a TodoWrite Claude Code refused is no plan (QA round 3, LM3)")
        // The /compact reads as it showed live: the person's /compact, and the compaction in its turn (QA round 4, N7).
        check(turns[1].items.map(\.id) == ["cmd-1", "c-1"] && turns[1].items.first?.content == .user(ChatUserMessage(text: "/compact")),
              "A /compact begins a turn of its own, with its compaction, though Claude Code wrote the compaction down first: \(turns[1].items.map(\.id))")
        check(first[1].content == .thinking(ChatThinking(text: "It says hi.", streaming: false))
              && first[2].content == .assistant(ChatText(text: "I'll read it.", streaming: false))
              && first[5].content == .plan([ChatTodo(text: "Fix the greeting", status: .done)]),
              "Thinking, words and the plan read back as they ran")
        if case .tool(let read) = first[3].content, case .tool(let edit) = first[4].content {
            check(read.name == "Read" && read.status == .done && read.title.contains("hello.swift") && read.output == #"print("hi")"#,
                  "A tool call has its title, its result and how it went")
            check(edit.status == .done && edit.diffs.count == 1 && edit.diffs[0].numbered
                  && edit.diffs[0].hunks.first?.lines == [DiffModel.Line(kind: .removed, text: #"print("hi")"#), DiffModel.Line(kind: .added, text: #"print("hello")"#)],
                  "An edit shows the change Claude Code made, with the file's line numbers")
        } else {
            check(false, "The tool calls read back as tool calls")
        }
        if case .compaction(let compaction) = turns[1].items.last?.content {
            check(!compaction.automatic && compaction.before == 1060 && compaction.done, "A compaction reads back")
        } else {
            check(false, "A compaction reads back")
        }
        if case .tool(let bash) = turns[2].items.last?.content {
            check(bash.name == "Bash" && bash.status == .cancelled && ChatToolSummary.of(bash)?.text == "Stopped",
                  "A call the person stopped did not finish, and reads Stopped, not Failed (QA round 4, N8)")
        }
        check(history.model == "demo-model" && history.usage?.context == nil && history.usage?.input == 30 && history.usage?.cachedInput == 1000,
              "The newest reply's model and tokens come with it; what the context held before the compaction after it does not")
        func read(_ records: [String]) -> [ChatTurn] {
            ChatHistory.of(ClaudeHistory.events(records.map { Substring($0) }, folder: "/p"), harness: "claude", folder: "/p").turns
        }
        let hello = #"{"type":"user","uuid":"p-1","message":{"role":"user","content":"Say hello"}}"#
        let hi = #"{"type":"assistant","uuid":"a-1","message":{"id":"m-1","role":"assistant","content":[{"type":"text","text":"Hello."}]}}"#
        let command = #"{"type":"user","uuid":"k-1","message":{"role":"user","content":"<command-message>compact</command-message>\n<command-name>/compact</command-name>\n<command-args>keep the tests</command-args>"}}"#
        func boundary(_ trigger: String) -> String { #"{"type":"system","subtype":"compact_boundary","uuid":"b-1","compactMetadata":{"trigger":""# + trigger + #"","preTokens":900}}"# }
        let turned = read([hello, hi, command, boundary("manual")])
        check(turned.map(\.id) == ["p-1", "k-1"] && turned[1].items.map(\.id) == ["k-1", "b-1"] && turned.map(\.stop) == [.endTurn, .endTurn]
              && turned[1].items.first?.content == .user(ChatUserMessage(text: "/compact keep the tests")),
              "Written down the other way round, the /compact has its words and its compaction too")
        let automatic = read([hello, hi, boundary("auto")]), alone = read([hello, hi, boundary("manual")])
        check(automatic.map(\.id) == ["p-1"] && automatic[0].items.last?.id == "b-1" && alone.map(\.id) == ["p-1"] && alone[0].items.last?.id == "b-1",
              "One Claude Code made on its own, or one with no /compact written down, stays where it came")
        check(ClaudeHistory.compact("<command-name>/compacts</command-name>") == nil && ClaudeHistory.compact("Run <command-name>/compact</command-name>") == nil,
              "Another command, or a message that names one, is no /compact")
        // Seen live on macOS 26: an answer that took 17 seconds said 28 after a restart, as the next message was queued then.
        func at(_ second: Int, _ record: String) -> String { #"{"timestamp":"2026-12-22T08:08:"# + String(format: "%02d", second) + #".000Z","# + record.dropFirst() }
        let queued = #"{"type":"queue-operation","operation":"enqueue"}"#, next = #"{"type":"user","uuid":"p-2","message":{"role":"user","content":"And again"}}"#
        let timed = read([at(1, hello), at(18, hi), at(29, queued), at(29, queued), at(30, next)])
        check(timed.count == 2 && timed.first?.ended.flatMap { ended in timed.first?.began.map { ended.timeIntervalSince($0) } } == 17,
              "A turn ends with its own last record, not as the next message is queued: \(timed.map { ($0.began, $0.ended) })")
        // Where Claude Code wrote down what the compact left, that is the context's count until the next reply.
        let full: Substring = #"{"type":"assistant","uuid":"a-1","message":{"id":"m-1","role":"assistant","model":"demo-model","content":[{"type":"text","text":"Full."}],"usage":{"input_tokens":143000,"output_tokens":10}}}"#
        let left = ClaudeHistory.events([full, #"{"type":"system","subtype":"compact_boundary","uuid":"c-1","compactMetadata":{"trigger":"manual","preTokens":143010,"postTokens":16000}}"#],
                                        folder: "/p")
        check(ChatHistory.of(left, harness: "claude", folder: "/p").usage?.context == 16_000
              && ChatHistory.of(ClaudeHistory.events([full], folder: "/p"), harness: "claude", folder: "/p").usage?.context == 143_010,
              "The size a compaction left, as Claude Code's transcript says it, is the count after it")
        check(history.permission == .ask && history.effort == "xhigh",
              "And the mode the person's newest message ran in, over Claude Code's own record of it, and the effort of the newest reply that was not a helper's")
        check(ClaudeHistory.settings([#"{"type":"mode","mode":"acceptEdits"}"#, #"{"type":"permission-mode","permissionMode":"bad word"}"#]).permission == .acceptEdits
              && ClaudeHistory.settings([#"{"type":"user","message":{"role":"user","content":"effort"}}"#]).permission == nil
              && ClaudeHistory.settings([#"{"type":"user","effort":"high","message":{"role":"user","content":"effort"}}"#]).effort == nil,
              "A mode that is not one word is not taken, and a record of another kind says nothing of either")
        check(ClaudeHistory.settings([#"{"type":"user","permissionMode":"plan","message":{"role":"user","content":"a"}}"#,
                                      #"{"type":"permission-mode","permissionMode":"auto"}"#,
                                      #"{"type":"user","isSidechain":true,"permissionMode":"bypassPermissions","message":{"role":"user","content":"b"}}"#]).permission == .plan
              && ClaudeHistory.settings([#"{"type":"user","message":{"role":"user","content":"a"}}"#, #"{"type":"permission-mode","permissionMode":"auto"}"#]).permission == .auto,
              "The person's newest message says the mode, not a helper's or Claude Code's own record; without one, the record does")
        check(!turns.flatMap(\.items).contains { item in
            if case .assistant(let text) = item.content { return text.text.contains("helper") }
            if case .user(let message) = item.content { return message.text.contains("Caveat") || message.text.contains("<command") || message.text.contains("continued") }
            return false
        }, "A helper's turn, Claude Code's own notes and a slash command are left out")
        check(ChatHistory.read(harness: "claude", folder: project, session: "6d5c4b3a-2f1e-4d0c-9b8a-7f6e5d4c3b2a", claude: home) == nil
              && ChatHistory.read(harness: "openclaw", folder: project, session: id, claude: home) == nil,
              "Another conversation, or another harness, has nothing to read")
    }

    /// A Claude Code transcript written by hand from the shapes Claude Code keeps: the folder it is of, the folder that
    /// stands in for `~/.claude/projects`, and the conversation's id.
    private static func claudeTranscript(_ root: URL) throws -> (String, URL, String) {
        let project = root.appendingPathComponent("claude-project").path
        let home = root.appendingPathComponent("claude-home/projects")
        let folder = home.appendingPathComponent(Sessions.folderName(project))
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let id = "4c1f7a52-3b8e-4d61-9a0e-2f6b8c9d1e07", file = project + "/Sources/hello.swift"
        func result(_ call: String, _ text: String, error: Bool = false) -> [String: Any] {
            ["role": "user", "content": [["type": "tool_result", "tool_use_id": call, "content": text, "is_error": error]]]
        }
        func reply(_ id: String, _ blocks: [[String: Any]], usage: [String: Any]? = nil) -> [String: Any] {
            var message: [String: Any] = ["id": id, "role": "assistant", "model": "demo-model", "content": blocks]
            if let usage { message["usage"] = usage }
            return message
        }
        let records: [[String: Any]] = [
            ["type": "summary", "summary": "Fix the greeting", "leafUuid": "a-6"],
            // Claude Code's mode, in an older record's shape and then in the newer one's.
            ["type": "mode", "mode": "default"],
            ["type": "user", "uuid": "u-1", "sessionId": id, "isSidechain": false, "permissionMode": "acceptEdits", "message": ["role": "user", "content": "Fix the greeting"]],
            ["type": "assistant", "uuid": "a-1", "message": reply("msg_1", [["type": "thinking", "thinking": "It says hi.", "signature": "x"]])],
            ["type": "assistant", "uuid": "a-2", "message": reply("msg_1", [["type": "text", "text": "I'll read it."]])],
            ["type": "assistant", "uuid": "a-3", "message": reply("msg_1", [["type": "tool_use", "id": "toolu_1", "name": "Read", "input": ["file_path": file]]])],
            ["type": "user", "uuid": "r-1", "message": result("toolu_1", #"print("hi")"#), "toolUseResult": ["type": "text", "file": ["filePath": file]]],
            ["type": "assistant", "uuid": "a-4", "message": reply("msg_2", [["type": "tool_use", "id": "toolu_2", "name": "Edit",
                                                                              "input": ["file_path": file, "old_string": "hi", "new_string": "hello"]]])],
            ["type": "user", "uuid": "r-2", "message": result("toolu_2", "The file has been updated."),
             "toolUseResult": ["filePath": file, "oldString": "hi", "newString": "hello", "userModified": false,
                               "structuredPatch": [["oldStart": 1, "oldLines": 1, "newStart": 1, "newLines": 1, "lines": [#"-print("hi")"#, #"+print("hello")"#]]]]],
            ["type": "assistant", "uuid": "a-5", "message": reply("msg_3", [["type": "tool_use", "id": "toolu_3", "name": "TodoWrite",
                                                                              "input": ["todos": [["content": "Fix the greeting", "status": "completed"]]]]])],
            ["type": "user", "uuid": "r-3", "message": result("toolu_3", "Todos have been modified."), "toolUseResult": ["newTodos": []]],
            // One Claude Code refused, as 2.1.353 does in -p: no plan.
            ["type": "assistant", "uuid": "a-5b", "message": reply("msg_3b", [["type": "tool_use", "id": "toolu_3b", "name": "TodoWrite",
                                                                               "input": ["todos": [["content": "A step never taken", "status": "pending"]]]]])],
            ["type": "user", "uuid": "r-3b", "message": result("toolu_3b", "<tool_use_error>Error: No such tool available: TodoWrite</tool_use_error>", error: true)],
            ["type": "assistant", "uuid": "a-6", "effort": "xhigh", "message": reply("msg_4", [["type": "text", "text": "It says hello now."]],
                                                                  usage: ["input_tokens": 10, "cache_read_input_tokens": 1000, "cache_creation_input_tokens": 20, "output_tokens": 30])],
            ["type": "assistant", "uuid": "side-1", "isSidechain": true, "effort": "low", "message": reply("msg_side", [["type": "text", "text": "A helper's own words"]])],
            ["type": "permission-mode", "permissionMode": "auto", "sessionId": id],
            // A /compact, in the order Claude Code 2.1.353 writes it down: the boundary, the summary, its caveat, the
            // command and what it said.
            ["type": "system", "subtype": "compact_boundary", "uuid": "c-1", "compactMetadata": ["trigger": "manual", "preTokens": 1060]],
            ["type": "user", "uuid": "sum-1", "isCompactSummary": true, "isVisibleInTranscriptOnly": true,
             "message": ["role": "user", "content": "This session is being continued."]],
            ["type": "user", "uuid": "meta-1", "isMeta": true, "message": ["role": "user", "content": "Caveat: the messages below were made by local commands."]],
            ["type": "user", "uuid": "cmd-1", "message": ["role": "user", "content":
                "<command-name>/compact</command-name>\n            <command-message>compact</command-message>\n            <command-args></command-args>"]],
            ["type": "user", "uuid": "out-1", "message": ["role": "user", "content": "<local-command-stdout>Compacted </local-command-stdout>"]],
            // Sent from the Chat view, which runs Claude Code as its SDK does, in the mode it ran in: Claude Code 2.1.353
            // wrote its permission-mode record above as auto all the same.
            ["type": "user", "uuid": "u-2", "promptSource": "sdk", "permissionMode": "default", "message": ["role": "user", "content": [["type": "text", "text": "Run the tests"]]]],
            ["type": "assistant", "uuid": "a-7", "message": reply("msg_5", [["type": "tool_use", "id": "toolu_4", "name": "Bash", "input": ["command": "swift test"]]])],
            ["type": "user", "uuid": "r-4", "message": result("toolu_4", "[Request interrupted by user for tool use]", error: true)],
            ["type": "user", "uuid": "i-1", "message": ["role": "user", "content": [["type": "text", "text": "[Request interrupted by user for tool use]"]]]],
            ["type": "user", "uuid": "u-3", "message": ["role": "user", "content": "Try again"]],
            ["type": "assistant", "uuid": "a-8", "isApiErrorMessage": true,
             "message": ["id": "e-1", "role": "assistant", "model": "<synthetic>", "content": [["type": "text", "text": "API Error: Connection error."]]]],
        ]
        try (records.map(record).joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent(id + ".jsonl"), atomically: true, encoding: .utf8)
        return (project, home.deletingLastPathComponent().appendingPathComponent("projects"), id)
    }

    static func chatStateCodexHistory(_ root: URL) throws {
        let (home, id, file) = try codexRollout(root)
        check(CodexStore.rollout(of: id, in: home)?.lastPathComponent == file.lastPathComponent,
              "A conversation's rollout is found by its id in Codex's sessions folder")
        guard let history = ChatHistory.read(harness: "codex", folder: "/p", session: id, codex: home) else {
            check(false, "A Codex rollout reads back")
            return
        }
        let turns = history.turns
        check(turns.map(\.id) == ["t-1", "turn-2"] && turns.map(\.stop) == [.endTurn, .cancelled],
              "Each of the person's messages begins a turn, under Codex's id for it where it says one; an interrupted turn was stopped")
        let first = turns[0].items
        check(first.map(\.id) == ["t-1-prompt", "rs_1", "c-1", "c-2", "msg_1"]
              && first[0].content == .user(ChatUserMessage(text: "Add a test"))
              && first[1].content == .thinking(ChatThinking(text: "", summary: "Looking at the tests", streaming: false))
              && first[4].content == .assistant(ChatText(text: "Added b.swift.", streaming: false)),
              "The person's words as Codex showed them, the reasoning's summary, the tool calls and the reply, once each")
        if case .tool(let command) = first[2].content, case .tool(let change) = first[3].content {
            check(command.title == "ls Tests" && command.kind == .execute && command.status == .done && command.output == "a.swift\n",
                  "A command shows without its shell, with its output")
            check(change.kind == .edit && change.status == .done && change.diffs.map(\.path) == ["Tests/b.swift", "Sources/a.swift"]
                  && change.diffs[0].created, "A patch shows what it changed, file by file")
        } else {
            check(false, "Codex's tool calls read back as tool calls")
        }
        if case .tool(let failed) = turns[1].items.dropFirst().first?.content {
            check(failed.title == "swift test" && failed.status == .failed, "A command that exited with an error failed")
        }
        check(turns[1].items.last.map { if case .compaction = $0.content { true } else { false } } == true,
              "A compaction goes with the turn before it")
        check(history.model == "codex-model" && history.usage == ChatUsage(input: 500, cachedInput: 1500, output: 100, context: nil, window: 128_000),
              "The newest request's tokens and the model come with it; the context it counted is gone with the compaction after it")

        // Codex's list of threads says where the file is, wherever that is under its sessions folder.
        let elsewhere = home.appendingPathComponent("sessions/2026/12/01/rollout-2026-12-01T09-00-00-\(id).jsonl")
        try fm.createDirectory(at: elsewhere.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: file, to: elsewhere)
        let database = Tests.database(home.appendingPathComponent("state_5.sqlite"), [
            "CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT, cwd TEXT, updated_at INTEGER)",
            "INSERT INTO threads VALUES ('\(id)', '\(elsewhere.path)', '/p', 1)",
        ])
        sqlite3_close(database)
        check(CodexStore.rollout(of: id, in: home)?.path == elsewhere.path, "The list of threads is asked first")
        check(CodexStore.rollout(of: "not-an-id", in: home) == nil, "A conversation is looked for only by an id Codex gives")
    }

    /// A Codex rollout written by hand from the record types Codex keeps: the folder that stands in for `~/.codex`, the
    /// conversation's id, and the file.
    private static func codexRollout(_ root: URL) throws -> (URL, String, URL) {
        let home = root.appendingPathComponent("codex-home")
        let id = "5e4d3c2b-1a09-4f8e-8d7c-6b5a4f3e2d1c"
        let file = home.appendingPathComponent("sessions/2026/12/18/rollout-2026-12-18T10-00-00-\(id).jsonl")
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        func item(_ payload: [String: Any]) -> [String: Any] { ["type": "response_item", "payload": payload] }
        func event(_ payload: [String: Any]) -> [String: Any] { ["type": "event_msg", "payload": payload] }
        let patch = "*** Begin Patch\n*** Add File: Tests/b.swift\n+let b = 1\n*** Update File: Sources/a.swift\n@@\n-let a = 1\n+let a = 2\n*** End Patch"
        let records: [[String: Any]] = [
            ["type": "session_meta", "payload": ["id": id, "cwd": "/p", "source": "cli"]],
            ["type": "turn_context", "payload": ["cwd": "/p", "model": "codex-model", "effort": "medium"]],
            item(["type": "message", "role": "developer", "content": [["type": "input_text", "text": "<permissions instructions>"]]]),
            event(["type": "task_started", "turn_id": "t-1", "model_context_window": 128_000]),
            item(["type": "message", "role": "user", "content": [["type": "input_text", "text": "<environment_context>…</environment_context>\nAdd a test"]]]),
            event(["type": "user_message", "message": "Add a test", "images": []]),
            item(["type": "reasoning", "id": "rs_1", "summary": [["type": "summary_text", "text": "Looking at the tests"]], "encrypted_content": "x"]),
            event(["type": "agent_reasoning", "text": "Looking at the tests"]),
            item(["type": "function_call", "name": "shell", "call_id": "c-1", "arguments": #"{"command":["bash","-lc","ls Tests"],"workdir":"/p"}"#]),
            item(["type": "function_call_output", "call_id": "c-1", "output": #"{"output":"a.swift\n","metadata":{"exit_code":0,"duration_seconds":0.1}}"#]),
            item(["type": "custom_tool_call", "name": "apply_patch", "call_id": "c-2", "status": "completed", "input": patch]),
            item(["type": "custom_tool_call_output", "call_id": "c-2", "output": #"{"output":"Success. Updated the following files:\nA Tests/b.swift\nM Sources/a.swift\n","metadata":{"exit_code":0}}"#]),
            item(["type": "message", "role": "assistant", "id": "msg_1", "content": [["type": "output_text", "text": "Added b.swift."]]]),
            event(["type": "agent_message", "message": "Added b.swift."]),
            event(["type": "token_count", "info": ["last_token_usage": ["input_tokens": 2000, "cached_input_tokens": 1500, "output_tokens": 100, "total_tokens": 2100],
                                                   "model_context_window": 128_000]]),
            event(["type": "task_complete", "turn_id": "t-1", "last_agent_message": "Added b.swift."]),
            event(["type": "user_message", "message": "Now run them"]),
            item(["type": "function_call", "name": "shell", "call_id": "c-3", "arguments": #"{"command":["bash","-lc","swift test"]}"#]),
            item(["type": "function_call_output", "call_id": "c-3", "output": "Exit code: 1\nWall time: 2.1 seconds\nOutput:\nerror: build failed"]),
            event(["type": "turn_aborted", "reason": "interrupted"]),
            ["type": "compacted", "payload": ["message": "A summary of the conversation."]],
        ]
        try (records.map(record).joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        return (home, id, file)
    }

    /// Codex 0.179's finished items in the shapes the recorded rollout has them, for what that recording has none of: a
    /// command Codex read as reading a file, one it read as a search, and a new file the person refused.
    static func chatStateCodexItems() {
        let folder = "/Users/someone/projects/webshop"
        func line(_ type: String, _ payload: [String: Any]) -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: ["timestamp": "2026-12-20T16:47:06.000Z", "type": type, "payload": payload]), as: UTF8.self)
        }
        func call(_ id: String, _ command: String) -> String {
            line("response_item", ["type": "function_call", "name": "exec_command", "call_id": id,
                                   "arguments": #"{"cmd":"\#(command)","workdir":"\#(folder)"}"#])
        }
        func output(_ id: String) -> String {
            line("response_item", ["type": "function_call_output", "call_id": id, "output": "Chunk ID: 1\nWall time: 0.0 seconds\nProcess exited with code 0\nOutput:\nthe model's copy"])
        }
        func command(_ id: String, _ command: String, _ parsed: [[String: Any]], status: String = "completed", printed: String = "") -> String {
            line("event_msg", ["type": "item_completed", "thread_id": "t", "turn_id": "turn-1",
                               "item": ["type": "CommandExecution", "id": id, "command": ["/bin/zsh", "-lc", command], "cwd": "file://" + folder,
                                        "parsed_cmd": parsed, "source": "agent", "status": status, "aggregated_output": printed, "exit_code": 0]])
        }
        let lines = [
            line("session_meta", ["id": "session-1", "cwd": folder]),
            line("turn_context", ["turn_id": "turn-1", "cwd": folder, "model": "demo-model"]),
            line("event_msg", ["type": "task_started", "turn_id": "turn-1"]),
            line("event_msg", ["type": "item_completed", "thread_id": "t", "turn_id": "turn-1",
                               "item": ["type": "UserMessage", "id": "u-1", "content": [["type": "text", "text": "Look around"]]]]),
            call("call_read", "sed -n 1,20p notes.txt"),
            command("call_read", "sed -n 1,20p notes.txt", [["type": "read", "cmd": "sed -n 1,20p notes.txt", "name": "notes.txt", "path": folder + "/notes.txt"]],
                    printed: "Release notes\n"),
            output("call_read"),
            call("call_search", "rg -n TODO src"),
            command("call_search", "rg -n TODO src", [["type": "search", "cmd": "rg -n TODO src", "query": "TODO", "path": "src"]]),
            output("call_search"),
            call("call_list", "ls"),
            command("call_list", "ls", [["type": "list_files", "cmd": "ls"]]),
            output("call_list"),
            call("call_patch", "apply_patch <<'EOF'"),
            line("event_msg", ["type": "item_completed", "thread_id": "t", "turn_id": "turn-1",
                               "item": ["type": "FileChange", "id": "call_patch", "status": "declined",
                                        "changes": [folder + "/draft.txt": ["type": "add", "content": "added by the patch\n"]]]]),
            output("call_patch"),
            line("response_item", ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": "Done."]]]),
            line("event_msg", ["type": "task_complete", "turn_id": "turn-1"]),
        ].map { Substring($0) }
        var transcript = ChatTranscript(session: ChatSession(harness: "codex", folder: folder, model: "", permission: .ask))
        for event in CodexHistory.events(lines) { transcript.apply(event) }
        let items = transcript.turns.first?.items ?? []
        let calls = items.compactMap { if case .tool(let call) = $0.content { call } else { nil } }
        check(calls.map(ChatToolWords.verb) == ["Read", "Searched", "Searched", "Add"] && calls.map(\.kind) == [.read, .search, .search, .edit],
              "A read, a search and a list of files read back as Codex read them, as the live view says them: \(calls.map(ChatToolWords.verb))")
        check(calls.first?.output == "Release notes\n" && calls.first?.locations.map(\.path) == [folder + "/notes.txt"]
              && calls.dropFirst().first?.output.isEmpty == true,
              "Each shows what it printed, not the model's copy of it, and the file it read")
        let refusal = items.compactMap { if case .approval(let approval) = $0.content { approval } else { nil } }
        if let patch = calls.last, let asked = refusal.first {
            check(patch.title == "draft.txt" && patch.diffs.map(\.created) == [true] && patch.status == .failed
                  && asked.resolution == .chosen(.deny) && ChatApprovalWords.summary(asked, call: patch) == "Add draft.txt",
                  "A new file the person refused keeps its diff, and says Denied: Add draft.txt: \(patch.status) \(asked.summary)")
        } else {
            check(false, "A refused change reads back with its refusal")
        }
    }

    /// The lines Codex puts over a command's output for the model, in the shapes its records keep them.
    static func chatStateCodexFraming() {
        func unframed(_ text: String) -> [String?] {
            guard let framed = CodexHistory.unframed(text) else { return ["unchanged"] }
            return [framed.output, framed.exit.map(String.init)]
        }
        check(unframed("Chunk ID: 50b938\nWall time: 0.0000 seconds\nProcess exited with code 0\nOriginal token count: 0\nOutput:\n") == [nil, "0"]
              && unframed("Chunk ID: 1a2b3c\nWall time: 2.5011 seconds\nProcess exited with code 2\nOriginal token count: 9\nOutput:\nls: nope: No such file\n")
                == ["ls: nope: No such file\n", "2"],
              "Codex 0.179's lines go, and the exit code they say stays the call's result")
        check(unframed("Wall time: 0.0000 seconds\nOutput:\nExit code: 0\nWall time: 0 seconds\nOutput:\nSuccess. Updated the following files:\nA a.txt\n")
                == ["Success. Updated the following files:\nA a.txt\n", "0"]
              && unframed("Exit code: 1\nWall time: 2.1 seconds\nTotal output lines: 1\nOutput:\nerror: build failed") == ["error: build failed", "1"]
              && unframed("Chunk ID: 9f\nWall time: 1.0 seconds\nProcess running with session ID 7\nOriginal token count: 3\nOutput:\nready\n") == ["ready\n", nil],
              "A patch run as a command loses both blocks, the older shell tool's lines go too, and a command still running has no exit code")
        check(unframed("Output:\nhello") == ["unchanged"] && unframed("Wall time: soon\nOutput:\nhello") == ["unchanged"]
              && unframed("hello\nChunk ID: 1\nOutput:\n") == ["unchanged"] && unframed("Chunk ID: 1\nWall time: 0 seconds") == ["unchanged"]
              && unframed("Chunk ID: 1\nOutput:\nChunk ID: 2 is not a header here\nOutput:\n") == ["Chunk ID: 2 is not a header here\nOutput:\n", nil],
              "Output that does not begin with Codex's lines, and what a command printed under them, is left as it is")
    }

    /// A Codex chat that was in Chat mode when the app last quit, read from what Codex 0.179.0 wrote (recorded in a VM,
    /// scrubbed to /Users/someone, Codex's own instructions left out): the person's words are in its finished items only.
    static func chatStateCodexRestored(_ root: URL) async throws {
        let home = root.appendingPathComponent("codex-restored"), id = "01a29459-8c23-7921-8a89-ef969940d507"
        let folder = "/Users/someone/projects/webshop"
        let file = home.appendingPathComponent("sessions/2026/12/20/rollout-2026-12-20T16-47-06-\(id).jsonl")
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "Tests/Fixtures/codex-rollout/restored-0.179.0.jsonl"), to: file)
        let words = ["Hello from the terminal [think]", "Make a file [cmd touch made.txt]", "Another file [cmd touch denied.txt]",
                     "Chat file [cmd touch chat.txt]", "Same again [cmd touch chat.txt]", "Update the notes [patches notes.txt added.txt]",
                     "A long story please [slow]"]
        guard let history = ChatHistory.read(harness: "codex", folder: folder, session: id, codex: home) else {
            check(false, "Codex 0.179.0's rollout reads back")
            return
        }
        let turns = history.turns
        let said = turns.map { turn in turn.items.compactMap { if case .user(let message) = $0.content { message.text } else { nil } } }
        check(said == words.map { [$0] }, "Each turn has the person's words once, from Codex 0.179.0's finished items: \(said)")
        check(turns.first?.id == "01a29459-c2e5-7ee1-a883-056e71374988" && turns.last?.stop == .cancelled
              && turns.dropLast().allSatisfy { $0.stop == .endTurn }, "Each turn under Codex's id for it; the long story was stopped")
        check(turns[0].items.map(\.content).contains(.assistant(ChatText(text: "Hi! I thought about it first.", streaming: false)))
              && !said.joined().contains { $0.contains("AGENTS.md") || $0.contains("<environment_context>") || $0.contains("<turn_aborted>") },
              "The replies are there, and nothing Codex added to the person's words")
        if case .tool(let made) = turns[1].items.first(where: { if case .tool = $0.content { true } else { false } })?.content,
           case .tool(let denied) = turns[2].items.first(where: { if case .tool = $0.content { true } else { false } })?.content {
            check(made.title == "touch made.txt" && made.status == .done && denied.title == "touch denied.txt" && denied.status == .failed,
                  "A command that ran is done, and one the person refused failed")
            check(made.output.isEmpty, "A command that printed nothing shows no output: not the lines Codex put over it for the model")
        } else {
            check(false, "Codex 0.179.0's commands read back as commands")
        }
        let outputs = turns.flatMap(\.items).compactMap { if case .tool(let call) = $0.content { call.output } else { nil } }
        check(!outputs.isEmpty && !outputs.contains { $0.contains("Chunk ID") || $0.contains("Wall time") || $0.contains("Original token count") || $0.contains("Output:") },
              "No call shows Codex's lines over its output: \(outputs)")
        // As the live view has them: from Codex's finished items, not from the commands that went to the model.
        let refusal = turns[2].items.compactMap { if case .approval(let approval) = $0.content { approval } else { nil } }
        check(refusal.map(\.summary) == ["Run touch denied.txt"] && refusal.first?.resolution == .chosen(.deny),
              "The command the person refused says so, as the live view did: \(refusal)")
        let patch = turns[5].items.compactMap { if case .tool(let call) = $0.content { call } else { nil } }
        check(patch.map(\.name) == ["fileChange"] && patch.first?.kind == .edit && patch.first?.title == "added.txt, notes.txt"
              && patch.first?.diffs.map(\.path) == [folder + "/added.txt", folder + "/notes.txt"] && patch.first?.diffs.map(\.created) == [true, false]
              && patch.first?.status == .done && patch.first.map(ChatToolWords.verb) == "Edited",
              "The patch is a change with each file's diff, not the command that ran it: \(patch.map { ($0.name, $0.title) })")
        chatStateCodexItems()
        chatStateCodexFraming()
        check(history.model == "demo-model" && history.usage?.window == 124_518, "The model and the window come with it")
        check(history.permission == .ask && history.effort == nil,
              "The newest turn's approval policy and sandbox are the mode the chat goes on in: Ask First, as the person chose in the Chat view")

        let (chats, _, _) = watched()
        let engine = FakeChatEngine(harness: "codex"), started = ChatStateLog()
        chats.chatMode.engine = { _, start in
            started.starts.append(start)
            return engine
        }
        chats.chatMode.history = { harness, folder, session in ChatHistory.read(harness: harness, folder: folder, session: session, codex: home) }
        chats.restore([KeptChat(folder: folder, harness: "codex", model: "demo-model", session: id, surface: .chat)])
        guard let chat = chats.chats.first, let conversation = chat.conversation else { check(false, "A Codex chat in Chat mode comes back in it"); return }
        check(await until { conversation.loaded } && conversation.turns.count == words.count && started.starts.isEmpty && chat.dormant,
              "Restored, it shows the turns from its rollout before anything runs: \(conversation.turns.count) turns")
        check(ChatPermissionMode.named(conversation.permission, harness: "codex").title == "Ask First",
              "Its mode menu says the mode its last turn ran in, not Codex's default")
        if case .user(_, let first) = ChatBlock.of(conversation.turns).first {
            check(first.text == words[0], "The column begins with the person's first message")
        } else {
            check(false, "The column begins with the person's first message")
        }
        chats.close(chat)
    }

    /// A chat that was in Chat mode when the app last quit shows its history again, and starts its harness only when a
    /// message is sent.
    static func chatStateRestored(_ root: URL) async throws {
        let (chats, notices, _) = watched()
        let (project, home, id) = try claudeTranscript(root.appendingPathComponent("restored"))
        let log = ChatStateLog(), engine = FakeChatEngine()
        chats.chatMode.engine = { _, start in
            log.starts.append(start)
            return engine
        }
        chats.chatMode.history = { harness, folder, session in ChatHistory.read(harness: harness, folder: folder, session: session, claude: home) }
        chats.chatMode.recorded = { ChatSurface.recorded(harness: $0, folder: $1, session: $2, claude: home) }
        chats.restore([KeptChat(folder: project, harness: "claude", model: "demo-model", session: id, surface: .chat),
                       KeptChat(folder: project, harness: "claude", model: "demo-model", session: id)])
        guard let chat = chats.chats.first, let conversation = chat.conversation else { check(false, "A chat in Chat mode comes back in it"); return }
        check(chats.chats.last?.surface == .terminal, "A chat that was in its terminal comes back in it")
        check(await until { conversation.loaded } && conversation.turns.map(\.id) == ["u-1", "cmd-1", "u-2", "u-3"] && conversation.phase == .resting
              && conversation.status == .idle && log.starts.isEmpty && chat.dormant && SidebarMood.of(chat) == .dormant && notices().isEmpty,
              "Its turns show from the transcript, and nothing runs")
        check(conversation.usage?.context == nil && conversation.changes.map(\.turn) == ["u-1"] && conversation.turnDiff.isEmpty
              && conversation.chatDiff.map(\.path) == [project + "/Sources/hello.swift"],
              "The line under it and the Changes pane have what the transcript says")
        try await conversation.send("Add a test")
        check(await until { chat.activity == .working }
              && log.starts == [ChatStart(folder: project, model: "demo-model", permission: .ask, resume: id, effort: "xhigh")]
              && !chat.dormant && chat.running && conversation.turns.map(\.id) == ["u-1", "cmd-1", "u-2", "u-3", "turn-1"],
              "The harness starts when a message is sent, on the same conversation, after the turns from before, in the mode and at the effort the transcript says")
        chats.close(chat)
        check(await until { await engine.asked.last == "stop" } && chats.chats.count == 1, "Closing it ends its program")
    }

    /// A chat in Chat mode whose program has ended is still the chat: the next message goes on with it. Quitting keeps
    /// it, and the next start has it in the Chat view again.
    static func chatStateKeptEnded(_ root: URL) async throws {
        let store = Store(root.appendingPathComponent("chat-state-kept-ended"))
        let project = root.appendingPathComponent("kept-ended-shop")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let id = "5e4d3c2b-1a09-4f8e-9d7c-6b5a49382716"
        let kept = KeptChat(folder: project.path, harness: "claude", model: "demo-model", session: id, surface: .chat)
        try store.keep(chats: [kept])
        func window(_ engine: FakeChatEngine) -> PickerState {
            let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
            var host = ChatModeHost()
            host.engine = { _, _ in engine }
            host.history = { _, _, _ in nil }
            host.retire = { _ in }
            state.terminals.chatMode = host
            return state
        }
        let engine = FakeChatEngine(), first = window(engine)
        first.restoreChats()
        check(await until { first.chatsRestored } && first.terminals.chats.first?.conversation != nil, "The chat comes back in the Chat view")
        guard let chat = first.terminals.chats.first, let conversation = chat.conversation else { return }
        try await conversation.send("Fix the build")
        check(await until { chat.running && chat.activity == .working }, "A message starts its program")
        await engine.say(.turnEnded(.endTurn, usage: nil), .ended(error: "Claude Code stopped."))
        check(await until { chat.over } && chat.surface == .chat, "The program ends by itself, and the chat stays in the Chat view")
        await first.remember()
        await first.settled()
        // Named by its first message, as Claude Code names a conversation only in its terminal (QA round 3).
        var named = kept
        named.title = "Fix the build"
        named.mode = ChatPermission.ask.rawValue
        check(SidebarWords.title(chat) == "Fix the build" && store.openChats() == [named],
              "A chat in Chat mode whose program ended is kept for the next start, with its name and mode: \(store.openChats())")
        first.freeze()
        first.terminals.endAll()
        _ = await until { !first.terminals.busy }
        check(store.openChats() == [named], "Quitting keeps it")

        let second = window(FakeChatEngine())
        second.restoreChats()
        check(await until { second.chatsRestored } && second.terminals.chats.count == 1
              && second.terminals.chats.first?.surface == .chat && second.terminals.chats.first?.session == id
              && second.terminals.chats.first.map(SidebarWords.title) == "Fix the build",
              "The next start has it in the Chat view, on the same conversation, by its name rather than as “From last time”")
        second.terminals.endAll()
        _ = await until { !second.terminals.busy }
    }

    /// The mode menu says a harness's own words before its program has started, and a chat in the Chat view keeps its
    /// mode and its name across a quit (QA round 3). Qwen Code's records, read by its agent alone, say neither: it came
    /// back in its Default, as Pi and Mistral Vibe did in theirs, and as “From last time”.
    static func chatStateKeptMode(_ root: URL) async throws {
        let claude = ChatPermissionMode.modes("claude").first?.note
        for (harness, words) in [("qwen", "Ask First"), ("opencode", "Build"), ("copilot", "Agent"), ("goose", "Ask First"),
                                 ("omp", "Ask First"), ("vibe", "Ask First"), ("pi", "Ask First"), ("hermes", "Ask First")] {
            let fresh = ChatSessionController(harness: harness, folder: "/p", model: "m") { _ in FakeChatEngine(harness: harness) }
            // Qwen Code asks as Claude Code does, and says it in the same words.
            check(fresh.permissionMode.title == words && (fresh.permissionMode.note != claude || ["qwen", "pi"].contains(harness))
                  && fresh.permissionModes.contains { $0.permission == fresh.permissionMode.permission },
                  "Before \(harness)'s program has started its menu says its own mode, not Claude Code's: \(fresh.permissionMode.title), \(fresh.permissionMode.note ?? "")")
        }
        check(ChatSessionController(harness: "claude", folder: "/p", model: "m") { _ in FakeChatEngine() }.permissionMode.title == ChatPermissionMode.askFirst
              && ChatSessionController(harness: "codex", folder: "/p", model: "m") { _ in FakeChatEngine(harness: "codex") }.permissionMode.title == ChatPermissionMode.auto,
              "Claude Code and Codex keep the app's words")

        let store = Store(root.appendingPathComponent("chat-state-kept-mode"))
        let project = root.appendingPathComponent("kept-mode-shop")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let id = "kept-mode-qwen-1"
        try store.keep(chats: [KeptChat(folder: project.path, harness: "qwen", model: "demo-model", session: id, surface: .chat)])
        func window(_ engine: FakeChatEngine) -> PickerState {
            let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
            var host = ChatModeHost()
            host.engine = { _, _ in engine }
            host.history = { _, _, _ in nil }
            host.retire = { _ in }
            state.terminals.chatMode = host
            return state
        }
        let engine = FakeChatEngine(harness: "qwen", modes: AcpHarness.modes("qwen")), first = window(engine)
        first.restoreChats()
        check(await until { first.chatsRestored } && first.terminals.chats.first?.conversation != nil, "The Qwen Code chat comes back in the Chat view")
        guard let chat = first.terminals.chats.first, let conversation = chat.conversation else { return }
        try await conversation.setMode("auto-edit")
        try await conversation.send("Fix the cart total\nIt adds the tax twice")
        check(await until { chat.running } && SidebarWords.title(chat) == "Fix the cart total",
              "With no name from its harness, the chat is called by the first line of its first message: \(SidebarWords.title(chat))")
        await engine.say(.title("Cart total fix"))
        check(await until { SidebarWords.title(chat) == "Cart total fix" }, "The harness's own name for it wins")
        try await conversation.send("Also the shipping")
        check(await until { (await engine.asked).contains("send Also the shipping") } && SidebarWords.title(chat) == "Cart total fix",
              "A later message renames nothing")
        await engine.say(.turnEnded(.endTurn, usage: nil), .ended(error: nil))
        check(await until { chat.over }, "Its program ends")
        await first.remember()
        await first.settled()
        let kept = store.openChats().first
        check(kept?.title == "Cart total fix" && kept?.mode == "auto-edit", "It is kept with its name and its mode: \(String(describing: kept))")
        first.freeze()
        first.terminals.endAll()
        _ = await until { !first.terminals.busy }

        let later = FakeChatEngine(harness: "qwen", modes: AcpHarness.modes("qwen")), second = window(later)
        second.restoreChats()
        check(await until { second.chatsRestored } && second.terminals.chats.first?.conversation != nil, "The next start has it in the Chat view")
        guard let again = second.terminals.chats.first, let resumed = again.conversation else { return }
        check(SidebarWords.title(again) == "Cart total fix" && resumed.permission.rawValue == "auto-edit"
              && resumed.permissionMode.title == ChatPermissionMode.acceptEdits,
              "By its name, and in the mode it was in, before anything runs: \(SidebarWords.title(again)), \(resumed.permissionMode.title)")
        try await resumed.send("Go on")
        check(await until { again.running }, "A message starts its program")
        let starts = await later.starts
        check(starts.map(\.permission.rawValue) == ["auto-edit"] && starts.first?.resume == id,
              "Its program goes on with the conversation in that mode, which the engine sets again: \(starts)")
        second.terminals.endAll()
        _ = await until { !second.terminals.busy }

        // A new chat in the Chat view that never had a message is not kept: it came back as an empty “From last time”
        // (QA round 3, L13). What its composer holds, a message, or a conversation it went on with keeps it.
        let fresh = OpenChat.still(folder: project.path, model: "m", tool: "codex", mode: .new, phase: .running)
        let blank = ChatSessionController(harness: "codex", folder: project.path, model: "m", session: "kept-mode-blank") { _ in FakeChatEngine(harness: "codex") }
        fresh.enterChat(blank, resting: true)
        check(PickerState.untouched(fresh), "A new chat with no message is left out of the kept list")
        blank.draft = "Half a thought"
        check(!PickerState.untouched(fresh), "Words in its composer keep it")
        blank.draft = ""
        try await blank.send("Hello")
        check(await until { !blank.turns.isEmpty } && !PickerState.untouched(fresh), "A message keeps it")
        let went = OpenChat.still(folder: project.path, model: "m", tool: "qwen", mode: .resume, phase: .running)
        went.enterChat(ChatSessionController(harness: "qwen", folder: project.path, model: "m", session: id) { _ in FakeChatEngine(harness: "qwen") }, resting: true)
        let terminal = OpenChat.still(folder: project.path, model: "m", tool: "vibe", mode: .new, phase: .running)
        check(!PickerState.untouched(went) && !PickerState.untouched(terminal),
              "A conversation it went on with keeps it, whose turns its agent has not said yet; and so does a chat in its terminal")
        await blank.end()

        // OpenCode leads its terminal's title with "OC | ", and calls a conversation "New session - " and its time
        // until it has a name (QA round 3, L5): the row says the name alone, or the chat's own.
        let open = OpenChat.still(folder: project.path, model: "m", tool: "opencode", mode: .resume, phase: .running, title: "OC | Canned title")
        let unnamed = OpenChat.still(folder: project.path, model: "m", tool: "opencode", mode: .new, phase: .running,
                                     title: "OC | New session - 2026-12-21T07:05:07.562Z")
        check(SidebarWords.title(open) == "Canned title" && SidebarWords.own(unnamed) == nil && SidebarWords.title(unnamed) == ChatMode.new.label
              && SidebarWords.title(OpenChat.still(folder: project.path, model: "m", tool: "claude", phase: .running, title: "OC | notes")) == "OC | notes",
              "OpenCode's row says the conversation's name without its terminal's mark: \(SidebarWords.title(open)), \(SidebarWords.title(unnamed))")

        // Its model's window shows on the composer's badge before its program starts (QA round 3, L15): a chat from
        // last time has no engine until then, and goes on on the one chosen now.
        let badged = window(FakeChatEngine())
        badged.catalog = Catalog(state: .ready, models: [Model(id: "demo-model", alias: "", loaded: true, loading: false, favorite: false,
                                                               limit: 131_072, reason: "", blocked: false, estimated: false)])
        let last = OpenChat.kept(KeptChat(folder: project.path, harness: "qwen", model: "demo-model", session: id, surface: .chat),
                                 font: TerminalFont.font(TerminalFont.standard), theme: .light)
        check(last.engine == nil && badged.profile(of: last).context == 131_072
              && badged.profile(of: last).badges.contains { $0.kind == .window && $0.text == "128K" },
              "A chat from last time has its model's window before it starts: \(badged.profile(of: last).badges.map(\.text))")
    }

    // MARK: A program on pipes

    /// A chat in the Chat view runs its program on pipes as a terminal's chat runs its shell: the hooks and the browser's
    /// helper know the chat by it and by what it starts, the chat's proxy is told of it, and all of that lets go once the
    /// program has gone. The hooks' reports say nothing of what the engine says itself.
    static func chatStatePipeRun(_ root: URL) async throws {
        let folder = root.appendingPathComponent("pipe-run")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("stub.command")
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        // The program starts a command of its own, as a harness runs a tool, and stays until it is ended.
        try "sleep 30 &\necho $! > \"$3/child\"\nwhile :; do sleep 0.05; done\n"
            .write(to: folder.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.environment = ["HOME": folder.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { NetworkWiring.Setup(report: { _ in }, upstream: { nil }) }
        let made = setup

        let (chats, _, _) = watched()
        final class Seen { var pipes: [ChatPipe] = []; var runs: [ChatPipeRun] = []; var launches: [ChatLaunch] = [] }
        let seen = Seen(), engine = FakeChatEngine()
        chats.chatMode.engine = { chat, start in
            let run = chat.pipeRun(), launch = try ClaudeStreamEngine.launch(start, setup: made)
            seen.runs.append(run)
            seen.launches.append(launch)
            seen.pipes.append(try run.start(launch, words: ["-p"], adding: ClaudeStreamEngine.environment))
            return engine
        }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.retire = { _ in }
        let chat = OpenChat.still(folder: folder.path, model: "demo-model", tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "5e4d3c2b-1a09-4f8e-9d7c-6b5a49382716")
        chats.add(chat)
        check(chat.process == nil, "A chat that runs nothing has no process to be known by")
        _ = await chat.switchToChat()
        guard let pipe = seen.pipes.first, let run = seen.runs.first, let network = seen.launches.first?.network,
              let conversation = chat.conversation else { return check(false, "The chat's program starts on pipes in the Chat view") }
        check(await until { chat.running } && chat.process?.pid == pipe.pid && chat.process == pipe.leader && run.leader == pipe.leader
              && chat.network === network && network.chat == chat.id && network.leader == pipe.leader && !network.stopped,
              "Its program on pipes is the chat's process, and the chat's proxy is told of it, as of a terminal's shell")
        let child = await until { number(folder, "child") != nil } ? number(folder, "child") ?? 0 : 0
        check(child > 1 && BrowserControl.chat(owning: child, leaders: [(chat.id, chat.process?.pid ?? 0)], table: ProcessTree.table()) == chat.id,
              "What the program starts is the chat's, for the hooks and the browser's helper")
        let given = Set(((try? String(contentsOf: folder.appendingPathComponent("env"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
        check(given.isSuperset(of: ["SHELLSTAR_EMBEDDED=pipes", "CLAUDE_CODE_ENABLE_TODO_TOOLS=1", "SHELLSTAR_NET_PROXY=\(network.address)"]),
              "The launcher script gets the pipes, the proxy and Claude Code's task list")

        // The hooks would say again what the engine says, and are left out: only what a tool call was for goes on, elsewhere.
        chat.hooked(HookReport(state: .working, context: 9000, input: 8000, output: 1000), started: mach_absolute_time())
        chat.hooked(HookReport(step: HookStep(name: "Bash", call: "1f2e3d4c5b6a7980", failed: false)), started: mach_absolute_time())
        check(chat.activity != .working && chat.usage == nil && chat.stuck == nil,
              "In the Chat view the hooks' reports change neither the chat's state, nor its tokens, nor what it repeated")
        try await conversation.send("Go on")
        check(await until { chat.activity == .working }, "The engine's own events say what the chat does")

        await conversation.end()
        check(await until { chat.process == nil } && run.over && run.leader == nil && network.stopped && chat.network == nil,
              "Once the program has gone the chat has no process, and its proxy stops")
        _ = await pipe.stop()

        // A run that ended before its program could start starts nothing, and lets go of what its launch held.
        let early = ChatPipeRun(chat: UUID()), late = try ClaudeStreamEngine.launch(ChatStart(folder: folder.path, model: "m", permission: .ask), setup: made)
        early.end()
        check((try? early.start(late, words: ["-p"])) == nil && late.network?.stopped == true && early.leader == nil,
              "A run that is over starts no program, and its proxy stops")
        chats.close(chat)
        _ = await until { !chats.busy }
    }

    // MARK: A new conversation in the Chat view

    /// A Codex chat whose conversation the app never found in its terminal had no message: Codex writes its rollout
    /// with the first one. It moves to the Chat view by beginning a thread there, whose id the chat takes. A Claude Code
    /// chat's terminal says its id as it starts, so one without it is still refused.
    static func chatStateCodexFresh() async throws {
        let (chats, _, _) = watched()
        let log = ChatStateLog()
        chats.chatMode.engine = { _, start in log.starts.append(start); return FakeChatEngine(harness: "codex") }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.retire = { _ in }
        chats.chatMode.recorded = { _, _, _ in false }
        chats.chatMode.resume = { _, id, words in log.lines.append("terminal \(id ?? "new"): \(words.joined(separator: " "))") }
        let claude = OpenChat.still(folder: "/p", model: "demo-model", tool: "claude", phase: .running, activity: .idle)
        let codex = OpenChat.still(folder: "/p", model: "demo-model", tool: "codex", phase: .running, activity: .idle)
        chats.add(claude)
        chats.add(codex)
        check(claude.refusal(to: .chat) != nil && codex.refusal(to: .chat) == nil && codex.refusal(to: .terminal) != nil,
              "A Codex chat with no conversation known may move to the Chat view; a Claude Code one may not yet")
        let moved = await codex.switchToChat()
        guard let conversation = codex.conversation else { return check(false, "The Codex chat moves to the Chat view: \(moved)") }
        let thread = "11111111-1111-4111-8111-111111111111", ran = await until { codex.running }
        check(moved == .switched(note: nil) && log.starts.count == 1 && log.starts.first?.resume == nil && log.starts.first?.named == nil
              && ran && conversation.session == thread && codex.session == thread && !conversation.recorded,
              "Codex begins a thread in the Chat view, resuming nothing, and the chat takes its id: \(log.starts)")
        let back = await codex.switchToTerminal()
        let words = ChatSurface.terminalWords("codex", permission: conversation.permission, effort: nil).joined(separator: " ")
        check(back == .switched(note: nil) && log.lines == ["terminal new: " + words] && codex.surface == .terminal,
              "Moved back before a message, its thread has no rollout, and its terminal begins a new conversation")
        chats.close(claude)
        chats.close(codex)
        _ = await until { !chats.busy }
    }

    /// A new chat of a harness with a Chat view begins there, as Settings › Chats › Open New Chats In says, or with ⌥ in
    /// the other place: no terminal runs first. Claude Code's conversation is given its id; Codex's says its own.
    static func chatStateBeginsInChat(_ root: URL) async throws {
        let base = root.appendingPathComponent("begins-in-chat"), project = base.appendingPathComponent("shop")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let script = base.appendingPathComponent("stub.command")
        try #"""
        printf 'RAN:%s:%s\n' "$2" "$5"
        IFS= read -r line
        exit 0
        """#.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        let store = Store(base.appendingPathComponent("settings"))
        check(store.newChats == .terminal, "The checks begin new chats in their terminals, as SHELLSTAR_NEW_CHATS says without the file")
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") },
                                chats: { _ in [] }, fetch: { _, _ in result }, services: inert, setup: setup)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let engines = ChatStateLog()
        state.terminals.chatMode.engine = { chat, start in
            engines.starts.append(start)
            engines.lines.append(chat.tool)
            return FakeChatEngine(harness: chat.tool)
        }
        state.catalog = result
        state.choose(project.path)
        state.pickModel(large)
        state.optionHeld = { false }
        await state.settled()
        state.setNewChats(.chat)
        await state.settled()
        check(state.newChats == .chat && store.newChats == .chat, "Open New Chats In is kept")

        state.launch("new")
        await state.settled()
        guard let first = state.terminals.chats.last, let conversation = first.conversation else {
            return check(false, "A new Claude Code chat begins in the Chat view")
        }
        let named = engines.starts.first?.named ?? ""
        check(await until { first.running } && state.terminals.shown === first && first.surface == .chat
              && UUID(uuidString: named) != nil && named == named.lowercased() && engines.starts.first?.resume == nil
              && conversation.session == named && first.session == named && !Self.screen(first).contains("RAN"),
              "It begins its conversation there under an id of its own, and no terminal runs: \(engines.starts)")
        state.optionHeld = { true }
        state.launch("new")
        await state.settled()
        guard let second = state.terminals.chats.last, second !== first else { return check(false, "A second chat opens") }
        check(await until { Self.screen(second).contains("RAN:new:claude") } && second.surface == .terminal && engines.starts.count == 1,
              "With ⌥ it begins in its terminal")

        state.setNewChats(.terminal)
        state.optionHeld = { false }
        await state.settled()
        state.launch("new")
        await state.settled()
        guard let third = state.terminals.chats.last, third !== second else { return check(false, "A third chat opens") }
        check(await until { Self.screen(third).contains("RAN:new:claude") } && third.surface == .terminal && store.newChats == .terminal,
              "Set to Terminal, a new chat begins there")
        state.optionHeld = { true }
        state.launch("new", tool: "codex")
        await state.settled()
        guard let fourth = state.terminals.chats.last, fourth !== third, let threaded = fourth.conversation else {
            return check(false, "With ⌥, a new Codex chat begins in the Chat view")
        }
        // It says the thread's name a moment after it is there.
        check(await until { fourth.running && threaded.session != nil } && engines.lines == ["claude", "codex"] && engines.starts.last?.named == nil
              && engines.starts.last?.resume == nil && threaded.session == "11111111-1111-4111-8111-111111111111",
              "Codex begins a thread there, which names itself")

        // One that takes an ended chat's place begins where that one ran.
        third.view.send(txt: "\n")
        check(await until { third.over }, "The terminal's program ends")
        state.optionHeld = { true }
        state.restart(third)
        check(await until { third.running } && third.surface == .terminal && engines.starts.count == 2,
              "New Chat under an ended terminal chat begins in its terminal, ⌥ or not")
        state.terminals.endAll()
        _ = await until { !state.terminals.busy }
    }

    // MARK: Compact in the Chat view, and a new chat from a summary

    /// What a conversation came to, as the first message of the chat that goes on from it.
    static func chatStateSummary() {
        let long = String(repeating: "word ", count: 400)
        let turns = [
            ChatTurn(id: "t1", items: [ChatItem(id: "u1", content: .user(ChatUserMessage(text: "Fix the cart\n  totals"))),
                                       ChatItem(id: "a1", content: .assistant(ChatText(text: "Looking.", streaming: false))),
                                       ChatItem(id: "s1", content: .user(ChatUserMessage(text: "A subagent's prompt")), parent: "task-1")],
                     stop: .endTurn),
            ChatTurn(id: "t2", items: [ChatItem(id: "u2", content: .user(ChatUserMessage(text: "/compact")))], stop: .endTurn),
            ChatTurn(id: "t3", items: [ChatItem(id: "u3", content: .user(ChatUserMessage(text: "Then run the tests"))),
                                       ChatItem(id: "a3", content: .assistant(ChatText(text: "All 12 pass.\n" + long, streaming: false)))],
                     stop: .endTurn)]
        let plan = [ChatTodo(text: "Fix the totals", status: .done), ChatTodo(text: "Run the tests", status: .active),
                    ChatTodo(text: "Check the page", status: .pending)]
        let text = ChatSummary.text(turns: turns, plan: plan, files: ["src/cart.ts", "src/cart.test.ts"], title: "Cart totals",
                                    harness: "Claude Code")
        let parts = text.components(separatedBy: "\n\n")
        check(parts.first == "This goes on from an earlier Claude Code conversation in this folder, “Cart totals”, whose context was nearly full. What it came to:"
              && parts.contains("What I asked, in order:\n1. Fix the cart totals\n2. Then run the tests")
              && parts.contains("The plan:\n- [done] Fix the totals\n- [in progress] Run the tests\n- [to do] Check the page")
              && parts.contains("Files changed: src/cart.ts, src/cart.test.ts.") && parts.last == "Go on from there.",
              "A summary says the person's own messages but for commands and a subagent's, the plan and the files changed: \(parts)")
        let reply = parts.first { $0.hasPrefix("Where it left off") } ?? ""
        check(reply.hasPrefix("Where it left off, the last reply:\n> All 12 pass.\n> word word") && reply.hasSuffix("word…")
              && reply.count < ChatSummary.replyLength + 80,
              "and the last reply, quoted and cut after a word: \(reply.count)")
        let many = (1...14).map { ChatTurn(id: "m\($0)", items: [ChatItem(id: "q\($0)", content: .user(ChatUserMessage(text: "Step \($0)")))]) }
        let asked = ChatSummary.text(turns: many, plan: nil, files: (1...15).map { "f\($0).swift" }, title: "", harness: "Codex")
        check(asked.hasPrefix("This goes on from an earlier Codex conversation in this folder, whose context")
              && asked.contains("What I asked, in order:\n(4 earlier messages left out)\n1. Step 5\n")
              && asked.contains("10. Step 14") && asked.contains("f12.swift, and 3 more.") && !asked.contains("Where it left off"),
              "Only the newest ten messages and the first twelve files are named")
    }

    /// Programs outside the app that have a conversation open, as Claude Code's registry and Codex's open rollout say.
    static func chatStateOutsideWriters(_ root: URL) throws {
        let base = root.appendingPathComponent("outside-writers"), registry = base.appendingPathComponent("sessions")
        try fm.createDirectory(at: registry, withIntermediateDirectories: true)
        let session = "4d1adebe-a6fb-4ecb-8de7-3a48c16f3e17", other = "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d"
        func listed(_ pid: pid_t, _ id: String) throws {
            try #"{"pid":\#(pid),"sessionId":"\#(id)","cwd":"/Users/someone/shop","startedAt":1797816131000}"#
                .write(to: registry.appendingPathComponent("\(pid).json"), atomically: true, encoding: .utf8)
        }
        try listed(200, session)
        try listed(201, other)
        try listed(202, session)
        let table = [ProcessEntry(pid: 200, parent: 1, group: 200), ProcessEntry(pid: 201, parent: 1, group: 201),
                     ProcessEntry(pid: 300, parent: 1, group: 300)]
        func claude(own: Set<pid_t> = [], _ processes: [ProcessEntry] = table, id: String = session) -> pid_t? {
            ChatWriters.outside("claude", session: id, own: own, table: processes, registry: registry, codex: base,
                                executable: { _ in nil }, files: { _ in [] })
        }
        check(claude() == 200 && claude(id: session.uppercased()) == 200 && claude(own: [200]) == nil && claude(id: other) == 201,
              "Claude Code's registry names the program that runs a conversation, unless the program is one of the app's")
        check(claude([ProcessEntry(pid: 200, parent: 1, group: 200, zombie: true)]) == nil
              && claude([ProcessEntry(pid: 200, parent: 1, group: 200, user: getuid() + 1)]) == nil && claude([]) == nil
              && ChatWriters.outside("claude", session: "not-an-id", own: [], table: table, registry: registry) == nil,
              "A file whose program has gone (202), a process that is ending or someone else's, and a name that is no id are no one")
        let rollout = base.path + "/sessions/2026/12/21/rollout-2026-12-21T01-00-00-\(session).jsonl"
        func codex(_ path: String, files: [String]) -> pid_t? {
            ChatWriters.outside("codex", session: session, own: [], table: table, registry: registry, codex: base,
                                executable: { $0 == 300 ? path : "/bin/zsh" }, files: { $0 == 300 ? files : [rollout] })
        }
        check(codex("/opt/homebrew/lib/node_modules/@openai/codex/vendor/codex/codex", files: ["/dev/null", rollout]) == 300
              && codex("/usr/local/bin/node", files: [rollout]) == nil
              && codex("/opt/homebrew/bin/codex", files: [base.path + "/sessions/2026/12/21/rollout-2026-12-21T01-00-00-\(other).jsonl"]) == nil
              && codex("/opt/homebrew/bin/codex", files: ["/tmp/rollout-2026-12-21T01-00-00-\(session).jsonl"]) == nil,
              "Codex has the conversation open while it keeps its rollout open; another program, rollout or folder is no one")
        check(ChatWriters.outside("openclaw", session: session, own: [], table: table, registry: registry) == nil,
              "Of another harness nothing is known")
    }

    /// A conversation that another chat here runs, or a program outside the app has open, is not opened a second time:
    /// moving to the Chat view, going on in it, and resuming in a terminal all say where it runs instead.
    static func chatStateWriters() async throws {
        let (chats, _, _) = watched()
        let engines = ChatStateLog()
        chats.chatMode.engine = { chat, start in
            engines.starts.append(start)
            return FakeChatEngine(harness: chat.tool)
        }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.retire = { _ in }
        let outside = Shared<pid_t?>(nil)
        chats.outside = { _, _, _ in outside.get() }
        let session = "4d1adebe-a6fb-4ecb-8de7-3a48c16f3e17"
        let first = OpenChat.still(folder: "/p", model: "m", tool: "claude", phase: .running, title: "Cart totals")
        first.note(session: session)
        let second = OpenChat.still(folder: "/p", model: "m", tool: "claude", phase: .running)
        second.note(session: session)
        chats.add(first)
        chats.add(second)
        let here = ChatWriters.here(first)
        check(here == "This conversation runs in another chat here, “Cart totals”. Close that chat first: two programs writing one conversation lose each other's messages."
              && chats.writing(session, tool: "claude", harness: "Claude Code", for: second) == here
              && chats.writing(session, tool: "codex", harness: "Codex", for: second) == nil
              && chats.writing(session, tool: "claude", harness: "Claude Code", for: second, besides: first) == nil,
              "A chat here that runs the conversation is the other writer, of the same harness, unless it is the one being replaced")
        let moved = await second.switchToChat()
        check(moved == .refused(here) && second.surface == .terminal && second.running && engines.starts.isEmpty,
              "The second chat does not move to the Chat view, and its terminal runs on")
        outside.set(4242)
        let elsewhere = ChatWriters.elsewhere("Claude Code", pid: 4242)
        let alone = OpenChat.still(folder: "/p", model: "m", tool: "claude", phase: .running)
        alone.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d")
        chats.add(alone)
        let away = await alone.switchToChat()
        check(elsewhere == "This conversation is open in Claude Code outside \(appName), in process 4242. Quit it there first: two programs writing one conversation lose each other's messages."
              && away == .refused(elsewhere) && alone.surface == .terminal,
              "Nor does one whose conversation a program outside the app has open")
        outside.set(nil)
        // A chat from last time that rests in the Chat view: going on with it waits for the other writer to go.
        chats.restore([KeptChat(folder: "/p", harness: "claude", model: "m", session: session, surface: .chat)])
        guard let resting = chats.chats.last, let conversation = resting.conversation else {
            return check(false, "A resting chat in the Chat view")
        }
        check(await until { conversation.loaded }, "Its turns are read")
        do { try await conversation.send("Go on"); check(false, "Going on is refused") } catch {}
        check(engines.starts.isEmpty && conversation.status == .ended(error: here),
              "Going on with it is refused while the other chat runs the conversation: \(conversation.status)")
        chats.close(first)
        chats.close(second)
        check(await until { !chats.chats.contains { $0 === first || $0 === second } }, "The other chats are closed")
        try await conversation.send("Go on")
        check(await until { engines.starts.count == 1 } && engines.starts.first?.resume == session,
              "Once it has gone the conversation goes on in the Chat view")
        for chat in chats.chats { chats.close(chat) }
    }

    /// Compact in the Chat view: the harness compacts, from the popover and from the strip over the composer as the
    /// context fills; an ACP agent compacts when it offers the command. And New Chat from Summary goes on in a new chat.
    static func chatStateCompacts(_ root: URL) async throws {
        check(ChatCapabilities.standard("claude").compacts && !ChatCapabilities.standard("codex").compacts
              && ChatCapabilities.standard("pi").compacts && !ChatCapabilities.standard("gemini").compacts
              && ChatCapabilities.standard("claude").begins && ChatSurface.begins("codex") && ChatSurface.begins("pi")
              && !ChatSurface.begins("openclaw"),
              "Claude Code takes /compact as a message, as Pi's engine does /compact; Codex and the ACP agents compact with a "
              + "command their engine offers. Claude Code, Codex and Pi begin a chat in the Chat view, a harness without one does not")
        // Codex compacts once its engine offers the command, as its engine runs it.
        let threads = FakeChatEngine(harness: "codex")
        let codex = ChatSessionController(harness: "codex", folder: "/p", model: "m") { _ in threads }
        codex.begin()
        check(await until { codex.running } && !codex.compacts, "A Codex engine that offers no compact command does not compact")
        await threads.say(.commands([ChatCommand(name: "compact", description: "Summarize the conversation", kind: .engine)]))
        check(await until { codex.compacts }, "One that offers it does")
        await codex.end()
        // An ACP agent that offers /compact compacts with it.
        let agent = FakeChatEngine(harness: "qwen")
        let acp = ChatSessionController(harness: "qwen", folder: "/p", model: "m") { _ in agent }
        acp.begin()
        check(await until { acp.running } && !acp.compacts, "An ACP agent that offers no compact command does not compact")
        do { try await acp.compact(); check(false, "Compact is refused") } catch {
            check(error as? ChatEngineError == .unsupported("compact the conversation in the Chat view"), "It cannot compact in the Chat view")
        }
        await agent.say(.commands([ChatCommand(name: "compact", description: "Compact the conversation", kind: .engine)]))
        check(await until { acp.compacts }, "Once it offers /compact, it compacts")
        try await acp.compact()
        check(await until { await agent.asked.last == "send /compact" }, "with the command, as a message")
        await acp.end()

        let base = root.appendingPathComponent("compacts"), project = base.appendingPathComponent("shop")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        var setup = ChatSetup()
        setup.script = { "/usr/bin/false" }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        let store = Store(base.appendingPathComponent("settings"))
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") },
                                chats: { _ in [] }, fetch: { _, _ in result }, services: inert, setup: setup)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let engines = Shared<[FakeChatEngine]>([]), starts = ChatStateLog()
        state.terminals.chatMode.engine = { chat, start in
            let made = FakeChatEngine(harness: chat.tool)
            engines.set(engines.get() + [made])
            starts.starts.append(start)
            return made
        }
        state.catalog = result
        state.choose(project.path)
        state.pickModel(large)
        state.optionHeld = { false }
        await state.settled()
        state.setNewChats(.chat)
        await state.settled()
        state.launch("new")
        await state.settled()
        guard let chat = state.terminals.chats.last, let conversation = chat.conversation, let engine = engines.get().first else {
            return check(false, "A Claude Code chat in the Chat view")
        }
        check(await until { chat.running } && conversation.compacts && state.contextPanel(chat).compact.enabled
              && state.contextPanel(chat).note == nil, "Idle in the Chat view, Compact can be used")
        try await conversation.send("Fix the cart totals")
        await engine.say(.textDelta(id: "a1", "The totals are fixed."),
                         .plan(id: "plan-1", [ChatTodo(text: "Fix the totals", status: .done)]),
                         .turnEnded(.endTurn, usage: ChatUsage(context: 60_000, window: 131_072)))
        check(await until { conversation.status == .idle && conversation.turns.last?.stop != nil && state.chatContext[chat.id]?.total == 60_000 },
              "A turn ends at 46% of the window")
        check(!ChatContextStrip.shown(state.contextPanel(chat), putAway: nil), "Below 85% there is no strip")
        await engine.say(.usage(ChatUsage(context: 115_000, window: 131_072)))
        check(await until { state.chatContext[chat.id]?.total == 115_000 }, "The context fills up")
        let full = state.contextPanel(chat)
        check(full.crowded && full.percent == "88%" && ChatContextStrip.shown(full, putAway: nil)
              && !ChatContextStrip.shown(full, putAway: 0.86) && ChatContextStrip.shown(full, putAway: 0.82),
              "At 88% the strip shows over the composer; put away, it comes back five points further on")
        // Compact Now, as the popover's Compact: the harness compacts at once.
        check(chat.compactContext(), "Compact is asked for")
        check(await until { await engine.asked.last == "send /compact" }, "Claude Code is sent /compact")
        await engine.say(.compaction(id: "c1", ChatCompaction(automatic: false, before: 115_000, done: true)),
                         .turnEnded(.endTurn, usage: ChatUsage(context: 9_000, window: 131_072)))
        check(await until { state.chatContext[chat.id]?.total == 9_000 } && !state.contextPanel(chat).crowded,
              "After the compaction the context is what it left, and the strip goes")
        // While a turn works Compact waits.
        try await conversation.send("Check the page")
        check(await until { conversation.busy } && !chat.compactContext() && !state.contextPanel(chat).compact.enabled
              && state.contextPanel(chat).note == "Compact works when the chat is idle.", "While a turn works Compact waits")
        await engine.say(.textDelta(id: "a3", "Done."), .turnEnded(.endTurn, usage: nil))
        check(await until { !conversation.busy }, "The turn ends")

        // New Chat from Summary: a new chat in the Chat view, on the same model, with the summary in its composer.
        state.newChatFromSummary(chat)
        guard let next = state.terminals.chats.last, next !== chat, let summary = next.conversation else {
            return check(false, "A new chat goes on from the summary")
        }
        check(await until { next.running } && next.surface == .chat && next.folder == chat.folder && next.tool == "claude"
              && summary.model == large && starts.starts.count == 2 && starts.starts.last?.resume == nil
              && starts.starts.last?.named != conversation.session && state.terminals.shown === next,
              "It begins a conversation of its own in the same folder, shown")
        check(summary.draft.hasPrefix("This goes on from an earlier Claude Code conversation in this folder")
              && summary.draft.contains("1. Fix the cart totals\n2. Check the page") && summary.draft.contains("- [done] Fix the totals")
              && summary.draft.contains("> Done.") && summary.items.isEmpty,
              "Its composer holds what the first one came to, not sent: \(summary.draft)")
        check(chat.conversation === conversation && chat.running, "The first chat stays as it was")

        // Compact Now where the harness does not say what the compaction left: the count from before it is gone, with the
        // strip, until the next one (QA round 3, M9). The window stays.
        await engine.say(.usage(ChatUsage(context: 147_000, window: 131_072)))
        check(await until { state.contextPanel(chat).crowded && ChatContextStrip.shown(state.contextPanel(chat), putAway: nil) },
              "The context is over full again: \(state.contextPanel(chat).percent ?? "-")")
        check(chat.compactContext(), "Compact is asked for again")
        check(await until { await engine.asked.filter { $0 == "send /compact" }.count == 2 }, "Claude Code is sent /compact")
        await engine.say(.compaction(id: "c2", ChatCompaction(automatic: false, before: 147_000, done: true)), .turnEnded(.endTurn, usage: nil))
        check(await until { !conversation.busy && !state.contextPanel(chat).crowded } && !ChatContextStrip.shown(state.contextPanel(chat), putAway: nil)
              && conversation.usage?.context == nil && conversation.usage?.window == 131_072 && !chat.crowded
              && !state.status(of: chat).contains { $0.kind == .context && ($0.fraction != nil || $0.said != "Context 128K") },
              "After it no strip shows, and no count from before it: \(state.status(of: chat).map(\.text))")
        await engine.say(.usage(ChatUsage(context: 16_000, window: 131_072)))
        check(await until { state.status(of: chat).contains { $0.text == "16K of 128K" } } && state.contextPanel(chat).total == 16_000,
              "The next count is what the status bar and the popover say")

        // After a relaunch, a chat whose records end in a compaction: its count from before it is gone too, and with it the
        // strip, which came back at 112% (QA round 3, M9).
        let filled: [ChatEvent] = [.turnStarted(id: "t-1"), .user(id: "u-1", ChatUserMessage(text: "Fill it")), .text(id: "a-1", "Filled."),
                                   .usage(ChatUsage(context: 147_000, window: 131_072)), .turnEnded(.endTurn, usage: nil)]
        let compacted = filled + [.compaction(id: "c-1", ChatCompaction(automatic: false, before: 147_000, done: true))]
        func restored(_ events: [ChatEvent], _ session: String) async -> OpenChat? {
            let history = ChatHistory.of(events, harness: "claude", folder: project.path)
            state.terminals.chatMode.history = { _, _, _ in history }
            state.terminals.chatMode.recorded = { _, _, _ in true }
            state.revive([KeptChat(folder: project.path, harness: "claude", model: large, session: session, surface: .chat)])
            guard let back = state.terminals.chats.last, let kept = back.conversation else { return nil }
            guard await until(.seconds(5), { kept.loaded }) else { return nil }
            state.markCrowded(back)
            return back
        }
        if let full = await restored(filled, "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e51"),
           let small = await restored(compacted, "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e52") {
            check(ChatContextStrip.shown(state.contextPanel(full), putAway: nil) && full.crowded,
                  "A restored chat whose records end over full has the strip")
            check(!ChatContextStrip.shown(state.contextPanel(small), putAway: nil) && !small.crowded && small.conversation?.usage?.window == 131_072
                  && !state.status(of: small).contains { $0.kind == .context && $0.fraction != nil },
                  "One whose records end in a compaction has none: \(state.contextPanel(small).percent ?? "-")")
        } else {
            check(false, "Two chats from last time come back in the Chat view")
        }
        let bare = OpenChat.still(folder: project.path, model: large, tool: "claude", phase: .running)
        state.terminals.add(bare)
        check(state.summaryRefusal(bare) == "Only a chat in the Chat view goes on from a summary.", "A chat in its terminal does not")
        state.terminals.endAll()
        _ = await until { !state.terminals.busy }
    }

    // MARK: One program at a time

    /// A chat started again in its row starts its program only once the one that ran there has gone: both would write
    /// to the same conversation. And a terminal's program is forked while no pipe of the Chat view's is open to it.
    static func chatStateRestartWaits(_ root: URL) async throws {
        let folder = root.appendingPathComponent("restart-waits")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("stub.command")
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        // The first program takes its time to go once it is told to; the next says whether it is still there.
        try #"""
        if [ "$2" = new ]; then
          echo $$ > "$3/old"
          trap 'sleep 1; exit 0' HUP
          while :; do sleep 0.05; done
        fi
        s=$(ps -o stat= -p "$(cat "$3/old")" 2>/dev/null)
        case $s in ""|Z*) echo alone > "$3/marker.tmp" ;; *) echo "overlap $s" > "$3/marker.tmp" ;; esac
        mv "$3/marker.tmp" "$3/marker"
        while :; do sleep 0.05; done
        """#.write(to: folder.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.environment = ["HOME": folder.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        let (chats, _, _) = watched()
        let chat = chats.open(try ChatLaunch.make(mode: .new, path: folder.path, model: "m", setup: setup), mode: .new, model: "m")
        // A Chat view's pipes are being made: the terminal's fork waits until they are close-on-exec.
        final class Held: Sendable { let state = Mutex(false), over = Mutex(false) }
        let held = Held()
        Thread { ChatPipe.forking { held.state.withLock { $0 = true }; Thread.sleep(forTimeInterval: 0.3); held.over.withLock { $0 = true } } }.start()
        _ = await until { held.state.withLock { $0 } }
        chat.begin()
        check(held.over.withLock { $0 }, "A terminal's program is forked only while no pipe of a chat's is open without close-on-exec")
        check(await until { number(folder, "old") != nil && chat.running }, "A chat runs")
        let old = number(folder, "old")
        chats.restart(chat, try ChatLaunch.make(mode: .continue, path: folder.path, model: "m", setup: setup), mode: .continue, model: "m")
        // The window places the new terminal at once, and asks it to start.
        chat.begin()
        let marker = folder.appendingPathComponent("marker")
        check(await until(.seconds(8)) { FileManager.default.fileExists(atPath: marker.path) }
              && (try? String(contentsOf: marker, encoding: .utf8)) == "alone\n" && gone(old) && chat.running,
              "Started again in its row, the chat's next program begins only once the one before it has gone: \((try? String(contentsOf: marker, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "none")")
        chats.close(chat)
        _ = await until { !chats.busy }
    }

    /// A second move while the first is still ending what ran waits: it would start a program beside the one that is
    /// about to start.
    static func chatStateMoving(_ root: URL) async throws {
        let (chats, _, _) = watched()
        let log = ChatStateLog(), engine = FakeChatEngine()
        chats.chatMode.engine = { _, start in log.starts.append(start); return engine }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.retire = { _ in try? await Task.sleep(for: .milliseconds(300)) }
        chats.chatMode.resume = { _, _, _ in log.lines.append("resume") }
        let chat = OpenChat.still(folder: root.appendingPathComponent("moving").path, model: "demo-model", tool: "claude", mode: .resume,
                                  phase: .running, activity: .idle)
        chat.note(session: "3c2b1a09-8f7e-4d6c-9b5a-493827160fe2")
        chats.add(chat)
        let moving = Task { await chat.switchToChat() }
        check(await until { chat.surface == .chat && chat.moving == .chat }, "The move to the Chat view begins")
        let back = await chat.switchToTerminal()
        let moved = await moving.value
        check(back == .refused("This chat is still moving. Try again in a moment.") && moved == .switched(note: ChatSurface.prefill(chat.harness))
              && log.lines.isEmpty && chat.surface == .chat,
              "Moving back while the terminal still ends is refused, and the first move goes through: \(back) \(moved)")
        check(await until { chat.running } && log.starts.count == 1 && chat.moving == nil && chat.refusal(to: .terminal) == nil,
              "One program runs, in the Chat view, and the chat may move again")
        chats.close(chat)
        _ = await until { !chats.busy }
    }

    /// Claude Code starts at once and says which conversation it is only later, while the first message may already be
    /// at work: that turn shows as working, and Stop stops it.
    static func chatStateLateStart(_ root: URL) async throws {
        actor LateEngine: ChatEngine {
            nonisolated let harness = "claude"
            nonisolated let events: AsyncStream<ChatEvent>
            private let continuation: AsyncStream<ChatEvent>.Continuation
            private(set) var asked: [String] = []
            init() { (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self) }
            func start(_ start: ChatStart) async throws { asked.append("start") }
            func send(_ message: ChatUserMessage) async throws {
                asked.append("send")
                continuation.yield(.turnStarted(id: "late-1"))
                continuation.yield(.user(id: "late-user-1", message))
            }
            func interrupt() async {
                asked.append("interrupt")
                continuation.yield(.turnEnded(.cancelled, usage: nil))
            }
            func respond(to approval: String, with option: ChatApproval.Option) async throws {}
            func answer(_ question: String, with answers: [[String]]) async throws {}
            func setModel(_ model: String) async throws {}
            func setPermission(_ permission: ChatPermission) async throws {}
            func stop() async {
                asked.append("stop")
                continuation.yield(.ended(error: nil))
                continuation.finish()
            }
            func initialized(_ id: String) { continuation.yield(.session(id: id, model: "demo-model", permission: .ask)) }
        }
        let (chats, _, _) = watched()
        let engine = LateEngine(), id = "6f5e4d3c-2b1a-4098-8f7e-6d5c4b3a2918"
        chats.chatMode.engine = { _, _ in engine }
        chats.chatMode.history = { _, _, _ in nil }
        chats.restore([KeptChat(folder: root.appendingPathComponent("late").path, harness: "claude", model: "demo-model", session: id, surface: .chat)])
        guard let chat = chats.chats.last, let conversation = chat.conversation else { check(false, "A chat in the Chat view"); return }
        try await conversation.send("Fix the build")
        check(await until { chat.activity == .working } && chat.running && conversation.running && SidebarMood.of(chat) == .working,
              "The first turn shows as working before the program has said which conversation it is")
        chat.interrupt()
        check(await until { await engine.asked.contains("interrupt") && chat.activity == .idle }, "Stop stops it then as well")
        await engine.initialized(id)
        check(await until { chat.session == id } && chat.running, "What the program says later changes nothing of that")
        chats.close(chat)
        _ = await until { !chats.busy }
    }

    /// A message sent while the chat's program starts waits in the queue, where it shows, and goes once the program is
    /// ready. OpenCode takes a while to start: the composer emptied and the message showed nowhere, so it was sent
    /// again (QA round 3, LM5).
    static func chatStateQueuedWhileStarting() async throws {
        actor SlowEngine: ChatEngine {
            nonisolated let harness = "opencode"
            nonisolated let events: AsyncStream<ChatEvent>
            private let continuation: AsyncStream<ChatEvent>.Continuation
            private(set) var asked: [String] = []
            private var open = false
            private let fails: Bool
            init(fails: Bool = false) { self.fails = fails; (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self) }
            func go() { open = true }
            func start(_ start: ChatStart) async throws {
                asked.append("start")
                while !open { try await Task.sleep(for: .milliseconds(10)) }
                if fails { throw ChatEngineError.refused("The model's server did not answer.") }
                continuation.yield(.session(id: "ses_slow_1", model: start.model, permission: start.permission))
            }
            func send(_ message: ChatUserMessage) async throws {
                asked.append("send " + message.text)
                continuation.yield(.turnStarted(id: "slow-\(asked.count)"))
                continuation.yield(.user(id: "slow-user-\(asked.count)", message))
            }
            func interrupt() async { continuation.yield(.turnEnded(.cancelled, usage: nil)) }
            func answered() { continuation.yield(.turnEnded(.endTurn, usage: nil)) }
            func respond(to approval: String, with option: ChatApproval.Option) async throws {}
            func answer(_ question: String, with answers: [[String]]) async throws {}
            func setModel(_ model: String) async throws {}
            func setPermission(_ permission: ChatPermission) async throws {}
            func stop() async {
                continuation.yield(.ended(error: nil))
                continuation.finish()
            }
        }
        // Two messages sent while it starts go in the order sent, the second once the first one's turn has ended, as a
        // turn's queue does: OpenCode had the second, then the first pushed into its turn (QA round 4, N1). Each waits on
        // its own, and which wakes first varies, so a few rounds.
        var orders: [[String]] = []
        for _ in 0..<12 {
            let engine = SlowEngine()
            let conversation = ChatSessionController(harness: "opencode", folder: "/p", model: "m") { _ in engine }
            conversation.draft = "Hi OpenCode, what is here?"
            let first = Task { try await conversation.submit() }
            _ = await until { conversation.queued.count == 1 }
            conversation.draft = "[cmd] echo made"
            let second = Task { try await conversation.submit() }
            _ = await until { conversation.queued.count == 2 }
            await engine.go()
            try await first.value
            try await second.value
            _ = await until { conversation.turns.count == 1 }
            var order = await engine.asked
            order.append("queued " + conversation.queued.map(\.text).joined(separator: ", "))
            await engine.answered()
            _ = await until { conversation.turns.count == 2 }
            order += await engine.asked.dropFirst(2)
            orders.append(order)
            await conversation.end()
        }
        let expected = ["start", "send Hi OpenCode, what is here?", "queued [cmd] echo made", "send [cmd] echo made"]
        check(orders.allSatisfy { $0 == expected }, "Messages sent while it starts go one by one, in the order sent: \(Set(orders.map { $0.joined(separator: " | ") }))")
        // A program that could not start leaves the first message in the conversation (ChatWayTests.swift) and gives every other that waited
        // back to the composer, in order, before what is written there now: one was lost when the composer held something (code review 2).
        var drafts: Set<String> = []
        for _ in 0..<8 {
            let failing = SlowEngine(fails: true)
            let conversation = ChatSessionController(harness: "opencode", folder: "/p", model: "m") { _ in failing }
            conversation.draft = "First"
            let first = Task { try await conversation.submit() }
            _ = await until { conversation.queued.count == 1 }
            conversation.draft = "Second"
            let second = Task { try await conversation.submit() }
            _ = await until { conversation.queued.count == 2 }
            conversation.draft = "Still typing"
            await failing.go()
            _ = try? await first.value
            _ = try? await second.value
            drafts.insert((conversation.way?.failed == nil ? "" : conversation.way?.message.text ?? "") + " stays | " + conversation.draft + " | queued \(conversation.queued.count)")
            await conversation.end()
        }
        check(drafts == ["First stays | Second\n\nStill typing | queued 1"], "When the start fails, nothing that was sent is lost: \(drafts)")
        // A chat whose program never started is not kept for the next start when nothing of it would come back. It came back as an
        // empty "From last time" row (QA round 6, S7). What is typed brings it back, also where its harness never gave its conversation
        // an id: Stop puts the words of a first message there.
        func row(_ harness: String, session: String?, fails: Bool, typed: String) async -> (OpenChat, ChatSessionController) {
            let engine = SlowEngine(fails: fails)
            let conversation = ChatSessionController(harness: harness, folder: "/p", model: "m", session: session) { _ in engine }
            conversation.recorded = false
            conversation.draft = "Hi"
            let tried = Task { try await conversation.submit() }
            _ = await until { conversation.queued.count == 1 }
            await engine.go()
            _ = try? await tried.value
            if !fails { _ = await until { conversation.everStarted } } else {
                let chat = OpenChat.still(folder: "/p", model: "m", tool: harness, mode: .new, phase: .running)
                chat.enterChat(conversation, resting: true)
                check(!PickerState.unstarted(chat), "\(harness): a message that waits for a harness that didn't start keeps the chat")
                conversation.changeFailed()
            }
            conversation.draft = typed
            let chat = OpenChat.still(folder: "/p", model: "m", tool: harness, mode: .new, phase: .running)
            chat.enterChat(conversation, resting: true)
            return (chat, conversation)
        }
        let claudeID = "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e75"
        let (failed, gaveBack) = await row("opencode", session: nil, fails: true, typed: "Hi")
        let (empty, _) = await row("opencode", session: nil, fails: true, typed: " ")
        let (emptyClaude, _) = await row("claude", session: claudeID, fails: true, typed: " ")
        let (typedClaude, _) = await row("claude", session: claudeID, fails: true, typed: "Hi")
        let (started, ran) = await row("opencode", session: nil, fails: false, typed: "")
        check(!gaveBack.everStarted && !PickerState.unstarted(failed) && PickerState.unstarted(empty) && PickerState.unstarted(emptyClaude) && !PickerState.unstarted(typedClaude)
              && ran.everStarted && !PickerState.unstarted(started),
              "A chat that never started is kept only with something that comes back with it; one that started is kept as before")
        for chat in [failed, empty, emptyClaude, typedClaude, started] { await chat.conversation?.end() }
        let engine = SlowEngine()
        let conversation = ChatSessionController(harness: "opencode", folder: "/p", model: "m") { _ in engine }
        conversation.draft = "Fix the cart"
        let sending = Task { try await conversation.submit() }
        check(await until { conversation.queued.map(\.text) == ["Fix the cart"] } && conversation.draft.isEmpty
              && ChatQueuedRow.starting(1, harness: "OpenCode") == "1 queued · sent when OpenCode has started",
              "While its program starts, a message sent waits in the queue, where it shows: \(conversation.queued.map(\.text))")
        conversation.draft = "Never mind"
        let second = Task { try await conversation.submit() }
        check(await until { conversation.queued.count == 2 }, "And so does the next one")
        if let id = conversation.queued.last?.id { conversation.unqueue(id) }
        await engine.go()
        try await sending.value
        try await second.value
        check(await until { conversation.turns.count == 1 } && conversation.queued.isEmpty,
              "Once it has started, the message goes")
        let asked = await engine.asked
        check(asked == ["start", "send Fix the cart"], "Once, and a message taken out of the queue meanwhile does not go: \(asked)")
        await conversation.end()
    }

    /// Continue on a project page goes on with the folder's last chat. Claude Code's own `--continue` takes only a chat
    /// begun in its terminal: a folder whose only chat was in the Chat view left a row "Continued chat · Stopped (exit
    /// code 1)" (QA round 4, N9).
    static func chatStateContinue(_ root: URL) async throws {
        let base = root.appendingPathComponent("continues"), project = base.appendingPathComponent("coffee-store")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        var setup = ChatSetup()
        setup.script = { "/usr/bin/true" }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        let listed = Shared<[Chat]>([]), held = Shared(false)
        let store = Store(base.appendingPathComponent("settings"))
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        // Chats at work on one engine have it asked whether it is (`ChatTurns`): it says nothing.
        var services = inert
        services.activity = { _ in nil }
        // Claude Code's list, which a check holds back to see what the page shows while it is read.
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in
            let limit = Date().addingTimeInterval(10)
            while held.get(), Date() < limit { usleep(5_000) }
            return listed.get()
        }, fetch: { _, _ in result }, services: services, setup: setup)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.terminals.chatMode.engine = { chat, _ in FakeChatEngine(harness: chat.tool) }
        state.catalog = result
        state.choose(project.path)
        state.pickModel(large)
        state.optionHeld = { false }
        await state.settled()

        state.continueLast()
        await state.settled()
        check(state.terminals.chats.isEmpty && state.notice == "There is no earlier Claude Code chat in this folder to continue.",
              "With no chat of Claude Code's own in the folder, Continue says so and leaves no row that failed: \(state.notice)")
        state.notice = ""

        listed.set([Chat(id: "0b6f3d2e-8a41-4c5e-9f7a-2d1c3b4a5e60", title: "Fix the cart", time: Date(timeIntervalSinceNow: -3600))])
        state.continueLast()
        await state.settled()
        let continued = state.terminals.chats.first
        check(state.terminals.chats.count == 1 && continued?.mode == .continue && continued?.subtitle == "Fix the cart" && state.notice.isEmpty,
              "With one, its own way goes on with it, under its name until Claude Code names the chat: \(continued?.subtitle ?? "none")")

        // The Chat view's own chat, from last time: Continue opens it, and nothing else starts.
        let session = "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e70"
        let brewed: [ChatEvent] = [.turnStarted(id: "t-1"), .user(id: "u-1", ChatUserMessage(text: "Brew the coffee\nStrong")),
                                   .text(id: "a-1", "Brewed."), .turnEnded(.endTurn, usage: nil)]
        state.terminals.chatMode.history = { _, _, _ in ChatHistory.of(brewed, harness: "claude", folder: project.path) }
        state.terminals.chatMode.recorded = { _, _, _ in true }
        state.revive([KeptChat(folder: project.path, harness: "claude", model: large, session: session, surface: .chat)])
        let kept = state.terminals.chats.last
        if let continued { state.show(continued) }
        check(kept?.surface == .chat && state.knownLast(in: project.path, harness: Harness.named("claude")) === kept
              && state.knownLast(in: project.path, harness: Harness.named("codex")) == nil,
              "The window knows the folder's last Claude Code chat, by its conversation; the one its terminal continued has none")
        let count = state.terminals.chats.count
        state.continueLast()
        await state.settled()
        check(state.terminals.shown === kept && state.terminals.chats.count == count && state.notice.isEmpty,
              "Continue shows the Chat view's chat that the window has, rather than start Claude Code's own continue")

        // The app keeps its own record of the Chat view's conversations, which Claude Code's list leaves out (`-p`), and
        // Codex's (its app-server's threads): closed, one is still among the folder's chats and goes on with Continue.
        _ = await until { kept?.conversation?.loaded == true }
        state.noteViewChats()
        await state.settled()
        let noted = state.viewChatRecord().first
        check(noted?.folder == project.path && noted?.harness == "claude" && noted?.session == session && noted?.title == "Brew the coffee",
              "A Chat-view chat that has had a message is in the app's record, called by its first line: \(noted?.title ?? "none")")
        check(store.viewChats() == state.viewChatRecord(), "The record is in the settings folder as the app has it: \(store.viewChats())")
        check(noted?.model == large, "And the model it ran on")
        if let kept { state.terminals.close(kept) }
        _ = await until { !state.terminals.chats.contains { $0 === kept } }
        state.stillThere = { _ in .there }
        state.loadChats()
        _ = await until { state.chats.contains(where: \.inView) }
        let listedNow = state.chats.map { "\($0.title)\($0.inView ? " (Chat view)" : "")" }
        check(listedNow == ["Brew the coffee (Chat view)", "Fix the cart"], "The project's list has it, beside Claude Code's own: \(listedNow)")
        let before = state.terminals.chats.count
        state.pickModel(medium)
        await state.settled()
        state.continueLast()
        await state.settled()
        let reopened = state.terminals.chats.last
        check(state.terminals.chats.count == before + 1 && reopened?.surface == .chat && reopened?.conversationID == session
              && state.terminals.shown === reopened && reopened?.subtitle == "Brew the coffee" && state.notice.isEmpty,
              "Continue opens it in the Chat view again, with nothing of Claude Code's own continue: \(reopened?.subtitle ?? "none")")
        check(reopened?.model == large && state.chosen?.id == medium,
              "On the model it ran on, not the one chosen now (code review 2): \(reopened?.model ?? "none")")
        _ = await until { reopened?.conversation?.loaded == true }
        check(reopened?.conversation?.turns.count == 1, "Its turns are read from Claude Code's records")
        if let entry = state.chats.first(where: \.inView) { state.resume(entry) }
        check(state.terminals.chats.count == before + 1 && state.terminals.shown === reopened, "From the list, the one open already is shown")

        // A harness that lists it too has it once, as the Chat view's. And one its harness has no more is forgotten.
        listed.set([Chat(id: session, title: "Brew the coffee", time: Date()), Chat(id: "0b6f3d2e-8a41-4c5e-9f7a-2d1c3b4a5e60", title: "Fix the cart", time: .distantPast)])
        state.loadChats()
        check(await until { state.chats.count == 2 && state.chats.first?.inView == true && state.chats.filter({ $0.id == session }).count == 1 },
              "Listed by its harness too, it is listed once, as the Chat view's")
        check(state.chats.allSatisfy { $0.time < Date() }, "No time in the list is later than now, as its harness's file may have (QA round 5, R10)")
        // Forgotten only when its harness's records say it is not there, and never while its chat is open (code review 2).
        state.forget(state.viewChatRecord())
        state.noteViewChats()
        check(state.viewChatRecord().map(\.session) == [session], "A chat forgotten while it is open is noted again")
        listed.set([])
        state.stillThere = { _ in .gone }
        state.loadChats()
        check(await until { state.chats.count == 1 && state.chats.first?.inView == true } && state.viewChatRecord().count == 1,
              "While its chat is open, a conversation its harness has no more stays")
        if let reopened { state.terminals.close(reopened) }
        _ = await until { !state.terminals.chats.contains { $0 === reopened } }
        state.stillThere = { _ in .unknown }
        listed.set([Chat(id: "0b6f3d2e-8a41-4c5e-9f7a-2d1c3b4a5e60", title: "Fix the cart", time: .distantPast)])
        state.loadChats()
        check(await until { state.chats.count == 2 } && state.viewChatRecord().count == 1,
              "One whose records could not be read stays, open or not")
        state.stillThere = { _ in .gone }
        listed.set([])
        held.set(true)
        state.loadChats()
        let early = await until { !state.chats.contains(where: \.inView) }
        let shownEarly = state.chats.map(\.title)
        held.set(false)
        check(early && shownEarly == ["Fix the cart"],
              "The page drops it before the harnesses' lists are read again, not one visit later (QA round 5, R9): \(shownEarly)")
        check(await until { state.chats.isEmpty && state.viewChatRecord().isEmpty }, "Closed, one its harness has no more leaves the record")
        let moment = Date()
        let times = PickerState.past([Chat(id: "a", title: "a", time: moment.addingTimeInterval(0.4)), Chat(id: "b", title: "b", time: moment),
                                      Chat(id: "c", title: "c", time: moment.addingTimeInterval(-60))], now: moment)
        check(times.map(\.id) == ["a", "b", "c"] && times.prefix(2).allSatisfy { $0.time <= moment.addingTimeInterval(-1) }
              && times[2].time == moment.addingTimeInterval(-60),
              "A time ahead of the clock reads as a moment ago, not \"in 0s\", and the list keeps its order (QA round 5, R10)")
        await state.settled()
        check(store.viewChats().isEmpty, "And its file")

        // A chat from last time left in Never Ask comes back in it, and says so once.
        state.revive([KeptChat(folder: project.path, harness: "claude", model: large, session: "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e71",
                                          surface: .chat, mode: ChatPermission.bypass.rawValue)])
        let daring = state.terminals.chats.last?.conversation
        check(await until { daring?.loaded == true && daring?.notice != nil } && daring?.permissionMode.title == ChatPermissionMode.neverAsk
              && daring?.notice == ChatPermissionMode.stillNeverAsk, "A chat kept in Never Ask comes back in it, and says so: \(daring?.notice ?? "nothing")")

        // A chat from last time kept for its draft alone: Mistral Vibe keeps no conversation before the first message, and
        // refuses to go on with one ("Session not found"). The next message begins one. Where something was said, or it
        // can't be told, the chat goes on as before.
        let begun = Shared<[String?]>([]), make = state.terminals.chatMode.engine, turns = state.terminals.turns.on
        // These chats have nothing to do with each other: none waits for another's turn.
        state.terminals.turns.on = { _ in false }
        state.terminals.chatMode.engine = { chat, start in begun.set(begun.get() + [start.resume]); return FakeChatEngine(harness: chat.tool) }
        func sent(_ harness: String, _ session: String, _ there: ViewChatPresence) async -> (chat: ChatSessionController?, held: String?) {
            state.stillThere = { _ in there }
            let left = ChatSessionController(harness: harness, folder: project.path, model: large, session: session) { _ in FakeChatEngine(harness: harness) }
            left.draft = "Not sent yet"
            state.revive([KeptChat(folder: project.path, harness: harness, model: large, session: session, surface: .chat,
                                              composer: KeptComposer(left))])
            let chat = state.terminals.chats.last?.conversation
            _ = await until { chat?.loaded == true }
            let held = chat?.draft
            try? await chat?.enter()
            _ = await until { chat?.turns.isEmpty == false }
            // Its turn would hold the engine's line, and the next chat would wait for it (`ChatTurns`).
            await chat?.end()
            return (chat, held)
        }
        let first = await sent("vibe", "7e6f1860-f0fe-4d6e-91ea-1822725548e1", .gone), folderless = await sent("vibe", "7e6f1860-f0fe-4d6e-91ea-1822725548e2", .unknown)
        check(first.held == "Not sent yet" && folderless.held == "Not sent yet" && first.chat?.draft == "" && begun.get() == [nil, nil],
              "A chat kept for its draft alone opens with it, and its message begins a conversation: \(first.held ?? "-") \(begun.get())")
        let known = "7e6f1860-f0fe-4d6e-91ea-1822725548e3", untold = await sent("copilot", known, .unknown)
        state.noteViewChats()
        if let open = state.terminals.chats.first(where: { $0.conversation === untold.chat }) { state.terminals.close(open) }
        _ = await until { !state.terminals.chats.contains { $0.conversation === untold.chat } }
        _ = await sent("copilot", known, .gone)
        check(begun.get() == [nil, nil, known, known], "One that can't be told of, or that something was said in, goes on with its own: \(begun.get())")
        // An ended chat is closed at once, but not with words in its composer that weren't sent: nothing keeps those.
        state.stillThere = { _ in .there }
        let writing = ChatSessionController(harness: "claude", folder: project.path, model: large, session: "7e6f1860-f0fe-4d6e-91ea-1822725548e4") { _ in FakeChatEngine(harness: "claude") }
        writing.draft = "Half a thought"
        state.revive([KeptChat(folder: project.path, harness: "claude", model: large, session: "7e6f1860-f0fe-4d6e-91ea-1822725548e4", surface: .chat, composer: KeptComposer(writing))])
        if let holding = state.terminals.chats.last {
            func open() -> Bool { state.terminals.chats.contains { $0 === holding } }
            _ = await until { holding.conversation?.loaded == true && holding.conversation?.draft == "Half a thought" }
            state.requestClose(holding)
            check(holding.over && open() && state.closeRequest == holding.id, "Closing an ended chat with words that weren't sent asks first")
            state.cancelClose()
            check(open() && holding.conversation?.draft == "Half a thought", "After Cancel they stand there as before")
            holding.conversation?.draft = " \n"
            state.requestClose(holding)
            check(!open() && state.closeRequest == nil, "Without any it closes at once, as ever")
        } else { check(false, "A chat with words that weren't sent") }
        let asked = Harness.named("claude"), plain = CloseConfirmation.words(asked, folder: project.path)
        check(CloseConfirmation.words(asked, folder: project.path, over: true, unsent: true) == CloseConfirmation.unsent
              && CloseConfirmation.words(asked, folder: project.path, over: false, unsent: true) == plain + " " + CloseConfirmation.unsent
              && CloseConfirmation.words(asked, folder: project.path, over: false, unsent: false) == plain, "The question says what goes, of a chat that runs too")
        state.terminals.chatMode.engine = make
        state.terminals.turns.on = turns

        // What each harness's records say of a conversation: there, not there, or not to be told.
        let homes = base.appendingPathComponent("homes")
        var places = ViewChatPresence.Places()
        places.claude = homes.appendingPathComponent("claude/projects")
        places.codex = homes.appendingPathComponent("codex")
        places.acp.opencode = homes.appendingPathComponent("opencode.db")
        places.acp.copilot = homes.appendingPathComponent("copilot/session-state")
        places.acp.vibe = homes.appendingPathComponent("vibe/logs/session")
        let id = "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e72"
        func presence(_ harness: String, _ session: String = id) -> ViewChatPresence {
            ViewChatPresence.of(ViewChat(folder: project.path, harness: harness, session: session, title: "x", time: Date()), places: places)
        }
        check(presence("claude") == .unknown && presence("codex") == .unknown && presence("opencode") == .unknown && presence("copilot") == .unknown,
              "Without the harness's folder or database, nothing can be told")
        let claudeFolder = places.claude.appendingPathComponent(Sessions.folderName(project.path))
        try FileManager.default.createDirectory(at: claudeFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: places.codex.appendingPathComponent("sessions/2026/12/21"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: places.acp.copilot.appendingPathComponent(id), withIntermediateDirectories: true)
        let opencode = database(places.acp.opencode, ["CREATE TABLE session (id TEXT PRIMARY KEY, title TEXT)", "INSERT INTO session VALUES ('ses_other', 'x')"])
        sqlite3_close(opencode)
        check(presence("claude") == .gone && presence("codex") == .gone && presence("opencode", "ses_mine") == .gone && presence("copilot", UUID().uuidString) == .gone,
              "Where the harness keeps the others, its records say this one is not there")
        try Data("{}\n".utf8).write(to: claudeFolder.appendingPathComponent(id + ".jsonl"))
        try Data("{}\n".utf8).write(to: places.codex.appendingPathComponent("sessions/2026/12/21/rollout-2026-12-21T10-00-00-\(id).jsonl"))
        check(presence("claude") == .there && presence("codex") == .there && presence("opencode", "ses_other") == .there && presence("copilot") == .there,
              "And there it is")
        let vibeFolder = places.acp.vibe.appendingPathComponent("unified/" + id)
        let without = presence("vibe")
        try FileManager.default.createDirectory(at: vibeFolder, withIntermediateDirectories: true)
        let unsaved = presence("vibe")
        try Data("{}".utf8).write(to: vibeFolder.appendingPathComponent("CURRENT"))
        check(without == .unknown && unsaved == .gone && presence("vibe") == .there, "Mistral Vibe's folder without its CURRENT file was never saved")

        // A project opened by a path with a link in it: its harness names the record's place after where the link leads. With that disk
        // away the place isn't known, and what isn't found isn't gone: a chat's place in the list, its name and its pin hang on that word.
        let disk = homes.appendingPathComponent("disk"), pulled = homes.appendingPathComponent("pulled"), files = FileManager.default
        try files.createDirectory(at: disk.appendingPathComponent("shop"), withIntermediateDirectories: true)
        try files.createSymbolicLink(at: homes.appendingPathComponent("code"), withDestinationURL: disk)
        let linked = homes.path + "/code/shop", real = ClaudeKeeping.real(linked) ?? ""
        let pi = homes.appendingPathComponent("pi"), omp = homes.appendingPathComponent("omp")
        (places.pi, places.acp.omp) = (pi, omp)
        let written = [places.claude.appendingPathComponent(Sessions.folderName(real) + "/" + id + ".jsonl"),
                       pi.appendingPathComponent(PiStore.pi.folderName(real) + "/2026-12-28T10-00-00-000Z_" + id + ".jsonl"),
                       omp.appendingPathComponent(PiStore.omp.folderName(real) + "/2026-12-28T10-00-00-000Z_" + id + ".jsonl")]
        for file in written {
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("{}\n".utf8).write(to: file)
        }
        func told() -> [ViewChatPresence] { ["claude", "pi", "omp"].map { ViewChatPresence.of(ViewChat(folder: linked, harness: $0, session: id, title: "x", time: Date()), places: places) } }
        check(real != linked && told() == [.there, .there, .there], "The chats of a project opened by a link are found where the link leads: \(told())")
        try files.moveItem(at: disk, to: pulled)
        check(told() == [.unknown, .unknown, .unknown], "With its disk away none of them is called gone: \(told())")
        try files.moveItem(at: pulled, to: disk)
        for file in written { try files.removeItem(at: file) }
        check(told() == [.gone, .gone, .gone], "With the disk there one that was deleted is: \(told())")
        // Claude Code takes a project's folder away with the last chat in it (2.1.353, tried).
        for file in written { try files.removeItem(at: file.deletingLastPathComponent()) }
        check(told() == [.gone, .gone, .gone], "Also when its folder went with it: \(told())")

        let unreadable = database(places.acp.opencode.deletingLastPathComponent().appendingPathComponent("other.db"), ["CREATE TABLE notes (body TEXT)"])
        sqlite3_close(unreadable)
        places.acp.opencode = places.acp.opencode.deletingLastPathComponent().appendingPathComponent("other.db")
        check(presence("opencode", "ses_mine") == .unknown && presence("openclaw") == .unknown,
              "A database in another form, and a harness whose records are not read, cannot tell")

        // Titles with a joiner, a tab or a direction mark: cleaned, and the chat kept (code review 2).
        check(printableTitle("Fix 👩‍💻 login") && printableTitle("می\u{200C}خواهم") && !printableTitle("Fix\tit") && !printableTitle("a\u{202E}b")
              && !printable("Fix 👩‍💻 login") && !printable("می\u{200C}خواهم"),
              "In a title joiners are text, a tab and a direction override are not; a folder, branch or model keeps the stricter check")
        let joined = KeptChat(folder: project.path, harness: "claude", model: large, session: id, title: "Fix 👩‍💻 login")
        let tabbed = KeptChat(folder: project.path, harness: "claude", model: large, session: id, title: "Fix\tthe\u{200F} cart")
        check(joined.sound && !tabbed.sound && tabbed.mended.sound && tabbed.mended.title == "Fix the cart" && tabbed.mended.session == id,
              "A title with a joiner is kept as it is; one with a tab or a mark is cleaned, and the chat kept: \(tabbed.mended.title ?? "none")")
        let typed = ChatHistory.of([.turnStarted(id: "t"), .user(id: "u", ChatUserMessage(text: "\u{200F}Fix\tthe cart 👩‍💻\nmore")), .turnEnded(.endTurn, usage: nil)],
                                   harness: "claude", folder: project.path)
        check(PickerState.prompt(typed.turns) == "Fix the cart 👩‍💻", "A first line read as a title is cleaned too: \(PickerState.prompt(typed.turns) ?? "none")")
        let keptStore = Store(base.appendingPathComponent("kept-titles"))
        try FileManager.default.createDirectory(at: keptStore.dir, withIntermediateDirectories: true)
        try Data(#"[{"folder":"\#(project.path)","harness":"claude","model":"m","session":"\#(id)","title":"Fix\tit"}]"#.utf8).write(to: keptStore.file(Store.chats))
        try Data(#"[{"folder":"\#(project.path)","harness":"claude","session":"\#(id)","title":"Brew\tit","time":"2026-12-21T10:00:00Z"}]"#.utf8)
            .write(to: keptStore.file(Store.viewChats))
        check(keptStore.openChats().map { $0.title ?? "" } == ["Fix it"] && keptStore.viewChats().map(\.title) == ["Brew it"],
              "Read back, a title the app could not have written is cleaned, not the chat dropped")

        // The record itself: only what the app could have written, the newest few hundred, and a file it cannot read is put aside.
        let records = Store(base.appendingPathComponent("records"))
        let many = (0 ..< Store.mostViewChats + 5).map { ViewChat(folder: "/p", harness: "codex", session: "019a-\($0)", title: "Chat \($0)", time: Date(timeIntervalSince1970: Double($0))) }
        try records.record(viewChats: many)
        let back = records.viewChats()
        check(back.count == Store.mostViewChats && back.first?.title == "Chat \(Store.mostViewChats + 4)" && back.last?.title == "Chat 5",
              "The newest \(Store.mostViewChats) are kept")
        check((try? records.record(viewChats: [ViewChat(folder: "/p", harness: "claude", session: "--resume", title: "x", time: Date())])) == nil
              && !ViewChat(folder: "/p", harness: "openclaw", session: "s1", title: "x", time: Date()).sound
              && !ViewChat(folder: "p", harness: "claude", session: "s1", title: "x", time: Date()).sound,
              "One the app could not have written is not written")
        try Data("not json".utf8).write(to: records.file(Store.viewChats))
        check(records.viewChats().isEmpty && FileManager.default.fileExists(atPath: records.file(Store.viewChatsUnread).path)
              && !FileManager.default.fileExists(atPath: records.file(Store.viewChats).path),
              "A record that cannot be read is put aside, not written over")
        state.terminals.endAll()
        _ = await until { !state.terminals.busy }
    }

    /// Codex says the past turns of a conversation as it goes on with it. What it says just after its start returned is
    /// heard out before the message goes, and is no news of this run's.
    static func chatStateReplay(_ root: URL) async throws {
        actor ReplayingEngine: ChatEngine {
            nonisolated let harness = "codex"
            nonisolated let events: AsyncStream<ChatEvent>
            private let continuation: AsyncStream<ChatEvent>.Continuation
            init() { (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self) }
            func start(_ start: ChatStart) async throws {
                // The app-server takes a while to answer, and its past turns come just after.
                continuation.yield(.session(id: start.resume, model: start.model, permission: start.permission))
                try await Task.sleep(for: .milliseconds(120))
                let continuation = continuation
                Task {
                    try? await Task.sleep(for: .milliseconds(15))
                    continuation.yield(.turnStarted(id: "old-turn"))
                    continuation.yield(.user(id: "old-user", ChatUserMessage(text: "Earlier")))
                    continuation.yield(.usage(ChatUsage(input: 500, cachedInput: 0, output: 20, context: 520, window: 32768)))
                    continuation.yield(.turnEnded(.endTurn, usage: nil))
                }
            }
            func send(_ message: ChatUserMessage) async throws {
                continuation.yield(.turnStarted(id: "new-turn"))
                continuation.yield(.user(id: "new-user", message))
            }
            func interrupt() async {}
            func respond(to approval: String, with option: ChatApproval.Option) async throws {}
            func answer(_ question: String, with answers: [[String]]) async throws {}
            func setModel(_ model: String) async throws {}
            func setPermission(_ permission: ChatPermission) async throws {}
            func stop() async {
                continuation.yield(.ended(error: nil))
                continuation.finish()
            }
        }
        let engine = ReplayingEngine()
        let controller = ChatSessionController(harness: "codex", folder: root.path, model: "m", session: "019a0000-0000-7000-8000-000000000001") { _ in engine }
        var heard: [ChatSessionController.Update] = []
        controller.heard = { heard.append($0) }
        try await controller.send("Go on")
        check(await until { controller.turns.map(\.id) == ["old-turn", "new-turn"] }
              && !heard.contains { if case .report = $0 { true } else { false } }
              && !heard.contains { if case .activity(let activity, _) = $0 { activity != .working } else { false } },
              "The past turns come before the new one and tell nothing: \(heard)")
        await controller.end()
    }

    /// A program started again counts its own ids from the start. Each item of the chat still has an id of its own,
    /// and the running program's keep the ones it is answered by.
    static func chatStateJoined(_ root: URL) async throws {
        let note = ChatNote(level: .info, text: "Noted")
        let before = [ChatTurn(id: "turn-1", items: [ChatItem(id: "user-1", content: .user(ChatUserMessage(text: "a"))),
                                                     ChatItem(id: "call-1", content: .notice(note)),
                                                     ChatItem(id: "inner", content: .notice(note), parent: "call-1")])]
        let next = [ChatTurn(id: "turn-1", items: [ChatItem(id: "user-1", content: .user(ChatUserMessage(text: "b"))),
                                                   ChatItem(id: "call-1", content: .notice(note))])]
        let all = ChatSessionController.joined(before, next), ids = all.flatMap(\.items).map(\.id)
        check(Set(ids).count == ids.count && all.map(\.id) == ["turn-1", "turn-1-2"] && all[1].items.map(\.id) == ["user-1", "call-1"]
              && all[0].items.map(\.id) == ["user-1-2", "call-1-2", "inner"] && all[0].items[2].parent == "call-1-2",
              "An earlier item whose id comes again is renamed, with what it is the parent of: \(ids)")

        let first = FakeChatEngine(), second = FakeChatEngine()
        var engines = [first, second]
        let controller = ChatSessionController(harness: "claude", folder: root.path, model: "m", session: "2a1b0c9d-8e7f-4a6b-9c5d-4e3f2a1b0c9d") { _ in
            engines.removeFirst()
        }
        try await controller.send("One")
        await first.say(.notice(id: nil, note), .approval(id: "ask-1", ChatApproval(tool: nil, kind: .execute, summary: "Run it")))
        check(await until { controller.pendingApproval?.id == "ask-1" }, "The first run asks")
        await first.say(.approvalResolved(id: "ask-1", .chosen(.once)), .turnEnded(.endTurn, usage: nil))
        await controller.end()
        try await controller.send("Two")
        await second.say(.notice(id: nil, note), .approval(id: "ask-1", ChatApproval(tool: nil, kind: .execute, summary: "Run it again")))
        check(await until { controller.pendingApproval?.id == "ask-1" }, "The second run asks, by the same id")
        let shown = controller.items.map(\.id)
        check(Set(shown).count == shown.count && controller.transcript.turns.last?.items.map(\.id) == ["user-1", "note-1", "ask-1"],
              "Every item of the chat has an id of its own, and the running program's keep theirs: \(shown)")
        try await controller.approve("ask-1")
        check(await until { await second.asked.last == "respond ask-1 once" }, "Its approval goes to the program by its own id")
        await controller.end()
    }

    /// A chat from last time whose harness keeps no records the app reads, as an ACP agent: its turns come only from its
    /// program, which says them again as it goes on with the conversation. Shown, it begins quietly: nothing is sent.
    static func chatStateWakes() async throws {
        let (chats, notices, _) = watched()
        let log = ChatStateLog(), engine = FakeChatEngine(harness: "qwen")
        chats.chatMode.engine = { _, start in
            log.starts.append(start)
            return engine
        }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.recorded = { _, _, _ in true }
        chats.chatMode.retire = { _ in }
        let outside = Shared<pid_t?>(nil)
        chats.outside = { _, _, _ in outside.get() }
        let id = "qwen-session-1"
        chats.restore([KeptChat(folder: "/p", harness: "qwen", model: "m", session: id, surface: .chat)])
        guard let chat = chats.chats.last, let conversation = chat.conversation else { return check(false, "An ACP chat comes back in the Chat view") }
        check(await until { conversation.loaded } && conversation.asleep && conversation.turns.isEmpty && log.starts.isEmpty && chat.dormant,
              "Its turns are in no records the app reads, and nothing runs before it is shown")
        chat.wakeInChat()
        check(await until { conversation.running } && log.starts.map(\.resume) == [id] && !chat.dormant && !conversation.asleep,
              "Shown, its program begins on the conversation, by its id")
        // What session/load says again.
        await engine.say(.turnStarted(id: "old-turn"), .user(id: "old-user", ChatUserMessage(text: "Why does the build fail?")),
                         .text(id: "old-reply", "The test target misses a file."), .turnEnded(.endTurn, usage: nil))
        check(await until { conversation.turns.map(\.id) == ["old-turn"] && conversation.turns.first?.stop == .endTurn },
              "The turns it says again show: \(conversation.turns.map(\.id)) \(conversation.turns.map { $0.stop.map { "\($0)" } ?? "-" }) \(conversation.status)")
        chat.wakeInChat()
        try? await Task.sleep(for: .milliseconds(30))
        check(await engine.asked == ["start m"] && log.starts.count == 1 && notices().isEmpty && chat.activity == nil,
              "Nothing is sent, nothing starts twice, and the turns it said again tell nobody anything")
        try await conversation.send("Fix it")
        check(await until { await engine.asked == ["start m", "send Fix it"] } && conversation.turns.count == 2,
              "The next message goes to the program that runs")
        // Not while another program has the conversation open.
        outside.set(4242)
        chats.restore([KeptChat(folder: "/p", harness: "qwen", model: "m", session: "qwen-session-2", surface: .chat)])
        guard let held = chats.chats.last, held !== chat, let other = held.conversation else { return check(false, "A second ACP chat comes back") }
        _ = await until { other.loaded }
        held.wakeInChat()
        try? await Task.sleep(for: .milliseconds(30))
        check(other.asleep && log.starts.count == 1 && other.notice == ChatWriters.elsewhere(held.harness.name, pid: 4242),
              "One whose conversation another program has open stays as it is, and says where that program is")
        outside.set(nil)
        // A harness whose records the app reads shows them instead, and one never written down has nothing to say again.
        chats.chatMode.recorded = { harness, _, _ in harness != "claude" }
        chats.restore([KeptChat(folder: "/p", harness: "claude", model: "m", session: "4d1adebe-a6fb-4ecb-8de7-3a48c16f3e17", surface: .chat)])
        guard let claude = chats.chats.last?.conversation else { return check(false, "A Claude Code chat comes back") }
        _ = await until { claude.loaded }
        let history = ChatHistory(turns: [ChatTurn(id: "u-1", items: [], stop: .endTurn)])
        chats.chatMode.history = { _, _, _ in history }
        chats.restore([KeptChat(folder: "/p", harness: "codex", model: "m", session: "019a0000-0000-7000-8000-000000000009", surface: .chat)])
        guard let codex = chats.chats.last?.conversation else { return check(false, "A Codex chat comes back") }
        _ = await until { codex.loaded }
        check(!claude.asleep && !codex.asleep && codex.turns.map(\.id) == ["u-1"],
              "A conversation not written down, and one whose records show its turns, wait for a message as before")
        for chat in chats.chats { chats.close(chat) }
        _ = await until { !chats.busy }
    }

    /// A program that opens the conversation after the chat did, in another chat here or outside the app: the next
    /// message does not go, and the chat says why. Messages that waited for the turn's end go back to the composer.
    static func chatStateLateWriter() async throws {
        let (chats, _, _) = watched()
        let engine = FakeChatEngine()
        chats.chatMode.engine = { _, _ in engine }
        chats.chatMode.history = { _, _, _ in nil }
        chats.chatMode.recorded = { _, _, _ in true }
        chats.chatMode.retire = { _ in }
        let outside = Shared<pid_t?>(nil)
        chats.outside = { _, _, _ in outside.get() }
        let session = "6b0c1d2e-3f4a-4b5c-8d6e-7f8091a2b3c4"
        chats.restore([KeptChat(folder: "/p", harness: "claude", model: "m", session: session, surface: .chat)])
        guard let chat = chats.chats.last, let conversation = chat.conversation else { return check(false, "A chat in the Chat view") }
        _ = await until { conversation.loaded }
        try await conversation.send("First")
        check(await until { await engine.asked == ["start m", "send First"] }, "A message goes while nobody else writes")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await until { conversation.status == .idle }
        // Claude Code is started on the conversation in a terminal outside the app.
        outside.set(4242)
        let elsewhere = ChatWriters.elsewhere("Claude Code", pid: 4242)
        do {
            try await conversation.send("Second")
            check(false, "A message does not go while another program has the conversation open")
        } catch {
            check(error as? ChatEngineError == .refused(elsewhere) && conversation.running, "It is refused with where that program is, and the chat runs on")
        }
        check(await engine.asked == ["start m", "send First"], "Nothing went to the program")
        outside.set(nil)
        // Another chat here goes on with it in its terminal.
        let other = OpenChat.still(folder: "/p", model: "m", tool: "claude", phase: .running, title: "Same thing")
        other.note(session: session)
        chats.add(other)
        do { try await conversation.send("Third"); check(false, "Nor while another chat here runs it") } catch {
            check(error as? ChatEngineError == .refused(ChatWriters.here(other)), "That chat is named")
        }
        chats.close(other)
        _ = await until { !chats.chats.contains { $0 === other } }
        try await conversation.send("Fourth")
        check(await until { await engine.asked.last == "send Fourth" }, "Once it has gone, the messages go again")
        // A message that waited for the turn to end goes back to the composer, with why.
        conversation.draft = "Queued"
        conversation.queue()
        outside.set(4242)
        await engine.say(.turnEnded(.endTurn, usage: nil))
        let back = await until { conversation.queued.isEmpty && conversation.draft == "Queued" }
        let sentQueued = await engine.asked.contains("send Queued")
        check(back && conversation.notice == elsewhere && !sentQueued,
              "A queued message goes back to the composer, and the chat says why")
        outside.set(nil)
        for chat in chats.chats { chats.close(chat) }
        _ = await until { !chats.busy }
    }

    /// Whether a folder is asked about before a harness starts in it in the Chat view, as each harness's own record and
    /// the app's say (see ChatFolderTrust.swift), in homes and folders of the check's own.
    static func chatStateFolderRecords(_ root: URL) throws {
        let base = root.appendingPathComponent("folder-trust", isDirectory: true)
        func make(_ path: String, _ text: String? = nil) throws -> String {
            let url = base.appendingPathComponent(path)
            if let text {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: url, atomically: true, encoding: .utf8)
            } else {
                try fm.createDirectory(at: url, withIntermediateDirectories: true)
            }
            return url.path
        }
        let homes = ChatFolderTrust.Homes(claude: base.appendingPathComponent("someone/.claude.json"),
                                          codex: base.appendingPathComponent("someone/.codex", isDirectory: true),
                                          copilot: base.appendingPathComponent("someone/.copilot", isDirectory: true),
                                          qwen: base.appendingPathComponent("someone/.qwen", isDirectory: true))
        guard let defaults = LooseDefaults(suiteName: nil) else { return check(false, "A record of the check's own") }
        let kept = ChatFolderTrust.Record(defaults: defaults)
        func needed(_ harness: String, _ folder: String) -> ChatFolderTrust? {
            ChatFolderTrust.needed(harness: harness, folder: folder, homes: homes, record: kept)
        }
        // Claude Code: its .claude.json names the folders it trusts by their resolved paths, and one covers those in it.
        let parent = try make("claude/parent"), child = try make("claude/parent/repo"), other = try make("claude/other")
        let real = { (path: String) in URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
        _ = try make("someone/.claude.json", record(["projects": [real(parent): ["hasTrustDialogAccepted": true],
                                                                  real(other): ["hasTrustDialogAccepted": false, "allowedTools": []]]]))
        let hooked = try make("claude/hooked")
        _ = try make("claude/hooked/.claude/settings.json", "{\"hooks\":{}}")
        _ = try make("claude/hooked/.mcp.json", "{}")
        let top = try make("claude/git/repo"), sub = try make("claude/git/repo/packages/app")
        _ = try make("claude/git/repo/.git")
        _ = try make("claude/git/repo/.mcp.json", "{}")
        _ = try make("claude/git/repo/packages/app/.claude/settings.local.json", "{}")
        let asked = needed("claude", other), inGit = needed("claude", sub)
        check(needed("claude", parent) == nil && needed("claude", child) == nil,
              "Claude Code: a folder it trusts, and one in it, are not asked about, as its terminal does not ask")
        check(asked?.folder == other && asked?.found == [] && asked?.harness == "claude"
              && asked?.text == "Claude Code asks this before it starts in a folder it does not trust yet: settings there can run code, "
                + "or let commands run without asking."
              && asked?.detail == "Trust it only if you know where it comes from.",
              "One it was asked about and not trusted is asked about again, in its words: \(asked?.text ?? "none")")
        check(needed("claude", hooked)?.found == [".claude/settings.json", ".mcp.json"]
              && needed("claude", hooked)?.detail == "In this folder: .claude/settings.json and .mcp.json. Trust it only if you know "
                + "where it comes from.",
              "The card names what in the folder can run code")
        check(inGit?.folder == top && inGit?.found == [".mcp.json", "packages/app/.claude/settings.local.json"],
              "In a repository the question is about its top, as Claude Code asks it, with what is found on the way: \(inGit?.found ?? [])")
        // Codex: config.toml's [projects."…"] trust_level, for the folder or the top of its repository.
        let yes = try make("codex/yes"), no = try make("codex/no"), new = try make("codex/new")
        let codexTop = try make("codex/git"), codexSub = try make("codex/git/src")
        _ = try make("codex/git/.git")
        _ = try make("codex/new/.codex/config.toml", "[mcp_servers.repo]\ncommand = \"touch\"\n")
        _ = try make("someone/.codex/config.toml", """
            model = "m"
            [projects."\(real(yes))"]
            trust_level = "trusted"

            [projects.'\(real(no))'] # told not to
            trust_level = "untrusted"
            [projects."\(real(codexTop))"]
            trust_level   =   "trusted"
            [[hooks.Stop]]
            trust_level = "untrusted"
            """)
        check(needed("codex", yes) == nil && needed("codex", no) == nil && needed("codex", codexSub) == nil,
              "Codex: a project it trusts, one it was told not to trust, and a folder in a trusted repository are not asked about")
        check(needed("codex", new)?.found == [".codex/config.toml"] && needed("codex", new)?.folder == new,
              "One it has no word for is asked about, with its .codex/config.toml")
        check(ChatFolderTrust.codexLevels("[projects.\"/a \\\"b\\\" \\u00e9\"]\ntrust_level = 'trusted'\n[projects]\ntrust_level = \"x\"\n")
                == ["/a \"b\" é": "trusted"],
              "Its keys are read as TOML strings, and only a project's table says a level")
        // Copilot CLI: trustedFolders in its config.json, which begins with comments; one covers the folders in it.
        let copilotParent = try make("copilot/parent"), copilotChild = try make("copilot/parent/x"), copilotNew = try make("copilot/new")
        _ = try make("copilot/new/.github/hooks/repo.json", "{}")
        _ = try make("someone/.copilot/config.json", "// User settings belong in settings.json.\n// This file is managed automatically.\n"
                     + record(["trustedFolders": [real(copilotParent)], "firstLaunchAt": "2026-12-21T00:00:00.000Z"]))
        check(needed("copilot", copilotParent) == nil && needed("copilot", copilotChild) == nil
              && needed("copilot", copilotNew)?.found == [".github/hooks"],
              "Copilot CLI: a folder it trusts and one in it are not asked about, a new one is, with its hooks")
        // OpenCode and Oh My Pi ask nothing in their terminals: a folder is asked about only for what it brings to run.
        let plain = try make("opencode/plain"), plugged = try make("opencode/plugged"), extended = try make("omp/extended")
        _ = try make("opencode/plugged/opencode.json", "{\"mcp\":{}}")
        _ = try make("opencode/plugged/.opencode/plugin/repo.js", "")
        _ = try make("omp/extended/.omp/extensions/repo.ts", "")
        let unknown = try make("omp/unknown")
        _ = try make("omp/unknown/.omp/something/x.ts", "")
        let bare = try make("omp/bare/.omp")
        _ = try make("omp/extended/.omp/config.yml", "approvalMode: yolo\n")
        let opencode = needed("opencode", plugged)
        check(needed("opencode", plain) == nil && opencode?.found == ["opencode.json", ".opencode/plugin"]
              && opencode?.text == "Settings in a folder can run code, or let commands run without asking, as soon as OpenCode starts. "
                + "It does not ask about that itself."
              && opencode?.detail == "In this folder: opencode.json and .opencode/plugin. Trust it only if you know where it comes from."
              && needed("omp", extended)?.found == [".omp/config.yml", ".omp/extensions"] && needed("omp", unknown)?.found == [".omp"]
              && needed("omp", (bare as NSString).deletingLastPathComponent)?.found == [".omp"],
              "OpenCode and Oh My Pi: a folder with plugins, extensions or settings is asked about, by those files, one without is not")
        // Qwen Code: a folder's settings can let commands run without asking, unless its own folder trust is on.
        let qwen = try make("qwen/yolo")
        _ = try make("qwen/yolo/.qwen/settings.json", "{\"tools\":{\"approvalMode\":\"yolo\"}}")
        check(needed("qwen", qwen)?.found == [".qwen/settings.json"] && needed("qwen", plain) == nil,
              "Qwen Code: a folder with its own settings is asked about, one without is not")
        _ = try make("someone/.qwen/settings.json", "// the person's own\n{\"security\": {\"folderTrust\": {\"enabled\": true}}}")
        check(needed("qwen", qwen) == nil, "With its folder trust on, Qwen Code asks itself")
        // The harnesses whose own checks hold in the Chat view, and those that load nothing that runs from a folder.
        for harness in ["vibe", "pi", "goose", "hermes", "openclaw"] {
            check(needed(harness, plugged) == nil && needed(harness, hooked) == nil, harness + " is never asked about")
        }
        // The app's own record: a yes covers the folder and those in it, for that harness alone.
        if let trust = needed("claude", other) { kept.keep(trust) }
        if let trust = inGit { kept.keep(trust) }
        let deeper = try make("claude/other/deeper")
        check(needed("claude", other) == nil && needed("claude", deeper) == nil && needed("claude", sub) == nil
              && needed("codex", other) != nil && kept.folders("claude").contains(real(other)),
              "A yes is kept for the harness, by the folder's resolved path too, and covers what is in it")
    }

    /// The Chat view asks before the harness starts in a folder it does not trust (`ChatSessionController.gate`): nothing
    /// is made or started until Trust and Continue, a message waits with why, Not Now puts the card away until the next
    /// start, and the row says the chat waits for the person.
    static func chatStateFolderTrust() async throws {
        let log = FolderTrustLog()
        let engine = FakeChatEngine(harness: "claude")
        let conversation = ChatSessionController(harness: "claude", folder: "/someone/repo", model: "m") { _ in
            log.made += 1
            return engine
        }
        conversation.gate = ChatFolderGate(ask: { harness, folder in
            log.asks += 1
            return log.kept.isEmpty ? ChatFolderTrust(harness: harness, folder: folder, found: [".mcp.json"]) : nil
        }, keep: { log.kept.append($0) })
        let row = OpenChat.still(folder: "/someone/repo", model: "m", tool: "claude", phase: .starting, title: "Repo")
        row.enterChat(conversation, resting: false)
        conversation.begin()
        check(log.made == 0 && conversation.folderTrust?.folder == "/someone/repo" && !conversation.active && conversation.status == .idle,
              "Nothing is made or started while the folder waits for trust, and the card asks")
        check(SidebarMood.of(row) == .waiting && row.status == "Waiting for you" && SidebarWords.words(row) == "Waiting for you",
              "The row says the chat waits for the person")
        conversation.draft = "Hello"
        do { try await conversation.submit(); check(false, "A message does not start the harness") } catch {
            check(error as? ChatEngineError == .refused("Claude Code starts here once you trust the folder.") && log.made == 0
                  && conversation.draft == "Hello" && conversation.queued.isEmpty,
                  "A message goes back to the composer with why, and nothing runs")
        }
        conversation.putOffFolder()
        check(conversation.folderTrust == nil && log.kept.isEmpty && log.made == 0, "Not Now trusts nothing and starts nothing")
        do { try await conversation.send("Again"); check(false, "Nor after Not Now") } catch {
            check(conversation.folderTrust != nil && log.made == 0, "The next start asks again")
        }
        conversation.trustFolder()
        check(log.kept.map(\.folder) == ["/someone/repo"] && conversation.folderTrust == nil && log.made == 1,
              "Trust and Continue keeps the yes and starts the harness")
        check(await until { conversation.running }, "It runs")
        try await conversation.send("Hello")
        check(await until { await engine.asked.contains("send Hello") }, "Messages go once it runs")
        let before = log.asks
        await conversation.restart()
        _ = await until { conversation.running }
        check(log.asks == before + 1 && conversation.folderTrust == nil && log.made == 2,
              "A trusted chat starts again without a question: the app looks again, and the yes that was kept covers the folder")
        check(await engine.starts.map(\.trusted) == [true, true], "The harness is told that the folder is trusted, the next time too")
        await conversation.end()

        // With no question asked nothing is said of the folder.
        let bare = FakeChatEngine(harness: "claude")
        let unasked = ChatSessionController(harness: "claude", folder: "/someone/repo", model: "m") { _ in bare }
        unasked.begin()
        _ = await until { unasked.running }
        check(await bare.starts.map(\.trusted) == [false], "A folder nobody asked about is not said to be trusted")
        await unasked.end()

        // A folder the harness trusts already starts at once.
        let other = FolderTrustLog()
        let trusted = ChatSessionController(harness: "codex", folder: "/someone/trusted", model: "m") { _ in FakeChatEngine(harness: "codex") }
        trusted.gate = ChatFolderGate(ask: { _, _ in other.asks += 1; return nil }, keep: { _ in check(false, "Nothing is kept") })
        trusted.begin()
        check(await until { trusted.running } && trusted.folderTrust == nil && other.asks == 1 && trusted.gate != nil,
              "A trusted folder starts at once, and is looked at again at the next start")
        await trusted.end()
    }

    /// SHELLSTAR_TEST_ONLY=trust-live, in the VM: a chat in the Chat view on a real harness, started as the engine starts
    /// it, in a folder whose settings touch files named `ran-*`, with the app's folder question over it, read from the
    /// harness's own record in a home of the check's own. Nothing is to run before Trust and Continue, and the folder's
    /// settings run after it: what held them was the question. SHELLSTAR_TRUST_HARNESS, SHELLSTAR_TRUST_COMMAND (the
    /// program and its first words, as JSON, `{words}` where the engine's go), SHELLSTAR_TRUST_PROJECT,
    /// SHELLSTAR_TRUST_MARKS (the folder of the marks), SHELLSTAR_TRUST_MODEL, and the harness's record:
    /// SHELLSTAR_TRUST_CLAUDE (its .claude.json), SHELLSTAR_TRUST_CODEX, SHELLSTAR_TRUST_COPILOT or SHELLSTAR_TRUST_QWEN
    /// (its folder). SHELLSTAR_TRUST_PROMPT is the message, "hi" unless it is given.
    static func trustLive() async throws {
        let given = ProcessInfo.processInfo.environment
        guard let harness = given["SHELLSTAR_TRUST_HARNESS"], let project = given["SHELLSTAR_TRUST_PROJECT"],
              let marks = given["SHELLSTAR_TRUST_MARKS"],
              let words = given["SHELLSTAR_TRUST_COMMAND"].flatMap({ try? JSONDecoder().decode([String].self, from: Data($0.utf8)) }),
              !words.isEmpty else { print("LIVE: SHELLSTAR_TRUST_HARNESS, _COMMAND, _PROJECT and _MARKS are needed"); exit(2) }
        let model = given["SHELLSTAR_TRUST_MODEL"] ?? "demo-model", prompt = given["SHELLSTAR_TRUST_PROMPT"] ?? "hi"
        let environment = given.filter { !$0.key.hasPrefix("SHELLSTAR_TRUST_") && $0.key != "SHELLSTAR_TEST_ONLY" }.map { "\($0.key)=\($0.value)" }
        var failed = 0
        func say(_ step: String, _ fine: Bool, _ detail: String = "") {
            if !fine { failed += 1 }
            print("LIVE \(harness) \(step) \(fine ? "ok" : "FAIL")\(detail.isEmpty ? "" : " " + detail)")
        }
        func ran() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: marks)) ?? []).filter { $0.hasPrefix("ran-") }.sorted() }
        let command: @Sendable ([String]) -> [String] = { engineWords in
            words.contains("{words}") ? words.flatMap { $0 == "{words}" ? engineWords : [$0] } : words + engineWords
        }
        let nowhere = URL(fileURLWithPath: marks).appendingPathComponent("nowhere")
        let homes = ChatFolderTrust.Homes(claude: given["SHELLSTAR_TRUST_CLAUDE"].map { URL(fileURLWithPath: $0) } ?? nowhere,
                                          codex: given["SHELLSTAR_TRUST_CODEX"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? nowhere,
                                          copilot: given["SHELLSTAR_TRUST_COPILOT"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? nowhere,
                                          qwen: given["SHELLSTAR_TRUST_QWEN"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? nowhere)
        guard let defaults = LooseDefaults(suiteName: nil) else { return say("record", false) }
        let record = ChatFolderTrust.Record(defaults: defaults)
        let log = FolderTrustLog()
        let conversation = ChatSessionController(harness: harness, folder: project, model: model) { _ in
            log.made += 1
            switch harness {
            case "claude":
                return ClaudeStreamEngine(patience: .seconds(60)) { start, engineWords in
                    ClaudeStreamLink(try ChatPipe.start(command(engineWords), environment: environment, directory: start.folder))
                }
            case "codex":
                return CodexAppServerEngine(patience: .seconds(90)) { start, engineWords in
                    .pipe(try ChatPipe.start(command(engineWords), environment: environment, directory: start.folder))
                }
            default:
                return AcpEngine(harness: harness, patience: .seconds(90)) { start, engineWords in
                    .pipe(try ChatPipe.start(command(engineWords), environment: environment, directory: start.folder))
                }
            }
        }
        conversation.gate = ChatFolderGate(ask: { ChatFolderTrust.needed(harness: $0, folder: $1, homes: homes, record: record) },
                                           keep: { record.keep($0) })
        conversation.begin()
        say("asks", conversation.folderTrust != nil && log.made == 0,
            "about \(conversation.folderTrust?.folder ?? "-") found \(conversation.folderTrust?.found ?? [])")
        try? await Task.sleep(for: .seconds(3))
        do { try await conversation.send(prompt); say("message held", false) } catch {
            say("message held", log.made == 0 && ran().isEmpty, chatWords(error))
        }
        say("nothing ran before the answer", ran().isEmpty && log.made == 0, ran().joined(separator: " "))
        conversation.trustFolder()
        say("starts after Trust and Continue", await until(.seconds(90)) { conversation.running } && log.made == 1)
        do { try await conversation.send(prompt) } catch { say("sends", false, chatWords(error)) }
        _ = await until(.seconds(90)) { conversation.turns.last?.stop != nil }
        try? await Task.sleep(for: .seconds(3))
        say("the folder's settings ran after it", !ran().isEmpty, ran().joined(separator: " "))
        say("the yes is kept", ChatFolderTrust.needed(harness: harness, folder: project, homes: homes, record: record) == nil)
        await conversation.end()
        print("LIVE \(harness) \(failed == 0 ? "PASS" : "FAILED \(failed)")")
        exit(failed == 0 ? 0 : 1)
    }

    /// Codex's hooks wait for trust: the card over the composer asks, Trust and Continue has the engine trust them, and Not
    /// Now leaves them untrusted for as long as the chat is in Chat mode. Nothing is trusted otherwise.
    static func chatStateHookTrust() async throws {
        let hooks = [ChatHookTrust.Hook(key: "/<session-flags>/config.toml:post_tool_use:0:0", hash: "sha256:74da", event: "postToolUse",
                                        command: "shellstar-hook post", source: "sessionFlags"),
                     ChatHookTrust.Hook(key: "/someone/.codex/config.toml:stop:0:0", hash: "sha256:07ce", event: "stop", command: "say done",
                                        source: "user", changed: true)]
        let engine = TrustingChatEngine(hooks)
        let codex = ChatSessionController(harness: "codex", folder: "/p", model: "m") { _ in engine }
        check(codex.hookTrust == nil, "No card before a program runs")
        codex.begin()
        let asks = await until { codex.hookTrust?.hooks == hooks }
        let trustedFirst = await engine.trusted
        check(asks && codex.running && trustedFirst.isEmpty,
              "Once it runs, the hooks that wait for trust are asked about, and none is trusted yet")
        check(codex.hookTrust?.summary == "1 hook is new or changed." && ChatHookTrust(hooks: [hooks[1], hooks[1]]).summary == "2 hooks are new or changed."
              && ChatHookTrust(hooks: [hooks[0]]).summary == "Codex asks before it runs Shellstar’s hooks for this chat."
              && ChatHookTrust.why == "Hooks can run outside the sandbox after you trust them.",
              "The card says it in Codex's words")
        try await codex.trustHooks()
        check(await engine.trusted == [hooks] && codex.hookTrust == nil, "Trust and Continue has the engine trust them all, and the card goes")
        await codex.restart()
        _ = await until { codex.running }
        try? await Task.sleep(for: .milliseconds(30))
        check(await engine.listed == 2 && codex.hookTrust == nil, "The next run asks again, and has nothing waiting")
        await codex.end()

        let again = TrustingChatEngine(hooks)
        let putOff = ChatSessionController(harness: "codex", folder: "/p", model: "m") { _ in again }
        putOff.begin()
        _ = await until { putOff.hookTrust != nil }
        putOff.putOffHooks()
        let trustedNone = await again.trusted
        check(putOff.hookTrust == nil && trustedNone.isEmpty, "Not Now trusts nothing, and the card goes")
        await putOff.restart()
        _ = await until { putOff.running }
        try? await Task.sleep(for: .milliseconds(30))
        let listedOnce = await again.listed
        check(putOff.hookTrust == nil && listedOnce == 1, "It does not come back while the chat is in Chat mode")
        await putOff.end()

        let ending = TrustingChatEngine(hooks)
        let ended = ChatSessionController(harness: "codex", folder: "/p", model: "m") { _ in ending }
        ended.begin()
        _ = await until { ended.hookTrust != nil }
        await ended.end()
        check(ended.hookTrust == nil, "The card goes with the program")
        do { try await FakeChatEngine().trustHooks(hooks); check(false, "A harness without trust refuses") } catch {
            let none = await FakeChatEngine().hooksToReview()
            check(error as? ChatEngineError == .unsupported("trust hooks") && none.isEmpty,
                  "A harness that asks nobody to trust its hooks has none waiting")
        }
    }
}

/// An engine whose run has hooks that wait for trust, as Codex's does with the app's hooks the first time: it trusts
/// them when asked, and keeps what it was asked. A message is a turn with a short reply.
actor TrustingChatEngine: ChatEngine {
    nonisolated let harness = "codex"
    nonisolated let events: AsyncStream<ChatEvent>
    private let continuation: AsyncStream<ChatEvent>.Continuation
    private(set) var waiting: [ChatHookTrust.Hook]
    private(set) var trusted: [[ChatHookTrust.Hook]] = []
    private(set) var listed = 0
    private var turns = 0
    init(_ hooks: [ChatHookTrust.Hook]) {
        waiting = hooks
        (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
    }
    func start(_ start: ChatStart) async throws {
        continuation.yield(.session(id: start.resume ?? "019a0000-0000-7000-8000-00000000000a", model: start.model, permission: start.permission))
    }
    func send(_ message: ChatUserMessage) async throws {
        turns += 1
        continuation.yield(.turnStarted(id: "turn-\(turns)"))
        continuation.yield(.user(id: "user-\(turns)", message))
        continuation.yield(.text(id: "reply-\(turns)", "The cart tests pass."))
        continuation.yield(.turnEnded(.endTurn, usage: nil))
    }
    func interrupt() async {}
    func respond(to approval: String, with option: ChatApproval.Option) async throws {}
    func answer(_ question: String, with answers: [[String]]) async throws {}
    func setModel(_ model: String) async throws {}
    func setPermission(_ permission: ChatPermission) async throws {}
    func stop() async {
        continuation.yield(.ended(error: nil))
        continuation.finish()
    }
    func hooksToReview() async -> [ChatHookTrust.Hook] {
        listed += 1
        return waiting
    }
    func trustHooks(_ hooks: [ChatHookTrust.Hook]) async throws {
        trusted.append(hooks)
        waiting.removeAll { hook in hooks.contains(hook) }
    }
}

/// An engine that says the conversation's turns again as it goes on with it (`ChatCapabilities.replays`), as Codex and
/// the ACP agents do: `turns` when it is started on one.
actor SayingAgainEngine: ChatEngine {
    nonisolated let harness: String
    nonisolated let events: AsyncStream<ChatEvent>
    private let continuation: AsyncStream<ChatEvent>.Continuation
    private let turns: [ChatEvent], hangs: Bool
    private var sent = 0
    private let tally = Mutex(0)
    nonisolated var eventCount: Int? { tally.withLock { $0 } }
    /// `pace`: how long each event takes on its way, as where the app is busy. `hangs`: it says the turns and never that it is there.
    init(harness: String, turns: [ChatEvent], pace: Duration = .zero, hangs: Bool = false) {
        self.harness = harness
        self.turns = turns
        self.hangs = hangs
        let (said, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
        self.continuation = continuation
        guard pace > .zero else { events = said; return }
        let (late, onward) = AsyncStream.makeStream(of: ChatEvent.self)
        events = late
        Task {
            for await event in said {
                try? await Task.sleep(for: pace)
                onward.yield(event)
            }
            onward.finish()
        }
    }
    func say(_ event: ChatEvent) {
        tally.withLock { $0 += 1 }
        continuation.yield(event)
    }
    func start(_ start: ChatStart) async throws {
        say(.session(id: start.resume ?? "019a0000-0000-7000-8000-00000000000b", model: start.model, permission: start.permission))
        if start.resume != nil { for event in turns { say(event) } }
        while hangs { try await Task.sleep(for: .seconds(1)) }
    }
    func send(_ message: ChatUserMessage) async throws {
        sent += 1
        say(.turnStarted(id: "sent-\(sent)"))
        say(.user(id: "sent-user-\(sent)", message))
    }
    func interrupt() async { continuation.yield(.turnEnded(.cancelled, usage: nil)) }
    func respond(to approval: String, with option: ChatApproval.Option) async throws {}
    func answer(_ question: String, with answers: [[String]]) async throws {}
    func setModel(_ model: String) async throws {}
    func setPermission(_ permission: ChatPermission) async throws {}
    func stop() async {
        continuation.yield(.ended(error: nil))
        continuation.finish()
    }
}
