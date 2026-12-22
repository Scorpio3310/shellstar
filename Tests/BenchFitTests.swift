import Foundation
import Synchronization

// Whether a model has what the benchmark's tasks ask of it: time limits by its speed on this Mac, a context large enough,
// tool calls, and a warm-up each harness comes through. No real harness runs here, and no engine.
extension Tests {
    static func benchFit(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("bench-fit")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try benchFitPatience()
        benchFitWords()
        benchFitEffort()
        try await benchFitQuestion()
        try await benchFitCoordinator(root)
    }

    private static func fitSuite() throws -> BenchSuite {
        try BenchSuite.load(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Benchmark/Suites/core"))
    }

    // MARK: Time limits by a model's speed

    private static func benchFitPatience() throws {
        check([nil, 0.5, 1.4, 1.5, 2.4, 2.5, 6].map { BenchPlan.patience(slowness: $0) } == [1, 1, 1, 2, 2, 4, 4],
              "A model up to 1.5 times slower than the tasks' speed has their own limits, up to 2.5 times twice them, and a slower one four times")
        let suite = try fitSuite(), pi = BenchHarness.named("pi")!
        var plan = BenchPlan(suite: suite, harnesses: [pi], model: "quick", window: 262_144)
        plan.models = [.init(id: "quick", window: 262_144), .init(id: "slow", window: 262_144), .init(id: "new", window: 262_144)]
        // 70 tokens a second written and 1,500 read is the tasks' speed: a third of both is three times slower.
        plan.fit(speeds: ["quick": Speed(generation: 140, prompt: 3000), "slow": Speed(generation: 70.0 / 3, prompt: 500)], history: [])
        let each = Dictionary(grouping: plan.cells(run: "x"), by: \.model).mapValues { Set($0.map(\.patience)) }
        check(plan.bySpeed && plan.patience == 4 && each == ["quick": [1], "slow": [4], "new": [1]] && plan.slowness["new"] == nil,
              "Each model's runs have the limits its own speed asks for, and one whose speed isn't known the tasks' own until it is measured")
        plan.bySpeed = false
        plan.patience = 2
        check(Set(plan.cells(run: "x").map(\.patience)) == [2], "A Patience the person chose is every model's")

        // Without a measured speed, what earlier results counted: 7,000 tokens in 200 s are 35 a second, twice as slow.
        var past = benchSample()
        past.runs = [benchRun("t1", "pi", .passed, server: BenchUsage(requests: 9, prompt: 15000, completion: 7000, cached: 0, prefill: 20, generation: 200))]
        past.setup.model = "slow"
        var known = BenchPlan(suite: suite, harnesses: [pi], model: "slow", window: 262_144)
        known.fit(speeds: [:], history: [past])
        check(known.slowness["slow"].map { abs($0 - 2) < 0.01 } == true && known.patience == 2, "A model Shellstar has not measured goes by the speed of its earlier runs")

        // The estimate: no run is reckoned longer than the limit it has.
        var one = suite
        one.tasks = [suite.tasks[0]]
        one.tasks[0].minutes = 10
        one.tasks[0].timeout = 600
        var slow = BenchPlan(suite: one, harnesses: [pi], model: "slow", window: 262_144)
        let speeds = ["slow": Speed(generation: 70.0 / 3, prompt: 500)]
        let short = slow.estimate(speeds: speeds)
        slow.fit(speeds: speeds, history: [])
        check(abs(short - (600 + 15 + 120)) < 1 && abs(slow.estimate(speeds: speeds) - (1800 + 15 + 120)) < 1,
              "The estimate goes by the longer limit: 30 minutes for a task of 10 on a model three times slower, not its old limit")

        // A new model: its writing timed by two replies, its reading by the harnesses' own prompts.
        let measured = BenchPlan.speed(writing: 20, warm: BenchUsage(requests: 3, prompt: 20000, completion: 9, cached: 5000, prefill: 30, generation: 0.01))
        let brief = BenchPlan.speed(writing: 20, warm: BenchUsage(requests: 3, prompt: 100, completion: 9, cached: 0, prefill: 1, generation: 0.01))
        check(measured == Speed(generation: 20, prompt: 500) && brief == Speed(generation: 20) && BenchPlan.speed(writing: 20, warm: nil) == Speed(generation: 20)
              && BenchPlan.speed(writing: nil, warm: BenchUsage(requests: 3, prompt: 20000, completion: 9, cached: 0, prefill: 30, generation: 0.01)) == nil,
              "A new model's speed is what it was timed at, with its reading where the prompts were long enough")
        // The figures of a real one, in the macOS 27 VM: 20 tokens in 2.11 s cold and in 0.32 s warm, at 120 a second.
        check(BenchPace.speed(short: (16, 0.4), long: (272, 2.4)).map { abs($0 - 128) < 0.01 } == true && BenchPace.speed(short: (16, 0.4), long: (40, 0.6)) == nil
              && BenchPace.speed(short: (16, 0.4), long: (272, 0.4)) == nil,
              "What an engine takes for any reply doesn't count as slow writing, and replies too near each other tell nothing")
    }

    // MARK: The words, and the mark

    private static func benchFitWords() {
        guard let suite = try? fitSuite() else { return check(false, "The suite reads") }
        var plan = BenchPlan(suite: suite, harnesses: [BenchHarness.named("pi")!], model: "Qwen", window: 262_144)
        check(plan.patienceText.isEmpty && plan.narrow == nil, "Nothing is said of a Patience the person chose, nor of a large context")
        plan.fit(speeds: [:], history: [])
        check(plan.patienceText == "The time limits go by Qwen's speed on this Mac, which is measured once it is loaded.", "Before a new model is measured, that is said")
        plan.fit(speeds: ["Qwen": Speed(generation: 70 / 1.6, prompt: 1500 / 1.6)], history: [])
        check(plan.patienceText == "Each task has 2× its time limit: on this Mac Qwen is about 1.6 times slower than the limits were made for.",
              "The longer limit is said before the start, with why")
        plan.models = [.init(id: "Qwen", window: 32768), .init(id: "Gemma", window: 65536), .init(id: "Tiny")]
        plan.fit(speeds: ["Qwen": Speed(generation: 70, prompt: 1500), "Gemma": Speed(generation: 10, prompt: 100)], history: [])
        check(plan.patienceText == "Each model's time limits go by its speed on this Mac: Qwen 1× and Gemma 4×. Tiny is measured once loaded.",
              "With several models, each one's is said")
        check(plan.narrow?.hasPrefix("Qwen (32K) has a context under 64K. About half the runs of these tasks grow past that") == true,
              "A context under 64K is a caution, one of 64K or one nobody knows is not: \(plan.narrow ?? "")")

        // Small models: by the name, else by the file.
        let sizes = ["qwen3.5:9b", "Qwen4-35B-A3B-oQ4e-mtp", "gemma-4-e4b-it-4bit", "LFM3-1.7B-OptiQ-4bit", "NemoChonk-Nano-95B-A7B-Preview-oQ4e", "gpt-oss:20b"]
            .map { BenchPlan.billions(.init(id: $0)) }
        check(sizes == [9, 35, 4, 1.7, 95, 20] && BenchPlan.billions(.init(id: "inkling-2-mini")) == nil
              && BenchPlan.billions(.init(id: "inkling-2-mini", sizeBytes: 16_800_000_000)).map { $0 > 25 && $0 < 32 } == true,
              "A model's size is read from its name, not the active part of its experts, and reckoned from its file where the name is silent: \(sizes)")
        plan.models = [.init(id: "qwen3.5:9b"), .init(id: "Qwen4-35B-A3B")]
        let warned = plan.small
        plan.models = [.init(id: "Qwen4-35B-A3B"), .init(id: "gemma-4-26b-a4b-it-4bit")]
        check(warned == "qwen3.5:9b is a small model for these tasks: in our own tests a 4B solved none of Quick or Classic." && plan.small == nil,
              "A small model is told of before the start, a larger one not")

        var result = benchSample()
        let tasks = result.suite.tasks.map { BenchProvenance.Task(id: $0, sha256: String(repeating: "a", count: 64), maxTurns: 80, timeout: 600) }
        result.provenance = BenchProvenance(suite: String(repeating: "b", count: 64), tasks: tasks, prompt: "{instruction}", nonce: "six", patience: 2, turns: "proxy")
        var installed = ["sha256:core": String(repeating: "b", count: 64), "suite:core": "1"]
        for task in result.suite.tasks { installed["sha256:core/\(task)"] = String(repeating: "a", count: 64) }
        result.settings.patience = 2
        let hand = BenchProvenance.standing(result, installed: installed)
        result.settings.patienceBy = "speed"
        let speed = BenchProvenance.standing(result, installed: installed)
        check(hand?.standard == false && hand?.why.contains("Patience was 2×, chosen by hand") == true
              && speed?.standard == true && speed?.why.hasPrefix("Standard: Patience 2× for this Mac's speed, the same limit of turns") == true,
              "Limits by the model's speed are the same rule for everybody, so Standard; a Patience set by hand is Custom")
        check(BenchExport.markdown(result).contains("1 repeat, patience 2× for this Mac's speed\n"), "The Markdown says it")

        // Several models, and results side by side.
        result.setup.models = [.init(id: "Qwen", patience: 1, slowness: 0.8), .init(id: "Gemma", patience: 4, slowness: 3)]
        result.setup.model = "Qwen"
        result.note("Gemma") { $0.effort = "on" }
        check(result.patienceWords == "Patience 1× to 4× by each model's speed" && result.patience(of: "Qwen") == 1 && result.patience(of: "Gemma") == 4
              && result.settings.patience == 4 && result.settings.slowness == 3 && result.setup.effort == nil && result.facts(of: "Gemma").effort == "on"
              && BenchAdvisor.advise(result).contains { $0.kind == .limits && $0.text == "The time limits differed: Qwen 1× and Gemma 4×. Each had what its speed on that Mac asks for." },
              "A result keeps each model's limits, and says where they differed")
        var other = benchSample()
        check(BenchAdvisor.limits(of: [other, benchSample()]) == nil, "Two results with the same limits need no word")
        other.settings.patience = 2
        check(BenchAdvisor.limits(of: [other, benchSample()]) == "The time limits differed: Qwen3-Coder-30B 2× (chosen by hand) and Qwen3-Coder-30B 1×. "
              + "A longer limit lets a model finish what a shorter one cuts off.",
              "Two results whose limits differ say so when they are compared")
    }

    // MARK: Effort

    private static func benchFitEffort() {
        let claude = BenchSampling(request: ["model": "m", "thinking": ["type": "adaptive"], "output_config": ["effort": "high"]])
        let codex = BenchSampling(request: ["model": "m", "reasoning": ["effort": "low"]]), silent = BenchSampling(request: ["model": "m"])
        let off = BenchSampling(request: ["model": "m", "chat_template_kwargs": ["enable_thinking": false]])
        check(claude.reasoning == "high" && BenchSampling.effort([claude]) == "high" && BenchSampling.effort([codex, claude]) == "low"
              && BenchSampling.effort([silent]) == nil && BenchSampling.effort(nil) == nil && BenchSampling.effort([off]) == "off",
              "The effort a run asked for is read from Anthropic's requests as from OpenAI's, and a run that named none says so")
        let thinks = ModelTraits.omlx(type: "llm", family: "qwen4_moe", thinking: true, levels: ["off", "low", "high"], output: nil)
        let quiet = ModelTraits.omlx(type: "llm", family: "gemma4", thinking: false, levels: ["off", "on"], output: nil)
        check(thinks.unasked == true && quiet.unasked == false && ModelTraits.ollama(["thinking"], family: "").unasked == nil,
              "What a model does unasked is known where the engine says it")
    }

    // MARK: The two questions before the runs

    private static func benchFitQuestion() async throws {
        let server = try StubServer(), path = "POST /v1/chat/completions"
        func reply(_ written: Int) -> (Int, String) { (200, #"{"choices":[{"finish_reason":"length","message":{"role":"assistant","content":"class"}}],"usage":{"prompt_tokens":30,"completion_tokens":\#(written)}}"#) }
        server.queued.withLock { $0[path] = [reply(16), reply(272), reply(16), reply(272)] }
        let request = ToolProbe.Request(base: "http://127.0.0.1:\(server.port)", key: "k", route: .chat, model: "m")
        _ = await BenchPace.measure(request)
        let limits = server.bodies.withLock { $0 }.compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["max_tokens"] as? Int }
        check(limits == [16, 272, 16, 272], "A model's writing is timed by a short reply and a long one, twice: \(limits)")
        server.answers.withLock { $0[path] = (400, #"{"error":"no"}"#) }
        let refused = await BenchPace.measure(request)
        check(refused == nil, "An engine that refuses leaves the speed unknown")
        check(BenchPace.written(Data(#"{"usage":{"output_tokens":7}}"#.utf8)) == 7 && BenchPace.written(Data("{}".utf8)) == nil, "Each API's word for what was written is read")
        for route in [ToolProbe.Route.messages, .responses, .chat] {
            let body = (try? JSONSerialization.jsonObject(with: BenchPace.body(route, model: "m", limit: 16)) as? [String: Any]) ?? [:]
            check(body["model"] as? String == "m" && body["stream"] as? Bool == false
                  && (body["max_tokens"] ?? body["max_output_tokens"]) as? Int == 16 && (body["messages"] != nil) == (route != .responses),
                  "\(route.rawValue) is asked in its own words")
        }
    }

    // MARK: The coordinator

    private static func benchFitCoordinator(_ root: URL) async throws {
        let base = root.appendingPathComponent("coordinated")
        var suite = try fitSuite()
        suite.tasks = suite.tasks.filter { $0.id == "py-paginate" }
        // Nine seconds of work in a limit of six: only a longer limit solves it.
        suite.tasks[0].timeout = 6
        let stub = root.appendingPathComponent("stub-fit.sh")
        try """
            #!/bin/sh
            tool=$1; shift
            task=$(basename "$(dirname "$(dirname "$PWD")")")
            case "$*" in *"Reply with OK."*)
                [ -e "$STUB_LOG/broken-$tool" ] && { echo "$tool: no such option" >&2; exit 2; }
                cat "$STUB_FIXTURES/$tool-ok.jsonl"; exit 0 ;;
            esac
            [ -e "$STUB_LOG/slow" ] && /bin/sleep 9
            cat "$STUB_FIXTURES/$tool-task.jsonl"; cp -R "$STUB_SUITE/$task/solution/." .
            """.write(to: stub, atomically: true, encoding: .utf8)
        let log = root.appendingPathComponent("log")
        try fm.createDirectory(at: log, withIntermediateDirectories: true)
        func mark(_ name: String, _ on: Bool) {
            let file = log.appendingPathComponent(name)
            if on { fm.createFile(atPath: file.path, contents: nil) } else { try? fm.removeItem(at: file) }
        }
        let server = try StubServer(), outside = try StubServer()
        /// What each model answers the question with, in order; the last answer stays. And how fast each writes.
        let paces = Mutex<[String: Double]>([:])
        let answers = Mutex<[String: [ToolProbe.Result]]>([:]), asked = Mutex<[String]>([])
        /// Every start of a harness, warm-ups too, with its model.
        let started = Mutex<[String]>([])
        var engine = BenchEngine(
            name: "Stub", port: server.port, launch: { tool, model in
                started.withLock { $0.append("\(tool) \(model)") }
                return ["/bin/sh", stub.path, tool, "--"]
            }, reference: { _, model in "omlx/" + model },
            catalog: { _ in Catalog(state: .empty) }, load: { _ in .done }, unload: { _ in .done },
            busy: { 0 }, memory: { nil }, usage: { _ in BenchUsage(requests: 1) }, version: { "stub 2" })
        engine.question = { model in
            asked.withLock { $0.append(model) }
            return answers.withLock { all in
                guard var left = all[model], let first = left.first else { return .unreachable }
                if left.count > 1 { left.removeFirst(); all[model] = left }
                return first
            }
        }
        engine.pace = { model in paces.withLock { $0[model] } }
        var runner = BenchRunner(engine: engine, shell: ChatShell(path: "/bin/zsh", flags: []), root: base,
                                 hidden: suite.tasks.map(\.hidden), keeping: .week, settle: .milliseconds(200))
        // No harness of this Mac is asked for its options.
        runner.options = { _, _, _ in [] }
        runner.environment = env.merging(["STUB_FIXTURES": fm.currentDirectoryPath + "/Tests/BenchFixtures", "STUB_LOG": log.path,
                                          "STUB_SUITE": try benchAnswers(suite, in: root).path]) { $1 }
        let archive = BenchArchive(folder: base.appendingPathComponent("results"))
        let coordinator = BenchCoordinator(runner: runner, archive: archive)
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": nil]) }
        coordinator.versions = { _ in "1.10.0" }
        coordinator.outside = ("127.0.0.1", outside.port)
        coordinator.idleStep = .milliseconds(50)
        let pi = BenchHarness.named("pi")!, opencode = BenchHarness.named("opencode")!

        // A new model that writes 20 tokens a second, 3.5 times slower than the tasks' speed, and works for nine seconds
        // on a task of six.
        answers.withLock { $0 = ["slow": [.called]] }
        paces.withLock { $0 = ["slow": 20] }
        mark("slow", true)
        var plan = BenchPlan(suite: suite, harnesses: [pi], model: "slow", window: 262_144)
        plan.fit(speeds: [:], history: [])
        coordinator.start(plan)
        await coordinator.settle()
        let measured = coordinator.result!
        mark("slow", false)
        check(measured.state == .finished && measured.runs.map(\.outcome) == [.passed] && measured.settings.patience == 4 && measured.settings.patienceBy == "speed"
              && measured.settings.slowness == 3.5 && measured.setup.toolCheck == "called" && measured.provenance?.patience == 4 && asked.withLock { $0 } == ["slow"]
              && archive.load(measured.id)?.settings == measured.settings,
              "A model whose speed nobody knew is measured as it warms up, and its first task has the limit that speed asks for: "
              + "\(measured.runs.map(\.outcome)), \(measured.settings), \(measured.problem ?? "")")
        let again = BenchPlan.resuming(measured, suites: [suite])
        check(again?.bySpeed == true && again?.patience(of: "slow") == 4 && BenchPlan.anyway(measured, suites: [suite]) == nil,
              "A result that is gone on with keeps the limits its runs had, and one that left nothing out has nothing to run anyway")

        // Two models: one that makes no tool call is left out with every harness, and the other runs. OpenCode's warm-up
        // fails on it, and OpenCode is left out there.
        asked.withLock { $0 = [] }
        started.withLock { $0 = [] }
        answers.withLock { $0 = ["mute": [.noCall], "good": [.noCall, .called]] }
        mark("broken-opencode", true)
        plan = BenchPlan(suite: suite, harnesses: [pi, opencode], model: "mute", window: 262_144)
        plan.models = [.init(id: "mute", window: 262_144), .init(id: "good", window: 262_144)]
        plan.fit(speeds: [:], history: [])
        coordinator.start(plan)
        await coordinator.settle()
        let part = coordinator.result!
        let lines = BenchAdvisor.leftOut(part).map(\.line)
        check(part.state == .finished && part.counted.map { "\($0.model ?? "") \($0.harness)" } == ["good pi"] && part.runnable == 1 && part.done == 1
              && asked.withLock { $0 } == ["mute", "mute", "good", "good"] && started.withLock { $0 } == ["pi good", "opencode good", "opencode good", "pi good"]
              && part.facts(of: "mute").toolCheck == "none" && part.facts(of: "good").toolCheck == "called"
              && part.leftOut("pi", on: "mute") && part.leftOut("opencode", on: "mute") && part.leftOut("opencode", on: "good") && !part.leftOut("pi", on: "good"),
              "A model that makes no tool call, asked twice, costs no task's time, nor does a harness whose warm-up failed twice, and the rest runs: "
              + "\(part.runs.map(\.id)), \(asked.withLock { $0 }), \(started.withLock { $0 }), \(lines), \(part.problem ?? "")")
        check(lines.count == 2 && lines[0] == "Pi on mute and OpenCode on mute were left out: mute made no tool call when it was asked for one, twice. A harness can't work without them."
              && lines[1]?.hasPrefix("OpenCode on good was left out: ") == true && lines[1]?.contains("no such option") == true
              && BenchAdvisor.lead(BenchAdvisor.advise(part)).contains { $0.kind == .leftOut },
              "What was left out is said first, each reason once: \(lines)")

        // Run It Anyway: every cell runs, whatever the question and the warm-up say.
        let anyway = BenchPlan.anyway(part, suites: [suite])
        coordinator.resume(part, plan: anyway!)
        await coordinator.settle()
        let all = coordinator.result!
        check(anyway?.anyway == true && all.state == .finished && all.counted.count == 4 && !all.leftOut && all.runnable == 4,
              "Run It Anyway runs what was left out: \(all.runs.map(\.id)) \(all.problem ?? "")")

        // Everything left out is no result: it pauses with the reason, and Resume tries again.
        answers.withLock { $0 = ["mute": [.text]] }
        plan = BenchPlan(suite: suite, harnesses: [pi], model: "mute", window: 262_144)
        coordinator.start(plan)
        await coordinator.settle()
        let none = coordinator.result!
        check(none.state == .paused && none.runs.isEmpty && none.setup.toolCheck == "text"
              && none.problem?.hasPrefix("No task was run. Pi was left out: mute wrote its tool call as text, and Stub didn't read it as one.") == true,
              "A benchmark that left out everything pauses and says why: \(none.problem ?? "")")
        answers.withLock { $0 = ["mute": [.called]] }
        coordinator.resume(none, plan: BenchPlan.resuming(none, suites: [suite])!)
        await coordinator.settle()
        check(coordinator.result?.state == .finished && coordinator.result?.runs.map(\.outcome) == [.passed] && coordinator.result?.leftOut == false,
              "Resume asks the model again, and goes on when it answers right")

        // An answer that says nothing of the model refuses nobody.
        for unclear in [ToolProbe.Result.timeout, .truncated, .refused(400, "no tools here"), .malformed("x"), .unreachable] {
            asked.withLock { $0 = [] }
            answers.withLock { $0 = ["odd": [unclear]] }
            coordinator.start(BenchPlan(suite: suite, harnesses: [pi], model: "odd", window: 262_144))
            await coordinator.settle()
            check(coordinator.result?.runs.map(\.outcome) == [.passed] && coordinator.result?.setup.toolCheck == nil && asked.withLock { $0 } == ["odd"],
                  "A question that ended with \(unclear) leaves nobody out")
        }
    }
}
