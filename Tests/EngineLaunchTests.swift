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
}
