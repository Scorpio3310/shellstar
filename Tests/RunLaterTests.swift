import Foundation

/// Run Later: what a task needs, when it is over, when the list stops, what it says in the morning, and whole nights with
/// stand-ins for the app, its chats and the Mac. SHELLSTAR_TEST_ONLY=runlater runs these alone.
///
/// The nights run on a clock of their own that only their own waiting moves, so that eight hours take a moment and no
/// check depends on how busy this Mac is. Only the worktrees are real, in throwaway repositories.
extension Tests {
    static func runLater(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("run-later")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        laterWords()
        laterNeeds()
        laterResults()
        laterWatch()
        laterMac()
        laterStarts()
        try laterFile(root)
        try await laterNight(root)
        await laterProofs()
        await laterEnds()
        await laterStops()
        await laterQuits()
        await laterList()
        await laterClockAndSleep()
        try await laterGround(root)
        try await laterTrust(root)
        try await laterWindow(root.appendingPathComponent("window"))
    }

    // MARK: Words

    static let laterCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Ljubljana")!
        return calendar
    }()
    /// The app follows this Mac's own clock, which may say 2:10 or 2:10 AM. The checks have one that is always the same.
    static let laterClock = LaterClock(calendar: laterCalendar, locale: Locale(identifier: "en_GB"))
    static func laterDate(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12) -> Date {
        laterCalendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }
    static func laterTask(_ message: String = "Fix the expired code test", _ folder: String = "/work/coffee-store", harness: String = "claude") -> LaterTask {
        LaterTask(folder: folder, message: message, harness: harness, model: "Qwen4-35B", engine: "omlx", engineName: "oMLX", added: laterDate(21, 20))
    }

    private static func laterWords() {
        check([1, 2, 3, 4, 11, 12, 13, 21, 22, 23, 101, 111].map(LaterClock.ordinal) == ["1st", "2nd", "3rd", "4th", "11th", "12th", "13th", "21st", "22nd", "23rd", "101st", "111th"],
              "Run Later: places in the list are said as people say them")
        check([5, 60, 1_320, 3_580, 3_600, 3_900, 7_200].map(LaterClock.length) == ["1 min", "1 min", "22 min", "1 h", "1 h", "1 h 5 min", "2 h"], "and lengths in whole minutes")
        let task = laterTask("\n  Fix the coupon test: it fails since Monday!  \nAnd more.")
        check(task.name == "Fix the coupon test: it fails since Monday!" && task.project == "coffee-store", "A task is called by its message's first line")
        check(task.branches.prefix(2) == ["later/fix-the-coupon-test-it-fails-since", "later/fix-the-coupon-test-it-fails-since-2"], "and its branch by the first words of it: \(task.branches[0])")
        for name in ["Popravi košarico šč", "修正", "!!!", String(repeating: "x", count: 300), "a..b", "-x", "fix .lock", "Fix a.lock"] {
            check(laterTask(name).branches.allSatisfy(Git.names), "git takes the branch of \(name.prefix(20)): \(laterTask(name).branches[0])")
        }
        check(task.words.hasPrefix("Fix the coupon test") && task.words.hasSuffix("\n\nNobody can answer questions. Decide yourself, and say at the end what you assumed."),
              "Every message says that nobody can answer")
    }

    // MARK: What a task needs

    private static func laterNeeds() {
        let kept = Fence.Setting(.keepUnasked), checked = ProjectCheck(command: "npm test")
        let good = LaterFacts(keeping: kept, check: checked)
        func look(_ change: (inout LaterFacts) -> Void = { _ in }, harness: String = "claude") -> LaterReadiness {
            var facts = good
            change(&facts)
            return LaterReadiness(facts, harness: harness, project: "shop")
        }
        check(look() == LaterReadiness(.ready), "A project that is kept, does not ask and has a check is ready")
        for (setting, what) in [(Fence.Setting(.off), "is not kept"), (Fence.Setting(.keep), "is kept and asks"), (.fallback, "has settings that can't be read")] {
            let needs = look { $0.keeping = setting }
            check(!needs.starts && needs.level == .needs && needs.fix == .fence && needs.words == "Needs “This folder only, and don’t ask”: nobody is there to answer.",
                  "A project that \(what) starts nothing")
        }
        let nobody = look({ $0.fence = .gateway("x") }, harness: "hermes")
        check(nobody.level == .never && nobody.fix == nil && nobody.words == "Hermes Agent can't be kept to a folder.", "A harness that no fence holds never starts")
        check(!look { $0.fence = .pending("x") }.starts && !look { $0.fence = .firstStart("Start it once.") }.starts && !look { $0.view = false }.starts
              && !look { $0.there = false }.starts && !look { $0.repository = false }.starts && !look { $0.commit = false }.starts
              && !look { $0.fenceable = false }.starts && !look { $0.distrust = .unasked }.starts, "Nor does anything else that is missing let it start")
        let unchecked = look { $0.check = nil }
        check(unchecked.starts && unchecked.fix == .check && unchecked.words == "Will run, but not be checked: this project has no check.", "Without a check it runs, and says that nothing will be checked")
        check(look { $0.check?.on = false }.words == "Will run, but not be checked: this project's check is off.", "The same for a check that is off")
        let notes = look { $0.host = "studio.local"; $0.uncommitted = 3 }
        check(notes.level == .ready && notes.notes == ["Your code goes to studio.local while you are away.", "shop has 3 changes that are not committed. The task starts from the last commit."],
              "It says that the code goes to another computer, and what the task will not see")
        check(!look { $0.keeping = Fence.Setting(.keep); $0.check = nil }.starts, "What it can't start without comes before what is only good to have")
    }

    // MARK: Results

    private static func laterResults() {
        let npm = ProjectCheck(command: "npm test", tries: 3)
        func rest(_ state: CheckRun.State?, _ output: String = "", tests: [String] = [], tries: Int = 0, same: Bool = false, stop: ChatTurn.Stop = .endTurn) -> LaterSight.Rest {
            LaterSight.Rest(turn: "t", stop: stop, check: state.map { CheckRun(npm, state: $0, output: output, tests: tests) }, tries: tries, same: same)
        }
        func kind(_ rest: LaterSight.Rest, _ changed: [String]? = ["src/a.ts"]) -> LaterResult.Kind { .of(rest, changed: changed) }
        func words(_ kind: LaterResult.Kind, _ files: Int? = 4, _ minutes: Double = 22) -> String {
            LaterResult(kind: kind, files: files, seconds: minutes * 60).words(laterClock)
        }
        let table: [(LaterResult.Kind, String, LaterResult.Tone, [LaterResult.Action])] = [
            (.passed, "Passed its check · 4 files · 22 min", .good, [.review, .commit]),
            (.unchecked(nil), "Done, not checked · 4 files · 22 min", .plain, [.review, .commit]),
            (.failing(tries: 3, same: false), "Still failing after 3 tries · 4 files · 22 min", .bad, [.open]),
            (.testsChanged, "Passed, but tests changed · 4 files · 22 min", .warning, [.review]),
            (.asks, "Waits for your answer", .warning, [.open]),
            (.unanswered, "Stopped with a question nobody answered", .warning, [.open, .runAgain]),
            (.late(minutes: 60), "Stopped after 1 h", .warning, [.open, .runAgain]),
            (.circles("the same step 5 times"), "Stopped: the same step 5 times", .warning, [.open]),
            (.unrun, "Stopped: its last tool call was written as text, so it didn’t run", .warning, [.open, .runAgain]),
            (.nothing, "Changed nothing", .quiet, [.open]),
            (.unstarted(.halted(.unplugged(laterDate(22, 2, 10)))), "Not started: the Mac was unplugged at 02:10", .quiet, [.runAgain]),
            (.interrupted, "Interrupted", .warning, [.open, .runAgain]),
            (.unstarted(.fault(.fence)), "Not started: it could not be kept to its folder", .quiet, [.runAgain]),
        ]
        for (kind, said, tone, actions) in table {
            let result = LaterResult(kind: kind, files: 4, seconds: 1_320)
            check(words(kind) == said && result.tone == tone && result.actions == actions, "In the morning: \(said) (\(words(kind)))")
        }
        check(words(.failing(tries: 1, same: false), 1, 1) == "Still failing after 1 try · 1 file · 1 min" && words(.passed, nil) == "Passed its check · 22 min", "One is one, and what is not known is left out")

        // What may be called passed.
        check(kind(rest(.passed)) == .passed, "A check that ran and passed, with its tests as they were, is passed")
        check(kind(rest(.passed, tests: ["codes.test.ts"])) == .testsChanged, "Not when the chat changed a test on the way")
        check(kind(rest(.passed), ["src/a.ts", "src/a.test.ts"]) == .testsChanged, "nor when a test differs from the commit, whoever changed it")
        check(kind(rest(.passed), ["package.json"]) == .testsChanged, "nor when the check's own command was changed")
        check(kind(rest(.passed, "Tests: 3 failed, 10 passed")) == .doubtful("it printed “3 failed”"), "nor when its output says that tests failed")
        check(kind(rest(.passed), nil) == .doubtful("what it changed is not known"), "nor when nobody can tell what was changed")
        for changed in [["src/a.ts"], [], nil] as [[String]?] {
            check(kind(LaterSight.Rest(turn: "t", unrun: true), changed) == .unrun, "nor is one done whose last tool call stands in its reply as text")
            check(kind(LaterSight.Rest(turn: "t", check: rest(.passed).check, unrun: true), changed) == .unrun, "whatever its check says of what it did before")
        }
        let not: [LaterSight.Rest] = [rest(nil), rest(.late), rest(.missing("npm")), rest(.unstarted(.unfenced("x"))), rest(.unstarted(.untrusted)), rest(.stopped(.person)), rest(.running), rest(.failed(1)),
                                      rest(.passed, stop: .cancelled), rest(.passed, stop: .error("x")), rest(.passed, stop: .maxTokens), rest(.passed, stop: .refusal)]
        check(not.allSatisfy { kind($0) != .passed && !words(kind($0)).hasPrefix("Passed") }, "and never for a check that did not run, did not end or failed, or a turn that did not come to its end")
        check(words(kind(rest(.missing("npm")))) == "Done, not checked: npm was not found · 4 files · 22 min" && words(kind(rest(.unstarted(.unfenced("x"))))) == "Done, not checked: can't be kept to this folder · 4 files · 22 min",
              "What kept the check from running is said")
        check(words(kind(rest(.unstarted(.blocked(["registry.npmjs.org"]))))) == "Done, not checked: couldn't reach registry.npmjs.org · 4 files · 22 min" && words(kind(rest(.unstarted(.blocked([]))))) == "Done, not checked: had no internet · 4 files · 22 min",
              "And so is what is blocked for the task, which is no failure of its work")
        check(kind(rest(.passed), []) == .nothing && kind(rest(nil), []) == .nothing && kind(rest(nil), nil) == .unchecked(nil), "No change is no result, and not knowing is not the same as none")
        check(kind(rest(.failed(1), tries: 2, same: true)) == .failing(tries: 2, same: true) && words(kind(rest(.failed(1), tries: 2, same: true))) == "Still failing: the same failure twice · 4 files · 22 min"
              && words(kind(rest(.failed(1)))) == "Its check fails · 4 files · 22 min", "A failure is one, however it ended")

        // The count.
        var tasks = [LaterResult.Kind.passed, .passed, .testsChanged, .unchecked(nil), .failing(tries: 3, same: false)].map { kind in
            var task = laterTask()
            task.state = .over(LaterResult(kind: kind))
            return task
        }
        check(LaterList.count(tasks) == "2 of 5 passed their check", "The count has only those that passed with their tests as they were")
        tasks = [tasks[0]]
        check(LaterList.count(tasks) == "1 of 1 passed its check", "and one is one")
        let slept = LaterResult(kind: .passed, slept: [.init(from: laterDate(22, 2, 10), to: laterDate(22, 7, 30))])
        check(slept.sleeping(laterClock) == "The Mac slept from 02:10 to 07:30" && LaterResult(kind: .passed).sleeping() == nil, "A night's sleep is said")
        check(AloneTold(slip: .circles, at: laterDate(22, 1, 12)).words(laterClock) == "Went in circles at 01:12, was told once, went on", "and so is what it was told")
        let kept = try? JSONDecoder().decode(LaterResult.self, from: JSONEncoder().encode(LaterResult(kind: .unrun, told: [AloneTold(slip: .cut, at: laterDate(22, 1, 12))])))
        let old = try? JSONDecoder().decode(LaterResult.self, from: Data(#"{"kind":{"passed":{}},"seconds":60,"ended":0,"slept":[]}"#.utf8))
        check(kept?.kind == .unrun && kept?.told?.first?.slip == .cut && old?.kind == .passed && old?.told == nil, "It is read again as it was written, and a list from before has none")
    }

    // MARK: One task

    private static func laterWatch() {
        let start = LaterMoment(date: laterDate(21, 23), awake: 1_000, clock: 5_000)
        /// Shows a watch one look after the other: how many seconds later, asleep for how many of them, and what it sees.
        var lines: [String] = []
        func ended(_ looks: [(TimeInterval, LaterSight)], minutes: Int = 60, blocked: Bool = true, asleep: [Int: TimeInterval] = [:]) -> (end: LaterWatch.End?, at: Int, watch: LaterWatch) {
            var watch = LaterWatch(minutes: minutes, blocked: blocked, harness: "Claude Code", at: start), now = start
            lines = []
            for (index, look) in looks.enumerated() {
                let slept = asleep[index] ?? 0
                now = LaterMoment(date: now.date + look.0 + slept, awake: now.awake + look.0, clock: now.clock + look.0 + slept)
                let end = watch.look(look.1, at: now)
                if let line = watch.tells { lines.append(line) }
                if let end { return (end, index, watch) }
            }
            return (nil, looks.count, watch)
        }
        let works = LaterSight(doing: .working), waits = LaterSight(doing: .waiting("shop")), checks = LaterSight(doing: .checking), asks = LaterSight(doing: .asking)
        let over = LaterSight.Rest(turn: "t"), rests = LaterSight(doing: .resting(over))

        check(ended([(2, works), (2, rests), (2, rests)]).end == .rest(over), "A task is over when nothing of it is at work in two looks")
        check(ended([(2, works), (2, rests), (2, checks), (2, rests), (2, works), (2, rests), (2, rests)]).at == 6, "and not in the moment between its turn, its check and what goes back")
        let nothing = LaterSight(doing: .resting(.init()))
        check(ended([(2, nothing), (290, nothing)]).end == nil && ended([(2, nothing), (150, nothing), (150, nothing)]).end == .fault(.start("Claude Code", "its turn did not begin")),
              "A message that begins no turn is not one that did nothing: the task ends as not begun")

        // Its time.
        let hour = Array(repeating: (TimeInterval(60), works), count: 70)
        check(ended(hour).end == .late(minutes: 60) && ended(hour).at == 60, "Its time is up after an hour at work: \(ended(hour).at)")
        check(ended(Array(repeating: (60, waits), count: 200)).end == nil, "What it waits for its turn on the engine does not count")
        check(ended(Array(repeating: (60, waits), count: 300)).end == .fault(.busy(4)), "but it does not wait all night either")
        check(ended(Array(repeating: (60, checks), count: 70)).end == .late(minutes: 60), "Its check counts as work")
        let mixed = ended(hour, asleep: [10: 30_000])
        check(mixed.at == 60 && mixed.watch.slept.count == 1 && mixed.watch.slept[0].to.timeIntervalSince(mixed.watch.slept[0].from) >= 30_000, "Nor does the time the Mac slept, which is said")
        check(ended(hour, asleep: [10: 30]).watch.slept.isEmpty, "A look that comes late is no sleep")

        // A question.
        check(ended([(2, works), (2, asks), (119, asks)]).end == nil && ended([(2, works), (2, asks), (119, asks), (2, asks)]).end == .asks, "A question waits two minutes, and then for the morning")
        check(ended([(2, asks), (100, asks), (2, works), (2, asks), (100, asks)]).end == nil, "One that was answered is not counted with the next")
        check(ended([(2, asks), (2, asks), (60, asks)], asleep: [1: 40_000]).end == nil, "and not while the Mac slept, as nobody could answer then")
        check(!LaterWatch.End.asks.ends && !LaterWatch.End.yours.ends && LaterWatch.End.late(minutes: 1).ends && LaterWatch.End.fault(.fence).ends && LaterWatch.End.rest(over).ends,
              "A chat that asks keeps its question, one the person took over goes on, and every other program is ended")

        // The proofs.
        func sight(_ doing: LaterSight.Doing = .working, _ proof: LaterProof = .holds, blocked: Bool = true) -> LaterSight { LaterSight(doing: doing, proof: proof, blocked: blocked) }
        check(ended([(2, works), (2, sight(.working, .fails)), (2, sight(.working, .fails))]).end == .fault(.fence), "A task whose fence no longer holds is ended")
        check(ended([(2, works), (2, sight(.working, .fails)), (2, sight(.working, .nothing)), (2, rests), (2, rests)]).end == .rest(over), "but not one whose program has just ended")
        check(ended([(2, works), (2, sight(.resting(over), .fails)), (2, sight(.resting(over), .fails))]).end == .fault(.fence), "and nothing it says at the end is believed without the fence")
        check(ended([(2, works), (2, sight(blocked: false)), (2, sight(blocked: false))]).end == .fault(.online), "nor one that is on the internet against the list's word")
        check(ended([(2, works), (2, sight(blocked: false)), (2, sight(blocked: false))], blocked: false).end == nil, "which it may be where the list says so")
        check(ended([(2, works), (200, sight(.working, .nothing)), (200, sight(.working, .nothing))]).end == .fault(.ended("Claude Code")), "A harness that went away and does not come back ends the task")

        // In circles, and the person.
        var circles = works
        circles.stuck = StuckFinding(kind: .repeating, count: 5, name: "Bash", subject: "x")
        let circled = AloneSlip.line(circles.stuck!)!
        check(ended([(2, works), (2, circles)]).end == nil && lines == [circled], "The same step again and again is told of once")
        check(ended([(2, works), (2, circles), (2, circles)]).end == .circles("the same step 5 times") && lines == [circled], "and ends it when it comes again")
        var told = works
        told.told = [.circles]
        let went = ended([(2, circles), (2, told), (2, rests), (2, rests)])
        check(went.end == .rest(over) && went.watch.tries.told.map(\.slip) == [.circles], "One that went on after it comes to its own end: \(went.watch.tries.told)")
        var asking = asks
        asking.stuck = circles.stuck
        check(ended([(2, works), (2, asking), (60, asking)]).end == nil && lines.isEmpty && ended([(2, works), (2, asking), (119, asking), (2, asking)]).end == .asks && lines.isEmpty, "One that asks is told nothing, and its question waits for the morning")
        check(ended([(2, works), (3_600, circles)]).end == .circles("the same step 5 times") && lines.isEmpty, "Once its time is up nothing more is said to it")
        // A call that stands in the reply as text, and a reply that was cut off.
        for (slip, rest, line) in [(AloneSlip.unrun, LaterSight.Rest(turn: "t", unrun: true), AloneSlip.unrunLine), (.cut, .init(turn: "t", stop: .maxTokens), AloneSlip.cutLine)] {
            let stands = LaterSight(doing: .resting(rest)), next = LaterSight(doing: .resting(.init()), told: [slip])
            check(ended([(2, works), (2, stands), (2, stands)]).end == nil && lines == [line], "\(slip): it is told once: \(lines)")
            check(ended([(2, works), (2, stands), (2, stands), (2, next), (2, works), (2, stands), (2, stands)]).end == .rest(rest) && lines == [line], "\(slip): the second time it is over as it is")
            check(ended([(2, works), (2, LaterSight(doing: .resting(rest), proof: .nothing)), (2, LaterSight(doing: .resting(rest), proof: .nothing))]).end == .rest(rest) && lines.isEmpty, "\(slip): nothing goes to a program that is gone")
            check(ended([(2, works), (3_600, stands), (2, stands)]).end == .rest(rest) && lines.isEmpty, "\(slip): nor after its time")
        }
        let both = LaterSight(doing: .resting(.init(turn: "t", unrun: true)), told: [.circles]), last = LaterSight(doing: .resting(.init(turn: "t", stop: .maxTokens)), told: [.circles, .unrun])
        check(ended([(2, circles), (2, both), (2, both), (2, works), (2, last), (2, last)]).end == .rest(.init(turn: "t", stop: .maxTokens)) && lines == [circled, AloneSlip.unrunLine], "Two tries are all a task has: \(lines)")
        circles.stuck = StuckFinding(kind: .writing, count: 25, name: "m", tokens: 9_000, subject: "writing")
        check(ended(Array(repeating: (60, circles), count: 40)).end == nil && ended(Array(repeating: (60, circles), count: 70)).end == .late(minutes: 60), "One long reply does not: a slow model writes for long, and its time ends it")
        var mine = works
        mine.person = true
        check(ended([(2, works), (2, mine)]).end == .yours && ended([(2, works), (2, LaterSight(doing: .gone))]).end == .gone, "A chat the person writes in is theirs, and one they closed is gone")
    }

    // MARK: The Mac, and two faults

    private static func laterMac() {
        func stop(_ looks: [LaterMac]) -> LaterStop? {
            var night = LaterNight(tasks: [])
            for (index, mac) in looks.enumerated() { night.look(mac, at: laterDate(22, 2, 10 + index)) }
            return night.stop
        }
        let good = LaterMac(free: 100_000_000_000)
        func battery(_ charge: Int?) -> LaterMac { LaterMac(onBattery: true, charge: charge, free: good.free) }
        check(stop([good, good]) == nil && stop([good, battery(90), battery(50)]) == nil && stop([LaterMac(charge: 10)]) == nil, "On its charger, or with half its battery, the list goes on")
        check(stop([good, battery(80), battery(49)]) == .unplugged(laterDate(22, 2, 11)), "Below half it stops, and says since when the Mac was unplugged")
        check(stop([good, battery(80), good, battery(60), battery(49)]) == .unplugged(laterDate(22, 2, 13)), "the last time, if there were two")
        check(stop([battery(30)]) == .unplugged(nil) && LaterStop.unplugged(nil).words() == "the Mac was not on its charger", "One that was on its battery from the start says that")
        check(stop([good, battery(nil)]) == .unplugged(laterDate(22, 2, 11)), "A charge that macOS does not say is taken for too little")
        check(stop([good, LaterMac(hot: true)]) == .hot(laterDate(22, 2, 11)) && stop([good, LaterMac(free: 9_999_999_999)]) == .full(laterDate(22, 2, 11)), "Too hot, or a full disk, stops it too")
        check(stop([LaterMac()]) == nil, "Space that can't be told does not")
        check(LaterStop.unplugged(laterDate(22, 2, 10)).words(laterClock) == "the Mac was unplugged at 02:10" && LaterStop.full(laterDate(22, 3, 5)).words(laterClock) == "the Mac had less than 10 GB free at 03:05", "in these words")
        let now = LaterMac.now([NSTemporaryDirectory()])
        check((now.free ?? 0) > 0 && (now.charge.map { (0 ... 100).contains($0) } ?? true), "This Mac's own state can be read: \(now)")

        func faults(_ all: [LaterFault?]) -> LaterStop? {
            var night = LaterNight(tasks: [])
            for fault in all { night.took(fault) }
            return night.stop
        }
        check(faults([.engine("oMLX"), .engine("oMLX")]) == .fault(.engine("oMLX")) && faults([.fence, .fence]) == .fault(.fence), "The same fault twice in a row stops the list")
        check(faults([.engine("oMLX"), nil, .engine("oMLX")]) == nil && faults([.fence, .engine("oMLX"), .fence]) == nil && faults([.engine("oMLX"), .engine("Ollama")]) == nil, "Another one, or a task that ran between them, does not")
        check(faults([.turn("Error 500, request 1234"), .turn("Error 500, request 99")]) != nil && faults([.turn("Out of memory"), .turn("Error 500")]) == nil && faults([.start("Pi", "a"), .start("Pi", "b")]) != nil,
              "Two are the same in spite of a number that differs")
        check(LaterList.Word.stopped(.fault(.engine("oMLX")), after: 2).words() == "Stopped after 2 tasks: oMLX does not answer", "and the list says it")
    }

    // MARK: When it starts

    private static func laterStarts() {
        let evening = laterDate(21, 21, 30), hours = LaterSettings.choices(now: evening, calendar: laterCalendar)
        check(hours.map(\.hour) == [22, 23, 0, 1, 2, 3, 4, 5, 6, 18, 19, 20, 21], "The hours on offer are the evening's and the night's, the next one first: \(hours.map(\.hour))")
        check(hours.prefix(3).map { laterClock.day($0.date, now: evening) } == ["Today at 22:00", "Today at 23:00", "Tomorrow at 00:00"], "and past midnight they are tomorrow's")
        check(LaterSettings.next(23, after: laterDate(21, 23, 1), calendar: laterCalendar) == laterDate(22, 23), "An hour that has passed today is tomorrow's")
        // In spring the clock goes from 02:00 to 03:00, and in autumn from 03:00 back to 02:00.
        let spring = LaterSettings.next(2, after: laterDate(29, 0, 30, month: 3), calendar: laterCalendar), autumn = LaterSettings.next(2, after: laterDate(25, 0, 30, month: 10), calendar: laterCalendar)
        check(spring == laterDate(29, 3, month: 3) && autumn.map { laterCalendar.component(.hour, from: $0) } == 2, "In the nights the clock changes there is one such moment as well")
        check(LaterWords.start(4, at: laterDate(21, 23), clock: laterClock) == "Start 4 at 23:00" && LaterWords.start(4, at: nil) == "Start 4" && LaterWords.start(0, at: nil) == "Start", "The button says how many start, and when")
    }

    // MARK: The file

    private static func laterFile(_ root: URL) throws {
        let file = root.appendingPathComponent("settings/run-later.json")
        check(LaterFile.read(file).list == LaterList() && LaterFile.read(file).whole, "No file is an empty list")
        var list = LaterList(tasks: [laterTask(), laterTask("Move the prices\n\nto cents 🧮"), laterTask("Three"), laterTask("Four")], settings: LaterSettings(hour: nil, minutes: 120, blocked: false))
        list.tasks[0].state = .over(LaterResult(kind: .doubtful("x"), files: 2, seconds: 90, slept: [.init(from: laterDate(22, 2), to: laterDate(22, 3))]))
        list.tasks[0].work = LaterTask.Work(top: "/work/coffee-store-worktrees/a", folder: "/work/coffee-store-worktrees/a/web", branch: "later/a", base: "abc", session: "s-1", used: true)
        list.tasks[1].state = .running(since: laterDate(22, 1))
        list.night = list.tasks.prefix(3).map(\.id)
        list.word = .stopped(.fault(.start("Pi", "why")), after: 2)
        try LaterFile.write(list, to: file)
        let back = LaterFile.read(file)
        check(back.whole && back.list == list, "The list comes back as it was written")
        let rights = try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        check(rights == 0o600, "Only the person's own account can read it")
        try LaterFile.write(list, to: file)
        check(try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600 && fm.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == ["run-later.json"], "also when it is written again, and nothing is left beside it")

        // After a quit or a crash.
        let found = back.list.recovered()
        check(found.tasks[1].result?.kind == .interrupted && found.tasks[2].result?.kind == .unstarted(.halted(.closed)) && found.tasks[3].waiting && found.tasks[0] == list.tasks[0] && found.night == nil && found.armed == nil,
              "What ran is interrupted, what was to run says why it did not, and what was not in the list yet still waits")
        check(found.word?.words() == "Stopped after 1 task: \(appName) was closed" && found.recovered() == found, "The list says so, once")
        check(found.news == "Run Later stopped after 1 task: \(appName) was closed", "The window says it until the list is looked at: \(found.news ?? "-")")
        var asked = LaterList(tasks: [laterTask()])
        asked.tasks[0].state = .over(LaterResult(kind: .asks, note: "Which colour? (Red, Blue)"))
        let gone = asked.recovered()
        check(gone.tasks[0].result?.kind == .unanswered && gone.tasks[0].result?.note == "Which colour? (Red, Blue)" && gone.news == nil,
              "A question whose program is gone no longer waits for an answer, and can still be read")
        var armed = LaterList(tasks: [laterTask()])
        armed.armed = laterDate(21, 23)
        let missed = armed.recovered()
        check(missed.armed == nil && missed.tasks[0].waiting && missed.word?.words(laterClock) == "It did not start at 23:00: \(appName) was closed." && missed.news?.hasPrefix("Run Later did not start at") == true && missed.news?.hasSuffix("was closed") == true, "A start that was to come is not made up for")

        // One that something else wrote.
        var object = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any], tasks = object["tasks"] as! [[String: Any]]
        tasks[1]["harness"] = "rm -rf"
        tasks[2]["folder"] = "relative"
        tasks[3]["message"] = 7
        object["tasks"] = tasks
        object["settings"] = ["hour": 99, "minutes": 5]
        try JSONSerialization.data(withJSONObject: object).write(to: file)
        let odd = LaterFile.read(file)
        check(!odd.whole && odd.list.tasks.map(\.id) == [list.tasks[0].id] && odd.list.settings == LaterSettings(), "An entry that makes no sense is no task, and settings that make none are the usual ones, with the internet blocked")
        var saved: [LaterList] = []
        let night = LaterStage()
        var port = night.port
        port.save = { saved.append($0) }
        _ = RunLater.open(file, port: port)
        let aside = try fm.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        check(saved.count == 1 && aside.count == 1 && aside[0].hasPrefix("run-later.damaged-"), "The file as it was is set aside before the list is written without them")
        try Data("not json".utf8).write(to: file)
        check(LaterFile.read(file).list.word == .damaged && !LaterFile.read(file).whole, "One that is no list at all is said to be damaged")
    }

    // MARK: A whole night

    private static func laterNight(_ root: URL) async throws {
        let stage = LaterStage()
        let messages = ["Fix the expired code test", "Move the prices to integer cents", "Speed up the search page", "Update the button docs", "Add alt text to the pictures"]
        stage.facts["/work/design-system"] = LaterFacts(keeping: Fence.Setting(.keepUnasked))
        stage.facts["/work/drafts"] = LaterFacts(fence: .gateway("x"))
        let npm = ProjectCheck(command: "npm test")
        func passed(_ tests: [String] = []) -> LaterSight.Rest { .init(turn: "t", check: CheckRun(npm, state: .passed, tests: tests)) }
        stage.scripts = [
            messages[0]: .init([(.working, 1_260), (.checking, 60)], passed(), changed: 4),
            messages[1]: .init([(.working, 1_800), (.checking, 60), (.working, 1_020)], .init(turn: "t", check: CheckRun(npm, state: .failed(1), output: "FAIL a.test.ts\n\nexpected 3 to be 4\nTests  1 failed (1)\n"), tries: 3), changed: 11),
            messages[2]: .init([(.waiting("shop"), 600), (.working, 1_860)], passed(), changed: 2),
            messages[3]: .init([(.working, 540)], .init(turn: "t"), changed: 3),
            messages[4]: .init([(.working, 1_020)], passed(["a.test.ts"]), changed: 6),
        ]
        let later = await stage.list([laterTask(messages[0]), laterTask(messages[1]), laterTask(messages[2], harness: "pi"), laterTask(messages[3], "/work/design-system", harness: "pi"),
                                      laterTask(messages[4], "/work/studio-site", harness: "codex"), laterTask("Sort the drafts", "/work/drafts", harness: "hermes")])
        check(later.starting == 5 && later.list.waiting.count == 6, "Run Later: five of the six tasks can start")
        await stage.night(later)
        let said = later.list.tasks.map { $0.result?.words(laterClock) }
        check(said == ["Passed its check · 4 files · 22 min", "Still failing after 3 tries · 11 files · 48 min", "Passed its check · 2 files · 31 min", "Done, not checked · 3 files · 9 min", "Passed, but tests changed · 6 files · 17 min", nil],
              "A whole night: each task's row says what came of it: \(said)")
        check(stage.told == ["Run Later is done|2 of 5 passed their check"], "One notification in the morning: \(stage.told)")
        check(later.list.news == "Run Later is done: 2 of 5 passed their check", "The window says the same: \(later.list.news ?? "-")")
        later.seen()
        check(later.list.news == nil && stage.saved.last?.news == nil, "until the list has been looked at")
        let notes = later.list.tasks.map { $0.result?.note }
        check(LaterResult.telling("✖ total adds\nAssertionError: 3 !== 4\n  at x.js:1\n  actual: 3,\n  expected: 4,\n  diff: 'simple'\n}") == "  actual: 3,\n  expected: 4," && LaterResult.telling("a\nb\nc") == "b\nc",
              "The row has the lines that say what was wrong, and the last two where none does")
        check(LaterList.news("Run Later", "Stopped: the Mac got too hot at 02:10") == "Run Later stopped: the Mac got too hot at 02:10", "A list that stopped is told in one sentence")
        check(notes.compactMap { $0 }.count == 1 && notes[1] == "FAIL a.test.ts\nexpected 3 to be 4\nTests 1 failed (1)",
              "What the failed check said last stays with its task: \(notes)")
        check(stage.opened.map(\.task.name) == messages && stage.together == 1, "One after the other, in their order")
        check(stage.opened.allSatisfy { $0.sent == [$0.task.message + "\n\n" + LaterTask.alone] }, "Each got its message once, with the line that nobody can answer")
        check(stage.opened.allSatisfy(\.ended) && stage.opened.allSatisfy(\.blocked), "Each program was ended when its task was over, and all were kept off the internet")
        check(stage.awake == [true, false] && !later.running && later.list.night == nil && later.list.word == nil, "The Mac was kept awake for the night, and no longer")
        check(Set(stage.opened.map(\.work.top)).count == 5 && stage.opened.allSatisfy { $0.work.top != $0.task.folder }, "Each worked in a worktree of its own, none in the project")
        check(later.list.tasks[0].work?.session == "session-1" && later.list.tasks[0].work?.used == true, "and the list knows whose chat is whose")

        // Files that go with a message.
        let project = root.appendingPathComponent("files/shop").path, copy = root.appendingPathComponent("files/copy").path
        for path in [project + "/src", copy + "/src"] { try fm.createDirectory(atPath: path, withIntermediateDirectories: true) }
        for path in [project + "/src/a.ts", copy + "/src/a.ts", project + "/new.png"] { try "x".write(toFile: path, atomically: true, encoding: .utf8) }
        var task = laterTask("Look", project)
        task.files = ["/src/a.ts", "/new.png"].map { KeptComposer.File(path: project + $0) } + [KeptComposer.File(path: project + "-other/x.png", image: true)]
        check(task.files(in: .init(top: copy, folder: copy, branch: "later/look", base: "x")).map(\.path) == [copy + "/src/a.ts", project + "/new.png", project + "-other/x.png"],
              "A file of the project goes with the message as the worktree has it, and one that is not in it as it is")
    }

    // MARK: No fence, no start

    private static func laterProofs() async {
        /// One task whose chat proves this much, for so long.
        func run(_ change: (LaterStage) -> Void, _ settings: LaterSettings = LaterSettings(hour: nil)) async -> (LaterStage, LaterResult?) {
            let stage = LaterStage(), later = await stage.list([laterTask()], settings)
            change(stage)
            await stage.night(later)
            return (stage, later.list.tasks[0].result)
        }
        var (stage, result) = await run { $0.proof = { _ in .fails } }
        check(stage.opened.count == 1 && stage.opened[0].sent.isEmpty && stage.opened[0].ended && result?.kind == .unstarted(.fault(.fence)), "Without the proof no message goes, and the program is ended: \(String(describing: result))")
        (stage, result) = await run { $0.proof = { _ in .nothing } }
        check(stage.opened[0].sent.isEmpty && result?.kind == .unstarted(.fault(.fence)), "nor to a harness that never shows itself")
        (stage, result) = await run { $0.proof = { $0 < 40 ? .nothing : .holds } }
        check(stage.opened[0].sent.count == 1 && result?.kind == .unchecked(nil), "One that takes its time to start gets it once it is proved")
        (stage, result) = await run { $0.online = true }
        check(stage.opened[0].sent.isEmpty && result?.kind == .unstarted(.fault(.online)), "A chat that is not off the internet, as the list says, gets none")
        (stage, result) = await run({ $0.online = true }, LaterSettings(hour: nil, blocked: false))
        check(stage.opened[0].sent.count == 1 && !stage.opened[0].blocked, "and does where the list says as in the project")
        (stage, result) = await run { $0.scripts["Fix the expired code test"] = .init([(.working, 3_000)], .init(turn: "t"), changed: 1); $0.proofLater = { $0 < 600 ? .holds : .fails } }
        check(result?.kind == .fault(.fence) && stage.opened[0].ended && (result?.seconds ?? 0) < 620, "A fence that stops holding ends the task within seconds: \(String(describing: result))")
        (stage, result) = await run { $0.openFault = .start("Claude Code", "no") }
        check(result?.kind == .unstarted(.fault(.start("Claude Code", "no"))) && stage.told == ["Run Later is done|0 of 1 passed its check"], "A chat that can't be kept is not opened")

        (stage, result) = await run { $0.instead = LaterSight(doing: .asking, asks: "Which colour? (Red, Blue)", blocked: true) }
        check(result?.kind == .asks && result?.note == "Which colour? (Red, Blue)", "What it asked stays with the task: \(String(describing: result))")
        (stage, result) = await run { $0.instead = LaterSight(doing: .asking, proof: .nothing) }
        check(stage.opened[0].sent.isEmpty && stage.opened[0].ended && result?.words() == "Not started: Claude Code asked something before it could start", "One that asks before it starts, as whether the folder is trusted, gets no answer and no message: \(result?.words() ?? "-")")

        // What was so when the person pressed Start may not be so when a task's turn comes.
        let night = LaterStage(), later = await night.list([laterTask("One"), laterTask("Two", "/work/shop")])
        night.scripts["One"] = .init([(.working, 60)], .init(turn: "t"), changed: 1) { night.facts["/work/shop"] = LaterFacts(keeping: Fence.Setting(.keep)) }
        await night.night(later)
        check(night.opened.count == 1 && later.list.tasks[1].result?.words() == "Not started: needs “This folder only, and don’t ask”: nobody is there to answer", "What a task needs is asked again when its turn comes: \(later.list.tasks[1].result?.words() ?? "-")")
    }

    // MARK: Every task ends

    private static func laterEnds() async {
        func run(_ script: LaterStage.Script, _ settings: LaterSettings = LaterSettings(hour: nil), _ change: (LaterStage) -> Void = { _ in }) async -> (LaterStage, RunLater, LaterResult?) {
            let stage = LaterStage(), later = await stage.list([laterTask("One"), laterTask("Two")], settings)
            stage.scripts["One"] = script
            change(stage)
            await stage.night(later)
            return (stage, later, later.list.tasks[0].result)
        }
        var (stage, later, result) = await run(.init([(.working, 1e9)], .init(turn: "t"), changed: 1))
        check(result?.words() == "Stopped after 1 h" && stage.opened[0].ended && stage.opened.count == 2 && later.list.tasks[1].result?.kind == .unchecked(nil), "One that never ends is stopped after its time, and the next one runs")
        (stage, later, result) = await run(.init([(.working, 1e9)], .init(turn: "t"), changed: 1), LaterSettings(hour: nil, minutes: 30))
        check(result?.kind == .late(minutes: 30) && (1_800 ... 1_810).contains(result?.seconds ?? 0), "by the time the list gives")

        // A question.
        (stage, later, result) = await run(.init([(.working, 300), (.asking, 1e9)], .init(turn: "t"), changed: 1))
        check(result?.words() == "Waits for your answer" && !stage.opened[0].ended && stage.opened[0].handed && !stage.opened[1].handed && stage.opened.count == 2 && later.list.tasks[1].result?.kind == .unchecked(nil),
              "A question nobody answers is left as it is, with its chat, and the next task begins")
        check(stage.opened[0].sent.count == 1, "Nothing was written to it in the person's place")
        stage.opened[0].instead = LaterSight(doing: .working)
        await stage.pump(20)
        check(later.list.tasks[0].result?.words() == "You went on with it", "Once the person has answered, the row no longer says that it waits")
        (stage, later, result) = await run(.init([(.working, 300), (.asking, 60), (.working, 60)], .init(turn: "t"), changed: 1))
        check(result?.kind == .unchecked(nil), "One that the person answers in time goes on")

        // The engine.
        (stage, later, result) = await run(.init([(.working, 1e9)], .init(turn: "t"), changed: 1)) { stage in stage.answers = { $0 < 900 } }
        check(result?.kind == .fault(.engine("oMLX")) && (result?.seconds ?? 1e9) < 1_500 && later.list.tasks[1].result?.kind == .unstarted(.fault(.engine("oMLX"))) && later.list.word?.words() == "Stopped after 2 tasks: oMLX does not answer",
              "An engine that goes away ends the task and then the list: \(result?.words() ?? "-"), \(later.list.word?.words() ?? "-")")
        check(stage.told == ["Run Later|Stopped after 2 tasks: oMLX does not answer"], "and the notification says why")
        (stage, later, result) = await run(.init([(.working, 1e4)], .init(turn: "t"), changed: 1)) { stage in stage.answers = { !(900 ..< 1_050).contains($0) } }
        check(result?.kind == .late(minutes: 60), "One that is away for two minutes does not")
        (stage, later, result) = await run(.init([(.working, 60)], .init(turn: "t", stop: .error("Connection error.")), changed: 1)) { stage in stage.answers = { $0 < 30 } }
        check(result?.kind == .fault(.engine("oMLX")), "A turn that failed because the engine is gone says that, and not the harness's words")
        (stage, later, result) = await run(.init([(.working, 60)], .init(turn: "t", stop: .error("Connection error.")), changed: 1))
        check(result?.words() == "Stopped: Connection error" && stage.opened.count == 2, "and any other its own")

        // Steps that hang, and a program that does not end.
        (stage, later, result) = await run(.init([], .init(turn: "t"), changed: 1)) { $0.hangs = ["ground"] }
        check(result?.kind == .unstarted(.fault(.worktree("git did not finish in time"))) && later.list.word?.words() == "Stopped after 2 tasks: it has no worktree: git did not finish in time", "A worktree that is never done holds nothing up for ever")
        (stage, later, result) = await run(.init([], .init(turn: "t"), changed: 1)) { $0.hangs = ["open"] }
        check(result?.kind == .unstarted(.fault(.start("Claude Code", nil))) && !later.running, "nor a harness that never starts")
        stage.release()
        await stage.pump(5)
        check(stage.opened.count == 2 && stage.opened.allSatisfy { $0.ended && $0.sent.isEmpty }, "One that starts after all is ended again, and gets nothing")
        for step in ["facts", "send", "changed", "answers"] {
            (stage, later, result) = await run(.init([(.working, 60)], .init(turn: "t"), changed: 1)) { $0.hangs = [step] }
            check(!later.running && result != nil && result?.kind != .passed && stage.told.count == 1, "nor does anything else that never answers (\(step)): \(result?.words() ?? "-")")
        }
        (stage, later, result) = await run(.init([(.working, 1e9)], .init(turn: "t"), changed: 1)) { $0.stubborn = true }
        check(result?.kind == .late(minutes: 60) && stage.opened.count == 1 && later.list.word?.words() == "Stopped after 1 task: Claude Code could not be ended" && later.list.tasks[1].result?.words() == "Not started: Claude Code could not be ended",
              "A program that nothing ends stops the list: the next one would work beside it")
        (stage, later, result) = await run(.init([(.working, 60)], .init(turn: "t"), changed: nil))
        check(result?.words() == "Done, not checked · 1 min", "Changes that can't be told are not said to be none")
    }

    // MARK: The list stops

    private static func laterStops() async {
        func run(_ change: @escaping (LaterStage, RunLater) -> Void) async -> (LaterStage, RunLater) {
            let stage = LaterStage(), later = await stage.list([laterTask("One"), laterTask("Two"), laterTask("Three")])
            for name in ["One", "Two", "Three"] { stage.scripts[name] = .init([(.working, 1_800)], .init(turn: "t"), changed: 1) }
            change(stage, later)
            await stage.night(later)
            return (stage, later)
        }
        var (stage, later) = await run { stage, _ in
            stage.at(2_400) { stage.mac = LaterMac(onBattery: true, charge: 80) }
            stage.at(3_000) { stage.mac = LaterMac(onBattery: true, charge: 49) }
        }
        let clock = LaterClock()
        var said = later.list.tasks.map { $0.result?.words(clock) ?? "-" }, since = clock.time(stage.start + 2_400)
        check(said[0].hasPrefix("Done, not checked") && said[1] == "Stopped: the Mac was unplugged at \(since)" && said[2] == "Not started: the Mac was unplugged at \(since)" && stage.opened.allSatisfy(\.ended),
              "An unplugged Mac stops the task at work and starts no other: \(said)")
        check(stage.awake.last == false && stage.told.count == 1 && later.list.word?.words(clock) == "Stopped after 2 tasks: the Mac was unplugged at \(since)", "and may sleep again")
        (stage, later) = await run { stage, _ in stage.at(100) { stage.mac = LaterMac(hot: true) } }
        since = clock.time(stage.start + 100)
        check(later.list.tasks[0].result?.words(clock) == "Stopped: the Mac got too hot at \(since)", "Heat stops it")
        (stage, later) = await run { stage, _ in stage.mac = LaterMac(free: 1_000) }
        check(stage.opened.isEmpty && later.list.tasks.allSatisfy { $0.result?.words(clock).hasPrefix("Not started: the Mac had less than 10 GB free") == true }, "A disk that is full from the start lets none begin")
        (stage, later) = await run { stage, later in stage.at(2_400) { later.stop() } }
        said = later.list.tasks.map { $0.result?.words() ?? "-" }
        check(said[1] == "You stopped it" && later.list.tasks[2].waiting && stage.told.isEmpty && !later.running && stage.opened[1].ended, "Stop the List ends the task at work and leaves the others waiting: \(said)")
        // The list stops at the moment a worktree is done: its harness is not even started.
        let late = LaterStage(), stopped = await late.list([laterTask("One")])
        late.hangs = ["ground"]
        late.at(100) { late.release(); stopped.stop() }
        await late.night(stopped)
        await late.pump(20)
        check(late.opened.isEmpty && stopped.list.tasks[0].waiting && stopped.list.tasks[0].work?.used == false, "One that has its worktree as the list stops is not opened, and keeps it for the next time")
        (stage, later) = await run { stage, _ in stage.at(2_400) { stage.unwritable = true } }
        check(stage.opened.count == 2 && later.list.word?.words() == "Stopped after 2 tasks: the list could not be saved" && later.unsaved, "What can't be written down is not begun")
        (stage, later) = await run { stage, _ in stage.unwritable = true }
        check(stage.opened.isEmpty && !later.running && later.list.word == .stopped(.unsaved, after: 0) && stage.awake.last == false, "not even the first")
    }

    // MARK: A quit

    private static func laterQuits() async {
        // At every step of the way: before the start, while its worktree is made, while the harness starts, at work, while it asks.
        for (after, what, first, second) in [(-1.0, "before it starts", "waits", "waits"), (30, "at work", "Interrupted", "Not started: \(appName) was closed"), (90, "while it asks", "Interrupted", "Not started: \(appName) was closed"),
                                             (400, "in the second task", "Stopped with a question nobody answered", "Interrupted")] {
            let stage = LaterStage(), later = await stage.list([laterTask("One"), laterTask("Two"), laterTask("Three")])
            stage.scripts["One"] = .init([(.working, 60), (.asking, 1e9)], .init(turn: "t"), changed: 1)
            stage.scripts["Two"] = .init([(.working, 1e9)], .init(turn: "t"), changed: 1)
            if after < 0 { later.start(at: stage.date + 3_600) } else { later.start() }
            await stage.until { stage.awakeFor >= max(0, after) }
            later.quit()
            let opened = stage.opened.count, list = stage.saved.last!
            // The app ends its chats now, which looks to the list like tasks that ended.
            for chat in stage.opened { chat.instead = LaterSight(doing: .resting(.init(turn: "t", stop: .cancelled)), proof: .nothing) }
            await stage.pump(200)
            let said = list.tasks.map { $0.result?.words() ?? ($0.waiting ? "waits" : "runs") }
            check(said.prefix(2) == [first, second] && list.night == nil && list.armed == nil && list.tasks.allSatisfy { !$0.running }, "A quit \(what) leaves a list with nothing in it that runs: \(said)")
            check(stage.opened.count == opened && stage.saved.last == list && later.list == list && stage.told.isEmpty && stage.awake.last == false, "and nothing begins, ends or is said after it (\(what))")
            // The next start.
            let again = LaterStage(), next = RunLater(list, port: again.port)
            next.look()
            await again.pump(50)
            check(!next.running && next.armed == nil && again.opened.isEmpty && next.list == list, "Nothing starts by itself when the app is there again (\(what))")
        }
    }

    // MARK: What the person does with it

    private static func laterList() async {
        let stage = LaterStage(), later = await stage.list([laterTask("One"), laterTask("Two"), laterTask("Three")])
        let ids = later.list.tasks.map(\.id)
        func names() -> [String] { later.list.tasks.map(\.name) }
        check(ids.compactMap(later.list.line) == ["Later, 1st", "Later, 2nd", "Later, 3rd"], "The sidebar says each one's place")
        later.move(ids[2], to: ids[0])
        check(names() == ["Three", "One", "Two"], "Tasks can be put in another order")
        later.move(ids[2], by: 1)
        later.move(ids[1], by: 1)
        check(names() == ["One", "Three", "Two"], "one place at a time as well, and not past the end")
        later.edit(ids[0], message: "One, and more")
        later.edit(ids[1], message: "  \n ")
        check(later.list[ids[0]]?.message == "One, and more" && later.list[ids[1]]?.message == "Two", "A message can be changed while it waits, and not be emptied")
        later.remove(ids[1])
        check(names() == ["One, and more", "Three"] && stage.saved.last == later.list, "or taken off the list, and each change is written down")
        stage.unwritable = true
        check(!later.add(laterTask("Four")) && names().count == 2, "A task that can't be written down is not taken: its words stay in the composer")
        stage.unwritable = false
        check(!later.add(laterTask(" ")) && later.add(laterTask("Four")), "nor is an empty one")
        await stage.pump(5)

        // While it runs: one is added, one is put first, one is off limits.
        for name in ["One, and more", "Three", "Four", "Five"] { stage.scripts[name] = .init([(.working, 600)], .init(turn: "t"), changed: 1) }
        let five = laterTask("Five")
        later.start()
        await stage.until { stage.opened.count == 1 && stage.awakeFor > 100 }
        check(later.list.tasks[0].running && later.live?.doing == .working && later.list.line(ids[2]) == "Later, next", "While it runs the next one says so")
        later.remove(ids[0])
        later.edit(ids[0], message: "Else")
        later.set(LaterSettings(hour: 1, minutes: 30, blocked: false))
        check(later.list[ids[0]]?.message == "One, and more" && later.list.settings.blocked, "The task at work and the list's settings stand")
        _ = later.add(five)
        later.runNow(five.id)
        await stage.night(later, start: false)
        check(stage.opened.map(\.task.name) == ["One, and more", "Five", "Three", "Four"] && later.list.tasks.allSatisfy { $0.result?.kind == .unchecked(nil) }, "One that is added joins, and Run Now makes it the next: \(stage.opened.map(\.task.name))")
        check(stage.told == ["Run Later is done|0 of 4 passed their check"], "The count has it")

        // Again, and away.
        let first = later.list.tasks[0], worked = first.work
        later.runAgain(first.id)
        check(later.list[first.id]?.result != nil, "What is done is not run again")
        later.clear()
        check(later.list.tasks.isEmpty && stage.saved.last?.tasks.isEmpty == true && worked != nil, "Clear List takes the results away")
        let once = laterTask("Once")
        stage.scripts["Once"] = .init([(.working, 1e9)], .init(turn: "t"), changed: 1)
        _ = later.add(once)
        _ = later.add(laterTask("Not yet"))
        await stage.pump(5)
        later.runNow(once.id)
        await stage.night(later, start: false)
        check(later.list[once.id]?.result?.kind == .late(minutes: 60) && later.list.waiting.map(\.name) == ["Not yet"], "Run Now runs one task and no other")
        // Two in a row, and one that can't start.
        let pair = LaterStage(), both = await pair.list([laterTask("One"), laterTask("Two"), laterTask("Three"), laterTask("Four", "/work/shop")])
        for name in ["One", "Two", "Three"] { pair.scripts[name] = .init([(.working, 600)], .init(turn: "t"), changed: 1) }
        pair.facts["/work/shop"] = LaterFacts(keeping: Fence.Setting(.keep))
        both.runNow(both.list.tasks[1].id)
        await pair.until { pair.opened.count == 1 }
        both.runNow(both.list.tasks[2].id)
        both.runNow(both.list.tasks[3].id)
        await pair.night(both, start: false)
        let four = both.list.tasks.first { $0.name == "Four" }
        check(pair.opened.map(\.task.name) == ["Two", "Three"] && both.list.waiting.map(\.name) == ["One"] && four?.result?.words().hasPrefix("Not started: needs “This folder only, and don’t ask”") == true,
              "Run Now for a second one runs it next, and one that can't start says why: \(pair.opened.map(\.task.name)), \(four?.result?.words() ?? "-")")
        let before = later.list[once.id]?.work
        later.runAgain(once.id)
        check(later.list[once.id]?.waiting == true && later.list[once.id]?.work == nil && before?.used == true, "Run Again gives it a worktree of its own")

        // A task that nobody counted on stays in the list.
        let half = LaterStage()
        half.facts["/work/shop"] = LaterFacts(keeping: Fence.Setting(.keep))
        let some = await half.list([laterTask("One"), laterTask("Two", "/work/shop")])
        await half.night(some)
        check(half.opened.count == 1 && some.list.tasks[1].waiting && half.told == ["Run Later is done|0 of 1 passed its check"], "One that could not start from the beginning waits on, and is not counted")
        let none = LaterStage()
        none.facts["/work/coffee-store"] = LaterFacts()
        let still = await none.list([laterTask()])
        still.start()
        still.start(at: none.date + 60)
        await none.pump(50)
        check(!still.running && still.armed == nil && none.opened.isEmpty && none.awake.isEmpty, "A list with nothing that can start does not start")
        // The person takes a task over.
        let mine = LaterStage(), taken = await mine.list([laterTask("One"), laterTask("Two")])
        mine.scripts["One"] = .init([(.working, 1e9)], .init(turn: "t"), changed: 1)
        mine.at(300) { var sight = LaterSight(doing: .working); sight.person = true; mine.opened[0].instead = sight }
        await mine.night(taken)
        check(taken.list.tasks[0].result?.words() == "You went on with it" && !mine.opened[0].ended && taken.list.tasks[1].result?.kind == .unchecked(nil), "A chat the person writes in is theirs, and the list goes on without it")
    }

    // MARK: The clock, and sleep

    private static func laterClockAndSleep() async {
        /// A list set for one hour from now, and what happens in between.
        func armed(_ change: (LaterStage, Date) -> Void) async -> (LaterStage, RunLater) {
            let stage = LaterStage(), later = await stage.list([laterTask()]), date = stage.date + 3_600
            change(stage, date)
            later.start(at: date)
            check(later.armed == date && stage.awake == [true] && !later.running, "A list with a time waits for it, and keeps the Mac awake")
            await stage.until { !later.running && later.armed == nil }
            return (stage, later)
        }
        var (stage, later) = await armed { _, _ in }
        check(stage.opened.count == 1 && (3_600 ... 3_630).contains(stage.opened[0].at) && later.list.tasks[0].result != nil, "It starts at its time")
        (stage, later) = await armed { stage, _ in stage.at(1_800) { stage.sleep(8 * 3_600) } }
        check(stage.opened.isEmpty && later.list.tasks[0].waiting && stage.awake.last == false && later.list.word?.words().contains("the Mac was asleep") == true, "A start that the Mac slept through is not made up for in the morning: \(later.list.word?.words() ?? "-")")
        (stage, later) = await armed { stage, _ in stage.at(3_500) { stage.sleep(600) } }
        check(stage.opened.count == 1, "One that is ten minutes late is")
        (stage, later) = await armed { stage, _ in stage.at(600) { stage.date += 7_200 } }
        check(stage.opened.count == 1, "A clock that is set forward past it starts the list: nobody slept")
        (stage, later) = await armed { stage, _ in stage.at(600) { stage.date -= 3_600 } }
        check(stage.opened.count == 1 && stage.opened[0].at > 7_000, "and one that is set back starts it when it shows that time")
        (stage, later) = await armed { _, _ in }
        var night = LaterStage(), list = await night.list([laterTask()])
        list.start(at: night.date + 3_600)
        await night.until { night.awakeFor > 60 }
        list.stop()
        await night.pump(500)
        check(list.armed == nil && night.opened.isEmpty && night.awake.last == false && list.list.tasks[0].waiting, "Don't Start takes it back")
        // One task runs now, and the list at its time.
        night = LaterStage()
        list = await night.list([laterTask("One"), laterTask("Two")])
        night.scripts["Two"] = .init([(.working, 1_800)], .init(turn: "t"), changed: 1)
        list.start(at: night.date + 600)
        list.runNow(list.list.tasks[1].id)
        await night.until { !list.running && list.armed == nil }
        check(night.opened.map(\.task.name) == ["Two", "One"] && night.together == 1 && night.awake.last == false, "A task that runs by itself comes to its end before the list begins")

        check(night.told == ["Run Later is done|0 of 1 passed its check", "Run Later is done|0 of 1 passed its check"], "and each is told of by itself: \(night.told)")
        night = LaterStage()
        list = await night.list([laterTask("One")])
        list.start(at: night.date + 3_600)
        list.runNow(list.list.tasks[0].id)
        await night.until { !list.running && list.armed == nil }
        check(night.opened.count == 1 && night.told.count == 1 && night.awake.last == false, "A list whose only task ran before says nothing at its time: \(night.told)")
        // Stop the List ends the task that runs now, and the start at the list's time stands.
        night = LaterStage()
        list = await night.list([laterTask("One"), laterTask("Two")])
        night.scripts["Two"] = .init([(.working, 1e9)], .init(turn: "t"), changed: 1)
        let hour = night.date + 3_600
        list.start(at: hour)
        list.runNow(list.list.tasks[1].id)
        night.at(600) { list.stop() }
        await night.until { !list.running }
        check(list.armed == hour && list.list.word == nil && list.list.tasks.contains { $0.result?.kind == .stopped } && night.awake.last == true, "A task of Run Now is stopped, and the list still starts at its time: \(String(describing: list.armed)), \(list.list.word?.words() ?? "-")")
        await night.until { !list.running && (list.armed == nil || night.awakeFor > 8_000) }
        check(night.opened.map(\.task.name) == ["Two", "One"] && (night.opened.last?.at ?? 0) >= 3_600 && list.armed == nil, "and does: \(night.opened.map(\.task.name))")

        // One more try, and then the end.
        let text = LaterSight.Rest(turn: "t", unrun: true), stuck = StuckFinding(kind: .repeating, count: 5, name: "Bash", subject: "x")
        for silent in [false, true] {
            night = LaterStage()
            night.silent = silent
            list = await night.list([laterTask("Text"), laterTask("Twice"), laterTask("Circles"), laterTask("Round")])
            night.scripts["Text"] = .init([(.working, 60)], text, changed: 1)
            night.scripts["Text"]?.told = ([(.working, 60)], .init(turn: "u"))
            night.scripts["Twice"] = .init([(.working, 60)], text, changed: 1)
            night.scripts["Circles"] = .init([(.working, 60), (.working, 1e9)], .init(turn: "t"), changed: 1)
            night.scripts["Circles"]?.stuck = stuck
            night.scripts["Circles"]?.told = ([(.working, 60)], .init(turn: "u"))
            night.scripts["Round"] = .init([(.working, 60), (.working, 1e9)], .init(turn: "t"), changed: 1)
            night.scripts["Round"]?.stuck = stuck
            await night.night(list)
            let kinds = list.list.tasks.compactMap(\.result?.kind), told = list.list.tasks.map { $0.result?.told?.map(\.slip) ?? [] }
            if silent {
                check(kinds == [.unrun, .unrun, .circles("the same step 5 times"), .circles("the same step 5 times")] && told.allSatisfy(\.isEmpty), "A line that can't go ends the task as it is, and isn't said to have gone: \(kinds), \(told)")
            } else {
                check(kinds == [.unchecked(nil), .unrun, .unchecked(nil), .circles("the same step 5 times")], "A task that is told once may still come to its end: \(kinds)")
                check(told == [[.unrun], [.unrun], [.circles], [.circles]] && night.opened.map(\.lines.count) == [1, 1, 1, 1] && night.opened.allSatisfy(\.ended), "Each is told once, and its program is ended as ever: \(told), \(night.opened.map(\.lines.count))")
            }
        }

        // The Mac sleeps in the middle of a task, over midnight.
        night = LaterStage()
        list = await night.list([laterTask("One")])
        night.scripts["One"] = .init([(.working, 1_200)], .init(turn: "t"), changed: 1)
        night.at(600) { night.sleep(5 * 3_600 + 1_200) }
        await night.night(list)
        let result = list.list.tasks[0].result, clock = LaterClock()
        check(result?.kind == .unchecked(nil) && (1_190 ... 1_210).contains(result?.seconds ?? 0), "After the Mac slept its task goes on, with the time it had left: \(String(describing: result))")
        check(result?.sleeping(clock) == "The Mac slept from \(clock.time(night.start + 598)) to \(clock.time(night.start + 600 + 19_200))" || result?.slept.count == 1, "and says from when to when: \(result?.sleeping(clock) ?? "-")")
    }

    // MARK: Worktrees, with git

    private static func laterGround(_ root: URL) async throws {
        guard let tool = Git.tool() else { return print("SKIP  Run Later's worktrees: this Mac has no git") }
        let house = root.appendingPathComponent("house")
        try fm.createDirectory(at: house, withIntermediateDirectories: true)
        let values = ["HOME": house.path, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "PATH": "/usr/bin:/bin"]
        @discardableResult func git(_ folder: URL, _ words: String...) async -> String {
            let said = await BenchProcess.run([tool, "-C", folder.path, "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=trunk"] + words, environment: values)
            if said?.ending.status != 0 { fatalError("FAILED: git \(words): \(said?.errors ?? "")") }
            return said?.output ?? ""
        }
        let shop = root.appendingPathComponent("ground/shop"), web = shop.appendingPathComponent("web")
        try fm.createDirectory(at: web, withIntermediateDirectories: true)
        try "node_modules/\n".write(to: shop.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        for name in ["a.ts", "b.ts"] { try "one\n".write(to: web.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        let ground = LaterGround(tool: tool, shell: ChatShell(path: "/bin/sh", flags: []), environment: values)
        await git(shop, "init", "-q")
        do {
            _ = try await ground.make(laterTask("Fix", web.path))
            check(false, "Run Later: a repository without a commit gives no worktree")
        } catch { check(error == .worktree("This repository has no commit yet, and a worktree starts from one."), "Run Later: a repository without a commit gives no worktree, and says why") }
        let kept = Fence.Setting(.keepUnasked)
        var facts = await LaterFacts.look(laterTask("Fix", web.path), keeping: kept, check: nil, distrust: nil, covered: true, host: nil, tool: tool)
        check(facts.repository && !facts.commit, "and the sheet knows that before")
        await git(shop, "add", ".")
        await git(shop, "commit", "-q", "-m", "one")
        try "mine\n".write(to: web.appendingPathComponent("a.ts"), atomically: true, encoding: .utf8)
        try "new\n".write(to: web.appendingPathComponent("c.ts"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: web.appendingPathComponent("node_modules/x"), withIntermediateDirectories: true)
        for name in ["index.js", ".env"] { try "x".write(to: web.appendingPathComponent("node_modules/x/" + name), atomically: true, encoding: .utf8) }
        facts = await LaterFacts.look(laterTask("Fix", web.path), keeping: kept, check: nil, distrust: nil, covered: true, host: nil, tool: tool)
        check(facts.there && facts.repository && facts.commit && facts.view && facts.fenceable && facts.uncommitted == 2, "A project that can have one is told, with what is not committed: \(facts)")
        let drafts = root.appendingPathComponent("drafts")
        try fm.createDirectory(at: drafts, withIntermediateDirectories: true)
        let loose = await LaterFacts.look(laterTask("x", drafts.path), keeping: kept, check: nil, distrust: nil, covered: true, host: nil, tool: tool), gone = await LaterFacts.look(laterTask("x", "/nowhere"), keeping: kept, check: nil, distrust: nil, covered: true, host: nil, tool: tool)
        check(!loose.repository && !gone.there, "So is a folder that is no repository, and one that is not there")
        check(await !LaterFacts.look(laterTask("x", house.path), keeping: kept, check: nil, distrust: nil, covered: true, host: nil, home: house.path, tool: tool).fenceable, "and the home folder, to which nothing can be kept")

        /// What the project's own side of the repository is, but for what a new worktree adds.
        func own() async -> [String] {
            [await git(shop, "status", "--porcelain"), await git(shop, "rev-parse", "HEAD"), await git(shop, "symbolic-ref", "HEAD"), await git(shop, "config", "--local", "--list"),
             (try? String(contentsOf: web.appendingPathComponent("a.ts"), encoding: .utf8)) ?? "", (try? Data(contentsOf: shop.appendingPathComponent(".git/index")).base64EncodedString()) ?? ""]
        }
        let before = await own()
        var task = laterTask("Fix the sum", web.path)
        let work = try await ground.make(task)
        check(work.branch == "later/fix-the-sum" && work.top != shop.path && work.folder == work.top + "/web" && work.base == before[1].trimmingCharacters(in: .whitespacesAndNewlines) && !work.used,
              "A task gets a worktree with a branch of its own, in the project's folder there")
        let copied = try String(contentsOfFile: work.folder + "/a.ts", encoding: .utf8)
        check(copied == "one\n" && !fm.fileExists(atPath: work.folder + "/c.ts") && fm.fileExists(atPath: work.folder + "/node_modules/x/index.js") && !fm.fileExists(atPath: work.folder + "/node_modules/x/.env"),
              "as the last commit has it, with what git leaves out and the check needs, and without the secrets in it")
        check(await own() == before, "The project's own files, index, branch and settings are as they were")
        check(await ground.changed(work) == [], "Nothing has changed there yet")
        try "two\n".write(toFile: work.folder + "/a.ts", atomically: true, encoding: .utf8)
        await git(URL(fileURLWithPath: work.top), "commit", "-q", "-a", "-m", "theirs")
        try "two\n".write(toFile: work.folder + "/b.ts", atomically: true, encoding: .utf8)
        try "x".write(toFile: work.folder + "/nov č.test.ts", atomically: true, encoding: .utf8)
        try "x".write(toFile: work.folder + "/node_modules/y", atomically: true, encoding: .utf8)
        check(await ground.changed(work).map(Set.init) == ["web/a.ts", "web/b.ts", "web/nov č.test.ts"], "What it changed is told, committed or not and new, without what git ignores")
        for unknown in [LaterTask.Work(top: "/nowhere", folder: "/nowhere", branch: "x", base: work.base), .init(top: work.top, folder: work.folder, branch: "x", base: String(repeating: "0", count: 40))] {
            check(await ground.changed(unknown) == nil, "and where git can't say, that is not taken for no change")
        }

        // The next try.
        let second = try await ground.make(task)
        check(second.branch == "later/fix-the-sum-2" && second.top != work.top && fm.fileExists(atPath: work.folder + "/nov č.test.ts"), "The next one with those words gets another, and the first stays as it is")
        task.work = second
        check(try await ground.make(task) == second, "A worktree in which nothing ran serves the next try")
        task.work?.used = true
        let third = try await ground.make(task)
        check(third.branch == "later/fix-the-sum-3", "One in which something ran does not")
        task.work = third
        await git(shop, "commit", "-q", "-a", "-m", "two")
        let fresh = try await ground.make(task)
        check(fresh.branch == "later/fix-the-sum-4" && fresh.base != third.base, "nor one that is behind the project's last commit")
        await git(shop, "branch", "later-x")
        let other = root.appendingPathComponent("ground/other")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try "x".write(to: other.appendingPathComponent("a"), atomically: true, encoding: .utf8)
        await git(other, "init", "-q")
        await git(other, "add", ".")
        await git(other, "commit", "-q", "-m", "one")
        await git(other, "branch", "later")
        check(try await ground.make(laterTask("Fix it", other.path)).branch == "later-fix-it", "A branch that is called later is no obstacle")
        let remotes = await git(shop, "for-each-ref", "refs/remotes"), commits = await git(shop, "log", "--oneline", "trunk").split(separator: "\n")
        check(remotes.isEmpty && commits.count == 2, "Nothing was merged or pushed")
        do {
            _ = try await LaterGround(tool: nil, needs: { _, _ in }).make(laterTask("Fix", other.path))
            check(false, "Without git there is no worktree")
        } catch { check(error == .worktree("git was not found on this Mac."), "Without git there is no worktree, and the row says why") }
    }
}

extension Tests {
    /// The person's yes for a project counts for a task's copy of it, while what can run something is the same there.
    fileprivate static func laterTrust(_ root: URL) async throws {
        guard let tool = Git.tool() else { return print("SKIP  Run Later's trust: this Mac has no git") }
        let base = root.appendingPathComponent("trust"), house = base.appendingPathComponent("house"), shop = base.appendingPathComponent("shop"), web = shop.appendingPathComponent("web")
        for folder in [house, web] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let values = ["HOME": house.path, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "PATH": "/usr/bin:/bin"]
        func git(_ words: String...) async {
            let said = await BenchProcess.run([tool, "-C", shop.path, "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=trunk"] + words, environment: values)
            if said?.ending.status != 0 { fatalError("FAILED: git \(words): \(said?.errors ?? "")") }
        }
        func write(_ text: String, _ path: String) throws {
            let file = URL(fileURLWithPath: path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        try write("{}", shop.path + "/.claude/settings.json")
        try write("echo hi", shop.path + "/.claude/hooks/format.sh")
        try write("a skill", web.path + "/.claude/skills/tidy/SKILL.md")
        try write("[mcp_servers]", shop.path + "/.codex/config.toml")
        try write("{}", shop.path + "/opencode.json")
        try write("shared", shop.path + "/tools/shared.md")
        try fm.createSymbolicLink(atPath: web.path + "/.claude/skills/shared", withDestinationPath: "../../../tools")
        await git("init", "-q"); await git("add", "."); await git("commit", "-q", "-m", "one")
        let homes = ChatFolderTrust.Homes(claude: house.appendingPathComponent(".claude.json"), codex: house.appendingPathComponent(".codex"), copilot: house.appendingPathComponent(".copilot"),
                                          qwen: house.appendingPathComponent(".qwen"), person: house.path)
        let suite = "shellstar-test-later-trust"
        guard let defaults = UserDefaults(suiteName: suite) else { return check(false, "Run Later's trust has a record of its own") }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let record = ChatFolderTrust.Record(defaults: defaults)
        let ground = LaterGround(tool: tool, shell: ChatShell(path: "/bin/sh", flags: []), environment: values, needs: { _, _ in })
        let work = try await ground.make(laterTask("Fix", web.path))
        func refusal(_ harness: String = "claude") -> LaterTrust.Refusal? { LaterTrust.refusal(harness, project: web.path, worktree: work.folder, homes: homes, record: record) }
        check(["claude", "codex", "opencode"].allSatisfy { refusal($0) == .unasked } && refusal("pi") == nil, "A project nobody has said yes for starts no task, where the harness has to be told")
        for harness in ["claude", "codex", "opencode"] { record.keep(ChatFolderTrust(harness: harness, folder: shop.path)) }
        check(["claude", "codex", "opencode"].allSatisfy { refusal($0) == nil }, "The yes for the project counts for its copy, where all that can run is the same: \(String(describing: refusal()))")

        // Each of them on its own, changed in the copy, and put back.
        for (harness, file) in [("claude", ".claude/settings.json"), ("claude", ".claude/hooks/format.sh"), ("claude", "web/.claude/skills/tidy/SKILL.md"), ("claude", "tools/shared.md"), ("codex", ".codex/config.toml"), ("opencode", "opencode.json")] {
            let path = work.top + "/" + file, before = try Data(contentsOf: URL(fileURLWithPath: path))
            try write("other", path)
            guard case .differs(let named)? = refusal(harness) else { check(false, "\(file) that differs starts nothing in \(harness): \(String(describing: refusal(harness)))"); continue }
            let words = LaterTrust.Refusal.differs(named).words(harness: harness, project: "web")
            check((file.hasPrefix(named) || file == "tools/shared.md") && words.hasPrefix(named + " in its worktree is not the one you trust"), "\(file) that differs keeps \(harness) from starting, and is named: \(named)")
            try before.write(to: URL(fileURLWithPath: path))
            check(refusal(harness) == nil, "and once it is the same again it starts (\(file))")
        }
        try write("new", work.top + "/.claude/hooks/more.sh")
        check(refusal() == .differs(".claude/hooks"), "One more there than in the project is not the same either")
        try fm.removeItem(atPath: work.top + "/.claude/hooks/more.sh")
        try write("mine alone", shop.path + "/.claude/hooks/more.sh")
        check(refusal() == nil, "and one more in the project does not matter")
        chmod(work.top + "/.claude/settings.json", 0)
        check(refusal() == .unreadable(".claude/settings.json"), "One that can't be read is not taken to be the same: \(String(describing: refusal()))")
        chmod(work.top + "/.claude/settings.json", 0o644)
        try fm.removeItem(atPath: work.top + "/.claude/hooks")
        try fm.createSymbolicLink(atPath: work.top + "/.claude/hooks", withDestinationPath: house.path)
        check(refusal() == .differs(".claude/hooks"), "Nor is a link that leads out of the copy")
        try fm.removeItem(atPath: work.top + "/.claude/hooks")
        check(refusal() == nil, "What is not in the copy runs nothing there")

        // A no, and a yes from elsewhere.
        try write("[projects.\"\(ChatFolderTrust.spellings(shop.path).last!)\"]\ntrust_level = \"untrusted\"\n", house.path + "/.codex/config.toml")
        check(LaterTrust.refusal("codex", project: web.path, worktree: work.folder, homes: homes, record: .init(defaults: UserDefaults(suiteName: suite + "-none")!)) == .refused, "A project Codex was told not to trust has no copy that it trusts")
        check(!LaterTrust.covers("claude", work.folder, homes: homes, record: record) && LaterTrust.covers("claude", shop.path + "/x", homes: homes, record: record) && LaterTrust.covers("pi", work.folder, homes: homes, record: record),
              "A folder above it that is trusted covers a copy, and so does a harness that is not asked about")

        // In the evening.
        let kept = Fence.Setting(.keepUnasked)
        func evening(_ covered: Bool = false) async -> LaterTrust.Refusal? {
            await LaterFacts.look(laterTask("Fix", web.path), keeping: kept, check: nil, distrust: nil, covered: covered, host: nil, tool: tool).distrust
        }
        check(await evening() == nil, "With all of it committed the list says nothing")
        try write("{\"hooks\":{}}", shop.path + "/.claude/settings.json")
        check(await evening() == .uncommitted(".claude/settings.json"), "Settings that are not committed are told before the night")
        check(await evening(true) == nil, "but not where the copy is trusted anyway")
        try fm.removeItem(atPath: web.path + "/.claude/skills/tidy/SKILL.md")
        await git("checkout", "-q", "--", ".claude/settings.json")
        check(await evening() == .uncommitted("web/.claude/skills/tidy/SKILL.md"), "nor is one forgotten that is deleted here and would be in the copy")
    }
}

/// The app, the Mac and the clock, for a night in a moment. The clock moves only while the list waits, by as much as it
/// waits, so that a run is the same every time, however busy this Mac is.
@MainActor final class LaterStage {
    /// What a task's chat does once it has its message, and how it rests then.
    struct Script {
        var steps: [(doing: LaterSight.Doing, seconds: TimeInterval)]
        var rest: LaterSight.Rest
        var changed: [String]?
        var done: @MainActor () -> Void
        /// How it goes in circles in its last step, and what it does once it was told what went wrong.
        var stuck: StuckFinding?
        var told: (steps: [(doing: LaterSight.Doing, seconds: TimeInterval)], rest: LaterSight.Rest)?
        init(_ steps: [(LaterSight.Doing, TimeInterval)], _ rest: LaterSight.Rest, changed: Int?, done: @escaping @MainActor () -> Void = {}) {
            self.steps = steps.map { ($0.0, $0.1) }
            self.rest = rest
            self.changed = changed.map { (0 ..< $0).map { "src/file\($0).ts" } }
            self.done = done
        }
    }
    @MainActor final class Chat: LaterChat {
        let task: LaterTask, work: LaterTask.Work, blocked: Bool, number: Int, script: Script
        /// When it was opened, in seconds since the stage began.
        let at: TimeInterval
        unowned let stage: LaterStage
        var sent: [String] = [], lines: [String] = [], ended = false, handed = false, instead: LaterSight?
        private var began: TimeInterval?, told = false

        init(_ stage: LaterStage, _ task: LaterTask, _ work: LaterTask.Work, _ blocked: Bool) {
            self.stage = stage
            self.task = task
            self.work = work
            self.blocked = blocked
            at = stage.awakeFor
            number = stage.opened.count + 1
            script = stage.scripts[task.name] ?? Script([(.working, 60)], .init(turn: "t"), changed: 1)
        }
        var session: String? { began == nil ? nil : "session-\(number)" }
        func sight() -> LaterSight {
            if let instead = instead ?? stage.instead { return instead }
            guard let began else { return LaterSight(doing: .resting(.init()), proof: stage.proof(stage.awakeFor - at), blocked: !stage.online) }
            var left = stage.awakeFor - began
            let proof = stage.proofLater(left), after = lines.isEmpty ? nil : script.told, steps = after?.steps ?? script.steps, slips = Set(lines.compactMap { AloneSlip.of($0) })
            for (place, step) in steps.enumerated() {
                if left < step.seconds { return LaterSight(doing: step.doing, proof: proof, blocked: !stage.online, stuck: after == nil && place == steps.count - 1 ? script.stuck : nil, told: slips) }
                left -= step.seconds
            }
            if !told { told = true; script.done() }
            return LaterSight(doing: .resting(after?.rest ?? script.rest), proof: proof, blocked: !stage.online, told: slips)
        }
        func tell(_ line: String) async -> Bool {
            await stage.hang("tell")
            guard !stage.silent else { return false }
            lines.append(line)
            began = stage.awakeFor
            return true
        }
        func send(_ message: String, _ files: [KeptComposer.File]) async -> Bool {
            await stage.hang("send")
            sent.append(message)
            began = stage.awakeFor
            return true
        }
        func handOver() { handed = true }
        func end() async -> Bool {
            if stage.stubborn { return false }
            ended = true
            return true
        }
    }

    let start = Date(timeIntervalSince1970: 1_798_000_000)
    lazy var date = start
    private(set) var awakeFor: TimeInterval = 0
    private var clock: TimeInterval = 0
    private var due: [(at: TimeInterval, act: @MainActor () -> Void)] = []

    var facts: [String: LaterFacts] = [:], scripts: [String: Script] = [:]
    /// What macOS says of a harness, by how long ago it was opened, and by how long ago it got its message.
    var proof: (TimeInterval) -> LaterProof = { _ in .holds }, proofLater: (TimeInterval) -> LaterProof = { _ in .holds }
    var online = false, stubborn = false, unwritable = false, silent = false
    /// What every chat is seen to do, whatever its script says.
    var instead: LaterSight?
    var openFault: LaterFault?
    var answers: (TimeInterval) -> Bool = { _ in true }
    var mac = LaterMac(free: 100_000_000_000)
    /// The steps that never answer, until they are released.
    var hangs: Set<String> = []

    private(set) var opened: [Chat] = [], awake: [Bool] = [], saved: [LaterList] = [], told: [String] = []
    /// The most chats that were at work at once.
    private(set) var together = 0
    private var grounds = 0

    func at(_ seconds: TimeInterval, _ act: @escaping @MainActor () -> Void) { due.append((seconds, act)) }
    func sleep(_ seconds: TimeInterval) { date += seconds; clock += seconds }
    func release() { hangs = [] }
    fileprivate func hang(_ step: String) async { while hangs.contains(step) { await Task.yield() } }

    var port: RunLater.Port {
        RunLater.Port(
            facts: { task in
                await self.hang("facts")
                return self.facts[task.folder] ?? LaterFacts(keeping: Fence.Setting(.keepUnasked), check: ProjectCheck(command: "npm test"))
            },
            ground: { task in
                await self.hang("ground")
                self.grounds += 1
                let top = "/work/worktrees/\(self.grounds)"
                return LaterTask.Work(top: top, folder: top, branch: task.branches[0], base: "abc")
            },
            open: { task, work, blocked throws(LaterFault) in
                await self.hang("open")
                if let fault = self.openFault { throw fault }
                let chat = Chat(self, task, work, blocked)
                self.opened.append(chat)
                self.together = max(self.together, self.opened.count { !$0.ended && $0.sight().doing != .asking })
                return chat
            },
            changed: { work in
                await self.hang("changed")
                return self.opened.last { $0.work == work || $0.work.top == work.top }?.script.changed
            },
            answers: { _ in
                await self.hang("answers")
                return self.answers(self.awakeFor)
            },
            mac: { _ in self.mac }, awake: { if self.awake.last != $0 { self.awake.append($0) } },
            save: { list in
                if self.unwritable { throw CocoaError(.fileWriteOutOfSpace) }
                self.saved.append(list)
            },
            tell: { self.told.append($0 + "|" + $1) },
            moment: { LaterMoment(date: self.date, awake: self.awakeFor, clock: self.clock) },
            pause: { time in
                let seconds = time / .seconds(1)
                self.date += seconds
                self.awakeFor += seconds
                self.clock += seconds
                for (index, one) in self.due.enumerated().reversed() where one.at <= self.awakeFor {
                    self.due.remove(at: index)
                    one.act()
                }
                // Everything here is on the main actor: what another step has to do is done by then.
                for _ in 0 ..< 12 { await Task.yield() }
            })
    }

    /// A list with these tasks, once it knows what each needs.
    func list(_ tasks: [LaterTask], _ settings: LaterSettings = LaterSettings(hour: nil)) async -> RunLater {
        let later = RunLater(LaterList(tasks: tasks, settings: settings), port: port)
        later.look()
        while later.ready.count < tasks.count { await Task.yield() }
        return later
    }
    func pump(_ times: Int) async { for _ in 0 ..< times * 20 { await Task.yield() } }
    /// Goes on until something is so. Bounded by the stage's own time, a week of it.
    func until(_ done: () -> Bool) async {
        var idle = 0, last = awakeFor
        while !done() {
            await Task.yield()
            idle = awakeFor == last ? idle + 1 : 0
            last = awakeFor
            guard awakeFor < 7 * 86_400, idle < 1_000_000 else { fatalError("FAILED: Run Later: a night that does not end, after \(awakeFor) s") }
        }
    }
    func night(_ later: RunLater, start: Bool = true) async {
        if start { later.start() }
        await until { !later.running }
    }
}

private extension LaterResult.Kind {
    static func of(_ rest: LaterSight.Rest, changed: [String]?) -> LaterResult.Kind { LaterResult.of(rest, changed: changed, folder: "/work/shop") }
}
