import Foundation

/// A session with `codex app-server` from Tests/Fixtures/codex-app-server. The files are written by hand from the
/// protocol's JSON schema, until a recorded session takes their place: "> " lines are the app's, "< " lines the server's.
private struct CodexSession {
    var app: [String] = []
    var server: [String] = []

    init(_ name: String) throws {
        let text = try String(contentsOfFile: "Tests/Fixtures/codex-app-server/" + name, encoding: .utf8)
        for line in text.split(separator: "\n") {
            if line.hasPrefix("> ") { app.append(String(line.dropFirst(2))) }
            if line.hasPrefix("< ") { server.append(String(line.dropFirst(2))) }
        }
    }

    /// Every server line, read.
    var incoming: [CodexAppServer.Incoming] { server.map { CodexAppServer.read($0) } }
    var notifications: [CodexAppServer.ServerNotification] {
        incoming.compactMap { incoming in
            if case .notification(let notification) = incoming { return notification }
            return nil
        }
    }
    var requests: [(id: CodexAppServer.RequestID, request: CodexAppServer.ServerRequest)] {
        incoming.compactMap { incoming in
            if case .request(let id, let request) = incoming { return (id, request) }
            return nil
        }
    }
}

/// A line as a JSON value, so that two lines compare whatever the order of their members.
private func value(_ line: Data) -> CodexAppServer.JSON? {
    try? JSONDecoder().decode(CodexAppServer.JSON.self, from: line)
}
private func value(_ line: String) -> CodexAppServer.JSON? { value(Data(line.utf8)) }

/// The methods of notifications that did not read as their own.
private func unknown(_ notifications: [CodexAppServer.ServerNotification]) -> [String] {
    notifications.compactMap { notification in
        if case .unknown(let method, _) = notification { return method }
        return nil
    }
}

extension Tests {
    /// The Chat view's wire to Codex, `codex app-server` over stdio, and the engine that speaks it.
    /// SHELLSTAR_TEST_ONLY=chatcodex runs these alone.
    static func chatCodex() async throws {
        chatCodexLines()
        try chatCodexWire()
        try chatCodexSession()
        try chatCodexApprovals()
        try chatCodexFileChange()
        try chatCodexInterrupt()
        try chatCodexResume()
        try chatCodexUnknown()
        try chatCodexReverts()
        try await chatCodexEngine()
        try await codexCrew()
        try await chatCodexReal()
    }

    // MARK: Lines

    static func chatCodexLines() {
        var lines = CodexAppServer.Lines()
        let whole = Data("{\"a\":1}\n{\"b\":\"Črna mapa\"}\n{\"c\":3}\n".utf8)
        var cut: [Data] = []
        for start in stride(from: 0, to: whole.count, by: 5) {
            cut += lines.append(whole.subdata(in: start ..< min(start + 5, whole.count)))
        }
        check(cut.map { String(decoding: $0, as: UTF8.self) } == [#"{"a":1}"#, #"{"b":"Črna mapa"}"#, #"{"c":3}"#] && lines.finish() == nil,
              "Codex: what the pipe hands over in pieces is cut into whole lines, even inside a letter of two bytes")
        let ends = lines.append(Data("one\r\n\r\n\ntwo".utf8))
        check(ends == [Data("one".utf8)] && lines.finish() == Data("two".utf8) && lines.finish() == nil,
              "Codex: a carriage return and empty lines are no part of a line, and the last line without its break comes at the end")
        var long = CodexAppServer.Lines()
        let text = String(repeating: "x", count: 200_000)
        let first = long.append(Data(text.prefix(150_000).utf8)), rest = long.append(Data((text.dropFirst(150_000) + "\n").utf8))
        check(first.isEmpty && rest == [Data(text.utf8)], "Codex: a long line, as of a command's output, comes whole")
    }

    // MARK: What the app writes

    static func chatCodexWire() throws {
        var correlator = CodexAppServer.Correlator()
        let (id, line) = try correlator.send(.initialize(.init(clientInfo: .init(name: "shellstar", title: "Shellstar", version: "1.0"))))
        let text = String(decoding: line, as: UTF8.self)
        check(id == .int(1) && text.hasSuffix("}\n") && text.filter { $0 == "\n" }.count == 1 && !text.contains("jsonrpc")
              && text.hasPrefix(#"{"id":1,"method":"initialize","params":{"#),
              "Codex: a request is one line with an id, a method and params, and no jsonrpc member, as the server's rpc.rs says")
        check(try CodexAppServer.line(.initialized) == Data((#"{"method":"initialized"}"# + "\n").utf8),
              "Codex: the initialized notification has no id and no params")
        let path = try String(decoding: CodexAppServer.line(.turnStart(.init(threadId: "t", input: [.localImage(path: "/Users/person/a b.png")])),
                                                            id: .int(9)), as: UTF8.self)
        check(path.contains(#""path":"/Users/person/a b.png""#) && path.contains(#""type":"localImage""#) && !path.contains("model"),
              "Codex: slashes are written as they are, and what the app leaves nil is not sent")
        check(try value(CodexAppServer.answer(.int(9), command: .acceptWithExecpolicyAmendment(["npm", "test"])))
              == value(#"{"id":9,"result":{"decision":{"acceptWithExecpolicyAmendment":{"execpolicy_amendment":["npm","test"]}}}}"#)
              && value(CodexAppServer.answer(.string("r"), command: .acceptForSession)) == value(#"{"id":"r","result":{"decision":"acceptForSession"}}"#)
              && value(CodexAppServer.answer(.int(0), command: .cancel)) == value(#"{"id":0,"result":{"decision":"cancel"}}"#)
              && value(CodexAppServer.answer(.int(4), fileChange: .decline)) == value(#"{"id":4,"result":{"decision":"decline"}}"#),
              "Codex: an approval's answer is the decision under the server's own id, in the schema's words")
    }

    // MARK: A session

    static func chatCodexSession() throws {
        let session = try CodexSession("session.jsonl")
        let thread = "019b3c2e-8f41-7a52-9d0e-3c5a1f2b7e10"
        var correlator = CodexAppServer.Correlator()
        let written = [
            try correlator.send(.initialize(.init(clientInfo: .init(name: "shellstar", title: "Shellstar", version: "1.0"),
                                                  capabilities: .init(experimentalApi: true)))).line,
            try CodexAppServer.line(.initialized),
            try correlator.send(.threadStart(.init(model: "Qwen4-35B-A3B", modelProvider: Recipe.provider, cwd: "/Users/person/project",
                                                   approvalPolicy: .onRequest, sandbox: .workspaceWrite))).line,
            try correlator.send(.turnStart(.init(threadId: thread, input: [.text("Why does the contrast check fail?")],
                                                 model: "Qwen4-35B-A3B-Dflash2", clientUserMessageId: "message-1"))).line,
            try correlator.send(.modelList(.init())).line,
        ]
        check(written.map(value) == session.app.map(value) && written.allSatisfy { value($0) != nil },
              "Codex: the app writes the session's initialize, initialized, thread/start with the provider of its recipe, turn/start with another model, and model/list")

        let incoming = session.incoming
        check(!incoming.contains { if case .unreadable = $0 { return true } else { return false } },
              "Codex: every line of the session reads")
        let settled = incoming.compactMap { correlator.settle($0) }
        check(settled.map(\.kind) == [.initialize, .threadStart, .turnStart, .modelList] && correlator.pending.isEmpty,
              "Codex: each response settles the request of its id, and none waits after them")
        guard case .initialize(let hello) = settled[0].reply, case .threadStart(let opened) = settled[1].reply,
              case .turnStart(let started) = settled[2].reply, case .modelList(let models) = settled[3].reply else {
            return check(false, "Codex: each response reads as its request's")
        }
        check(hello.codexHome == "/Users/person/.codex" && hello.platformOs == "macos" && hello.userAgent?.isEmpty == false,
              "Codex: initialize's response says where Codex keeps its files")
        check(opened.thread.id == thread && opened.modelProvider == "shellstar" && opened.thread.modelProvider == "shellstar"
              && opened.thread.source?.string == "vscode" && opened.thread.status?.type == "idle" && opened.sandbox?["type"]?.string == "workspaceWrite"
              && opened.thread.path?.hasSuffix(thread + ".jsonl") == true && opened.thread.turns == [],
              "Codex: thread/start's response has the thread, its provider, where it came from and its file")
        check(started.turn.status == .inProgress && started.turn.items == [], "Codex: turn/start's response has the turn in progress")
        check(models.data.map(\.id) == ["Qwen4-35B-A3B", "Qwen4-35B-A3B-Dflash2"] && models.data[0].isDefault == true
              && models.data[0].supportedReasoningEfforts?.map(\.reasoningEffort) == ["low", "medium", "high"]
              && models.data[1].inputModalities == ["text", "image"] && models.nextCursor == nil,
              "Codex: model/list gives the models with their reasoning efforts and what they take")

        let notes = session.notifications
        check(unknown(notes) == ["thread/name/updated"], "Codex: every notification of the session but one the app does not show reads as its own")
        if case .unknown(_, let params)? = notes.first(where: { if case .unknown = $0 { return true }; return false }) {
            check(params["threadName"]?.string == "Contrast check", "Codex: a notification the app does not know keeps its params as they came")
        }
        let starts: [CodexAppServer.ThreadItem] = notes.compactMap { if case .itemStarted(let event) = $0 { return event.item }; return nil }
        let ends: [CodexAppServer.ThreadItem] = notes.compactMap { if case .itemCompleted(let event) = $0 { return event.item }; return nil }
        check(starts.map(\.id) == ["item-user-1", "item-reasoning-1", "item-agent-1"] && ends.map(\.id) == starts.map(\.id),
              "Codex: each item starts and completes under its id")
        guard case .userMessage(let asked) = ends[0], case .reasoning(let reasoning) = ends[1], case .agentMessage(let answer) = ends[2] else {
            return check(false, "Codex: the items read as a user message, reasoning and the answer")
        }
        check(asked.text == "Why does the contrast check fail?" && asked.clientId == "message-1",
              "Codex: the user message item has the text and the app's own id for it")
        let summary = notes.compactMap { note -> String? in
            if case .reasoningSummaryTextDelta(let delta) = note, delta.summaryIndex == 0 { return delta.delta }
            return nil
        }.joined()
        let thinking = notes.compactMap { note -> String? in
            if case .reasoningTextDelta(let delta) = note, delta.contentIndex == 0 { return delta.delta }
            return nil
        }.joined()
        let parts = notes.compactMap { note -> Int? in
            if case .reasoningSummaryPartAdded(let part) = note { return part.summaryIndex }
            return nil
        }
        check(parts == [0] && summary == reasoning.summary?.first && thinking == reasoning.content?.first && !summary.isEmpty,
              "Codex: the reasoning's summary and text add up from their deltas to what the completed item says")
        let text = notes.compactMap { note -> String? in
            if case .agentMessageDelta(let delta) = note, delta.itemId == answer.id { return delta.delta }
            return nil
        }.joined()
        check(text == answer.text && answer.phase == "final_answer", "Codex: the answer adds up from its deltas to the completed item's text")
        let usage = notes.compactMap { note -> CodexAppServer.TokenUsage? in
            if case .tokenUsageUpdated(let event) = note { return event.tokenUsage }
            return nil
        }
        check(usage.count == 1 && usage[0].last.totalTokens == 18646 && usage[0].last.cachedInputTokens == 16384
              && usage[0].last.reasoningOutputTokens == 96 && usage[0].last.cacheWriteInputTokens == 0 && usage[0].modelContextWindow == 262144,
              "Codex: token usage has the newest request's counts, a count it leaves out as 0, and the model's context window")
        let states = notes.compactMap { note -> String? in
            if case .threadStatusChanged(let change) = note { return change.status.type }
            return nil
        }
        let turns = notes.compactMap { note -> CodexAppServer.Turn? in
            if case .turnCompleted(let event) = note { return event.turn }
            return nil
        }
        check(states == ["active", "idle"] && turns.map(\.status) == [.completed] && turns[0].durationMs == 21400,
              "Codex: the thread becomes active and idle again, and the turn completes with how long it took")
    }

    // MARK: Approvals

    static func chatCodexApprovals() throws {
        let session = try CodexSession("approvals.jsonl")
        let requests = session.requests
        guard requests.count == 3, case .commandApproval(let first) = requests[0].request, case .commandApproval(let second) = requests[1].request,
              case .elicitation(let elicitation) = requests[2].request else {
            return check(false, "Codex: the server's requests read as two command approvals and an MCP server's elicitation")
        }
        check(requests.map { $0.id } == [.int(0), .int(1), .int(2)] && first.itemId == "call_1" && first.command == "npm run test:contrast"
              && first.kind == "command" && first.approvalId == nil && first.proposedExecpolicyAmendment == ["npm", "run", "test:contrast"]
              && second.proposedExecpolicyAmendment == nil && second.cwd == "/Users/person/project",
              "Codex: a command's approval names its item, the command, where it runs and the rule the server proposes")
        check(elicitation.serverName == "docs" && elicitation.mode == "url" && !elicitation.approvesTool && elicitation.persist.isEmpty,
              "Codex: an MCP server's own elicitation is told from the approval of a tool")
        if case .unknown(let method, let params) = CodexAppServer.ServerRequest(method: "item/tool/call", params: .object(["tool": .string("x")])) {
            check(method == "item/tool/call" && params["tool"]?.string == "x", "Codex: a request the app does not know keeps its method and params")
        } else {
            check(false, "Codex: a request the app does not know keeps its method and params")
        }
        // The model's questions (request_user_input), as Codex 0.179.0 sends them, and their answer.
        let asked = CodexAppServer.ServerRequest(method: "item/tool/requestUserInput", params: try JSONDecoder().decode(CodexAppServer.JSON.self, from: Data(
            #"{"threadId":"t","turnId":"u","itemId":"call_9","questions":[{"id":"colour","header":"Colour","question":"Which colour?","isOther":true,"isSecret":false,"options":[{"label":"Violet","description":"The agent colour"}]}],"isBlocking":false,"autoResolutionMs":null}"#.utf8)))
        if case .userInput(let input) = asked {
            check(input.itemId == "call_9" && input.questions.first?.id == "colour" && input.questions.first?.options?.first?.label == "Violet"
                  && input.questions.first?.isOther == true && input.isBlocking == false,
                  "Codex: request_user_input reads with its questions, their ids and their choices")
        } else {
            check(false, "Codex: request_user_input reads with its questions, their ids and their choices")
        }
        check(try value(CodexAppServer.answer(.int(3), userInput: ["colour": ["Violet"]])) == value(#"{"id":3,"result":{"answers":{"colour":{"answers":["Violet"]}}}}"#)
              && value(CodexAppServer.answer(.int(4), userInput: [:])) == value(#"{"id":4,"result":{"answers":{}}}"#),
              "Codex: questions are answered by their ids, and a skip leaves them out")
        var correlator = CodexAppServer.Correlator()
        check(session.incoming.allSatisfy { correlator.settle($0) == nil },
              "Codex: the server's own requests are not taken for responses to the app's")
        let written = [
            try CodexAppServer.line(.turnStart(.init(threadId: first.threadId, input: [.text("Run the contrast check")])), id: .int(5)),
            try CodexAppServer.answer(requests[0].id, command: .accept),
            try CodexAppServer.answer(requests[1].id, command: .decline),
            try CodexAppServer.answer(requests[2].id, elicitation: .decline),
        ]
        check(written.map(value) == session.app.map(value), "Codex: one command is accepted, one declined, and the server's page to sign in on declined")
        check(try value(CodexAppServer.refuse(.int(4), message: "No.")) == value(#"{"id":4,"error":{"code":-32601,"message":"No."}}"#)
              && value(CodexAppServer.answer(.int(5), elicitation: .accept, remember: .always))
                == value(#"{"id":5,"result":{"action":"accept","content":{},"_meta":{"persist":"always"}}}"#),
              "Codex: a request the app does not know is refused as JSON-RPC does it, and a tool is allowed for good with the elicitation's own word")

        let notes = session.notifications
        let resolved = notes.compactMap { note -> CodexAppServer.RequestID? in
            if case .serverRequestResolved(let event) = note { return event.requestId }
            return nil
        }
        let waiting = notes.contains { note in
            if case .threadStatusChanged(let change) = note { return change.status.activeFlags == ["waitingOnApproval"] }
            return false
        }
        check(resolved == [.int(0), .int(1)] && waiting && unknown(notes).isEmpty,
              "Codex: the thread says it waits for an approval, and each answered request is resolved")
        let commands = notes.compactMap { note -> CodexAppServer.CommandExecution? in
            if case .itemCompleted(let event) = note, case .commandExecution(let command) = event.item { return command }
            return nil
        }
        let output = notes.compactMap { note -> String? in
            if case .commandOutputDelta(let delta) = note, delta.itemId == "call_1" { return delta.delta }
            return nil
        }.joined()
        check(commands.map(\.status) == [.completed, .declined] && commands[0].exitCode == 1 && commands[0].durationMs == 412
              && commands[0].aggregatedOutput == output && commands[0].commandActions?.array?.first?["type"]?.string == "unknown",
              "Codex: the command that ran completes with its output and exit code, and the one turned down ends declined")
    }

    // MARK: A file change

    static func chatCodexFileChange() throws {
        let session = try CodexSession("file-change.jsonl")
        let thread = "019b3c2e-8f41-7a52-9d0e-3c5a1f2b7e10"
        guard let request = session.requests.first, case .fileChangeApproval(let approval) = request.request else {
            return check(false, "Codex: the server asks whether the file may change")
        }
        let written = [
            try CodexAppServer.line(.turnStart(.init(threadId: thread, input: [.text("Use grey-600 for it")], effort: "high", summary: "concise")),
                                    id: .int(6)),
            try CodexAppServer.answer(request.id, fileChange: .acceptForSession),
        ]
        check(written.map(value) == session.app.map(value) && approval.itemId == "call_4" && approval.grantRoot == nil,
              "Codex: a turn with another reasoning effort, and a file change accepted for the session")
        let notes = session.notifications
        check(unknown(notes).isEmpty, "Codex: every notification of a file change reads as its own")
        let changes = notes.compactMap { note -> CodexAppServer.FileChange? in
            if case .itemStarted(let event) = note, case .fileChange(let change) = event.item { return change }
            if case .itemCompleted(let event) = note, case .fileChange(let change) = event.item { return change }
            return nil
        }
        let patched = notes.compactMap { note -> [CodexAppServer.FileUpdate]? in
            if case .fileChangePatchUpdated(let event) = note { return event.changes }
            return nil
        }
        let diffs = notes.compactMap { note -> String? in
            if case .turnDiffUpdated(let event) = note { return event.diff }
            return nil
        }
        let plans = notes.compactMap { note -> [CodexAppServer.PlanUpdated.Step]? in
            if case .turnPlanUpdated(let event) = note { return event.plan }
            return nil
        }
        guard changes.count == 2, let file = changes[0].changes.first, diffs.count == 1, plans.count == 1 else {
            return check(false, "Codex: the file change starts and completes, with one diff of the turn and one plan")
        }
        check(changes.map(\.id) == ["call_4", "call_4"] && changes.map(\.status) == [.inProgress, .completed]
              && file.path == "/Users/person/project/tokens/color.json" && file.kind.type == "update" && file.kind.movePath == nil
              && file.diff.contains("+  \"secondary\": \"grey-600\",") && patched == [changes[0].changes],
              "Codex: a file change has each file's path, kind and diff, and its patch as it is now")
        check(diffs[0].hasPrefix("diff --git a/tokens/color.json b/tokens/color.json\n") && diffs[0].hasSuffix(file.diff),
              "Codex: the turn's diff is every change of the turn as one unified diff")
        check(plans[0].map(\.step) == ["Change the token", "Run the check again"] && plans[0].map(\.status) == ["inProgress", "pending"],
              "Codex: the turn's plan has its steps and how far each is")
        let moved = try JSONDecoder().decode(CodexAppServer.FileUpdate.self,
                                             from: Data(#"{"path":"a.txt","kind":{"type":"update","move_path":"b.txt"},"diff":""}"#.utf8))
        check(moved.kind.movePath == "b.txt", "Codex: a file that moves has where to, in the member the protocol spells with an underscore")
    }

    // MARK: An interrupt

    static func chatCodexInterrupt() throws {
        let session = try CodexSession("interrupt.jsonl")
        let thread = "019b3c2e-8f41-7a52-9d0e-3c5a1f2b7e10", turn = "019b3c2e-9000-7000-8000-000000000004"
        let written = [
            try CodexAppServer.line(.turnStart(.init(threadId: thread, input: [.text("Start the dev server")])), id: .int(7)),
            try CodexAppServer.line(.turnInterrupt(.init(threadId: thread, turnId: turn)), id: .int(8)),
            try CodexAppServer.line(.call("thread/backgroundTerminals/list", .object(["threadId": .string(thread)])), id: .int(9)),
        ]
        check(written.map(value) == session.app.map(value), "Codex: turn/interrupt names the thread and the turn")
        var correlator = CodexAppServer.Correlator()
        let (id, _) = try correlator.send(.turnInterrupt(.init(threadId: thread, turnId: turn)))
        let empty = session.incoming.first { if case .response(.int(8), _) = $0 { return true } else { return false } }
        if case .response(_, let result)? = empty, case .turnInterrupt? = correlator.settle(.response(id, result))?.reply {
            check(result == .object([:]), "Codex: turn/interrupt's response is empty")
        } else {
            check(false, "Codex: turn/interrupt's response settles it")
        }
        let notes = session.notifications
        let errors = notes.compactMap { note -> CodexAppServer.ErrorEvent? in
            if case .error(let event) = note { return event }
            return nil
        }
        check(errors.count == 1 && errors[0].willRetry && errors[0].error.kind == "responseStreamDisconnected"
              && errors[0].error.codexErrorInfo?["responseStreamDisconnected"]?["httpStatusCode"]?.int == 502,
              "Codex: an error the server tries again after says so, with what kind of error it was")
        let ended = notes.compactMap { note -> CodexAppServer.Turn? in
            if case .turnCompleted(let event) = note { return event.turn }
            return nil
        }
        check(ended.map(\.status) == [.interrupted] && ended[0].id == turn && unknown(notes).isEmpty,
              "Codex: a stopped turn ends with turn/completed and the status interrupted")
    }

    // MARK: Resume

    static func chatCodexResume() throws {
        let session = try CodexSession("resume.jsonl")
        let thread = "019b3c2e-8f41-7a52-9d0e-3c5a1f2b7e10"
        var correlator = CodexAppServer.Correlator()
        let written = [
            try correlator.send(.initialize(.init(clientInfo: .init(name: "shellstar", title: "Shellstar", version: "1.0"),
                                                  capabilities: .init(experimentalApi: true)))).line,
            try CodexAppServer.line(.initialized),
            try correlator.send(.threadResume(.init(threadId: thread))).line,
            try correlator.send(.threadResume(.init(threadId: "019a1111-2222-7333-8444-555566667777"))).line,
            try correlator.send(.threadResume(.init(threadId: thread, modelProvider: "openai"))).line,
            try correlator.send(.turnStart(.init(threadId: thread, input: [.text("And on light?")]))).line,
        ]
        check(written.map(value) == session.app.map(value), "Codex: a thread is resumed by its id alone, which keeps its saved model and provider")
        let settled = session.incoming.compactMap { correlator.settle($0) }
        guard settled.count == 5, case .initialize = settled[0].reply, case .threadResume(let resumed) = settled[1].reply,
              case .failed(let gone) = settled[2].reply, case .failed(let changed) = settled[3].reply else {
            return check(false, "Codex: the resumed thread reads, and the two resumes that fail read as errors")
        }
        let turns = resumed.thread.turns ?? []
        let items = turns.first?.items ?? []
        guard case .userMessage(let asked)? = items.first, case .agentMessage(let answer)? = items.last else {
            return check(false, "Codex: the resumed thread's turn has its message and its answer")
        }
        check(resumed.thread.id == thread && resumed.modelProvider == "shellstar" && turns.count == 1 && turns[0].status == .completed
              && items.count == 2 && asked.text == "Why does the contrast check fail?" && answer.text.hasPrefix("The secondary button"),
              "Codex: thread/resume gives the thread with its turns and their items")
        check(gone.code == CodexAppServer.RPCError.invalidRequest && gone.providerError?.type == .notConfigured
              && gone.providerError?.modelProvider == "omlx" && gone.message.contains("no longer configured"),
              "Codex: a thread whose provider is not set up fails with the provider's id in the error's data")
        check(changed.code == CodexAppServer.RPCError.invalidRequest && changed.providerError == nil
              && changed.message.contains("Cannot change this thread's model provider"),
              "Codex: a resume that names another provider fails, and its error has no provider data")
        let usage = session.notifications.compactMap { note -> CodexAppServer.TokenUsage? in
            if case .tokenUsageUpdated(let event) = note { return event.tokenUsage }
            return nil
        }
        check(settled.map(\.kind) == [.initialize, .threadResume, .threadResume, .threadResume, .turnStart] && correlator.pending.isEmpty
              && usage.first?.total.totalTokens == 37756 && usage.first?.last.totalTokens == 19110,
              "Codex: a turn goes on after a resume, and the thread's tokens add up over both turns")
        let mismatch = CodexAppServer.read(#"{"id":7,"error":{"code":-32600,"message":"This chat uses openai","data":{"type":"modelProviderMismatch","modelProvider":"openai","currentModelProvider":"shellstar"}}}"#)
        if case .failure(.int(7), let error) = mismatch {
            check(error.providerError == CodexAppServer.ProviderError(type: .mismatch, modelProvider: "openai", currentModelProvider: "shellstar"),
                  "Codex: a thread of another provider says which, and which Codex uses now")
        } else {
            check(false, "Codex: an error with a provider's data reads")
        }
    }

    // MARK: What the app does not know

    static func chatCodexUnknown() throws {
        func isUnreadable(_ line: String) -> Bool {
            if case .unreadable(let text) = CodexAppServer.read(line) { return text == line }
            return false
        }
        check(isUnreadable("not json") && isUnreadable("[1,2]") && isUnreadable("{}") && isUnreadable(#"{"error":{"code":1,"message":"x"}}"#),
              "Codex: a line that is no message of the protocol is kept as text for the log")
        if case .notification(.unknown(let method, let params)) = CodexAppServer.read(#"{"method":"turn/completed","params":{"threadId":5}}"#) {
            check(method == "turn/completed" && params["threadId"]?.int == 5, "Codex: a known method whose params do not read is unknown, with its params")
        } else {
            check(false, "Codex: a known method whose params do not read is unknown")
        }
        let later = #"{"method":"item/started","params":{"threadId":"t","turnId":"u","startedAtMs":1,"item":{"type":"collabAgentToolCall","id":"x","tool":"spawnAgent"}}}"#
        let broken = #"{"method":"item/completed","params":{"threadId":"t","turnId":"u","completedAtMs":1,"item":{"type":"commandExecution","id":"c"}}}"#
        if case .notification(.itemStarted(let event)) = CodexAppServer.read(later), case .unknown(let type, let raw) = event.item,
           case .notification(.itemCompleted(let other)) = CodexAppServer.read(broken), case .unknown(let otherType, _) = other.item {
            check(type == "collabAgentToolCall" && raw["tool"]?.string == "spawnAgent" && event.item.id == "x"
                  && otherType == "commandExecution" && other.item.id == "c",
                  "Codex: an item of a type the app does not know, or whose members do not read, is unknown and keeps its id")
        } else {
            check(false, "Codex: an unknown item does not stop its notification from reading")
        }
        let newer = #"{"method":"item/agentMessage/delta","params":{"threadId":"t","turnId":"u","itemId":"i","delta":"Hi","futureField":{"a":[1]}},"emittedAtMs":3}"#
        if case .notification(.agentMessageDelta(let delta)) = CodexAppServer.read(newer) {
            check(delta.delta == "Hi", "Codex: members the app does not know are passed over")
        } else {
            check(false, "Codex: members the app does not know do not stop a notification from reading")
        }
        let asked = #"{"id":"req-1","method":"item/fileChange/requestApproval","params":{"threadId":"t","turnId":"u","itemId":"i","startedAtMs":1}}"#
        if case .request(let id, .fileChangeApproval(let approval)) = CodexAppServer.read(asked) {
            check(try id == .string("req-1") && approval.reason == nil
                  && value(CodexAppServer.answer(id, fileChange: .accept)) == value(#"{"id":"req-1","result":{"decision":"accept"}}"#),
                  "Codex: a request under an id of text is answered under the same text")
        } else {
            check(false, "Codex: a request under an id of text reads")
        }

        var correlator = CodexAppServer.Correlator()
        let one = try correlator.send(.modelList(.init())).id, two = try correlator.send(.turnStart(.init(threadId: "t", input: [.text("x")]))).id
        check(correlator.settle(.response(.int(99), .null)) == nil && correlator.settle(.response(.string("1"), .null)) == nil
              && correlator.pending.map(\.id) == [one, two],
              "Codex: a response to an id the app did not send settles nothing")
        if case .unknown(let raw)? = correlator.settle(CodexAppServer.read(#"{"id":2,"result":{"nope":1}}"#))?.reply {
            check(raw["nope"]?.int == 1 && correlator.settle(.response(two, .null)) == nil,
                  "Codex: a result that does not read as its request's response is kept, and the request settles once")
        } else {
            check(false, "Codex: a result that does not read is unknown")
        }
        check(try correlator.abandon() == [.init(id: one, kind: .modelList)] && correlator.pending.isEmpty
              && correlator.settle(.response(one, .object([:]))) == nil && correlator.send(.modelList(.init())).id == .int(3),
              "Codex: requests given up when the server stops get no response after, and their ids are not used again")
        if case .response(.int(5), .null) = CodexAppServer.read(#"{"id":5,"result":null}"#),
           case .failure(.int(6), let error) = CodexAppServer.read(#"{"id":6,"error":{"message":"x"}}"#) {
            check(error.code == 0 && error.message == "x" && error.data == nil && error.providerError == nil,
                  "Codex: a null result, and an error without its code, still read")
        } else {
            check(false, "Codex: a null result and an error without its code read")
        }

        let big = #"{"a":9007199254740993,"b":0.5,"c":[true,null,"Črna"],"d":{}}"#
        let json = try JSONDecoder().decode(CodexAppServer.JSON.self, from: Data(big.utf8))
        check(try json["a"] == .int(9007199254740993) && json["b"] == .double(0.5) && json["c"] == .array([.bool(true), .null, .string("Črna")])
              && json["d"] == .object([:]) && CodexAppServer.JSON(json) == json,
              "Codex: a JSON value keeps large whole numbers exact, and reads back as it was written")
        check(try CodexAppServer.read(#"{"id":3,"method":"item/permissions/requestApproval","params":{}}"#).isUnknownRequest
              && value(CodexAppServer.refuse(.int(3), message: "No."))
              == value(#"{"id":3,"error":{"code":-32601,"message":"No."}}"#),
              "Codex: a request the app does not know is turned down as a method it does not have")
    }
}

private extension CodexAppServer.Incoming {
    var isUnknownRequest: Bool {
        if case .request(_, .unknown) = self { return true }
        return false
    }
}

