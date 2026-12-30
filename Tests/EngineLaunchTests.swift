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

    /// ripgrep for OpenCode's searches in a chat that can't fetch it: where the app finds one, what the launch says, and what
    /// the script makes of it once it knows the person's `PATH`.
    static func launchSearch(_ temp: URL) throws {
        let fm = FileManager.default, root = temp.appendingPathComponent("search"), caches = root.appendingPathComponent("cache"), none = root.appendingPathComponent("none")
        func program(_ path: String) throws {
            let file = root.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh\necho \(path)\n".utf8).write(to: file)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        // Only OpenCode 2 has run on this Mac: its copy is where 1.x does not look.
        try program("cache/opencode/bin/ripgrep/15.1.0-aarch64-apple-darwin/rg")
        guard let word = OpenCodeSearch.word(version: "1.19.6", caches: caches) else { return check(false, "OpenCode's search has a ripgrep to use") }
        check(word.hasSuffix("/cache/opencode/bin/ripgrep/15.1.0-aarch64-apple-darwin"), "OpenCode 1 is given the ripgrep that OpenCode 2 has unpacked: \(word)")
        check(OpenCodeSearch.word(version: "1.19.6", caches: none) == OpenCodeSearch.missing && OpenCodeSearch.missing.contains("brew install ripgrep") && printable(OpenCodeSearch.missing),
              "Where this Mac has none, the chat says so, and what to do")
        check(OpenCodeSearch.word(version: "2.6.6", caches: none) == nil && OpenCodeSearch.word(version: "2.6.6", caches: caches) == word, "OpenCode 2 takes one that is there too, and brings its own along where there is none")
        check(OpenCodeSearch.word(version: nil, caches: none) == nil && OpenCodeSearch.word(version: nil, caches: caches) == word, "Of a version that isn't known nothing is claimed")

        // The launch: only OpenCode's, and only for a chat that can't fetch it.
        let project = root.appendingPathComponent("project"), script = root.appendingPathComponent("script")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        try program("script")
        var setup = ChatSetup()
        setup.script = { [path = script.path] in path }
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TMPDIR": root.path + "/", OpenCodeSearch.variable: "left over"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        setup.instructions = { _, _, _ in [:] }
        setup.kept = { _ in false }
        setup.search = { word }
        func given(_ tool: String, _ switches: NetSwitches) throws -> String? {
            let list = try ChatLaunch.make(mode: .new, path: project.path, model: "m", tool: tool, switches: switches, setup: setup).environment
            return list.first { $0.hasPrefix(OpenCodeSearch.variable + "=") }.map { String($0.dropFirst(OpenCodeSearch.variable.count + 1)) }
        }
        let blocked = NetSwitches(blocked: true, quiet: false)
        check(try given("opencode", blocked) == word && given("opencode", NetSwitches()) == nil && given("codex", blocked) == nil,
              "Only an OpenCode chat that can't fetch it is told, and nothing comes in from elsewhere")

        // The script, in a chat of the window's.
        try program("bin/rg")
        func ran(_ word: String, path: String, piped: Bool = false, embedded: Bool = true) throws -> (path: String, lacks: String, said: String, left: String) {
            let body = "EMBEDDED=\(embedded ? 1 : 0); PIPED=\(piped ? 1 : 0); search_path; printf '%s\\036%s\\036%s' \"$PATH\" \"$SEARCH_LACKS\" \"${SHELLSTAR_SEARCH-gone}\""
            let (output, errors) = try scriptPart(["whole_paths() {", "search_path() {"], body, environment: ["PATH": path, OpenCodeSearch.variable: word])
            let parts = output.components(separatedBy: "\u{1E}")
            return (parts[0], parts.count > 1 ? parts[1] : "", errors, parts.count > 2 ? parts[2] : "")
        }
        let plain = "/usr/bin:/bin", with = root.path + "/bin:" + plain
        let found = try ran(word, path: plain)
        check(found == (plain + ":" + word, "", "", "gone"), "Without one on the PATH the folder goes to its end: \(found)")
        check(try ran(word, path: with) == (with, "", "", "gone") && ran(OpenCodeSearch.missing, path: with) == (with, "", "", "gone"), "The person's own comes first, and then nothing is said")
        check(try ran(word, path: "bin:" + plain).path == "bin:" + plain + ":" + word, "One that is only in the folder a program happens to be in does not count")
        check(try ran(none.path, path: plain).path == plain, "A folder that has none any more is not added")
        check(try ran(OpenCodeSearch.missing, path: plain) == (plain, OpenCodeSearch.missing, "", "gone"), "What is missing stands in the card of a chat in its terminal")
        let told = try ran(OpenCodeSearch.missing, path: plain, piped: true)
        check(told == (plain, "", "shellstar-note: " + OpenCodeSearch.missing + "\n", "gone")
              && ChatLaunch.note(String(told.said.dropLast())) == ChatNote(level: .info, text: OpenCodeSearch.missing) && ChatLaunch.note("note: x") == nil,
              "and in the Chat view as the chat begins")
        check(try ran(word, path: plain, embedded: false) == (plain, "", "", "gone"), "A chat in Terminal, which can be neither, is left as it is")
    }

    /// The harness's stand-in: what it hands on, what the harness runs under, and that nothing starts without it when it has to.
    static func launchStandIn(_ temp: URL) async throws {
        let fm = FileManager.default, made = temp.appendingPathComponent("stand-in")
        try fm.createDirectory(at: made, withIntermediateDirectories: true)
        // A profile knows a file by its real path alone.
        let dir = URL(fileURLWithPath: try made.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath ?? made.path)
        let bin = dir.appendingPathComponent("bin"), kept = dir.appendingPathComponent("kept"), outside = dir.appendingPathComponent("outside")
        for folder in [bin, kept] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        func program(_ name: String, _ text: String) throws {
            try Data(("#!/bin/sh\n" + text).utf8).write(to: bin.appendingPathComponent(name))
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bin.appendingPathComponent(name).path)
        }
        // A harness says its name, its words and what it was given, and tries to write outside. One that starts it gives it variables.
        for name in ["claude", "codex", "vibe", "vibe-acp", "vibe-app-server"] {
            try program(name, #"""
            printf '%s|' "${0##*/}" "$@"; printf 'KEEP=%s GONE=%s OWN=%s\n' "$KEEP" "${GONE-none}" "$OWN"
            [ "$PATH" = "$GIVEN" ] && printf 'path '; ( : > "$OUTSIDE" ) 2>/dev/null && echo out || echo in
            """#)
        }
        try program("starter", "KEEP=starter GONE=starter OWN=starter exec \"$@\"\n")
        let profile = dir.appendingPathComponent("a profile.sb"), path = bin.path + ":/usr/bin:/bin"
        try Data("(version 1)(allow default)(deny file-write* (literal \"\(outside.path)\"))".utf8).write(to: profile)
        let trial = #"if { : > "$1" } 2>/dev/null; then echo 'does not hold' >&2; exit 78; fi; shift; exec "$@""#
        func under(_ target: String) -> [String] { ["/usr/bin/sandbox-exec", "-f", profile.path, "/bin/zsh", "-fc", trial, "zsh", target] }
        func started(_ engine: String, _ tool: String, as name: String? = nil, wrap: [String] = [], sets: [String] = [], piped: Bool = false,
                     words: [String] = [], temporary: String? = nil) throws -> String {
            func list(_ words: [String]) -> String { "(" + words.map(TerminalApp.quoted).joined(separator: " ") + ")" }
            let body = """
            OMLX_CLI=/x/omlx-cli; ENGINE=\(engine); PIPED=\(piped ? 1 : 0); PIPE_WORDS=(\(!piped ? "" : words == VibeLeft.words || name == "vibe-app-server" ? "app-server" : "acp")); STAND_IN=""
            LAUNCHER=(\(engine == "omlx" ? "/x/omlx-cli" : "/x/Launcher --run \(engine)")); STAND_WRAP=\(list(wrap)); STAND_SETS=\(list(sets))
            if ! stand_in \(tool); then echo refused; exit; fi
            ( clear_of_project /x; starter \(([name ?? tool] + words).map(TerminalApp.quoted).joined(separator: " ")); echo "status $?" )
            drop_stand_in
            """
            return try scriptPart(["runs_omlx() {", "whole_paths() {", "clear_of_project() {", "stand_in() {", "drop_stand_in() {"], body,
                                  environment: ["PATH": path, "GIVEN": path, "TMPDIR": temporary ?? kept.path, "KEEP": "person", "OUTSIDE": outside.path]).output
        }
        let awkward = "a 'b' \"c\" \\ čš $HOME `x`\n two\n"
        for engine in ["omlx", "ollama", "endpoint"] {
            check(try started(engine, "claude", words: ["-p", "a  b", ""]) == "claude|-p|a  b||KEEP=starter GONE=starter OWN=starter\npath out\nstatus 0\n",
                  "\(engine): the harness gets its words, the variables it was given and the person's own PATH")
            try? fm.removeItem(at: outside)
            let said = try started(engine, "claude", wrap: under(outside.path), sets: ["KEEP=" + awkward, "GONE", "OWN="], words: ["-p", "a  b", ""])
            check(said == "claude|-p|a  b||KEEP=\(awkward) GONE=none OWN=\npath in\nstatus 0\n" && !fm.fileExists(atPath: outside.path),
                  "\(engine): under a profile, with variables of its own, whatever they hold, that win over the launcher's: \(said)")
        }
        let free = kept.appendingPathComponent("free")
        check(try started("ollama", "codex", wrap: under(free.path)) == "status 78\n" && fm.fileExists(atPath: free.path),
              "A sandbox that does not hold starts no harness, and says so with its status")
        try? fm.removeItem(at: free)
        for (engine, name, words) in [("omlx", "vibe", ["--agent", "acp"]), ("ollama", "vibe-acp", []), ("omlx", "vibe", VibeLeft.words), ("ollama", "vibe-app-server", [])] {
            let said = try started(engine, "vibe", as: name, wrap: under(outside.path), piped: true, words: words)
            let own = words == VibeLeft.words ? "vibe-app-server" : name == "vibe" ? "vibe-acp" : name
            check(said == own + "|KEEP=starter GONE=starter OWN=starter\npath in\nstatus 0\n", "\(engine): Mistral Vibe's agent, a program of its own, is under it too: \(said)")
        }
        check(try started("ollama", "goose", wrap: under(outside.path)) == "status 127\n", "A harness that isn't there is not looked for elsewhere, out of the sandbox")
        check(try started("omlx", "claude", wrap: under(outside.path), temporary: "/nowhere") == "refused\n"
              && started("ollama", "claude", sets: ["A=1"], temporary: "/nowhere") == "refused\n", "One that cannot get what it is to start with is not started")
        check(try fm.contentsOfDirectory(atPath: kept.path).isEmpty, "and no stand-in stays behind")

        // oMLX tells Mistral Vibe the window and not where to compact: the script does, and at the same point as the app's recipe.
        for window in [13_000, 16_384, 40_960, 81_905, 131_072, 262_144, 1_048_576] {
            let at = try scriptPart(["vibe_at() {"], "vibe_at \(window)", environment: ["PATH": path]).output.trimmingCharacters(in: .whitespacesAndNewlines)
            check(at == (window < 13_334 ? "" : String(Recipe.vibeCompacts(window))), "The script has Vibe compact where the app has it, with a window of \(window): \(at)")
        }
        check(try scriptPart(["vibe_at() {"], "vibe_at -", environment: ["PATH": path]).output.isEmpty && scriptPart(["vibe_at() {"], "vibe_at 1048576", environment: ["PATH": path, "VIBE_AUTO_COMPACT_THRESHOLD": "90000"]).output.isEmpty,
              "not without a known window, and not over a figure of the person's own")

        // The app's helper keeps Codex's own instructions by its program, so it asks the program and not a stand-in.
        let stand = dir.appendingPathComponent("shellstar-start.abc"), asked = dir.appendingPathComponent("asked")
        let values = EngineRun.beyondStandIn(["PATH": stand.path + ":" + path, "HOME": dir.path])
        check(values == ["PATH": path, "HOME": dir.path] && EngineRun.beyondStandIn(["HOME": "x"]) == ["HOME": "x"], "The stand-in's folder is known by its name")
        let stub = try StubServer()
        defer { stub.stop() }
        stub.answers.withLock {
            $0["GET /api/version"] = (200, #"{"version":"0.40.22"}"#)
            $0["GET /api/tags"] = (200, #"{"models":[{"name":"small:latest","size":5000000000,"capabilities":["completion","tools"],"details":{"family":"llama","context_length":131072}}]}"#)
            $0["GET /api/ps"] = (200, #"{"models":[{"name":"small:latest","size":5000000000,"context_length":65536}]}"#)
        }
        try fm.createDirectory(at: stand, withIntermediateDirectories: true)
        try program("codex", "echo program >> '\(asked.path)'\n")
        try Data("#!/bin/sh\necho stand-in >> '\(asked.path)'\n".utf8).write(to: stand.appendingPathComponent("codex"))
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stand.appendingPathComponent("codex").path)
        let step = await EngineRun.step(["launch", "codex", "--model", "small:latest"],
                                        engine: OllamaEngine(base: URL(string: "http://127.0.0.1:\(stub.port)")!, helper: "/nowhere", folder: dir),
                                        store: Store(dir), environment: ["PATH": stand.path + ":" + path, "HOME": dir.path], here: dir.path)
        guard case .become(let becomes, _, _) = step else { return check(false, "Codex starts through its stand-in: \(step)") }
        let who = (try? String(contentsOf: asked, encoding: .utf8)) ?? ""
        check(becomes == stand.appendingPathComponent("codex").path && who.contains("program") && !who.contains("stand-in"),
              "The helper starts Codex through its stand-in, and reads its instructions from the program: \(becomes) \(who)")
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
