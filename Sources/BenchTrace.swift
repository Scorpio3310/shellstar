import Foundation

/// Tool calls, and the ways they went wrong. A malformed call and an edit that did not apply are the harness's and
/// the model's failures; a command that exited with an error is not one: running failing tests is how work goes.
struct BenchTools: Equatable, Sendable, Codable {
    var calls = 0
    /// Every call that came back as an error, but for a command that exited with one.
    var errors = 0
    /// Bad JSON, an unknown tool, arguments that do not fit the tool.
    var invalid = 0
    /// An edit whose text was not found, was ambiguous, or met a file that had changed.
    var editFailed = 0
    /// A shell command that exited with an error.
    var commandFailed = 0
    /// Refused for want of permission: a setup error, with every permission given.
    var denied = 0
    /// Each tool by its name: its calls, and those that came back as an error, but for a command that exited with one, a
    /// call the tool could not take, and a file or a tool that there isn't. Nil where the harness does not say each call, and in a result from before it was kept.
    var each: [String: Use]?
    struct Use: Equatable, Sendable, Codable {
        var calls = 0
        var failed = 0
        /// The last error's first line.
        var error: String?
    }
}

/// The tokens a harness says it used. Nil where it does not say.
struct BenchTokens: Equatable, Sendable, Codable {
    /// Prompt tokens not read from the cache.
    var input: Int?
    var cacheRead: Int?
    var cacheWrite: Int?
    var output: Int?
    /// Requests to the model.
    var calls: Int?
    /// Every prompt token, cached or not.
    var prompt: Int? {
        guard input != nil || cacheRead != nil || cacheWrite != nil else { return nil }
        return (input ?? 0) + (cacheRead ?? 0) + (cacheWrite ?? 0)
    }
}

/// One thing the agent did, as the window lists it while a run works and in its detail afterwards.
struct BenchStep: Equatable, Sendable, Codable {
    enum Kind: String, Sendable, Codable { case ran, edited, read, searched, tool, error }
    var kind: Kind
    var text: String
    /// What came of it: "exit 1", "not applied", the error.
    var result = ""
    var failed = false
    /// Seconds since the run started, when the step was seen.
    var at: Double? = nil
    /// Whether it ran the task's visible tests, as its `testCommands` say. Nil for any other step.
    var test: Bool? = nil
}

/// What a harness's own stream says about a run, in one form for every harness. Lenient: a line that is not JSON,
/// or an event it does not know, is passed over, and a figure that is not there stays nil, never 0.
struct BenchTrace: Equatable, Sendable, Codable {
    var harness: String
    /// Lines that were JSON, and lines that were not: oMLX's own words, a shell's.
    var events = 0
    var noise = 0
    /// The first lines that were not JSON: where oMLX's launcher says why it could not start a harness.
    var notes: [String] = []
    var reported = BenchTokens()
    /// The first request's prompt: the harness's system prompt and tools, which a local model reads before any task.
    var firstPrompt: Int?
    /// The largest prompt of one request: how much of the context window the run needed.
    var largestPrompt: Int?
    var tools = BenchTools()
    var retries = 0
    var compactions = 0
    var turns: Int?
    /// The harness's own word for how it ended: "success", "error_max_turns", "stop", "error".
    var stop: String?
    /// Whether its last event came: a result, an end.
    var finished = false
    /// Whether it said it ended in an error.
    var failed = false
    var error: String?
    /// The HTTP status of the error, where it says.
    var errorStatus: Int?
    /// Seconds from the start to the first event that carried usage: the first reply.
    var firstReply: Double?
    var steps: [BenchStep] = []
    /// The end of what the model wrote last, at most `BenchNotes.mostWords` characters, and whether that was its thinking.
    /// Nil where the stream does not say it.
    var words: String? = nil
    var thinking: Bool? = nil
    /// Whether its steps are only what it says as it ends, one for each tool it used, and not each call: OpenClaw's.
    /// What it ran, and how often, is not known.
    var summary = false
    /// Times it ran the visible tests, of every step, kept or not.
    var testRuns = 0
    /// Times it made the same tool call, with the same arguments, three times in a row. A longer row counts once.
    var loops = 0

    /// Steps kept in a result. The window shows the newest.
    static let kept = 400

    /// How the run used the visible tests. `finished` says whether it ended of itself, neither stopped nor out of
    /// time or turns. `aimsRed` says the task asks for a test that fails on the code as it is, where tests that end
    /// red are what it should leave, so it is never done while red.
    func testUse(finished: Bool, aimsRed: Bool = false) -> BenchTestUse {
        var use = BenchTestUse(runs: testRuns)
        if let last = steps.last(where: { $0.test == true }), !last.result.isEmpty { use.endedGreen = !last.failed }
        use.doneWhileRed = !aimsRed && use.endedGreen == false && finished && self.finished && !failed
        if aimsRed { use.aimsRed = true }
        return use
    }

    /// Whether the stream says that the last reply ended at its limit of tokens, not of itself.
    var cutOff: Bool { Self.cutOff(stop) }
    static func cutOff(_ stop: String?) -> Bool { stop == "length" || stop == "max_tokens" }
    /// Whether the error says the engine ran out of memory: oMLX's memory guard answers 507, or says so.
    var memory: Bool {
        if errorStatus == 507 { return true }
        guard let error = error?.lowercased() else { return false }
        return error.contains("out of memory") || error.contains("memory guard") || error.contains("insufficient memory")
            || error.contains("memory limit") || error.contains("not enough memory")
    }
}

/// Reads one harness's stream, line by line, as it comes. Each harness has its own events; what they mean is
/// written down from the recorded streams in Tests/BenchFixtures.
struct BenchParser: Sendable {
    private(set) var trace: BenchTrace
    private let kind: String
    /// Tool calls by their id: the tool, and what it was asked.
    private var pending: [String: (name: String, step: Int)] = [:]
    /// Claude Code sends one event for each part of a reply, all with the reply's id.
    private var replies = Set<String>()
    private var opencodeError = false
    /// Vibe's tool calls, by id: an effect's entry comes again as it settles. Goose's calls it could not read, whose
    /// answer is not counted again. Copilot CLI's, which come in the model's message and again as they start.
    private var vibeCalls = Set<String>()
    /// Whether Vibe's last entry was the model's own message, which it settled.
    private var vibeEnded = false
    /// Copilot CLI's requests answered and the tokens they wrote, by its messages, for when it gives no usage of its own.
    private var copilotCalls = 0
    private var copilotOutput: Int?
    /// The task's `testCommands`.
    private let tests: [String]
    /// The last tool call, and how many times in a row it came.
    private var lastCall: String?
    private var row = 0
    /// The lines of OpenClaw's document so far, until it closes.
    private var gathered: String?
    /// Goose's reply so far, which comes a few tokens at a time, all with the message's id.
    private var gooseReply: (id: String, text: String) = ("", "")
    /// Whether OpenCode's step under way has said anything: it does not show its thinking.
    private var opencodeSaid = false
    /// The run's folder, which a command need not name: a harness that begins each with `cd` and the folder's long path
    /// would leave no room for the command.
    private let folder: String?

    init(harness: String, tests: [String] = [], folder: String? = nil) {
        kind = harness
        self.folder = folder
        trace = BenchTrace(harness: harness)
        trace.summary = harness == "openclaw"
        self.tests = tests
    }

    /// Events that only repeat what is coming, many times over: Pi sends the whole reply so far with every token, and
    /// Copilot CLI each token of the reply, of its reasoning and of a tool's call, which its whole message has again.
    /// They are not kept, so that a run's log stays small.
    static func repeats(_ line: Substring) -> Bool {
        let head = line.prefix(48)
        return head.hasPrefix(#"{"type":"message_update""#) || head.hasPrefix(#"{"type":"tool_execution_update""#)
            || head.hasPrefix(#"{"type":"assistant.message_delta""#) || head.hasPrefix(#"{"type":"assistant.reasoning_delta""#)
            || head.hasPrefix(#"{"type":"assistant.tool_call_delta""#) || head.hasPrefix(#"{"type":"assistant.streaming_delta""#)
    }

    mutating func feed(_ line: Substring, at seconds: Double = 0) {
        if kind == "openclaw", gather(line, at: seconds) { return }
        let text = line.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("{"), let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let type = object["type"] as? String else {
            Self.noise(text, in: &trace)
            return
        }
        trace.events += 1
        switch kind {
        // Qwen Code's stream is Claude Code's, and Oh My Pi's is Pi's.
        case "claude", "qwen": claude(type, object, at: seconds)
        case "opencode": opencode(type, object, at: seconds)
        case "pi", "omp": pi(type, object, at: seconds)
        case "codex": codex(type, object, at: seconds)
        case "goose": goose(type, object, at: seconds)
        case "vibe": vibe(type, object, at: seconds)
        case "copilot": copilot(type, object, at: seconds)
        case "oracle": oracle(type, object, at: seconds)
        default: break
        }
    }
    mutating func feed(_ text: String) {
        for line in text.split(whereSeparator: \.isNewline) { feed(line) }
    }

    /// What is known once the stream has ended.
    func finished() -> BenchTrace {
        var result = trace
        switch kind {
        case "openclaw":
            // A document that never closed, cut off as the run was ended, is what any other line is.
            for line in (gathered ?? "").split(whereSeparator: \.isNewline) { Self.noise(line.trimmingCharacters(in: .whitespaces), in: &result) }
        case "opencode":
            // OpenCode has no result event. It ended well when its last step stopped of itself and no error came.
            result.finished = result.stop != nil || opencodeError
            // A reply cut off at its limit is the model's end, not OpenCode's: it exits as well as after any other.
            if opencodeError || (result.stop != nil && result.stop != "stop" && !result.cutOff) { result.failed = true }
        case "pi", "omp":
            if ["error", "aborted"].contains(result.stop ?? "") { result.failed = true }
        case "vibe":
            // It ended of itself on the model's own message; out of turns, or on an error, it ended too.
            if vibeEnded || result.failed || result.stop != nil { result.finished = true }
            if vibeEnded && result.stop == nil && !result.failed { result.stop = "completed" }
        case "copilot":
            // Without its usage, its messages say how many requests were answered and what they wrote.
            if result.reported.calls == nil && copilotCalls > 0 {
                result.reported.calls = copilotCalls
                result.reported.output = copilotOutput
            }
        default: break
        }
        if result.steps.count > BenchTrace.kept { result.steps = Array(result.steps.suffix(BenchTrace.kept)) }
        return result
    }

    // MARK: Shared

    /// A line that is not an event: oMLX's own words, a shell's. The first are kept, for why a harness did not start.
    private static func noise(_ text: String, in trace: inout BenchTrace) {
        guard !text.isEmpty else { return }
        trace.noise += 1
        if trace.notes.count < 8 { trace.notes.append(line(text, 200)) }
    }

    private mutating func call(prompt: Int?, at seconds: Double) {
        trace.reported.calls = (trace.reported.calls ?? 0) + 1
        guard let prompt, prompt > 0 else { return }
        if trace.firstPrompt == nil { trace.firstPrompt = prompt }
        trace.largestPrompt = max(trace.largestPrompt ?? 0, prompt)
        if trace.firstReply == nil { trace.firstReply = seconds }
    }
    /// What the model wrote, its reply or its thinking: the last of it is kept.
    private mutating func say(_ text: String?, thinking: Bool = false) {
        guard let text else { return }
        // Some engines leave the mark that ends the thinking at the reply's start.
        let plain = text.replacingOccurrences(of: "</think>", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plain.isEmpty else { return }
        trace.words = plain.count > BenchNotes.mostWords ? "…" + plain.suffix(BenchNotes.mostWords - 1) : plain
        trace.thinking = thinking
    }
    private mutating func add(_ value: Int?, to path: WritableKeyPath<BenchTokens, Int?>) {
        guard let value else { return }
        trace.reported[keyPath: path] = (trace.reported[keyPath: path] ?? 0) + value
    }
    /// A tool call. `input` is what it was asked, for telling a call that repeats; `command` is a shell command's
    /// whole text, for telling a run of the visible tests.
    private mutating func step(_ kind: BenchStep.Kind, _ text: String, at seconds: Double, id: String?, name: String,
                               input: Any? = nil, command: String? = nil) {
        trace.tools.calls += 1
        if self.kind != "oracle" { trace.tools.each = trace.tools.each ?? [:]; trace.tools.each![Self.line(name, 60), default: .init()].calls += 1 }
        var step = BenchStep(kind: kind, text: Self.line(text), at: seconds)
        if let command, Self.runsTests(command, patterns: tests) {
            step.test = true
            trace.testRuns += 1
        }
        trace.steps.append(step)
        if let id { pending[id] = (name, trace.steps.count - 1) }
        let call = name + " " + Self.signature(input ?? text)
        if call == lastCall {
            row += 1
            if row == 3 { trace.loops += 1 }
        } else {
            lastCall = call
            row = 1
        }
    }
    /// The same call's arguments give the same words, whatever the order of their keys.
    static func signature(_ input: Any) -> String {
        if let text = input as? String { return text }
        guard JSONSerialization.isValidJSONObject(input),
              let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .fragmentsAllowed]) else {
            return String(describing: input)
        }
        return String(decoding: data, as: UTF8.self)
    }
    /// A shell command's whole text, from a tool's arguments.
    static func command(_ input: [String: Any]) -> String? {
        (input["command"] as? String) ?? (input["cmd"] as? String) ?? (input["command"] as? [String])?.joined(separator: " ")
    }

    /// Whether a shell command runs the visible tests: one of its simple commands holds a pattern's words in their
    /// order, `python3 -B -m unittest discover` for `python3 -m unittest`, and does not only read or show a file,
    /// as `cat check.py` does. A program may be named by its path, `./check.py`, and wrapped in a shell, as Codex's
    /// `/bin/zsh -lc 'npm test'` is.
    static func runsTests(_ command: String, patterns: [String]) -> Bool {
        let wanted = patterns.map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }.filter { !$0.isEmpty }
        guard !wanted.isEmpty else { return false }
        let readers: Set = ["cat", "head", "tail", "less", "more", "sed", "awk", "grep", "egrep", "fgrep", "rg", "wc", "ls", "file", "stat",
                            "nl", "od", "xxd", "echo", "printf", "find", "diff", "git", "vi", "vim", "nano", "open", "which", "type",
                            "command", "man", "touch", "rm", "cp", "mv", "chmod", "mkdir", "apply_patch"]
        let shells: Set = ["sh", "bash", "zsh", "dash"]
        for part in command.components(separatedBy: CharacterSet(charactersIn: ";|&\n()")) {
            var words = part.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`")) }
                .filter { !$0.isEmpty }
            // `CI=1 npm test`, `bash -lc 'npm test'`: what runs is the program after.
            while let first = words.first {
                if first.contains("="), !first.hasPrefix("-") { words.removeFirst(); continue }
                if shells.contains((first as NSString).lastPathComponent), words.count > 1, words[1].hasPrefix("-"), words[1].contains("c") {
                    words.removeFirst(2); continue
                }
                break
            }
            guard let first = words.first, !readers.contains((first as NSString).lastPathComponent) else { continue }
            for pattern in wanted {
                // The pattern's words in their order, the first one where the program is named.
                for start in words.indices where words[start] == pattern[0] || words[start].hasSuffix("/" + pattern[0]) {
                    var rest = pattern.dropFirst()[...]
                    for word in words[(start + 1)...] where word == rest.first { rest = rest.dropFirst() }
                    if rest.isEmpty { return true }
                }
            }
        }
        return false
    }
    /// A tool's result. `exit` is a command's exit status where it is known.
    private mutating func result(of id: String?, name fallback: String = "", error: String?, exit: Int? = nil) {
        let known = id.flatMap { pending.removeValue(forKey: $0) }
        let name = known?.name ?? fallback
        let index = known?.step
        func mark(_ result: String, failed: Bool) {
            guard let index, trace.steps[index].result.isEmpty else { return }
            trace.steps[index].result = result
            trace.steps[index].failed = failed
        }
        if let exit, exit != 0 {
            trace.tools.commandFailed += 1
            mark("exit \(exit)", failed: true)
            return
        }
        guard let error else {
            if let index, trace.steps[index].kind == .ran { mark("exit 0", failed: false) }
            return
        }
        let category = Self.category(name: name, error: error, exit: exit)
        if category == .command {
            trace.tools.commandFailed += 1
            mark("failed", failed: true)
            return
        }
        trace.tools.errors += 1
        // A call that did not fit the tool, an edit whose text was not there, or a file or a tool that there isn't, is the
        // model's: it says nothing of the tool.
        if category == .other || category == .denied, !Self.mistaken(error) {
            trace.tools.each?[Self.line(name, 60)]?.failed += 1
            trace.tools.each?[Self.line(name, 60)]?.error = Self.line(error, 120)
        }
        switch category {
        case .invalid: trace.tools.invalid += 1
        case .edit: trace.tools.editFailed += 1
        case .denied: trace.tools.denied += 1
        case .command, .other: break
        }
        mark(category == .edit ? "not applied" : category == .invalid ? "invalid call" : Self.line(error, 80), failed: true)
    }

    /// An error that a model made by naming a file or a tool that there isn't. A program the tool itself could not start
    /// (`spawn rg ENOENT`) is the tool's.
    static func mistaken(_ error: String) -> Bool {
        let text = error.lowercased()
        if text.contains("spawn") || text.contains("exec") { return false }
        return ["no such file", "enoent", "file not found", "file does not exist", "path does not exist"].contains(where: text.contains)
            || (text.hasPrefix("tool ") && text.contains("not found"))
    }

    enum Category { case invalid, edit, command, denied, other }
    /// What kind of failure a tool's error is, from the tool's name and the error's words.
    static func category(name: String, error: String, exit: Int? = nil) -> Category {
        let tool = name.lowercased(), text = error.lowercased()
        if text.contains("permission") && (text.contains("denied") || text.contains("not granted") || text.contains("requires approval"))
            && !text.contains("operation not permitted") { return .denied }
        let invalid = ["validation failed", "invalid input", "invalid argument", "invalidarguments", "invalid_arguments", "schema",
                       "unknown tool", "no such tool", "no tool named", "unavailable tool", "is not a valid", "missing required", "required parameter",
                       "unexpected parameter", "failed to parse", "could not parse", "malformed", "invalid json", "invalid tool", "invalid call"]
        if invalid.contains(where: text.contains) { return .invalid }
        let edits = ["edit", "multiedit", "write", "patch", "apply_patch", "str_replace", "notebookedit", "file_change", "search_replace",
                     "replace", "write_file", "edit_file", "create"]
        let missed = ["not found", "could not find", "no match", "found multiple", "multiple matches", "matches of the string",
                      "has not been read", "must read", "modified since", "has been modified", "no changes", "oldstring",
                      "old_string", "oldtext", "old text", "is identical", "failed to apply", "did not apply", "rejected"]
        if edits.contains(tool) && missed.contains(where: text.contains) { return .edit }
        if edits.contains(tool) && text.contains("<tool_use_error>") { return .edit }
        if text.contains("<tool_use_error>") { return .invalid }
        if exit != nil || ["bash", "shell", "exec", "exec_command", "command_execution", "run", "run_shell_command", "developer__shell",
                          "execute"].contains(tool) || text.hasPrefix("exit code") { return .command }
        return .other
    }

    /// One line of at most `limit` characters.
    static func line(_ text: String, _ limit: Int = 100) -> String {
        let flat = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return flat.count > limit ? String(flat.prefix(limit - 1)) + "…" : flat
    }
    static func int(_ value: Any?) -> Int? { (value as? NSNumber).map { $0.intValue } }
    static func text(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let parts = value as? [[String: Any]] { return parts.compactMap { $0["text"] as? String }.joined(separator: "\n") }
        return nil
    }

    /// A command as a person at work in the run's folder would have typed it: without the shell that Codex wraps each in,
    /// without a `cd` to where it is already, and with paths from there.
    static func plain(_ command: String, in folder: String?) -> String {
        // The first line is all that is shown; the paths before it can be long.
        var text = String(command.prefix(4000))
        if let shell = text.range(of: #"^\s*/(usr/)?bin/(zsh|bash|sh) -l?c +"#, options: .regularExpression) {
            let inner = text[shell.upperBound...]
            if let quote = inner.first, quote == "'" || quote == "\"" {
                text = String(inner.dropFirst())
                if text.last == quote { text.removeLast() }
                text = quote == "'" ? text.replacingOccurrences(of: #"'\''"#, with: "'").replacingOccurrences(of: #"'"'"'"#, with: "'")
                    : text.replacingOccurrences(of: #"\""#, with: "\"")
            }
        }
        guard let folder, folder.count > 1 else { return text }
        let copy = URL(fileURLWithPath: folder).lastPathComponent
        for run in Set([folder, BenchSandbox.real(folder)]).sorted(by: { $0.count > $1.count }) {
            let work = NSRegularExpression.escapedPattern(for: run), cell = NSRegularExpression.escapedPattern(for: String(run.dropLast(copy.count)))
            text = text.replacingOccurrences(of: work + "/(?=[A-Za-z0-9_.])", with: "", options: .regularExpression)
                .replacingOccurrences(of: work + "/?(?![A-Za-z0-9_.-])", with: ".", options: .regularExpression)
                .replacingOccurrences(of: cell + "(?=[a-z])", with: "../", options: .regularExpression)
        }
        // More than one at times, as `cd . && cd . && ls`.
        while let start = text.range(of: #"^\s*cd\s+(["']?)\.\1\s*(&&|;|\n)\s*"#, options: .regularExpression) { text.removeSubrange(start) }
        return text
    }

    /// The step for a tool and its arguments, in plain words: "Ran `python3 -m unittest`", "Edited pager.py".
    static func describe(_ name: String, _ input: [String: Any], in folder: String? = nil) -> (BenchStep.Kind, String) {
        func path(_ keys: String...) -> String? {
            for key in keys { if let value = input[key] as? String, !value.isEmpty { return (value as NSString).lastPathComponent } }
            return nil
        }
        switch name.lowercased() {
        case "bash", "shell", "exec", "exec_command", "run_shell_command", "developer__shell":
            return (.ran, "Ran `" + line(plain(Self.command(input) ?? "", in: folder), 80) + "`")
        case "edit", "multiedit", "str_replace", "apply_patch", "patch", "replace", "search_replace":
            return (.edited, "Edited " + (path("file_path", "filePath", "path") ?? "a file"))
        case "write", "write_file", "create":
            return (.edited, "Wrote " + (path("file_path", "filePath", "path") ?? "a file"))
        case "read", "view", "cat", "read_file", "read_many_files":
            return (.read, "Read " + (path("file_path", "filePath", "path", "absolute_path") ?? "a file"))
        case "developer__text_editor", "text_editor":
            // Goose's one tool for files: what it does is its `command`.
            let what = path("path") ?? "a file"
            switch input["command"] as? String {
            case "view": return (.read, "Read " + what)
            case "write": return (.edited, "Wrote " + what)
            default: return (.edited, "Edited " + what)
            }
        case "grep", "glob", "find", "ls", "list", "search", "grep_search", "search_file_content", "list_directory", "tree":
            let what = (input["pattern"] as? String) ?? (input["path"] as? String) ?? ""
            return (.searched, "Searched" + (what.isEmpty ? "" : " " + line(plain(what, in: folder), 60)))
        case "execute" where input["code"] is String:
            return (.tool, "Ran a program")
        default:
            return (.tool, "Used " + name)
        }
    }

    // MARK: Claude Code

    private mutating func claude(_ type: String, _ object: [String: Any], at seconds: Double) {
        switch type {
        case "system":
            switch object["subtype"] as? String {
            case "api_retry": trace.retries += 1
            case "compact_boundary": trace.compactions += 1
            default: break
            }
        case "assistant":
            guard let message = object["message"] as? [String: Any] else { return }
            // A reply that never reached the model, as when the engine refused, comes from "<synthetic>".
            let synthetic = (message["model"] as? String) == "<synthetic>"
            let usage = message["usage"] as? [String: Any]
            let prompt = usage.map { (Self.int($0["input_tokens"]) ?? 0) + (Self.int($0["cache_read_input_tokens"]) ?? 0)
                + (Self.int($0["cache_creation_input_tokens"]) ?? 0) }
            // Qwen Code begins a reply with a message of no tokens at all, which no request answered.
            let empty = prompt == 0 && (usage.flatMap { Self.int($0["output_tokens"]) } ?? 0) == 0
            if let id = message["id"] as? String, !synthetic, !empty, replies.insert(id).inserted {
                call(prompt: prompt, at: seconds)
            }
            for case let block as [String: Any] in (message["content"] as? [Any]) ?? [] where !synthetic {
                say(block["text"] as? String)
                say(block["thinking"] as? String, thinking: true)
            }
            for case let block as [String: Any] in (message["content"] as? [Any]) ?? [] where block["type"] as? String == "tool_use" {
                let name = block["name"] as? String ?? "tool", input = block["input"] as? [String: Any] ?? [:]
                let (kind, text) = Self.describe(name, input, in: folder)
                step(kind, text, at: seconds, id: block["id"] as? String, name: name, input: input, command: kind == .ran ? Self.command(input) : nil)
            }
        case "user":
            guard let message = object["message"] as? [String: Any] else { return }
            for case let block as [String: Any] in (message["content"] as? [Any]) ?? [] where block["type"] as? String == "tool_result" {
                let content = Self.text(block["content"]) ?? ""
                let failed = block["is_error"] as? Bool == true
                var exit: Int?
                if failed, content.hasPrefix("Exit code "), let code = Int(content.dropFirst(10).prefix { $0.isNumber }) { exit = code }
                result(of: block["tool_use_id"] as? String, error: failed && exit == nil ? content : nil, exit: exit)
            }
        case "result":
            trace.finished = true
            let subtype = object["subtype"] as? String
            let failed = object["is_error"] as? Bool == true
            let reason = object["terminal_reason"] as? String
            // A run that the engine refused still says "success", with is_error and the reason beside it.
            trace.stop = failed && subtype == "success" ? (reason ?? "error") : subtype
            trace.failed = failed || (subtype.map { $0 != "success" } ?? false)
            trace.turns = Self.int(object["num_turns"])
            trace.errorStatus = Self.int(object["api_error_status"])
            if trace.failed {
                trace.error = (object["api_error"] as? String) ?? (object["result"] as? String).map { Self.line($0, 200) } ?? reason
            }
            if let usage = object["usage"] as? [String: Any] {
                trace.reported.input = Self.int(usage["input_tokens"])
                trace.reported.cacheRead = Self.int(usage["cache_read_input_tokens"])
                trace.reported.cacheWrite = Self.int(usage["cache_creation_input_tokens"])
                trace.reported.output = Self.int(usage["output_tokens"])
            }
            if let denials = object["permission_denials"] as? [Any] { trace.tools.denied = max(trace.tools.denied, denials.count) }
        default: break
        }
    }

    // MARK: OpenCode

    private mutating func opencode(_ type: String, _ object: [String: Any], at seconds: Double) {
        let part = object["part"] as? [String: Any] ?? [:]
        switch type {
        case "step_start":
            trace.turns = (trace.turns ?? 0) + 1
            opencodeSaid = false
        case "text":
            say(part["text"] as? String)
            opencodeSaid = true
        case "step_finish":
            let tokens = part["tokens"] as? [String: Any] ?? [:], cache = tokens["cache"] as? [String: Any] ?? [:]
            let input = Self.int(tokens["input"]), read = Self.int(cache["read"]), write = Self.int(cache["write"])
            add(input, to: \.input)
            add(read, to: \.cacheRead)
            add(write, to: \.cacheWrite)
            add(Self.int(tokens["output"]), to: \.output)
            call(prompt: (input ?? 0) + (read ?? 0) + (write ?? 0), at: seconds)
            trace.stop = part["reason"] as? String
            // Cut off in a thinking that it does not show: what an earlier step said is not what was written last.
            if trace.cutOff, !opencodeSaid { trace.words = nil; trace.thinking = nil }
        case "tool_use":
            let name = part["tool"] as? String ?? "tool", state = part["state"] as? [String: Any] ?? [:]
            // Version 2 names the call by `id`, and keeps what the tool says of itself one level deeper.
            let id = (part["callID"] ?? part["id"]) as? String, input = state["input"] as? [String: Any] ?? [:]
            let outer = state["metadata"] as? [String: Any], metadata = outer?["metadata"] as? [String: Any] ?? outer
            let (kind, text) = Self.describe(name, input, in: folder)
            step(kind, text, at: seconds, id: id, name: name, input: input, command: kind == .ran ? Self.command(input) : nil)
            let exit = Self.int(metadata?["exit"]) ?? Self.int(metadata?["exitCode"])
            var error = state["status"] as? String == "error" ? Self.text(state["error"]) ?? "error" : nil
            // A program that failed is a call that went well, with the error in its words.
            if error == nil, metadata?["error"] as? Bool == true { error = Self.text(state["output"]) ?? "error" }
            result(of: id, error: error, exit: exit)
            if name == "execute" { inside(metadata?["toolCalls"] as? [[String: Any]] ?? [], output: state["output"] as? String, at: seconds) }
        case "error":
            opencodeError = true
            trace.failed = true
            // Version 1 has the message in the error's `data`, version 2 in the error itself.
            let error = object["error"] as? [String: Any], data = error?["data"] as? [String: Any]
            trace.error = [data?["message"], error?["message"], error?["name"], error?["type"]].lazy.compactMap { $0 as? String }.first ?? "error"
            trace.errorStatus = Self.int(data?["statusCode"]) ?? Self.int(error?["status"])
        case "retry":
            trace.retries += 1
        default: break
        }
    }
    /// What a program did that the model wrote for OpenCode 2's `execute`: its steps, after the program's own. The model
    /// made one call, so they count as no calls of its. How a command ended isn't said, but where the program was one
    /// command and gives back what the tool gave it, `{"exitCode": 1, …}`.
    private mutating func inside(_ calls: [[String: Any]], output: String?, at seconds: Double) {
        let commands = calls.filter { $0["tool"] as? String == "shell" }.count
        let given = commands == 1 ? output.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } : nil
        for call in calls {
            let input = call["input"] as? [String: Any] ?? [:]
            let (kind, text) = Self.describe(call["tool"] as? String ?? "tool", input, in: folder)
            var step = BenchStep(kind: kind, text: Self.line(text), at: seconds)
            if kind == .ran, let command = Self.command(input), Self.runsTests(command, patterns: tests) {
                step.test = true
                trace.testRuns += 1
            }
            if call["status"] as? String == "error" {
                step.result = "failed"
                step.failed = true
            } else if kind == .ran, let exit = Self.int(given?["exitCode"]) {
                step.result = "exit \(exit)"
                step.failed = exit != 0
                if exit != 0 { trace.tools.commandFailed += 1 }
            }
            trace.steps.append(step)
        }
    }

    // MARK: Pi

    private mutating func pi(_ type: String, _ object: [String: Any], at seconds: Double) {
        switch type {
        case "message_end":
            guard let message = object["message"] as? [String: Any], message["role"] as? String == "assistant" else { return }
            let usage = message["usage"] as? [String: Any] ?? [:]
            let input = Self.int(usage["input"]), read = Self.int(usage["cacheRead"]), write = Self.int(usage["cacheWrite"])
            let stop = message["stopReason"] as? String
            // A reply the engine refused has no tokens, and is not a request that was answered.
            if stop != "error" || (input ?? 0) > 0 {
                add(input, to: \.input)
                add(read, to: \.cacheRead)
                add(write, to: \.cacheWrite)
                add(Self.int(usage["output"]), to: \.output)
                call(prompt: (input ?? 0) + (read ?? 0) + (write ?? 0), at: seconds)
            }
            trace.stop = stop
            for case let block as [String: Any] in (message["content"] as? [Any]) ?? [] {
                say(block["text"] as? String)
                say(block["thinking"] as? String, thinking: true)
            }
            if stop == "error" || stop == "aborted" {
                trace.failed = true
                let said = message["errorMessage"] as? String ?? stop ?? "error"
                trace.error = Self.line(said, 200)
                // "404: {…}" is how Pi passes on the engine's status.
                if let code = Int(said.prefix { $0.isNumber }), (100 ... 599).contains(code) { trace.errorStatus = code }
            }
        case "tool_execution_start":
            let name = object["toolName"] as? String ?? "tool", input = object["args"] as? [String: Any] ?? [:]
            let (kind, text) = Self.describe(name, input, in: folder)
            step(kind, text, at: seconds, id: object["toolCallId"] as? String, name: name, input: input,
                 command: kind == .ran ? Self.command(input) : nil)
        case "tool_execution_end":
            let failed = object["isError"] as? Bool == true
            let said = Self.text((object["result"] as? [String: Any])?["content"]) ?? ""
            result(of: object["toolCallId"] as? String, name: object["toolName"] as? String ?? "",
                   error: failed ? (said.isEmpty ? "error" : said) : nil)
        case "turn_end":
            trace.turns = (trace.turns ?? 0) + 1
        case "auto_retry_start":
            trace.retries += 1
        case "compaction_start":
            trace.compactions += 1
        case "agent_end":
            trace.finished = true
        case "agent_settled":
            if object["aborted"] as? Bool == true { trace.failed = true; trace.stop = "aborted" }
        default: break
        }
    }

    // MARK: Codex

    private mutating func codex(_ type: String, _ object: [String: Any], at seconds: Double) {
        let item = object["item"] as? [String: Any] ?? [:]
        switch type {
        case "turn.started":
            trace.turns = (trace.turns ?? 0) + 1
        case "item.started":
            guard let id = item["id"] as? String, ["command_execution", "file_change", "mcp_tool_call"].contains(item["type"] as? String ?? "") else { return }
            codexStep(item, id: id, at: seconds)
        case "item.completed":
            let id = item["id"] as? String
            let kind = item["type"] as? String ?? ""
            if kind == "agent_message" || kind == "reasoning" { say(item["text"] as? String, thinking: kind == "reasoning") }
            guard ["command_execution", "file_change", "mcp_tool_call"].contains(kind) else { return }
            // An item that only shows up completed was not counted as it started.
            if let id, pending[id] == nil { codexStep(item, id: id, at: seconds) }
            let exit = kind == "command_execution" ? Self.int(item["exit_code"]) : nil
            // A command that ran and exited with an error is "failed" too: its exit status says the rest.
            let failed = item["status"] as? String == "failed" && exit == nil
            let error = Self.text((item["error"] as? [String: Any])?["message"]) ?? (item["error"] as? String)
            result(of: id, name: kind, error: failed || error != nil ? (error ?? "failed to apply") : nil, exit: exit)
        case "turn.completed":
            trace.finished = true
            trace.stop = "completed"
            if let usage = object["usage"] as? [String: Any] {
                let input = Self.int(usage["input_tokens"]), cached = Self.int(usage["cached_input_tokens"])
                add(input.map { $0 - (cached ?? 0) }, to: \.input)
                add(cached, to: \.cacheRead)
                add(Self.int(usage["output_tokens"]), to: \.output)
                if trace.firstReply == nil { trace.firstReply = seconds }
            }
        case "turn.failed":
            trace.finished = true
            trace.failed = true
            trace.stop = "failed"
            trace.error = Self.text((object["error"] as? [String: Any])?["message"]) ?? "failed"
        case "error":
            trace.retries += 1
        default: break
        }
    }
    // MARK: Goose

    /// Goose's `stream-json`: each part of a message as it comes, the reply's text a few tokens at a time, all with the
    /// message's id; a tool's call in the model's message and its result in the next, by the call's id; and at the end
    /// one `complete` with the run's tokens, which are the only ones it gives.
    private mutating func goose(_ type: String, _ object: [String: Any], at seconds: Double) {
        switch type {
        case "message":
            guard let message = object["message"] as? [String: Any] else { return }
            let content = message["content"] as? [Any] ?? []
            if message["role"] as? String == "assistant" {
                // One request of the model's for each of its messages: a message that only goes on is not another.
                if let id = message["id"] as? String, replies.insert(id).inserted {
                    call(prompt: nil, at: seconds)
                    trace.turns = (trace.turns ?? 0) + 1
                    if trace.firstReply == nil { trace.firstReply = seconds }
                }
                for case let part as [String: Any] in content {
                    if let text = part["text"] as? String {
                        let id = message["id"] as? String ?? ""
                        gooseReply = (id, String(((id == gooseReply.id ? gooseReply.text : "") + text).suffix(BenchNotes.mostWords * 2)))
                        say(gooseReply.text)
                    }
                    say(part["thinking"] as? String, thinking: true)
                }
                for case let part as [String: Any] in content where part["type"] as? String == "toolRequest" {
                    let request = part["toolCall"] as? [String: Any] ?? [:]
                    let value = request["value"] as? [String: Any] ?? [:]
                    let name = value["name"] as? String ?? "tool", input = value["arguments"] as? [String: Any] ?? [:]
                    let id = part["id"] as? String
                    let (kind, text) = Self.describe(name, input, in: folder)
                    step(kind, text, at: seconds, id: id, name: name, input: input, command: kind == .ran ? Self.command(input) : nil)
                    // A call the model wrote that Goose could not read comes as an error in place of the call; its
                    // answer, if one comes, says it again.
                    if request["status"] as? String == "error" {
                        result(of: id, error: "invalid call: " + (Self.text(request["error"]) ?? (request["error"] as? String) ?? "error"))
                        if let id { vibeCalls.insert(id) }
                    }
                }
            } else {
                for case let part as [String: Any] in content where part["type"] as? String == "toolResponse" {
                    if let id = part["id"] as? String, vibeCalls.contains(id) { continue }
                    let outcome = part["toolResult"] as? [String: Any] ?? [:]
                    let value = outcome["value"] as? [String: Any] ?? [:]
                    let said = Self.text(value["content"]) ?? Self.text(outcome["error"]) ?? (outcome["error"] as? String) ?? ""
                    // Its shell says how a command ended in its words: "Command exited with code 1".
                    var exit: Int?
                    if let range = said.range(of: "Command exited with code ") {
                        exit = Int(said[range.upperBound...].prefix { $0.isNumber || $0 == "-" })
                    }
                    let failed = outcome["status"] as? String == "error" || value["isError"] as? Bool == true
                    result(of: part["id"] as? String, error: failed && exit == nil ? (said.isEmpty ? "error" : said) : nil, exit: exit)
                }
            }
        case "complete":
            trace.finished = true
            trace.stop = "complete"
            let input = Self.int(object["input_tokens"]), read = Self.int(object["cache_read_input_tokens"])
            // Its input counts the tokens read from the cache too, as OpenAI's prompt tokens do.
            trace.reported.input = input.map { $0 - (read ?? 0) }
            trace.reported.cacheRead = read
            trace.reported.cacheWrite = Self.int(object["cache_write_input_tokens"])
            trace.reported.output = Self.int(object["output_tokens"])
        case "error":
            trace.finished = true
            trace.failed = true
            trace.stop = "error"
            trace.error = Self.line(Self.text(object["error"]) ?? (object["error"] as? [String: Any]).flatMap { $0["message"] as? String } ?? "error", 200)
        default: break
        }
    }

    // MARK: Mistral Vibe

    /// Vibe's `--output streaming`: the entries of its session's history as each is settled, a message, the model's
    /// reasoning, an effect (a tool's call, with its input, its state and its output) or a notice. It gives no tokens
    /// and no closing event: a run ended of itself when its last entry was the model's own message. Its first line can
    /// be plain text about the Keychain.
    private mutating func vibe(_ type: String, _ object: [String: Any], at seconds: Double) {
        switch type {
        case "message":
            guard object["role"] as? String == "assistant" else { return }
            if trace.firstReply == nil { trace.firstReply = seconds }
            let outcome = object["outcome"] as? [String: Any]
            vibeEnded = object["generationStatus"] as? String == "completed" && outcome?["type"] as? String != "discarded"
            say(Self.text(object["content"]))
        case "reasoning":
            say(Self.text(object["content"]) ?? object["text"] as? String, thinking: true)
        case "effect":
            vibeEnded = false
            let detail = object["detail"] as? [String: Any] ?? [:], state = object["state"] as? [String: Any] ?? [:]
            let id = object["toolCallId"] as? String ?? object["id"] as? String
            let name = detail["toolName"] as? String ?? "tool", input = detail["input"] as? [String: Any] ?? [:]
            if let id, !vibeCalls.contains(id) {
                vibeCalls.insert(id)
                let (kind, text) = Self.describe(name, input, in: folder)
                step(kind, text, at: seconds, id: id, name: name, input: input, command: kind == .ran ? Self.command(input) : nil)
            }
            let output = state["output"] as? [String: Any]
            switch state["status"] as? String {
            case "completed":
                result(of: id, error: nil, exit: Self.int(output?["exit_code"]) ?? Self.int(output?["returncode"]))
            case "failed":
                let error = (state["error"] as? [String: Any])?["message"] as? String
                result(of: id, error: error ?? (state["outputText"] as? String) ?? "error", exit: Self.int(output?["exit_code"]))
            case "cancelled", "skipped":
                result(of: id, error: "permission denied: " + ((state["reason"] as? String) ?? "not run"))
            default: break
            }
        case "notice":
            guard object["level"] as? String == "error" else { return }
            let message = object["message"] as? String ?? "error"
            if message.lowercased().contains("turn limit") || message.lowercased().contains("max_turns") { trace.stop = "error_max_turns"; return }
            trace.failed = true
            trace.error = Self.line(message, 200)
        default: break
        }
    }

    // MARK: Copilot CLI

    /// Copilot CLI's `--output-format json`: its session's events, one a line, each with its `data`, the model's
    /// reply and its reasoning token by token (which `repeats` leaves out), each whole message of the model's with the
    /// tools it called, each tool as it starts and as it completes, by the call's id, and at the end one `result`
    /// with the exit status. A request's prompt tokens come only in `assistant.usage`, where it sends that; a
    /// message says what it wrote, and a compaction what its own requests wrote. A sub-agent it hands the task to, in
    /// the background, sends its own events too, with its `agentId`: its turns, requests and tools are the run's as
    /// much as the main agent's.
    private mutating func copilot(_ type: String, _ object: [String: Any], at seconds: Double) {
        let data = object["data"] as? [String: Any] ?? [:]
        switch type {
        case "assistant.turn_start":
            trace.turns = (trace.turns ?? 0) + 1
        case "assistant.message_start":
            if trace.firstReply == nil { trace.firstReply = seconds }
        case "assistant.message":
            if trace.firstReply == nil { trace.firstReply = seconds }
            // A reply comes in parts, each a message with the request's id and the tokens of its own part.
            let request = data["apiCallId"] as? String ?? data["messageId"] as? String ?? UUID().uuidString
            if replies.insert(request).inserted { copilotCalls += 1 }
            if let output = Self.int(data["outputTokens"]) { copilotOutput = (copilotOutput ?? 0) + output }
            if object["agentId"] == nil { say(data["content"] as? String) }
            for case let request as [String: Any] in data["toolRequests"] as? [Any] ?? [] {
                copilotStep(request["toolCallId"] as? String, name: request["name"] as? String, arguments: request["arguments"], at: seconds)
            }
        case "tool.execution_start":
            // Started without the model's message before it: one of its own, or a sub-agent's it passed on.
            copilotStep(data["toolCallId"] as? String, name: data["toolName"] as? String, arguments: data["arguments"], at: seconds)
        case "tool.execution_complete":
            let id = data["toolCallId"] as? String
            let outcome = data["result"] as? [String: Any] ?? [:]
            // Its shell gives the exit status in the result, and in the words it gives the model: "<exited with exit code 1>".
            var exit = Self.int((data["shellExecution"] as? [String: Any])?["exitCode"])
            for case let part as [String: Any] in outcome["contents"] as? [Any] ?? [] where exit == nil && part["type"] as? String == "shell_exit" {
                exit = Self.int(part["exitCode"])
            }
            if exit == nil, let said = outcome["content"] as? String, let range = said.range(of: "<exited with exit code ") {
                exit = Int(said[range.upperBound...].prefix { $0.isNumber || $0 == "-" })
            }
            let failed = data["success"] as? Bool == false
            let error = (data["error"] as? [String: Any]).map { error in
                [error["code"] as? String, error["message"] as? String].compactMap { $0 }.joined(separator: ": ")
            }
            result(of: id, error: failed && (exit ?? 0) == 0 ? (error.flatMap { $0.isEmpty ? nil : $0 } ?? "error") : nil, exit: exit)
        case "assistant.usage":
            let input = Self.int(data["inputTokens"]), read = Self.int(data["cacheReadTokens"]), write = Self.int(data["cacheWriteTokens"])
            // Its input tokens count those read from the cache and written to it.
            call(prompt: input, at: seconds)
            add(input.map { max($0 - (read ?? 0) - (write ?? 0), 0) }, to: \.input)
            add(read, to: \.cacheRead)
            add(write, to: \.cacheWrite)
            add(Self.int(data["outputTokens"]), to: \.output)
        case "assistant.turn_retry":
            trace.retries += 1
        case "session.compaction_complete":
            // Its summary is asked of the model in requests of its own, which no message tells.
            if data["success"] as? Bool == true { trace.compactions += 1 }
            if let used = data["compactionTokensUsed"] as? [String: Any] {
                copilotCalls += Self.int(used["requestCount"]) ?? 1
                if let output = Self.int(used["outputTokens"]) { copilotOutput = (copilotOutput ?? 0) + output }
            }
        case "session.error":
            // A sub-agent's error ends the sub-agent: the main agent goes on, and its tool for the sub-agent says so.
            guard object["agentId"] == nil else { return }
            trace.failed = true
            trace.error = Self.line(data["message"] as? String ?? data["errorCode"] as? String ?? "error", 200)
            if let status = Self.int(data["statusCode"]) { trace.errorStatus = status }
        case "result":
            trace.finished = true
            let status = Self.int(object["exitCode"]) ?? 0
            if status != 0 { trace.failed = true }
            trace.stop = status == 0 ? "completed" : "error"
        default: break
        }
    }
    /// A tool the model called, once: it comes in the model's message and again as it starts.
    private mutating func copilotStep(_ id: String?, name: String?, arguments: Any?, at seconds: Double) {
        if let id, !vibeCalls.insert(id).inserted { return }
        let name = name ?? "tool"
        // Its arguments are an object, or the model's own words where they were not JSON.
        let input = arguments as? [String: Any] ?? [:]
        let (kind, text) = Self.describe(name, input, in: folder)
        step(kind, text, at: seconds, id: id, name: name, input: arguments ?? input, command: kind == .ran ? Self.command(input) : nil)
    }

    // MARK: OpenClaw

    /// Gathers OpenClaw's document, from a line that is `{` alone to the line that closes it, the only one that starts
    /// with `}`, and reads it once whole; a document on one line is read at once. A line of anything else is passed
    /// back, and counts as noise.
    private mutating func gather(_ line: Substring, at seconds: Double) -> Bool {
        if gathered == nil {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("{") else { return false }
            if text != "{" {
                guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], object["type"] == nil else { return false }
                trace.events += 1
                openclaw(object, at: seconds)
                return true
            }
            gathered = ""
        }
        gathered! += line + "\n"
        guard line.hasPrefix("}"), let whole = gathered else { return true }
        gathered = nil
        guard let object = try? JSONSerialization.jsonObject(with: Data(whole.utf8)) as? [String: Any] else {
            for part in whole.split(whereSeparator: \.isNewline) { Self.noise(part.trimmingCharacters(in: .whitespaces), in: &trace) }
            return true
        }
        trace.events += 1
        openclaw(object, at: seconds)
        return true
    }

    /// OpenClaw's `agent exec --json`: one document as it ends, its envelope, and nothing before it. It says how the run
    /// ended (`status` ok, error or timeout, and an `error` with its message), the tokens of the whole run, its requests
    /// to the model (`assistantTurns`), and of its tools the number of calls, which tools and how many calls failed
    /// (`toolSummary`). It does not say each call, what a command was or how it exited, or why a tool failed: its steps
    /// are one for each tool it used, and the one whose last call failed with nothing after to make it good is marked.
    private mutating func openclaw(_ object: [String: Any], at seconds: Double) {
        trace.finished = true
        let status = object["status"] as? String
        trace.stop = status
        say(object["final"] as? String)
        if object["ok"] as? Bool == false || (status != nil && status != "ok") { trace.failed = true }
        if let error = object["error"] as? [String: Any] {
            trace.failed = true
            trace.error = Self.line(Self.text(error["message"]) ?? (error["kind"] as? String) ?? "error", 200)
        }
        if let usage = object["usage"] as? [String: Any] {
            trace.reported.input = Self.int(usage["input"])
            trace.reported.output = Self.int(usage["output"])
            trace.reported.cacheRead = Self.int(usage["cacheRead"])
            trace.reported.cacheWrite = Self.int(usage["cacheWrite"])
        }
        if let turns = Self.int(object["assistantTurns"]) {
            trace.reported.calls = turns
            trace.turns = turns
        }
        guard let summary = object["toolSummary"] as? [String: Any] else { return }
        let unresolved = (summary["unresolvedError"] as? [String: Any])?["toolName"] as? String
        for name in summary["tools"] as? [String] ?? [] where printable(name) && !name.isEmpty {
            var step = BenchStep(kind: Self.describe(name, [:]).0, text: Self.line("Used " + name), at: seconds)
            if name == unresolved {
                step.result = "its last call failed"
                step.failed = true
            }
            trace.steps.append(step)
        }
        trace.tools.calls = Self.int(summary["calls"]) ?? trace.steps.count
        trace.tools.errors = Self.int(summary["failures"]) ?? 0
    }

    // MARK: The oracle

    /// The oracle's own events: it applied the solution, ran the visible tests, saw them exit, and ended.
    private mutating func oracle(_ type: String, _ object: [String: Any], at seconds: Double) {
        switch type {
        case "edit":
            let files = object["files"] as? [String] ?? []
            step(.edited, "Applied the reference solution: " + (files.count == 1 ? files[0] : "\(files.count) files"), at: seconds, id: nil, name: "edit",
                 input: files)
        case "run":
            let command = object["command"] as? String ?? ""
            step(.ran, "Ran `" + Self.line(command, 80) + "`", at: seconds, id: "check", name: "bash", input: command, command: command)
        case "exit":
            result(of: "check", error: nil, exit: Self.int(object["status"]) ?? 0)
        case "end":
            trace.finished = true
            trace.stop = "done"
        default: break
        }
    }

    private mutating func codexStep(_ item: [String: Any], id: String, at seconds: Double) {
        let kind = item["type"] as? String ?? ""
        switch kind {
        case "command_execution":
            let command = item["command"] as? String ?? ""
            step(.ran, "Ran `" + Self.line(Self.plain(command, in: folder), 80) + "`", at: seconds, id: id, name: kind, input: command, command: command)
        case "file_change":
            step(.edited, "Edited files", at: seconds, id: id, name: kind, input: item["changes"] ?? "")
        default:
            step(.tool, "Used " + (item["tool"] as? String ?? "a tool"), at: seconds, id: id, name: kind,
                 input: [item["tool"] ?? "", item["arguments"] ?? ""])
        }
    }
}
