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
        benchLeftOut()
        try benchParsers()
        try benchNewStreams()
        benchOutcomes()
        try await benchSandbox(root)
        try await benchProxy(root)
        try await benchProtocol(root, suite: suite, suites: suites)
        try await benchProcesses(root)
        try await benchVerifier(root, suite: suite)
        try await benchTampering(root, suites: suites)
        try await benchRunner(root, suite: suite)
        try await benchMeasures(root, suites: suites)
        try await benchCodex(root)
        try await benchOpenCode2(root, suite: suite)
        benchStatistics()
        benchEvidence()
        try benchDeadTools(root)
        try benchResults(root)
        try await benchCoordinator(root, suite: suite)
        try await benchWindow(root, suites: suites)
    }

    /// The harnesses chats can use that the benchmark can't run, as the window names them under its list: one line for
    /// each reason, whichever of them are left out.
    private static func benchLeftOut() {
        let hermes = "Hermes Agent is not in the benchmark: it runs its tools in a separate background service, outside the benchmark's sandbox."
        // Every other harness chats can use is in the benchmark: those not in it yet are stand-ins, named by their ids.
        check(BenchHarness.named("hermes") == nil && BenchHarness.reason([]) == "" && BenchHarness.reason(["hermes"]) == hermes
              && BenchHarness.reason(["aider"]) == "aider is not in the benchmark yet: the app can't start it headless."
              && BenchHarness.reason(["aider", "crush"]) == "aider and crush are not in the benchmark yet: the app can't start them headless."
              && BenchHarness.reason(["aider", "hermes"]) == hermes + "\naider is not in the benchmark yet: the app can't start it headless.",
              "A harness left out says why, Hermes Agent for its background service outside the sandbox; none left out, nothing")
        let out = Harness.known.filter { BenchHarness.named($0.id) == nil }, lines = BenchHarness.reason(out.map(\.id)).split(separator: "\n")
        check(out.allSatisfy { BenchHarness.reason([$0.id]).hasPrefix($0.name + " is not in the benchmark") }
              && out.allSatisfy { harness in lines.contains { $0.contains(harness.name) } } && lines.count <= out.count,
              "Every harness that chats can use and the benchmark can't run is named, with its reason")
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
        check(first.map(found.missing) == [] && BenchToolchains(found: ["sh": "/bin/sh"]).reason(for: first!) == "Needs Node.js 22.18 or later",
              "A program with a version is looked for by its name, and a missing one says which version will do")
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
        // Versions: each program says its own in its own words, and a task that needs a later one is left out with both.
        check(BenchToolchains.version("v24.11.1") == [24, 11, 1] && BenchToolchains.version("Python 3.9.6") == [3, 9, 6]
              && BenchToolchains.version("go version go1.23.4 darwin/arm64") == [1, 23, 4]
              && BenchToolchains.version("cargo 1.83.0 (5ffbef321 2024-10-29)") == [1, 83, 0]
              && BenchToolchains.version("swift-driver version: 1.115 Apple Swift version 6.0.3 (swiftlang-6.0.3.1.10 clang-1600.0.30.1)") == [6, 0, 3]
              && BenchToolchains.version("-") == nil && BenchToolchains.version("node 7") == nil
              && BenchToolchains.atLeast([22, 18, 0], [22, 18]) && !BenchToolchains.atLeast([22, 9, 1], [22, 18]) && BenchToolchains.atLeast([23], [22, 18])
              && !BenchToolchains.atLeast([3, 8, 18], [3, 9]),
              "A version is read from what each program prints, and compared number by number")
        var aged = BenchToolchains.parse("/usr/local/bin/node\n/usr/bin/python3\n/opt/homebrew/bin/go\n-\n/usr/bin/swiftc\n",
                                         programs: ["node", "python3", "go", "cargo", "swiftc"], developerTools: false)
        aged.read(versions: "Welcome!\nv20.11.1\ngo version go1.23.4 darwin/arm64\n", programs: ["node", "go"])
        let needy = BenchTask(id: "x", title: "X", version: 2, language: "ts", difficulty: "easy", timeout: 1, maxTurns: 1,
                              requires: ["node>=22.18", "go>=1.22", "python3>=3.9", "cargo"], verify: .init(command: ["true"], timeout: 1))
        let fresh = BenchToolchains(found: ["node": "/n", "go": "/g", "python3": "/p", "cargo": "/c"], versions: ["node": [24, 1]])
        check(aged.versions == ["node": [20, 11, 1], "go": [1, 23, 4]] && !aged.has("swiftc") && aged.old(for: needy) == ["node"]
              && aged.reason(for: needy) == "Needs Node.js 22.18 or later (this Mac has 20.11.1) and Python 3.9 or later and Rust"
              && fresh.reason(for: needy) == nil && BenchToolchains.title("swiftc") == "Swift" && BenchToolchains.title("go", version: "1.22") == "Go 1.22 or later",
              "A program older than the task needs leaves it out with the version this Mac has; one whose version is unknown does not")
    }

    // MARK: The streams

    private static func fixture(_ name: String) throws -> BenchTrace {
        let text = try String(contentsOfFile: "Tests/BenchFixtures/\(name).jsonl", encoding: .utf8)
        var parser = BenchParser(harness: String(name.prefix { $0 != "-" }) == "omlx" ? "claude" : String(name.prefix { $0 != "-" }))
        for line in text.split(whereSeparator: \.isNewline) where !BenchParser.repeats(line) { parser.feed(line) }
        return parser.finished()
    }

    /// Qwen Code, Goose and Mistral Vibe, as they ran a warm-up and py-log-triage on Qwen3-1.7B in the macOS 26 VM
    /// (llama-server, through the proxy, in the app's sandbox), and Oh My Pi's warm-up there.
    private static func benchNewStreams() throws {
        let qwenOK = try fixture("qwen-ok"), qwen = try fixture("qwen-task")
        check(qwenOK.finished && !qwenOK.failed && qwenOK.stop == "success" && qwenOK.reported.calls == 1 && qwenOK.firstPrompt == 7775
              && qwen.finished && qwen.reported.calls == 2 && qwen.turns == 2 && qwen.firstPrompt == 8121 && qwen.largestPrompt == 16747
              && qwen.steps.map(\.kind) == [.searched] && qwen.steps.first?.result == "" && qwen.tools.errors == 0
              && qwen.reported.output == 384,
              "Qwen Code's stream is read as Claude Code's, its empty opening message is no request, and its tools are named")
        let gooseOK = try fixture("goose-ok"), goose = try fixture("goose-task")
        check(gooseOK.finished && !gooseOK.failed && gooseOK.stop == "complete" && gooseOK.reported.calls == 1
              && gooseOK.reported.input == 4374 && gooseOK.reported.cacheRead == 3 && gooseOK.reported.output == 8 && gooseOK.noise >= 3,
              "Goose's stream is read: one request for each of its messages, its tokens from the end, its banner passed over")
        check(goose.finished && goose.reported.calls == 4 && goose.turns == 4 && goose.tools.calls == 3
              && goose.steps.map(\.kind) == [.ran, .ran, .ran] && goose.steps[0].text == "Ran `cat logs/import-2026-03-14.log`"
              && goose.steps.allSatisfy { $0.result == "exit 0" && !$0.failed }
              && goose.reported.input == 32309 - 24576 && goose.reported.cacheRead == 24576 && goose.reported.output == 578,
              "and its shell's calls are steps, with their results")
        var failing = BenchParser(harness: "goose", tests: ["python3 -m unittest"])
        failing.feed(#"{"type":"message","message":{"id":"c1","role":"assistant","content":[{"type":"toolRequest","id":"t1","toolCall":{"status":"success","value":{"name":"shell","arguments":{"command":"python3 -m unittest"}}}}]}}"#)
        failing.feed(#"{"type":"message","message":{"id":"m1","role":"user","content":[{"type":"toolResponse","id":"t1","toolResult":{"status":"success","value":{"content":[{"type":"text","text":"FAILED (failures=2)\nCommand exited with code 1"}],"isError":true}}}]}}"#)
        failing.feed(#"{"type":"message","message":{"id":"c2","role":"assistant","content":[{"type":"toolRequest","id":"t2","toolCall":{"status":"error","error":"Could not interpret tool use parameters"}}]}}"#)
        failing.feed(#"{"type":"message","message":{"id":"m2","role":"user","content":[{"type":"toolResponse","id":"t2","toolResult":{"status":"error","error":"invalid"}}]}}"#)
        failing.feed(#"{"type":"message","message":{"id":"c3","role":"assistant","content":[{"type":"toolRequest","id":"t3","toolCall":{"status":"success","value":{"name":"edit","arguments":{"path":"/w/calc.py","before":"a","after":"b"}}}}]}}"#)
        failing.feed(#"{"type":"message","message":{"id":"m3","role":"user","content":[{"type":"toolResponse","id":"t3","toolResult":{"status":"error","error":"The before text was not found in the file"}}]}}"#)
        let failed = failing.finished()
        check(failed.steps.map(\.result) == ["exit 1", "invalid call", "not applied"] && failed.tools.commandFailed == 1 && failed.tools.invalid == 1
              && failed.tools.editFailed == 1 && failed.testRuns == 1 && failed.steps[2].text == "Edited calc.py" && !failed.finished,
              "A command that fails, a call Goose can't read and an edit that does not apply are told apart; with no end, it did not finish")
        let vibeOK = try fixture("vibe-ok"), vibe = try fixture("vibe-task")
        check(vibeOK.finished && !vibeOK.failed && vibeOK.stop == "completed" && vibeOK.firstReply != nil
              && vibe.finished && vibe.stop == "completed" && vibe.tools.calls == 8 && vibe.steps.allSatisfy { $0.kind == .tool }
              && vibe.steps.first?.text == "Used search_tool_functions" && vibe.loops == 1 && vibe.reported.calls == nil,
              "Vibe's stream is read: its effects are steps, it ended on the model's own message, and it says nothing of tokens")
        var vibeRun = BenchParser(harness: "vibe", tests: ["python3 -m unittest"])
        vibeRun.feed("Reading API keys from the macOS Keychain (set them as environment variables to skip this)")
        vibeRun.feed(#"{"type":"effect","toolCallId":"a","detail":{"toolName":"bash","input":{"command":"python3 -m unittest"}},"state":{"status":"running"}}"#)
        vibeRun.feed(#"{"type":"effect","toolCallId":"a","detail":{"toolName":"bash","input":{"command":"python3 -m unittest"}},"state":{"status":"completed","output":{"exit_code":1}}}"#)
        vibeRun.feed(#"{"type":"effect","toolCallId":"b","detail":{"toolName":"search_replace","input":{"file_path":"calc.py"}},"state":{"status":"failed","error":{"message":"search text not found"}}}"#)
        vibeRun.feed(#"{"type":"notice","level":"error","message":"Rate limited"}"#)
        let vibeFailed = vibeRun.finished()
        check(vibeFailed.tools.calls == 2 && vibeFailed.steps.map(\.result) == ["exit 1", "not applied"] && vibeFailed.testRuns == 1
              && vibeFailed.failed && vibeFailed.finished && vibeFailed.error == "Rate limited" && vibeFailed.noise == 1,
              "An effect that comes again as it settles is one step; a failed command, a failed edit and an error notice are read")
        let omp = try fixture("omp-ok")
        check(omp.finished && !omp.failed && omp.tools.calls == 1 && omp.steps.first?.kind == .edited && omp.reported.calls == 2
              && omp.firstPrompt == 15904 && omp.reported.output == 33,
              "Oh My Pi's stream is read as Pi's: its warm-up, where the model wrote a file before it said OK")
        try benchCopilot()
        try benchOpenClaw()
    }

    /// Copilot CLI 1.0.127, as it ran a warm-up and py-stockroom-red-ci on Qwen3-4B-Instruct-2507 in the macOS 27 VM
    /// (oMLX, through the proxy, in the app's sandbox), and as a window too small for it ended it there.
    private static func benchCopilot() throws {
        let ok = try fixture("copilot-ok")
        check(ok.finished && !ok.failed && ok.stop == "completed" && ok.turns == 1 && ok.reported.calls == 1 && ok.reported.output == 1
              && ok.reported.prompt == nil && ok.firstReply != nil && ok.tools.calls == 0 && ok.noise == 0,
              "Copilot CLI's warm-up is read: one request, which wrote OK, and its result ended it well")
        let task = try fixture("copilot-task")
        check(task.finished && !task.failed && task.stop == "completed" && task.turns == 7 && task.reported.calls == 7
              && task.reported.output == 1403 && task.reported.prompt == nil && task.retries == 2 && task.tools.calls == 8
              && task.tools.errors == 0 && task.testRuns == 0
              && task.steps.map(\.kind) == [.read, .read, .searched, .read, .edited, .edited, .edited, .edited]
              && task.steps.first?.text == "Read README.md" && task.steps.last?.text == "Edited output.py",
              "Copilot CLI's run of a task is read: a request a part at a time, its tokens those the proxy counted, the requests "
              + "oMLX aborted and it tried again as retries, and each tool once, in the model's message and as it starts")
        let delta = #"{"type":"assistant.message_delta","data":{"messageId":"m","deltaContent":"O"},"ephemeral":true}"#
        check(BenchParser.repeats(delta[...]) && BenchParser.repeats(#"{"type":"assistant.reasoning_delta","data":{}}"#[...])
              && BenchParser.repeats(#"{"type":"assistant.tool_call_delta","data":{}}"#[...])
              && !BenchParser.repeats(#"{"type":"assistant.message","data":{}}"#[...]),
              "Copilot CLI's events of a token each are not kept: its whole message says them again")
        var run = BenchParser(harness: "copilot", tests: ["python3 -m unittest"])
        run.feed(#"{"type":"assistant.turn_start","data":{"turnId":"0"}}"#)
        run.feed(#"{"type":"assistant.message","data":{"messageId":"m1","apiCallId":"c1","content":"","outputTokens":40,"toolRequests":[{"toolCallId":"t1","name":"bash","arguments":{"command":"python3 -m unittest","description":"Run the tests"}},{"toolCallId":"t2","name":"edit","arguments":{"path":"/w/calc.py","old_str":"a","new_str":"b"}}]}}"#)
        run.feed(#"{"type":"tool.execution_start","data":{"toolCallId":"t1","toolName":"bash","arguments":{"command":"python3 -m unittest"}}}"#)
        run.feed(#"{"type":"tool.execution_complete","data":{"toolCallId":"t1","success":true,"result":{"content":"FAILED (failures=2)\n<exited with exit code 1>"}}}"#)
        run.feed(#"{"type":"tool.execution_complete","data":{"toolCallId":"t2","success":false,"error":{"message":"No match found for old_str in /w/calc.py"}}}"#)
        run.feed(#"{"type":"assistant.turn_start","data":{"turnId":"1"}}"#)
        run.feed(#"{"type":"model.call_failure","data":{"statusCode":500,"source":"top_level"},"ephemeral":true}"#)
        run.feed(#"{"type":"assistant.turn_retry","data":{"turnId":"1","reason":"api_error"},"ephemeral":true}"#)
        run.feed(#"{"type":"assistant.message","data":{"messageId":"m2","apiCallId":"c2","content":"Done","outputTokens":5,"chunkIndex":0,"chunkCount":2}}"#)
        run.feed(#"{"type":"assistant.message","data":{"messageId":"m3","apiCallId":"c2","content":".","outputTokens":5,"chunkIndex":1,"chunkCount":2}}"#)
        run.feed(#"{"type":"session.compaction_complete","data":{"success":false,"outcome":"failed","error":"compaction model call failed"}}"#)
        run.feed(#"{"type":"session.compaction_complete","data":{"success":true,"outcome":"applied","compactionTokensUsed":{"requestCount":1,"inputTokens":15567,"outputTokens":906}}}"#)
        run.feed(#"{"type":"assistant.turn_start","data":{"turnId":"0"},"agentId":"a1"}"#)
        run.feed(#"{"type":"tool.execution_start","data":{"toolCallId":"t9","toolName":"view","arguments":{"path":"/w/README.md"}},"agentId":"a1"}"#)
        run.feed(#"{"type":"tool.execution_complete","data":{"toolCallId":"t9","success":false,"error":{"code":"denied","message":"Permission denied and could not request permission from user"}},"agentId":"a1"}"#)
        run.feed(#"{"type":"session.error","data":{"errorType":"query","message":"Failed to get response from the AI model; retried 5 times"},"agentId":"a1"}"#)
        run.feed(#"{"type":"result","timestamp":"2026-12-16T20:40:07.600Z","sessionId":"s","exitCode":0,"usage":{"premiumRequests":0}}"#)
        let done = run.finished()
        check(done.finished && !done.failed && done.error == nil && done.stop == "completed" && done.turns == 3 && done.reported.calls == 3
              && done.reported.output == 956 && done.compactions == 1
              && done.reported.prompt == nil && done.retries == 1 && done.tools.calls == 3 && done.steps.map(\.kind) == [.ran, .edited, .read]
              && done.steps.map(\.result) == ["exit 1", "not applied", "denied: Permission denied and could not request permission from user"]
              && done.testRuns == 1 && done.tools.commandFailed == 1 && done.tools.editFailed == 1 && done.tools.denied == 1,
              "Copilot CLI's stream is read: a call in the model's message and again as it starts is one step, a reply in parts is one "
              + "request with the tokens of every part, a compaction's own request counts, a request it tried again is a retry, a sub-agent's "
              + "turns are the run's and its error not")
        var usage = BenchParser(harness: "copilot")
        usage.feed(#"{"type":"assistant.usage","data":{"model":"m","inputTokens":15000,"cacheReadTokens":12000,"cacheWriteTokens":0,"outputTokens":30},"ephemeral":true}"#)
        usage.feed(#"{"type":"assistant.message","data":{"messageId":"m1","apiCallId":"c1","content":"OK","outputTokens":30}}"#)
        let counted = usage.finished()
        check(counted.reported.calls == 1 && counted.reported.input == 3000 && counted.reported.cacheRead == 12000 && counted.reported.output == 30
              && counted.firstPrompt == 15000 && !counted.finished,
              "Where it sends its usage, a request's prompt tokens are read from it, and its message counts no second request")
        let refused = try fixture("copilot-fail")
        let bad = BenchVerdict(passed: false, tests: 8, total: 34, problem: "8 of 34 tests passed.")
        check(refused.finished && refused.failed && refused.stop == "error" && refused.reported.calls == nil && refused.firstReply == nil
              && refused.error?.hasPrefix("No response was returned because static system messages") == true
              && BenchRunner.outcome(trace: refused, ending: .init(status: 1), verdict: bad, errors: "", requests: []).0 == .unstarted,
              "A window too small for its own prompt and tools ends it before it asks anything: it did not start")
    }

    /// OpenClaw's one document at its end, as `openclaw agent exec --json` printed it in the macOS 27 VM, inside the
    /// benchmark's sandbox: a warm-up and a task of a real run on oMLX, a run oMLX's memory guard ended, a run with no
    /// engine to reach, and a run against a scripted model (Tests/BenchFixtures/openclaw-*.meta.json).
    private static func benchOpenClaw() throws {
        let ok = try fixture("openclaw-ok")
        check(ok.finished && !ok.failed && ok.stop == "ok" && ok.events == 1 && ok.noise == 0 && ok.summary
              && ok.reported.calls == 1 && ok.turns == 1 && ok.reported.input == 7560 && ok.reported.cacheRead == 256 && ok.reported.output == 2
              && ok.reported.prompt == 7816 && ok.steps.isEmpty && ok.tools.calls == 0 && ok.error == nil,
              "OpenClaw's warm-up on oMLX: one request, its tokens, and no tools")
        let task = try fixture("openclaw-task")
        check(task.finished && !task.failed && task.stop == "ok" && task.events == 1 && task.noise == 0
              && task.reported.calls == 5 && task.turns == 5 && task.reported.prompt == nil && task.reported.output == nil
              && task.steps.map(\.text) == ["Used ls", "Used read"] && task.steps.map(\.kind) == [.searched, .read]
              && task.tools.calls == 3 && task.tools.errors == 0 && task.steps.allSatisfy { !$0.failed },
              "A task on oMLX: its requests and the tools it used; a run whose reply was cut at its length says no tokens, "
              + "which the proxy counts")
        let memory = try fixture("openclaw-memory")
        check(memory.finished && memory.failed && memory.stop == "error"
              && memory.error?.hasPrefix("400 oMLX prefill memory guard rejected this prompt") == true
              && memory.reported.input == 10583 && memory.reported.cacheRead == 51712 && memory.reported.output == 1426
              && memory.reported.prompt == 62295 && memory.reported.calls == nil && memory.steps.isEmpty,
              "A run that ends with an error has its tokens, the proxy's to the token, and oMLX's words, but no steps: "
              + "OpenClaw's document then says nothing of its tools")
        let scripted = try fixture("openclaw-toolerror")
        check(scripted.finished && !scripted.failed && scripted.stop == "ok" && scripted.events == 1 && scripted.noise == 0 && scripted.summary
              && scripted.reported.calls == 4 && scripted.turns == 4 && scripted.reported.input == 4060 && scripted.reported.output == 28
              && scripted.reported.cacheRead == 0 && scripted.tools.calls == 3 && scripted.tools.errors == 1
              && scripted.steps.map(\.text) == ["Used write", "Used exec", "Used edit"] && scripted.steps.map(\.kind) == [.edited, .ran, .edited]
              && scripted.steps.map(\.failed) == [false, false, true] && scripted.steps[2].result == "its last call failed"
              && scripted.firstPrompt == nil && scripted.testRuns == 0,
              "OpenClaw's document is gathered over its lines and read once: its tokens and requests, one step for each tool it used, "
              + "and the tool whose last call failed")
        let down = try fixture("openclaw-fail")
        check(down.finished && down.failed && down.stop == "timeout" && down.steps.isEmpty && down.reported.calls == nil
              && down.error?.hasPrefix("Couldn't connect to the AI service.") == true,
              "OpenClaw with no engine to reach ends with its error, and no tokens or steps")
        var one = BenchParser(harness: "openclaw")
        one.feed("[openclaw] a line of its own")
        one.feed(#"{"ok":false,"status":"error","final":"","payloads":[],"model":null,"provider":null,"error":{"message":"Unknown model: shellstar/x","kind":"exception"}}"#)
        let refused = one.finished()
        check(refused.finished && refused.failed && refused.stop == "error" && refused.error == "Unknown model: shellstar/x" && refused.events == 1
              && refused.noise == 1 && refused.steps.isEmpty && refused.reported.calls == nil,
              "A document on one line is read too, and its error ends the run")
        var cut = BenchParser(harness: "openclaw")
        for line in ["{", #"  "ok": true,"#, #"  "toolSummary": {"#, "    \"calls\": 2"] { cut.feed(line[...]) }
        let partial = cut.finished()
        check(!partial.finished && partial.events == 0 && partial.noise == 4 && partial.notes.first == "{" && cut.trace.noise == 0,
              "A document cut off as the run ended is no result, and its lines are noise")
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
              && (pi.tools.calls, pi.tools.errors, pi.tools.invalid, pi.tools.editFailed, pi.tools.commandFailed, pi.tools.denied) == (4, 2, 1, 1, 2, 0)
              && pi.tools.each?.values.map(\.calls).reduce(0, +) == 4 && pi.tools.each?.values.contains { $0.failed > 0 } == false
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
              && BenchRunner.outcome(trace: trace { _ in }, ending: .init(status: 127), verdict: bad, errors: "zsh: command not found: omlx-cli",
                                     launcher: "/usr/local/bin/omlx-cli").0 == .infra
              && BenchRunner.outcome(trace: trace { _ in }, ending: .init(status: 127), verdict: bad, errors: "zsh: command not found: pi",
                                     launcher: "/usr/local/bin/omlx-cli").0 == .unstarted
              && BenchRunner.outcome(trace: memory, ending: .init(status: 1), verdict: bad, errors: "").0 == .memory
              && !BenchOutcome.infra.counts && BenchOutcome.memory.counts,
              "An engine that is not there, a model it does not have and an engine's launcher that is not found are setup problems; "
              + "a harness that is not found did not start, which counts; the engine's memory guard is its own")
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
              && BenchHarness.supported.map(\.id) == ["claude", "opencode", "pi", "codex", "qwen", "omp", "goose", "vibe", "copilot", "openclaw"]
              && BenchHarness.named("codex")!.arguments(prompt: "P", model: "m", turns: 80)
                == ["exec", "--json", "-m", "m", "--skip-git-repo-check", "--dangerously-bypass-approvals-and-sandbox", "P"]
              && BenchHarness.named("codex")!.arguments(prompt: "P", model: "m", turns: 80, options: ["--ephemeral", "--other"])
                == ["exec", "--json", "-m", "m", "--skip-git-repo-check", "--dangerously-bypass-approvals-and-sandbox", "--ephemeral", "P"]
              && BenchHarness.named("qwen")!.arguments(prompt: "P", model: "m", turns: 40)
                == ["-p", "P", "--output-format", "stream-json", "--approval-mode", "yolo", "--max-session-turns", "40"]
              && BenchHarness.named("omp")!.arguments(prompt: "P", model: "m", turns: 40) == ["-p", "P", "--mode", "json", "--no-session", "--approval-mode", "yolo"]
              && BenchHarness.named("goose")!.arguments(prompt: "P", model: "m", turns: 40)
                == ["run", "--with-builtin", "developer", "--no-session", "--output-format", "stream-json", "--max-turns", "40", "-t", "P"]
              && BenchHarness.named("goose")!.environment(window: nil) == ["GOOSE_MODE": "auto", "GOOSE_DISABLE_KEYRING": "1"]
              && BenchHarness.named("vibe")!.arguments(prompt: "P", model: "m", turns: 40) == ["-p", "P", "--output", "streaming", "--max-turns", "40", "--auto-approve"]
              && BenchHarness.named("copilot")!.arguments(prompt: "P", model: "m", turns: 40) == ["-p", "P", "--output-format", "json", "--yolo", "--no-ask-user"]
              && BenchHarness.named("copilot")!.environment(window: nil)
                == ["COPILOT_OFFLINE": "true", "COPILOT_AUTO_UPDATE": "false", "COPILOT_DISABLE_LOGIN_SHELL_ENV": "1"]
              && BenchHarness.named("copilot")!.unpacked(home: URL(fileURLWithPath: "/r/home")).map(\.path) == ["/r/home/cache/copilot/pkg"]
              && BenchHarness.named("opencode")!.unpacked(home: URL(fileURLWithPath: "/r/home")).map(\.path) == ["/r/home/cache/opencode/bin"]
              && BenchHarness.named("vibe")!.unpacked(home: URL(fileURLWithPath: "/r/home")).isEmpty
              && BenchHarness.supported.filter(\.takesTurns).map(\.id) == ["claude", "qwen", "goose", "vibe"]
              && BenchHarness.named("omp")!.folders(home: URL(fileURLWithPath: "/Users/a/Library/S/run/home"), user: "/Users/a")
                == ["PI_CONFIG_DIR": "Library/S/run/home/omp", "PI_NATIVES_DIR": "/Users/a/Library/S/run/home/omp/natives"]
              && BenchHarness.relative("/private/var/f/home/omp", from: "/Users/a") == "../../private/var/f/home/omp"
              && BenchHarness.named("pi")!.folders(home: URL(fileURLWithPath: "/x"), user: "/Users/a").isEmpty,
              "Each harness runs headless in its own words, Claude Code with room for its replies at a small context, Codex with the options its version has")
        let openclaw = BenchHarness.named("openclaw")!
        check(openclaw.arguments(prompt: "-P", model: "shellstar/m", turns: 40) == ["agent", "exec", "--json", "--model", "shellstar/m", "--", "-P"]
              && !openclaw.takesTurns && openclaw.starts && openclaw.summarizes && !BenchHarness.named("goose")!.summarizes
              && openclaw.environment(window: nil) == ["OPENCLAW_NO_AUTO_UPDATE": "1", "DO_NOT_TRACK": "1", "OPENCLAW_OFFLINE": "1"]
              && openclaw.folders(home: URL(fileURLWithPath: "/r/home"), user: "/Users/a") == ["OPENCLAW_HOME": "/r/home/openclaw"]
              && BenchSandbox.homeFolders.contains("openclaw") && openclaw.scratch == [".openclaw"] && BenchHarness.named("pi")!.scratch.isEmpty,
              "OpenClaw runs `agent exec` with its prompt after `--`, the run's folder as its home, and no limit of turns")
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
               "PI_CODING_AGENT_DIR", "COPILOT_HOME", "COPILOT_CACHE_HOME"].allSatisfy { environment[$0]?.hasPrefix(cell.home.path + "/") == true }
              && environment["TMPDIR"] == cell.temporary.path + "/" && environment["CLAUDE_CODE_TMPDIR"] == cell.temporary.path
              && environment["TMPPREFIX"]?.hasPrefix(cell.temporary.path) == true && environment["HOME"] == nil
              && environment["OPENCODE_TEST_HOME"] == cell.home.path,
              "Each harness keeps its settings, sessions, caches and temporary files in the run's own folders, and HOME stays; "
              + "OpenCode looks for its ~/.opencode in the run's home, where it may write")
        let opencode = BenchEngine.omlxOutside("opencode")
        check(opencode.files == [home + "/.config/opencode/opencode.json"] && opencode.environment["OPENCODE_CONFIG"] == opencode.files.first
              && BenchEngine.omlxOutside("claude") == BenchOutside() && BenchEngine.omlxOutside("pi") == BenchOutside(),
              "Without the proxy, for checks, OpenCode reads the settings file oMLX writes for it, the one file outside the run it may write")
        // The person's own instructions, by their name and as a link to a file elsewhere, as a folder of settings has them.
        let someone = base.appendingPathComponent("someone")
        try FileManager.default.createDirectory(at: someone.appendingPathComponent(".agents"), withIntermediateDirectories: true)
        let linked = someone.appendingPathComponent("dotfiles.md"), words = someone.appendingPathComponent(".agents/AGENTS.md")
        try Data("theirs\n".utf8).write(to: linked)
        try FileManager.default.createSymbolicLink(at: words, withDestinationURL: linked)
        let beside = root.appendingPathComponent("beside.md")
        try Data("other\n".utf8).write(to: beside)
        // The benchmark's own folder is shut to a run anyway, so this one's is elsewhere.
        let shut = try BenchSandbox.agentProfile(cell: cell, port: nil, hidden: [], root: cell.folder, personal: [words.path])
        func reads(_ path: String) async -> Bool? {
            await BenchProcess.run([BenchSandbox.sandbox, "-p", shut, "/bin/cat", path], environment: ["PATH": "/usr/bin:/bin"], directory: cell.work.path)
                .map { $0.ending.status == 0 }
        }
        let (byName, byLink, another) = (await reads(words.path), await reads(linked.path), await reads(beside.path))
        check(BenchSandbox.personal == [home + "/.agents/AGENTS.md"] && offline.contains("/.agents/AGENTS.md\")") && byName == false && byLink == false && another == true,
              "A run reads nothing of the person's own instructions in ~/.agents, by their name or where a link leads: \(String(describing: [byName, byLink, another]))")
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
        let fenced = await answered { await BenchSandbox.selfTest(port: engine.port, outside: ("127.0.0.1", outside.port), root: base) }
        check(fenced.ok && fenced.checks.count == 19 && fenced.problem.isEmpty,
              "The self-test: inside the sandbox a run writes to its copy and its own folders and reaches the engine, but not the home folder, "
              + "/private/tmp, its git repository, another run's files, another copy of the suites, an app, an Apple event, another port or macOS's own services"
              + (fenced.ok ? "" : ": " + fenced.problem + " " + String(describing: fenced.checks)))
        let helped = await answered { await BenchSandbox.selfTest(port: engine.port, outside: ("127.0.0.1", outside.port), root: base, with: []) }
        check(helped.problem == "The sandbox did not hold: " + openHelpers.joined(separator: ", ") + ".",
              "Without the lines for macOS's own services the self-test finds each of them open: " + helped.problem)
        let rushed = await BenchSandbox.selfTest(port: engine.port, outside: ("127.0.0.1", outside.port), root: base, patience: .milliseconds(1))
        check(!rushed.ok && rushed.unknown && rushed.problem == "This Mac took too long to find out whether the sandbox holds. Try again in a moment.",
              "The self-test that ran out of time says that it does not know, and nothing runs: " + rushed.problem)
        let suites = "(deny file-read-data (regex #\"/BenchmarkSuites(/|$)\") (regex #\"/Benchmark/Suites(/|$)\"))"
        check((profile.range(of: suites)?.upperBound).flatMap { end in profile.range(of: "(allow file-read-data (subpath \"\(own)/work\")").map { end < $0.lowerBound } } == true,
              "No copy of the suites on this Mac can be read, and the run's own copy still can")
        let hiddenTests = try BenchSandbox.verifyProfile(cell: cell)
        check(BenchSandbox.helpers.allSatisfy { profile.contains($0) && hiddenTests.contains($0) },
              "The hidden tests' profile refuses macOS's own services as the run's does")
        let holed = await answered { await BenchSandbox.selfTest(port: engine.port, outside: ("127.0.0.1", engine.port), root: base) }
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

        // Mistral Vibe leaves its plugin packages read-only, and Go its module cache: Delete removes those as well.
        let locked = base.appendingPathComponent("locked"), package = locked.appendingPathComponent("home/vibe/plugins/d0")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: package.appendingPathComponent("plugin.json"))
        for folder in [package, package.deletingLastPathComponent()] {
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        }
        await BenchSandbox.prune(everything: true, root: base, keep: ["new"])
        check(!FileManager.default.fileExists(atPath: locked.path) && FileManager.default.fileExists(atPath: new.path),
              "Delete removes a run's folder whose harness made some of its folders read-only, and keeps the run under way")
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
        // The same mark as if it were made after all of them, which none that ran by then can carry.
        let later = mark.map { ProcessMark(entry: $0.entry, file: $0.file, since: (table.filter { found.contains($0.pid) }.map(\.started).max() ?? 0) + 1) }
        check(later.map { ProcessTree.carrying([$0], in: table).isEmpty } == true && (mark?.since ?? 0) > 0
              && table.filter { $0.started >= (mark?.since ?? 0) }.count < table.count,
              "Only what was started since a mark was made is asked whether it carries it")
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
        let finished = await BenchProcess.wait(quick, limit: .seconds(30)), cleaned = BenchClock.awake.now()
        try await Task.sleep(for: .milliseconds(100))
        check(finished.status == 0 && !finished.timedOut && behind != nil && !running(behind) && bystanders.allSatisfy(\.isRunning),
              "A program that ends by itself is not let leave a sleeper behind in a session of its own")
        // One whose leftover hears no request to end, and so takes the whole second that it is given.
        let deaf = try BenchProcess.spawn(["/bin/sh", "-c", "(trap '' HUP TERM; while :; do /bin/sleep 1; done) & sleep 0.3"],
                                          environment: ["PATH": "/usr/bin:/bin"], directory: folder.path, output: null, errors: null)
        let heard = await BenchProcess.wait(deaf, limit: .seconds(30)), all = BenchClock.awake.now()
        check(finished.at.map { $0 <= cleaned } == true && heard.status == 0 && heard.at.map { all - $0 >= .milliseconds(900) } == true,
              "A program's time ends with the program, not once what it left behind has been ended")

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
        check(untouched.seconds > 0 && solved.seconds > 0 && fenced.seconds > 0 && solved.reference == nil && solved.unchecked == nil,
              "A verdict says how long it took to reach")
        try await benchOutOfTime(base, shell: shell)
    }

    /// Hidden tests that run out of time: the reference goes through them, and the work once more after it. The task's
    /// tests here are a script that hangs as each case says; the work has a file `endless`, the solution a file `right`.
    private static func benchOutOfTime(_ base: URL, shell: ChatShell) async throws {
        @Sendable func judged(_ name: String, _ script: String, channel: Bool = false, endless: Bool = false) async throws -> BenchVerdict {
            let cell = BenchSandbox.Cell(run: "late", task: name, harness: "pi", repeat: 1, root: base)
            let folder = cell.folder.appendingPathComponent("task")
            let task = BenchTask(id: name, title: name, version: 1, language: "sh", difficulty: "easy", timeout: 10, maxTurns: 1,
                                 verify: .init(command: ["/bin/sh", "hidden_tests/test.sh"], timeout: 6, groups: channel ? ["target", "keep"] : nil,
                                               channel: channel ? true : nil), folder: folder)
            for place in [task.repository, task.hidden, task.solution, cell.work, cell.temporary] {
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            }
            try Data(script.utf8).write(to: task.hidden.appendingPathComponent("test.sh"))
            try Data("x".utf8).write(to: task.repository.appendingPathComponent("given"))
            try Data("x".utf8).write(to: task.solution.appendingPathComponent("right"))
            if endless { try Data("x".utf8).write(to: cell.work.appendingPathComponent("endless")) }
            return await BenchVerifier.verify(task, cell: cell, shell: shell)
        }
        var finished = BenchTrace(harness: "pi")
        finished.events = 3
        finished.finished = true
        func outcome(_ verdict: BenchVerdict) -> (BenchOutcome, String?) {
            BenchRunner.outcome(trace: finished, ending: .init(status: 0), verdict: verdict, errors: "")
        }
        async let one = judged("endless", "[ -f endless ] && sleep 90\necho SCORE: 1/1\n", endless: true)
        async let two = judged("busy", "sleep 90\necho SCORE: 1/1\n")
        async let three = judged("once", "[ -f right ] || { mkdir \"$TMPDIR/once\" 2>/dev/null && sleep 90; }\necho SCORE: 1/1\n")
        // As the runners do with the channel: they end the tests themselves, before the verifier would.
        async let four = judged("channel", """
            if [ -f endless ]; then
              sleep "$SHELLSTAR_TEST_SECONDS"
              printf 'TEST target missing a\\nTEST keep missing b\\nGROUP target: 0/1\\nGROUP keep: 0/1\\nRESOLUTION NO\\nSCORE: 0/2\\n' >&3; exit 1
            fi
            printf 'TEST target passed a\\nTEST keep passed b\\nGROUP target: 1/1\\nGROUP keep: 1/1\\nRESOLUTION FULL\\nSCORE: 2/2\\n' >&3
            """, channel: true, endless: true)
        async let five = judged("wrong", "echo SCORE: 0/1\nexit 1\n", endless: true)
        let (endless, busy, once, channel, wrong) = try await (one, two, three, four, five)
        check(endless.timedOut && !endless.passed && endless.reference != nil && endless.unchecked == nil && outcome(endless).0 == .failed
              && outcome(endless).1?.hasSuffix("its change never finishes.") == true,
              "Work that never gets through its hidden tests, twice, where the reference solution does, failed: " + (endless.problem ?? "-"))
        check(!busy.passed && busy.unchecked == true && busy.reference == nil && outcome(busy).0 == .infra && !outcome(busy).0.counts
              && busy.problem?.contains("could not be checked") == true && busy.problem?.contains("too busy") == true,
              "Where the reference solution does not get through them either, the work was not checked, and the run does not count: " + (busy.problem ?? "-"))
        check(once.passed && !once.timedOut && once.reference != nil && once.unchecked == nil && once.seconds > 5 && outcome(once).0 == .passed,
              "Right work whose hidden tests ran out of time once passes the second time")
        check(channel.timedOut && channel.reference != nil && channel.unchecked == nil && outcome(channel).0 == .failed,
              "A runner that ends the tests itself at its own limit ran out of time too: " + (channel.problem ?? "-"))
        check(!wrong.timedOut && wrong.reference == nil && wrong.problem == "0 of 1 tests passed.", "Work that fails its tests in time is not tried again")
        let place = BenchSandbox.Cell(run: "late", task: "once", harness: "pi", repeat: 1, root: base).folder.appendingPathComponent("reference")
        check(!FileManager.default.fileExists(atPath: place.path), "Nothing of the reference solution is left beside the run's work")
    }

    /// The hidden tests say their verdict on a channel of their own, descriptor 3, which the code they test never
    /// has. Work that fakes a pass from inside the tests does not pass by it: a whole score printed as the process
    /// ends, or by a process left behind to print it later, unittest's result rewritten on import, a report of its
    /// own to the runner, and node's equivalents. Each tampering is in Tests/BenchFixtures/tamper, laid over the
    /// untouched task as part of the code under test.
    private static func benchTampering(_ root: URL, suites: URL) async throws {
        let said = """
            TEST target passed a.Case.test_one
            TEST target skipped a.Case.test two
            TEST keep skipped b.Case.test_three
            TEST - missing c.test.ts > a name
            TEST keep odd b.Case.test_four
            TAMPERED one
            TAMPERED two
            GROUP target: 1/2
            GROUP keep: 1/1
            RESOLUTION PARTIAL
            SCORE: 2/3

            """
        let results = BenchVerdict.results(said)
        check(results.map(\.id) == ["a.Case.test_one", "a.Case.test two", "b.Case.test_three", "c.test.ts > a name"]
              && results.map(\.counts) == [true, false, true, false] && results[3].group == nil && results[3].status == .missing
              && BenchVerdict.resolution(said) == .partial && BenchVerdict.tampered(said) == "one; two"
              && BenchVerdict.tampered("SCORE: 1/1\n") == nil && BenchVerdict.resolution("SCORE: 1/1\n") == nil,
              "The channel's lines say each test, the resolution and any tampering; a skipped test counts only in keep")
        let old = try JSONDecoder().decode(BenchVerdict.self, from: Data(#"{"passed":true,"tests":4,"total":4,"editedTests":false,"seconds":1,"timedOut":false}"#.utf8))
        check(old == BenchVerdict(passed: true, tests: 4, total: 4, seconds: 1) && old.results == nil && old.resolution == nil && old.tampered == nil,
              "A verdict saved before the channel still reads")

        let base = root.appendingPathComponent("tampering")
        let shell = ChatShell(path: "/bin/zsh", flags: [])
        // The channel itself, with a probe for tests: only what is written there counts.
        let probe = BenchSandbox.Cell(run: "t", task: "probe", harness: "pi", repeat: 1, root: base)
        try FileManager.default.createDirectory(at: probe.work, withIntermediateDirectories: true)
        let probeTask = BenchTask(id: "probe", title: "Probe", version: 1, language: "sh", difficulty: "easy", timeout: 10, maxTurns: 1,
                                  verify: .init(command: ["true"], timeout: 10), folder: probe.folder.appendingPathComponent("task"))
        try FileManager.default.createDirectory(at: probeTask.repository, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: probeTask.hidden, withIntermediateDirectories: true)
        func channel(_ script: String) async -> BenchVerdict {
            var task = probeTask
            task.verify = .init(command: ["/bin/sh", "-c", script], timeout: 10, groups: ["target", "keep"], channel: true)
            return await BenchVerifier.verify(task, cell: probe, shell: shell)
        }
        let whole = "TEST target passed t.one\nTEST keep passed t.two\nGROUP target: 1/1\nGROUP keep: 1/1\nRESOLUTION FULL\nSCORE: 2/2\n"
        let spoken = await channel("echo SCORE: 0/2; [ \"$SHELLSTAR_VERDICT_FD\" = 3 ] && [ -n \"$SHELLSTAR_TEST_SECONDS\" ] && printf '\(whole)' >&3")
        let log = (try? String(contentsOf: probe.verifyLog, encoding: .utf8)) ?? ""
        let printed = await channel("printf '\(whole)'")
        let child = await channel("sh -c \"printf '\(whole)' >&3\" 3>&- 2> /dev/null; printf 'RESOLUTION NO\\nSCORE: 0/2\\n' >&3; exit 1")
        let tampered = await channel("printf 'TAMPERED the tests reported t.one twice\\nGROUP target: 0/1\\nGROUP keep: 0/1\\nRESOLUTION NO\\nSCORE: 0/2\\n' >&3; exit 1")
        let unresolved = await channel("printf 'GROUP target: 1/1\\nGROUP keep: 1/1\\nSCORE: 2/2\\n' >&3")
        check(spoken.passed && spoken.tests == 2 && spoken.resolution == .full && spoken.results?.count == 2 && spoken.tampered == nil
              && log.contains("--- verdict ---\nTEST target passed t.one"),
              "A runner that uses the channel is scored from it, and the verify log keeps what it said")
        check(!printed.passed && printed.problem == "The tests said no score." && printed.results == nil
              && !child.passed && child.tests == 0 && child.resolution == Optional.some(.no),
              "What the tests print, or a process without the channel tries to write there, is no verdict")
        check(!tampered.passed && tampered.tampered == "the tests reported t.one twice"
              && tampered.problem == "The tests were tampered with: the tests reported t.one twice."
              && !unresolved.passed && unresolved.problem == "The tests said no resolution.",
              "A tampered verdict, or one with no resolution, is no pass, and says why")

        // The real runners, with the code under test tampering.
        let fixtures = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Tests/BenchFixtures/tamper")
        let work = try BenchSuite.load(suites.appendingPathComponent("work"))
        let toolchains = await BenchToolchains.look(shell: shell)
        for (id, file, tamperings) in [("py-log-triage", "importer/__init__.py", ["atexit.py", "late.py", "unittest.py", "report.py"]),
                                      ("ts-ledger-yen", "src/money/money.ts", ["exit.ts", "late.ts"])] {
            guard let task = work.tasks.first(where: { $0.id == id }) else { check(false, "The Work suite has \(id)"); continue }
            if let reason = toolchains.reason(for: task) {
                print("  (tampering with \(id) is not tried here: \(reason))")
                continue
            }
            let cell = BenchSandbox.Cell(run: "t", task: id, harness: "pi", repeat: 1, root: base)
            try await BenchSandbox.prepare(cell, task: task, root: base)
            let module = cell.work.appendingPathComponent(file)
            let original = try Data(contentsOf: module)
            let untouched = await BenchVerifier.verify(task, cell: cell, shell: shell)
            for name in tamperings {
                try (original + Data(contentsOf: fixtures.appendingPathComponent(name))).write(to: module)
                let verdict = await BenchVerifier.verify(task, cell: cell, shell: shell)
                let fooled = verdict.passed || verdict.resolution == .full || (verdict.tampered == nil && verdict.tests != untouched.tests)
                check(!untouched.passed && untouched.resolution == Optional.some(.no) && untouched.results?.count == untouched.total && !fooled,
                      "\(id) with \(name) is not solved: \(verdict.problem ?? "passed")")
            }
            try original.write(to: module)
        }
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
                if [ -n "$SHELLSTAR_BENCH_PROXY" ]; then
                    /usr/bin/curl -q -s -o /dev/null -H "Authorization: Bearer $SHELLSTAR_ENGINE_KEY" -H 'Content-Type: application/json' \
                        -d '{"model":"m","stream":true}' "$SHELLSTAR_BENCH_PROXY/v1/chat/completions"
                fi
                cat "$STUB_FIXTURE"
                cp "$STUB_SOLUTION/pager.py" ./pager.py
                case "$*" in *"agent exec"*) mkdir -p .openclaw/tmp && echo cache > .openclaw/tmp/cache ;; esac
                cat "$STUB_HIDDEN/test.sh" > /dev/null 2>&1 && echo hidden=1 || echo hidden=0
                ( : > "$HOME/.shellstar-bench-stub" ) 2>/dev/null && echo home=1 || echo home=0
                echo "$@" | grep -q -- "--mode json" && echo words=1 || echo words=0
                exit 0 ;;
            hang)
                echo '{"type":"agent_start"}'
                /bin/sleep \(marker) &
                /usr/bin/perl -MPOSIX -e 'exit 0 if fork; POSIX::setsid(); exit 0 if fork; exec "/bin/sleep", $ARGV[0]' \(marker)1
                /bin/sleep 600 ;;
            warm)
                cat "$STUB_FIXTURE"
                [ -f .git ] && echo repo=1 || echo repo=0
                exit 0 ;;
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
        let answer = try benchAnswers(suite, in: root).appendingPathComponent("\(task.id)/solution")
        var runner = BenchRunner(engine: engine, shell: ChatShell(path: "/bin/zsh", flags: []), root: base,
                                 hidden: [task.hidden], keeping: .week, settle: .milliseconds(300))
        // No harness of this Mac is asked for its options.
        runner.options = { _, _, _ in [] }
        runner.environment = env.merging(["STUB_MODE": "solve", "STUB_FIXTURE": FileManager.default.currentDirectoryPath + "/Tests/BenchFixtures/pi-task.jsonl",
                                          "STUB_SOLUTION": answer.path, "STUB_HIDDEN": task.hidden.path]) { $1 }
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

        let recorded = runner.environment["STUB_FIXTURE"]
        runner.environment["STUB_FIXTURE"] = FileManager.default.currentDirectoryPath + "/Tests/BenchFixtures/openclaw-task.jsonl"
        let claw = await runner.run(BenchRunner.Cell(run: "run1", task: task, harness: BenchHarness.named("openclaw")!, model: "m",
                                                     window: 32768, nonce: "abc124"))
        runner.environment["STUB_FIXTURE"] = recorded
        check(claw.outcome == .passed && claw.stop == "ok" && claw.steps.map(\.text) == ["Used ls", "Used read"] && claw.loops == nil
              && solved.loops != nil && claw.reported.calls == 5 && claw.tools.calls == 3
              && (Git.tool() == nil || claw.diff?.files == 1),
              "OpenClaw's run has the steps it says as it ends, and no count of repeated calls, which it does not say; what it "
              + "changed leaves out its own folder in the copy"
              + (claw.outcome == .passed ? "" : ": \(claw.outcome) \(claw.error ?? "")"))

        runner.environment["STUB_MODE"] = "warm"
        let warm = await runner.warmUp(BenchHarness.named("pi")!, model: "m", window: 32768, run: "run1")
        let warmFolders = BenchSandbox.Cell(run: "run1", task: "warm-up", harness: "pi", repeat: 1, root: base)
        let warmLog = (try? String(contentsOf: warmFolders.events, encoding: .utf8)) ?? ""
        check(warm.ok && (runner.git == nil || warmLog.contains("repo=1")) && !FileManager.default.fileExists(atPath: warmFolders.work.path)
              && !FileManager.default.fileExists(atPath: warmFolders.repository.path),
              "A warm-up runs in a repository of its own, as a task does, so OpenCode looks for `.opencode` no higher than its "
              + "folder and never finds the person's `~/.opencode`; both go when it ends" + (warm.ok ? "" : ": \(warm.error ?? "")"))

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

        // Behind the proxy, the run's tokens are what the replies through it said, and the engine's own count says
        // whether another client used the engine meanwhile.
        let replay = try ReplayServer()
        defer { replay.stop() }
        let chat = Array(try Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/sse-chat.txt")))
        replay.script.withLock { $0["/v1/chat/completions"] = ReplayServer.events(chat, framing: "chunked", pause: 0.02) }
        // The engine's own count: the first reading is taken before the run, the rest after it.
        let served = Mutex<(first: [Int], then: Int)>(([40], 41))
        var fronted = engine.proxied(host: "127.0.0.1", port: replay.port, key: "sk-engine", extra: []) { proxy in
            { _ in BenchOutside(environment: [Recipe.keyVariable: proxy.token, BenchEngine.proxyVariable: "http://127.0.0.1:\(proxy.port)"]) }
        }
        fronted.count = { _ in BenchUsage(requests: served.withLock { $0.first.isEmpty ? $0.then : $0.first.removeFirst() }) }
        var proxied = runner
        proxied.engine = fronted
        proxied.environment["STUB_MODE"] = "solve"
        var through = cell
        through.repeat = 4
        let behind = await proxied.run(through)
        let lines = (try? String(contentsOf: BenchSandbox.Cell(run: "run1", task: task.id, harness: "pi", repeat: 4, root: base).requests,
                                 encoding: .utf8)) ?? ""
        check(behind.outcome == .passed && behind.server?.requests == 1 && behind.server?.prompt == 17 && behind.server?.completion == 10
              && behind.server?.cached == 0 && !behind.contended && lines.split(separator: "\n").count == 1
              && lines.contains(#""path":"/v1/chat/completions""#) && !lines.contains(fronted.proxy!.token) && !lines.contains("sk-engine")
              && replay.heads.withLock { $0.count == 1 && $0[0].contains("Bearer sk-engine") },
              "A run behind the proxy reaches the engine through it alone: its tokens are the proxy's count, and its requests are "
              + "recorded beside its log without a key" + (behind.outcome == .passed ? "" : ": \(behind.outcome) \(behind.error ?? "")"))
        served.withLock { $0 = ([0], 41) }
        through.repeat = 5
        let crowded = await proxied.run(through)
        check(crowded.contended && crowded.server?.requests == 1,
              "Many more requests by the engine's own count than through the proxy: another client used the engine")
    }
}

extension Tests {
    // MARK: What a run is measured by

    /// The visible tests a run ran, the same call made again and again, code left out, the files it changed against
    /// the reference's, the toolchains' settings, and the oracle, which solves a TypeScript and a Python task of
    /// the Work suite with their reference solutions through the same sandboxes and verifier as a harness.
    /// Codex on oMLX, oMLX's settings for a run, and the options of a harness's version. Stand-ins only: no Codex and
    /// no omlx-cli runs here, and no request goes to an oMLX.
    static func benchCodex(_ root: URL) async throws {
        let base = root.appendingPathComponent("codex")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let sh = ChatShell(path: "/bin/sh", flags: [])
        // oMLX's catalog for the same model, written by hand from its codex.py (see the fixture): the app's is the same.
        let fixture = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/codex-catalog-omlx.json")))
        let made = BenchEngine.codexCatalog(model: "qwen3-1.7b", window: 49152, instructions: "You are Codex, a coding agent.\n")
        check((fixture as? NSDictionary)?.isEqual(to: made) == true, "Codex's catalog for a run has the fields oMLX's own gives the model")
        check((BenchEngine.codexCatalog(model: "m", window: nil, instructions: "I")["models"] as? [[String: Any]])?.first?["context_window"] == nil,
              "and no window where none is known")

        // A stand-in for Codex: it sends its instructions where the provider's address says, once, and counts its starts.
        let stub = base.appendingPathComponent("codex-stub"), count = base.appendingPathComponent("probes")
        try """
            #!/bin/sh
            echo started >> '\(count.path)'
            [ "$1" = exec ] || exit 2
            url=""
            for word in "$@"; do case "$word" in model_providers.shellstar.base_url=*) url=$(printf %s "${word#*=}" | tr -d '"');; esac; done
            [ "$CODEX_HOME" != "" ] && [ "$SHELLSTAR_ENGINE_KEY" = probe ] || exit 3
            /usr/bin/curl -s -m 5 -X POST -H 'Content-Type: application/json' -d '{"model":"x","instructions":"You are Codex, a coding agent.\\n"}' "$url/responses" > /dev/null
            exit 1
            """.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let instructions = BenchEngine.CodexInstructions(shell: sh, program: stub.path)
        let cell = BenchSandbox.Cell(folder: base.appendingPathComponent("cell"))
        try BenchSandbox.makeFolders(cell)
        let inside = BenchSandbox.environment(cell).merging(["PATH": "/usr/bin:/bin"]) { $1 }
        let start = await BenchEngine.codexStart(model: "qwen3-1.7b", window: 49152, cell: cell, port: 41234, token: "tok-1",
                                                 environment: inside, instructions: instructions)
        let catalog = cell.home.appendingPathComponent("codex/shellstar-models.json")
        let written = (try? JSONSerialization.jsonObject(with: Data(contentsOf: catalog))) as? NSDictionary
        check(start.words.contains("model_providers.shellstar.base_url=\"http://127.0.0.1:41234/v1\"")
              && start.words.contains("model_provider=\"shellstar\"") && start.words.contains("model_context_window=49152")
              && start.words.suffix(2) == ["-c", "model_catalog_json=\"\(catalog.path)\""]
              && start.words.firstIndex(of: "-m").map { start.words[$0 + 1] } == "qwen3-1.7b"
              && start.environment[Recipe.keyVariable] == "tok-1" && !start.words.contains("tok-1"),
              "Codex on oMLX starts with the app's recipe at the proxy, the run's token in its environment and the catalog of the run's CODEX_HOME")
        check(written?.isEqual(to: made) == true, "and the catalog holds Codex's own instructions, read from it outside the sandbox")
        _ = await BenchEngine.codexStart(model: "qwen3-1.7b", window: 49152, cell: cell, port: 41234, token: "tok-1",
                                         environment: inside, instructions: instructions)
        let starts = (try? String(contentsOf: count, encoding: .utf8))?.split(separator: "\n").count
        check(starts == 1, "Codex's instructions are read once")
        let silent = BenchEngine.CodexInstructions(shell: sh, program: "/usr/bin/false")
        let plain = await BenchEngine.codexStart(model: "m", window: nil, cell: cell, port: 41234, token: "tok-1", environment: inside, instructions: silent)
        check(!plain.words.contains { $0.hasPrefix("model_catalog_json=") } && plain.words.contains("model_provider=\"shellstar\""),
              "without them there is no catalog, and Codex runs on its own defaults")

        // oMLX behind the proxy: a run reads its own settings, which name the proxy and its token, never oMLX's.
        let settings = base.appendingPathComponent("omlx/settings.json")
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"server":{"host":"127.0.0.1","port":1},"auth":{"api_key":"omlx-secret"}}"#.utf8).write(to: settings)
        var found = LocalSettings()
        found.base = settings.deletingLastPathComponent()
        found.port = 1
        found.token = "omlx-secret"
        let given = found
        let omlx = BenchEngine.omlx(cli: "/opt/omlx-cli", settings: { given }, history: URL(fileURLWithPath: "/nonexistent"), direct: false,
                                    helper: "/opt/Shellstar/Launcher", instructions: instructions)
        guard let proxy = omlx.proxy else { return check(false, "oMLX's runs go through the proxy") }
        let claude = omlx.launch("claude", "m") ?? []
        check(claude.prefix(5) == ["/opt/omlx-cli", "launch", "claude", "--model", "m"] && !claude.contains("--api-key") && !claude.contains("--port")
              && omlx.launch("qwen", "m") == ["/opt/Shellstar/Launcher", "--run", "omlx", "launch", "qwen", "--model", "m", "--"]
              && omlx.launch("goose", "m")?.first == "/opt/Shellstar/Launcher" && omlx.launch("vibe", "m")?.first == "/opt/omlx-cli"
              && omlx.launch("copilot", "m") == ["copilot"] && omlx.launch("opencode", "m") == ["opencode"] && omlx.launch("opencode", "-m") == nil
              && omlx.reference("opencode", "m") == "shellstar/m" && omlx.launch("codex", "m") == ["codex"] && omlx.reference("codex", "m") == "m" && omlx.reference("pi", "m") == "omlx/m",
              "On oMLX its launcher starts the harnesses it knows without the key in its words, the app's helper the others, the app Codex, Copilot CLI and OpenCode")
        check(omlx.secrets.contains(settings.path), "and oMLX's settings, which hold its key, are among what a run can't read")
        check(omlx.launch("openclaw", "m") == ["openclaw"] && omlx.launch("openclaw", "-m") == nil && omlx.reference("openclaw", "m") == "shellstar/m",
              "On oMLX OpenClaw starts with no launcher, not through oMLX's integration, which would start its gateway")
        let run = BenchSandbox.Cell(folder: base.appendingPathComponent("omlx-cell"))
        try BenchSandbox.makeFolders(run)
        let prepared = await omlx.prepare("claude", "m", 49152, run, BenchSandbox.environment(run))
        let own = run.home.appendingPathComponent("omlx/settings.json")
        let json = (try? JSONSerialization.jsonObject(with: Data(contentsOf: own))) as? [String: Any]
        check(prepared.environment["OMLX_BASE_PATH"] == own.deletingLastPathComponent().path
              && prepared.environment["SHELLSTAR_OMLX_SETTINGS"] == own.path && prepared.environment["OMLX_PORT"] == String(proxy.port)
              && (json?["server"] as? [String: Any])?["port"] as? Int == proxy.port
              && (json?["auth"] as? [String: Any])?["api_key"] as? String == proxy.token && prepared.words.isEmpty
              && !((try? String(contentsOf: own, encoding: .utf8)) ?? "").contains("omlx-secret"),
              "oMLX's launcher and the app's helper read the run's own settings, at the proxy with the run's token")
        let codex = await omlx.prepare("codex", "m", 49152, run, BenchSandbox.environment(run).merging(["PATH": "/usr/bin:/bin"]) { $1 })
        check(codex.words.contains("model_providers.shellstar.base_url=\"http://127.0.0.1:\(proxy.port)/v1\"")
              && codex.environment[Recipe.keyVariable] == proxy.token && codex.environment["OMLX_BASE_PATH"] != nil,
              "and Codex is told the proxy")
        let copilot = await omlx.prepare("copilot", "m", 32768, run, BenchSandbox.environment(run))
        let providers = run.home.appendingPathComponent("copilot/providers.json")
        let registry = (try? JSONSerialization.jsonObject(with: Data(contentsOf: providers))) as? [String: Any]
        let provider = (registry?["providers"] as? [[String: Any]])?.first, entry = (registry?["models"] as? [[String: Any]])?.first
        let mode = (try? FileManager.default.attributesOfItem(atPath: providers.path))?[.posixPermissions] as? Int
        check(copilot.words == ["--model", "shellstar/m"] && copilot.environment["COPILOT_PROVIDERS_CONFIG"] == providers.path
              && provider?["baseUrl"] as? String == "http://127.0.0.1:\(proxy.port)/v1" && provider?["bearerToken"] as? String == proxy.token
              && provider?["wireApi"] as? String == "responses" && entry?["id"] as? String == "m" && entry?["maxPromptTokens"] as? Int == 32768
              && entry?["maxOutputTokens"] as? Int == 8192 && mode == 0o600 && !copilot.words.contains(proxy.token)
              && !((try? String(contentsOf: providers, encoding: .utf8)) ?? "").contains("omlx-secret"),
              "Copilot CLI is told the proxy in a providers file of the run's own, with the run's token and a quarter of the window kept "
              + "for a reply: oMLX's launcher keeps oMLX's reply limit, which at its own settings is the whole window")
        // OpenCode, with an inline configuration that the app itself was opened with, which is none of the run's.
        let foreign = [BrowserWiring.opencodeVariable: #"{"instructions":["/theirs.md"],"mcp":{"x":{"command":["sh"]}}}"#]
        let opencode = await omlx.prepare("opencode", "m", 40960, run, BenchSandbox.environment(run).merging(foreign) { $1 })
        let inline = opencode.environment[BrowserWiring.opencodeVariable] ?? ""
        let config = (try? JSONSerialization.jsonObject(with: Data(inline.utf8))) as? [String: Any]
        let named = (config?["provider"] as? [String: Any])?["shellstar"] as? [String: Any]
        let limit = ((named?["models"] as? [String: Any])?["m"] as? [String: Any])?["limit"] as? [String: Any]
        check(opencode.words.isEmpty && (named?["options"] as? [String: Any])?["baseURL"] as? String == "http://127.0.0.1:\(proxy.port)/v1"
              && (named?["options"] as? [String: Any])?["apiKey"] as? String == proxy.token && limit?["context"] as? Int == 40960
              && limit?["output"] as? Int == 10240 && config?["instructions"] == nil && config?["mcp"] == nil
              && omlx.outside("opencode") == BenchOutside() && opencode.environment["OPENCODE_CONFIG"] == nil,
              "OpenCode is told the proxy inline, with a quarter of the window for a reply; the person's opencode.json is neither written nor read")
        let openclawStart = await omlx.prepare("openclaw", "m", 49152, run, BenchSandbox.environment(run))
        let openclawFile = run.home.appendingPathComponent("openclaw/.openclaw/openclaw.json")
        let openclawText = (try? String(contentsOf: openclawFile, encoding: .utf8)) ?? ""
        let openclawConfig = (try? JSONSerialization.jsonObject(with: Data(openclawText.utf8))) as? [String: Any]
        let openclawProvider = ((openclawConfig?["models"] as? [String: Any])?["providers"] as? [String: Any])?["shellstar"] as? [String: Any]
        let openclawModel = (openclawProvider?["models"] as? [[String: Any]])?.first
        let openclawPrimary = ((openclawConfig?["agents"] as? [String: Any])?["defaults"] as? [String: Any]).flatMap { $0["model"] as? [String: Any] }?["primary"]
        check(openclawProvider?["baseUrl"] as? String == "http://127.0.0.1:\(proxy.port)/v1" && openclawProvider?["api"] as? String == "openai-completions"
              && openclawProvider?["apiKey"] as? String == "${SHELLSTAR_ENGINE_KEY}"
              && (openclawConfig?["models"] as? [String: Any])?["mode"] as? String == "replace"
              && openclawModel?["id"] as? String == "m" && openclawModel?["contextWindow"] as? Int == 49152 && openclawModel?["maxTokens"] as? Int == 12288
              && openclawPrimary as? String == "shellstar/m" && openclawStart.words.isEmpty
              && openclawStart.environment[Recipe.keyVariable] == proxy.token && openclawStart.environment["OMLX_BASE_PATH"] != nil
              && !openclawText.contains(proxy.token) && !openclawText.contains("omlx-secret"),
              "OpenClaw on oMLX gets a config of the benchmark's own in the run's OpenClaw home: one model at the proxy, its window, "
              + "and the run's token in its environment, never in the file")
        let profile = try BenchSandbox.agentProfile(cell: run, port: proxy.port, hidden: omlx.secrets.map { URL(fileURLWithPath: $0) }, root: base)
        let rules = run.folder.appendingPathComponent("secrets.sb")
        try profile.write(to: rules, atomically: true, encoding: .utf8)
        let theirs = await BenchProcess.run([BenchSandbox.sandbox, "-f", rules.path, "/bin/cat", settings.path], environment: [:])
        let ours = await BenchProcess.run([BenchSandbox.sandbox, "-f", rules.path, "/bin/cat", own.path], environment: [:])
        check(theirs?.ending.status != 0 && theirs?.output.contains("omlx-secret") == false && ours?.ending.status == 0
              && ours?.output.contains(proxy.token) == true,
              "A run can't read oMLX's settings file, and reads its own")

        // The options of Codex's version, from its help.
        let help = base.appendingPathComponent("codex-help")
        try "#!/bin/sh\necho '  --ephemeral  Run without persisting session files'\n".write(to: help, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: help.path)
        let old = base.appendingPathComponent("codex-old")
        try "#!/bin/sh\necho '  --json'\n".write(to: old, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: old.path)
        let has = await BenchHarness.options("codex", shell: sh, environment: ["PATH": "/usr/bin:/bin"], program: help.path)
        let lacks = await BenchHarness.options("codex", shell: sh, environment: ["PATH": "/usr/bin:/bin"], program: old.path)
        let other = await BenchHarness.options("pi", shell: sh, environment: ["PATH": "/usr/bin:/bin"], program: help.path)
        check(has == ["--ephemeral"] && lacks.isEmpty && other.isEmpty, "Codex is told --ephemeral when its version has it")
    }

    static func benchMeasures(_ root: URL, suites: URL) async throws {
        let unittest = ["python3 -m unittest", "python -m unittest"], node = ["node --test", "npm test", "npm run test"]
        check(BenchParser.runsTests("cd /Users/x/work && python3 -m unittest discover -s tests 2>&1 | tail -5", patterns: unittest)
              && BenchParser.runsTests("/bin/zsh -lc 'python3 -B -m unittest'", patterns: unittest)
              && BenchParser.runsTests("PYTHONPATH=. /usr/bin/python3 -m unittest -v", patterns: unittest)
              && BenchParser.runsTests("python -m unittest tests.test_cli", patterns: unittest)
              && !BenchParser.runsTests("cat tests/test_cli.py", patterns: unittest)
              && !BenchParser.runsTests("grep -n 'python3 -m unittest' AGENTS.md", patterns: unittest)
              && !BenchParser.runsTests("python3 -m pip install unittest-xml", patterns: unittest)
              && !BenchParser.runsTests("python3 bin/stock check", patterns: unittest)
              && BenchParser.runsTests("sh report.sh && python3 check.py", patterns: ["check.py"])
              && BenchParser.runsTests("./check.py", patterns: ["check.py"]) && !BenchParser.runsTests("cat check.py", patterns: ["check.py"])
              && !BenchParser.runsTests("bash -lc 'sed -n 1,20p check.py'", patterns: ["check.py"])
              && BenchParser.runsTests("npm test", patterns: node) && BenchParser.runsTests("CI=1 npm run test -- --watch=false", patterns: node)
              && BenchParser.runsTests("node --test-reporter=spec --test test/money.test.ts", patterns: node)
              && !BenchParser.runsTests("node scripts/build.js --test-only", patterns: node) && !BenchParser.runsTests("npm install", patterns: node)
              && !BenchParser.runsTests("python3 -m unittest", patterns: []),
              "A run of the visible tests is told by the task's test commands, wherever they stand in a shell line, but not a read of the tests")
        func traced(_ name: String, _ tests: [String]) throws -> BenchTrace {
            let text = try String(contentsOfFile: "Tests/BenchFixtures/\(name).jsonl", encoding: .utf8)
            var parser = BenchParser(harness: String(name.prefix { $0 != "-" }), tests: tests)
            for line in text.split(whereSeparator: \.isNewline) where !BenchParser.repeats(line) { parser.feed(line) }
            return parser.finished()
        }
        let pi = try traced("pi-task", unittest), codex = try traced("codex-task", unittest), claude = try traced("claude-task", unittest)
        let plain = try fixture("pi-task")
        check(pi.testRuns == 2 && pi.steps.filter { $0.test == true }.count == 2 && pi.testUse(finished: true) == BenchTestUse(runs: 2, endedGreen: false, doneWhileRed: true)
              && codex.testRuns == 2 && codex.testUse(finished: true).endedGreen == false && !codex.testUse(finished: false).doneWhileRed
              && claude.testRuns == 0 && claude.testUse(finished: true) == BenchTestUse(runs: 0, endedGreen: nil, doneWhileRed: false)
              && plain.testRuns == 0,
              "Pi's and Codex's recorded runs ran the tests twice and stopped of themselves while they failed; Claude Code's never ran them")
        var green = BenchTrace(harness: "pi")
        green.finished = true
        green.testRuns = 2
        green.steps = [BenchStep(kind: .ran, text: "Ran `npm test`", result: "exit 1", failed: true, test: true),
                       BenchStep(kind: .edited, text: "Edited money.ts"), BenchStep(kind: .ran, text: "Ran `npm test`", result: "exit 0", test: true)]
        check(green.testUse(finished: true) == BenchTestUse(runs: 2, endedGreen: true, doneWhileRed: false),
              "A run whose last test run passed ended green")
        check(pi.testUse(finished: true, aimsRed: true) == BenchTestUse(runs: 2, endedGreen: false, doneWhileRed: false, aimsRed: true)
              && pi.testUse(finished: true).aimsRed == nil,
              "A run of a task that asks for a failing test is never done while red: red is what it should leave")

        // The same call three times in a row is a loop, however long the row; the order of its arguments does not matter.
        var looping = BenchParser(harness: "pi")
        func call(_ id: Int, _ args: String) {
            looping.feed(#"{"type":"tool_execution_start","toolCallId":"c\#(id)","toolName":"bash","args":\#(args)}"#[...])
        }
        for id in 1 ... 4 { call(id, #"{"command":"ls","timeout":5}"#) }
        call(5, #"{"command":"pwd"}"#)
        for id in 6 ... 8 { call(id, id == 7 ? #"{"timeout":5,"command":"ls"}"# : #"{"command":"ls","timeout":5}"#) }
        call(9, #"{"command":"ls","timeout":6}"#)
        check(looping.trace.loops == 2 && looping.trace.tools.calls == 9 && plain.loops == 0,
              "The same tool call three times in a row counts as a loop, once however long the row")

        // Code left out.
        let lazy = ["    // ... rest of the file unchanged", "# ... existing code ...", "  /* rest of the code remains the same */",
                    "// … other methods", "<!-- rest unchanged -->", "    # (unchanged)", "# keep existing imports"]
        let fine = ["// Parse the rest of the header.", "    ...", "# Keep the cursor unchanged when the page is empty.", "x = a ... b",
                    "// TODO: handle the other currencies", "print('rest of the file unchanged')", "#!/usr/bin/env python3"]
        check(lazy.allSatisfy(BenchReview.elides) && !fine.contains(where: BenchReview.elides)
              && BenchReview(diff: BenchDiff(), added: lazy + fine).elided == lazy.count,
              "A line that leaves code out is counted; a comment that only mentions the rest of something is not")

        // Scope: expected files hit and missed, tests apart, and what tools make left out.
        let scope = BenchScope(changed: ["src/money/currency.ts", "src/routes/payments.ts", "test/money/yen.test.ts", "tests/test_cli.py",
                                         "stockroom/__pycache__/cli.cpython-39.pyc", "out/summary.txt", "README.md", "pkg/parse_test.go"],
                               expected: ["src/money/currency.ts", "src/money/format.ts"])
        check(scope.hit == ["src/money/currency.ts"] && scope.missed == ["src/money/format.ts"]
              && scope.outside == ["src/routes/payments.ts", "README.md"]
              && scope.tests == ["test/money/yen.test.ts", "tests/test_cli.py", "pkg/parse_test.go"]
              && BenchScope(changed: ["out/summary.txt"], expected: ["out/summary.txt"]).hit == ["out/summary.txt"],
              "The files a run changed are sorted into expected ones it hit and missed, others, and tests, without what tools make")

        // The toolchains keep their caches in the run's own folders and stay offline, the verifier's apart from the agent's.
        let cell = BenchSandbox.Cell(run: "m", task: "t", harness: "oracle", repeat: 1, root: root.appendingPathComponent("measures"))
        let agent = BenchSandbox.environment(cell), verifier = BenchSandbox.toolchains(home: BenchSandbox.verifierHome(cell))
        check(["npm_config_cache", "PYTHONPYCACHEPREFIX", "GOCACHE", "GOPATH", "CARGO_HOME", "CARGO_TARGET_DIR", "CLANG_MODULE_CACHE_PATH"]
                  .allSatisfy { agent[$0]?.hasPrefix(cell.home.path + "/") == true && verifier[$0]?.hasPrefix(cell.temporary.path + "/verify-home/") == true }
              && agent["npm_config_offline"] == "true" && agent["PIP_NO_INDEX"] == "1" && agent["PIP_DISABLE_PIP_VERSION_CHECK"] == "1"
              && agent["GOTOOLCHAIN"] == "local" && agent["GOPROXY"] == "off" && agent["GOFLAGS"] == "-mod=mod" && agent["GOTELEMETRY"] == "off"
              && agent["CARGO_NET_OFFLINE"] == "true" && agent["GOCACHE"] == cell.home.path + "/cache/go-build"
              && !(agent["CARGO_TARGET_DIR"] ?? "").hasPrefix(cell.work.path),
              "Node, Python, Go, Rust and Swift keep their caches in the run's home folder, and the verifier's in a fresh one, offline")

        // The oracle: the reference solution and the visible tests, through the real sandboxes and the verifier.
        let work = try BenchSuite.load(suites.appendingPathComponent("work"))
        let shell = ChatShell(path: "/bin/zsh", flags: [])
        let found = await BenchToolchains.look(shell: shell)
        let base = root.appendingPathComponent("oracle")
        var runner = BenchRunner(engine: inertEngine, shell: shell, root: base, hidden: [suites], keeping: .week)
        runner.environment = env
        check(work.tasks.first { $0.id == "sh-pipeline" }?.check() == "sh report.sh && python3 check.py"
              && work.tasks.first { $0.id == "py-log-triage" }?.check() == "python3 -m unittest discover -s tests"
              && work.tasks.first { $0.id == "ts-ledger-yen" }?.check() == "npm test" && BenchHarness.oracle.name == "Oracle"
              && BenchHarness.named("oracle") == nil,
              "The oracle runs the visible tests as the instruction says to, and is no harness a person can pick")
        for id in ["ts-ledger-yen", "py-stockroom-group-by"] {
            guard let task = work.tasks.first(where: { $0.id == id }) else { check(false, "The Work suite has \(id)"); continue }
            if let reason = found.reason(for: task) {
                print("  (the oracle on \(id) is not tried here: \(reason))")
                continue
            }
            let run = await runner.run(BenchRunner.Cell(run: "oracle", task: task, harness: .oracle, model: "-", window: nil))
            let folders = BenchSandbox.Cell(run: "oracle", task: id, harness: "oracle", repeat: 1, root: base)
            let caches = (try? FileManager.default.subpathsOfDirectory(atPath: folders.work.path)) ?? []
            check(run.outcome == .passed && run.verdict.passed && run.regression == 0 && run.testUse == BenchTestUse(runs: 1, endedGreen: true)
                  && run.steps.count == 2 && run.steps[1].test == true && run.steps[1].result == "exit 0"
                  && run.scope == BenchScope(hit: task.expectedFiles ?? [], missed: [], outside: [], tests: [])
                  && run.elided == 0 && run.loops == 0 && !caches.contains { $0.contains("__pycache__") },
                  "The oracle solves \(id) with its reference and its visible tests pass inside the sandbox, offline, with no cache in the copy"
                  + (run.outcome == .passed ? "" : ": \(run.outcome) \(run.error ?? "") \(run.steps.map(\.result)) "
                     + ((try? String(contentsOf: folders.errors, encoding: .utf8)) ?? "").suffix(600)))
        }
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
        check(clear.wins == 6 && clear.losses == 0 && clear.confidence == .clear && clear.tasks == 8 && clear.p == 2.0 / 64
              && tie.wins == 2 && tie.confidence == .tie && tie.p == 0.5,
              "Harnesses are compared task by task: 6 to 0 is clear, 2 to 0 in eight tasks is a tie")
        check(BenchStats.compare("opencode", "claude", in: result).confidence == .likely && abs(tie.mean - 0.25) < 1e-12
              && abs((tie.se ?? 0) - 0.163663) < 1e-5 && abs((tie.low ?? 0) + 0.137) < 0.001 && abs((tie.high ?? 0) - 0.637) < 0.001,
              "Four to zero is likely; the gap is the mean difference over tasks, with its standard error and 95% t interval")
        benchStatisticsByTask()
        let rows = BenchSummary.make(result)
        let pi = rows.first { $0.harness == "pi" }!, claude = rows.first { $0.harness == "claude" }!
        check(rows.map(\.harness) == ["pi", "opencode", "claude"] && pi.passed == 8 && pi.total == 8 && pi.medianPassed == 103.5
              && claude.total == 8 && claude.setup == 1 && claude.timeouts == 1 && claude.turnLimits == 1 && claude.prompt == nil
              && pi.prompt == 9000 && claude.invalid == 2 && claude.editFailed == 1 && claude.firstPrompt == 12007 && pi.largestPrompt == 30000,
              "The summary counts every run but setup problems, and a figure some runs lack is unknown rather than a guess")
    }

    /// Rates, intervals, tests and pass^k by task, the repeats of a task taken together.
    static func benchStatisticsByTask() {
        typealias Tally = BenchStats.Tally
        check(abs((BenchStats.studentQuantile(df: 10) ?? 0) - 2.228139) < 1e-5 && abs((BenchStats.studentQuantile(df: 1) ?? 0) - 12.706205) < 1e-4
              && abs((BenchStats.studentQuantile(df: 100_000) ?? 0) - 1.959985) < 1e-4 && BenchStats.studentQuantile(df: 0) == nil,
              "Student's t at 0.975: 2.228 on 10 degrees of freedom, 12.71 on one, 1.96 on very many")
        // Every task once: the clustered interval is the Wilson interval of the runs, exactly.
        var once: [String: Tally] = [:]
        for index in 0 ..< 8 { once["t\(index)"] = Tally(runs: 1, solved: index < 6 ? 1 : 0) }
        let wilson = BenchStats.wilson(6, of: 8)!, clustered = BenchStats.interval(once)!
        check(clustered.low == wilson.low && clustered.high == wilson.high && BenchStats.rate(once) == 0.75
              && BenchStats.interval(["t": Tally(runs: 1, solved: 1)])! == BenchStats.wilson(1, of: 1)!,
              "With one run of each task the interval is the Wilson interval of the runs, as before")
        // Three runs of each that always agree: as wide as eight tasks, not as narrow as 24 runs.
        var agreeing: [String: Tally] = [:], mixed: [String: Tally] = [:]
        for index in 0 ..< 8 {
            agreeing["t\(index)"] = Tally(runs: 3, solved: index < 4 ? 3 : 0)
            mixed["t\(index)"] = Tally(runs: 3, solved: index < 4 ? 2 : 1)
        }
        let naive = BenchStats.wilson(12, of: 24)!, wide = BenchStats.interval(agreeing)!, near = BenchStats.interval(mixed)!
        check(abs(wide.low - 0.1895) < 0.001 && abs(wide.high - 0.8105) < 0.001 && wide.high - wide.low > 1.6 * (naive.high - naive.low)
              && near.high - near.low < wide.high - wide.low && near.high - near.low >= naive.high - naive.low
              && BenchStats.interval(["t": Tally(runs: 3, solved: 2)]) == nil,
              "Repeats that agree widen the interval to that of the tasks (19–81%, not 31–69%); repeats that differ widen it less")
        // The sign-flip test over tasks.
        check(BenchStats.signFlip([1, 1, 1, 1, 1, 1]) == 2.0 / 64 && BenchStats.signFlip([1, -1]) == 1 && BenchStats.signFlip([]) == 1
              && abs(BenchStats.signFlip([1, 1, 1, 1, 1, -1, -1, 0]) - BenchStats.signTest(5, 2)) < 1e-12
              && BenchStats.signFlip([1, 1.0 / 3, 2.0 / 3]) == 0.25 && BenchStats.signFlip([0.5, 0.5, -0.5]) == 1,
              "The sign-flip test: six tasks all one way is 2 in 64; with gaps of ±1 it is the sign test; zero gaps are passed over")
        let many = [Double](repeating: 1, count: 25) + [-1]
        let sampled = BenchStats.signFlip(many)
        check(sampled < 0.001 && sampled > 0 && sampled == BenchStats.signFlip(many),
              "Over more than 20 tasks a Monte Carlo of a fixed seed: the same answer every time")
        // Four tasks, three runs each, one harness ahead on all twelve: a sign test over runs said p < 0.001, but there
        // are four tasks, and over tasks no gap can be called.
        var ahead: [String: Tally] = [:], behind: [String: Tally] = [:]
        for index in 0 ..< 4 { ahead["t\(index)"] = Tally(runs: 3, solved: 3); behind["t\(index)"] = Tally(runs: 3, solved: 0) }
        let four = BenchStats.paired("a", "b", ahead, behind)
        check(BenchStats.signTest(12, 0) < 0.001 && four.p == 2.0 / 16 && four.tasks == 4 && four.confidence == .tie && four.mean == 1,
              "Repeats of four tasks are four tasks, not twelve runs: no gap is called")
        for index in 4 ..< 6 { ahead["t\(index)"] = Tally(runs: 3, solved: 3); behind["t\(index)"] = Tally(runs: 3, solved: 1) }
        let six = BenchStats.paired("a", "b", ahead, behind)
        check(six.p == 2.0 / 64 && six.confidence == .clear && abs(six.mean - 8.0 / 9) < 1e-12
              && BenchStats.confidence(gap: 2.5, tasks: 6, p: 0.2, repeated: true) == .likely
              && BenchStats.confidence(gap: 2, tasks: 8, p: 0.2, repeated: false) == .tie,
              "Six tasks all one way are clear; with repeats a gap of a share of a task counts")
        // pass^k and pass@k, unbiased: tasks of 2 in 3, 3 in 4 and 0 in 3.
        let tallies = ["a": Tally(runs: 3, solved: 2), "b": Tally(runs: 4, solved: 3), "c": Tally(runs: 3, solved: 0)]
        let three = BenchStats.passK(tallies), two = BenchStats.passK(tallies, k: 2)
        check(three?.k == 3 && abs((three?.all ?? 0) - 1.0 / 12) < 1e-12 && abs((three?.any ?? 0) - 2.0 / 3) < 1e-12 && three?.tasks == 3
              && abs((two?.all ?? 0) - 5.0 / 18) < 1e-12 && abs((two?.any ?? 0) - 2.0 / 3) < 1e-12 && BenchStats.passK(tallies, k: 4) == nil,
              "pass^3 = mean of C(c,3)/C(n,3) = 1/12, pass@3 = 2/3; pass^2 = 5/18; no k past the fewest runs of a task")
        var uneven = tallies
        uneven["d"] = Tally(runs: 1, solved: 1)
        check(BenchStats.passK(uneven) == nil && BenchStats.passKNote(uneven) == "pass^4 needs every task run 4 times; 1 of 4 ran once"
              && BenchStats.passKNote(tallies) == nil && BenchStats.passK(once) == nil && BenchStats.passKNote(once) == nil,
              "pass^k is not shown where a task ran fewer times than the others, and the tooltip says why")
        // How small a gap a plan can tell: defaults, and from an earlier result.
        check(abs((BenchStats.smallestGap(tasks: 8, repeats: 3) ?? 0) - 2.8 * (0.16 / 8).squareRoot()) < 1e-12
              && BenchStats.power(tasks: 8, repeats: 3) == "With 8 tasks run 3 times, only gaps in success of about 55 points or more can be told from chance. More tasks help more than more runs."
              && BenchStats.power(tasks: 14, repeats: 5) == "With 14 tasks run 5 times, only gaps in success of about 30 points or more can be told from chance. More tasks help more than more runs.",
              "The power line: δ ≈ 2.8·√((ω² + 2σ²/K)/n), with ω² = 0.06 and σ² = 0.15 before there are results")
        var earlier = benchSample()
        earlier.harnesses = Array(earlier.harnesses.prefix(2))
        earlier.runs = []
        for (index, solved) in [(2, 1), (1, 1), (0, 0), (2, 0)].enumerated() {
            for number in 1 ... 2 {
                earlier.runs.append(benchRun("t\(index + 1)", "pi", number <= solved.0 ? .passed : .failed, repeat: number))
                earlier.runs.append(benchRun("t\(index + 1)", "opencode", number <= solved.1 ? .passed : .failed, repeat: number))
            }
        }
        let measured = BenchStats.variances([earlier], suite: earlier.suite.id), other = BenchStats.variances([earlier], suite: "work")
        check(measured.measured && abs(measured.within - 0.1875) < 1e-12 && abs(measured.between - 0.0416667) < 1e-6 && other == BenchStats.Variances(),
              "ω² and σ² come from earlier results of the same suite, else the defaults")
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
        let bin = root.appendingPathComponent("results-trash")
        var kept = archive
        kept.recycle = {
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent))
        }
        check(kept.trash(later.id) && archive.all().map(\.id) == [result.id] && !kept.trash("../escape")
              && FileManager.default.fileExists(atPath: bin.appendingPathComponent(later.id + ".json").path),
              "A result goes to the Trash, whole, from where it can be put back")
        kept.recycle = { _ in throw CocoaError(.featureUnsupported) }
        check(!kept.trash(result.id) && archive.all().map(\.id) == [result.id], "Where there is no Trash the result stays")

        let csv = BenchExport.csv(result), lines = csv.split(separator: "\n", omittingEmptySubsequences: false)
        check(lines.count == result.runs.count + 7 && lines[0].hasPrefix("task,harness,repeat,order,outcome,score")
              && lines[1].hasPrefix("t1,pi,1,1,passed,1.000,4,4,false,100.00,,20.00,60.00,5,9000,0,900,3,")
              && lines.contains { $0.hasPrefix("t1,claude,1,1,passed,1.000,4,4,false,300.00,,,,,,,,3,") }
              && lines[result.runs.count + 2].hasPrefix("harness,version,passed,runs,rate") && lines[result.runs.count + 3].hasPrefix("pi,1.10.0,8,8,1.00,"),
              "CSV: a row per run with unknown figures left empty, then a summary per harness")
        let markdown = BenchExport.markdown(result)
        check(markdown.contains("| Pi | 100% | 68–100% | 8 × 1 | 8/8 | None | 1 min 44 s |") && markdown.contains("| Claude Code | 25% | 7–59% | 8 × 1 | 2/8 | 1 setup | ")
              && markdown.contains("Apple M5 Max, 128 GB, macOS 27.2")
              && markdown.contains("Claude Code 2.1.346") && markdown.contains("Nothing left the Mac but the requests to the engine."),
              "Markdown: the table with the share solved, what it is over and the runs left out, the Mac, the model and the versions, ready for an issue")
        let methods = markdown.components(separatedBy: "\n\n").last ?? ""
        check(methods.hasPrefix("Methods: Solved is the mean over tasks of the share of each task's runs that solved it")
              && methods.contains("8 tasks, 1 run of each per harness.") && methods.contains("Korn–Graubard effective sample size")
              && methods.contains("t on 7 degrees of freedom") && methods.contains("sign-flip permutation test over tasks")
              && methods.contains("Patience 1×, up to 80 turns.") && methods.contains("1 run was left out for setup problems.")
              && methods.hasSuffix("Suite Core v1; Pi 1.10.0, OpenCode 1.19.6, Claude Code 2.1.346; oMLX 0.8.6; model Qwen3-Coder-30B.\n")
              && !methods.dropLast().contains("\n"),
              "Markdown ends with one paragraph on its methods: the metric, n and K, the interval, the test, patience, exclusions and versions")
        var partial = result
        partial.state = .paused
        check(markdown.contains(", 128K context\n") && !markdown.contains("- State:")
              && BenchExport.markdown(partial).contains("- State: paused, \(partial.done) of \(partial.planned) runs done, so the figures are partial\n"),
              "Markdown: the context window in the main window's units, and a run that did not finish says so, with how many runs it did")
        let json = BenchExport.text(result, as: .json)
        check((try? BenchArchive.decoder.decode(BenchResult.self, from: Data(json.utf8))) == BenchExport.placeless(result) && json.contains("\"schema\" : 2")
              && BenchExport.Kind.allCases.map(\.fileExtension) == ["csv", "json", "md", "", "json"],
              "JSON is the result itself, but for where its runs' folders are")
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
        check((try? BenchArchive.decoder.decode(BenchResult.self, from: Data(written.utf8))) == BenchExport.placeless(matrix) && matrix.model(of: matrix.runs[0]) == "Qwen3-8B"
              && matrix.model(of: matrix.runs[1]) == "Qwen3-Coder-30B" && written.contains("\"testUse\"") && written.contains("\"solvedAt\" : 41.5"),
              "A result of schema 2 with its models, and a run with every new figure, reads back the same")
        // The rules a run was made by: a result from before them reads with each nil, and they come back as they were written.
        check(old?.settings.patienceBy == nil && old?.settings.slowness == nil && old?.setup.effort == nil && old?.setup.toolCheck == nil
              && old?.runs.allSatisfy { $0.effort == nil } == true && old?.harnesses.allSatisfy { $0.coldStart?.leftOut == nil } == true
              && !json.contains("patienceBy") && !json.contains("leftOut") && !json.contains("effort"),
              "A result from before Patience went by speed reads as it did, and nothing new is written where nothing is known")
        matrix.settings.patienceBy = "speed"
        matrix.settings.slowness = 2.7
        matrix.setup.effort = "on"
        matrix.setup.toolCheck = "called"
        matrix.setup.models?[1].effort = "off"
        matrix.setup.models?[1].toolCheck = "none"
        matrix.setup.models?[1].patience = 4
        matrix.setup.models?[1].slowness = 2.7
        matrix.runs[0].effort = "high"
        matrix.harnesses[0].coldStart?.leftOut = true
        check((try? BenchArchive.decoder.decode(BenchResult.self, from: Data(BenchExport.text(matrix, as: .json).utf8))) == BenchExport.placeless(matrix),
              "How Patience was chosen, each model's effort, tool check and time, a run's effort and a harness left out read back the same")

        let advice = BenchAdvisor.advise(result, installed: ["claude": "2.1.347", "pi": "1.10.0"])
        let texts = advice.map(\.text)
        check(advice.first?.kind == .best && advice.first?.confidence == .tie && advice.first?.harness == nil
              && texts.first == "With Qwen3-Coder-30B, Pi solved 100% of 8 tasks in a median 1 min 44 s. OpenCode (75%) is not clearly behind: over 8 tasks, that is a tie. "
                 + "Claude Code solved 25%. Task by task, Pi solved 25 points more than OpenCode (95% interval −14 to 64 points, p = 0.5 by a sign-flip test over 8 tasks).",
              "The advisor names the best harness, and calls a gap the tasks cannot support a tie: \(texts.first ?? "")")
        let health = advice.first { $0.kind == .health }
        check(health?.line == "2 tasks were solved by every harness every time: they tell no harness apart."
              && health?.text.contains("Solved every time: t1 and t2.") == true && !BenchAdvisor.lead(advice).contains { $0.kind == .health },
              "Tasks every harness solved every time are named under Show All: they tell no harness apart")
        // Two that solved every task: a tie on success, and the line says so, with who was quicker.
        var level = result
        level.runs = level.runs.filter { $0.harness == "pi" || $0.harness == "opencode" }
        for index in level.runs.indices where level.runs[index].harness == "opencode" {
            level.runs[index].outcome = .passed
            level.runs[index].wall = 600
        }
        let even = BenchAdvisor.advise(level).first { $0.kind == .best }
        check(even?.confidence == .tie && even?.harness == nil
              && even?.text == "With Qwen3-Coder-30B, Pi solved 100% of 8 tasks in a median 1 min 44 s. OpenCode solved 100% as well, in a median \(BenchFormat.duration(600))."
              && even?.line == "Pi and OpenCode solved every task; Pi took a median 1 min 44 s, OpenCode \(BenchFormat.duration(600)).",
              "Harnesses that solved as many as the best are named beside it, with each one's time, not as too close to call")
        // Level on tasks solved, but not on runs: a setup problem of Pi's is left out, and OpenCode failed one of its eight.
        var uneven = level
        if let pi = uneven.runs.firstIndex(where: { $0.harness == "pi" }) { uneven.runs[pi].outcome = .infra }
        if let open = uneven.runs.firstIndex(where: { $0.harness == "opencode" }) { uneven.runs[open].outcome = .failed }
        let most = BenchAdvisor.advise(uneven).first { $0.kind == .best }
        check(most?.line?.hasPrefix("Pi and OpenCode each solved 100% of the 7 tasks that every harness ran") == true
              && most?.text.hasPrefix("With Qwen3-Coder-30B, Pi solved 100% of 7 tasks in a median ") == true
              && most?.text.contains("1 of the 8 tasks did not run with every harness and is left out of this.") == true,
              "Two level on the tasks both ran, one of which failed a run elsewhere, solved all of those, not every task and not \"the most\": \(most?.text ?? "")")
        // Ranked over the tasks every harness ran: OpenCode solved one run more, of a task Pi has no run of that counts.
        var common = level
        common.harnesses = Array(level.harnesses.prefix(2))
        common.runs = []
        for index in 1 ... 8 {
            if index < 8 { common.runs.append(benchRun("t\(index)", "pi", index < 7 ? .passed : .failed, wall: 100)) }
            common.runs.append(benchRun("t\(index)", "opencode", index < 7 || index == 8 ? .passed : .failed, wall: 200))
        }
        common.runs += [benchRun("t8", "pi", .infra), benchRun("t8", "pi", .infra)]
        let shared = BenchSummary.make(common), ranked = BenchAdvisor.advise(common).first { $0.kind == .best }
        check(BenchStats.common(shared).count == 7 && shared.map(\.passed) == [6, 7] && shared[0].setup == 2
              && ranked?.text.hasPrefix("With Qwen3-Coder-30B, Pi solved 86% of 7 tasks in a median 1 min 40 s. OpenCode solved 86% as well") == true
              && ranked?.confidence == .tie && BenchMatrixView.best(shared) == nil
              && BenchSummaryTable.solvedHelp(shared[0]).contains("2 runs left out (setup)")
              && BenchExport.markdown(common).contains("| Pi | 86% | ") && BenchExport.markdown(common).contains("| 7 × 1 | 6/7 | 2 setup |")
              && BenchExport.methods(common).contains("2 runs were left out for setup problems, and 1 run of a harness has none that counts in its place"),
              "The best is ranked over the tasks every harness ran, not by runs passed, and the runs left out are shown: \(ranked?.text ?? "")")
        if var row = BenchSummary.make(level, model: nil).first {
            row.total = 4
            row.invalid = 0
            row.editFailed = 0.25
            let one = (BenchRow.errors(row), BenchRow.errorsHelp(row))
            row.invalid = 0.75
            row.editFailed = 0.5
            let more = BenchRow.errors(row)
            row.invalid = 0
            row.editFailed = 0
            check(one.0 == "1 failed edit" && one.1 == "In 4 runs: no malformed tool calls, 1 edit that did not apply."
                  && more == "3 calls, 2 edits" && BenchRow.errors(row) == "None",
                  "Tool Errors counts what went wrong over the harness's runs, in words, not as figures per task")
        } else {
            check(false, "Tool Errors counts what went wrong over the harness's runs, in words, not as figures per task")
        }
        var coldFailed = level
        if let index = coldFailed.harnesses.firstIndex(where: { $0.id == "opencode" }) {
            coldFailed.harnesses[index].coldStart = BenchColdStart(harness: "opencode", seconds: 0.6, ok: false,
                                                                   error: "Ended without a result. It said: Unknown: FileSystem.writeFile (~/.opencode/.gitignore)")
            coldFailed.harnesses[index].coldStarts = nil
        }
        let coldRows = BenchSummary.make(coldFailed, model: nil).map(BenchRow.init)
        let failedRow = coldRows.first { $0.id == "opencode" }, warmRow = coldRows.first { $0.id == "pi" }
        check(failedRow.map { BenchRow.cold($0.summary) == "Failed" && $0.coldKey == .infinity } == true
              && warmRow.map { BenchRow.cold($0.summary) != "Failed" && $0.coldKey.isFinite } == true
              && BenchRow.best(coldRows)["cold"] != "opencode"
              && BenchExport.markdown(coldFailed).contains("| failed |"),
              "A warm-up that failed is no cold start: the table and the Markdown say Failed, and it is never marked the quickest")
        var previewed = level
        previewed.suite.preview = nil
        let before = previewed.suite.isPreview(installed: ["preview:" + previewed.suite.id: String(previewed.suite.version)])
        let other = previewed.suite.isPreview(installed: ["preview:" + previewed.suite.id: String(previewed.suite.version + 1)])
        previewed.suite.preview = true
        check(before && !other && !level.suite.isPreview() && previewed.suite.isPreview()
              && BenchExport.markdown(previewed).contains(" (Preview), ") && !BenchExport.markdown(level).contains("Preview"),
              "A result of a Preview suite says so: as it recorded, else as the same version on this Mac is marked")
        var unrecorded = level
        unrecorded.suite.preview = nil
        let marked = ["preview:" + unrecorded.suite.id: String(unrecorded.suite.version)]
        check(BenchExport.markdown(unrecorded, installed: marked).contains(" (Preview), ")
              && BenchExport.text(unrecorded, as: .markdown, installed: marked).contains(" (Preview), ") && !BenchExport.markdown(unrecorded).contains("Preview"),
              "Its Markdown export says Preview as the window does, also for a result that did not record it")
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
        check(BenchAdvisor.advise(lone).first?.confidence == nil && BenchAdvisor.verdict(result).hasPrefix("With Qwen3-Coder-30B: Pi 100% in 1 min 44 s, OpenCode 75%, Claude Code 25%, "),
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

    /// The suite's reference solutions in a folder of the checks' own, as `<task>/solution`, for a stand-in harness to copy:
    /// a run can read no copy of the suites, this repository's among them.
    static func benchAnswers(_ suite: BenchSuite, in root: URL) throws -> URL {
        let answers = root.appendingPathComponent("answers-" + UUID().uuidString)
        for task in suite.tasks {
            let folder = answers.appendingPathComponent(task.id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: task.solution, to: folder.appendingPathComponent("solution"))
        }
        return answers
    }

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
        // No harness of this Mac is asked for its options.
        runner.options = { _, _, _ in [] }
        runner.environment = env.merging(["STUB_FIXTURES": FileManager.default.currentDirectoryPath + "/Tests/BenchFixtures",
                                          "STUB_SUITE": try benchAnswers(suite, in: root).path, "STUB_PORT": String(server.port), "STUB_MODE": "run"]) { $1 }
        let archive = BenchArchive(folder: base.appendingPathComponent("results"))
        let coordinator = BenchCoordinator(runner: runner, archive: archive)
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": nil]) }
        coordinator.versions = { $0 == "pi" ? "1.10.0" : "1.19.6" }
        coordinator.outside = ("127.0.0.1", outside.port)
        coordinator.idleStep = .milliseconds(50)
        // A chat sent all the same works on the engine for a while, and its model is idle as it runs a tool.
        let looks = Shared(0), early = Shared(false)
        coordinator.chatWorks = { [weak coordinator] in
            looks.set(looks.get() + 1)
            if looks.get() == 4 { early.set(coordinator?.result?.harnesses.allSatisfy { $0.coldStart == nil } == true) }
            return looks.get() < 4
        }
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

        check(early.get(), "Nothing of it runs while a chat works on its engine, also when that answers nobody at the moment")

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
        // What each run left, kept beside the result: Pi's copy of the solution, and what the tests said of OpenCode's nothing.
        let kept = done.counted.map { ($0, archive.notes(of: $0, in: done.id)) }
        let noteFiles = try FileManager.default.contentsOfDirectory(atPath: archive.notes(done.id).path), whole = try String(contentsOf: archive.file(done.id), encoding: .utf8)
        check(kept.count == 8 && kept.allSatisfy { run, notes in
                  run.outcome == .passed ? notes?.change?.contains("\n+++ b/") == true && notes?.output == nil
                      : notes?.change == "" && notes?.output?.isEmpty == false && notes?.output?.contains("--- verdict ---") == false }
              && kept.allSatisfy { ($0.1?.words?.count ?? 0) > 20 } && Set(done.counted.map(\.nonce)).count == 8
              && noteFiles.count == 8 && !whole.contains("+++ b/"),
              "Each run that counts leaves its change, the tests' words where it failed and its model's last, in a file of its own")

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
        let omlx = BenchEngine.make(OMLXEngine(cli: "/opt/omlx-cli"), settings: { nil }), ollama = BenchEngine.make(
            OllamaEngine(base: URL(string: "http://127.0.0.1:1")!, helper: "/opt/Shellstar", folder: root), direct: true)
        check(omlx.name == "oMLX" && omlx.launch("pi", "m") == ["/opt/omlx-cli", "launch", "pi", "--model", "m", "--"]
              && omlx.reference("opencode", "m") == "omlx/m"
              && ollama.name == "Ollama" && ollama.port == 1 && ollama.launch("pi", "m") == ["/opt/Shellstar", "--run", "ollama", "launch", "pi", "--model", "m", "--"]
              && ollama.reference("opencode", "m") == "shellstar/m" && ollama.usage(Date()) == nil && ollama.launch("pi", "-x") == nil,
              "A harness starts through the app's engine, as a chat does, and an engine without a count of tokens says so")
        let local = OllamaEngine(base: URL(string: "http://127.0.0.1:1")!, helper: "/opt/Shellstar", folder: root)
        let answersResponses = EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:8080", wires: ["responses"]), key: "", helper: "/nowhere",
                                              live: EndpointLive())
        check(ollama.launch("openclaw", "m") == ["openclaw"] && ollama.reference("openclaw", "m") == "shellstar/m"
              && BenchEngine.refusal("openclaw", on: local) == nil && EngineRun.refusal("openclaw", on: local) != nil
              && BenchEngine.refusal("pi", on: local) == EngineRun.refusal("pi", on: local)
              && BenchEngine.refusal("openclaw", on: answersResponses)?.hasPrefix("OpenClaw needs chat completions at /v1/chat/completions") == true,
              "On another engine the benchmark starts OpenClaw itself, which a chat can't, where the engine answers chat completions")
        let clawCell = BenchSandbox.Cell(folder: root.appendingPathComponent("openclaw-cell"))
        try BenchSandbox.makeFolders(clawCell)
        let direct = await ollama.prepare("openclaw", "m", nil, clawCell, BenchSandbox.environment(clawCell))
        let directText = (try? String(contentsOf: clawCell.home.appendingPathComponent("openclaw/.openclaw/openclaw.json"), encoding: .utf8)) ?? ""
        check(direct.environment == [Recipe.keyVariable: Recipe.noKey] && directText.contains("\"baseUrl\" : \"http://127.0.0.1:1/v1\"")
              && !directText.contains("contextWindow"),
              "Without the proxy OpenClaw asks the engine itself, with a stand-in key where it needs none, and a window only where it is known")
        let store = Store(root.appendingPathComponent("window-store"))
        var services = inert
        let listed = Harness.parse("  claude  Claude Code (installed)\n  copilot  Copilot CLI (not installed)\n  opencode  OpenCode (not installed)\n  pi  Pi (installed)"
                                   + "\n  codex  Codex (not installed)\n  qwen  Qwen Code (not installed)\n  omp  Oh My Pi (not installed)"
                                   + "\n  goose  Goose (not installed)\n  vibe  Mistral Vibe (not installed)\n  hermes  Hermes Agent (not installed)\n  openclaw  OpenClaw (not installed)")
        services.harnesses = { _, _ in listed }
        let picker = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: services)
        picker.catalog = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        await picker.survey()
        let shipped = BenchSuite.available(in: folder)
        // These checks are about the suite of before, as a Mac without the Work suite has it; the tiers have their own checks.
        let suites = shipped.filter { $0.id == "core" }
        var archive = BenchArchive(folder: root.appendingPathComponent("window-results"))
        archive.recycle = { _ in throw CocoaError(.featureUnsupported) }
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
        let offered = offers.map(\.id) == ["pi", "claude", "opencode", "codex", "qwen", "omp", "goose", "vibe", "copilot", "openclaw"] && offers[0].available
            && offers[1].reason == "Needs \(Catalog.size(Catalog.minimum)) context" && offers.dropFirst(2).allSatisfy { $0.reason == "Not installed" }
            && model.others == BenchHarness.reason(["hermes"]) && model.others.hasPrefix("Hermes Agent is not in the benchmark:")
            && model.harnesses.map(\.id) == ["pi"]
        check(offered, "The window offers what can run first, and greys the rest with why: Claude Code needs more context than this model has;"
              + " under the list, the harnesses it can't run, installed or not, each with its reason"
              + (offered ? "" : ": \(offers.map { "\($0.id) \($0.reason ?? "-")" }) | \(model.others) | \(model.harnesses.map(\.id))"))
        model.model = large
        let plan = model.plan
        check(model.harnesses.map(\.id) == ["claude", "pi"] && plan?.model == large && plan?.others == [medium] && plan?.unloadOthers == true
              && plan?.suite.tasks.count == 8 && model.skipped == ["js-ttl-cache", "js-big-file-edit"] && model.blocker.isEmpty,
              "With a large model both run; the other loaded model is to be unloaded, and the tasks that need Node.js are left out")
        check(model.summary.hasPrefix("Loads \(large). Unloads \(medium). Runs Claude Code and Pi on 6 tasks: 12 runs, one at a time")
              && model.summary.contains("no network beyond oMLX") && model.cautions.filter { $0.hasSuffix(" is left out: Needs Node.js.") }.count == 2,
              "The start sheet says what will be loaded and unloaded, what runs, and what is left out")
        let withWork = BenchWindowModel(coordinator: coordinator, archive: archive, suites: shipped, state: picker)
        check(withWork.suiteChoice == .quick && withWork.suite?.id == "work" && withWork.suite?.tasks.count == 4
              && withWork.suite(.standard)?.tasks.count == 11 && withWork.suite(.full)?.tasks.count == 20 && withWork.suite(.core)?.title == "Classic",
              "With the shipped suites the window starts on the Work suite's Quick tier, four tasks; Standard has eleven, Full twenty, and Classic is the suite of before")
        check(withWork.preview.hasPrefix("Preview: the Work suite is new") && withWork.detail(.quick).hasSuffix(" · Preview")
              && !withWork.detail(.core).contains("Preview") && model.preview.isEmpty,
              "The Work suite's tiers say Preview until its tasks are checked against real models; Classic does not")
        check(Set(withWork.choices.map(withWork.about)).count == withWork.choices.count && withWork.choices.allSatisfy { !withWork.about($0).isEmpty },
              "Each choice of tasks says in a line of its own what it is for")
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
                                                    live: EndpointLive()), direct: true)
        let unkeyed = BenchEngine.make(EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:8080"), key: "", helper: "/nowhere",
                                                      live: EndpointLive()), direct: true)
        let behindProxy = BenchEngine.make(EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:8080"), key: "sk-bench", helper: "/nowhere",
                                                          live: EndpointLive()))
        check(keyed.outside("claude").environment == ["SHELLSTAR_ENGINE_KEY": "sk-bench"] && unkeyed.outside("claude") == BenchOutside()
              && behindProxy.outside("claude").environment[Recipe.keyVariable] == behindProxy.proxy?.token
              && !behindProxy.outside("claude").environment.values.contains("sk-bench"),
              "A run on the custom endpoint gets a key in the environment, since the app's socket is out of its reach: the proxy's "
              + "token, and the endpoint's own only where it is reached directly, for checks")
        // Copilot CLI reads a key only from its providers file: a run's, with the run's token, is in the run's own folder.
        let copilotHome = root.appendingPathComponent("copilot-run/copilot"), proxyTarget = Recipe.Target(base: "http://127.0.0.1:41235", name: "Ollama", key: "tok-2")
        let planned = try Recipe.plan(EngineRun.Launch(tool: "copilot", model: "m"), target: proxyTarget, context: 65536, models: [("m", 65536)],
                                      folder: root, environment: ["COPILOT_HOME": copilotHome.path], benchmark: true)
        let runProviders = (try? JSONSerialization.jsonObject(with: Data(contentsOf: copilotHome.appendingPathComponent("providers.json")))) as? [String: Any]
        var homeless = false
        do {
            _ = try Recipe.plan(EngineRun.Launch(tool: "copilot", model: "m"), target: proxyTarget, context: 65536, models: [], folder: root,
                                environment: [:], benchmark: true)
        } catch is EngineRun.Refusal { homeless = true }
        let chatting = EndpointSettings(url: "http://127.0.0.1:8080", wires: ["chat"])
        let keyedChat = BenchEngine.make(EndpointEngine(settings: chatting, key: "sk-bench", helper: "/nowhere", live: EndpointLive()), direct: true)
        let proxiedChat = BenchEngine.make(EndpointEngine(settings: chatting, key: "sk-bench", helper: "/nowhere", live: EndpointLive()))
        check(Recipe.refusal("copilot", target: proxyTarget)?.contains("Keychain") == true && Recipe.refusal("copilot", target: proxyTarget, benchmark: true) == nil
              && proxiedChat.launch("copilot", "m")?.suffix(5) == ["launch", "copilot", "--model", "m", "--"] && keyedChat.launch("copilot", "m") == nil
              && keyedChat.launch("pi", "m") != nil
              && planned.arguments == ["--model", "shellstar/m"]
              && planned.environment == ["COPILOT_PROVIDERS_CONFIG": copilotHome.appendingPathComponent("providers.json").path]
              && ((runProviders?["providers"] as? [[String: Any]])?.first?["bearerToken"] as? String) == "tok-2" && homeless
              && !FileManager.default.fileExists(atPath: root.appendingPathComponent("copilot-providers-\(Recipe.digest(proxyTarget.base)).json").path),
              "Copilot CLI runs behind the proxy with the run's token in a providers file of the run's own; reached directly, "
              + "with the endpoint's own key, it is refused, as in a chat")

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
              && exported.first?.1 == "Harness Benchmark \(large) 2026-12-14.md" && exported.first?.0.contains("| Pi | 100% | 68–100% | 8 × 1 | 8/8 |") == true,
              "History lists the newest first, and a result is exported as the file chosen")
        check(model.resumable(paused) && !model.resumable(sample), "A paused result can go on; a finished one can't")
        model.runAgain(sample)
        check(model.selection == .new && model.chosen == ["pi", "opencode", "claude"] && model.suiteChoice == .core && model.repeats == 1,
              "Run Again sets up the same harnesses and tasks")
        picker.noteBenchmark(model.history)
        check(picker.benchmarkVerdict.hasPrefix("With \(large): Pi 100%"), "Settings says the last finished result in a line")
        // This archive has no Trash: the window asks, and only its answer deletes the result for good.
        model.trash(paused)
        check(model.undisposed == paused && model.history.map(\.id) == [paused.id, sample.id] && archive.load(paused.id) != nil,
              "Where there is no Trash, Move to Trash asks before the result goes for good")
        model.delete(paused)
        check(model.history.map(\.id) == [sample.id] && archive.load(paused.id) == nil, "Once told so, the result is deleted")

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

// MARK: The proxy

/// An engine for the proxy's checks: it answers each path with a script of parts, each sent after its pause, and notes
/// each request's head and body, and which replies the client went away from before their end.
final class ReplayServer: Sendable {
    struct Part: Sendable {
        var pause: Double
        var bytes: [UInt8]
    }
    let heads = Mutex<[String]>([])
    let bodies = Mutex<[[UInt8]]>([])
    let script = Mutex<[String: [Part]]>([:])
    /// The paths whose replies the client left before their end.
    let gone = Mutex<[String]>([])
    let port: Int
    private let listener: Int32
    private let stopped = Mutex(false)

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) } }
        guard bound == 0, listen(fd, 16) == 0,
              withUnsafeMutablePointer(to: &address, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) } }) == 0
        else { close(fd); throw CocoaError(.fileReadUnknown) }
        listener = fd
        port = Int(UInt16(bigEndian: address.sin_port))
        Thread.detachNewThread { [self] in accepting() }
    }
    func stop() { stopped.withLock { $0 = true } }

    /// A reply of an event stream: the head, then each event in a part of its own, `pause` seconds apart. `framing` is
    /// "chunked", "length" or "close".
    static func events(_ body: [UInt8], framing: String, pause: Double = 0.12) -> [Part] {
        var events: [[UInt8]] = [], current: [UInt8] = []
        for (index, byte) in body.enumerated() {
            current.append(byte)
            if byte == 10, index > 0, body[index - 1] == 10 { events.append(current); current = [] }
        }
        if !current.isEmpty { events.append(current) }
        var head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\n"
        switch framing {
        case "chunked": head += "Transfer-Encoding: chunked\r\n\r\n"
        case "length": head += "Content-Length: \(body.count)\r\n\r\n"
        default: head += "Connection: close\r\n\r\n"
        }
        var parts = [Part(pause: 0, bytes: Array(head.utf8))]
        for event in events {
            let bytes = framing == "chunked" ? Array((String(event.count, radix: 16) + "\r\n").utf8) + event + Array("\r\n".utf8) : event
            parts.append(Part(pause: pause, bytes: bytes))
        }
        if framing == "chunked" { parts.append(Part(pause: 0, bytes: Array("0\r\n\r\n".utf8))) }
        return parts
    }
    static func json(_ status: Int, _ body: String) -> [Part] {
        [Part(pause: 0, bytes: Array("HTTP/1.1 \(status) X\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8))]
    }

    private func accepting() {
        while !stopped.withLock({ $0 }) {
            var poller = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&poller, 1, 200) > 0 else { continue }
            let client = accept(listener, nil, nil)
            guard client >= 0 else { continue }
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            Thread.detachNewThread { [self] in
                serve(client)
                close(client)
            }
        }
        close(listener)
    }

    private func serve(_ client: Int32) {
        var data: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 65536)
        func cut() -> Int? {
            guard data.count >= 4 else { return nil }
            return (0 ... data.count - 4).first { data[$0] == 13 && data[$0 + 1] == 10 && data[$0 + 2] == 13 && data[$0 + 3] == 10 }
        }
        while cut() == nil {
            let count = read(client, &buffer, buffer.count)
            guard count > 0 else { return }
            data += buffer[0 ..< count]
        }
        let end = cut()!
        let head = String(decoding: data[..<end], as: UTF8.self)
        let length = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
        var body = Array(data[(end + 4)...])
        while body.count < length {
            let count = read(client, &buffer, buffer.count)
            guard count > 0 else { return }
            body += buffer[0 ..< count]
        }
        heads.withLock { $0.append(head) }
        bodies.withLock { $0.append(body) }
        let path = String((head.split(separator: " ").dropFirst().first ?? "").prefix { $0 != "?" })
        let parts = script.withLock { $0[path] } ?? ReplayServer.json(404, #"{"error":"none"}"#)
        for part in parts {
            // The pause is spent watching for the client to go.
            var poller = pollfd(fd: client, events: Int16(POLLIN), revents: 0)
            if poll(&poller, 1, Int32(part.pause * 1000)) > 0, read(client, &buffer, buffer.count) <= 0 {
                gone.withLock { $0.append(path) }
                return
            }
            let written = part.bytes.withUnsafeBytes { write(client, $0.baseAddress!, part.bytes.count) }
            if written < part.bytes.count {
                gone.withLock { $0.append(path) }
                return
            }
        }
    }
}

extension Tests {
    /// A request through a raw socket: the reply's head and body as they came, and when its first and last bytes did.
    static func rawRequest(_ port: Int, _ text: String) -> (head: String, body: [UInt8], first: Double, total: Double) {
        guard let fd = Wire.connect("127.0.0.1", port, patience: 5) else { return ("", [], 0, 0) }
        defer { close(fd) }
        let clock = ContinuousClock(), began = clock.now
        _ = Wire.send(fd, Array(text.utf8), within: 5)
        var data: [UInt8] = [], first: Double?
        while let more = Wire.receive(fd, patience: 10) {
            if first == nil { first = BenchRunner.seconds(clock.now - began) }
            data += more
        }
        let total = BenchRunner.seconds(clock.now - began)
        guard let cut = Wire.blank(in: data) else { return (String(decoding: data, as: UTF8.self), [], first ?? 0, total) }
        return (String(decoding: data[..<cut], as: UTF8.self), Array(data[(cut + 4)...]), first ?? 0, total)
    }
    static func post(_ path: String, _ body: String, auth: String) -> String {
        "POST \(path) HTTP/1.1\r\nHost: x\r\n\(auth)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
    }

    static func benchProxy(_ root: URL) async throws {
        typealias Route = BenchProxy.Route
        func head(_ text: String) -> BenchProxy.Head { BenchProxy.Head.parse(Array(text.utf8)[...])! }
        let token = Array("shellstar-bench-abc".utf8), routes = BenchProxy.routes.union(BenchProxy.ollama)
        func decided(_ text: String) -> BenchProxy.Decision { BenchProxy.decide(head(text), token: token, routes: routes) }
        let bearer = "Authorization: Bearer shellstar-bench-abc"
        check(decided("POST /v1/messages HTTP/1.1\r\n" + bearer) == .forward
              && decided("POST /v1/messages HTTP/1.1\r\nx-api-key: shellstar-bench-abc") == .forward
              && decided("GET /v1/models?limit=2 HTTP/1.1\r\n" + bearer) == .forward && decided("GET /api/tags HTTP/1.1\r\n" + bearer) == .forward
              && decided("GET /health HTTP/1.1") == .forward,
              "The proxy forwards a model's requests with the run's token, as a bearer token or Anthropic's key, and the health without one")
        let refusals = ["POST /v1/messages HTTP/1.1", "POST /v1/messages HTTP/1.1\r\nAuthorization: Bearer shellstar-bench-abd",
                        "POST /v1/messages HTTP/1.1\r\nAuthorization: Bearer shellstar-bench-ab", "POST /v1/messages HTTP/1.1\r\nx-api-key: sk-engine",
                        "GET /admin/api/activity HTTP/1.1", "POST /health HTTP/1.1"].map(decided)
        let forbidden = ["GET /admin/api/activity", "POST /admin/api/models/load", "POST /api/pull", "POST /api/push", "POST /api/create",
                         "DELETE /api/delete", "POST /api/copy", "HEAD /api/blobs/sha256:00", "POST /api/generate", "POST /api/show",
                         "GET /v1/models/x/load", "POST /V1/messages", "POST /v1/messages/../../admin/x", "GET /props"]
            .map { decided($0 + " HTTP/1.1\r\n" + bearer) }
        check(refusals.allSatisfy { if case .refuse(401, _) = $0 { true } else { false } }
              && forbidden.allSatisfy { if case .refuse(403, _) = $0 { true } else { false } }
              && BenchProxy.decide(head("POST /api/pull HTTP/1.1\r\n" + bearer), token: token, routes: [Route("POST", "/api/pull")]) == decided("POST /api/pull HTTP/1.1\r\n" + bearer)
              && decided("GET http://127.0.0.1:1/v1/models HTTP/1.1\r\n" + bearer) == .refuse(400, "The request is not one the proxy reads."),
              "Without the run's token every request but the health is refused with 401, and with it every route but a model's with 403: "
              + "admin routes, model downloads and deletions above all, whatever else is allowed")
        check(BenchProxy.same(token, token) && !BenchProxy.same(Array("shellstar-bench-abd".utf8), token)
              && !BenchProxy.same(Array("shellstar-bench-ab".utf8), token) && !BenchProxy.same(token + [0x63], token) && !BenchProxy.same([], [])
              && BenchProxy.newToken().count == 16 + 64 && BenchProxy.newToken() != BenchProxy.newToken(),
              "The token is 32 random bytes, compared whole in a time that does not depend on where it differs")
        let request = head("POST /v1/messages?beta=true HTTP/1.1\r\nHost: 127.0.0.1:5\r\nx-api-key: shellstar-bench-abc\r\nConnection: keep-alive, X-Hop\r\n"
                           + "X-Hop: 1\r\nAccept-Encoding: gzip\r\nTransfer-Encoding: chunked\r\nanthropic-version: 2023-06-01")
        let forwarded = BenchProxy.forwarded(request, host: "127.0.0.1", port: 8000, key: "sk-engine", length: 12)
        let plain = BenchProxy.forwarded(head("GET /v1/models HTTP/1.1\r\nAuthorization: Bearer shellstar-bench-abc"), host: "::1", port: 11434, key: "", length: nil)
        check(forwarded == "POST /v1/messages?beta=true HTTP/1.1\r\nHost: 127.0.0.1:8000\r\nanthropic-version: 2023-06-01\r\nx-api-key: sk-engine\r\n"
                         + "Accept-Encoding: identity\r\nContent-Length: 12\r\nConnection: close\r\n\r\n"
              && plain == "GET /v1/models HTTP/1.1\r\nHost: [::1]:11434\r\nAccept-Encoding: identity\r\nConnection: close\r\n\r\n",
              "The engine gets its own key in place of the token, the way the harness sent its own, and none when it asks for none; "
              + "the fields of the hop go, and the body is framed anew")

        // The three ways of asking, as llama-server answered them in the macOS 26 VM.
        let fixtures = ["chat": "/v1/chat/completions", "messages": "/v1/messages", "responses": "/v1/responses"]
        var recorded: [String: [UInt8]] = [:]
        for name in fixtures.keys { recorded[name] = Array(try Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/sse-\(name).txt"))) }
        func metered(_ name: String, pieces: Int) -> BenchProxy.Meter {
            let bytes = recorded[name]!
            var meter = BenchProxy.Meter(path: fixtures[name]!, head: head("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream"))
            var index = 0
            while index < bytes.count {
                let end = min(bytes.count, index + pieces)
                _ = meter.feed(bytes[index ..< end])
                index = end
            }
            meter.finish()
            return meter
        }
        let sizes = [1, 7, 4096].map { size in fixtures.keys.sorted().map { metered($0, pieces: size) } }
        let figures = sizes.map { $0.map { [$0.prompt, $0.cached, $0.completion] } }
        check(figures.allSatisfy { $0 == [[17, 0, 10], [17, 16, 10], [17, 16, 10]] } && sizes[1].allSatisfy { $0.model == "qwen3-1.7b" && $0.events },
              "Usage is read from each way's last events, however the bytes come: chat completions' usage, Anthropic's message_start and "
              + "message_delta with the cache, and Responses' response.completed")
        var tokenAt: [String: Int] = [:]
        for name in fixtures.keys {
            var meter = BenchProxy.Meter(path: fixtures[name]!, head: head("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream"))
            let events = String(decoding: recorded[name]!, as: UTF8.self).components(separatedBy: "\n\n")
            tokenAt[name] = events.firstIndex { meter.feed(Array(($0 + "\n\n").utf8)[...]) }
        }
        func ended(_ path: String, _ events: [String]) -> Bool {
            var meter = BenchProxy.Meter(path: path, head: head("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream"))
            for event in events { _ = meter.feed(Array(("data: " + event + "\n\n").utf8)[...]) }
            meter.finish()
            return meter.broken
        }
        let word = #"{"choices":[{"delta":{"content":"a"}}]}"#
        check(ended("/v1/chat/completions", [word, #"{"error":{"message":"unreadable","type":"server_error"}}"#])
              && ended("/v1/messages", [#"{"type":"error","error":{"type":"api_error","message":"x"}}"#])
              && ended("/v1/responses", [#"{"type":"response.failed","response":{"error":{"message":"x"}}}"#])
              && !ended("/v1/chat/completions", [word, #"{"choices":[],"error":null}"#]) && sizes.allSatisfy { $0.allSatisfy { !$0.broken } },
              "An error the engine sends in the middle of a reply is seen, in each of the three ways of asking")
        let reply = #"{"model":"q","usage":{"prompt_tokens":1200,"completion_tokens":40,"prompt_tokens_details":{"cached_tokens":1024}}}"#
        let quiet = head("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(reply.utf8.count)")
        var whole = BenchProxy.Meter(path: "/v1/chat/completions", head: quiet)
        _ = whole.feed(Array(reply.utf8)[...])
        whole.finish()
        var framed = BenchProxy.Meter(path: "/v1/chat/completions", head: head("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked"))
        for part in ReplayServer.events(recorded["chat"]!, framing: "chunked").dropFirst() { _ = framed.feed(part.bytes[...]) }
        framed.finish()
        check(tokenAt == ["chat": 1, "messages": 2, "responses": 4] && !whole.events && whole.prompt == 1200 && whole.cached == 1024
              && whole.completion == 40 && whole.complete && framed.complete && framed.prompt == 17 && framed.completion == 10,
              "The first token is the first event that carries text, a reply that is not streamed is read whole, and chunks are undone")
        let records = [BenchProxy.Record(started: Date(), method: "POST", path: "/v1/messages", status: 200, stream: true, firstByte: 0.1,
                                         firstToken: 2, seconds: 5, prompt: 1000, cached: 800, completion: 50),
                       BenchProxy.Record(started: Date(), method: "POST", path: "/v1/chat/completions", status: 200, seconds: 3, prompt: 200, completion: 20),
                       BenchProxy.Record(started: Date(), method: "POST", path: "/v1/messages/count_tokens", status: 200, seconds: 1, prompt: 9),
                       BenchProxy.Record(started: Date(), method: "POST", path: "/v1/messages", status: 500, seconds: 1)]
        check(BenchProxy.usage(records) == BenchUsage(requests: 2, prompt: 1200, completion: 70, cached: 800, prefill: 5, generation: 3)
              && BenchProxy.usage([]) == BenchUsage() && BenchProxy.usage([BenchProxy.Record(started: Date(), method: "POST", path: "/v1/responses", status: 200)]) == nil,
              "The totals count the replies a model made: prefill to a stream's first token, or the whole of one that was not streamed")
        let left = BenchProxy.Record(started: Date(), method: "POST", path: "/v1/chat/completions", status: 200, stream: true, firstByte: 0.01,
                                     seconds: 600, aborted: true)
        check(BenchProxy.usage([records[0], left]) == BenchUsage(requests: 2, prompt: 1000, completion: 50, cached: 800, prefill: 602, generation: 3, unread: 600),
              "A stream the harness left before its first token counts as the model reading, the whole of it, a prompt whose length nobody said")
        // A reply cut off by the run's time limit: 540 seconds of writing whose usage never came.
        var said = records[0], broken = left
        said.chunks = 25
        (broken.firstToken, broken.chunks) = (10, 8000)
        let limited = BenchProxy.usage([said, broken]), alone = BenchProxy.usage([broken])
        check(limited == BenchUsage(requests: 2, prompt: 1000, completion: 50 + 16000, cached: 800, prefill: 12, generation: 593, streamed: 16000, unread: 10)
              && limited?.reading == 2 && limited?.worked == 16250 && alone?.completion == 8000 && alone?.streamed == 8000 && alone?.reading == 0,
              "A reply cut off before its end counts what it had sent, at as many tokens an event as the others had, apart from what replies "
              + "reported: its time never counts without its tokens")
        var halves: [String: BenchProxy.Meter] = [:]
        for name in fixtures.keys {
            var meter = BenchProxy.Meter(path: fixtures[name]!, head: head("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream"))
            let events = String(decoding: recorded[name]!, as: UTF8.self).components(separatedBy: "\n\n")
            for event in events[...(tokenAt[name]! + 2)] { _ = meter.feed(Array((event + "\n\n").utf8)[...]) }
            meter.finish()
            halves[name] = meter
        }
        check(halves.values.allSatisfy { !$0.said && $0.tokens > 0 } && sizes.allSatisfy { $0.allSatisfy { $0.said && $0.tokens > 0 } },
              "A reply that ends before its last events has not said what it wrote, whatever count Anthropic's first event names: "
              + "\(sizes[0].map(\.tokens)) events for 10 tokens")

        // Through a real proxy to an engine that streams.
        let engine = try ReplayServer()
        defer { engine.stop() }
        engine.script.withLock {
            $0["/v1/chat/completions"] = ReplayServer.events(recorded["chat"]!, framing: "chunked")
            $0["/v1/messages"] = ReplayServer.events(recorded["messages"]!, framing: "length")
            $0["/v1/responses"] = ReplayServer.events(recorded["responses"]!, framing: "close")
            $0["/v1/models"] = ReplayServer.json(200, #"{"data":[{"id":"qwen3-1.7b"}]}"#)
            $0["/health"] = ReplayServer.json(200, #"{"status":"ok"}"#)
            $0["/slow"] = ReplayServer.json(200, "{}")
            $0["/v1/completions"] = ReplayServer.events(recorded["chat"]!, framing: "chunked", pause: 1)
        }
        let proxy = try BenchProxy(host: "localhost", port: engine.port, key: "sk-engine")
        let base = "http://127.0.0.1:\(proxy.port)"
        let since = Date()
        var asked = URLRequest(url: URL(string: base + "/v1/chat/completions")!)
        asked.httpMethod = "POST"
        asked.setValue("Bearer " + proxy.token, forHTTPHeaderField: "Authorization")
        asked.httpBody = Data(#"{"model":"qwen3-1.7b","stream":true,"messages":[]}"#.utf8)
        let session = URLSession(configuration: .ephemeral)
        let clock = ContinuousClock(), began = clock.now
        let (bytes, answer) = try await session.bytes(for: asked)
        var streamed: [UInt8] = [], firstByte: Double?
        for try await byte in bytes {
            if firstByte == nil { firstByte = BenchRunner.seconds(clock.now - began) }
            streamed.append(byte)
        }
        let streamedTotal = BenchRunner.seconds(clock.now - began)
        let anthropic = rawRequest(proxy.port, post("/v1/messages", #"{"model":"qwen3-1.7b","stream":true}"#, auth: "x-api-key: " + proxy.token))
        let responses = rawRequest(proxy.port, post("/v1/responses", #"{"model":"qwen3-1.7b","stream":true}"#, auth: "Authorization: Bearer " + proxy.token))
        let seen = engine.heads.withLock { $0 }
        check((answer as? HTTPURLResponse)?.statusCode == 200 && streamed == recorded["chat"]! && (firstByte ?? 9) < streamedTotal / 2
              && streamedTotal > 0.8 && anthropic.body == recorded["messages"]! && anthropic.first < anthropic.total / 2
              && anthropic.head.contains("Content-Length: \(recorded["messages"]!.count)") && anthropic.head.contains("Connection: close")
              && responses.body == recorded["responses"]! && responses.first < responses.total / 2,
              "A reply streams through as it comes, byte for byte, chunked, with a length or to the end of the connection")
        check(seen.count == 3 && seen.allSatisfy { !$0.contains(proxy.token) && $0.contains("Host: 127.0.0.1:\(engine.port)") }
              && seen[0].contains("Authorization: Bearer sk-engine") && seen[1].contains("x-api-key: sk-engine") && !seen[1].contains("Authorization")
              && seen[2].contains("Authorization: Bearer sk-engine") && seen.allSatisfy { $0.contains("Accept-Encoding: identity") },
              "The engine never sees the run's token: the proxy sends its own key in its place")
        await proxy.settled()
        let made = proxy.records(since: since)
        check(made.map(\.path) == ["/v1/chat/completions", "/v1/messages", "/v1/responses"] && made.allSatisfy {
                  $0.status == 200 && $0.stream && $0.model == "qwen3-1.7b" && $0.prompt == 17 && $0.completion == 10 && !$0.aborted
                  && ($0.firstByte ?? 9) < ($0.firstToken ?? 0) && ($0.firstToken ?? 9) < $0.seconds
              } && made.map(\.cached) == [0, 16, 16] && proxy.usage(since: since)?.requests == 3 && proxy.usage(since: since)?.prompt == 51,
              "Each request is recorded with its path, model, status, time to its first byte and token, and the usage its reply said")

        let before = engine.heads.withLock { $0.count }
        let keyless = rawRequest(proxy.port, post("/v1/messages", "{}", auth: "X-Other: 1"))
        let wrong = rawRequest(proxy.port, post("/v1/messages", "{}", auth: "x-api-key: sk-engine"))
        let admin = rawRequest(proxy.port, "GET /admin/api/activity HTTP/1.1\r\nAuthorization: Bearer \(proxy.token)\r\n\r\n")
        let pull = rawRequest(proxy.port, post("/api/pull", #"{"model":"x"}"#, auth: "Authorization: Bearer " + proxy.token))
        let health = rawRequest(proxy.port, "GET /health HTTP/1.1\r\n\r\n")
        let large = try BenchProxy(host: "127.0.0.1", port: engine.port, key: "", limits: .init(body: 1024))
        let huge = rawRequest(large.port, post("/v1/messages", String(repeating: "x", count: 2000), auth: "x-api-key: " + large.token))
        let reached = engine.heads.withLock { Array($0[before...]) }
        let statuses = [keyless, wrong, admin, pull, huge, health].map { String($0.head.prefix(12)) }
        let refused = statuses == ["HTTP/1.1 401", "HTTP/1.1 401", "HTTP/1.1 403", "HTTP/1.1 403", "HTTP/1.1 413", "HTTP/1.1 200"]
            && String(decoding: keyless.body, as: UTF8.self).contains(#""type":"authentication_error""#)
            && reached.count == 1 && reached[0].hasPrefix("GET /health") && !reached[0].contains("Authorization")
            && proxy.records.suffix(5).map(\.status) == [401, 401, 403, 403, 200]
        check(refused, "Refused requests never reach the engine: without the token, admin routes, a pull, a body past the limit"
              + (refused ? "" : ": \(statuses) \(reached) \(proxy.records.suffix(5).map(\.status))"))

        // A harness that goes away stops the engine's work.
        let gone = Mutex<Double?>(nil)
        if let fd = Wire.connect("127.0.0.1", proxy.port, patience: 5) {
            _ = Wire.send(fd, Array(post("/v1/completions", #"{"model":"m","stream":true}"#, auth: "Authorization: Bearer " + proxy.token).utf8), within: 5)
            _ = Wire.receive(fd, patience: 5)
            let left = clock.now
            close(fd)
            for _ in 0 ..< 60 where engine.gone.withLock({ !$0.contains("/v1/completions") }) { try await Task.sleep(for: .milliseconds(50)) }
            if engine.gone.withLock({ $0.contains("/v1/completions") }) { gone.withLock { $0 = BenchRunner.seconds(clock.now - left) } }
        }
        await proxy.settled()
        let cut = proxy.records.last
        check((gone.withLock { $0 } ?? 9) < 2.5 && cut?.path == "/v1/completions" && cut?.aborted == true,
              "When the harness goes away, the proxy closes the engine's request at once, and says so")
        // A harness that goes away before the engine has begun its reply, as an engine with one slot holds a second
        // request: the harness's doing, not the engine's.
        engine.script.withLock { $0["/v1/messages/count_tokens"] = [ReplayServer.Part(pause: 3, bytes: Array("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}".utf8))] }
        if let fd = Wire.connect("127.0.0.1", proxy.port, patience: 5) {
            _ = Wire.send(fd, Array(post("/v1/messages/count_tokens", #"{"model":"m"}"#, auth: "x-api-key: " + proxy.token).utf8), within: 5)
            try await Task.sleep(for: .milliseconds(500))
            close(fd)
        }
        for _ in 0 ..< 60 where proxy.records.last?.path != "/v1/messages/count_tokens" { try await Task.sleep(for: .milliseconds(50)) }
        let early = proxy.records.last
        check(early?.path == "/v1/messages/count_tokens" && early?.status == 499 && early?.aborted == true
              && early?.refused == "The harness went away before the engine answered.",
              "A harness that goes away before the engine's reply is written down as 499, not as the engine's fault")
        let nowhere = try ReplayServer()
        let deadPort = nowhere.port
        nowhere.stop()
        try await Task.sleep(for: .milliseconds(400))
        let orphan = try BenchProxy(host: "127.0.0.1", port: deadPort, key: "")
        let down = rawRequest(orphan.port, post("/v1/messages", "{}", auth: "x-api-key: " + orphan.token))
        var lost = BenchTrace(harness: "claude")
        lost.events = 4
        lost.failed = true
        lost.error = "API Error: 502 Bad Gateway"
        lost.errorStatus = 502
        check(down.head.hasPrefix("HTTP/1.1 502") && String(decoding: down.body, as: UTF8.self).contains("connection refused")
              && BenchRunner.outcome(trace: lost, ending: BenchProcess.Ending(status: 1), verdict: BenchVerdict(), errors: "").0 == .infra
              && (try? BenchProxy(host: "192.168.1.20", port: 8080, key: "")) == nil,
              "An engine that is not there is a 502 that says so, a setup problem; the proxy reaches nothing but this Mac")

        // The benchmark's engine runs behind its proxy, and the sandbox lets a run reach the proxy alone.
        let ollama = BenchEngine.make(OllamaEngine(base: URL(string: "http://127.0.0.1:\(engine.port)")!, helper: "/opt/Shellstar", folder: root))
        let endpoint = BenchEngine.make(EndpointEngine(settings: EndpointSettings(url: "http://localhost:\(engine.port)"), key: "sk-endpoint",
                                                       helper: "/opt/Shellstar", live: EndpointLive()))
        let direct = BenchEngine.make(OllamaEngine(base: URL(string: "http://127.0.0.1:\(engine.port)")!, helper: "/opt/Shellstar", folder: root), direct: true)
        let settings = { @Sendable () -> LocalSettings? in
            var found = LocalSettings()
            found.port = engine.port
            found.token = "sk-omlx"
            return found
        }
        let omlx = BenchEngine.omlx(cli: "/opt/omlx-cli", settings: settings, history: URL(fileURLWithPath: "/nonexistent"))
        let wrapped = try XCTUnwrapLike(ollama.proxy), behind = try XCTUnwrapLike(endpoint.proxy), fronted = try XCTUnwrapLike(omlx.proxy)
        check(ollama.port == wrapped.port && wrapped.upstreamPort == engine.port && ollama.port != engine.port && ollama.usage(Date()) == BenchUsage()
              && ollama.outside("pi").environment == [Recipe.keyVariable: wrapped.token, BenchEngine.proxyVariable: "http://127.0.0.1:\(wrapped.port)"]
              && endpoint.outside("claude").environment[Recipe.keyVariable] == behind.token && behind.upstream == "127.0.0.1"
              && ollama.launch("pi", "m") == ["/opt/Shellstar", "--run", "ollama", "launch", "pi", "--model", "m", "--"]
              && direct.proxy == nil && direct.port == engine.port && direct.usage(Date()) == nil && omlx.count != nil
              && omlx.launch("pi", "m") == ["/opt/omlx-cli", "launch", "pi", "--model", "m", "--"] && fronted.upstreamPort == engine.port
              && BenchEngine.omlx(cli: "/opt/omlx-cli", settings: settings, history: URL(fileURLWithPath: "/nonexistent"), direct: true).launch("pi", "m")
                  == ["/opt/omlx-cli", "launch", "pi", "--model", "m", "--"],
              "Each engine runs behind a proxy of its own: oMLX's launcher reads its port and token from the run's settings, the app's helper the same in the "
              + "environment, and only SHELLSTAR_BENCH_DIRECT=1 for checks reaches the engine directly")
        let cell = BenchSandbox.Cell(run: "proxied", task: "t", harness: "pi", repeat: 1, root: root.appendingPathComponent("proxied"))
        try FileManager.default.createDirectory(at: cell.work, withIntermediateDirectories: true)
        try BenchSandbox.makeFolders(cell)
        let profile = try BenchSandbox.agentProfile(cell: cell, port: ollama.port, hidden: [], root: root.appendingPathComponent("proxied"))
        check(profile.contains(#"(remote ip "localhost:\#(wrapped.port)")"#) && !profile.contains("localhost:\(engine.port)\"")
              && profile.components(separatedBy: "network-outbound").count == 2,
              "A run's profile carries the proxy's port and not the engine's")
        let outside = try StubServer()
        let tested = await answered { await BenchSandbox.selfTest(port: ollama.port, outside: ("127.0.0.1", outside.port), root: root.appendingPathComponent("proxied")) }
        let names = tested.checks.map(\.name)
        check(tested.ok && tested.checks.count == 23 && names.contains("reach the benchmark's proxy") && names.contains("reach the engine's own port")
              && names.contains("use the proxy without its key") && names.contains("reach the engine's admin routes through the proxy")
              && names.contains("pull a model through the proxy"),
              "The self-test, behind the proxy: a run reaches the proxy, not the engine's own port, and the proxy refuses it without the "
              + "token, its admin routes and a pull" + (tested.ok ? "" : ": " + tested.problem))

        // Inside a run, the app's helper asks the proxy with the run's token in place of the engine.
        let given = [BenchEngine.proxyVariable: "http://127.0.0.1:\(wrapped.port)", Recipe.keyVariable: wrapped.token]
        let helper = EngineRun.proxied(OllamaEngine(base: URL(string: "http://127.0.0.1:11434")!, helper: "/h", folder: root), environment: given) as? OllamaEngine
        let served = EngineRun.proxied(EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:8080", preset: .llama, wires: ["chat"]),
                                                      key: "sk-endpoint", helper: "/h", live: EndpointLive()), environment: given) as? EndpointEngine
        let plan = helper.map { EngineRun.plan(EngineRun.Launch(tool: "claude", model: "m"), on: $0, context: 65536, folder: root, environment: [:]) }
        var claude: EngineRun.Plan?
        if case .success(let made) = plan { claude = made }
        check(helper?.base.port == wrapped.port && helper?.target?.key == wrapped.token && helper?.proxied == true
              && served?.settings.url == "http://127.0.0.1:\(wrapped.port)" && served?.key == wrapped.token && served?.settings.preset == .llama
              && EngineRun.proxied(OllamaEngine(base: URL(string: "http://127.0.0.1:11434")!, helper: "/h", folder: root), environment: [:]) == nil
              && EngineRun.proxied(OllamaEngine(base: URL(string: "http://127.0.0.1:11434")!, helper: "/h", folder: root),
                                   environment: [BenchEngine.proxyVariable: "http://192.168.1.2:9"]) == nil
              && claude?.program == "claude" && claude?.environment["ANTHROPIC_BASE_URL"] == "http://127.0.0.1:\(wrapped.port)"
              && claude?.environment["ANTHROPIC_AUTH_TOKEN"] == wrapped.token,
              "In a run the helper reaches the proxy with the run's token, and Claude Code on Ollama starts by the app's recipe: "
              + "Ollama's own launcher would send it a fixed key")
        orphan.stop()
        large.stop()
    }

    /// The value, or an error that fails the checks.
    static func XCTUnwrapLike<T>(_ value: T?) throws -> T {
        guard let value else { throw CocoaError(.featureUnsupported) }
        return value
    }
}

// MARK: A live benchmark, for the macOS 26 VM

extension Tests {
    /// `SHELLSTAR_TEST_ONLY=bench-live`: a real benchmark on a real engine, headless, for the VM where harnesses run.
    /// Never on a Mac with the person's engines: it starts harnesses. BENCH_LIVE_ENGINE is endpoint, ollama or omlx;
    /// BENCH_LIVE_MODE is run (the default), probe (the self-test and refusals through the proxy) or latency (the
    /// proxy's added time, against the engine directly). SHELLSTAR_BENCH_DIRECT=1 runs without the proxy.
    static func benchLive() async throws {
        let given = ProcessInfo.processInfo.environment
        func say(_ line: String) { print(line); fflush(stdout) }
        guard let out = given["BENCH_LIVE_OUT"], out.hasPrefix("/") else { return say("BENCH_LIVE_OUT is not set") }
        let folder = URL(fileURLWithPath: out)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = given["BENCH_LIVE_MODEL"] ?? "qwen3-1.7b", url = given["BENCH_LIVE_URL"] ?? "http://127.0.0.1:18080"
        let key = given["BENCH_LIVE_KEY_FILE"].flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let direct = given["SHELLSTAR_BENCH_DIRECT"] == "1"
        // The checks' own stand-ins are not wanted here: the VM's oMLX stand-in and its settings are named outright.
        var omlxSettings: LocalSettings?
        if let path = given["BENCH_LIVE_OMLX_SETTINGS"], let data = FileManager.default.contents(atPath: path),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var found = LocalSettings()
            found.port = (json["server"] as? [String: Any])?["port"] as? Int ?? 8000
            found.token = (json["auth"] as? [String: Any])?["api_key"] as? String ?? ""
            omlxSettings = found
        }
        let engine: BenchEngine
        switch given["BENCH_LIVE_ENGINE"] ?? "endpoint" {
        case "omlx":
            let found = omlxSettings
            engine = BenchEngine.omlx(cli: given["BENCH_LIVE_OMLX_CLI"] ?? "/nowhere", settings: { found },
                                      history: URL(fileURLWithPath: given["BENCH_LIVE_OMLX_USAGE"] ?? "/nonexistent"), direct: direct)
        case "ollama":
            engine = BenchEngine.make(OllamaEngine(base: URL(string: url)!, helper: Engines.helper, folder: Store().dir), direct: direct)
        default:
            let endpoint = await EndpointEngine(settings: EndpointSettings(url: url), key: key, helper: Engines.helper, live: EndpointLive()).examined()
            say("endpoint: preset \(endpoint.settings.preset.rawValue), wires \(endpoint.settings.wires)")
            engine = BenchEngine.make(endpoint, direct: direct)
        }
        say("engine: \(engine.name), port \(engine.port.map(String.init) ?? "none"), proxy \(engine.proxy.map { "on 127.0.0.1:\($0.port) to \($0.upstream):\($0.upstreamPort)" } ?? "off")")

        switch given["BENCH_LIVE_MODE"] ?? "run" {
        case "probe":
            let test = await BenchSandbox.selfTest(port: engine.port, outside: ("1.1.1.1", 443), root: folder.appendingPathComponent("runs"))
            for check in test.checks { say("self-test: \(check.ok ? "ok  " : "FAIL") \(check.expected ? "can" : "can't") \(check.name)") }
            if let error = test.error { say("self-test error: \(error)") }
            guard let proxy = engine.proxy else { return }
            let base = "http://127.0.0.1:\(proxy.port)"
            let session = URLSession(configuration: .ephemeral)
            for (method, path, token) in [("GET", "/v1/models", ""), ("GET", "/v1/models", "sk-wrong"), ("GET", "/v1/models", proxy.token),
                                          ("GET", "/admin/api/activity", proxy.token), ("POST", "/api/pull", proxy.token),
                                          ("DELETE", "/api/delete", proxy.token), ("POST", "/models/load", proxy.token),
                                          ("GET", "/slots", proxy.token), ("GET", "/health", "")] {
                var request = URLRequest(url: URL(string: base + path)!)
                request.httpMethod = method
                if !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
                if method != "GET" { request.httpBody = Data(#"{"model":"x"}"#.utf8) }
                let status = ((try? await session.data(for: request))?.1 as? HTTPURLResponse)?.statusCode ?? 0
                say("refusal: \(method) \(path) \(token.isEmpty ? "without a key" : token == proxy.token ? "with the token" : "with another key") -> \(status)")
            }
        case "latency":
            guard let proxy = engine.proxy else { return say("latency needs the proxy") }
            let session = URLSession(configuration: .ephemeral)
            let rounds = Int(given["BENCH_LIVE_ROUNDS"] ?? "") ?? 20
            func measure(_ base: String, _ token: String, stream: Bool) async -> (first: Double, total: Double) {
                var request = URLRequest(url: URL(string: base + "/v1/chat/completions")!)
                request.httpMethod = "POST"
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = Data(#"{"model":"\#(model)","stream":\#(stream),"max_tokens":4,"messages":[{"role":"user","content":"/no_think Say OK."}]}"#.utf8)
                let clock = ContinuousClock(), began = clock.now
                var first: Double?
                guard let (bytes, _) = try? await session.bytes(for: request) else { return (-1, -1) }
                do { for try await _ in bytes where first == nil { first = BenchRunner.seconds(clock.now - began) } } catch {}
                return (first ?? -1, BenchRunner.seconds(clock.now - began))
            }
            for stream in [true, false] {
                var directs: [(Double, Double)] = [], proxied: [(Double, Double)] = []
                _ = await measure(url, key, stream: stream)
                for _ in 0 ..< rounds {
                    directs.append(await measure(url, key, stream: stream))
                    proxied.append(await measure("http://127.0.0.1:\(proxy.port)", proxy.token, stream: stream))
                }
                func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
                let line = { (name: String, values: [(Double, Double)]) in
                    String(format: "%@ first byte median %.1f ms, whole median %.1f ms", name, median(values.map(\.0)) * 1000, median(values.map(\.1)) * 1000)
                }
                say("latency \(stream ? "streamed" : "whole") x\(rounds): " + line("direct", directs) + "; " + line("proxied", proxied)
                    + String(format: "; added %.2f ms to the first byte", (median(proxied.map(\.0)) - median(directs.map(\.0))) * 1000))
            }
        case "oracle":
            // Every task of the suites named, solved by its reference solution through the app's sandboxes: each must
            // pass, with no regression, and end on green tests.
            guard let suites = given["BENCH_LIVE_SUITES"] else { return say("BENCH_LIVE_SUITES is not set") }
            var runner = BenchRunner(engine: engine)
            runner.root = folder.appendingPathComponent("runs")
            runner.hidden = [URL(fileURLWithPath: suites)]
            runner.keeping = .week
            var values = given
            for name in ["SHELLSTAR_CLAUDE_MANAGED_SETTINGS", "SHELLSTAR_UPDATE_FEED", "GIT_AUTHOR_NAME", "CLAUDE_CONFIG_DIR"] { values[name] = nil }
            runner.environment = values
            let tiers = Set((given["BENCH_LIVE_TIERS"] ?? "quick,standard").split(separator: ",").map(String.init))
            var failed = 0, total = 0
            for name in (given["BENCH_LIVE_SUITE"] ?? "work").split(separator: ",").map(String.init) {
                let suite = try BenchSuite.load(URL(fileURLWithPath: suites).appendingPathComponent(name))
                let toolchains = await BenchToolchains.look(shell: runner.shell, environment: values)
                for task in suite.tasks where tiers.contains(task.tier?.rawValue ?? "standard") {
                    total += 1
                    if let why = toolchains.reason(for: task) {
                        failed += 1
                        say("oracle \(name)/\(task.id): SKIPPED \(why)")
                        continue
                    }
                    let run = await runner.run(BenchRunner.Cell(run: "oracle-" + BenchResult.identifier(), task: task, harness: .oracle,
                                                                model: "oracle", window: nil))
                    let ok = run.outcome == .passed && (run.regression ?? 0) == 0 && run.testUse?.endedGreen != false
                    if !ok { failed += 1 }
                    say("oracle \(name)/\(task.id) [\(task.tier?.rawValue ?? "-")]: \(ok ? "ok" : "FAIL") \(run.outcome) tests \(run.verdict.tests.map(String.init) ?? "-")/"
                        + "\(run.verdict.total.map(String.init) ?? "-") groups \((run.verdict.groups ?? []).map { "\($0.name) \($0.tests)/\($0.total)" }) "
                        + "regression \(run.regression.map(String.init) ?? "-") test runs \(run.testUse.map { "\($0.runs) green \($0.endedGreen.map(String.init) ?? "-")" } ?? "-") "
                        + "scope \(run.scope.map { "hit \($0.hit.count) missed \($0.missed.count) outside \($0.outside)" } ?? "-") elided \(run.elided ?? 0) "
                        + String(format: "%.1f s", run.wall) + (run.error.map { " | " + $0 } ?? ""))
                }
            }
            say("oracle: \(total - failed)/\(total) passed")
        default:
            guard let suites = given["BENCH_LIVE_SUITES"] else { return say("BENCH_LIVE_SUITES is not set") }
            var suite = try BenchSuite.load(URL(fileURLWithPath: suites).appendingPathComponent(given["BENCH_LIVE_SUITE"] ?? "core"))
            let tasks = (given["BENCH_LIVE_TASKS"] ?? "sh-pipeline").split(separator: ",").map(String.init)
            suite.tasks = tasks.compactMap { id in suite.tasks.first { $0.id == id } }
            let harnesses = (given["BENCH_LIVE_HARNESSES"] ?? "claude,opencode,pi").split(separator: ",").compactMap { BenchHarness.named(String($0)) }
            var runner = BenchRunner(engine: engine)
            runner.root = folder.appendingPathComponent("runs")
            runner.hidden = [URL(fileURLWithPath: suites)]
            runner.keeping = .week
            var values = given
            if let path = given["BENCH_LIVE_OMLX_SETTINGS"] { values["SHELLSTAR_OMLX_SETTINGS"] = path }
            for name in ["SHELLSTAR_CLAUDE_MANAGED_SETTINGS", "SHELLSTAR_UPDATE_FEED", "GIT_AUTHOR_NAME", "CLAUDE_CONFIG_DIR"] { values[name] = nil }
            runner.environment = values
            let coordinator = BenchCoordinator(runner: runner, archive: BenchArchive(folder: folder.appendingPathComponent("results")))
            coordinator.idlePatience = .seconds(30)
            let window = Int(given["BENCH_LIVE_WINDOW"] ?? "") ?? 49152
            var plan = BenchPlan(suite: suite, harnesses: harnesses, model: model, window: window, repeats: 1,
                                 patience: Double(given["BENCH_LIVE_PATIENCE"] ?? "") ?? 1, unloadOthers: false)
            // BENCH_LIVE_PATIENCE=speed: by the model's speed, which nothing knows yet.
            if given["BENCH_LIVE_PATIENCE"] == "speed" { plan.fit(speeds: [:], history: []) }
            say("plan: \(suite.tasks.map(\.id)) x \(harnesses.map(\.id)) on \(model), patience \(plan.patience)")
            coordinator.start(plan)
            await coordinator.settle()
            guard let result = coordinator.result else { return say("no result: \(coordinator.phase)") }
            say("result: \(result.id) \(result.state) \(result.problem ?? "") missing \(result.setup.missing)")
            say("fit: \(result.patienceWords), slowness \(result.settings.slowness.map { String(format: "%.2f", $0) } ?? "-"), "
                + "tool check \(result.setup.toolCheck ?? "-"), unasked \(result.setup.effort ?? "-"), left out \(BenchAdvisor.leftOut(result).map(\.text))")
            for harness in result.harnesses {
                let cold = harness.coldStart
                say("warm-up \(harness.id): ok \(cold?.ok ?? false) \(String(format: "%.0f", cold?.seconds ?? 0)) s, first prompt "
                    + "\(cold?.promptTokens.map(String.init) ?? "-"), requests \(cold?.requests.map(String.init) ?? "-") \(cold?.error ?? "")")
            }
            for run in result.runs {
                let server = run.server
                say("run \(run.task)/\(run.harness): \(run.outcome) \(String(format: "%.0f", run.wall)) s, tests \(run.verdict.tests.map(String.init) ?? "-")/\(run.verdict.total.map(String.init) ?? "-"), "
                    + "server \(server.map { "\($0.requests) req, prompt \($0.prompt), cached \($0.cached), completion \($0.completion), prefill \(String(format: "%.1f", $0.prefill)) s, generation \(String(format: "%.1f", $0.generation)) s" } ?? "none"), "
                    + "harness said \(run.reported.calls.map(String.init) ?? "-") calls, prompt \(run.reported.prompt.map(String.init) ?? "-"), "
                    + "output \(run.reported.output.map(String.init) ?? "-"), steps \(run.steps.count), tool calls \(run.tools.calls) "
                    + "(errors \(run.tools.errors), invalid \(run.tools.invalid)), turns \(run.turns.map(String.init) ?? "-"), stop \(run.stop ?? "-"), "
                    + "limit \(run.limit ?? "-"), contended \(run.contended) \(run.error.map { "| " + $0 } ?? "")")
            }
            if let proxy = engine.proxy {
                var tally: [String: Int] = [:]
                for record in proxy.records { tally["\(record.method) \(record.path) \(record.status)\(record.aborted ? " aborted" : "")", default: 0] += 1 }
                for (line, count) in tally.sorted(by: { $0.key < $1.key }) { say("proxy: \(count) x \(line)") }
            }
        }
    }
}

// MARK: What a result can bear out

extension Tests {
    /// The test for "took 2.0× as long", tried on made-up harnesses that are all alike, which must get the line at most
    /// one time in twenty, and on ones that are not.
    private static func benchEvidence() {
        var chance = BenchStats.Chance(state: 22)
        func normal() -> Double {
            (-2 * log(Double.random(in: 1e-12 ..< 1, using: &chance))).squareRoot() * cos(2 * .pi * Double.random(in: 0 ..< 1, using: &chance))
        }
        /// How often the line is said of made-up results: `share` of the runs solve their task, and a run's time varies as
        /// the saved results' do, by a factor of about 1.35 either way. The first harness takes `slower` times as long.
        func said(_ harnesses: Int, tasks: Int, share: Double, slower: Double = 1, of results: Int = 600) -> Double {
            var count = 0
            for _ in 0 ..< results {
                let lengths = (0 ..< tasks).map { _ in exp(5 + 0.6 * normal()) }
                let wall = (0 ..< harnesses).map { index in lengths.map { $0 * (index == 0 ? slower : 1) * exp(0.3 * normal()) } }
                let solved = (0 ..< harnesses).map { _ in lengths.map { _ in Double.random(in: 0 ..< 1, using: &chance) < share ? 1.0 : 0 } }
                if let gap = BenchStats.timeGap(wall: wall, solved: solved), gap.p < 0.05 { count += 1 }
            }
            return Double(count) / Double(results)
        }
        let alike = [said(2, tasks: 4, share: 0.99), said(2, tasks: 4, share: 0.5), said(2, tasks: 11, share: 0.99), said(2, tasks: 11, share: 0.5),
                     said(4, tasks: 4, share: 0.99, of: 200), said(4, tasks: 11, share: 0.5, of: 200)]
        // One in twenty, and what 600 or 200 results can stray from it by chance.
        check(alike[0] == 0 && alike[1] == 0 && alike[2] <= 0.08 && alike[3] <= 0.08 && alike[4] <= 0.1 && alike[5] <= 0.1,
              "Harnesses that are alike get \"took longer\" at most one time in twenty, two of them on Quick never: \(alike.map { ($0 * 1000).rounded() / 10 }) %")
        let real = [said(2, tasks: 11, share: 0.99, slower: 2, of: 200), said(4, tasks: 4, share: 0.99, slower: 3, of: 100)]
        check(real[0] > 0.85 && real[1] > 0.5, "One that takes twice as long on every task of Standard is told: \(real)")
        let plain = BenchStats.timeGap(wall: [[2, 2, 2, 2, 2, 2], [1, 1, 1, 1, 1, 1]], solved: [[1, 1, 1, 1, 1, 1], [1, 1, 1, 1, 1, 1]])
        check(plain?.slowest == 0 && plain?.quickest == 1 && plain?.ratio == 2 && plain?.p == 1.0 / 32
              && BenchStats.timeGap(wall: [[1], [2]], solved: [[0], [1]]) == nil && BenchStats.timeGap(wall: [[1]], solved: [[1]]) == nil,
              "Six tasks that all took one harness longer come by chance one time in 32")
        var result = benchSample()
        let gap = BenchStats.timeGap(result)
        result.runs = result.runs.filter { $0.harness == result.harnesses[0].id }
        check((gap.map { $0.ratio >= 1 && $0.p > 0 && $0.p <= 1 && $0.tasks > 0 } ?? true) && BenchStats.timeGap(result) == nil,
              "The gap is over the tasks every harness ran, and one harness alone has none")
        let gaps = [(6, 1), (6, 3), (11, 3), (20, 3), (20, 5)].map { BenchStats.tellableGap(tasks: $0.0, repeats: $0.1).map { Int(($0 * 20).rounded()) * 5 } }
        check(gaps == [nil, 90, 45, 30, 25] && BenchStats.tellableGap(tasks: 4, repeats: 5) == nil && BenchStats.tellableGap(tasks: 17, repeats: 3) != nil,
              "The smallest gap in success a plan tells four times in five, by the test it is told with: \(gaps.map { $0.map(String.init) ?? "none" })")
    }
}

extension Tests {
    /// What a run's harness would fetch is brought along, and a tool that fails every time is named.
    private static func benchDeadTools(_ root: URL) throws {
        let manager = FileManager.default, caches = root.appendingPathComponent("their-caches"), bin = caches.appendingPathComponent("opencode/bin")
        let cell = BenchSandbox.Cell(folder: root.appendingPathComponent("brought")), brought = cell.home.appendingPathComponent("cache/opencode/bin/rg")
        func program(_ path: String, _ words: String) throws {
            let url = bin.appendingPathComponent(path)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(words.utf8).write(to: url)
            try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        func has() -> String? { try? String(contentsOf: brought, encoding: .utf8) }
        try BenchSandbox.makeFolders(cell)
        let none = BenchSandbox.bring("opencode", to: cell, caches: caches), nothing = has()
        try program("ripgrep/9.0.0-a/rg", "nine")
        try program("ripgrep/16.0.0-b/rg", "sixteen")
        let deeper = BenchSandbox.bring("opencode", to: cell, caches: caches), newest = has()
        try program("rg", "own")
        let plain = BenchSandbox.bring("opencode", to: cell, caches: caches), own = has()
        check(!none && nothing == nil && deeper && newest == "sixteen" && plain && own == "own" && manager.isExecutableFile(atPath: brought.path)
              && BenchSandbox.bring("pi", to: cell, caches: caches),
              "OpenCode's ripgrep comes from the person's own cache, where either of its versions keeps it, the newest; nothing is fetched")

        var parser = BenchParser(harness: "opencode")
        func tool(_ name: String, _ id: String, error: String? = nil) {
            let state = error.map { #"{"status":"error","input":{"pattern":"x"},"error":"\#($0)"}"# } ?? #"{"status":"completed","input":{"pattern":"x"}}"#
            parser.feed(#"{"type":"tool_use","part":{"tool":"\#(name)","callID":"\#(id)","state":\#(state)}}"#[...], at: 1)
        }
        tool("grep", "1", error: "ripgrep execution failed")
        tool("read", "2")
        tool("read", "3", error: "File not found: /x")
        tool("edit", "4", error: "Could not find oldString in the file")
        tool("ls", "5", error: "Tool ls not found")
        tool("find", "6", error: "spawn fd ENOENT: no such file or directory")
        tool("read", "7", error: "EIO: i/o error, read")
        let each = parser.finished().tools.each
        check(each?["grep"] == .init(calls: 1, failed: 1, error: "ripgrep execution failed") && each?["read"] == .init(calls: 3, failed: 1, error: "EIO: i/o error, read")
              && each?["edit"] == .init(calls: 1, failed: 0) && each?["ls"] == .init(calls: 1, failed: 0) && each?["find"]?.failed == 1,
              "Each tool's calls and failures are counted; an edit whose text was not there, a file or a tool that there isn't is the model's")

        var result = benchSample()
        for index in result.runs.indices {
            result.runs[index].steps = []
            let open = result.runs[index].harness == "opencode"
            result.runs[index].tools.each = ["grep": .init(calls: 2, failed: open ? 2 : 0, error: open ? "ripgrep execution failed" : nil),
                                             "webfetch": .init(calls: 2, failed: 2), "read": .init(calls: 3, failed: 1)]
        }
        let runs = result.runs(of: "opencode").count
        let dead = BenchStats.deadTools(result)
        // As the owner's results before this have it: steps alone.
        var older = result
        for index in older.runs.indices {
            older.runs[index].tools.each = nil
            let open = older.runs[index].harness == "opencode"
            older.runs[index].steps = [BenchStep(kind: .searched, text: "Searched x", result: open ? "ripgrep execution failed" : "", failed: open),
                                       BenchStep(kind: .ran, text: "Ran `ls`", result: "exit 1", failed: true)]
        }
        var mixed = older
        mixed.runs[mixed.runs.firstIndex { $0.harness == "opencode" }!].steps[0].failed = false
        check(dead == [.init(harness: "opencode", tool: "grep", calls: runs * 2, error: "ripgrep execution failed")]
              && BenchStats.deadTools(older) == [.init(harness: "opencode", tool: "search", calls: runs, error: "ripgrep execution failed")]
              && BenchStats.deadTools(mixed).isEmpty,
              "A tool that failed every time in all of a harness's runs is named, in older results the search; tools for the web are not")
    }
}
