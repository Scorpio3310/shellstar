import AppKit
import Foundation
import SwiftUI
import Synchronization

// The Harness Benchmark's presentation: tiers and their estimates, several models in one run, the figures per task
// solved, broken tests and test use, the advisor's sentences about them, Repeat the Close Calls and pass^k, and the
// questions a project's rows ask. No real harness runs here, and no engine.
extension Tests {
    static func benchMatrix(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("bench-matrix")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let work = try benchWorkSuite(root.appendingPathComponent("work"))
        benchMatrixPlan(work)
        benchMatrixFigures()
        benchMatrixAdvice()
        try benchMatrixSchemaOne()
        try await benchMatrixCoordinator(root)
        try await benchMatrixWindow(root, work: work)
    }

    // MARK: Pretend suites and results

    /// A suite of work with tiers, as WP-A writes it: Quick's four tasks, Standard's four more and Full's four more,
    /// each with the minutes it takes at the reference speed. Every task needs only sh.
    static func benchWorkSuite(_ folder: URL) throws -> BenchSuite {
        let tiers: [(BenchTask.Tier, [String])] = [
            (.quick, ["py-money-rounding", "ts-retry-backoff", "go-config-merge", "rs-parse-duration"]),
            (.standard, ["py-csv-dialect", "ts-date-range", "go-rate-limit", "sh-log-rotate"]),
            (.full, ["py-migrate-schema", "ts-feature-flag", "go-worker-pool", "rs-ring-buffer"]),
        ]
        var ids: [String] = []
        for (tier, tasks) in tiers {
            for (index, id) in tasks.enumerated() {
                ids.append(id)
                let place = folder.appendingPathComponent(id)
                for part in ["repo", "tests", "solution"] {
                    try fm.createDirectory(at: place.appendingPathComponent(part), withIntermediateDirectories: true)
                }
                try Data("Fix it.\n".utf8).write(to: place.appendingPathComponent("instruction.md"))
                let minutes = Double(2 + index) + (tier == .quick ? 0 : tier == .standard ? 2 : 5)
                try Data("""
                    {"id":"\(id)","title":"\(id)","version":1,"language":"sh","difficulty":"medium","tags":[],"timeout":900,"maxTurns":150,
                     "requires":["sh"],"protected":["tests/"],"kind":"bug","tier":"\(tier.rawValue)","order":\(ids.count),
                     "testCommands":["sh tests/run.sh"],"minutes":\(minutes),
                     "verify":{"command":["sh","hidden_tests/test.sh"],"timeout":300,"groups":["target","keep"]}}
                    """.utf8).write(to: place.appendingPathComponent("task.json"))
            }
        }
        let list = ids.map { "\"\($0)\"" }.joined(separator: ",")
        try Data(#"{"id":"work","version":1,"title":"Work","tasks":[\#(list)],"tiers":["quick","standard","full"],"default":true}"#.utf8)
            .write(to: folder.appendingPathComponent("suite.json"))
        return try BenchSuite.load(folder)
    }

    /// A run that failed and solved part, with the hidden tests' groups: target 2 of 5, nothing broken.
    static func benchPartial(_ run: BenchRun) -> BenchRun {
        var copy = run
        copy.verdict.tests = 6
        copy.verdict.total = 9
        copy.verdict.groups = [.init(name: "target", tests: 2, total: 5), .init(name: "keep", tests: 4, total: 4)]
        copy.regression = 0
        return copy
    }

    /// The sample on two models: `base` on its own model, and a smaller, quicker model after it, on which Pi solved
    /// five tasks, OpenCode two and Claude Code none. Runs say what they broke and how they used the tests.
    static func benchMatrixSample(_ base: BenchResult, second: String = "Qwen3-8B") -> BenchResult {
        var result = base
        let first = result.setup.model
        result.setup.models = [.init(id: first, window: result.setup.window, sizeBytes: 24_696_061_952),
                               .init(id: second, window: 40960, sizeBytes: 5_000_000_000)]
        result.runs = result.runs.map { run in
            var copy = run
            copy.model = first
            copy.memory.harnessPeak = run.harness == "claude" ? 420_000_000 : run.harness == "opencode" ? 310_000_000 : 150_000_000
            copy.regression = run.harness == "claude" && run.task == result.suite.tasks[3] ? 2 : 0
            copy.testUse = BenchTestUse(runs: run.harness == "claude" ? 0 : 2, endedGreen: run.harness == "claude" ? nil : run.outcome == .passed,
                                        doneWhileRed: run.harness == "opencode" && run.outcome != .passed)
            return copy
        }
        let usage = BenchUsage(requests: 4, prompt: 7000, completion: 700, cached: 0, prefill: 8, generation: 20)
        for (index, task) in result.suite.tasks.enumerated() {
            for (harness, solved) in [("pi", 5), ("opencode", 2), ("claude", 0)] {
                var run = benchRun(task, harness, index < solved ? .passed : .failed, wall: 60, server: usage, firstPrompt: 1314)
                run.model = second
                if run.outcome == .failed { run.verdict.tests = 0 }
                if harness == "opencode" && index == 4 { run = benchPartial(run) }
                run.memory.modelPeak = 5_400_000_000
                run.memory.harnessPeak = harness == "claude" ? 400_000_000 : 160_000_000
                run.regression = harness == "claude" && index == 2 ? 3 : 0
                run.testUse = BenchTestUse(runs: harness == "claude" ? 0 : 1, endedGreen: harness == "claude" ? nil : run.outcome == .passed)
                result.runs.append(run)
            }
        }
        for index in result.harnesses.indices {
            let cold = result.harnesses[index].coldStart
            result.harnesses[index].coldStarts = [first: cold!, second: BenchColdStart(harness: result.harnesses[index].id, seconds: 6, promptTokens: cold?.promptTokens, ok: true)]
        }
        return result
    }

    /// Quick, once: four tasks of the suite of work, three harnesses, one model, with broken tests and test use.
    static func benchQuickSample(_ work: BenchSuite, model: String) -> BenchResult {
        let quick = work.tier(.quick)
        var result = benchSample()
        result.suite = .init(id: work.id, version: work.version, title: work.title, tasks: quick.tasks.map(\.id), tier: .quick)
        result.setup.model = model
        let usage = BenchUsage(requests: 6, prompt: 11000, completion: 1200, cached: 2000, prefill: 14, generation: 35)
        result.runs = []
        for (index, task) in quick.tasks.map(\.id).enumerated() {
            for harness in ["pi", "opencode", "claude"] {
                let solved = harness == "pi" ? index < 3 : harness == "opencode" ? index < 2 : index < 1
                var run = benchRun(task, harness, solved ? .passed : .failed, wall: harness == "claude" ? 260 : harness == "pi" ? 140 : 190,
                                   server: usage, firstPrompt: harness == "claude" ? 12007 : 1314)
                run.model = nil
                run.memory.harnessPeak = harness == "claude" ? 410_000_000 : 150_000_000
                if !solved && harness == "opencode" { run = benchPartial(run) }
                run.regression = harness == "claude" && index == 2 ? 4 : run.regression ?? 0
                if harness == "claude" && index == 2 { run.verdict.tests = 0 }
                run.testUse = BenchTestUse(runs: harness == "claude" ? 0 : 3, endedGreen: harness == "claude" ? nil : solved,
                                           doneWhileRed: harness == "opencode" && !solved)
                result.runs.append(run)
            }
        }
        return result
    }

    // MARK: The plan

    private static func benchMatrixPlan(_ work: BenchSuite) {
        let pi = BenchHarness.named("pi")!, opencode = BenchHarness.named("opencode")!
        let quick = work.tier(.quick)
        var plan = BenchPlan(suite: quick, harnesses: [pi, opencode], model: "A", window: 65536, sizeBytes: 20_000_000_000)
        check(plan.lineup == [BenchSetup.Model(id: "A", window: 65536, sizeBytes: 20_000_000_000)] && plan.cells(run: "r").allSatisfy { $0.run == "r" },
              "A plan of one model has that model alone, and its runs go in the run's own folder")
        plan.models = [.init(id: "A", window: 65536, sizeBytes: 20_000_000_000), .init(id: "B", window: 32768, sizeBytes: 10_000_000_000)]
        let cells = plan.cells(run: "r")
        check(cells.count == 16 && cells.prefix(8).allSatisfy { $0.model == "A" && $0.run == "r" && $0.window == 65536 }
              && cells.suffix(8).allSatisfy { $0.model == "B" && $0.run == "r/2" && $0.window == 32768 }
              && cells.map(\.order) == Array(1 ... 16)
              && cells.prefix(8).map { "\($0.task.id) \($0.harness.id)" } == cells.suffix(8).map { "\($0.task.id) \($0.harness.id)" }
              && BenchPlan.folder("r", model: 2) == "r/3",
              "Several models run one after another, each its whole set in the same order, each in a folder of its own")

        plan.closeCalls = ["ts-retry-backoff"]
        let close = plan.cells(run: "r")
        check(close.count == 24 && close.filter { $0.task.id == "ts-retry-backoff" && $0.model == "B" }.map(\.repeat) == [1, 1, 2, 2, 3, 3]
              && plan.repeats(of: "ts-retry-backoff") == 3 && plan.repeats(of: "py-money-rounding") == 1,
              "The close calls run twice more on every model, with every harness; the other tasks once")

        // Quick's minutes are 2, 3, 4 and 5: 14 minutes a harness at the reference speed.
        var one = BenchPlan(suite: quick, harnesses: [pi, opencode], model: "A", window: 65536)
        check(abs(one.estimate() - (2 * 14 * 60 + 8 * 15 + 2 * 120)) < 1
              && abs(one.estimate(speeds: ["A": Speed(generation: 35, prompt: 750)]) - (2 * 2 * 14 * 60 + 8 * 15 + 2 * 120)) < 1
              && abs(one.estimate(speeds: ["A": Speed(generation: 140)]) - (0.5 * 2 * 14 * 60 + 8 * 15 + 2 * 120)) < 1,
              "A task's minutes are its time at the reference speed, scaled by the model's measured speed, read and write alike")
        check(BenchPlan.slowness(Speed(generation: 7)) == 6 && BenchPlan.slowness(Speed(generation: 1000, prompt: 90000)) == 0.5
              && BenchPlan.slowness(nil) == nil && BenchPlan.slowness(Speed(generation: 0)) == nil,
              "How much slower than the reference a model is stays between half and six times")
        one.models = [.init(id: "A", window: 65536), .init(id: "B", window: 32768, sizeBytes: 10_000_000_000)]
        check(abs(one.estimate() - 2 * (2 * 14 * 60 + 8 * 15 + 2 * 120) - 25) < 1,
              "Several models add up, with the loading of each after the first")
        // Earlier runs of the same model, harness and task are what a run takes, and the speed they show sets the rest.
        var earlier = benchQuickSample(work, model: "A")
        earlier.runs = earlier.runs.filter { $0.task == "py-money-rounding" }
        let known = BenchPlan.speed(of: "A", in: [earlier])
        check(known.map { abs($0.generation - 1200.0 / 35) < 0.01 && abs(($0.prompt ?? 0) - 9000.0 / 14) < 0.01 } == true
              && BenchPlan.speed(of: "B", in: [earlier]) == nil,
              "A model's speed is read from the engine's count of earlier runs")
        let classic = BenchPlan(suite: work.tier(.quick), harnesses: [pi], model: "A", window: 65536)
        // Pi took 140 s on py-money-rounding and warmed up in 9 s; the other three tasks take 3, 4 and 5 minutes.
        check(abs(classic.estimate(history: [earlier], speeds: ["A": BenchPlan.reference]) - (140 + 12 * 60 + 4 * 15 + 9)) < 1
              && classic.estimate(history: [earlier]) > classic.estimate(),
              "Earlier runs of the same task and its warm-ups take the place of the minutes, and their slower speed scales the rest")
        var crashed = earlier
        crashed.runs = crashed.runs.map { run in
            var copy = run
            if copy.harness == "pi" { copy.outcome = .crashed; copy.wall = 0.6 }
            return copy
        }
        crashed.harnesses = crashed.harnesses.map { harness in
            var copy = harness
            if copy.id == "pi" { copy.coldStart = BenchColdStart(harness: "pi", seconds: 0.6, ok: false); copy.coldStarts = nil }
            return copy
        }
        check(abs(classic.estimate(history: [crashed], speeds: ["A": BenchPlan.reference]) - (14 * 60 + 4 * 15 + 120)) < 1,
              "Runs that crashed and a warm-up that failed are not what the next run takes: the minutes and the usual warm-up stand")
        var hurried = classic
        hurried.patience = 0.01
        let ceiling = Double(hurried.suite.tasks.map(\.timeout).reduce(0, +)) * 0.01 + 4 * 15 + 9
        check(abs(hurried.estimate(history: [earlier], speeds: ["A": Speed(generation: 7)]) - ceiling) < 1,
              "No run is reckoned longer than its time limit, however slow the model: a Quick run of a slow model said 17 hours where 3 was the most it could take")
    }

    // MARK: The figures

    private static func benchMatrixFigures() {
        let matrix = benchMatrixSample(benchSample())
        let a = "Qwen3-Coder-30B", b = "Qwen3-8B"
        check(matrix.models == [a, b] && matrix.matrix && matrix.planned == 48 && matrix.done == 48 && matrix.runnable == 48
              && matrix.cell(of: matrix.runs[0]) != matrix.cell(of: matrix.runs.first { $0.model == b && $0.task == "t1" && $0.harness == "pi" }!),
              "A result of two models counts each model's cells apart, though a run's own name leaves the model out")
        let rows = BenchSummary.make(matrix)
        check(rows.map(\.id) == ["\(a)|pi", "\(a)|opencode", "\(a)|claude", "\(b)|pi", "\(b)|opencode", "\(b)|claude"]
              && BenchSummary.make(matrix, model: b).map(\.passed) == [5, 2, 0] && BenchSummary.pooled(matrix).map(\.passed) == [13, 8, 2]
              && rows.first { $0.id == "\(b)|pi" }?.coldStart?.seconds == 6 && rows.first { $0.id == "\(a)|pi" }?.coldStart?.seconds == 9,
              "The summary has a row per model and harness, model by model, each with its own warm-up")

        // Within a model, across the models, and pooled.
        let within = BenchStats.compare("pi", "claude", in: matrix, model: b), first = BenchStats.compare("pi", "claude", in: matrix, model: a)
        let pooled = BenchStats.compare("pi", "claude", in: matrix)
        let models = BenchStats.compareModels(a, b, harness: "pi", in: matrix), open = BenchStats.compareModels(a, b, harness: "opencode", in: matrix)
        check(first.wins == 6 && first.tasks == 8 && first.confidence == .clear && within.wins == 5 && within.losses == 0 && within.confidence == .likely
              && pooled.wins == 11 && pooled.tasks == 16 && pooled.confidence == .clear
              && models.wins == 3 && models.losses == 0 && models.tasks == 8 && models.confidence == .likely
              && open.wins == 4 && open.confidence == .likely,
              "Harnesses are compared within a model and over both, a task on each model a task of its own, and a harness's models against each other")
        check(BenchStats.confidence(gap: 4, tasks: 4, p: 0.125, repeated: true) == .tie && BenchStats.confidence(gap: 6, tasks: 6, p: 2.0 / 64, repeated: false) == .clear,
              "Over fewer than six tasks no gap is called, however often they ran; six to none is")

        // Time and tokens per task solved count the runs that failed.
        let single = BenchSummary.make(benchSample())
        let claude = single.first { $0.harness == "claude" }!, pi = single.first { $0.harness == "pi" }!
        check(claude.perSolved == 1200 && pi.perSolved == 103.5 && pi.tokensPerSolved == 9900 && claude.tokensPerSolved == nil
              && rows.first { $0.id == "\(b)|claude" }?.perSolved == nil,
              "Time per task solved is every run's time over the tasks solved; tokens likewise, unknown where a run lacks the count")
        var broke = benchRun("t1", "pi", .failed)
        broke.regression = 2
        var idle = benchRun("t1", "pi", .failed)
        idle.diff = BenchDiff(files: 0, added: 0, removed: 0)
        check(claude.failed == "4 tool errors, 2 out of time or turns" && single.first { $0.harness == "opencode" }?.failed == "2 wrong fix"
              && pi.failed.isEmpty && BenchStats.failure(broke) == .broke && BenchStats.failure(idle) == .gaveUp
              && BenchStats.failure(benchRun("t1", "pi", .crashed)) == .crashed && BenchStats.failure(benchRun("t1", "pi", .passed)) == nil
              && BenchExport.markdown(benchSample()).contains("Why runs failed: OpenCode, 2 wrong fix; Claude Code, 4 tool errors, 2 out of time or turns.\n"),
              "Why runs failed, per harness: out of time or turns, broke what worked, changed nothing, tool errors or a wrong fix")
        let front = BenchStats.front(rows).map(\.id)
        check(front == ["\(a)|pi", "\(b)|pi"], "The pairs no other beats at both success and time per task solved")

        let b8 = rows.first { $0.id == "\(b)|claude" }!, open8 = rows.first { $0.id == "\(b)|opencode" }!
        check(b8.measured == 8 && b8.regressions == 1 && b8.brokenTests == 3 && b8.brokeBuild == 1 && b8.testKnown == 8 && b8.tested == 0
              && open8.tested == 8 && open8.green == 2 && b8.harnessPeak == 400_000_000
              && BenchFormat.broke(b8) == "1 of 8" && BenchFormat.tested(b8) == "Never" && BenchFormat.tested(open8) == "8/8 · 2 green"
              && BenchFormat.broke(BenchSummary.make(benchSample())[0]) == "–" && BenchRow.memory(b8) == "381 MB" && BenchRow.memoryHelp(b8) == "The harness and what it started took up to 381 MB; the model took up to 5.0 GB in the engine",
              "Broken tests, test use and the harness's memory are counted per row, and unknown where no run says")
        // A task that asks for a failing test: its tests end red because they should, so it counts neither way.
        var aims = benchSample()
        aims.runs = aims.runs.map { run in
            var copy = run
            let aimsRed = run.task == aims.suite.tasks[0]
            copy.testUse = BenchTestUse(runs: 1, endedGreen: false, doneWhileRed: !aimsRed, aimsRed: aimsRed ? true : nil)
            return copy
        }
        let aimRows = BenchSummary.make(aims)
        check(!aimRows.isEmpty && aimRows.allSatisfy { row in
                  let counted = aims.runs.filter { $0.harness == row.harness && $0.task != aims.suite.tasks[0] }.count
                  return aims.runs.contains { $0.harness == row.harness && $0.task == aims.suite.tasks[0] }
                      && row.testKnown == counted && row.tested == counted && row.doneWhileRed == counted && row.green == 0
              },
              "A run of a task that asks for a failing test is left out of who ran the tests, ended green or said it was done while red")

        // pass^k: only where every task ran k times, by the unbiased estimate.
        var runs = [benchRun("t1", "pi", .passed, repeat: 1), benchRun("t1", "pi", .passed, repeat: 2), benchRun("t1", "pi", .passed, repeat: 3),
                    benchRun("t2", "pi", .passed, repeat: 1), benchRun("t2", "pi", .failed, repeat: 2), benchRun("t2", "pi", .passed, repeat: 3),
                    benchRun("t3", "pi", .passed)]
        check(BenchStats.passK(BenchStats.tally(runs)) == nil && BenchStats.passKNote(BenchStats.tally(runs)) == "pass^3 needs every task run 3 times; 1 of 3 ran once"
              && BenchStats.passK(BenchStats.tally(Array(runs.suffix(1)))) == nil,
              "pass^3 is not shown while a task ran once: it would be of the tasks run again alone")
        runs.removeLast()
        let three = BenchStats.passK(BenchStats.tally(runs)), two = BenchStats.passK(BenchStats.tally(runs), k: 2)
        check(three == .init(k: 3, all: 0.5, any: 1, tasks: 2) && two.map { abs($0.all - 2.0 / 3) < 1e-12 && $0.any == 1 } == true,
              "pass^3 of a task solved 3 of 3 and one 2 of 3 is 1/2; pass^2 is (1 + 1/3)/2; pass@k is 1")

        // A run that failed but solved part, and the close calls.
        let failed = benchRun("t1", "pi", .failed)
        var none = failed
        none.verdict.tests = 0
        var target = benchPartial(failed)
        check(BenchStats.partial(target) && BenchStats.partial(failed) && !BenchStats.partial(none) && !BenchStats.partial(benchRun("t1", "pi", .passed)),
              "A failed run that passed some of the target group's tests, or some tests, solved part")
        target.verdict.groups = [.init(name: "target", tests: 0, total: 5), .init(name: "keep", tests: 4, total: 4)]
        check(!BenchStats.partial(target), "Passing only the tests that passed before is not solving part")
    }

    /// The close calls: tasks where the harnesses split, a harness split across models, or a run solved part.
    private static func benchCloseCalls() -> BenchResult {
        var result = benchSample()
        result.suite.tasks = ["t1", "t2", "t3", "t4", "t5"]
        result.harnesses = Array(result.harnesses.prefix(1)) + [result.harnesses[2]]
        func run(_ task: String, _ harness: String, _ passed: Bool) -> BenchRun {
            var run = benchRun(task, harness, passed ? .passed : .failed)
            if !passed { run.verdict.tests = 0 }
            return run
        }
        result.runs = [run("t1", "pi", true), run("t1", "claude", true),
                       run("t2", "pi", true), run("t2", "claude", false),
                       run("t3", "pi", false), run("t3", "claude", false),
                       run("t4", "pi", false), benchPartial(run("t4", "claude", false)),
                       run("t5", "pi", true), run("t5", "claude", false)]
        result.skipped = [BenchSkip(task: "t5", reason: "Needs Node.js")]
        return result
    }

    // MARK: The advisor

    private static func benchMatrixAdvice() {
        let close = benchCloseCalls()
        check(BenchStats.closeCalls(close) == ["t2", "t4"], "The close calls: where the harnesses split or a run solved part, not a task left out")
        var across = close
        across.setup.models = [.init(id: "A"), .init(id: "B")]
        across.runs = close.runs.map { var copy = $0; copy.model = "A"; return copy }
            + [benchRun("t3", "pi", .passed), benchRun("t3", "claude", .passed)].map { var copy = $0; copy.model = "B"; return copy }
        check(BenchStats.closeCalls(across) == ["t2", "t3", "t4"], "A task one harness solved on one model and not on another is a close call too")

        // Quick, once: no gap in success can be called, and the advisor says so plainly.
        let quick = benchQuickSample(try! benchWorkSuite(fm.temporaryDirectory.appendingPathComponent("bench-quick-" + UUID().uuidString)), model: "M")
        let advice = BenchAdvisor.advise(quick)
        let texts = advice.map(\.text)
        check(advice.first?.kind == .best && advice.first?.confidence == .tie
              && texts.contains("With 4 tasks, no gap in success can be called, however often each runs: the test is over tasks, and it takes at least 6 that "
                                + "one solved more often than the other. What this run tells is time, tokens, broken tests and tool fit. "
                                + "To tell success apart, run Standard or Full: more tasks help more than more runs.")
              && !BenchAdvisor.advise(benchSample()).contains { $0.kind == .power },
              "Quick can never call a gap in success, however often it runs, and the advisor says what it does tell")
        var quickThree = quick
        quickThree.settings.repeats = 3
        quickThree.runs = quick.runs.flatMap { run in (1 ... 3).map { number in var copy = run; copy.repeat = number; return copy } }
        check(BenchAdvisor.advise(quickThree).contains { $0.kind == .power } && BenchAdvisor.advise(quickThree).first?.confidence == .tie,
              "Nor does Quick run three times: its repeats are of four tasks")
        check(texts.contains("Claude Code broke tests that passed before in 1 of 4 runs, 4 tests in all; after one of them no test passed at all, as if the code no longer loaded. Pi and OpenCode broke none."),
              "The advisor names the harness that broke what worked, and the build it broke")
        check(texts.contains("Pi ran the project's tests in 4 of 4 runs and ended green in 3; OpenCode ran them in 4 of 4 runs and ended green in 2; Claude Code never ran them. OpenCode in 2 runs said it was done while its own last test run was red."),
              "The advisor says who ran the project's tests, who ended green, and who said it was done while they failed")
        check(texts.contains { $0.hasPrefix("Per task solved, counting the time of the runs that failed, Pi took ") }
              && BenchAdvisor.advise(benchSample()).first { $0.kind == .cost }?.text.contains("Over the 8 tasks that all of them ran, Claude Code took 11.6× as long as Pi: harnesses that are alike differ as much less than one time in twenty.") == true,
              "Time per task solved weighs success against speed")
        // Where every run passed, there are no failed runs to count, and the line says on how many tasks one was slower.
        var solved = benchSample()
        solved.runs = solved.runs.map { run in
            var copy = run
            if copy.outcome.counts { copy.outcome = .passed }
            return copy
        }
        let pace = BenchAdvisor.advise(solved).first { $0.kind == .cost }
        let ids = solved.harnesses.map(\.id)
        let same = BenchAdvisor.slower(solved, ids[0], than: ids[0])
        check(pace.map { !$0.text.contains("counting") && ($0.line ?? "").hasPrefix("Per task solved, ") && !($0.line ?? "").contains("counting") } == true
              && (pace?.line ?? "").contains(", and longer on ") && (pace?.line ?? "").hasSuffix(" tasks.") && (pace?.line ?? "").count <= 125
              && same.slower == 0 && same.tasks >= 3,
              "With no run failed, time per task solved leaves failed runs out, and counts the tasks the slowest took longer on: \(pace?.line ?? "none")")

        let matrix = benchMatrixSample(benchSample())
        let both = BenchAdvisor.advise(matrix)
        let said = both.map(\.text)
        check(both.filter { $0.kind == .best }.count == 2 && said.contains { $0.hasPrefix("With Qwen3-8B, Pi solved 63% of 8 tasks") }
              && said.contains { $0.contains("Pi solved most on Qwen3-Coder-30B, 100% of 8 tasks; on Qwen3-8B 63%, likely fewer.") }
              && said.contains { $0.hasSuffix("Claude Code solved most on Qwen3-Coder-30B, 25% of 8 tasks; on Qwen3-8B 0%, a tie.") }
              && said.contains { $0.hasPrefix("No one pair is best at both: Pi on Qwen3-Coder-30B (100% of 8 tasks, ") }
              && said.contains("With Qwen3-Coder-30B, Claude Code made 16 malformed tool calls and 8 edits that did not apply in 8 runs. Pi made none: its tools suit Qwen3-Coder-30B better.")
              && !both.contains { $0.kind == .cost || $0.kind == .power },
              "Several models: the best on each, each harness's models against each other, and the pairs best at both")

        // The card: the few items that decide, each model's under its name, and no line that names a model again.
        let lead = BenchAdvisor.lead(both), lines = both.map { $0.line ?? $0.text }
        let whole = BenchAdvisor.groups(both, models: matrix.models, all: true)
        check(lead.count == BenchAdvisor.leading && lead.map(\.kind) == [.best, .best, .regressions, .tests, .overhead]
              && BenchAdvisor.groups(both, models: matrix.models, all: false).map(\.model) == [matrix.models[0], matrix.models[1], nil]
              && whole.map(\.model) == [matrix.models[0], matrix.models[1], nil] && whole.flatMap(\.items).count == both.count
              && whole[0].items.map(\.kind) == [.best, .overhead, .tools]
              && whole[0].items[1].line == "Claude Code reads 12K tokens before each task (27 s) to Pi's 1.3K, and took 3.0× as long on tasks both solved."
              && !lines.contains { line in matrix.models.contains { line.contains($0) } },
              "The card shows the winner on each model, what broke, test use and the prompt's cost first, under each model's name once")
        check(lines.contains("Pi solved every task, in a median 1 min 44 s; OpenCode is too close to call.")
              && lines.contains { $0.hasPrefix("Every harness did better on the first model: ") }
              && lines.contains { $0.hasPrefix("No pair beats Pi on the first model or Pi on the second model at both") }
              && lines.contains("Claude Code made 16 malformed tool calls and 8 edits that did not apply in 8 runs; Pi made none.")
              && BenchAdviceCard.offers(whole).count == Set(both.compactMap(\.harness)).count,
              "Each line is short, leaves the counts to the grid, and a harness is offered for the project once")
        check(BenchAdvisor.lead(advice).map(\.kind) == [.best, .regressions, .tests, .overhead, .power]
              && BenchAdvisor.groups(advice, models: [], all: true).map(\.model) == [nil]
              && texts.count == advice.count && advice.allSatisfy { ($0.line ?? $0.text).count <= 125 }
              && advice.contains { $0.line == "Claude Code broke tests that passed before in 1 of 4 runs, once every test; Pi and OpenCode broke none." }
              && advice.contains { $0.line == "Pi and OpenCode ran the tests every time, Claude Code never. OpenCode in 2 runs said it was done while its tests were red." }
              && advice.contains { $0.line == "With 4 tasks, no gap in success can be called, however often they run: run Standard or Full for that." }
              && advice.contains { $0.kind == .health && $0.line == "1 task was solved by every harness every time, and 1 by none: they tell no harness apart." },
              "A Quick result leads with its winner, what broke, test use and why no gap can be called, each in one line")

        // Three repeats, and the close calls run again.
        var three = benchSample()
        three.settings.repeats = 3
        three.runs = three.runs.filter(\.outcome.counts).flatMap { run in
            (1 ... 3).map { number in
                var copy = run
                copy.repeat = number
                if run.harness == "opencode" && number == 2 && run.task == "t1" { copy.outcome = .failed }
                return copy
            }
        }
        check(BenchAdvisor.advise(three).map(\.text).contains("Tasks solved in all 3 of 3 runs (pass^3), by the unbiased estimate over 8 tasks: "
                                                             + "Pi 100%, OpenCode 63% and Claude Code 25%. In at least one of 3 (pass@3): OpenCode 75%."),
              "With three repeats the advisor says pass^3, and pass@3 where a task was solved some of the time")
        let mixed = BenchSummary.make(three).first { $0.harness == "opencode" }
        check(abs((mixed?.rate ?? 0) - (5 + 2.0 / 3) / 8) < 1e-12 && mixed?.passK?.all == 0.625 && mixed?.passK?.any == 0.75 && BenchFormat.scope(mixed!) == "8 tasks, 3 runs each",
              "Its rate is the mean of each task's share: 5 tasks solved 3 of 3, one 2 of 3")
        var repeated = close
        repeated.state = .finished
        repeated.settings.closeCalls = ["t2", "t4"]
        check(BenchAdvisor.advise(repeated).contains { $0.kind == .repeats && $0.text.hasPrefix("The close calls were run 3 times: 2 of the 5 tasks")
                  && ($0.line ?? "").hasSuffix("each task still weighs the same.") && ($0.line ?? "").count <= 125 }
              && repeated.repeats(of: "t2") == 3 && repeated.repeats(of: "t1") == 1 && repeated.planned == 18,
              "A result whose close calls ran again says so, and counts their runs")
        // The close calls run again weigh no more than the other tasks: a task's share counts once, however often it ran.
        repeated.runs += [true, false].map { passed in
            var run = benchRun("t2", "claude", passed ? .passed : .failed, repeat: passed ? 2 : 3)
            if !passed { run.verdict.tests = 0 }
            return run
        }
        let weighed = BenchSummary.make(repeated).first { $0.harness == "claude" }
        check(weighed.map { abs(($0.rate ?? 0) - (1 + 1.0 / 3) / 5) < 1e-12 && $0.passK == nil && $0.passKNote == "pass^3 needs every task run 3 times; 4 of 5 ran once"
                  && BenchFormat.scope($0) == "5 tasks, 1–3 runs each" } == true,
              "A close call run three times counts as one task, and pass^3 waits until every task has three runs")
        // Two tasks: one solved in 100 s, and one that takes 1,000 s and was solved in one run of three.
        repeated.runs = [("t1", 1, 100.0, true), ("t2", 1, 1000, true), ("t2", 2, 1000, false), ("t2", 3, 1000, false)].map { task, number, wall, passed in
            benchRun(task, "claude", passed ? .passed : .failed, wall: wall, repeat: number,
                     server: BenchUsage(requests: 1, prompt: Int(wall)))
        }
        let timed = BenchSummary.make(repeated).first { $0.harness == "claude" }
        check(timed?.perSolved.map { abs($0 - 1100 / (1 + 1.0 / 3)) < 1e-9 } == true && timed?.wall == 3100
              && timed?.tokensPerSolved.map { abs($0 - 1100 / (1 + 1.0 / 3)) < 1e-9 } == true,
              "Its time and tokens per task solved weigh each task the same too: \(timed?.perSolved ?? 0) s, not 1,550")
    }

    // MARK: A result of schema 1

    private static func benchMatrixSchemaOne() throws {
        let old = try BenchArchive.decoder.decode(BenchResult.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/result-schema-1.json")))
        let rows = BenchSummary.make(old), markdown = BenchExport.markdown(old), csv = BenchExport.csv(old)
        check(old.models == [old.setup.model] && !old.matrix && rows.allSatisfy { $0.model == nil && $0.measured == 0 && $0.testKnown == 0 } && rows[0].harnessPeak == 182_000_000
              && BenchFormat.broke(rows[0]) == "–" && BenchFormat.tested(rows[0]) == "–" && rows.map(\.id) == old.harnesses.map(\.id)
              && markdown.hasPrefix("# Harness Benchmark: \(old.setup.model)") && !markdown.contains("## \(old.setup.model)")
              && csv.split(separator: "\n", omittingEmptySubsequences: false).count == old.runs.count + 4 + old.harnesses.count
              && old.suite.label == (old.suite.id == "core" ? "Classic" : old.suite.title) && old.planned == old.suite.tasks.count * max(old.settings.repeats, 1) * old.harnesses.count,
              "A result of schema 1 reads, sums up and exports as it did, its new figures unknown rather than zero")
        check(!BenchAdvisor.advise(old).contains { [.regressions, .tests, .models, .pair, .reliability].contains($0.kind) },
              "The advisor says nothing of broken tests or test use for a result that did not count them")
    }

    // MARK: The coordinator on two models

    private static func benchMatrixCoordinator(_ root: URL) async throws {
        let base = root.appendingPathComponent("coordinated")
        let suites = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Benchmark/Suites")
        var suite = try BenchSuite.load(suites.appendingPathComponent("core"))
        suite.tasks = suite.tasks.filter { $0.id == "py-paginate" }
        let stub = root.appendingPathComponent("stub-matrix.sh")
        try """
            #!/bin/sh
            tool=$1; shift
            task=$(basename "$(dirname "$(dirname "$PWD")")")
            case "$*" in *"Reply with OK."*) cat "$STUB_FIXTURES/$tool-ok.jsonl"; exit 0 ;; esac
            case "$tool" in
            pi) cat "$STUB_FIXTURES/pi-task.jsonl"; cp -R "$STUB_SUITE/$task/solution/." . ;;
            *) cat "$STUB_FIXTURES/opencode-task.jsonl" ;;
            esac
            """.write(to: stub, atomically: true, encoding: .utf8)
        let server = try StubServer(), outside = try StubServer()
        let asked = Mutex<[String]>([])
        let engine = BenchEngine(
            name: "Stub", port: server.port,
            launch: { tool, model in asked.withLock { $0.append("\(tool) \(model)") }; return ["/bin/sh", stub.path, tool, "--"] },
            reference: { _, model in "omlx/" + model }, catalog: { _ in Catalog(state: .empty) },
            load: { model in asked.withLock { $0.append("load " + model) }; return .done },
            unload: { model in asked.withLock { $0.append("unload " + model) }; return .done },
            busy: { 0 }, memory: { nil }, usage: { _ in BenchUsage(requests: 1) }, version: { "stub 2" })
        var runner = BenchRunner(engine: engine, shell: ChatShell(path: "/bin/zsh", flags: []), root: base,
                                 hidden: suite.tasks.map(\.hidden), keeping: .week, settle: .milliseconds(200))
        // No harness of this Mac is asked for its options.
        runner.options = { _, _, _ in [] }
        runner.environment = env.merging(["STUB_FIXTURES": fm.currentDirectoryPath + "/Tests/BenchFixtures", "STUB_SUITE": try benchAnswers(suite, in: root).path]) { $1 }
        let archive = BenchArchive(folder: base.appendingPathComponent("results"))
        let coordinator = BenchCoordinator(runner: runner, archive: archive)
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": nil]) }
        coordinator.versions = { $0 == "pi" ? "1.10.0" : "1.19.6" }
        coordinator.outside = ("127.0.0.1", outside.port)
        coordinator.idleStep = .milliseconds(50)
        var plan = BenchPlan(suite: suite, harnesses: [BenchHarness.named("pi")!, BenchHarness.named("opencode")!], model: "m1",
                             window: 32768, others: ["other"], unloadOthers: true)
        plan.models = [.init(id: "m1", window: 32768), .init(id: "m2", window: 16384)]
        coordinator.start(plan)
        await coordinator.settle()
        let done = coordinator.result!
        let log = asked.withLock { $0 }
        check(coordinator.phase == .finished && done.state == .finished && done.counted.count == 4
              && log == ["unload other", "load m1", "pi m1", "opencode m1", "pi m1", "opencode m1",
                         "unload m1", "load m2", "pi m2", "opencode m2", "pi m2", "opencode m2"]
              && done.runs.map { $0.model ?? "" } == ["m1", "m1", "m2", "m2"] && done.setup.models?.map(\.id) == ["m1", "m2"]
              && done.harnesses.allSatisfy { $0.coldStart?.ok == true && $0.coldStarts?["m1"]?.ok == true && $0.coldStarts?["m2"]?.ok == true }
              && fm.fileExists(atPath: base.appendingPathComponent(done.id + "/2/py-paginate").path)
              && BenchSummary.make(done, model: "m2").map(\.passed) == [1, 0],
              "Each model is loaded once, the one before unloaded, every harness warmed up on it, and its runs say their model"
              + (done.state == .finished ? ": \(log)" : ": \(done.problem ?? "")"))

        let again = BenchPlan.resuming(done, suites: [suite])
        let closing = BenchPlan.closing(done, suites: [suite])
        check(again?.models.map(\.id) == ["m1", "m2"] && again?.closeCalls == [] && closing?.closeCalls == ["py-paginate"]
              && closing?.cells(run: "x").count == 12 && BenchPlan.closing(done, suites: []) == nil,
              "A result of two models goes on with both, and its close calls make a plan of their own")
        asked.withLock { $0 = [] }
        coordinator.resume(done, plan: closing!)
        await coordinator.settle()
        let closed = coordinator.result!
        let rows = BenchSummary.make(closed, model: "m1")
        check(closed.state == .finished && closed.counted.count == 12 && closed.settings.closeCalls == ["py-paginate"]
              && asked.withLock { $0 } == ["load m1", "opencode m1", "pi m1", "pi m1", "opencode m1", "unload m1", "load m2",
                                           "opencode m2", "pi m2", "pi m2", "opencode m2"]
              && rows.map(\.passK) == [.init(k: 3, all: 1, any: 1, tasks: 1), .init(k: 3, all: 0, any: 0, tasks: 1)]
              && BenchPlan.closing(closed, suites: [suite]) == nil && archive.load(closed.id)?.settings.closeCalls == ["py-paginate"]
              && BenchAdvisor.advise(closed).contains { $0.kind == .reliability },
              "Repeat the Close Calls runs them twice more on each model, without warming up again, and pass^3 follows"
              + (closed.state == .finished ? "" : ": \(closed.problem ?? "")"))

        // Repeat Every Task: one more run of every task, with every harness on every model.
        let every = BenchPlan.everyTask(closed, suites: [suite])
        var five = closed
        five.settings.repeats = BenchPlan.mostRepeats
        check(every?.repeats == 2 && every?.closeCalls == ["py-paginate"] && every?.cells(run: "x").count == 16
              && BenchPlan.everyTask(five, suites: [suite]) == nil && BenchPlan.everyTask(done, suites: []) == nil,
              "Repeat Every Task makes a plan of one more repeat of every task, up to five")
        coordinator.resume(closed, plan: every!)
        await coordinator.settle()
        let more = coordinator.result!
        check(more.state == .finished && more.counted.count == 16 && more.settings.repeats == 2 && archive.load(more.id)?.settings.repeats == 2
              && BenchSummary.make(more, model: "m1").map { $0.passK?.k } == [4, 4],
              "It runs each task once more into the same result, and the result counts the repeat"
              + (more.state == .finished ? "" : ": \(more.problem ?? "")"))
    }

    // MARK: The window

    private static func benchMatrixWindow(_ root: URL, work: BenchSuite) async throws {
        let store = Store(root.appendingPathComponent("window-store"))
        var services = inert
        let listed = Harness.parse("  claude  Claude Code (installed)\n  opencode  OpenCode (not installed)\n  pi  Pi (installed)"
                                   + "\n  codex  Codex (not installed)\n  qwen  Qwen Code (not installed)\n  omp  Oh My Pi (not installed)"
                                   + "\n  goose  Goose (not installed)\n  vibe  Mistral Vibe (not installed)\n  copilot  Copilot CLI (not installed)\n  openclaw  OpenClaw (not installed)")
        services.harnesses = { _, _ in listed }
        let picker = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: services)
        let folders = ["shellstar", "coffee-store"].map { root.appendingPathComponent($0) }
        for folder in folders { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        picker.projects = folders.map { Project(path: $0.path, time: 1, pinned: false) }
        picker.path = folders[0].path
        picker.saved = [folders[0].path: large]
        picker.catalog = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        await picker.survey()
        let core = try BenchSuite.load(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Benchmark/Suites/core"))
        let archive = BenchArchive(folder: root.appendingPathComponent("window-results"))
        var runner = BenchRunner(engine: inertEngine)
        runner.root = root.appendingPathComponent("window-runs")
        let coordinator = BenchCoordinator(runner: runner, archive: archive)
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": nil]) }
        let model = BenchWindowModel(coordinator: coordinator, archive: archive, suites: [core, work], state: picker)
        await model.look()

        // The tiers, Quick first and chosen. The suite of before is there for its results alone.
        check(model.choices == [.quick, .standard, .full] && model.suiteChoice == .quick && model.title(.quick) == "Quick (4 tasks)"
              && model.title(.standard) == "Standard (8 tasks)" && model.title(.full) == "Full (12 tasks)"
              && model.detail(.quick).hasPrefix("4 tasks · about "),
              "The tiers are offered with their tasks and time, Quick chosen, and the suite of before no more")
        model.model = large
        let quick = model.plan
        check(quick?.tier == .quick && quick?.suite.id == "work" && quick?.suite.title == "Work" && quick?.suite.tasks.count == 4
              && quick?.harnesses.map(\.id) == ["claude", "pi"] && quick?.models == [],
              "Quick makes a plan of the suite of work's first four tasks")
        check(quick.map { abs($0.estimate(history: [], speeds: model.speeds) - (2 * 14 * 60 + 8 * 15 + 2 * 120)) < 1 } == true,
              "Its estimate is the tasks' minutes at the reference speed while the model's is not known")
        picker.speeds = [large: Speed(generation: 35, prompt: 750)]
        check(quick.map { abs($0.estimate(history: [], speeds: model.speeds) - (2 * 2 * 14 * 60 + 8 * 15 + 2 * 120)) < 1 } == true
              && model.estimate == "About 1 h", "and at the model's measured speed once it is")
        check(model.weak.hasPrefix("With 4 tasks, no gap in success can be called, however often each runs") && model.cautions.contains(model.weak)
              && model.power.isEmpty,
              "Before the start, Quick says plainly that it can't tell success apart")
        model.repeats = 3
        check(!model.weak.isEmpty, "Nor can three repeats of its four tasks")
        model.repeats = 1
        model.suiteChoice = .standard
        check(model.plan?.tier == .standard && model.plan?.suite.tasks.count == 8 && model.weak.isEmpty
              && model.power == "With 8 tasks run once, only gaps in success of about 85 points or more can be told from chance. More tasks help more than more runs.",
              "Standard has eight tasks, enough to call a gap, and the window says how large a one: \(model.power)")
        model.repeats = 3
        check(model.power.hasPrefix("With 8 tasks run 3 times, only gaps in success of about 55 points or more"), "Three runs of each narrow it")
        model.repeats = 1
        model.suiteChoice = .quick

        // A second model: the window runs both, one after another.
        model.include(medium, true)
        let both = model.plan
        check(model.lineup.map(\.id) == [large, medium] && both?.models.map(\.id) == [large, medium] && both?.model == large
              && both?.cells(run: "r").count == 16 && model.summary.hasPrefix("Runs on 2 models, one after another: loads \(large), then \(medium)")
              && model.summary.contains("on 4 tasks on each model: 16 runs"),
              "Compare With adds a model: the plan runs on each in turn, and the summary says so")
        model.include("mini", true)
        check(model.offers.first { $0.id == "claude" }?.reason == "Needs \(Catalog.size(Catalog.minimum)) context, more than mini has"
              && model.lineup.map(\.id) == [large, medium, "mini"],
              "A harness must fit every model chosen")
        model.include("mini", false)
        model.model = medium
        model.include(medium, false)
        check(model.lineup.map(\.id) == [medium] && model.more.isEmpty, "The first model is never also an added one")

        // Run Again on a result of two models and a tier sets up the same.
        var matrix = benchMatrixSample(benchQuickSample(work, model: large), second: medium)
        matrix.state = .finished
        model.runAgain(matrix)
        check(model.lineup.map(\.id) == [large, medium] && model.suiteChoice == .quick && model.selection == .new,
              "Run Again sets up the same models and tier")
        var classic = benchShippedSample(core, model: large)
        classic.suite.title = "Quick"
        classic.suite.tasks = Array(classic.suite.tasks.prefix(3))
        model.suiteChoice = .full
        model.runAgain(classic)
        check(model.suiteChoice == .quick && model.plan?.suite.id == "work" && model.lineup.map(\.id) == [large], "A result of Classic runs again with Quick")
        var whole = benchShippedSample(core, model: large)
        whole.state = .paused
        whole.runs.removeLast(2)
        check(classic.suite.label == "Classic Quick" && whole.suite.label == "Classic" && model.resumable(whole), "It keeps its name, and one that was paused goes on")

        // The questions from a project's rows.
        let harnesses = picker.page.harnessesQuestion, models = picker.page.modelsQuestion
        check(harnesses == BenchPreset(models: [large], harnesses: nil, tier: .quick, project: folders[0].path)
              && models == BenchPreset(models: [large, medium, "Qwen4-35B-A3B-Dflash2"], harnesses: ["claude"], tier: .quick, project: folders[0].path),
              "Compare Harnesses asks every harness on the project's model; Compare Models asks its harness on it and two more that suit it")
        model.apply(models!)
        check(model.lineup.map(\.id) == [large, medium, "Qwen4-35B-A3B-Dflash2"] && model.chosen == ["claude"] && model.suiteChoice == .quick
              && model.repeats == 1 && model.project == folders[0].path && model.plan?.models.count == 3,
              "A question sets the window up: its models, its harness and Quick")
        model.apply(harnesses!)
        check(model.lineup.map(\.id) == [large] && model.chosen == Set(BenchHarness.supported.map(\.id)) && model.harnesses.map(\.id) == ["claude", "pi"],
              "Compare Harnesses chooses every harness that can run")
        let delegate = AppDelegate(forceWindow: true, state: picker)
        delegate.front = { _, _ in }
        delegate.benchmark().coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": nil]) }
        picker.page.compareModels()
        let shown = delegate.benchmark()
        // The checks' app has no suites of its own: Quick where it is offered.
        check(shown.lineup.map(\.id) == [large, medium, "Qwen4-35B-A3B-Dflash2"] && shown.chosen == ["claude"]
              && shown.suiteChoice == (shown.choices.contains(.quick) ? .quick : shown.defaultChoice)
              && shown.project == folders[0].path && shown.selection == .new && delegate.benchmarkWindow != nil,
              "The Harness row's Compare Models for Claude Code… opens the window set up for it")
        picker.page.compareHarnesses()
        check(shown.lineup.map(\.id) == [large] && shown.chosen.count == BenchHarness.supported.count, "and Compare Harnesses on the model… for that")
        delegate.benchmarkWindow?.contentViewController = nil
        delegate.benchmarkWindow?.close()

        // Use <harness> for <project>, from a result.
        check(model.useTitle("pi") == "Use Pi for shellstar" && model.useTitle("claude") == nil && model.useTitle("opencode") == nil,
              "A result offers a harness to the project it was asked from, if it can start and is not the project's yet")
        model.use("pi")
        await picker.settled()
        check(picker.tool == "pi" && store.harnesses()[folders[0].path] == "pi" && model.notice == "shellstar now uses Pi." && model.useTitle("pi") == nil,
              "Use Pi sets the project's harness, as choosing it on the project's page does")
        model.project = folders[1].path
        model.use("pi")
        await picker.settled()
        check(picker.harness(in: folders[1].path).id == "pi" && picker.tool == "pi" && picker.path == folders[0].path,
              "A question asked for another project sets that project's harness, and the window shown stays")
        let advice = BenchAdvisor.advise(benchQuickSample(work, model: large))
        check(advice.first?.harness == nil && BenchAdvisor.advise(benchSample()).contains { $0.kind == .best && $0.harness == nil }
              && BenchAdvisor.advise(benchMatrixSample(benchSample())).contains { $0.kind == .best && $0.harness == "pi" },
              "Only a clear best is offered to the project: a tie is not")
    }

    // MARK: Pictures

    /// The window with several models and tiers: setting up with two models, a result of two models and three harnesses,
    /// a Quick result, a run under way on the second model, and a result of schema 1.
    static func renderBenchMatrix(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let folder = fm.temporaryDirectory.appendingPathComponent("bench-matrix-render-" + UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        let work = try benchWorkSuite(folder.appendingPathComponent("work"))
        let archive = BenchArchive(folder: folder.appendingPathComponent("results"))
        let shipped = BenchSuite.available(in: URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Benchmark/Suites"))
        let coordinator = BenchCoordinator(runner: BenchRunner(engine: inertEngine), archive: archive)
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": "/opt/homebrew/bin/node"]) }
        let model = BenchWindowModel(coordinator: coordinator, archive: archive, suites: shipped + [work], state: state)
        model.model = large
        model.include(medium, true)

        var matrix = benchMatrixSample(benchShippedSample(shipped[0], model: large), second: medium)
        matrix.id = "2026-12-15T03-00-00Z-2a3b"
        matrix.state = .finished
        matrix.started = Date(timeIntervalSince1970: 1_797_300_000)
        var quick = benchQuickSample(work, model: large)
        quick.id = "2026-12-15T07-30-00Z-5b6c"
        quick.started = Date(timeIntervalSince1970: 1_797_320_000)
        quick.state = .finished
        let old = try BenchArchive.decoder.decode(BenchResult.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/result-schema-1.json")))
        for result in [old, matrix, quick] { try archive.save(result) }
        model.reload()
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-Tiers-" + suffix, BenchWindow.size)
        // The setup to its end, with Hard chosen: what it is, how long it takes and its mark.
        model.suiteChoice = .hard
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-Hard-" + suffix, CGSize(width: BenchWindow.size.width, height: 1500))
        model.suiteChoice = .quick

        state.path = state.projects.first?.path ?? state.path
        model.project = state.path
        model.selection = .result(matrix.id)
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-Matrix-" + suffix, BenchWindow.size)
        try render(AnyView(BenchResultView(result: matrix, useTitle: model.useTitle).frame(width: 900)), "BenchMatrix-Whole-" + suffix,
                   NSHostingView(rootView: BenchResultView(result: matrix).frame(width: 900, height: 1500)).fittingSize)
        let card = BenchAdviceCard(advice: BenchAdvisor.advise(matrix), models: matrix.models, useTitle: model.useTitle, all: true).padding(20).frame(width: 900)
        try render(AnyView(card), "BenchAdvice-All-" + suffix, NSHostingView(rootView: card).fittingSize)

        model.selection = .result(quick.id)
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-Quick-" + suffix, BenchWindow.size)
        try render(AnyView(BenchResultView(result: quick, useTitle: model.useTitle).frame(width: 900)), "BenchQuick-Whole-" + suffix,
                   NSHostingView(rootView: BenchResultView(result: quick).frame(width: 900, height: 1400)).fittingSize)

        model.selection = .result(old.id)
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-Schema1-" + suffix, BenchWindow.size)

        var running = matrix
        running.id = "2026-12-15T09-30-00Z-4d5e"
        running.state = .running
        running.runs = running.runs.filter { $0.model == large } + running.runs.filter { $0.model == medium }.prefix(7)
        let cell = BenchRunner.Cell(run: running.id + "/2", task: shipped[0].tasks[2], harness: BenchHarness.named("opencode")!, model: medium, window: 40960)
        coordinator.pretend(running, phase: .running, current: cell, live: BenchLive(elapsed: 38, steps: [
            BenchStep(kind: .read, text: "report.py", at: 5),
            BenchStep(kind: .ran, text: "python3 -m pytest -q", result: "exit 1", failed: true, at: 19),
        ], calls: 6, harnessMemory: 160_000_000), model: medium)
        try archive.save(running)
        model.reload()
        model.selection = .result(running.id)
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-MatrixRunning-" + suffix, BenchWindow.size)
        coordinator.pretend(running, phase: .idle, current: nil, live: BenchLive())

        var run = quick.runs.first { $0.harness == "opencode" && $0.outcome == .failed }!
        run.steps = [BenchStep(kind: .read, text: "money.py", at: 4), BenchStep(kind: .edited, text: "money.py", at: 30),
                     BenchStep(kind: .ran, text: "sh tests/run.sh", result: "exit 1", failed: true, at: 52)]
        let detail = BenchRunDetail(run: run, result: quick, close: {})
        try render(AnyView(detail), "BenchRun-Partial-" + suffix, NSHostingView(rootView: detail).fittingSize)
    }
}
