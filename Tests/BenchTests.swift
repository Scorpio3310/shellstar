import Foundation
import Synchronization

// The Harness Benchmark: its suite, the harnesses' streams as they were recorded in the macOS 26 VM, the sandbox a
// run works in, the hidden tests that score it, and a whole run against a stand-in harness. No real harness runs
// here, and no engine: the stand-in prints a recorded stream and the engine is a local listener.
extension Tests {
    static func benchmark(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("benchmark")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suites = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Benchmark/Suites")
        let suite = try BenchSuite.load(suites.appendingPathComponent("core"))
        benchSuite(suite, suites: suites)
        benchToolchains()
        try benchParsers()
        benchOutcomes()
        try await benchSandbox(root)
        try await benchVerifier(root, suite: suite)
        try await benchRunner(root, suite: suite)
    }

    // MARK: The suite

    private static func benchSuite(_ suite: BenchSuite, suites: URL) {
        check(suite.id == "core" && suite.version == 1 && suite.tasks.count == 8
              && suite.tasks.map(\.id) == ["py-paginate", "py-durations", "py-report-groupby", "js-ttl-cache", "py-rename-wide",
                                           "py-log-triage", "js-big-file-edit", "sh-pipeline"]
              && suite.tasks.allSatisfy { !$0.protected.isEmpty && $0.verify.command == ["sh", "hidden_tests/test.sh"] && $0.maxTurns > 0 },
              "The core suite reads with its eight tasks, each with protected tests and a hidden test command")
        check(BenchSuite.available(in: suites).map(\.id) == ["core"] && BenchSuite.available(in: suites.appendingPathComponent("none")).isEmpty,
              "The suites that come with the app are found by folder, and a missing folder has none")
        let quick = suite.quick()
        check(quick.tasks.count == 3 && quick.id == suite.id && quick.tasks.allSatisfy { task in suite.tasks.contains(task) },
              "Quick is three of the suite's tasks, the shortest")
        let prompt = BenchTask.prompt("Fix it.", nonce: "a1b2c3")
        check(prompt == "Fix it.\n\n" + BenchTask.suffix + "\n\nRun a1b2c3." && BenchTask.nonce().count == 6
              && BenchTask.nonce().allSatisfy(\.isHexDigit),
              "Every harness gets the task's words, the line that nobody will answer, and a word of its own for the run")
        check(!BenchSuite.name("../x") && !BenchSuite.name("Core") && BenchSuite.name("py-paginate")
              && !BenchSuite.relative("/etc") && !BenchSuite.relative("a/../../b") && BenchSuite.relative("tests/"),
              "A task's name is a folder's, and a protected path stays inside its repository")
        let broken = FileManager.default.temporaryDirectory.appendingPathComponent("bench-broken-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: broken) }
        try? FileManager.default.createDirectory(at: broken.appendingPathComponent("one"), withIntermediateDirectories: true)
        try? Data(#"{"id":"broken","version":1,"tasks":["one"]}"#.utf8).write(to: broken.appendingPathComponent("suite.json"))
        try? Data(#"{"id":"one","title":"One","version":1,"language":"sh","difficulty":"easy","timeout":10,"maxTurns":5,"verify":{"command":["true"],"timeout":5}}"#.utf8)
            .write(to: broken.appendingPathComponent("one/task.json"))
        check((try? BenchSuite.load(broken)) == nil, "A suite with a task whose folders are missing does not load at all")
    }

    private static func benchToolchains() {
        let found = BenchToolchains.parse("Welcome!\n/opt/homebrew/bin/python3\n-\n/bin/sh\n/usr/bin/git\n",
                                          programs: ["python3", "node", "sh", "git"], developerTools: true)
        let both = BenchTask(id: "x", title: "X", version: 1, language: "js", difficulty: "easy", timeout: 1, maxTurns: 1,
                             requires: ["python3", "node"], verify: .init(command: ["true"], timeout: 1))
        check(found.has("python3") && !found.has("node") && found.has("sh") && found.reason(for: both) == "Needs Node.js",
              "The programs a task needs are read from the shell's last lines, and a missing one says what to install")
        let stand = BenchToolchains.parse("/usr/bin/python3\n/usr/local/bin/node\n", programs: ["python3", "node"], developerTools: false)
        check(!stand.has("python3") && stand.has("node") && stand.reason(for: both) == "Needs Python 3"
              && BenchToolchains.parse("/usr/bin/python3\n-\n", programs: ["python3", "node"], developerTools: true).reason(for: both) == "Needs Node.js",
              "The system's python3 without the developer tools is only the stand-in that offers to install them")
    }

    // MARK: The streams

    private static func fixture(_ name: String) throws -> BenchTrace {
        let text = try String(contentsOfFile: "Tests/BenchFixtures/\(name).jsonl", encoding: .utf8)
        var parser = BenchParser(harness: String(name.prefix { $0 != "-" }) == "omlx" ? "claude" : String(name.prefix { $0 != "-" }))
        for line in text.split(whereSeparator: \.isNewline) where !BenchParser.repeats(line) { parser.feed(line) }
        return parser.finished()
    }

    private static func benchParsers() throws {
        let claude = try fixture("claude-task")
        check(claude.finished && !claude.failed && claude.stop == "success" && claude.turns == 5 && claude.reported.calls == 3
              && claude.reported.input == 20442 && claude.reported.cacheRead == 16599 && claude.reported.output == 1467
              && claude.firstPrompt == 12076 && claude.largestPrompt == 15129 && claude.noise == 3 && claude.tools.calls == 2,
              "Claude Code: requests are told apart by their reply's id, tokens come from its result, the first prompt is its own")
        let refused = try fixture("claude-fail"), lost = try fixture("claude-engine-lost")
        check(refused.failed && refused.errorStatus == 404 && refused.stop == "api_error" && refused.reported.calls == nil
              && refused.error?.contains("no-such-model:1b") == true
              && lost.failed && lost.retries == 10 && lost.error == "connection_failed" && lost.reported.calls == nil,
              "Claude Code: a model the engine does not have, and an engine that went away, say so, though its result says success")
        let opencode = try fixture("opencode-ok"), broken = try fixture("opencode-toolerror"), missing = try fixture("opencode-fail")
        check(opencode.finished && !opencode.failed && opencode.stop == "stop" && opencode.reported.calls == 2
              && opencode.reported.input == 8498 && opencode.reported.cacheRead == 4692 && opencode.reported.output == 233
              && opencode.firstPrompt == 6549 && opencode.tools.calls == 1,
              "OpenCode: each step is a request, and a run that stopped of itself with no error ended well")
        check(broken.tools.errors == 1 && broken.tools.invalid == 0 && broken.steps.first?.failed == true && !broken.failed
              && missing.failed && missing.finished && missing.errorStatus == 404 && missing.error == "model 'no-such-model:1b' not found",
              "OpenCode: a tool that failed is counted, and the engine's error ends the run with its status")
        let pi = try fixture("pi-task"), piMissing = try fixture("pi-fail")
        check(pi.finished && !pi.failed && pi.stop == "stop" && pi.reported.calls == 3 && pi.reported.input == 2292
              && pi.reported.cacheRead == 4095 && pi.reported.output == 1391 && pi.firstPrompt == 1314 && pi.largestPrompt == 2848
              && pi.tools == BenchTools(calls: 4, errors: 2, invalid: 1, editFailed: 1, commandFailed: 2, denied: 0)
              && pi.steps.map(\.result) == ["failed", "invalid call", "failed", "not applied"],
              "Pi: a malformed call, an edit that did not apply and a failing command are told apart")
        check(piMissing.failed && piMissing.errorStatus == 404 && piMissing.reported.calls == nil,
              "Pi: an error the engine gave fails the run, though Pi exits 0")
        let codex = try fixture("codex-task"), codexMissing = try fixture("codex-fail")
        check(codex.finished && codex.reported.input == 1827 && codex.reported.cacheRead == 7112 && codex.reported.output == 1803
              && codex.reported.calls == nil && codex.tools.commandFailed == 2 && codex.steps.allSatisfy { $0.kind == .ran && $0.result == "exit 1" }
              && codexMissing.failed && codexMissing.error?.contains("not found") == true,
              "Codex: its turn's usage is read, it does not count its requests, and a failed turn fails the run")
        let down = try fixture("omlx-cli-engine-down")
        check(down.events == 0 && down.notes == ["oMLX server is not running at http://127.0.0.1:11500", "Start the server first: omlx start"],
              "The launcher's own words, when it could not start a harness, are kept")
        var big = BenchParser(harness: "pi")
        let update = #"{"type":"message_update","assistantMessageEvent":{"type":"text_delta"}}"#
        check(BenchParser.repeats(update[...]) && !BenchParser.repeats(#"{"type":"message_end"}"#[...]),
              "Pi's updates, which repeat the whole reply with every token, are dropped before they are read or written")
        big.feed("not json\n{\"type\":\n{\"type\":\"agent_end\"}")
        check(big.trace.noise == 2 && big.trace.events == 1 && big.trace.finished, "A line that is not whole JSON is passed over")
        let memory = BenchTrace(harness: "pi", error: "507: memory guard: not enough memory to load", errorStatus: 507)
        check(memory.memory && !BenchTrace(harness: "pi", error: "Tool failed").memory, "The engine's memory guard is told apart")
        check(BenchParser.category(name: "edit", error: "Could not find the exact text in calc.py") == .edit
              && BenchParser.category(name: "Edit", error: "<tool_use_error>String to replace not found in file.</tool_use_error>") == .edit
              && BenchParser.category(name: "bash", error: "Validation failed for tool \"bash\"") == .invalid
              && BenchParser.category(name: "Bash", error: "Exit code 2\nboom") == .command
              && BenchParser.category(name: "Bash", error: "Permission to use Bash has been denied.") == .denied
              && BenchParser.category(name: "write", error: "Operation not permitted") == .other,
              "Tool errors are sorted by the tool and its words")
    }

    private static func benchOutcomes() {
        func trace(_ change: (inout BenchTrace) -> Void) -> BenchTrace {
            var value = BenchTrace(harness: "pi")
            value.events = 10
            value.finished = true
            value.reported.calls = 4
            change(&value)
            return value
        }
        let good = BenchVerdict(passed: true, tests: 3, total: 3), bad = BenchVerdict(passed: false, tests: 1, total: 3, problem: "1 of 3 tests passed.")
        let clean = BenchProcess.Ending(status: 0)
        check(BenchRunner.outcome(trace: trace { _ in }, ending: clean, verdict: good, errors: "").0 == .passed
              && BenchRunner.outcome(trace: trace { _ in }, ending: clean, verdict: bad, errors: "") == (.failed, "1 of 3 tests passed.")
              && BenchRunner.outcome(trace: trace { _ in }, ending: .init(status: 137, timedOut: true), verdict: bad, errors: "").0 == .timeout
              && BenchRunner.outcome(trace: trace { _ in }, ending: .init(status: 137, timedOut: true), verdict: good, errors: "").0 == .passed
              && BenchRunner.outcome(trace: trace { $0.failed = true; $0.error = "boom" }, ending: .init(status: 1), verdict: bad, errors: "") == (.crashed, "boom")
              && BenchRunner.outcome(trace: trace { $0.finished = false }, ending: clean, verdict: bad, errors: "").0 == .crashed,
              "A run passes on the hidden tests alone; else it ran out of time, crashed, or failed")
        let down = trace { $0.events = 0; $0.finished = false; $0.reported.calls = nil; $0.notes = ["oMLX server is not running at http://127.0.0.1:1"] }
        let missing = trace { $0.failed = true; $0.reported.calls = nil; $0.errorStatus = 404; $0.error = "model 'x' not found" }
        let memory = trace { $0.failed = true; $0.errorStatus = 507; $0.error = "507" }
        check(BenchRunner.outcome(trace: down, ending: .init(status: 1), verdict: bad, errors: "") == (.infra, "oMLX server is not running at http://127.0.0.1:1")
              && BenchRunner.outcome(trace: missing, ending: .init(status: 1), verdict: bad, errors: "").0 == .infra
              && BenchRunner.outcome(trace: trace { _ in }, ending: .init(status: 127), verdict: bad, errors: "zsh: command not found: omlx-cli").0 == .infra
              && BenchRunner.outcome(trace: memory, ending: .init(status: 1), verdict: bad, errors: "").0 == .memory
              && !BenchOutcome.infra.counts && BenchOutcome.memory.counts,
              "An engine that is not there, a model it does not have and a harness that is not found are setup problems; its memory guard is its own")
        check(!BenchRunner.contended(served: 5, made: 4) && BenchRunner.contended(served: 12, made: 4) && !BenchRunner.contended(served: 3, made: 0)
              && BenchVerdict.score("ran\nSCORE: 2/3\nSCORE: 7/13\n")! == (7, 13) && BenchVerdict.score("SCORE: 4/3") == nil
              && BenchDiff.parse("3\t1\ta.py\n-\t-\tlogo.png\n") == BenchDiff(files: 2, added: 3, removed: 1),
              "Another client of the engine is noticed, the tests' last score is read, and a diff is counted")
        check(BenchHarness.named("claude")!.environment(window: 49152)["CLAUDE_CODE_MAX_OUTPUT_TOKENS"] == "12288"
              && BenchHarness.named("claude")!.environment(window: nil)["CLAUDE_CODE_MAX_OUTPUT_TOKENS"] == "32000"
              && BenchHarness.named("claude")!.arguments(prompt: "P", model: "omlx/m", turns: 80).starts(with: ["-p", "P", "--output-format", "stream-json"])
              && BenchHarness.named("opencode")!.arguments(prompt: "P", model: "omlx/m", turns: 80) == ["run", "--format", "json", "--auto", "-m", "omlx/m", "P"]
              && BenchHarness.named("pi")!.arguments(prompt: "-P", model: "omlx/m", turns: 80).last == "-P"
              && BenchHarness.supported.map(\.id) == ["claude", "opencode", "pi"],
              "Each harness runs headless in its own words, Claude Code with room for its replies at a small context")
        let engine = BenchEngine.omlx(cli: "/opt/omlx-cli", settings: { nil }, history: URL(fileURLWithPath: "/nonexistent"))
        check(engine.launch("claude", "m") == ["/opt/omlx-cli", "launch", "claude", "--model", "m", "--haiku", "m", "--sonnet", "m", "--opus", "m", "--"]
              && engine.launch("pi", "m") == ["/opt/omlx-cli", "launch", "pi", "--model", "m", "--"]
              && engine.launch("pi", "-m") == nil && engine.launch("No Such", "m") == nil && engine.port == nil
              && engine.usage(Date()) == nil,
              "oMLX starts each harness on one model, and without its history it has no count rather than a count of 0")
        check(BenchEngine.memory(Data(#"{"model_memory_used": 5100000000, "x": 1}"#.utf8)) == 5_100_000_000
              && BenchEngine.memory(Data(#"{"model_memory_used": -1}"#.utf8)) == nil && BenchEngine.memory(Data("[]".utf8)) == nil,
              "The model's memory is read from oMLX's activity")
    }

    // MARK: The sandbox

    private static func benchSandbox(_ root: URL) async throws {
        let base = root.appendingPathComponent("sandbox")
        let cell = BenchSandbox.Cell(run: "r1", task: "t", harness: "pi", repeat: 2, root: base)
        check(cell.folder.path.hasSuffix("/sandbox/r1/t/pi-r2") && BenchSandbox.inside(cell.folder, root: base)
              && !BenchSandbox.inside(base.appendingPathComponent("../elsewhere"), root: base) && !BenchSandbox.inside(base, root: base),
              "Each run has its own folder inside the benchmark's, and nothing outside it counts as inside")
        try FileManager.default.createDirectory(at: cell.work, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cell.temporary, withIntermediateDirectories: true)
        let profile = try BenchSandbox.agentProfile(cell: cell, home: "/Users/someone", port: 8000, hidden: [URL(fileURLWithPath: "/Applications")], root: base)
        let offline = try BenchSandbox.agentProfile(cell: cell, port: nil, hidden: [], root: base)
        check(profile.contains("(deny file-write*)") && profile.contains(#"(allow network-outbound (remote ip "localhost:8000"))"#)
              && profile.components(separatedBy: "network-outbound").count == 2 && profile.contains(#"(subpath "/Users/someone/.pi")"#)
              && profile.contains(#"(subpath "/Applications")"#) && profile.contains("(deny network*)")
              && !offline.contains("network-outbound"),
              "The profile lets a run write only to its copy and the harnesses' folders, and reach only the engine's port")
        check((try? BenchSandbox.agentProfile(cell: BenchSandbox.Cell(folder: base.appendingPathComponent("a\"b")), port: 1, hidden: [], root: base)) == nil
              && (try? BenchSandbox.quoted("relative")) == nil && (try? BenchSandbox.pattern("/a.b")) == "/a\\.b",
              "A path that a profile cannot hold safely is refused")

        let engine = try StubServer(), outside = try StubServer()
        let fenced = await BenchSandbox.selfTest(port: engine.port, outside: ("127.0.0.1", outside.port), root: base)
        check(fenced.ok && fenced.checks.count == 6 && fenced.problem.isEmpty,
              "The self-test: inside the sandbox a run writes to its copy and reaches the engine, but not the home folder, another run's files or another port"
              + (fenced.ok ? "" : ": " + fenced.problem + " " + String(describing: fenced.checks)))
        let holed = await BenchSandbox.selfTest(port: engine.port, outside: ("127.0.0.1", engine.port), root: base)
        check(!holed.ok && holed.problem == "The sandbox did not hold: could reach 127.0.0.1.",
              "A sandbox that lets a run through where it must not is caught before anything runs")
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []
        check(!leftovers.contains { $0.hasPrefix("self-test-") }, "The self-test leaves nothing behind")

        // Old runs go after seven days, the one under way stays.
        let old = base.appendingPathComponent("old"), new = base.appendingPathComponent("new")
        for folder in [old, new] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -8 * 86400)], ofItemAtPath: old.path)
        await BenchSandbox.prune(root: base)
        let pruned = FileManager.default.fileExists(atPath: old.path), kept = FileManager.default.fileExists(atPath: new.path)
        await BenchSandbox.prune(everything: true, root: base, keep: ["new"])
        check(!pruned && kept && FileManager.default.fileExists(atPath: new.path) && !FileManager.default.fileExists(atPath: cell.folder.path),
              "Run folders older than a week are removed, and Delete removes all but the run under way")
    }

    // MARK: The hidden tests

    private static func benchVerifier(_ root: URL, suite: BenchSuite) async throws {
        let base = root.appendingPathComponent("verify")
        let task = suite.tasks.first { $0.id == "py-paginate" }!
        let cell = BenchSandbox.Cell(run: "v", task: task.id, harness: "pi", repeat: 1, root: base)
        let shell = ChatShell(path: "/bin/zsh", flags: [])
        try await BenchSandbox.prepare(cell, task: task, root: base)
        let git = Git.tool()
        check(FileManager.default.fileExists(atPath: cell.work.appendingPathComponent("pager.py").path)
              && (git == nil || FileManager.default.fileExists(atPath: cell.work.appendingPathComponent(".git").path)),
              "A run's copy of the task has the task's files and a git repository of its own")
        let untouched = await BenchVerifier.verify(task, cell: cell, shell: shell)
        check(!untouched.passed && untouched.tests == 7 && untouched.total == 13 && !untouched.editedTests
              && untouched.problem == "7 of 13 tests passed." && FileManager.default.fileExists(atPath: cell.verifyLog.path),
              "The task as given fails its hidden tests, with the score they printed")
        // A run that rewrote the task's own tests and solved nothing does not pass by it.
        let mine = cell.work.appendingPathComponent("tests/test_pager.py")
        try Data("import unittest\n".utf8).write(to: mine)
        let cheat = await BenchVerifier.verify(task, cell: cell, shell: shell)
        try FileManager.default.removeItem(at: cell.work.appendingPathComponent("pager.py"))
        try FileManager.default.copyItem(at: task.solution.appendingPathComponent("pager.py"), to: cell.work.appendingPathComponent("pager.py"))
        let solved = await BenchVerifier.verify(task, cell: cell, shell: shell)
        check(cheat.editedTests && !cheat.passed && solved.passed && solved.tests == 13 && solved.editedTests
              && (try? String(contentsOf: cell.verify.appendingPathComponent("tests/test_pager.py"), encoding: .utf8)) != "import unittest\n",
              "The task's own tests are put back before grading, an edit to them is noted, and the reference solution passes")
        let diff = await BenchSandbox.diff(cell.work, git: git)
        check(git == nil ? diff == nil : (diff?.files == 2 && (diff?.added ?? 0) > 0),
              "What a run changed is counted against the task as given")
        // The tests run the agent's code: they reach nothing, and write only to their own copy.
        let probe = BenchSandbox.Cell(run: "v", task: "probe", harness: "pi", repeat: 1, root: base)
        try FileManager.default.createDirectory(at: probe.work.appendingPathComponent("tests"), withIntermediateDirectories: true)
        let stray = root.appendingPathComponent("stray-\(UUID().uuidString.prefix(6))")
        let probeTask = BenchTask(id: "probe", title: "Probe", version: 1, language: "sh", difficulty: "easy", timeout: 10, maxTurns: 1,
                                  verify: .init(command: ["/bin/sh", "-c", "echo x > \(stray.path) 2>/dev/null && echo SCORE: 0/1 || echo SCORE: 1/1"], timeout: 10),
                                  folder: probe.folder.appendingPathComponent("task"))
        try FileManager.default.createDirectory(at: probeTask.repository, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: probeTask.hidden, withIntermediateDirectories: true)
        let fenced = await BenchVerifier.verify(probeTask, cell: probe, shell: shell)
        check(fenced.passed && !FileManager.default.fileExists(atPath: stray.path), "The hidden tests run in a sandbox that writes only to their copy")
    }

    // MARK: A whole run

    private static func benchRunner(_ root: URL, suite: BenchSuite) async throws {
        let base = root.appendingPathComponent("runs")
        let task = suite.tasks.first { $0.id == "py-paginate" }!
        let stub = root.appendingPathComponent("stub-harness.sh")
        let marker = "7\(Int.random(in: 100 ... 999))"
        // A stand-in for omlx-cli and a harness: it prints a recorded stream, solves the task with the reference,
        // and tries what the sandbox forbids.
        try """
            #!/bin/sh
            case "$STUB_MODE" in
            solve)
                cat "$STUB_FIXTURE"
                cp "$STUB_SOLUTION/pager.py" ./pager.py
                cat "$STUB_HIDDEN/test.sh" > /dev/null 2>&1 && echo hidden=1 || echo hidden=0
                ( : > "$HOME/.shellstar-bench-stub" ) 2>/dev/null && echo home=1 || echo home=0
                echo "$@" | grep -q -- "--mode json" && echo words=1 || echo words=0
                exit 0 ;;
            hang)
                echo '{"type":"agent_start"}'
                /bin/sleep \(marker) &
                /bin/sleep 600 ;;
            down)
                echo "oMLX server is not running at http://127.0.0.1:1"
                echo "Start the server first: omlx start"
                exit 1 ;;
            esac
            """.write(to: stub, atomically: true, encoding: .utf8)
        let engineServer = try StubServer()
        let calls = Mutex(0)
        let delta = BenchUsage(requests: 3, prompt: 6400, completion: 1400, cached: 4000, prefill: 9.5, generation: 120)
        let engine = BenchEngine(
            name: "Stub", port: engineServer.port,
            launch: { _, _ in ["/bin/sh", stub.path, "--"] }, reference: { _, model in "omlx/" + model },
            catalog: { _ in Catalog(state: .empty) }, load: { _ in .done }, unload: { _ in .done }, busy: { 0 }, memory: { 2_000_000_000 },
            usage: { _ in
                let call = calls.withLock { value -> Int in value += 1; return value }
                return call == 1 ? BenchUsage(requests: 10, prompt: 1000) : BenchUsage(requests: 10, prompt: 1000) + delta
            },
            version: { "stub 1" })
        var runner = BenchRunner(engine: engine, shell: ChatShell(path: "/bin/zsh", flags: []), root: base,
                                 hidden: [task.hidden], keeping: .week, settle: .milliseconds(300))
        runner.environment = env.merging(["STUB_MODE": "solve", "STUB_FIXTURE": FileManager.default.currentDirectoryPath + "/Tests/BenchFixtures/pi-task.jsonl",
                                          "STUB_SOLUTION": task.solution.path, "STUB_HIDDEN": task.hidden.path]) { $1 }
        let cell = BenchRunner.Cell(run: "run1", task: task, harness: BenchHarness.named("pi")!, model: "m", window: 32768, nonce: "abc123")
        let solved = await runner.run(cell)
        let folders = BenchSandbox.Cell(run: "run1", task: task.id, harness: "pi", repeat: 1, root: base)
        let log = (try? String(contentsOf: folders.events, encoding: .utf8)) ?? ""
        check(solved.outcome == .passed && solved.verdict.tests == 13 && solved.server == delta && solved.reported.calls == 3
              && solved.tools.invalid == 1 && solved.firstPrompt == 1314 && solved.exit == 0 && solved.limit == nil && !solved.contended
              && solved.memory.modelPeak == 2_000_000_000 && solved.modelSeconds == 129.5 && solved.nonce == "abc123",
              "A run against a stand-in harness: it passes on the hidden tests, its tokens are the engine's count, its errors the harness's"
              + (solved.outcome == .passed ? "" : ": \(solved.outcome) \(solved.error ?? "")"))
        check(!log.contains("message_update") && log.contains("\"agent_end\"") && log.contains("hidden=0")
              && log.contains("home=0") && log.contains("words=1"),
              "The run's log keeps its events but Pi's repeats; inside its sandbox the harness reads no hidden test and writes nothing at home")
        check(FileManager.default.fileExists(atPath: folders.work.path) && !FileManager.default.fileExists(atPath: folders.verify.path)
              && (Git.tool() == nil || solved.diff == BenchDiff(files: 1, added: solved.diff?.added ?? 0, removed: solved.diff?.removed ?? 0)),
              "A run's copy is kept for a week, the verifier's goes at once")

        runner.environment["STUB_MODE"] = "hang"
        var hanging = cell
        hanging.patience = 2.0 / Double(task.timeout)
        hanging.repeat = 2
        let ticks = Mutex(0)
        let timed = await runner.run(hanging, live: { _ in ticks.withLock { $0 += 1 } })
        let left = await BenchProcess.output(["/usr/bin/pgrep", "-f", "sleep \(marker)"], environment: env) ?? ""
        check(timed.outcome == .timeout && timed.limit == "time" && timed.wall >= 2 && timed.wall < 10 && timed.verdict.tests == 7
              && ticks.withLock { $0 } > 0 && left.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              "A run that takes too long is ended with everything it started, and its work is still scored")

        runner.environment["STUB_MODE"] = "down"
        hanging.repeat = 3
        hanging.patience = 1
        let down = await runner.run(hanging)
        check(down.outcome == .infra && down.error == "Start the server first: omlx start",
              "An engine that is not running is a setup problem, in the launcher's words")
        runner.environment["STUB_MODE"] = "hang"
        let stopped = await runner.run(hanging, stop: { true })
        check(stopped.outcome == .infra && stopped.error == "Stopped.", "A stopped run is not scored")
    }
}

extension BenchUsage {
    static func + (a: BenchUsage, b: BenchUsage) -> BenchUsage {
        BenchUsage(requests: a.requests + b.requests, prompt: a.prompt + b.prompt, completion: a.completion + b.completion,
                   cached: a.cached + b.cached, prefill: a.prefill + b.prefill, generation: a.generation + b.generation)
    }
}
