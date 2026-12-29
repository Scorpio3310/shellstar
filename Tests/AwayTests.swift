import Foundation

/// Go On Without Me: the sheet's sentences and what they mean, when the time away is over, what is written down of it, and whole
/// nights with a stand-in for the chat. SHELLSTAR_TEST_ONLY=away runs these alone, and the ones in the window with them.
///
/// The nights run on a clock of their own that only their own waiting moves, as those of Run Later do.
extension Tests {
    static func away(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("away")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        awayHours()
        awaySheetWords()
        awayLines()
        awayWatch()
        try awayFile(root)
        await awayNights()
        await awayEnds()
        await awayBegins()
        try await awayWindow(root.appendingPathComponent("window"))
        try await returnKeys(root.appendingPathComponent("keys"))
    }

    // MARK: Hours

    private static func awayHours() {
        let calendar = laterCalendar, clock = laterClock
        func opens(_ hour: Int, _ minute: Int = 0) -> String { clock.time(AwayUntil.opening(laterDate(21, hour, minute), calendar).date(laterDate(21, hour, minute), calendar)) }
        check([opens(17, 59), opens(18), opens(22, 41), opens(0), opens(2, 59), opens(3), opens(9)] == ["01:59", "07:00", "07:00", "07:00", "07:00", "11:00", "17:00"],
              "The end opens at 07:00 between 18:00 and 03:00, else 8 hours from now: \([opens(17, 59), opens(18), opens(22, 41), opens(0), opens(2, 59), opens(3), opens(9)])")
        let evening = laterDate(21, 22, 41)
        let titles = AwayUntil.choices(evening, chosen: .at(hour: 7), calendar).map { $0.title(evening, clock) }
        check(titles == ["In 1 Hour, at 23:41", "In 2 Hours, at 00:41", "In 4 Hours, at 02:41", "In 8 Hours, at 06:41", "At 07:00", "In 12 Hours, at 10:41"], "What is offered stands in the order of its hours: \(titles)")
        check(!AwayUntil.choices(laterDate(21, 12), chosen: .after(hours: 8), calendar).contains(.at(hour: 7)), "07:00 is no choice at noon")
        check(AwayUntil.choices(laterDate(22, 3, 10), chosen: .at(hour: 7), calendar).contains(.at(hour: 7)), "but stays one while it is chosen")
        check(AwayUntil.at(hour: 7).date(laterDate(22, 7, 1), calendar) == laterDate(22, 15, 1), "A sheet left open until after 07:00 means no hour of the next day")
        check(AwayUntil.after(hours: 8).date(evening, calendar) == evening + 8 * 3_600 && AwayUntil.at(hour: 7).date(evening, calendar) == laterDate(22, 7), "Over midnight it is the next day's")
        // The night the clocks go forward has an hour less, and 07:00 is 07:00.
        let spring = laterDate(28, 22, month: 3)
        check(AwayUntil.at(hour: 7).date(spring, calendar).timeIntervalSince(spring) == 8 * 3_600, "In the night of summer time 07:00 comes an hour sooner")
        for hour in 0 ..< 24 { check(AwayUntil.opening(laterDate(21, hour), calendar).date(laterDate(21, hour), calendar) > laterDate(21, hour), "There is always an end ahead, at \(hour):00") }
    }

    // MARK: The sheet's sentences

    static func awayFacts(_ change: (inout AwayFacts) -> Void = { _ in }) -> AwayFacts {
        var facts = AwayFacts(project: "coffee-store", harness: "Claude Code", engine: "oMLX")
        facts.answers = true
        facts.check = ProjectCheck(command: "npm test")
        facts.mac = LaterMac(free: 100_000_000_000)
        facts.draft = "Add the CSV export, with tests"
        change(&facts)
        return facts
    }

    private static func awaySheetWords() {
        let both = AwayLimits(unasked: true, blocked: true), asks = AwayLimits(unasked: false, blocked: true), open = AwayLimits(unasked: true, blocked: false), none = AwayLimits(unasked: false, blocked: false)
        // Check 1: the first switch is off, whatever else the chat may do.
        for (name, facts) in [("Ask First", awayFacts()), ("Never Ask", awayFacts { $0.never = true; $0.mode = "Never Ask" }), ("Auto", awayFacts { $0.mode = "Auto" }), ("a kept chat that asks", awayFacts { $0.kept = true })] {
            check(!facts.opens, "In \(name) the sheet opens with Don't ask off")
        }
        check(awayFacts { $0.inFolder = true; $0.kept = true }.opens && awayFacts { $0.projectUnasked = true; $0.kept = true }.opens, "It opens on where the chat or its project has it already")
        check(AwayLimits().unasked == false && AwayLimits().blocked, "The two switches begin off and on")
        // Check 2: Plan.
        let plan = awayFacts { $0.plan = true; $0.inFolder = true; $0.projectUnasked = true }
        check(!plan.opens && !plan.means(both).unasked && plan.asking(both).words == "It’s in Plan: it writes the plan and waits with it.", "In Plan it can't be on")
        let hermes = awayFacts { $0.unfenceable = "Hermes Agent runs its tools in a gateway" }
        check(!hermes.means(both).unasked && hermes.asking(both).words == "Hermes Agent runs its tools in a gateway." && hermes.refusal(both) == nil, "Nor where the chat can't be kept, and the sheet can still be used")

        // What runs without a question in its mode is said, and nothing is promised of it.
        let auto = awayFacts { $0.mode = "Auto"; $0.decides = "Claude Code decides what needs asking" }, runs = "Asks before edits. Runs commands without asking."
        check(auto.asking(asks).words.hasPrefix("It stays in Auto. Claude Code decides what needs asking. It waits at its first question.") && auto.asking(asks).warns, "In Auto the harness decides: \(auto.asking(asks).words)")
        let free = awayFacts { $0.unfenceable = "It can't be kept"; $0.decides = runs }
        check(free.asking(both).words.hasPrefix("It can't be kept. It stays in Ask First. " + runs + " It waits at its first question.") && free.asking(both).warns, "Hermes Agent runs commands without asking in every mode: \(free.asking(both).words)")
        check(auto.asking(asks).words.hasSuffix(AwayFacts.crash) && awayFacts { $0.edits = true; $0.mode = "Accept Edits" }.asking(asks).words.hasSuffix(AwayFacts.crash) && !awayFacts().asking(asks).words.contains("crashes") && !auto.asking(both).words.contains("crashes"),
              "What runs without a question may go on after a crash, and only there it is said")
        check(AwayFacts.foot == "What it asks waits for you.", "Under it all stands what is true in every mode")

        func on(_ change: (inout AwayFacts) -> Void) -> String { awayFacts(change).goesOn(both) }
        check(on { $0.doing = .works; $0.draft = nil } == "It goes on with this turn.", "What it goes on with: a turn")
        check(on { $0.doing = .works; $0.waiting = 2; $0.draft = nil } == "It goes on with this turn, then with 2 messages that wait.", "a turn and messages")
        check(on { $0.doing = .works; $0.waiting = 1 } == "It goes on with this turn, then with the message that waits. What you’re writing stays in the field.", "a turn, a message, and words that stay")
        check(on { $0.waiting = 1; $0.draft = nil } == "It goes on with the message that waits." && on { $0.waiting = 3; $0.draft = nil } == "It goes on with 3 messages that wait.", "messages alone")
        check(on { _ in } == "It begins with what you wrote: “Add the CSV export, with tests”", "words in the composer")
        check(on { $0.doing = .waits("design-system"); $0.draft = nil; $0.waiting = 1 } == "It goes on once design-system is done.", "a turn on the engine")
        let step = awayFacts { $0.doing = .asks(step: "npm test -- auth", allowed: true); $0.draft = nil }
        check(step.goesOn(both) == "It waits at “npm test -- auth”, and goes on with it." && step.refusal(both) == nil, "a card that the first switch allows: \(step.goesOn(both))")
        check(step.goesOn(asks) == "It waits for your answer. Answer it first." && step.refusal(asks) == "It waits for your answer", "With it off the card is the person's, and Go On waits")
        let page = awayFacts { $0.doing = .asks(step: "Fetch a page", allowed: false) }
        check(page.refusal(both) == "It waits for your answer", "So is any other card")
        check(awayFacts { $0.draft = nil }.refusal(both) == "Write first what it should do", "With nothing to go on with there is no going on")

        check(awayFacts().asking(both).words == "Edits and commands run without asking. Files change only here, but a database on this Mac stays in reach. Only until it stops.", "Don't ask says what it means: \(awayFacts().asking(both).words)")
        check(awayFacts { $0.projectUnasked = true }.asking(both).words.hasSuffix("stays in reach."), "Where the project says so, it holds afterwards too")
        check(awayFacts { $0.also = ["shared-ui"] }.asking(both).words.contains("only here and in shared-ui, but") && awayFacts { $0.also = ["a", "b", "c"] }.asking(both).words.contains("only here and in 3 folders you allowed, but"), "The other folders are named")
        check(awayFacts().asking(asks) == ("It stays in Ask First, and waits at its first question.", false), "Off, it says that it waits")
        check(awayFacts { $0.never = true; $0.mode = "Never Ask" }.asking(asks) == ("It stays in Never Ask: nothing asks, and it can change whatever you can. If Shellstar crashes, it may still finish its turn.", true), "Never Ask is said in orange")
        let loose = awayFacts { $0.loose = ["vite"] }
        check(loose.asking(both) == ("vite runs outside this folder, so it would still ask.", true) && loose.refusal(both) == loose.asking(both).words && loose.refusal(asks) == nil, "A program from before keeps it from going on, unless it asks anyway")

        check(awayFacts().net(both) == .choice("Only this Mac and the model on it.") && awayFacts().net(open) == .choice("What it can read in coffee-store it can also send away.") && awayFacts().net(none) == .choice("As in this chat now."), "Block the internet says what it means")
        check(awayFacts { $0.blocked = true }.net(both) == .holds("The internet is blocked, as in this chat. Only this Mac and the model on it.") && awayFacts { $0.blocked = true }.means(none).blocked, "What is blocked already stays so")
        let waits = awayFacts { $0.blocked = true; $0.open = true; $0.pending = "Still open. Blocks when the reply ends." }
        check(waits.net(both) == .leaves("Still open. Blocks when the reply ends.") && waits.means(none).blocked && waits.starts(none), "A block that waits for the reply's end is not said to hold")
        check(awayFacts { $0.offline = true; $0.harness = "Codex" }.net(both) == .holds("The internet is shut for Codex in this folder"), "Codex has none in its folder")
        let far = awayFacts { $0.host = "api.example.com" }
        check(far.net(both) == .leaves("Your code goes to api.example.com, as in this chat.") && !far.means(both).blocked && !far.starts(asks), "With a model elsewhere nothing is promised")

        // Check 14, and the other lines that hold.
        func power(_ mac: LaterMac) -> AwayFacts.Hold { awayFacts { $0.mac = mac }.power }
        let room: Int64 = 100_000_000_000
        check(power(LaterMac(free: room)).words == "The Mac stays awake, with its lid open" && awayFacts { $0.lid = false }.power.words == "The Mac stays awake", "The Mac stays awake")
        check(power(LaterMac(onBattery: true, charge: 72, free: room)).words == "On battery: it stops below 50%" && !power(LaterMac(onBattery: true, charge: 50, free: room)).stops, "On battery with enough of it, it goes on")
        check(power(LaterMac(onBattery: true, charge: 49, free: room)).stops && power(LaterMac(onBattery: true, charge: 43, free: room)).words == "On battery at 43%. Plug it in: below 50% it stops.", "Below 50% Go On waits for the charger")
        check(power(LaterMac(onBattery: true, free: room)).stops && power(LaterMac(hot: true, free: room)).stops && power(LaterMac(free: 8_400_000_000)).words == "Only 8 GB free. It needs 10.", "and for a charge that is known, a cooler Mac and room on the disk")
        check(awayFacts().server.words == "If oMLX goes away, it waits up to 30 min and goes on", "It waits for its engine")
        let gone = awayFacts { $0.answers = false; $0.startable = true }
        check(gone.server.words == "oMLX doesn’t answer." && gone.server.fix == .start && gone.refusal(both) == "oMLX doesn’t answer.", "One that doesn't answer has to be there first")
        check(awayFacts().checking.spoken == "Holds: npm test runs after each turn, and a failure goes back up to 3 times", "The check is said: \(awayFacts().checking.spoken)")
        check(awayFacts { $0.check = nil }.checking == .init(mark: .none, words: "Nothing checks what it does", fix: .check) && awayFacts { $0.check = nil }.refusal(both) == nil, "No check is no hindrance")
        check(awayFacts { $0.check?.on = false }.checking.spoken == "npm test is off for this project", "Nor one that is off")

        let first = "The chat starts again with these limits first; the conversation stays."
        check(awayFacts().begins(both) == first && awayFacts { $0.kept = true; $0.blocked = true }.begins(both) == nil && awayFacts().begins(none) == nil, "A start is said only where there is one")
        check(awayFacts { $0.doing = .works }.begins(both) == "This turn goes on as it is. Once it ends, or first asks, the chat starts again with these limits.", "Of a turn that runs, when they count")
        check(awayFacts { $0.doing = .works }.begins(asks) == "This turn goes on as it is. Once it ends, the chat starts again with these limits.", "One that is to ask is not stopped at a card")
        check(awayFacts { $0.doing = .works; $0.agents = true }.begins(both)?.contains("Once it and its agents have ended, or first asks,") == true, "Its agents end first")
    }

    // MARK: The line

    static func awayRecord(_ end: AwayEnd?, _ change: (inout AwayRecord) -> Void = { _ in }) -> AwayRecord {
        var record = AwayRecord(folder: "/work/coffee-store", harness: "claude", session: "away-1", since: laterDate(21, 22, 41), until: laterDate(22, 6, 41), before: "ask", limits: AwayLimits(unasked: true, blocked: true), seen: laterDate(22, 2, 14))
        record.end = end
        record.ended = end == nil ? nil : laterDate(22, 2, 14)
        record.lasted = laterDate(22, 2, 14).timeIntervalSince(laterDate(21, 22, 41))
        change(&record)
        return record
    }

    private static func awayLines() {
        func line(_ end: AwayEnd, _ change: (inout AwayRecord) -> Void = { _ in }) -> String { AwayWords.line(awayRecord(end, change), laterClock) ?? "-" }
        let start = "On its own from 22:41 to 02:14."
        check(line(.done(.passed("npm test"))) == start + " Done, and npm test passed." && line(.done(.none)) == start + " Done, not checked.", "The line of one that is done: \(line(.done(.none)))")
        check(line(.done(.testsChanged("npm test"))) == start + " npm test passed, but tests changed." && line(.done(.failing("npm test", tries: 3))) == start + " npm test still fails after 3 tries.", "with what its check says")
        check(line(.asks(because: nil)) == start + " Then it had to ask you." && line(.asks(because: "vite runs outside its folder")) == start + " Then it had to ask, as vite runs outside its folder.", "of one that asks")
        check(line(.hour) == start + " Stopped at the hour you set." && line(.time(minutes: 480)) == start + " Stopped after the 8 h you set.", "of the hour")
        check(line(.circles("the same failing command 5 times")) == start + " Stopped: the same failing command 5 times.", "of circles")
        check(line(.engine("oMLX", minutes: 30)) == start + " Stopped: oMLX did not answer for 30 min." && line(.engineAgain("oMLX", times: 4)) == start + " Stopped: oMLX went away 4 times.", "of the engine")
        check(line(.mac(.unplugged(laterDate(21, 23, 52)))) == start + " Stopped: the Mac was unplugged at 23:52.", "of the charger: \(line(.mac(.unplugged(laterDate(21, 23, 52)))))")
        check(line(.ended("Claude Code")) == start + " Claude Code ended by itself." && line(.unkept("coffee-store")) == start + " It did not go on: it could not be kept to coffee-store.", "of the harness and the fence")
        check(line(.person) == start, "Of one whose person came back only the time")
        check(line(.closed) == start + " Then Shellstar was closed." && line(.closed) { $0.question = "Drop the table orders_old?" } == start + " Then Shellstar was closed. It had asked: “Drop the table orders_old?”", "After a quit it says what was asked")
        check(line(.closed) { $0.lasted = 5 } == "On its own from 22:41. Then Shellstar was closed.", "also in the first minute, where nobody knows how long it was")
        let nap = LaterResult.Sleep(from: laterDate(21, 23, 10), to: laterDate(22, 0, 20))
        check(line(.done(.none)) { $0.slept = [nap] } == start + " The Mac slept from 23:10 to 00:20. Done, not checked.", "Sleep in the middle is said")
        check(line(.slept(laterDate(22, 7, 2))) { $0.slept = [LaterResult.Sleep(from: laterDate(21, 23, 10), to: laterDate(22, 7, 2))]; $0.ended = laterDate(22, 7, 2) }
              == "On its own from 22:41 to 23:10. Then the Mac slept until 07:02, past the hour you set.", "and sleep over the hour in place of it")
        // What it was told once.
        let circled = AloneTold(slip: .circles, at: laterDate(22, 1, 12)), unrun = AloneTold(slip: .unrun, at: laterDate(22, 1, 30)), cut = AloneTold(slip: .cut, at: laterDate(22, 1, 40), yours: true)
        check(line(.done(.passed("npm test"))) { $0.told = [circled] } == start + " Went in circles at 01:12, was told once, went on. Done, and npm test passed.", "One more try is said before the end: \(line(.done(.none)) { $0.told = [circled] })")
        check(line(.unrun) { $0.told = [unrun] } == start + " Wrote a tool call as text at 01:30, was told once, went on. Stopped: its last tool call was written as text, so it didn’t run."
              && line(.hour) { $0.told = [circled, cut] } == start + " Went in circles at 01:12, was told once, went on. Had its reply cut off at 01:40, read your message, went on. Stopped at the hour you set.", "each of them, and the person's message that went in its place")
        check(AwayWords.line(awayRecord(.person) { $0.lasted = 40 }, laterClock) == nil && AwayWords.line(awayRecord(.done(.none)) { $0.lasted = 40 }, laterClock) == nil, "Less than a minute is not told")
        check(AwayWords.line(awayRecord(.unkept("coffee-store")) { $0.lasted = 5 }, laterClock) == "It did not go on: it could not be kept to coffee-store.", "but what went wrong is")
        check(AwayWords.still(kept: "coffee-store", blocked: true) == "Still kept to coffee-store, internet blocked." && AwayWords.still(kept: nil, blocked: false) == nil, "What is still on is said")
        check(AwayWords.still(kept: "coffee-store", blocked: true, after: .unkept("coffee-store")) == "Still set: kept to coffee-store, internet blocked." && AwayWords.still(kept: nil, blocked: true, after: .online) == "Still set: internet blocked."
              && AwayWords.still(kept: nil, blocked: false, after: .online) == nil && AwayWords.still(kept: "coffee-store", blocked: true, after: .hour) == "Still kept to coffee-store, internet blocked.", "but after a start without a proof only that it is set")
        check(Set(AwayEnd.samples.map(\.sample)) == Set(0 ... AwayEnd.samples.map(\.sample).max()!) && AwayEnd.samples.count == Set(AwayEnd.samples.map(\.sample)).count, "Every end is among the samples")
        for end in AwayEnd.samples { check(end == .person || end.words(laterClock).hasSuffix("."), "Its words are a sentence: \(end)") }

        // To the model.
        check(AwayWords.goOn == "You were stopped only so that you could be started again. Nothing was refused. Go on from where you stopped.\n\nNobody can answer questions. Decide yourself, and say at the end what you assumed.", "The app's own message")
        let servers = EndedServers.told(AwayWords.goOn, [5173], for: "Keep to This Folder")
        check(AwayWords.isOne(AwayWords.goOn) && AwayWords.isOne(servers) && !AwayWords.isOne(AwayWords.told("Go on")) && !AwayWords.isOne("Go on"), "is told from the person's, also with what else the app says")
        let parted = ChatUndo.parted(AwayWords.goOn), told = ChatUndo.parted(AwayWords.told("Add the export"))
        check(parted.text.isEmpty && parted.midway == AwayWords.goOn && ChatMidway.caption(parted.midway?[...] ?? "") == "Shellstar told it to go on", "It stands as the app's own line, and nobody takes it for the person's")
        check(told.text == "Add the export" && told.midway == LaterTask.alone && ChatMidway.caption(LaterTask.alone[...]) == "Told that nobody can answer", "and the line under the person's message apart from it")
        // What went wrong, in lines that are the app's own and never change.
        check(AloneSlip.lines.count == 8 && Set(AloneSlip.lines.values) == Set(AloneSlip.allCases), "Every cause has its line: \(AloneSlip.lines.count)")
        check(AloneSlip.line(StuckFinding(kind: .failing, count: 7, name: "Bash", command: "npm test", subject: "s")) == "The same command failed three times or more with the same error. Try another way. If there is none, stop and say what is missing."
              && AloneSlip.line(StuckFinding(kind: .writing, count: 9, name: "m", subject: "s")) == nil && AloneSlip.line(StuckFinding(kind: .looking, count: 10, name: "m", subject: "s")) == nil, "which says what was seen, and what to do; waiting has none")
        for (line, slip) in AloneSlip.lines {
            let whole = AloneSlip.told(line), midway = ChatMidway.told(whole), said = ChatUndo.parted(midway)
            check(AwayWords.isOne(whole) && AwayWords.isOne(midway) && AloneSlip.of(midway) == slip && ChatMidway.isOne(midway) && said.text.isEmpty && ChatMidway.caption(said.midway?[...] ?? "") == slip.caption(),
                  "It stands as the app's own line in the chat, also within a turn: \(line)")
            check(!AwayWords.isOne("Hello\n\n" + whole) && AloneSlip.of("Hello\n\n" + whole) == nil && !AwayWords.isOne(line + "\nAnd the docs"), "and nobody's words are taken for it")
        }
        check(AloneSlip.circles.caption() == "Shellstar told it that it goes in circles" && ChatComposerKeys.line(ChatQueuedMessage(text: AloneSlip.told(AloneSlip.cutLine))) == "Shellstar tells it that its reply was cut off", "in these words")
        let bar = AwayWords.bar(awayRecord(nil), counts: true, folder: "coffee-store", laterClock), early = AwayWords.bar(awayRecord(nil) { $0.fenced = true; $0.blocked = true }, counts: false, folder: "coffee-store", laterClock)
        check(bar == "Works without you until 06:41. Click when you’re back: it asks again, and the Mac may sleep.", "The bar's help: \(bar)")
        check(early == "Works without you until 06:41. This turn still asks; after it the chat starts again, kept to coffee-store and without the internet. Click to call it off.", "and before the limits count: \(early)")
        for (tool, before, says) in [("claude", "bypass", "it’s in Never Ask again"), ("claude", "auto", "it’s in Auto again"), ("claude", "acceptEdits", "it asks again"), ("claude", "in-folder", "the Mac may sleep then."), ("pi", "bypass", "it’s in Never Ask again"),
                                     ("qwen", "yolo", "it’s in Never Ask again"), ("goose", "auto", "it’s in Never Ask again"), ("vibe", "auto-approve", "it’s in Never Ask again"), ("qwen", "default", "it asks again")] {
            let words = AwayWords.bar(awayRecord(nil) { $0.harness = tool; $0.before = before }, counts: true, folder: "x", laterClock)
            check(words.contains("Click when you’re back: " + says) && words.contains("asks again") == (says == "it asks again"), "\(tool), \(before): \(words)")
        }
    }

    // MARK: When it is over

    static func awaySight(_ doing: LaterSight.Doing = .working, _ change: (inout AwaySight) -> Void = { _ in }) -> AwaySight {
        var sight = AwaySight(LaterSight(doing: doing))
        change(&sight)
        return sight
    }
    private static func awayWatch() {
        let zero = LaterMoment(date: laterDate(21, 22, 41), awake: 0, clock: 0), good = LaterMac(free: 100_000_000_000)
        func watch(_ counts: Bool = true, unasked: Bool = true, hours: Double = 8) -> AwayWatch {
            AwayWatch(until: zero.date + hours * 3_600, limits: AwayLimits(unasked: unasked, blocked: true), kept: true, counts: counts, harness: "Claude Code", engine: "oMLX", folder: "coffee-store", at: zero)
        }
        /// Looks every two seconds, and what comes first that is something.
        func first(_ watch: AwayWatch, _ seconds: TimeInterval, step: TimeInterval = 2, waiting: Int = 0, mac: (TimeInterval) -> LaterMac = { _ in good }, answers: (TimeInterval) -> Bool? = { _ in nil },
                   date: (TimeInterval) -> Date = { zero.date + $0 }, clock: (TimeInterval) -> TimeInterval = { $0 }, _ sight: (TimeInterval) -> AwaySight) -> (step: AwayWatch.Step, at: TimeInterval) {
            var watch = watch, now: TimeInterval = 0
            while now < seconds {
                now += step
                let said = watch.look(sight(now), waiting: waiting, answers: watch.waitsForEngine ? answers(now) : nil, mac: mac(now), at: LaterMoment(date: date(now), awake: now, clock: clock(now)))
                if said != .nothing { return (said, now) }
            }
            return (.nothing, now)
        }
        let rest = LaterSight.Doing.resting(.init(turn: "t"))

        check(first(watch(), 100) { _ in awaySight(rest) } == (.end(.done(.none)), 4), "Done is seen in two looks")
        check(first(watch(), 100, waiting: 1) { _ in awaySight(rest) }.step == .nothing, "and not while something waits")
        check(first(watch(), 100) { _ in awaySight(rest) { $0.agents = true } }.step == .nothing, "nor while an agent works")
        check(first(watch(), 100) { _ in awaySight(.gone) }.step == .end(.person), "A chat that was closed is over")

        // Check 4: a proof that is lost.
        check(first(watch(), 100) { $0 < 10 ? awaySight() : awaySight { $0.sight.proof = .fails } } == (.end(.unkept("coffee-store")), 12), "A fence that no longer holds ends it at the second look")
        check(first(watch(), 100) { at in at == 10 ? awaySight { $0.sight.blocked = false } : awaySight() }.step == .nothing, "One look alone does not")
        check(first(watch(), 100) { _ in awaySight { $0.sight.blocked = false } }.step == .end(.online), "nor does it go on with the internet")
        check(first(watch(false), 100) { _ in awaySight { $0.sight.proof = .fails; $0.sight.blocked = false } }.step == .nothing, "Before the limits count nothing is asked of them")

        // Check 5: what it asks.
        let card = awaySight(.asking)
        check(first(watch(), 36_000) { $0 < 10 ? awaySight() : card } == (.end(.asks(because: nil)), 130), "A question ends it after two minutes: \(first(watch(), 36_000) { $0 < 10 ? awaySight() : card })")
        check(first(watch(), 1_000) { Int($0 / 2) % 40 == 0 ? awaySight() : card }.step == .nothing, "One that was answered in time does not")
        check(first(watch(), 1_000) { _ in awaySight(.asking) { $0.sight.because = "vite runs outside its folder" } }.step == .end(.asks(because: "vite runs outside its folder")), "with the reason, where there is one")
        // Check 6: at the first card.
        let allowed = awaySight(.asking) { $0.allowed = true }
        check(first(watch(false), 100) { $0 < 10 ? awaySight() : allowed } == (.restart, 10), "A turn from before the limits is stopped at its first card that they allow")
        check(first(watch(false), 1_000) { $0 < 400 ? awaySight(.asking) { $0.allowed = true; $0.agents = true } : allowed } == (.restart, 400), "but not while an agent is at work")
        check(first(watch(false), 1_000) { _ in awaySight(.asking) { $0.allowed = true; $0.agents = true; $0.agentAsks = true } }.step == .end(.asks(because: nil)), "A card of an agent's own is a question as any other")
        check(first(watch(false, unasked: false), 1_000) { _ in allowed }.step == .end(.asks(because: nil)) && first(watch(false), 1_000) { _ in card }.step == .end(.asks(because: nil)), "So is each card that nothing allows")
        check(first(watch(), 1_000) { _ in allowed }.step == .end(.asks(because: nil)), "and one that asks although the limits count")

        // Check 7: the hour, by the wall's clock.
        check(first(watch(hours: 1), 7_200) { _ in awaySight() } == (.end(.hour), 3_600), "The hour stops it")
        check(first(watch(hours: 8), 7_200, date: { zero.date + $0 + ($0 >= 600 ? 8 * 3_600 : 0) }) { _ in awaySight() } == (.end(.hour), 600), "also a clock that is put forward to it")
        check(first(watch(hours: 1), 7_200, date: { zero.date + $0 - ($0 >= 600 ? 5 * 3_600 : 0) }) { _ in awaySight() } == (.end(.time(minutes: 60)), 3_600), "and one that is put back makes the night no longer")
        // Check 13: slept over it.
        func asleep(_ hours: Double) -> (TimeInterval) -> TimeInterval { { $0 + ($0 >= 600 ? hours * 3_600 : 0) } }
        let over = first(watch(hours: 1), 7_200, date: { zero.date + asleep(8)($0) }, clock: asleep(8)) { _ in awaySight() }
        check(over == (.end(.slept(zero.date + 600 + 8 * 3_600)), 600), "A Mac that slept over the hour wakes to the end, and nothing is sent: \(over)")
        check(first(watch(hours: 3), 3_600, date: { zero.date + asleep(1)($0) }, clock: asleep(1)) { $0 < 3_000 ? awaySight() : awaySight(rest) }.step == .end(.done(.none)), "One that woke before it goes on")

        // Battery, heat, space.
        func battery(_ from: TimeInterval) -> (TimeInterval) -> LaterMac { { LaterMac(onBattery: $0 >= 10, charge: 60 - Int(max(0, $0 - from) / 60), free: good.free) } }
        let flat = first(watch(), 7_200, mac: battery(10)) { _ in awaySight() }
        check(flat.step == .end(.mac(.unplugged(zero.date + 10))) && flat.at > 660 && flat.at < 680, "On battery it stops below 50%, with the time it was unplugged: \(flat)")
        check(first(watch(), 100, mac: { LaterMac(hot: $0 > 20, free: good.free) }) { _ in awaySight() }.step == .end(.mac(.hot(zero.date + 22))) && first(watch(), 100, mac: { _ in LaterMac(free: 1) }) { _ in awaySight() }.step == .end(.mac(.full(zero.date + 2))), "and hot or full")
        check(first(watch(), 100, mac: { _ in LaterMac(onBattery: true, free: good.free) }) { _ in awaySight() }.step == .end(.mac(.unplugged(nil))), "A charge that macOS does not say is no reason to go on")

        let stuck = StuckFinding(kind: .failing, count: 5, name: "Bash", command: "npm test", subject: "s")
        // One more try: each cause once, and two in all.
        let circled = AloneSlip.line(stuck)!
        /// Every step until the end, with what it has been told by then.
        func steps(_ seconds: TimeInterval = 100, waiting: Int = 0, reads: Bool = true, _ sight: (TimeInterval, Set<AloneSlip>) -> AwaySight) -> (steps: [AwayWatch.Step], told: [AloneTold]) {
            var watch = watch(), all: [AwayWatch.Step] = [], told: Set<AloneSlip> = [], now: TimeInterval = 0
            while now < seconds {
                now += 2
                var seen = sight(now, told)
                seen.sight.told = told
                let step = watch.look(seen, waiting: waiting, answers: nil, mac: good, at: LaterMoment(date: zero.date + now, awake: now, clock: now))
                if step != .nothing { all.append(step) }
                if case .tell(let line) = step, reads, let slip = AloneSlip.of(line) { told.insert(slip) }
                if case .end = step { break }
            }
            return (all, watch.tries.told)
        }
        let goes = steps { _, _ in awaySight { $0.sight.stuck = stuck } }
        check(goes.steps == [.tell(circled), .end(.circles(LaterWatch.words(stuck)))] && goes.told == [AloneTold(slip: .circles, at: zero.date + 2)], "Circles are told of once, and end it when they come again: \(goes)")
        let once = steps { at, told in at < 10 || !told.isEmpty ? awaySight(at < 60 ? .working : rest) : awaySight { $0.sight.stuck = stuck } }
        check(once.steps == [.tell(circled), .end(.done(.none))] && once.told.map(\.slip) == [.circles], "One that goes on after it comes to its own end: \(once)")
        let deaf = steps(reads: false) { _, _ in awaySight { $0.sight.stuck = stuck } }
        check(deaf.steps == [.tell(circled), .end(.circles(LaterWatch.words(stuck)))] && deaf.told.isEmpty, "One that never read it isn't said to have been told: \(deaf)")
        let early = steps(reads: false) { at, _ in at < 10 ? awaySight { $0.sight.stuck = at == 4 ? stuck : nil } : at < 20 ? awaySight(rest) { $0.agents = true } : awaySight { $0.sight.stuck = stuck } }
        check(early.steps.prefix(2) == [.tell(circled), .tell(circled)], "and is told in a later turn, where its own ended before it could read it: \(early)")
        let asks = steps(400) { _, _ in awaySight(.asking) { $0.sight.stuck = stuck } }
        check(asks.steps == [.end(.asks(because: nil))], "Nothing is said to one that asks: its question waits, and ends it: \(asks)")
        let text = LaterSight.Doing.resting(.init(turn: "t", unrun: true)), cut = LaterSight.Doing.resting(.init(turn: "t", stop: .maxTokens))
        check(steps { _, _ in awaySight(text) }.steps == [.tell(AloneSlip.unrunLine), .end(.unrun)], "A call that stands in the reply as text is no work done: it is told, and not done the second time either")
        check(steps { _, _ in awaySight(cut) { $0.problem = "p" } }.steps == [.tell(AloneSlip.cutLine), .end(.error("p"))], "So is a reply that was cut off")
        let mixed = steps { _, told in told.contains(.unrun) ? awaySight(cut) { $0.problem = "p" } : told.contains(.circles) ? awaySight(text) : awaySight { $0.sight.stuck = stuck } }
        check(mixed.steps == [.tell(circled), .tell(AloneSlip.unrunLine), .end(.error("p"))] && mixed.told.map(\.slip) == [.circles, .unrun], "Two tries in all, whatever the third cause is: \(mixed)")
        let theirs = steps(reads: false) { at, _ in awaySight(cut) { $0.problem = "p"; $0.waits = at < 6 } }
        check(theirs.steps == [.tell(AloneSlip.cutLine), .end(.error("p"))] && theirs.told == [AloneTold(slip: .cut, at: zero.date + 4, yours: true)], "A message of the person's that waited is the try: \(theirs)")
        check(steps { _, _ in awaySight(text) { $0.sight.followed = true } }.steps == [.end(.unrun)], "also where the queue had gone by itself after such a turn")
        check(steps { at, _ in at < 96 ? awaySight() : awaySight(text) { $0.agents = true } }.steps.isEmpty && steps(waiting: 1) { _, _ in awaySight(text) }.steps.isEmpty, "While an agent works or something waits it isn't over, and nothing is said")
        check(first(watch(), 100) { _ in awaySight { $0.sight.stuck = StuckFinding(kind: .writing, count: 40, name: "Qwen4-35B", subject: "s") } }.step == .nothing, "One long reply does not")

        // Check 12: the engine.
        func ended(_ lost: Bool, _ problem: String? = nil) -> AwaySight { awaySight(.resting(.init(turn: "t", stop: .error("x")))) { $0.lost = lost; $0.problem = problem } }
        check(first(watch(), 7_200, answers: { $0 >= 360 }) { _ in ended(true) } == (.resend, 360), "An engine that is back after 6 minutes has the work go on")
        check(first(watch(), 7_200, answers: { _ in false }) { _ in ended(true) } == (.end(.engine("oMLX", minutes: 30)), 1_802), "One that is gone for 30 minutes ends it")
        // One that is tried again by the harness itself, in the middle of its turn, as Codex does for hours.
        let tries = awaySight { $0.retries = true }
        check(first(watch(), 7_200, answers: { _ in false }) { _ in tries } == (.end(.engine("oMLX", minutes: 30)), 1_802) && AwayEnd.engine("oMLX", minutes: 30).stops, "A harness that tries by itself has the same 30 minutes, and is stopped then")
        check(first(watch(hours: 1), 7_200, answers: { $0 >= 600 }) { _ in tries }.step == .end(.hour), "but not while the engine answers")
        check(first(watch(), 7_200, answers: { _ in false }) { $0 < 1_200 ? tries : ended(true) } == (.end(.engine("oMLX", minutes: 30)), 1_802), "nor longer when its turn ends in between")
        check(first(watch(hours: 1), 7_200, answers: { _ in false }) { Int($0) % 1_200 < 1_000 ? tries : awaySight() }.step == .end(.hour), "It counts anew once the harness has got on")
        var again = watch(), steps: [AwayWatch.Step] = [], now: TimeInterval = 0
        for _ in 0 ..< 200 {
            now += 2
            let step = again.look(ended(true), waiting: 0, answers: again.waitsForEngine ? true : nil, mac: good, at: LaterMoment(date: zero.date + now, awake: now, clock: now))
            if step != .nothing { steps.append(step) }
            if case .end = step { break }
        }
        check(steps == [.resend, .resend, .resend, .end(.engineAgain("oMLX", times: 4))], "It comes back three times, and the fourth is the end: \(steps)")
        check(first(watch(), 7_200, answers: { _ in true }) { _ in ended(false, "The prompt is too long for this Mac's memory") } == (.end(.error("The prompt is too long for this Mac's memory")), 4), "No other error is tried again")
        check(first(watch(), 100, answers: { _ in true }) { _ in awaySight(.resting(.init(turn: "t", stop: .refusal))) { $0.problem = "p" } }.step == .end(.error("p")), "nor a refusal")
        check(first(watch(), 100) { _ in awaySight(.resting(.init(turn: "none", stop: .error("gone")))) { $0.over = true } }.step == .end(.ended("Claude Code")), "A harness that went is not started again")
        check(first(watch(), 1_000) { _ in awaySight(.resting(.init())) } == (.end(.unsent("its turn did not begin")), 300), "A message that begins no turn ends it")
        check(first(watch(), 1_000) { _ in awaySight { $0.sight.proof = .nothing } }.step == .end(.ended("Claude Code")), "So does a program that is not there for five minutes")
        check(first(watch(), 100) { _ in awaySight(.resting(.init(turn: "t", stop: .cancelled))) }.step == .end(.person), "Whoever stopped its turn is there")
        // The order: what can do harm comes first.
        check(first(watch(hours: 1), 7_200) { $0 < 3_598 ? awaySight() : awaySight { $0.sight.proof = .fails } }.step == .end(.unkept("coffee-store")), "A lost fence at the hour is said as that")
        let npm = CheckRun(ProjectCheck(command: "npm test"), state: .passed, began: zero.date + 60), old = CheckRun(ProjectCheck(command: "npm test"), state: .passed, began: zero.date - 60)
        check(AwayCheck.of(.init(turn: "t", check: npm), since: zero.date) == .passed("npm test") && AwayCheck.of(.init(turn: "t", check: old), since: zero.date) == .none, "Only a check of this time says anything of it")
    }

    // MARK: Written down

    private static func awayFile(_ root: URL) throws {
        let file = root.appendingPathComponent(AwayFile.name)
        check(AwayFile.read(file).isEmpty, "Without a file there is nothing")
        let on = awayRecord(nil) { $0.question = "Drop the table?"; $0.fenced = true }, done = awayRecord(.done(.passed("npm test"))) { $0.session = "away-2" }
        try AwayFile.write([on, done], to: file)
        let mode = (try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue
        check(mode == 0o600 && AwayFile.read(file) == [on, done], "It is read as it was written, by the person's own account alone: \(mode.map { String($0, radix: 8) } ?? "-")")
        let back = AwayFile.read(file)[0].recovered()
        check(back.end == .closed && back.ended == on.seen && AwayFile.read(file)[1].recovered() == done, "What was on as the app went is over, as far as it was seen")
        check(AwayWords.line(back, laterClock) == "On its own from 22:41 to 02:14. Then Shellstar was closed. It had asked: “Drop the table?”", "and its line says so")
        for end in AwayEnd.samples {
            let record = awayRecord(end)
            try AwayFile.write([record], to: file)
            check(AwayFile.read(file) == [record], "Every end is read again: \(end)")
        }
        try Data(#"{"records":[{"nonsense":1},"#.utf8).write(to: file)
        check(AwayFile.read(file).isEmpty, "Half a file is none")
        let aside = root.appendingPathComponent("away-unread.json")
        check((try? String(contentsOf: aside, encoding: .utf8))?.hasPrefix(#"{"records":[{"nonsense""#) == true && !fm.fileExists(atPath: file.path), "and is put aside, so that the next one isn't written over it")
        try AwayFile.write([awayRecord(nil) { $0.folder = "relative" }, done], to: file)
        check(AwayFile.read(file) == [done], "An entry that makes no sense costs no other")
    }

    // MARK: Nights

    private static func awayNights() async {
        // Check 6, in its order.
        let night = AwayStage(); night.owed = true; night.runs = true
        night.script = [(.working, 60, { _ in }), (.asking, 3_600, { $0.allowed = true })]
        night.after = [(.working, 600, { _ in }), (.resting(.init(turn: "u")), 1e9, { _ in })]
        await night.night()
        check(night.log == ["save", "hold", "cut", "limit", "say goOn", "mode", "let go", "over"], "A turn from before is stopped at its card, started again, proved, and told to go on: \(night.log)")
        check(night.runner.record.end == .done(.none) && night.ends.count == 1, "and it comes to its end")

        // A turn that ends before it asks: what waits goes with the limits, by the way every message takes.
        let queue = AwayStage(); queue.owed = true; queue.runs = true
        queue.script = [(.working, 60, { _ in }), (.resting(.init(turn: "t")), 1e9, { _ in })]
        await queue.night()
        check(queue.runner.record.end == .done(.none) && !queue.log.contains("limit"), "With nothing left to do there is no start at all: \(queue.log)")

        // One more try: into the turn that goes in circles, and as a message after one whose last call was text.
        let stuck = StuckFinding(kind: .failing, count: 5, name: "Bash", command: "npm test", subject: "s")
        let parts: [(AwayStage.Part, String)] = [((.working, 1e9, { $0.sight.stuck = stuck }), AloneSlip.line(stuck)!), ((.resting(.init(turn: "t", unrun: true)), 1e9, { _ in }), AloneSlip.unrunLine),
                                                 ((.resting(.init(turn: "t", stop: .maxTokens)), 1e9, { $0.problem = "p" }), AloneSlip.cutLine)]
        for (part, line) in parts {
            let told = AwayStage(); told.runs = true
            told.script = [(.working, 60, { _ in }), part]
            await told.night()
            let slip = AloneSlip.of(line)!, record = told.runner.record
            check(told.log.filter { $0.hasPrefix("say") } == ["say \(AwayWord.tell(line))"] && record.end == .done(.none), "\(slip): one line goes, and the work goes on to its end: \(told.log)")
            check(record.told?.map(\.slip) == [slip] && told.saved.last?.told == record.told && told.saved.contains { $0.end == nil && $0.told != nil }, "\(slip): it is written down, for a crash too: \(String(describing: record.told))")
        }
        // Its message doesn't go: the night ends there.
        let mute = AwayStage(); mute.runs = true; mute.refusesWords = true
        mute.script = [(.resting(.init(turn: "t", unrun: true)), 1e9, { _ in })]
        await mute.night()
        check(mute.runner.record.end == .unsent("its message did not go") && mute.runner.record.told == nil, "One whose line can't go ends, and wasn't told: \(String(describing: mute.runner.record.end))")

        // The engine.
        let away = AwayStage(); away.runs = true
        away.script = [(.working, 60, { _ in }), (.resting(.init(turn: "t", stop: .error("x"))), 1e9, { $0.lost = true })]
        away.answers = { $0 > 420 }
        away.after = [(.working, 60, { _ in }), (.resting(.init(turn: "u")), 1e9, { _ in })]
        await away.night()
        check(away.log.filter { $0.hasPrefix("say") } == ["say again"] && away.runner.record.end == .done(.none), "An engine that came back gets one message: \(away.log)")
        check(away.waited == away.start + 60 + AwayWatch.enginePatience && away.runner.engineUntil == nil, "Its card says until when it waits: \(String(describing: away.waited))")
        check(away.asked > 20 && away.asked < 45, "It was asked every ten seconds: \(away.asked)")
    }

    // Check 8: every end puts everything back.
    private static func awayEnds() async {
        typealias Script = [(LaterSight.Doing, TimeInterval, (inout AwaySight) -> Void)]
        let table: [(AwayEnd, Script, (AwayStage) -> Void)] = [
            (.done(.none), [(.resting(.init(turn: "t")), 1e9, { _ in })], { _ in }),
            (.asks(because: nil), [(.asking, 1e9, { _ in })], { _ in }),
            (.hour, [(.working, 1e9, { _ in })], { _ in }),
            (.time(minutes: 480), [(.working, 1e9, { _ in })], { stage in stage.at(60) { stage.date -= 6 * 3_600 } }),
            (.slept(Date()), [(.working, 1e9, { _ in })], { stage in stage.at(60) { stage.sleep(9 * 3_600) } }),
            (.circles("the same failing command 5 times"), [(.working, 1e9, { $0.sight.stuck = StuckFinding(kind: .failing, count: 5, name: "Bash", command: "npm test", subject: "s") })], { _ in }),
            (.engine("oMLX", minutes: 30), [(.resting(.init(turn: "t", stop: .error("x"))), 1e9, { $0.lost = true })], { $0.answers = { _ in false } }),
            (.engineAgain("oMLX", times: 4), [(.resting(.init(turn: "t", stop: .error("x"))), 1e9, { $0.lost = true })], { _ in }),
            (.error("p"), [(.resting(.init(turn: "t", stop: .error("x"))), 1e9, { $0.problem = "p" })], { _ in }),
            (.unrun, [(.resting(.init(turn: "t", unrun: true)), 1e9, { _ in })], { _ in }),
            (.ended("Claude Code"), [(.resting(.init(turn: "t", stop: .error("x"))), 1e9, { $0.over = true })], { _ in }),
            (.mac(.hot(Date())), [(.working, 1e9, { _ in })], { stage in stage.at(60) { stage.mac.hot = true } }),
            (.unkept("coffee-store"), [(.working, 10, { _ in }), (.working, 1e9, { $0.sight.proof = .fails })], { _ in }),
            (.online, [(.working, 10, { _ in }), (.working, 1e9, { $0.sight.blocked = false })], { _ in }),
            (.unsent(""), [(.resting(.init()), 1e9, { _ in })], { _ in }),
            (.person, [(.working, 1e9, { _ in })], { stage in stage.at(60) { stage.runner.back() } }),
            (.closed, [(.working, 1e9, { _ in })], { stage in stage.at(60) { stage.runner.close() } }),
        ]
        var met = Set<Int>()
        for (end, script, change) in table {
            let stage = AwayStage(); stage.runs = true
            stage.script = script.map { ($0.0, $0.1, $0.2) }
            stage.after = stage.script
            change(stage)
            await stage.night()
            let record = stage.runner.record
            met.insert(end.sample)
            check(record.end?.sample == end.sample, "The night ends with \(end): \(String(describing: record.end))")
            check(stage.awake == [true, false], "\(end): the Mac was held once, and is let go: \(stage.awake)")
            if end == .closed { check(stage.saved.last?.end == .closed && stage.ends.isEmpty, "A quit is written down, and says nothing"); continue }
            check(stage.log.contains("mode") && stage.log.firstIndex(of: "mode")! < stage.log.firstIndex(of: "let go")!, "\(end): the mode is the one from before, first of all: \(stage.log)")
            check(stage.ends.count == 1 && stage.saved.last?.end?.sample == end.sample, "\(end): it is told once, and written down")
            check(stage.log.contains("halt") == end.stops && stage.log.contains("quit") == end.quits && stage.log.contains("keep") == end.keeps, "\(end): its turn, its program and what waits: \(stage.log)")
        }
        // What only the check can say comes with a run, and a card's reason with a program outside.
        met.formUnion([0, 1, 2, 3, 6])
        check(met == Set(AwayEnd.samples.map(\.sample)), "No end is left out: \(Set(AwayEnd.samples.map(\.sample)).subtracting(met))")
    }

    private static func awayBegins() async {
        func begin(_ change: (AwayStage) -> Void) async -> (AwayStage, Bool) {
            let stage = AwayStage()
            change(stage)
            var began: Bool?
            Task { began = await stage.runner.begin() }
            await stage.until { began != nil || stage.runner.trouble == .slow }
            return (stage, began == true)
        }
        // Check 3: no proof, no message.
        let (open, went) = await begin { $0.owed = true; $0.proof = { _ in .fails } }
        check(!went && !open.log.contains { $0.hasPrefix("say") } && open.runner.trouble == .end(.unkept("coffee-store")) && open.log.contains("mode") && open.awake == [true, false], "A fence that does not hold: nothing is sent, and the chat is in its mode: \(open.log)")
        check(open.runner.trouble?.words("coffee-store") == "It could not be kept to coffee-store, so nothing was sent.", "The sheet says so")
        // A program that doesn't start for another reason is no word against the fence.
        let (refused, _) = await begin { $0.owed = true; $0.dead = false }
        check(refused.runner.trouble == .end(.unkept("coffee-store")), "A start that its fence refuses: \(String(describing: refused.runner.trouble))")
        let (broken, _) = await begin { $0.owed = true; $0.dead = true }
        check(broken.runner.trouble == .end(.unsent("Claude Code did not start")) && broken.runner.trouble?.words("coffee-store").contains("Claude Code did not start") == true && !broken.log.contains { $0.hasPrefix("say") }, "One that fails for another reason: \(broken.runner.trouble?.words("coffee-store") ?? "-")")
        let (never, waited) = await begin { $0.owed = true; $0.proof = { _ in .nothing } }
        check(!waited && !never.log.contains { $0.hasPrefix("say") } && never.time >= 60 && never.runner.on, "One that says nothing for a minute: the sheet asks whether to wait: \(never.log), \(never.time)")
        never.proof = { _ in .holds }
        await never.until { never.log.contains("say begin") }
        check(never.runner.on, "and once it holds the message goes")
        never.runner.back()
        await never.until { !never.runner.on }
        let (slow, _) = await begin { $0.owed = true; $0.proof = { _ in .nothing } }
        slow.runner.back()
        await slow.until { !slow.runner.on }
        await slow.pump()
        check(!slow.log.contains { $0.hasPrefix("say") } && slow.log.last == "over" || slow.log.contains("let go"), "Cancel sends nothing: \(slow.log)")
        let (dry, wrote) = await begin { $0.unwritable = true }
        check(!wrote && dry.log == ["save"] && dry.runner.trouble == .unsaved, "What can't be written down is not begun: \(dry.log)")
        let (tired, held) = await begin { $0.refuses = true }
        check(!held && !tired.log.contains { $0.hasPrefix("say") } && tired.runner.trouble == .sleepy, "nor without the Mac awake: \(tired.log)")
        let (bad, limited) = await begin { $0.owed = true; $0.fault = .online }
        check(!limited && bad.runner.trouble == .end(.online) && !bad.log.contains { $0.hasPrefix("say") }, "nor where the internet can't be blocked")
        // A chat that is kept already: only the mode changes, and it counts at once.
        let (kept, started) = await begin { _ in }
        check(started && kept.log == ["save", "hold", "unask", "say begin"] && kept.runner.counts, "One that is kept already is not started again: \(kept.log)")
        // Check 16: it isn't behind the others on the engine.
        kept.runner.back()
        await kept.until { !kept.runner.on }

        // The gate that every message goes through.
        let gate = AwayStage(); gate.owed = true; gate.runs = true
        gate.script = [(.working, 1e9, { _ in })]
        check(await gate.runner.begin(), "A turn that runs goes on")
        await gate.runner.beforeStart()
        gate.proof = { _ in .fails }
        let said = await gate.runner.beforeMessage()
        check(gate.log.contains("limit") && said == "It could not be kept to coffee-store, so nothing was sent.", "The next message waits for the limits and their proof: \(gate.log), \(said ?? "-")")
        await gate.until { !gate.runner.on }
        check(gate.runner.record.end == .unkept("coffee-store"), "and the night ends there")
        // The hour has come, and nobody has looked yet: a turn's end or the Mac's waking has the queue go just then.
        for slept in [false, true] {
            let late = AwayStage(); late.runs = true; late.owed = true
            late.script = [(.working, 1e9, { _ in })]
            guard await late.runner.begin() else { check(false, "A turn that runs goes on"); continue }
            if slept { late.sleep(9 * 3_600) } else { late.date = late.runner.record.until + 1 }
            await late.runner.beforeStart()
            let said = await late.runner.beforeMessage()
            check(said == "The hour you set has passed, so nothing was sent." && !late.log.contains("limit"), "After the hour nothing goes and nothing starts, whatever is proved: \(said ?? "-"), \(late.log)")
            await late.until { !late.runner.on }
            check(late.runner.record.end?.sample == (slept ? AwayEnd.slept(Date()) : .hour).sample, "and it ends as it should: \(String(describing: late.runner.record.end))")
        }
        // A start that comes to no end, in the middle of a turn, after an engine that came back, and for the queue's next message.
        for part in ["card", "engine", "queue"] {
            let hung = AwayStage(); hung.runs = true; hung.owed = part == "card"
            hung.script = switch part {
            case "card": [(.asking, 1e9, { $0.allowed = true })]
            case "engine": [(.resting(.init(turn: "t", stop: .error("x"))), 1e9, { $0.lost = true })]
            default: [(.working, 1e9, { _ in })]
            }
            hung.after = hung.script
            guard await hung.runner.begin() else { check(false, "A turn that runs goes on"); continue }
            hung.stuck = true
            if part == "queue" { hung.starting = true }
            await hung.until { !hung.runner.on || hung.time > 1_000 }
            await hung.pump()
            check(hung.runner.record.end == .unsent("Claude Code had not started after 2 min") && hung.time < 160, "\(part): a start that hangs ends it after two minutes: \(String(describing: hung.runner.record.end)), \(hung.time) s")
            check(hung.log.contains("quit") && hung.awake.last == false, "\(part): its program is ended, so that nothing goes later, and the Mac is let go: \(hung.log)")
            if hung.runner.on { hung.runner.back(); hung.starting = false; await hung.until { !hung.runner.on } }
        }
        let left = AwayStage(); left.owed = true; left.proof = { _ in .nothing }
        var sheet: Bool?
        Task { sheet = await left.runner.begin() }
        await left.until { sheet != nil || left.time > 1_000 }
        check(sheet == false && left.runner.trouble == .end(.unsent("Claude Code had not started after 2 min")) && left.awake == [true, false], "Nor is the Mac held for a sheet that nobody looks at: \(String(describing: left.runner.trouble)), \(left.awake)")
        if sheet == nil { left.runner.back() }
        // A program of which macOS says neither that it is kept nor that it isn't: for two minutes, and not past the hour.
        for (left, end, words) in [(3_600.0, AwayEnd.unkept("coffee-store"), "It could not be kept to coffee-store, so nothing was sent."), (60, .hour, nil as String?)] {
            let mute = AwayStage(); mute.runs = true
            mute.script = [(.working, 1e9, { _ in })]
            guard await mute.runner.begin() else { check(false, "A turn that runs goes on"); continue }
            mute.date = mute.runner.record.until - left
            mute.proof = { _ in .nothing }
            var said: String??
            let from = mute.time
            Task { said = await mute.runner.beforeMessage() }
            await mute.until { said != nil && !mute.runner.on }
            check(mute.runner.record.end == end && mute.time - from <= 126 && (words == nil || said! == words) && said! != nil, "Without a proof nothing goes, \(Int(left)) s before the hour: \(String(describing: mute.runner.record.end)) after \(mute.time - from) s, \((said ?? nil) ?? "-")")
        }
    }
}

/// A chat, a Mac and a clock for a night in a moment. The clock moves only while the runner waits, by as much as it waits.
@MainActor final class AwayStage: AwayChat {
    typealias Part = (doing: LaterSight.Doing, seconds: TimeInterval, change: (inout AwaySight) -> Void)
    /// What the chat does, and after something was said to it.
    var script: [Part] = [(.working, 600, { _ in }), (.resting(.init(turn: "t")), 1e9, { _ in })]
    var after: [Part] = [(.working, 600, { _ in }), (.resting(.init(turn: "u")), 1e9, { _ in })]
    /// Until when it first said that it waits for the engine.
    private(set) var waited: Date?
    var owed = false, runs = false, unwritable = false, refuses = false, refusesWords = false
    /// What the model has been told went wrong.
    private var told: Set<AloneSlip> = []
    var proof: (TimeInterval) -> LaterProof = { _ in .holds }
    var answers: (TimeInterval) -> Bool = { _ in true }
    var fault: AwayEnd?
    /// Its program is gone as soon as it is started: by its fence (false), or for another reason.
    var dead: Bool?
    var mac = LaterMac(free: 100_000_000_000)

    let start = Tests.laterDate(21, 22, 41)
    lazy var date = start
    private(set) var time: TimeInterval = 0
    private var clock: TimeInterval = 0, began: TimeInterval = 0, spoke = false
    private var due: [(at: TimeInterval, act: @MainActor () -> Void)] = []
    private(set) var log: [String] = [], awake: [Bool] = [], saved: [AwayRecord] = [], ends: [AwayRecord] = [], asked = 0

    private var made: AwayRunner?
    var runner: AwayRunner {
        if let made { return made }
        let record = AwayRecord(folder: "/work/coffee-store", harness: "claude", session: "away-1", since: start, until: start + 8 * 3_600, before: "ask", limits: AwayLimits(unasked: true, blocked: true), seen: start)
        let runner = AwayRunner(record, chat: self, harness: "Claude Code", engine: "oMLX", kept: true, port: .init(
            answers: { self.asked += 1; self.waited = self.waited ?? self.runner.engineUntil; return self.answers(self.time) }, mac: { self.mac },
            save: { if self.log.last != "save" && self.saved.isEmpty { self.log.append("save") }; if self.unwritable { throw CocoaError(.fileWriteOutOfSpace) }; self.saved.append($0) },
            hold: { on in
                self.log.append(on ? "hold" : "let go")
                self.awake.append(on)
                return on && !self.refuses
            },
            over: { record, _ in self.log.append("over"); self.ends.append(record) },
            moment: { LaterMoment(date: self.date, awake: self.time, clock: self.clock) },
            pause: { pause in
                let seconds = pause / .seconds(1)
                self.date += seconds; self.time += seconds; self.clock += seconds
                for (index, one) in self.due.enumerated().reversed() where one.at <= self.time { self.due.remove(at: index); one.act() }
                for _ in 0 ..< 12 { await Task.yield() }
            }))
        made = runner
        return runner
    }

    func at(_ seconds: TimeInterval, _ act: @escaping @MainActor () -> Void) { due.append((seconds, act)) }
    func sleep(_ seconds: TimeInterval) { date += seconds; clock += seconds }
    func pump() async { for _ in 0 ..< 200 { await Task.yield() } }
    func until(_ done: () -> Bool) async {
        while !done() {
            await Task.yield()
            guard time < 3 * 86_400 else { fatalError("FAILED: Go On Without Me: a night that does not end, after \(time) s: \(log)") }
        }
    }
    func night() async {
        guard await runner.begin() else { return }
        await until { !runner.on && (runner.record.end == .closed || !ends.isEmpty) }
        await pump()
    }

    let session: String? = "away-1"
    var turns = 1
    var waiting = 0
    var owes: Bool { owed }
    /// Its program doesn't get past its start, and what waits for that comes back only once it is ended.
    var starting = false, stuck = false
    func sight(after turns: Int?) -> AwaySight {
        if let dead, !owed {
            var gone = AwaySight(LaterSight(doing: .resting(.init(turn: "none", stop: .error("x"))), proof: .nothing), over: true)
            gone.failed = dead
            return gone
        }
        guard runs || spoke else { return AwaySight(LaterSight(doing: .resting(.init()), proof: proof(time))) }
        var left = time - began, now: Part?
        for part in spoke ? after : script { now = part; if left < part.seconds { break }; left -= part.seconds }
        var sight = AwaySight(LaterSight(doing: now?.doing ?? .working, proof: proof(time)))
        sight.sight.told = told
        now?.change(&sight)
        return sight
    }
    func cut() async { log.append("cut") }
    func limit() async -> AwayEnd? { log.append("limit"); owed = false; return fault }
    func unask() async { log.append("unask") }
    func say(_ word: AwayWord) async -> Bool {
        log.append("say \(word)")
        if stuck {
            starting = true
            while starting { await Task.yield() }
            return false
        }
        if refusesWords { return false }
        if case .tell(let line) = word, let slip = AloneSlip.of(line) { told.insert(slip) }
        (began, spoke) = (time, true)
        return true
    }
    func halt() async { log.append("halt") }
    func keepQueue() { log.append("keep") }
    func letGo() {}
    func quit() async { log.append("quit"); starting = false }
    func backToMode() { log.append("mode") }
}
