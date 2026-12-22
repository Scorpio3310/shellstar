import Foundation

/// The harnesses' payloads, as they came from real runs (Codex 0.177.4, Copilot CLI 1.0.125, OpenCode 1.19.6 through the
/// app's plugin, Pi 1.10.0 through the app's extension, Claude Code 2.1.346's status line) against a scripted model, and
/// Qwen Code 0.30.1's against llama-server.
/// Paths and the prompt are made up; the shapes are theirs.
private enum Recorded {
    static let codexPrompt = #"{"session_id":"01a276ab-ae5b-7880-8889-0bbae3d28142","turn_id":"01a276ab-c60f-76a0-8b8c-272a546a6538","transcript_path":"/Users/person/.codex/sessions/2026/12/14/rollout.jsonl","cwd":"/Users/person/project","hook_event_name":"UserPromptSubmit","model":"demo-model","permission_mode":"default","prompt":"Write the file"}"#
    static let codexPermission = #"{"session_id":"01a276ab-ae5b-7880-8889-0bbae3d28142","turn_id":"01a276ab-c60f-76a0-8b8c-272a546a6538","transcript_path":"/Users/person/.codex/sessions/2026/12/14/rollout.jsonl","cwd":"/Users/person/project","hook_event_name":"PermissionRequest","model":"demo-model","permission_mode":"default","tool_name":"Bash","tool_input":{"command":"touch hook-check.txt && echo written","description":"Write the file for the hook check"}}"#
    static let codexTool = #"{"session_id":"01a276ab-ae5b-7880-8889-0bbae3d28142","turn_id":"01a276ab-c60f-76a0-8b8c-272a546a6538","transcript_path":"/Users/person/.codex/sessions/2026/12/14/rollout.jsonl","cwd":"/Users/person/project","hook_event_name":"PostToolUse","model":"demo-model","permission_mode":"default","tool_name":"Bash","tool_input":{"command":"touch hook-check.txt && echo written"},"tool_response":"written\n","tool_use_id":"call_agent2"}"#
    static let codexRequest = #"{"kind":"sampling","request_id":"6d895fa0-6694-4e01-985b-b415ffbdc702","attempt_number":1,"session_id":"01a276ab-ae5b-7880-8889-0bbae3d28142","thread_id":"01a276ab-ae5b-7880-8889-0bbae3d28142","turn_id":"01a276ab-c60f-76a0-8b8c-272a546a6538","cwd":"/Users/person/project","transcript_path":"/Users/person/.codex/sessions/2026/12/14/rollout.jsonl","model":"demo-model","hook_event_name":"PostModelRequest","status":"completed","error":null,"token_usage":{"input_tokens":1234,"cached_input_tokens":0,"cache_write_input_tokens":0,"output_tokens":56,"reasoning_output_tokens":0,"total_tokens":1290},"response_id":"resp_agent2"}"#
    static let codexFailed = #"{"kind":"sampling","request_id":"a18072a1-524e-4ec7-a6ab-6bfe7f050f72","attempt_number":1,"session_id":"01a276c5-301d-7e81-8f21-9fdc680f95dc","thread_id":"01a276c5-301d-7e81-8f21-9fdc680f95dc","turn_id":"01a276c5-40a7-74c0-b055-f48576e34075","cwd":"/Users/person/project","model":"demo-model","hook_event_name":"PostModelRequest","status":"failed","error":"We’re currently experiencing high demand, which may cause temporary errors.","token_usage":null,"response_id":null}"#
    static let codexCancelled = #"{"kind":"sampling","request_id":"a18072a1-524e-4ec7-a6ab-6bfe7f050f72","attempt_number":6,"session_id":"01a276c5-301d-7e81-8f21-9fdc680f95dc","thread_id":"01a276c5-301d-7e81-8f21-9fdc680f95dc","turn_id":"01a276c5-40a7-74c0-b055-f48576e34075","cwd":"/Users/person/project","model":"demo-model","hook_event_name":"PostModelRequest","status":"cancelled","error":null,"token_usage":null,"response_id":null}"#
    static let codexStop = #"{"session_id":"01a276ab-ae5b-7880-8889-0bbae3d28142","turn_id":"01a276ab-c60f-76a0-8b8c-272a546a6538","transcript_path":"/Users/person/.codex/sessions/2026/12/14/rollout.jsonl","cwd":"/Users/person/project","hook_event_name":"Stop","model":"demo-model","permission_mode":"default","stop_hook_active":false,"last_assistant_message":"Done: the file is written."}"#
    static let codexInterrupt = #"{"session_id":"01a276c5-301d-7e81-8f21-9fdc680f95dc","turn_id":"01a276c5-40a7-74c0-b055-f48576e34075","transcript_path":"/Users/person/.codex/sessions/2026/12/14/rollout.jsonl","cwd":"/Users/person/project","hook_event_name":"Interrupt","model":"demo-model","permission_mode":"default"}"#

    static let copilotPrompt = #"{"sessionId":"29e76e86-b51e-4d5e-bbc1-ca7ff0b144b9","timestamp":1797288445761,"cwd":"/Users/person/project","prompt":"Write the file"}"#
    static let copilotPermission = #"{"hookName":"permissionRequest","sessionId":"29e76e86-b51e-4d5e-bbc1-ca7ff0b144b9","timestamp":1797288446723,"cwd":"/Users/person/project","toolName":"bash","toolInput":{"command":"touch hook-check.txt && echo written"},"permissionSuggestions":[]}"#
    static let copilotNotification = #"{"sessionId":"29e76e86-b51e-4d5e-bbc1-ca7ff0b144b9","timestamp":1797288446751,"cwd":"/Users/person/project","message":"Run command: touch hook-check.txt && echo written","title":"Permission needed","hook_event_name":"Notification","notification_type":"permission_prompt"}"#
    static let copilotTool = #"{"sessionId":"29e76e86-b51e-4d5e-bbc1-ca7ff0b144b9","timestamp":1797288450202,"cwd":"/Users/person/project","toolCallId":"call_agent22","toolName":"bash","toolArgs":{"command":"touch hook-check.txt && echo written","description":"Write a file for the hook check"},"toolResult":{"resultType":"success","textResultForLlm":"written\n<shellId: 0 completed with exit code 0>"}}"#
    static let copilotStop = #"{"sessionId":"29e76e86-b51e-4d5e-bbc1-ca7ff0b144b9","timestamp":1797288450239,"cwd":"/Users/person/project","transcriptPath":"/Users/person/.copilot/session-state/29e76e86/events.jsonl","stopReason":"end_turn","stop_hook_active":false}"#
    static let copilotError = #"{"sessionId":"29e76e86-b51e-4d5e-bbc1-ca7ff0b144b9","timestamp":1797288460884,"cwd":"/Users/person/project","errorContext":"model_call","recoverable":true,"error":{"message":"{\"type\":\"api_error\",\"message\":\"Prompt is too long for the hook check\",\"code\":\"prefill_memory_exceeded\"}","name":"Error","stack":"Error: {\"type\":\"api_error\"}\n   0: <unknown>\n   1: <unknown>"}}"#

    // What the app's OpenCode plugin passes on: the event's own properties, cut down.
    static let opencodeBusy = #"{"status":{"type":"busy"}}"#
    static let opencodePermission = #"{"permission":"bash","patterns":["touch hook-check.txt","echo written"],"metadata":{"command":"touch hook-check.txt && echo written"}}"#
    static let opencodeReply = #"{"info":{"role":"assistant","tokens":{"total":1290,"input":1234,"output":56,"reasoning":0,"cache":{"write":0,"read":0}}}}"#
    static let opencodeIdle = #"{"error":null}"#
    static let opencodeStopped = #"{"error":"Session too large to compact - context exceeds model limit even after stripping media"}"#

    // What the app's Pi extension passes on.
    static let piReply = #"{"usage":{"input":1234,"output":56,"cacheRead":0,"cacheWrite":0,"reasoning":0,"totalTokens":1290,"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":0,"totalFromProvider":false}}}"#
    static let piEmptyReply = #"{"usage":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"totalTokens":0,"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":0}}}"#
    static let piFailed = #"{"aborted":false,"error":"500: {\"type\":\"api_error\",\"message\":\"Prompt is too long for the hook check\",\"code\":\"prefill_memory_exceeded\"}"}"#
    static let piSettled = #"{"aborted":false,"error":null}"#

    static let qwenPrompt = #"{"session_id":"bcff7b8a-de3a-43be-9a70-2e764ae5486a","transcript_path":"/Users/person/.qwen/projects/-Users-person-project/chats/bcff7b8a.jsonl","cwd":"/Users/person/project","hook_event_name":"UserPromptSubmit","timestamp":"2026-12-15T12:22:11.388Z","permission_mode":"auto","prompt_id":"bcff7b8a-de3a-43be-9a70-2e764ae5486a########0","prompt":"Write the file","submitted_prompt":"Write the file"}"#
    static let qwenStop = #"{"session_id":"bcff7b8a-de3a-43be-9a70-2e764ae5486a","transcript_path":"/Users/person/.qwen/projects/-Users-person-project/chats/bcff7b8a.jsonl","cwd":"/Users/person/project","hook_event_name":"Stop","timestamp":"2026-12-15T12:22:15.836Z","permission_mode":"auto","prompt_id":"bcff7b8a-de3a-43be-9a70-2e764ae5486a########0","stop_hook_active":false,"last_assistant_message":"Done.","background_tasks":[],"crons":[],"context_usage":0.17352294921875,"context_limit":32768,"input_tokens":5686}"#
    static let qwenFailed = #"{"session_id":"77946573-acad-410c-afe9-003868daee2a","transcript_path":"/Users/person/.qwen/projects/-Users-person-project/chats/77946573.jsonl","cwd":"/Users/person/project","hook_event_name":"StopFailure","timestamp":"2026-12-15T12:22:31.501Z","permission_mode":"auto","prompt_id":"77946573-acad-410c-afe9-003868daee2a########0","error":"authentication_failed","error_details":"401 Invalid API Key"}"#

    // What the app's Oh My Pi extension passes on (Oh My Pi 19.6.1 against llama-server).
    static let ompReply = #"{"usage":{"input":10137,"output":6,"cacheRead":5,"cacheWrite":0,"totalTokens":10148,"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":0}}}"#

    static let claudeStatus = #"{"session_id":"b14b69a7-e916-4f79-bac2-cf375e0e45d4","transcript_path":"/Users/person/.claude/projects/-Users-person-project/b14b69a7.jsonl","cwd":"/Users/person/project","prompt_id":"21b7fb0f-d43e-4f65-8f15-b167e84d7715","effort":{"level":"high"},"model":{"id":"demo-model","display_name":"demo-model"},"workspace":{"current_dir":"/Users/person/project","project_dir":"/Users/person/project","added_dirs":[]},"version":"2.1.346","output_style":{"name":"default"},"cost":{"total_cost_usd":0.024224000000000002,"total_duration_ms":53928,"total_api_duration_ms":894,"total_lines_added":0,"total_lines_removed":0},"context_window":{"total_input_tokens":1234,"total_output_tokens":56,"context_window_size":1000000,"current_usage":{"input_tokens":1234,"output_tokens":56,"cache_creation_input_tokens":0,"cache_read_input_tokens":0},"used_percentage":0,"remaining_percentage":100},"exceeds_200k_tokens":false,"fast_mode":false,"thinking":{"enabled":true}}"#
    static let claudeFirst = #"{"session_id":"b14b69a7-e916-4f79-bac2-cf375e0e45d4","cwd":"/Users/person/project","workspace":{"current_dir":"/Users/person/project","project_dir":"/Users/person/project","added_dirs":[]},"context_window":{"total_input_tokens":0,"total_output_tokens":0,"context_window_size":1000000,"current_usage":null,"used_percentage":null,"remaining_percentage":null}}"#
}

extension Tests {
    static func hooks(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("hooks")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        hookEvents()
        try hookWiring(root)
        try await hookChats(root)
        try await hookControl(root)
        try await hookHelper(root)
        try await stuck(root)
    }

    // MARK: What each harness's payload says

    static func hookEvents() {
        func report(_ harness: String, _ event: String, _ payload: String) -> HookReport? {
            HookEvents.report(harness: harness, event: event, payload: Data(payload.utf8))
        }
        let approve = "approve Bash: touch hook-check.txt && echo written"
        check(report("codex", "UserPromptSubmit", Recorded.codexPrompt) == HookReport(state: .working)
              && report("codex", "PostToolUse", Recorded.codexTool)
                == HookReport(state: .working, tool: HookTool(phase: .post, name: "Bash", id: "call_agent2", command: "touch")),
              "Codex works from the prompt on, and again after each tool, which it names with its command's program. Of the prompt and the tool's output nothing is kept")
        check(report("codex", "PermissionRequest", Recorded.codexPermission) == HookReport(state: .waiting, kind: "permission", text: approve),
              "Codex waiting for an approval says for which command, in Claude Code's words")
        check(report("codex", "PostModelRequest", Recorded.codexRequest) == HookReport(context: 1290, input: 1234, output: 56),
              "A request that went through: the conversation takes what the request took. Codex runs this hook beside the "
              + "approval's or the turn's end, so it says nothing of the state that could come after theirs")
        check(report("codex", "PostModelRequest", Recorded.codexRequest.replacingOccurrences(of: #""attempt_number":1"#, with: #""attempt_number":2"#))
                == HookReport(state: .working, context: 1290, input: 1234, output: 56)
              && report("codex", "PostModelRequest", Recorded.codexRequest.replacingOccurrences(of: #""kind":"sampling""#, with: #""kind":"compact""#)
                    .replacingOccurrences(of: #""attempt_number":1"#, with: #""attempt_number":2"#))?.state == nil,
              "A request that went through after a failed attempt: Codex works again. Its own requests say nothing of the turn")
        check(report("codex", "PostModelRequest", Recorded.codexFailed)
                == HookReport(state: .failed, text: "We\u{2019}re currently experiencing high demand, which may cause temporary errors.")
              && report("codex", "PostModelRequest", Recorded.codexCancelled) == nil,
              "A failed request is a stop with Codex's own words; a cancelled one says nothing")
        check(report("codex", "Stop", Recorded.codexStop) == HookReport(state: .done)
              && report("codex", "Interrupt", Recorded.codexInterrupt) == HookReport(state: .idle)
              && report("codex", "SessionStart", Recorded.codexStop) == nil,
              "Codex's turn ends done, or idle when the person interrupted it. Other events say nothing")

        check(report("copilot", "userPromptSubmitted", Recorded.copilotPrompt) == HookReport(state: .working)
              && report("copilot", "postToolUse", Recorded.copilotTool)
                == HookReport(state: .working, tool: HookTool(phase: .post, name: "bash", id: "call_agent22", command: "touch"))
              && report("copilot", "agentStop", Recorded.copilotStop) == HookReport(state: .done),
              "Copilot CLI works from the prompt on and is done when its agent stops")
        check(report("copilot", "permissionRequest", Recorded.copilotPermission)
                == HookReport(state: .waiting, kind: "permission", text: "approve bash: touch hook-check.txt && echo written")
              && report("copilot", "notification", Recorded.copilotNotification)
                == HookReport(state: .waiting, kind: "permission", text: "Run command: touch hook-check.txt && echo written", asks: true),
              "Copilot CLI waiting for an approval says for which command; its notification about the same says that it shows the question now")
        check(report("copilot", "errorOccurred", Recorded.copilotError)
                == HookReport(state: .failed, text: "Prompt is too long for the hook check (prefill_memory_exceeded)")
              && TurnError.describe("Prompt is too long for the hook check (prefill_memory_exceeded)") == TurnError.memoryExceeded
              && HookEvents.line(#"429: {"error":{"message":"Slow down","code":"rate_limit_exceeded"}}"#) == "429: Slow down (rate_limit_exceeded)"
              && HookEvents.line(#"{"message":"Bad code","code":"a b"}"#) == "Bad code",
              "Copilot CLI's error is the server's own message and code, not the JSON around it or the stack, and the app knows oMLX's memory guard by it")

        check(report("opencode", "session.status", Recorded.opencodeBusy) == HookReport(state: .working)
              && report("opencode", "session.status", #"{"status":{"type":"idle"}}"#) == nil
              && report("opencode", "permission.replied", "{}") == HookReport(state: .working),
              "OpenCode works while its conversation is busy, and again once a permission is answered")
        check(report("opencode", "permission.asked", Recorded.opencodePermission)
                == HookReport(state: .waiting, kind: "permission", text: "approve bash: touch hook-check.txt && echo written")
              && report("opencode", "permission.asked", #"{"permission":"edit","patterns":["src/a.swift"],"metadata":{}}"#)?.text
                == "approve edit: src/a.swift",
              "OpenCode waiting for a permission says for which command, or for which files")
        check(report("opencode", "session.idle", Recorded.opencodeIdle) == HookReport(state: .done)
              && report("opencode", "session.idle", Recorded.opencodeStopped)
                == HookReport(state: .failed, text: "Session too large to compact - context exceeds model limit even after stripping media"),
              "OpenCode going idle is done, or a stop when its last reply ended in an error")
        check(report("opencode", "message.updated", Recorded.opencodeReply) == HookReport(context: 1290, input: 1234, output: 56)
              && report("opencode", "message.updated", #"{"info":{"role":"user","tokens":{"total":5}}}"#) == nil,
              "An OpenCode reply says what the conversation takes; a message of the person's says nothing")

        check(report("pi", "agent_start", "{}") == HookReport(state: .working)
              && report("pi", "agent_settled", Recorded.piSettled) == HookReport(state: .done)
              && report("pi", "agent_settled", Recorded.piFailed) == HookReport(state: .failed, text: "500: Prompt is too long for the hook check (prefill_memory_exceeded)"),
              "Pi works until it settles, done, or stopped with the server's message and code after its status")
        check(report("pi", "message_end", Recorded.piReply) == HookReport(context: 1290, input: 1234, output: 56)
              && report("pi", "message_end", Recorded.piEmptyReply) == HookReport(input: 0, output: 0),
              "A Pi reply says what it took. One that failed takes no context")
        check(report("pi", "ui_prompt_start", #"{"kind":"confirm","title":"Run rm -rf build?"}"#)
                == HookReport(state: .waiting, kind: "question", text: "Run rm -rf build?")
              && report("pi", "ui_prompt_end", #"{"running":true}"#) == HookReport(state: .working)
              && report("pi", "ui_prompt_end", #"{"running":false}"#) == HookReport(state: .idle),
              "A question from an extension in Pi waits for the person; after it, Pi works or is idle as it was")

        check(report("qwen", "UserPromptSubmit", Recorded.qwenPrompt) == HookReport(state: .working)
              && report("qwen", "PostToolUse", "{}") == HookReport(state: .working)
              && report("qwen", "Stop", Recorded.qwenStop) == HookReport(state: .done, context: 5686)
              && report("qwen", "Stop", #"{"stop_hook_active":false}"#) == HookReport(state: .done),
              "Qwen Code works after a prompt or a tool, and its turn's end says what the conversation takes")
        check(report("qwen", "PermissionRequest", #"{"tool_name":"run_shell_command","tool_input":{"command":"touch made.txt"}}"#)
                == HookReport(state: .waiting, kind: "permission", text: "approve run_shell_command: touch made.txt")
              && report("qwen", "StopFailure", Recorded.qwenFailed) == HookReport(state: .failed, text: "401 Invalid API Key")
              && report("qwen", "StopFailure", #"{"error":"rate_limit","error_details":""}"#) == HookReport(state: .failed, text: "rate_limit")
              && report("qwen", "Notification", "{}") == nil,
              "Qwen Code waiting for an approval says for what, and a failed turn says the error's own words, or its kind")

        check(report("omp", "agent_start", "{}") == HookReport(state: .working)
              && report("omp", "agent_end", #"{"error":null}"#) == HookReport(state: .done)
              && report("omp", "agent_end", #"{"error":"401 Invalid API Key"}"#) == HookReport(state: .failed, text: "401 Invalid API Key")
              && report("omp", "message_end", Recorded.ompReply) == HookReport(context: 10148, input: 10142, output: 6),
              "Oh My Pi works until its turn ends, done or stopped with its last reply's error, and each reply says what it took")
        check(report("omp", "tool_approval_requested", #"{"toolName":"bash","input":{"command":"touch made.txt"}}"#)
                == HookReport(state: .waiting, kind: "permission", text: "approve bash: touch made.txt")
              && report("omp", "tool_approval_resolved", "{}") == HookReport(state: .working) && report("omp", "turn_end", "{}") == nil,
              "Oh My Pi waiting for an approval says for which command, and works again once it is answered")

        check(report("claude", "statusline", Recorded.claudeStatus) == HookReport(context: 1290, totalInput: 1234, totalOutput: 56)
              && report("claude", "statusline", Recorded.claudeFirst) == HookReport(totalInput: 0, totalOutput: 0),
              "Claude Code's status line gives the context of the newest request and what the chat read and wrote. Its cost is not read")

        check(report("vibe", "Stop", Recorded.codexStop) == nil && report("codex", "Stop", "[1,2]") == nil
              && report("codex", "Stop", "not json") == nil && report("codex", "Stop", "") == nil,
              "A harness without hooks, a payload that is not an object, and garbage say nothing")
        let huge = #"{"tool_response":""# + String(repeating: "x", count: HookWire.inputLimit) + #""}"#
        check(report("codex", "PostToolUse", huge) == nil, "A payload larger than any the app reads says nothing")
        check(HookEvents.line("one\ntwo\u{7}\tthree  ") == "one two three"
              && HookEvents.line(String(repeating: "a", count: 400))?.count == HookWire.textLimit
              && HookEvents.line(String(repeating: "a", count: 400))?.hasSuffix("…") == true
              && HookEvents.line(5) == nil,
              "A line of text has no control characters or line breaks, and is cut short")
        check(HookEvents.count(true) == nil && HookEvents.count(-1) == nil && HookEvents.count(1e300) == nil
              && HookEvents.count("12") == nil && HookEvents.count(12.0) == 12,
              "A token count is a number of a size a count can have")
        check(HookEvents.approve("Bash", ["command": ["git", "status"]]) == "approve Bash: git status"
              && HookEvents.approve(nil, nil) == "approve",
              "A command given as words is said as one line; a request without a tool still says what it waits for")

        var usage = HookUsage()
        usage = usage.adding(HookReport(context: 1290, input: 1234, output: 56))
        usage = usage.adding(HookReport(context: 1400, input: 1300, output: 100))
        check(usage == HookUsage(context: 1400, input: 2534, output: 156),
              "Each request's tokens add up over the chat, and the context is the newest request's")
        usage = usage.adding(HookReport(totalInput: 9000, totalOutput: 900))
        check(usage == HookUsage(context: 1400, input: 9000, output: 900) && !HookUsage().known,
              "A total the harness keeps itself replaces the count")
    }

    // MARK: What each harness is given

    static func hookWiring(_ root: URL) throws {
        // Every character a path can have that JSON, TOML or a shell would read as something.
        let odd = root.appendingPathComponent(#"Kljuke 'č' "q" \ $HOME 😀"#)
        let files = odd.appendingPathComponent("config/hooks")
        let setup = HookWiring.Setup(helper: odd.appendingPathComponent("Shellstar.app/Contents/Helpers/shellstar-hook").path,
                                     socket: odd.appendingPathComponent("config/hooks.sock").path, files: files.path)
        func words(_ values: [String: String]) -> [String]? { values[HookWire.wordsVariable].map { $0.components(separatedBy: "\n") } }
        func mode(_ path: String) -> Int? { (try? fm.attributesOfItem(atPath: path))?[.posixPermissions] as? Int }
        func object(_ path: String) -> NSDictionary? {
            fm.contents(atPath: path).flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary }
        }
        let both = [HookWire.socketVariable: setup.socket, HookWire.helperVariable: setup.helper]
        func carries(_ values: [String: String]) -> Bool {
            values[HookWire.socketVariable] == setup.socket && values[HookWire.helperVariable] == setup.helper
        }

        let previous = HookWiring.active
        HookWiring.activate(setup)
        let activated = HookWiring.active
        HookWiring.activate(previous)
        check(activated == setup, "What new chats are started with is set and taken back")
        for tool in ["hermes", "openclaw", "goose", "newcomer"] {
            check(HookWiring.environment(tool: tool, setup: setup, base: [:]).isEmpty, "\(tool) has no hooks that can be given for one run, and gets nothing")
        }
        let omp = HookWiring.environment(tool: "omp", setup: setup, base: [:])
        let ompFile = (setup.files as NSString).appendingPathComponent(HookWiring.ompFile)
        check(carries(omp) && omp[HookWire.wordsVariable] == "-e\n" + ompFile && fm.contents(atPath: ompFile) == Data(HookWiring.ompExtension.utf8)
              && !HookWiring.ompExtension.contains(setup.helper) && HookWiring.ompExtension.contains("SHELLSTAR_HOOK_HELPER"),
              "Oh My Pi is given the app's extension with -e, from the app's folder, which finds the helper through the variable")
        let qwen = HookWiring.environment(tool: "qwen", setup: setup, base: [:])
        check(carries(qwen) && qwen.count == 2 && HookWiring.reportsState("qwen"),
              "Qwen Code gets the socket and the helper, and its recipe puts the hooks in the run's settings")
        let vibe = HookWiring.environment(tool: "vibe", setup: setup, base: [:])
        check(carries(vibe) && vibe.count == 2 && !HookWiring.reportsState("vibe"),
              "Mistral Vibe gets no hooks, only the socket and the helper, through which it asks the app for the engine's key")
        var broken = setup
        broken.helper = "shellstar-hook"
        var unlined = setup
        unlined.socket += "\nmore"
        var relative = setup
        relative.files = "hooks"
        check([broken, unlined, relative].allSatisfy { bad in
                  HookWiring.harnesses.allSatisfy { HookWiring.environment(tool: $0, setup: bad, base: [:]).isEmpty } },
              "A path that is not absolute, or that has a line break in it, gives no harness anything")

        // Claude Code
        let claude = HookWiring.environment(tool: "claude", setup: setup, base: [:])
        let claudeFile = files.appendingPathComponent(HookWiring.claudeFile).path
        let settings = object(claudeFile)
        let line = settings?["statusLine"] as? NSDictionary
        check(carries(claude) && words(claude) == ["--settings=" + claudeFile] && claude.count == 3,
              "Claude Code is given a settings file of the app's as one word, which a --settings of the folder's own, later, replaces")
        check(line?["type"] as? String == "command" && line?["command"] as? String == #""$SHELLSTAR_HOOK_HELPER" statusline"#
              && settings?["useAutoModeDuringPlan"] as? Bool == false && settings?["hooks"] != nil && settings?.count == 4
              && (settings?["pluginConfigs"] as? NSDictionary)?.isEqual(to: ProjectInstructions.claudeBridge) == true,
              "The settings hold the app's status line, which names the helper through the variable, the hooks around the tools that may reach the network, oMLX's own setting and the one that has Claude Code read AGENTS.md beside CLAUDE.md, nothing else")
        check(mode(files.path) == 0o700 && mode(claudeFile) == 0o600, "The folder is this account's alone, and so is the file")

        // Codex
        let codex = HookWiring.environment(tool: "codex", setup: setup, base: [:])
        let codexWords = words(codex) ?? []
        let overrides = stride(from: 1, to: codexWords.count, by: 2).map { codexWords[$0] }
        check(carries(codex) && codexWords.count == HookWiring.codexEvents.count * 2
              && stride(from: 0, to: codexWords.count, by: 2).allSatisfy { codexWords[$0] == "-c" },
              "Codex is given one -c override for each event")
        check(zip(overrides, HookWiring.codexEvents).allSatisfy { value, event in
                  value == "hooks.\(event)=[{hooks=[{type=\"command\",command=\"\\\"$SHELLSTAR_HOOK_HELPER\\\" codex \(event)\",timeout=3}]}]" },
              "Each names the helper through the variable, so that the hook Codex was asked to trust stays the same when the app moves")
        check(!overrides.contains { $0.contains(odd.path) || $0.contains("approval") || $0.contains("trust") || $0.contains("sandbox") },
              "Codex is given no path, and nothing about approvals, trust or its sandbox")

        // Copilot CLI
        let copilot = HookWiring.environment(tool: "copilot", setup: setup, base: [:])
        let plugin = files.appendingPathComponent(HookWiring.copilotFolder)
        let manifest = object(plugin.appendingPathComponent("plugin.json").path)
        let hooks = (object(plugin.appendingPathComponent("hooks.json").path)?["hooks"] as? [String: [[String: Any]]]) ?? [:]
        check(carries(copilot) && words(copilot) == ["--plugin-dir", plugin.path] && manifest?["hooks"] as? String == "hooks.json"
              && manifest?["name"] as? String == "shellstar",
              "Copilot CLI is given a plugin folder of the app's, with a manifest that points at its hooks")
        check(Set(hooks.keys) == Set(HookWiring.copilotEvents) && HookWiring.copilotEvents.allSatisfy { event in
                  hooks[event]?.count == 1 && hooks[event]?.first?["bash"] as? String == #""$SHELLSTAR_HOOK_HELPER" copilot "# + event
                  && hooks[event]?.first?["type"] as? String == "command" },
              "Each of Copilot's events runs the helper, named through the variable")
        check(mode(plugin.path) == 0o700 && mode(plugin.appendingPathComponent("hooks.json").path) == 0o600, "The plugin is this account's alone")

        // OpenCode
        let opencode = HookWiring.environment(tool: "opencode", setup: setup, base: [:])
        let pluginFile = URL(fileURLWithPath: files.appendingPathComponent(HookWiring.opencodeFolder).path, isDirectory: false)
        let parts = object(pluginFile.appendingPathComponent("package.json").path)
        let content = (opencode[BrowserWiring.opencodeVariable]).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? NSDictionary }
        check(carries(opencode) && words(opencode) == nil && content?["plugin"] as? [String] == [pluginFile.absoluteString]
              && content?.count == 1 && fm.contents(atPath: pluginFile.appendingPathComponent("index.js").path) == Data(HookWiring.opencodePlugin.utf8)
              && parts?["main"] as? String == "./index.js" && parts?["type"] as? String == "module",
              "OpenCode is given the app's plugin in its inline configuration, as the URL of a folder in the app's, which both versions load")
        check((content?["plugin"] as? [String])?.first.flatMap(URL.init(string:))?.path == pluginFile.path,
              "The URL names the file, blanks, quotes and accents included")
        let theirs = #"{"model":"omlx/m","plugin":["their-plugin"],"mcp":{"shellstar-browser":{"type":"local"}},"permission":{"bash":"ask","*":"allow"}}"#
        let merged = HookWiring.environment(tool: "opencode", setup: setup, base: [BrowserWiring.opencodeVariable: theirs])[BrowserWiring.opencodeVariable]
        check(merged == #"{"model":"omlx/m","plugin":["their-plugin",""# + pluginFile.absoluteString
                + #""],"mcp":{"shellstar-browser":{"type":"local"}},"permission":{"bash":"ask","*":"allow"}}"#,
              "The configuration the chat would have keeps every member in its order, the browser's and the person's plugins included")
        check(HookWiring.environment(tool: "opencode", setup: setup, base: [BrowserWiring.opencodeVariable: "[1]"]).isEmpty
              && HookWiring.environment(tool: "opencode", setup: setup, base: [BrowserWiring.opencodeVariable: #"{"plugin":"one"}"#]).isEmpty,
              "A configuration that is not an object, or whose plugins are not a list, is left alone, and OpenCode gets no hooks")
        check(HookWiring.opencode(plugin: pluginFile.path, existing: merged) == merged, "The plugin is in the list once")
        let shown = HookWiring.environment(tool: "opencode", setup: setup, base: [BrowserWiring.opencodeVariable: theirs], terminal: false)
        check(carries(shown) && shown[BrowserWiring.opencodeVariable] == nil && shown.count == 2
              && carries(HookWiring.environment(tool: "pi", setup: setup, base: [:], terminal: false)),
              "In the Chat view OpenCode gets no plugin of the app's, for which version 1 would wait, and the socket and the helper all the same")

        // Pi
        let pi = HookWiring.environment(tool: "pi", setup: setup, base: [:])
        let piFile = files.appendingPathComponent(HookWiring.piFile).path
        check(carries(pi) && words(pi) == ["-e", piFile] && fm.contents(atPath: piFile) == Data(HookWiring.piExtension.utf8),
              "Pi is given the app's extension with -e, from the app's folder")
        check(!HookWiring.opencodePlugin.contains(setup.helper) && !HookWiring.piExtension.contains(setup.helper)
              && HookWiring.opencodePlugin.contains("SHELLSTAR_HOOK_HELPER") && HookWiring.piExtension.contains("SHELLSTAR_HOOK_HELPER"),
              "The plugin and the extension find the helper through the variable, so the files stay the same")

        // Only the app's folder is written to, and nothing of a harness's own.
        var written: [String] = []
        if let all = fm.enumerator(atPath: odd.path) { for case let path as String in all { written.append(path) } }
        check(Set(written) == ["config", "config/hooks", "config/hooks/" + HookWiring.claudeFile, "config/hooks/" + HookWiring.copilotFolder,
                               "config/hooks/copilot/plugin.json", "config/hooks/copilot/hooks.json",
                               "config/hooks/opencode", "config/hooks/opencode/package.json", "config/hooks/opencode/index.js", "config/hooks/" + HookWiring.piFile, "config/hooks/" + HookWiring.ompFile],
              "Every file a harness is given is in the app's folder, and there are no others")
        let before = try fm.attributesOfItem(atPath: claudeFile)[.modificationDate] as? Date
        Thread.sleep(forTimeInterval: 0.02)
        _ = HookWiring.environment(tool: "claude", setup: setup, base: [:])
        check(try fm.attributesOfItem(atPath: claudeFile)[.modificationDate] as? Date == before, "A file that says the same already is not written again")
        _ = both
    }

    // MARK: A chat, as its hooks report

    static func hookChats(_ root: URL) async throws {
        // The launch: the hooks' values come after the browser's, and none are taken over from the app's own environment.
        let script = root.appendingPathComponent("Shellstar.command")
        try "#!/bin/sh\nexit 0\n".write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let project = root.appendingPathComponent("project")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let files = root.appendingPathComponent("launch-hooks")
        let hooks = HookWiring.Setup(helper: "/Applications/Shellstar.app/Contents/Helpers/shellstar-hook", socket: root.appendingPathComponent("h.sock").path,
                                     files: files.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "SHELLSTAR_HOOK_SOCKET": "/elsewhere.sock",
                             "SHELLSTAR_HOOK_WORDS": "--dangerous", "SHELLSTAR_HOOK_HELPER": "/elsewhere"]
        setup.browser = { nil }
        setup.hooks = { nil }
        func values(_ launch: ChatLaunch) -> [String: String] {
            Dictionary(launch.environment.compactMap { item in item.firstIndex(of: "=").map { (String(item[..<$0]), String(item[item.index(after: $0)...])) } }) { $1 }
        }
        let off = values(try ChatLaunch.make(mode: .new, path: project.path, model: "m", tool: "codex", setup: setup))
        check(off[HookWire.socketVariable] == nil && off[HookWire.wordsVariable] == nil && off[HookWire.helperVariable] == nil,
              "Without the app's hook socket a chat has no hooks, and none it would have inherited")
        setup.hooks = { hooks }
        let on = values(try ChatLaunch.make(mode: .new, path: project.path, model: "m", tool: "codex", setup: setup))
        check(on[HookWire.socketVariable] == hooks.socket && on[HookWire.helperVariable] == hooks.helper
              && on[HookWire.wordsVariable]?.hasPrefix("-c\nhooks.UserPromptSubmit=") == true,
              "With it, a Codex chat is started with the app's hooks")
        setup.browser = { BrowserWiring.Setup(helper: "/Applications/Shellstar.app/Contents/Helpers/shellstar-browser", socket: root.appendingPathComponent("b.sock").path,
                                              resources: root.path, files: root.appendingPathComponent("launch-browser").path) }
        let both = values(try ChatLaunch.make(mode: .new, path: project.path, model: "m", tool: "opencode", terminal: true, setup: setup))
        let content = both[BrowserWiring.opencodeVariable].flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? NSDictionary }
        check(content?["mcp"] != nil && (content?["plugin"] as? [String])?.count == 1, "An OpenCode chat in its terminal gets the browser and the hooks in one configuration")

        // The chat: a harness's hooks move its state as Claude Code's reports do.
        let codex = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running)
        var calls: [ChatCall] = [], finished: [Bool] = [], calmed = 0
        codex.signalled = { calls.append($1) }
        codex.finished = { finished.append($1) }
        codex.calmed = { _ in calmed += 1 }
        codex.hookReported(HookReport(state: .working))
        check(codex.activity == .working && calmed == 1, "Working is working, and takes away a mark")
        codex.hookReported(HookReport(state: .waiting, kind: "permission", text: "approve Bash: npm test"))
        check(codex.activity == .waiting(ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: npm test"))
              && calls.last == ChatCall(headline: "Codex asks for permission", text: "approve Bash: npm test"),
              "Waiting for an approval marks the chat in Codex's name, with what it waits for")
        codex.hookReported(HookReport(state: .working))
        codex.hookReported(HookReport(state: .done))
        check(codex.activity == .done && finished == [false], "A turn that ends after work is done")
        codex.hookReported(HookReport(state: .failed, text: "Prompt is too long"))
        check(codex.activity == .failed && finished == [false, true] && codex.turnReason == "Prompt is too long",
              "A turn that stops in an error is a stop, with the reason the hook gave")
        codex.hookReported(HookReport(state: .idle))
        check(codex.activity == .idle && codex.turnReason == nil && finished.count == 2, "An interrupted turn is idle: nobody is told")
        codex.hookReported(HookReport(context: 1290, input: 1234, output: 56))
        codex.hookReported(HookReport(context: 1400, input: 100, output: 10))
        check(codex.usage == HookUsage(context: 1400, input: 1334, output: 66) && codex.activity == .idle,
              "Tokens add up, and say nothing of the state")
        // Copilot CLI started the hooks of a tool's end and of the turn's end 50 ms apart, and their reports raced.
        codex.hookReported(HookReport(state: .working), started: 100)
        codex.hookReported(HookReport(state: .done), started: 300)
        codex.hookReported(HookReport(state: .working, context: 1500), started: 200)
        check(codex.activity == .done && codex.usage?.context == 1500 && finished == [false, true, false],
              "A report whose hook started before the one that ended the turn comes late: its tokens count, its state does not")

        // The reason reaches the person.
        let chats = OpenChats()
        var notices: [ChatNotice] = []
        chats.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in }, notify: { notices.append($0) })
        chats.add(codex)
        codex.attention = false
        codex.hookReported(HookReport(state: .working))
        codex.hookReported(HookReport(state: .failed, text: "Prompt is too long"))
        check(codex.call == ChatCall(headline: "Codex stopped", text: "Prompt is too long", stopped: true)
              && notices.last?.call == codex.call, "A Codex turn that stopped says why, as a Claude Code one does, also in its notification")
        chats.close(codex)

        // Codex 0.177 reports through the terminal too, without saying what it waits for. Once it has, its reports
        // say what the chat does, and its hooks add the request and why a turn failed.
        let spoken = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running)
        chats.add(spoken)
        func say(_ body: String) async {
            spoken.view.feed(text: "\u{1B}]7501;" + body + "\u{1B}\\")
            try? await Task.sleep(for: .milliseconds(50))
        }
        let permission = "Claude Code asks for permission"
        await say("state=working:app=codex")
        spoken.hookReported(HookReport(state: .waiting, kind: "permission", text: "approve Bash: npm test"))
        spoken.hookReported(HookReport(state: .done))
        check(spoken.activity == .working && !spoken.attention, "The hooks of a program that reports itself say nothing of its state")
        await say("state=blocked:app=codex:kind=permission")
        check(spoken.activity == .waiting(ChatCall(headline: permission, text: "approve Bash: npm test"))
              && spoken.call == ChatCall(headline: "Codex asks for permission", text: "approve Bash: npm test") && notices.last?.call == spoken.call,
              "Its request for an approval gets the words its hook gave")
        await say("state=working:app=codex")
        await say("state=blocked:app=codex:kind=permission")
        check(spoken.activity == .waiting(ChatCall(headline: permission)), "Words from an earlier request are not used again")
        let before = notices.count
        spoken.hookReported(HookReport(state: .waiting, kind: "permission", text: "approve Bash: ls"))
        check(spoken.activity == .waiting(ChatCall(headline: permission, text: "approve Bash: ls")) && notices.count == before + 1
              && notices.last?.call.text == "approve Bash: ls" && notices.last?.sound == false,
              "Words that come after the request are added to it, in a quiet notification")
        await say("state=working:app=codex")
        spoken.hookReported(HookReport(state: .failed, text: "Prompt is too long"))
        check(spoken.activity == .working, "A failed request does not end the turn: Codex may try again")
        await say("state=done:app=codex")
        check(spoken.call == ChatCall(headline: "Codex stopped", text: "Prompt is too long", stopped: true),
              "A turn the program calls done stopped when its hooks said it failed")
        spoken.hookReported(HookReport(state: .working))
        await say("state=working:app=codex")
        await say("state=done:app=codex")
        check(spoken.call == ChatCall(headline: "Codex is done"), "The next turn starts without the reason")
        spoken.hookReported(HookReport(state: .failed, text: "Connection error."))
        check(spoken.call == ChatCall(headline: "Codex stopped", text: TurnError.connection, stopped: true),
              "A failure whose hook comes after the turn's end still says why, in the app's words where it knows the error")
        chats.close(spoken)

        // OpenCode 2 reports there too, with the same few words for every question: its plugin names the command, before
        // or after them.
        let second = OpenChat.still(folder: project.path, model: "m", tool: "opencode", phase: .running)
        chats.add(second)
        func opencodeSays(_ body: String) async {
            second.view.feed(text: "\u{1B}]7501;" + body + "\u{1B}\\")
            try? await Task.sleep(for: .milliseconds(50))
        }
        let wants = HookReport(state: .waiting, kind: "permission", text: "approve shell: touch asked.txt")
        let asks = "state=blocked:app=opencode:kind=permission:msg=" + Data("Permission needs input".utf8).base64EncodedString()
        await opencodeSays("state=working:app=opencode")
        second.hookReported(wants)
        await opencodeSays(asks)
        let first = SidebarWords.ask(second)
        await opencodeSays("state=working:app=opencode")
        await opencodeSays(asks)
        let bare = SidebarWords.ask(second)
        second.hookReported(wants)
        check([first, bare, SidebarWords.ask(second)] == ["Run touch asked.txt?", "Permission needs input?", "Run touch asked.txt?"],
              "OpenCode 2's question is the command that its plugin names, whichever comes first: \(first) | \(bare) | \(SidebarWords.ask(second))")
        chats.close(second)

        // Copilot CLI reports through the terminal as well. It asks its permission hook also about a tool it then
        // approves on its own, and its notification hook comes only while it shows the question. (Payloads as
        // Copilot CLI 1.0.128 sends them.)
        let asking = OpenChat.still(folder: project.path, model: "m", tool: "copilot", phase: .running)
        chats.add(asking)
        func copilotSays(_ body: String) async {
            asking.view.feed(text: "\u{1B}]7501;" + body + "\u{1B}\\")
            try? await Task.sleep(for: .milliseconds(50))
        }
        func copilotHook(_ event: String, _ payload: String) {
            if let report = HookEvents.report(harness: "copilot", event: event, payload: Data(payload.utf8)) { asking.hookReported(report) }
        }
        let date = #"{"hookName":"permissionRequest","sessionId":"cd43","timestamp":1797559899437,"cwd":"/p","toolName":"bash","toolInput":{"command":"date"},"permissionSuggestions":[]}"#
        let touch = date.replacingOccurrences(of: #""command":"date""#, with: #""command":"touch made.txt""#)
        let ran = #"{"sessionId":"cd43","timestamp":1797559919263,"cwd":"/p","toolCallId":"call_1","toolName":"bash","toolArgs":{"command":"date","mode":"sync"},"toolResult":{"resultType":"success","textResultForLlm":"Fri"}}"#
        let shows = #"{"sessionId":"cd43","timestamp":1797559899462,"cwd":"/p","message":"Run command: touch made.txt","title":"Permission needed","hook_event_name":"Notification","notification_type":"permission_prompt"}"#
        let approval = HookEvents.report(harness: "copilot", event: "permissionRequest", payload: Data(touch.utf8))?.text ?? ""
        check(HookWiring.copilotEvents.contains("notification") && HookEvents.report(harness: "copilot", event: "notification", payload: Data(shows.utf8))
              == HookReport(state: .waiting, kind: "permission", text: "Run command: touch made.txt", asks: true)
              && HookEvents.report(harness: "copilot", event: "notification", payload: Data(#"{"notification_type":"idle_prompt","message":"x"}"#.utf8)) == nil,
              "Copilot's notification hook is asked for, and says that the chat waits only for a question it shows")
        await copilotSays("state=working:app=copilot")
        copilotHook("permissionRequest", date)
        copilotHook("postToolUse", ran)
        check(asking.activity == .working && !asking.attention, "A tool Copilot approved on its own leaves the chat at work")
        await copilotSays("state=blocked:app=copilot:kind=permission")
        check(asking.activity == .waiting(ChatCall(headline: permission)), "And its words are not used for the next request")
        await copilotSays("state=working:app=copilot")
        copilotHook("permissionRequest", touch)
        check(asking.activity == .working, "A permission hook alone does not say that Copilot asks")
        copilotHook("notification", shows)
        check(!approval.isEmpty && asking.activity == .waiting(ChatCall(headline: permission, text: approval)) && asking.attention,
              "Its notification hook marks the chat, though the terminal said nothing yet, in the permission hook's words")
        let marked = notices.count
        await copilotSays("state=blocked:app=copilot:kind=permission")
        check(asking.activity == .waiting(ChatCall(headline: permission, text: approval)) && notices.count == marked,
              "The terminal's report that comes after says nothing new")
        await copilotSays("state=working:app=copilot")
        copilotHook("postToolUse", ran)
        check(asking.activity == .working, "Approved, it works again")
        copilotHook("notification", shows)
        check(asking.activity == .waiting(ChatCall(headline: permission, text: "Run command: touch made.txt")),
              "A question whose permission hook did not come is told in the notification's words")
        chats.close(asking)

        // Pi reports through the terminal as well, and its error record may carry the server's words. Either they or
        // its hook's say why the turn stopped, in the app's words for oMLX's memory guard, so that the bar offers what
        // helps with memory, whichever comes first.
        let pi = OpenChat.still(folder: project.path, model: "m", tool: "pi", phase: .running)
        chats.add(pi)
        func tell(_ body: String) async {
            pi.view.feed(text: "\u{1B}]7501;" + body + "\u{1B}\\")
            try? await Task.sleep(for: .milliseconds(50))
        }
        let refusal = Data(#"400 {"error":{"message":"Prompt exceeds the prefill memory guard","code":"prefill_memory_exceeded"}}"#.utf8).base64EncodedString()
        await tell("state=working:app=pi")
        await tell("state=error:app=pi:msg=" + refusal)
        let memory = ChatCall(headline: "Pi stopped", text: TurnError.memoryExceeded, stopped: true)
        check(pi.activity == .failed && pi.trouble == memory && pi.call == memory && pi.stopped && TurnError.cause(of: pi.trouble?.text ?? "") == .memory,
              "An error record's own words say why a Pi turn stopped")
        await tell("state=working:app=pi")
        check(pi.trouble == nil && pi.turnReason == nil, "At work again, the stop and its reason are over")
        await tell("state=error:app=pi")
        check(pi.trouble == ChatCall(headline: "Pi stopped with an error", stopped: true), "A record without words stops it without a reason")
        pi.hookReported(HookReport(state: .failed, text: "Prefill memory guard: the prompt needs 9.1 GB, 6.0 GB is free"))
        check(pi.trouble == memory && pi.call == memory && notices.last?.call == memory,
              "Its hook's reason, which comes after the record, is told then, in the row, the bar and the notification")
        pi.hookReported(HookReport(state: .failed, text: "connect ECONNREFUSED 127.0.0.1:11434"))
        check(pi.trouble == memory, "A second reason for the same turn changes nothing")
        await tell("state=working:app=pi")
        await tell("state=error:app=pi")
        pi.hookReported(HookReport(state: .failed, text: "connect ECONNREFUSED 127.0.0.1:11434"))
        check(pi.trouble?.text == TurnError.connection && TurnError.cause(of: TurnError.connection) == .connection,
              "A refused connection is a lost connection")
        chats.close(pi)

        // Copilot CLI calls an error recoverable each time it tries again, also the last time, and says nothing when it
        // gives up (seen in the test VM with Copilot CLI 1.0.125). So an error stops the turn at once, and a turn that
        // ends well afterwards, or the next prompt, takes the stop back.
        let copilot = OpenChat.still(folder: project.path, model: "m", tool: "copilot", phase: .running)
        chats.add(copilot)
        func copilotSaid(_ event: String, _ payload: String) {
            if let report = HookEvents.report(harness: "copilot", event: event, payload: Data(payload.utf8)) { copilot.hookReported(report) }
        }
        copilotSaid("userPromptSubmitted", Recorded.copilotPrompt)
        copilotSaid("errorOccurred", Recorded.copilotError)
        let refused = ChatCall(headline: "Copilot CLI stopped", text: TurnError.memoryExceeded, stopped: true)
        check(copilot.activity == .failed && copilot.stopped && copilot.trouble == refused && copilot.call == refused,
              "Copilot CLI's error stops the turn, with its reason")
        copilotSaid("errorOccurred", Recorded.copilotError)
        copilotSaid("agentStop", Recorded.copilotStop)
        check(copilot.activity == .done && copilot.trouble == nil && !copilot.stopped && copilot.call == ChatCall(headline: "Copilot CLI is done"),
              "A turn that ends well after the error is done: the stop is taken back")
        copilotSaid("errorOccurred", Recorded.copilotError)
        check(copilot.stopped, "Another error stops it again")
        copilotSaid("userPromptSubmitted", Recorded.copilotPrompt)
        check(copilot.activity == .working && copilot.trouble == nil && !copilot.stopped, "And the next prompt takes that back too")
        chats.close(copilot)

        let claude = OpenChat.still(folder: project.path, model: "m", tool: "claude", phase: .running)
        claude.hookReported(HookReport(state: .working, context: 1290, totalInput: 1234, totalOutput: 56))
        check(claude.activity == nil && claude.usage == HookUsage(context: 1290, input: 1234, output: 56),
              "Claude Code's state comes from the terminal only; its status line gives the tokens")
        let ended = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .ended(0))
        ended.hookReported(HookReport(state: .working, context: 5))
        check(ended.activity == nil && ended.usage == nil, "A chat that has ended takes no reports")

        // A chat that is not shown learns from its hooks how full its context is, against its model's window.
        let background = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running)
        background.limit = 10_000
        background.hookReported(HookReport(context: 9_000, input: 9_000, output: 10))
        check(background.crowded && background.subtitle == OpenChat.crowdedLine,
              "A conversation that takes 85% of the window or more says so in the row, also while nobody looks at the chat")
        background.hookReported(HookReport(input: 50, output: 10))
        check(background.crowded, "A report without the context changes nothing")
        background.hookReported(HookReport(context: 2_000, input: 2_000, output: 10))
        check(!background.crowded && background.subtitle != OpenChat.crowdedLine, "After a compact the row says so no more")
        let unknown = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running)
        unknown.hookReported(HookReport(context: 9_000_000))
        check(!unknown.crowded, "A model whose window is not known is never called full")

        // The status bar: the hooks' context, and what the chat read and wrote.
        let catalog = try Catalog.parse(list, tool: "codex", settings: LocalSettings(), defaultID: large)
        let line = StatusItem.line(launched: large, facts: ChatFacts(model: "", effort: "", tokens: 500), catalog: catalog,
                                   usage: HookUsage(context: 2048, input: 1_310_720, output: 35_000))
        let context = line.first { $0.kind == .context }
        check(context?.text.hasPrefix("2K") == true && context?.help.hasSuffix(". The chat has read 1.2M tokens and written 34K so far") == true,
              "The status bar shows the hooks' context, fresher than the records, and says what the chat read and wrote")
        let recorded = StatusItem.line(launched: large, facts: ChatFacts(model: "", effort: "", tokens: 500), catalog: catalog)
        check(recorded.first { $0.kind == .context }?.text.hasPrefix("500") == true
              && recorded.first { $0.kind == .context }?.help.contains("so far") == false,
              "Without hooks the records' figure stays, as before")
    }

    // MARK: The socket

    static func hookControl(_ root: URL) async throws {
        let folder = URL(fileURLWithPath: "/tmp/shellstar-hook-checks-\(getpid())")
        try BrowserHub.guarded(folder)
        defer { try? fm.removeItem(at: folder) }
        let socket = folder.appendingPathComponent(HookWire.socketName)
        let me = UUID()
        let leaders = Shared<[(id: UUID, leader: pid_t)]>([(me, getpid())])
        var delivered: [(HookReport, UUID)] = []
        let keyed = Shared<String?>("sk-endpoint-check")
        let control = HookControl(socket: socket, leaders: { leaders.get() }, deliver: { report, id, _ in delivered.append((report, id)) },
                                  keys: { id in id == me ? keyed.get() : nil })
        try control.start()
        defer { control.stop() }
        var info = stat()
        check(lstat(socket.path, &info) == 0 && info.st_mode & 0o777 == 0o600 && info.st_uid == geteuid(),
              "The socket is this account's alone: another user cannot connect to it")

        /// Sends bytes on a connection of its own and gives the answer, on a thread of its own.
        func send(_ bytes: [UInt8], close: Bool = true) async -> String {
            await withCheckedContinuation { done in
                Thread {
                    let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
                    var address = sockaddr_un()
                    address.sun_family = sa_family_t(AF_UNIX)
                    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(socket.path.utf8)) }
                    _ = BrowserControl.noSignal(descriptor)
                    var wait = timeval(tv_sec: 5, tv_usec: 0)
                    setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
                    let connected = withUnsafePointer(to: &address) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
                    }
                    guard connected == 0 else { Darwin.close(descriptor); done.resume(returning: "refused"); return }
                    _ = bytes.withUnsafeBufferPointer { Darwin.write(descriptor, $0.baseAddress, $0.count) }
                    if close { shutdown(descriptor, SHUT_WR) }
                    var answer = [UInt8](repeating: 0, count: 16)
                    let count = Darwin.read(descriptor, &answer, answer.count)
                    Darwin.close(descriptor)
                    done.resume(returning: count > 0 ? String(decoding: answer[..<count], as: UTF8.self) : "")
                }.start()
            }
        }
        func line(_ report: HookReport) -> [UInt8] { Array(try! JSONEncoder().encode(report)) + [10] }

        check(await send(line(HookReport(state: .working))) == "ok\n" && delivered.count == 1 && delivered[0].0 == HookReport(state: .working)
              && delivered[0].1 == me, "A report from a process of a chat is taken, for that chat, and answered")
        var answers: [String] = []
        for bad in ["not json", "[1]", #"{"version":1}"#, #"{"version":9,"state":"done"}"#, #"{"state":"exploded"}"#] {
            answers.append(await send(Array(bad.utf8) + [10]))
        }
        check(answers == ["", "", "", "", ""] && delivered.count == 1,
              "Garbage, a report that says nothing, another version and an unknown state are dropped without an answer")
        check(await send(Array(repeating: 0x20, count: HookWire.lineLimit + 10) + line(HookReport(state: .done))) == "" && delivered.count == 1,
              "A line longer than any report is dropped")
        let started = Date()
        check(await send(Array(#"{"version":1,"state":"done"}"#.utf8), close: false) == "" && delivered.count == 1
              && Date().timeIntervalSince(started) >= HookControl.patience - 0.5,
              "A connection that never finishes its line is closed after a while, and nothing is taken")
        leaders.set([(UUID(), 1)])
        check(await send(line(HookReport(state: .done))) == "" && delivered.count == 1,
              "A process that is not in any chat in the window is not listened to")
        leaders.set([(me, getpid())])
        // Unlike the browser's, the answers carry nothing: a report is taken or it is not.
        check(await send(line(HookReport(state: .waiting, kind: "permission", text: "approve Bash: ls"))) == "ok\n"
              && delivered.last?.0.text == "approve Bash: ls", "Reports keep coming on new connections")

        // The app's own launcher asks for the endpoint's key, on a thread of its own as it would in a process of its own.
        func ask() async -> String? {
            await withCheckedContinuation { done in Thread { done.resume(returning: HookAsk.key(socket: socket)) }.start() }
        }
        check(await ask() == "sk-endpoint-check" && delivered.last?.0.text == "approve Bash: ls",
              "A process in a chat on the custom endpoint is given the chat's key when it asks, and nothing is reported")
        keyed.set(nil)
        check(await ask() == nil, "A process in a chat on another engine is given no key")
        keyed.set("sk-endpoint-check")
        leaders.set([(UUID(), 1)])
        check(await ask() == nil, "Nor is a process that is not in any chat in the window")
        leaders.set([(me, getpid())])
        let otherVersion = await send(Array(#"{"version":2,"ask":"key"}"#.utf8) + [10])
        let otherQuestion = await send(Array(#"{"version":1,"ask":"keys"}"#.utf8) + [10])
        check(otherVersion == "" && otherQuestion == "", "Another version or another question gets no answer")
        let nobody: String? = await withCheckedContinuation { done in
            Thread { done.resume(returning: HookAsk.key(socket: folder.appendingPathComponent("nobody.sock"))) }.start()
        }
        check(nobody == nil, "Where no app listens, there is no key")

        // A second copy finds the socket taken and leaves it alone.
        let second = HookControl(socket: socket, leaders: { [] }, deliver: { _, _, _ in })
        var refused = false
        do { try second.start() } catch { refused = (error as? BrowserControlError) == .inUse(socket.path) }
        check(refused, "A second copy of the app does not take the socket of one that runs")
    }

    // MARK: The helper

    static func hookHelper(_ root: URL) async throws {
        let helper = URL(fileURLWithPath: "build/shellstar-hook").standardizedFileURL.path
        guard fm.isExecutableFile(atPath: helper) else { return check(false, "The hook helper is built for the checks") }
        let folder = URL(fileURLWithPath: "/tmp/shellstar-hook-helper-\(getpid())")
        try BrowserHub.guarded(folder)
        defer { try? fm.removeItem(at: folder) }
        let socket = folder.appendingPathComponent(HookWire.socketName)
        let me = UUID()
        var delivered: [HookReport] = [], starts: [UInt64] = []
        let leaders = Shared<[(id: UUID, leader: pid_t)]>([(me, getpid())])
        let keyed = Shared<String?>(nil)
        let control = HookControl(socket: socket, leaders: { leaders.get() }, deliver: { report, _, started in
            delivered.append(report)
            starts.append(started)
        }, keys: { id in id == me ? keyed.get() : nil })
        try control.start()
        defer { control.stop() }

        /// Runs the helper as a harness would, with the payload on its input, and gives what it printed and its status.
        func hook(_ arguments: [String], _ input: String, environment extra: [String: String] = [:]) async -> (String, Int32) {
            await withCheckedContinuation { done in
                Thread {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: helper)
                    process.arguments = arguments
                    var values = ["PATH": "/usr/bin:/bin", "HOME": root.path, HookWire.socketVariable: socket.path,
                                  HookWire.helperVariable: helper, "CLAUDE_CONFIG_DIR": root.appendingPathComponent("claude-config").path]
                    values.merge(extra) { $1 }
                    process.environment = values
                    let feed = Pipe(), output = Pipe()
                    process.standardInput = feed
                    process.standardOutput = output
                    process.standardError = FileHandle.nullDevice
                    try? process.run()
                    try? feed.fileHandleForWriting.write(contentsOf: Data(input.utf8))
                    try? feed.fileHandleForWriting.close()
                    let printed = (try? output.fileHandleForReading.readToEnd()) ?? nil
                    process.waitUntilExit()
                    done.resume(returning: (String(decoding: printed ?? Data(), as: UTF8.self), process.terminationStatus))
                }.start()
            }
        }
        let permission = await hook(["codex", "PermissionRequest"], Recorded.codexPermission)
        check(permission == ("", 0) && delivered.last == HookReport(state: .waiting, kind: "permission", text: "approve Bash: touch hook-check.txt && echo written"),
              "Run as Codex runs it, the helper reports the approval Codex waits for, prints nothing Codex would act on, and ends well")
        _ = await hook(["codex", "Stop"], Recorded.codexStop)
        check(starts.count == 2 && starts[0] < starts[1], "Each report comes with when its hook started, in the order the hooks did")
        let count = delivered.count
        let quiet = await hook(["codex", "SessionStart"], Recorded.codexStop)
        let garbage = await hook(["copilot", "agentStop"], "{{{")
        let lost = await hook(["pi", "agent_start"], "{}", environment: [HookWire.socketVariable: folder.appendingPathComponent("gone.sock").path])
        check(quiet == ("", 0) && garbage == ("", 0) && lost == ("", 0) && delivered.count == count,
              "An event that says nothing, a payload that is garbage and an app that is not there: nothing is sent, and the harness goes on")
        let big = #"{"tool_name":"Bash","tool_response":""# + String(repeating: "x", count: 3 << 20) + #""}"#
        check(await hook(["codex", "PostToolUse"], big) == ("", 0) && delivered.last == HookReport(state: .working, tool: HookTool(phase: .post, name: "Bash")),
              "A tool's long output is read to its end, and only the state and the tool's name are sent")
        let fetch = #"{"hook_event_name":"PreToolUse","tool_name":"WebFetch","tool_input":{"url":"https://docs.example.com/a?b=c","prompt":"p"},"tool_use_id":"toolu_9"}"#
        check(await hook(["claude", "PreToolUse"], fetch) == ("", 0)
              && delivered.last == HookReport(tool: HookTool(phase: .pre, name: "WebFetch", id: "toolu_9", host: "docs.example.com")),
              "Before Claude Code's web tool the helper prints nothing, so the tool runs as it would, and tells the app the host it reads")

        // Claude Code's status line: the tokens go to the app, and the person's own status line is what shows.
        let project = root.appendingPathComponent("statusline project")
        let settingsFolder = project.appendingPathComponent(".claude")
        try fm.createDirectory(at: settingsFolder, withIntermediateDirectories: true)
        var status = (try JSONSerialization.jsonObject(with: Data(Recorded.claudeStatus.utf8)) as! [String: Any])
        status["workspace"] = ["current_dir": project.path, "project_dir": project.path]
        status["cwd"] = project.path
        let payload = String(decoding: try JSONSerialization.data(withJSONObject: status), as: UTF8.self)
        let none = await hook(["statusline"], payload)
        check(none == ("", 0) && delivered.last == HookReport(context: 1290, totalInput: 1234, totalOutput: 56),
              "Without a status line of the person's own, the app's shows nothing, and the tokens reach the app")
        let theirs = #"{"statusLine":{"type":"command","command":"printf 'theirs: '; grep -o '\"version\":\"[^\"]*\"'"}}"#
        try theirs.write(to: settingsFolder.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let shown = await hook(["statusline"], payload)
        check(shown == ("theirs: \"version\":\"2.1.346\"\n", 0),
              "The person's own status line runs with Claude Code's input, and what it prints is what shows")
        try #"{"statusLine":{"type":"command","command":"echo local"}}"#.write(to: settingsFolder.appendingPathComponent("settings.local.json"), atomically: true, encoding: .utf8)
        check(await hook(["statusline"], payload) == ("local\n", 0), "The project's local settings come first, as in Claude Code")
        try fm.removeItem(at: settingsFolder)
        let account = root.appendingPathComponent("claude-config")
        try fm.createDirectory(at: account, withIntermediateDirectories: true)
        try #"{"statusLine":{"type":"command","command":"\"$SHELLSTAR_HOOK_HELPER\" statusline"}}"#.write(to: account.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        check(await hook(["statusline"], payload) == ("", 0), "A status line that is the app's own is not run again: it would run for ever")
        try #"{"statusLine":{"type":"command","command":"echo account"}}"#.write(to: account.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        check(await hook(["statusline"], payload) == ("account\n", 0), "Without one in the project, the account's own is found where Claude Code keeps it")
        try #"{"statusLine":{"type":"command","command":"sleep 30; echo late"}}"#.write(to: account.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let begun = Date()
        let late = await hook(["statusline"], payload)
        check(late.1 == 0 && !late.0.contains("late") && Date().timeIntervalSince(begun) < 20, "A status line that hangs is ended")
        try fm.removeItem(at: account)
        check(await hook(["--version"], "") == ("shellstar-hook \(HookWire.version)\n", 0), "The helper says its version")

        // Claude Code's apiKeyHelper and Pi's provider: the endpoint's key, from the app, only in one of its chats.
        let reports = delivered.count
        check(await hook(["key"], "") == ("", 1), "In a chat on another engine the helper gets no key, prints nothing and fails")
        keyed.set("sk-helper-check")
        check(await hook(["key"], "") == ("sk-helper-check\n", 0) && delivered.count == reports,
              "In a chat on the custom endpoint the helper prints the key the app gives it, and reports nothing")
        leaders.set([(UUID(), 1)])
        check(await hook(["key"], "") == ("", 1), "A process outside the app's chats gets no key from the helper")
        leaders.set([(me, getpid())])
        let gone = await hook(["key"], "", environment: [HookWire.socketVariable: folder.appendingPathComponent("gone.sock").path])
        let more = await hook(["key", "more"], "")
        check(gone == ("", 1) && more == ("", 0), "Without the app there is no key, and the helper takes no other words after it")
    }
}
