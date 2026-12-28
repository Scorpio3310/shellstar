import Foundation

// What `codex app-server` sends to the app without being asked: its notifications, and its requests for approvals.
// A thread is a conversation, a turn is one message of the person's and the work it starts, and an item is a step of a
// turn. `item/started` opens an item, deltas add to it, and `item/completed` gives it whole: the completed item is the
// one to keep. Member names are the protocol's own, from its JSON schema at `CodexAppServer.protocolTag`. Members the
// app does not show are left out and passed over when they come.

extension CodexAppServer {
    /// A notification, read by its method. A method the app does not know, or params that do not read as their
    /// method's, give `unknown` with the params as they came.
    enum ServerNotification: Sendable {
        /// `thread/started`: a thread was started or forked.
        case threadStarted(ThreadStarted)
        /// `thread/status/changed`: the thread became idle or active, or waits for an approval.
        case threadStatusChanged(ThreadStatusChanged)
        /// `turn/started`.
        case turnStarted(TurnEvent)
        /// `turn/completed`: the turn ended, completed, interrupted or failed.
        case turnCompleted(TurnEvent)
        /// `item/started`.
        case itemStarted(ItemEvent)
        /// `item/completed`: the item whole, which replaces what its deltas added up to.
        case itemCompleted(ItemEvent)
        /// `item/agentMessage/delta`: more of the answer's text.
        case agentMessageDelta(Delta)
        /// `item/reasoning/summaryTextDelta`: more of a summary of the model's reasoning.
        case reasoningSummaryTextDelta(ReasoningDelta)
        /// `item/reasoning/summaryPartAdded`: a new part of the summary begins.
        case reasoningSummaryPartAdded(ReasoningPart)
        /// `item/reasoning/textDelta`: more of the model's reasoning itself, where the model gives it.
        case reasoningTextDelta(ReasoningDelta)
        /// `item/commandExecution/outputDelta`: more of what a command prints.
        case commandOutputDelta(Delta)
        /// `item/plan/delta`: more of a plan's text.
        case planDelta(Delta)
        /// `item/fileChange/patchUpdated`: the changes of a file change item, as they are now.
        case fileChangePatchUpdated(PatchUpdated)
        /// `item/mcpToolCall/progress`: what an MCP tool says while it runs.
        case mcpToolCallProgress(ToolProgress)
        /// `turn/plan/updated`: the steps of the turn's plan.
        case turnPlanUpdated(PlanUpdated)
        /// `turn/diff/updated`: every change of the turn so far as one unified diff.
        case turnDiffUpdated(DiffUpdated)
        /// `thread/tokenUsage/updated`.
        case tokenUsageUpdated(TokenUsageUpdated)
        /// `serverRequest/resolved`: a request of the server's was answered, or no longer waits.
        case serverRequestResolved(RequestResolved)
        /// `error`: a turn hit an error. With `willRetry` the server tries again on its own.
        case error(ErrorEvent)
        /// `warning`.
        case warning(Warning)
        case unknown(method: String, params: JSON)

        init(method: String, params: JSON) {
            func read<T: Decodable>(_ make: (T) -> ServerNotification) -> ServerNotification {
                (try? params.decode(T.self)).map(make) ?? .unknown(method: method, params: params)
            }
            switch method {
            case "thread/started": self = read(ServerNotification.threadStarted)
            case "thread/status/changed": self = read(ServerNotification.threadStatusChanged)
            case "turn/started": self = read(ServerNotification.turnStarted)
            case "turn/completed": self = read(ServerNotification.turnCompleted)
            case "item/started": self = read(ServerNotification.itemStarted)
            case "item/completed": self = read(ServerNotification.itemCompleted)
            case "item/agentMessage/delta": self = read(ServerNotification.agentMessageDelta)
            case "item/reasoning/summaryTextDelta": self = read(ServerNotification.reasoningSummaryTextDelta)
            case "item/reasoning/summaryPartAdded": self = read(ServerNotification.reasoningSummaryPartAdded)
            case "item/reasoning/textDelta": self = read(ServerNotification.reasoningTextDelta)
            case "item/commandExecution/outputDelta": self = read(ServerNotification.commandOutputDelta)
            case "item/plan/delta": self = read(ServerNotification.planDelta)
            case "item/fileChange/patchUpdated": self = read(ServerNotification.fileChangePatchUpdated)
            case "item/mcpToolCall/progress": self = read(ServerNotification.mcpToolCallProgress)
            case "turn/plan/updated": self = read(ServerNotification.turnPlanUpdated)
            case "turn/diff/updated": self = read(ServerNotification.turnDiffUpdated)
            case "thread/tokenUsage/updated": self = read(ServerNotification.tokenUsageUpdated)
            case "serverRequest/resolved": self = read(ServerNotification.serverRequestResolved)
            case "error": self = read(ServerNotification.error)
            case "warning": self = read(ServerNotification.warning)
            default: self = .unknown(method: method, params: params)
            }
        }
    }

    /// A request of the server's: it waits for the app's answer before the turn goes on. A method the app does not
    /// know gives `unknown`, which `refuse` answers.
    enum ServerRequest: Sendable {
        /// `item/commandExecution/requestApproval`, answered with `answer(_:command:)`.
        case commandApproval(CommandApproval)
        /// `item/fileChange/requestApproval`, answered with `answer(_:fileChange:)`.
        case fileChangeApproval(FileChangeApproval)
        /// `item/tool/requestUserInput`, the model's request_user_input, answered with `answer(_:userInput:)`.
        case userInput(UserInputRequest)
        /// `mcpServer/elicitation/request`, answered with `answer(_:elicitation:remember:)`: Codex asks whether an MCP
        /// tool may run, or an MCP server asks the person something of its own.
        case elicitation(Elicitation)
        case unknown(method: String, params: JSON)

        init(method: String, params: JSON) {
            func read<T: Decodable>(_ make: (T) -> ServerRequest) -> ServerRequest {
                (try? params.decode(T.self)).map(make) ?? .unknown(method: method, params: params)
            }
            switch method {
            case "item/commandExecution/requestApproval": self = read(ServerRequest.commandApproval)
            case "item/fileChange/requestApproval": self = read(ServerRequest.fileChangeApproval)
            case "item/tool/requestUserInput": self = read(ServerRequest.userInput)
            case "mcpServer/elicitation/request": self = read(ServerRequest.elicitation)
            default: self = .unknown(method: method, params: params)
            }
        }
    }

    // MARK: Threads and turns

    struct Thread: Decodable, Equatable, Sendable {
        /// What `thread/resume` and the terminal's `codex resume <id>` take.
        var id: String
        var sessionId: String?
        /// Usually the person's first message.
        var preview: String?
        var name: String?
        var model: String?
        /// The id of the provider the thread was started with, which Codex keeps with it.
        var modelProvider: String?
        var cwd: String?
        /// The thread's file in Codex's sessions folder. The protocol marks it unstable.
        var path: String?
        var cliVersion: String?
        /// Where the thread was started: `cli`, `vscode`, `exec`, `appServer` or an object for a subagent.
        var source: JSON?
        var status: ThreadStatus?
        var ephemeral: Bool?
        /// Seconds since 1970.
        var createdAt: Int?
        var updatedAt: Int?
        /// The thread's turns, in the responses to `thread/resume` alone. Empty or missing elsewhere.
        var turns: [Turn]?
    }

    struct ThreadStatus: Decodable, Equatable, Sendable {
        /// `notLoaded`, `idle`, `systemError` or `active`.
        var type: String
        /// For `active`: `waitingOnApproval`, `waitingOnUserInput`.
        var activeFlags: [String]?
    }

    struct Turn: Decodable, Equatable, Sendable {
        struct Status: RawRepresentable, Codable, Hashable, Sendable {
            var rawValue: String
            init(rawValue: String) { self.rawValue = rawValue }
            static let inProgress = Self(rawValue: "inProgress")
            static let completed = Self(rawValue: "completed")
            static let interrupted = Self(rawValue: "interrupted")
            static let failed = Self(rawValue: "failed")
        }
        var id: String
        var status: Status
        /// The turn's items where a response or notification carries them. A turn's notifications send them one by one.
        var items: [ThreadItem]?
        /// Why the turn failed or was stopped.
        var error: TurnError?
        /// Seconds since 1970.
        var startedAt: Int?
        var completedAt: Int?
        var durationMs: Int?
        /// The turn of the person's message that this one works for: its own id, or for a subagent's the main thread's.
        var rootTurnId: String?
    }

    struct TurnError: Decodable, Equatable, Sendable {
        var message: String
        /// A word such as `contextWindowExceeded`, `serverOverloaded` or `unauthorized`, or an object with one member
        /// for connection errors, such as `{"responseStreamDisconnected": {"httpStatusCode": 502}}`.
        var codexErrorInfo: JSON?
        var additionalDetails: String?

        /// The word of `codexErrorInfo`, or the name of its one member.
        var kind: String? {
            if let word = codexErrorInfo?.string { return word }
            if case .object(let members)? = codexErrorInfo { return members.keys.sorted().first }
            return nil
        }
    }

    // MARK: Items

    /// A step of a turn. A type the app does not know, or one whose members do not read, gives `unknown`.
    enum ThreadItem: Decodable, Equatable, Sendable {
        case userMessage(UserMessage)
        case agentMessage(AgentMessage)
        case reasoning(Reasoning)
        case plan(Plan)
        case commandExecution(CommandExecution)
        case fileChange(FileChange)
        case mcpToolCall(McpToolCall)
        case webSearch(WebSearch)
        /// Codex made the conversation shorter to fit the model's context window.
        case contextCompaction(id: String)
        case unknown(type: String, raw: JSON)

        private struct Compaction: Decodable { var id: String }

        init(from decoder: any Decoder) throws {
            let raw = try JSON(from: decoder)
            let type = raw["type"]?.string ?? ""
            func read<T: Decodable>(_ make: (T) -> ThreadItem) -> ThreadItem {
                (try? raw.decode(T.self)).map(make) ?? .unknown(type: type, raw: raw)
            }
            switch type {
            case "userMessage": self = read(ThreadItem.userMessage)
            case "agentMessage": self = read(ThreadItem.agentMessage)
            case "reasoning": self = read(ThreadItem.reasoning)
            case "plan": self = read(ThreadItem.plan)
            case "commandExecution": self = read(ThreadItem.commandExecution)
            case "fileChange": self = read(ThreadItem.fileChange)
            case "mcpToolCall": self = read(ThreadItem.mcpToolCall)
            case "webSearch": self = read(ThreadItem.webSearch)
            case "contextCompaction": self = read { (item: Compaction) in .contextCompaction(id: item.id) }
            default: self = .unknown(type: type, raw: raw)
            }
        }

        /// The item's id, which its deltas and approval requests name as `itemId`.
        var id: String? {
            switch self {
            case .userMessage(let item): item.id
            case .agentMessage(let item): item.id
            case .reasoning(let item): item.id
            case .plan(let item): item.id
            case .commandExecution(let item): item.id
            case .fileChange(let item): item.id
            case .mcpToolCall(let item): item.id
            case .webSearch(let item): item.id
            case .contextCompaction(let id): id
            case .unknown(_, let raw): raw["id"]?.string
            }
        }
    }

    /// The status of a command, a file change or a tool call. `declined` is for an approval the person turned down.
    struct ItemStatus: RawRepresentable, Codable, Hashable, Sendable {
        var rawValue: String
        init(rawValue: String) { self.rawValue = rawValue }
        static let inProgress = Self(rawValue: "inProgress")
        static let completed = Self(rawValue: "completed")
        static let failed = Self(rawValue: "failed")
        static let declined = Self(rawValue: "declined")
    }

    struct UserMessage: Decodable, Equatable, Sendable {
        var id: String
        var content: [UserInput]
        /// The app's `clientUserMessageId` of the turn it started.
        var clientId: String?

        /// The message's text parts, one after the other.
        var text: String { content.compactMap(\.text).joined(separator: "\n") }
    }

    struct AgentMessage: Decodable, Equatable, Sendable {
        var id: String
        var text: String
        /// `commentary` for words between steps, `final_answer` for the answer. Missing from models that do not say.
        var phase: String?
    }

    struct Reasoning: Decodable, Equatable, Sendable {
        var id: String
        /// The summary, in its parts.
        var summary: [String]?
        /// The reasoning itself, where the model gives it.
        var content: [String]?
    }

    struct Plan: Decodable, Equatable, Sendable {
        var id: String
        var text: String
    }

    struct CommandExecution: Decodable, Equatable, Sendable {
        var id: String
        var command: String
        var cwd: String?
        var status: ItemStatus
        /// What Codex read the command as, for a short title: a list of `{"type": "read" | "listFiles" | "search" |
        /// "unknown", "command": …}`.
        var commandActions: JSON?
        /// Everything the command printed, in the completed item.
        var aggregatedOutput: String?
        var exitCode: Int?
        var durationMs: Int?
    }

    struct FileChange: Decodable, Equatable, Sendable {
        var id: String
        var changes: [FileUpdate]
        var status: ItemStatus
    }

    /// One file of a file change.
    struct FileUpdate: Decodable, Equatable, Sendable {
        struct Kind: Decodable, Equatable, Sendable {
            /// `add`, `delete` or `update`.
            var type: String
            /// For an `update` that also moves the file: where to. The protocol spells this member with an underscore.
            var movePath: String?
            enum CodingKeys: String, CodingKey { case type, movePath = "move_path" }
        }
        var path: String
        var kind: Kind
        /// The change as a unified diff.
        var diff: String
    }

    struct McpToolCall: Decodable, Equatable, Sendable {
        struct Failure: Decodable, Equatable, Sendable { var message: String }
        var id: String
        var server: String
        var tool: String
        var status: ItemStatus
        var arguments: JSON?
        /// The MCP result: `content`, `structuredContent`.
        var result: JSON?
        var error: Failure?
        var durationMs: Int?
    }

    struct WebSearch: Decodable, Equatable, Sendable {
        var id: String
        var query: String
    }

    // MARK: Params of the notifications

    struct ThreadStarted: Decodable, Equatable, Sendable {
        var thread: Thread
    }

    struct ThreadStatusChanged: Decodable, Equatable, Sendable {
        var threadId: String
        var status: ThreadStatus
    }

    struct TurnEvent: Decodable, Equatable, Sendable {
        var threadId: String
        var turn: Turn
    }

    struct ItemEvent: Decodable, Equatable, Sendable {
        var threadId: String
        var turnId: String
        var item: ThreadItem
        /// Milliseconds since 1970, with `item/started`. A command has begun up to 0.12 seconds before that (0.179.0), and the event may come
        /// long after it on a busy Mac.
        var startedAtMs: Int?
    }

    /// More text for an item that is open.
    struct Delta: Decodable, Equatable, Sendable {
        var threadId: String
        var turnId: String
        var itemId: String
        var delta: String
    }

    struct ReasoningDelta: Decodable, Equatable, Sendable {
        var threadId: String
        var turnId: String
        var itemId: String
        var delta: String
        /// Which part of the summary it adds to, for a summary.
        var summaryIndex: Int?
        /// Which part of the reasoning it adds to, for the reasoning itself.
        var contentIndex: Int?
    }

    struct ReasoningPart: Decodable, Equatable, Sendable {
        var threadId: String
        var turnId: String
        var itemId: String
        var summaryIndex: Int
    }

    struct PatchUpdated: Decodable, Equatable, Sendable {
        var threadId: String
        var turnId: String
        var itemId: String
        var changes: [FileUpdate]
    }

    struct ToolProgress: Decodable, Equatable, Sendable {
        var threadId: String
        var turnId: String
        var itemId: String
        var message: String
    }

    struct PlanUpdated: Decodable, Equatable, Sendable {
        struct Step: Decodable, Equatable, Sendable {
            var step: String
            /// `pending`, `inProgress` or `completed`.
            var status: String
        }
        var threadId: String
        var turnId: String
        var explanation: String?
        var plan: [Step]
    }

    struct DiffUpdated: Decodable, Equatable, Sendable {
        var threadId: String
        var turnId: String
        /// Every file the turn changed so far, as one unified diff.
        var diff: String
    }

    struct TokenUsageUpdated: Decodable, Equatable, Sendable {
        var threadId: String
        var turnId: String
        var tokenUsage: TokenUsage
    }

    struct TokenUsage: Decodable, Equatable, Sendable {
        struct Counts: Decodable, Equatable, Sendable {
            var inputTokens = 0
            var cachedInputTokens = 0
            var cacheWriteInputTokens = 0
            var outputTokens = 0
            var reasoningOutputTokens = 0
            var totalTokens = 0

            init() {}
            init(from decoder: any Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                func count(_ key: CodingKeys) -> Int { ((try? values.decodeIfPresent(Int.self, forKey: key)) ?? 0).asTokens }
                inputTokens = count(.inputTokens)
                cachedInputTokens = count(.cachedInputTokens)
                cacheWriteInputTokens = count(.cacheWriteInputTokens)
                outputTokens = count(.outputTokens)
                reasoningOutputTokens = count(.reasoningOutputTokens)
                totalTokens = count(.totalTokens)
            }
            private enum CodingKeys: String, CodingKey {
                case inputTokens, cachedInputTokens, cacheWriteInputTokens, outputTokens, reasoningOutputTokens, totalTokens
            }
        }
        /// The newest request to the model.
        var last: Counts
        /// The whole thread so far.
        var total: Counts
        /// The model's context window, as Codex knows it: from `model_context_window` where that is set.
        var modelContextWindow: Int?
    }

    struct RequestResolved: Decodable, Equatable, Sendable {
        var threadId: String
        var requestId: RequestID
    }

    struct ErrorEvent: Decodable, Equatable, Sendable {
        var threadId: String
        var turnId: String
        var error: TurnError
        var willRetry: Bool
    }

    struct Warning: Decodable, Equatable, Sendable {
        var message: String
        var threadId: String?
    }

    // MARK: Params of the server's requests

    /// Whether a command may run. The command's item has started already and ends `declined` when it may not.
    struct CommandApproval: Decodable, Equatable, Sendable {
        struct Network: Decodable, Equatable, Sendable {
            var host: String
            var `protocol`: String
        }
        var threadId: String
        var turnId: String
        var itemId: String
        /// Nil for a command's first approval. A retry outside the sandbox keeps the item and has an id of its own.
        var approvalId: String?
        var command: String?
        var cwd: String?
        /// Why the model asks, such as for access to the network.
        var reason: String?
        /// `command`, `writeStdin` for input to a command that runs, or `humanCommand`, which takes only `accept`,
        /// `decline` and `cancel`. Missing from older servers, where it is `command`.
        var kind: String?
        var commandActions: JSON?
        /// The words of a rule that would let commands like it run without asking, for
        /// `CommandDecision.acceptWithExecpolicyAmendment`.
        var proposedExecpolicyAmendment: [String]?
        /// The host the command would reach, for an approval of network access.
        var networkApprovalContext: Network?
        /// Milliseconds since 1970.
        var startedAtMs: Int?
    }

    /// Whether files may change. The changes are in the item of the same id, which `item/started` gave.
    struct FileChangeApproval: Decodable, Equatable, Sendable {
        var threadId: String
        var turnId: String
        var itemId: String
        var reason: String?
        /// A folder the agent asks to write under for the rest of the session. The protocol marks it unstable.
        var grantRoot: String?
        var startedAtMs: Int?
    }

    /// Questions of the model's for the person, each with choices. The protocol marks them experimental. Codex 0.179.0
    /// sends them in Plan mode, which takes the experimental API, and in the default mode only with the feature
    /// `default_mode_request_user_input`, which is under development; otherwise the model is told the tool is not there.
    /// The call has no item of its own: the thread's status says `waitingOnUserInput` meanwhile.
    struct UserInputRequest: Decodable, Equatable, Sendable {
        struct Question: Decodable, Equatable, Sendable {
            struct Option: Decodable, Equatable, Sendable {
                var label: String
                var description: String?
            }
            /// The key of its answer.
            var id: String
            var header: String?
            var question: String
            /// Whether the person may answer in words of their own. Codex sets it for every question.
            var isOther: Bool?
            /// Whether the answer is a secret, not to be shown. Codex sets it for none.
            var isSecret: Bool?
            var options: [Option]?
        }
        var threadId: String
        var turnId: String
        /// The model's call.
        var itemId: String
        var questions: [Question]
        var isBlocking: Bool?
    }

    /// Codex 0.179.0 asks whether an MCP tool may run as an elicitation of the tool's server: a form without fields,
    /// with what it is about in `_meta` (`codex_approval_kind` is `mcp_tool_call`). It does not name the call's item,
    /// which has started by then. An MCP server's own elicitations, forms with fields and pages to open, have no such
    /// `_meta`.
    struct Elicitation: Decodable, Equatable, Sendable {
        var threadId: String
        var turnId: String?
        var serverName: String
        /// `form`, `openai/form` or `url`.
        var mode: String?
        var message: String?
        var meta: JSON?

        enum CodingKeys: String, CodingKey { case threadId, turnId, serverName, mode, message, meta = "_meta" }

        /// It asks whether a tool may run.
        var approvesTool: Bool { meta?["codex_approval_kind"]?.string == "mcp_tool_call" }
        var tool: String? { meta?["tool_name"]?.string }
        var arguments: JSON? { meta?["tool_params"] }
        /// How the answer may be remembered: `session`, `always`, both or neither.
        var persist: [String] { meta?["persist"]?.string.map { [$0] } ?? (meta?["persist"]?.array ?? []).compactMap(\.string) }
    }
}

// MARK: What the app does not know

extension CodexAppServer.ServerNotification {
    /// The protocol's other notifications at `CodexAppServer.protocolTag`: the app knows of them and shows nothing of them.
    static let passed: Set<String> = [
        "account/gatewayOAuth/changed", "account/login/completed", "account/rateLimits/updated", "account/updated", "app/list/updated",
        "autoApprovalReview/strictReviewRequired", "command/exec/outputDelta", "configWarning", "deprecationNotice",
        "externalAgentConfig/import/completed", "externalAgentConfig/import/progress", "fs/changed", "fuzzyFileSearch/sessionCompleted",
        "fuzzyFileSearch/sessionUpdated", "guardianWarning", "hook/completed", "hook/started", "item/autoApprovalReview/completed",
        "item/autoApprovalReview/started", "item/commandExecution/terminalInteraction", "item/fileChange/outputDelta",
        "mcpServer/event/stream/notification", "mcpServer/oauthLogin/completed", "mcpServer/startupStatus/updated", "model/rerouted",
        "model/safetyBuffering/updated", "model/verification", "modelProvider/authRecoveryCompleted", "modelProvider/authRecoveryStarted",
        "process/exited", "process/outputDelta", "project/changed", "rawResponse/completed", "rawResponseItem/completed",
        "remoteControl/status/changed", "skills/changed", "thread/archived", "thread/attachment/updated", "thread/closed", "thread/compacted",
        "thread/deleted", "thread/environment/connected", "thread/environment/disconnected", "thread/goal/cleared", "thread/goal/updated",
        "thread/name/updated", "thread/prediction/updated", "thread/project/updated", "thread/queue/changed", "thread/readState/changed",
        "thread/reverted", "thread/sample/textDelta", "thread/search/partial", "thread/section/changed", "thread/settings/updated",
        "thread/unarchived", "turn/moderationMetadata", "windows/worldWritableWarning", "windowsSandbox/setupCompleted",
    ]
    /// The items it has that the Chat view shows in its own way, or not at all.
    static let passedItems: Set<String> = [
        "collabAgentToolCall", "dynamicToolCall", "enteredReviewMode", "exitedReviewMode", "functionCallOutput", "hookPrompt", "imageGeneration",
        "imageView", "sleep", "subAgentActivity",
    ]

    /// The name of what the app does not know of it: its method, or the kind of its item.
    var unread: ChatUnread.Name? {
        switch self {
        case .unknown(let method, _): Self.passed.contains(method) ? nil : .init(.message, method)
        case .itemCompleted(let event):
            if case .unknown(let type, _) = event.item, !Self.passedItems.contains(type) { .init(.content, type) } else { nil }
        default: nil
        }
    }
}
