import CryptoKit
import Foundation

// What the harnesses' hooks tell the app about the chats they run in. The helper `shellstar-hook` reads a harness's
// own payload, keeps the little the app shows and sends that as one line to the app's hook socket. This file is
// compiled into the app and into the helper: Foundation and CryptoKit only.

/// What a hook says about its chat: a state in the words of the program status protocol that Claude Code speaks through
/// the terminal, one short line, and token counts. Nothing else of a harness's payload leaves the helper.
struct HookReport: Codable, Equatable, Sendable {
    /// `idle`: nothing runs and nothing is asked, as after a question that came between turns.
    enum State: String, Codable, Sendable { case working, waiting, done, failed, idle }
    var version = HookWire.version
    var state: State?
    /// For `waiting`: "permission", "question" or "auth", as in the protocol.
    var kind: String?
    /// What it waits for ("approve Bash: npm test"), or why a turn failed.
    var text: String?
    /// Tokens the conversation takes after its newest request to the model.
    var context: Int?
    /// Tokens the newest request read and wrote, to be added up over the chat.
    var input: Int?
    var output: Int?
    /// What the chat has read and written so far, where the harness adds it up itself.
    var totalInput: Int?
    var totalOutput: Int?
    /// The tool call the hook is about, in the few words that say what it may have reached over the network.
    var tool: HookTool?
    /// The end of a tool call in fingerprints, for Notice Stuck Chats. Only in a chat that was given a key for them.
    var step: HookStep?
    /// For `waiting`: the program shows its question to the person now. A hook that says only that it may ask, as
    /// Copilot CLI's permissionRequest does also for a tool it then runs on its own, leaves it out.
    var asks: Bool?

    /// Says nothing the app would show.
    var empty: Bool {
        state == nil && tool == nil && step == nil && [context, input, output, totalInput, totalOutput].allSatisfy { $0 == nil }
    }
}

/// The end of a tool call, as fingerprints that the app compares to tell a chat that goes in circles (see `StuckWatch`).
/// A fingerprint says whether two calls, two errors or two files were the same, and nothing of what they were: it is
/// a keyed hash, with a key of the chat's own that the app gives it and does not keep. Besides them only the tool's
/// name, a command's first words and an edited file's name, which the bar over the chat shows, leave the helper.
struct HookStep: Codable, Equatable, Sendable {
    /// The tool's name, as the harness calls it: `Bash`, `edit`.
    var name: String
    /// A command's program and subcommand, and the script `npm run` ran: `npm run test:contrast`.
    var command: String?
    /// The call: its tool and its whole input.
    var call: String
    /// Whether it failed. Nil where the harness does not say.
    var failed: Bool?
    /// The error it failed with, where it says one.
    var error: String?
    /// What it gave back, where that is known: whether the same call came to the same again.
    var answer: String?
    /// It can have changed something: an edit, or a command that is not known only to look. Nil for any other.
    var changes: Bool?
    /// It clicks or presses a key in the browser beside the chat, which counts that itself.
    var clicks: Bool?
    /// It waits, or asks how something that runs gets on.
    var waits: Bool?
    /// The agent that did it, as a fingerprint. Nil for the chat's own.
    var agent: String?
    /// It began before the same call, or another edit of the same file, had ended: the two ran side by side, and neither is done again.
    var beside: Bool?
    /// Nobody says whose it is, nor what came of it. It counts for no one, but what it changed is news for all.
    var loose: Bool?
    /// For a tool that changes a file: which file, and its name without its folder.
    var file: String?
    var fileName: String?
}

/// The fingerprints of `HookStep`: the first 16 hex digits of an HMAC-SHA256 with the chat's key.
enum HookPrint {
    /// The chat's key, 64 hex digits. Set for a chat whose harness has hooks while Notice Stuck Chats is on. Its name
    /// says no KEY, SECRET or TOKEN: Codex leaves variables with those words out of the commands it runs, and might
    /// out of its hooks.
    static let keyVariable = "SHELLSTAR_HOOK_PRINT"
    static let length = 16

    /// A new key, for one run of one chat.
    static func newKey() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { bytes in bytes.map { String(format: "%02x", $0) }.joined() }
    }
    /// The key a chat was given. Nil without one, or with one that is not 64 hex digits.
    static func key(_ text: String?) -> SymmetricKey? {
        guard let text, text.utf8.count == 64 else { return nil }
        var bytes: [UInt8] = []
        var index = text.startIndex
        while index < text.endIndex {
            guard let next = text.index(index, offsetBy: 2, limitedBy: text.endIndex), let byte = UInt8(text[index ..< next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return SymmetricKey(data: bytes)
    }
    static func of(_ text: String, key: SymmetricKey) -> String {
        let code = HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key)
        return String(code.map { String(format: "%02x", $0) }.joined().prefix(length))
    }
    /// A tool's input as one text that is the same for the same input: JSON with its keys in order. A harness that
    /// gives the input as JSON text (Copilot CLI) gives the same. `description`, which some harnesses have the model
    /// write beside a command and which it words anew each time, is left out.
    static func canonical(_ value: Any?) -> String {
        var value = value
        if let text = value as? String {
            guard text.utf8.count <= HookWire.inputLimit,
                  let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)), object is [String: Any] || object is [Any]
            else { return text }
            value = object
        }
        if var object = value as? [String: Any] {
            object["description"] = nil
            value = object
        }
        guard let value, !(value is NSNull) else { return "" }
        guard JSONSerialization.isValidJSONObject(value) || value is NSNumber,
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes])
        else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
    /// An error's text, as the same failure gives it each time: numbers, such as times, counts and line numbers, and
    /// the room between words do not count.
    static func error(_ text: String) -> String {
        var result = "", digits = false, space = false
        for scalar in text.unicodeScalars.prefix(HookWire.inputLimit) {
            if CharacterSet.decimalDigits.contains(scalar) {
                if !digits { result += "0" }
                digits = true
                continue
            }
            digits = false
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { space = !result.isEmpty; continue }
            if space { result += " "; space = false }
            result.unicodeScalars.append(scalar)
        }
        return result
    }
    /// What a call gave back, as the same call gives it again when nothing is new. How long it took, the date and the time and the number
    /// of a shell do not count. Every other number does: "42 %" after "40 %" is news. `exact`: they count too, as in what a page in
    /// the browser says. Of a very long text its beginning and its end.
    static func answer(_ text: String, exact: Bool = false) -> String {
        let bytes = text.utf8, half = 32_768
        let part = bytes.count <= 2 * half ? text : String(decoding: bytes.prefix(half), as: UTF8.self) + String(decoding: bytes.suffix(half), as: UTF8.self)
        guard !exact else { return part }
        return timed.reduce(part) { $0.replacingOccurrences(of: $1, with: "0", options: .regularExpression) }
    }
    private static let timed = [#"\b\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(:\d{2}([.,]\d+)?)?(\s?(Z|UTC|[+-]\d{2}:?\d{2}))?"#, #"\b\d{8}T\d{6}([.,]\d+)?Z?\b"#,
                                // A time of this century in seconds, in milliseconds, or with a fraction.
                                #"\b(1\d{9}|20\d{8})(\d{3}|\.\d+)?\b"#, #"\b\d{4}-\d{2}-\d{2}\b"#, #"\b\d{1,2}:\d{2}(:\d{2})?([.,]\d+)?\b"#,
                                #"\b\d+([.,]\d+)?\s?(ns|µs|us|ms|s|secs?|seconds?|m|mins?|minutes?|h|hours?)\b"#,
                                #""[A-Za-z_]*([Dd]uration|[Ee]lapsed|[Tt]ime)[A-Za-z_]*"\s*:\s*[0-9.]+"#, #"<shellId: \d+"#]
}

/// A tool call, as a hook tells of its start or its end: the tool's name, the host a tool that reads the web reads,
/// a command's first words. Never a path, a query, a value or anything else the tool was given: those stay with the
/// helper. The app labels the chat's connections with it (see `NetworkHub.called`).
struct HookTool: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable { case pre, post }
    var phase: Phase
    /// The tool's name, as the harness calls it: `WebFetch`, `Bash`.
    var name: String
    /// The harness's id for the call, which matches its end to its start.
    var id: String?
    /// The host of the address a tool that reads the web was given.
    var host: String?
    /// A command's program, and for one that has them its subcommand: `npm install`, `git clone`, `curl`.
    var command: String?
}

/// What a chat's hooks have said about its tokens so far.
struct HookUsage: Equatable, Sendable {
    /// Tokens the conversation takes after its newest request.
    var context = 0
    /// Tokens read and written over the whole chat, every request's own counted.
    var input = 0, output = 0

    var known: Bool { context > 0 || input > 0 || output > 0 }
    /// With a report counted in: a total the harness keeps itself replaces the count, a request's own adds to it.
    func adding(_ report: HookReport) -> HookUsage {
        var next = self
        if let context = report.context { next.context = context }
        if let total = report.totalInput { next.input = total } else if let input = report.input { next.input = min(next.input + input, Int.max / 2) }
        if let total = report.totalOutput { next.output = total } else if let output = report.output { next.output = min(next.output + output, Int.max / 2) }
        return next
    }
}

enum HookWire {
    static let version = 1
    static let socketName = "hooks.sock"
    /// Where a chat's hooks find the app and the helper. Set for a chat whose harness has hooks, and only then.
    static let socketVariable = "SHELLSTAR_HOOK_SOCKET", helperVariable = "SHELLSTAR_HOOK_HELPER"
    /// The words that go after "--" for the harness, one a line, for the launcher script.
    static let wordsVariable = "SHELLSTAR_HOOK_WORDS"
    /// Set for the person's own status line command, which the helper runs for Claude Code.
    static let statuslineVariable = "SHELLSTAR_HOOK_STATUSLINE"
    /// The longest report on the wire. A report is a few dozen bytes; this leaves room for a long line of text.
    static let lineLimit = 4096
    /// The most the helper reads of a harness's payload. Codex sends a whole tool's output after it ran.
    static let inputLimit = 4 << 20
    /// The longest line of text a report carries, in characters.
    static let textLimit = 160
    /// The largest token count taken as one: more than any context window, less than overflows.
    static let mostTokens = 1 << 40
}

/// A harness's payload as a report. Each harness has its own events and its own field names; what they mean for the
/// chat is the same. Nil: the event says nothing the app shows.
enum HookEvents {
    /// `key`: the chat's key for the fingerprints of its tool calls (see `HookStep`). Without one there are none.
    static func report(harness: String, event: String, payload: Data, key: SymmetricKey? = nil) -> HookReport? {
        guard payload.count <= HookWire.inputLimit,
              let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return nil }
        var report: HookReport? = switch harness {
        case "codex": codex(event, object)
        case "copilot": copilot(event, object)
        case "opencode": opencode(event, object)
        case "pi": pi(event, object)
        case "qwen": qwen(event, object)
        case "omp": omp(event, object)
        case "claude": ["PreToolUse", "PostToolUse", "PostToolUseFailure"].contains(event) ? claudeTool(event, object) : claude(object)
        default: nil
        }
        if let key, var step = step(harness: harness, event: event, payload: object, key: key) {
            // Claude Code names the subagent that a hook ran in, and so do Codex, Qwen Code and Copilot CLI.
            step.agent = (object["agent_id"] as? String ?? object["agentId"] as? String).flatMap { $0.isEmpty ? nil : HookPrint.of($0, key: key) }
            var told = report ?? HookReport()
            told.step = step
            report = told
        }
        return report.flatMap { $0.empty ? nil : $0 }
    }

    /// Codex's hooks, as `codex` 0.177 sends them. A failed request is retried by Codex: the chat shows the failure at
    /// once, and a retry that gets through puts it back to work. A turn the person interrupted ends without a word.
    static func codex(_ event: String, _ payload: [String: Any]) -> HookReport? {
        switch event {
        case "UserPromptSubmit": return HookReport(state: .working)
        case "PostToolUse":
            return HookReport(state: .working, tool: tool(.post, name: payload["tool_name"], input: payload["tool_input"], id: payload["tool_use_id"]))
        case "PermissionRequest":
            return HookReport(state: .waiting, kind: "permission", text: approve(payload["tool_name"], payload["tool_input"]))
        case "Stop": return HookReport(state: .done)
        case "Interrupt": return HookReport(state: .idle)
        case "PostModelRequest":
            switch payload["status"] as? String {
            case "failed": return HookReport(state: .failed, text: line(payload["error"]))
            case "completed":
                // Codex runs this hook beside the next one, so a request's end can reach the app after the approval
                // or the turn's end that followed it. It says "working" only for a request that went through after a
                // failed attempt, which is the one way back from "failed" before the next tool or turn. Codex's own
                // requests, such as a summary of the conversation, are not the turn's.
                let retried = payload["kind"] as? String == "sampling" && (count(payload["attempt_number"]) ?? 1) > 1
                var report = HookReport(state: retried ? .working : nil)
                if let usage = payload["token_usage"] as? [String: Any] {
                    // OpenAI's counts: the input includes what the cache held, the output the reasoning.
                    report.input = count(usage["input_tokens"])
                    report.output = count(usage["output_tokens"])
                    report.context = positive(count(usage["total_tokens"]) ?? sum(report.input, report.output))
                }
                return report
            default: return nil
            }
        default: return nil
        }
    }

    /// Copilot CLI's hooks, in its own (camelCase) events. It retries a failed request too, and says so for each try.
    static func copilot(_ event: String, _ payload: [String: Any]) -> HookReport? {
        switch event {
        case "userPromptSubmitted": return HookReport(state: .working)
        case "postToolUse", "postToolUseFailure":
            return HookReport(state: .working, tool: tool(.post, name: payload["toolName"], input: payload["toolArgs"] ?? payload["toolInput"],
                                                          id: payload["toolCallId"]))
        case "permissionRequest":
            return HookReport(state: .waiting, kind: "permission", text: approve(payload["toolName"], payload["toolInput"]))
        case "notification":
            // Sent only while Copilot shows its question, unlike permissionRequest, which comes for every tool call
            // that needs an approval, also one it then approves on its own.
            guard (payload["notification_type"] ?? payload["notificationType"]) as? String == "permission_prompt" else { return nil }
            return HookReport(state: .waiting, kind: "permission", text: line(payload["message"]), asks: true)
        case "agentStop": return HookReport(state: .done)
        case "errorOccurred":
            let error = payload["error"] as? [String: Any]
            return HookReport(state: .failed, text: line(error?["message"] ?? payload["error"]))
        default: return nil
        }
    }

    /// OpenCode's events, as the app's plugin passes them on: those of the conversation the person sees, not of the
    /// agents it starts. `error` on `session.idle` is what the turn's last reply ended in, which the plugin keeps,
    /// since OpenCode tries to make room in the context after an error and goes idle only after that.
    static func opencode(_ event: String, _ payload: [String: Any]) -> HookReport? {
        switch event {
        case "session.status":
            return (payload["status"] as? [String: Any])?["type"] as? String == "busy" ? HookReport(state: .working) : nil
        case "permission.asked":
            let metadata = payload["metadata"] as? [String: Any] ?? [:]
            var input = metadata
            if input["command"] == nil, let patterns = payload["patterns"] as? [String] { input["command"] = patterns.joined(separator: " ") }
            return HookReport(state: .waiting, kind: "permission", text: approve(payload["permission"], input))
        case "permission.replied": return HookReport(state: .working)
        case "session.idle":
            if let error = line(payload["error"]), !error.isEmpty { return HookReport(state: .failed, text: error) }
            return HookReport(state: .done)
        case "message.updated":
            guard let info = payload["info"] as? [String: Any], info["role"] as? String == "assistant",
                  let tokens = info["tokens"] as? [String: Any] else { return nil }
            let cache = tokens["cache"] as? [String: Any]
            let read = sum(count(tokens["input"]), count(cache?["read"]), count(cache?["write"]))
            let written = sum(count(tokens["output"]), count(tokens["reasoning"]))
            return HookReport(context: positive(count(tokens["total"]) ?? sum(read, written)), input: read, output: written)
        default: return nil
        }
    }

    /// Pi's extension events, as the app's extension passes them on: `error` on `agent_settled` is the error the
    /// run's last reply ended in, and `running` on `ui_prompt_end` whether Pi still works. Pi asks nothing of its
    /// own; a question comes from an extension of the person's, such as one that asks before a command runs.
    static func pi(_ event: String, _ payload: [String: Any]) -> HookReport? {
        switch event {
        case "agent_start": return HookReport(state: .working)
        case "agent_settled":
            if let error = line(payload["error"]), !error.isEmpty { return HookReport(state: .failed, text: error) }
            return HookReport(state: .done)
        case "ui_prompt_start": return HookReport(state: .waiting, kind: "question", text: line(payload["title"]))
        case "ui_prompt_end": return HookReport(state: payload["running"] as? Bool == true ? .working : .idle)
        case "message_end":
            guard let usage = payload["usage"] as? [String: Any] else { return nil }
            let read = sum(count(usage["input"]), count(usage["cacheRead"]), count(usage["cacheWrite"]))
            let written = count(usage["output"])
            return HookReport(context: positive(count(usage["totalTokens"]) ?? sum(read, written)), input: read, output: written)
        default: return nil
        }
    }

    /// Qwen Code's hooks, from the system settings of the app's run. It says what the chat does through the terminal as
    /// well, which comes first: these add what an approval is for, why a turn failed, and what the conversation takes.
    /// Its hooks give no tokens of a reply.
    static func qwen(_ event: String, _ payload: [String: Any]) -> HookReport? {
        switch event {
        case "UserPromptSubmit": return HookReport(state: .working)
        case "PostToolUse", "PostToolUseFailure":
            return HookReport(state: .working, tool: tool(.post, name: payload["tool_name"], input: payload["tool_input"], id: payload["tool_use_id"]))
        case "PermissionRequest":
            return HookReport(state: .waiting, kind: "permission", text: approve(payload["tool_name"], payload["tool_input"]))
        // `input_tokens` is the prompt of the turn's last request: what the conversation takes.
        case "Stop": return HookReport(state: .done, context: positive(count(payload["input_tokens"])))
        case "StopFailure":
            // `error` is a kind, such as "rate_limit"; the details are the error's own message.
            let details = line(payload["error_details"]).flatMap { $0.isEmpty ? nil : $0 }
            return HookReport(state: .failed, text: details ?? line(payload["error"]))
        default: return nil
        }
    }

    /// Oh My Pi's extension events, as the app's extension passes them on. It reports its state through the terminal as
    /// well. `error` on `agent_end` is the error the turn's last reply ended in; the tokens of a reply are Pi's.
    static func omp(_ event: String, _ payload: [String: Any]) -> HookReport? {
        switch event {
        case "agent_start", "tool_approval_resolved": return HookReport(state: .working)
        case "agent_end":
            if let error = line(payload["error"]), !error.isEmpty { return HookReport(state: .failed, text: error) }
            return HookReport(state: .done)
        case "tool_approval_requested":
            return HookReport(state: .waiting, kind: "permission", text: approve(payload["toolName"], payload["input"]))
        case "message_end": return pi(event, payload)
        default: return nil
        }
    }

    /// Claude Code's status line input: what the newest request took of the context, and what the chat read and wrote.
    static func claude(_ payload: [String: Any]) -> HookReport? {
        guard let window = payload["context_window"] as? [String: Any] else { return nil }
        var report = HookReport(totalInput: count(window["total_input_tokens"]), totalOutput: count(window["total_output_tokens"]))
        if let usage = window["current_usage"] as? [String: Any] {
            report.context = sum(count(usage["input_tokens"]), count(usage["cache_creation_input_tokens"]),
                                 count(usage["cache_read_input_tokens"]), count(usage["output_tokens"]))
        }
        return report
    }

    /// Claude Code's tools that may reach the network, as `HookWiring.claudeTools` names them.
    static let networkTools: Set<String> = ["Bash", "WebFetch", "WebSearch"]
    /// Claude Code's hooks around its tools (see `HookWiring.claudeHooks`). It says what it does through the terminal, so
    /// these only tell of the call: before and after a tool that may reach the network, what it was for. The end of
    /// any other tool, and a call that failed, tell only their fingerprints. But for a web search: what the model's server was asked had gone out
    /// by the time that it failed or was stopped.
    static func claudeTool(_ event: String, _ payload: [String: Any]) -> HookReport? {
        if event == "PostToolUseFailure", payload["tool_name"] as? String != "WebSearch" { return nil }
        if event == "PostToolUse", !networkTools.contains(payload["tool_name"] as? String ?? "") { return nil }
        return tool(event == "PreToolUse" ? .pre : .post, name: payload["tool_name"], input: payload["tool_input"], id: payload["tool_use_id"])
            .map { HookReport(tool: $0) }
    }

    // MARK: Tool calls in fingerprints

    /// The end of a tool call, from the events that tell of one, in fingerprints made with `key` (see `HookStep`).
    /// Nil for every other event.
    static func step(harness: String, event: String, payload: [String: Any], key: SymmetricKey) -> HookStep? {
        switch (harness, event) {
        case ("claude", "PostToolUse"), ("qwen", "PostToolUse"):
            return step(name: payload["tool_name"], input: payload["tool_input"], failed: false, error: nil, answer: payload["tool_response"], key: key)
        case ("claude", "PostToolUseFailure"), ("qwen", "PostToolUseFailure"):
            // A call that the person interrupted did not fail.
            guard payload["is_interrupt"] as? Bool != true else { return nil }
            return step(name: payload["tool_name"], input: payload["tool_input"], failed: true, error: payload["error"], key: key)
        case ("codex", "PostToolUse"):
            // Codex runs this hook after a command that exited with an error too, and says nothing of how a call went.
            return step(name: payload["tool_name"], input: payload["tool_input"], failed: nil, error: nil, answer: payload["tool_response"], key: key)
        case ("copilot", "postToolUse"):
            let result = payload["toolResult"] as? [String: Any] ?? [:]
            let text = result["textResultForLlm"] as? String
            // Copilot CLI counts a command that exited with an error as a success, and adds its exit code to the text.
            let exit = text.flatMap(exitCode)
            let failed = (result["resultType"] as? String).map { $0 != "success" } ?? false || (exit ?? 0) != 0
            return step(name: payload["toolName"], input: payload["toolArgs"] ?? payload["toolInput"], failed: failed,
                        error: failed ? text : nil, answer: text, key: key)
        case ("copilot", "postToolUseFailure"):
            let error = (payload["error"] as? [String: Any])?["message"] ?? payload["error"]
            return step(name: payload["toolName"], input: payload["toolArgs"] ?? payload["toolInput"], failed: true, error: error, key: key)
        case ("opencode", "tool"):
            // What the app's plugin passes on of a tool's part once it is over. A command that exited with an error is
            // completed, with its exit code; a tool that threw is an error. One that the person interrupted is neither.
            guard payload["interrupted"] as? Bool != true else { return nil }
            let exit = (payload["exit"] as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0.intValue }
            let failed = payload["status"] as? String == "error" || (exit ?? 0) != 0
            return step(name: payload["tool"], input: payload["input"], failed: failed, error: failed ? payload["error"] : nil, key: key)
        case ("pi", "tool_result"), ("omp", "tool_result"):
            // What the app's extension passes on of a tool's result: Pi counts a command that exited with an error as one.
            let failed = payload["isError"] as? Bool == true
            return step(name: payload["toolName"], input: payload["input"], failed: failed, error: failed ? payload["error"] : nil, key: key)
        default:
            return nil
        }
    }
    /// The programs that only look, by a command's first words. Any other may change something.
    static let looking: Set<String> = ["ls", "cat", "head", "tail", "wc", "grep", "egrep", "rg", "fd", "tree", "pwd", "which", "file", "stat", "du", "df", "ps",
                                       "echo", "date", "sleep", "wait", "diff", "git status", "git diff", "git log", "git show", "git blame"]
    /// A command as it was written: Codex says each inside the shell that runs it, `/bin/zsh -lc 'npm test'`, or as a list of those
    /// words. Anything that is more than that stays as it is.
    static func inside(_ value: Any?) -> Any? {
        let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish"]
        if let list = value as? [String], list.count >= 3, shells.contains(URL(fileURLWithPath: list[0]).lastPathComponent),
           list[list.count - 2].hasPrefix("-"), list[list.count - 2].hasSuffix("c") { return list[list.count - 1] }
        guard let text = value as? String,
              let way = text.range(of: #"^\s*(\S*/)?(sh|bash|zsh|dash|fish)\s+-[a-z]*c\s+"#, options: .regularExpression) else { return value }
        let rest = text[way.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard let quote = rest.first, quote == "'" || quote == "\"" else { return rest.contains(where: \.isWhitespace) || rest.isEmpty ? value : rest }
        guard rest.count > 1, rest.last == quote else { return value }
        // What stands for a quote inside is put aside: a bare one ends the shell's words early.
        let aside = "\u{0}", inner = String(rest.dropFirst().dropLast())
        let bare = quote == "'" ? inner.replacingOccurrences(of: #"'\''"#, with: aside).replacingOccurrences(of: #"'"'"'"#, with: aside) : inner.replacingOccurrences(of: #"\""#, with: aside)
        guard !bare.contains(quote) else { return value }
        let whole = bare.replacingOccurrences(of: aside, with: String(quote))
        return quote == "'" ? whole : whole.replacingOccurrences(of: #"\\([\\$`])"#, with: "$1", options: .regularExpression)
    }
    /// Whether a step only waits, or asks how something that runs gets on: `sleep 60 && gh run list`, the browser's own wait, and the
    /// tools that harnesses have for it.
    static func waits(_ name: String, _ command: Any?) -> Bool {
        let tool = name.lowercased().split { ".:/".contains($0) }.last.map(String.init) ?? ""
        if ["bashoutput", "taskoutput", "read_bash", "read_agent", "wait", "sleep"].contains(tool) || tool.hasPrefix("wait_") || tool.hasSuffix("_wait") { return true }
        guard let text = command as? String else { return false }
        return text.range(of: #"(^|[;&|(\n]\s*|\b(do|then|time)\s+)\s*(sleep\s+[\d$."]|wait(\s|;|$))"#, options: .regularExpression) != nil
            || text.range(of: #"(SHELLSTAR_BROWSER_HELPER\}?"?|shellstar-browser"?)\s+wait\b"#, options: .regularExpression) != nil
    }
    /// Whether a command may change something: one of its programs is not one that only looks, or it writes to a file.
    static func alters(_ value: Any?) -> Bool {
        let text: String
        switch value {
        case let one as String: text = one
        case let list as [String]: text = list.last ?? ""
        default: return false
        }
        // Its way into a folder is none of its commands.
        let command = text.replacingOccurrences(of: #"^\s*cd\s+[^;|&<>]+&&\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*(2>&1|[12&]?>\s*/dev/null)"#, with: "", options: .regularExpression)
        let parts = command.components(separatedBy: CharacterSet(charactersIn: ";|&\n"))
            .filter { part in !["", "cd", "pushd", "popd", ":", "true"].contains(part.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "") }
        return parts.isEmpty || command.contains { "<>`$".contains($0) } || !parts.allSatisfy { words($0).map(looking.contains) ?? false }
    }
    /// The tools that change a file, in any harness's words, by their names in small letters.
    static let editing: Set<String> = ["edit", "multiedit", "write", "notebookedit", "replace", "write_file", "create", "patch",
                                       "str_replace_editor", "str_replace_based_edit_tool"]
    /// `more`: what belongs to the call and is not in its input. `answer`: what it gave back. `exact`: nothing of that is left
    /// out (see `HookPrint.answer`).
    static func step(name: Any?, input: Any?, more: String = "", failed: Bool?, error: Any?, answer: Any? = nil, exact: Bool = false, key: SymmetricKey) -> HookStep? {
        guard let name = token(name, limit: 64) else { return nil }
        var fields = input as? [String: Any] ?? [:]
        if let text = input as? String, text.utf8.count <= HookWire.inputLimit,
           let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] { fields = object }
        var step = HookStep(name: name, call: HookPrint.of(name + "\n" + HookPrint.canonical(input) + more, key: key), failed: failed)
        if failed == true, let error, !(error is NSNull) {
            let text = error as? String ?? HookPrint.canonical(error)
            step.error = HookPrint.of(HookPrint.error(text), key: key)
        }
        if failed != true, let answer, !(answer is NSNull) {
            step.answer = HookPrint.of(HookPrint.answer(answer as? String ?? HookPrint.canonical(answer), exact: exact), key: key)
        }
        let run = inside(fields["command"] ?? fields["cmd"])
        // A file's name is the user's own, and is shown; its path is only compared. An editor's `view` changes nothing.
        if editing.contains(name.lowercased()), fields["command"] as? String != "view", let path = editedPath(fields) {
            step.file = HookPrint.of(path, key: key)
            step.fileName = line(URL(fileURLWithPath: path).lastPathComponent).flatMap { $0.isEmpty || $0.count > 80 ? nil : $0 }
            step.changes = true
        } else {
            step.command = stepWords(run)
            // An editor's own `command`, such as `view`, is no command for the shell.
            if !editing.contains(name.lowercased()), alters(run) { step.changes = true }
        }
        if waits(name, run) { step.waits = true }
        let command = fields["command"] as? String ?? fields["cmd"] as? String ?? ""
        if name.hasSuffix("browser_click") || name.hasSuffix("browser_press")
            || command.range(of: #"(SHELLSTAR_BROWSER_HELPER\}?"?|shellstar-browser"?)\s+(click|press)\b"#, options: .regularExpression) != nil { step.clicks = true }
        return step
    }
    /// The file a tool changes, under any harness's name for it. Oh My Pi gives the paths a patch is for.
    private static func editedPath(_ fields: [String: Any]) -> String? {
        for name in ["file_path", "notebook_path", "filePath", "path"] {
            if let path = fields[name] as? String, !path.isEmpty, path.utf8.count <= 4096 { return path }
        }
        if let paths = fields["paths"] as? [String], paths.count == 1, let path = paths.first, !path.isEmpty, path.utf8.count <= 4096 { return path }
        return nil
    }
    /// A command's first words (see `words`), and the script that `npm run` and the like ran: a package's own name for
    /// it, which says what failed: `npm run test:contrast`.
    static func stepWords(_ value: Any?) -> String? {
        let command: String?, text: String
        switch value {
        case let one as String: (command, text) = (words(one), one)
        case let list as [String]: (command, text) = (words(list), list.joined(separator: " "))
        default: return nil
        }
        guard let command, ["npm run", "pnpm run", "yarn run", "bun run"].contains(command) else { return command }
        let program = String(command.prefix { $0 != " " })
        let parts = text.prefix(4096).split(whereSeparator: { " \t\n;|&\"'()".contains($0) }).map(String.init)
        guard let at = parts.indices.first(where: { URL(fileURLWithPath: parts[$0]).lastPathComponent == program && $0 + 2 < parts.count && parts[$0 + 1] == "run" })
        else { return command }
        let script = parts[at + 2]
        guard script.count <= 40, script.unicodeScalars.allSatisfy(\.isASCII),
              script.unicodeScalars.first.map({ CharacterSet.alphanumerics.contains($0) }) == true,
              script.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || ":._-".unicodeScalars.contains($0) })
        else { return command }
        return command + " " + script
    }
    /// The exit code that Copilot CLI adds to a command's output: "<shellId: 0 completed with exit code 1>".
    static func exitCode(_ text: String) -> Int? {
        guard let range = text.range(of: "completed with exit code ", options: .backwards) else { return nil }
        let digits = text[range.upperBound...].prefix { $0.isNumber || $0 == "-" }
        return Int(digits)
    }

    /// A tool call in the few words the app keeps of it: its name and id, the host of its `url`, and its `command`'s
    /// first words. Nil without a name that can be one. Copilot CLI gives the input as JSON text.
    static func tool(_ phase: HookTool.Phase, name: Any?, input: Any?, id: Any?) -> HookTool? {
        guard let name = token(name, limit: 64) else { return nil }
        var fields = input as? [String: Any] ?? [:]
        if let text = input as? String, text.utf8.count <= HookWire.inputLimit,
           let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] { fields = object }
        let command: String? = switch fields["command"] ?? fields["cmd"] {
        case let text as String: words(text)
        // Codex's shell takes its command as a list of words, often a shell's own `-c` and a script.
        case let list as [String]: words(list)
        default: nil
        }
        return HookTool(phase: phase, name: name, id: token(id, limit: 80), host: host(fields["url"]), command: command)
    }
    /// A name or an id: letters, digits and `_.:-` only.
    static func token(_ value: Any?, limit: Int) -> String? {
        guard let text = value as? String, !text.isEmpty, text.count <= limit,
              text.unicodeScalars.allSatisfy({ ("a" ... "z").contains($0) || ("A" ... "Z").contains($0) || ("0" ... "9").contains($0) || "_.:-".unicodeScalars.contains($0) })
        else { return nil }
        return text
    }
    /// The host of a web address, in small letters. Nil for anything that is not one: a path, a query.
    static func host(_ value: Any?) -> String? {
        guard let text = value as? String, text.count <= 8192,
              let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), ["http", "https", "ws", "wss"].contains(scheme),
              var host = parts.host?.lowercased() else { return nil }
        if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty, host.count <= 253,
              host.unicodeScalars.allSatisfy({ ("a" ... "z").contains($0) || ("0" ... "9").contains($0) || ".-:".unicodeScalars.contains($0) })
        else { return nil }
        return host
    }
    /// Programs whose second word is a subcommand, which says what they did: `npm install`, `git clone`. Any other
    /// program is named alone, since its second word may be a path, an address or a value.
    static let subcommands: Set<String> = [
        "npm", "npx", "pnpm", "pnpx", "yarn", "bun", "bunx", "deno", "git", "gh", "pip", "pip3", "uv", "uvx", "poetry", "pipx", "conda",
        "cargo", "rustup", "go", "brew", "port", "gem", "bundle", "composer", "mvn", "gradle", "dotnet", "swift", "docker", "podman",
        "kubectl", "helm", "terraform", "make", "hermes", "openclaw",
    ]
    /// The shell words that only prepare the command, which are passed over: `cd app && npm install` is `npm install`.
    static let preparing: Set<String> = ["cd", "pushd", "popd", "export", "unset", "set", "source", ".", ":", "true"]
    /// What stands before a program and is not it.
    static let wrappers: Set<String> = ["sudo", "env", "time", "nohup", "exec", "command", "builtin", "nice"]

    /// A command's program, by its name, and its subcommand when it has one. Nil when none can be told safely.
    static func words(_ command: String) -> String? {
        let text = String(command.prefix(4096))
        for segment in text.components(separatedBy: CharacterSet(charactersIn: ";|&\n")) {
            var parts = segment.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            // `NAME=value` before a program sets its environment; wrappers come before it too.
            while let first = parts.first, assignment(first) || wrappers.contains(first) { parts.removeFirst() }
            guard let first = parts.first else { continue }
            if preparing.contains(first) { continue }
            let program = URL(fileURLWithPath: first).lastPathComponent
            guard program.count <= 40, program.unicodeScalars.first.map({ CharacterSet.alphanumerics.contains($0) }) == true,
                  program.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "._+-".unicodeScalars.contains($0) }),
                  program.unicodeScalars.allSatisfy(\.isASCII) else { return nil }
            if subcommands.contains(program), parts.count > 1, let next = subcommand(parts[1]) { return program + " " + next }
            return program
        }
        return nil
    }
    /// Codex's command as a list of words: a shell's script, or the words themselves.
    static func words(_ list: [String]) -> String? {
        guard let first = list.first else { return nil }
        let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish"]
        if shells.contains(URL(fileURLWithPath: first).lastPathComponent), list.count >= 3, list[list.count - 2].hasPrefix("-"),
           list[list.count - 2].hasSuffix("c") { return words(list[list.count - 1]) }
        return words(list.prefix(2).joined(separator: " "))
    }
    private static func assignment(_ word: String) -> Bool {
        guard let equals = word.firstIndex(of: "="), equals != word.startIndex else { return false }
        return word[..<equals].unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "_" }
    }
    /// A subcommand: a short word of small letters, never an option, a path or a value.
    private static func subcommand(_ word: String) -> String? {
        guard word.count <= 24, let first = word.unicodeScalars.first, ("a" ... "z").contains(first),
              word.unicodeScalars.allSatisfy({ ("a" ... "z").contains($0) || ("0" ... "9").contains($0) || $0 == "-" }) else { return nil }
        return word
    }

    /// "approve Bash: npm test", as Claude Code words a permission it waits for. The detail is the command, or else
    /// the path or address the tool is about.
    static func approve(_ tool: Any?, _ input: Any?) -> String {
        let name = line(tool) ?? ""
        let fields = input as? [String: Any] ?? [:]
        let detail = ["command", "cmd", "file_path", "path", "filePath", "url", "description"].lazy
            .compactMap { key -> String? in
                if let text = fields[key] as? String { return text }
                // Codex's shell takes its command as a list of words.
                if let words = fields[key] as? [String] { return words.joined(separator: " ") }
                return nil
            }.first.flatMap(line) ?? ""
        let text = name.isEmpty ? "approve" : "approve " + name
        return detail.isEmpty ? text : line(text + ": " + detail) ?? text
    }

    /// One line of text, without control characters and cut short. An error that is a JSON object of its own, as
    /// servers send them, gives its message, and its code when it has one: oMLX names its memory guard's refusals
    /// only there, and the app tells those apart.
    static func line(_ value: Any?) -> String? {
        guard var text = value as? String else { return nil }
        // "500: {"type":"api_error","message":"…","code":"…"}" says "500: … (code)".
        if let brace = text.firstIndex(of: "{"), text.distance(from: text.startIndex, to: brace) <= 16, text.hasSuffix("}"),
           let inner = try? JSONSerialization.jsonObject(with: Data(text[brace...].utf8)) as? [String: Any] {
            let error = inner["error"] as? [String: Any]
            if let message = (inner["message"] ?? error?["message"]) as? String {
                let code = [error?["omlx_code"], error?["code"], inner["omlx_code"], inner["code"]].lazy.compactMap { $0 as? String }
                    .first { !$0.isEmpty && $0.count <= 40 && $0.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "_" } }
                text = String(text[..<brace]) + message + (code.map { message.contains($0) ? "" : " (\($0))" } ?? "")
            }
        }
        var result = "", space = false
        for scalar in text.unicodeScalars.prefix(HookWire.textLimit * 8) {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) || CharacterSet.controlCharacters.contains(scalar) {
                space = !result.isEmpty
                continue
            }
            if space { result += " "; space = false }
            result.unicodeScalars.append(scalar)
        }
        guard result.count > HookWire.textLimit else { return result }
        return String(result.prefix(HookWire.textLimit - 1)) + "…"
    }
    /// A token count, when it is one.
    static func count(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double >= 0, double < Double(HookWire.mostTokens) else { return nil }
        return Int(double)
    }
    /// A count that says something: none is no context.
    private static func positive(_ value: Int?) -> Int? { value.flatMap { $0 > 0 ? $0 : nil } }
    private static func sum(_ values: Int?...) -> Int? {
        let known = values.compactMap { $0 }
        return known.isEmpty ? nil : known.reduce(0, +)
    }
}

/// The person's own status line for Claude Code, which the app's status line runs and shows in its place. Claude Code
/// takes one status line, from the most specific settings that have one: the project's local file, the project's
/// file, then the person's own. The app's comes from the command line, which goes before all of these, so theirs is
/// looked up where Claude Code would have found it.
enum TheirStatusline {
    static func command(payload: [String: Any], environment: [String: String], home: String) -> String? {
        let workspace = payload["workspace"] as? [String: Any]
        let project = (workspace?["project_dir"] as? String) ?? (payload["cwd"] as? String)
        var files: [String] = []
        if let project, project.hasPrefix("/") {
            files += [project + "/.claude/settings.local.json", project + "/.claude/settings.json"]
        }
        let folder = environment["CLAUDE_CONFIG_DIR"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + "/.claude"
        files.append(folder + "/settings.json")
        for file in files {
            guard let data = FileManager.default.contents(atPath: file), data.count <= 1 << 20,
                  let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let line = settings["statusLine"] as? [String: Any] else { continue }
            // The first file that has one decides, as in Claude Code, even with a kind this cannot run.
            guard (line["type"] as? String ?? "command") == "command", let command = line["command"] as? String,
                  !command.allSatisfy(\.isWhitespace), !command.contains("\0") else { return nil }
            return command
        }
        return nil
    }
}

/// The custom endpoint's key, asked of the app on the hook socket rather than read from the Keychain: a program that
/// anyone can start would hand the key to any program called by a harness's name. The app's own launcher, `--run
/// endpoint launch …` in a chat's shell, asks here, and so does `shellstar-hook key`, which Claude Code's
/// `apiKeyHelper` and the providers the app gives other harnesses run. The app answers only a process in one of its
/// chats on the endpoint, or on oMLX, whose key it reads from oMLX's settings, for a harness that oMLX does not start.
enum HookAsk {
    /// The question, a line of its own.
    static let line = #"{"version":1,"ask":"key"}"#
    struct Question: Codable { var version: Int; var ask: String }
    /// `server`: the address the key belongs to, as the Keychain has it. It goes to no other.
    struct Answer: Codable { var key: String; var server: String? = nil }

    nonisolated static func parse(_ line: [UInt8]) -> Bool {
        guard line.count <= 64, let question = try? JSONDecoder().decode(Question.self, from: Data(line)) else { return false }
        return question.version == HookWire.version && question.ask == "key"
    }

    /// The key from the app that listens on `socket`. Nil when none answers, as when the app does not run or the asker
    /// is not in one of its chats on the endpoint. Blocks for at most `within` seconds.
    nonisolated static func key(socket: URL, within seconds: Int = 5) -> String? { answer(socket: socket, within: seconds)?.key }
    nonisolated static func answer(socket: URL, within seconds: Int = 5) -> Answer? {
        let bytes = Array(socket.path.utf8)
        var address = sockaddr_un()
        guard !bytes.isEmpty, bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { Darwin.close(descriptor) }
        var noSignal: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var wait = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        let question = Array(line.utf8) + [10]
        guard connected == 0, question.withUnsafeBufferPointer({ Darwin.write(descriptor, $0.baseAddress, $0.count) }) == question.count
        else { return nil }
        var input: [UInt8] = [], buffer = [UInt8](repeating: 0, count: 4096)
        while input.count <= HookWire.lineLimit, !input.contains(10) {
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { break }
            input += buffer[..<count]
        }
        guard let end = input.firstIndex(of: 10),
              let answer = try? JSONDecoder().decode(Answer.self, from: Data(input[..<end])) else { return nil }
        return answer
    }
}
