import AppKit
import SwiftUI

/// The checks of what one sees of a benchmark's runs: what is kept of each beside its result, why one failed, and the table
/// of tasks. Everything is made up or in throwaway folders. SHELLSTAR_TEST_ONLY=benchsee runs these alone.
extension Tests {
    static func benchSee(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("bench-see")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        benchNoteLimits()
        benchPlainCommands(root)
        try benchLastWords()
        benchCutOff()
        try benchNoteFiles(root)
        benchNameless()
        try benchWhy()
        try benchOldResults()
        try benchNeverRan()
        benchChoiceInk()
        benchTable()
        benchLayout()
        benchBestLine()
    }

    private static func benchNoteLimits() {
        let long = (1 ... 9000).map { "+line \($0) č" }.joined(separator: "\n") + "\n"
        let notes = BenchNotes(change: long, output: long, words: "Done.", thinking: false)
        check(notes.change!.utf8.count <= BenchNotes.mostChange && notes.change!.utf8.count > BenchNotes.mostChange - 40 && notes.change!.hasSuffix("č\n")
              && long.hasPrefix(notes.change!) && notes.changeBytes == long.utf8.count,
              "A long change is kept up to 64 KB, to a line's end, with how long the whole is")
        check(notes.output!.utf8.count <= BenchNotes.mostOutput && notes.output!.hasPrefix("+line ") && long.hasSuffix(notes.output!),
              "Of the tests' output the last 8 KB are kept, from a line's start")
        // One line without an end, of characters of several bytes: cut between two of them.
        let wide = String(repeating: "č😀", count: 20_000), cut = BenchNotes(change: wide, output: wide)
        check(wide.hasPrefix(cut.change!) && wide.hasSuffix(cut.output!) && !cut.change!.contains("\u{FFFD}") && !cut.output!.contains("\u{FFFD}")
              && cut.output!.utf8.count > BenchNotes.mostOutput - 8,
              "A text without lines is cut between two characters")
        let short = BenchNotes(change: "", output: "FAIL\n")
        check(short.change == "" && short.changeBytes == nil && short.output == "FAIL\n" && short.words == nil && short.thinking == nil,
              "A run that changed nothing says so, and what is short is whole")
        var verdict = BenchVerdict()
        let log = "FF.\nAssertionError: 1 != 2\n\n--- verdict ---\nTEST target failed a\n"
        let whole = BenchNotes.output(log, verdict: verdict)
        verdict.results = [.init(group: "target", status: .failed, id: "a")]
        check(whole == log && BenchNotes.output(log, verdict: verdict) == "FF.\nAssertionError: 1 != 2\n",
              "The verdict at the log's end is left out where the result has it test by test")
    }

    private static func benchPlainCommands(_ root: URL) {
        let run = "/Users/tester/Library/Caches/Shellstar/Benchmark/2026-12-17T08-07-02Z-7101/ts-ledger-webhook-delivery/pi-r1", work = run + "/work"
        func plain(_ command: String) -> String { BenchParser.line(BenchParser.plain(command, in: work), 80) }
        let forms = [
            ("cd \(work) && npm test", "npm test"),
            ("cd \"\(work)\" && python3 -m unittest 2>&1 | tail -5", "python3 -m unittest 2>&1 | tail -5"),
            ("cd \(work); ls", "ls"),
            ("cd \(work)\nnpm test", "npm test"),
            ("cd \(work)/ && cd \(work) && git status", "git status"),
            ("cd \(work)/src && ls", "cd src && ls"),
            ("/bin/zsh -lc 'cd \(work) && time npm test'", "time npm test"),
            ("/bin/zsh -lc \"cd \(work) && grep -n \\\"a b\\\" src\"", "grep -n \"a b\" src"),
            ("/bin/zsh -lc 'npm test'", "npm test"),
            ("git -C \(work) diff --stat", "git -C . diff --stat"),
            ("sed -n 1,20p \(work)/src/webhooks/retry.ts", "sed -n 1,20p src/webhooks/retry.ts"),
            ("cat > \(run)/tmp/check.ts <<'EOF'", "cat > ../tmp/check.ts <<'EOF'"),
            ("npm test", "npm test"),
            ("ls \(work)-old", "ls ../work-old"),
        ]
        for (command, wanted) in forms { check(plain(command) == wanted, "A step says the command, not the run's folder: \(wanted)" + (plain(command) == wanted ? "" : " and not " + plain(command))) }
        // The whole way, as each harness's stream has it, and the visible tests are still known by the whole command.
        var pi = BenchParser(harness: "pi", tests: ["npm test"], folder: work), codex = BenchParser(harness: "codex", tests: ["npm test"], folder: work)
        pi.feed(#"{"type":"tool_execution_start","toolCallId":"1","toolName":"bash","args":{"command":"cd \#(work) && npm test"}}"#)
        codex.feed(#"{"type":"item.started","item":{"id":"1","type":"command_execution","command":"/bin/zsh -lc 'cd \#(work) && npm test'","status":"in_progress"}}"#)
        check(pi.trace.steps.map(\.text) == ["Ran `npm test`"] && codex.trace.steps.map(\.text) == ["Ran `npm test`"]
              && pi.trace.testRuns == 1 && codex.trace.testRuns == 1,
              "Pi's and Codex's steps say the command, and a run of the visible tests still counts as one")
    }

    private static func benchLastWords() throws {
        func trace(_ name: String, _ harness: String) throws -> BenchTrace {
            var parser = BenchParser(harness: harness)
            parser.feed(try String(contentsOfFile: "Tests/BenchFixtures/\(name).jsonl", encoding: .utf8))
            return parser.finished()
        }
        for (name, harness) in [("claude-ok", "claude"), ("codex-ok", "codex"), ("opencode-ok", "opencode"), ("pi-ok", "pi"), ("omp-ok", "omp"), ("qwen-ok", "qwen"), ("vibe-ok", "vibe"), ("openclaw-ok", "openclaw")] {
            let found = try trace(name, harness)
            check(["OK.", "OK"].contains(found.words ?? "") && found.thinking == false, "\(harness): what its model said last is kept" + (found.words.map { ": " + $0 } ?? ", and isn't"))
        }
        let goose = try trace("goose-task", "goose"), copilot = try trace("copilot-task", "copilot"), refused = try trace("claude-fail", "claude")
        check((goose.words?.count ?? 0) > 20 && goose.words?.contains("</think>") == false && copilot.words?.hasPrefix("The vendored `tabletext` library") == true
              && refused.words == nil,
              "Goose's reply is put together from its parts, Copilot CLI's is its last message, and an error of the engine's is nobody's words")
        var long = BenchParser(harness: "pi")
        let thought = String(repeating: "And then the changelog. ", count: 4000) + "- Webhooks"
        long.feed(#"{"type":"message_end","message":{"role":"assistant","content":[{"type":"text","text":"I'll look."},{"type":"thinking","thinking":"\#(thought)"}],"stopReason":"length","usage":{"input":1,"output":32768}}}"#)
        check(long.trace.words?.count == BenchNotes.mostWords && long.trace.words?.hasPrefix("…") == true && long.trace.words?.hasSuffix("changelog. - Webhooks") == true
              && long.trace.thinking == true && long.trace.cutOff,
              "A thinking that was cut off is kept by its last 1,000 characters, and called one")
        var hidden = BenchParser(harness: "opencode")
        hidden.feed(#"{"type":"step_start","part":{}}"# + "\n" + #"{"type":"text","part":{"text":"Let me read the code."}}"# + "\n" + #"{"type":"step_finish","part":{"reason":"tool-calls","tokens":{"input":1}}}"#
                    + "\n" + #"{"type":"step_start","part":{}}"# + "\n" + #"{"type":"step_finish","part":{"reason":"length","tokens":{"input":1,"output":1,"reasoning":31999}}}"#)
        check(hidden.finished().words == nil, "OpenCode doesn't show the thinking it was cut off in: an earlier step's words don't stand for it")
    }

    /// The end of a run whose last reply met the limit its harness had asked for, in the shape each harness gives it.
    private static func benchCutOff() {
        func record(_ written: Int?, of most: Int?, tools: Int = 4, at second: Double = 0) -> BenchProxy.Record {
            BenchProxy.Record(started: Date(timeIntervalSince1970: second), method: "POST", path: "/v1/chat/completions", status: 200, completion: written, sampling: BenchSampling(maxTokens: most, tools: tools))
        }
        let whole = record(32_768, of: 32_768)
        check(BenchRunner.cut([record(900, of: 32_768), whole]) == 32_768 && BenchRunner.cut([whole, record(900, of: 32_768)]) == nil
              && BenchRunner.cut([whole, record(20, of: 20, tools: 0)]) == 32_768 && BenchRunner.cut([record(900, of: 32_768), record(20, of: 20, tools: 0)]) == nil
              && BenchRunner.cut([record(nil, of: 32_768)]) == nil && BenchRunner.cut([record(9000, of: nil)]) == nil && BenchRunner.cut([]) == nil,
              "A cut-off reply is the last the agent asked for, and a title's small limit is none")
        var verdict = BenchVerdict(passed: false, tests: 9, total: 22)
        verdict.problem = "9 of 22 tests passed."
        func ended(_ harness: String, _ lines: [String], status: Int32 = 0, _ requests: [BenchProxy.Record]?) -> (BenchOutcome, String?) {
            var parser = BenchParser(harness: harness)
            for line in lines { parser.feed(line[...]) }
            return BenchRunner.outcome(trace: parser.finished(), ending: .init(status: status), verdict: verdict, errors: "", requests: requests, harness: harness)
        }
        let said = "Its last reply was cut off at 32,768 tokens."
        // How each ends then: by its own word for it, as an error, with a status, or as after any other reply.
        let shapes: [(String, [String], Int32)] = [
            ("pi", [#"{"type":"message_end","message":{"role":"assistant","content":[],"stopReason":"length","usage":{"input":1}}}"#, #"{"type":"agent_end"}"#], 0),
            ("omp", [#"{"type":"message_end","message":{"role":"assistant","content":[],"stopReason":"length","usage":{"input":1}}}"#, #"{"type":"agent_end"}"#], 0),
            ("opencode", [#"{"type":"step_finish","part":{"reason":"length","tokens":{"input":1}}}"#], 0),
            ("claude", [#"{"type":"result","subtype":"success","is_error":true,"result":"API Error: the response exceeded the output token maximum"}"#], 1),
            ("qwen", [#"{"type":"result","subtype":"error_during_execution","is_error":true}"#], 1),
            ("codex", [#"{"type":"turn.failed","error":{"message":"stream ended: max_output_tokens"}}"#], 1),
            ("goose", [#"{"type":"complete","input_tokens":1}"#], 0),
            ("vibe", [#"{"type":"notice","level":"error","message":"The reply was cut off"}"#], 1),
            ("copilot", [#"{"type":"result","exitCode":1}"#], 1),
            ("openclaw", [#"{"ok":false,"status":"error","error":{"message":"length"}}"#], 1),
        ]
        check(Set(shapes.map(\.0)) == Set(BenchHarness.supported.map(\.id)), "Every harness of the benchmark is among them")
        for (harness, lines, status) in shapes {
            let cut = ended(harness, lines, status: status, [whole])
            check(cut == (.failed, said), "\(harness): a reply cut off at its limit is Failed, with how many tokens it had" + (cut == (.failed, said) ? "" : ", and not \(cut)"))
        }
        // Without the proxy's count the stream's own word is enough, and says no number it doesn't know.
        check(ended("pi", shapes[0].1, nil) == (.failed, "Its last reply was cut off at its limit.") && ended("opencode", shapes[2].1, nil) == (.failed, "Its last reply was cut off at its limit."),
              "Pi's and OpenCode's own word for it is enough")
        // What isn't cut off is what it was.
        let short = [record(900, of: 32_768)]
        check(ended("claude", shapes[3].1, status: 1, short).0 == .crashed && ended("codex", shapes[5].1, status: 1, short).0 == .crashed
              && ended("opencode", [#"{"type":"step_finish","part":{"reason":"error","tokens":{"input":1}}}"#], short).0 == .crashed,
              "A harness that ended by itself after a whole reply is still Crashed")
        var late = BenchParser(harness: "pi")
        late.feed(shapes[0].1[0][...])
        check(BenchRunner.outcome(trace: late.finished(), ending: .init(status: 0, timedOut: true), verdict: verdict, errors: "", requests: [whole], harness: "pi").0 == .timeout,
              "Out of time comes first")
        // Results from before: the stream's word, and the limit that the agent's requests asked for.
        var old = benchRun("t1", "opencode", .crashed)
        old.stop = "length"
        old.sampling = [BenchSampling(maxTokens: 512, tools: 0), BenchSampling(maxTokens: 32_000, tools: 10)]
        let known = BenchStats.cutOff(old)
        old.sampling = nil
        let unknown = BenchStats.cutOff(old)
        old.stop = "tool-calls"
        check(known == (true, 32_000) && unknown == (true, nil) && BenchStats.cutOff(old) == (false, nil), "An older result knows it too, as far as it does")
    }

    private static func benchNoteFiles(_ root: URL) throws {
        let manager = FileManager.default
        var archive = BenchArchive(folder: root.appendingPathComponent("results"))
        var result = benchSample()
        result.runs[0].nonce = "0a1b2c"
        try archive.save(result)
        let run = result.runs[0], other = result.runs[1], notes = BenchNotes(change: "--- a/x\n+++ b/x\n", output: "FAIL\n", words: "Done.", thinking: false)
        archive.keep(notes, of: run, in: result.id)
        archive.keep(BenchNotes(change: ""), of: other, in: result.id)
        let folder = archive.notes(result.id), files = try manager.contentsOfDirectory(atPath: folder.path).sorted()
        func mode(_ path: String) -> Int? { ((try? manager.attributesOfItem(atPath: path))?[.posixPermissions] as? NSNumber)?.intValue }
        check(archive.notes(of: run, in: result.id) == notes && files.count == 2 && files.contains("t1-pi-1-0a1b2c.json") && mode(folder.path) == 0o700
              && files.allSatisfy { mode(folder.appendingPathComponent($0).path) == 0o600 } && archive.count == 1 && archive.all().map(\.id) == [result.id],
              "A run's notes are a private file of their own beside its result, and no result of their own")
        var again = run
        again.nonce = "ffffff"
        var strange = run
        strange.task = "../../escape"
        archive.keep(notes, of: strange, in: result.id)
        archive.keep(notes, of: run, in: "../escape")
        let left = try manager.contentsOfDirectory(atPath: folder.path).count
        check(archive.notes(of: again, in: result.id) == nil && archive.notes(of: run, in: "2026-12-10T19-00-00Z-1c2d") == nil
              && left == 2 && !manager.fileExists(atPath: root.appendingPathComponent("escape").path),
              "A run made again has its own, one from before there were any has none, and no name leads out of the folder")
        // To the Trash together; and where there is none, both stay until the person has said so.
        let bin = root.appendingPathComponent("bin")
        try manager.createDirectory(at: bin, withIntermediateDirectories: true)
        archive.recycle = { _ in throw CocoaError(.featureUnsupported) }
        check(!archive.trash(result.id) && archive.notes(of: run, in: result.id) == notes, "Without a Trash the notes stay with their result")
        archive.recycle = { try FileManager.default.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent)) }
        let gone = archive.trash(result.id), binned = try manager.contentsOfDirectory(atPath: bin.path).sorted()
        check(gone && !manager.fileExists(atPath: folder.path) && binned == [result.id + ".json", result.id + ".runs"],
              "The Trash takes a result and its runs' notes")
        try archive.save(result)
        archive.keep(notes, of: run, in: result.id)
        try archive.delete(result.id)
        check(archive.count == 0 && !manager.fileExists(atPath: folder.path), "Deleted for good, both are gone")
        // The person's own task takes what its runs changed along.
        var own = run, kept = run
        own.task = "own-aabbccddeeff"
        kept.task = "own-112233445566"
        for item in [own, kept, run] { archive.keep(notes, of: item, in: result.id) }
        archive.forget(task: own.task)
        archive.forget(task: "t1")
        check(archive.notes(of: own, in: result.id) == nil && archive.notes(of: kept, in: result.id) == notes && archive.notes(of: run, in: result.id) == notes,
              "A task of the person's own that they delete takes its runs' notes along, and only those")
    }

    private static func benchNameless() {
        let home = "/Users/tester"
        check(BenchExport.nameless("cd /Users/tester/Sites && ls /Users/tester, \"/Users/tester\" /Users/testerino/x /Users/tes… /Users/tester…", home: home)
              == "cd ~/Sites && ls ~, \"~\" /Users/testerino/x ~… ~…",
              "A text for others has ~ for the home folder, also where the path was cut short, and leaves another's alone")
        var result = benchSample()
        for index in result.runs.indices { result.runs[index].files = BenchFiles(folder: homeURL.path + "/Library/x", events: homeURL.path + "/e", errors: homeURL.path + "/s", verify: homeURL.path + "/v") }
        result.runs[1].error = "Unknown: FileSystem.writeFile (\(homeURL.path)/.opencode/.gitignore)"
        result.runs[1].steps = [BenchStep(kind: .ran, text: "Ran `cat \(homeURL.path)/x`", result: "exit 1", failed: true)]
        for kind in BenchExport.Kind.allCases {
            let text = BenchExport.text(result, as: kind), files = BenchExport.files(result, as: kind).values.map { String(decoding: $0, as: UTF8.self) }
            check(!text.isEmpty && !([text] + files).contains { $0.contains(homeURL.path) }, "\(kind.title): no export says where the home folder is")
        }
        let read = try? BenchArchive.decoder.decode(BenchResult.self, from: Data(BenchExport.text(result, as: .json).utf8))
        check(read?.runs.allSatisfy { $0.files == BenchFiles(folder: "", events: "", errors: "", verify: "") } == true
              && read?.runs[1].error == "Unknown: FileSystem.writeFile (~/.opencode/.gitignore)" && read?.runs.count == result.runs.count,
              "The JSON leaves out where the runs' folders are, and still reads")
    }

    /// The sentence for every way a run can fail, and none that its result doesn't bear out.
    static func benchWhy() throws {
        func run(_ outcome: BenchOutcome = .failed, target: (Int, Int)? = (0, 11), keep: (Int, Int) = (8, 8), files: Int? = 3, calls: Int = 24, _ change: (inout BenchRun) -> Void = { _ in }) -> BenchRun {
            var run = benchRun("t1", "pi", outcome, wall: 948)
            run.verdict = BenchVerdict(passed: outcome == .passed, tests: (target?.0 ?? 0) + keep.0, total: (target?.1 ?? 0) + keep.1)
            if let target { run.verdict.groups = [.init(name: "target", tests: target.0, total: target.1), .init(name: "keep", tests: keep.0, total: keep.1)]; run.regression = keep.1 - keep.0 }
            run.diff = files.map { BenchDiff(files: $0, added: 5, removed: 2) }
            run.tools = BenchTools(calls: calls)
            run.limit = nil
            change(&run)
            return run
        }
        let cut: (inout BenchRun) -> Void = { $0.stop = "length"; $0.sampling = [BenchSampling(maxTokens: 32_000, tools: 10)] }
        let cases: [(String, BenchRun, String?, BenchStats.Failure?)] = [
            ("solved", run(.passed, target: (11, 11)), nil, nil),
            ("cut off with nothing changed", run(files: 0) { $0.cut = 32_768 }, "Its last reply was cut off at 32,768 tokens, before it changed anything.", .cut),
            ("cut off after a change", run { $0.cut = 32_768 }, "Its last reply was cut off at 32,768 tokens.", .cut),
            ("cut off, in an older result", run(.crashed, files: 0, cut), "Its last reply was cut off at 32,000 tokens, before it changed anything.", .cut),
            ("words alone", run(files: 0, calls: 0), "Answered in words and never used a tool.", .words),
            ("read and changed nothing", run(files: 0) { $0.steps = [BenchStep(kind: .read, text: "Read a.py"), BenchStep(kind: .read, text: "Read b.py")] }, "Read 2 files and changed nothing.", .gaveUp),
            ("changed nothing", run(files: 0), "Changed nothing.", .gaveUp),
            ("part of it", run(target: (7, 11)), "Did part of it: 7 of 11 hidden tests pass.", .wrong),
            ("none of it", run(), "Changed 3 files, and none of the 11 hidden tests for it pass.", .wrong),
            ("none of it, its change not known", run(files: nil), "None of the 11 hidden tests for it passes.", .wrong),
            ("did it and broke two", run(target: (11, 11), keep: (6, 8)), "Did what was asked, but broke 2 tests that passed before.", .broke),
            ("broke one", run(keep: (7, 8)), "Broke 1 test that passed before.", .broke),
            ("nothing works any more", run(keep: (0, 8)), "After its change the project no longer works at all: no hidden test passes.", .broke),
            ("edits", run { $0.tools.editFailed = 6 }, "6 of its edits did not apply.", .tools),
            ("calls", run { $0.tools.invalid = 4 }, "4 of its tool calls were malformed.", .tools),
            ("time", run(.timeout), "Ran out of time after 15 min 48 s.", .limit),
            ("turns", run { $0.limit = "turns" }, "Used up its turns.", .limit),
            ("memory", run(.memory), "The engine ran out of memory.", .memory),
            ("not started", run(.unstarted, files: 0, calls: 0), "The harness didn't start.", .crashed),
            ("ended by itself", run(.crashed), "The harness ended by itself.", .crashed),
            ("an unreadable call", run(files: 0) { $0.error = "Model output contains an unrecoverable tool call" }, "It wrote a tool call that nobody could read, and the engine broke it off.", .unread),
            ("tests without groups", run(target: nil, keep: (5, 13)), "Did part of it: 5 of 13 hidden tests pass.", .wrong),
            ("the person's own check", run { $0.verdict = BenchVerdict(problem: "The check: 2 of 13 tests failed.") ; $0.regression = nil }, "The check: 2 of 13 tests failed.", .wrong),
            ("tampered", run { $0.verdict.tampered = "a test said twice" }, "Its tests were tampered with, so none of them counted.", .wrong),
        ]
        for (name, run, line, reason) in cases {
            let said = BenchWhy.line(run)
            check(said == line && BenchStats.failure(run) == reason, "Why it failed, \(name): \(line ?? "nothing")" + (said == line ? "" : ", and not \(said ?? "nothing")"))
        }
        check(BenchWhy.outcome(run(.crashed, files: 0, cut)) == "Crashed · its reply was cut off at 32,000 tokens" && BenchWhy.outcome(run(.crashed)) == "Crashed" && BenchWhy.outcome(run { $0.cut = 9 }) == "Failed",
              "An older result keeps its outcome, with the reason beside it")
        let green = run { $0.testUse = BenchTestUse(runs: 2, endedGreen: true) }, red = run { $0.testUse = BenchTestUse(runs: 2, endedGreen: false, doneWhileRed: true) }
        let never = run { $0.testUse = BenchTestUse() }, idle = run(files: 0) { $0.testUse = BenchTestUse(runs: 2, endedGreen: true) }
        let aims = run { $0.testUse = BenchTestUse(runs: 2, endedGreen: false, doneWhileRed: true, aimsRed: true) }
        check(BenchWhy.beside(green) == "The project's own tests passed, so it couldn't tell." && BenchWhy.beside(red) == "It said it was done while the project's own tests failed."
              && BenchWhy.beside(never) == "It never ran the project's own tests." && BenchWhy.beside(idle) == nil && BenchWhy.beside(aims) == nil && BenchWhy.beside(run()) == nil,
              "What it could have known stands beside it, and only where that is known")
        let names = [("test_hidden_target_cancel.CancelTest.test_the_lots_it_sent_go_back", "The lots it sent go back"), ("webhooks.target.test.ts > a 429 with Retry-After as an HTTP date is not tried again before that time", "A 429 with Retry-After as an HTTP date is not tried again before that time"),
                     ("TestSweeperExpiresOldest", "Sweeper expires oldest"), ("ratelimit/TestHTTPHeaders/burst_of_20", "Burst of 20"), ("tests::carets_on_zero", "Carets on zero"), ("test_", "test_")]
        for (id, words) in names { check(BenchWhy.test(id) == words, "A hidden test in words: \(words)" + (BenchWhy.test(id) == words ? "" : ", and not \(BenchWhy.test(id))")) }
        let results: [BenchVerdict.Test] = [.init(group: "target", status: .failed, id: "a.B.test_one_thing"), .init(group: "target", status: .passed, id: "a.B.test_two"), .init(group: "keep", status: .skipped, id: "a.B.test_three"), .init(group: "keep", status: .error, id: "a.B.test_four")]
        let failing = BenchWhy.failing(run { $0.verdict.results = results }), nothing = BenchWhy.failing(run(files: 0) { $0.verdict.results = results })
        check(failing == (["One thing"], ["Four"]) && nothing == ([], []) && BenchWhy.failing(run()) == ([], []) && BenchWhy.kept(run()) == true && BenchWhy.kept(run(keep: (7, 8))) == false && BenchWhy.kept(run(files: 0)) == nil,
              "The tests that say what it didn't do and what it broke, and none where it changed nothing")
        check(BenchWhy.step(BenchStep(kind: .ran, text: "Ran `cd /Users/x/Library/Caches/Shellstar/Benchmark/2026-12-17T08-07-02Z-7101/ts-l…`")) == "Ran a command, of which only its folder was kept"
              && BenchWhy.step(BenchStep(kind: .ran, text: "Ran `npm test`")) == "Ran `npm test`",
              "An older step that kept only its folder says so")
        // Every task that ships has an ability and its ticket in a sentence, and no task's hash knows of it.
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Benchmark/Suites"), words = BenchWords.load(folder), tasks = Set(BenchSuite.available(in: folder).flatMap(\.tasks).map(\.id))
        check(Set(words.tasks.keys) == tasks && tasks.count == 30 && words.tasks.values.allSatisfy { $0.ticket.hasSuffix(".") && (30 ... 130).contains($0.ticket.count) }
              && BenchSuite.available(in: folder).map(\.id) == ["core", "hard", "work"] && BenchWords.load(folder.appendingPathComponent("none")) == BenchWords(),
              "Every shipped task has an ability and its ticket in a sentence, in a file that is no suite")
    }

    /// Results from before: what they don't have is not guessed at, and their figures are what they were.
    static func benchOldResults() throws {
        let first = try BenchArchive.decoder.decode(BenchResult.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/result-schema-1.json")))
        let failed = first.runs.first { $0.outcome != .passed }!
        check(BenchWhy.line(failed) == "Did part of it: 3 of 12 hidden tests pass." && BenchWhy.failing(failed) == ([], []) && BenchWhy.kept(failed) == nil && BenchStats.cutOff(failed) == (false, nil) && failed.cut == nil,
              "The first schema's failed run says the score it has, and no more" + (BenchWhy.line(failed).map { ": " + $0 } ?? ""))
        // One of a real 4B's, on the Quick tier in a virtual machine: every run failed, and each has its reason.
        let real = try BenchArchive.decoder.decode(BenchResult.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/result-quick-4b.json")))
        let said = Dictionary(real.runs.map { ("\($0.task) \($0.harness)", BenchWhy.line($0) ?? "") }, uniquingKeysWith: { $1 })
        check(real.runs.count == 8 && said["ts-ledger-yen pi"] == "After its change the project no longer works at all: no hidden test passes."
              && said["py-stockroom-group-by pi"] == "The engine ran out of memory." && said["py-stockroom-transfer-drift opencode"] == "Changed 2 files, and none of the 11 hidden tests for it pass."
              && said["ts-ledger-yen opencode"]?.hasSuffix("hanged nothing.") == true,
              "A real 4B's eight failed runs each say why: \(said.sorted { $0.key < $1.key }.map(\.value).joined(separator: " "))")
        let dead = BenchAdvisor.dead(real)
        check(dead.map(\.line) == ["OpenCode's search failed every time, in 18 calls (ripgrep execution failed), so it worked without."]
              && BenchAdvisor.lead(BenchAdvisor.advise(real)).contains { $0.kind == .dead } && BenchAdvisor.dead(first).isEmpty,
              "A tool that never worked is said first, with what it said: \(dead.compactMap(\.line))")
        // And two easy tasks, with the build that keeps what a run leaves: out of time, broken off by the engine twice, and a wrong fix.
        let easy = try BenchArchive.decoder.decode(BenchResult.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/result-classic-4b.json")))
        let why = Dictionary(easy.runs.map { ("\($0.task) \($0.harness)", $0) }, uniquingKeysWith: { $1 })
        check(why["sh-pipeline claude"].flatMap(BenchWhy.line) == "Ran out of time after 10 min, with nothing changed."
              && why["py-paginate pi"].flatMap(BenchWhy.line) == "It wrote a tool call that nobody could read, and the engine broke it off." && why["py-paginate pi"].flatMap(BenchWhy.beside) == nil
              && why["py-paginate claude"].flatMap(BenchWhy.line) == "The engine broke off its reply, before it changed anything."
              && why["py-paginate claude"].flatMap(BenchWhy.beside)?.hasPrefix("It said: API Error: Server error mid-response.") == true
              && why["sh-pipeline pi"].flatMap(BenchWhy.line) != nil && why["sh-pipeline pi"].flatMap(BenchWhy.failing)?.0.isEmpty == false,
              "What really went wrong in four runs of a 4B is told apart: \(why.sorted { $0.key < $1.key }.map { (BenchWhy.line($0.value) ?? "") + " " + (BenchWhy.beside($0.value) ?? "") }.joined(separator: " | "))")
        check(BenchStats.failures(easy.runs).map(\.0).contains(.brokenOff) && BenchStats.failures(easy.runs).map(\.0).contains(.unread) && BenchStats.failures(easy.runs).map(\.0).contains(.limit),
              "Each has a reason of its own: \(BenchStats.failures(easy.runs).map { "\($0.1) \($0.0.rawValue)" }.joined(separator: ", "))")
    }

    /// A 0 says that it was tried and not solved. What never ran is a dash, an empty field, or said as that.
    static func benchNeverRan() throws {
        let tasks = (1 ... 4).map { "t\($0)" }
        func result(_ rows: [String]) -> BenchResult {
            var result = benchLetters([("a-4B", rows)], tasks: tasks)
            result.setup.models = nil
            return result
        }
        var one = result(["F .", "F .", "F .", "F ."])
        var cold = BenchColdStart(harness: "codex")
        cold.error = "Ran out of time."
        cold.leftOut = true
        one.harnesses[1].coldStart = cold
        let table = BenchTable(one, by: .harnesses, order: .suite)
        check(table.heading == "Solved, of 4" && table.columns.map(table.score) == ["0", "–"] && table.columns.map(table.solved) == [0, nil]
              && table.columns.map(table.spoken) == ["Solved 0 of 4 tasks", "None of its tasks has run"],
              "The table has a 0 for what was tried and a dash for what never ran: \(table.columns.map(table.score)) \(table.columns.map(table.spoken))")
        // One that is under way, or was stopped: each number says out of how many.
        let half = BenchTable(result(["F P", "F P", "F .", "F ."]), by: .harnesses, order: .suite)
        check(half.heading == "Solved, of those run" && half.columns.map(half.score) == ["0/4", "2/2"] && half.spoken(half.columns[1]).hasPrefix("Solved 2 of the 2 tasks that ran, "),
              "Where some have run only a part, each says of how many: \(half.columns.map(half.score)) \(half.columns.map(half.spoken))")
        // What is exported.
        let lines = BenchExport.text(one, as: .csv).components(separatedBy: "\n"), head = lines.firstIndex { $0.hasPrefix("harness,version,passed") }!
        func row(_ harness: String) -> [String: String] {
            let line = lines[(head + 1)...].first { $0.hasPrefix(harness + ",") } ?? ""
            return Dictionary(zip(lines[head].components(separatedBy: ","), line.components(separatedBy: ",")), uniquingKeysWith: { $1 })
        }
        let tried = row("pi"), never = row("codex"), counts = ["passed", "retries", "timeouts", "crashes", "memory", "runs_tests_known"]
        check(tried["passed"] == "0" && tried["runs"] == "4" && tried["timeouts"] == "0" && never["runs"] == "0" && counts.allSatisfy { never[$0] == "" } && never["rate"] == "" && never["pressure"] == "",
              "The CSV has nothing in the fields of a harness that never ran but that it had no run: \(counts.map { "\($0) \(never[$0] ?? "?")" })")
        let text = BenchExport.text(one, as: .markdown).components(separatedBy: "\n")
        check(text.contains { $0.hasPrefix("| Pi | 0% |") && $0.contains("| 0/4 | None |") } && text.contains { $0.hasPrefix("| Codex | – | – | – | – | After its warm-up | – |") },
              "The Markdown too, and it says that it was left out: \(text.filter { $0.hasPrefix("| Pi |") || $0.hasPrefix("| Codex |") })")
        one.suite = .init(id: "own", version: 1, title: "My Tasks", tasks: tasks)
        let own = BenchExport.text(one, as: .markdown).components(separatedBy: "\n")
        check(own.contains { $0.hasPrefix("| Pi | 0 of 4 |") } && own.contains { $0.hasPrefix("| Codex | – |") }, "So does that of one's own tasks: \(own.filter { $0.hasPrefix("| Pi |") || $0.hasPrefix("| Codex |") })")
    }

    /// What stands beside a choice of tasks can be read on the form's ground, as measured on macOS 26 in both appearances.
    private static func benchChoiceInk() {
        func contrast(_ look: NSAppearance.Name, on ground: [CGFloat]) -> CGFloat {
            func light(_ c: [CGFloat]) -> CGFloat { zip([0.2126, 0.7152, 0.0722], c).reduce(0) { $0 + $1.0 * ($1.1 <= 0.04045 ? $1.1 / 12.92 : pow(($1.1 + 0.055) / 1.055, 2.4)) } }
            var ink = NSColor.clear
            NSAppearance(named: look)!.performAsCurrentDrawingAppearance { ink = ChatInk.secondaryColor.usingColorSpace(.sRGB) ?? .clear }
            let drawn = zip([ink.redComponent, ink.greenComponent, ink.blueComponent], ground).map { $0 * ink.alphaComponent + $1 * (1 - ink.alphaComponent) }
            let (a, b) = (light(drawn), light(ground))
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        let day = contrast(.aqua, on: [248, 248, 248].map { $0 / 255 }), night = contrast(.darkAqua, on: [40, 46, 49].map { $0 / 255 })
        check(day >= 4.5 && night >= 4.5, "The tasks' details have 4.5:1 and more on the form: \(day) in light, \(night) in dark")
    }

    /// A result of which nothing ran, as both of its harnesses were left out, each for a reason of its own.
    static func benchLeftOut(_ tasks: [String]) -> BenchResult {
        var result = benchLetters([("a-4B", tasks.map { _ in ". ." })], tasks: tasks)
        result.setup.models = nil
        for (index, why) in ["Ran out of time.", "Its model called no tool."].enumerated() {
            var cold = BenchColdStart(harness: result.harnesses[index].id)
            cold.error = why
            cold.leftOut = true
            result.harnesses[index].coldStart = cold
        }
        // As the coordinator ends it.
        result.state = .paused
        result.problem = "No task was run. " + (BenchAdvisor.leftOut(result).first?.text ?? "")
        return result
    }

    /// A result with one letter for each run, by model, task and harness: P solved, F failed, C the harness crashed.
    static func benchLetters(_ table: [(model: String, runs: [String])], tasks: [String], harnesses: [String] = ["pi", "codex"], skipped: [String] = []) -> BenchResult {
        var result = benchSample()
        result.runs = []
        result.suite = .init(id: "work", version: 2, title: "Work", tasks: tasks, tier: .standard)
        result.setup.model = table[0].model
        result.setup.models = table.count > 1 ? table.map { .init(id: $0.model, sizeBytes: 28_400_000_000) } : nil
        result.harnesses = harnesses.map { BenchHarnessRecord(id: $0, name: Harness.named($0).name, version: "1", args: []) }
        result.skipped = skipped.map { BenchSkip(task: $0, reason: "Needs Go 1.22 or later") }
        for (model, rows) in table {
            for (task, row) in zip(tasks, rows) {
                for (harness, letters) in zip(harnesses, row.split(separator: " ")) {
                    for (index, letter) in letters.enumerated() where letter != "." {
                        var run = benchRun(task, harness, letter == "P" ? .passed : letter == "C" ? .crashed : .failed, wall: letter == "P" ? 100 : 200, repeat: index + 1)
                        run.model = model
                        run.diff = BenchDiff(files: 1, added: 1, removed: 0)
                        run.tools = BenchTools(calls: 5)
                        result.runs.append(run)
                    }
                }
            }
        }
        return result
    }

    static func benchTable() {
        let tasks = ["easy", "hard", "none", "middle", "away"]
        let result = benchLetters([("Qwen3-4B-4bit", ["P P", "F F", "F F", "F P"]), ("Qwen4-35B-A3B-oQ6e-mtp", ["P P", "PFF F", "F C", "P P"])], tasks: tasks, skipped: ["away"])
        let table = BenchTable(result, by: .models, order: .differ, words: BenchWords()), small = table.columns[0], large = table.columns[1]
        check(table.groups.map(\.title) == ["Not solved by all, the hardest first", "Solved by none", "Solved by every model, every time", "Not run on this Mac"]
              && table.groups.map(\.tasks) == [["hard", "middle"], ["none"], ["easy"], ["away"]] && table.groups.map(\.folded) == [false, false, true, true] && table.tasks == ["easy", "hard", "none", "middle"],
              "What tells the models apart comes first, the hardest on top, and what all solve is a line that opens")
        check(table.columns.map { "\($0.top) \($0.bottom) \($0.note)" } == ["Qwen3 4B 28 GB", "Qwen4 35B-A3B 28 GB"] && table.solved(small) == 1 && table.solved(large) == 2
              && table.tile("hard", large).count == "1/4" && table.tile("hard", large).state == .sometimes && table.tile("none", large).state == .never && table.tile("away", large).words == "Not run: Needs Go 1.22 or later",
              "A cell counts its runs, of every harness, and a task that this Mac can't run is not counted")
        // Each task once, however often it ran: easy 100 s; hard (100+200+200+200)/4 = 175 s for a quarter; none 200 s for none; middle 100 s.
        check(abs((table.perSolved(large) ?? 0) - (100 + 175 + 200 + 100) / 2.25) < 1e-9 && table.first?.task == "hard" && table.first?.column.id == large.id,
              "The time for each task solved weighs the tasks alike, and the pane opens on the hardest that failed")
        let one = benchLetters([("m-8B", ["F", "C"])], tasks: ["a", "b"], harnesses: ["pi"]), marks = BenchTable(one, by: .models, order: .suite, words: BenchWords())
        check(marks.tile("a", marks.columns[0]).words == "Not solved in its one run" && marks.tile("b", marks.columns[0]).harnessOnly && !marks.tile("a", marks.columns[0]).harnessOnly
              && BenchTable(one, by: .models, order: .differ, words: BenchWords()).groups.map(\.title) == ["Not solved"] && marks.groups.map(\.title) == ["In the order they run"],
              "One run is said to be one, and a harness that crashed is told from a model that failed")
        // Turned round, and one harness alone.
        let turned = BenchTable(result, by: .harnesses, only: "Qwen4-35B-A3B-oQ6e-mtp", order: .differ, words: BenchWords()), pi = turned.columns[0]
        let alone = BenchTable(result, by: .models, only: "codex", order: .differ, words: BenchWords())
        check(turned.columns.map(\.bottom) == ["Pi", "Codex"] && turned.tile("hard", pi).count == "1/3" && turned.tile("hard", turned.columns[1]).count == "0/1" && alone.tile("hard", alone.columns[1]).count == "0/1" && alone.tile("middle", alone.columns[0]).count == "1/1",
              "The same table by harness, for one model, and by model, for one harness")
        // By ability, the tasks without one at the end.
        let words = BenchWords(tasks: ["easy": .init(ability: .exact, ticket: "."), "hard": .init(ability: .cause, ticket: "."), "none": .init(ability: .cause, ticket: ".")])
        check(BenchTable(result, by: .models, order: .ability, words: words).groups.map { "\($0.title): \($0.tasks.joined(separator: " "))" }
              == ["Finds the cause: hard none", "Exact edits: easy", "Other tasks: middle", "Not run on this Mac: away"], "By ability, in the abilities' order")
        // A run under way: what has not run yet is no failure, and nothing is called solved by all before it is.
        let going = benchLetters([("a-4B", ["P P", "F F", "P P"]), ("b-8B", ["P P", ". .", ". ."])], tasks: ["one", "two", "three"])
        let half = BenchTable(going, by: .models, order: .differ, words: BenchWords())
        check(half.groups.map(\.title) == ["Solved by none", "Solved by every model that ran it, every time"] && half.tile("two", half.columns[1]).words == "Not run yet" && half.solved(half.columns[1]) == 1,
              "A result that is not whole says what ran")
        // All solved: the table is not one folded line.
        let all = BenchTable(benchLetters([("a-4B", ["P P", "P P"]), ("b-8B", ["PP P", "P P"])], tasks: ["one", "two"]), by: .models, order: .differ, words: BenchWords())
        check(all.groups == [.init(title: "Solved by every model, every time", tasks: ["one", "two"])] && all.first == nil, "Where every task was solved, they are shown, and no failure is sought")
        for (id, family, size) in [("Qwen4-35B-A3B-oQ6e-mtp", "Qwen4", "35B-A3B"), ("mlx-community/gpt-oss-120b-4bit", "gpt-oss", "120b"), ("qwen3:8b-q4_K_M", "qwen3", "8b"), ("Muse-Glimmer-1.5-30B-MLX-4bit", "Muse-Glimmer-1.5", "30B"), ("mistral-small", "", "mistral-small"), ("30B", "", "30B")] {
            let name = BenchModelName(id)
            check(name.family == family && name.size == size, "A model's name in two lines: \(id)" + (name.family == family && name.size == size ? "" : ", not \(name)"))
        }
        let twins = BenchTable(benchLetters([("Qwen4-35B-A3B-oQ4e-mtp", ["P P"]), ("Qwen4-35B-A3B-oQ6e-mtp", ["P P"])], tasks: ["one"]), by: .models, order: .suite, words: BenchWords())
        check(twins.columns.map(\.note) == ["oQ4e mtp", "oQ6e mtp"] && BenchModelName.shorts(["Qwen4-35B-A3B-oQ4e", "Qwen4-35B-A3B-oQ6e", "Qwen3-4B-4bit"])["Qwen4-35B-A3B-oQ6e"] == "Qwen4-35B-A3B oQ6e"
              && BenchModelName.shorts(["Qwen3-4B-4bit"])["Qwen3-4B-4bit"] == "Qwen3-4B",
              "Two files of one model are told apart by their quantization")
    }

    /// Nothing is cut off, from the window's smallest size on: the table and the pane have room at every width.
    static func benchLayout() {
        let least = BenchWindow.minimum.width - 320
        for width in stride(from: least, through: 1700, by: 7) {
            for columns in 1 ... 12 {
                for paned in [false, true] {
                    let layout = BenchTasksLayout.make(width: width, columns: columns, paned: paned)
                    let table = layout.width(columns: columns) + BenchTasksLayout.margin * 2, whole = table + (layout.beside ? BenchTasksLayout.pane : 0)
                    guard whole > width + 0.5 && !layout.scrolls || layout.name < 150 || layout.cell < BenchTasksLayout.marked || layout.counts && layout.cell < BenchTasksLayout.counted || layout.beside && !paned else { continue }
                    check(false, "Nothing is cut off at \(width) points with \(columns) columns: \(layout)")
                }
            }
        }
        let narrow = BenchWindow.minimum.width - 230, eight = BenchTasksLayout.make(width: narrow, columns: 8, paned: true), wide = BenchTasksLayout.make(width: 950, columns: 5, paned: true)
        check(!eight.beside && !eight.scrolls && eight.counts && wide.beside && wide.counts && BenchTasksLayout.make(width: least, columns: 8, paned: true).scrolls == false,
              "Eight models fit the smallest window with their counts, the pane under them; five stand beside it at the usual size: \(eight)")
        typealias Chosen = BenchTasksView.Chosen
        let rows = ["a", "b"], columns = ["x", "y"]
        func step(_ from: Chosen?, _ key: KeyEquivalent) -> Chosen? { BenchTasksView.step(from: from, key, rows: rows, columns: columns) }
        check(step(nil, .downArrow) == Chosen(task: "a", column: "x") && step(Chosen(task: "a", column: "x"), .downArrow) == Chosen(task: "b", column: "x")
              && step(Chosen(task: "a", column: "x"), .rightArrow) == Chosen(task: "a", column: "y") && step(Chosen(task: "b", column: "y"), .downArrow) == nil && step(Chosen(task: "a", column: "x"), .leftArrow) == nil
              && step(Chosen(task: "folded", column: "x"), .downArrow) == Chosen(task: "a", column: "x"),
              "The arrow keys go from mark to mark, and stop at the table's edge")
        check(BenchTasksView.brief(42) == "42 s" && BenchTasksView.brief(400) == "7 min" && BenchTasksView.brief(5500) == "1.5 h" && BenchTasksView.brief(nil) == "–", "A duration for a narrow column")
    }

    /// The best line is true: nobody is the best whom the app's own test can't tell from the others, and ties are named.
    static func benchBestLine() {
        let tasks = (1 ... 11).map { "t\($0)" }
        func rows(_ solved: Int) -> [String] { (0 ..< 11).map { $0 < solved ? "P" : "F" } }
        func one(_ counts: [(String, Int)], tasks count: Int = 11) -> BenchBest? {
            var result = benchLetters(counts.map { ($0.0, Array(rows($0.1).prefix(count))) }, tasks: Array(tasks.prefix(count)), harnesses: ["pi"])
            if counts.count == 1 { result.setup.models = nil }
            return BenchBest.of(result)
        }
        let first = " One run of each task is a first look."
        let cases: [(BenchBest?, String, String)] = [
            (one([("a-4B", 1), ("b-35B", 11)]), "b-35B solved the most: all 11 tasks.", "Clear: a gap this large comes by chance less than one time in twenty." + first),
            (one([("a-4B", 7), ("b-35B", 11)]), "b-35B solved all 11 tasks, likely more than the others.", "Likely: a gap this large comes by chance up to one time in four." + first),
            (one([("a-4B", 10), ("b-35B", 11)]), "No clear best. b-35B solved all 11 tasks.", "With 11 tasks, a-4B can't be told from it." + first),
            (one([("a-4B", 10), ("c-8B", 9), ("b-35B", 11)]), "No clear best. b-35B solved all 11 tasks.", "With 11 tasks, 2 other models can't be told from it." + first),
            (one([("a-4B", 11), ("b-35B", 11)]), "Both models solved all 11 tasks.", "What sets them apart is time." + first),
            (one([("c-1B", 2), ("a-4B", 11), ("b-35B", 11)]), "a-4B and b-35B solved all 11 tasks.", "The others solved fewer." + first),
            (one([("a-4B", 0), ("b-35B", 0)]), "None of the 11 tasks was solved.", "Each mark says why."),
            (one([("a-4B", 0), ("b-35B", 4)], tasks: 4), "b-35B solved all 4 tasks.", "4 tasks are too few to say who is better, however often they run."),
            (one([("b-35B", 10)]), "b-35B with Pi solved 10 of 11 tasks.", "One run of each: a first look, as chance can go either way."),
        ]
        for (best, line, note) in cases { check(best?.line == line && best?.note == note, "The best line: \(line) \(note)" + (best?.line == line && best?.note == note ? "" : " Not: \(best.map { $0.line + " " + $0.note } ?? "nothing")")) }
        // Stopped after six of its tasks: what it says is of those.
        var stopped = benchLetters([("a-4B", tasks.map { ["t1", "t2"].contains($0) ? "P" : "F" })], tasks: tasks, harnesses: ["pi"])
        stopped.setup.models = nil
        stopped.runs = Array(stopped.runs.prefix(6))
        let part = BenchBest.of(stopped)?.line
        for index in stopped.runs.indices { stopped.runs[index].outcome = .failed }
        check(part == "a-4B with Pi solved 2 of 6 tasks that ran." && BenchBest.of(stopped)?.line == "None of the 6 tasks that ran was solved.", "A stopped result speaks of the tasks that ran: \(part ?? "")")
        // Where nothing ran, what stopped the result says who was left out: that one isn't said again, another's reason is.
        let none = benchLeftOut(tasks)
        let left = BenchAdvisor.leftOut(none)
        var one = none
        one.state = .finished
        check(left.count == 2 && left.map(none.says) == [true, false] && left.map(one.says) == [false, false] && BenchBest.of(none) == nil,
              "A harness left out is named once: \(none.problem ?? "") | \(left.compactMap(\.line))")
        // Pairs, repeats, and one that is not through.
        var pairs = benchLetters([("a-4B", tasks.map { _ in "PPP PPP" }), ("b-35B", tasks.map { $0 == "t1" ? "PPF PPP" : "PPP PPP" })], tasks: tasks)
        let level = BenchBest.of(pairs)
        pairs.runs.removeAll { $0.task == "t11" && $0.model == "b-35B" }
        let partial = BenchBest.of(pairs)
        // What a view reads is worked out once, and anew when the result has changed.
        let before = BenchReading.made, again = (BenchBest.kept(pairs), BenchBest.kept(pairs)), once = BenchReading.made - before
        var fewer = pairs
        fewer.runs.removeLast()
        let changed = BenchBest.kept(fewer)
        check(again.0 == partial && again.1 == partial && once == 1 && changed == BenchBest.of(fewer) && BenchReading.made - before == 2, "The best line is worked out once for each state of a result")
        var own = pairs
        own.suite = .init(id: "own", version: 1, title: "My Tasks", tasks: tasks)
        check(level?.line == "Three pairs of model and harness solved all 11 tasks." && level?.note == "a-4B with Pi, a-4B with Codex and b-35B with Codex. b-35B with Pi is too close to call."
              && partial?.line == "Both pairs of model and harness solved all 11 tasks." && partial?.note == "a-4B with Pi and a-4B with Codex. What sets them apart is time. 2 others have not run every task, and are left out." && BenchBest.of(own) == nil,
              "Ties are named by how many, one that is not through is left out and said to be, and the person's own tasks have no best: \(level.map { $0.line + " " + $0.note } ?? "") \(partial.map { $0.line + " " + $0.note } ?? "")")
    }
}
