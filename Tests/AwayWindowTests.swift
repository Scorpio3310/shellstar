import AppKit
import SwiftUI
import Foundation

/// What the harnesses' stand-ins were asked, in the order it came.
@MainActor private final class AwayLog { var all: [String] = [] }

/// An engine that says what a check tells it to, for a chat that is left alone. Each start of the chat has one of its own.
private actor AwayEngine: ChatEngine {
    nonisolated let harness = "claude"
    nonisolated let events: AsyncStream<ChatEvent>
    private let continuation: AsyncStream<ChatEvent>.Continuation
    private let log: AwayLog
    private var card: String?
    /// It runs, and hasn't said yet that it is there, as Claude Code in its first seconds.
    private let mute: Bool
    /// It takes a message and says nothing of it any more.
    private let deaf: Bool
    /// Its start comes to no end, as at a question of macOS's behind the lock screen.
    private let stuck: Bool
    private var begun: ChatPermission?, over = false, slow = false
    /// It takes messages while it works, and has these that the model hasn't read.
    private var takes = false, waits: [(id: String, message: ChatUserMessage)] = []
    /// The mode that the harness was told last.
    private(set) var mode = ChatPermission.ask
    init(_ log: AwayLog, mute: Bool = false, deaf: Bool = false, stuck: Bool = false, takes: Bool = false) {
        (self.log, self.mute, self.deaf, self.stuck, self.takes) = (log, mute, deaf, stuck, takes)
        (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
    }
    private func note(_ words: String) async { await MainActor.run { [log] in log.all.append(words) } }
    /// What it is asked to do takes its time from now on, or no longer.
    func lags(_ on: Bool) { slow = on }
    private func lag() async { while slow { try? await Task.sleep(for: .milliseconds(5)) } }
    /// A mode that never asks it takes only as it starts, as Claude Code does.
    func startsAgain(for permission: ChatPermission) async -> Bool { permission == .bypass && begun != nil && begun != .bypass }
    func start(_ start: ChatStart) async throws {
        while stuck, !over { try? await Task.sleep(for: .milliseconds(5)) }
        guard !over else { throw ChatEngineError.notRunning }
        (begun, mode) = (start.permission, start.permission)
        if !mute { continuation.yield(.session(id: "away-1", model: start.model, permission: start.permission)) }
    }
    func send(_ message: ChatUserMessage) async throws {
        await note("send " + message.text)
        guard !deaf else { return }
        continuation.yield(.turnStarted(id: UUID().uuidString))
        continuation.yield(.user(id: UUID().uuidString, message))
    }
    func takes(_ on: Bool) { takes = on }
    func add(_ message: ChatUserMessage, stopping: Bool) async throws -> ChatAdded {
        await note("add " + message.text)
        guard takes else { return .refused }
        waits.append((UUID().uuidString, message))
        return .waits(id: waits.last!.id)
    }
    func takeBack(_ id: String) async -> Bool {
        defer { waits.removeAll { $0.id == id } }
        return waits.contains { $0.id == id }
    }
    /// The model reads what waits.
    func reads() {
        for one in waits { continuation.yield(.user(id: one.id, one.message)) }
        waits = []
    }
    func interrupt() async {
        await note("interrupt")
        waits = []
        await lag()
        if let card { continuation.yield(.approvalResolved(id: card, .cancelled)) }
        continuation.yield(.turnEnded(.cancelled, usage: nil))
    }
    func respond(to approval: String, with option: ChatApproval.Option) async throws {
        await note("respond \(option)")
        continuation.yield(.approvalResolved(id: approval, .chosen(option)))
    }
    func answer(_ question: String, with answers: [[String]]) async throws { await note("answer") }
    func setModel(_ model: String) async throws {}
    func setPermission(_ permission: ChatPermission) async throws {
        await note("mode \(permission.rawValue)")
        await lag()
        mode = permission
    }
    func stop() async { over = true; await lag(); say(.ended(error: nil)); continuation.finish() }
    func say(_ event: ChatEvent) {
        if case .approval(let id, _) = event { card = id }
        continuation.yield(event)
    }
    func die(_ why: String?) { say(.ended(error: why)); continuation.finish() }
}

/// Go On Without Me in the window: the chat as it is, its conversation, its queue, its kept row and the one call, with stand-ins for
/// the harness and for what macOS says of it.
extension Tests {
    @MainActor private final class Bench {
        let bench: TerminalBench, log = AwayLog(), folder: URL
        var picker: PickerState { bench.picker }
        var terminals: OpenChats { bench.terminals }
        var engine: AwayEngine
        var holds = true, shut = true, answers = true, mute = false, deaf = false, stuck = false, takes = false
        var notices: [ChatNotice] = [], awake: [Bool] = [], ahead: TimeInterval = 0

        init(_ root: URL, _ name: String = "coffee-store") throws {
            bench = try TerminalBench(root)
            engine = AwayEngine(log)
            folder = try bench.project(name, "")
            wire()
        }
        private func wire() {
            terminals.effects.notify = { self.notices.append($0) }
            terminals.effects.awake = { self.awake.append($0); return $0 }
            // Two seconds pass in some milliseconds.
            picker.laterMoment = {
                var now = LaterMoment.now()
                now.date += self.ahead; now.awake += self.ahead; now.clock += self.ahead
                return now
            }
            picker.awayPause = { pause in
                self.ahead += pause / .seconds(1)
                try? await Task.sleep(for: .milliseconds(20))
            }
            picker.laterMac = { _ in LaterMac(free: 100_000_000_000) }
            picker.awayShut = { _ in self.shut }
            picker.awayEngine = { _ in self.answers }
            terminals.chatMode.engine = { chat, start in
                let on = self.picker.fence(of: chat).on, run = on ? FenceRun(project: chat.folder, harness: chat.tool) : nil
                chat.fence = ChatFence(run, leader: { 2 }, keeps: { _, _ in self.holds })
                _ = run?.ask()
                self.log.all.append("start \(start.permission.rawValue)\(on ? " kept" : "")\(self.picker.network.next(chat.id).blocked ? " blocked" : "")")
                self.engine = AwayEngine(self.log, mute: self.mute, deaf: self.deaf, stuck: self.stuck, takes: self.takes)
                self.mute = false
                return self.engine
            }
        }
        func open() async -> OpenChat {
            picker.choose(folder.path)
            picker.pickModel(large)
            await picker.settled()
            let chat = picker.openInChat(in: folder.path, model: large, tool: "claude", engine: picker.engine, switches: NetSwitches())
            _ = await until { chat.conversation?.running == true }
            log.all = []
            return chat
        }
        func turn(_ chat: OpenChat, _ text: String) async {
            chat.conversation?.draft = text
            try? await chat.conversation?.enter()
            _ = await until { chat.conversation?.busy == true }
        }
        func asks(_ kind: ChatToolCall.Kind, _ words: String, _ id: String = "a1") async {
            await engine.say(.toolStarted(id: "c-" + id, name: "Bash", kind: kind, title: words))
            await engine.say(.approval(id: id, ChatApproval(tool: "c-" + id, kind: kind, summary: words, options: [.once, .deny])))
        }
        /// The same command fails so many times.
        func fails(_ times: Int) async {
            for _ in 0 ..< times {
                let id = UUID().uuidString
                await engine.say(.toolStarted(id: id, name: "Bash", kind: .execute, title: "npm test"))
                await engine.say(.toolInput(id: id, #"{"command":"npm test"}"#))
                await engine.say(.toolFinished(id: id, output: "1 failing", failed: true))
            }
        }
        func go(_ chat: OpenChat, unasked: Bool = true, blocked: Bool = true, hours: Double = 8) async -> AwayRunner? {
            guard let runner = picker.away(chat, AwayLimits(unasked: unasked, blocked: blocked), until: picker.laterMoment().date + hours * 3_600) else { return nil }
            _ = await runner.begin()
            return runner
        }
        func line(_ chat: OpenChat) -> ChatNote? {
            for item in chat.conversation?.items.reversed() ?? [] { if case .notice(let note) = item.content, note.away != nil { return note } }
            return nil
        }
    }

    static func awayWindow(_ root: URL) async throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try await awayUnrun(root.appendingPathComponent("unrun"))
        try await awayCircles(root.appendingPathComponent("circles"))
        try await awayRests(root.appendingPathComponent("rests"))
        try await awayReturn(root.appendingPathComponent("return"))
        try await awayMidway(root.appendingPathComponent("midway"))
        try await awayOnItsWay(root.appendingPathComponent("way"))
        try await awayBetween(root.appendingPathComponent("between"))
        try await awayHour(root.appendingPathComponent("hour"))
        try await awayLost(root.appendingPathComponent("lost"))
        try await awayChecked(root.appendingPathComponent("checked"))
        try await awayBack(root.appendingPathComponent("back"))
        try await awayCrash(root.appendingPathComponent("crash"))
        awayStricter()
        try await awayModes(root.appendingPathComponent("modes"))
        try await awayStays(root.appendingPathComponent("stays"))
        for mode in [ChatPermission.ask, .acceptEdits, .auto, .bypass, .inFolder] { try await awayKilled(root.appendingPathComponent("killed-" + mode.rawValue), mode) }
        await awayFactsInTheBar()
    }

    /// What a model writes that means to run the tests, where its engine doesn't take the call out of its words.
    private static let written = "I will run the tests.\n<tool_call>{\"name\": \"Bash\", \"arguments\": {\"command\": \"npm test\"}}</tool_call>"

    /// A turn that ends well, and whose last tool call stands in the reply as text: nothing of it ran, and it isn't done. It is told so once.
    private static func awayUnrun(_ root: URL) async throws {
        let told = AloneSlip.told(AloneSlip.unrunLine)
        for again in [true, false] {
            let bench = try Bench(root.appendingPathComponent(again ? "again" : "once")), chat = await bench.open()
            guard let conversation = chat.conversation else { return }
            conversation.draft = "Add the export"
            guard let runner = await bench.go(chat), await until(.seconds(20), { conversation.busy }) else { return check(false, "It begins") }
            bench.log.all = []
            await bench.engine.say(.text(id: "w1", written))
            await bench.engine.say(.turnEnded(.endTurn, usage: nil))
            check(await until(.seconds(20)) { !bench.log.all.isEmpty || chat.away == nil }, "Something comes of it")
            check(chat.away != nil && bench.log.all == ["send " + told], "A call that stands in the reply as text is no work done: the model is told: \(bench.log.all), \(String(describing: runner.record.end))")
            _ = await until { conversation.busy }
            bench.ahead += 90
            check(conversation.turns.last?.items.contains { if case .user(let message) = $0.content { AwayWords.isOne(message.text) } else { false } } == true, "by the app and not by the person")
            if again { await bench.engine.say(.text(id: "w2", written)) } else { await bench.engine.say(.text(id: "w2", "The export is there.")) }
            await bench.engine.say(.turnEnded(.endTurn, usage: nil))
            check(await until(.seconds(20)) { chat.away == nil }, "It ends")
            check(runner.record.end == (again ? .unrun : .done(.none)) && runner.record.told?.map(\.slip) == [.unrun] && bench.log.all.count == 1, "\(again ? "Once more, and it is over, and not done" : "One that went on is done"): \(String(describing: runner.record.end)), \(bench.log.all)")
            check(bench.line(chat)?.text.contains(", was told once, went on.") == true && bench.notices.count == 1 && bench.notices[0].call.stopped == again, "Its line says so, and the one call how it ended: \(bench.line(chat)?.text ?? "-"), \(bench.notices.map(\.call.headline))")
            await bench.terminals.closeAll()
        }

        // The queue goes by itself after such a turn, and that is the try. After a reply that was cut off it waits, and goes in place of the app's line.
        for (stop, slip) in [(ChatTurn.Stop.endTurn, AloneSlip.unrun), (.maxTokens, .cut)] {
            let bench = try Bench(root.appendingPathComponent("queue-" + slip.rawValue)), chat = await bench.open()
            guard let conversation = chat.conversation else { return }
            conversation.draft = "Add the export"
            guard let runner = await bench.go(chat), await until(.seconds(20), { conversation.busy }) else { return check(false, "It begins") }
            conversation.draft = "Then the docs"
            conversation.queue(.end)
            bench.log.all = []
            bench.ahead += 90
            for id in ["w1", "w2"] {
                _ = await until { conversation.busy }
                await bench.engine.say(.text(id: id, written))
                await bench.engine.say(.turnEnded(stop, usage: nil))
                if id == "w1" { check(await until(.seconds(20)) { !bench.log.all.isEmpty && conversation.busy }, "\(slip): what waited goes: \(bench.log.all)") }
            }
            check(await until(.seconds(20)) { chat.away == nil }, "\(slip): it ends")
            check(bench.log.all == ["send Then the docs"] && runner.record.told?.map(\.slip) == [slip] && runner.record.told?.first?.yours == true, "\(slip): the person's message was the try, and nothing else was said: \(bench.log.all), \(String(describing: runner.record.told))")
            check(bench.line(chat)?.text.contains(", read your message, went on.") == true, "\(slip): which the line says: \(bench.line(chat)?.text ?? "-")")
            await bench.terminals.closeAll()
        }
    }

    /// A chat that goes in circles is told so after the step under way, and nothing of its turn is cut off.
    private static func awayCircles(_ root: URL) async throws {
        func begins(_ name: String) async throws -> (Bench, OpenChat, ChatSessionController, AwayRunner)? {
            let bench = try Bench(root.appendingPathComponent(name)), chat = await bench.open()
            guard let conversation = chat.conversation else { return nil }
            conversation.draft = "Add the export"
            bench.takes = true
            guard let runner = await bench.go(chat), await until(.seconds(20), { conversation.busy }) else { check(false, "\(name): it begins"); return nil }
            bench.log.all = []
            bench.ahead += 90
            return (bench, chat, conversation, runner)
        }
        /// What went to the harness, and nothing of its modes.
        func words(_ bench: Bench) -> [String] { bench.log.all.filter { $0.hasPrefix("add") || $0.hasPrefix("send") } }
        let line = "add The same command failed three times or more with the same error. Try another way. If there is none, stop and say what is missing.\n\n" + LaterTask.alone

        guard let (bench, chat, conversation, runner) = try await begins("told") else { return }
        await bench.fails(5)
        check(await until(.seconds(20)) { !bench.log.all.isEmpty }, "It is told")
        check(bench.log.all == [line] && conversation.busy && chat.away != nil && chat.circles == nil, "Its line goes into the turn, which goes on, and what it repeats counts afresh: \(bench.log.all)")
        check(conversation.queued.first.map(ChatComposerKeys.line) == "Shellstar tells it that it goes in circles", "The composer says whose it is: \(conversation.queued.map(ChatComposerKeys.line))")
        // The step under way may fail once more before the model reads it.
        await bench.fails(2)
        await bench.engine.reads()
        _ = await until { conversation.queued.isEmpty }
        await bench.fails(2)
        let looks = bench.ahead
        _ = await until(.seconds(20)) { bench.ahead > looks + 6 }
        check(chat.away != nil && runner.record.told?.map(\.slip) == [.circles], "What came before it read that doesn't count: \(String(describing: runner.record.end)), \(String(describing: runner.record.told))")
        await bench.fails(1)
        check(await until(.seconds(20)) { chat.away == nil }, "The same again ends it")
        check({ if case .circles? = runner.record.end { true } else { false } }() && words(bench) == [line] && bench.log.all.contains("interrupt") && bench.line(chat)?.text.contains("Went in circles at ") == true, "in the words of before, with the try: \(bench.line(chat)?.text ?? "-"), \(bench.log.all)")
        await bench.terminals.closeAll()

        // What the person wrote to be read after this step goes in its place. What waits for the end stays for the end.
        guard let (theirs, other, talk, mine) = try await begins("theirs") else { return }
        theirs.takes = false
        await theirs.engine.takes(false)
        talk.draft = "Then the docs"; talk.queue(.end)
        await theirs.fails(3)
        check(await until(.seconds(20)) { theirs.log.all == [line] }, "A message for the turn's end leaves the app's line to go: \(theirs.log.all)")
        await theirs.engine.say(.turnEnded(.endTurn, usage: nil))
        check(await until(.seconds(20)) { theirs.log.all.count == 2 && talk.queued.isEmpty }, "The turn is over")
        check(theirs.log.all.last == "send Then the docs", "A line that wasn't read goes with its turn, and never into the person's message: \(theirs.log.all)")
        await theirs.engine.takes(true)
        _ = await until { talk.busy }
        let over = theirs.ahead
        _ = await until(.seconds(20)) { theirs.ahead > over + 6 }
        talk.draft = "Use the old names"; talk.queue(.step)
        _ = await until { theirs.log.all.count == 3 }
        await theirs.fails(3)
        let from = theirs.ahead
        _ = await until(.seconds(20)) { theirs.ahead > from + 6 }
        check(theirs.log.all.last == "add Use the old names" && theirs.log.all.count == 3 && other.away != nil, "The person's own is the try: \(theirs.log.all)")
        await theirs.engine.reads()
        _ = await until { talk.queued.isEmpty }
        let since = theirs.ahead
        _ = await until(.seconds(20)) { theirs.ahead > since + 6 }
        check(mine.record.told?.map(\.yours) == [true], "and said as that: \(String(describing: mine.record.told))")
        // The person is back before it is read: nothing of the app's is left behind.
        other.away?.back()
        _ = await until { other.away == nil }
        await theirs.terminals.closeAll()

        guard let (back, third, last, _) = try await begins("back") else { return }
        await back.fails(3)
        _ = await until(.seconds(20)) { last.queued.first?.given?.isEmpty == false }
        third.away?.back()
        check(await until(.seconds(5)) { third.away == nil && last.queued.isEmpty } && words(back) == [line], "Somebody is there: the line is taken back: \(last.queued.map(\.text)), \(back.log.all)")
        check(last.draft.isEmpty && last.busy, "and the turn goes on")
        await back.terminals.closeAll()
    }

    /// A chat at rest, from what stands in its composer to a question nobody answers.
    private static func awayRests(_ root: URL) async throws {
        // Go On in the seconds in which its program only starts.
        let early = try Bench(root.appendingPathComponent("early"))
        early.mute = true
        let new = await early.open()
        new.conversation?.draft = "Add the CSV export"
        check(new.conversation?.status == .starting && early.picker.awayRefusal(new) == nil, "A chat whose program only starts can be left alone: \(String(describing: new.conversation?.status))")
        let first = await early.go(new)
        _ = await until { early.log.all.contains { $0.hasPrefix("send") } }
        check(first?.begun == true && first?.counts == true && early.log.all == ["start ask kept blocked", "send Add the CSV export\n\n" + LaterTask.alone], "and has the message, kept and blocked: \(early.log.all)")
        new.away?.back()
        _ = await until { new.away == nil }
        await early.terminals.closeAll()

        let bench = try Bench(root), picker = bench.picker, chat = await bench.open()
        guard let conversation = chat.conversation else { return check(false, "Go On Without Me: a chat in the Chat view") }
        check(picker.awayRefusal(chat) == "Write first what it should do" && !picker.enabled(.goOnAlone), "With nothing to do it can't be left alone")
        conversation.draft = "/rename Export"
        check(picker.awayRefusal(chat) != nil, "nor with a command that only opens something")
        conversation.draft = "Add the CSV export"
        picker.show(chat)
        check(picker.awayRefusal(chat) == nil && picker.enabled(.goOnAlone), "With words in the composer it can: \(picker.awayRefusal(chat) ?? "-")")
        let facts = picker.awayFacts(chat, answers: true, lid: true)
        check(!facts.opens && facts.goesOn(AwayLimits()) == "It begins with what you wrote: “Add the CSV export”" && facts.starts(AwayLimits(unasked: true)) && facts.mode == "Ask First", "The sheet opens with Don't ask off, and says what it begins with: \(facts.goesOn(AwayLimits()))")
        // The sites and the network that were allowed stay in reach, and are said: the same words as on the Network page.
        picker.network.arrange(chat.id, allowing: true) { $0.allow("api.example.com", SitePass([NetAllowance(host: "api.example.com", commands: true)!], shares: false), given: false) }
        let reach = picker.awayFacts(chat, answers: true)
        check(reach.net(AwayLimits()) == .choice("Only this Mac, its model and the site you allowed."), "An allowed site is in what stays in reach: \(reach.net(AwayLimits()))")
        picker.network.takeBack(chat.id, "api.example.com")
        check(picker.awayFacts(chat, answers: true).net(AwayLimits()) == .choice("Only this Mac and the model on it."), "and without one it is this Mac alone: \(picker.awayFacts(chat, answers: true).net(AwayLimits()))")
        picker.perform(.goOnAlone)
        check(picker.leavingAlone == chat.id && !picker.enabled(.goOnAlone), "The menu opens the sheet")
        picker.leavingAlone = nil

        guard let runner = await bench.go(chat) else { return check(false, "It begins") }
        _ = await until { bench.log.all.contains { $0.hasPrefix("send") } }
        check(bench.log.all == ["start ask kept blocked", "send Add the CSV export\n\n" + LaterTask.alone], "The harness starts again kept and blocked, asking first, and then has the message, with the line that nobody can answer: \(bench.log.all)")
        check(conversation.draft.isEmpty && conversation.permission == .inFolder && chat.away === runner && bench.awake == [true], "The composer is empty, the chat doesn't ask, and the Mac stays awake: \(conversation.permission), \(bench.awake)")
        // The list has a chat once its first turn is there, a moment after the message went.
        _ = await until { !picker.keepable().isEmpty }
        check(picker.keepable().first?.mode == "ask" && picker.keepable().first?.kept == true && picker.keepable().first?.blocked == true, "What is kept with the chat is the mode from before, and the limits: \(picker.keepable().map { $0.mode ?? "-" })")
        check(!chat.unattended, "It isn't put behind the person's other chats")
        check(picker.quitQuestion?.hasPrefix("Quit? “") == true && picker.quitQuestion?.hasSuffix(", and stops.") == true, "A quit asks: \(picker.quitQuestion ?? "-")")
        check(picker.title(.goOnAlone) == "I’m Back" && picker.enabled(.goOnAlone), "and the menu offers the way back")

        await bench.asks(.execute, "npm test")
        check(await until { bench.log.all.last == "respond once" }, "A command in its folder is allowed by the mode the person switched on: \(bench.log.all.last ?? "-")")
        // Check 5: anything else waits.
        await bench.asks(.fetch, "Fetch a page", "a2")
        check(await until { chat.away == nil }, "A page from the web is the person's to allow")
        check(!bench.log.all.dropFirst(3).contains { $0.hasPrefix("respond") || $0 == "answer" || $0 == "interrupt" } && conversation.pendingApproval != nil && conversation.running, "Nobody answered it, its card stays and so does its program: \(bench.log.all)")
        check(runner.record.end == .asks(because: nil) && conversation.permission == .ask && chat.modeBefore == nil && bench.awake == [true, false], "It asks again as before, and the Mac may sleep: \(String(describing: runner.record.end)), \(conversation.permission)")
        check(bench.notices.count == 1 && bench.notices[0].body.contains("Fetch a page"), "One notification, with what it asks: \(bench.notices.map(\.body))")
        let note = bench.line(chat)
        check(note?.text.hasSuffix("Then it had to ask you.") == true && note.flatMap { $0.away }.flatMap { picker.awayStill(chat, $0) } == "Still kept to coffee-store, internet blocked.", "The line says so, and what is still on: \(note?.text ?? "-")")
        // Check 11: what was limited stays.
        check(chat.fenceChoice?.on == true && picker.network.wanted(chat.id).blocked, "The limits stay")
        await bench.engine.say(.approvalResolved(id: "a2", .chosen(.once)))
        await bench.engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await until { !conversation.busy }
        bench.log.all = []
        picker.noteSwitches()
        check(picker.filedSwitches("claude", "away-1").kept == true, "The app's record has the conversation as kept")
        if let record = note?.away { picker.awayPutBack(chat, record) }
        check(await until { bench.log.all == ["start ask"] }, "Put Back takes off both with one start: \(bench.log.all)")
        check(await until { chat.fenceChoice == nil } && picker.filedSwitches("claude", "away-1").kept == nil, "and the record too, which would keep it again at the next start")
        check((try? picker.fenceRun(in: chat.folder, tool: "claude", session: "away-1", chat: chat, switches: NetSwitches())) == nil, "So the next start is not kept")
        check(chat.fenceChoice == nil && !picker.network.wanted(chat.id).blocked && note.flatMap { $0.away }.flatMap { picker.awayStill(chat, $0) } == nil, "and then says nothing of them any more")
        await bench.terminals.closeAll()
    }

    /// Return by the window's own key handling, after the person has changed what the sheet opened with: what begins is what stands there.
    private static func awayReturn(_ root: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        enum Change: String, CaseIterable { case nothing, unaskedOn, unaskedOff, blockedOff, hour, drawing }
        for change in Change.allCases {
            let bench = try Bench(root.appendingPathComponent(change.rawValue)), chat = await bench.open(), picker = bench.picker, choice = AwayChoice()
            guard let conversation = chat.conversation else { return check(false, "Return: a chat in the Chat view") }
            // Two seconds are two seconds here: the sheet has to stand still.
            picker.awayPause = { try? await Task.sleep(for: $0 / 20) }
            if change == .unaskedOff {
                picker.switchFence(chat, on: true)
                _ = await until(.seconds(10)) { chat.fence?.on == true && conversation.running }
                await picker.choose(.inFolder, for: conversation)
            }
            conversation.draft = "Add the export"
            picker.leavingAlone = chat.id
            bench.log.all = []
            let window = keyWindow(AwaySheet(state: picker, chat: chat, choice: choice), CGSize(width: AwaySheet.width, height: 560))
            try await settle(window)
            func turn(_ title: String) { check(elements(window).first { $0.role == "AXCheckBox" && $0.text == title }?.press() == true, "Return, \(change.rawValue): the switch “\(title)” is there: \(elements(window).filter { $0.role == "AXCheckBox" }.map(\.text))") }
            switch change {
            case .nothing: break
            case .unaskedOn, .unaskedOff: turn("Don’t ask in coffee-store")
            case .blockedOff: turn("Block the internet")
            case .hour: choice.until = .after(hours: 2)
            // What stands there is another thing than what would begin.
            case .drawing: choice.shown?.limits.unasked = true
            }
            if change != .drawing { try await settle(window) }
            let stands = AwayLimits(unasked: change == .unaskedOn, blocked: change != .blockedOff), from = Date()
            press(window)
            if change == .drawing {
                try await settle(window)
                check(chat.away == nil && bench.log.all.isEmpty && elements(window).contains { $0.text == AwaySheet.changed }, "Return: what the sheet doesn't show doesn't begin, and it says so: \(bench.log.all)")
                press(window)
            }
            check(await until(.seconds(20)) { bench.log.all.contains { $0.hasPrefix("send") } }, "Return, \(change.rawValue): it begins: \(bench.log.all)")
            let record = AwayFile.read(picker.store.file(AwayFile.name)).last
            check(chat.away?.record.limits == stands && record?.limits == stands && conversation.permission == (stands.unasked ? .inFolder : .ask), "Return, \(change.rawValue): with what stood there: \(String(describing: record?.limits)), \(conversation.permission.rawValue)")
            let hours = (record?.until.timeIntervalSince(from) ?? 0) / 3_600, opens = AwayUntil.opening(from).date(from).timeIntervalSince(from) / 3_600
            check(abs(hours - (change == .hour ? 2 : opens)) < 0.02, "Return, \(change.rawValue): and until the hour that stood there: \(hours)")
            if !stands.unasked {
                await bench.asks(.execute, "npm test")
                for _ in 0 ..< 10 { try? await Task.sleep(for: .milliseconds(20)) }
                check(conversation.pendingApproval != nil && !bench.log.all.contains { $0.hasPrefix("respond") }, "Return, \(change.rawValue): a command is asked about: \(bench.log.all)")
            }
            chat.away?.back()
            _ = await until { chat.away == nil }
            closed(window)
            await bench.terminals.closeAll()
        }
    }

    /// A turn that began before: stopped at its first card, started again and told to go on. What waits stays, and goes after it.
    private static func awayMidway(_ root: URL) async throws {
        let bench = try Bench(root), chat = await bench.open()
        guard let conversation = chat.conversation else { return }
        await bench.turn(chat, "Add the export")
        conversation.draft = "Then the docs"
        conversation.queue(.end)
        conversation.draft = "and maybe"
        let waits = conversation.queued.map(\.text)
        guard let runner = await bench.go(chat) else { return check(false, "It begins in the middle of a turn") }
        check(!runner.counts && conversation.permission == .ask && bench.log.all.count == 1, "The turn that runs goes on as it is: \(bench.log.all)")
        await bench.asks(.execute, "npm test")
        check(await until { bench.log.all.count >= 4 }, "It is started again at its first card: \(bench.log.all)")
        check(Array(bench.log.all.dropFirst()) == ["interrupt", "start ask kept blocked", "send " + AwayWords.goOn], "Interrupted, started with the limits, and then the app's own words; nothing was answered: \(bench.log.all)")
        check(conversation.queued.map(\.text) == waits && conversation.draft == "and maybe", "What waits is as it was, and so is the composer: \(conversation.queued.map(\.text)), \(conversation.draft)")
        check(runner.counts && conversation.permission == .inFolder, "and the limits count")
        bench.notices = []
        await bench.engine.say(.turnEnded(.endTurn, usage: nil))
        check(await until { bench.log.all.last == "send Then the docs\n\n" + LaterTask.alone || bench.log.all.last == "send Then the docs" }, "Then the message that waited: \(bench.log.all.last ?? "-")")
        check(bench.notices.isEmpty && !chat.attention, "Nobody is called in between")
        await bench.engine.say(.turnEnded(.endTurn, usage: nil))
        check(await until { chat.away == nil } && runner.record.end == .done(.none), "With nothing left it is done: \(String(describing: runner.record.end))")
        // Check 15.
        check(conversation.draft == "and maybe" && !bench.log.all.contains { $0.contains("and maybe") }, "What the person was writing was never sent")
        check(bench.notices.count == 1, "and it calls once: \(bench.notices.map(\.body))")
        await bench.terminals.closeAll()
    }

    /// Back in the seconds in which the turn is being stopped for its start: the app has it go on, but not after the person's Stop. And back
    /// while the engine is away. What waits is never left standing.
    private static func awayBetween(_ root: URL) async throws {
        for stop in [false, true] {
            let bench = try Bench(root.appendingPathComponent(stop ? "stop" : "back")), chat = await bench.open()
            guard let conversation = chat.conversation else { return }
            await bench.turn(chat, "Add the export")
            conversation.draft = "Then the docs"
            conversation.queue(.end)
            guard await bench.go(chat) != nil else { return check(false, "It begins in the middle of a turn") }
            await bench.engine.lags(true)
            await bench.asks(.execute, "npm test")
            check(await until { bench.log.all.contains("interrupt") }, "It is being stopped at its card: \(bench.log.all)")
            if stop { chat.interrupt() } else { chat.away?.back() }
            _ = await until { chat.away == nil }
            await bench.engine.lags(false)
            if stop {
                _ = await until { conversation.resting }
                for _ in 0 ..< 15 { try? await Task.sleep(for: .milliseconds(20)) }
                check(!bench.log.all.dropFirst().contains { $0.hasPrefix("send") } && conversation.queued.map(\.text) == ["Then the docs"] && conversation.resting, "After Stop nothing goes on, and what waits has Send beside it: \(bench.log.all), \(conversation.resting)")
                conversation.sendResting()
                check(await until { bench.log.all.last == "send Then the docs" }, "which sends it: \(bench.log.all)")
            } else {
                check(await until { bench.log.all.last == "send " + AwayWords.again }, "Back just then, the turn the app stopped goes on: \(bench.log.all)")
                await bench.engine.say(.turnEnded(.endTurn, usage: nil))
                check(await until { bench.log.all.last == "send Then the docs" }, "and what waited goes after it: \(bench.log.all.last ?? "-")")
            }
            await bench.terminals.closeAll()
        }
        // A start that comes to no end.
        let hung = try Bench(root.appendingPathComponent("hung")), stands = await hung.open()
        await hung.turn(stands, "Add the export")
        guard let away = await hung.go(stands) else { return check(false, "It begins in the middle of a turn") }
        hung.stuck = true
        await hung.asks(.execute, "npm test")
        check(await until(.seconds(40)) { stands.away == nil } && away.record.end == .unsent("Claude Code had not started after 2 min"), "A start that hangs ends it: \(String(describing: away.record.end))")
        for _ in 0 ..< 25 { try? await Task.sleep(for: .milliseconds(20)) }
        check(hung.awake.last == false && !hung.log.all.dropFirst().contains { $0.hasPrefix("send") } && stands.conversation?.active == false && stands.conversation?.permission == .ask, "The Mac may sleep, its program is ended, and nothing goes later: \(hung.log.all)")
        await hung.terminals.closeAll()

        let bench = try Bench(root.appendingPathComponent("engine")), chat = await bench.open()
        guard let conversation = chat.conversation else { return }
        conversation.draft = "Add the export"
        guard await bench.go(chat) != nil, await until(.seconds(30), { conversation.busy }) else { return check(false, "It begins") }
        conversation.draft = "Then the docs"
        conversation.queue(.end)
        bench.answers = false
        await bench.engine.say(.turnEnded(.error("API Error: Connection error."), usage: nil))
        _ = await until { !conversation.busy }
        chat.away?.back()
        check(await until { chat.away == nil && conversation.resting } && conversation.queued.map(\.text) == ["Then the docs"], "Back while its engine is away, what waits has Send beside it: \(conversation.queued.map(\.kept))")
        await bench.terminals.closeAll()
    }

    /// The hour, in the middle of a turn with a message that waits.
    private static func awayHour(_ root: URL) async throws {
        let bench = try Bench(root), chat = await bench.open()
        guard let conversation = chat.conversation else { return }
        await bench.turn(chat, "Add the export")
        conversation.draft = "Then the docs"
        conversation.queue(.end)
        guard let runner = await bench.go(chat, unasked: false, blocked: false, hours: 0.05) else { return check(false, "It begins") }
        // Check 1: with the switch off no mode changes.
        check(conversation.permission == .ask && chat.fenceChoice == nil && bench.log.all.count == 1, "With both switches off nothing of the chat changes: \(bench.log.all)")
        check(await until { chat.away == nil } && runner.record.end == .hour, "The hour ends it: \(String(describing: runner.record.end))")
        _ = await until { !conversation.busy }
        for _ in 0 ..< 10 { try? await Task.sleep(for: .milliseconds(20)) }
        check(Array(bench.log.all.dropFirst()) == ["interrupt"] && conversation.queued.map(\.text) == ["Then the docs"] && conversation.queued.allSatisfy(\.kept) && conversation.resting, "Its turn is stopped, and what waits stays until the person sends it: \(bench.log.all), \(conversation.queued.map(\.kept))")
        check(bench.line(chat)?.text.hasSuffix("Stopped at the hour you set.") == true && bench.notices.count == 1, "with its line: \(bench.line(chat)?.text ?? "-")")
        await bench.terminals.closeAll()
    }

    /// The engine goes away under it, and another error.
    private static func awayLost(_ root: URL) async throws {
        let bench = try Bench(root), chat = await bench.open()
        guard let conversation = chat.conversation else { return }
        conversation.draft = "Add the export"
        guard let runner = await bench.go(chat, blocked: false) else { return check(false, "It begins") }
        _ = await until { conversation.busy }
        conversation.draft = "Then the docs"
        conversation.queue(.end)
        conversation.draft = ""
        bench.answers = false
        await bench.engine.say(.turnEnded(.error("API Error: Connection error."), usage: nil))
        let sent = bench.log.all.count
        for _ in 0 ..< 15 { try? await Task.sleep(for: .milliseconds(40)) }
        check(chat.away != nil && bench.log.all.count == sent && conversation.queued.count == 1, "While its engine is away nothing is sent: \(bench.log.all)")
        check(bench.notices.isEmpty, "and nobody is called: \(bench.notices.map(\.body))")
        bench.answers = true
        check(await until { bench.log.all.count > sent } && bench.log.all.last == "send Add the export\n\n" + LaterTask.alone, "Once it is back the message goes again, as nothing had come of it: \(bench.log.all.last ?? "-")")
        await bench.engine.say(.text(id: "w", "I look at the orders."))
        bench.answers = false
        await bench.engine.say(.turnEnded(.error("API Error: Connection error."), usage: nil))
        let again = bench.log.all.count
        bench.answers = true
        check(await until { bench.log.all.count > again } && bench.log.all.last == "send " + AwayWords.goOn, "In the middle of its work it is told to go on: \(bench.log.all.last ?? "-")")
        // Any other error is the end.
        let count = bench.log.all.count
        await bench.engine.say(.turnEnded(.error("API Error: 400 prefill_memory_exceeded"), usage: nil))
        check(await until { chat.away == nil }, "Another error ends it")
        if case .error(let title)? = runner.record.end { check(title == TurnError.memoryExceeded, "with the card's own title: \(title)") } else { check(false, "with an error: \(String(describing: runner.record.end))") }
        check(bench.log.all.count == count && conversation.queued.map(\.kept) == [true], "and nothing more is sent: \(bench.log.all.suffix(2))")
        await bench.terminals.closeAll()

        // A fence that doesn't hold.
        let open = try Bench(root.appendingPathComponent("open")), other = await open.open()
        open.holds = false
        other.conversation?.draft = "Add the export"
        let away = open.picker.away(other, AwayLimits(unasked: true, blocked: false), until: Date() + 86_400)
        let start = Task { await away?.begin() }
        check(await until(.seconds(30)) { away?.trouble == .slow || away?.on == false }, "A fence that nothing says to hold is waited for")
        check(!open.log.all.contains { $0.hasPrefix("send") }, "and nothing is sent: \(open.log.all)")
        away?.back()
        _ = await start.value
        check(other.conversation?.permission == .ask && other.away == nil && open.awake.last == false, "Cancel puts its mode back")
        await open.terminals.closeAll()
    }

    /// With the project's check: a failure goes back by itself, also where the project sends none back and while something half written
    /// stands in the composer.
    private static func awayChecked(_ root: URL) async throws {
        let bench = try Bench(root), values = ["HOME": root.path, "PATH": "/usr/bin:/bin"]
        bench.terminals.chatMode.checker = { chat, conversation in
            chat.chatMode.trust = ChatFolderGate(ask: { _, _ in nil }, keep: { _ in })
            var port = bench.picker.checkPort(for: chat, conversation)
            port.fence = { .open }
            return ChatChecker(port: port, runner: CheckRunner(shell: ChatShell(path: "/bin/sh", flags: []), environment: values))
        }
        try bench.picker.store.assign(bench.folder.path, check: ProjectCheck(command: "grep -rq plum .", tries: 0))
        bench.picker.checks = bench.picker.store.checks()
        let chat = await bench.open()
        guard let conversation = chat.conversation else { return }
        conversation.draft = "Make it right"
        guard let runner = await bench.go(chat) else { return check(false, "It begins") }
        func turn(_ id: String, _ text: String) async throws {
            try text.write(toFile: bench.folder.path + "/two.txt", atomically: true, encoding: .utf8)
            await bench.engine.say(.toolStarted(id: id, name: "Write", kind: .edit, title: "two.txt"))
            await bench.engine.say(.toolUpdated(id: id, ChatToolUpdate(diffs: [DiffModel.writing(text, path: "two.txt")])))
            await bench.engine.say(.toolFinished(id: id, output: nil, failed: false))
            await bench.engine.say(.turnEnded(.endTurn, usage: nil))
        }
        _ = await until { conversation.busy }
        conversation.draft = "and then"
        try await turn("one", "wrong\n")
        let back = await until(.seconds(40)) { bench.log.all.last?.contains("The check `grep -rq plum .` failed") == true }
        check(back && chat.away != nil && conversation.draft == "and then", "A failure goes back while something half written stands in the composer, and that stays there: \(bench.log.all.last ?? "-"), \(conversation.draft)")
        guard back else { chat.away?.back(); return await bench.terminals.closeAll() }
        _ = await until { conversation.busy }
        // It has been at it for two minutes.
        bench.ahead += 120
        try await turn("two", "plum\n")
        check(await until(.seconds(40)) { chat.away == nil } && runner.record.end == .done(.passed("grep -rq plum .")), "Once it has passed it is done, and says so: \(String(describing: runner.record.end))")
        check(!bench.log.all.contains { $0.contains("and then") } && bench.notices.count == 1 && bench.notices[0].body.contains("passed"), "with one call: \(bench.notices.map(\.body))")
        await bench.terminals.closeAll()
    }

    /// What ends it by the person's hand.
    private static func awayBack(_ root: URL) async throws {
        for name in ["I'm Back", "Stop", "Keep to This Folder", "Block Internet"] {
            let bench = try Bench(root.appendingPathComponent(name.filter(\.isLetter))), chat = await bench.open()
            chat.conversation?.draft = "Add the export"
            guard let runner = await bench.go(chat) else { return check(false, "\(name): it begins") }
            _ = await until { chat.conversation?.busy == true }
            switch name {
            case "I'm Back": bench.picker.awayAct(chat)
            case "Stop": chat.interrupt()
            case "Keep to This Folder": bench.picker.switchFence(chat, on: false)
            default: bench.picker.switchNetwork(chat.id, blocked: false, quiet: false)
            }
            check(await until { chat.away == nil } && runner.record.end == .person, "\(name) ends it: \(String(describing: runner.record.end))")
            check(chat.conversation?.permission == .ask && bench.awake.last == false && bench.notices.isEmpty, "\(name): it asks again, the Mac may sleep, and whoever did that isn't called")
            await bench.terminals.closeAll()
        }
        // Check 9: a mode chosen meanwhile stays.
        let bench = try Bench(root.appendingPathComponent("mode")), chat = await bench.open()
        chat.conversation?.draft = "Add the export"
        guard let runner = await bench.go(chat) else { return }
        _ = await until { chat.conversation?.busy == true }
        await runner.ends()
        try? await chat.conversation?.setPermission(.acceptEdits)
        check(chat.conversation?.permission == .acceptEdits && chat.away == nil, "A mode chosen by hand stays")
        // From another mode than asking, that one comes back.
        try? await chat.conversation?.setPermission(.auto)
        await bench.engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await until { chat.conversation?.busy == false }
        chat.conversation?.draft = "More"
        guard await bench.go(chat) != nil else { return check(false, "It begins again") }
        check(chat.conversation?.permission == .inFolder && bench.picker.keepable().first?.mode == "in-folder", "From Auto it goes on without asking in its folder, and that, the stricter one, is what is kept")
        chat.away?.back()
        check(await until { chat.conversation?.permission == .auto && chat.modeBefore == nil }, "and Auto it is again: \(String(describing: chat.conversation?.permission))")
        // What the sheet says of the mode is the mode's own note.
        check(bench.picker.awayFacts(chat, answers: true).decides == "Claude Code decides what needs asking", "In Auto the sheet has its note: \(bench.picker.awayFacts(chat, answers: true).decides ?? "-")")
        for (tool, mode, decides) in [("hermes", "default", true), ("goose", "smart_approve", true), ("goose", "auto", false), ("qwen", "default", false), ("claude", "ask", false), ("claude", "bypass", false)] {
            let one = OpenChat.still(folder: bench.folder.path, model: large, tool: tool, phase: .running), talk = ChatSessionController(harness: tool, folder: bench.folder.path, model: large) { _ in throw ChatEngineError.notRunning }
            talk.take(mode: ChatPermission(rawValue: mode))
            one.enterChat(talk, resting: true)
            let facts = bench.picker.awayFacts(one, answers: true)
            check((facts.decides != nil) == decides && facts.never == ["bypass", "auto"].contains(mode), "\(tool), \(mode): \(facts.asking(AwayLimits(unasked: false)).words)")
        }
        // One that doesn't ask in its folder, and is to ask while nobody is there.
        await bench.engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await until { chat.conversation?.busy == false }
        try? await chat.conversation?.setPermission(.inFolder)
        chat.conversation?.draft = "Go on"
        guard await bench.go(chat, unasked: false) != nil else { return check(false, "It begins, asking") }
        check(chat.conversation?.permission == .ask && bench.picker.keepable().first?.mode == "ask", "With the switch off it asks while nobody is there, also after a crash: \(String(describing: chat.conversation?.permission))")
        chat.away?.back()
        check(await until { chat.conversation?.permission == .inFolder && chat.away == nil }, "and doesn't ask again afterwards, as before")
        // Check 2: Plan, by no path.
        await bench.engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await until { chat.conversation?.busy == false }
        try? await chat.conversation?.setPermission(.plan)
        chat.conversation?.draft = "Plan it"
        guard await bench.go(chat) != nil else { return check(false, "In Plan it begins") }
        check(chat.conversation?.permission == .plan, "Plan stays Plan, whatever was asked for: \(String(describing: chat.conversation?.permission))")
        chat.away?.back()
        _ = await until { chat.away == nil }
        await bench.terminals.closeAll()
    }

    /// After every end the chat is in the mode the person had, or chose last, and its harness too; and from that end on what is kept with it
    /// for a crash is never looser than what its composer shows.
    private static func awayModes(_ root: URL) async throws {
        let modes: [ChatPermission] = [.ask, .acceptEdits, .auto, .bypass, .inFolder]
        for mode in modes { for end in ["hour", "circles", "battery", "engine", "proof", "asks", "done", "error", "gone", "back", "stop", "quit"] {
            let what = "\(mode.rawValue), \(end)"
            let bench = try Bench(root.appendingPathComponent(mode.rawValue + "-" + end)), chat = await bench.open(), picker = bench.picker
            guard let conversation = chat.conversation else { return check(false, what) }
            if mode == .inFolder {
                picker.switchFence(chat, on: true)
                _ = await until(.seconds(10)) { chat.fence?.on == true && conversation.running }
            }
            await picker.choose(mode, for: conversation)
            _ = await until { conversation.running }
            conversation.draft = "Add the export"
            // From Don't Ask in This Folder it is to ask while nobody is there. From every other mode it is not to.
            guard let runner = await bench.go(chat, unasked: mode != .inFolder), await until(.seconds(30), { conversation.busy && !picker.keepable().isEmpty }) else { return check(false, "\(what): it begins: \(bench.log.all), \(String(describing: chat.away?.trouble)), \(conversation.status), \(conversation.notice ?? "-"), \(picker.keepable().count)") }
            let kept = [ChatPermission.auto, .bypass].contains(mode) ? ChatPermission.inFolder : mode == .inFolder ? .ask : mode
            check(conversation.permission == (mode == .inFolder ? .ask : .inFolder) && picker.keepable().first?.mode == kept.rawValue, "\(what): while it is on its own the stricter mode is kept: \(conversation.permission.rawValue), \(picker.keepable().first?.mode ?? "-")")
            let waits = ["hour", "circles", "battery"].contains(end)
            if waits { conversation.draft = "Then the docs"; conversation.queue(.end) }
            bench.log.all = []
            switch end {
            case "hour": bench.ahead += 9 * 3_600
            case "circles":
                // Once it is told, and here it never reads that.
                await bench.fails(5)
                _ = await until(.seconds(20)) { !bench.log.all.isEmpty }
                await bench.fails(5)
            case "battery": picker.laterMac = { _ in LaterMac(onBattery: true, charge: 40, free: 100_000_000_000) }
            case "engine":
                bench.answers = false
                await bench.engine.say(.notice(id: "r", ChatNote(level: .warning, text: "Connection error", retry: .init(attempt: 1))))
                try? await Task.sleep(for: .milliseconds(200))
                bench.ahead += 1_860
            case "proof":
                // Its trial could write outside, and says so.
                guard let ask = chat.fence?.run?.asked else { return check(false, "\(what): it has a fence") }
                let receipt = Fence.receipt(for: ask)
                try fm.createDirectory(at: receipt.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("open \(ask.nonce)".utf8).write(to: receipt)
                bench.holds = false
            // One that Don't Ask in This Folder would answer: it was asked of the person all the same.
            case "asks": await bench.asks(mode == .inFolder ? .execute : .fetch, "npm test")
            case "done": await bench.engine.say(.turnEnded(.endTurn, usage: nil))
            case "error": await bench.engine.say(.turnEnded(.error("API Error: 400 prefill_memory_exceeded"), usage: nil))
            case "gone": await bench.engine.die("it fell")
            case "back": chat.away?.back()
            case "stop": chat.interrupt()
            default: picker.freeze()
            }
            var looser = false
            guard await until(.seconds(20), {
                if chat.away == nil, end != "quit", picker.keepable().first?.mode != conversation.permission.rawValue { looser = true }
                return chat.away == nil
            }) else { return check(false, "\(what): it ends: \(bench.log.all)") }
            if end == "quit" {
                check(picker.keepable().first?.mode == kept.rawValue, "\(what): the next start has the stricter mode: \(picker.keepable().first?.mode ?? "-")")
                picker.thaw()
                await bench.terminals.closeAll()
                continue
            }
            if end == "asks" {
                for _ in 0 ..< 25 { try? await Task.sleep(for: .milliseconds(20)) }
                check(conversation.pendingApproval != nil && !bench.log.all.contains { $0.hasPrefix("respond") } && conversation.permission.told == .ask, "\(what): its card waits for the person, and no mode answers it: \(bench.log.all), \(conversation.permission.rawValue)")
                check(picker.keepable().first?.mode == conversation.permission.rawValue, "\(what): what is kept meanwhile is what the composer shows: \(picker.keepable().first?.mode ?? "-")")
                await bench.engine.say(.approvalResolved(id: "a1", .chosen(.once)))
                await bench.engine.say(.turnEnded(.endTurn, usage: nil))
            } else if end == "back" { await bench.engine.say(.turnEnded(.endTurn, usage: nil)) }
            let back = await until(.seconds(10)) {
                if picker.keepable().first?.mode != conversation.permission.rawValue { looser = true }
                return conversation.permission == mode && chat.returning == nil && !conversation.busy
            }
            check(back, "\(what): afterwards it is in the mode from before: \(conversation.permission.rawValue), \(String(describing: runner.record.end)), \(conversation.status), \(bench.log.all)")
            check(!looser && chat.modeBefore == nil && picker.keepable().first?.mode == mode.rawValue, "\(what): and so is what is kept, at no moment another than the composer's: \(picker.keepable().first?.mode ?? "-")")
            if conversation.running { let told = await bench.engine.mode; check(told == mode.told, "\(what): its harness was told: \(told.rawValue)") }
            if waits { check(conversation.queued.map(\.text) == ["Then the docs"] && conversation.queued.allSatisfy(\.kept) && conversation.draft.isEmpty, "\(what): what waited is in the queue still: \(conversation.queued.map(\.text)), \(conversation.draft)") }
            let ended = switch runner.record.end { case .hour: "hour"; case .circles: "circles"; case .mac: "battery"; case .engine: "engine"; case .unkept: "proof"; case .asks: "asks"; case .done: "done"; case .error: "error"; case .ended: "gone"; default: end }
            check(ended == end, "\(what): and it ended for that: \(String(describing: runner.record.end))")
            await bench.terminals.closeAll()
        } }

        // A mode chosen by hand while the one from before is still on its way stays, asking first as well.
        let bench = try Bench(root.appendingPathComponent("chosen")), chat = await bench.open(), picker = bench.picker
        guard let conversation = chat.conversation else { return }
        func asked(_ id: String) async -> Bool {
            await picker.choose(.auto, for: conversation)
            conversation.draft = "Add the export"
            guard await bench.go(chat) != nil, await until(.seconds(30), { conversation.busy }) else { return false }
            await bench.asks(.fetch, "Fetch a page", id)
            return await until(.seconds(20)) { chat.away == nil && chat.returning == .auto && conversation.permission == .ask }
        }
        func answered(_ id: String) async {
            await bench.engine.say(.approvalResolved(id: id, .chosen(.once)))
            await bench.engine.say(.turnEnded(.endTurn, usage: nil))
            _ = await until { !conversation.busy }
            for _ in 0 ..< 15 { try? await Task.sleep(for: .milliseconds(20)) }
        }
        check(await asked("b1"), "Its card waits, and Auto is on its way back")
        await picker.choose(.ask, for: conversation)
        await answered("b1")
        check(conversation.permission == .ask && picker.keepable().first?.mode == "ask", "Ask First, chosen meanwhile, stays: \(conversation.permission.rawValue), \(picker.keepable().first?.mode ?? "-")")
        check(await asked("b2"), "Once more")
        await picker.choose(.bypass, for: conversation)
        await answered("b2")
        check(await until { conversation.permission == .auto }, "One that is refused in the middle of a turn leaves Auto on its way: \(conversation.permission.rawValue)")
        await bench.terminals.closeAll()

        // The program that is on its way out says its mode only now, as one does that has just started. The next one asks first all the same.
        for mode in [ChatPermission.bypass, .auto] {
            let word = try Bench(root.appendingPathComponent("word-" + mode.rawValue)), chat = await word.open()
            guard let talk = chat.conversation else { return }
            await word.picker.choose(mode, for: talk)
            _ = await until { talk.running }
            talk.draft = "Add the export"
            word.log.all = []
            let before = word.engine
            await before.lags(true)
            let going = Task { await word.go(chat) }
            check(await until(.seconds(20)) { talk.permission == .inFolder }, "From \(mode.rawValue): it is about to start again")
            await before.say(.session(id: "away-1", model: nil, permission: mode))
            for _ in 0 ..< 5 { try? await Task.sleep(for: .milliseconds(20)) }
            await before.lags(false)
            _ = await going.value
            _ = await until(.seconds(20)) { talk.busy }
            check(word.log.all.first == "start ask kept blocked" && talk.permission == .inFolder, "From \(mode.rawValue): what the old program says late doesn't start the next one in it: \(word.log.all), \(talk.permission.rawValue)")
            chat.away?.back()
            _ = await until { chat.away == nil }
            await word.terminals.closeAll()
        }

        // Cancel in the moment in which the harness is being told.
        let late = try Bench(root.appendingPathComponent("late")), other = await late.open()
        late.picker.switchFence(other, on: true)
        _ = await until(.seconds(10)) { other.fence?.on == true && other.conversation?.running == true }
        guard let talk = other.conversation else { return }
        await late.picker.choose(.acceptEdits, for: talk)
        talk.draft = "Add the export"
        await late.engine.lags(true)
        late.log.all = []
        let going = Task { await late.go(other, blocked: false) }
        check(await until { late.log.all.contains("mode ask") }, "The harness is being told: \(late.log.all)")
        other.away?.back()
        _ = await until { other.away == nil }
        await late.engine.lags(false)
        _ = await going.value
        check(await until { talk.permission == .acceptEdits && other.returning == nil } && !late.log.all.contains { $0.hasPrefix("send") }, "Cancelled just then it is in its mode all the same: \(talk.permission.rawValue), \(late.log.all)")
        await late.terminals.closeAll()
    }

    /// What the app added stays offered: after a second time away that adds nothing, and after a start that came to nothing.
    private static func awayStays(_ root: URL) async throws {
        for failed in [false, true] {
            let bench = try Bench(root.appendingPathComponent(failed ? "failed" : "twice")), chat = await bench.open(), picker = bench.picker, file = picker.store.file(AwayFile.name)
            guard let conversation = chat.conversation else { return }
            conversation.draft = "Add the export"
            bench.holds = !failed
            let going = Task { await bench.go(chat) }
            if failed {
                _ = await until(.seconds(30)) { chat.away?.trouble == .slow }
                chat.away?.back()
                _ = await going.value
                bench.holds = true
            } else {
                _ = await going.value
                _ = await until { conversation.busy }
                await bench.engine.say(.turnEnded(.endTurn, usage: nil))
                _ = await until { chat.away == nil }
                // The person goes on, and doesn't press Put Back.
                conversation.draft = "And the import"
                try? await conversation.enter()
                _ = await until { conversation.busy }
                await bench.engine.say(.turnEnded(.endTurn, usage: nil))
                _ = await until { !conversation.busy }
                let next = AwayBook(file).records.last
                check(next?.passed == true && next?.fenced == true && next?.blocked == true, "Gone on with, it is remembered what was added: \(String(describing: next?.passed))")
            }
            conversation.draft = "Then the docs"
            guard await bench.go(chat) != nil, await until(.seconds(20), { conversation.busy }) else { return check(false, "It is left alone once more: \(bench.log.all)") }
            await bench.engine.say(.turnEnded(.endTurn, usage: nil))
            _ = await until { chat.away == nil }
            guard let record = bench.line(chat)?.away else { return check(false, "It has its line") }
            check(picker.awayStill(chat, record) == "Still kept to coffee-store, internet blocked.", "\(failed ? "After a start that came to nothing" : "After a second night"): what the app added has Put Back: \(picker.awayStill(chat, record) ?? "-")")
            picker.awayPutBack(chat, record)
            check(await until(.seconds(20)) { chat.fenceChoice == nil && !picker.network.wanted(chat.id).blocked } && AwayBook(file).records.isEmpty, "which takes off both, and is over then: \(AwayBook(file).records.count)")
            // What the person has switched on themselves is theirs.
            picker.switchFence(chat, on: true)
            _ = await until(.seconds(10)) { chat.fence?.on == true && conversation.running }
            conversation.draft = "Once more"
            guard let own = await bench.go(chat, blocked: false) else { return }
            check(!own.record.fenced && !own.record.blocked, "What the person switched on isn't offered")
            own.back()
            _ = await until { chat.away == nil }
            await bench.terminals.closeAll()
        }
    }

    /// The app goes in the middle: what the next one finds.
    private static func awayCrash(_ root: URL) async throws {
        let bench = try Bench(root), chat = await bench.open()
        chat.conversation?.draft = "Add the export"
        guard let runner = await bench.go(chat) else { return check(false, "It begins") }
        _ = await until { chat.conversation?.busy == true }
        await bench.asks(.fetch, "Fetch a page")
        check(await until { runner.record.question == "Fetch a page" }, "What it asks is written down")
        let file = bench.picker.store.file(AwayFile.name)
        check(AwayFile.read(file).first?.end == nil && AwayFile.read(file).first?.session == "away-1", "The file has it as on")
        let kept = bench.picker.keepable()
        check(kept.first?.mode == "ask", "The list has the mode from before")
        // Killed: nothing more was written. The next app reads both.
        let next = AwayBook(file), found = next.records.first
        check(found?.end == .closed && AwayFile.read(file).first?.end == .closed, "A new start finds it over")
        let words = found.flatMap { AwayWords.line($0) } ?? "-"
        check(found?.question == "Fetch a page" && (words.contains("Then Shellstar was closed. It had asked: “Fetch a page”") || (found?.lasted ?? 0) < 60), "and says what was asked: \(words)")
        // A quit says the same.
        bench.picker.freeze()
        check(chat.away == nil && runner.record.end == .closed && bench.awake.last == false && bench.notices.isEmpty, "A quit ends it, and calls nobody")
        check(bench.picker.keepable().first?.mode == "ask", "and still keeps the mode from before")
        bench.picker.thaw()
        await bench.terminals.closeAll()

        // The line of a chat that is listed again stands under its last turn.
        let again = OpenChat.still(folder: bench.folder.path, model: large, phase: .ended(nil), session: "away-1"), controller = ChatSessionController(harness: "claude", folder: bench.folder.path, model: large, session: "away-1") { _ in throw ChatEngineError.notRunning }
        again.enterChat(controller, resting: true)
        var record = awayRecord(.closed) { $0.folder = bench.folder.path }
        record.lasted = 7_200
        controller.note(away: record, "On its own.")
        check(controller.awayLine != nil && controller.items.isEmpty, "Before its turns are read the line waits")
        controller.load(ChatHistory(turns: [ChatTurn(id: "t", items: [ChatItem(id: "u", content: .user(ChatUserMessage(text: "Add the export")))], stop: .endTurn)]))
        check(controller.awayLine == nil && controller.turns.last?.items.last?.id == "away-" + record.id.uuidString, "and then stands at their end")
    }

    /// The app goes while a message is on its way to a harness that hasn't said it yet. The next app has the person's words back, without
    /// the line for when nobody is there, and never the app's own as theirs.
    private static func awayOnItsWay(_ root: URL) async throws {
        func waits(_ chat: OpenChat) -> [String] { KeptComposer(chat.conversation)?.queued.map(\.text) ?? [] }
        let bench = try Bench(root.appendingPathComponent("first")), chat = await bench.open()
        bench.deaf = true
        chat.conversation?.draft = "Add the export"
        _ = await bench.go(chat)
        guard await until(.seconds(10), { bench.log.all.last?.hasPrefix("send Add the export") == true }) else { return check(false, "A message on its way: \(bench.log.all)") }
        check(waits(chat) == ["Add the export"], "The person's message that is on its way is kept as they wrote it: \(waits(chat))")
        chat.away?.back()
        await bench.terminals.closeAll()

        let again = try Bench(root.appendingPathComponent("again")), other = await again.open()
        await again.turn(other, "Add the export")
        await again.asks(.execute, "npm test")
        _ = await until { other.conversation?.pendingApproval != nil }
        again.deaf = true
        _ = await again.go(other)
        guard await until(.seconds(10), { again.log.all.last?.hasPrefix("send " + AwayWords.again) == true }) else { return check(false, "The app's own on its way: \(again.log.all)") }
        check(waits(other).isEmpty, "The app's own is nobody's: \(waits(other))")
        other.away?.back()
        await again.terminals.closeAll()
    }

    /// The app is gone in the middle of the night, by a crash or a power cut. What it had written by then is all that the next one knows.
    private static func awayKilled(_ root: URL, _ mode: ChatPermission) async throws {
        let bench = try Bench(root.appendingPathComponent("one")), chat = await bench.open()
        // Only a chat that is kept to its folder can have the mode that doesn't ask there.
        if mode == .inFolder {
            bench.picker.switchFence(chat, on: true)
            _ = await until(.seconds(10)) { chat.fence?.on == true && chat.conversation?.running == true }
        }
        try? await chat.conversation?.setPermission(mode)
        check(chat.conversation?.permission == mode, "Killed, \(mode.rawValue): it begins in that mode")
        chat.conversation?.draft = "Add the export"
        let gone = await bench.go(chat)
        guard let runner = gone, await until(.seconds(20), { chat.conversation?.busy == true && chat.conversation?.permission == .inFolder }) else {
            return check(false, "Killed, \(mode.rawValue): it is on its own, and doesn't ask: \(String(describing: gone?.trouble)), \(String(describing: gone?.record.end)), \(String(describing: chat.conversation?.phase)), \(String(describing: chat.conversation?.setup?.words)), \(bench.log.all)")
        }
        await bench.asks(.execute, "npm test")
        check(await until { bench.log.all.contains("respond once") }, "Killed, \(mode.rawValue): on its own nobody is asked for a command")
        let kept = try JSONDecoder().decode([KeptChat].self, from: JSONEncoder().encode(bench.picker.keepable())), file = try Data(contentsOf: bench.picker.store.file(AwayFile.name))

        let next = try Bench(root.appendingPathComponent("two"))
        let there = next.picker.store.file(AwayFile.name)
        try fm.createDirectory(at: there.deletingLastPathComponent(), withIntermediateDirectories: true)
        try file.write(to: there)
        next.terminals.chatMode.recorded = { _, _, _ in true }
        next.terminals.chatMode.history = { _, _, _ in ChatHistory(turns: [ChatTurn(id: "t", items: [ChatItem(id: "u", content: .user(ChatUserMessage(text: "Add the export")))], stop: .endTurn)]) }
        next.picker.revive(kept)
        guard let back = next.terminals.chats.first, let conversation = back.conversation else { return check(false, "Killed, \(mode.rawValue): the chat is there again") }
        for _ in 0 ..< 25 { try? await Task.sleep(for: .milliseconds(20)) }
        check(back.away == nil && !back.wakeful && next.awake.last != true && next.log.all.isEmpty, "Killed, \(mode.rawValue): nothing goes on by itself, and the Mac may sleep: \(next.log.all)")
        // One that asked less than Don't Ask in This Folder has that one now, and its own again only by the person's hand.
        let found: ChatPermission = [.auto, .bypass].contains(mode) ? .inFolder : mode
        check(conversation.permission == found && next.picker.keepable().first?.mode == found.rawValue, "Killed, \(mode.rawValue): the chat has the stricter mode: \(conversation.permission.rawValue), \(next.picker.keepable().first?.mode ?? "-")")
        check(next.picker.aways.record(of: back)?.end == .closed, "Killed, \(mode.rawValue): its time alone is over")
        guard await until(.seconds(10), { next.line(back) != nil }), let line = next.line(back), let record = line.away else { return check(false, "Killed, \(mode.rawValue): a line says so") }
        check(line.text.hasPrefix("On its own from ") && line.text.contains("Then Shellstar was closed."), "Killed, \(mode.rawValue): a line says so: \(line.text)")
        check(next.picker.awayStill(back, record) == (mode == .inFolder ? "The internet is still blocked." : "Still kept to coffee-store, internet blocked."), "Killed, \(mode.rawValue): and what is still on, with Put Back: \(next.picker.awayStill(back, record) ?? "-")")
        next.picker.show(back)
        conversation.draft = "Go on"
        try? await conversation.enter()
        guard await until(.seconds(10), { next.log.all.last == "send Go on" }) else { return check(false, "Killed, \(mode.rawValue): the next message goes: \(next.log.all)") }
        await next.asks(.execute, "rm -rf dist")
        for _ in 0 ..< 25 { try? await Task.sleep(for: .milliseconds(20)) }
        // In Don't Ask in This Folder, as it is found, that runs. In every other it is asked about.
        let answered = next.log.all.contains { $0.hasPrefix("respond") }
        check(answered == (found == .inFolder) && (conversation.pendingApproval != nil) == (found != .inFolder), "Killed, \(mode.rawValue): and the next command \(found == .inFolder ? "runs in its folder" : "is asked about"): \(next.log.all)")
        // What was added stays until the person puts it back: the careful side.
        check(next.log.all.first?.contains("kept blocked") == true, "Killed, \(mode.rawValue): still kept and off the internet: \(next.log.all)")
        if conversation.pendingApproval != nil { await next.engine.say(.approvalResolved(id: "a1", .chosen(.once))) }
        await next.engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await until { !conversation.busy }
        next.picker.awayPutBack(back, record)
        check(await until(.seconds(20)) { conversation.permission == mode && next.picker.awayStill(back, record) == nil && conversation.running }, "Killed, \(mode.rawValue): Put Back brings back its own: \(conversation.permission.rawValue), \(next.log.all)")
        runner.back()
        await bench.terminals.closeAll()
        await next.terminals.closeAll()
    }

    /// Which of two modes is kept, by each harness's own names for them.
    private static func awayStricter() {
        for (tool, before, shown, kept) in [("claude", "ask", "in-folder", "ask"), ("claude", "acceptEdits", "in-folder", "acceptEdits"), ("claude", "auto", "in-folder", "in-folder"), ("claude", "bypass", "in-folder", "in-folder"), ("claude", "in-folder", "ask", "ask"),
                                            ("claude", "dontAsk", "in-folder", "in-folder"), ("qwen", "yolo", "in-folder", "in-folder"), ("qwen", "default", "in-folder", "default"), ("goose", "auto", "in-folder", "in-folder"), ("vibe", "accept-edits", "in-folder", "accept-edits"), ("pi", "bypass", "in-folder", "in-folder")] {
            let found = PickerState.stricter(ChatPermission(rawValue: before), ChatPermission(rawValue: shown), in: ChatSessionController.modes(tool), harness: tool)
            check(found.rawValue == kept, "\(tool): of \(before) and \(shown) the stricter is kept: \(found.rawValue)")
        }
    }

    // Check 17.
    private static func awayFactsInTheBar() async {
        for leaves in [false, true] { for blocked in [false, true] { for open in [false, true] {
            let both = HeaderFact.all(leaves: leaves, blocked: blocked, awake: true, alone: true, networkOpen: open)
            check(both.contains(.alone) && !both.contains(.awake), "On Its Own stands in the place of Kept Awake: \(both)")
        } } }
        let facts = HeaderFact.all(leaves: true, blocked: true, awake: true, alone: true, networkOpen: false)
        let plan = HeaderPlan.of(room: 778 - 240, wanted: 260, facts: facts, offered: true)
        check(plan.title >= 104 && plan.said < facts.count, "In the narrowest window the last fact is its sign: \(plan)")
    }
}
