import Foundation

// The requests a chat sends to `codex app-server`, and their responses. The names of the members are the protocol's
// own, from its JSON schema at `CodexAppServer.protocolTag`. Members the app leaves nil are not sent, and the server
// then uses its own configuration, which for the Chat view comes from the `-c` words it was started with.

extension CodexAppServer {
    /// A request of the app's, with its params.
    enum ClientRequest: Sendable {
        /// The first request on a connection. The server takes no other until it has answered this one and the app has
        /// sent `ClientNotification.initialized`.
        case initialize(InitializeParams)
        /// A new conversation. The response has the thread, and `thread/started` follows.
        case threadStart(ThreadStartParams)
        /// An earlier conversation, read from Codex's own files by the thread's id, as `codex resume <id>` reads it in
        /// the terminal. The response has the thread with its turns.
        case threadResume(ThreadResumeParams)
        /// The person's message, which starts a turn. The response comes at once, with the turn in progress; the turn's
        /// work comes as notifications, up to `turn/completed`.
        case turnStart(TurnStartParams)
        /// Stops a turn that runs. The turn ends with `turn/completed` and the status `interrupted`.
        case turnInterrupt(TurnInterruptParams)
        /// More of the person's input for the turn that runs, which goes on with it. The response names the turn.
        case turnSteer(TurnSteerParams)
        /// The models the server can use, with the reasoning efforts of each.
        case modelList(ModelListParams)
        /// Takes the thread back to before a turn: it and every turn after it go from the thread's history, which the
        /// model reads from the next turn on. The files the turns changed stay as they are. `thread/reverted` follows.
        case threadRevert(ThreadRevertParams)
        /// Any other request, by its method, whose result the app reads as it comes: `skills/list`, `review/start`,
        /// `thread/compact/start`, `thread/name/set`, `mcpServerStatus/list`, `config/read`.
        case call(String, JSON)

        /// Which request it is: its method.
        enum Kind: String, Sendable {
            case initialize
            case threadStart = "thread/start"
            case threadResume = "thread/resume"
            case turnStart = "turn/start"
            case turnInterrupt = "turn/interrupt"
            case turnSteer = "turn/steer"
            case modelList = "model/list"
            case threadRevert = "thread/revert"
            /// A `call`, whose method is its own.
            case other
        }

        var kind: Kind {
            switch self {
            case .initialize: .initialize
            case .threadStart: .threadStart
            case .threadResume: .threadResume
            case .turnStart: .turnStart
            case .turnInterrupt: .turnInterrupt
            case .turnSteer: .turnSteer
            case .modelList: .modelList
            case .threadRevert: .threadRevert
            case .call: .other
            }
        }
        var method: String {
            if case .call(let method, _) = self { return method }
            return kind.rawValue
        }

        var params: any Encodable & Sendable {
            switch self {
            case .initialize(let params): params
            case .threadStart(let params): params
            case .threadResume(let params): params
            case .turnStart(let params): params
            case .turnInterrupt(let params): params
            case .turnSteer(let params): params
            case .modelList(let params): params
            case .threadRevert(let params): params
            case .call(_, let params): params
            }
        }
    }

    /// What the app tells the server without waiting for an answer.
    enum ClientNotification: String, Sendable {
        /// Sent once, after the response to `initialize`.
        case initialized
    }

    // MARK: Words of the server's configuration

    /// When Codex asks before it runs a command: `untrusted` for all but known safe ones, `on-request` when the model
    /// asks for it, `never`.
    struct ApprovalPolicy: RawRepresentable, Codable, Hashable, Sendable {
        var rawValue: String
        init(rawValue: String) { self.rawValue = rawValue }
        static let untrusted = Self(rawValue: "untrusted")
        static let onRequest = Self(rawValue: "on-request")
        static let never = Self(rawValue: "never")
    }

    /// What the commands Codex runs may touch.
    struct SandboxMode: RawRepresentable, Codable, Hashable, Sendable {
        var rawValue: String
        init(rawValue: String) { self.rawValue = rawValue }
        static let readOnly = Self(rawValue: "read-only")
        static let workspaceWrite = Self(rawValue: "workspace-write")
        static let dangerFullAccess = Self(rawValue: "danger-full-access")
    }

    /// What the commands of a turn may touch, as `turn/start` takes it: an object rather than the word of
    /// `SandboxMode` that a thread starts with. Its other members (`networkAccess`, `writableRoots` and the like) are
    /// left to the server's defaults.
    struct SandboxPolicy: Encodable, Equatable, Sendable {
        /// `readOnly`, `workspaceWrite`, `dangerFullAccess` or `externalSandbox`.
        var type: String
        init(type: String) { self.type = type }
        /// The program that started Codex holds its commands: the app's fence.
        static let external = Self(type: "externalSandbox")

        /// The policy of a sandbox mode.
        init(_ mode: SandboxMode) {
            switch mode {
            case .readOnly: type = "readOnly"
            case .dangerFullAccess: type = "dangerFullAccess"
            default: type = "workspaceWrite"
            }
        }
    }

    // MARK: Params

    struct InitializeParams: Encodable, Sendable {
        struct ClientInfo: Encodable, Sendable {
            /// The name the server records as the originator of the threads the app starts.
            var name: String
            var title: String?
            var version: String
        }
        struct Capabilities: Encodable, Sendable {
            /// Opts into the methods and members the protocol marks experimental. The Chat view uses two of them, which end a
            /// command that outlives a stopped turn (`thread/backgroundTerminals/list` and `/terminate`).
            var experimentalApi: Bool?
            /// Notifications the server is not to send on this connection, by their exact methods.
            var optOutNotificationMethods: [String]?
        }
        var clientInfo: ClientInfo
        var capabilities: Capabilities?
    }

    struct ThreadStartParams: Encodable, Sendable {
        var model: String?
        /// The id of a provider the server knows, from its configuration or its `-c` words. Codex keeps it with the
        /// thread, and a resumed thread needs a provider of the same id set up again.
        var modelProvider: String?
        var cwd: String?
        var approvalPolicy: ApprovalPolicy?
        var sandbox: SandboxMode?
        /// Configuration for this thread alone, as `-c` takes it: keys with dots, and their values.
        var config: [String: JSON]?
        var developerInstructions: String?
        /// A thread that Codex keeps in memory only and does not write to its files.
        var ephemeral: Bool?

        init(model: String? = nil, modelProvider: String? = nil, cwd: String? = nil, approvalPolicy: ApprovalPolicy? = nil,
             sandbox: SandboxMode? = nil, config: [String: JSON]? = nil, developerInstructions: String? = nil, ephemeral: Bool? = nil) {
            self.model = model
            self.modelProvider = modelProvider
            self.cwd = cwd
            self.approvalPolicy = approvalPolicy
            self.sandbox = sandbox
            self.config = config
            self.developerInstructions = developerInstructions
            self.ephemeral = ephemeral
        }
    }

    struct ThreadResumeParams: Encodable, Sendable {
        var threadId: String
        /// Nil keeps the model saved with the thread. Another gives a warning in the thread and a note to the model.
        var model: String?
        /// Nil keeps the provider saved with the thread, as Codex's terminal does unless its own `-c model_provider`
        /// word names one. The server refuses to change a thread's provider on resume, and refuses a saved provider
        /// that is not set up (`ProviderError.Kind.notConfigured`).
        var modelProvider: String?
        var cwd: String?
        var approvalPolicy: ApprovalPolicy?
        var sandbox: SandboxMode?
        var config: [String: JSON]?
        /// Leaves the thread's turns out of the response.
        var excludeTurns: Bool?

        init(threadId: String, model: String? = nil, modelProvider: String? = nil, cwd: String? = nil,
             approvalPolicy: ApprovalPolicy? = nil, sandbox: SandboxMode? = nil, config: [String: JSON]? = nil, excludeTurns: Bool? = nil) {
            self.threadId = threadId
            self.model = model
            self.modelProvider = modelProvider
            self.cwd = cwd
            self.approvalPolicy = approvalPolicy
            self.sandbox = sandbox
            self.config = config
            self.excludeTurns = excludeTurns
        }
    }

    struct TurnStartParams: Encodable, Sendable {
        var threadId: String
        var input: [UserInput]
        /// Another model for this turn and the turns after it.
        var model: String?
        /// Another reasoning effort for this turn and the turns after it. Codex 0.179.0 takes any word and sends it to the
        /// provider as the request's `reasoning.effort`; `model/list` gives the ones Codex's own models take.
        var effort: String?
        /// Codex's own effort again, for this turn and the turns after it. `effort` left out or null changes nothing: the
        /// one way back is the mode the thread is in already, with its settings, and `reasoning_effort` null among them.
        var collaborationMode: CollaborationMode?
        /// How the model's reasoning is summed up: `auto`, `concise`, `detailed` or `none`.
        var summary: String?
        var cwd: String?
        /// Another approval policy for this turn and the turns after it.
        var approvalPolicy: ApprovalPolicy?
        /// Another sandbox for this turn and the turns after it.
        var sandboxPolicy: SandboxPolicy?
        /// The app's own id for the message, which the user message item of the turn carries back as `clientId`.
        var clientUserMessageId: String?

        init(threadId: String, input: [UserInput], model: String? = nil, effort: String? = nil,
             collaborationMode: CollaborationMode? = nil, summary: String? = nil, cwd: String? = nil, approvalPolicy: ApprovalPolicy? = nil, sandboxPolicy: SandboxPolicy? = nil,
             clientUserMessageId: String? = nil) {
            self.threadId = threadId
            self.input = input
            self.model = model
            self.effort = effort
            self.collaborationMode = collaborationMode
            self.summary = summary
            self.cwd = cwd
            self.approvalPolicy = approvalPolicy
            self.sandboxPolicy = sandboxPolicy
            self.clientUserMessageId = clientUserMessageId
        }
    }

    /// Codex's default mode, with no effort of its own: the server's or the model's then holds.
    struct CollaborationMode: Encodable, Sendable {
        var model: String
        private enum Key: String, CodingKey { case mode, settings, model, reasoning_effort, developer_instructions }
        func encode(to encoder: Encoder) throws {
            var mode = encoder.container(keyedBy: Key.self)
            try mode.encode("default", forKey: .mode)
            var settings = mode.nestedContainer(keyedBy: Key.self, forKey: .settings)
            try settings.encode(model, forKey: .model)
            try settings.encodeNil(forKey: .reasoning_effort)
            // Null: the mode's own instructions, as the thread has them.
            try settings.encodeNil(forKey: .developer_instructions)
        }
    }

    struct TurnInterruptParams: Encodable, Sendable {
        var threadId: String
        var turnId: String
    }

    struct ThreadRevertParams: Encodable, Sendable {
        var threadId: String
        /// The first turn that goes.
        var beforeTurnId: String
    }

    struct ModelListParams: Encodable, Sendable {
        var cursor: String?
        var limit: Int?
        var includeHidden: Bool?
        /// Lists the models of this provider instead of the server's own.
        var modelProvider: String?

        init(cursor: String? = nil, limit: Int? = nil, includeHidden: Bool? = nil, modelProvider: String? = nil) {
            self.cursor = cursor
            self.limit = limit
            self.includeHidden = includeHidden
            self.modelProvider = modelProvider
        }
    }

    /// A part of the person's message: in a turn the app starts, and in the user message items it reads back.
    enum UserInput: Codable, Equatable, Sendable {
        case text(String)
        /// A picture in a file on this Mac.
        case localImage(path: String)
        /// A picture at an address.
        case image(url: String)
        /// A kind of part the app does not know, kept as it came.
        case other(JSON)

        private enum Keys: String, CodingKey { case type, text, path, url }
        init(from decoder: any Decoder) throws {
            let raw = try JSON(from: decoder)
            switch raw["type"]?.string {
            case "text": self = raw["text"]?.string.map(UserInput.text) ?? .other(raw)
            case "localImage": self = raw["path"]?.string.map { .localImage(path: $0) } ?? .other(raw)
            case "image": self = raw["url"]?.string.map { .image(url: $0) } ?? .other(raw)
            default: self = .other(raw)
            }
        }
        func encode(to encoder: any Encoder) throws {
            if case .other(let raw) = self { return try raw.encode(to: encoder) }
            var values = encoder.container(keyedBy: Keys.self)
            switch self {
            case .text(let text):
                try values.encode("text", forKey: .type)
                try values.encode(text, forKey: .text)
            case .localImage(let path):
                try values.encode("localImage", forKey: .type)
                try values.encode(path, forKey: .path)
            case .image(let url):
                try values.encode("image", forKey: .type)
                try values.encode(url, forKey: .url)
            case .other:
                break
            }
        }

        /// The text of a part that is text.
        var text: String? {
            if case .text(let text) = self { return text }
            return nil
        }
    }

    // MARK: Responses

    struct InitializeResponse: Decodable, Equatable, Sendable {
        /// Codex's name and version, and the system it runs on, as it sends them with its own requests.
        var userAgent: String?
        /// The folder the server keeps its files in, `CODEX_HOME`.
        var codexHome: String?
        var platformFamily: String?
        var platformOs: String?
    }

    /// The response to `thread/start` and to `thread/resume`: the thread, and the settings it runs with now.
    struct ThreadOpened: Decodable, Equatable, Sendable {
        var thread: Thread
        var model: String?
        var modelProvider: String?
        var cwd: String?
        var reasoningEffort: String?
        /// A word of `ApprovalPolicy`, or an object of finer rules.
        var approvalPolicy: JSON?
        /// An object such as `{"type": "workspaceWrite", …}`.
        var sandbox: JSON?
    }

    /// `expectedTurnId` must be the turn that runs: the server refuses the request otherwise (-32600), and when no turn
    /// runs, or the one that runs is a review or a compaction.
    struct TurnSteerParams: Encodable, Sendable {
        var threadId: String
        var expectedTurnId: String
        var input: [UserInput]
        /// The app's own id for the message, which the user message item carries back as `clientId`.
        var clientUserMessageId: String?
    }

    struct TurnStartResponse: Decodable, Equatable, Sendable {
        var turn: Turn
    }

    struct ModelListResponse: Decodable, Equatable, Sendable {
        var data: [Model]
        /// Where the next page starts. Nil on the last page.
        var nextCursor: String?
    }

    struct Model: Decodable, Equatable, Sendable {
        struct Effort: Decodable, Equatable, Sendable {
            var reasoningEffort: String
            var description: String?
        }
        /// What `-m` and `TurnStartParams.model` take.
        var id: String
        var model: String?
        var displayName: String?
        var description: String?
        var hidden: Bool?
        var isDefault: Bool?
        var defaultReasoningEffort: String?
        var supportedReasoningEfforts: [Effort]?
        /// `text`, `image` and others.
        var inputModalities: [String]?
    }
}
