import AppKit

// What Aster shows of a chat (AsterActs.swift, AsterCrew.swift), without a view and with a clock of the checks' own.
// SHELLSTAR_TEST_ONLY=aster runs these alone, with its view's (AsterViewTests.swift); SHELLSTAR_RENDER_ONLY=aster draws it.

/// A chat as Aster is told of it, at a time the check sets.
struct AsterRig {
    static let start = ContinuousClock.now
    /// A moment so many seconds after it, to the millisecond.
    static func at(_ seconds: Double) -> ContinuousClock.Instant { start + .milliseconds(Int((seconds * 1000).rounded())) }
    var mood = SidebarMood.working
    var turn = AsterTurn(quiet: Self.start)
    var crew = AsterCrew()
    var past = AsterPast()

    static func item(_ id: String, _ content: ChatItem.Content, in parent: String? = nil) -> ChatItem { ChatItem(id: id, content: content, parent: parent) }
    static func call(_ id: String, _ kind: ChatToolCall.Kind, _ status: ChatToolCall.Status, name: String = "tool", input: String = "{}", denied: Bool = false, whole: Bool = true) -> ChatItem {
        var call = ChatToolCall(name: name, kind: kind, title: "x", input: input, inputState: whole ? .whole : .streaming, status: status)
        call.denied = denied
        return item(id, .tool(call))
    }
    static func open(_ items: ChatItem...) -> ChatTurn { ChatTurn(id: "t", items: items) }
    static let words = item("w", .assistant(ChatText(text: "So", streaming: true)))
    static let thought = item("h", .thinking(ChatThinking(text: "Hm", summary: nil, streaming: true)))
    static let press = item("c", .compaction(ChatCompaction(automatic: true, before: nil, done: false)))
    static let browser = "mcp__shellstar-browser__browser_click"

    /// A look `seconds` after the rig's start.
    mutating func look(_ seconds: Double) -> AsterShow { asterAct(mood, turn, crew, now: Self.at(seconds), &past) }
    /// The act that wins as things are, whatever was shown.
    func holds(broken: AsterThing? = nil, at seconds: Double = 0) -> AsterAct {
        var past = AsterPast()
        return .holding(mood, turn, crew, AsterStep.of(turn.open, &past), broken: broken, now: Self.at(seconds))
    }
}

extension Tests {
    static func aster(_ temp: URL) async throws {
        try await asterSettings(temp)           // AsterSettingsTests.swift
        asterOrder()
        asterSources()
        asterTimes()
        asterFailures()
        asterTicks()
        asterRow()
        try await asterChats(temp)
        try await asterRecorded(temp)
        try await asterView()
        try await asterMenu()
        try asterMotion()                       // AsterMotionTests.swift
        try await asterPlace(temp)              // AsterPlaceTests.swift
    }

    /// Every act against every other one: the earlier one in the order wins, whichever was there first.
    static func asterOrder() {
        // What makes each act hold, so that any two can hold at once. The mood is left to those that have nothing else.
        let causes: [(AsterAct, (inout AsterRig, inout [ChatItem], inout AsterThing?) -> Void)] = [
            (.asks, { rig, _, _ in rig.crew.agents.append(.init(id: "q", state: .asks)) }),
            (.wentWrong, { rig, _, _ in rig.turn.failed = true }),
            (.waitsTurn, { rig, _, _ in rig.turn.held = true }),
            (.compacts, { _, items, _ in items.append(AsterRig.press) }),
            (.failed(.command), { _, _, broken in broken = .command }),
            (.uses(.editing), { _, items, _ in items.insert(AsterRig.call("e", .edit, .running), at: 0) }),
            (.writes, { _, items, _ in items.insert(AsterRig.words, at: 0) }),
            (.waitsForCrew, { rig, _, _ in rig.turn.awaits = true }),
            (.dots, { rig, items, _ in items.insert(AsterRig.item("p", .plan([])), at: 0) }),
            (.finished, { rig, _, _ in rig.turn.finished = "t" }),
            (.rests, { _, _, _ in }),
        ]
        var wrong: [String] = [], pairs = 0
        for (first, one) in causes.enumerated() {
            for (second, other) in causes.enumerated() where second >= first {
                var rig = AsterRig(), items: [ChatItem] = [], broken: AsterThing?
                rig.mood = .running
                one.1(&rig, &items, &broken)
                if second != first { other.1(&rig, &items, &broken) }
                rig.turn.open = items.isEmpty ? nil : ChatTurn(id: "t", items: items)
                pairs += 1
                let holds = rig.holds(broken: broken)
                if holds != one.0 { wrong.append("\(one.0) with \(other.0): \(holds)") }
            }
        }
        check(wrong.isEmpty && pairs == 66, "Aster: of any two acts the earlier in the order wins, \(pairs) pairs: \(wrong.joined(separator: "; "))")
        // Asleep: by the mood, or after five minutes.
        var rig = AsterRig()
        rig.mood = .running
        check(rig.holds(at: 299) == .rests && rig.holds(at: 300) == .asleep, "Aster rests, and sleeps after five minutes of it")
        rig.turn.finished = "t"
        check(rig.holds(at: 4000) == .finished, "A tick nobody has seen stays, however long that takes")
        for mood in [SidebarMood.dormant, .ended] {
            var over = AsterRig()
            over.mood = mood
            check(over.holds() == .asleep, "A chat with no program sleeps: \(mood)")
        }
    }

    /// Where each act comes from.
    static func asterSources() {
        func holds(_ mood: SidebarMood = .working, _ change: (inout AsterTurn) -> Void = { _ in }) -> AsterAct {
            var rig = AsterRig()
            rig.mood = mood
            change(&rig.turn)
            return rig.holds()
        }
        func works(_ items: ChatItem...) -> AsterAct { holds { $0.open = ChatTurn(id: "t", items: items) } }
        check(holds(.waiting) == .asks && holds(.stopped) == .wentWrong && holds(.held) == .waitsTurn && holds(.running) == .rests && holds(.done) == .rests,
              "The sidebar's mood gives the family")
        check([.starting, .working, .stuck].allSatisfy { holds($0) == .dots }, "Starting, at work with nothing known, and going in circles are the dots")
        check(holds(.starting) { $0.resumes = true } == .rests && holds(.starting) { ($0.resumes, $0.sends) = (true, true) } == .dots,
              "A harness that only starts again on a conversation that is there is no work, until a message is on its way")
        // The newest call that runs, and one whose input is still being written.
        let call = AsterRig.call
        check(works(call("a", .execute, .running, "tool", "{}", false, true), call("b", .edit, .running, "tool", "{}", false, true)) == .uses(.editing)
              && works(call("a", .edit, .done, "tool", "{}", false, true), call("b", .execute, .running, "tool", "{}", false, true)) == .uses(.command), "The newest call that runs")
        check(works(call("a", .edit, .pending, "tool", "", false, false)) == .uses(.editing), "One whose input is still being written counts as its kind")
        check([ChatToolCall.Kind.read, .search, .fetch].allSatisfy { works(call("a", $0, .running, "tool", "{}", false, true)) == .uses(.reading) }, "Reading, searching and fetching are one act")
        check(works(call("a", .other, .running, AsterRig.browser, "{}", false, true)) == .uses(.browser), "The app's browser is known by its tools, before the kind")
        check(works(call("a", .other, .running, "mcp__github__create_issue", "{}", false, true)) == .dots, "A tool the app doesn't know claims nothing")
        for (name, kind) in [("mcp__mail__get", ChatToolCall.Kind.fetch), ("mcp__asana__create_task", .edit), ("asana-create_todo", .edit), ("mail-send", .read)] {
            check(works(call("a", kind, .running, name, "{}", false, true)) == .dots, "Nor does another server's tool that its harness calls \(kind.rawValue): \(name)")
        }
        check(works(call("a", .execute, .runsOn, "tool", "{}", false, true)) == .dots, "A server that runs on is no step")
        // The browser by a command, as its row says it: several steps too, and after a way into the chat's folder.
        let helper = "\"$" + BrowserWire.helperVariable + "\" "
        for line in [helper + "click e3", helper + "click e3 && " + helper + "text", "cd /p && " + helper + "click e3; sleep 0.5; " + helper + "text | tail -20"] {
            let input = String(decoding: (try? JSONSerialization.data(withJSONObject: ["command": line])) ?? Data(), as: UTF8.self)
            var rig = AsterRig(), shown: [AsterAct] = []
            rig.turn.folder = "/p"
            for (place, status) in [ChatToolCall.Status.pending, .running].enumerated() {
                rig.turn.open = AsterRig.open(AsterRig.call("a", .execute, status, name: "Bash", input: input))
                shown.append(rig.look(Double(place) * 3).act)
            }
            check(shown.last == .uses(.browser), "A command that is steps in the browser is the browser, once it runs: \(line)")
        }
        check(works(AsterRig.item("s", .tool(ChatToolCall(name: "Bash", kind: .execute, title: "x", status: .running)), in: "a")) == .dots, "A subagent's step isn't the chat's")
        // Writing, thinking, and waiting for the subagents.
        let agent = call("a", .other, .running, "Agent", "{}", false, true)
        check(works(AsterRig.words) == .writes && works(AsterRig.thought) == .dots, "Its words are writing, its thoughts are the dots")
        check(works(agent) == .waitsForCrew && works(call("a", .other, .running, "Workflow", "{}", false, true)) == .waitsForCrew, "A call that set agents to work: it waits for them")
        check(works(agent, call("w", .other, .running, "self.wait", "{}", false, true)) == .waitsForCrew, "A call that only waits for them as well")
        check(works(agent, AsterRig.thought) == .dots && works(agent, AsterRig.words) == .writes, "Not while the model itself thinks or writes")
        check(works(agent, call("b", .execute, .running, "tool", "{}", false, true)) == .uses(.command), "Nor while a newer call runs")
        check(holds { $0.open = AsterRig.open(); $0.awaits = true } == .waitsForCrew, "The reply is over and its agents work on")
        // Compacting, with a line of the app's after it.
        check(works(AsterRig.press, AsterRig.item("n", .notice(ChatNote(level: .info, text: "x")))) == .compacts && works(AsterRig.press, AsterRig.words) == .writes,
              "Compacting lasts until something else comes")
        // After the turn.
        check(holds { $0.checks = true } == .uses(.command), "The project's check after a turn is a command")
        check(holds(.running) { $0.sends = true; $0.finished = "t" } == .dots, "With a message on its way there is no tick")
        check(holds(.stopped) { $0.sends = true } == .dots && holds(.stopped) { $0.sends = true; $0.held = true } == .waitsTurn, "A failure is over with the next message")
        // One Aster for each harness, and none claims what isn't there: nothing at all is rest.
        check(holds(.running) == .rests && AsterAct.all.count == 18, "Nothing is rest")
    }

    static func asterTimes() {
        let edit = AsterRig.open(AsterRig.call("a", .edit, .running)), run = AsterRig.open(AsterRig.call("b", .execute, .running)), idle = AsterRig.open()
        func at(_ show: AsterShow) -> Double? { show.again.map { (AsterRig.start.duration(to: $0) / .milliseconds(1)).rounded() / 1000 } }
        // The first look goes straight to the state.
        var rig = AsterRig()
        rig.turn.open = edit
        var show = rig.look(0)
        check(show == AsterShow(act: .uses(.editing), way: .straight, again: nil), "A chat that comes into view is shown as it is, with no coming: \(show)")
        // 1.2 seconds, and then what holds then.
        rig.turn.open = run
        show = rig.look(0.4)
        check(show.act == .uses(.editing) && show.way == .stays && at(show) == 1.2, "An act at work stays 1.2 seconds: \(show)")
        rig.turn.open = AsterRig.open(AsterRig.call("c", .read, .running))
        show = rig.look(1.19)
        check(show.act == .uses(.editing), "Not a moment less")
        show = rig.look(1.2)
        check(show.act == .uses(.reading) && show.way == .comes, "Then comes what holds then, not what was there between: \(show)")
        // The same act again is no new coming.
        rig.turn.open = AsterRig.open(AsterRig.call("c", .read, .done), AsterRig.call("d", .search, .running))
        check(rig.look(3).way == .stays, "Ten reads in a row are one act")
        // Two seconds between steps.
        rig.turn.open = idle
        show = rig.look(4)
        check(show.act == .uses(.reading) && at(show) == 6, "After a step its act stays two seconds: \(show)")
        show = rig.look(5.9)
        check(show.act == .uses(.reading) && at(show) == 6, "Counted from its end: \(show)")
        show = rig.look(6)
        check(show.act == .dots && show.way == .comes, "Then the dots: \(show)")
        rig.turn.open = AsterRig.open(AsterRig.call("e", .edit, .running))
        _ = rig.look(8)
        rig.turn.open = idle
        _ = rig.look(9.5)
        rig.turn.open = AsterRig.open(AsterRig.call("f", .edit, .running))
        check(rig.look(10).way == .stays, "The next step of its kind within them changes nothing")
        rig.turn.open = idle
        check(rig.look(11.4).act == .uses(.editing) && rig.look(13.3).act == .uses(.editing) && rig.look(13.4).act == .dots, "And the two seconds begin anew")
        rig.turn.open = AsterRig.open(AsterRig.words)
        check(rig.look(15).act == .writes, "Its words don't wait for them")
        // Ten steps a second: one change in 1.2 seconds at the most.
        var fast = AsterRig(), changes: [Double] = [], shown: AsterAct?
        for step in 0 ..< 100 {
            fast.turn.open = [edit, run, AsterRig.open(AsterRig.call("x\(step)", .read, .running)), idle][step % 4]
            let act = fast.look(Double(step) / 10).act
            if act != shown { changes.append(Double(step) / 10); shown = act }
        }
        let gaps = zip(changes.dropFirst(), changes).map { $0 - $1 }
        check(changes.count > 5 && (gaps.min() ?? 0) >= 1.19, "Ten steps a second make one change in 1.2 seconds at the most: \(changes)")

        // Asking, and going wrong: at once, both ways.
        rig = AsterRig()
        rig.turn.open = edit
        _ = rig.look(0)
        rig.mood = .waiting
        show = rig.look(0.1)
        check(show.act == .asks && show.way == .hops, "A question is there at once, with its two hops: \(show)")
        rig.mood = .working
        show = rig.look(0.2)
        check(show.act == .uses(.editing) && show.way == .comes, "And gone at once: \(show)")
        // Once in 30 seconds.
        rig.mood = .waiting
        check(rig.look(12).way == .comes, "The next question within 30 seconds has no hops")
        rig.mood = .working
        _ = rig.look(20)
        rig.mood = .waiting
        check(rig.look(30).way == .comes, "Counted from the hops, not from the last question")
        rig.mood = .working
        _ = rig.look(30.05)
        rig.mood = .waiting
        check(rig.look(30.1).way == .hops, "After 30 seconds it hops again")
        rig.mood = .stopped
        show = rig.look(30.2)
        check(show.act == .wentWrong && show.way == .comes, "Going wrong is there at once")
        // Nobody could see it: nothing is made up for.
        rig.past.away()
        rig.mood = .waiting
        check(rig.look(100).way == .straight, "Back in view it asks without hopping")
        rig.mood = .running
        rig.turn.open = nil
        show = rig.look(100.1)
        check(show.act == .rests && at(show) == 120, "At rest it looks again for the next small thing it does: \(show)")
        check(rig.look(300).act == .asleep && rig.look(300.1).again == nil, "Asleep it never looks by itself")
        rig.mood = .working
        check(rig.look(301).act == .dots, "And wakes with the next act")

        // What it does of its own accord: at rest three small things and sleep, and nothing more in an hour. Followed by its own word alone.
        func alone(_ rig: inout AsterRig, from start: Double, moves: Bool = true) -> [(at: Double, act: AsterAct, extra: AsterExtra?)] {
            var now = start, woke: [(at: Double, act: AsterAct, extra: AsterExtra?)] = []
            for _ in 0 ..< 50 {
                let show = asterAct(rig.mood, rig.turn, rig.crew, moves: moves, now: AsterRig.at(now), &rig.past)
                if now > start { woke.append((now, show.act, show.extra)) }
                guard let next = at(show) else { return woke }
                now = next
            }
            return woke
        }
        rig = AsterRig()
        rig.mood = .running
        var woke = alone(&rig, from: 0)
        check(woke.map(\.at) == [40, 120, 210, 300] && woke.last?.act == .asleep, "In rest the app wakes for it four times in the first hour, and never after: \(woke.map(\.at))")
        var idles = woke.compactMap { if case .idle(let one)? = $0.extra { one } else { nil } }
        check(idles.count == 3 && Set(idles).count == 3 && woke.last?.extra == nil, "Three small things, and then it falls asleep: \(idles)")
        for rest in 1 ... 4 {
            rig.mood = .working
            _ = rig.look(Double(rest) * 1000)
            rig.mood = .running
            rig.turn.quiet = AsterRig.at(Double(rest) * 1000 + 10)
            idles += alone(&rig, from: Double(rest) * 1000 + 10).compactMap { if case .idle(let one)? = $0.extra { one } else { nil } }
        }
        check(idles.count == 15 && zip(idles, idles.dropFirst()).allSatisfy { $0 != $1 } && Set(idles).count == AsterIdle.allCases.count, "Never the same twice running, and each has its turn: \(idles)")
        // Without motion there is only the falling asleep.
        rig = AsterRig()
        rig.mood = .running
        woke = alone(&rig, from: 0, moves: false)
        check(woke.map(\.at) == [300] && woke.allSatisfy { $0.extra == nil }, "Where it may not move it does none of them, and wakes for none: \(woke.map(\.at))")
        // What was due while nobody looked is not made up for.
        rig = AsterRig()
        rig.mood = .running
        _ = rig.look(0)
        rig.past.away()
        show = rig.look(130)
        check(show.way == .straight && show.extra == nil && at(show) == 210, "Back in view it does the next one in its time: \(show)")
        // While it asks it waves three times.
        rig = AsterRig()
        _ = rig.look(0)
        rig.mood = .waiting
        woke = alone(&rig, from: 5)
        check(woke.map(\.at) == [25, 65, 185] && woke.allSatisfy { $0.extra == .wave && $0.act == .asks }, "It asks, and waves after 20 seconds, one minute and three, and then stands with its hand up: \(woke.map(\.at))")
        rig = AsterRig()
        rig.mood = .waiting
        check(alone(&rig, from: 0, moves: false).isEmpty, "Without motion it doesn't wave")
        // At work it does nothing of its own accord.
        rig = AsterRig()
        rig.turn.open = run
        check(alone(&rig, from: 0).isEmpty, "At work nothing wakes it")
    }

    /// Steps that fail, the person's own Stop and Deny.
    static func asterFailures() {
        var rig = AsterRig()
        rig.turn.open = AsterRig.open(AsterRig.call("a", .execute, .running))
        _ = rig.look(0)
        rig.turn.open = AsterRig.open(AsterRig.call("a", .execute, .failed))
        check(rig.look(0.5).act == .uses(.command), "A step that fails at once is still shown 1.2 seconds as it was")
        var show = rig.look(1.2)
        check(show.act == .failed(.command) && show.again == AsterRig.at(2.4), "Then its thing has the cross: \(show)")
        check(rig.look(2.3).act == .failed(.command) && rig.look(2.4).act == .dots, "For 1.2 seconds, once")
        // Once in ten seconds.
        rig.turn.open?.items.append(AsterRig.call("b", .execute, .failed))
        check(rig.look(5).act == .dots && rig.look(12).act == .dots, "Another one within ten seconds is not shown, nor later")
        rig.turn.open?.items.append(AsterRig.call("c", .edit, .failed))
        show = rig.look(12.5)
        check(show.act == .failed(.editing), "After ten seconds the next one is: \(show)")
        // Put right, denied, of no kind.
        rig = AsterRig()
        rig.turn.open = AsterRig.open()
        _ = rig.look(0)
        rig.turn.open = AsterRig.open(AsterRig.call("a", .execute, .failed), AsterRig.call("b", .execute, .done))
        check(rig.look(2).act == .dots, "A failure that the next run has put right is none")
        rig.turn.open = AsterRig.open(AsterRig.call("a", .other, .failed, name: "mcp__github__create_issue"))
        check(rig.look(3).act == .dots, "Over the dots nothing has the cross")
        rig.turn.open = AsterRig.open(AsterRig.call("d", .execute, .failed, denied: true))
        check(rig.look(4).act == .dots, "The person's Deny is no failure")
        var never = AsterRig.call("n", .execute, .failed)
        never.content.changeTool { $0.unanswered = true }
        rig.turn.open = AsterRig.open(never)
        check(rig.look(6).act == .dots, "What never ran, as nobody answered its question, is no failure")
        // One before the chat came into view, and one that a question came over.
        rig = AsterRig()
        rig.turn.open = AsterRig.open(AsterRig.call("a", .execute, .failed))
        check(rig.look(0).act == .dots && rig.look(2).act == .dots, "What failed before anybody looked isn't acted out")
        rig.turn.open = AsterRig.open(AsterRig.call("a", .execute, .failed), AsterRig.call("b", .edit, .failed))
        rig.mood = .waiting
        _ = rig.look(3)
        rig.mood = .working
        check(rig.look(4).act == .dots, "Nor what a question came over")
        // Stop: the turn is over and the chat is idle.
        rig.turn.open = AsterRig.open(AsterRig.call("s", .execute, .running))
        _ = rig.look(20)
        rig.turn.open = nil
        rig.mood = .running
        show = rig.look(22)
        check(show.act == .rests, "The person's own Stop goes straight to rest: \(show)")
    }

    /// How long the tick has been before the person's eyes.
    static func asterTicks() {
        let at = AsterRig.at
        var tick = AsterTick()
        var look = tick.look("a", before: true, now: at(0))
        check(!look.seen && look.again == at(4), "The tick is looked at again after four seconds")
        check(!tick.look("a", before: true, now: at(3.9)).seen && tick.look("a", before: true, now: at(4)).seen, "Then it is seen")
        tick = AsterTick()
        _ = tick.look("a", before: false, now: at(0))
        look = tick.look("a", before: false, now: at(3600))
        check(!look.seen && look.again == nil, "With the person elsewhere it waits, and nothing counts")
        _ = tick.look("a", before: true, now: at(3600))
        _ = tick.look("a", before: false, now: at(3602))
        _ = tick.look("a", before: true, now: at(3603))
        check(!tick.look("a", before: true, now: at(3606)).seen && tick.look("a", before: true, now: at(3607)).seen, "A look away begins the four seconds anew")
        tick = AsterTick()
        _ = tick.look("a", before: true, now: at(0))
        check(!tick.look("b", before: true, now: at(4)).seen, "Another turn's tick has its own")
    }

    static func asterRow() {
        let at = AsterRig.at
        func crew(_ count: Int, _ states: [Int: AsterCrew.State] = [:]) -> AsterCrew {
            AsterCrew(agents: (0 ..< count).map { .init(id: "a\($0)", state: states[$0] ?? .works) })
        }
        func ids(_ row: AsterRow) -> [String] { row.shown.map { $0.map { String($0.id.dropFirst()) + ($0.state == .asks ? "!" : $0.state == .failed ? "x" : "") } ?? "-" } }
        for (count, stand, more) in [(0, 0, 0), (1, 1, 0), (5, 5, 0), (6, 5, 1), (50, 5, 45), (120, 5, 115)] {
            var row = AsterRow()
            let again = row.look(crew(count), now: at(0))
            check(row.shown.count { $0 != nil } == stand && row.more == more && again == nil, "\(count) subagents: \(stand) stand there and +\(more): \(ids(row))")
        }
        do {
            var row = AsterRow()
            _ = row.look(crew(3), now: at(0))
            check(row.shown.compactMap { $0?.since } == [at(-20), at(-20), at(-20)], "Those that are there as the chat comes into view stand as if they had come long ago")
            let way = stride(from: 0.0, through: 0.5, by: 1 / 60.0).compactMap { AsterFilm.Small(place: 0, state: .works, came: -20, turned: -20, leaves: 0).parts($0).first?.y }
            check((17 ... 19).contains(way.count) && zip(way, way.dropFirst()).allSatisfy { $0 <= $1 } && way.last! > way.first! + 12, "One that makes way sinks behind the edge: \(way.first!) to \(way.last!) in \(way.count) steps")
        }
        check(AsterArt.count(115) == AsterArt.count(99) && AsterArt.count(99) != AsterArt.count(98), "The number is +99 at the most")

        // Those that begin at once come together, one shortly after the other. The next change is 1.2 seconds later at the soonest.
        var row = AsterRow()
        _ = row.look(crew(0), now: at(0))
        var again = row.look(crew(3), now: at(2))
        check(ids(row) == ["0", "1", "2", "-", "-"] && again == nil && row.more == 0 && row.shown.compactMap { $0?.since } == [at(2), at(2.16), at(2.32)], "Three that begin at once come together, one shortly after the other: \(ids(row))")
        again = row.look(crew(4), now: at(3.1))
        check(ids(row) == ["0", "1", "2", "-", "-"] && again == at(3.2) && row.more == 0, "The next not before 1.2 seconds, and one on its way is no number")
        _ = row.look(crew(4), now: at(3.2))
        check(ids(row) == ["0", "1", "2", "3", "-"], "First come, first: \(ids(row))")
        row = AsterRow()
        _ = row.look(crew(3), now: at(0))
        // Places stick.
        var left = crew(3)
        left.agents.remove(at: 1)
        again = row.look(left, now: at(10))
        check(ids(row) == ["0", "-", "2", "-", "-"] && again == nil, "One that has finished goes, and the others stay where they are: \(ids(row))")
        left.agents.append(.init(id: "a9", state: .works))
        _ = row.look(left, now: at(12))
        check(ids(row) == ["0", "9", "2", "-", "-"], "Its place is the next one's: \(ids(row))")
        // Begun and over between two looks; and shown 1.2 seconds at least.
        left.agents.append(.init(id: "a7", state: .works))
        _ = row.look(left, now: at(20))
        left.agents.removeLast()
        again = row.look(left, now: at(20.4))
        check(ids(row)[3] == "7" && again == at(21.2), "One that is over at once still stands 1.2 seconds: \(ids(row))")
        _ = row.look(left, now: at(21.2))
        check(ids(row)[3] == "-", "Then it goes")

        // One that has finished waves before it goes, and its place is free only then.
        func waving(_ row: AsterRow) -> [Int] { row.shown.indices.filter { row.shown[$0]?.state == .through } }
        row = AsterRow()
        _ = row.look(crew(3), now: at(0))
        var ended = crew(3)
        ended.agents.remove(at: 1)
        ended.through = ["a1"]
        again = row.look(ended, now: at(5))
        check(waving(row) == [1] && again == at(6.75) && ended.works, "One that has finished waves for 1.75 seconds: \(ids(row)), \(String(describing: again.map { AsterRig.start.duration(to: $0) }))")
        ended.agents.append(.init(id: "a8", state: .works))
        _ = row.look(ended, now: at(6.3))
        check(waving(row) == [1] && ids(row) == ["0", "1", "2", "8", "-"], "The next one has another place meanwhile: \(ids(row))")
        again = row.look(ended, now: at(6.8))
        check(ids(row) == ["0", "-", "2", "8", "-"] && again == nil, "Then it goes: \(ids(row))")
        // One that goes on after all, as an agent does that is told more, has done with waving and stays.
        row = AsterRow()
        _ = row.look(crew(3), now: at(0))
        ended = crew(3)
        ended.agents.remove(at: 1)
        ended.through = ["a1"]
        _ = row.look(ended, now: at(5))
        let stood = row.shown[1]?.since
        _ = row.look(crew(3), now: at(5.5))
        _ = row.look(crew(3), now: at(7))
        check(waving(row).isEmpty && ids(row) == ["0", "1", "2", "-", "-"] && row.shown[1]?.state == .works && row.shown[1]?.since == stood && stood != nil, "One that goes on after all stays: \(ids(row))")
        // Where another one wants the place it goes at once.
        row = AsterRow()
        _ = row.look(crew(6), now: at(0))
        ended = crew(6)
        ended.agents.remove(at: 0)
        ended.through = ["a0"]
        _ = row.look(ended, now: at(5))
        check(waving(row).isEmpty && ids(row)[0] == "-", "Its place is wanted: it goes without a wave: \(ids(row))")
        _ = row.look(ended, now: at(6.2))
        check(ids(row)[0] == "5" && row.more == 0, "And the next one has it: \(ids(row))")
        // One that waves makes way for one that comes.
        row = AsterRow()
        _ = row.look(crew(5), now: at(0))
        ended = crew(5)
        ended.agents.remove(at: 4)
        ended.through = ["a4"]
        _ = row.look(ended, now: at(5))
        check(waving(row) == [4], "The fifth waves: \(ids(row))")
        ended.agents.append(.init(id: "a9", state: .works))
        _ = row.look(ended, now: at(5.5))
        _ = row.look(ended, now: at(6.2))
        check(waving(row).isEmpty && ids(row)[4] == "9", "Another one comes: it makes way: \(ids(row))")
        // One that was stopped, or failed, or where nothing may move: no wave.
        for (through, moves) in [(Set<String>(), true), (["a1"], false)] {
            row = AsterRow()
            _ = row.look(crew(3), now: at(0))
            ended = crew(3)
            ended.agents.remove(at: 1)
            ended.through = through
            _ = row.look(ended, waves: moves, now: at(5))
            check(ids(row) == ["0", "-", "2", "-", "-"], moves ? "One that was stopped goes without a wave: \(ids(row))" : "Without motion none waves: \(ids(row))")
        }
        // It works again: no farewell.
        row = AsterRow()
        _ = row.look(crew(2), now: at(0))
        ended = crew(1)
        ended.through = ["a1"]
        _ = row.look(ended, now: at(5))
        _ = row.look(crew(2), now: at(5.4))
        check(waving(row).isEmpty && row.look(crew(2), now: at(9)) == nil && ids(row) == ["0", "1", "-", "-", "-"], "One that goes on after all stays: \(ids(row))")

        // One from behind the number that asks has the place of the last quiet one, at once.
        row = AsterRow()
        _ = row.look(crew(10, [4: .asks]), now: at(0))
        check(ids(row) == ["0", "1", "2", "3", "4!"] && row.more == 5, "Ten: \(ids(row)) +\(row.more)")
        _ = row.look(crew(10, [4: .asks, 8: .asks]), now: at(0.4))
        check(ids(row) == ["0", "1", "2", "8!", "4!"] && row.more == 5, "One behind the number asks: it has the last quiet one's place: \(ids(row)) +\(row.more)")
        _ = row.look(crew(10, [4: .asks]), now: at(2))
        check(ids(row) == ["0", "1", "2", "8", "4!"], "Answered, it stays there: \(ids(row))")
        _ = row.look(crew(10, [1: .failed, 7: .failed]), now: at(4))
        check(ids(row) == ["0", "1x", "2", "8", "7x"] && row.more == 5, "So does one that failed: \(ids(row)) +\(row.more)")
        again = row.look(crew(10, [1: .failed, 7: .failed]), now: at(9.5))
        check(ids(row) == ["0", "1x", "2", "8", "7x"] && again == at(9.6), "It stays 5.6 seconds: \(ids(row))")
        for time in [9.6, 10.8, 12, 13.2] { _ = row.look(crew(10, [1: .failed, 7: .failed]), now: at(time)) }
        check(!ids(row).contains { $0.hasSuffix("x") } && !ids(row).contains("-") && row.more == 3, "Then goes for good, and others have the places: \(ids(row)) +\(row.more)")
        // All ask: nobody quiet to put away.
        row = AsterRow()
        _ = row.look(crew(7, Dictionary(uniqueKeysWithValues: (0 ..< 7).map { ($0, .asks) })), now: at(0))
        _ = row.look(crew(7, Dictionary(uniqueKeysWithValues: (0 ..< 7).map { ($0, .asks) })), now: at(2))
        check(ids(row) == ["0!", "1!", "2!", "3!", "4!"] && row.more == 2, "Where all ask, nobody moves: \(ids(row))")
        // A workflow known by its numbers, and one that had failed before anybody looked.
        var flow = AsterCrew()
        flow.add(workflow: "w", working: 2, waiting: 9)
        row = AsterRow()
        _ = row.look(flow, now: at(0))
        check(row.shown.count { $0 != nil } == 2 && row.more == 9 && row.end == 2 && flow.works, "A workflow: two stand there, and the nine that wait are the number")
        row = AsterRow()
        _ = row.look(crew(2, [0: .failed]), now: at(0))
        check(ids(row) == ["1", "-", "-", "-", "-"], "One that failed before the chat came into view isn't shown: \(ids(row))")
        // Fifty short ones: one change in 1.2 seconds.
        row = AsterRow()
        _ = row.look(crew(0), now: at(0))
        var changes: [Double] = []
        for step in 0 ..< 200 {
            let before = row, time = Double(step) / 10
            _ = row.look(AsterCrew(agents: (step / 5 ..< step / 5 + 4).map { .init(id: "b\($0)", state: .works) }), now: at(time))
            if ids(before) != ids(row) { changes.append(time) }
        }
        check(changes.count > 5 && (zip(changes.dropFirst(), changes).map { $0 - $1 }.min() ?? 0) >= 1.19, "Subagents that come and go all the time make one change in 1.2 seconds: \(changes.count) in 20 seconds")
        // From the chat's list.
        func agent(_ id: String, _ state: ChatAgent.State, asks: Bool = false, many: ChatCrew? = nil) -> ChatAgent { ChatAgent(id: id, call: id, task: "x", state: state, asks: asks, many: many) }
        let list = [agent("a", .working), agent("b", .waiting), agent("c", .working, asks: true), agent("d", .done), agent("e", .failed), agent("f", .stopped), agent("g", .begun), agent("h", .left)]
        check(AsterCrew(list) == AsterCrew(agents: [.init(id: "a", state: .works), .init(id: "c", state: .asks), .init(id: "e", state: .failed)], through: ["d"]), "The chat's list: who works, asks or failed has a star, and nobody else: \(AsterCrew(list))")
        let flows = AsterCrew([agent("w", .working, asks: true, many: ChatCrew(working: 2, waiting: 9)), agent("v", .done, many: ChatCrew(done: 4))])
        check(flows == AsterCrew(agents: [.init(id: "w#0", state: .asks), .init(id: "w#1", state: .works)], waiting: 9), "A workflow by its numbers, and one that is over by none: \(flows)")
        // From a turn's calls, where the harness tells of no agent.
        var turn = AsterRig.open(AsterRig.call("x", .other, .running, name: "Agent"), AsterRig.call("y", .other, .runsOn, name: "Task"), AsterRig.call("z", .execute, .running), AsterRig.call("f", .other, .failed, name: "Agent"),
                                 AsterRig.call("d", .other, .failed, name: "Agent", denied: true), AsterRig.call("o", .other, .done, name: "Agent"))
        turn.items.append(AsterRig.item("q", .approval(ChatApproval(kind: .execute, summary: "Run it")), in: "y"))
        let called = AsterCrew(ChatAgents.of(turn, told: ChatAgents(), folder: "/p"), asking: AsterCrew.asking(in: turn))
        check(called.agents == [.init(id: "x", state: .works), .init(id: "y", state: .asks), .init(id: "f", state: .failed)], "The calls that set them to work: \(called.agents)")
    }

    /// A chat in the Chat view, with an engine that says what a check gives it.
    static func asterChats(_ temp: URL) async throws {
        let folder = temp.appendingPathComponent("aster")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let engine = FakeChatEngine(saysLate: true), chat = OpenChat.still(folder: folder.path, model: "m", phase: .running)
        let conversation = ChatSessionController(harness: "claude", folder: folder.path, model: "m", permission: .ask) { _ in engine }
        chat.enterChat(conversation, resting: false)
        // A turn of the records that went wrong, and one that went well after it.
        let old = ChatTurn(id: "old", items: [AsterRig.item("u", .user(ChatUserMessage(text: "Hi")))], stop: .error("The model went away"))
        conversation.load(ChatHistory(turns: [old]))
        func turn() -> AsterTurn { .of(conversation, activity: chat.activity) }
        func holds() -> AsterAct {
            var rig = AsterRig()
            (rig.mood, rig.turn, rig.crew) = (.of(chat), turn(), AsterView.Look.of(chat, conversation).crew)
            return .holding(rig.mood, rig.turn, rig.crew, AsterStep.of(rig.turn.open, &rig.past), broken: nil, now: .now)
        }
        /// The person sends a message, and the harness begins its turn with it.
        func send(_ words: String, begins: Bool = true) async {
            Task { try? await conversation.send(words) }
            for _ in 0 ..< 400 where await !engine.asked.contains("send " + words) { try? await Task.sleep(for: .milliseconds(10)) }
            if begins { await answers() }
        }
        func answers() async {
            await engine.says()
            _ = await until { conversation.status == .working }
        }
        check(conversation.endsInFailure && !turn().failed && turn().finished == nil, "A failure read from the records isn't acted out")
        await send("Go", begins: false)
        check(holds() == .dots, "A message is on its way: the dots")
        // Another one would wait for this one's turn.
        await answers()
        check(conversation.status == .working && holds() == .dots, "A turn begins: the dots")
        await engine.say(.toolStarted(id: "a", name: "Edit", kind: .edit, title: "a.ts"))
        check(await until { holds() == .uses(.editing) }, "It edits, while its input is still being written")
        await engine.say(.toolInput(id: "a", "{}"))
        await engine.say(.approval(id: "q", ChatApproval(tool: "a", kind: .edit, summary: "Edit a.ts")))
        check(await until { holds() == .asks }, "It asks")
        try await conversation.deny("q")
        await engine.say(.toolFinished(id: "a", output: "The user said no.", failed: true))
        await engine.say(.toolUpdated(id: "a", ChatToolUpdate(denied: true)))
        check(await until { chat.activity == .working && holds() == .dots }, "The person's Deny: on with the work, without a sign")
        await engine.say(.compaction(id: "c", ChatCompaction(automatic: true, before: nil, done: false)))
        check(await until { holds() == .compacts }, "It compacts")
        await engine.say(.compaction(id: "c", ChatCompaction(automatic: true, before: nil, done: true)))
        await engine.say(.textDelta(id: "w", "Done"))
        check(await until { holds() == .writes }, "It writes")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        check(await until { holds() == .finished } && turn().finished == conversation.turns.last?.id, "It has finished: the tick")
        conversation.tickSeen = AsterSeen(turn: conversation.turns.last?.id ?? "", at: .now)
        check(holds() == .rests, "Seen, it is gone, and it rests")
        // The person's own Stop, and a failure.
        await send("Again")
        check(conversation.status == .working && holds() == .dots, "The next turn")
        await conversation.stop()
        check(await until { conversation.transcript.openTurn == nil && chat.activity == .idle } && holds() == .rests, "The person's own Stop: rest, with no sign: \(holds())")
        await send("Once more")
        await engine.say(.turnEnded(.error("The model went away"), usage: nil))
        check(await until { chat.activity == .failed } && holds() == .wentWrong && turn().failed, "An error: it went wrong")
        await send("Next", begins: false)
        check(holds() == .dots, "Until the next message")
        // A finished turn with a message in the queue.
        await engine.says()
        check(await until { conversation.status == .working }, "Which begins its turn")
        conversation.queued = [ChatQueuedMessage(text: "And then", kept: true)]
        await engine.say(.turnEnded(.endTurn, usage: nil))
        check(await until { chat.activity == .done } && holds() == .finished, "What a quit left in the queue goes by the person's word alone: the tick is there")
        conversation.queued = [ChatQueuedMessage(text: "And then")]
        check(holds() == .dots, "With a message that goes next there is none")
        conversation.queued = []
        await conversation.end()
        check(await until { chat.over } && holds() == .asleep, "Its program has gone, and it sleeps: \(holds())")
        _ = chat.leaveChat()
    }

    /// Every harness's recordings, event by event: each act comes from what the harness said, and from nothing else.
    static func asterRecorded(_ temp: URL) async throws {
        /// The acts a recording gives, with time enough between its events for each to be shown.
        func acts(_ harness: String, _ events: [ChatEvent]) -> Set<AsterAct> {
            var chat = ChatTranscript(session: ChatSession(harness: harness, folder: "/p", model: "m", permission: .ask)), state = ChatRunState()
            var rig = AsterRig(), said: Set<AsterAct> = [], activity: ChatActivity?, own: String?, time = 0.0
            for event in events {
                chat.apply(event)
                if let next = state.next(chat) { activity = next.activity }
                if case .turnEnded = event { own = chat.turns.last?.id }
                let last = chat.turns.last
                rig.mood = switch activity {
                case .waiting: .waiting
                case .failed: .stopped
                case .working: .working
                default: .running
                }
                time += 2.5
                rig.turn = AsterTurn(open: chat.openTurn, awaits: chat.crew != nil, finished: own != nil && last?.id == own && activity == .done && last?.stop == .endTurn ? own : nil, quiet: AsterRig.at(time))
                rig.crew = AsterCrew(ChatAgents.of(chat.openTurn, told: chat.agents, folder: "/p"))
                said.insert(rig.look(time).act)
            }
            return said
        }
        func named(_ acts: Set<AsterAct>) -> String { acts.map { "\($0)".replacingOccurrences(of: "SwiftTests.AsterThing.", with: "") }.sorted().joined(separator: ", ") }
        /// `known`: what the recording has beside a turn's plain course.
        func seen(_ harness: String, _ name: String, _ events: [ChatEvent], _ known: Set<AsterAct>, may: Set<AsterAct> = []) {
            let got = acts(harness, events), course: Set<AsterAct> = [.dots, .rests, .finished, .wentWrong, .asks, .writes]
            let more = got.subtracting(known).subtracting(may).subtracting(course), less = known.subtracting(got)
            // What failed, with the words it failed with: a Deny is none of it.
            var chat = ChatTranscript(session: ChatSession(harness: harness, folder: "/p", model: "m", permission: .ask))
            events.forEach { chat.apply($0) }
            let failed = chat.turns.flatMap(\.items).compactMap { item -> String? in
                guard case .tool(let call) = item.content, call.status == .failed, !call.denied else { return nil }
                return "\(call.title.prefix(40)) “\(call.output.prefix(60).replacingOccurrences(of: "\n", with: " "))”"
            }
            check(more.isEmpty && less.isEmpty, "Aster by \(harness)'s recording \(name): \(named(got))" + (failed.isEmpty ? "" : "; failed: " + failed.joined(separator: ", "))
                  + (more.isEmpty ? "" : "; NOT KNOWN THERE: \(named(more))") + (less.isEmpty ? "" : "; MISSING: \(named(less))"))
        }
        for (name, known) in asterClaude { seen("claude", name, try await asterClaudeEvents(name), known) }
        // Codex says more of its subagents once the chat follows them.
        for (name, known) in asterCodex { seen("codex", name, try await asterCodexEvents(name), known, may: [.waitsForCrew]) }
        for (name, known) in asterPi { seen("pi", name, try await asterPiEvents(name, temp), known) }
        for (harness, name, known) in asterAcp { seen(harness, name, try await acpReplayed(harness, name).watch.events, known) }
    }
    private static let tools: Set<AsterAct> = [.uses(.command), .uses(.editing), .uses(.reading)]
    private static let asterClaude: [(String, Set<AsterAct>)] = [("session", [.compacts]), ("permission", tools), ("agents", [.waitsForCrew]), ("workflow", [.waitsForCrew]), ("interrupt", []), ("ask", [])]
    private static let asterCodex: [(String, Set<AsterAct>)] = [("session", [.uses(.command), .uses(.editing)]), ("subagent", []), ("interrupt", []), ("mcp", [])]
    private static let asterPi: [(String, Set<AsterAct>)] = [("new", tools.union([.compacts, .failed(.editing)])), ("terminal", [])]
    /// An agent over ACP never says that it compacts.
    private static let asterAcp: [(String, String, Set<AsterAct>)] = [
        ("copilot", "copilot", tools.union([.failed(.editing)])), ("qwen", "qwen", tools), ("vibe", "vibe", tools), ("omp", "omp", tools.union([.failed(.editing)])),
        ("goose", "goose", tools.union([.failed(.editing), .failed(.reading)])), ("opencode", "opencode", tools), ("hermes", "hermes", tools.union([.failed(.editing)])),
        ("hermes", "hermes-browser", [.uses(.browser)]), ("qwen", "qwen-browser", [.uses(.browser)]), ("goose", "goose-browser", [.uses(.browser)]), ("omp", "omp-browser", [.uses(.browser)])]
}
