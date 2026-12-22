import SwiftUI
import AppKit

// Chats on one engine take turns (see ChatTurns.swift): who goes when, what a message waits for, and that it is never lost
// and never sent twice. Its pictures: SHELLSTAR_RENDER_ONLY=turns.

/// A chat that notes when it is let go.
@MainActor private final class LineStandIn: ChatInLine {
    var held: ChatHeld?
    var went = 0
    func itsTurn() { went += 1 }
}

/// An engine on this Mac, or on another computer.
private struct LineEngine: Engine {
    var identity = "one"
    var local = true
    var kind: EngineKind { .omlx }
    var name: String { identity }
    var capabilities: EngineCapabilities { [] }
    var source: URL { URL(string: "https://example.com/engine")! }
    var runner: [String] { ["/nowhere/runner"] }
    func present() -> Bool { true }
    func health() async -> Catalog.State { .ready }
    func catalog(for tool: String) async -> Catalog { Catalog(state: .ready) }
    func change(_ change: Catalog.Change, _ id: String) async -> Outcome { .done }
    func activity() async -> Int? { nil }
    func pace() async -> [String: Pace]? { nil }
    func speeds() -> [String: Speed] { [:] }
    func recent() -> [String: Speed] { [:] }
    func port() -> Int? { nil }
}

/// A line of stand-ins whose clock and chats the checks set.
@MainActor private final class LineBench {
    let turns = ChatTurns()
    var facts: [ChatTurns.Fact] = []
    var chats: [String: LineStandIn] = [:]
    var ids: [String: UUID] = [:]
    var now = Date(timeIntervalSince1970: 1_798_000_000)
    var shown: String?
    var benchmark: ChatTurns.Benchmark?

    init(_ names: String..., engine: (any Engine)? = LineEngine()) {
        for name in names {
            let id = UUID()
            ids[name] = id
            chats[name] = LineStandIn()
            facts.append(ChatTurns.Fact(id: id, name: name, folder: "/p/" + name, engine: engine, title: { "Title of " + name }))
        }
        turns.facts = { [unowned self] in self.facts }
        turns.shown = { [unowned self] in self.shown.flatMap { self.ids[$0] } }
        turns.benchmark = { [unowned self] in self.benchmark }
        turns.now = { [unowned self] in self.now }
        // Nothing here waits for a real clock: the checks look themselves.
        turns.step = .seconds(3600)
    }
    func set(_ name: String, _ change: (inout ChatTurns.Fact) -> Void) {
        guard let index = facts.firstIndex(where: { $0.id == ids[name] }) else { return }
        change(&facts[index])
    }
    func state(_ name: String, _ state: ChatTurns.Fact.State) { set(name) { $0.state = state } }
    /// Asks for the engine. True: it goes at once.
    func enter(_ name: String) -> Bool { turns.enter(ids[name]!, chats[name]!) }
    /// Its turn began, as the app sees a moment after it was let go.
    func begins(_ name: String) { state(name, .working); set(name) { $0.sign = self.now } }
    /// Its turn is over.
    func ends(_ name: String) { state(name, .resting); turns.leave(ids[name]!); turns.look() }
    func close(_ name: String) { facts.removeAll { $0.id == ids[name] }; turns.look() }
    func later(_ seconds: TimeInterval) { now += seconds; turns.look() }
    func held(_ name: String) -> String? { chats[name]!.held?.words }
    func went(_ name: String) -> Int { chats[name]!.went }
}

extension Tests {
    /// SHELLSTAR_TEST_ONLY=turns runs these alone.
    static func chatTurns(_ temp: URL) async throws {
        turnsWords()
        turnsOrder()
        turnsLine()
        turnsIdle()
        turnsBenchmark()
        try turnsLeft(temp)
        try await turnsInChats(temp)
        try await turnsQueue(temp)
        try await turnsWrongRow(temp)
        try await turnsKept(temp)
        try await turnsSetting(temp)
    }

    private static func soon(_ limit: Duration = .seconds(20), _ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while clock.now < end {
            if await done() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await done()
    }

    private static func turnsWords() {
        let since = Date(timeIntervalSince1970: 1_798_000_000)
        func held(_ ahead: ChatHeld.Ahead) -> ChatHeld { ChatHeld(ahead: ahead, since: since) }
        let shop = held(.chats("shop", more: 0)), bench = held(.benchmark(about: ChatHeld.about(24.4 * 60)))
        check(shop.words == "Waiting for shop" && shop.waited(at: since + 72.9) == "1:12" && shop.waited(at: since - 5) == "0:00"
              && held(.chats("shop", more: 1)).words == "Waiting for shop and 1 more",
              "A message says for whom it waits, and how long already")
        check(bench.words == "Waiting for the benchmark, about 25 min" && bench.line == "Waiting for the benchmark"
              && bench.waited(at: since + 72) == nil && held(.benchmark(about: nil)).words == "Waiting for the benchmark",
              "For the benchmark it says about how long that still takes")
        check([0, 61, 3_540, 3_600, 3_900, 7_100].map(ChatHeld.about) == ["1 min", "2 min", "59 min", "1 h", "1 h 05 min", "2 h"]
              && ChatHeld.about(.infinity) == "a long time",
              "The time is in whole minutes, never none: \([0, 61, 3_540, 3_600, 3_900, 7_100].map(ChatHeld.about))")
    }

    private static func turnsOrder() {
        let since = Date(timeIntervalSince1970: 0), ids = (0 ..< 4).map { _ in UUID() }
        func waiter(_ index: Int, passed: Int = 0) -> ChatWaiter { ChatWaiter(id: ids[index], number: index, since: since, passed: passed) }
        func order(_ waiters: [ChatWaiter], shown: Int? = nil) -> [Int] {
            ChatWaiter.order(waiters, shown: shown.map { ids[$0] }).map { waiter in ids.firstIndex(of: waiter.id)! }
        }
        let all = [waiter(2), waiter(0), waiter(1)]
        check(order(all) == [0, 1, 2], "The one that waits longest goes first")
        check(order(all, shown: 2) == [2, 0, 1] && order(all, shown: 3) == [0, 1, 2], "The chat being looked at goes before it")
        check(order([waiter(0, passed: 1), waiter(1), waiter(2)], shown: 2) == [2, 0, 1]
              && order([waiter(0), waiter(1, passed: 2), waiter(2)], shown: 2) == [1, 2, 0],
              "One that was passed over twice goes next, whoever is looked at")
    }

    private static func turnsLine() {
        var line = LineBench("shop", "docs", "site")
        check(line.enter("shop"), "With nobody at work a message goes at once")
        check(!line.enter("docs") && line.held("docs") == "Waiting for shop",
              "The next one waits from that moment, before the first one's turn has begun to show")
        line.begins("shop")
        line.later(60)
        check(line.went("docs") == 0 && !line.enter("site") && line.held("site") == "Waiting for shop and 1 more",
              "While that chat works both wait, the later one for both: \(line.held("site") ?? "-")")
        line.ends("shop")
        check(line.went("docs") == 1 && line.held("docs") == nil && line.went("site") == 0 && line.held("site") == "Waiting for docs",
              "Its turn over, the first goes, once, and the other waits for that one")
        line.later(5)
        check(line.went("site") == 0, "One that was let go counts before its turn shows")
        line.later(6)
        check(line.went("site") == 1, "but not for longer than a moment: a command may begin no turn")

        // An approval or a question frees the engine, and the answer is never held back.
        line = LineBench("shop", "docs", "site")
        _ = line.enter("shop")
        line.begins("shop")
        _ = line.enter("docs")
        line.state("shop", .asking)
        line.turns.look()
        check(line.went("docs") == 1, "Nobody waits for a chat that itself waits for the person")
        line.begins("docs")
        line.begins("shop")
        check(!line.enter("site") && line.held("site") == "Waiting for shop and 1 more" && line.chats["shop"]?.held == nil,
              "After the answer it goes on beside the other, and the third waits for both")
        line.ends("shop")
        check(line.went("site") == 0 && line.held("site") == "Waiting for docs", "One of two over is not enough")
        line.close("docs")
        check(line.went("site") == 1, "A chat that was closed holds nobody")
        line = LineBench("shop", "docs", "site")
        _ = line.enter("shop")
        line.begins("shop")
        _ = line.enter("docs")
        _ = line.enter("site")
        line.close("docs")
        check(line.turns.waiting.map(\.id) == [line.ids["site"]!] && line.held("site") == "Waiting for shop" && line.went("docs") == 0,
              "nor one that was closed while it waited, whose message does not go")

        // Send Anyway, and taking the message back.
        line = LineBench("shop", "docs", "site")
        _ = line.enter("shop")
        line.begins("shop")
        _ = line.enter("docs")
        _ = line.enter("site")
        line.turns.pass(line.ids["docs"]!)
        line.turns.look()
        check(line.held("docs") == nil && line.enter("docs") && line.held("site") == "Waiting for shop and 1 more",
              "Send Anyway goes beside the one at work, and the others wait for both")
        line.turns.giveUp(line.ids["site"]!)
        line.ends("shop")
        line.ends("docs")
        check(line.went("site") == 0 && line.turns.waiting.isEmpty, "What was taken back does not go")

        // The chat being looked at goes first, but not for ever.
        line = LineBench("shop", "docs", "site")
        line.shown = "shop"
        _ = line.enter("shop")
        line.begins("shop")
        _ = line.enter("docs")
        var order: [String] = []
        for _ in 0 ..< 3 {
            line.turns.leave(line.ids["shop"]!)
            if line.enter("shop") { order.append("shop"); line.begins("shop"); continue }
            order.append("docs")
            // Its turn shows as over a moment after it asked for the next one.
            line.state("shop", .resting)
            line.turns.look()
        }
        check(order == ["shop", "shop", "docs"] && line.held("shop") == "Waiting for docs" && line.went("docs") == 1,
              "The chat being looked at goes on twice before one that waits, then it is that one's turn: \(order)")

        // Two chats in one project are told apart by their own names.
        line = LineBench("shop", "docs")
        line.set("docs") { $0 = ChatTurns.Fact(id: $0.id, name: "shop", folder: "/p/shop", engine: $0.engine) }
        _ = line.enter("shop")
        _ = line.enter("docs")
        check(line.held("docs") == "Waiting for Title of shop", "One in the same project is called by its own name: \(line.held("docs") ?? "-")")

        // Which chats stand in one line.
        line = LineBench("shop", "docs")
        line.set("docs") { $0 = ChatTurns.Fact(id: $0.id, name: "docs", folder: "/p/docs", engine: LineEngine(identity: "two")) }
        check(line.enter("shop") && line.enter("docs"), "Chats on two engines don't wait for each other")
        line = LineBench("shop", "docs", engine: LineEngine(local: false))
        check(line.enter("shop") && line.enter("docs"), "Nobody waits for an engine on another computer")
        line = LineBench("shop", "docs")
        line.turns.on = { _ in false }
        check(line.enter("shop") && line.enter("docs"), "Nor with Chats Take Turns switched off")
        line = LineBench("shop", "docs", "site")
        _ = line.enter("shop")
        _ = line.enter("docs")
        _ = line.enter("site")
        line.turns.on = { _ in false }
        line.turns.look()
        check(line.went("docs") == 1 && line.went("site") == 1, "Switched off while some wait, they all go")
        line = LineBench("shop", "docs")
        _ = line.enter("shop")
        line.begins("shop")
        _ = line.enter("docs")
        line.set("docs") { $0 = ChatTurns.Fact(id: $0.id, name: "docs", folder: "/p/docs", engine: LineEngine(identity: "two")) }
        line.turns.look()
        check(line.went("docs") == 1, "A chat that moves to another engine meanwhile stands in that one's line, which is free")

        // A chat in its terminal, whose turn's end the app may never hear of.
        line = LineBench("shop", "docs")
        line.set("shop") { $0.terminal = true }
        line.begins("shop")
        check(!line.enter("docs"), "A chat in its terminal counts while it works")
        line.later(119)
        let before = line.went("docs")
        line.later(2)
        check(before == 0 && line.went("docs") == 1, "but for two minutes at most after its last sign of it")
        line = LineBench("shop", "docs")
        line.set("shop") { $0.terminal = true }
        line.begins("shop")
        _ = line.enter("docs")
        line.later(119)
        line.begins("shop")
        line.later(60)
        check(line.went("docs") == 0, "A new sign counts from then")
    }

    /// What an engine says of itself.
    private static func turnsIdle() {
        let one = LineEngine().line!
        func waiting() -> LineBench {
            let line = LineBench("shop", "docs", "site")
            _ = line.enter("shop")
            line.begins("shop")
            _ = line.enter("docs")
            return line
        }
        func heard(_ line: LineBench, _ active: Int?, after seconds: TimeInterval, places: Int? = nil) {
            line.now += seconds
            line.turns.heard(ChatTurns.Said(active: active, places: places), one)
            line.turns.look()
        }
        var line = waiting()
        heard(line, 0, after: 1)
        let once = line.went("docs")
        heard(line, 0, after: 15)
        check(once == 0 && line.went("docs") == 1, "An engine that answers nobody in two looks is free, whatever a chat says")
        line.begins("docs")
        _ = line.enter("site")
        heard(line, 0, after: 1)
        check(line.went("site") == 0, "and the next one needs two looks again")
        line = waiting()
        heard(line, 0, after: 1)
        heard(line, 1, after: 15)
        heard(line, 0, after: 15)
        check(line.went("docs") == 0, "An engine at work in between is not idle")
        line = waiting()
        heard(line, 0, after: 1)
        line.now += 5
        line.set("shop") { $0.sign = line.now }
        heard(line, 0, after: 10)
        check(line.went("docs") == 0, "nor is one whose chat went on between the two looks: it runs its tools by turns with the model")
        line = waiting()
        for _ in 0 ..< 5 { heard(line, nil, after: 15) }
        check(line.went("docs") == 0, "One that does not say holds, as far as the app knows")

        line = waiting()
        heard(line, 1, after: 1, places: 2)
        check(line.went("docs") == 1 && !line.enter("site") && line.held("site") == "Waiting for shop and 1 more",
              "An engine that answers two at once has two chats at work, and the third waits")
    }

    private static func turnsBenchmark() {
        let one = LineEngine().line!
        let line = LineBench("shop", "docs")
        line.benchmark = ChatTurns.Benchmark(line: one, left: 24.4 * 60)
        check(!line.enter("shop") && line.held("shop") == "Waiting for the benchmark, about 25 min",
              "The benchmark goes first, and says about how long it takes: \(line.held("shop") ?? "-")")
        for _ in 0 ..< 3 {
            line.now += 15
            line.turns.heard(ChatTurns.Said(active: 0, places: 4), one)
            line.turns.look()
        }
        check(line.went("shop") == 0, "It keeps the engine to its end, also between two of its runs")
        line.benchmark?.left = 58
        line.turns.look()
        check(line.held("shop") == "Waiting for the benchmark, about 1 min", "The time goes down")
        line.turns.pass(line.ids["shop"]!)
        check(line.enter("shop") && line.turns.working(one), "Send Anyway works beside the benchmark too, which knows of it")
        _ = line.enter("docs")
        line.ends("shop")
        line.benchmark = nil
        line.turns.look()
        check(line.went("docs") == 1, "When it is over the chats go on")
        line.ends("docs")
        line.benchmark = ChatTurns.Benchmark(line: "two", left: nil)
        check(line.enter("shop"), "One on another engine holds nobody here")
    }

    /// How long the benchmark still takes: what is done is behind it, and the time that passes counts.
    private static func turnsLeft(_ temp: URL) throws {
        let suites = BenchSuite.available(in: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Benchmark/Suites"))
        guard let suite = suites.first else { return check(false, "The app has a suite") }
        let done = benchShippedSample(suite, model: "Qwen3-Coder-30B")
        guard let plan = BenchPlan.resuming(done, suites: suites) else { return check(false, "The sample can go on") }
        var half = done, begun = done
        half.runs = Array(done.runs.prefix(done.runs.count / 2))
        begun.runs = []
        let whole = plan.estimate(history: [done], after: begun), rest = plan.estimate(history: [done], after: half)
        check(whole > rest && rest > 0 && plan.estimate(history: [done], after: done) == 0 && plan.estimate(history: [done]) >= whole,
              "What is done is no longer in the time a benchmark still takes: \(whole), \(rest)")
        let coordinator = BenchCoordinator(runner: BenchRunner(engine: BenchEngine.make(LineEngine())), archive: BenchArchive(folder: temp.appendingPathComponent("turns-bench")))
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        check(coordinator.left(history: [], speeds: [:], now: now) == nil, "With none under way there is no time")
        half.state = .running
        coordinator.pretend(half, phase: .running, current: nil, live: BenchLive(), plan: plan)
        let first = coordinator.left(history: [done], speeds: [:], now: now), later = coordinator.left(history: [done], speeds: [:], now: now + 60)
        check(first.map { $0 > 0 } == true && later == max((first ?? 0) - 60, 0) && coordinator.left(history: [done], speeds: [:], now: now + 1e6) == 0,
              "It goes down as time passes, and never below nothing: \(first ?? -1), \(later ?? -1)")
        coordinator.pretend(done, phase: .finished, current: nil, live: BenchLive(), plan: plan)
        check(coordinator.left(history: [done], speeds: [:], now: now) == nil, "Done, it holds nobody")
    }

    // MARK: With the conversations themselves

    /// Chats in the window with engines that run no program, in one line.
    @MainActor private final class Window {
        let chats = OpenChats()
        var engines: [OpenChat.ID: FakeChatEngine] = [:]
        var made: [OpenChat.ID: Int] = [:]
        let engine = LineEngine()

        init(folders: URL) {
            chats.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in })
            chats.setNotifies(false)
            chats.chatMode.engine = { [unowned self] chat, _ in
                let engine = FakeChatEngine(harness: chat.tool, restartsFor: .bypass)
                engines[chat.id] = engine
                made[chat.id, default: 0] += 1
                return engine
            }
            chats.chatMode.history = { _, _, _ in nil }
            chats.chatMode.recorded = { _, _, _ in true }
            // Changes alone move the line here: a second would hide one that is missed.
            chats.turns.step = .seconds(3600)
        }
        func open(_ name: String, tool: String = "claude") -> (OpenChat, ChatSessionController) {
            let chat = OpenChat.conversing(folder: "/Users/person/" + name, model: "m", tool: tool, engine: engine, font: chats.font, theme: chats.theme)
            chats.add(chat)
            chat.beginInChat()
            return (chat, chat.conversation!)
        }
        /// What a chat's harness was sent, in order, over all its runs' engines but the ones before the last.
        func sent(_ chat: OpenChat) async -> [String] { await engines[chat.id]?.asked.filter { !$0.hasPrefix("start") } ?? [] }
        func say(_ chat: OpenChat, _ event: ChatEvent) async { await engines[chat.id]?.say(event) }
        func write(_ words: String, in conversation: ChatSessionController) async throws {
            conversation.draft = words
            try await conversation.enter()
        }
    }

    private static func turnsInChats(_ temp: URL) async throws {
        let window = Window(folders: temp)
        let (docs, reads) = window.open("design-system"), (shop, asks) = window.open("coffee-store")
        _ = await soon { reads.running && asks.running }
        try await window.write("Update the button docs", in: reads)
        check(await soon { docs.activity == .working }, "The first chat works")
        try await window.write("Refuse codes that have ended", in: asks)
        check(asks.held?.words == "Waiting for design-system" && asks.queued.map(\.text) == ["Refuse codes that have ended"] && asks.draft.isEmpty
              && asks.sending == nil && asks.hint("Claude Code") != "Queue a message for Claude Code…",
              "The other's message waits in its queue, and says for whom")
        check(SidebarMood.of(shop) == .held && !SidebarMood.held.needs && SidebarWords.line(shop) == "Waiting for design-system"
              && SidebarWords.title(shop) == "Refuse codes that have ended" && shop.status == "Waiting for design-system" && !shop.attention,
              "Its row says the same, called by what it was asked, and calls nobody: \(SidebarWords.title(shop)), \(SidebarWords.line(shop))")
        let before = await window.sent(shop)
        await window.say(docs, .turnEnded(.endTurn, usage: nil))
        check(await soon { shop.activity == .working }, "It goes by itself once the first is done")
        var sent = await window.sent(shop)
        check(before.isEmpty && sent == ["send Refuse codes that have ended"] && asks.held == nil && asks.queued.isEmpty && SidebarMood.of(shop) == .working,
              "once: \(sent)")

        // A question to the person frees the engine, and the answer goes on at once.
        try await window.write("And the links", in: reads)
        check(reads.held?.words == "Waiting for coffee-store", "Now the first waits for the second")
        await window.say(shop, .toolStarted(id: "b", name: "Bash", kind: .execute, title: "npm test"))
        await window.say(shop, .approval(id: "a", ChatApproval(tool: "b", kind: .execute, summary: "npm test", options: [.once, .deny])))
        check(await soon { docs.activity == .working }, "While that one asks the person, the engine is free")
        try await asks.approve("a", .once)
        check(await soon { shop.activity == .working } && asks.held == nil && docs.activity == .working, "After the answer it goes on, beside the other")

        // What goes into a turn that runs is never held.
        asks.draft = "Mind the time zones"
        try await asks.enter()
        check(asks.held == nil && asks.queued.map(\.text) == ["Mind the time zones"], "What is written during a turn waits for that turn, for nobody else")
        try await window.write("And the links", in: asks)
        await window.say(shop, .turnEnded(.endTurn, usage: nil))
        check(await soon { asks.held != nil } && asks.queued.map(\.text) == ["Mind the time zones", "And the links"]
              && asks.held?.words == "Waiting for design-system", "At its end the queue waits for the other chat as it stands, message by message")

        // The program ends while its message waits, and the one ahead is closed.
        await window.say(shop, .ended(error: "gone"))
        check(await soon { asks.queued.isEmpty } && asks.draft == "Mind the time zones\n\nAnd the links" && asks.held == nil,
              "A program that goes gives the message back to the composer")
        try await asks.enter()
        check(await soon { asks.held != nil } && asks.draft.isEmpty, "Sent again, it starts the program and waits again")
        window.chats.close(docs)
        check(await soon { shop.activity == .working }, "A chat ahead that is closed lets it go")
        sent = await window.sent(shop)
        check(sent == ["send Mind the time zones\n\nAnd the links"] && window.made[shop.id] == 2, "once: \(sent)")
        window.chats.endAll()
        _ = await soon { !window.chats.busy }
    }

    /// A chat whose row says Working with no turn open keeps nobody waiting: neither one that asks after that, nor one that
    /// waits already. Its engine doesn't say whether it answers anybody, and no second passes (`Window`).
    private static func turnsWrongRow(_ temp: URL) async throws {
        let window = Window(folders: temp)
        let (docs, reads) = window.open("design-system"), (shop, asks) = window.open("coffee-store")
        _ = await soon { reads.running && asks.running }
        try await window.write("Update the button docs", in: reads)
        _ = await soon { docs.activity == .working }
        try await window.write("Refuse codes that have ended", in: asks)
        check(asks.held?.words == "Waiting for design-system", "One waits for a turn that is open")
        await window.say(docs, .turnEnded(.endTurn, usage: nil))
        _ = await soon { docs.activity == .done }
        reads.heard(.activity(.working, reason: nil))
        check(docs.activity == .working && !reads.busy, "The row is wrong now")
        check(await soon(.seconds(3)) { shop.activity == .working } && asks.held == nil, "The one that waited goes all the same")
        await window.say(shop, .turnEnded(.endTurn, usage: nil))
        _ = await soon { shop.activity == .done }
        try await window.write("And the links", in: asks)
        check(await soon(.seconds(3)) { shop.activity == .working } && asks.held == nil && docs.activity == .working, "and so does the next message, at once")
        // The other way round: a turn that is open holds the engine, whatever the row says.
        shop.conversation?.heard(.activity(.done, reason: nil))
        try await window.write("Update the link docs", in: reads)
        check(reads.held?.words == "Waiting for coffee-store" && shop.activity == .done, "A turn that is open is waited for, though its row says Done: \(reads.held?.words ?? "-")")
        await window.say(shop, .turnEnded(.endTurn, usage: nil))
        check(await soon(.seconds(3)) { reads.held == nil && reads.busy }, "until it ends")
        window.chats.endAll()
        _ = await soon { !window.chats.busy }
    }

    /// Everything a person can do with what waits.
    private static func turnsQueue(_ temp: URL) async throws {
        let window = Window(folders: temp)
        let (docs, reads) = window.open("docs"), (shop, asks) = window.open("shop")
        _ = await soon { reads.running && asks.running }
        try await window.write("Work", in: reads)
        _ = await soon { docs.activity == .working }

        try await window.write("One", in: asks)
        try await window.write("Two", in: asks)
        check(asks.queued.map(\.text) == ["One", "Two"] && asks.held != nil, "A second message stands behind the first")
        asks.draft = "Three"
        check(asks.sending == .queue, "and the button says Queue")
        asks.draft = ""
        asks.editQueued(asks.queued[0].id)
        check(asks.draft == "One" && asks.queued.map(\.text) == ["Two"] && asks.held != nil, "Edit takes one back, and the other waits on")
        asks.unqueue(asks.queued[0].id)
        check(asks.queued.isEmpty && asks.held == nil && window.chats.turns.waiting.isEmpty, "With the last one taken out nothing waits")
        try await asks.enter()
        _ = await soon { asks.held != nil }
        shop.interrupt()
        check(await soon { asks.held == nil } && asks.draft == "One" && asks.queued.isEmpty, "Stop gives it back to the composer")
        var sent = await window.sent(shop)
        check(sent.isEmpty && docs.activity == .working, "and stops no turn, here or there: \(sent)")

        // Send Anyway, with what stands behind it.
        try await asks.enter()
        try await window.write("Two", in: asks)
        let sends = asks.sends
        asks.sendAnyway()
        check(await soon { shop.activity == .working } && docs.activity == .working && asks.held == nil && asks.queued.isEmpty && asks.sends == sends + 1,
              "Send Anyway goes beside the one at work")
        sent = await window.sent(shop)
        check(sent == ["send One\n\nTwo"], "with all that waited, as one message: \(sent)")
        // Long into its turn, with the other still at work: what goes into a turn that runs is never held.
        window.chats.turns.now = { Date() + 60 }
        try await asks.run(ChatCommand(name: "status", description: "", kind: .engine))
        sent = await window.sent(shop)
        check(sent.last == "send /status" && asks.held == nil && asks.queued.isEmpty, "A command given while the turn runs goes at once: \(sent)")
        window.chats.turns.now = { Date() }
        await window.say(shop, .turnEnded(.endTurn, usage: nil))
        _ = await soon { asks.status == .idle && shop.activity != .working }

        // One of them alone, and a command, which can be part of no message.
        try await window.write("Three", in: asks)
        try await window.write("Four", in: asks)
        try await asks.sendNow(asks.queued[1].id)
        check(await soon { shop.activity == .working } && asks.queued.map(\.text) == ["Three"] && asks.held == nil,
              "Send Now on another sends that one, and the rest waits for its end")
        await window.say(shop, .turnEnded(.endTurn, usage: nil))
        check(await soon { asks.held != nil } && asks.queued.map(\.text) == ["Three"], "and then for the engine")
        let command = ChatCommand(name: "init", description: "", kind: .engine)
        await window.say(shop, .commands([command]))
        _ = await soon { asks.commands.contains { $0.named("init") } }
        asks.commandLull = .milliseconds(20)
        try await asks.run(command, arguments: "short")
        check(asks.queued.map(\.text) == ["Three", "/init short"], "A command waits as it is typed: \(asks.queued.map(\.text))")
        await window.say(docs, .turnEnded(.endTurn, usage: nil))
        check(await soon { shop.activity == .working } && asks.queued.map(\.text) == ["/init short"], "The words go first")
        await window.say(shop, .turnEnded(.endTurn, usage: nil))
        check(await soon { asks.queued.isEmpty && asks.busy }, "The command goes after them")
        sent = await window.sent(shop)
        check(sent == ["send One\n\nTwo", "send /status", "send Four", "send Three", "send /init short"], "each once, the command alone: \(sent)")
        await window.say(shop, .turnEnded(.endTurn, usage: nil))
        _ = await soon { asks.status == .idle && shop.activity != .working }

        // An earlier message written again takes the conversation back at once, and waits as any other.
        try await window.write("More work", in: reads)
        _ = await soon { docs.activity == .working }
        guard let first = asks.messages.first?.item.id else { return check(false, "The conversation has messages") }
        asks.edit(first)
        asks.draft = "One, but shorter"
        try await asks.submit()
        check(asks.held != nil && asks.editing == nil && asks.queued.map(\.text) == ["One, but shorter"], "An earlier message written again waits too")
        await window.say(docs, .turnEnded(.endTurn, usage: nil))
        check(await soon { await window.sent(shop).last == "send One, but shorter" }, "and goes when it is its turn")
        window.chats.endAll()
        _ = await soon { !window.chats.busy }

        // Beside a chat in its terminal, which says only now and then that it is at work.
        let mixed = Window(folders: temp)
        let terminal = OpenChat.still(folder: "/Users/person/site", model: "m", tool: "opencode", phase: .running, engine: mixed.engine)
        mixed.chats.add(terminal)
        let (_, writes) = mixed.open("shop")
        _ = await soon { writes.running }
        terminal.hookReported(HookReport(state: .working))
        try await mixed.write("Hello", in: writes)
        check(writes.held?.words == "Waiting for site", "A message waits for a chat in its terminal too: \(writes.held?.words ?? "-")")
        mixed.chats.turns.now = { Date() + 121 }
        mixed.chats.turns.look()
        check(await soon { writes.status == .working } && terminal.activity == .working, "but not for one whose turn's end the app never heard of")
        mixed.chats.endAll()
        _ = await soon { !mixed.chats.busy }
    }

    /// What waits across a new start of the program, a move to the terminal and a quit.
    private static func turnsKept(_ temp: URL) async throws {
        let window = Window(folders: temp)
        let (docs, reads) = window.open("docs"), (shop, asks) = window.open("shop")
        _ = await soon { reads.running && asks.running }
        try await window.write("Work", in: reads)
        _ = await soon { docs.activity == .working }
        try await window.write("Then this", in: asks)
        check(asks.held != nil, "A message waits")

        // Another mode starts the harness again: the message waits on, and goes to the new program.
        try await asks.setPermission(.bypass)
        check(window.made[shop.id] == 2 && asks.queued.map(\.text) == ["Then this"] && asks.held != nil && asks.draft.isEmpty,
              "A program that starts again keeps what waits: \(asks.queued.map(\.text)), \(asks.draft)")
        let kept = KeptComposer(asks)
        check(kept?.queued.map(\.text) == ["Then this"], "A quit keeps it with the chat")

        // Put back after a quit, it is in the queue, and goes before what is written next.
        let engine = FakeChatEngine()
        let back = ChatSessionController(harness: "claude", folder: "/x", model: "m", session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d") { _ in engine }
        kept?.restore(into: back)
        check(back.queued.map(\.text) == ["Then this"] && back.held == nil && !back.active, "After the next start it is there, and nothing runs")
        back.draft = "And that"
        try await back.submit()
        check(await soon { back.status == .working }, "The next message starts the chat")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        check(await engine.asked.filter { $0.hasPrefix("send") } == ["send Then this\n\nAnd that"],
              "What had waited goes before the new one, in one message with it, as a queue goes: \(await engine.asked)")
        await back.end()

        // To the terminal and back.
        window.chats.chatMode.resume = { _, _, _ in }
        let moved = await shop.switchToTerminal()
        guard case .switched = moved else { return check(false, "The chat moves to its terminal: \(moved)") }
        check(shop.heldComposer?.queued.map(\.text) == ["Then this"] && asks.held == nil, "A chat that moves to its terminal keeps its message")
        check(await soon { window.chats.turns.waiting.isEmpty }, "It waits for nobody any more")
        _ = await shop.switchToChat()
        check(shop.conversation?.queued.map(\.text) == ["Then this"] && shop.conversation?.held == nil && shop.heldComposer == nil,
              "Back in the Chat view it is over the composer again")
        let sent = await window.sent(shop)
        check(sent.isEmpty && docs.activity == .working, "and it was sent to nobody: \(sent)")
        window.chats.endAll()
        _ = await soon { !window.chats.busy }

        // A message the harness refuses to take is given back.
        let failing = Window(folders: temp)
        let (_, first) = failing.open("docs"), (last, second) = failing.open("shop")
        _ = await soon { first.running && second.running }
        try await failing.write("Work", in: first)
        _ = await soon { first.status == .working }
        try await failing.write("Lost?", in: second)
        second.writers = { _ in "Another program has it open." }
        await first.stop()
        check(await soon { second.draft == "Lost?" } && second.queued.isEmpty && second.held == nil && second.notice == "Another program has it open.",
              "A message that can't go when its turn comes is back in the composer, with why: \(second.draft), \(second.notice ?? "-")")
        check(!failing.chats.turns.working(LineEngine().line!) || last.activity == .working, "and holds the engine from nobody")
        failing.chats.endAll()
        _ = await soon { !failing.chats.busy }
    }

    /// Settings › Engine › Chats Take Turns.
    private static func turnsSetting(_ temp: URL) async throws {
        let store = Store(temp.appendingPathComponent("turns"))
        check(store.turnless.isEmpty, "Chats take turns until the person says otherwise")
        try store.setTurnless([.ollama, .endpoint])
        let written = try String(contentsOf: store.file(Store.turns), encoding: .utf8)
        check(Store(store.dir).turnless == [.ollama, .endpoint] && written == "ollama\nendpoint\n", "The choice is each engine's own: \(written.debugDescription)")
        check(LineEngine().line == "one" && LineEngine(local: false).line == nil
              && EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:8080"), key: "a", helper: "/x", live: EndpointLive()).line
              == EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:8080", preset: .llama), key: "b", helper: "/x", live: EndpointLive()).line
              && EndpointEngine(settings: EndpointSettings(url: "http://192.168.1.20:8080", confirmed: "http://192.168.1.20:8080"), key: "", helper: "/x",
                                live: EndpointLive()).line == nil,
              "An endpoint has one line by its address, and none on another computer")

        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, services: inert,
                                engines: { kind, _ in FakeEngine(kind: kind, answer: { _ in Catalog(state: .timeout) }) })
        await state.settled()
        state.reload()
        let there = OpenChat.still(folder: "/p", model: "m", phase: .running), update = OpenChat.still(folder: "/p", model: "m", mode: .update, phase: .running)
        let cloud = OpenChat.still(folder: "/p", model: "qwen4:cloud", phase: .running, engine: FakeEngine(kind: .ollama, answer: { _ in Catalog(state: .timeout) }))
        check(state.terminals.engine(there)?.kind == .omlx && state.terminals.engine(update) == nil && state.terminals.engine(cloud) == nil,
              "A chat stands in its engine's line, but an update needs none, and a model on another computer has none here")
        let row = SettingsCatalog.row(Store.turns)
        check(state.takesTurns(.omlx) && !state.takesTurns(.ollama) && state.offers(row) && SettingsCatalog.rows(in: .engine).map(\.id).prefix(2) == [Store.engine, Store.turns],
              "The window reads it, under the engine it is for")
        state.setTakesTurns(.omlx, false)
        await state.settled()
        check(Store(store.dir).turnless == [.omlx, .ollama, .endpoint], "and writes it")
        state.setTakesTurns(.omlx, true)
        await state.settled()
        check(state.takesTurns(.omlx) && Store(store.dir).turnless == [.ollama, .endpoint], "and back")
    }
}
