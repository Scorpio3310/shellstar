import SwiftUI
import AppKit

/// The pictures of the agents' frame, with made-up content: SHELLSTAR_RENDER_ONLY=crew Tests/render.sh puts them in build/crew.
extension Tests {
    @MainActor static func renderCrew(_ store: Store) throws {
        _ = NSApplication.shared
        for (end, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for scene in CrewScene.allCases {
                for (width, wide) in [("wide", 680.0), ("narrow", 366)] {
                    let bench = CrewBench(store, scene, harness: scene.harness)
                    bench.play()
                    try crewPicture(bench, "\(scene.rawValue)-\(width)-\(end)", CGSize(width: wide + 2 * ChatColumn.margin, height: scene.height), NSAppearance(named: name))
                }
            }
            for card in chatCards {
                for (width, wide) in [("wide", 680.0), ("narrow", 366)] { try cardPicture(store, card, "card-\(card.name)-\(width)-\(end)", wide, NSAppearance(named: name)) }
            }
        }
    }

    @MainActor private static func cardPicture(_ store: Store, _ card: (name: String, harness: String, approval: ChatApproval), _ name: String, _ width: CGFloat, _ appearance: NSAppearance?) throws {
        let bench = CrewBench(store, .one, harness: card.harness)
        bench.asks(card.approval)
        let view = ChatApprovalCard(state: bench.state, conversation: bench.conversation, id: "ask", approval: card.approval).frame(width: width).fixedSize(horizontal: false, vertical: true).padding(16).background(ChatColumn.page)
        let host = NSHostingView(rootView: view.environment(\.appearsActive, true)), window = CrewWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0 ..< 3 { host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1)); window.displayIfNeeded() }
        try crewSave(host, name, host.bounds.size, appearance)
        window.contentView = nil
        window.close()
    }

    @MainActor private static func crewSave(_ host: NSView, _ name: String, _ size: CGSize, _ appearance: NSAppearance?) throws {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return check(false, "A picture has room") }
        rep.size = size
        appearance?.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        let folder = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build/crew")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        check(true, "Drew \(name)")
    }

    @MainActor private static func crewPicture(_ bench: CrewBench, _ name: String, _ size: CGSize, _ appearance: NSAppearance?) throws {
        let window = CrewWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ChatConversationView(state: bench.state, chat: bench.chat, conversation: bench.conversation).frame(width: size.width, height: size.height).environment(\.appearsActive, true))
        window.contentView = host
        func rest() { for _ in 0 ..< 4 { host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.12)); window.displayIfNeeded() } }
        rest()
        bench.look()
        for _ in 0 ..< 2 { rest() }
        bench.conversation.sends += 1
        for _ in 0 ..< 3 { rest() }
        try crewSave(host, name, size, appearance)
        window.contentView = nil
        window.close()
        check(!bench.conversation.agents.all.isEmpty, "Drew \(name)")
    }
}

private final class CrewWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

private enum CrewScene: String, CaseIterable {
    case one, three, asks, twelve, more
    /// All are through: one line, with one that failed, and open with a report.
    case done, failed, opened
    /// Three of Mistral Vibe's: one that is to stop, one whose commands fail, and one at work.
    case stops

    var harness: String { self == .stops ? "vibe" : "codex" }

    var height: CGFloat {
        switch self {
        case .one: 360
        case .three, .done, .failed, .stops: 460
        case .asks: 640
        case .twelve: 520
        case .more: 860
        case .opened: 620
        }
    }
}

/// A chat of Codex's in a coffee store, whose model has set agents to work.
@MainActor private final class CrewBench {
    let state: PickerState, chat: OpenChat, conversation: ChatSessionController, engine: FakeChatEngine, scene: CrewScene
    private var folder: String { home + "/Sites/coffee-store" }

    init(_ store: Store, _ scene: CrewScene, harness: String = "codex") {
        self.scene = scene
        let fake = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) }), folder = home + "/Sites/coffee-store", engine = FakeChatEngine(harness: harness)
        state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .timeout) }, services: Tests.inert, engines: { _, _ in fake })
        self.engine = engine
        chat = OpenChat.still(folder: folder, model: Tests.large, tool: harness, mode: .resume, phase: .running, title: "Cart totals")
        conversation = ChatSessionController(harness: harness, folder: folder, model: Tests.large, permission: .ask, session: nil) { _ in engine }
        chat.enterChat(conversation, resting: false)
        conversation.load(nil)
    }

    private static let tasks: [(task: String, step: String, report: String)] = [
        ("Find where totals are rounded, in src and in the tests, and say which of them round twice. Change nothing.", "Reading src/cart.ts", "Two places round: `lineTotal()` in src/lines.ts and `cartTotal()` in src/cart.ts.\nThe second one rounds a sum of rounded lines, which is the cent too much."),
        ("Check the discount codes", "Running npm test -- discount", "SPRING10 and HELLO are expired and still taken."),
        ("List the tests that fail", "Searching “expect(cartTotal”", "2 of 41 fail: cart.test.ts, receipt.test.ts"),
        ("Compare the prices in the shop with the price list of the roastery", "Fetching roastery.test/prices", "All 24 match."),
        ("Look for prices written as text", "Searching “€”", "None."), ("Check the VAT of coffee and of cups", "Reading src/vat.ts", "Right."),
        ("Read the receipt’s template", "Reading src/receipt.html", "It formats by hand."), ("Try the checkout with an empty cart", "Opening localhost:5173/cart", "It says that the cart is empty."),
        ("Check the shipping limits", "Reading src/shipping.ts", "Free from €30."), ("Count the products without a picture", "Running node scripts/pictures.js", "3 of 24."),
        ("Check the German texts", "Reading src/locales/de.json", "Two are missing."), ("Review the last change of the cart", "Running git show HEAD~1", "It added the second rounding."),
    ]
    private func agent(_ index: Int, _ state: ChatAgent.State, since: TimeInterval, took: TimeInterval? = nil, asks: Bool = false, says: String? = nil) -> ChatAgent {
        let one = Self.tasks[index], began = Date().addingTimeInterval(-since)
        return ChatAgent(id: "agent-\(index)", call: "spawn-\(index)", task: one.task, state: state, step: state == .working ? one.step : nil, began: began, ended: took.map { began + $0 }, asks: asks,
                         says: says ?? (state == .done ? one.report : nil), stops: true)
    }

    func play() {
        var agents: [ChatAgent]
        switch scene {
        case .one: agents = [agent(0, .working, since: 38)]
        case .three: agents = [agent(0, .working, since: 38), agent(1, .working, since: 35), agent(2, .done, since: 34, took: 22)]
        case .asks: agents = [agent(0, .working, since: 64), agent(1, .working, since: 61, asks: true), agent(2, .failed, since: 60, took: 12, says: "The model refuses this request: the context is full.")]
        case .twelve, .more:
            agents = (0 ..< 12).map { agent($0, $0 < 3 ? .done : .working, since: 92 - Double($0) * 3, took: $0 < 3 ? 30 + Double($0) * 9 : nil) }
            agents[10] = agent(10, .working, since: 60, asks: true)
            agents[11] = agent(11, .failed, since: 58, took: 9, says: "No answer from the model.")
        case .stops:
            agents = (0 ..< 3).map { agent($0, .working, since: 48 - Double($0)) }
            (agents[0].halts, agents[0].step) = (true, "Stopping once the model has answered")
            agents[1].fails = 4
        case .done, .opened: agents = (0 ..< 3).map { agent($0, .done, since: 200 - Double($0), took: 40 + Double($0) * 16) }
        case .failed: agents = [agent(0, .done, since: 200, took: 72), agent(1, .done, since: 199, took: 35), agent(2, .failed, since: 198, took: 12, says: "The model refuses this request.")]
        }
        let live = agents.contains(where: \.live)
        var events: [ChatEvent] = [.text(id: "say", "I split this among \(agents.count == 1 ? "an agent and me" : agents.count == 3 ? "three agents" : "twelve agents").")]
        for (index, agent) in agents.enumerated() {
            let input = String(decoding: (try? JSONSerialization.data(withJSONObject: ["prompt": agent.task])) ?? Data(), as: UTF8.self)
            events += [.toolStarted(id: "spawn-\(index)", name: "spawn_agent", kind: .other, title: agent.task), .toolInput(id: "spawn-\(index)", input), .toolFinished(id: "spawn-\(index)", output: nil, failed: false),
                       .toolUpdated(id: "spawn-\(index)", ChatToolUpdate(status: agent.live ? .runsOn : agent.state == .failed ? .failed : .done)), .agent(agent)]
        }
        if let asks = agents.first(where: \.asks) {
            events += [.child(of: asks.call, .toolStarted(id: "run", name: "commandExecution", kind: .execute, title: "npm run seed")),
                       .child(of: asks.call, .approval(id: "ask", ChatApproval(tool: "run", kind: .execute, summary: "Run npm run seed", options: [.once, .session, .deny])))]
        } else if live { events.append(.crew(ChatAgents.roll(agents))) }
        if !live { events += [.text(id: "end", "The total is rounded twice. I round it once, at the end, and all 41 tests pass."), .turnEnded(.endTurn, usage: nil)] }
        func spin(_ done: () -> Bool) { let end = Date().addingTimeInterval(5); while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) } }
        let conversation = conversation, engine = engine
        Task { try? await conversation.send("The total in the cart is sometimes a cent too high. Find out why and fix it.") }
        spin { conversation.status == .working }
        Task { for event in events { await engine.say(event) }; await engine.say(.title("Cart totals.")) }
        spin { conversation.transcript.title == "Cart totals." }
        if live { conversation.turnBegan = Date().addingTimeInterval(-96) }
    }
    /// One card alone, which takes the keys.
    func asks(_ approval: ChatApproval) {
        let conversation = conversation, engine = engine, events: [ChatEvent] = [.toolStarted(id: "run", name: "run", kind: approval.kind, title: "npm run seed"), .toolInput(id: "run", #"{"command":"npm run seed"}"#), .approval(id: "ask", approval)]
        Task { try? await conversation.send("Go"); for event in events { await engine.say(event) } }
        let end = Date().addingTimeInterval(5)
        while conversation.transcript.pendingApproval == nil, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
    }
    func look() {
        if let turn = conversation.turns.first?.id { conversation.folds.watch(turn) }
        if scene == .more || scene == .opened { conversation.folds.flip("crew:spawn-0") }
        if scene == .opened { conversation.folds.flip("agent:agent-0") }
    }
}
