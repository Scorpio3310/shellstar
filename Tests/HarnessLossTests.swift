import AppKit
import SwiftUI

// A harness that the Chat view can't follow, through the window: its card, the place its new chats begin in, Open in
// Terminal and Try Chat Again. Part of SHELLSTAR_TEST_ONLY=harnessupdates; SHELLSTAR_RENDER_ONLY=harnessupdates draws the
// pictures.

/// A chat's engine whose program did not take the first request.
private actor LostChatEngine: ChatEngine {
    nonisolated let harness: String
    nonisolated let events: AsyncStream<ChatEvent>
    private let continuation: AsyncStream<ChatEvent>.Continuation
    init(harness: String) {
        self.harness = harness
        (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
    }
    func start(_ start: ChatStart) async throws {
        continuation.yield(.unread(ChatUnread.Name(.message, "hello2")))
        continuation.finish()
        throw ChatEngineError.unread(.shape)
    }
    func send(_ message: ChatUserMessage) async throws { throw ChatEngineError.notRunning }
    func interrupt() async {}
    func respond(to approval: String, with option: ChatApproval.Option) async throws {}
    func answer(_ question: String, with answers: [[String]]) async throws {}
    func setModel(_ model: String) async throws {}
    func setPermission(_ permission: ChatPermission) async throws {}
    func stop() async {}
}

extension Tests {
    static func harnessLosses(_ temp: URL) async throws {
        lostCard()
        try await lostChats(temp)
    }

    private static func lostCard() {
        let found = ChatUnfollowed(loss: .shape), turn = ChatTurn(id: "t1", items: [ChatItem(id: "u1", content: .user(ChatUserMessage(text: "Hi")))], stop: .endTurn)
        let placed = ChatBlock.placed([turn])
        for phase in [ChatSessionController.Phase.running, .ended(error: nil), .ended(error: "It answered in a way this Shellstar does not know.")] {
            let shown = ChatBlock.ending(placed, phase: phase, unfollowed: found)
            check(shown.count == placed.count + 1 && shown.last?.block == .problem(turn: ChatProblem.program, .unread(found)),
                  "The card of a harness that can't be followed is at the end, alone: \(phase)")
        }
        let problem = ChatProblem.unread(found)
        check(problem.serious && problem.symbol == ChatProblem.exited("").symbol && problem.words == nil && problem.title("Codex") == "The Chat view can’t follow this Codex",
              "It is red, as a program that stopped, and shows none of the harness's words")
        check(ChatUnfollowed.words("Codex", begun: true) == "It answered in a way this Shellstar does not know. The conversation is safe in Codex’s own records, and goes on in its terminal."
              && !ChatUnfollowed.words("Codex", begun: false).contains("conversation"), "The card's words, and none of a conversation where there is none")
    }

    @MainActor private static func lostChats(_ root: URL) async throws {
        func until(_ done: () -> Bool) async -> Bool {
            let clock = ContinuousClock(), end = clock.now + .seconds(20)
            while !done() {
                if clock.now >= end { return false }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
        let base = root.appendingPathComponent("lost-chats"), project = base.appendingPathComponent("shop")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let script = base.appendingPathComponent("stub.command")
        try "printf 'RAN:%s:%s\\n' \"$2\" \"$5\"\nIFS= read -r line\nexit 0\n".write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        var services = inert
        let version = Shared("0.181.0")
        services.version = { _, _ in version.get() }
        services.newest = { _ in nil }
        let store = Store(base.appendingPathComponent("settings")), result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in [] }, fetch: { _, _ in result }, services: services, setup: setup)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let lost = Shared(true)
        state.terminals.chatMode.engine = { chat, _ in
            if lost.get() { return LostChatEngine(harness: chat.tool) }
            return FakeChatEngine(harness: chat.tool)
        }
        state.catalog = result
        state.choose(project.path)
        state.pickModel(large)
        state.optionHeld = { false }
        await state.settled()
        state.setNewChats(.chat)
        await state.settled()
        func begin(_ option: Bool = false) async -> OpenChat? {
            let before = state.terminals.chats.count
            state.optionHeld = { option }
            state.launch("new", tool: "codex")
            await state.settled()
            return state.terminals.chats.count > before ? state.terminals.chats.last : nil
        }

        guard let first = await begin() else { return check(false, "A new Codex chat begins in the Chat view") }
        check(await until { first.conversation?.unfollowed?.loss == .shape } && first.surface == .chat, "The chat says that Codex can't be followed")
        check(await until { state.unreadHarnesses.holds("codex", installed: "0.181.0") } && state.installedVersions["codex"] == "0.181.0"
              && store.file(HarnessUnread.file).path.hasPrefix(base.path) && !state.unreadHarnesses.holds("claude", installed: nil),
              "The app reads its version and remembers it: \(state.unreadHarnesses.entries)")
        let details = state.details(of: first.conversation?.unfollowed?.unread ?? ChatUnread(), loss: .shape, harness: first.harness)
        check(details.contains("\nCodex 0.181.0\n") && details.hasSuffix("- message type `hello2`, once"), "Copy Details has the version and the name:\n\(details)")
        await state.goOnInTerminal(first)
        await state.settled()
        check(await until { state.terminals.chats.last?.surface == .terminal && state.terminals.chats.last?.running == true } && state.terminals.chats.count == 1,
              "Open in Terminal begins the chat there, in the same row, where no conversation was known: \(state.notice)")

        lost.set(false)
        guard let second = await begin() else { return check(false, "A second chat opens") }
        check(await until { second.running } && second.surface == .terminal, "The next new Codex chat begins in its terminal")
        guard let other = await begin(true) else { return check(false, "A chat with ⌥ opens") }
        check(other.surface == .terminal, "With ⌥ it begins in the other place than the setting's, as before")
        state.setNewChats(.terminal)
        await state.settled()
        guard let asked = await begin(true) else { return check(false, "A chat with ⌥ opens") }
        check(asked.surface == .chat, "Where the setting is Terminal, ⌥ asks for the Chat view, and gets it")
        state.setNewChats(.chat)
        await state.settled()

        // Another version lets it begin in the Chat view again, and so does Try Chat Again.
        state.unreadHarnesses.lost("codex", installed: "0.181.0", loss: .shape, chat: first.id)
        version.set("0.182.0")
        await state.checkVersion(of: Harness.named("codex"), fresh: true)
        guard let updated = await begin() else { return check(false, "A chat opens after an update") }
        check(updated.surface == .chat, "After an update of Codex its new chats begin in the Chat view")
        version.set("0.181.0")
        await state.checkVersion(of: Harness.named("codex"), fresh: true)
        state.pickHarness("codex")
        await state.settled()
        check(state.harnessNote(nil) == .unfollowed("0.181.0"), "The line under Harness says so: \(String(describing: state.harnessNote(nil)))")
        state.act(on: .unfollowed("0.181.0"))
        guard let again = await begin() else { return check(false, "A chat opens after Try Chat Again") }
        check(again.surface == .chat && state.harnessNote(nil) == nil, "Try Chat Again lets them begin there again, and the line goes")
        state.terminals.endAll()
        _ = await until { !state.terminals.busy }
    }

    // MARK: Pictures

    /// The card, the lines under Harness and Check Setup's rows, as build/Preview-HarnessUpdates-<name>-<Light or Dark>.png.
    static func renderHarnessUpdates(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        func draw(_ name: String, width: CGFloat, _ view: some View) throws {
            let whole = view.frame(width: width).padding(20)
                .background(ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))).environment(\.appearsActive, true)
            try render(AnyView(whole), "HarnessUpdates-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        func page(_ view: some View) -> some View {
            view.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        let notes: [HarnessNote?] = [nil, .newer("2.1.353", checked: true), .newer("2.1.361", checked: false), .old("2.0.9"), .unfollowed("2.1.361")]
        let rows = Form {
            ForEach(notes.indices, id: \.self) { index in
                Picker(selection: .constant(0)) { Text("Claude Code").tag(0) } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Harness")
                            if let note = notes[index] { HarnessNoteLine(note: note) {} }
                        }
                    } icon: { Image(systemName: "terminal") }
                }
            }
        }
        try draw("rows", width: 540, page(rows.formStyle(.grouped).scrollDisabled(true).scrollContentBackground(.hidden).frame(height: 330)))

        let engine = LostChatEngine(harness: "claude")
        let chat = OpenChat.still(folder: state.path, model: large, tool: "claude", mode: .resume, phase: .running)
        let conversation = ChatSessionController(harness: "claude", folder: state.path, model: large) { _ in engine }
        let turn = ChatTurn(id: "t1", items: [ChatItem(id: "u1", content: .user(ChatUserMessage(text: "Fix the cart"))),
                                              ChatItem(id: "a1", content: .assistant(ChatText(text: "Looking.", streaming: false)))], stop: .endTurn)
        conversation.load(ChatHistory(turns: [turn]))
        try draw("card", width: 460, page(ChatProblemCard(state: state, chat: chat, conversation: conversation, turn: ChatProblem.program,
                                                          problem: .unread(ChatUnfollowed(loss: .shape)))))
        let checked = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready) }), claude = Harness.named("claude")
        let setup = [("2.1.353", "2.1.353", false), ("2.1.361", "2.1.361", false), ("2.1.361", "2.1.361", true)].map {
            Checks.harness(claude, installed: $0.0, newest: $0.1, engine: checked, settings: "", project: true, held: $0.2)
        }
        let model = CheckSetupModel(state: state, probes: CheckProbes())
        let list = Form { ForEach(setup.indices, id: \.self) { CheckRowView(model: model, row: setup[$0]) } }
        try draw("check-setup", width: 480, page(list.formStyle(.grouped).scrollDisabled(true).scrollContentBackground(.hidden).frame(height: 230)))
        try draw("question", width: 280, page(Text(HarnessChecked.question(claude, upgrade: Upgrade(harness: claude, installed: "2.1.346", newest: "2.1.361")))
            .font(.callout).fixedSize(horizontal: false, vertical: true)))
    }
}
