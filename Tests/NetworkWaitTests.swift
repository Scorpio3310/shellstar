import AppKit
import Foundation
import Synchronization

// Block Internet and Quiet switched while a reply is being written: the reply is not cut off, the switch counts from the
// next message on, and whatever starts the chat's programs meanwhile takes it. The app's own launch runs, with a stand-in
// for the launcher script; the Chat view's engines are stand-ins that note what they were started with.
extension Tests {
    static func networkWaits(_ root: URL) async throws {
        networkWaitWords()
        try await networkWaitsOut(root)
        try await networkWaitsInChat(root)
        try await networkWaitsInTerminal(root)
    }

    private static func networkWaitWords() {
        let hub = NetworkHub(), chat = UUID(), on = NetSwitches(blocked: true), off = NetSwitches()
        hub.set(chat, off)
        hub.wait(chat, on, ends: true)
        check(hub.switches(of: chat) == off && hub.wanted(chat) == on && hub.next(chat) == on && hub.own[chat]?.blocked == true,
              "A switch that waits is not shown as running, is what the next start takes, and is the chat's own at once")
        hub.wait(chat, NetSwitches(blocked: true, quiet: true), ends: true)
        hub.unwait(chat)
        check(hub.waiting.isEmpty && hub.next(chat) == off && hub.own[chat] == OwnSwitches(blocked: false, quiet: false),
              "Taken back, the chat runs on as it does, and starts again so")
        hub.set(chat, on)
        hub.wait(chat, off, ends: true)
        check(hub.own[chat]?.blocked == true && hub.next(chat) == off && hub.switches(of: chat) == on,
              "Block Internet taken off is not noted before it is off: an app that goes meanwhile comes back with it")
        _ = hub.starting(chat)
        check(hub.waiting.isEmpty && hub.switches(of: chat) == off && hub.own[chat]?.blocked == false, "Whatever starts the chat's programs takes what waited")
        hub.wait(chat, on, ends: true)
        hub.forget(chat)
        check(hub.waiting.isEmpty, "A closed chat leaves nothing that waits")
        var asked: [NetSwitches] = []
        hub.restart = { asked.append($1) }
        hub.set(chat, off)
        hub.wait(chat, on, ends: true)
        hub.change(chat, blocked: true, quiet: false)
        check(asked.isEmpty, "Asked for what waits already, nothing happens")
        hub.change(chat, blocked: false, quiet: false)
        check(asked == [off], "Asked for what runs, it is taken back")
    }

    /// The app on settings of its own, with one project whose program does `plan`.
    static func networkWaitWindow(_ root: URL, _ name: String, plan: String, watched: Bool = false) async throws -> (state: PickerState, folder: URL, store: Store) {
        let base = root.appendingPathComponent(name), folder = base.appendingPathComponent("project"), store = Store(base.appendingPathComponent("settings"))
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try plan.write(to: folder.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
        let script = base.appendingPathComponent("stub.command")
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        if watched { setup.network = { NetworkWiring.Setup(report: { _ in }, upstream: { nil }) } }
        setup.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        var services = inert
        services.recorded = { _, _, _ in true }
        // Chats Take Turns asks the engine as soon as several chats are at work: this one says nothing of itself.
        services.activity = { _ in nil }
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in [] }, fetch: { _, _ in result },
                                services: services, setup: setup)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.terminals.settling = .milliseconds(40)
        state.terminals.chatMode.history = { _, _, _ in nil }
        state.terminals.chatMode.recorded = { _, _, _ in true }
        state.terminals.chatMode.trust = nil
        state.catalog = result
        state.choose(folder.path)
        state.pickModel(large)
        state.setNewChats(.terminal)
        await state.settled()
        state.restoreChats()
        _ = await networkWaitUntil { state.chatsRestored }
        return (state, folder, store)
    }
    static func networkWaitUntil(_ limit: Duration = .seconds(10), _ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while await !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    /// The last blocked site is unblocked: the chat runs on in the sandbox, and gets out of it by the restart that the page offers. While a
    /// reply is written that waits for its end.
    private static func networkWaitsOut(_ root: URL) async throws {
        let (state, folder, _) = try await networkWaitWindow(root, "waits-out", plan: "exec cat"), hub = state.network
        func until(_ done: () async -> Bool) async -> Bool { await networkWaitUntil(.seconds(20), done) }
        var runs: [(engine: FakeChatEngine, switches: NetSwitches)] = []
        state.terminals.chatMode.engine = { chat, _ in
            let engine = FakeChatEngine()
            runs.append((engine, state.network.starting(chat.id)))
            state.networkRestarts[chat.id] = nil
            return engine
        }
        let chat = OpenChat.still(folder: folder.path, model: large, tool: "claude", mode: .resume, phase: .running, title: "out"), id = chat.id
        chat.note(session: UUID().uuidString.lowercased())
        state.terminals.add(chat)
        hub.set(id, NetSwitches())
        _ = await chat.switchToChat()
        guard await until({ chat.running && chat.conversation?.phase == .running }), let conversation = chat.conversation else { return check(false, "A chat of the Chat view runs") }
        func words() -> String? { NetworkWords.held(hub.list(id), enclosed: hub.enclosed.contains(id) && !hub.wanted(id).enclosed, holds: hub.holds(id), wait: hub.waiting[id], blocked: false, over: chat.over) }
        /// Blocks a site and lets it go again: what is left is the sandbox.
        func enclose() async -> Bool {
            let count = runs.count
            state.say("video.example", on: false, in: chat, always: false)
            let held = await until { runs.count == count + 1 && conversation.phase == .running && hub.holds(id) }
            state.say("video.example", on: true, in: chat, always: false)
            await state.settled()
            return held && runs.last?.switches.enclosed == true && runs.count == count + 1 && hub.enclosed.contains(id) && !hub.wanted(id).enclosed
        }
        let first = await enclose()
        check(first && words()?.hasSuffix("need a restart to get online.") == true, "Unblocked, the chat runs on in the sandbox of the site that was, and its page says so: \(words() ?? "nothing")")
        hub.startAgain(id)
        let idle = await until { runs.count == 3 && conversation.phase == .running }
        check(idle && runs.last?.switches.enclosed == false && !hub.enclosed.contains(id) && words() == nil, "Restart starts it again without the sandbox, and nothing is said any more: \(runs.map(\.switches.enclosed))")
        let second = await enclose()
        Task { try? await conversation.send("One") }
        _ = await until { conversation.busy }
        hub.startAgain(id)
        try await Task.sleep(for: .milliseconds(200))
        let asked = await runs[3].engine.asked
        check(second && conversation.busy && runs.count == 4 && !asked.contains("stop") && hub.waiting[id] != nil && words()?.hasSuffix("get online from the next message on.") == true, "While a reply is written it waits, and the reply goes on: \(asked), \(words() ?? "nothing")")
        await runs[3].engine.say(.turnEnded(.endTurn, usage: nil))
        let later = await until { runs.count == 5 && conversation.phase == .running && hub.waiting[id] == nil }
        check(later && runs.last?.switches.enclosed == false && !hub.enclosed.contains(id) && words() == nil, "Once it has ended the chat starts again, out of the sandbox")
        state.terminals.close(chat)
    }

    private static func networkWaitsInChat(_ root: URL) async throws {
        let (state, folder, store) = try await networkWaitWindow(root, "waits-chat", plan: """
            b=open; [ -n "$SHELLSTAR_BLOCK_PROFILE" ] && b=blocked
            echo "$2:$b" >> "$3/starts"
            exec cat
            """)
        func until(_ done: () async -> Bool) async -> Bool { await networkWaitUntil(.seconds(10), done) }
        /// Each run's engine, and whether the internet was blocked for it.
        var runs: [(engine: FakeChatEngine, switches: NetSwitches)] = []
        state.terminals.chatMode.engine = { chat, _ in
            let engine = FakeChatEngine()
            runs.append((engine, state.network.starting(chat.id)))
            state.networkRestarts[chat.id] = nil
            return engine
        }
        func begun(_ name: String) async -> (OpenChat, ChatSessionController)? {
            let chat = OpenChat.still(folder: folder.path, model: large, tool: "claude", mode: .resume, phase: .running, title: name)
            chat.note(session: UUID().uuidString.lowercased())
            state.terminals.add(chat)
            state.network.set(chat.id, NetSwitches())
            _ = await chat.switchToChat()
            guard await until({ chat.running && chat.conversation?.phase == .running }), let conversation = chat.conversation else { return nil }
            return (chat, conversation)
        }
        /// Block Internet switched on while a reply is written, and the answer to its question.
        func block(_ id: UUID, quiet: Bool = false, now: Bool = false) {
            state.network.change(id, blocked: true, quiet: quiet)
            guard let request = state.blockRequest else { return check(false, "Switched on while a reply is being written, it asks") }
            state.confirmBlock(request, now: now)
        }
        func send(_ conversation: ChatSessionController, _ words: String) { Task { try? await conversation.send(words) } }
        func asked(_ run: Int) async -> [String] { runs.indices.contains(run) ? await runs[run].engine.asked : [] }

        guard let (chat, conversation) = await begun("waits") else { return check(false, "A chat of the Chat view runs") }
        let first = runs.count - 1, hub = state.network, id = chat.id
        send(conversation, "One")
        _ = await until { conversation.busy }
        hub.change(id, blocked: true, quiet: false)
        let request = state.blockRequest
        check(request == BlockRequest(chat: id, switches: NetSwitches(blocked: true), harness: "Claude Code", known: true, asks: false) && hub.waiting.isEmpty && hub.own[id]?.blocked != true
              && request?.words.contains("stays open until the reply has ended") == true && !state.enabled(.newChat),
              "Block Internet switched on while a reply is being written asks, and changes nothing yet: \(String(describing: request))")
        state.cancelBlock()
        check(state.blockRequest == nil && hub.waiting.isEmpty && hub.wanted(id) == NetSwitches(), "Cancel leaves the chat as it is")
        block(id)
        try await Task.sleep(for: .milliseconds(200))
        let quiet = await asked(first)
        check(!quiet.contains("stop") && conversation.busy && hub.waiting[id] == NetworkWait(switches: NetSwitches(blocked: true)) && !hub.blocked.contains(id),
              "Switched while a reply is being written, the reply goes on, and the chat is not said to be blocked: \(quiet)")
        await state.settled()
        check(store.chatSwitches().list.first { $0.session == chat.conversationID }?.own.blocked == true,
              "The conversation's record has it at once: an app that goes now comes back with the chat blocked")
        // What was queued meanwhile goes to the program that is blocked.
        conversation.draft = "Two"
        conversation.queue()
        await runs[first].engine.say(.turnEnded(.endTurn, usage: nil))
        let went = await until { await asked(first + 1).contains("send Two") }
        let old = await asked(first), new = await asked(first + 1)
        check(went && runs.count == first + 2 && runs[first + 1].switches == NetSwitches(blocked: true) && hub.blocked.contains(id) && hub.waiting.isEmpty
              && old.last == "stop" && !old.contains("send Two") && conversation.draft.isEmpty,
              "Once the reply has ended the program starts again, blocked, before the queued message goes: \(old), \(new), “\(conversation.draft)”")
        check(conversation.turns.count >= 2, "and the turns so far stay: \(conversation.turns.count)")

        // Taken back: nothing starts again.
        _ = await until { conversation.busy }
        hub.change(id, blocked: false, quiet: false)
        let waited = hub.waiting[id] != nil && state.blockRequest == nil && hub.blocked.contains(id)
        hub.change(id, blocked: true, quiet: false)
        let count = runs.count
        await runs[count - 1].engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await until { !conversation.busy }
        try await Task.sleep(for: .milliseconds(200))
        check(waited && hub.waiting.isEmpty && runs.count == count && hub.blocked.contains(id), "Switched back before the reply ends, the program runs on")

        // Restart Now.
        send(conversation, "Three")
        _ = await until { conversation.busy }
        hub.change(id, blocked: false, quiet: true)
        state.switchNow(id)
        let now = await until { runs.count == count + 1 && conversation.phase == .running }
        check(now && runs.last?.switches == NetSwitches(quiet: true) && hub.waiting.isEmpty && hub.quiet.contains(id) && !hub.blocked.contains(id),
              "Restart Now ends the reply and starts the program again at once")

        // A start for another reason takes what waits: the program ended by itself, another model, a move to the terminal.
        send(conversation, "Four")
        _ = await until { conversation.busy }
        block(id, quiet: true)
        await runs[count].engine.stop()
        _ = await until { if case .ended = conversation.phase { true } else { false } }
        send(conversation, "Five")
        let again = await until { await asked(count + 1).contains("send Five") }
        check(again && runs[count + 1].switches == NetSwitches(blocked: true, quiet: true) && hub.waiting.isEmpty,
              "A program that ended before the reply did is started blocked with the next message")
        _ = await until { conversation.busy }
        hub.change(id, blocked: false, quiet: false)
        await chat.restartChat(model: medium)
        check(runs.last?.switches == NetSwitches() && hub.waiting.isEmpty && !hub.blocked.contains(id) && state.networkRestarts.isEmpty,
              "Another model starts with what waits, and nothing of it is left for a later start")
        _ = await until { conversation.phase == .running }
        send(conversation, "Six")
        _ = await until { conversation.busy }
        block(id)
        await state.move(chat, to: .terminal)
        await state.settled()
        func starts() -> [String] { ((try? String(contentsOf: folder.appendingPathComponent("starts"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
        let moved = await until { !starts().isEmpty }
        check(moved && starts() == ["resume:blocked"] && hub.blocked.contains(id) && hub.waiting.isEmpty, "Moved to its terminal meanwhile, the chat is blocked there: \(starts())")
        state.terminals.close(chat)

        // A message sent in the moment between the reply's end and the start goes to the new program.
        guard let (late, talk) = await begun("late") else { return check(false, "Another chat runs") }
        state.terminals.settling = .milliseconds(300)
        let before = runs.count
        send(talk, "One")
        _ = await until { talk.busy }
        block(late.id)
        await runs[before - 1].engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await until { !talk.busy }
        send(talk, "Two")
        let landed = await until { await asked(before).contains("send Two") }, stale = await asked(before - 1)
        check(landed && !stale.contains("send Two") && runs[before].switches.blocked, "A message sent just as the reply ends waits for the blocked program: \(stale)")
        // Stop and Block, then: at once.
        hub.change(late.id, blocked: false, quiet: false)
        state.switchNow(late.id)
        // The new program, and not the one before it, which runs for a moment more once the switch is said.
        _ = await networkWaitUntil(.seconds(60)) { runs.last?.switches.blocked == false && !hub.blocked.contains(late.id) && talk.phase == .running }
        send(talk, "Three")
        let runsBefore = runs.count
        // Until the program has it: a message that is still on its way goes to the next one, which is then at work.
        _ = await networkWaitUntil(.seconds(60)) { await asked(runsBefore - 1).contains("send Three") && talk.busy }
        block(late.id, now: true)
        let stopped = await until { runs.count == runsBefore + 1 && hub.blocked.contains(late.id) && talk.phase == .running }, ended = await asked(runsBefore - 1)
        check(stopped && ended.last == "stop" && runs.last?.switches.blocked == true && hub.waiting.isEmpty, "Stop and Block ends the reply and starts the chat blocked at once: \(ended)")
        hub.change(late.id, blocked: false, quiet: false)
        let begun = await networkWaitUntil(.seconds(60)) { runs.last?.switches.blocked == false && !hub.blocked.contains(late.id) && talk.phase == .running }
        check(begun && state.blockRequest == nil && hub.waiting.isEmpty, "Without a reply under way nothing asks, and nothing waits: \(begun), asks \(state.blockRequest != nil), waits \(hub.waiting[late.id] as Any), blocked \(hub.blocked.contains(late.id)), \(talk.phase), busy \(talk.busy), replying \(late.replying), runs \(runs.count) after \(runsBefore), restarts \(state.networkRestarts), notice \(state.notice)")
        send(talk, "Four")
        // Closed while it waits.
        _ = await until { talk.busy }
        block(late.id)
        let last = runs.count
        state.confirmClose(late.id)
        _ = await until { state.terminals.chats.isEmpty }
        try await Task.sleep(for: .milliseconds(100))
        check(runs.count == last && hub.waiting.isEmpty && state.switchStarts.isEmpty,
              "A chat closed while a switch waits starts nothing: \(runs.count - last) starts, \(hub.waiting.count) waiting, \(state.switchStarts.count) under way")
    }

    private static func networkWaitsInTerminal(_ root: URL) async throws {
        let (state, folder, _) = try await networkWaitWindow(root, "waits-terminal", plan: """
            b=open; [ -n "$SHELLSTAR_BLOCK_PROFILE" ] && b=blocked
            echo "$2:$b" >> "$3/starts"
            \(console)
            """)
        let hub = state.network
        func until(_ done: () async -> Bool) async -> Bool { await networkWaitUntil(.seconds(10), done) }
        func starts() -> [String] { ((try? String(contentsOf: folder.appendingPathComponent("starts"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
        state.launch("new")
        await state.settled()
        guard await until({ state.terminals.chats.first?.running == true }), let chat = state.terminals.chats.first else { return check(false, "A chat runs in its terminal") }
        chat.note(session: "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d")
        _ = await until { screen(chat).contains("READY") }
        chat.view.send(txt: "s-work\n")
        let works = await until { chat.replying }
        hub.change(chat.id, blocked: true, quiet: false)
        if let request = state.blockRequest { state.confirmBlock(request, now: false) }
        try await Task.sleep(for: .milliseconds(200))
        check(works && starts() == ["new:open"] && hub.waiting[chat.id]?.ends == true && !hub.blocked.contains(chat.id) && chat.running,
              "In a terminal too the reply goes on: \(starts())")
        // The person is on another project when the reply ends.
        let other = root.appendingPathComponent("waits-other")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        state.choose(other.path)
        await state.settled()
        chat.view.send(txt: "s-done\n")
        let done = await until { starts().count == 2 }
        await state.settled()
        check(done && starts() == ["new:open", "resume:blocked"] && hub.blocked.contains(chat.id) && hub.waiting.isEmpty,
              "and once it has ended the chat goes on, blocked: \(starts()), \(state.notice)")
        check(state.path == other.path, "The person stays on the project they went to: \(state.path)")

        // A harness that says nothing of its turns in its terminal: the person says when.
        _ = await until { screen(chat).contains("READY") }
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                   context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        // Keys are the shown chat's.
        state.show(chat)
        _ = state.terminals.intercept(key, responder: chat.view)
        let silent = chat.mayReply
        hub.change(chat.id, blocked: false, quiet: false)
        try await Task.sleep(for: .milliseconds(200))
        let waits = hub.waiting[chat.id]
        state.switchNow(chat.id)
        let told = await until { starts().count == 3 }
        await state.settled()
        check(silent && waits == NetworkWait(switches: NetSwitches(), ends: false, before: OwnSwitches(blocked: true)) && told && starts().last == "resume:open" && hub.waiting.isEmpty,
              "A chat whose replies nobody can tell waits for the person's word: \(silent), \(starts())")
        // Blocking such a chat asks too, without the choice to wait for an end that nobody hears of.
        _ = await until { screen(chat).contains("READY") && chat.running }
        _ = state.terminals.intercept(key, responder: chat.view)
        hub.change(chat.id, blocked: true, quiet: false)
        let unknown = state.blockRequest
        if let unknown { state.confirmBlock(unknown, now: true) }
        let shut = await until { starts().count == 4 }
        await state.settled()
        check(unknown?.known == false && unknown?.title == "Block the internet for this chat now?" && shut && starts().last == "resume:blocked" && hub.blocked.contains(chat.id), "Blocked at the person's word: \(starts())")
        check(NetworkWords.waits(NetworkWait(switches: NetSwitches(), ends: false)) == "Once the chat starts again." && NetworkWords.waits(NetworkWait(switches: NetSwitches())) == "From the next message on.",
              "What waits is said under its switch")
        for each in state.terminals.chats { state.terminals.close(each) }
    }
}
