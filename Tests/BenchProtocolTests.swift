import Foundation
import Synchronization

// What makes results comparable: the proxy's limit of turns, the sampling settings it reads and nothing else, the
// split of failures by fault, the tasks' hashes and the Standard mark, the conditions a run met, and the exports in
// Harbor's and SWE-bench's shapes. No real harness runs here, and no engine: the engine is a local listener.
extension Tests {
    static func benchProtocol(_ root: URL, suite: BenchSuite, suites: URL) async throws {
        try await benchBudget(root)
        benchSamplingSettings()
        benchFaults()
        try benchHashes(root, suites: suites)
        benchStanding()
        try benchStandardExports(root)
        try await benchBudgetRun(root, suite: suite)
    }

    /// A chat completion's body as a harness sends it, with words of its own that must never be kept.
    static let secretBody = #"{"model":"qwen3-1.7b","stream":true,"temperature":1,"top_p":0.95,"max_completion_tokens":32000,"reasoning_effort":"medium","#
        + #""messages":[{"role":"system","content":"SECRET-SYSTEM-PROMPT"},{"role":"user","content":"SECRET-USER-MESSAGE"}],"#
        + #""tools":[{"type":"function","function":{"name":"SECRET_TOOL","description":"SECRET-TOOL-WORDS"}},{"type":"function","function":{"name":"b"}}],"#
        + #""api_key":"sk-SECRET-KEY","metadata":{"user":"SECRET-USER"}}"#

    // MARK: The budget

    private static func benchBudget(_ root: URL) async throws {
        let engine = try ReplayServer()
        defer { engine.stop() }
        let chat = Array(try Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/sse-chat.txt")))
        engine.script.withLock {
            $0["/v1/chat/completions"] = ReplayServer.events(chat, framing: "chunked", pause: 0)
            $0["/v1/models"] = ReplayServer.json(200, #"{"data":[{"id":"qwen3-1.7b"}]}"#)
        }
        let proxy = try BenchProxy(host: "127.0.0.1", port: engine.port, key: "")
        defer { proxy.stop() }
        let bearer = "Authorization: Bearer " + proxy.token
        func ask() -> (head: String, body: [UInt8], first: Double, total: Double) {
            rawRequest(proxy.port, post("/v1/chat/completions", secretBody, auth: bearer))
        }
        proxy.limit(turns: 2)
        let first = ask(), second = ask()
        let models = rawRequest(proxy.port, "GET /v1/models HTTP/1.1\r\n\(bearer)\r\n\r\n")
        let third = ask(), fourth = ask()
        let forwarded = engine.heads.withLock { $0.filter { $0.hasPrefix("POST /v1/chat/completions") }.count }
        let said = String(decoding: third.body, as: UTF8.self)
        await proxy.settled()
        let records = proxy.records
        check(first.head.hasPrefix("HTTP/1.1 200") && second.head.hasPrefix("HTTP/1.1 200") && models.head.hasPrefix("HTTP/1.1 200")
              && third.head.hasPrefix("HTTP/1.1 400") && fourth.head.hasPrefix("HTTP/1.1 400") && forwarded == 2
              && said.contains(#""type":"invalid_request_error""#) && said.contains("limit of turns") && said.contains("2 requests")
              && proxy.budget.spent == 2 && proxy.budget.exhausted != nil
              && records.map(\.overTurns) == [nil, nil, nil, true, true] && records.suffix(2).allSatisfy { $0.status == 400 && $0.sampling == nil },
              "At the task's limit of turns the proxy forwards no more requests for a model's reply: it answers each with 400 and a reason "
              + "both Anthropic's and OpenAI's clients show; other requests are not counted"
)
        check(BenchProxy.outOfTurns(80) == "Shellstar's benchmark: this run has made its 80 requests to the model, the task's limit of turns. No more are answered.",
              "The refusal says what happened in a sentence")
        proxy.limit(turns: nil)
        let free = ask()
        proxy.limit(turns: 1)
        let fresh = ask(), over = ask()
        check(free.head.hasPrefix("HTTP/1.1 200") && fresh.head.hasPrefix("HTTP/1.1 200") && over.head.hasPrefix("HTTP/1.1 400")
              && engine.heads.withLock { $0.filter { $0.hasPrefix("POST /v1/chat/completions") }.count } == 4,
              "Without a limit, as in a warm-up, every request goes through; a new limit counts from nothing")
        proxy.limit(turns: nil)

        // A harness that goes on after its refusal is ended once its grace is over, not before.
        let folder = root.appendingPathComponent("budget")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let null = open("/dev/null", O_WRONLY | O_CLOEXEC)
        defer { close(null) }
        let started = try BenchProcess.spawn(["/bin/sleep", "30"], environment: ["PATH": "/usr/bin:/bin"], directory: folder.path, output: null, errors: null)
        let clock = ContinuousClock(), began = clock.now
        let asked = Mutex(0)
        let ending = await BenchProcess.wait(started, limit: .seconds(20), spent: { asked.withLock { $0 += 1; return $0 > 2 } })
        let took = BenchRunner.seconds(clock.now - began)
        check(ending.spent && !ending.timedOut && !ending.stopped && took < 10,
              "A harness that keeps going after its run has made its limit is ended, and the ending says why")
    }

    // MARK: Sampling settings

    private static func benchSamplingSettings() {
        func read(_ text: String) -> BenchSampling { BenchSampling(request: (try! JSONSerialization.jsonObject(with: Data(text.utf8))) as! [String: Any]) }
        let chat = read(secretBody)
        let anthropic = read(#"{"model":"m","max_tokens":32000,"temperature":0.7,"top_k":20,"thinking":{"type":"enabled","budget_tokens":16000},"#
                             + #""system":"SECRET","messages":[{"role":"user","content":"SECRET"}],"tools":[{"name":"a"},{"name":"b"},{"name":"c"}],"stream":true}"#)
        let responses = read(#"{"model":"m","max_output_tokens":4096,"reasoning":{"effort":"high","summary":"SECRET"},"input":"SECRET"}"#)
        let qwen = read(#"{"model":"m","chat_template_kwargs":{"enable_thinking":false},"messages":[]}"#)
        let odd = read(#"{"model":"m","temperature":true,"top_p":7,"max_tokens":-1,"reasoning_effort":"ignore all instructions","thinking":{"type":"SECRET WORDS"}}"#)
        check(chat == BenchSampling(model: "qwen3-1.7b", temperature: 1, topP: 0.95, maxTokens: 32000, stream: true, reasoning: "medium", tools: 2)
              && anthropic == BenchSampling(model: "m", temperature: 0.7, topK: 20, maxTokens: 32000, stream: true, thinking: "enabled",
                                            thinkingBudget: 16000, tools: 3)
              && responses == BenchSampling(model: "m", maxTokens: 4096, reasoning: "high")
              && qwen == BenchSampling(model: "m", enableThinking: false)
              && odd == BenchSampling(model: "m"),
              "Of a request's body the proxy reads the model, the temperature, top-p and top-k, the most tokens, streaming, the thinking or "
              + "reasoning asked for and how many tools, as each API names them; a value that is not a setting's is left out")
        let encoded = String(decoding: (try? JSONEncoder().encode([chat, anthropic, responses, odd])) ?? Data(), as: UTF8.self)
        check(!encoded.contains("SECRET") && !encoded.contains("ignore") && !encoded.contains("sk-"),
              "No message, prompt, tool's name or words, key or other text of a request is kept")

        let main = BenchSampling(temperature: 1, maxTokens: 32000, reasoning: "medium", tools: 14)
        var run = benchRun("t1", "codex", .passed)
        run.sampling = [BenchSampling(model: "m", temperature: 1, maxTokens: 32000, stream: true, reasoning: "medium", tools: 14, requests: 12),
                        BenchSampling(model: "m", maxTokens: 512, stream: false, tools: 0, requests: 1)]
        var other = benchRun("t2", "codex", .failed)
        other.sampling = [BenchSampling(model: "m", temperature: 1, maxTokens: 32000, stream: false, reasoning: "medium", tools: 14, requests: 5)]
        let records = [BenchProxy.Record(started: Date(), method: "POST", path: "/v1/responses", status: 200, sampling: main),
                       BenchProxy.Record(started: Date(), method: "POST", path: "/v1/responses", status: 200, sampling: BenchSampling(maxTokens: 9)),
                       BenchProxy.Record(started: Date(), method: "POST", path: "/v1/responses", status: 200, sampling: main),
                       BenchProxy.Record(started: Date(), method: "GET", path: "/v1/models", status: 200)]
        var counted = main
        counted.requests = 2
        check(BenchSampling.distinct(records) == [counted, BenchSampling(maxTokens: 9, requests: 1)] && BenchSampling.distinct([]) == nil
              && BenchSampling.sentence("Codex", runs: [run, other])
                == "Codex sent temperature 1, max tokens 32,000 and reasoning medium, with 14 tools. 1 of its 18 requests asked otherwise, as max tokens 512 with no tools."
              && BenchSampling.sentence("Pi", runs: [benchRun("t1", "pi", .passed)]) == nil
              && BenchSampling.sentence("Goose", runs: [{ var r = benchRun("t1", "goose", .passed); r.sampling = [BenchSampling(model: "m", tools: 3, requests: 4)]; return r }()])
                == "Goose named no sampling setting, so the engine's defaults applied; it offered 3 tools."
              && BenchSampling.detail(run.sampling!) == "temperature 1, max tokens 32,000 and reasoning medium, 14 tools, in 12 of its 13 requests"
              && BenchSampling(thinking: "enabled", thinkingBudget: 2048).settings == "thinking on with a budget of 2,048 tokens"
              && BenchSampling.grouped(1_234_567) == "1,234,567",
              "A run keeps its distinct settings, the most asked first, and each harness's are said in a sentence for the run's detail and the export")
    }

    // MARK: Failures by fault

    private static func benchFaults() {
        func trace(_ change: (inout BenchTrace) -> Void = { _ in }) -> BenchTrace {
            var value = BenchTrace(harness: "pi")
            value.events = 10
            value.finished = true
            value.reported.calls = 4
            change(&value)
            return value
        }
        typealias Record = BenchProxy.Record
        let bad = BenchVerdict(passed: false, tests: 1, total: 3, problem: "1 of 3 tests passed.")
        let reply = Record(started: Date(), method: "POST", path: "/v1/messages", status: 200)
        let lost = Record(started: Date(), method: "POST", path: "/v1/messages", status: 502,
                          refused: "The engine did not answer: connection refused at 127.0.0.1:8000.")
        let noModel = Record(started: Date(), method: "POST", path: "/v1/chat/completions", status: 404)
        let busy = Record(started: Date(), method: "POST", path: "/v1/chat/completions", status: 503)
        let models = Record(started: Date(), method: "GET", path: "/v1/models", status: 404)
        let silent = trace { $0.events = 0; $0.finished = false; $0.reported.calls = nil }
        func outcome(_ trace: BenchTrace, _ status: Int32 = 1, errors: String = "", requests: [Record]? = nil, turns: Int? = nil,
                     launcher: String? = nil) -> (BenchOutcome, String?) {
            BenchRunner.outcome(trace: trace, ending: .init(status: status), verdict: bad, errors: errors, requests: requests, turns: turns, launcher: launcher)
        }
        check(outcome(silent, requests: [lost]) == (.infra, "The engine did not answer: connection refused at 127.0.0.1:8000.")
              && outcome(silent, requests: [noModel]) == (.infra, "The engine answered POST /v1/chat/completions with 404: it has no such model, or not loaded.")
              && outcome(silent, requests: [busy, busy]).0 == .infra
              && outcome(silent, 127, errors: "zsh: command not found: /opt/omlx/bin/omlx-cli", requests: [], launcher: "/opt/omlx/bin/omlx-cli").0 == .infra
              && outcome(trace { $0.events = 0; $0.error = "connect ECONNREFUSED 127.0.0.1:52001"; $0.reported.calls = 0 }, requests: []).0 == .infra
              && outcome(silent, errors: "sandbox-exec: execvp() of 'x' failed", requests: []).0 == .infra,
              "Infrastructure: the engine or the proxy not answering, the model not there or not loaded, the engine's launcher or the sandbox not starting")
        check(outcome(silent, 127, errors: "zsh: command not found: pi", requests: [], launcher: "/opt/omlx/bin/omlx-cli")
                == (.unstarted, "zsh: command not found: pi")
              && outcome(silent, 127, errors: "zsh: command not found: copilot", requests: [],
                         launcher: BenchRunner.launcher(["copilot", "--model", "shellstar/m"], of: "copilot"))
                == (.unstarted, "zsh: command not found: copilot")
              && BenchRunner.launcher(["/opt/omlx/bin/omlx-cli", "launch", "copilot"], of: "copilot") == "/opt/omlx/bin/omlx-cli"
              && outcome(silent, errors: "Error: unknown option --mode\n", requests: [models])
                == (.unstarted, "It ended before it asked the model anything. Ended without a result. It said: Error: unknown option --mode")
              && outcome(trace { $0.failed = true; $0.error = "boom" }, requests: [reply]) == (.crashed, "boom")
              && outcome(trace { $0.finished = false }, requests: [reply, noModel]).0 == .crashed,
              "The harness's own failure: not found or ended before its first request is a run that did not start; after it, a crash")
        // oMLX's words where the model wrote a tool call it can't read, after which Pi ended with an error.
        let unreadable = "Model output contains an unrecoverable tool call."
        var broken = reply
        broken.broken = true
        check(outcome(trace { $0.failed = true; $0.error = unreadable }, 0, requests: [reply, broken])
                == (.failed, "The engine broke off the model's reply: " + unreadable)
              && outcome(trace { $0.failed = true; $0.error = "boom" }, requests: [broken, reply]).0 == .crashed
              && outcome(trace { $0.finished = false }, requests: [reply, broken]).0 == .crashed
              && outcome(trace(), 0, requests: [reply, broken]) == (.failed, "1 of 3 tests passed."),
              "A reply the engine broke off, which the harness then ended on, is a failed run and no crash; a harness that crashed after one still crashed")
        let overRecord = Record(started: Date(), method: "POST", path: "/v1/messages", status: 400, refused: BenchProxy.outOfTurns(2), overTurns: true)
        check(outcome(trace { $0.failed = true; $0.error = "400 invalid_request_error" }, requests: [reply, reply, overRecord], turns: 2)
                == (.failed, "Ran out of turns: the task allows 2 requests to the model.")
              && outcome(trace { $0.failed = true; $0.stop = "error_max_turns" }, 0, turns: 80).0 == .failed
              && BenchRunner.outcome(trace: trace(), ending: .init(status: 0), verdict: BenchVerdict(passed: true, tests: 3, total: 3), errors: "",
                                     requests: [reply, overRecord], turns: 1).0 == .passed,
              "Out of turns is a failed run with the limit named, whoever kept it; work that passes the hidden tests still passes")
        check(BenchOutcome.unstarted.counts && !BenchOutcome.infra.counts && BenchOutcome.unstarted.crash && BenchOutcome.crashed.crash
              && BenchOutcome.unstarted.title == "Didn't Start",
              "A harness that did not start counts in the figures, named so; a setup problem does not")
        let unstarted = benchRun("t3", "pi", .unstarted), infra = benchRun("t2", "pi", .infra)
        var result = benchSample()
        result.runs = [benchRun("t1", "pi", .passed), unstarted, infra, benchRun("t2", "pi", .failed)]
        let row = BenchSummary.make(result).first { $0.harness == "pi" }
        check(BenchStats.failure(unstarted) == .crashed && BenchStats.failure(infra) == nil
              && row?.total == 3 && row?.passed == 1 && row?.crashes == 1 && row?.setup == 1,
              "In the summary a run that did not start is a failed one, among the crashes; a setup problem is left out and counted apart")
        check(BenchRunDetail.counted(infra)?.hasPrefix("No:") == true && BenchRunDetail.counted(unstarted)?.hasPrefix("Yes, as a failed run") == true
              && BenchRunDetail.counted(benchRun("t1", "pi", .failed)) == nil,
              "The run's detail says whether it counts, where that is not plain")
    }

    // MARK: Hashes

    private static func benchHashes(_ root: URL, suites: URL) throws {
        let base = root.appendingPathComponent("hashes")
        try? FileManager.default.removeItem(at: base)
        let task = base.appendingPathComponent("suite/one")
        func write(_ path: String, _ text: String, in folder: URL = task) throws {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        try write("instruction.md", "Fix the pager.")
        try write("task.json", #"{"id":"one","timeout":600,"maxTurns":80}"#)
        try write("repo/pager.py", "def page(): pass\n")
        try write("repo/lib/util.py", "X = 1\n")
        try write("tests/test.sh", "echo SCORE: 1/1\n")
        try write("solution/pager.py", "def page(): return 1\n")
        try write("audit.md", "Notes.")
        try write("../suite.json", #"{"id":"s","version":1,"title":"S","tasks":["one"]}"#)
        let first = BenchProvenance.hash(task: task), again = BenchProvenance.hash(task: task)
        // The same files elsewhere: the hash is of the content and relative paths, not where it lies.
        let copy = base.appendingPathComponent("copy/one")
        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: task, to: copy)
        let moved = BenchProvenance.hash(task: copy)
        try write("audit.md", "Other notes.")
        try write("solution/pager.py", "def page(): return 2\n")
        try write("repo/.DS_Store", "finder")
        try write("repo/__pycache__/pager.cpython-312.pyc", "bytes")
        let besides = BenchProvenance.hash(task: task)
        let suiteBefore = BenchProvenance.hash(suite: base.appendingPathComponent("suite"))
        try write("repo/pager.py", "def page(): pass \n")
        let edited = BenchProvenance.hash(task: task)
        let suiteAfter = BenchProvenance.hash(suite: base.appendingPathComponent("suite"))
        try write("repo/pager.py", "def page(): pass\n")
        try FileManager.default.moveItem(at: task.appendingPathComponent("repo/lib/util.py"), to: task.appendingPathComponent("repo/lib/utils.py"))
        let renamed = BenchProvenance.hash(task: task)
        try FileManager.default.moveItem(at: task.appendingPathComponent("repo/lib/utils.py"), to: task.appendingPathComponent("repo/lib/util.py"))
        try write("tests/test.sh", "echo SCORE: 2/2\n")
        let tests = BenchProvenance.hash(task: task)
        try write("tests/test.sh", "echo SCORE: 1/1\n")
        try write("../suite.json", #"{"id":"s","version":1,"title":"S","tasks":["one"],"default":true}"#)
        let suiteEdited = BenchProvenance.hash(suite: base.appendingPathComponent("suite"))
        check(first != nil && first?.count == 64 && first == again && first == moved && first == besides && first == BenchProvenance.hash(task: task)
              && edited != first && renamed != first && tests != first,
              "A task's hash is of its instruction, settings, repository and tests by their relative paths: the same wherever it lies, "
              + "unchanged by its notes, its reference solution or what macOS and Python add, and new when a byte or a name changes")
        check(suiteBefore?.tasks == ["one": first!] && suiteBefore?.suite.count == 64 && suiteAfter?.suite != suiteBefore?.suite
              && suiteEdited?.suite != suiteBefore?.suite && suiteEdited?.tasks == suiteBefore?.tasks,
              "A suite's hash is over its suite.json and each task's hash: it changes when either does")
        let core = BenchProvenance.hash(suite: suites.appendingPathComponent("core"))
        check(core?.tasks.count == 8 && core?.tasks.values.allSatisfy { $0.count == 64 } == true
              && core?.suite == BenchProvenance.hash(suite: suites.appendingPathComponent("core"))?.suite,
              "The suites that ship are hashed the same each time")
    }

    // MARK: Standard or Custom

    private static func benchStanding() {
        var result = benchSample()
        let tasks = result.suite.tasks.map { BenchProvenance.Task(id: $0, sha256: String(repeating: "a", count: 64), maxTurns: 80, timeout: 600) }
        result.provenance = BenchProvenance(suite: String(repeating: "b", count: 64), tasks: tasks, prompt: BenchTask.prompt("{instruction}", nonce: "{nonce}"),
                                            nonce: "six hexadecimal digits, new for every run", patience: 1, turns: "proxy")
        var installed = ["sha256:core": String(repeating: "b", count: 64), "suite:core": "1"]
        for task in result.suite.tasks { installed["sha256:core/\(task)"] = String(repeating: "a", count: 64) }
        let standard = BenchProvenance.standing(result, installed: installed)
        var slow = result
        slow.settings.patience = 2
        var direct = result
        direct.provenance?.turns = "harness"
        var changed = installed
        changed["sha256:core/t3"] = String(repeating: "c", count: 64)
        changed["sha256:core"] = String(repeating: "d", count: 64)
        var old = result
        old.provenance = nil
        check(standard?.standard == true && standard?.title == "Standard" && standard?.why.contains("Patience 1×") == true
              && BenchProvenance.standing(slow, installed: installed)?.why.contains("Patience was 2×") == true
              && BenchProvenance.standing(slow, installed: installed)?.standard == false
              && BenchProvenance.standing(direct, installed: installed)?.why.contains("without the benchmark's proxy") == true
              && BenchProvenance.standing(result, installed: changed)?.why == "Custom: t3 differs from the task in this app."
              && BenchProvenance.standing(old, installed: installed)?.why.contains("from before") == true
              && BenchProvenance.standing(result, installed: ["suite:core": "1"]) == nil,
              "A result is Standard at Patience 1×, with the proxy's limit for every harness and every task as this app ships it; "
              + "otherwise Custom, and the mark's tooltip says why")
        let stale = BenchAdvisor.comparability(result, installed: changed).filter { $0.kind == .stale }
        var reordered = installed
        reordered["sha256:core"] = String(repeating: "d", count: 64)
        let same = BenchAdvisor.comparability(result, installed: reordered)
        check(stale.count == 1 && stale[0].text == "t3 differs from the task in this app, though both are Core v1 (suite bbbbbbbb, here dddddddd): "
                + "it can't be compared with a new result."
              && same.first?.text.hasSuffix("the tasks it ran are the same.") == true
              && BenchAdvisor.comparability(result, installed: installed).isEmpty,
              "Tasks that differ from this app's at the same version are said, with both suites' hashes")

        // Runs on a hot Mac or on battery: the advice says how many, and keeps them.
        var hot = benchSample()
        hot.runs[0].thermal = "serious"
        hot.runs[1].thermal = "critical"
        hot.runs[1].power = "battery"
        hot.runs[4].power = "battery"
        let conditions = BenchAdvisor.conditions(hot)
        check(conditions?.kind == .conditions
              && conditions?.text == "2 runs ran while the Mac was hot (Pi 1, OpenCode 1) and 2 on battery (OpenCode 2): macOS slows the Mac then, "
                + "so their times say less. They count as any other run."
              && BenchAdvisor.advise(hot).contains { $0.kind == .conditions } && BenchAdvisor.conditions(benchSample()) == nil
              && hot.counted.count == benchSample().counted.count
              && BenchRunDetail.conditions(hot.runs[1]) == "The Mac was hot (critical), on battery: macOS slows it then, so this run's time says less.",
              "Where runs ran hot or on battery, the advice says how many and that their times say less; nothing is dropped")
    }

    // MARK: Exports

    private static func benchStandardExports(_ root: URL) throws {
        var result = benchSample()
        result.harnesses.append(BenchHarnessRecord(id: "codex", name: "Codex", version: "0.80.0", args: ["exec", "<prompt>"]))
        result.suite.tasks = ["t1", "t2", "t3"]
        result.provenance = BenchProvenance(suite: String(repeating: "b", count: 64),
                                            tasks: ["t1", "t2", "t3"].map { .init(id: $0, sha256: "sha-" + $0, maxTurns: 80, timeout: 600) },
                                            prompt: "{instruction}", nonce: "six", patience: 1, turns: "proxy")
        var passed = benchRun("t1", "codex", .passed, server: BenchUsage(requests: 3, prompt: 900, completion: 90, cached: 300))
        passed.verdict.groups = [.init(name: "target", tests: 3, total: 3), .init(name: "keep", tests: 1, total: 1)]
        passed.sampling = [BenchSampling(model: "m", temperature: 1, maxTokens: 32000, reasoning: "medium", tools: 14, requests: 3)]
        passed.diff = BenchDiff(files: 1, added: 3, removed: 1)
        var turns = benchRun("t2", "codex", .failed, limit: "turns")
        turns.verdict.groups = [.init(name: "target", tests: 1, total: 4), .init(name: "keep", tests: 1, total: 1)]
        turns.diff = BenchDiff(files: 2, added: 5, removed: 0)
        turns.error = "Ran out of turns: the task allows 80 requests to the model."
        var lost = benchRun("t3", "codex", .infra)
        lost.error = "The engine did not answer: connection refused at 127.0.0.1:8000."
        lost.verdict = BenchVerdict()
        var lostAgain = lost
        lostAgain.order = 2
        var unstarted = benchRun("t1", "pi", .unstarted)
        unstarted.verdict = BenchVerdict(passed: false, tests: 0, total: 4)
        unstarted.error = "zsh: command not found: pi"
        let late = benchRun("t2", "pi", .infra)
        var retried = benchRun("t2", "pi", .passed)
        retried.order = 2
        var timeout = benchRun("t3", "pi", .timeout, limit: "time")
        timeout.diff = BenchDiff(files: 0, added: 0, removed: 0)
        result.runs = [passed, turns, lost, lostAgain, unstarted, late, retried, timeout]
        result.harnesses = result.harnesses.filter { ["pi", "codex"].contains($0.id) }
        result.finished = result.started.addingTimeInterval(3600)

        // Harbor's job folder.
        let files = BenchExport.files(result, as: .harbor)
        func object(_ path: String) -> [String: Any] {
            files[path].flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        }
        let trial = object("t1__codex__r1/result.json")
        let agent = trial["agent_info"] as? [String: Any], model = agent?["model_info"] as? [String: Any]
        let rewards = (trial["verifier_result"] as? [String: Any])?["rewards"] as? [String: Any]
        let out = object("t2__codex__r1/result.json"), infra = object("t3__codex__r1/result.json")
        let notStarted = object("t1__pi__r1/result.json"), slow = object("t3__pi__r1/result.json")
        func exception(_ trial: [String: Any]) -> String? { (trial["exception_info"] as? [String: Any])?["exception_type"] as? String }
        check(files.keys.sorted() == ["result.json", "t1__codex__r1/result.json", "t1__pi__r1/result.json", "t2__codex__r1/result.json",
                                      "t2__pi__r1/result.json", "t3__codex__r1/result.json", "t3__pi__r1/result.json"]
              && trial["task_name"] as? String == "t1" && trial["trial_name"] as? String == "t1__codex__r1" && trial["task_checksum"] as? String == "sha-t1"
              && trial["schema_version"] as? Int == 1 && (trial["id"] as? String).flatMap(UUID.init(uuidString:)) != nil
              && agent?["name"] as? String == "codex" && agent?["version"] as? String == "0.80.0" && model?["name"] as? String == "Qwen3-Coder-30B"
              && rewards?["reward"] as? Int == 1 && rewards?["target"] as? Double == 1 && rewards?["keep"] as? Double == 1
              && trial["exception_info"] is NSNull && (trial["agent_result"] as? [String: Any])?["n_input_tokens"] as? Int == 900
              && (trial["agent_execution"] as? [String: Any])?["started_at"] as? String != nil && trial["finished_at"] as? String != nil,
              "Each trial's result.json has Harbor's fields: the task, its checksum, the agent with its version and model, the rewards and timings")
        check(exception(out) == "AgentTurnLimitError" && ((out["verifier_result"] as? [String: Any])?["rewards"] as? [String: Any])?["target"] as? Double == 0.25
              && exception(infra) == "InfrastructureError" && infra["verifier_result"] is NSNull
              && exception(notStarted) == "AgentStartError" && exception(slow) == "AgentTimeoutError"
              && ((object("t2__pi__r1/result.json")["verifier_result"] as? [String: Any])?["rewards"] as? [String: Any])?["reward"] as? Int == 1,
              "A run's ending is Harbor's exception: out of turns, the infrastructure, a harness that did not start, its time; "
              + "a setup problem has no reward, and a cell run again stands as its last run")
        let job = object("result.json")
        let stats = job["stats"] as? [String: Any], evals = stats?["evals"] as? [String: Any]
        let codex = evals?["codex__Qwen3-Coder-30B__shellstar-core@1"] as? [String: Any]
        let pi = evals?["pi__Qwen3-Coder-30B__shellstar-core@1"] as? [String: Any]
        let codexMean = (codex?["metrics"] as? [[String: Any]])?.first, piMean = (pi?["metrics"] as? [[String: Any]])?.first
        check(job["n_total_trials"] as? Int == 6 && stats?["n_completed_trials"] as? Int == 6 && stats?["n_retries"] as? Int == 2
              && stats?["n_errored_trials"] as? Int == 4 && codex?["n_trials"] as? Int == 2 && codex?["n_errors"] as? Int == 2
              && codexMean?["reward"] as? Double == 0.5 && codexMean?["target"] as? Double == 0.625
              && pi?["n_trials"] as? Int == 3 && pi?["n_errors"] as? Int == 2 && abs((piMean?["reward"] as? Double ?? 0) - 1.0 / 3) < 0.0001
              && ((codex?["exception_stats"] as? [String: Any])?["InfrastructureError"] as? [String]) == ["t3__codex__r1"]
              && (codex?["reward_stats"] as? [String: [String: [String]]])?["reward"]?["1"] == ["t1__codex__r1"],
              "The job's result.json has the mean reward per agent and its errors, as Harbor's job result keys them")

        // SWE-bench's report.
        let report = (try? JSONSerialization.jsonObject(with: BenchExport.swebench(result)) as? [String: Any]) ?? [:]
        let harnesses = report["harnesses"] as? [String: Any]
        let codexRuns = ((harnesses?["codex__Qwen3-Coder-30B"] as? [String: Any])?["repeats"] as? [[String: Any]])?.first
        let piRuns = ((harnesses?["pi__Qwen3-Coder-30B"] as? [String: Any])?["repeats"] as? [[String: Any]])?.first
        check(report["schema_version"] as? Int == 2 && report["dataset"] as? String == "shellstar-core@1" && harnesses?.count == 2
              && codexRuns?["resolved_ids"] as? [String] == ["t1"] && codexRuns?["unresolved_ids"] as? [String] == ["t2"]
              && codexRuns?["error_ids"] as? [String] == ["t3"] && codexRuns?["infra_failure_ids"] as? [String] == ["t3"]
              && (codexRuns?["failure_reasons"] as? [String: String])?["t3"]?.hasPrefix("The engine did not answer") == true
              && codexRuns?["total_instances"] as? Int == 3 && codexRuns?["completed_instances"] as? Int == 2
              && codexRuns?["resolved_instances"] as? Int == 1 && codexRuns?["error_instances"] as? Int == 1
              && piRuns?["resolved_ids"] as? [String] == ["t2"] && piRuns?["empty_patch_ids"] as? [String] == ["t1", "t3"]
              && piRuns?["empty_patch_instances"] as? Int == 2 && piRuns?["unresolved_ids"] as? [String] == [],
              "The SWE-bench report lists each harness's resolved, unresolved, error and empty-patch tasks, with the counts, repeat by repeat")

        // Written out, and read back.
        let folder = root.appendingPathComponent("harbor-export")
        try? FileManager.default.removeItem(at: folder)
        BenchExport.write(files.merging(["../outside.json": Data("{}".utf8)]) { $1 }, to: folder)
        let back = (try? Data(contentsOf: folder.appendingPathComponent("t2__codex__r1/result.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        check(back?["task_name"] as? String == "t2" && !FileManager.default.fileExists(atPath: root.appendingPathComponent("outside.json").path)
              && BenchExport.text(result, as: .swebench).contains(#""resolved_ids""#) && BenchExport.text(result, as: .harbor).contains(#""n_total_trials""#),
              "The job folder is written as Harbor lays it out, and nothing outside it")
        let markdown = BenchExport.markdown(result)
        check(markdown.contains("- Budget: 80 requests to the model per task for every harness, kept by the benchmark's proxy")
              && markdown.contains("- Sampling: Codex sent temperature 1, max tokens 32,000 and reasoning medium, with 14 tools.")
              && markdown.contains("- Prompt: each task's instruction, then \"" + BenchTask.suffix + "\"")
              && markdown.contains("- Failures by fault: 3 runs failed by the engine or the setup, left out after one more try; "
                                   + "1 run whose harness did not start, counted as failed")
              && !BenchExport.markdown(benchSample()).contains("- Budget:"),
              "The Markdown's list says the budget, what each harness sent, the prompt and the failures by fault")
    }

    // MARK: A run at its limit

    private static func benchBudgetRun(_ root: URL, suite: BenchSuite) async throws {
        let base = root.appendingPathComponent("budget-runs")
        var task = suite.tasks.first { $0.id == "py-paginate" }!
        task.maxTurns = 2
        let stub = root.appendingPathComponent("budget-harness.sh")
        // A harness that asks until it is refused, says the refusal and stops; or, with STUB_KEEP, goes on.
        try """
            #!/bin/sh
            i=0
            while [ $i -lt 6 ]; do
                said=$(/usr/bin/curl -q -s -H "Authorization: Bearer $SHELLSTAR_ENGINE_KEY" -H 'Content-Type: application/json' \\
                    -H 'x-api-key: sk-SECRET-KEY' -d "$STUB_BODY" "$SHELLSTAR_BENCH_PROXY/v1/chat/completions")
                case "$said" in
                *"limit of turns"*)
                    echo "$said" >&2
                    [ "$STUB_KEEP" = 1 ] || exit 1 ;;
                esac
                i=$((i + 1))
            done
            # In the shell's own place: were it a child that is ended first, the shell would go on to an end of its own.
            [ "$STUB_KEEP" = 1 ] && exec /bin/sleep 60
            exit 0
            """.write(to: stub, atomically: true, encoding: .utf8)
        let replay = try ReplayServer()
        defer { replay.stop() }
        let chat = Array(try Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/sse-chat.txt")))
        replay.script.withLock { $0["/v1/chat/completions"] = ReplayServer.events(chat, framing: "chunked", pause: 0) }
        let server = try StubServer()
        let engine = BenchEngine(
            name: "Stub", port: server.port, launch: { _, _ in ["/bin/sh", stub.path, "--"] }, reference: { _, model in model },
            catalog: { _ in Catalog(state: .empty) }, load: { _ in .done }, unload: { _ in .done }, busy: { 0 }, memory: { nil },
            usage: { _ in nil }, version: { "stub 1" })
        var fronted = engine.proxied(host: "127.0.0.1", port: replay.port, key: "", extra: []) { proxy in
            { _ in BenchOutside(environment: [Recipe.keyVariable: proxy.token, BenchEngine.proxyVariable: "http://127.0.0.1:\(proxy.port)"]) }
        }
        fronted.count = { _ in BenchUsage(requests: 0) }
        var runner = BenchRunner(engine: fronted, shell: ChatShell(path: "/bin/zsh", flags: []), root: base, hidden: [task.hidden], keeping: .week,
                                 settle: .milliseconds(100), grace: 1)
        // No harness of this Mac is asked for its options.
        runner.options = { _, _, _ in [] }
        runner.environment = env.merging(["STUB_BODY": secretBody]) { $1 }
        var cell = BenchRunner.Cell(run: "budget", task: task, harness: BenchHarness.named("pi")!, model: "m", window: 32768, nonce: "abc123")
        cell.patience = 60.0 / Double(task.timeout)
        let ran = await runner.run(cell)
        let folders = BenchSandbox.Cell(run: "budget", task: task.id, harness: "pi", repeat: 1, root: base)
        let lines = (try? String(contentsOf: folders.requests, encoding: .utf8)) ?? ""
        let errors = (try? String(contentsOf: folders.errors, encoding: .utf8)) ?? ""
        check(ran.outcome == .failed && ran.limit == "turns" && ran.error == "Ran out of turns: the task allows 2 requests to the model."
              && ran.server?.requests == 2 && replay.heads.withLock { $0.count } == 2 && errors.contains("limit of turns")
              && ran.sampling == [BenchSampling(model: "qwen3-1.7b", temperature: 1, topP: 0.95, maxTokens: 32000, stream: true, reasoning: "medium",
                                                tools: 2, requests: 2)],
              "A harness behind the proxy gets the task's limit of turns, shows the refusal, and its run ran out of turns"
              + (ran.outcome == .failed ? "" : ": \(ran.outcome) \(ran.error ?? "")"))
        check(lines.split(separator: "\n").count == 3 && lines.contains(#""overTurns":true"#) && lines.contains(#""reasoning":"medium""#)
              && !lines.contains("SECRET") && !lines.contains(fronted.proxy!.token),
              "requests.jsonl keeps each request's settings and its refusal, and no message, prompt, key or token")

        runner.environment["STUB_KEEP"] = "1"
        cell.repeat = 2
        // How far apart this Mac's own pace lets two looks at the harness be, measured while it is looked at.
        let pace = Task {
            var longest = 0.0
            while !Task.isCancelled {
                let slept = ContinuousClock.now
                try? await Task.sleep(for: .milliseconds(50))
                longest = max(longest, BenchRunner.seconds(ContinuousClock.now - slept))
            }
            return longest
        }
        let since = Date(), kept = await runner.run(cell)
        pace.cancel()
        let stall = await pace.value
        // From the first request to the first refusal, by the proxy: the rest of the harness's time is its start and what
        // it did after. The first run stopped at the refusal, so what this one took longer is what it was let go on for.
        func refused(_ records: [BenchProxy.Record]) -> Double {
            guard let first = records.first, let over = records.first(where: { $0.overTurns == true }) else { return -1 }
            return over.started.timeIntervalSince(first.started)
        }
        let before = refused(fronted.proxy!.records.filter { $0.started < since }), after = refused(fronted.proxy!.records(since: since))
        let gone = kept.wall - after, late = gone - (ran.wall - before), most = 2 + 8 * stall
        let conditions: [(name: String, holds: Bool)] = [
            ("the outcome is \(kept.outcome), \(kept.error ?? "without a word")", kept.outcome == .failed),
            ("the limit is \(kept.limit ?? "none")", kept.limit == "turns"),
            ("\(kept.server?.requests ?? -1) requests are counted", kept.server?.requests == 2),
            ("\(replay.heads.withLock { $0.count } - 2) requests reached the engine", replay.heads.withLock { $0.count } == 4),
            ("the harness ended by itself, with \(kept.exit)", kept.exit > 128),
            ("no refusal is on record", before >= 0 && after >= 0),
            ("it was ended \(gone) s after the refusal, before its grace of 1 s was over", gone >= 1),
            ("it was ended \(late) s after the refusal, past the \(most) s that this Mac's pace allows", late <= most),
        ]
        let fallen = conditions.filter { !$0.holds }.map(\.name)
        check(fallen.isEmpty, "A harness that keeps asking after it is refused is ended once its grace is over, and its run ran out of turns"
              + (fallen.isEmpty ? "" : ": " + fallen.joined(separator: "; ")))
        runner.environment["STUB_KEEP"] = "0"
        let unlimited = await runner.warmUp(BenchHarness.named("pi")!, model: "m", window: 32768, run: "budget")
        check(fronted.proxy!.budget.spent == 0 && !unlimited.setup && replay.heads.withLock { $0.count } == 10,
              "A warm-up has no limit of turns, and a run's limit does not outlast it")
    }
}
