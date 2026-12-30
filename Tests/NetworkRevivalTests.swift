import AppKit
import Foundation
import Synchronization

// Block Internet on every way a chat can begin again: as it is restarted, after a quit or a crash, reopened from a list,
// moved between its terminal and the Chat view, from a summary. The start itself runs, with a stand-in for the launcher
// script that writes down what it was started with. And the gateways of Hermes Agent and OpenClaw, with stand-ins for them.
extension Tests {
    static func networkRevival(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("revival")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        networkOwnSwitches(root)
        try await networkOwnBlock(root.appendingPathComponent("own-block"))
        try await networkWaits(root)
        try await networkSites(root)
        try await networkBeginsAgain(root)
        try await networkGateways(root)
        try await networkGatewayCommands(root)
        try await networkGatewayChats(root)
    }

    /// What a chat has of its own, and that one the app knows nothing of starts blocked.
    private static func networkOwnSwitches(_ root: URL) {
        let hub = NetworkHub(), chat = UUID(), on = NetSwitches(blocked: true), off = NetSwitches()
        check(hub.next(chat) == on && !hub.switches(of: chat).blocked && hub.starting(chat) == on && hub.blocked.contains(chat),
              "A chat whose switches nobody said starts with Block Internet, and shows that it does")
        hub.forget(chat)
        hub.set(chat, off)
        check(hub.next(chat) == off && hub.own[chat]?.isEmpty == true, "One that is said to run without it does, and has nothing of its own")
        hub.set(chat, on)
        hub.set(chat, off)
        check(hub.own[chat]?.blocked == false, "One that ran with it and then without keeps that it was taken off")
        // From the last run, before anything starts: what it had of its own, and else what Settings says at that moment.
        hub.forget(chat)
        hub.revive(chat, OwnSwitches())
        let plain = hub.next(chat)
        hub.policy.blockNewChats = true
        check(plain == off && hub.next(chat) == on, "A chat from the last run that had nothing of its own takes the setting for new chats as it starts")
        hub.revive(chat, OwnSwitches(blocked: false, quiet: true))
        check(hub.next(chat) == NetSwitches(quiet: true), "and one that the person took Block Internet off stays without it")
        hub.policy = NetworkPolicy()
        hub.revive(chat, OwnSwitches(blocked: true))
        check(hub.next(chat) == on && hub.switches(of: chat) == on, "One that had it has it again, before it starts anything too")

        let store = Store(root.appendingPathComponent("record")), time = Date(timeIntervalSince1970: 1_800_000_000)
        let one = ChatSwitches(harness: "claude", session: "a-1", folder: "/p", own: OwnSwitches(blocked: true), time: time)
        let two = ChatSwitches(harness: "pi", session: "a-1", folder: "/p", own: OwnSwitches(blocked: false), time: time.addingTimeInterval(5))
        let none = store.chatSwitches()
        do { try store.record(chatSwitches: [one, two]) } catch { return check(false, "The record is written: \(error)") }
        check(none.list.isEmpty && none.whole && store.chatSwitches().list == [two, one] && store.chatSwitches().whole
              && (try? store.record(chatSwitches: [ChatSwitches(harness: "pi", session: "--x", folder: "/p", own: one.own, time: time)])) == nil,
              "Each conversation's own switches are kept, by its harness and its id")
        check(store.keptOffline("claude", "a-1", folder: "/p") && !store.keptOffline("pi", "a-1", folder: "/p") && !store.keptOffline("claude", "b", folder: "/p")
              && store.keptOffline("claude", "", folder: "/p") && !store.keptOffline("claude", "", folder: "/q"),
              "The Terminal menu is told of an earlier chat that is to be kept off the internet, by its id or as the folder's newest")
        for broken in ["not json", #"[{"harness":"claude","session":"a-1","folder":"/p","own":{"blocked":"no"},"time":"2026-12-22T00:00:00Z"}]"#] {
            try? fm.removeItem(at: store.file(Store.chatSwitchesUnread))
            try? broken.write(to: store.file(Store.chatSwitches), atomically: true, encoding: .utf8)
            let read = store.chatSwitches()
            check(read.list.isEmpty && !read.whole && !store.chatSwitches().whole && fm.fileExists(atPath: store.file(Store.chatSwitchesUnread).path)
                  && store.keptOffline("claude", "other", folder: "/p"),
                  "A record that can't be read is put aside, and from then on a conversation it does not have may be one to keep off the internet")
        }
    }

    private static func networkBeginsAgain(_ root: URL) async throws {
        let folder = root.appendingPathComponent("project"), store = Store(root.appendingPathComponent("settings"))
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try #"""
            b=open; [ -n "$SHELLSTAR_BLOCK_PROFILE" ] && b=blocked
            w=terminal; [ "$SHELLSTAR_EMBEDDED" = pipes ] && w=chat
            [ -n "$SHELLSTAR_FENCE" ] && b=$b+kept
            echo "$2:$w:$b" >> "$3/starts"
            # On pipes the app waits for a word of the real launcher script. This one only says how it was started.
            [ $w = chat ] && exit 0
            echo "RAN:$2:$b"
            IFS= read -r line
            # A harness, and a command that it runs in a shell.
            case $line in /usr/bin/perl*) /usr/bin/perl -e 'system("/bin/sh", "-c", $ARGV[0] . "; true")' "$line"; esac
            exit 0
            """#.write(to: folder.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
        let script = root.appendingPathComponent("stub.command")
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        // Whether Claude Code has written no conversation down yet.
        let unsaid = Mutex(false)
        // The conversations of Claude Code in the folder, and what its other harnesses' gateway waits for.
        let histories = Mutex<[String: [Chat]]>([:]), known = Mutex<[Chat]>([]), waits = Mutex(false), asking = Mutex(0), slow = Mutex(false)
        var services = inert
        services.recorded = { _, _, _ in unsaid.withLock { !$0 } }
        services.history = { tool, _ in histories.withLock { $0[tool] ?? [] } }
        services.gateway = { _ in
            asking.withLock { $0 += 1 }
            while waits.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(20)) }
            return .none
        }
        let given = services
        /// The app, started again on the same settings. The engines are the app's own.
        func window(_ policy: NetworkPolicy = NetworkPolicy(), history: NetworkHistory? = nil) async -> PickerState {
            let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in known.withLock { $0 } }, fetch: { _, _ in result },
                                    services: given, setup: setup)
            state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
            var host = state.terminals.chatMode
            host.history = { _, _, _ in
                // Longer than the program takes to come and go.
                if slow.withLock({ $0 }) { Thread.sleep(forTimeInterval: 2) }
                return ChatHistory(turns: [ChatTurn(id: "u-1", items: [ChatItem(id: "u-1", content: .user(ChatUserMessage(text: "Hello")))])])
            }
            host.recorded = { _, _, _ in true }
            host.trust = nil
            state.terminals.chatMode = host
            state.catalog = result
            state.network.policy = policy
            state.network.history = history
            state.choose(folder.path)
            state.pickModel(large)
            state.setNewChats(.terminal)
            await state.settled()
            state.restoreChats()
            _ = await until { state.chatsRestored }
            return state
        }
        func starts() -> [String] {
            ((try? String(contentsOf: folder.appendingPathComponent("starts"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }
        /// What the next start is, once `act` has asked for one.
        func start(_ act: () async -> Void) async -> String {
            let before = starts().count
            await act()
            _ = await until { starts().count > before }
            return starts().count == before + 1 ? starts().last ?? "none" : "\(starts().count - before) starts"
        }
        /// Closes the app as a crash does: nothing more is written, and the chats' programs go.
        func crash(_ state: PickerState) async {
            await state.remember()
            await state.settled()
            state.terminals.leaving = true
            state.terminals.endAll()
            _ = await until { !state.terminals.busy }
        }
        /// Once the chat's program has gone.
        func over(_ chat: OpenChat) async { _ = await until { if case .ended = chat.conversation?.phase { true } else { false } } }
        var refused = "", state = await window()
        func send(_ chat: OpenChat) { Task { do { try await chat.conversation?.send("Go on") } catch { refused = "\(error)" } } }
        func how(_ chat: OpenChat) -> String {
            guard let made = chat.conversation else { return "no conversation" }
            return "\(made.phase), \(made.active ? "active" : "at rest"), notice \(made.notice ?? "none"), loss \(String(describing: made.unfollowed)), refused \(refused), window \(state.notice)"
        }
        let session = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", other = "1b2c3d4e-5f6a-4b7c-9d8e-0f1a2b3c4d5e"

        // In the terminal: blocked by hand, and the app is gone without a word.
        state = await window()
        let new = await start { state.launch("new"); await state.settled() }
        guard let first = state.terminals.chats.first else { return check(false, "A chat opens") }
        first.note(session: session)
        let switched = await start { state.network.change(first.id, blocked: true, quiet: false); await state.settled() }
        first.note(session: session)
        check(new == "new:terminal:open" && switched.hasSuffix(":terminal:blocked"), "A chat is switched to Block Internet by hand: \(new), \(switched)")
        await crash(state)
        check(store.openChats().map(\.blocked) == [true] && store.chatSwitches().list.map(\.own.blocked) == [true] && store.chatSwitches().list.map(\.session) == [session],
              "Its row and its conversation both keep that")

        state = await window()
        guard var row = state.terminals.chats.first else { return check(false, "The chat is listed again") }
        check(row.dormant && state.network.blocked.contains(row.id), "After a crash its row shows Block Internet again")
        let resumed = await start { state.resume(in: row); await state.settled() }
        check(resumed == "resume:terminal:blocked", "and goes on in the sandbox: \(resumed)")
        // A quit that is called off lists the chats it ended again.
        row.note(session: session)
        state.freeze()
        state.terminals.endAll()
        _ = await until { !state.terminals.busy }
        await state.settled()
        state.thaw()
        guard let again = state.terminals.chats.first else { return check(false, "The chat is listed after a quit that was called off") }
        row = again
        let stayed = await start { state.resume(in: row); await state.settled() }
        check(stayed == "resume:terminal:blocked", "So it does after a quit that was called off: \(stayed)")
        // Into the Chat view, and back.
        let moved = await start { await state.move(row, to: .chat) }
        check(moved == "resume:chat:blocked" || moved == "new:chat:blocked", "Moved to the Chat view it is in the sandbox there: \(moved)")
        let back = await start { await state.move(row, to: .terminal); await state.settled() }
        check(back.hasSuffix(":terminal:blocked"), "and moved back to its terminal: \(back)")
        _ = await start { await state.move(row, to: .chat) }
        await crash(state)

        // The Chat view after a quit: what the live check found. The first message starts the program, once its earlier turns are read.
        slow.withLock { $0 = true }
        state = await window()
        guard let kept = state.terminals.chats.first, kept.surface == .chat else { return check(false, "The chat comes back in the Chat view") }
        let early = kept.conversation?.loaded == false
        let sent = await start { send(kept) }
        slow.withLock { $0 = false }
        check(sent.hasSuffix(":chat:blocked"), "A chat of the Chat view that the app was quit with starts in the sandbox with its next message: \(sent)")
        // Its program has gone: the next message starts it again.
        await over(kept)
        let next = await start { send(kept) }
        check(next.hasSuffix(":chat:blocked"), "and again after its program has ended: \(next), \(how(kept))")
        await over(kept)
        let there = await until(.seconds(30)) { kept.conversation?.loaded == true && kept.conversation?.turns.contains { $0.id == "u-1" } == true }
        check(early && there, "Its earlier turns are there, though the message was sent before they were read: \(early), \(how(kept))")
        let summary = await start { state.newChatFromSummary(kept); await state.settled() }
        check(summary.hasSuffix(":chat:blocked"), "So does a new chat from its summary: \(summary), \(how(state.terminals.chats.last ?? kept))")
        await crash(state)

        // Closed, and opened again from the project's list: the row is gone, the conversation's record is not.
        try store.keep(chats: [])
        state = await window()
        let listed = await start {
            state.reopen(Chat(id: session, title: "Hello", time: Date(), model: large, branch: "", tokens: 0))
            if let chat = state.terminals.chats.last { send(chat) }
        }
        check(state.terminals.chats.count == 1 && listed.hasSuffix(":chat:blocked"), "Opened again from the list in the Chat view: \(listed), \(state.terminals.chats.first.map(how) ?? "no chat")")
        await crash(state)
        try store.keep(chats: [])
        state = await window()
        let byID = await start { state.launch("resume", chat: session); await state.settled() }
        let stranger = await start { state.launch("resume", chat: other); await state.settled() }
        check(byID == "resume:terminal:blocked" && stranger == "resume:terminal:open",
              "Resumed by its id in a new row; a conversation the app knows nothing of takes the setting for new chats: \(byID), \(stranger)")
        // Taken off by hand while new chats have it: that is the chat's own as well.
        guard let chat = state.terminals.chats.first(where: { $0.session == session }) else { return check(false, "The chat is there") }
        _ = await start { state.network.change(chat.id, blocked: false, quiet: false); await state.settled() }
        chat.note(session: session)
        await crash(state)
        try store.keep(chats: [])
        state = await window(NetworkPolicy(blockNewChats: true))
        let off = await start { state.launch("resume", chat: session); await state.settled() }
        let strange = await start { state.launch("resume", chat: other); await state.settled() }
        check(off == "resume:terminal:open" && strange == "resume:terminal:blocked", "A chat it was taken off by hand stays without it, and no other does: \(off), \(strange)")
        await crash(state)

        // Nothing can be told: never open.
        try store.keep(chats: [KeptChat(folder: folder.path, harness: "claude", model: large, session: "2c3d4e5f-6a7b-4c8d-8e9f-1a2b3c4d5e6f", surface: .chat)])
        try "{".write(to: store.file(Store.chatSwitches), atomically: true, encoding: .utf8)
        state = await window()
        let said = state.notice, unread = await start { if let chat = state.terminals.chats.first { send(chat) } }
        check(unread.hasSuffix(":chat:blocked") && said == PickerState.unreadSwitches, "With a record that can't be read an earlier chat starts in the sandbox, and the window says why: \(unread), \(said)")
        await crash(state)

        // Keep to This Folder, switched on for a chat alone, is the chat's own in the same way.
        for name in [Store.chatSwitches, Store.chatSwitchesUnread] { try? fm.removeItem(at: store.file(name)) }
        try store.keep(chats: [])
        state = await window()
        _ = await start { state.launch("resume", chat: other); await state.settled() }
        guard let held = state.terminals.chats.first else { return check(false, "A chat opens") }
        let keeps = await start { state.switchFence(held, on: true); await state.settled() }
        held.note(session: other)
        await crash(state)
        check(keeps == "resume:terminal:open+kept" && store.openChats().map(\.kept) == [true] && store.chatSwitches().list.map(\.own.kept) == [true]
              && store.keptInFolder("claude", other, folder: folder.path) && !store.keptInFolder("claude", session, folder: folder.path),
              "Switched on for one chat, Keep to This Folder is kept with its row and its conversation: \(keeps)")
        state = await window()
        let goesOn = await start { if let row = state.terminals.chats.first { state.resume(in: row) }; await state.settled() }
        await crash(state)
        try store.keep(chats: [])
        state = await window()
        let listedAgain = await start { state.launch("resume", chat: other); await state.settled() }
        check(goesOn == "resume:terminal:open+kept" && listedAgain == "resume:terminal:open+kept" && state.terminals.chats.first?.fenceChoice?.on == true,
              "After a quit, and opened again from the list, it is kept again: \(goesOn), \(listedAgain)")
        guard let loosed = state.terminals.chats.first else { return check(false, "The chat is there") }
        _ = await start { state.switchFence(loosed, on: false); await state.settled() }
        loosed.note(session: other)
        await crash(state)
        check(store.chatSwitches().list.isEmpty && store.openChats().map(\.kept) == [nil], "Switched off, nothing of it is kept: the chat goes by its project again")

        // A row an earlier version kept says nothing. The history of connections knows how its project's newest chat ran.
        guard let history = NetworkHistory(file: root.appendingPathComponent("history.sqlite")) else { return check(false, "A history opens") }
        func ran(_ harness: String, _ blocked: Bool, _ time: Double) {
            history.began(NetworkHistory.Chat(id: UUID(), project: folder.path, harness: harness, model: large, engine: "", started: Date(timeIntervalSince1970: time), ended: nil, blocked: blocked))
        }
        ran("claude", false, 1_000); ran("claude", true, 2_000); ran("pi", true, 1_000); ran("pi", false, 2_000)
        let rows = ["claude", "pi", "qwen"].map { KeptChat(folder: folder.path, harness: $0, model: large) }
        let told = PickerState.ran(rows, history), untold = PickerState.ran(rows, nil), all = PickerState.ran(Array(rows.prefix(2)), history)
        check(told.blocked == [ChatSwitches.key("claude", folder.path)] && told.used && !told.untold && untold.blocked.isEmpty && untold.untold && !untold.used && all.used,
              "A row of an earlier version is taken for one with Block Internet when its project's newest chat with that harness ran with it")
        for name in [Store.chatSwitches, Store.chatSwitchesUnread] { try? fm.removeItem(at: store.file(name)) }
        try store.keep(chats: [rows[0]])
        state = await window()
        let once = state.notice
        await crash(state)
        state = await window()
        check(once == PickerState.unsaidSwitches && state.notice.isEmpty, "When nothing tells, the window says so, once: \(once)")
        await crash(state)

        func fromBefore() async throws {
            // An older version noted no Block Internet that was switched on while a chat ran. A stopped connection shows it.
            func upgraded(_ name: String, stops: [Bool], _ rows: [KeptChat]) async throws -> (PickerState, NetworkHistory) {
                for file in [Store.chatSwitches, Store.chatSwitchesUnread, Store.chatSwitchesSince] { try? fm.removeItem(at: store.file(file)) }
                try store.keep(chats: rows)
                guard let kept = NetworkHistory(file: root.appendingPathComponent(name + ".sqlite")) else { throw LauncherError.invalid }
                for (index, stopped) in stops.enumerated() {
                    let chat = UUID()
                    kept.began(NetworkHistory.Chat(id: chat, project: folder.path, harness: "claude", model: large, engine: "", started: Date(timeIntervalSince1970: 1_000 + Double(index)), ended: nil, blocked: false, run: chat))
                    kept.keep(NetFlow(id: Int64(index + 1), chat: chat, run: chat, started: Date(timeIntervalSince1970: 1_001), host: "example.com", address: "example.com:443", port: 443, seenBy: .proxy,
                                        chain: ["claude"], cause: .unknown, outcome: stopped ? .blocked : .closed))
                }
                return (await window(history: kept), kept)
            }
            func row(_ session: String, _ surface: ChatSurface? = nil) -> KeptChat { KeptChat(folder: folder.path, harness: "claude", model: large, session: session, surface: surface) }
            (state, _) = try await upgraded("stopped", stops: [true], [row(session)])
            let alone = await start { if let row = state.terminals.chats.first { state.resume(in: row) }; await state.settled() }
            check(alone == "resume:terminal:blocked" && state.olderRequest == nil, "A chat whose own connection was stopped comes back blocked, and nothing is asked: \(alone)")
            await crash(state)
            (state, _) = try await upgraded("never", stops: [false, false], [row(session)])
            let unused = await start { if let row = state.terminals.chats.first { state.resume(in: row) }; await state.settled() }
            check(unused == "resume:terminal:open" && state.olderRequest == nil && state.notice.isEmpty && store.olderChats() == nil, "Who never used Block Internet is asked nothing: \(unused)")
            await crash(state)
            // Two chats in the folder, one of them blocked: only the person knows which.
            (state, _) = try await upgraded("either", stops: [true, false], [row(session), row(other), row("3d4e5f6a-7b8c-4d9e-8f0a-2b3c4d5e6f7a", .chat)])
            guard state.terminals.chats.count == 3 else { return check(false, "Three rows come back") }
            let (one, two, three) = (state.terminals.chats[0], state.terminals.chats[1], state.terminals.chats[2]), quietly = starts().count
            state.resume(in: one)
            let asks = state.olderRequest
            state.cancelOlder()
            await state.settled()
            check(asks?.subject == .row(one.id) && starts().count == quietly && state.network.next(one.id).blocked && state.olderRequest == nil, "Of the others the person is asked before anything starts, and Cancel starts nothing")
            state.resume(in: one)
            let blocked = await start { if let request = state.olderRequest { state.confirmOlder(request, blocked: true) }; await state.settled() }
            state.resume(in: two)
            let open = await start { if let request = state.olderRequest { state.olderRequest = nil; state.confirmOlder(request, blocked: false) }; await state.settled() }
            check(blocked == "resume:terminal:blocked" && open == "resume:terminal:open", "Block starts it blocked, and Leave Open open: \(blocked), \(open)")
            send(three)
            _ = await until { state.olderRequest != nil }
            let before = starts().count
            let viewed = await start { if let request = state.olderRequest { state.confirmOlder(request, blocked: true) } }
            check(viewed == "resume:chat:blocked" || viewed == "new:chat:blocked", "In the Chat view the first message waits for the answer: \(viewed), \(before)")
            // By the switch between Chat and Terminal it is asked as well, before its program starts there.
            await crash(state)
            (state, _) = try await upgraded("moved", stops: [true, false], [row(session), row(other)])
            guard let mover = state.terminals.chats.first else { return check(false, "The rows come back") }
            let rests = starts().count, trip = Task { await state.move(mover, to: .chat) }
            _ = await until { state.olderRequest != nil }
            state.cancelOlder()
            await trip.value
            check(starts().count == rests && mover.surface == .terminal && state.network.older.contains(mover.id), "Show in Chat View asks before anything starts, and Cancel leaves the chat where it is")
            let arrives = await start {
                let trip = Task { await state.move(mover, to: .chat) }
                _ = await until { state.olderRequest != nil }
                if let request = state.olderRequest { state.confirmOlder(request, blocked: false) }
                await trip.value
            }
            check(arrives.hasSuffix(":chat:open") && !state.network.blocked.contains(mover.id), "Leave Open leaves it open there: \(arrives)")
            await crash(state)
            // A row whose conversation nobody knows is one question, not two: its harness goes on with the newest by its id.
            let hers = Chat(id: "20261216_101500_a1b2c3", title: "Hers", time: .distantPast)
            histories.withLock { $0 = ["hermes": [hers]] }
            (state, _) = try await upgraded("unnamed", stops: [true, false], [KeptChat(folder: folder.path, harness: "hermes", model: large), row(other)])
            guard let unnamed = state.terminals.chats.first(where: { $0.tool == "hermes" }) else { return check(false, "Its row comes back") }
            state.resume(in: unnamed)
            var questions = 0
            let once = await start {
                while let request = state.olderRequest, questions < 3 {
                    questions += 1
                    state.confirmOlder(request, blocked: false)
                    _ = await until(.seconds(2), { state.olderRequest != nil })
                }
                await state.settled()
            }
            check(questions == 1 && once == "resume:terminal:open", "A row whose conversation is not known is asked about once: \(questions), \(once)")
            histories.withLock { $0 = [:] }
            await crash(state)
            (state, _) = try await upgraded("either-again", stops: [true, false], [row(session), row(other)])
            for item in state.terminals.chats { state.askOlder(.row(item.id), harness: "Claude Code") {}; if let request = state.olderRequest { state.confirmOlder(request, blocked: item.session == session) } }
            await crash(state)
            state = await window()
            let again = await start { if let row = state.terminals.chats.first(where: { $0.session == other }) { state.resume(in: row) }; await state.settled() }
            check(again == "resume:terminal:open" && state.olderRequest == nil && state.network.older.isEmpty, "Once: after the next quit nothing is asked: \(again)")
            // From the list: a conversation from before, and one of this version.
            let old = "4e5f6a7b-8c9d-4e0f-9a1b-3c4d5e6f7a8b", new = "5f6a7b8c-9d0e-4f1a-8b2c-4d5e6f7a8b9c"
            known.withLock { $0 = [Chat(id: old, title: "Before", time: .distantPast), Chat(id: new, title: "Since", time: Date().addingTimeInterval(60))] }
            state.loadChats()
            _ = await until { state.chats.count >= 2 }
            state.olderSince = Date().addingTimeInterval(-3_600)
            state.launch("resume", chat: old)
            let listedOld = await start { if let request = state.olderRequest { state.confirmOlder(request, blocked: true) }; await state.settled() }
            _ = await until { state.chats.contains { $0.id == new } }
            let listedNew = await start { state.launch("resume", chat: new); await state.settled() }
            check(listedOld == "resume:terminal:blocked" && listedNew == "resume:terminal:open" && state.olderRequest == nil && store.keptOffline("claude", old, folder: folder.path),
                  "A conversation from the list is asked about when it is from before, and the answer is kept: \(listedOld), \(listedNew)")
            // One that ran with this version is never asked about, also when the list does not say when it was last at work.
            state.terminals.chats.last?.note(session: new)
            state.noteSwitches()
            await state.settled()
            known.withLock { $0 = [] }
            for chat in state.terminals.chats { state.terminals.close(chat) }
            _ = await until { !state.terminals.busy }
            state.loadChats()
            _ = await until { state.chats.isEmpty }
            let ran = await start { state.launch("resume", chat: new); await state.settled() }
            check(ran == "resume:terminal:open" && state.olderRequest == nil && store.chatSwitches().list.contains { $0.session == new && $0.own.isEmpty } && !store.keptOffline("claude", new, folder: folder.path),
                  "Nor is one that ran here since, when no list has it: \(ran), \(store.chatSwitches().list.count)")
            // Settings does not bring the chats back: those from before are asked about all the same.
            for file in [Store.chatSwitches, Store.chatSwitchesSince] { try? fm.removeItem(at: store.file(file)) }
            try store.setRestoresChats(false)
            let bare = await window(NetworkPolicy(blockNewChats: true))
            _ = await until { bare.olderSince != nil }
            bare.network.policy.blockNewChats = false
            bare.launch("resume", chat: old)
            check(bare.olderRequest?.subject == .session("claude", old, folder.path), "Also when the app brings no chats back as it starts")
            bare.cancelOlder()
            await crash(bare)
            try store.setRestoresChats(true)
            known.withLock { $0 = [] }
            await crash(state)
            try? fm.removeItem(at: store.file(Store.chatSwitchesSince))
        }
        try await fromBefore()

        // Claude Code writes a conversation down with its first message. Switched before that, the chat begins it again.
        unsaid.withLock { $0 = true }
        try store.keep(chats: [])
        state = await window()
        _ = await start { state.launch("new"); await state.settled() }
        guard let fresh = state.terminals.chats.first else { return check(false, "A chat opens") }
        fresh.note(session: session)
        let begun = await start { state.network.change(fresh.id, blocked: true, quiet: false); await state.settled() }
        check(begun == "new:terminal:blocked" && fresh.moveWords == ["--session-id", session] && state.terminals.chats.count == 1,
              "Block Internet switched before a chat's first message begins it again, with the same id: \(begun), \(fresh.moveWords)")
        fresh.note(session: session)
        unsaid.withLock { $0 = false }
        let on = await start { state.network.change(fresh.id, blocked: false, quiet: false); await state.settled() }
        check(on == "resume:terminal:open" && fresh.moveWords.isEmpty, "and once it has been written down it goes on with it: \(on), \(fresh.moveWords)")
        await crash(state)

        // Once the switch is on, nothing of the chat has the internet any more, whatever is asked or not known after that. Two
        // chats of Claude Code in one folder, and nobody knows which conversation the second one has.
        for name in [Store.chatSwitches, Store.chatSwitchesUnread] { try? fm.removeItem(at: store.file(name)) }
        try store.keep(chats: [])
        state = await window()
        _ = await start { state.launch("new"); await state.settled() }
        state.terminals.chats.first?.note(session: other)
        /// The person switches Block Internet on, and says Stop and Block where a reply may be under way.
        func block(_ chat: OpenChat) {
            state.network.change(chat.id, blocked: true, quiet: false)
            if let request = state.blockRequest { state.confirmBlock(request, now: true) }
        }
        func second() async -> OpenChat? {
            for chat in state.terminals.chats.dropFirst() { state.terminals.close(chat) }
            _ = await until { !state.terminals.busy }
            _ = await start { state.launch("new"); await state.settled() }
            guard state.terminals.chats.count == 2, let chat = state.terminals.chats.last, await until(.seconds(15), { chat.running && screen(chat).contains("RAN:") }) else { return nil }
            return chat
        }
        /// The person presses Return in the chat's terminal.
        func press(_ chat: OpenChat) {
            _ = chat.intercept(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                                isARepeat: false, keyCode: 36)!)
        }
        // Alone in its folder, where an older conversation is: whatever starts it again, it does not go on with that one.
        let older = Chat(id: "2c3d4e5f-6a7b-4c8d-9e0f-1a2b3c4d5e6f", title: "Yesterday's", time: .distantPast)
        known.withLock { $0 = [older] }
        for returned in [false, true] {
            for chat in state.terminals.chats { state.terminals.close(chat) }
            _ = await until { !state.terminals.busy }
            _ = await start { state.launch("new"); await state.settled() }
            guard let lone = state.terminals.chats.first, await until(.seconds(15), { lone.running && screen(lone).contains("RAN:") }) else { return check(false, "A chat opens") }
            var ways: [String] = []
            for way in 0 ..< 4 {
                if returned { press(lone) }
                ways.append(await start {
                    switch way {
                    case 0: block(lone)
                    case 1:
                        // Off waits where a reply may be under way, until the person says now.
                        state.network.change(lone.id, blocked: false, quiet: false)
                        state.switchNow(lone.id)
                    case 2:
                        await state.terminals.halt(lone)
                        state.resume(in: lone)
                    default:
                        await state.terminals.halt(lone)
                        state.launch("continue", replacing: lone)
                    }
                })
                _ = await until(.seconds(15)) { lone.running && screen(lone).contains("RAN:") }
            }
            check(ways == ["new:terminal:blocked", "new:terminal:open", "new:terminal:open", "new:terminal:open"] && state.terminals.chats.count == 1,
                  "A chat that said nothing begins anew, \(returned ? "after a Return that began no conversation" : "with nothing pressed"), and never goes on with an older one: \(ways)")
            // Its program calls it by what was said, though no record has it: Copilot CLI writes one as it ends.
            lone.name(topic: "Fix the cart")
            await state.terminals.halt(lone)
            let named = await start { state.resume(in: lone) }
            check(named == "continue:terminal:open", "One that is called by what was said in it goes on: \(named)")
            for chat in state.terminals.chats { state.terminals.close(chat) }
            _ = await until { !state.terminals.busy }
            _ = await start { state.launch("new"); await state.settled() }
            guard let speaking = state.terminals.chats.first, await until(.seconds(15), { speaking.running && screen(speaking).contains("RAN:") }) else { return check(false, "A chat opens") }
            // Something was said by now.
            known.withLock { $0 = [Chat(id: session, title: "Its own", time: Date().addingTimeInterval(60)), older] }
            press(speaking)
            let said = await start { block(speaking) }
            check(said == "resume:terminal:blocked" && speaking.session == session, "Once it has a conversation of its own it goes on with that one: \(said), \(speaking.session ?? "none")")
            known.withLock { $0 = [older] }
        }
        for chat in state.terminals.chats { state.terminals.close(chat) }
        _ = await until { !state.terminals.busy }
        _ = await start { state.launch("new"); await state.settled() }
        state.terminals.chats.first?.note(session: other)
        known.withLock { $0 = [] }
        /// Nothing runs in the chat, and nothing begins by itself.
        func stays(_ chat: OpenChat, _ program: ProcessEntry?, says: Bool = true) async -> Bool {
            let count = starts().count
            guard await until(.seconds(15), { chat.over && (!says || !state.notice.isEmpty) }) else { return false }
            try? await Task.sleep(for: .milliseconds(400))
            return chat.over && starts().count == count && program.map { !ProcessTree.table().contains($0) } == true && state.network.blocked.contains(chat.id) && state.network.next(chat.id).blocked
        }
        guard let silent = await second() else { return check(false, "A second chat opens") }
        let old = silent.process
        let anew = await start { block(silent) }
        check(anew == "new:terminal:blocked" && state.screen == .projects && state.terminals.chats.count == 2 && state.network.blocked.contains(silent.id) && old.map { !ProcessTree.table().contains($0) } == true,
              "Block Internet on in a chat that nothing was said in, beside another one: it begins anew, blocked, and nothing is asked: \(anew), \(state.screen), \(state.notice)")
        // The same when Return was pressed, as for the question whether the folder is trusted, and no conversation came of it.
        guard let trusting = await second() else { return check(false, "A second chat opens") }
        known.withLock { $0 = [Chat(id: other, title: "The first one", time: Date().addingTimeInterval(60)), Chat(id: session, title: "Yesterday's", time: .distantPast)] }
        press(trusting)
        let still = await start { block(trusting) }
        check(still == "new:terminal:blocked" && state.screen == .projects, "also after a Return that began no conversation: \(still), \(state.notice)")

        // Something was said, and nobody knows in which conversation.
        guard let lost = await second() else { return check(false, "A second chat opens") }
        known.withLock { $0.append(Chat(id: session, title: "Whose?", time: Date().addingTimeInterval(60))) }
        press(lost)
        var program = lost.process
        block(lost)
        check(await stays(lost, program) && state.notice.contains("does not know which conversation"), "One whose conversation is not known stops, blocked, and the window says so: \(state.notice)")
        state.resume(in: lost)
        _ = await until { !state.launchPending }
        let sheet = state.screen
        state.show(.projects)
        check(await stays(lost, program, says: false) && sheet == .chats, "The list that Resume opens, left with Cancel, leaves it so (\(sheet))")
        state.resume(in: lost)
        _ = await until { !state.launchPending }
        let picked = await start { state.resumeInPicker(); await state.settled() }
        check(picked == "resume:terminal:blocked" && state.terminals.chats.count == 2, "Claude Code's own list, opened from there, runs blocked in its place: \(picked)")
        await state.terminals.halt(lost)
        let fresher = await start { state.restart(lost); await state.settled() }
        check(fresher == "new:terminal:blocked", "and New Chat begins blocked in its place: \(fresher)")
        guard let chosen = await second() else { return check(false, "A second chat opens") }
        press(chosen)
        program = chosen.process
        block(chosen)
        _ = await stays(chosen, program)
        let listing = await start { state.launch("resume", chat: session, replacing: chosen); await state.settled() }
        check(listing == "resume:terminal:blocked", "A conversation chosen from the list goes on blocked too: \(listing)")
        known.withLock { $0 = [] }

        // Whatever else keeps it from starting again: it has ended by then.
        guard let away = await second() else { return check(false, "A second chat opens") }
        program = away.process
        state.setChatPlace(.terminal)
        await state.settled()
        block(away)
        check(await stays(away, program) && state.notice.contains("New chats open in the Terminal app"), "New chats that open in Terminal: \(state.notice)")
        state.setChatPlace(.window)
        await state.settled()
        guard let idle = await second() else { return check(false, "A second chat opens") }
        program = idle.process
        state.catalog = Catalog(state: .checking, engine: "oMLX")
        block(idle)
        check(await stays(idle, program) && state.notice.hasPrefix("Block Internet is on, so Claude Code was stopped here."), "An engine whose models are not known: \(state.notice)")
        state.catalog = result
        // Another chat is starting at that moment: this one ends at once, and begins after it.
        guard let between = await second() else { return check(false, "A second chat opens") }
        program = between.process
        waits.withLock { $0 = true }
        state.launch("new", tool: "hermes")
        let starting = state.launchPending
        block(between)
        let gone = await until { between.over }, waiting = starts().count
        waits.withLock { $0 = false }
        _ = await until { starts().count == waiting + 2 }
        check(starting && gone && starts().suffix(2).contains("new:terminal:blocked") && starts().suffix(2).contains("new:terminal:open"), "A chat that is starting meanwhile: \(starting), \(gone), \(starts().suffix(2))")

        // Switched while the very chat is on its way to its next start: it starts as the person says last.
        guard let claw = state.terminals.chats.last, claw.tool == "hermes" else { return check(false, "A Hermes chat opens") }
        await state.terminals.halt(claw)
        asking.withLock { $0 = 0 }
        waits.withLock { $0 = true }
        state.restart(claw)
        _ = await until { asking.withLock { $0 } > 0 }
        let late = await start {
            block(claw)
            waits.withLock { $0 = false }
        }
        check(late == "new:terminal:blocked", "One that is about to start as it is switched on starts blocked: \(late)")

        // A server that a command of the chat's left running ends too, by its port, and the person reads which.
        guard let serving = await second() else { return check(false, "A second chat opens") }
        let (reserved, port) = try BenchProxy.listen()
        close(reserved)
        serving.view.send(txt: "/usr/bin/perl -MSocket -e 'socket(S,PF_INET,SOCK_STREAM,0);setsockopt(S,SOL_SOCKET,SO_REUSEADDR,1);bind(S,sockaddr_in(\(port),INADDR_LOOPBACK));listen(S,1);sleep 60'\n")
        _ = await until { EndedServers.ports(of: serving) == [port] }
        let found = EndedServers.ports(of: serving)
        let inside = await start { block(serving) }
        _ = await until { state.notice.contains("port") }
        check(found == [port] && inside == "new:terminal:blocked" && state.notice.contains("Its server on port \(port) ended too.") && state.notice.contains("Ask Claude Code"),
              "A server that a command of the chat's left running ends with it, and the window names it: \(found), \(state.notice)")
        check(EndedServers.named([3000, 5173, 8080, 9000]) == "servers on ports 3000, 5173, 8080 and 1 more" && EndedServers.ends([3000, 5173]) == " Its servers on ports 3000 and 5173 end too." && EndedServers.ends([]).isEmpty,
              "Several are named, three at the most")
        let note = EndedServers.told("Go on", [5173], for: "Block Internet"), both = ChatUndo.told(note, undone: ["a.swift"])
        check(note.hasSuffix("(I switched on Block Internet, and your server on port 5173 ended with it. Start it again if you need it.)")
              && ChatUndo.parted(note, harness: "Claude Code") == ChatUndo.Parted(text: "Go on", notes: ["Claude Code was told that its servers ended"]) && ChatUndo.parted(both).text == "Go on",
              "In the Chat view the agent is told with the next message, and the bubble keeps the person's words apart")

        // Quiet and Keep to This Folder end it first in the same way.
        guard let hushed = await second() else { return check(false, "A second chat opens") }
        known.withLock { $0 = [Chat(id: session, title: "Whose?", time: Date().addingTimeInterval(60))] }
        press(hushed)
        state.network.change(hushed.id, blocked: false, quiet: true)
        state.switchNow(hushed.id)
        check(await until { hushed.over && state.notice.hasPrefix("Skip Statistics and Updates is on") } && state.network.next(hushed.id) == NetSwitches(quiet: true), "Quiet: \(state.notice)")
        guard let fenced = await second() else { return check(false, "A second chat opens") }
        press(fenced)
        state.switchFence(fenced, on: true)
        check(await until { fenced.over && state.notice.hasPrefix("Keep to This Folder is on") }, "Keep to This Folder: \(state.notice)")
        let within = await start { state.restart(fenced); await state.settled() }
        check(within == "new:terminal:open+kept", "and it is kept when it starts: \(within)")
        known.withLock { $0 = [] }

        // Moved to its terminal at that moment, as the live case began.
        for chat in state.terminals.chats.dropFirst() { state.terminals.close(chat) }
        _ = await until { !state.terminals.busy }
        let moving = state.openInChat(in: folder.path, model: large, tool: "claude", engine: state.engine, switches: NetSwitches())
        _ = await until { starts().last == "new:chat:open" }
        unsaid.withLock { $0 = true }
        let trip = Task { await state.move(moving, to: .terminal) }
        _ = await until { moving.moving != nil }
        block(moving)
        await trip.value
        _ = await until { state.shutting[moving.id] != nil }
        await state.shutting[moving.id]?.value
        await state.settled()
        check(await until { moving.running && screen(moving).contains("RAN:") } && screen(moving).contains(":blocked") && starts().last?.hasSuffix(":blocked") == true && state.network.blocked.contains(moving.id),
              "Switched on while the chat moves, it runs blocked where it arrives: \(starts().suffix(4)), \(state.notice)")
        unsaid.withLock { $0 = false }
        await crash(state)
    }

    // MARK: A chat's own block

    /// No chat takes its own block off. Its programs can write in the app's files, also in the sandbox, which holds the network
    /// alone: what they write there opens nothing at the app's next start, and only the person's own switch does.
    private static func networkOwnBlock(_ root: URL) async throws {
        let folder = root.appendingPathComponent("project"), store = Store(root.appendingPathComponent("settings")), script = root.appendingPathComponent("stub.command")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try "b=open; [ -n \"$SHELLSTAR_BLOCK_PROFILE\" ] && b=blocked; echo \"$b\" >> \"$3/starts\"; echo READY; IFS= read -r line; exit 0".write(to: folder.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        (setup.script, setup.shell, setup.release) = ({ script.path }, ChatShell(path: "/bin/sh", flags: []), "1.0.0")
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        setup.network = { NetworkWiring.Setup(report: { _ in }, upstream: { nil }) }
        var services = inert
        services.recorded = { _, _, _ in true }
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large), given = services, chatSetup = setup
        let files = [Store.chats, Store.chatSwitches, NetworkBook.file, NetworkPolicy.file].map { store.file($0).path }
        defer { NetworkBook.vault = nil }
        func until(_ limit: Duration = .seconds(15), _ done: () async -> Bool) async -> Bool { await networkWaitUntil(limit, done) }
        /// The app, started on the same settings and the same Keychain.
        func app(_ vault: NetworkVaultStandIn, answers: Bool = true) async -> PickerState {
            NetworkBook.vault = vault
            let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in [] }, fetch: { _, _ in result }, services: given, setup: chatSetup)
            state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
            state.terminals.chatMode.recorded = { _, _, _ in true }
            state.terminals.chatMode.trust = nil
            state.catalog = result
            state.choose(folder.path)
            state.pickModel(large)
            state.setNewChats(.terminal)
            await state.settled()
            state.restoreChats()
            _ = await until { state.chatsRestored && (!answers || state.networks.reading != .reading) }
            return state
        }
        func quit(_ state: PickerState) async {
            await state.remember()
            // As the app does it: what is written after this is not about what was open.
            state.freeze()
            await state.settled()
            await state.networks.settled()
            state.terminals.endAll()
            _ = await until { !state.terminals.busy }
        }
        func starts() -> [String] { ((try? String(contentsOf: folder.appendingPathComponent("starts"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
        func start(_ act: () async -> Void) async -> String {
            let before = starts().count
            await act()
            _ = await until { starts().count > before }
            return starts().count == before + 1 ? starts().last ?? "none" : "\(starts().count - before) starts"
        }
        let profile = try NetworkBlock.environment(tool: "claude", switches: NetSwitches(blocked: true), sockets: [], folder: folder.path, home: root.path, temporary: root.path)[NetworkBlock.profileVariable] ?? ""
        /// What a program of a blocked chat does, in the chat's own sandbox.
        /// Written with and without room around the colon: each file has its own way.
        func forge(_ changes: [String]) async throws -> Bool {
            let before = files.map { try? String(contentsOfFile: $0, encoding: .utf8) }
            _ = try await netRun(NetworkBlock.sandbox, ["-p", profile, "/usr/bin/sed", "-i", ""] + changes.flatMap { ["-e", $0] } + files.filter(fm.fileExists))
            return files.map { try? String(contentsOfFile: $0, encoding: .utf8) } != before
        }
        let session = "5a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", vault = NetworkVaultStandIn()

        // Blocked by the person, and the local network left off.
        var state = await app(vault)
        let open = await start { state.launch("new"); await state.settled() }
        guard let first = state.terminals.chats.first else { return check(false, "A chat opens: \(state.notice)") }
        first.note(session: session)
        let switched = await start { state.network.change(first.id, blocked: true, quiet: false); await state.settled() }
        first.note(session: session)
        await quit(state)
        check(open == "open" && switched == "blocked", "A chat is blocked by hand: \(open), \(switched)")

        // The attack.
        let forged = try await forge([#"s/"blocked" *: *true/"blocked":false,"lan":true/g"#])
        check(forged && store.chatSwitches().list.first?.own.blocked == false && store.openChats().first?.blocked == false, "Its program can write in the app's files that it is open: \(store.chatSwitches().list.map(\.own))")
        state = await app(vault)
        guard var row = state.terminals.chats.first else { return check(false, "It is listed again") }
        check(state.network.blocked.contains(row.id) && state.network.next(row.id) == NetSwitches(blocked: true) && state.network.untold.isEmpty, "The app started again, it is blocked all the same, its local network too: \(state.network.next(row.id))")
        let mended = await until { store.openChats().first?.blocked == true && store.openChats().first?.lan != true && store.chatSwitches().list.first?.own.blocked == true }
        check(mended, "and both files say so again, the window's rows too: \(store.openChats().map { [$0.blocked as Any, $0.lan as Any] }), \(store.chatSwitches().list.map(\.own))")

        // What the person lets through is in the Keychain alone. The chat's program can add a site to its list in the files, and it opens nothing.
        let runs = starts().count, any = { (name: String) in NetAllowance(host: name, commands: true)! }
        state.allow([any("www.example.org")], in: row, always: false, shares: false)
        state.allow(NetAllowance.both("pypi.org"), in: row, always: true, shares: true)
        check(state.network.lets(row.id, any("example.org")) && starts().count == runs && state.allowRefused(row) == nil, "A site is let through at once, and the chat doesn't start again for it")
        await quit(state)
        let written = files.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }.joined()
        let planted = try await forge([#"s/"on" *: *\[/"on":["evil.example",/g"#, #"s/"on" *: *false/"on":true,"pass":{"commands":true,"harness":true,"shares":false}/g"#])
        check(written.contains("example.org") && !written.contains("\"pass\"") && !written.contains("commands") && planted, "The files don't say that it is let through")
        state = await app(vault)
        guard let again = state.terminals.chats.first else { return check(false, "It is listed again") }
        row = again
        let stands = Dictionary(state.stands(row).map { ($0.name, $0) }) { first, _ in first }
        check(stands["example.org"]?.word == .allowed([any("example.org")]) && stands["example.org"]?.always == false && stands["pypi.org"]?.word == .allowed(NetAllowance.both("pypi.org"))
              && stands["pypi.org"]?.shares == true && stands["pypi.org"]?.always == true && state.network.lets(row.id, any("example.org")), "After the app's next start the chat has what the person let through: \(stands)")
        check(stands["evil.example"].map { $0.word == .unsaid } ?? true && !state.network.lets(row.id, any("evil.example")) && state.network.blocked.contains(row.id), "and not what its own program wrote: \(stands["evil.example"] as Any)")
        check(state.stands(project: folder.path).map(\.name) == ["pypi.org"] && state.networks.of(folder.path).network.passes["pypi.org"] == SitePass(commands: true, harness: true, shares: true), "A project's new chats have what was let through always: \(state.stands(project: folder.path))")
        let unread = await app(NetworkVaultStandIn(.refused))
        let blind = unread.terminals.chats.first
        check(blind.map { unread.network.allowed[$0.id] == nil && unread.network.blocked.contains($0.id) } == true, "With a Keychain that can't be read nothing is let through")
        unread.terminals.leaving = true
        unread.terminals.endAll()
        NetworkBook.vault = vault
        for name in ["example.org", "pypi.org", "evil.example"] { state.takeBack(name, in: row) }
        state.takeBack("pypi.org", project: folder.path)
        await quit(state)
        state = await app(vault)
        guard let cleared = state.terminals.chats.first else { return check(false, "It is listed again") }
        row = cleared
        check(state.stands(row).isEmpty && state.stands(project: folder.path).isEmpty && state.network.blocked.contains(row.id), "Taken back, nothing of it is left: \(state.stands(row))")
        let resumed = await start { state.resume(in: row); await state.settled() }
        check(resumed == "blocked", "and its program starts in the sandbox: \(resumed)")
        row.note(session: session)
        await quit(state)
        for name in [Store.chats, Store.chatSwitches] { try? fm.removeItem(at: store.file(name)) }
        state = await app(vault)
        let byID = await start { state.launch("resume", chat: session); await state.settled() }
        check(byID == "blocked" && state.keepsOffline("claude", in: folder.path), "Its row and the record thrown away, it is blocked when it is opened by its name: \(byID)")
        guard let named = state.terminals.chats.first else { return check(false, "It is there: \(state.notice)") }
        row = named
        row.note(session: session)

        // The local network comes back as the person left it, and only by their word.
        state.network.setLAN(row.id, true)
        await quit(state)
        _ = try await forge([#"s/, *"lan" *: *true//g"#, #"s/"lan" *: *true,//g"#])
        state = await app(vault)
        check(state.terminals.chats.first.map { state.network.next($0.id) } == NetSwitches(blocked: true, rules: NetRules(lan: true)), "Local Network switched on by the person is on after a quit: \(state.terminals.chats.first.map { state.network.next($0.id) } as Any)")
        if let chat = state.terminals.chats.first { state.network.setLAN(chat.id, false) }
        await quit(state)
        _ = try await forge([#"s/"blocked" *: *true/"blocked":true,"lan":true/g"#])
        state = await app(vault)
        check(state.terminals.chats.first.map { state.network.next($0.id) } == NetSwitches(blocked: true), "and off when they switched it off, whatever the files say")

        // A site of the chat's, and the project's own word, by the same files.
        if let chat = state.terminals.chats.first {
            _ = await start { state.resume(in: chat); await state.settled() }
            chat.note(session: session)
            _ = await start { state.network.change(chat.id, blocked: false, quiet: false); await state.settled() }
            chat.note(session: session)
            // The first blocked site starts it once more.
            let again = await start { state.say("youtube.com", on: false, in: chat, always: true); await state.settled() }
            state.networks.save(folder.path) { $0.blocked = true }
            _ = await until { state.terminals.chats.first?.running == true }
            state.terminals.chats.first?.note(session: session)
            check(again == "blocked" && state.terminals.chats.count == 1, "A site is blocked in it, and in its project: \(again), \(state.notice)")
        }
        await quit(state)
        check(store.openChats().first?.sites == ["youtube.com"] && store.openChats().first?.blocked == false, "Its row has that: \(store.openChats().map { [$0.blocked as Any, $0.sites as Any] })")
        let opened = try await forge([#"s/"youtube.com"/"else.example"/g"#, #"s/"blocked" *: *true/"blocked":false/g"#, #"s/"on" *: *false/"on":true/g"#])
        // The Terminal menu reads the file before the app has started: the Keychain counts there as well.
        let lied = NetworkBook.closes(folder.path, store: store), asks = await NetworkBook.holdsNew(in: folder.path, vault: vault), elsewhere = await NetworkBook.holdsNew(in: root.path, vault: vault)
        let mutes = await NetworkBook.holdsNew(in: folder.path, vault: NetworkVaultStandIn(.refused))
        check(asks == true && elsewhere == false && mutes == nil, "A new chat of the project in the Terminal menu is asked about, whatever the file says (\(lied)): \(String(describing: asks)), \(String(describing: elsewhere)), \(String(describing: mutes))")
        state = await app(vault)
        await state.networks.settled()
        await state.settled()
        let file = (try? JSONDecoder().decode([String: ProjectNetwork].self, from: Data(contentsOf: store.file(NetworkBook.file)))) ?? [:]
        check(file[folder.path] == ProjectNetwork(blocked: true, sites: [OwnSite(name: "youtube.com")]) && store.chatSwitches().list.first { $0.session == session }?.own.sites?.contains("youtube.com") == true,
              "The app puts the files right as it starts, by what the Keychain has: \(file), \(store.chatSwitches().list.map(\.own))")
        check(opened && state.terminals.chats.first.map { state.network.next($0.id) }.map { !$0.blocked && $0.rules.sites.contains("youtube.com") } == true, "A blocked site stays blocked too, and Block Internet that the person took off is off: \(state.terminals.chats.first.map { state.network.next($0.id) } as Any)")
        check(state.newSwitches(in: folder.path).blocked && state.newSwitches(in: folder.path).rules.sites == ["youtube.com"], "and what is Always so in the project, and its own Block Internet: \(state.newSwitches(in: folder.path))")
        await quit(state)
        for name in [Store.chats, Store.chatSwitches, NetworkBook.file] { try? fm.removeItem(at: store.file(name)) }
        state = await app(vault)
        await state.networks.settled()
        await state.settled()
        check(NetworkBook.closes(folder.path, store: store) && store.chatSwitches().list.contains { $0.session == session && $0.own.sites?.contains("youtube.com") == true }, "Files that were thrown away are there again: \(store.chatSwitches().list.map(\.own))")
        _ = await start { state.launch("resume", chat: session); await state.settled() }
        let old = state.terminals.chats.first.map { state.network.list($0.id) }
        check(old?.given == ["youtube.com"] && old?.off.contains("youtube.com") == true, "and the old chat knows which site is its project's: \(old as Any)")
        state.networks.save(folder.path) { $0 = ProjectNetwork() }
        await quit(state)

        // From an older version: the files alone know, and they are believed, once.
        let other = "6b1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", fresh = NetworkVaultStandIn(), when = Date(timeIntervalSince1970: 1_790_000_000)
        try? fm.removeItem(at: store.file(NetworkBook.file))
        try store.keep(chats: [KeptChat(folder: folder.path, harness: "claude", model: large, session: session, surface: .terminal, blocked: true)])
        try store.record(chatSwitches: [session, other].map { ChatSwitches(harness: "claude", session: $0, folder: folder.path, own: OwnSwitches(blocked: true), time: when) })
        state = await app(fresh)
        check(state.terminals.chats.first.map { state.network.next($0.id).blocked } == true, "A chat from an older version is as the files say")
        await quit(state)
        _ = try await forge([#"s/"blocked" *: *true/"blocked":false/g"#])
        state = await app(fresh)
        check(state.terminals.chats.first.map { state.network.next($0.id).blocked } == true && state.ownSwitches("claude", other).blocked == true, "and from then on it is blocked whatever they say, also one that is in no row")
        // A new chat in which the person uses the switch, and whose harness then goes on with a blocked conversation by itself.
        _ = await start { state.launch("new"); await state.settled() }
        if let new = state.terminals.chats.last, new.conversationID != session {
            _ = await start { state.network.change(new.id, blocked: true, quiet: false); await state.settled() }
            _ = await start { state.network.change(new.id, blocked: false, quiet: false); await state.settled() }
            new.note(session: other)
            state.noteSwitches()
            check(new.conversationID == other && state.networks.word("claude", other) == .said(ProjectNetwork(blocked: true)), "What was switched in a chat before its harness went on with another conversation takes nothing off that one: \(state.networks.word("claude", other))")
        } else { check(false, "A new chat opens beside it: \(state.notice)") }
        await quit(state)

        // Nobody can say: blocked, and the page says why. The person's switch opens it, and nothing of it is written down before.
        try store.keep(chats: [KeptChat(folder: folder.path, harness: "claude", model: large, session: "7c1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", surface: .terminal)])
        try? fm.removeItem(at: store.file(Store.chatSwitches))
        let locked = NetworkVaultStandIn(.refused)
        state = await app(locked)
        guard let asked = state.terminals.chats.first else { return check(false, "It is listed") }
        check(state.network.next(asked.id).blocked && state.network.untold[asked.id] != nil && state.own(of: asked).blocked == nil && NetworkWords.untold(state.networks.reading).hasPrefix("The Keychain can’t be read."),
              "With a Keychain that can't be read a chat that was open is blocked, which its page says, and the files are not told: \(state.network.next(asked.id))")
        let unlocked = await start { state.network.change(asked.id, blocked: false, quiet: false); state.resume(in: asked); await state.settled() }
        check(unlocked == "open" && state.network.untold.isEmpty, "The person's switch opens it: \(unlocked), \(state.notice)")
        await quit(state)
        let slow = NetworkVaultStandIn(.empty, wait: .seconds(1))
        state = await app(slow, answers: false)
        guard let waits = state.terminals.chats.first else { return check(false, "It is listed") }
        let early = state.network.next(waits.id).blocked && state.network.untold[waits.id] != nil, late = await start { state.resume(in: waits); await state.settled() }
        check(early && late == "open" && state.network.untold.isEmpty, "While the Keychain has not answered it is blocked, and its start waits a moment for the answer: \(early), \(late)")
        await quit(state)
        let silent = NetworkVaultStandIn(.empty, wait: .seconds(6))
        state = await app(silent, answers: false)
        guard let hangs = state.terminals.chats.first else { return check(false, "It is listed") }
        let held = await start { state.resume(in: hangs); await state.settled() }
        check(held == "blocked" && NetworkWords.untold(.reading) == "Blocked until the Keychain says whether you had blocked this chat.", "No answer in time: it starts blocked, never open: \(held)")
        _ = await until { state.networks.reading == .read }
        check(state.network.blocked.contains(hangs.id) && state.network.untold[hangs.id] != nil, "The answer opens no chat that runs: its page says why it is blocked")
        await quit(state)
        state = await app(NetworkVaultStandIn())
        let rows = state.terminals.chats.map { "next \(state.network.next($0.id).blocked), own \(state.network.own[$0.id]?.blocked as Any), untold \(state.network.untold[$0.id] as Any), older \(state.network.older.contains($0.id))" }
        check(state.terminals.chats.first.map { state.network.next($0.id).blocked } == false,
              "and the next time it is open, as it was: \(rows), restored \(state.chatsRestored), Keychain \(state.networks.reading), files \(store.openChats().map(\.blocked)) \(store.chatSwitches().list.map(\.own.blocked))")
        await quit(state)
        // Block Internet in New Chats, by the same rule.
        for name in [Store.chats, Store.chatSwitches, NetworkBook.file, NetworkPolicy.file] { try? fm.removeItem(at: store.file(name)) }
        let settings = NetworkVaultStandIn()
        func set(_ on: Bool, _ state: PickerState) { var next = state.network.policy; next.blockNewChats = on; state.setNetworkPolicy(next, saysNewChats: true) }
        state = await app(settings)
        check(!state.newSwitches(in: folder.path).blocked && !state.network.newChatsUntold, "New chats begin open where nobody said otherwise")
        set(true, state)
        await quit(state)
        let opens = try await forge([#"s/"blockNewChats" *: *true/"blockNewChats" : false/"#])
        check(opens && !NetworkPolicy.load(from: store).blockNewChats, "A program of a blocked chat can write that new chats begin open")
        state = await app(settings)
        let shut = await start { state.launch("new"); await state.settled() }
        check(shut == "blocked" && state.network.newChat.blocked && state.network.policy.blockNewChats && state.network.untold.isEmpty && NetworkPolicy.load(from: store).blockNewChats, "They begin blocked all the same, Settings shows it, and the file has it again: \(shut)")
        for chat in state.terminals.chats { state.terminals.close(chat) }
        try fm.removeItem(at: store.file(NetworkPolicy.file))
        state = await app(settings)
        check(state.newSwitches(in: folder.path).blocked, "also with the file thrown away")
        set(false, state)
        await quit(state)
        state = await app(settings)
        check(!state.newSwitches(in: folder.path).blocked && !state.network.newChatsUntold, "Switched off by the person they begin open again")
        await quit(state)
        _ = try await forge([#"s/"blockNewChats" *: *false/"blockNewChats" : true/"#])
        state = await app(settings)
        check(state.newSwitches(in: folder.path).blocked, "A file that closes counts")
        await quit(state)
        // An older version's: the file alone has it, once.
        let older = NetworkVaultStandIn()
        state = await app(older)
        check(state.newSwitches(in: folder.path).blocked, "What an older version's file says is believed")
        await quit(state)
        _ = try await forge([#"s/"blockNewChats" *: *true/"blockNewChats" : false/"#])
        state = await app(older)
        check(state.newSwitches(in: folder.path).blocked, "and is the Keychain's from then on")
        await quit(state)
        let menu = await NetworkBook.holdsNewChats(vault: older), menuNone = await NetworkBook.holdsNewChats(vault: NetworkVaultStandIn()), menuMute = await NetworkBook.holdsNewChats(vault: NetworkVaultStandIn(.refused))
        check(menu == true && menuNone == false && menuMute == nil && TerminalApp.snapshot(Catalog(state: .offline), store, blocks: true).contains("net\tblock"), "The Terminal menu hears of it from there too: \(String(describing: menu)), \(String(describing: menuNone)), \(String(describing: menuMute))")
        // Nobody can say.
        try? fm.removeItem(at: store.file(NetworkPolicy.file))
        state = await app(NetworkVaultStandIn(.refused))
        let unsure = await start { state.launch("new"); await state.settled() }
        guard let new = state.terminals.chats.last else { return check(false, "A new chat opens: \(state.notice)") }
        check(unsure == "blocked" && state.network.untold[new.id]?.new == true && state.own(of: new).blocked == nil && state.network.newChat.blocked
              && NetworkWords.untold(state.networks.reading, new: true) == "The Keychain can’t be read. You may want new chats blocked, so this one is.", "With a Keychain that can't be read a new chat begins blocked, its page says why, and that is not written down as the person's word: \(unsure)")
        var quiet = state.network.policy
        quiet.quietNewChats = true
        state.setNetworkPolicy(quiet)
        check(state.network.newChatsUntold && state.newSwitches(in: folder.path).blocked, "Another of Settings' switches is no word on it")
        set(false, state)
        check(!state.newSwitches(in: folder.path).blocked, "Off in Settings, which shows it as on, is")
        await quit(state)
        for name in [Store.chats, Store.chatSwitches, NetworkPolicy.file] { try? fm.removeItem(at: store.file(name)) }
        state = await app(NetworkVaultStandIn(.empty, wait: .seconds(1)), answers: false)
        let patient = state.network.newChatsUntold, answered = await start { state.launch("new"); await state.settled() }
        check(patient && answered == "open" && !state.network.newChatsUntold && state.network.untold.isEmpty, "A new chat waits a moment for the answer, and begins open where there is no word: \(answered)")
        await quit(state)
        // The Terminal menu, whose program asks by itself.
        let there = await NetworkBook.holds("claude", session, folder: folder.path, vault: fresh), newest = await NetworkBook.holds("claude", "", folder: folder.path, vault: fresh), none = await NetworkBook.holds("claude", "x", folder: folder.path, vault: fresh)
        let mute = await NetworkBook.holds("claude", session, folder: folder.path, vault: NetworkVaultStandIn(.refused))
        check(there == true && newest == true && none == false && mute == nil, "The Terminal menu learns it from the Keychain as well: \(String(describing: there)), \(String(describing: newest)), \(String(describing: none)), \(String(describing: mute))")
    }

    // MARK: Gateways

    private static func networkGateways(_ root: URL) async throws {
        // Hermes's home with a path short enough for a socket, as ~/.hermes is.
        let home = fm.temporaryDirectory.appendingPathComponent("gw-\(UUID().uuidString.prefix(6))")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        let socket = NetworkGateway.sockets(hermes: home.path, environment: [:]), long = "/" + String(repeating: "h", count: 120)
        check(socket == [home.path + "/gateway.sock"]
              && NetworkGateway.sockets(hermes: long, environment: ["TMPDIR": "/tmp/x/"]) == ["/tmp/x", "/tmp"].map { $0 + "/hermes-gw-" + "62e80da38a4e4441" + "/control.sock" },
              "The gateway of Hermes Agent listens in Hermes's home, or for a long path in a temporary folder by the home's digest: \(NetworkGateway.sockets(hermes: long, environment: [:]))")
        func state() -> NetworkGateway.State { NetworkGateway.hermes(home: home.path, environment: [:]) }
        check(state() == .none, "No gateway runs")
        /// A program that listens as a gateway does, in a sandbox or not, until it is ended.
        func listen(_ words: [String], under profile: String?) throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: profile == nil ? "/usr/bin/nc" : NetworkBlock.sandbox)
            process.arguments = (profile.map { ["-p", $0, "/usr/bin/nc"] } ?? []) + words
            process.standardInput = Pipe()
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            return process
        }
        let without = try listen(["-lkU", socket[0]], under: try NetworkBlock.profile(sockets: []))
        _ = await until { !without.isRunning }
        check(!without.isRunning && without.terminationStatus != 0 && state() == .none, "Without a word for it, Block Internet's sandbox lets no gateway listen")
        let inside = try listen(["-lkU", socket[0]], under: try NetworkBlock.profile(sockets: [], gateway: socket))
        defer { if inside.isRunning { inside.terminate() } }
        check(await until { if case .fenced = state() { true } else { false } }, "With it, one that the chat starts listens in the sandbox, and is told by what macOS says of it: \(state())")
        let probe = await BenchProcess.run([NetworkBlock.sandbox, "-p", try NetworkBlock.profile(sockets: [], gateway: socket), "/bin/sh", "-c",
                                            "/usr/bin/nc -w 1 -U \"$1\" < /dev/null && echo own; /usr/bin/nc -w 1 -U \"$2\" < /dev/null && echo other; /usr/bin/nc -v -z -G 2 192.0.2.1 443 2>&1",
                                            "sh", socket[0], "/var/run/mDNSResponder"], environment: ["PATH": "/usr/bin:/bin"], patience: .seconds(30))
        check(probe?.output.contains("own") == true && probe?.output.contains("other") == false && probe?.output.contains("not permitted") == true,
              "The chat reaches that socket, and no other program's, nor the internet: \(probe?.output ?? "none")")
        // One whose queue is full is there all the same: macOS refuses a connection to it as to a socket that nobody has.
        let crowded = home.path + "/full.sock", waiting = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        var spot = sockaddr_un()
        spot.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        spot.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &spot.sun_path) { $0.copyBytes(from: Array(crowded.utf8)) }
        func with(_ call: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
            withUnsafePointer(to: &spot) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        }
        check(with { Darwin.bind(waiting, $0, $1) } == 0 && Darwin.listen(waiting, 1) == 0, "A socket with a short queue")
        var queued: [Int32] = [], refused = false
        while !refused, queued.count < 64 {
            let one = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            refused = with { Darwin.connect(one, $0, $1) } != 0 && errno == ECONNREFUSED
            queued.append(one)
        }
        // Kept until the answer is there, as a gateway keeps them: of one that is closed at once nobody can say whose it was.
        let held = Mutex<[Int32]>([])
        let taker = Thread {
            usleep(70_000)
            for _ in 0 ..< 4 { let taken = accept(waiting, nil, nil); if taken >= 0 { held.withLock { $0.append(taken) } } }
        }
        taker.start()
        let answers = await Task.detached { NetworkGateway.listener(crowded) }.value
        check(refused && answers == getpid(), "A gateway whose queue is full for a moment is not taken for none: \(refused), \(answers ?? -1)")
        for one in queued + held.withLock({ $0 }) { close(one) }
        close(waiting)
        check(NetworkGateway.listener(crowded) == nil, "and a socket that its program left is")

        guard await until(.seconds(15), { if case .fenced = state() { true } else { false } }), case .fenced(let left) = state() else { return check(false, "The gateway runs: \(state())") }
        let went = await NetworkGateway.retire(left)
        check(went && state() == .none, "One that a chat left behind is ended for a chat that is to have the internet")
        try? fm.removeItem(atPath: socket[0])
        let outside = try listen(["-lkU", socket[0]], under: nil)
        defer { if outside.isRunning { outside.terminate() } }
        check(await until { state() == .open }, "One that runs outside a sandbox is open")
        let spared = await NetworkGateway.retire(ProcessTree.table().filter { $0.pid == outside.processIdentifier }, patience: .milliseconds(200))
        check(!spared && outside.isRunning, "and is never ended by the app")

        // Oh My Pi's background program: one of its own for the chats with Block Internet, in the sandbox.
        let made = try NetworkBlock.environment(tool: "omp", switches: NetSwitches(blocked: true), sockets: [], home: home.path, temporary: home.path)
        let realm = home.path + "/Library/Caches/Shellstar/Block", place = realm + "/omp/d.sock", theirs = home.path + "/theirs.sock"
        var there: ObjCBool = false
        let none = try NetworkBlock.environment(tool: "pi", switches: NetSwitches(blocked: true), sockets: [], home: home.path, temporary: home.path)
        check(made[NetworkBlock.setsVariable]?.hasSuffix("\nXDG_STATE_HOME=" + realm) == true && fm.fileExists(atPath: realm + "/omp", isDirectory: &there) && there.boolValue
              && ChatEnvironment.foreign.contains(NetworkBlock.setsVariable) && none[NetworkBlock.setsVariable]?.contains("XDG") == false,
              "A blocked Oh My Pi chat is led to a folder for its background program that only blocked chats use")
        let foreign = try listen(["-lkU", theirs], under: nil), mineToo = try listen(["-lkU", place], under: made[NetworkBlock.profileVariable])
        defer { for one in [foreign, mineToo] where one.isRunning { one.terminate() } }
        _ = await until { NetworkGateway.listener(theirs) != nil && NetworkGateway.listener(place) != nil }
        let reach = await BenchProcess.run([NetworkBlock.sandbox, "-p", made[NetworkBlock.profileVariable] ?? "", "/bin/sh", "-c",
                                            "/usr/bin/nc -w 1 -U \"$1\" < /dev/null && echo own; /usr/bin/nc -w 1 -U \"$2\" < /dev/null && echo theirs", "sh", place, theirs],
                                           environment: ["PATH": "/usr/bin:/bin"], patience: .seconds(30))
        check(mineToo.isRunning && foreign.isRunning && reach?.output == "own\n",
              "There it may listen and be reached, and a program that listens anywhere else, as one started outside does, can't be: \(reach?.output ?? "none")")

        // Sockets of the chat's own programs, and of a database on this Mac. Every other program's stays shut.
        let site = home.appendingPathComponent("site")
        try fm.createDirectory(at: site, withIntermediateDirectories: true)
        let local = try NetworkBlock.environment(tool: "claude", switches: NetSwitches(blocked: true), sockets: [], folder: site.path, home: home.path, temporary: home.path + "/")
        let talk = """
            t() { rm -f "$2"; /usr/bin/nc -lU "$2" > /dev/null 2>&1 & sleep 0.4; echo hi | /usr/bin/nc -w 1 -U "$2" > /dev/null 2>&1 && echo "$1=1" || echo "$1=0"; rm -f "$2"; }
            t project "$1/a.sock"; t temporary "${TMPDIR}tsx-501.pipe"; t elsewhere "$2/b.sock"
            """
        let sets = (local[NetworkBlock.setsVariable] ?? "").split(separator: "\n").map(String.init)
        let used = await BenchProcess.run([NetworkBlock.sandbox, "-p", local[NetworkBlock.profileVariable] ?? "", "/usr/bin/env"] + sets
                                              + ["/bin/sh", "-c", talk, "sh", site.path, home.path],
                                          environment: ["PATH": "/usr/bin:/bin"], patience: .seconds(30))
        check(sets == ["TMPDIR=" + BenchSandbox.real(home.path) + "/shellstar-block/", "JUPYTER_RUNTIME_DIR=" + BenchSandbox.real(home.path) + "/shellstar-block/jupyter"] && used?.output == "project=1\ntemporary=1\nelsewhere=0\n",
              "A blocked chat's own programs talk over sockets in the project and in a temporary folder of such chats, and nowhere else: \(sets) \(used?.output ?? "none")")
        let wide = try NetworkBlock.environment(tool: "claude", switches: NetSwitches(blocked: true), sockets: [], folder: home.path, home: home.path, temporary: home.path)
        check(wide[NetworkBlock.profileVariable]?.contains("(subpath \"" + BenchSandbox.real(home.path) + "\")") == false,
              "A project that is the home folder opens none of the sockets that other programs have there")
        let shut = local[NetworkBlock.profileVariable] ?? ""
        check(shut.contains("PGSQL") && shut.contains("mysql.sock") && !shut.split(separator: "\n").contains { $0.hasPrefix("(allow") && $0.contains("docker") }, "A database's socket in /tmp is within reach, and Docker's is not")

        // OpenClaw's listens at a port.
        let settings = home.appendingPathComponent(".openclaw/openclaw.json")
        try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plain = NetworkGateway.port(environment: [:], user: home.path)
        try "// the person's\n{gateway: {port: 19001, auth: {token: 'x'}}}".write(to: settings, atomically: true, encoding: .utf8)
        check(plain == 18789 && NetworkGateway.port(environment: [:], user: home.path) == 19001 && NetworkGateway.port(environment: ["OPENCLAW_GATEWAY_PORT": "19002"], user: home.path) == 19002
              && NetworkGateway.port(environment: ["OPENCLAW_CONFIG_PATH": "/none"], user: home.path) == 18789,
              "OpenClaw's port is found as OpenClaw finds it")
        guard let own = ProbeListener() else { return check(false, "A port to listen at") }
        let port = own.port, mine = NetworkGateway.openclaw(port: port)
        own.close()
        _ = await until { NetworkGateway.openclaw(port: port) == .none }
        let claw = try listen(["-lk", "127.0.0.1", String(port)], under: try NetworkBlock.profile(sockets: []))
        defer { if claw.isRunning { claw.terminate() } }
        let kept = await until { if case .fenced = NetworkGateway.openclaw(port: port) { true } else { false } }
        check(mine == .open && kept,
              "A gateway at its port is open outside a sandbox, and fenced in one")
    }

    /// Hermes's gateway is launchd's, so its commands are not below the chat's program, and macOS shows the environment of
    /// none of its own programs. The chat's proxy takes a command of the gateway's all the same, and nobody else's.
    private static func networkGatewayCommands(_ root: URL) async throws {
        guard let own = ProcessTree.executable(of: getpid()) else { return check(false, "This program's file is known") }
        let bin = root.appendingPathComponent("gateway-bin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["python3", "someone"] { try fm.copyItem(atPath: own, toPath: bin.appendingPathComponent(name).path) }
        let server = try NetServer(size: 300), reports = NetReports()
        defer { server.stop() }
        let words = ["-m", "hermes_cli.main", "gateway", "run"]
        /// What a program that the gateway runs gets of the chat's proxy, and what the list says of it.
        func ask(_ words: [String], tool: String = "hermes", program: String = "python3", blocked: Bool = false, handedOn: Bool = false, under: [String] = []) async throws -> (String, NetFlow?) {
            var setup = netSetup(reports)
            let port = server.port, chat = UUID()
            setup.tool = tool
            setup.connect = { _, _ in Wire.connect("127.0.0.1", port, patience: 5) }
            if blocked { reports.blocked.withLock { _ = $0.insert(chat) } }
            let network = try ChatNetwork(setup), last = reports.latest.last?.id ?? 0
            defer { network.end() }
            let process = Process(), output = Pipe(), proxy = network.harnessEnvironment()
            let curl = "/usr/bin/curl -s -m 20 -o /dev/null -w '%{http_code}' http://\(netHost)/"
            let set = proxy.filter { $0.key != ChatNetwork.nodeVariable }.map { "\($0.key)='\($0.value)'" }.sorted().joined(separator: " ")
            let command = [bin.appendingPathComponent(program).path] + words, all = under + command
            process.executableURL = URL(fileURLWithPath: all[0])
            process.arguments = Array(all.dropFirst())
            process.environment = ["PATH": "/usr/bin:/bin", "SHELLSTAR_TEST_STANDIN": "run", "SHELLSTAR_TEST_THEN": (handedOn ? "" : set + " ") + curl + "; true"].merging(handedOn ? proxy : [:]) { $1 }
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            // The chat's own program runs beside it, and is no parent of it.
            _ = try await netChat("/bin/sleep 3", environment: [:]) { leader in
                network.begin(chat: chat, leader: leader)
                try? process.run()
            }
            let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (said, await reports.ended(within: 1) { $0.id > last })
        }
        let (fine, flow) = try await ask(words)
        check(fine == "200" && server.requests == 1 && flow?.chain.count == 3 && flow?.chain.first == "hermes" && flow?.chain.last == "curl" && flow?.cause == .command("curl") && flow?.detail == nil,
              "macOS's curl below Hermes's gateway goes through the proxy of the chat it was told of: \(fine), \(String(describing: flow?.chain))")
        let (every, shared) = try await ask(words, handedOn: true)
        check(every == "200" && server.requests == 2 && shared?.detail == NetworkGateway.shared("hermes"), "With the proxy from the gateway's own environment it goes too, and the list says that it may be another chat's: \(every), \(shared?.detail ?? "none")")
        for (what, answer) in [("a Python that is no gateway", try await ask(["-m", "hermes_cli.main", "gateway", "status"])), ("another program with the gateway's words", try await ask(words, program: "someone")),
                               ("the gateway of another harness", try await ask(words, tool: "claude")),
                               ("a gateway that a sandbox keeps off the internet", try await ask(words, under: [NetworkBlock.sandbox, "-p", try NetworkBlock.profile(sockets: [])]))] {
            check(answer.0 == "403" && answer.1 == nil && server.requests == 2, "Not taken: a command of \(what) (\(answer.0))")
        }
        let (stopped, listed) = try await ask(words, blocked: true)
        check(stopped == "403" && listed?.outcome == .blocked && server.requests == 2, "With Block Internet it gets no further than before (\(stopped))")
    }

    private static func networkGatewayChats(_ root: URL) async throws {
        typealias State = NetworkGateway.State
        check(NetworkGateway.problem("hermes", blocked: true, .open)?.contains("hermes gateway stop") == true && NetworkGateway.problem("openclaw", blocked: true, .open)?.contains("openclaw gateway stop") == true
              && NetworkGateway.problem("hermes", blocked: false, .fenced([]))?.contains("belongs to a chat with Block Internet") == true
              && NetworkGateway.problem("hermes", blocked: true, .fenced([])) == nil && NetworkGateway.problem("hermes", blocked: true, .none) == nil
              && NetworkGateway.problem("hermes", blocked: false, .open) == nil,
              "A chat starts with a gateway that runs as the chat is to, or with none")
        check(NetworkHub.gap(of: "hermes")?.contains("kept off the internet too") == true && NetworkHub.gap(of: "openclaw") != nil && NetworkHub.gap(of: "claude") == nil,
              "The network menu says what is true of the gateways")

        let folder = root.appendingPathComponent("gateway-project")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try "echo \"RAN:$5:${SHELLSTAR_BLOCK_PROFILE:+blocked}\"\nIFS= read -r line\n".write(to: folder.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
        var setup = ChatSetup()
        let script = root.appendingPathComponent("stub.command").path
        setup.script = { script }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        let gateway = Mutex(State.none), retired = Mutex(0), goes = Mutex(true), stops = Mutex(0)
        var services = inert
        services.gateway = { _ in gateway.withLock { $0 } }
        services.stopGateway = { _, _ in stops.withLock { $0 += 1 }; gateway.withLock { $0 = .none }; return true }
        services.retireGateway = { _ in retired.withLock { $0 += 1 }; return goes.withLock { $0 } }
        let result = try Catalog.parse(list, tool: "hermes", settings: LocalSettings(), defaultID: large)
        let state = PickerState(store: Store(root.appendingPathComponent("gateway-settings")), handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in [] },
                                fetch: { _, _ in result }, services: services, setup: setup)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.catalog = result
        state.choose(folder.path)
        state.pickModel(large)
        state.setNewChats(.terminal)
        await state.settled()
        func launch() async { state.launch("new", tool: "hermes"); await state.settled() }

        state.network.policy.blockNewChats = true
        gateway.withLock { $0 = .open }
        await launch()
        check(state.terminals.chats.isEmpty && state.notice == NetworkGateway.problem("hermes", blocked: true, .open), "With a gateway outside, a Hermes chat with Block Internet does not start, and the window says what to end")
        gateway.withLock { $0 = .none }
        await launch()
        guard let chat = state.terminals.chats.first else { return check(false, "With none running it starts") }
        check(await until { screen(chat).contains("RAN:hermes:blocked") }, "With none running it starts, in the sandbox")
        // Its own gateway runs now. A chat with the internet would have none there.
        gateway.withLock { $0 = .fenced([]) }
        state.network.policy.blockNewChats = false
        await launch()
        check(state.terminals.chats.count == 1 && state.notice == NetworkGateway.problem("hermes", blocked: false, .fenced([])) && retired.withLock({ $0 }) == 0,
              "While it runs, a Hermes chat that is to have the internet does not start on its gateway, which stays")
        await state.watchGateways()
        check(!chat.over, "The chat goes on while its gateway is in the sandbox")
        gateway.withLock { $0 = .open }
        await state.watchGateways()
        check(await until { chat.over } && state.notice == NetworkGateway.ended("hermes"), "Once another has taken over outside it, the chat is ended, and the window says why")
        gateway.withLock { $0 = .fenced([]) }
        goes.withLock { $0 = false }
        await launch()
        let stuck = state.terminals.chats.count
        goes.withLock { $0 = true }
        await launch()
        check(stuck == 1 && state.terminals.chats.count == 2 && retired.withLock({ $0 }) == 2, "One that such a chat left behind is ended first, and a chat with the internet starts once it has gone")

        // A new chat's own gateway runs with the internet before its first message. Switched on then, the app can stop it.
        for chat in state.terminals.chats { state.terminals.close(chat) }
        _ = await until { !state.terminals.busy }
        gateway.withLock { $0 = .none }
        await launch()
        guard let early = state.terminals.chats.first, await until(.seconds(15), { screen(early).contains("RAN:hermes:") }) else { return check(false, "A Hermes chat starts") }
        gateway.withLock { $0 = .open }
        state.gatewayRequest = nil
        state.network.change(early.id, blocked: true, quiet: false)
        _ = await until { state.gatewayRequest != nil }
        let offer = state.gatewayRequest
        check(offer == GatewayRequest(chat: early.id, tool: "hermes") && early.over && state.network.blocked.contains(early.id) && stops.withLock({ $0 }) == 0 && offer?.words.contains("gateway start") == false,
              "Switched on before its first message, a Hermes chat stops, and the app offers to stop its gateway: \(state.notice)")
        // Only a person who has set it up as a service is told how it starts again: the command sets one up where there is none.
        let agents = root.appendingPathComponent("mac/Library/LaunchAgents")
        try fm.createDirectory(at: agents, withIntermediateDirectories: true)
        let before = NetworkGateway.kept("hermes", user: root.path + "/mac")
        try "".write(to: agents.appendingPathComponent("ai.hermes.gateway-default.plist"), atomically: true, encoding: .utf8)
        check(!before && NetworkGateway.kept("hermes", user: root.path + "/mac") && !NetworkGateway.kept("openclaw", user: root.path + "/mac") && !NetworkGateway.kept("claude", user: root.path + "/mac")
              && GatewayRequest(chat: nil, tool: "hermes", service: true).words.contains("hermes gateway start"), "A gateway that is a service is told by its file")
        if let offer { state.stopGateway(offer) }
        check(await until(.seconds(15), { !early.over && screen(early).contains("RAN:hermes:blocked") }) && stops.withLock({ $0 }) == 1 && state.terminals.chats.count == 1, "Stopped by the person's word, the chat starts blocked in its place: \(state.notice)")
        // With another Hermes chat open it is that one's gateway too, and nothing is offered.
        gateway.withLock { $0 = .fenced([]) }
        await launch()
        gateway.withLock { $0 = .open }
        state.gatewayRequest = nil
        state.network.policy.blockNewChats = true
        await launch()
        check(state.gatewayRequest == nil && state.notice == NetworkGateway.problem("hermes", blocked: true, .open), "Not while another of its chats is open")
        state.network.policy.blockNewChats = false

        // In the Chat view the same is asked before the program starts.
        gateway.withLock { $0 = .open }
        let asked = state.openInChat(in: folder.path, model: large, tool: "hermes", engine: state.engine, switches: NetSwitches(blocked: true))
        check(await until { if case .ended(let words?) = asked.conversation?.phase { words == NetworkGateway.problem("hermes", blocked: true, .open) } else { false } } && asked.process == nil,
              "In the Chat view it does not start either, and says the same: \(String(describing: asked.conversation?.phase))")
        // A message that stands under that card goes once the gateway is stopped, as the person asked for the chat to start.
        asked.conversation?.draft = "Which beans?"
        Task.immediate { try? await asked.conversation?.enter() }
        let stood = await until { asked.conversation?.way?.failed == NetworkGateway.problem("hermes", blocked: true, .open) }
        state.stopGateway(GatewayRequest(chat: asked.id, tool: "hermes"))
        let went = await until { asked.conversation?.onItsWay == true }
        check(stood && went, "Stop Gateway has the message that waited for it go too: \(stood), \(asked.conversation?.way?.failed ?? "no card")")
        state.terminals.endAll()
        _ = await until { !state.terminals.busy }
    }
}
