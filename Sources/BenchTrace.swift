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

    /// Steps kept in a result. The window shows the newest.
    static let kept = 400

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

    init(harness: String) {
        kind = harness
        trace = BenchTrace(harness: harness)
    }

    /// Events that only repeat what is coming, many times over: Pi sends the whole reply so far with every token.
    /// They are not kept, so that a run's log stays small.
    static func repeats(_ line: Substring) -> Bool {
        let head = line.prefix(48)
        return head.hasPrefix(#"{"type":"message_update""#) || head.hasPrefix(#"{"type":"tool_execution_update""#)
    }

    mutating func feed(_ line: Substring, at seconds: Double = 0) {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("{"), let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let type = object["type"] as? String else {
            if !text.isEmpty {
                trace.noise += 1
                if trace.notes.count < 8 { trace.notes.append(Self.line(text, 200)) }
            }
            return
        }
        trace.events += 1
        switch kind {
        case "claude": claude(type, object, at: seconds)
        case "opencode": opencode(type, object, at: seconds)
        case "pi": pi(type, object, at: seconds)
        case "codex": codex(type, object, at: seconds)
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
        case "opencode":
            // OpenCode has no result event. It ended well when its last step stopped of itself and no error came.
            result.finished = result.stop != nil || opencodeError
            if opencodeError || (result.stop != nil && result.stop != "stop") { result.failed = true }
        case "pi":
            if ["error", "aborted"].contains(result.stop ?? "") { result.failed = true }
        default: break
        }
        if result.steps.count > BenchTrace.kept { result.steps = Array(result.steps.suffix(BenchTrace.kept)) }
        return result
    }

    // MARK: Shared

    private mutating func call(prompt: Int?, at seconds: Double) {
        trace.reported.calls = (trace.reported.calls ?? 0) + 1
        guard let prompt, prompt > 0 else { return }
        if trace.firstPrompt == nil { trace.firstPrompt = prompt }
        trace.largestPrompt = max(trace.largestPrompt ?? 0, prompt)
        if trace.firstReply == nil { trace.firstReply = seconds }
    }
    private mutating func add(_ value: Int?, to path: WritableKeyPath<BenchTokens, Int?>) {
        guard let value else { return }
        trace.reported[keyPath: path] = (trace.reported[keyPath: path] ?? 0) + value
    }
    private mutating func step(_ kind: BenchStep.Kind, _ text: String, at seconds: Double, id: String?, name: String) {
        trace.tools.calls += 1
        trace.steps.append(BenchStep(kind: kind, text: Self.line(text), at: seconds))
        if let id { pending[id] = (name, trace.steps.count - 1) }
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
        switch category {
        case .invalid: trace.tools.invalid += 1
        case .edit: trace.tools.editFailed += 1
        case .denied: trace.tools.denied += 1
        case .command, .other: break
        }
        mark(category == .edit ? "not applied" : category == .invalid ? "invalid call" : Self.line(error, 80), failed: true)
    }

    enum Category { case invalid, edit, command, denied, other }
    /// What kind of failure a tool's error is, from the tool's name and the error's words.
    static func category(name: String, error: String, exit: Int? = nil) -> Category {
        let tool = name.lowercased(), text = error.lowercased()
        if text.contains("permission") && (text.contains("denied") || text.contains("not granted") || text.contains("requires approval"))
            && !text.contains("operation not permitted") { return .denied }
        let invalid = ["validation failed", "invalid input", "invalid argument", "invalidarguments", "invalid_arguments", "schema",
                       "unknown tool", "no such tool", "unavailable tool", "is not a valid", "missing required", "required parameter",
                       "unexpected parameter", "failed to parse", "could not parse", "malformed", "invalid json", "invalid tool"]
        if invalid.contains(where: text.contains) { return .invalid }
        let edits = ["edit", "multiedit", "write", "patch", "apply_patch", "str_replace", "notebookedit", "file_change"]
        let missed = ["not found", "could not find", "no match", "found multiple", "multiple matches", "matches of the string",
                      "has not been read", "must read", "modified since", "has been modified", "no changes", "oldstring",
                      "old_string", "oldtext", "old text", "is identical", "failed to apply", "did not apply", "rejected"]
        if edits.contains(tool) && missed.contains(where: text.contains) { return .edit }
        if edits.contains(tool) && text.contains("<tool_use_error>") { return .edit }
        if text.contains("<tool_use_error>") { return .invalid }
        if exit != nil || ["bash", "shell", "exec_command", "command_execution", "run"].contains(tool) || text.hasPrefix("exit code") { return .command }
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

    /// The step for a tool and its arguments, in plain words: "Ran `python3 -m unittest`", "Edited pager.py".
    static func describe(_ name: String, _ input: [String: Any]) -> (BenchStep.Kind, String) {
        func path(_ keys: String...) -> String? {
            for key in keys { if let value = input[key] as? String, !value.isEmpty { return (value as NSString).lastPathComponent } }
            return nil
        }
        switch name.lowercased() {
        case "bash", "shell", "exec_command":
            let command = (input["command"] as? String) ?? (input["cmd"] as? String) ?? ""
            return (.ran, "Ran `" + line(command, 80) + "`")
        case "edit", "multiedit", "str_replace", "apply_patch", "patch":
            return (.edited, "Edited " + (path("file_path", "filePath", "path") ?? "a file"))
        case "write":
            return (.edited, "Wrote " + (path("file_path", "filePath", "path") ?? "a file"))
        case "read", "view", "cat":
            return (.read, "Read " + (path("file_path", "filePath", "path") ?? "a file"))
        case "grep", "glob", "find", "ls", "list", "search":
            let what = (input["pattern"] as? String) ?? (input["path"] as? String) ?? ""
            return (.searched, "Searched" + (what.isEmpty ? "" : " " + line(what, 60)))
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
            if let id = message["id"] as? String, !synthetic, replies.insert(id).inserted {
                let usage = message["usage"] as? [String: Any]
                let prompt = usage.map { (Self.int($0["input_tokens"]) ?? 0) + (Self.int($0["cache_read_input_tokens"]) ?? 0)
                    + (Self.int($0["cache_creation_input_tokens"]) ?? 0) }
                call(prompt: prompt, at: seconds)
            }
            for case let block as [String: Any] in (message["content"] as? [Any]) ?? [] where block["type"] as? String == "tool_use" {
                let name = block["name"] as? String ?? "tool"
                let (kind, text) = Self.describe(name, block["input"] as? [String: Any] ?? [:])
                step(kind, text, at: seconds, id: block["id"] as? String, name: name)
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
        case "step_finish":
            let tokens = part["tokens"] as? [String: Any] ?? [:], cache = tokens["cache"] as? [String: Any] ?? [:]
            let input = Self.int(tokens["input"]), read = Self.int(cache["read"]), write = Self.int(cache["write"])
            add(input, to: \.input)
            add(read, to: \.cacheRead)
            add(write, to: \.cacheWrite)
            add(Self.int(tokens["output"]), to: \.output)
            call(prompt: (input ?? 0) + (read ?? 0) + (write ?? 0), at: seconds)
            trace.stop = part["reason"] as? String
        case "tool_use":
            let name = part["tool"] as? String ?? "tool", state = part["state"] as? [String: Any] ?? [:]
            let id = part["callID"] as? String
            let (kind, text) = Self.describe(name, state["input"] as? [String: Any] ?? [:])
            step(kind, text, at: seconds, id: id, name: name)
            let metadata = state["metadata"] as? [String: Any]
            let exit = Self.int(metadata?["exit"]) ?? Self.int(metadata?["exitCode"])
            let failed = state["status"] as? String == "error"
            result(of: id, error: failed ? (Self.text(state["error"]) ?? "error") : nil, exit: exit)
        case "error":
            opencodeError = true
            trace.failed = true
            let error = object["error"] as? [String: Any], data = error?["data"] as? [String: Any]
            trace.error = (data?["message"] as? String) ?? (error?["name"] as? String) ?? "error"
            trace.errorStatus = Self.int(data?["statusCode"])
        case "retry":
            trace.retries += 1
        default: break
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
            if stop == "error" || stop == "aborted" {
                trace.failed = true
                let said = message["errorMessage"] as? String ?? stop ?? "error"
                trace.error = Self.line(said, 200)
                // "404: {…}" is how Pi passes on the engine's status.
                if let code = Int(said.prefix { $0.isNumber }), (100 ... 599).contains(code) { trace.errorStatus = code }
            }
        case "tool_execution_start":
            let name = object["toolName"] as? String ?? "tool"
            let (kind, text) = Self.describe(name, object["args"] as? [String: Any] ?? [:])
            step(kind, text, at: seconds, id: object["toolCallId"] as? String, name: name)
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
            guard let id = item["id"] as? String else { return }
            switch item["type"] as? String {
            case "command_execution":
                step(.ran, "Ran `" + Self.line(item["command"] as? String ?? "", 80) + "`", at: seconds, id: id, name: "command_execution")
            case "file_change":
                step(.edited, "Edited files", at: seconds, id: id, name: "file_change")
            case "mcp_tool_call":
                step(.tool, "Used " + (item["tool"] as? String ?? "a tool"), at: seconds, id: id, name: "mcp_tool_call")
            default: break
            }
        case "item.completed":
            let id = item["id"] as? String
            let kind = item["type"] as? String ?? ""
            guard ["command_execution", "file_change", "mcp_tool_call"].contains(kind) else { return }
            // An item that only shows up completed was not counted as it started.
            if let id, pending[id] == nil {
                switch kind {
                case "command_execution": step(.ran, "Ran `" + Self.line(item["command"] as? String ?? "", 80) + "`", at: seconds, id: id, name: kind)
                case "file_change": step(.edited, "Edited files", at: seconds, id: id, name: kind)
                default: step(.tool, "Used " + (item["tool"] as? String ?? "a tool"), at: seconds, id: id, name: kind)
                }
            }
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
}
