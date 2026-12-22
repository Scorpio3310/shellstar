import AppKit
import SwiftUI

/// Made-up, likely results: up to eight models from 4B to 120B, four harnesses and the Standard tier of Work, with one to
/// three runs of each task. A letter is a run: P solved, F did part of it, N changed nothing, L was cut off, T ran out of time, B
/// broke what worked, E its edits did not apply, W answered in words, U its harness didn't start.
@MainActor enum BenchMadeUp {
    static let small = "Qwen3-4B-4bit", twelve = "Gemma4-12B-it-4bit", middle = "Qwen3.8-27B-oQ4e-mtp", large = "Qwen4-35B-A3B-oQ6e-mtp", huge = "gpt-oss-120b-4bit"
    static let sizes: [String: Double] = [small: 2.4, "Qwen3-8B-4bit": 4.6, twelve: 7.1, "Devstral-24B-4bit": 13.4, middle: 15.6, "GLM5-Flash-30B-A3B-4bit": 17.1, large: 28.4, huge: 62]
    static let letters: [String: [String]] = [
        small: ["F N F F", "T T N F", "F F W F", "N F N F", "P F F P", "P E E P", "F T E F", "F N W F", "P P F P", "N F N N", "N T N F"],
        twelve: ["P P F P", "P F T P", "P P F P", "F F N F", "P P P P", "P P E P", "P P T P", "P F F P", "P P P P", "F N F F", "T F T F"],
        middle: ["P P P P", "P P P P", "P P P P", "PPF PFF FFF PPF", "P P P P", "P P P P", "P P P P", "PPP PPF PFF PPP", "P P P P", "FFF FNF NTF FFF", "PFP FFT TFF PPF"],
        large: ["P P P P", "P P P P", "P P P P", "PPP PPP PPF PPP", "P P P P", "P P P P", "P P P P", "PPP PPP PPP PPP", "P P P P", "LPP PPP FFP PPP", "PPP PTP TPF PPP"],
        huge: ["P P P P", "P P P P", "P P P P", "PPP PPP PPP PPP", "P P P P", "P P P P", "P P P P", "PPP PPP PPP PPP", "P P P P", "PPP PFP PBP PPP", "PPP PPP PTT PPP"],
    ]
    static let like = ["Qwen3-8B-4bit": small, "Devstral-24B-4bit": middle, "GLM5-Flash-30B-A3B-4bit": large]
    static let harnesses = ["pi", "opencode", "claude", "codex"]
    static let five = [small, twelve, middle, large, huge]
    static let eight = [small, "Qwen3-8B-4bit", twelve, "Devstral-24B-4bit", middle, "GLM5-Flash-30B-A3B-4bit", large, huge]

    static func run(_ task: String, _ harness: String, _ model: String, _ number: Int, _ letter: Character, _ seed: Int, minutes: Double) -> BenchRun {
        let pace = 0.6 + Double((seed * 37) % 50) / 60, total = 11
        var wall = minutes * 36 * pace * (harness == "claude" ? 1.6 : 1), target = total, kept = 8, outcome = BenchOutcome.failed, files = 2
        var tools = BenchTools(calls: 24), use = BenchTestUse(runs: 3, endedGreen: true), stop = "stop", limit: String?
        switch letter {
        case "P": outcome = .passed
        case "F": target = 3 + seed % 5
        case "N": target = 0; files = 0; use.runs = 0; use.endedGreen = nil
        case "L": target = 0; files = 0; stop = "length"; use.runs = 1; wall = 402
        case "T": outcome = .timeout; limit = "time"; wall = 1200; target = 2; use.endedGreen = false
        case "B": kept = 6
        case "E": target = 0; tools.editFailed = 6; use.endedGreen = false; use.doneWhileRed = true
        case "W": target = 0; files = 0; tools.calls = 0; wall = 31
        default: outcome = .unstarted; target = 0; kept = 0; files = 0; wall = 1
        }
        var run = Tests.benchRun(task, harness, outcome, wall: wall, repeat: number, server: BenchUsage(requests: 22, prompt: 310_000, completion: 9_000, cached: 280_000, prefill: 20, generation: 90), limit: limit)
        run.verdict = BenchVerdict(passed: outcome == .passed, tests: target + kept, total: total + 8)
        run.verdict.groups = [.init(name: "target", tests: target, total: total), .init(name: "keep", tests: kept, total: 8)]
        run.regression = 8 - kept
        run.diff = BenchDiff(files: files, added: files * 9, removed: files * 4)
        run.tools = tools
        run.testUse = use
        run.stop = stop
        run.model = model
        run.nonce = String(format: "%06x", seed)
        run.steps = (1 ... 34).map { BenchStep(kind: .read, text: "Read module\($0).py") }
        run.sampling = [BenchSampling(maxTokens: 32_768, tools: 10)]
        return run
    }

    static func result(_ models: [String], _ suite: BenchSuite, harnesses chosen: [String] = harnesses, once: Bool = false, id: String) -> BenchResult {
        let tasks = suite.tier(.standard).tasks
        var result = Tests.benchSample(), seed = 0
        result.id = id
        result.runs = []
        result.setup.model = models[0]
        result.setup.sizeBytes = sizes[models[0]].map { Int($0 * 1e9) }
        result.setup.models = models.count > 1 ? models.map { .init(id: $0, window: 131_072, sizeBytes: sizes[$0].map { Int($0 * 1e9) }) } : nil
        result.suite = .init(id: suite.id, version: suite.version, title: suite.title, tasks: tasks.map(\.id), tier: .standard, preview: true)
        result.settings = .init(repeats: 1, patience: 1, maxTurns: 150, closeCalls: once ? nil : tasks.enumerated().filter { [3, 7, 9, 10].contains($0.offset) }.map(\.element.id))
        result.harnesses = chosen.map { BenchHarnessRecord(id: $0, name: Harness.named($0).name, version: "1.0", args: [], coldStart: BenchColdStart(harness: $0, seconds: 12, promptTokens: 4_000, ok: true)) }
        for model in models {
            for (row, task) in tasks.enumerated() {
                for (harness, runs) in zip(harnesses, (letters[like[model] ?? model] ?? [])[row].split(separator: " ")) {
                    for (index, letter) in runs.enumerated() {
                        seed += 1
                        // Not the same picture twice.
                        let turned: Character = like[model] != nil && seed % 7 == 3 ? (letter == "P" ? "F" : "P") : letter
                        if chosen.contains(harness), !once || index == 0 { result.runs.append(run(task.id, harness, model, index + 1, turned, seed, minutes: task.minutes ?? 5)) }
                    }
                }
            }
        }
        // The run the pictures open: part of a fix, with real tests' names and likely steps.
        for index in result.runs.indices where result.runs[index].id.hasPrefix("py-stockroom-transfer-drift/claude/") && result.runs[index].model == middle {
            result.runs[index].verdict.groups = [.init(name: "target", tests: 7, total: 11), .init(name: "keep", tests: 8, total: 8)]
            result.runs[index].verdict.results = ["cancel.CancelTest.test_the_lots_it_sent_go_back", "cancel.CancelTest.test_a_partly_received_transfer_sends_back_the_lots_still_on_their_way",
                                                  "lots.LotsTest.test_a_transfer_sends_the_lot_that_expires_first", "value.ValueTest.test_only_what_is_still_in_transit_counts"].map { .init(group: "target", status: .failed, id: $0) }
            result.runs[index].diff = BenchDiff(files: 1, added: 5, removed: 2)
            result.runs[index].steps += [BenchStep(kind: .edited, text: "Edited transfers.py"), BenchStep(kind: .ran, text: "Ran `python3 -m unittest tests.test_transfers`", result: "exit 0"), BenchStep(kind: .ran, text: "Ran `python3 -m unittest`", result: "exit 0")]
        }
        return result
    }
    static let notes = BenchNotes(change: """
        diff --git a/stockroom/services/transfers.py b/stockroom/services/transfers.py
        --- a/stockroom/services/transfers.py
        +++ b/stockroom/services/transfers.py
        @@ -177,8 +177,11 @@
                 if transfer.status != "draft":
                     transit = transit_bin(transfer.target)
                     for line in transfer.lines:
        -                lots.move(conn, line.sku, line.qty, transit, Location(transfer.source, line.bin),
        -                          reference=transfer.number, note="back from %s" % transfer.target)
        +                left = line.qty - line.received
        +                if left > 0:
        +                    home = Location(transfer.source, line.bin)
        +                    lots.move(conn, line.sku, left, transit, home,
        +                              reference=transfer.number, note="back from %s" % transfer.target)
                 transfer.status = "cancelled"
                 transfer_repo.update(conn, transfer)

        """, output: "FFF..F.........\nFAIL: test_the_lots_it_sent_go_back (cancel.CancelTest)\nAssertionError: Lists differ: [('L-0412', 80)] != [('L-0311', 120)]\n",
        words: "Cancelling now sends back only what is still on its way. All 342 tests pass.", thinking: false)
}

/// The pictures of what one sees of a benchmark's tasks: SHELLSTAR_RENDER_ONLY=benchsee draws these alone.
extension Tests {
    static func renderBenchSee(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let folder = fm.temporaryDirectory.appendingPathComponent("bench-see-" + UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        let archive = BenchArchive(folder: folder), suites = BenchSuite.available(in: URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Benchmark/Suites")), work = suites.first { $0.id == "work" }!
        let words = BenchWords.load(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Benchmark/Suites"))
        let coordinator = BenchCoordinator(runner: BenchRunner(engine: inertEngine), archive: archive)
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": "/opt/homebrew/bin/node"]) }
        let model = BenchWindowModel(coordinator: coordinator, archive: archive, suites: suites, state: state)
        let five = BenchMadeUp.result(BenchMadeUp.five, work, id: "2026-12-22T13-30-00Z-aa01"), eight = BenchMadeUp.result(BenchMadeUp.eight, work, id: "2026-12-22T13-30-00Z-aa08")
        for result in [five, eight] {
            try archive.save(result)
            for run in result.runs where run.id.hasPrefix("py-stockroom-transfer-drift/claude/") && run.model == BenchMadeUp.middle { archive.keep(BenchMadeUp.notes, of: run, in: result.id) }
        }
        model.reload()
        BenchTaskHead.checked = words
        defer { BenchTaskHead.checked = nil }
        func tasks(_ result: BenchResult, by: BenchTable.By = .models, only: String? = nil, order: BenchTable.Order? = nil, chosen: BenchTasksView.Chosen? = nil, now: BenchNow? = nil, notes: BenchNotes? = nil) -> AnyView {
            AnyView(BenchTasksView(result: result, tasks: model.tasks, now: now, notes: { _ in notes }, origins: nil, words: words, by: by, only: only, order: order, chosen: chosen))
        }
        let drift = BenchTasksView.Chosen(task: "py-stockroom-transfer-drift", column: BenchMadeUp.middle)
        let least = BenchWindow.minimum, content = CGSize(width: 950, height: 700), narrow = CGSize(width: least.width - 230, height: least.height - 52)

        model.selection = .result(five.id)
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-See-Window-" + suffix, BenchWindow.size)
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-See-Least-" + suffix, least)
        model.selection = .result(eight.id)
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-See-Eight-Least-" + suffix, least)
        model.page = .figures
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-See-Eight-Figures-" + suffix, least)
        model.page = .tasks

        try render(tasks(five, chosen: drift, notes: BenchMadeUp.notes), "BenchSee-Why-" + suffix, CGSize(width: 1000, height: 940))
        try render(tasks(five, by: .harnesses, only: BenchMadeUp.middle, chosen: .init(task: drift.task, column: "claude"), notes: BenchMadeUp.notes), "BenchSee-Harnesses-" + suffix, content)
        try render(tasks(five, order: .ability), "BenchSee-Ability-" + suffix, content)
        try render(tasks(five, chosen: drift, notes: BenchMadeUp.notes), "BenchSee-Narrow-" + suffix, narrow)
        try render(tasks(eight), "BenchSee-Eight-" + suffix, CGSize(width: 1000, height: 700))
        try render(tasks(BenchMadeUp.result([BenchMadeUp.middle], work, harnesses: ["pi"], once: true, id: "one")), "BenchSee-One-" + suffix, content)
        try render(tasks(BenchMadeUp.result([BenchMadeUp.middle], work, id: "harnesses")), "BenchSee-One-Model-" + suffix, content)

        // The 120B at its seventh task, and OpenCode that stopped starting with the 12B.
        var running = five
        let order = five.suite.tasks
        running.state = .running
        running.runs.removeAll { run in
            let place = order.firstIndex(of: run.task)!
            return run.model == BenchMadeUp.huge && (place > 6 || place == 6 && ["claude", "codex"].contains(run.harness))
        }
        for index in running.runs.indices where running.runs[index].model == BenchMadeUp.twelve && running.runs[index].harness == "opencode" && order.firstIndex(of: running.runs[index].task)! > 7 {
            running.runs[index] = BenchMadeUp.run(running.runs[index].task, "opencode", BenchMadeUp.twelve, 1, "U", index, minutes: 5)
        }
        let cell = BenchRunner.Cell(run: "x", task: work.tasks.first { $0.id == order[6] }!, harness: BenchHarness.named("claude")!, model: BenchMadeUp.huge)
        let now = BenchNow(phase: .running, current: cell, live: BenchLive(elapsed: 74, steps: [BenchStep(kind: .searched, text: "Searched calc_total"), BenchStep(kind: .edited, text: "Edited pricing.py"), BenchStep(kind: .ran, text: "Ran `python3 -m unittest`", result: "exit 1", failed: true),
                                                                                                BenchStep(kind: .edited, text: "Edited cart.py")], calls: 9, harnessMemory: 182_000_000), left: 4800)
        try render(tasks(running, now: now), "BenchSee-Running-" + suffix, content)

        var own = BenchMadeUp.result([BenchMadeUp.middle, BenchMadeUp.large], work, once: true, id: "own")
        own.suite = .init(id: "own", version: 1, title: "My Tasks", tasks: Array(own.suite.tasks.prefix(4)))
        own.runs = own.runs.compactMap { run in
            guard let place = own.suite.tasks.firstIndex(of: run.task) else { return nil }
            var run = run
            run.task = "own-\(place + 1)"
            run.verdict.groups = nil
            run.verdict.tests = nil
            run.verdict.total = nil
            run.regression = nil
            run.verdict.results = nil
            if run.outcome != .passed { run.verdict.problem = "The check: 1 of 13 tests failed." }
            return run
        }
        own.suite.tasks = (1 ... 4).map { "own-\($0)" }
        let names = ["Refuse codes that have ended", "Round the total to cents", "Sort the orders by date", "Say why a card was refused"]
        let mine = Dictionary(uniqueKeysWithValues: names.enumerated().map { ("own-\($0.offset + 1)", BenchTask(id: "own-\($0.offset + 1)", title: $0.element, version: 1, language: "", difficulty: "", timeout: 1, maxTurns: 1, verify: .init(command: ["npm test"], timeout: 1))) })
        try render(AnyView(BenchTasksView(result: own, tasks: mine, origins: "Tasks kept from chats with Pi may suit Pi.", words: words)), "BenchSee-Own-" + suffix, content)

        // What is real: a 4B in a virtual machine, and a result of the first schema.
        for (name, file) in [("Real", "result-quick-4b"), ("Old", "result-schema-1")] {
            let result = try BenchArchive.decoder.decode(BenchResult.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/\(file).json")))
            try render(tasks(result), "BenchSee-\(name)-" + suffix, content)
        }
        try render(AnyView(BenchTasksView(result: benchLeftOut(work.tasks.prefix(4).map(\.id)), tasks: model.tasks, anyway: {}, words: words)), "BenchSee-Left-" + suffix, content)
        let run = five.runs.first { $0.task == drift.task && $0.harness == "claude" && $0.model == BenchMadeUp.middle }!, sheet = BenchRunDetail(run: run, result: five, tasks: model.tasks, notes: { _ in BenchMadeUp.notes }, close: {})
        try render(AnyView(sheet.background(Color(nsColor: .windowBackgroundColor))), "BenchSee-Sheet-" + suffix, CGSize(width: 640, height: 662))
    }
}
