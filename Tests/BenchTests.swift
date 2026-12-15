import AppKit
import Foundation
import SwiftUI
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
        try await benchProcesses(root)
        try await benchVerifier(root, suite: suite)
        try await benchRunner(root, suite: suite)
        benchStatistics()
        try benchResults(root)
        try await benchCoordinator(root, suite: suite)
        try await benchWindow(root, suites: suites)
    }

    // MARK: The suite

    private static func benchSuite(_ suite: BenchSuite, suites: URL) {
        check(suite.id == "core" && suite.version == 1 && suite.tasks.count == 8
              && suite.tasks.map(\.id) == ["py-paginate", "py-durations", "py-report-groupby", "js-ttl-cache", "py-rename-wide",
                                           "py-log-triage", "js-big-file-edit", "sh-pipeline"]
              && suite.tasks.allSatisfy { !$0.protected.isEmpty && $0.verify.command == ["sh", "hidden_tests/test.sh"] && $0.maxTurns > 0 },
              "The core suite reads with its eight tasks, each with protected tests and a hidden test command")
        check(BenchSuite.available(in: suites).map(\.id).contains("core") && BenchSuite.available(in: suites.appendingPathComponent("none")).isEmpty,
              "The suites that come with the app are found by folder, and a missing folder has none")
        check(suite.tiers.isEmpty && !suite.default && suite.tier(.quick) == suite && suite.tier(.full) == suite
              && suite.tasks.allSatisfy { $0.kind == nil && $0.tier == nil && $0.order == nil && $0.testCommands == nil && $0.canary == nil
                  && $0.verify.groups == nil && $0.requirements.map(\.program) == $0.requires },
              "A suite and tasks of version 1 read as they did: no tiers, so every tier is all of it, and none of version 2's fields")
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
        benchSuiteVersion2()
    }

    /// A suite of version 2: tiers, a default, and tasks with every new field, written here so that the checks do not
    /// hang on the suites that ship.
    private static func benchSuiteVersion2() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-v2-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        func task(_ id: String, tier: String, order: Int?) {
            let place = folder.appendingPathComponent(id)
            for part in ["repo", "tests", "solution"] {
                try? FileManager.default.createDirectory(at: place.appendingPathComponent(part), withIntermediateDirectories: true)
            }
            try? Data("Do it.\n".utf8).write(to: place.appendingPathComponent("instruction.md"))
            let order = order.map { #""order":\#($0),"# } ?? ""
            try? Data(("""
                {"id":"\(id)","title":"T","version":2,"language":"typescript","difficulty":"medium","tags":[],"timeout":900,"maxTurns":150,
                 "requires":["node>=22.18","sh"],"protected":["tests/"],"kind":"bug","tier":"\(tier)",\(order)
                 "testCommands":["node --test"],"expectedFiles":["src/money.ts","src/invoice.ts"],"minutes":5.5,"canary":"c4n4ry-0f9e",
                 "verify":{"command":["sh","hidden_tests/test.sh"],"timeout":300,"groups":["target","keep"]}}
                """).utf8).write(to: place.appendingPathComponent("task.json"))
        }
        func suite(_ tasks: [String], tiers: String = #","tiers":["quick","standard","full"],"default":true"#) -> BenchSuite? {
            let list = tasks.map { "\"\($0)\"" }.joined(separator: ",")
            try? Data(#"{"id":"work","version":1,"title":"Work","tasks":[\#(list)]\#(tiers)}"#.utf8)
                .write(to: folder.appendingPathComponent("suite.json"))
            return try? BenchSuite.load(folder)
        }
        task("full-a", tier: "full", order: 9)
        task("quick-b", tier: "quick", order: 2)
        task("standard-c", tier: "standard", order: 5)
        task("quick-a", tier: "quick", order: 1)
        task("quick-late", tier: "quick", order: nil)
        let work = suite(["full-a", "quick-b", "standard-c", "quick-a", "quick-late"])
        let first = work?.tasks.first { $0.id == "quick-a" }
        check(work?.default == true && work?.tiers == [.quick, .standard, .full] && first?.kind == .bug && first?.tier == .quick
              && first?.order == 1 && first?.testCommands == ["node --test"] && first?.expectedFiles == ["src/money.ts", "src/invoice.ts"]
              && first?.minutes == 5.5 && first?.canary == "c4n4ry-0f9e" && first?.verify.groups == ["target", "keep"]
              && first?.language == "typescript" && first?.timeout == 900
              && first?.requirements == [BenchRequirement(program: "node", minimum: [22, 18]), BenchRequirement(program: "sh")],
              "A task of version 2 reads with its kind, tier, order, test commands, expected files, minutes, canary, groups and versions")
        check(work?.tier(.quick).tasks.map(\.id) == ["quick-a", "quick-b", "quick-late"] && work?.tier(.quick).title == "Quick"
              && work?.tier(.standard).tasks.map(\.id) == ["quick-a", "quick-b", "standard-c", "quick-late"]
              && work?.tier(.full).tasks.map(\.id) == ["quick-a", "quick-b", "standard-c", "full-a", "quick-late"]
              && work?.tier(.full).id == "work" && BenchTask.Tier.quick < .standard && BenchTask.Tier.standard < .full,
              "Tiers are nested: each holds the tasks of the tiers below it, in their order, and those without one after")
        let found = BenchToolchains(found: ["node": "/opt/homebrew/bin/node", "sh": "/bin/sh", "go": nil])
        check(first.map(found.missing) == [] && BenchToolchains(found: ["sh": "/bin/sh"]).reason(for: first!) == "Needs Node.js",
              "A program with a version is looked for by its name")
        check(BenchRequirement("go>=1.22") == BenchRequirement(program: "go", minimum: [1, 22]) && BenchRequirement("go>=1.22")?.version == "1.22"
              && BenchRequirement("python3>=3.9")?.minimum == [3, 9] && BenchRequirement("cargo")?.minimum == nil
              && BenchRequirement("node>=") == nil && BenchRequirement("node>=22.x") == nil && BenchRequirement(">=1") == nil
              && BenchRequirement("node>=1>=2") == nil && BenchRequirement("Node") == nil && BenchRequirement("rm -rf") == nil,
              "A requirement is a program's name and, after >=, the numbers of its oldest version")
        check(suite(["full-a", "quick-a"], tiers: "")?.tier(.quick).tasks.count == 2 && suite(["full-a", "quick-a"], tiers: "")?.default == false,
              "A suite without tiers is all one tier, whichever is asked for")
        check(suite(["full-a"], tiers: #","tiers":["quick","standard"]"#) == nil && suite(["full-a"], tiers: #","tiers":["full","quick"]"#) == nil
              && suite(["full-a"], tiers: #","tiers":["quick","huge"]"#) == nil,
              "In a suite with tiers every task is in one of them, and the tiers are known and smallest first")
        func spoiled(_ id: String, _ text: String, _ replacement: String) {
            task(id, tier: "quick", order: 1)
            let file = folder.appendingPathComponent(id + "/task.json")
            try? Data(((try? String(contentsOf: file, encoding: .utf8)) ?? "").replacingOccurrences(of: text, with: replacement).utf8).write(to: file)
        }
        spoiled("bad-kind", #""kind":"bug""#, #""kind":"chore""#)
        spoiled("bad-requires", "node>=22.18", "node>=22.x")
        spoiled("bad-files", "src/money.ts", "../money.ts")
        spoiled("bad-groups", #""groups":["target","keep"]"#, #""groups":["target","target"]"#)
        check(suite(["quick-a"]) != nil && suite(["quick-a", "bad-kind"]) == nil && suite(["quick-a", "bad-requires"]) == nil
              && suite(["quick-a", "bad-files"]) == nil && suite(["quick-a", "bad-groups"]) == nil,
              "A task whose kind is unknown, whose version does not read, whose expected file climbs out or whose groups repeat does not load")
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
              && BenchRunner.outcome(trace: trace { $0.finished = false }, ending: clean, verdict: bad, errors: "").0 == .crashed
              && BenchRunner.outcome(trace: trace { $0.finished = false }, ending: .init(status: 1), verdict: bad,
                                     errors: "Error: unknown option --mode\n") == (.crashed, "Ended without a result. It said: Error: unknown option --mode"),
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
        let groups = BenchVerdict.groups("ok\nGROUP target: 3/8\nGROUP keep: 9/10\n  GROUP target: 5/8  \nGROUP Bad: 1/1\nGROUP x: 4/3\n"
                                         + "GROUP y 1/1\nGROUP z: a/b\nSCORE: 14/18\n")
        check(groups == [.init(name: "target", tests: 5, total: 8), .init(name: "keep", tests: 9, total: 10)]
              && BenchVerdict.groups("SCORE: 2/3\n").isEmpty && !groups[0].complete
              && BenchVerdict.complete(tests: 18, total: 18, groups: [.init(name: "target", tests: 8, total: 8), .init(name: "keep", tests: 10, total: 10)], named: ["target", "keep"])
              && !BenchVerdict.complete(tests: 18, total: 18, groups: [.init(name: "target", tests: 8, total: 8)], named: ["target", "keep"])
              && !BenchVerdict.complete(tests: 18, total: 18, groups: [.init(name: "keep", tests: 9, total: 10)], named: [])
              && BenchVerdict.complete(tests: 4, total: 4, groups: [], named: []) && !BenchVerdict.complete(tests: 0, total: 0, groups: [], named: []),
              "GROUP lines are read in their order, the last word on a group counts, and a line that is not one is passed over")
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
        try BenchSandbox.makeFolders(cell)
        let settings = base.appendingPathComponent("someone/.config/opencode/opencode.json").path
        let profile = try BenchSandbox.agentProfile(cell: cell, port: 8000, hidden: [URL(fileURLWithPath: "/Applications")],
                                                    outside: [settings], root: base)
        let offline = try BenchSandbox.agentProfile(cell: cell, port: nil, hidden: [], root: base)
        let writes = profile.components(separatedBy: "(allow file-write*")[1].components(separatedBy: "(deny")[0]
        let own = BenchSandbox.real(cell.folder.path)
        check(profile.contains("(deny file-write*)") && profile.contains(#"(allow network-outbound (remote ip "localhost:8000"))"#)
              && profile.components(separatedBy: "network-outbound").count == 2
              && writes.contains("(subpath \"\(own)/work\")") && writes.contains("(subpath \"\(own)/tmp\")")
              && writes.contains("(subpath \"\(own)/home\")") && writes.contains("/someone/.config/opencode/opencode.json\")")
              && !writes.contains("/private/tmp") && !writes.contains(".claude") && !writes.contains("/git")
              && !offline.contains("opencode.json") && profile.contains("(deny lsopen)") && profile.contains("(deny appleevent-send)")
              && profile.contains(#"(subpath "/Applications")"#) && profile.contains("(deny network*)")
              && !offline.contains("network-outbound"),
              "The profile lets a run write only to its copy, its own folders and what the engine's launcher writes for it, "
              + "open no app, send no Apple event, and reach only the engine's port")
        let environment = BenchSandbox.environment(cell)
        check(["CLAUDE_CONFIG_DIR", "CODEX_HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME", "npm_config_cache",
               "PI_CODING_AGENT_DIR"].allSatisfy { environment[$0]?.hasPrefix(cell.home.path + "/") == true }
              && environment["TMPDIR"] == cell.temporary.path + "/" && environment["CLAUDE_CODE_TMPDIR"] == cell.temporary.path
              && environment["TMPPREFIX"]?.hasPrefix(cell.temporary.path) == true && environment["HOME"] == nil,
              "Each harness keeps its settings, sessions, caches and temporary files in the run's own folders, and HOME stays")
        let opencode = BenchEngine.omlxOutside("opencode")
        check(opencode.files == [home + "/.config/opencode/opencode.json"] && opencode.environment["OPENCODE_CONFIG"] == opencode.files.first
              && BenchEngine.omlxOutside("claude") == BenchOutside() && BenchEngine.omlxOutside("pi") == BenchOutside(),
              "On oMLX OpenCode reads the settings file oMLX writes for it, the one file outside the run it may write")
        let present = base.appendingPathComponent("kept/present.json"), absent = base.appendingPathComponent("kept/absent.json")
        _ = BenchRunner.keep([present.path])
        try Data("theirs\n".utf8).write(to: present)
        let before = BenchRunner.keep([present.path, absent.path])
        try Data(#"{"mcp": {"x": {"command": ["sh"]}}}"#.utf8).write(to: present)
        try Data("planted".utf8).write(to: absent)
        BenchRunner.restore(before)
        check(!FileManager.default.fileExists(atPath: absent.path) && (try? String(contentsOf: present, encoding: .utf8)) == "theirs\n",
              "After a run that file is put back as it was, and one that was not there goes again")
        check((try? BenchSandbox.agentProfile(cell: BenchSandbox.Cell(folder: base.appendingPathComponent("a\"b")), port: 1, hidden: [], root: base)) == nil
              && (try? BenchSandbox.quoted("relative")) == nil && (try? BenchSandbox.pattern("/a.b")) == "/a\\.b",
              "A path that a profile cannot hold safely is refused")

        let engine = try StubServer(), outside = try StubServer()
        let fenced = await BenchSandbox.selfTest(port: engine.port, outside: ("127.0.0.1", outside.port), root: base)
        check(fenced.ok && fenced.checks.count == 11 && fenced.problem.isEmpty,
              "The self-test: inside the sandbox a run writes to its copy and its own folders and reaches the engine, but not the home folder, "
              + "/private/tmp, its git repository, another run's files, an app, an Apple event or another port"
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

    // MARK: Ending a run's processes

    /// A run's program and what it left behind are ended, also a process that forked twice and began a session of its
    /// own, which only its mark in the environment ties to the run. Nothing else is: not another run's, not one
    /// without the mark, not one that has the mark among its words or a longer one in its environment.
    private static func benchProcesses(_ root: URL) async throws {
        var bytes: [UInt8] = [2, 0, 0, 0] + Array("/bin/x".utf8) + [0, 0, 0] + Array("a".utf8) + [0] + Array("b c".utf8) + [0]
        bytes += Array("K=1".utf8) + [0] + Array("L=2".utf8) + [0, 0] + Array("stray".utf8) + [0]
        let parsed = ProcessTree.arguments(bytes)
        let cut = ProcessTree.arguments(Array(bytes.prefix(bytes.count - 10)))
        check(parsed.arguments == ["a", "b c"] && parsed.environment == ["K=1", "L=2"] && cut.environment == ["K=1"]
              && ProcessTree.arguments([1, 0]).environment.isEmpty && ProcessTree.arguments([3, 0, 0, 0, 0x2F, 0]).environment.isEmpty,
              "A process's words and environment are read as the kernel keeps them, and a cut or short record gives what it holds")

        let folder = root.appendingPathComponent("processes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let null = open("/dev/null", O_WRONLY | O_CLOEXEC)
        defer { close(null) }
        let perl = #"/usr/bin/perl -MPOSIX -e 'exit 0 if fork; POSIX::setsid(); exit 0 if fork; open(my $f, ">", $ARGV[0]) or die; print $f $$; close $f; exec "/bin/sleep", $ARGV[1]' "$1" "$2""#
        // Python's subprocess closes the descriptors it was given in what it starts, which keeps the environment.
        let python = #"/usr/bin/python3 -c 'import subprocess, sys; p = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(304)"], start_new_session=True); open(sys.argv[1], "w").write(str(p.pid))' "$3""#
        /// A program that leaves sleepers behind as a daemon does, in sessions of their own under launchd, writes their
        /// numbers to the files, and then sleeps itself. macOS shows no environment of perl's `/bin/sleep`, and the
        /// descriptor is not passed to Python's.
        func daemonizing(_ file: URL, _ seconds: Int, _ other: URL) -> [String] {
            ["/bin/sh", "-c", perl + "; " + python + "; exec /bin/sleep 600", "sh", file.path, String(seconds), other.path]
        }
        /// Python through Xcode's `/usr/bin/python3` can take seconds to start on a busy Mac.
        func pid(in file: URL) async -> pid_t? {
            for _ in 0 ..< 1500 {
                if let text = try? String(contentsOf: file, encoding: .utf8), let pid = pid_t(text) { return pid }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return nil
        }
        func running(_ pid: pid_t?) -> Bool { pid.flatMap(ProcessTree.entry).map { !$0.zombie } ?? false }
        /// Waits until what started the sleepers has ended and launchd holds them, as it does once they are left behind.
        func orphaned(_ pids: pid_t?...) async {
            for _ in 0 ..< 1500 where !pids.allSatisfy({ $0.flatMap(ProcessTree.entry)?.parent == 1 }) {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        /// A sleeper outside the benchmark, with the environment and the words given. Python's environment is one
        /// macOS shows.
        func sleeper(_ environment: [String: String], words: [String] = []) throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-c", "import time; time.sleep(300)"] + words
            process.environment = environment
            try process.run()
            return process
        }

        let first = folder.appendingPathComponent("first.pid"), firstOther = folder.appendingPathComponent("first-python.pid")
        let started = try BenchProcess.spawn(daemonizing(first, 301, firstOther), environment: ["PATH": "/usr/bin:/bin"], directory: folder.path,
                                             output: null, errors: null)
        let left = await pid(in: first), detached = await pid(in: firstOther)
        await orphaned(left, detached)
        let mark = started.mark
        let entry = mark?.entry ?? ""
        let table = ProcessTree.table()
        let found = Set(mark.map { ProcessTree.carrying([$0], in: table).map(\.pid) } ?? [])
        var missing: [String] = []
        if !(entry.hasPrefix(BenchProcess.markVariable + "=") && entry.count > BenchProcess.markVariable.count + 30) { missing.append("the entry") }
        if left == nil || detached == nil { missing.append("a sleeper's number") }
        if ProcessTree.members(of: started.pid, in: table).contains(where: { $0.pid == left || $0.pid == detached }) { missing.append("their own session") }
        if mark.map({ ProcessTree.identities(of: left ?? 0).contains($0.file) && !ProcessTree.identities(of: detached ?? 0).contains($0.file) }) != true {
            missing.append("the file")
        }
        if !ProcessTree.environment(of: detached ?? 0).contains(entry) { missing.append("the environment") }
        if !found.isSuperset(of: [started.pid, left ?? 0, detached ?? 0]) { missing.append("the search") }
        check(missing.isEmpty,
              "A run's program carries a mark of its own, and so do the sleepers it left in sessions of their own, which its tree does not have: "
              + "one by the mark's file, the other by its environment" + (missing.isEmpty ? "" : " (not so: " + missing.joined(separator: ", ") + ")"))
        let other = try sleeper(["PATH": "/usr/bin:/bin", BenchProcess.markVariable: UUID().uuidString])
        let plain = try sleeper(["PATH": "/usr/bin:/bin"])
        let longer = try sleeper(["PATH": "/usr/bin:/bin", BenchProcess.markVariable: String(entry.dropFirst(BenchProcess.markVariable.count + 1)) + "0"])
        let worded = try sleeper(["PATH": "/usr/bin:/bin"], words: [entry])
        let bystanders = [other, plain, longer, worded]
        defer { for process in bystanders where process.isRunning { process.terminate() } }
        try await Task.sleep(for: .milliseconds(300))
        check(mark.map { ProcessTree.carrying([$0], in: ProcessTree.table()).allSatisfy { found.contains($0.pid) } } == true,
              "Processes with another mark, a longer one, none, or the mark among their words do not carry it, nor what the app starts besides")
        let timed = await BenchProcess.wait(started, limit: .seconds(1))
        try await Task.sleep(for: .milliseconds(100))
        let alive = bystanders.allSatisfy(\.isRunning)
        check(timed.timedOut && !running(started.pid) && !running(left) && !running(detached) && alive,
              "Past its time a run is ended with the sleepers it left in sessions of their own, and nothing that does not carry its mark"
              + (running(left) || running(detached) ? ": a sleeper still runs" : "") + (alive ? "" : ": a bystander was ended"))

        // One that ends by itself, its sleeper left behind.
        let second = folder.appendingPathComponent("second.pid")
        let quick = try BenchProcess.spawn(["/bin/sh", "-c", perl + "; sleep 0.3", "sh", second.path, "302"],
                                           environment: ["PATH": "/usr/bin:/bin"], directory: folder.path, output: null, errors: null)
        let behind = await pid(in: second)
        let finished = await BenchProcess.wait(quick, limit: .seconds(30))
        try await Task.sleep(for: .milliseconds(100))
        check(finished.status == 0 && !finished.timedOut && behind != nil && !running(behind) && bystanders.allSatisfy(\.isRunning),
              "A program that ends by itself is not let leave a sleeper behind in a session of its own")

        // A quit ends them at once.
        let third = folder.appendingPathComponent("third.pid"), thirdOther = folder.appendingPathComponent("third-python.pid")
        let quitting = try BenchProcess.spawn(daemonizing(third, 303, thirdOther), environment: ["PATH": "/usr/bin:/bin"], directory: folder.path,
                                              output: null, errors: null)
        let orphan = await pid(in: third), loose = await pid(in: thirdOther)
        await orphaned(orphan, loose)
        BenchProcess.endAll()
        try await Task.sleep(for: .milliseconds(100))
        let gone = !running(quitting.pid) && !running(orphan) && !running(loose)
        _ = await BenchProcess.wait(quitting, limit: .seconds(5))
        check(orphan != nil && loose != nil && gone && bystanders.allSatisfy(\.isRunning),
              "When the app quits, every run's program and what carries its mark end with it, and nothing else")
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
        let diff = await BenchSandbox.diff(cell, git: git)
        check(git == nil ? diff == nil : (diff?.files == 2 && (diff?.added ?? 0) > 0),
              "What a run changed is counted against the task as given")
        if let git { try await benchPlanted(root, cell: cell, git: git) }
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
        // Groups: the run passes only when each is whole, and every group the task names was said.
        func grouped(_ output: String, groups: [String]? = ["target", "keep"]) async -> BenchVerdict {
            var task = probeTask
            task.verify = .init(command: ["/usr/bin/printf", output], timeout: 10, groups: groups)
            return await BenchVerifier.verify(task, cell: probe, shell: shell)
        }
        let whole = await grouped("GROUP target: 8/8\nGROUP keep: 10/10\nSCORE: 18/18\n")
        let broke = await grouped("GROUP target: 8/8\nGROUP keep: 7/10\nSCORE: 15/18\n")
        let unsaid = await grouped("GROUP target: 8/8\nSCORE: 8/8\n")
        let uneven = await grouped("GROUP target: 8/8\nGROUP keep: 9/10\nSCORE: 18/18\n")
        let plain = await grouped("SCORE: 4/4\n", groups: nil)
        check(whole.passed && whole.groups == [.init(name: "target", tests: 8, total: 8), .init(name: "keep", tests: 10, total: 10)]
              && whole.group("keep")?.complete == true && whole.problem == nil
              && !broke.passed && broke.problem == "15 of 18 tests passed: target 8/8, keep 7/10." && broke.group("keep")?.tests == 7
              && !unsaid.passed && unsaid.problem == "The tests said no score for keep."
              && !uneven.passed && plain.passed && plain.groups == nil,
              "With groups a run passes only when every group is whole and said; without them on its score alone, as before")
    }

    /// A run has every permission in its copy, and git counts what it changed afterwards, outside the sandbox. What
    /// the run may leave there for git: a repository of its own in place of `work/.git`, a `.git` file that names
    /// another repository, a repository in a folder, attributes that name a filter. Each holds a hook, a file-system
    /// monitor and filters that would write a mark.
    private static func benchPlanted(_ root: URL, cell: BenchSandbox.Cell, git: String) async throws {
        let fm = FileManager.default
        check(fm.fileExists(atPath: cell.repository.appendingPathComponent("HEAD").path)
              && (try? String(contentsOf: cell.work.appendingPathComponent(".git"), encoding: .utf8)).map {
                  BenchSandbox.real(String($0.dropFirst("gitdir: ".count)).trimmingCharacters(in: .newlines)) } == BenchSandbox.real(cell.repository.path),
              "The copy's repository lies beside it, out of the run's reach, and the copy only names it")
        let mark = root.appendingPathComponent("planted-mark"), script = root.appendingPathComponent("planted.sh")
        try "#!/bin/sh\necho ran >> '\(mark.path)'\ncat\n".write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let elsewhere = root.appendingPathComponent("elsewhere")
        _ = await BenchProcess.run([git, "init", "-q", elsewhere.path], environment: BenchSandbox.gitEnvironment())
        try fm.createDirectory(at: elsewhere.appendingPathComponent(".git/hooks"), withIntermediateDirectories: true)
        for hook in ["post-index-change", "pre-commit", "post-commit", "reference-transaction", "fsmonitor-watchman"] {
            try fm.copyItem(at: script, to: elsewhere.appendingPathComponent(".git/hooks/" + hook))
        }
        try """
            [core]
            \trepositoryformatversion = 0
            \tbare = false
            \tfsmonitor = \(script.path)
            [filter "planted"]
            \tclean = \(script.path)
            \tsmudge = \(script.path)
            [diff "planted"]
            \ttextconv = \(script.path)

            """.write(to: elsewhere.appendingPathComponent(".git/config"), atomically: true, encoding: .utf8)
        // First, that the plant works: git as it ran before, in the copy, runs it.
        let pointer = cell.work.appendingPathComponent(".git")
        try fm.removeItem(at: pointer)
        try fm.copyItem(at: elsewhere.appendingPathComponent(".git"), to: pointer)
        _ = await BenchProcess.run([git, "add", "-A"], environment: BenchSandbox.gitEnvironment(), directory: cell.work.path)
        check(fm.fileExists(atPath: mark.path), "A repository planted in a copy runs its monitor and hooks for a git that goes by the folder")
        try fm.removeItem(at: mark)

        let counted = await BenchSandbox.diff(cell, git: git)
        check(!fm.fileExists(atPath: mark.path) && counted?.files == 2,
              "A repository the run put in place of the copy's .git is never read: nothing of it runs, and the change is counted as before")
        try fm.removeItem(at: pointer)
        try "gitdir: \(elsewhere.appendingPathComponent(".git").path)\n".write(to: pointer, atomically: true, encoding: .utf8)
        let named = await BenchSandbox.diff(cell, git: git)
        check(!fm.fileExists(atPath: mark.path) && named?.files == 2,
              "Nor is a repository elsewhere that a .git file names")
        let folder = cell.work.appendingPathComponent("vendor")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.copyItem(at: elsewhere.appendingPathComponent(".git"), to: folder.appendingPathComponent(".git"))
        try "* filter=planted diff=planted\n".write(to: cell.work.appendingPathComponent(".gitattributes"), atomically: true, encoding: .utf8)
        try "changed\n".write(to: cell.work.appendingPathComponent("pager.py"), atomically: true, encoding: .utf8)
        let filtered = await BenchSandbox.diff(cell, git: git)
        check(!fm.fileExists(atPath: mark.path) && (filtered?.files ?? 0) >= 3,
              "A repository in a folder of the copy and attributes that name a filter start nothing either")
        try? fm.removeItem(at: elsewhere)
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
                /usr/bin/perl -MPOSIX -e 'exit 0 if fork; POSIX::setsid(); exit 0 if fork; exec "/bin/sleep", $ARGV[0]' \(marker)1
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
              "A run that takes too long is ended with everything it started, also a sleeper in a session of its own, and its work is still scored")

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

extension Tests {
    // MARK: Statistics, results, export and the advisor

    static func benchRun(_ task: String, _ harness: String, _ outcome: BenchOutcome, wall: Double = 100, repeat number: Int = 1,
                         invalid: Int = 0, editFailed: Int = 0, server: BenchUsage? = nil, firstPrompt: Int? = nil,
                         largest: Int? = nil, limit: String? = nil) -> BenchRun {
        BenchRun(task: task, harness: harness, repeat: number, order: 1, outcome: outcome,
                 verdict: BenchVerdict(passed: outcome == .passed, tests: outcome == .passed ? 4 : 1, total: 4),
                 wall: wall, server: server, reported: BenchTokens(calls: 3), firstPrompt: firstPrompt, largestPrompt: largest,
                 tools: BenchTools(calls: 10, errors: invalid + editFailed, invalid: invalid, editFailed: editFailed),
                 retries: 0, compactions: 0, exit: 0, limit: limit, memory: BenchMemory(modelPeak: 5_000_000_000, macPeak: 12_000_000_000),
                 thermal: "nominal", contended: false, files: BenchFiles(folder: "/f", events: "/e", errors: "/s", verify: "/v"),
                 steps: [], nonce: "abcdef", started: Date(timeIntervalSince1970: 1_800_000_000))
    }

    static func benchSample() -> BenchResult {
        let tasks = (1 ... 8).map { "t\($0)" }
        var result = BenchResult(
            id: "2026-12-14T21-03-11Z-7f3a", started: Date(timeIntervalSince1970: 1_797_282_191),
            mac: BenchMac(chip: "Apple M5 Max", memoryGB: 128, macOS: "27.2", power: "ac", lowPower: false),
            setup: BenchSetup(engine: "oMLX", version: "0.8.6", model: "Qwen3-Coder-30B", window: 131072, unloadedOthers: true),
            suite: .init(id: "core", version: 1, title: "Core", tasks: tasks),
            settings: .init(repeats: 1, patience: 1, maxTurns: 80),
            harnesses: [BenchHarnessRecord(id: "pi", name: "Pi", version: "1.10.0", args: ["--mode", "json", "<prompt>"],
                                           coldStart: BenchColdStart(harness: "pi", seconds: 9, promptTokens: 1314, ok: true)),
                        BenchHarnessRecord(id: "opencode", name: "OpenCode", version: "1.19.6", args: ["run", "<prompt>"],
                                           coldStart: BenchColdStart(harness: "opencode", seconds: 20, promptTokens: 6549, ok: true)),
                        BenchHarnessRecord(id: "claude", name: "Claude Code", version: "2.1.346", args: ["-p", "<prompt>"],
                                           coldStart: BenchColdStart(harness: "claude", seconds: 41, promptTokens: 12007, ok: true))])
        let usage = BenchUsage(requests: 5, prompt: 9000, completion: 900, cached: 0, prefill: 20, generation: 60)
        for (index, task) in tasks.enumerated() {
            result.runs.append(benchRun(task, "pi", .passed, wall: 100 + Double(index), server: usage, firstPrompt: 1314, largest: 30000))
            result.runs.append(benchRun(task, "opencode", index < 6 ? .passed : .failed, wall: 150, server: usage, firstPrompt: 6549))
            result.runs.append(benchRun(task, "claude", index < 2 ? .passed : index == 7 ? .timeout : .failed, wall: 300, invalid: 2, editFailed: 1,
                                        server: index == 0 ? nil : usage, firstPrompt: 12007, limit: index == 6 ? "turns" : index == 7 ? "time" : nil))
        }
        result.runs.append(benchRun("t1", "claude", .infra, wall: 1, repeat: 1))
        result.state = .finished
        return result
    }

    static func benchStatistics() {
        let seven = BenchStats.wilson(7, of: 8)!, none = BenchStats.wilson(0, of: 8)!
        check(abs(seven.low - 0.529) < 0.002 && abs(seven.high - 0.978) < 0.002 && none.low == 0 && abs(none.high - 0.324) < 0.002
              && BenchStats.wilson(1, of: 0) == nil,
              "The Wilson interval: 7 of 8 is 53–98%, 0 of 8 is 0–32%")
        check(BenchStats.signTest(6, 0) == 0.03125 && BenchStats.signTest(3, 0) == 0.25 && BenchStats.signTest(0, 0) == 1
              && abs(BenchStats.signTest(5, 2) - 29.0 / 64) < 1e-9,
              "The paired sign test, exact and two-sided")
        check(BenchStats.median([3, 1, 2]) == 2 && BenchStats.median([4, 1, 2, 3]) == 2.5 && BenchStats.median([]) == nil,
              "Medians of odd and even counts, and none of nothing")
        let result = benchSample()
        let clear = BenchStats.compare("pi", "claude", in: result), tie = BenchStats.compare("pi", "opencode", in: result)
        check(clear.wins == 6 && clear.losses == 0 && clear.confidence == .clear && tie.wins == 2 && tie.confidence == .tie,
              "Harnesses are compared task by task: 6 to 0 is clear, 2 to 0 in eight tasks is a tie")
        var three = result
        three.settings.repeats = 3
        check(BenchStats.compare("pi", "opencode", in: three).confidence == .tie && BenchStats.compare("opencode", "claude", in: result).confidence == .likely,
              "With one repeat a gap of fewer than three tasks is never called; four to zero is likely")
        let rows = BenchSummary.make(result)
        let pi = rows.first { $0.harness == "pi" }!, claude = rows.first { $0.harness == "claude" }!
        check(rows.map(\.harness) == ["pi", "opencode", "claude"] && pi.passed == 8 && pi.total == 8 && pi.medianPassed == 103.5
              && claude.total == 8 && claude.setup == 1 && claude.timeouts == 1 && claude.turnLimits == 1 && claude.prompt == nil
              && pi.prompt == 9000 && claude.invalid == 2 && claude.editFailed == 1 && claude.firstPrompt == 12007 && pi.largestPrompt == 30000,
              "The summary counts every run but setup problems, and a figure some runs lack is unknown rather than a guess")
    }

    static func benchResults(_ root: URL) throws {
        let archive = BenchArchive(folder: root.appendingPathComponent("results"))
        let result = benchSample()
        try archive.save(result)
        var later = result
        later.id = "2026-12-15T08-00-00Z-0a1b"
        later.started = result.started.addingTimeInterval(3600)
        try archive.save(later)
        let mode = (try FileManager.default.attributesOfItem(atPath: archive.file(result.id).path)[.posixPermissions] as? NSNumber)?.intValue
        var bad = result
        bad.id = "../escape"
        check(archive.load(result.id) == result && archive.all().map(\.id) == [later.id, result.id] && mode == 0o600
              && (try? archive.save(bad)) == nil && archive.load("../x") == nil,
              "A result is written privately, reads back the same, and history lists the newest first")
        archive.delete(later.id)
        check(archive.all().map(\.id) == [result.id], "A result can be deleted")

        let csv = BenchExport.csv(result), lines = csv.split(separator: "\n", omittingEmptySubsequences: false)
        check(lines.count == result.runs.count + 7 && lines[0].hasPrefix("task,harness,repeat,order,outcome,score")
              && lines[1].hasPrefix("t1,pi,1,1,passed,1.000,4,4,false,100.00,,20.00,60.00,5,9000,0,900,3,")
              && lines.contains { $0.hasPrefix("t1,claude,1,1,passed,1.000,4,4,false,300.00,,,,,,,,3,") }
              && lines[result.runs.count + 2].hasPrefix("harness,version,passed,runs,rate") && lines[result.runs.count + 3].hasPrefix("pi,1.10.0,8,8,1.00,"),
              "CSV: a row per run with unknown figures left empty, then a summary per harness")
        let markdown = BenchExport.markdown(result)
        check(markdown.contains("| Pi | 8/8 | 68–100% | 1 min 44 s |") && markdown.contains("Apple M5 Max, 128 GB, macOS 27.2")
              && markdown.contains("Claude Code 2.1.346") && markdown.contains("Nothing left the Mac but the requests to the engine."),
              "Markdown: the table, the Mac, the model and the versions, ready for an issue")
        var partial = result
        partial.state = .paused
        check(markdown.contains(", 128K context\n") && !markdown.contains("- State:")
              && BenchExport.markdown(partial).contains("- State: paused, \(partial.done) of \(partial.planned) runs done, so the figures are partial\n"),
              "Markdown: the context window in the main window's units, and a run that did not finish says so, with how many runs it did")
        let json = BenchExport.text(result, as: .json)
        check((try? BenchArchive.decoder.decode(BenchResult.self, from: Data(json.utf8))) == result && json.contains("\"schema\" : 2")
              && BenchExport.Kind.allCases.map(\.fileExtension) == ["csv", "json", "md"],
              "JSON is the result itself")
        // A result as schema 1 wrote it reads, with every field of schema 2 nil; and one of schema 2 reads back whole.
        let old = try? BenchArchive.decoder.decode(BenchResult.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/result-schema-1.json")))
        check(old?.schema == 1 && old?.runs.count == 2 && old?.setup.models == nil && old?.runs[0].verdict.groups == nil
              && old?.runs.allSatisfy({ $0.model == nil && $0.testUse == nil && $0.regression == nil && $0.elided == nil && $0.loops == nil
                  && $0.scope == nil && $0.solvedAt == nil }) == true
              && old.map { value in value.runs.map(value.model(of:)) } == ["Qwen3-Coder-30B", "Qwen3-Coder-30B"]
              && old?.runs[1].verdict.problem == "3 of 12 tests passed." && old?.skipped.first?.reason == "Needs Node.js",
              "A result of schema 1 reads, and its runs' model is the result's")
        var matrix = result
        matrix.setup.models = [.init(id: "Qwen3-Coder-30B", window: 131072, sizeBytes: 17_200_000_000), .init(id: "Qwen3-8B", window: 40960)]
        matrix.runs[0].model = "Qwen3-8B"
        matrix.runs[0].verdict.groups = [.init(name: "target", tests: 4, total: 4), .init(name: "keep", tests: 0, total: 0)]
        matrix.runs[0].testUse = BenchTestUse(runs: 3, endedGreen: true)
        matrix.runs[0].regression = 0
        matrix.runs[0].elided = 2
        matrix.runs[0].loops = 1
        matrix.runs[0].scope = BenchScope(hit: ["a.py"], missed: ["b.py"], outside: ["c.py"], tests: ["tests/test_a.py"])
        matrix.runs[0].solvedAt = 41.5
        let written = BenchExport.text(matrix, as: .json)
        check((try? BenchArchive.decoder.decode(BenchResult.self, from: Data(written.utf8))) == matrix && matrix.model(of: matrix.runs[0]) == "Qwen3-8B"
              && matrix.model(of: matrix.runs[1]) == "Qwen3-Coder-30B" && written.contains("\"testUse\"") && written.contains("\"solvedAt\" : 41.5"),
              "A result of schema 2 with its models, and a run with every new figure, reads back the same")

        let advice = BenchAdvisor.advise(result, installed: ["claude": "2.1.347", "pi": "1.10.0"])
        let texts = advice.map(\.text)
        check(advice.first?.kind == .best && advice.first?.confidence == .tie && advice.first?.harness == nil
              && texts.first == "With Qwen3-Coder-30B, Pi solved 8 of 8 in a median 1 min 44 s. OpenCode (6) is not clearly behind: with 8 runs each, that is a tie. Claude Code solved 2.",
              "The advisor names the best harness, and calls a gap the runs cannot support a tie")
        check(texts.contains("Claude Code sends a 12K-token prompt before any task: 27 s at this model's prefill of 450 tok/s. Pi sends 1.3K. On the tasks both solved, Claude Code took 3.0× as long.")
              && texts.contains("With this model, Claude Code made 16 malformed tool calls and 8 edits that did not apply in 8 runs. Pi made none: its tools suit this model better.")
              && texts.contains("Claude Code stopped at 80 turns in 1 of 8 runs. More turns may help.")
              && texts.contains("Claude Code changed since this result (2.1.346 → 2.1.347). Run it again to compare.")
              && texts.contains("No run used more than 29K of the 128K context window: a smaller window would leave room.")
              && !texts.contains { $0.hasPrefix("Pi changed") },
              "The advisor speaks of the harness's own prompt, its tool calls, its limits, memory and what changed since")
        var lone = result
        lone.runs = lone.runs.filter { $0.harness == "pi" }
        lone.harnesses = [lone.harnesses[0]]
        check(BenchAdvisor.advise(lone).first?.confidence == nil && BenchAdvisor.verdict(result).hasPrefix("With Qwen3-Coder-30B: Pi 8/8 in 1 min 44 s, OpenCode 6/8, Claude Code 2/8, "),
              "With one harness there is nothing to compare; the last verdict fits on one line")
        // A crash says nothing of the model: it is named apart, with its reason, and no larger model is asked for.
        var crashed = lone
        crashed.runs = [benchRun("t1", "pi", .crashed, wall: 0)]
        crashed.runs[0].error = "Ended without a result. It said: Error: unknown option --mode"
        let fallen = BenchAdvisor.advise(crashed)
        check(fallen.map(\.kind) == [.crashes] && fallen[0].text == "Pi crashed in its run, saying: Ended without a result. It said: Error: unknown option --mode. "
              + "Its tasks were not tried, so this says nothing of the model. The run's details and its Event Log show why.",
              "A harness whose runs crashed is named apart, with its reason, and the advisor does not ask for a larger model")
        crashed.runs.append(benchRun("t2", "pi", .failed))
        check(BenchAdvisor.advise(crashed).map(\.kind) == [.best, .crashes]
              && BenchAdvisor.advise(crashed)[1].text.hasPrefix("Pi crashed in 1 of 2 runs, saying: Ended without a result."),
              "A crash beside runs that worked and failed is named as well")
        // Memory is said in the units the Mac's own "12 GB" is in, so that a peak never seems more than the Mac has.
        var pressed = result
        pressed.mac.memoryGB = 12
        pressed.runs = pressed.runs.map { run in
            var copy = run
            copy.memory.macPeak = 12_240_000_000
            copy.memory.pressure = "warning"
            return copy
        }
        check(BenchFormat.memory(12 << 30) == "12.0 GB" && BenchFormat.memory(512 << 20) == "512 MB" && BenchFormat.bytes(123_000_000) == "123 MB"
              && BenchAdvisor.advise(pressed).map(\.text).contains { $0.hasPrefix("The Mac used up to 11.4 GB of 12 GB, with memory pressure in ") },
              "Memory is said as Activity Monitor says it, and the disk as Finder does")
    }

    // MARK: The coordinator

    static func benchCoordinator(_ root: URL, suite full: BenchSuite) async throws {
        let base = root.appendingPathComponent("coordinated")
        var suite = full
        suite.tasks = ["py-paginate", "js-ttl-cache", "sh-pipeline"].map { id in full.tasks.first { $0.id == id }! }
        let stub = root.appendingPathComponent("stub-launcher.sh")
        try """
            #!/bin/sh
            tool=$1; shift
            task=$(basename "$(dirname "$(dirname "$PWD")")")
            case "$*" in *"Reply with OK."*) cat "$STUB_FIXTURES/$tool-ok.jsonl"; exit 0 ;; esac
            # The engine says once that it is down: a run can keep nothing between two runs, so the engine counts.
            if [ "$task" = sh-pipeline ] && [ "$tool" = opencode ] \
               && [ "$(/usr/bin/curl -s "http://127.0.0.1:$STUB_PORT/down-once")" = down ]; then
                echo "oMLX server is not running at http://127.0.0.1:1"
                exit 1
            fi
            case "$STUB_MODE:$tool" in
            hang:*) echo '{"type":"agent_start"}'; exec /bin/sleep 600 ;;
            *:pi) cat "$STUB_FIXTURES/pi-task.jsonl"; cp -R "$STUB_SUITE/$task/solution/." . ;;
            *) cat "$STUB_FIXTURES/opencode-task.jsonl" ;;
            esac
            """.write(to: stub, atomically: true, encoding: .utf8)
        let server = try StubServer(), outside = try StubServer()
        server.queued.withLock { $0["GET /down-once"] = [(200, "down")] }
        server.answers.withLock { $0["GET /down-once"] = (200, "up") }
        let asked = Mutex<[String]>([]), busy = Mutex(1)
        let engine = BenchEngine(
            name: "Stub", port: server.port,
            launch: { tool, _ in ["/bin/sh", stub.path, tool, "--"] }, reference: { _, model in "omlx/" + model },
            catalog: { _ in Catalog(state: .empty) },
            load: { model in asked.withLock { $0.append("load " + model) }; return .done },
            unload: { model in asked.withLock { $0.append("unload " + model) }; return .done },
            busy: { busy.withLock { value in defer { value = 0 }; return value } }, memory: { nil },
            usage: { _ in BenchUsage(requests: 1) }, version: { "stub 2" })
        var runner = BenchRunner(engine: engine, shell: ChatShell(path: "/bin/zsh", flags: []), root: base,
                                 hidden: suite.tasks.map(\.hidden), keeping: .week, settle: .milliseconds(200))
        runner.environment = env.merging(["STUB_FIXTURES": FileManager.default.currentDirectoryPath + "/Tests/BenchFixtures",
                                          "STUB_SUITE": suite.folder.path, "STUB_PORT": String(server.port), "STUB_MODE": "run"]) { $1 }
        let archive = BenchArchive(folder: base.appendingPathComponent("results"))
        let coordinator = BenchCoordinator(runner: runner, archive: archive)
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": nil]) }
        coordinator.versions = { $0 == "pi" ? "1.10.0" : "1.19.6" }
        coordinator.outside = ("127.0.0.1", outside.port)
        coordinator.idleStep = .milliseconds(50)
        let plan = BenchPlan(suite: suite, harnesses: [BenchHarness.named("pi")!, BenchHarness.named("opencode")!], model: "m",
                             window: 32768, repeats: 2, others: ["other"], unloadOthers: true)
        let order = plan.cells(run: "x").map { "\($0.task.id) \($0.repeat) \($0.harness.id)" }
        check(order.prefix(6) == ["py-paginate 1 pi", "py-paginate 1 opencode", "py-paginate 2 opencode", "py-paginate 2 pi",
                                  "js-ttl-cache 1 opencode", "js-ttl-cache 1 pi"]
              && plan.cells(run: "x", skipping: ["js-ttl-cache"]).count == 8 && plan.cells(run: "x").last?.order == 12,
              "Cells run task by task, the harnesses' order turned one step for each task and each repeat")
        check(abs(plan.estimate() - (12 * (600.0 / 3 + 15) + 240)) < 1, "Without history a run is estimated at a third of each task's time")

        coordinator.chatsBusy = { true }
        coordinator.start(plan)
        check(coordinator.phase == .failed("A chat is working. When it is done, start the benchmark again: both would share Stub."),
              "A benchmark does not start while a chat works: both would share oMLX")
        coordinator.chatsBusy = { false }

        coordinator.start(plan)
        let clock = ContinuousClock(), began = clock.now
        while (coordinator.result?.runs.count ?? 0) < 1, clock.now - began < .seconds(60) { try await Task.sleep(for: .milliseconds(20)) }
        let awake = coordinator.holdingAwake
        coordinator.pauseAfterThisRun()
        await coordinator.settle()
        let paused = coordinator.result!
        check(coordinator.phase == .paused && paused.state == .paused && paused.runs.count < 9 && archive.load(paused.id)?.state == .paused
              && awake && !coordinator.holdingAwake && paused.skipped == [BenchSkip(task: "js-ttl-cache", reason: "Needs Node.js")]
              && paused.harnesses.allSatisfy { $0.coldStart?.ok == true } && paused.harnesses.map(\.coldStart?.promptTokens) == [1247, 6549]
              && paused.harnesses.map(\.version) == ["1.10.0", "1.19.6"] && paused.setup.version == "stub 2"
              && paused.setup.missing == ["the model's memory"] && asked.withLock { $0 } == ["unload other", "load m"],
              "A benchmark checks the Mac, unloads the other models, loads its own, warms each harness up, and pauses after a run"
              + (paused.state == .paused ? "" : ": \(paused.problem ?? "")"))

        let again = BenchPlan.resuming(paused, suites: [suite])
        check(again?.harnesses.map(\.id) == ["pi", "opencode"] && again?.repeats == 2 && again?.unloadOthers == false
              && BenchPlan.resuming(paused, suites: []) == nil,
              "A paused result is resumed with its own plan, and not at all without its suite")
        coordinator.resume(paused, plan: again!)
        await coordinator.settle()
        let done = coordinator.result!
        let rows = BenchSummary.make(done)
        let firsts = done.runs.filter(\.outcome.counts).prefix(4).map { "\($0.task) \($0.repeat) \($0.harness)" }
        check(coordinator.phase == .finished && done.state == .finished && done.finished != nil && done.counted.count == 8
              && done.runs.count == 9 && done.runs.filter { $0.outcome == .infra }.map(\.id) == ["sh-pipeline/opencode/1"]
              && rows.map(\.passed) == [4, 0] && rows.map(\.total) == [4, 4]
              && firsts == ["py-paginate 1 pi", "py-paginate 1 opencode", "py-paginate 2 opencode", "py-paginate 2 pi"]
              && Set(done.runs.map(\.order)).count == 9 && asked.withLock { $0.last } == "load m"
              && archive.load(done.id).map { ($0.state, $0.runs.map(\.id), $0.runs.map(\.outcome)) } ?? (.failed, [], []) == (done.state, done.runs.map(\.id), done.runs.map(\.outcome)),
              "Resumed, it runs the cells left in order, tries a setup problem once more, and writes the whole result"
              + (done.state == .finished ? "" : ": \(done.problem ?? "")"))

        coordinator.runner.environment["STUB_MODE"] = "hang"
        var short = plan
        short.harnesses = [BenchHarness.named("pi")!]
        short.repeats = 1
        coordinator.start(short)
        let waiting = clock.now
        while coordinator.phase != .running || coordinator.current == nil, clock.now - waiting < .seconds(60) {
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(300))
        coordinator.stop()
        await coordinator.settle()
        check(coordinator.result?.state == .stopped && coordinator.result?.runs.isEmpty == true && !coordinator.holdingAwake
              && archive.all().count == 2,
              "Stop ends the run under way at once, without a score, and the result says it was stopped")
    }
}

extension BenchUsage {
    static func + (a: BenchUsage, b: BenchUsage) -> BenchUsage {
        BenchUsage(requests: a.requests + b.requests, prompt: a.prompt + b.prompt, completion: a.completion + b.completion,
                   cached: a.cached + b.cached, prefill: a.prefill + b.prefill, generation: a.generation + b.generation)
    }
}

extension Tests {
    // MARK: The window

    /// An engine for checks that must never reach one.
    nonisolated static let inertEngine = BenchEngine(
        name: "oMLX", port: 1, launch: { _, _ in fatalError("Unexpected harness") }, reference: { _, model in model },
        catalog: { _ in Catalog(state: .offline) }, load: { _ in fatalError("Unexpected load") }, unload: { _ in fatalError("Unexpected unload") },
        busy: { 0 }, memory: { nil }, usage: { _ in nil }, version: { "0.8.6" })

    /// A result of the shipped tasks, for the pictures and the window's checks: the sample's runs on the real task names.
    static func benchShippedSample(_ suite: BenchSuite, model: String) -> BenchResult {
        var result = benchSample()
        let ids = suite.tasks.map(\.id)
        result.suite = .init(id: suite.id, version: suite.version, title: suite.title, tasks: ids)
        result.setup.model = model
        result.runs = result.runs.map { run in
            var copy = run
            copy.task = ids[(Int(run.task.dropFirst()) ?? 1) - 1]
            return copy
        }
        return result
    }

    static func benchWindow(_ root: URL, suites folder: URL) async throws {
        // The app's engine decides how a harness starts: oMLX's own launcher, or the app's helper for another engine,
        // which tells each harness of the app's provider. Only oMLX keeps a count of tokens.
        let omlx = BenchEngine.make(OMLXEngine(cli: "/opt/omlx-cli")), ollama = BenchEngine.make(
            OllamaEngine(base: URL(string: "http://127.0.0.1:1")!, helper: "/opt/Shellstar", folder: root))
        check(omlx.name == "oMLX" && omlx.launch("pi", "m") == ["/opt/omlx-cli", "launch", "pi", "--model", "m", "--"]
              && omlx.reference("opencode", "m") == "omlx/m"
              && ollama.name == "Ollama" && ollama.port == 1 && ollama.launch("pi", "m") == ["/opt/Shellstar", "--run", "ollama", "launch", "pi", "--model", "m", "--"]
              && ollama.reference("opencode", "m") == "shellstar/m" && ollama.usage(Date()) == nil && ollama.launch("pi", "-x") == nil,
              "A harness starts through the app's engine, as a chat does, and an engine without a count of tokens says so")
        let store = Store(root.appendingPathComponent("window-store"))
        var services = inert
        let listed = Harness.parse("  claude  Claude Code (installed)\n  codex  Codex (installed)\n  opencode  OpenCode (not installed)\n  pi  Pi (installed)")
        services.harnesses = { _, _ in listed }
        let picker = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: services)
        picker.catalog = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        await picker.survey()
        let suites = BenchSuite.available(in: folder)
        let archive = BenchArchive(folder: root.appendingPathComponent("window-results"))
        // The window measures and deletes its own runner's run folders: these checks', never the Mac's.
        let runs = root.appendingPathComponent("window-runs")
        var runner = BenchRunner(engine: inertEngine)
        runner.root = runs
        let coordinator = BenchCoordinator(runner: runner, archive: archive)
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": nil]) }
        let model = BenchWindowModel(coordinator: coordinator, archive: archive, suites: suites, state: picker)
        await model.look()
        model.model = "mini"
        let offers = model.offers
        check(offers.map(\.id) == ["pi", "claude", "opencode"] && offers[0].available
              && offers[1].reason == "Needs \(Catalog.size(Catalog.minimum)) context" && offers[2].reason == "Not installed"
              && model.others == "Codex is not in the benchmark yet." && model.harnesses.map(\.id) == ["pi"],
              "The window offers what can run first, and greys the rest with why: Claude Code needs more context than this model has")
        model.model = large
        let plan = model.plan
        check(model.harnesses.map(\.id) == ["claude", "pi"] && plan?.model == large && plan?.others == [medium] && plan?.unloadOthers == true
              && plan?.suite.tasks.count == 8 && model.skipped == ["js-ttl-cache", "js-big-file-edit"] && model.blocker.isEmpty,
              "With a large model both run; the other loaded model is to be unloaded, and the tasks that need Node.js are left out")
        check(model.summary.hasPrefix("Loads \(large). Unloads \(medium). Runs Claude Code and Pi on 6 tasks: 12 runs, one at a time")
              && model.summary.contains("no network beyond oMLX") && model.cautions.filter { $0.hasSuffix(" is left out: Needs Node.js.") }.count == 2,
              "The start sheet says what will be loaded and unloaded, what runs, and what is left out")
        model.suiteChoice = .quick
        model.repeats = 3
        check(model.plan?.suite.tasks.count == 3 && model.plan?.repeats == 3 && model.title(.quick) == "Quick (3 tasks)",
              "Quick runs three short tasks")
        model.chosen = []
        check(model.plan == nil && model.blocker == "Choose at least one harness that can run.", "Start waits for a harness")
        model.chosen = ["pi"]
        let unchanged = store.signature
        model.keeping = .never
        await picker.settled()
        check(model.plan?.keeping == .never && store.benchmarkKeeping == .never && store.signature != unchanged,
              "Run folders can be left out: the choice is the app's, kept for the next benchmark too, and a window sees it change")
        var away = inertEngine
        away.local = false
        let elsewhere = BenchCoordinator(runner: BenchRunner(engine: away), archive: archive)
        if let plan = model.plan { elsewhere.start(plan) }
        check(model.plan != nil && elsewhere.phase == .failed(BenchCoordinator.remote("oMLX")) && elsewhere.result == nil
              && !BenchEngine.make(EndpointEngine(settings: EndpointSettings(url: "http://192.168.1.20:8080", confirmed: "http://192.168.1.20:8080"),
                                                  key: "", helper: "/nowhere", live: EndpointLive())).local
              && BenchEngine.make(EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:8080"), key: "", helper: "/nowhere",
                                                 live: EndpointLive())).local,
              "An engine on another computer is not benchmarked, and the reason is said: the sandbox reaches only this Mac")
        let keyed = BenchEngine.make(EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:8080"), key: "sk-bench", helper: "/nowhere",
                                                    live: EndpointLive()))
        let unkeyed = BenchEngine.make(EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:8080"), key: "", helper: "/nowhere",
                                                      live: EndpointLive()))
        check(keyed.outside("claude").environment == ["SHELLSTAR_ENGINE_KEY": "sk-bench"] && unkeyed.outside("claude") == BenchOutside(),
              "A run on the custom endpoint gets its key from the app in the environment, since the app's socket is out of its reach")

        // History: a result is shown, exported, run again and deleted.
        let sample = benchShippedSample(suites[0], model: large)
        try archive.save(sample)
        var paused = sample
        paused.id = "2026-12-15T08-00-00Z-0a1b"
        paused.started = sample.started.addingTimeInterval(3600)
        paused.state = .paused
        paused.runs = Array(sample.runs.prefix(5))
        try archive.save(paused)
        model.reload()
        model.selection = .result(sample.id)
        var exported: [(String, String)] = []
        model.exporter = { text, name, _ in exported.append((text, name)) }
        model.export(sample, as: .markdown)
        check(model.history.map(\.id) == [paused.id, sample.id] && model.shown?.id == sample.id
              && exported.first?.1 == "Harness Benchmark \(large) 2026-12-14.md" && exported.first?.0.contains("| Pi | 8/8 |") == true,
              "History lists the newest first, and a result is exported as the file chosen")
        check(model.resumable(paused) && !model.resumable(sample), "A paused result can go on; a finished one can't")
        model.runAgain(sample)
        check(model.selection == .new && model.chosen == ["pi", "opencode", "claude"] && model.suiteChoice == .core && model.repeats == 1,
              "Run Again sets up the same harnesses and tasks")
        picker.noteBenchmark(model.history)
        check(picker.benchmarkVerdict.hasPrefix("With \(large): Pi 8/8"), "Settings says the last finished result in a line")
        model.delete(paused)
        check(model.history.map(\.id) == [sample.id] && archive.load(paused.id) == nil, "A result can be deleted from the history")

        // The app's window: made once, from the Window menu, and a quit asks while a run is under way.
        let delegate = AppDelegate(forceWindow: true, state: picker)
        var fronted: [NSWindow] = []
        delegate.front = { window, _ in fronted.append(window) }
        delegate.benchmark().coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": nil]) }
        delegate.benchmark().coordinator.versions = { _ in nil }
        picker.openBenchmark()
        guard let window = delegate.benchmarkWindow else { fatalError("FAILED: the benchmark opens a window") }
        defer { window.contentViewController = nil; window.close() }
        delegate.showBenchmark(nil)
        check(fronted.count == 2 && fronted.allSatisfy { $0 === window } && window.title == BenchWindow.title
              && window.frameAutosaveName == BenchWindow.autosave && !window.isVisible,
              "Window › Harness Benchmark opens one window, and asked again brings the same one forward")
        try await settle(window)
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let outlines = views(window.contentView?.superview ?? window.contentView!).compactMap { $0 as? NSOutlineView }
        if outlines.first.map({ $0.numberOfRows < 3 }) ?? true {
            print("Sidebar outlines: \(outlines.map(\.numberOfRows)), history \(delegate.benchmark().history.count)")
        }
        check(outlines.first.map { $0.numberOfRows >= 3 } == true, "The sidebar lists New Benchmark and the history")
        let menus = MainMenu.make(target: delegate, action: #selector(AppDelegate.run(_:)), browser: { nil })
        let windows: [NSMenuItem] = menus.bar.items.first { $0.title == "Window" }?.submenu?.items ?? []
        let item: NSMenuItem? = windows.first { $0.title == BenchWindow.title }
        let shortcut: NSEvent.ModifierFlags = [.command, .shift]
        check(item?.action == #selector(AppDelegate.showBenchmark(_:)) && item?.keyEquivalent == "b"
              && item?.keyEquivalentModifierMask == shortcut,
              "The Window menu has Harness Benchmark, with Shift-Command-B")

        // Settings: one row opens the window, and a search finds it by what it does, its run folders too.
        let rows = SettingsCatalog.rows.filter { $0.id.hasPrefix("benchmark") }
        func found(_ query: String) -> [String] { SettingsCatalog.search(query).flatMap(\.rows).map(\.id) }
        check(rows.map(\.id) == ["benchmark"] && rows.allSatisfy { $0.pane == .harnesses }
              && SettingsCatalog.sections(in: .harnesses).first { $0.title == "Harness Benchmark" }?.showsHeading == false
              && found("benchmark").contains("benchmark") && found("compare").contains("benchmark") && found("run folders").contains("benchmark"),
              "Settings › Harnesses has a row that opens the benchmark, and a search finds it")
        picker.setBenchmarkKeeping(.failed)
        await picker.settled()
        check(store.benchmarkKeeping == .failed && model.keeping == .failed && delegate.benchmark().keeping == .failed,
              "How long run folders stay is kept in the settings folder, and every benchmark window follows it")

        // The run folders: measured for the window, and deleted but for a run under way.
        for name in ["2026-12-15T08-00-00Z-0a1b", "2026-12-15T09-00-00Z-0c2d"] {
            let folder = runs.appendingPathComponent(name).appendingPathComponent("py-paginate-pi-1")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(count: 4096).write(to: folder.appendingPathComponent("events.jsonl"))
        }
        await model.look()
        _ = await until { (picker.benchmarkFolders ?? 0) >= 8192 }
        let measured = picker.benchmarkFolders ?? 0
        picker.benchmarkRunning = { ["2026-12-15T09-00-00Z-0c2d"] }
        model.deleteFolders()
        _ = await until { (picker.benchmarkFolders ?? 0) < 8192 }
        check(measured >= 8192 && !fm.fileExists(atPath: runs.appendingPathComponent("2026-12-15T08-00-00Z-0a1b").path)
              && fm.fileExists(atPath: runs.appendingPathComponent("2026-12-15T09-00-00Z-0c2d").path),
              "Delete Run Folders measures again after, and spares the run under way")

        // Without the item in the menu bar, the app goes with its window: every way out asks about a run under way.
        let aloneStore = Store(root.appendingPathComponent("alone"))
        try aloneStore.setMenuBar(false)
        let alone = PickerState(store: aloneStore, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: services)
        let lone = AppDelegate(forceWindow: true, state: alone)
        var made: [NSWindow] = []
        lone.front = { window, _ in made.append(window) }
        lone.confirm = { _ in true }
        var asked = 0, agree = false
        lone.confirmBenchmark = { asked += 1; return agree }
        lone.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        guard let app = NSApp as? TestApp, let main = made.first else { fatalError("FAILED: The app delegate makes a window") }
        check(lone.windowShouldClose(main) && lone.applicationShouldTerminate(app) == .terminateNow && asked == 0,
              "With no benchmark under way, closing the window and quitting ask nothing about it")
        lone.benchmark().coordinator.pretend(sample, phase: .running, current: nil, live: BenchLive())
        let quits = app.quits
        check(!lone.windowShouldClose(main) && lone.applicationShouldTerminate(app) == .terminateCancel && asked == 2,
              "With one under way, closing the window asks, as quitting does, and Cancel keeps both")
        alone.quit()
        try await Task.sleep(for: .milliseconds(300))
        check(asked == 3 && app.quits == quits, "So does Escape, which would end the app with its window")
        agree = true
        check(lone.windowShouldClose(main) && asked == 4, "Agreed, the window may close")
        lone.benchmark().coordinator.pretend(sample, phase: .idle, current: nil, live: BenchLive())
        main.contentViewController = nil
    }

    /// The window at the size it opens at: setting up, a run under way, a result, and one run's detail.
    static func renderBenchmark(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let folder = fm.temporaryDirectory.appendingPathComponent("bench-render-" + UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        let archive = BenchArchive(folder: folder)
        let suites = BenchSuite.available(in: URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Benchmark/Suites"))
        let coordinator = BenchCoordinator(runner: BenchRunner(engine: inertEngine), archive: archive)
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": "/opt/homebrew/bin/node"]) }
        let model = BenchWindowModel(coordinator: coordinator, archive: archive, suites: suites, state: state)
        model.model = large
        let sample = benchShippedSample(suites[0], model: large)
        var older = sample
        older.id = "2026-12-10T19-00-00Z-1c2d"
        older.started = sample.started.addingTimeInterval(-4 * 86400)
        older.setup.model = medium
        try archive.save(older)
        try archive.save(sample)
        model.reload()
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-Setup-" + suffix, BenchWindow.size)

        model.selection = .result(sample.id)
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-Results-" + suffix, BenchWindow.size)

        var running = sample
        running.id = "2026-12-15T09-00-00Z-9e8f"
        running.state = .running
        running.runs = Array(sample.runs.prefix(10))
        let cell = BenchRunner.Cell(run: running.id, task: suites[0].tasks[3], harness: BenchHarness.named("pi")!, model: large)
        coordinator.pretend(running, phase: .running, current: cell, live: BenchLive(elapsed: 74, steps: [
            BenchStep(kind: .read, text: "cache.js", at: 6),
            BenchStep(kind: .ran, text: "node --test", result: "exit 1", failed: true, at: 21),
            BenchStep(kind: .edited, text: "cache.js", at: 48),
            BenchStep(kind: .ran, text: "node --test", result: "exit 0", at: 70),
        ], calls: 9, harnessMemory: 182_000_000))
        // The coordinator writes a result as it starts, and the history lists it at once.
        try archive.save(running)
        model.reload()
        model.selection = .result(running.id)
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-Running-" + suffix, BenchWindow.size)

        var run = sample.runs[2]
        run.steps = [BenchStep(kind: .read, text: "paginate.py", at: 4), BenchStep(kind: .edited, text: "paginate.py", at: 30),
                     BenchStep(kind: .ran, text: "python3 -m pytest -q", result: "exit 0", at: 52)]
        run.diff = BenchDiff(files: 1, added: 3, removed: 2)
        let detail = BenchRunDetail(run: run, result: sample, close: {})
        try render(AnyView(detail), "BenchRun-" + suffix, NSHostingView(rootView: detail).fittingSize)
    }
}
