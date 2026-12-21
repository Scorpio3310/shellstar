import AppKit
import SwiftUI

// The Chat view as a part of the whole window: beside the sidebar with other chats at work, over the status bar with
// every fact on it, beside the Network pane, in the narrowest window and in a very wide one, and the same chat in its
// terminal. SHELLSTAR_RENDER_ONLY=chatwindow draws these alone.

extension Tests {
    /// The bar alone, at work and with both warnings.
    static func barsAlone() -> AnyView {
        func item(_ kind: StatusItem.Kind, _ text: String, live: Bool = false, fraction: Double? = nil, pressure: MemoryPressure = .normal) -> StatusItem {
            StatusItem(kind: kind, text: text, help: "", live: live, pressure: pressure, fraction: fraction)
        }
        let mac = [item(.cpu, "CPU 12%"), item(.gpu, "GPU 87%"), item(.memory, "44 of 64 GB")]
        let rows: [[StatusItem]] = [
            [item(.context, "52K of 256K", fraction: 0.2), item(.speed, "58 tok/s", live: true), item(.prefill, "1180 tok/s"), item(.modelMemory, "17 of 48 GB")] + mac,
            [item(.context, "230K of 256K", fraction: 0.9, pressure: .warning), item(.speed, "58 tok/s"), item(.prefill, "1180 tok/s", live: true), item(.modelMemory, "17 of 48 GB"),
             item(.cpu, "CPU 12%"), item(.gpu, "GPU 87%"), item(.memory, "61 of 64 GB", pressure: .critical)],
            // A new chat; one compacted since it was counted; and a model that runs elsewhere.
            [item(.context, "256K", fraction: 0), item(.speed, "61 tok/s")] + mac,
            [item(.context, "256K"), item(.speed, "61 tok/s")] + mac,
            [item(.context, "52K of 128K", fraction: 0.4), item(.speed, "88 tok/s"), item(.modelMemory, "in the cloud")] + mac,
        ]
        let lead = HStack(spacing: 5) {
            EngineDot(engine: .running, small: true)
            Text("oMLX").fontWeight(.medium)
            Image(systemName: "chevron.up.chevron.down").imageScale(.small).font(.caption2.weight(.semibold))
        }.foregroundStyle(ChatInk.secondary)
        return AnyView(VStack(spacing: 14) {
            ForEach(rows.indices, id: \.self) { row in
                VStack(spacing: 0) { Divider(); ChatStatusBar(items: rows[row], lead: { _ in AnyView(lead) }) }
            }
        }.padding(.vertical, 14))
    }

    static func renderChatWindow(_ store: Store, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let live = Shared<[String: Pace]?>(nil)
        var services = inert
        services.pace = { _ in live.get() }
        services.present = { _ in true }
        // What the engine says when it is asked, as after a request that got no answer.
        let known = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: medium), answer = Shared(known)
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected launch during render") },
                                chats: { _ in sample }, fetch: { _, _ in answer.get() }, services: services)
        state.catalog = known
        let stamp = Int(Date().timeIntervalSince1970)
        state.projects = ["shellstar", "design-system", "coffee-store", "studio-site"].enumerated().map {
            Project(path: home + "/Sites/" + $0.element, time: stamp - [120, 2040, 7200, 172800][$0.offset], pinned: $0.offset < 1)
        }
        state.path = state.projects[2].path
        let folders = state.projects.map(\.path), terminals = state.terminals, folder = folders[2]
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.recent = [medium: Speed(generation: 61, prompt: 1180)]
        let gigabyte = UInt64(Tests.gigabyte)
        state.load.run(false)
        func load(cpu: UInt32, gpu: Int, used: UInt64) {
            state.load.take(LoadSample(processors: [[0, 0, 0, 0]], gpu: gpu, used: used * gigabyte, total: 64 * gigabyte))
            state.load.take(LoadSample(processors: [[cpu, 0, 100 - cpu, 0]], gpu: gpu, used: used * gigabyte, total: 64 * gigabyte))
        }
        func turn(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        func spin(_ done: () -> Bool) {
            let end = Date().addingTimeInterval(5)
            while !done(), Date() < end { turn(0.01) }
        }
        func pace(_ now: Pace?) {
            live.set(now.map { [medium: $0] })
            Task { await state.follow() }
            turn(0.1)
        }
        let hub = NetworkHub(), browsers = BrowserHub(persistent: false)
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))
            .environment(\.browserHub, browsers).environment(\.networkHub, hub).environment(\.browserPaintsGlass, true)
            .environment(\.appearsActive, true))
        ChatHeader.drawnActive = true
        defer { ChatHeader.drawnActive = false }

        // Two more chats at work: Codex in the terminal, and Pi, which waits.
        let second = OpenChat.still(folder: folders[0], model: medium, tool: "codex", phase: .running, title: "Fix the login redirect loop", activity: .working)
        let third = OpenChat.still(folder: folders[1], model: medium, tool: "pi", phase: .running, title: "Rename the colour tokens", attention: true,
                                   call: ChatCall(headline: "Pi asks for permission", text: "Run npm run build"))
        for each in [second, third] { terminals.add(each) }

        func chat(_ harness: String, permission: ChatPermission, turns: [(String, [ChatEvent])]) -> (OpenChat, ChatSessionController, FakeChatEngine) {
            let engine = FakeChatEngine(harness: harness)
            let chat = OpenChat.still(folder: folder, model: medium, tool: harness, mode: .resume, phase: .running, title: turns.first?.0 ?? "New chat", engine: state.engine)
            chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d")
            terminals.add(chat)
            let conversation = ChatSessionController(harness: harness, folder: folder, model: medium, permission: permission, session: chat.session) { _ in engine }
            chat.enterChat(conversation, resting: false)
            conversation.load(nil)
            conversation.recorded = !turns.isEmpty
            for (message, events) in turns {
                spin { conversation.transcript.openTurn == nil }
                Task { try? await conversation.send(message) }
                spin { conversation.status == .working }
                Task { for event in events { await engine.say(event) } }
                spin { conversation.items.count >= 2 || events.isEmpty }
                turn(0.15)
            }
            return (chat, conversation, engine)
        }
        func usage(_ context: Int, output: Int) -> ChatUsage {
            ChatUsage(input: 900, cachedInput: context * 1024 - 900, output: output, context: context * 1024, window: 256 * 1024)
        }
        let first: (String, [ChatEvent]) = ("Why does the cart drop the discount?", [
            .toolStarted(id: "read-1", name: "Read", kind: .read, title: folder + "/src/lib/cart.ts"),
            .toolFinished(id: "read-1", output: "export function total(items: Item[], code?: string) {", failed: false),
            .toolStarted(id: "grep-1", name: "Grep", kind: .search, title: "WELCOME20"),
            .toolFinished(id: "grep-1", output: "src/lib/codes.ts\nsrc/lib/cart.ts", failed: false),
            .text(id: "why", "`cartTotal()` works out the discount and then returns `subtotal + shipping`, so the discount never reaches the total.\n\nTwo things follow from that:\n\n- The cart page shows **€15.75** where it should show **€12.60**.\n- An order just under €30 pays for shipping although the code takes it over the line.\n\nI can take the discount off before the shipping is added, and round to cents once at the end."),
            .turnEnded(.endTurn, usage: usage(52, output: 412))])
        let (shown, talk, engine) = chat("claude", permission: .acceptEdits, turns: [first])
        spin { talk.status == .idle && talk.transcript.openTurn == nil }
        let firstTurn = talk.turns.last?.id ?? ""
        talk.meter.figures[firstTurn] = ChatTurnFigures(firstToken: 6.2, prefill: 1_180, generation: 58, output: 412, cached: 0.96)
        talk.meter.newest = Speed(generation: 58, prompt: 1_180)

        try render(barsAlone(), "ChatView-Window-Bars-" + suffix, CGSize(width: 1000, height: 330))
        // At rest, a reply done.
        state.show(shown)
        load(cpu: 4, gpu: 0, used: 38)
        pace(nil)
        try render(window, "ChatView-Window-Rest-" + suffix, CGSize(width: 1240, height: 780))
        try render(window, "ChatView-Window-Wide-" + suffix, CGSize(width: 1720, height: 900))
        try render(window, "ChatView-Window-Narrow-" + suffix, LauncherLayout.minimum)

        // The Network pane beside it, in a usual window and in one where the chat has its least room.
        for flow in networkViewSample(shown.id) { hub.record(flow) }
        NetworkTab.show(shown.id, true, network: hub, browsers: browsers)
        try render(window, "ChatView-Window-Pane-" + suffix, CGSize(width: 1360, height: 780))
        try render(window, "ChatView-Window-PaneNarrow-" + suffix, CGSize(width: 1000, height: 680))
        try render(window, "ChatView-Window-PaneLeast-" + suffix, LauncherLayout.minimum)
        state.columns = .all
        NetworkTab.show(shown.id, false, network: hub, browsers: browsers)
        state.columns = .all

        // The model reads a long prompt.
        Task { try? await talk.send("Fix it, then run the cart tests.") }
        spin { talk.status == .working }
        talk.turnBegan = Date().addingTimeInterval(-21)
        talk.meter.heard(EngineTurnActivity(reading: .init(done: 21_400, total: 53_500, cached: 0, speed: 1_450, left: 22)))
        load(cpu: 9, gpu: 98, used: 44)
        pace(Pace(generation: 0, prompt: 1_450))
        try render(window, "ChatView-Window-Reading-" + suffix, CGSize(width: 1240, height: 780))

        // And writes, with a change made and the tests run.
        let script = DiffModel.replacing("  const discount = applyCode(subtotal, cart.code);\n  return subtotal + shipping(cart);\n",
                                         with: "  const discount = applyCode(subtotal, cart.code);\n  const total = subtotal - discount + shipping(cart);\n  return Math.round(total * 100) / 100;\n",
                                         path: folder + "/src/lib/cart.ts", line: 41)
        let writing: [ChatEvent] = [
            .toolStarted(id: "edit-1", name: "Edit", kind: .edit, title: folder + "/src/lib/cart.ts"),
            .toolUpdated(id: "edit-1", ChatToolUpdate(diffs: [script])),
            .toolFinished(id: "edit-1", output: "The file has been updated.", failed: false),
            .toolStarted(id: "bash-1", name: "Bash", kind: .execute, title: "npm test -- cart"),
            .toolFinished(id: "bash-1", output: "Tests  12 passed (12)", failed: false),
            .usage(usage(54, output: 310)),
            .textDelta(id: "text-2", "All 12 cart tests pass. The cart now shows **€12.60** with WELCOME20. I’ll check the page once more in the brow")]
        Task { for event in writing { await engine.say(event) } }
        spin { talk.transcript.item("text-2") != nil }
        talk.turnBegan = Date().addingTimeInterval(-41)
        talk.meter.heard(EngineTurnActivity(writing: .init(tokens: 312, speed: 58)))
        load(cpu: 12, gpu: 87, used: 44)
        pace(Pace(generation: 58, prompt: 0))
        try render(window, "ChatView-Window-Writing-" + suffix, CGSize(width: 1240, height: 780))
        terminals.close(shown)

        // The same chat in its terminal.
        let typed = OpenChat.still(folder: folder, model: medium, tool: "claude", mode: .resume, phase: .running, title: "Why does the cart drop the discount?",
                                   activity: .working, engine: state.engine)
        terminals.add(typed)
        state.chatFacts[typed.id] = ChatFacts(model: medium, effort: "high", tokens: 54 * 1024)
        state.show(typed)
        pace(Pace(generation: 58, prompt: 0))
        try render(window, "ChatView-Window-Terminal-" + suffix, CGSize(width: 1240, height: 780))
        // And its turn stopped for want of memory, beside the Network pane.
        typed.conclude(ChatCall.stopped(TurnError.memoryExceeded), after: typed.reports)
        for flow in networkViewSample(typed.id) { hub.record(flow) }
        NetworkTab.show(typed.id, true, network: hub, browsers: browsers)
        turn(0.1)
        try render(window, "ChatView-Window-StopPane-" + suffix, CGSize(width: 1000, height: 680))
        NetworkTab.show(typed.id, false, network: hub, browsers: browsers)
        state.columns = .all
        terminals.close(typed)

        // A new chat, before its first message.
        let (fresh, _, _) = chat("claude", permission: .ask, turns: [])
        state.show(fresh)
        load(cpu: 4, gpu: 0, used: 38)
        pace(nil)
        try render(window, "ChatView-Window-New-" + suffix, CGSize(width: 1240, height: 780))
        terminals.close(fresh)

        // The program stopped: the bar stays, with the last known count. And a chat compacted since it was counted.
        let (gone, rested, ending) = chat("codex", permission: .acceptEdits, turns: [first])
        rested.meter.newest = Speed(generation: 58, prompt: 1_180)
        spin { rested.status == .idle && rested.transcript.openTurn == nil }
        state.show(gone)
        Task { await ending.say(.ended(error: nil)) }
        spin { gone.over }
        try render(window, "ChatView-Window-Stopped-" + suffix, CGSize(width: 1240, height: 780))
        terminals.close(gone)

        // The engine does not answer: the turn stops with an error, and the engine, asked again, is not there.
        let words = "Connection error: could not connect to 127.0.0.1:8000"
        let (failed, _, failing) = chat("pi", permission: .ask, turns: [first])
        Task { try? await failed.conversation?.send("Fix it, then run the cart tests.") }
        spin { failed.conversation?.status == .working }
        answer.set(Catalog(state: .offline, engine: state.engine.name))
        state.show(failed)
        Task { await failing.say(.turnEnded(.error(words), usage: nil)) }
        spin { failed.trouble != nil && !state.doubted }
        try render(window, "ChatView-Window-Error-" + suffix, CGSize(width: 1240, height: 780))
        // It runs again: the card says so, and Try Again is what helps.
        answer.set(known)
        state.apply(known)
        try render(window, "ChatView-Window-ErrorBack-" + suffix, CGSize(width: 1240, height: 780))
        terminals.close(failed)

        // The engine refuses the prompt for want of memory, beside the Network pane in the app's own window size.
        let (short, _, refusing) = chat("claude", permission: .acceptEdits, turns: [first])
        Task { try? await short.conversation?.send("Fix it, then run the cart tests.") }
        spin { short.conversation?.status == .working }
        Task { await refusing.say(.turnEnded(.error("Prefill memory guard: the prompt needs 21.4 GB, 9.8 GB are free"), usage: nil)) }
        state.show(short)
        spin { short.trouble != nil }
        for flow in networkViewSample(short.id) { hub.record(flow) }
        NetworkTab.show(short.id, true, network: hub, browsers: browsers)
        turn(0.1)
        try render(window, "ChatView-Window-ErrorPane-" + suffix, CGSize(width: 1000, height: 680))
        NetworkTab.show(short.id, false, network: hub, browsers: browsers)
        state.columns = .all
        terminals.close(short)
    }
}
