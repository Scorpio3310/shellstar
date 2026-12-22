import Foundation

/// The lines of a fixture of Claude Code's stream, decoded. Empty lines are passed over, as a reader of the pipe does.
private func stream(_ name: String, in folder: String = "Tests/Fixtures/claude-stream") throws -> [ClaudeStreamMessage] {
    try String(contentsOfFile: "\(folder)/\(name).jsonl", encoding: .utf8)
        .split(separator: "\n", omittingEmptySubsequences: false).compactMap { ClaudeStreamMessage.decode(line: $0) }
}

private extension ClaudeStreamMessage {
    var initialized: ClaudeStreamInit? { if case .initialized(let value) = self { value } else { nil } }
    var assistant: ClaudeStreamAssistant? { if case .assistant(let value) = self { value } else { nil } }
    var user: ClaudeStreamUser? { if case .user(let value) = self { value } else { nil } }
    var result: ClaudeStreamResult? { if case .result(let value) = self { value } else { nil } }
    var retry: ClaudeStreamRetry? { if case .retry(let value) = self { value } else { nil } }
    var event: ClaudeStreamEvent? { if case .streamEvent(let value) = self { value.event } else { nil } }
    var permission: (String, ClaudeStreamPermission)? {
        if case .controlRequest(let request) = self, case .canUseTool(let permission) = request.request { (request.requestID, permission) } else { nil }
    }
    var isUnknown: Bool {
        switch self {
        case .unknown, .system: true
        case .streamEvent(let partial): if case .unknown = partial.event { true } else { false }
        default: false
        }
    }
    var noise: String? { if case .notJSON(let text) = self { text } else { nil } }
}

private extension ClaudeStreamBlock {
    var text: String? { if case .text(let value) = self { value } else { nil } }
    var call: ClaudeStreamToolUse? { if case .toolUse(let value) = self { value } else { nil } }
}

private extension String {
    var line: Data { Data((self + "\n").utf8) }
}

extension Tests {
    static func chatClaude() async throws {
        chatClaudeJSON()
        try chatClaudeLines()
        try chatClaudeRecorded()
        chatClaudeLenient()
        try chatClaudeInput()
        try chatClaudeAssembly()
        chatClaudeCuts()
        chatClaudePartialJSON()
        try await chatClaudeEngine()
        try await chatClaudeReal()
    }

    // MARK: JSON values

    static func chatClaudeJSON() {
        let value = ClaudeStreamJSON.parse(#"{"b":[1,2.5,true,null,"x"],"a":{"n":0,"f":false}}"#)
        check(value?["b"]?.array == [.number(1), .number(2.5), .bool(true), .null, .string("x")]
              && value?["a"]?["n"]?.int == 0 && value?["a"]?["f"]?.bool == false && value?["a"]?["n"]?.bool == nil,
              "Claude Code's JSON keeps numbers, booleans and null apart")
        check(value?.text == #"{"a":{"f":false,"n":0},"b":[1,2.5,true,null,"x"]}"#
              && ClaudeStreamJSON.string("a/b \"c\"\nd").text == #""a/b \"c\"\nd""#,
              "A value is written as compact JSON with its keys in order, a newline escaped")
        check(ClaudeStreamJSON.number(2.5).int == nil && ClaudeStreamJSON.number(120000).int == 120000 && ClaudeStreamJSON.parse("{") == nil,
              "Only a whole number reads as one, and text that is not JSON has no value")
        chatHalves()
    }

    /// Half an emoji, as a harness that cuts text by UTF-16 units leaves it, in every harness's lines.
    static func chatHalves() {
        func mended(_ json: String) -> String { String(decoding: ChatJSON.mended(json), as: UTF8.self) }
        check(mended(#"["\ud83d"]"#) == #"["\ufffd"]"# && mended(#"["a\ud83d b","\uDE00"]"#) == #"["a\ufffd b","\ufffd"]"#
              && mended(#"["\ud83d\ud83d\ude00"]"#) == #"["\ufffd\ud83d\ude00"]"# && mended(#"["\ud83d"#) == #"["\ufffd"#,
              "Half a surrogate pair, first or second, becomes the character for text that could not be read")
        for whole in [#"["\ud83d\ude00"]"#, #"["\\ud83d"]"#, #"["C:\\\\ud83d"]"#, #"["\ud7ff\ue000"]"#, #"["\ud8"]"#, "[\"\u{1F600} č\"]", ""] {
            check(mended(whole) == whole, "Whole pairs, escaped backslashes and other text stay as they are: \(whole)")
        }
        let half = #"abc \ud83d"#, shown = "abc \u{FFFD}"
        check(ClaudeStreamJSON.parse(#"{"a":"\#(half)"}"#)?["a"]?.string == shown, "Claude Code: a value with half an emoji is read")
        if case .notification(let method, let params) = Acp.read(Data(#"{"jsonrpc":"2.0","method":"session/update","params":{"text":"\#(half)"}}"#.utf8)) {
            check(method == "session/update" && params["text"]?.string == shown, "ACP: a line with half an emoji is read")
        } else { check(false, "ACP: a line with half an emoji is read") }
        if case .event("message_end", let event) = PiRpc.read(Data(#"{"type":"message_end","text":"\#(half)"}"#.utf8)) {
            check(event["text"]?.string == shown, "Pi: a line with half an emoji is read")
        } else { check(false, "Pi: a line with half an emoji is read") }
        if case .notification(.agentMessageDelta(let delta)) = CodexAppServer.read(Data(#"{"method":"item/agentMessage/delta","params":{"threadId":"t","turnId":"u","itemId":"i","delta":"\#(half)"}}"#.utf8)) {
            check(delta.delta == shown, "Codex: a line with half an emoji is read")
        } else { check(false, "Codex: a line with half an emoji is read") }
        check(ChatToolCall.whole(#"{"command":"echo \#(half)"}"#), "A tool call's input with half an emoji is whole")
    }

    // MARK: Each line of a turn

    static func chatClaudeLines() throws {
        let plain = try stream("plain")
        check(plain.first?.noise == "Launching Claude Code with model qwen3-q8:0.6b..." && plain.dropFirst().allSatisfy { $0.noise == nil }
              && !plain.contains(where: \.isUnknown),
              "oMLX's launcher line is not JSON, and every line of Claude Code's is known")
        let start = plain.compactMap(\.initialized).first
        check(start?.sessionID == "5d0c2b8e-3f4a-4c1e-9a7b-2e6f1d8c4a90" && start?.model == "qwen3-q8:0.6b" && start?.version == "2.1.346"
              && start?.permissionMode == .ask && start?.cwd == "/Users/person/project" && start?.tools.contains("Bash") == true
              && start?.mcpServers == [ClaudeStreamInit.Server(name: "shellstar-browser", status: "connected")]
              && start?.capabilities.contains("interrupt_receipt_v1") == true && start?.apiKeySource == "none",
              "The init line gives the session, the model, the version, the mode, the tools and the MCP servers")
        let replay = plain.compactMap(\.user).first
        check(replay?.isReplay == true && replay?.text == "Say hello." && replay?.toolResults.isEmpty == true,
              "The person's own message comes back with --replay-user-messages")
        check(plain.contains(.keepAlive) && plain.contains { $0.event == .ping } && plain.contains { $0.event == .messageStop },
              "keep_alive, ping and message_stop are read")
        if case .blockDelta(0, .text("Hello")) = plain.compactMap(\.event).first(where: { if case .blockDelta = $0 { true } else { false } }) {
            check(true, "A text delta carries its block's index and its text")
        } else {
            check(false, "A text delta carries its block's index and its text")
        }
        let done = plain.compactMap(\.result).first
        check(done?.subtype == "success" && done?.failed == false && done?.result == "Hello! How can I help today?" && done?.turns == 1
              && done?.costUSD == 0.0412 && done?.usage?.prompt == 5210 + 11008 && done?.usage?.output == 9
              && done?.modelUsage["qwen3-q8:0.6b"]?.contextWindow == 49152 && done?.terminalReason == "completed",
              "A turn's result gives its text, turns, cost, tokens and the model's context window")

        let thinking = try stream("thinking")
        check(thinking.contains(.thinkingTokens(16))
              && thinking.compactMap(\.assistant).first?.content == [.thinking("7 × 153 = 1071, so it divides evenly.", signature: "EqQBCgIYAhIM1gbcDa9GJwZA2b3h")]
              && thinking.contains { $0.event == .blockDelta(index: 0, delta: .signature("EqQBCgIYAhIM1gbcDa9GJwZA2b3h")) },
              "Thinking comes as thinking and signature deltas, its complete block, and estimated thinking tokens")

        let bash = try stream("bash")
        let call = bash.compactMap(\.assistant).compactMap { $0.content.first?.call }.first
        let ran = bash.compactMap(\.user).first { !$0.toolResults.isEmpty }
        check(call?.name == "Bash" && call?.id == "toolu_01bash" && call?.input["command"]?.string == "ls Sources/*.swift | wc -l"
              && bash.contains { $0.event == .blockStart(index: 1, block: .toolUse(ClaudeStreamToolUse(id: "toolu_01bash", name: "Bash", input: .object([:])))) },
              "A tool call starts with an empty input, and its complete block has the whole input")
        check(ran?.toolResults.first?.toolUseID == "toolu_01bash" && ran?.toolResults.first?.text == "     124"
              && ran?.toolResults.first?.isError == false && ran?.toolUseResult?["stdout"]?.string == "     124" && ran?.filePatch == nil,
              "A tool's result has the text the model reads and the tool's own output")
        check(bash.compactMap(\.result).first?.turns == 2 && bash.compactMap { $0.event }.filter { $0 == .messageStop }.count == 2,
              "A turn with a tool call has two replies")

        let edit = try stream("edit")
        let patch = edit.compactMap(\.user).compactMap(\.filePatch).first
        check(patch?.filePath == "/Users/person/project/Sources/Greeting.swift" && patch?.hunks.count == 1 && patch?.added == 1
              && patch?.removed == 1 && patch?.hunks.first?.oldStart == 1 && patch?.hunks.first?.newLines == 4
              && patch?.hunks.first?.lines[2] == #"-let greeting = "Hello""# && patch?.created == false && patch?.userModified == false,
              "An Edit's result has the structured patch to show as a diff")

        let asked = try stream("permission")
        guard let found = asked.compactMap(\.permission).first else { return check(false, "Claude Code asks whether Bash may run") }
        let (id, permission) = found
        check(id == "0f3c9a52-6e1d-4b7a-9c28-d4e5f6a7b8c9" && permission.toolName == "Bash" && permission.toolUseID == "toolu_01perm"
              && permission.input["command"]?.string == "rm -rf build" && permission.suggestions.count == 1
              && permission.suggestions.first?["destination"]?.string == "localSettings" && permission.questions.isEmpty,
              "A can_use_tool request has its id, the tool, its input, the call's id and the rules it suggests")
        let refused = asked.compactMap(\.user).first { !$0.toolResults.isEmpty }?.toolResults.first
        check(refused?.isError == true && refused?.text == "Keep the build folder."
              && asked.compactMap(\.result).first?.permissionDenials.map(\.toolName) == ["Bash"]
              && asked.compactMap(\.result).first?.permissionDenials.first?.toolInput["command"]?.string == "rm -rf build",
              "A refused call comes back as an error result and is listed among the turn's denials")

        let stopped = try stream("interrupt")
        check(stopped.contains(.controlResponse(ClaudeStreamControlResponse.make(id: "req_1_0a1b2c3d", .success(.object([:])))))
              && stopped.compactMap(\.result).first.map { $0.subtype == "error_during_execution" && $0.failed && $0.result == nil } == true
              && stopped.compactMap(\.user).last?.text == "[Request interrupted by user]",
              "An interrupt is answered by id, and the turn ends with error_during_execution")

        let lost = try stream("api-error")
        let retries = lost.compactMap(\.retry)
        check(retries.map(\.attempt) == [1, 2] && retries.map(\.delayMilliseconds) == [530, 1150] && retries.allSatisfy { $0.errorStatus == nil }
              && retries.first?.maxRetries == 10 && retries.first?.error == "unknown",
              "api_retry lines give the attempt, the wait and the status, nil when the engine could not be reached")
        let failure = lost.compactMap(\.assistant).first, ending = lost.compactMap(\.result).first
        check(failure?.synthetic == true && failure?.isAPIError == true && failure?.error == "server_error" && failure?.apiError == "connection_failed"
              && failure?.content.first?.text?.hasPrefix("API Error: Connection refused") == true,
              "Claude Code's own message for an engine it could not reach is synthetic and says why")
        check(ending?.subtype == "success" && ending?.isError == true && ending?.failed == true && ending?.terminalReason == "api_error"
              && ending?.apiError == "connection_failed" && ending?.modelUsage.isEmpty == true,
              "A turn the engine never answered still says success, with is_error and the reason beside it")
    }

    /// Claude Code 2.1.346's own lines, recorded for the benchmark without --include-partial-messages.
    static func chatClaudeRecorded() throws {
        for name in ["claude-ok", "claude-task", "claude-fail", "claude-engine-lost"] {
            let lines = try stream(name, in: "Tests/BenchFixtures")
            let meta = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/\(name).meta.json"))) as? [String: Any]
            check(!lines.contains(where: \.isUnknown) && lines.compactMap(\.noise) == (meta?["nonJSONLines"] as? [String]),
                  "Every line of the recorded \(name) is known, and only oMLX's own lines are not JSON")
            check(lines.compactMap(\.initialized).first?.version == "2.1.346" && lines.compactMap(\.result).count == 1,
                  "The recorded \(name) has its init line and one result")
        }
        let task = try stream("claude-task", in: "Tests/BenchFixtures")
        let skill = task.compactMap(\.assistant).compactMap { $0.content.first?.call }.first
        check(skill?.name == "Skill" && skill?.input["skill"]?.string == "dataviz"
              && task.compactMap(\.user).first { !$0.toolResults.isEmpty }?.toolUseResult?["commandName"]?.string == "dataviz"
              && task.compactMap(\.user).contains { $0.isSynthetic },
              "A recorded tool call, its result with the tool's output, and Claude Code's own added text")
        let refused = try stream("claude-fail", in: "Tests/BenchFixtures")
        check(refused.compactMap(\.assistant).first.map { $0.error == "model_not_found" && $0.apiErrorStatus == 404 && $0.synthetic } == true
              && refused.compactMap(\.result).first?.apiErrorStatus == 404,
              "A recorded model the engine does not have: model_not_found and 404")
    }

    // MARK: Lines that are not known

    static func chatClaudeLenient() {
        check(ClaudeStreamMessage.decode(line: "") == nil && ClaudeStreamMessage.decode(line: " \r") == nil,
              "An empty line is no message")
        check(ClaudeStreamMessage.decode(line: #"{"type":"assistant""#) == .notJSON(#"{"type":"assistant""#)
              && ClaudeStreamMessage.decode(line: "42") == .unknown(type: "", raw: .number(42)),
              "A cut line is not JSON, and JSON that is not an object is unknown")
        let future = ClaudeStreamMessage.decode(line: #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed"}}"#)
        check(future == .unknown(type: "rate_limit_event", raw: .object(["type": .string("rate_limit_event"), "rate_limit_info": .object(["status": .string("allowed")])])),
              "A type this file does not know is kept whole")
        if case .system("hook_started", let raw)? = ClaudeStreamMessage.decode(line: #"{"type":"system","subtype":"hook_started","hook_id":"h1"}"#) {
            check(raw["hook_id"]?.string == "h1", "Another system line keeps its subtype and its fields")
        } else {
            check(false, "Another system line keeps its subtype and its fields")
        }
        let event = ClaudeStreamMessage.decode(line: #"{"type":"stream_event","event":{"type":"content_block_delta","index":2,"delta":{"type":"citations_delta","citation":{}}}}"#)
        check(event?.event == .blockDelta(index: 2, delta: .unknown(type: "citations_delta", raw: .object(["type": .string("citations_delta"), "citation": .object([:])])))
              && ClaudeStreamMessage.decode(line: #"{"type":"stream_event","event":{"type":"message_paused"}}"#)?.event
                == .unknown(type: "message_paused", raw: .object(["type": .string("message_paused")])),
              "A delta or an event a newer API adds is kept, and the line is still a stream event")
        let odd = ClaudeStreamMessage.decode(line: #"{"type":"result","subtype":"success","num_turns":"two","is_error":false,"usage":{"input_tokens":"many","output_tokens":3}}"#)?.result
        check(odd?.turns == nil && odd?.usage?.input == nil && odd?.usage?.output == 3 && odd?.failed == false,
              "A field of another type costs that field, not the line")
        let block = ClaudeStreamMessage.decode(line: #"{"type":"assistant","message":{"id":"m","content":[{"type":"text","text":"a"},{"type":"web_search_tool_result","tool_use_id":"s"},{"type":"server_tool_use","id":"s","name":"web_search","input":{"query":"q"}}]}}"#)?.assistant
        check(block?.content.count == 3 && block?.content[1].kind == "web_search_tool_result" && block?.content[2].call?.server == true,
              "Blocks a newer API adds are kept beside the ones that are known, and a server tool is told apart")
        if case .controlRequest(let request)? = ClaudeStreamMessage.decode(line: #"{"type":"control_request","request_id":"r9","request":{"subtype":"hook_callback","callback_id":"c"}}"#),
           case .other("hook_callback", let raw) = request.request {
            check(request.requestID == "r9" && raw["callback_id"]?.string == "c", "A request of Claude Code's that is not can_use_tool is kept to be answered")
        } else {
            check(false, "A request of Claude Code's that is not can_use_tool is kept to be answered")
        }
        check(ClaudeStreamMessage.decode(line: #"{"type":"control_cancel_request","request_id":"r9"}"#) == .controlCancel(requestID: "r9")
              && ClaudeStreamMessage.decode(line: Data(#"{"type":"control_response","response":{"subtype":"error","request_id":"req_2_aa","error":"No such model"}}"#.utf8))
                == .controlResponse(ClaudeStreamControlResponse.make(id: "req_2_aa", .error("No such model"))),
              "A cancelled request and an error answer are read by their ids")
    }

    // MARK: What the app writes

    static func chatClaudeInput() throws {
        check(ClaudeStreamInput.user(ClaudeStreamPrompt(text: "Say hello.")).line
                == #"{"message":{"content":"Say hello.","role":"user"},"parent_tool_use_id":null,"type":"user"}"#.line,
              "A message is a user line with its text and no parent tool call")
        let image = ClaudeStreamImage(mediaType: "image/png", bytes: Data([0x89, 0x50, 0x4e, 0x47]))
        check(ClaudeStreamInput.user(ClaudeStreamPrompt(text: "What is this?\nOne line.", images: [image], sessionID: "s1", uuid: "u1", priority: .next)).line
                == (#"{"message":{"content":[{"text":"What is this?\nOne line.","type":"text"},{"source":{"data":"iVBORw==","media_type":"image/png","#
                    + #""type":"base64"},"type":"image"}],"role":"user"},"parent_tool_use_id":null,"priority":"next","session_id":"s1","type":"user","uuid":"u1"}"#).line,
              "A message with an image is a list of blocks, the image in base64, all on one line")
        if case .user(let echoed)? = ClaudeStreamMessage.decode(line: ClaudeStreamInput.user(ClaudeStreamPrompt(text: "Hi", images: [image])).line) {
            check(echoed.text == "Hi" && echoed.content.last == .image(image), "What the app writes reads back as the message it is")
        } else {
            check(false, "What the app writes reads back as the message it is")
        }
        check(ClaudeStreamInput.control(requestID: "req_1_ab", .initialize).line
                == #"{"request":{"hooks":null,"subtype":"initialize"},"request_id":"req_1_ab","type":"control_request"}"#.line
              && ClaudeStreamInput.control(requestID: "req_2_ab", .interrupt(cancelQueued: false)).line
                == #"{"request":{"subtype":"interrupt"},"request_id":"req_2_ab","type":"control_request"}"#.line
              && ClaudeStreamInput.control(requestID: "req_2_cd", .interrupt(cancelQueued: true)).line
                == #"{"request":{"cancel_queued":true,"subtype":"interrupt"},"request_id":"req_2_cd","type":"control_request"}"#.line
              && ClaudeStreamInput.control(requestID: "req_3_ab", .setModel("qwen3-q8:0.6b")).line
                == #"{"request":{"model":"qwen3-q8:0.6b","subtype":"set_model"},"request_id":"req_3_ab","type":"control_request"}"#.line
              && ClaudeStreamInput.control(requestID: "req_4_ab", .setModel(nil)).line
                == #"{"request":{"model":null,"subtype":"set_model"},"request_id":"req_4_ab","type":"control_request"}"#.line
              && ClaudeStreamInput.control(requestID: "req_5_ab", .setPermissionMode(.acceptEdits)).line
                == #"{"request":{"mode":"acceptEdits","subtype":"set_permission_mode"},"request_id":"req_5_ab","type":"control_request"}"#.line,
              "initialize, interrupt, set_model and set_permission_mode are control requests with the app's ids")
        var ids = ClaudeStreamRequestIDs()
        let first = ids.next(), second = ids.next()
        check(first.hasPrefix("req_1_") && second.hasPrefix("req_2_") && first.count == 14 && first.dropFirst(6).allSatisfy(\.isHexDigit),
              "The app's request ids count up, in the Python SDK's form")

        guard let found = try stream("permission").compactMap(\.permission).first else { return check(false, "The fixture asks") }
        let (id, permission) = found
        let wrapped = #"{"response":{"request_id":"0f3c9a52-6e1d-4b7a-9c28-d4e5f6a7b8c9","response":%@,"subtype":"success"},"type":"control_response"}"#
        func answer(_ inner: String) -> Data { wrapped.replacingOccurrences(of: "%@", with: inner).line }
        check(ClaudeStreamInput.permission(requestID: id, permission.allow()).line
                == answer(#"{"behavior":"allow","updatedInput":{"command":"rm -rf build","description":"Remove the build folder"}}"#),
              "Allowing a call sends its own input back")
        check(ClaudeStreamInput.permission(requestID: id, permission.allow(.object(["command": .string("rm -rf build/tmp")]), remember: permission.suggestions)).line
                == answer(#"{"behavior":"allow","updatedInput":{"command":"rm -rf build/tmp"},"updatedPermissions":[{"behavior":"allow","#
                          + #""destination":"localSettings","rules":[{"ruleContent":"rm -rf build","toolName":"Bash"}],"type":"addRules"}]}"#),
              "A changed input goes in its place, and a remembered rule goes back as Claude Code suggested it")
        check(ClaudeStreamInput.permission(requestID: id, permission.deny("Keep the build folder.")).line
                == answer(#"{"behavior":"deny","message":"Keep the build folder."}"#)
              && ClaudeStreamInput.permission(requestID: id, permission.deny(interrupt: true)).line
                == answer(#"{"behavior":"deny","interrupt":true,"message":"Permission to use Bash has been denied."}"#),
              "Refusing a call sends the person's words, or the SDK's, and can end the turn")
        check(ClaudeStreamInput.refusal(requestID: "r9", error: "Not handled").line
                == #"{"response":{"error":"Not handled","request_id":"r9","subtype":"error"},"type":"control_response"}"#.line,
              "A request the app does not handle gets an error, so that Claude Code does not wait")

        let question = ClaudeStreamMessage.decode(line: #"{"type":"control_request","request_id":"q1","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","tool_use_id":"toolu_q","input":{"questions":[{"question":"Which format?","header":"Format","options":[{"label":"Summary","description":"Short"},{"label":"Detailed","description":"Long"}],"multiSelect":false},{"question":"Which parts?","header":"Parts","options":[{"label":"Intro","description":"a"},{"label":"End","description":"b"}],"multiSelect":true}]}}}"#)?.permission
        check(question?.1.questions.map(\.header) == ["Format", "Parts"] && question?.1.questions.last?.multiSelect == true
              && question?.1.questions.first?.options == [.init(label: "Summary", description: "Short"), .init(label: "Detailed", description: "Long")],
              "AskUserQuestion's questions are read with their options")
        if case let (id, asking)? = question, case .allow(let input, _) = asking.answer(["Which format?": ["Summary"], "Which parts?": ["Intro", "End"]]) {
            check(input["answers"] == .object(["Which format?": .string("Summary"), "Which parts?": .string("Intro, End")])
                  && input["questions"] == asking.input["questions"] && id == "q1",
                  "The answers go under each question's text, with the questions sent back as they came")
        } else {
            check(false, "The answers go under each question's text, with the questions sent back as they came")
        }
        // A skip as Claude Code's own: an empty answer alone would read as no question at all when another is answered.
        let skipped = ClaudeStreamJSON.object(["unanswered": .string("skipped")])
        if case .allow(let input, _)? = question?.1.answer(["Which format?": ["Summary"], "Which parts?": []]),
           case .allow(let none, _)? = question?.1.answer([:]) {
            check(input["answers"] == .object(["Which format?": .string("Summary"), "Which parts?": .string("[No preference]")])
                  && input["annotations"] == .object(["Which parts?": skipped])
                  && none["answers"] == .object(["Which format?": .string("[No preference]"), "Which parts?": .string("[No preference]")])
                  && none["annotations"] == .object(["Which format?": skipped, "Which parts?": skipped]),
                  "A question with no answer, or none given, is skipped: \"[No preference]\" with the annotation unanswered: skipped")
        } else {
            check(false, "A question with no answer, or none given, is skipped: \"[No preference]\" with the annotation unanswered: skipped")
        }
        check(ClaudeStreamInput.control(requestID: "e1", .effort("max")).line
                == #"{"request":{"settings":{"effortLevel":"max"},"subtype":"apply_flag_settings"},"request_id":"e1","type":"control_request"}"#.line
              && ClaudeStreamInput.control(requestID: "e2", .effort(nil)).line
                == #"{"request":{"settings":{"effortLevel":null},"subtype":"apply_flag_settings"},"request_id":"e2","type":"control_request"}"#.line,
              "The effort changes with apply_flag_settings, as --effort sets it, and null goes back to the default")
        let lines = [ClaudeStreamInput.user(ClaudeStreamPrompt(text: "a\nb\r\nc\u{2028}")), .refusal(requestID: "x", error: "two\nlines")].map(\.line)
        check(lines.allSatisfy { $0.last == 0x0a && !$0.dropLast().contains(0x0a) && !$0.contains(0x0d) },
              "Each line ends with one newline and has none inside")
    }

    // MARK: Folding the stream

    /// The assembler after each line of a fixture, with the changes the lines made.
    private static func assemble(_ lines: [ClaudeStreamMessage]) -> (ClaudeStreamAssembler, [ClaudeStreamChange]) {
        var assembler = ClaudeStreamAssembler(), changes: [ClaudeStreamChange] = []
        for line in lines { changes += assembler.take(line) }
        return (assembler, changes)
    }

    static func chatClaudeAssembly() throws {
        let plain = try stream("plain")
        var assembler = ClaudeStreamAssembler(), seen: [String] = []
        for line in plain {
            _ = assembler.take(line)
            if let part = assembler.reply?.parts.first, case .text(let text) = part.block, seen.last != text { seen.append(text) }
        }
        let (_, changes) = assemble(plain)
        let reply = assembler.reply, part = reply?.parts.first
        check(seen == ["", "Hello", "Hello! How can I help", "Hello! How can I help today?"]
              && part?.state == .complete && part?.confirmed == true && reply?.parts.count == 1,
              "A text block grows with each delta, and its complete message confirms it")
        check(changes.first == .started(messageID: "msg_01plain") && changes.contains(.finishedPart(messageID: "msg_01plain", index: 0))
              && changes.last == .finished(messageID: "msg_01plain") && changes.filter { $0 == .updated(messageID: "msg_01plain", index: 0) }.count == 5,
              "The changes say when the reply starts, when its block grows and ends, and when the reply is done")
        check(reply?.finished == true && reply?.cut == false && reply?.stopReason == "end_turn" && reply?.usage?.output == 9
              && reply?.usage?.prompt == 5210 + 11008 && reply?.model == "qwen3-q8:0.6b",
              "A finished reply has its stop reason, the prompt's tokens from its start and the output from its end")

        let (thought, _) = assemble(try stream("thinking"))
        check(thought.reply?.parts.map(\.block) == [.thinking("7 × 153 = 1071, so it divides evenly.", signature: "EqQBCgIYAhIM1gbcDa9GJwZA2b3h"),
                                                    .text("Yes: 1071 = 7 × 153.")]
              && thought.reply?.parts.allSatisfy { $0.state == .complete } == true,
              "Thinking and the answer are two blocks of one reply")

        // The Bash call: what can be shown of its input while it streams.
        let bash = try stream("bash")
        var streaming = ClaudeStreamAssembler(), commands: [String?] = []
        for line in bash {
            _ = streaming.take(line)
            if case .blockDelta(1, .inputJSON) = line.event { commands.append(streaming.reply?.parts.last?.partialInput?.text) }
        }
        check(commands == [nil, #"{"command":"ls Sources/*.swift"}"#, #"{"command":"ls Sources/*.swift | wc -l"}"#,
                           #"{"command":"ls Sources/*.swift | wc -l","description":"Count Swift files"}"#],
              "A tool call's input can be shown while it streams, without what is cut off at its end")
        let (ran, ranChanges) = assemble(bash)
        check(ranChanges.filter { if case .finished = $0 { true } else { false } } == [.finished(messageID: "msg_01bash"), .finished(messageID: "msg_02bash")]
              && ran.reply?.id == "msg_02bash" && ran.reply?.parts.first?.block == .text("There are 124 Swift files in Sources."),
              "Each reply of a turn starts and finishes on its own")
        var first = ClaudeStreamAssembler()
        for line in bash.prefix(while: { $0.user?.toolResults.isEmpty != false || $0.user?.isReplay == true }) { _ = first.take(line) }
        check(first.reply?.parts.map(\.state) == [.complete, .complete] && first.reply?.parts.last?.block.call?.input
                == .object(["command": .string("ls Sources/*.swift | wc -l"), "description": .string("Count Swift files")]),
              "The tool call is complete with its whole input before its result comes")

        // The interrupt: the Write's block never stops.
        let (stopped, stoppedChanges) = assemble(try stream("interrupt"))
        let write = stopped.reply?.parts.last
        check(stopped.reply?.finished == true && stopped.reply?.cut == true && stopped.reply?.parts.first?.state == .complete
              && write?.state == .incomplete && write?.confirmed == false && write?.block.call?.input == .object([:])
              && write?.partialInput?["content"]?.string == "# Changelog\n\n## 1.0\n- First rel"
              && write?.partialInput?["file_path"]?.string == "/Users/person/project/CHANGELOG.md"
              && stoppedChanges.contains(.finishedPart(messageID: "msg_01int", index: 1)),
              "message_stop with a tool call still open leaves its input incomplete, with what came of it")

        // Without stream events every complete message stands on its own.
        let (_, whole) = assemble(try stream("api-error"))
        let (_, recorded) = assemble(try stream("claude-task", in: "Tests/BenchFixtures"))
        check(whole.count == 1 && whole.first.map { if case .whole(let message) = $0 { message.synthetic } else { false } } == true
              && recorded.count == 6 && recorded.allSatisfy { if case .whole = $0 { true } else { false } },
              "An assistant message no stream came for is whole as it is")
    }

    /// Streams that end before they should, built line by line.
    static func chatClaudeCuts() {
        func event(_ json: String) -> ClaudeStreamMessage {
            ClaudeStreamMessage.decode(line: #"{"type":"stream_event","parent_tool_use_id":null,"event":"# + json + "}")!
        }
        let start = event(#"{"type":"message_start","message":{"id":"m1","model":"x","usage":{"input_tokens":10,"output_tokens":1}}}"#)
        let text = event(#"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#)
        let tool = event(#"{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"t1","name":"Read","input":{}}}"#)
        let stop = event(#"{"type":"message_stop"}"#)
        func delta(_ index: Int, _ delta: String) -> ClaudeStreamMessage {
            event(#"{"type":"content_block_delta","index":\#(index),"delta":\#(delta)}"#)
        }

        let (said, _) = assemble([start, text, delta(0, #"{"type":"text_delta","text":"Partly"}"#), stop])
        check(said.reply?.parts.first.map { $0.state == .complete && $0.block == .text("Partly") } == true && said.reply?.cut == false,
              "A text block that message_stop ends without content_block_stop is complete with what came")

        let (broken, _) = assemble([start, tool, delta(1, #"{"type":"input_json_delta","partial_json":"{\"file_path\": "}"#),
                                    event(#"{"type":"content_block_stop","index":1}"#), stop])
        check(broken.reply?.parts.first?.state == .incomplete && broken.reply?.cut == true && broken.reply?.parts.first?.partialInput == .object([:]),
              "A tool call whose JSON never became whole is incomplete, even after content_block_stop")

        let (bare, _) = assemble([start, tool, event(#"{"type":"content_block_stop","index":1}"#), stop])
        check(bare.reply?.parts.first.map { $0.state == .complete && $0.block.call?.input == .object([:]) } == true && bare.reply?.cut == false,
              "A tool call without arguments is complete with an empty input")

        let (ended, endedChanges) = assemble([start, text, delta(0, #"{"type":"text_delta","text":"Wor"}"#),
                                              ClaudeStreamMessage.decode(line: #"{"type":"result","subtype":"error_during_execution","is_error":true}"#)!])
        check(ended.reply?.finished == true && ended.reply?.cut == true && endedChanges.suffix(2) == [.finishedPart(messageID: "m1", index: 0), .finished(messageID: "m1")],
              "A result while a reply is open finishes it as cut, as Claude Code before 2.1.290 could end a turn")

        let next = event(#"{"type":"message_start","message":{"id":"m2"}}"#)
        let (again, againChanges) = assemble([start, text, next])
        check(again.reply?.id == "m2" && againChanges.suffix(3) == [.finishedPart(messageID: "m1", index: 0), .finished(messageID: "m1"), .started(messageID: "m2")],
              "A new reply finishes the one before it, cut")

        let (loose, looseChanges) = assemble([start, delta(3, #"{"type":"text_delta","text":"No start"}"#), delta(3, #"{"type":"weird_delta"}"#)])
        check(loose.reply?.parts.map(\.block) == [.text("No start")] && loose.reply?.parts.first?.index == 3 && looseChanges.count == 2,
              "A delta without its block's start opens the block, and a delta not known changes nothing")

        let subagent = ClaudeStreamMessage.decode(line: #"{"type":"assistant","parent_tool_use_id":"toolu_task","message":{"id":"m1","content":[{"type":"text","text":"Sub"}]}}"#)!
        let (beside, besideChanges) = assemble([start, text, subagent])
        check(besideChanges.last.map { if case .whole(let message) = $0 { message.parentToolUseID == "toolu_task" } else { false } } == true
              && beside.reply?.parts.first?.confirmed == false,
              "A subagent's message beside the streaming reply stands on its own")

        let late = ClaudeStreamMessage.decode(line: #"{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"/a"}}]}}"#)!
        let (rescued, _) = assemble([start, tool, delta(1, #"{"type":"input_json_delta","partial_json":"{\"file_pa"}"#), late, stop])
        check(rescued.reply?.parts.first.map { $0.state == .complete && $0.confirmed && $0.partialInput == .object(["file_path": .string("/a")]) } == true
              && rescued.reply?.cut == false,
              "A tool call whose complete message came is whole, even when its stream was cut")
    }

    static func chatClaudePartialJSON() {
        let cases: [(String, String?)] = [
            (#"{"command": "ls -l"#, #"{"command":"ls -l"}"#),
            (#"{"command":"ls","desc"#, #"{"command":"ls"}"#),
            (#"{"command":"#, "{}"),
            (#"{"a":tr"#, "{}"),
            (#"{"a":12"#, #"{"a":12}"#),
            (#"{"a":"x\"#, #"{"a":"x"}"#),
            (#"{"a":"x\u00"#, #"{"a":"x"}"#),
            (#"{"a":"say \"hi"#, #"{"a":"say \"hi"}"#),
            (#"{"edits":[{"old":"a","new":"b"},{"old":"c"#, #"{"edits":[{"new":"b","old":"a"},{"old":"c"}]}"#),
            (#"{"a":[1,2,"#, #"{"a":[1,2]}"#),
            (#"{"a":"x","b":"#, #"{"a":"x"}"#),
            (#"{"a":{"b":[{"#, #"{"a":{"b":[{}]}}"#),
            (#"{"done":true}"#, #"{"done":true}"#),
            ("", nil),
            ("  ", nil),
        ]
        let wrong = cases.filter { ClaudeStreamPartialJSON.value($0.0)?.text != $0.1 }
        check(wrong.isEmpty, "Cut JSON reads as far as it is whole\(wrong.isEmpty ? "" : ": " + wrong.map(\.0).joined(separator: " | "))")
    }
}

private extension ClaudeStreamControlResponse {
    /// The answer a test expects, made the way a line decodes into it.
    static func make(id: String, _ outcome: Outcome) -> ClaudeStreamControlResponse {
        let response: String = switch outcome {
        case .success(let value): #"{"subtype":"success","request_id":"\#(id)","response":\#(value?.text ?? "null")}"#
        case .error(let error): #"{"subtype":"error","request_id":"\#(id)","error":\#(ClaudeStreamJSON.string(error).text)}"#
        }
        guard case .controlResponse(let made)? = ClaudeStreamMessage.decode(line: #"{"type":"control_response","response":\#(response)}"#) else {
            fatalError("A control response that does not decode: \(response)")
        }
        return made
    }
}
