import AppKit
import Foundation
import SwiftTerm
import SwiftUI
import Synchronization

/// An engine whose program ends when a check says so, or never.
private actor SlowChatEngine: ChatEngine {
    nonisolated let harness = "claude"
    nonisolated let events: AsyncStream<ChatEvent>
    private let continuation: AsyncStream<ChatEvent>.Continuation
    private var gate: CheckedContinuation<Void, Never>?, open = false
    /// Its stream goes on after its program has gone.
    private let endless: Bool
    private(set) var sent: [String] = []
    private(set) var stopped = false
    init(endless: Bool = false) {
        self.endless = endless
        (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
    }
    func start(_ start: ChatStart) async throws {
        continuation.yield(.session(id: start.resume ?? start.named, model: start.model, permission: start.permission))
    }
    func send(_ message: ChatUserMessage) async throws { sent.append(message.text) }
    func interrupt() async {}
    func respond(to approval: String, with option: ChatApproval.Option) async throws {}
    func answer(_ question: String, with answers: [[String]]) async throws {}
    func setModel(_ model: String) async throws {}
    func setPermission(_ permission: ChatPermission) async throws {}
    func stop() async {
        stopped = true
        if !endless, !open { await withCheckedContinuation { gate = $0 } }
        guard !endless else { return }
        continuation.yield(.ended(error: nil))
        continuation.finish()
    }
    /// A turn begins, or the one that runs has ended.
    func turn(_ on: Bool) { continuation.yield(on ? .turnStarted(id: UUID().uuidString) : .turnEnded(.endTurn, usage: nil)) }
    /// The program ends now.
    func end() {
        open = true
        gate?.resume()
        gate = nil
    }
}

/// How chats use the built-in terminal: moving there and back, the keys of a Slovenian keyboard, files and Ctrl+Z.
/// What a terminal is, and how its processes begin and end, is in `terminal`.
extension Tests {
    static func terminalUse(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("terminal-use")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try resizes()
        glyphs()
        let bench = try TerminalBench(root)
        try await moves(bench)
        try await movesBack(bench)
        try await asksBeforeMoving(bench)
        try await keepsComposer(bench)
        try await tellsApart(bench)
        try await says(bench)
        steps(bench)
        try await quitsWhileMoving(bench)
        try await keys(bench)
        try await links(bench)
        try await suspends(bench)
        try await finds(bench)
        await bench.terminals.closeAll()
        try await newChatKeys(root.appendingPathComponent("new-chat"))
        try await namesAndList(root.appendingPathComponent("names"))
    }

    // MARK: What the project's list knows

    private static func namesAndList(_ root: URL) async throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let bench = try TerminalBench(root), picker = bench.picker, terminals = bench.terminals
        func earlier(_ id: String, _ title: String, _ age: TimeInterval) -> Chat { Chat(id: id, title: title, time: Date(timeIntervalSinceNow: -age)) }
        bench.records.all.withLock { $0 = ["pi": [earlier("pi-one-1", "Tidy the cart", 10)], "opencode": [earlier("ses_two", "Fix the sum", 20), earlier("ses_three", "Older", 30)]] }
        let folder = try bench.project("shop", "")
        // A row that has no name of its own, and whose conversation is known.
        let plain = bench.still(folder, "pi", session: "pi-one-1"), named = bench.still(folder, "opencode", session: "ses_two", title: "OC | Mine")
        check(SidebarWords.own(plain) == nil && SidebarWords.title(plain) == "New chat", "Pi's row has no name of its own")
        picker.choose(folder.path)
        picker.loadChats()
        check(await until { SidebarWords.title(plain) == "Tidy the cart" } && SidebarWords.title(named) == "Mine", "It takes the title the project's list has, and one that has a name keeps it: \(SidebarWords.title(plain))")

        // Resume Chat.
        await picker.settled()
        picker.show(.chats)
        let listed = picker.chatOptions
        check(listed.map(\.id) == ["pi-one-1", "ses_two", "ses_three"] && listed.map { picker.runs($0) != nil } == [true, true, false], "The list knows which conversations run in a chat here")
        check(picker.highlightedChat == listed[2].key, "and does not open with one of those chosen")
        picker.chatSearch = "fix"
        check(picker.highlightedChat == listed[1].key, "unless there is no other")
        func escape() -> Bool {
            picker.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!)
        }
        picker.chatSearching = true
        check(escape() && picker.screen == .chats && picker.chatSearch.isEmpty, "Escape gives up a search")
        picker.chatSearching = true
        check(escape() && picker.screen == .projects, "and with nothing in the field closes the sheet at once")

        // The conversation a harness names as it quits.
        let said = "\u{1B}[2J\n  Session   Fix the sum\n  Continue  opencode -s ses_three\n\n"
        check(ChatFarewell.session(said, harness: "opencode") == "ses_three" && ChatFarewell.session("To go on: pi --session 0197-aaaa-bbbb\n", harness: "pi") == "0197-aaaa-bbbb"
              && ChatFarewell.session(said, harness: "claude") == nil && ChatFarewell.session("opencode -s ses_three\n" + String(repeating: "x\n", count: 40), harness: "opencode") == nil,
              "A harness's last words name its conversation, and words further up do not")
        for (id, taken) in [("ses_three", true), ("ses_unknown", false)] {
            let last = try await bench.chat("quits-\(id)", "echo READY; read line; echo 'Continue  opencode -s \(id)'; exit 0", tool: "opencode").chat
            check(last.session == nil, "Which conversation it is, is not known while it runs")
            last.view.send(txt: "\n")
            _ = await until { last.over }
            let learned = await until(taken ? .seconds(5) : .milliseconds(500)) { last.session == id }
            check(learned == taken, "The one it names is taken where the harness has it, and only there: \(last.session ?? "-") for \(id)")
        }
        await terminals.closeAll()
    }

    // MARK: Who has the keyboard

    /// The window as it is, in one that is never shown: a chat that comes in the place of another one has the keyboard,
    /// however it came.
    private static func newChatKeys(_ root: URL) async throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let bench = try TerminalBench(root), picker = bench.picker, terminals = bench.terminals
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PickerView(state: picker))
        defer { window.contentView = nil; window.close() }
        let folder = try bench.project("shop", "echo READY; exec cat")
        picker.choose(folder.path)
        picker.pickModel(large)
        await picker.settled()
        /// The shown chat's terminal is in the window and runs, and has the keyboard, for as long as things settle.
        func keys(_ what: String) async {
            let there = await until { terminals.shown?.view.window === window && terminals.shown.map { screen($0).contains("READY") } == true }
            for _ in 0 ..< 20 {
                window.contentView?.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(20))
            }
            let chat = terminals.shown
            check(there && window.firstResponder === chat?.view && chat?.view.hasFocus == true, "\(what) has the keyboard: \(window.trace)")
            window.trace = []
        }
        picker.launch("new")
        await picker.settled()
        await keys("A new chat from the project's page")
        let first = terminals.shown
        picker.perform(.newChat)
        picker.launch("new")
        await picker.settled()
        check(terminals.chats.count == 2 && terminals.shown !== first, "New Chat from a running chat opens another")
        await keys("New Chat (⌘N) from a running chat")
        picker.perform(.newChat)
        picker.launch("new")
        await picker.settled()
        await keys("and once more")
        picker.perform(.previousChat)
        await keys("The chat before it")
        picker.perform(.nextChat)
        await keys("and the one after it")
        await terminals.closeAll()
    }
    /// A window that says it is the one in use, and notes who gets the keyboard.
    final class KeyWindow: NSWindow {
        var trace: [String] = []
        override var isKeyWindow: Bool { true }
        override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
            let done = super.makeFirstResponder(responder)
            trace.append("\(responder.map { String(describing: type(of: $0)) } ?? "nil") \(done) -> \(firstResponder.map { String(describing: type(of: $0)) } ?? "nil")")
            return done
        }
    }

    /// The window's state with a stand-in for the launcher script, and chats in a window that is never shown.
    @MainActor final class TerminalBench {
        let root: URL, store: Store, picker: PickerState
        /// The folder a chat's conversation was asked about with, last, by its shell's process: nil where the folder's
        /// newest conversation may be another chat's.
        final class Places: Sendable {
            private let last = Mutex<[pid_t: String?]>([:])
            subscript(pid: pid_t) -> String?? {
                get { last.withLock { $0[pid] } }
                set { last.withLock { $0[pid] = newValue } }
            }
        }
        let places = Places()
        /// The files a click would have opened, by name and line. Nothing is opened.
        var opened: [String] = []
        /// The conversations each harness has, in every folder.
        final class Records: Sendable { let all = Mutex<[String: [Chat]]>([:]) }
        let records = Records()
        var terminals: OpenChats { picker.terminals }
        private var windows: [NSWindow] = []

        init(_ root: URL) throws {
            self.root = root
            let home = root.appendingPathComponent("home")
            try fm.createDirectory(at: home, withIntermediateDirectories: true)
            let script = root.appendingPathComponent("stub.command")
            try stub.write(to: script, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            var setup = ChatSetup()
            setup.script = { script.path }
            setup.shell = ChatShell(path: "/bin/sh", flags: [])
            setup.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
            setup.browser = { nil }
            setup.hooks = { nil }
            setup.network = { nil }
            store = Store(root.appendingPathComponent("config"))
            let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
            var services = inert
            // A harness's conversation, as a check says it is.
            services.identify = { [places] leader, _, place in
                places[leader.pid] = .some(place)
                return nil
            }
            services.editor = { _ in nil }
            services.history = { [records] tool, _ in records.all.withLock { $0[tool] ?? [] } }
            picker = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in result }, services: services, setup: setup)
            picker.terminals.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in }, prepare: {}, notify: { _ in },
                                                   withdraw: { _ in }, awake: { $0 })
            picker.terminals.makeRoom = {}
            picker.terminals.chatMode.history = { _, _, _ in nil }
            picker.terminals.chatMode.recorded = { _, _, _ in true }
            picker.terminals.chatMode.writing = { _, _ in nil }
            picker.catalog = result
            picker.opensFile = { [weak self] url, line, _ in self?.opened.append("\(url.lastPathComponent) \(line.map(String.init) ?? "-")") }
        }
        func project(_ name: String, _ plan: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try plan.write(to: url.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
            return url
        }
        /// A chat in the window's terminal whose program has said READY.
        func chat(_ name: String, _ plan: String, tool: String? = nil) async throws -> (chat: OpenChat, folder: URL) {
            let url = try project(name, plan), before = terminals.chats.count
            picker.choose(url.path)
            picker.pickModel(large)
            await picker.settled()
            picker.launch("new", tool: tool)
            await picker.settled()
            let began = await until { terminals.chats.count > before }
            guard began, let chat = terminals.shown else { fatalError("FAILED: \(name) did not start") }
            place(chat)
            _ = await until { screen(chat).contains("READY") }
            return (chat, url)
        }
        func place(_ chat: OpenChat) {
            let (window, _) = host(chat, in: terminals)
            window.makeFirstResponder(chat.view)
            windows.append(window)
        }
        /// A running chat in its terminal that has no program, for what the window says of it.
        /// A chat made by hand. The network is told of it, as by every start in the app: it would start blocked otherwise.
        func add(_ chat: OpenChat) {
            picker.network.set(chat.id, NetSwitches())
            terminals.add(chat)
        }
        func still(_ folder: URL, _ tool: String, _ phase: OpenChat.Phase = .running, activity: ChatActivity? = nil, session: String? = nil,
                   title: String = "") -> OpenChat {
            let chat = OpenChat.still(folder: folder.path, model: large, tool: tool, phase: phase, title: title, activity: activity)
            if let session { chat.note(session: session) }
            add(chat)
            return chat
        }
        /// A chat in the Chat view, on `engine`, whose conversation can go on in the terminal.
        func conversing(_ name: String, _ engine: SlowChatEngineBox) async throws -> OpenChat {
            let url = try project(name, "echo READY; exec cat")
            terminals.chatMode.engine = { _, start in engine.start(start) }
            terminals.chatMode.recorded = { _, _, _ in true }
            let chat = OpenChat.still(folder: url.path, model: large, tool: "claude", phase: .running, activity: .idle)
            chat.note(session: "4b3a2918-0f7e-4d6c-9b5a-" + String(format: "%012x", abs(name.hashValue) % 0xFFFF_FFFF_FFFF))
            add(chat)
            // Choosing the project shows its page.
            picker.choose(url.path)
            picker.pickModel(large)
            await picker.settled()
            picker.show(chat)
            _ = await chat.switchToChat()
            _ = await until { chat.running }
            return chat
        }
        /// A key as the window's monitor hands it on: the chat first, then the window. Whether the chat took it.
        @discardableResult func press(_ chat: OpenChat, _ typed: String, _ plain: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: chat.view.window?.windowNumber ?? 0, context: nil, characters: typed,
                                         charactersIgnoringModifiers: plain, isARepeat: false, keyCode: code)!
            let taken = terminals.intercept(event, responder: chat.view)
            if !taken { chat.view.window?.sendEvent(event) }
            return taken
        }
    }
    /// Hands one engine to every run a check starts, and keeps how each was started.
    @MainActor final class SlowChatEngineBox {
        fileprivate var engine: SlowChatEngine
        private(set) var starts: [ChatStart] = []
        fileprivate init(_ engine: SlowChatEngine) { self.engine = engine }
        func start(_ start: ChatStart) -> any ChatEngine {
            starts.append(start)
            return engine
        }
    }

    // MARK: Between the Chat view and the terminal

    /// While the Chat view's program is being ended, the chat has not ended: Resume there started its conversation twice.
    private static func moves(_ bench: TerminalBench) async throws {
        let picker = bench.picker, terminals = bench.terminals
        let box = SlowChatEngineBox(SlowChatEngine()), chat = try await bench.conversing("moves", box), id = chat.session
        let moving = Task { await picker.move(chat, to: .terminal) }
        _ = await until { chat.moving == .terminal }
        check(chat.moving == .terminal && !chat.over && !ChatEndBar.shown(chat) && !ChatDetail.asks(picker, chat) && chat.status == "Starting"
              && SidebarMood.of(chat) == .starting, "A chat on its way to the terminal has not ended: no bar offers to go on with it")
        for (name, press) in [("Resume", { picker.resume(in: chat) }), ("New Chat", { picker.restart(chat) })] {
            picker.notice = ""
            press()
            await picker.settled()
            check(terminals.chats.count == 1 && chat.moving == .terminal && picker.notice == OpenChat.stillMoving, "\(name) waits until the chat has moved")
        }
        check(await chat.switchToTerminal() == .refused(OpenChat.stillMoving), "So does another move")
        check(terminals.quitQuestion == "Quit and end 1 running chat?", "A quit asks about it")
        await box.engine.end()
        await moving.value
        check(terminals.chats.count == 1 && chat.moving == nil && chat.surface == .terminal && !chat.over && chat.mode == .resume && chat.session == id,
              "Once the program has gone, the conversation goes on in the terminal, in one chat")
        terminals.close(chat)

        // A program that nothing ends, and a stream that never does, keep the chat no longer than the app is patient.
        for (name, engine) in [("moves-stuck", SlowChatEngine()), ("moves-endless", SlowChatEngine(endless: true))] {
            let chat = try await bench.conversing(name, SlowChatEngineBox(engine))
            chat.conversation?.patience = .milliseconds(300)
            let clock = ContinuousClock(), from = clock.now
            let moving = Task { await picker.move(chat, to: .terminal) }
            let began = await until(.seconds(5)) { chat.moving == .terminal }
            let moved = await until(.seconds(5)) { chat.moving == nil && chat.surface == .terminal && !chat.over }
            check(began && moved, "\(name): a chat whose program does not end moves all the same, after \(clock.now - from)")
            await engine.end()
            await moving.value
            terminals.close(chat)
        }
        // Resume, restart and a new start work again after a move that led nowhere.
        let lost = try await bench.conversing("moves-lost", SlowChatEngineBox({ let engine = SlowChatEngine(); Task { await engine.end() }; return engine }()))
        try fm.removeItem(atPath: lost.folder)
        await picker.move(lost, to: .terminal)
        check(lost.moving == nil && lost.over && ChatEndBar.shown(lost) && !picker.notice.isEmpty, "A move that cannot start the terminal leaves the bar with Resume, and says why")
        terminals.close(lost)
        await terminals.closeAll()
    }

    /// From the terminal: a message sent while its programs are being ended waits for the conversation's turns.
    private static func movesBack(_ bench: TerminalBench) async throws {
        let terminals = bench.terminals
        let url = try bench.project("back", "echo READY; exec cat"), box = SlowChatEngineBox(SlowChatEngine()), id = "4b3a2918-0f7e-4d6c-9b5a-1e2d3c4b5a70"
        let gate = AsyncStream.makeStream(of: Void.self), kept = terminals.chatMode
        terminals.chatMode.engine = { _, start in box.start(start) }
        terminals.chatMode.retire = { _ in for await _ in gate.stream { break } }
        terminals.chatMode.history = { _, _, _ in
            ChatHistory(turns: [ChatTurn(id: "before", items: [ChatItem(id: "said", content: .user(ChatUserMessage(text: "Earlier words")))])])
        }
        terminals.chatMode.recorded = { _, _, _ in false }
        let chat = OpenChat.still(folder: url.path, model: large, tool: "claude", phase: .running, activity: .idle)
        chat.note(session: id)
        bench.add(chat)
        let moving = Task { await chat.switchToChat() }
        _ = await until { chat.conversation != nil }
        guard let conversation = chat.conversation else { check(false, "The chat goes to the Chat view"); return }
        let sending = Task { try? await conversation.send("Next words") }
        try await Task.sleep(for: .milliseconds(100))
        check(chat.moving == .chat && box.starts.isEmpty, "A message sent while the terminal's programs are being ended starts nothing yet")
        gate.continuation.yield()
        _ = await moving.value
        _ = await sending.value
        let sent = await box.engine.sent
        check(box.starts.count == 1 && box.starts.first?.resume == nil && box.starts.first?.named == id
              && conversation.turns.contains { $0.id == "before" } && sent == ["Next words"],
              "It goes once the turns so far are read and it is known whether there is a conversation to go on with")
        await box.engine.end()
        terminals.close(chat)

        // Closed meanwhile, the message that waited starts no program for a chat that is gone.
        let other = SlowChatEngineBox(SlowChatEngine()), second = AsyncStream.makeStream(of: Void.self)
        terminals.chatMode.engine = { _, start in other.start(start) }
        terminals.chatMode.retire = { _ in for await _ in second.stream { break } }
        let closed = OpenChat.still(folder: url.path, model: large, tool: "claude", phase: .running, activity: .idle)
        closed.note(session: id)
        bench.add(closed)
        let leaving = Task { await closed.switchToChat() }
        _ = await until { closed.conversation != nil }
        let gone = closed.conversation, waiting = Task { try? await gone?.send("Too late") }
        try await Task.sleep(for: .milliseconds(50))
        terminals.close(closed)
        second.continuation.yield()
        _ = await leaving.value
        _ = await waiting.value
        check(other.starts.isEmpty, "A chat closed on its way to the Chat view starts no program, also not for a message that waited")
        terminals.chatMode = kept
        await terminals.closeAll()
    }

    /// A reply that is being written is lost with the program that writes it: a move asks first, and can wait for its end.
    private static func asksBeforeMoving(_ bench: TerminalBench) async throws {
        let picker = bench.picker, terminals = bench.terminals, settling = terminals.settling
        terminals.settling = .milliseconds(50)
        defer { terminals.settling = settling }
        let box = SlowChatEngineBox(SlowChatEngine()), engine = box.engine
        await engine.end()
        let chat = try await bench.conversing("asks", box)
        await engine.turn(true)
        _ = await until { chat.replying }
        picker.perform(.chatView)
        let asked = picker.moveRequest, stopped = await engine.stopped
        check(asked == MoveRequest(chat: chat.id, surface: .terminal, harness: "Claude Code", known: true, asks: false) && !stopped
              && chat.surface == .chat && chat.moving == nil, "⌘J while a reply is being written asks, and stops nothing yet")
        check(asked?.title == "Move when the reply ends?" && asked?.words.contains("still replying") == true && !picker.enabled(.newChat),
              "The question says what is lost, and is answered before anything else")
        picker.cancelMove()
        check(picker.moveRequest == nil && !chat.movesLater && chat.surface == .chat, "Cancel leaves the chat as it is")

        // The reply ends before the person answers: nothing is lost any more, so the question goes and the chat moves.
        let soon = SlowChatEngineBox(SlowChatEngine())
        await soon.engine.end()
        let early = try await bench.conversing("asks-ends", soon)
        await soon.engine.turn(true)
        _ = await until { early.replying }
        picker.requestMove(early, to: .terminal)
        check(picker.moveRequest != nil, "The question is up")
        await soon.engine.turn(false)
        check(await until { early.surface == .terminal && early.moving == nil && !early.over } && picker.moveRequest == nil,
              "When the reply ends meanwhile, the question goes and the chat moves")
        // What the terminal said of the move is not said twice in the Chat view, which says it over the composer.
        picker.notice = ChatSurface.prefill(early.harness) ?? ""
        terminals.show(early)
        await picker.move(early, to: .chat)
        check(early.surface == .chat && early.conversation?.notice == ChatSurface.prefill(early.harness) && picker.notice.isEmpty,
              "Back in the Chat view the words about the move stand over the composer alone: \(picker.notice)")
        await soon.engine.end()
        terminals.close(early)
        terminals.show(chat)

        picker.requestMove(chat, to: .terminal)
        if let asked = picker.moveRequest { picker.confirmMove(asked, now: false) }
        check(chat.movesLater && picker.title(.chatView) == "Stay in Chat View" && chat.surface == .chat, "Told to wait, the chat says so in the menu")
        picker.perform(.chatView)
        check(!chat.movesLater && picker.moveRequest == nil && picker.title(.chatView) == "Show in Terminal", "The next press takes it back")
        await engine.turn(false)
        _ = await until { !chat.replying }
        try await Task.sleep(for: .milliseconds(250))
        check(chat.surface == .chat, "and the chat stays when the reply ends")

        // Told to wait again, and the person goes on to another project's chat.
        await engine.turn(true)
        _ = await until { chat.replying }
        picker.requestMove(chat, to: .terminal)
        if let asked = picker.moveRequest { picker.confirmMove(asked, now: false) }
        let (other, _) = try await bench.chat("asks-other", "echo READY; exec cat")
        picker.notice = ""
        check(chat.movesLater && chat.surface == .chat && terminals.shown === other, "The chat waits while the person works elsewhere")
        await engine.turn(false)
        let moved = await until { chat.surface == .terminal && chat.moving == nil && !chat.over }
        await picker.settled()
        check(moved && !chat.movesLater, "Once the reply has ended the chat moves")
        check(terminals.shown === other && picker.path == other.folder && picker.notice.isEmpty, "and leaves the person where they are: \(terminals.shown?.name ?? "none"), \(picker.path), \(picker.notice), \(picker.projects.map(\.name))")
        terminals.close(chat)

        // Now, at the person's word, a message that waits its turn counts as a reply.
        let second = SlowChatEngineBox(SlowChatEngine()), third = second.engine
        await third.end()
        let now = try await bench.conversing("asks-now", second)
        await third.turn(true)
        _ = await until { now.replying }
        await ChatComposer.typeInTerminal("/doctor", state: picker, chat: now)
        check(now.surface == .chat && now.conversation?.draft == "/doctor" && now.conversation?.refusal?.hasSuffix("Send it once the reply has ended.") == true,
              "A command only the terminal has does not stop the reply: it waits in the field")
        await third.turn(false)
        check(await until { !now.replying && now.conversation?.refusal == nil }, "and once the reply has ended, the chat no longer says to wait for it")
        await third.turn(true)
        _ = await until { now.replying }
        picker.requestMove(now, to: .terminal)
        if let asked = picker.moveRequest { picker.confirmMove(asked, now: true) }
        check(await until { now.surface == .terminal && now.moving == nil && !now.over }, "Stop and Move moves at once")
        terminals.close(now)

        // With no reply to stop the chat moves for the command, which is typed into this chat and no other one there.
        let fourth = SlowChatEngineBox(SlowChatEngine())
        await fourth.engine.end()
        let typed = try await bench.conversing("asks-typed", fourth)
        let typing = Task { await ChatComposer.typeInTerminal("/doctor", state: picker, chat: typed) }
        _ = await until { typed.surface == .terminal && typed.moving == nil }
        let near = bench.still(URL(fileURLWithPath: typed.folder), "claude")
        terminals.show(near)
        await typing.value
        check(await until(.seconds(3)) { screen(typed).contains("/doctor") } && terminals.shown === near && !screen(near).contains("/doctor"),
              "It is typed into the chat it was written in, also when the person looks at another one of the project")
        for chat in [typed, near] { terminals.close(chat) }

        // The other way, and what each harness lets the app know.
        let place = try bench.project("asks-terminal", ""), id = "4b3a2918-0f7e-4d6c-9b5a-1e2d3c4b5a71"
        let unbegun = bench.still(place, "claude", activity: .waiting(ChatCall(text: "Trust this folder?")))
        check(!unbegun.replying, "A chat that asks something before its first turn has no reply to lose")
        terminals.close(unbegun)
        // This one has worked on a turn, and then asks.
        let waiting = bench.still(place, "claude", session: id)
        waiting.view.feed(text: "\u{1B}]7501;state=working:app=claude-code\u{1B}\\")
        check(await until { waiting.activity == .working && waiting.replying }, "One at work on a turn has")
        waiting.view.feed(text: "\u{1B}]7501;state=blocked:app=claude-code:kind=permission\u{1B}\\")
        check(await until { if case .waiting = waiting.activity { waiting.replying } else { false } }, "and still has as it asks: \(String(describing: waiting.activity))")
        picker.requestMove(waiting, to: .chat)
        check(picker.moveRequest?.asks == true && picker.moveRequest?.words.contains("waiting for your answer") == true && waiting.surface == .terminal,
              "A chat that waits for an answer is asked about too, on its way from the terminal")
        picker.cancelMove()
        let silent = bench.still(place, "goose", session: "20261221_1")
        check(!silent.mayReply, "A harness that says nothing of its turns has no reply to lose before the first message")
        terminals.show(silent)
        let returned = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                        characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        _ = silent.intercept(returned)
        picker.requestMove(silent, to: .chat)
        check(picker.moveRequest?.known == false && picker.moveRequest?.title == "Move this chat now?" && silent.surface == .terminal,
              "After one the app cannot tell, and asks without offering to wait")
        picker.cancelMove()
        for chat in [waiting, silent] { terminals.close(chat) }
        await terminals.closeAll()
    }

    /// What the composer holds goes with the chat to its terminal and back, and through a quit there.
    private static func keepsComposer(_ bench: TerminalBench) async throws {
        let picker = bench.picker, terminals = bench.terminals
        let box = SlowChatEngineBox(SlowChatEngine()), engine = box.engine
        await engine.end()
        let chat = try await bench.conversing("composer", box), id = chat.session
        picker.restoreChats()
        await engine.turn(true)
        _ = await until { chat.replying }
        // A file dropped on the chat is on its way at once: Return waits for it.
        if let conversation = chat.conversation {
            let notes = URL(fileURLWithPath: chat.folder).appendingPathComponent("notes.txt")
            try Data("notes".utf8).write(to: notes)
            check(chat.drop([notes]) && ChatAdding.busy(conversation), "A dropped file is known to be on its way")
            check(await ChatAdding.done(conversation) && conversation.attachments.map(\.path) == [notes.path], "and goes with the message")
        }
        let picture = URL(fileURLWithPath: chat.folder).appendingPathComponent("shot.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: picture)
        chat.conversation?.queued = [ChatQueuedMessage(text: "First"), ChatQueuedMessage(text: "Second")]
        chat.conversation?.draft = "Half a thought"
        chat.conversation?.attachments = [ChatAttachment(path: picture.path, kind: .image)]
        func held(_ conversation: ChatSessionController?) -> Bool {
            conversation?.draft == "Half a thought" && conversation?.attachments.map(\.path) == [picture.path]
                && conversation?.attachments.first?.kind == .image && conversation?.queued.map(\.text) == ["First", "Second"]
        }
        picker.requestMove(chat, to: .terminal)
        check(picker.moveRequest?.words.contains("Your 2 queued messages are not sent then: they wait in the Chat view") == true,
              "The question before a move says what becomes of queued messages")
        if let asked = picker.moveRequest { picker.confirmMove(asked, now: true) }
        let there = await until { chat.surface == .terminal && chat.moving == nil && !chat.over }
        check(there, "The chat is in its terminal")
        // A turn the harness's records may not have: a reply that was stopped, as far as it came.
        let words = [ChatItem(id: "asked", content: .user(ChatUserMessage(text: "Write a poem"))),
                     ChatItem(id: "half", content: .assistant(ChatText(text: "Half a poem", streaming: false)))]
        chat.leftChatView?.turns = [ChatTurn(id: "stopped", items: words, stop: .cancelled)]
        picker.freeze()
        await picker.settled()
        let kept = bench.store.openChats()
        check(kept.first?.composer?.draft.text == "Half a thought" && kept.first?.composer?.queued.map(\.text) == ["First", "Second"],
              "A quit while it is there keeps what the composer held")
        check(kept.first?.turns?.map(\.reply) == ["Half a poem"] && kept.first?.turns?.first?.stop == "cancelled",
              "and a stopped reply's words: \(String(describing: kept.first?.turns))")
        let left = chat.leftChatView
        chat.leftChatView?.session = "4b3a2918-0f7e-4d6c-9b5a-1e2d3c4b5a99"
        check(PickerState.lasting(chat) == nil, "but not another conversation's")
        chat.leftChatView = left
        picker.thaw()
        let back = SlowChatEngineBox(SlowChatEngine())
        terminals.chatMode.engine = { _, start in back.start(start) }
        picker.notice = OpenChat.stillMoving
        await picker.move(chat, to: .chat)
        check(picker.notice.isEmpty, "Once a chat has moved, the window no longer says that it does: \(picker.notice)")
        check(chat.surface == .chat && held(chat.conversation) && chat.heldComposer == nil && chat.session == id,
              "Back in the Chat view the draft, the picture and both queued messages are there again")
        await back.engine.end()
        await terminals.closeAll()

        // The next start: the chat's row is in its terminal, and has them for the Chat view.
        let again = OpenChats()
        again.chatMode = terminals.chatMode
        again.chatMode.engine = { _, start in back.start(start) }
        again.restore(kept)
        guard let row = again.chats.first else { check(false, "The chat is listed again"); return }
        bench.picker.network.set(row.id, NetSwitches())
        check(row.surface == .terminal, "After a start it is listed in its terminal")
        _ = await row.switchToChat()
        check(held(row.conversation), "and has them again once it is in the Chat view")
        await again.closeAll()
    }

    // MARK: Whose conversation

    /// With two chats of a harness in a folder, neither takes the other's conversation for its own.
    private static func tellsApart(_ bench: TerminalBench) async throws {
        let picker = bench.picker, terminals = bench.terminals
        let place = try bench.project("apart", "echo READY; exec cat")
        picker.choose(place.path)
        picker.pickModel(large)
        await picker.settled()
        // Mistral Vibe says nowhere which conversation runs.
        let first = bench.still(place, "vibe", .ended(0), title: "First")
        check(picker.newestIsOwn(first) && picker.goesOn(first), "Alone in its folder, an ended chat goes on with the newest conversation there")
        let second = bench.still(place, "vibe", title: "Second")
        check(!picker.newestIsOwn(first), "With another one there, the newest may be that one's")
        picker.resume(in: first)
        await picker.settled()
        check(picker.screen == .chats && !picker.notice.isEmpty && first.over && terminals.chats.count == 2,
              "Resume opens the list of earlier chats then, and starts nothing by itself")
        picker.show(.projects)
        terminals.close(second)
        check(!picker.newestIsOwn(first), "Also once the other one is closed: what it said last is still the newest")
        check(!picker.resumesElsewhere(first), "Resume with Another Model, which could only guess, is not offered")
        terminals.close(first)

        // Continue on the project's page, while one runs that the app cannot name.
        let running = bench.still(place, "vibe")
        terminals.show(nil)
        picker.choose(place.path)
        await picker.settled()
        picker.uses[place.path] = "vibe"
        picker.continueLast()
        await picker.settled()
        check(picker.screen == .chats && terminals.chats.count == 1 && !picker.notice.isEmpty, "Continue does not open what may run already")
        picker.uses[place.path] = nil
        picker.show(.projects)
        terminals.close(running)

        // OpenCode's is the one that changed last in the folder: not to be asked for while, or after, two were there.
        let (one, _) = try await bench.chat("apart-one", "echo READY; exec cat", tool: "opencode")
        guard let alone = one.process else { check(false, "The chat has a process"); return }
        await picker.identify(one)
        check(bench.places[alone.pid] == .some(one.folder), "One OpenCode chat in a folder is told by the folder")
        let beside = bench.still(URL(fileURLWithPath: one.folder), "opencode")
        await picker.identify(one)
        check(bench.places[alone.pid] == .some(nil), "Two are not")
        terminals.close(beside)
        await picker.identify(one)
        check(bench.places[alone.pid] == .some(nil), "nor the one that is left, as long as it runs")
        let (qwens, _) = try await bench.chat("apart-one", "echo READY; exec cat", tool: "qwen")
        _ = bench.still(URL(fileURLWithPath: one.folder), "qwen")
        guard let asked = qwens.process else { check(false, "The chat has a process"); return }
        await picker.identify(qwens)
        check(bench.places[asked.pid] == .some(one.folder), "Qwen Code says itself which is whose, however many there are")
        terminals.close(one)
        try qwen(bench.root)
        await terminals.closeAll()
    }

    /// Qwen Code's own word on which process has which conversation.
    private static func qwen(_ temp: URL) throws {
        let root = temp.appendingPathComponent("qwen-home"), folder = "/Users/someone/shop"
        let chats = root.appendingPathComponent("projects/\(Sessions.folderName(folder))/chats")
        try fm.createDirectory(at: chats, withIntermediateDirectories: true)
        guard let me = ProcessTree.entry(getpid()) else { check(false, "This process is in the table"); return }
        let began = Double(me.started) / 1_000_000
        func write(_ id: String, pid: pid_t, at time: Double, said: Bool = true) throws {
            let record: [String: Any] = ["schema_version": 1, "pid": Int(pid), "proc_start": NSNull(), "session_id": id, "work_dir": folder, "started_at": time]
            try JSONSerialization.data(withJSONObject: record).write(to: chats.appendingPathComponent(id + ".runtime.json"))
            if said { try "{}\n".write(to: chats.appendingPathComponent(id + ".jsonl"), atomically: true, encoding: .utf8) }
        }
        let ids = (1 ... 5).map { "4b3a2918-0f7e-4d6c-9b5a-00000000000\($0)" }
        func found() -> String? { QwenStore.session(of: me, in: folder, at: root) }
        check(found() == nil, "Without a word of Qwen Code's there is no conversation")
        try write(ids[0], pid: 1, at: began + 5)
        try write(ids[1], pid: me.pid, at: began - 3600)
        check(found() == nil, "Nor from another process, or an earlier one with the same number")
        try write(ids[2], pid: me.pid, at: began + 1)
        check(found() == ids[2], "The one its process wrote is the chat's")
        try write(ids[3], pid: me.pid, at: began + 2)
        check(found() == ids[3], "After /clear the newest is")
        try write(ids[4], pid: me.pid, at: began + 3, said: false)
        check(found() == nil, "One with nothing written down is none to go on with")
    }

    // MARK: What the terminal says

    private static func says(_ bench: TerminalBench) async throws {
        let terminals = bench.terminals
        let (chat, folder) = try await bench.chat("says", "printf '\\033]0;Cart fix\\007'; echo READY; read line; printf '\\033]0;\\007'; exit 0")
        terminals.show(nil)
        chat.view.feed(text: "\u{1B}]99;i=opentui-notifications:p=?;\u{1B}\\")
        try await Task.sleep(for: .milliseconds(200))
        check(!chat.attention, "A program that asks whether the terminal shows notifications does not call the person")
        chat.view.feed(text: "\u{1B}]99;i=1;Needs you\u{1B}\\")
        check(await until(.seconds(3)) { chat.attention } && chat.call?.text == "Needs you", "One that sends a notification does")
        check(chat.title == "Cart fix", "The chat has its program's title")
        chat.view.send(txt: "\n")
        check(await until { chat.over } && chat.title == "Cart fix", "and keeps it when the program takes it away as it quits")
        check(folder.path == chat.folder, "It ran in its folder")
        terminals.close(chat)
        check(SidebarWords.unmarked("[ ! ] Action Required | Create file", harness: "codex") == "Create file"
              && SidebarWords.unmarked("[ . ] Action Required", harness: "codex").isEmpty
              && SidebarWords.unmarked("[ ! ] Action Required | Create file", harness: "claude") == "[ ! ] Action Required | Create file",
              "Codex's words for a chat that waits are not its name")
        let shop = bench.root.appendingPathComponent("shop")
        for (title, name) in [("say hi | shop", "say hi"), ("[ ! ] Action Required | say hi | shop", "say hi"), ("say hi | other", "say hi | other"), ("shop", nil)] as [(String, String?)] {
            let codex = bench.still(shop, "codex", title: title)
            check(SidebarWords.own(codex) == name, "Codex's row does not say the project's name again: \(SidebarWords.own(codex) ?? "-") for \(title)")
            terminals.close(codex)
        }
        let open = bench.still(shop, "opencode", session: "ses_one", title: "OC | Say READ.")
        check(ChatWriters.here(open).contains("“Say READ”. Close"), "A refusal names the other chat as its row does: \(ChatWriters.here(open))")
        terminals.close(open)

        for theme in [TerminalTheme.light, .dark] {
            let view = OpenChat.still(folder: "/p", model: "m", phase: .running).view
            theme.apply(to: view)
            check(TerminalTheme.contrast(theme.text, theme.selection) >= 4.5 && view.selectedTextForegroundColor == TerminalTheme.color(theme.text),
                  "Selected text can be read: \(TerminalTheme.contrast(theme.text, theme.selection))")
        }
    }

    /// Show Next Chat goes down the sidebar, and round.
    private static func steps(_ bench: TerminalBench) {
        let picker = bench.picker, terminals = bench.terminals
        let chats = ["steps-a", "steps-b", "steps-a", "steps-a"].compactMap { name in try? bench.still(bench.project(name, ""), "claude", title: name) }
        let order = picker.sidebar.flatMap(\.chats).map(\.id)
        check(order.count == 4 && order != chats.map(\.id), "The sidebar has an order of its own")
        terminals.show(terminals.chats.first { $0.id == order[0] })
        var down = [order[0]], up: [OpenChat.ID] = []
        for _ in 0 ..< 4 { picker.perform(.nextChat); if let id = terminals.shownID { down.append(id) } }
        for _ in 0 ..< 4 { picker.perform(.previousChat); if let id = terminals.shownID { up.append(id) } }
        check(down == order + [order[0]] && up == order.reversed(), "Show Next Chat goes down it, and Show Previous Chat up")
        for chat in chats { terminals.close(chat) }
    }

    /// The app quits while a chat moves: it waits for the program that is being ended, and the chat comes back.
    private static func quitsWhileMoving(_ bench: TerminalBench) async throws {
        let picker = bench.picker, terminals = bench.terminals
        let box = SlowChatEngineBox(SlowChatEngine()), chat = try await bench.conversing("quits", box), id = chat.session
        picker.restoreChats()
        // One with nothing in it would not be kept.
        chat.conversation?.draft = "Not sent yet"
        await picker.remember()
        await picker.settled()
        check(bench.store.openChats().map(\.session) == [id], "The open chat is kept while it runs")
        let moving = Task { await picker.move(chat, to: .terminal) }
        _ = await until { chat.moving == .terminal }
        picker.freeze()
        await picker.settled()
        check(bench.store.openChats().map(\.session) == [id], "A quit while a chat moves keeps the chat for the next start")
        let closing = Task { await terminals.closeAll() }
        try await Task.sleep(for: .milliseconds(150))
        check(terminals.busy && terminals.chats.isEmpty, "A quit waits for the program that a move is ending")
        await box.engine.end()
        await closing.value
        await moving.value
        await picker.settled()
        check(!terminals.busy && terminals.chats.isEmpty, "Then it goes, and the move opens nothing")
        picker.thaw()
        for chat in terminals.chats { terminals.close(chat) }
        // What ran has gone, and the terminal has not begun yet.
        let between = bench.still(URL(fileURLWithPath: chat.folder), "claude", session: id)
        await picker.remember()
        between.leftChat()
        between.moving = .terminal
        await picker.remember()
        await picker.settled()
        check(bench.store.openChats().map(\.session) == [id], "Also in the moment between the two programs")
        between.moving = nil
        terminals.close(between)
    }

    // MARK: Keys

    /// What a program got for text, with the kitty protocol's reports read back as the characters they stand for.
    static func typed(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self).replacing(/\u{1B}\[(\d+)[\d:;]*u/) { match in
            UInt32(match.1).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? "?"
        }
    }

    /// The keys as they are on macOS's Slovenian layout: what they type, without Option, and the key's place.
    static let slovenian: [(typed: String, plain: String, code: UInt16, flags: NSEvent.ModifierFlags)] = [
        ("š", "š", 33, []), ("đ", "đ", 30, []), ("č", "č", 41, []), ("ć", "ć", 39, []), ("ž", "ž", 42, []),
        ("[", "š", 33, .option), ("]", "đ", 30, .option), ("\\", "ž", 42, .option),
        ("@", "\"", 19, [.option, .shift]), ("€", "%", 23, [.option, .shift]), ("{", "Š", 33, [.option, .shift]),
        ("}", "Đ", 30, [.option, .shift]), ("|", "Ž", 42, [.option, .shift]),
    ]

    private static func keys(_ bench: TerminalBench) async throws {
        let raw = "stty raw -echo; echo READY; exec cat > \"$3/typed\""
        // The protocol's own levels: off; told apart; with releases and other keys; every key as a report, as text too.
        for (name, flags) in [("legacy", 0), ("disambiguated", 1), ("events", 3), ("alternates", 7), ("all keys", 9), ("all keys with text", 31)] {
            let (chat, folder) = try await bench.chat("keys\(flags)", raw), file = folder.appendingPathComponent("typed")
            if flags > 0 { chat.view.feed(text: "\u{1B}[>\(flags)u") }
            // ⌥⌘O, pressed by mistake beside ⌘O, must not take Option's characters away.
            bench.press(chat, "ø", "o", 31, [.option, .command])
            check(!chat.view.optionAsMetaKey, "⌥⌘O leaves Option as it is (\(name))")
            for key in slovenian { bench.press(chat, key.typed, key.plain, key.code, key.flags) }
            let all = slovenian.map(\.typed).joined()
            _ = await until(.seconds(3)) { typed((try? Data(contentsOf: file)) ?? Data()).count >= all.count }
            let got = typed((try? Data(contentsOf: file)) ?? Data())
            check(got == all, "A Slovenian keyboard's letters and Option's signs reach the program (\(name)): \(got.debugDescription)")
            bench.terminals.close(chat)
        }

        // Ctrl+Tab goes to the program, and not to the sidebar.
        for (name, flags, wanted) in [("legacy", 0, "\t"), ("kitty protocol", 1, "\u{1B}[9;5u")] {
            let (chat, folder) = try await bench.chat("tab\(flags)", raw), file = folder.appendingPathComponent("typed")
            if flags > 0 { chat.view.feed(text: "\u{1B}[>\(flags)u") }
            // An active window takes the key for itself, which one that is never shown does not.
            let taken = bench.press(chat, "\t", "\t", 48, .control)
            // The colours of the 256 are xterm's, as programs expect them.
            chat.view.feed(text: "\u{1B}]4;226;?\u{07}")
            _ = await until(.seconds(3)) { ((try? String(contentsOf: file, encoding: .utf8)) ?? "").contains("rgb:") }
            let got = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            check(taken && got.hasPrefix(wanted), "Ctrl+Tab reaches the program (\(name)): \(got.debugDescription)")
            check(got.contains("4;226;rgb:ffff/ffff/0000"), "Colour 226 is yellow (\(name)): \(got.debugDescription)")
            bench.terminals.close(chat)
        }

        // Page Up and Page Down scroll the terminal, and are the program's on the other screen: SwiftTerm's own rule.
        let (chat, folder) = try await bench.chat("pages", "seq 1 200; " + raw), file = folder.appendingPathComponent("typed")
        let up = String(UnicodeScalar(NSPageUpFunctionKey)!), down = String(UnicodeScalar(NSPageDownFunctionKey)!)
        func top() -> String { chat.view.terminalContentSnapshot(region: .viewport)?.rows.first?.text.trimmingCharacters(in: .whitespaces) ?? "" }
        let before = top()
        bench.press(chat, up, up, 116, .function)
        let scrolled = top()
        bench.press(chat, down, down, 121, .function)
        chat.view.feed(text: "\u{1B}[?1049h")
        bench.press(chat, up, up, 116, .function)
        bench.press(chat, down, down, 121, .function)
        _ = await until(.seconds(3)) { ((try? Data(contentsOf: file)) ?? Data()).count >= 8 }
        let got = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        check(scrolled != before && got == "\u{1B}[5~\u{1B}[6~",
              "Page Up scrolls the terminal, and reaches a program on the other screen: \(got.debugDescription)")
        bench.terminals.close(chat)
    }

    // MARK: Files

    /// ⌘-click on a path as a harness prints it, from the project's folder.
    private static func links(_ bench: TerminalBench) async throws {
        bench.opened = []
        let lines = ["src/cart.ts:12", "src/run.command", "src/gone.ts:3", "./Makefile:3:1", "src/cart.ts:9."]
        let url = try bench.project("links", "")
        try fm.createDirectory(at: url.appendingPathComponent("src"), withIntermediateDirectories: true)
        for name in ["src/cart.ts", "src/run.command", "Makefile"] { try "a\n".write(to: url.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.appendingPathComponent("src/run.command").path)
        let (chat, _) = try await bench.chat("links", "clear; " + lines.map { "echo '  see \($0) there'; " }.joined() + "echo READY; cd /; exec cat")
        // Every click ends here, whatever the app says to it: one it left to SwiftTerm would open the file, or an alert,
        // on the Mac that runs the checks.
        let terminals = bench.terminals, wired = terminals.opensFile
        var taken: [Bool] = []
        terminals.opensFile = { chat, url, line in
            taken.append(wired(chat, url, line))
            return true
        }
        let view = chat.view, cell = view.bounds.height / CGFloat(view.terminalContentSnapshot(region: .viewport)?.rows.count ?? 1)
        func click(_ row: Int) {
            let across: CGFloat = 80, below = cell * (CGFloat(row) + 0.5)
            let point = view.convert(NSPoint(x: across, y: view.isFlipped ? below : view.bounds.height - below), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
            }
        }
        for row in [0, 1, 3, 4] { click(row) }
        // The window has no editor here. What SwiftTerm refuses, as it could run code, opens as the Chat view opens it.
        check(bench.opened == ["cart.ts 12", "run.command -", "Makefile 3", "cart.ts 9"] && taken == [true, true, true, true],
              "A path from the project's folder opens at its line, wherever the program is, and a script too: \(bench.opened)")
        check(["run.command", "cart.js", "Makefile"].allSatisfy { ChatFiles.opening(url.appendingPathComponent("src/" + $0)) == .text }, "A script opens as text, and never runs")
        let terminal = view as? ChatTerminal
        check(terminal?.resolveLocalLink("src/cart.ts:12", shellDirectory: nil) == .file(url.appendingPathComponent("src/cart.ts").standardizedFileURL)
              && terminal?.resolveLocalLink("src/gone.ts:3", shellDirectory: nil) == .useDefault
              && terminal?.pointerShowsHand(overLink: "src/cart.ts:12", isExplicit: false) == true
              && terminal?.pointerShowsHand(overLink: "src/run.command", isExplicit: false) == true
              && terminal?.pointerShowsHand(overLink: "src/run.command", isExplicit: true) == false
              && terminal?.pointerShowsHand(overLink: "src/gone.ts:3", isExplicit: false) == false,
              "The pointer shows a hand over a file that is there, and not over one that is not")
        check(["src/cart.ts.", "src/cart.ts src/run."].allSatisfy { ChatTerminal.file($0, folder: url.path)?.url.lastPathComponent == "cart.ts" },
              "A full stop after a path, and another path after it, are not part of it")
        check(ChatTerminal.file("https://example.com/src/cart.ts", folder: url.path) == nil && ChatTerminal.file("tel:5551234", folder: url.path) == nil,
              "A web address and a number to call are no files")
        terminals.opensFile = wired
        terminals.close(chat)
    }

    // MARK: Ctrl+Z

    /// A harness that puts itself away on Ctrl+Z and waits to be told to go on, in the two ways there are.
    private static func suspends(_ bench: TerminalBench) async throws {
        let program = #"""
        import os, signal, sys, tty
        tty.setraw(0)
        def say(text): os.write(1, (text + "\r\n").encode())
        say("READY")
        while True:
            key = os.read(0, 16)
            if key in (b"\x1a", b"\x1b[122;5u"):
                back = []
                signal.signal(signal.SIGCONT, lambda *_: back.append(1))
                if sys.argv[1] == "waits":
                    os.kill(0, signal.SIGTSTP)
                    while not back: signal.pause()
                else:
                    os.kill(os.getpid(), signal.SIGSTOP)
                say("BACK")
            else: say("got " + repr(key.decode())[1:-1])
        """#
        let file = bench.root.appendingPathComponent("suspends.py")
        try program.write(to: file, atomically: true, encoding: .utf8)
        for (way, enhanced) in [("waits", false), ("stops", false), ("waits", true)] {
            let (chat, _) = try await bench.chat("suspends-\(way)-\(enhanced)", "/usr/bin/python3 -I '\(file.path)' \(way)")
            if enhanced { chat.view.feed(text: "\u{1B}[>1u") }
            // The protocol's report is made from the key's place, and Z and Y change places from one layout to another.
            let place: UInt16 = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0, windowNumber: 0, context: nil,
                                                 characters: "\u{1A}", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 16)?
                .characters(byApplyingModifiers: []) == "z" ? 16 : 6
            bench.press(chat, "\u{1A}", "z", place, .control)
            let back = await until(.seconds(6)) { screen(chat).contains("BACK") }
            bench.press(chat, "a", "a", 0)
            let typing = await until(.seconds(3)) { screen(chat).contains("got a") }
            check(back && typing,
                  "Ctrl+Z does not leave a chat standing still: its program goes on and takes keys (\(way)\(enhanced ? ", kitty protocol" : ""))"
                  + (back && typing ? "" : ": \(screen(chat).trimmingCharacters(in: .whitespacesAndNewlines))"))
            bench.terminals.close(chat)
        }
    }

    // MARK: Find

    private static func finds(_ bench: TerminalBench) async throws {
        let picker = bench.picker, (chat, _) = try await bench.chat("finds", "echo first needle; echo none; echo second Needle; echo READY; exec cat")
        check(Command.findNext.shortcut?.key == "g" && Command.findNext.shortcut?.modifiers == .command
              && Command.findPrevious.shortcut?.modifiers == [.command, .shift] && picker.enabled(.findNext) && picker.enabled(.findPrevious),
              "Find Next and Find Previous are in the menu for a chat in its terminal")
        // The words looked for are the Mac's own, shared by its apps: they are put back.
        let board = NSPasteboard(name: .find), words = board.string(forType: .string)
        defer {
            board.clearContents()
            if let words { board.setString(words, forType: .string) }
        }
        board.clearContents()
        board.setString("needle", forType: .string)
        // Typed as a person does, letter by letter, with the time the field takes to say each.
        picker.perform(.find)
        func field(_ view: NSView) -> NSSearchField? { view as? NSSearchField ?? view.subviews.lazy.compactMap(field).first }
        let bar = field(chat.view)
        if let bar { chat.view.window?.makeFirstResponder(bar) }
        for letter in ["n", "e", "e", "d", "l", "e"] {
            bar?.currentEditor()?.insertText(letter)
            try await Task.sleep(for: .milliseconds(30))
        }
        try await Task.sleep(for: .milliseconds(700))
        check(bar?.stringValue == "needle" && chat.view.getSelection() == "needle", "A word that is typed in the find bar chooses its first match: \(bar?.stringValue ?? "-"), \(chat.view.getSelection() ?? "-")")
        // The match that is chosen, by the line it is on.
        func row() -> String? { chat.view.getSelection() }
        picker.perform(.findNext)
        let first = row()
        picker.perform(.findNext)
        let second = row()
        picker.perform(.findPrevious)
        check(first != nil && second != nil && first != second && row() == first, "They go from match to match and back: \(String(describing: first)), \(String(describing: second))")
        bench.terminals.close(chat)

        let box = SlowChatEngineBox(SlowChatEngine()), talk = try await bench.conversing("finds-chat", box)
        check(!picker.enabled(.findNext), "In the Chat view they wait for its find bar")
        picker.perform(.find)
        picker.perform(.findNext)
        check(picker.enabled(.findNext) && talk.conversation?.find.steps == 1, "and move its chosen match once that is open")
        await box.engine.end()
        bench.terminals.close(talk)
    }

    // MARK: The library

    private final class Quiet: TerminalDelegate {
        func send(source: Terminal, data: ArraySlice<UInt8>) {}
    }
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Every row of the screen is as wide as the terminal after any resize. A full line printed into one that is not ends
    /// the app, and every chat with it. The pinned SwiftTerm needs TerminalKit/resize.patch for it.
    private static func resizes() throws {
        let quiet = Quiet()
        func terminal(_ cols: Int, _ rows: Int, _ scrollback: Int) -> Terminal {
            Terminal(delegate: quiet, options: TerminalOptions(cols: cols, rows: rows, scrollback: scrollback))
        }
        func narrow(_ terminal: Terminal, _ cols: Int, _ rows: Int) -> [Int] { (0 ..< rows).filter { (terminal.getLine(row: $0)?.count ?? cols) < cols } }

        // A line that wraps to the last row, in a terminal that is then a column wider (SwiftTerm's pull request 840).
        let wrapped = terminal(80, 24, 500)
        wrapped.resize(cols: 3, rows: 43)
        wrapped.feed(text: String(String(repeating: "abcdefghij", count: 13).prefix(127)))
        wrapped.resize(cols: 4, rows: 43)
        let rows = narrow(wrapped, 4, 43)
        check(rows.isEmpty, "Rows that a resize brings back are widened with the rest: \(rows)")

        // The other screen, resized while it is not shown (911).
        let hidden = terminal(64, 42, 10_000)
        hidden.feed(text: "\u{1B}[?1049h")
        hidden.resize(cols: 112, rows: 34)
        hidden.feed(text: "\u{1B}[?1049l")
        hidden.resize(cols: 35, rows: 7)
        hidden.feed(text: "\u{1B}[?1049h" + String(repeating: "\n", count: 10) + "\u{1B}[H")
        hidden.resize(cols: 68, rows: 33)
        hidden.feed(text: "\u{1B}[30H")
        hidden.resize(cols: 79, rows: 48)
        _ = narrow(hidden, 79, 48)
        hidden.resize(cols: 104, rows: 47)
        let left = narrow(hidden, 104, 47)
        check(left.isEmpty, "The other screen's rows too, after resizes while it was not shown: \(left)")
        if left.isEmpty { hidden.feed(text: "\u{1B}[46H" + String(repeating: "a", count: 104)) }

        // Lives of a terminal: sizes, lines, clears and the other screen in any order, the same ones in every run. The
        // first two were found in 60,000 of them each before the patch.
        var bad: [UInt64] = []
        for seed in [40_622, 4_584] + (1 ... 200).map(UInt64.init) {
            var dice = Dice(state: seed), cols = 110, rows = 36, other = false
            let wild = seed == 4_584 || seed > 100 && seed <= 200, one = terminal(80, 25, wild ? 500 : 10_000)
            one.resize(cols: cols, rows: rows)
            for _ in 0 ..< 80 {
                switch Int.random(in: 0 ..< 10, using: &dice) {
                case 0:
                    other.toggle()
                    one.feed(text: other ? "\u{1B}[?1049h" : "\u{1B}[?1049l")
                case 1 ... 4:
                    (cols, rows) = (Int.random(in: (wild ? 3 : 10) ... 220, using: &dice), Int.random(in: 2 ... 80, using: &dice))
                    one.resize(cols: cols, rows: rows)
                case 5: one.feed(text: String(repeating: "\n", count: Int.random(in: 0 ... 30, using: &dice)))
                case 6: one.feed(text: "\u{1B}[\(Int.random(in: 1 ... rows, using: &dice));1H")
                case 7: one.feed(text: "\u{1B}[H\u{1B}[2J")
                default: one.feed(text: String(repeating: "word ", count: Int.random(in: 1 ... 80, using: &dice)) + "\r\n")
                }
                guard narrow(one, cols, rows).isEmpty else { bad.append(seed); break }
            }
        }
        check(bad.isEmpty, "No resize in 202 lives of a terminal leaves a row narrower than the screen: \(bad)")
    }

    /// `⎿` as wide as its cell, not shrunk with the empty half of a Japanese font's.
    private static func glyphs() {
        let glyphs = TerminalGlyphs.shared, font = glyphs.fallbackFont(forPointSize: 13)
        var characters = Array(String(TerminalGlyphs.sign).utf16), found = [CGGlyph](repeating: 0, count: 1), advance = CGSize.zero
        let has = font.map { CTFontGetGlyphsForCharacters($0, &characters, &found, 1) } ?? false
        if let font, has { CTFontGetAdvancesForGlyphs(font, .horizontal, found, &advance, 1) }
        let cell = ("M" as NSString).size(withAttributes: [.font: TerminalFont.font(TerminalFont.standard)]).width
        check(has && advance.width > 0 && advance.width <= cell && glyphs.fallbackFont(forPointSize: 13) === font,
              "The sign before a tool's output has a glyph no wider than a letter: \(advance.width) of \(cell)")
        check(glyphs.placementPolicy(for: "⎿") != nil && glyphs.placementPolicy(for: "a") == nil && glyphs.placementPolicy(for: "├") == nil
              && (OpenChat.still(folder: "/p", model: "m", phase: .running).view.glyphFallbackProvider as? TerminalGlyphs) === glyphs,
              "Only that sign is taken from another font, in every chat's terminal")
    }
}

extension OpenChats {
    /// The window's question for the chat it shows.
    func takeFocusRequest() -> Bool { shown.map { takeFocusRequest(for: $0) } ?? false }
}
