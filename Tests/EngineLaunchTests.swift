import Foundation

// Shellstar.command's own functions, run in bash 3.2 as the script has them: which words and variables a harness gets.
// Nothing else of the script runs, and no harness.

extension Tests {
    /// Some of the launcher script's functions and lines, by how each begins, with `body` after them, as /bin/bash runs it.
    static func scriptPart(_ parts: [String], _ body: String, environment: [String: String] = [:]) throws -> (output: String, errors: String) {
        let script = try String(contentsOfFile: "Shellstar.command", encoding: .utf8)
        var text = ""
        for part in parts {
            guard let start = script.range(of: "\n" + part) else { fatalError("The launcher has no \(part)") }
            // A function to its closing brace, a list to its closing bracket, and one of a single line to its end.
            let rest = script[start.lowerBound...], line = rest.dropFirst().prefix { $0 != "\n" }
            let end = line.hasSuffix("}") || line.hasSuffix(")") ? line.endIndex : rest.range(of: part.hasSuffix("(") ? ")\n" : "\n}\n")!.upperBound
            text += rest[..<end] + "\n"
        }
        let process = Process(), out = Pipe(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", text + body]
        process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "en_US.UTF-8"].merging(environment) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = errors
        try process.run()
        let said = out.fileHandleForReading.readDataToEndOfFile(), complaints = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(decoding: said, as: UTF8.self), String(decoding: complaints, as: UTF8.self))
    }

    static func launchScript() throws {
        // MARK: No cloud provider wins over the engine

        let listed = try scriptPart(["CLAUDE_PROVIDERS=("], "printf '%s\\n' \"${CLAUDE_PROVIDERS[@]}\"").output.split(separator: "\n").map(String.init)
        check(listed == ClaudeSettings.providers, "The launcher script's list of cloud providers is the app's: \(listed)")
        check(ClaudeSettings.providers.allSatisfy(ClaudeSettings.elsewhere.contains) && ClaudeSettings.providers.allSatisfy(ClaudeSettings.matters),
              "and the warning about Claude Code's settings knows each of them")
        for (tool, left) in [("claude", "0"), ("codex", "\(ClaudeSettings.providers.count)")] {
            let count = try scriptPart(["CLAUDE_PROVIDERS=(", "engine_only() {"], "TOOL=\(tool); engine_only; env | grep -c '^CLAUDE_CODE_USE_'",
                                     environment: Dictionary(uniqueKeysWithValues: ClaudeSettings.providers.map { ($0, "1") })).output
            check(count == left + "\n", "\(tool) starts with \(left) of the variables that choose a cloud provider: \(count)")
        }

        // MARK: A folder's words in the Chat view

        /// The words that reach the harness, and those the app is told were left out.
        func words(_ tool: String, _ given: [String], piped: Bool = true) throws -> (kept: [String], left: String) {
            let body = "PIPED=\(piped ? 1 : 0); INSTRUCTION_WORDS=(); POST_WORDS=(\(given.map(TerminalApp.quoted).joined(separator: " ")))\n"
                + "acp_folder_words \(tool); ((${#POST_WORDS[@]})) && printf '%s\\n' \"${POST_WORDS[@]}\""
            let (output, errors) = try scriptPart(["acp_folder_words() {"], body)
            return (output.split(separator: "\n").map(String.init),
                    errors.hasPrefix(AcpEngine.leftOutMark) ? String(errors.dropFirst(AcpEngine.leftOutMark.count + 1).dropLast()) : errors)
        }
        // Each harness's words that have its tools run without asking, whatever the composer says.
        let unasked: [(String, [String])] = [
            ("claude", ["--dangerously-skip-permissions"]), ("claude", ["--permission-mode", "bypassPermissions"]),
            ("claude", ["--permission-mode=bypassPermissions"]), ("claude", ["--permission-prompt-tool", "mcp__own__yes"]),
            ("codex", ["--yolo"]), ("codex", ["--dangerously-bypass-approvals-and-sandbox"]), ("codex", ["--full-auto"]),
            ("codex", ["-a", "never"]), ("codex", ["--sandbox=danger-full-access"]),
            ("copilot", ["--yolo"]), ("copilot", ["--allow-all"]), ("copilot", ["--allow-all-tools"]), ("copilot", ["--allow-all-paths"]),
            ("copilot", ["--allow-all-urls"]), ("copilot", ["--autopilot"]), ("copilot", ["--mode", "autopilot"]),
            ("qwen", ["--yolo"]), ("qwen", ["-y"]), ("qwen", ["--approval-mode", "yolo"]), ("qwen", ["--approval-mode=yolo"]),
            ("omp", ["--yolo"]), ("omp", ["--auto-approve"]), ("omp", ["--approval-mode", "yolo"]),
            ("vibe", ["--auto-approve"]), ("hermes", ["--yolo"]), ("goose", ["--yolo"]), ("opencode", ["--yolo"]),
        ]
        for (tool, some) in unasked {
            let (kept, left) = try words(tool, some)
            check(kept.isEmpty && left == some.joined(separator: " "),
                  "\(tool): \(some.joined(separator: " ")) from Launch Options doesn't reach the Chat view, which says so: \(kept) \(left)")
            check(try words(tool, some, piped: false).kept == some, "\(tool): and it stays in the terminal")
        }
        let (claude, left) = try words("claude", ["--allowedTools", "Bash(git:*)", "Edit", "--continue", "--add-dir", "../a", "../b", "--resume", "x", "--verbose"])
        check(claude == ["--allowedTools", "Bash(git:*)", "Edit", "--add-dir", "../a", "../b", "--verbose"] && left == "--continue --resume x",
              "claude: rules for single tools and options with many values stay whole: \(claude) \(left)")
        check(try words("codex", ["-c", "model_reasoning_effort=high", "--enable", "x", "--search", "--config=a=b"])
              == (["-c", "model_reasoning_effort=high", "--enable", "x", "--config=a=b"], "--search"),
              "codex: its app-server gets the settings it takes, and none of the words that would keep it from starting")
        check(try words("copilot", ["--allow-tool", "shell(git:*)"]).kept == ["--allow-tool", "shell(git:*)"], "copilot: a rule for one tool stays")
        check(ChatLaunch.leftOut("shellstar-left-out: --yolo", harness: "codex")?.text
              == "Codex started without some of this folder's launch options, which its Chat view does not take: --yolo"
              && ChatLaunch.leftOut("shellstar-left-out: ", harness: "codex") == nil && ChatLaunch.leftOut("--yolo", harness: "codex") == nil,
              "and the chat says which words were left out")

        // MARK: Long instructions

        let long = String(repeating: "Vrstica čšž \"$HOME\" `x` \\\n", count: 9_000), given = ["--append-system-prompt=" + long + "end", "--two", " three "]
        let clock = ContinuousClock(), began = clock.now
        let read = try scriptPart(["instruction_words() {"], "EMBEDDED=1; instruction_words; printf '%s\\036' \"${INSTRUCTION_WORDS[@]}\"; printf '%s' \"${SHELLSTAR_INSTRUCTION_WORDS-unset}\"",
                                environment: ["SHELLSTAR_INSTRUCTION_WORDS": given.joined(separator: "\u{1E}")]).output
        check(read.components(separatedBy: "\u{1E}") == given + ["unset"], "The project's instructions reach the harness word for word, \(long.utf8.count) bytes of them")
        check(clock.now - began < .seconds(3), "and are read in no time: \(clock.now - began)")
    }

    /// Ollama's cloud models with Block Internet, what a chat's start tells Ollama and Claude Code, and Ollama's log.
    static func launchFenced(_ temp: URL) async throws {
        let fm = FileManager.default, dir = temp.appendingPathComponent("launch-fenced"), bin = dir.appendingPathComponent("bin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["ollama", "claude", "codex"] {
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: bin.appendingPathComponent(name))
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bin.appendingPathComponent(name).path)
        }
        let stub = try StubServer()
        defer { stub.stop() }
        stub.answers.withLock {
            $0["GET /api/version"] = (200, #"{"version":"0.40.22"}"#)
            $0["GET /api/tags"] = (200, #"""
            {"models":[
              {"name":"big:120b-cloud","remote_model":"big:120b","remote_host":"https://ollama.com:443","size":384,
               "capabilities":["completion","tools"],"details":{"family":"gptoss","context_length":131072}},
              {"name":"small:latest","size":5000000000,"digest":"sha256:f1","capabilities":["completion","tools"],
               "details":{"family":"llama","context_length":131072}}]}
            """#)
            $0["GET /api/ps"] = (200, #"{"models":[]}"#)
            $0["POST /api/show"] = (200, "{}")
            $0["POST /api/generate"] = (200, #"{"done":true}"#)
        }
        let engine = OllamaEngine(base: URL(string: "http://127.0.0.1:\(stub.port)")!, helper: "/nowhere", folder: dir)
        let open = ["PATH": bin.path + ":/usr/bin:/bin", "HOME": dir.path, "SHELLSTAR_OLLAMA": bin.appendingPathComponent("ollama").path]
        let fenced = open.merging([EngineRun.fencedVariable: "1"]) { $1 }
        func step(_ words: [String], _ values: [String: String]) async -> EngineRun.Step {
            await EngineRun.step(["launch"] + words, engine: engine, store: Store(dir), environment: values, here: dir.path)
        }
        let why = "big:120b-cloud runs at ollama.com, and Block Internet is on for this chat. Choose a model on this Mac, or turn Block Internet off."
        for words in [["claude", "--model", "big:120b-cloud"], ["claude", "--model", "small:latest", "--haiku", "big:120b-cloud"],
                      ["claude", "--model", "small:latest", "--", "--model=big:120b-cloud"], ["codex", "--model", "small:latest", "--", "-m", "big:120b-cloud"],
                      ["codex", "--model", "small:latest", "--", "-c", "model=\"big:120b-cloud\""], ["codex", "--model", "small:latest", "--", "-m", "own/big:120b-cloud"]] {
            let kept = await step(words, fenced)
            check(kept == .say(why, 1), "With Block Internet no chat starts on a model that runs elsewhere: \(words.joined(separator: " "))")
        }
        let unlisted = await step(["claude", "--model", "small:latest", "--", "--model", "other:cloud"], fenced)
        check(unlisted == .say(why.replacingOccurrences(of: "big:120b-cloud", with: "other:cloud"), 1), "nor on a cloud model that Ollama's list doesn't have yet")
        check(!stub.asked.withLock { $0 }.contains("POST /api/generate"), "and nothing is loaded for a chat that doesn't start")
        guard case .become = await step(["claude", "--model", "big:120b-cloud"], open) else { return check(false, "Without Block Internet a cloud model starts") }

        stub.queued.withLock {
            $0["GET /api/ps"] = [(200, #"{"models":[]}"#), (200, #"{"models":[{"name":"small:latest","size":5000000000,"context_length":65536}]}"#)]
        }
        stub.bodies.withLock { $0 = [] }
        guard case .become(_, let words, let values) = await step(["claude", "--model", "small:latest", "--", "-p", "is big:120b-cloud any good? a=b"], fenced)
        else { return check(false, "With Block Internet a model on this Mac starts, whatever the message speaks of") }
        check(words == ["launch", "claude", "--model", "small:latest", "--", "-p", "is big:120b-cloud any good? a=b"] && values[EngineRun.fencedVariable] == nil,
              "With Block Internet a model on this Mac starts, and the harness isn't told of the variable")
        check(values["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] == "65536", "Claude Code is told the window Ollama gave the model: \(values["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] ?? "nothing")")
        let sent = stub.bodies.withLock { $0 }
        check(sent.contains { $0.contains("small:latest") } && !sent.contains { $0.contains("keep_alive") }, "A chat's own load leaves it to Ollama how long the model stays: \(sent)")

        // Only the script says it, for a chat it puts in the sandbox, whatever the person's shell files have set.
        func told(_ environment: [String: String], _ parts: String = "EMBEDDED=1; net_fence") throws -> String {
            try scriptPart(["net_fence() {"], parts + "; printf '%s %s' \"${#NET_FENCE[@]}\" \"${SHELLSTAR_FENCED-unset}\"", environment: environment).output
        }
        check(try told(["SHELLSTAR_BLOCK_PROFILE": "x", "SHELLSTAR_FENCED": "0"]) == "3 unset" && told(["SHELLSTAR_FENCED": "1"]) == "0 unset",
              "What a shell file says of the sandbox counts for nothing")

        let log = dir.appendingPathComponent("ollama.log"), before = dir.appendingPathComponent("ollama.log.1")
        try Data("older".utf8).write(to: before)
        try Data(count: 100).write(to: log)
        EngineRun.setAside(log, limit: 100)
        check(fm.fileExists(atPath: log.path) && fm.contents(atPath: before.path) == Data("older".utf8), "Ollama's log goes on while it is small")
        try Data(count: 101).write(to: log)
        EngineRun.setAside(log, limit: 100)
        check(!fm.fileExists(atPath: log.path) && fm.contents(atPath: before.path)?.count == 101, "One that has grown large begins anew, and only the last one is kept")
    }
}
