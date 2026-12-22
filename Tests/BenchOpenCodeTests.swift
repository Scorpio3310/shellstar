import Foundation

// OpenCode 2 in the benchmark: its stream, as 2.6.6 wrote it in the macOS 27 VM against a scripted model, in the benchmark's
// own runs but for `toolerror`, and the server its `run` works through, which a run starts itself. No OpenCode runs here: a
// stand-in has the same words.
extension Tests {
    static func benchOpenCode2(_ root: URL, suite: BenchSuite) async throws {
        try benchOpenCode2Stream()
        try await benchOpenCode2Server(root, suite: suite)
    }

    private static func benchOpenCode2Stream() throws {
        func read(_ name: String, tests: [String] = []) throws -> BenchTrace {
            var parser = BenchParser(harness: "opencode", tests: tests, folder: "/Users/tester/bench/work")
            parser.feed(try String(contentsOfFile: "Tests/BenchFixtures/opencode-2-\(name).jsonl", encoding: .utf8))
            return parser.finished()
        }
        let task = try read("task", tests: ["python3 check.py"]), use = task.testUse(finished: true)
        check(task.finished && !task.failed && task.stop == "stop" && task.reported.calls == 8 && task.turns == 8 && task.firstPrompt == 6792
              && task.largestPrompt == 7804 && task.reported.cacheRead == 8000 && task.reported.output == 320 && task.noise == 0
              && task.words == "report.sh sums over every CSV file now, and check.py passes.",
              "OpenCode 2: its steps, tokens, stop reason and last words are read as version 1's")
        check(task.steps.map(\.text) == ["Searched awk", "Searched **/*.csv", "Read report.sh", "Ran `sh report.sh; python3 check.py`", "Wrote report.sh",
                                         "Ran a program", "Ran `sh report.sh && python3 check.py`", "Ran `sh report.sh && python3 check.py`"]
              && task.steps.map(\.result) == ["", "", "", "exit 1", "", "", "", "exit 0"] && task.steps.map(\.failed).filter { $0 }.count == 1
              && (task.tools.calls, task.tools.errors, task.tools.commandFailed) == (7, 0, 1) && task.tools.each?["execute"]?.calls == 1,
              "OpenCode 2: a command says how it ended, and what a program ran is under it as steps, not as more calls of the model's")
        check(use.runs == 3 && use.endedGreen == true && !use.doneWhileRed, "OpenCode 2: tests run in a program count as tests run")

        let broken = try read("toolerror", tests: ["python3 check.py"])
        check((broken.tools.calls, broken.tools.errors, broken.tools.invalid, broken.tools.editFailed, broken.tools.commandFailed) == (9, 4, 2, 1, 4)
              && broken.tools.each?.values.contains { $0.failed > 0 } == false && broken.finished && !broken.failed,
              "OpenCode 2: an edit that did not apply, calls that did not fit, a missing file and commands that failed are told apart, and no tool is called dead: "
              + "\((broken.tools.calls, broken.tools.errors, broken.tools.invalid, broken.tools.editFailed, broken.tools.commandFailed))")
        check(broken.steps.filter(\.failed).map(\.result) == ["not applied", "File not found: missing.txt", "invalid call", "invalid call", "exit 1", "failed", "failed",
                                                              "failed", "exit 3"]
              && broken.steps.first { $0.test == true }?.result == "exit 1" && broken.testRuns == 1,
              "OpenCode 2: a program that gives back its command's status says it, and one that broke off is a failed step: \(broken.steps.filter(\.failed).map(\.result))")

        // Cut off, it goes on by itself, twice, and then ends on an error of its own.
        let cut = try read("cut"), retried = try read("retry")
        check(cut.finished && cut.failed && cut.cutOff && cut.stop == "length" && cut.reported.calls == 4
              && cut.error == "Response still truncated after two output token limit continuations"
              && BenchRunner.outcome(trace: cut, ending: BenchProcess.Ending(status: 1), verdict: BenchVerdict(), errors: "").0 == .failed,
              "OpenCode 2: a reply cut off at its limit three times over is the model's end, not a crash of OpenCode's")
        check(retried.retries == 5 && retried.failed && retried.reported.calls == 1, "OpenCode 2: each new try after an error of the engine's is counted, and as no request")
        var refused = BenchParser(harness: "opencode")
        refused.feed(#"{"type":"error","timestamp":1,"sessionID":"","error":{"type":"provider.internal","message":"No such model","status":404}}"#)
        check(refused.finished().error == "No such model" && refused.finished().errorStatus == 404 && refused.finished().failed,
              "OpenCode 2: an error says its reason and its status")
    }

    /// `run` in version 2 is the client of a server: the run starts it on a port of its own, which its sandbox opens beside
    /// the engine's, with a password, and ends it.
    private static func benchOpenCode2Server(_ root: URL, suite: BenchSuite) async throws {
        let base = root.appendingPathComponent("opencode-2"), manager = FileManager.default
        try manager.createDirectory(at: base, withIntermediateDirectories: true)
        guard let task = suite.tasks.first(where: { $0.id == "sh-pipeline" }) else { return check(false, "The suite has sh-pipeline") }
        let elsewhere = try StubServer(), engineServer = try StubServer()
        /// A stand-in for OpenCode, of version 2 or 1, by its help.
        func stub(_ name: String, server: Bool) throws -> URL {
            let file = base.appendingPathComponent(name)
            try """
                #!/usr/bin/python3 -I
                import json, os, shutil, socket, sys
                words, word = sys.argv[1:], os.environ.get("OPENCODE_PASSWORD", "")
                def reach(port, say=b""):
                    try:
                        with socket.create_connection(("127.0.0.1", port), 5) as s:
                            s.sendall(say + b"\\n")
                            return s.recv(9).decode() if say else "open"
                    except OSError: return "shut"
                if words[:2] == ["run", "--help"]:
                    print("  --format choice" + ("\\n  --server string  Connect to a server URL" if \(server ? "True" : "False") else "\\n  --attach  a server"))
                elif words[0] == "serve":
                    print("noise of the server's")
                    s = socket.socket(); s.bind(("127.0.0.1", int(words[2]))); s.listen(5)
                    while True:
                        c = s.accept()[0]
                        said = c.recv(99).decode().strip()
                        if said: c.sendall(b"yes" if word and said == word else b"no")
                        c.close()
                else:
                    at = words.index("--server") + 1 if "--server" in words else 0
                    port = int(words[at].rsplit(":", 1)[1]) if at else 0
                    rest = words[:at - 1] + words[at + 1:] if at else words
                    seen = {"type": "seen", "port": port, "server": reach(port, word.encode()) if at else "none", "engine": reach(int(os.environ["STUB_ENGINE"])),
                            "elsewhere": reach(int(os.environ["STUB_ELSE"])), "words": rest[:-1], "prompt": len(rest[-1]), "launched": os.environ.get("STUB_LAUNCH")}
                    print(json.dumps(seen))
                    if at or not \(server ? "True" : "False"):
                        for name in os.listdir(os.environ["STUB_ANSWER"]): shutil.copy(os.path.join(os.environ["STUB_ANSWER"], name), name)
                        print(open(os.environ["STUB_FIXTURE"]).read())
                    else:
                        print('{"type":"error","sessionID":"","error":{"type":"unknown","message":"Transport: EPERM"}}')
                        sys.exit(1)
                """.write(to: file, atomically: true, encoding: .utf8)
            try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            return file
        }
        let answer = try benchAnswers(suite, in: root).appendingPathComponent("\(task.id)/solution")
        func run(_ program: URL, _ name: String, options: (@Sendable (String, ChatShell, [String: String]) async -> Set<String>)? = nil) async
            -> (run: BenchRun, seen: [String: Any], profile: String) {
            let engine = BenchEngine(
                name: "Stub", port: engineServer.port,
                launch: { _, _ in ["/usr/bin/env", "STUB_LAUNCH=two words", program.path] }, reference: { _, model in "shellstar/" + model },
                catalog: { _ in Catalog(state: .empty) }, load: { _ in .done }, unload: { _ in .done }, busy: { 0 }, memory: { nil },
                usage: { _ in BenchUsage(requests: 1) }, version: { "stub" })
            var runner = BenchRunner(engine: engine, shell: ChatShell(path: "/bin/zsh", flags: []), root: base.appendingPathComponent("runs"), hidden: [task.hidden],
                                     keeping: .week, settle: .milliseconds(50))
            runner.environment = env.merging(["STUB_ENGINE": String(engineServer.port), "STUB_ELSE": String(elsewhere.port), "STUB_ANSWER": answer.path,
                                              "STUB_FIXTURE": manager.currentDirectoryPath + "/Tests/BenchFixtures/opencode-2-task.jsonl"]) { $1 }
            runner.options = options ?? { await BenchHarness.options($0, shell: $1, environment: $2, program: program.path) }
            let made = await runner.run(BenchRunner.Cell(run: name, task: task, harness: BenchHarness.named("opencode")!, model: "m", window: 32768, nonce: "abc123"))
            let folders = BenchSandbox.Cell(run: name, task: task.id, harness: "opencode", repeat: 1, root: base.appendingPathComponent("runs"))
            let first = (try? String(contentsOf: folders.events, encoding: .utf8))?.split(separator: "\n").first { $0.contains("\"seen\"") }
            let seen = first.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
            return (made, seen, (try? String(contentsOf: folders.profile, encoding: .utf8)) ?? "")
        }
        func opened(_ profile: String) -> [String] {
            profile.split(separator: "\n").filter { $0.hasPrefix("(allow network-outbound (remote ip") }.map { String($0.filter(\.isNumber)) }
        }
        let words = ["run", "--format", "json", "--auto", "-m", "shellstar/m"]
        let new = await run(try stub("opencode-new", server: true), "new"), port = new.seen["port"] as? Int ?? 0
        check(new.run.outcome == .passed && new.run.exit == 0 && new.run.steps.count == 8 && new.run.error == nil && port > 0
              && new.seen["server"] as? String == "yes" && new.seen["words"] as? [String] == words && new.seen["launched"] as? String == "two words"
              && (new.seen["prompt"] as? Int ?? 0) > 400,
              "OpenCode 2 solves a task: its run is given a server of its own, started the same way, with a password, and its other words as they were"
              + (new.run.outcome == .passed ? "" : ": \(new.run.outcome) \(new.run.error ?? "") \(new.seen)"))
        check(new.seen["engine"] as? String == "open" && new.seen["elsewhere"] as? String == "shut"
              && opened(new.profile) == [String(engineServer.port), String(port)] && port != engineServer.port,
              "and its sandbox opens that port and the engine's, and no other of this Mac's: \(opened(new.profile))")
        let left = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(left) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(clamping: port)).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let answers = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(left, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        check(answers != 0, "and the server ends with the run")

        let old = await run(try stub("opencode-old", server: false), "old")
        check(old.run.outcome == .passed && old.seen["server"] as? String == "none" && old.seen["words"] as? [String] == words
              && opened(old.profile) == [String(engineServer.port)],
              "OpenCode 1 runs as it did, with no server and the engine's port alone")
        let lost = await run(base.appendingPathComponent("opencode-gone"), "gone", options: { _, _, _ in ["--server"] })
        check(lost.run.outcome == .unstarted || lost.run.outcome == .crashed || lost.run.outcome == .infra, "One that is not there ends at once: \(lost.run.outcome) \(lost.run.error ?? "")")

        // Its answer is asked anew, as the person may have updated OpenCode since, and the last one stands where it gives none.
        let program = try stub("opencode-changes", server: false), sh = ChatShell(path: "/bin/zsh", flags: []), plain = ["PATH": "/usr/bin:/bin"]
        let first = await BenchHarness.options("opencode", shell: sh, environment: plain, program: program.path)
        _ = try stub("opencode-changes", server: true)
        let updated = await BenchHarness.options("opencode", shell: sh, environment: plain, program: program.path)
        try manager.removeItem(at: program)
        let silent = await BenchHarness.options("opencode", shell: sh, environment: plain, program: program.path)
        check(first.isEmpty && updated == ["--server"] && silent == updated, "Whether OpenCode works through a server is asked before each run")
    }
}
