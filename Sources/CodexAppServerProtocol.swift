import Foundation

// How the app talks to `codex app-server`, the person's own Codex run without its terminal for the Chat view. The
// server reads JSON-RPC messages on its stdin and writes them on its stdout, one message to a line. It leaves out the
// `"jsonrpc": "2.0"` member of JSON-RPC 2.0, and does not ask for it either. Everything here follows openai/codex at
// the tag in `CodexAppServer.protocolTag`: the protocol crate (codex-rs/app-server-protocol, its src/rpc.rs and the
// JSON schema it generates in schema/json) and the stdio transport (codex-rs/app-server-transport). This file and the
// two beside it turn lines into messages and messages into lines. They start no process and show nothing.

/// The protocol of `codex app-server` over stdio.
enum CodexAppServer {
    /// The release of Codex whose protocol these types follow.
    static let protocolTag = "rust-v0.179.0"
}

// MARK: Values

extension CodexAppServer {
    /// A JSON value as it came, for what the app passes on without reading it: a tool's arguments, a field of a newer
    /// server, the whole of a message it does not know.
    enum JSON: Codable, Equatable, Sendable {
        case null
        case bool(Bool)
        case int(Int64)
        case double(Double)
        case string(String)
        case array([JSON])
        case object([String: JSON])

        init(from decoder: any Decoder) throws {
            let value = try decoder.singleValueContainer()
            if value.decodeNil() { self = .null }
            else if let bool = try? value.decode(Bool.self) { self = .bool(bool) }
            else if let int = try? value.decode(Int64.self) { self = .int(int) }
            else if let double = try? value.decode(Double.self) { self = .double(double) }
            else if let string = try? value.decode(String.self) { self = .string(string) }
            else if let array = try? value.decode([JSON].self) { self = .array(array) }
            else { self = .object(try value.decode([String: JSON].self)) }
        }

        /// The value of something the app's own types describe.
        init(_ value: some Encodable) throws {
            self = try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(value))
        }

        func encode(to encoder: any Encoder) throws {
            var value = encoder.singleValueContainer()
            switch self {
            case .null: try value.encodeNil()
            case .bool(let bool): try value.encode(bool)
            case .int(let int): try value.encode(int)
            case .double(let double): try value.encode(double)
            case .string(let string): try value.encode(string)
            case .array(let array): try value.encode(array)
            case .object(let object): try value.encode(object)
            }
        }

        /// A member of an object. Nil for a value that is not an object, or has no such member.
        subscript(key: String) -> JSON? {
            switch self {
            case .object(let members): members[key]
            default: nil
            }
        }
        var string: String? {
            switch self {
            case .string(let string): string
            default: nil
            }
        }
        var int: Int? {
            switch self {
            case .int(let int): Int(exactly: int)
            case .double(let double): Int(exactly: double)
            default: nil
            }
        }
        var bool: Bool? {
            switch self {
            case .bool(let bool): bool
            default: nil
            }
        }
        var array: [JSON]? {
            switch self {
            case .array(let array): array
            default: nil
            }
        }

        /// The value read as one of the app's own types.
        func decode<T: Decodable>(_ type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: JSONEncoder().encode(self))
        }
    }

    /// The id of a request. The app numbers its own requests; the server numbers the ones it sends to the app on its
    /// own, from 0. Both directions may also use text.
    enum RequestID: Codable, Hashable, Sendable, CustomStringConvertible {
        case int(Int64)
        case string(String)

        init(from decoder: any Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let int = try? value.decode(Int64.self) { self = .int(int) } else { self = .string(try value.decode(String.self)) }
        }
        func encode(to encoder: any Encoder) throws {
            var value = encoder.singleValueContainer()
            switch self {
            case .int(let int): try value.encode(int)
            case .string(let string): try value.encode(string)
            }
        }
        var description: String {
            switch self {
            case .int(let int): String(int)
            case .string(let string): string
            }
        }
    }

    /// Why a request failed, as the server says it.
    struct RPCError: Codable, Equatable, Sendable, Error {
        /// The server's codes. A request that does not fit the server's state, a resumed thread whose model provider
        /// is not set up among them, has `invalidRequest`.
        static let invalidRequest = -32600, methodNotFound = -32601, invalidParams = -32602, internalError = -32603
        static let overloaded = -32001
        var code: Int
        var message: String
        /// More about it, in a shape that depends on the error. See `providerError`.
        var data: JSON?

        init(code: Int, message: String, data: JSON? = nil) {
            self.code = code
            self.message = message
            self.data = data
        }
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            code = (try? values.decodeIfPresent(Int.self, forKey: .code)) ?? 0
            message = (try? values.decodeIfPresent(String.self, forKey: .message)) ?? ""
            data = try? values.decodeIfPresent(JSON.self, forKey: .data)
        }

        /// What the error says of the thread's model provider, when that is why it failed.
        var providerError: ProviderError? { try? data?.decode(ProviderError.self) }
    }

    /// Why a thread cannot go on with the model provider it was started with. Codex keeps the provider's id with the
    /// thread, and a thread resumed later must find a provider of that id set up.
    struct ProviderError: Decodable, Equatable, Sendable {
        struct Kind: RawRepresentable, Codable, Hashable, Sendable {
            var rawValue: String
            init(rawValue: String) { self.rawValue = rawValue }
            /// The thread's provider is not the one Codex uses now. Codex's own terminal shows such a thread read-only.
            static let mismatch = Kind(rawValue: "modelProviderMismatch")
            /// No provider of the thread's id is set up, as when it was given by `-c` words for one run alone.
            static let notConfigured = Kind(rawValue: "modelProviderNotConfigured")
            /// The organization's settings ask for another provider.
            static let policyConflict = Kind(rawValue: "modelProviderPolicyConflict")
        }
        var type: Kind
        /// The id the thread was started with.
        var modelProvider: String
        /// For `mismatch`: the id Codex uses now.
        var currentModelProvider: String?
        /// For `policyConflict`: the id the settings ask for.
        var requiredModelProvider: String?
    }
}

// MARK: Lines

extension CodexAppServer {
    /// Cuts what the server writes into lines, however the pipe hands it over. A line is one message. Empty lines are
    /// left out, and a carriage return before a line break is not part of the line.
    struct Lines: Sendable {
        private var buffer = Data()
        init() {}

        /// The lines that this piece of output ends, without their line breaks.
        mutating func append(_ data: Data) -> [Data] {
            let searched = buffer.count
            buffer.append(data)
            var lines: [Data] = []
            var start = buffer.startIndex
            var from = buffer.index(buffer.startIndex, offsetBy: searched)
            while let end = buffer[from...].firstIndex(of: 0x0A) {
                if let line = Self.line(buffer[start ..< end]) { lines.append(line) }
                start = buffer.index(after: end)
                from = start
            }
            if start != buffer.startIndex { buffer = Data(buffer[start...]) }
            return lines
        }

        /// What is left when the output ends: a last line that the server did not end with a line break.
        mutating func finish() -> Data? {
            defer { buffer = Data() }
            return Self.line(buffer[...])
        }

        private static func line(_ bytes: Data.SubSequence) -> Data? {
            let line = bytes.last == 0x0D ? bytes.dropLast() : bytes
            return line.isEmpty ? nil : Data(line)
        }
    }

    /// One line from the server, read.
    enum Incoming: Sendable {
        /// Something that happened, which asks for no answer.
        case notification(ServerNotification)
        /// A question to the app, such as whether a command may run. The server waits for the answer to this id.
        case request(RequestID, ServerRequest)
        /// The result of a request of the app's. `Correlator.settle` reads it as the response of that request.
        case response(RequestID, JSON)
        /// A request of the app's that failed.
        case failure(RequestID, RPCError)
        /// A line that is no message of the protocol, kept as text for the log. The lines after it are read as usual.
        case unreadable(String)
    }

    /// What a line says. It never fails: a line it cannot read is `unreadable`, a method it does not know is the
    /// `unknown` case of its kind, and a member it does not know is passed over.
    static func read(_ line: Data) -> Incoming {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: ChatJSON.mended(line)) else {
            return .unreadable(String(decoding: line, as: UTF8.self))
        }
        switch (envelope.id, envelope.method) {
        case (let id?, let method?):
            return .request(id, ServerRequest(method: method, params: envelope.params ?? .null))
        case (nil, let method?):
            return .notification(ServerNotification(method: method, params: envelope.params ?? .null))
        case (let id?, nil):
            if let error = envelope.error { return .failure(id, error) }
            return .response(id, envelope.result ?? .null)
        case (nil, nil):
            return .unreadable(String(decoding: line, as: UTF8.self))
        }
    }
    static func read(_ line: String) -> Incoming { read(Data(line.utf8)) }

    /// The members of any message. A request has an id and a method, a notification a method alone, a response an id
    /// and a result or an error. A notification may also carry `emittedAtMs` beside its params, which is not read.
    private struct Envelope: Decodable {
        var id: RequestID?
        var method: String?
        var params: JSON?
        var result: JSON?
        var error: RPCError?
    }

    /// A message of the app's, as it goes on the wire.
    private struct Outgoing: Encodable {
        var id: RequestID?
        var method: String?
        var params: (any Encodable)?
        var result: (any Encodable)?
        var error: RPCError?

        enum CodingKeys: String, CodingKey { case id, method, params, result, error }
        func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encodeIfPresent(id, forKey: .id)
            try values.encodeIfPresent(method, forKey: .method)
            if let params { try values.encode(params, forKey: .params) }
            if let result { try values.encode(result, forKey: .result) }
            try values.encodeIfPresent(error, forKey: .error)
        }
    }

    /// A message as one line, ending in its line break. JSON escapes line breaks inside strings, so there is no other.
    private static func line(_ message: Outgoing) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(message)
        data.append(0x0A)
        return data
    }

    /// The line that sends `request` under `id`. `Correlator.send` gives the id; this is for what has one already.
    static func line(_ request: ClientRequest, id: RequestID) throws -> Data {
        try line(Outgoing(id: id, method: request.method, params: request.params))
    }

    /// The line of a notification of the app's, which has no params.
    static func line(_ notification: ClientNotification) throws -> Data {
        try line(Outgoing(method: notification.rawValue))
    }
}

// MARK: Requests and their responses

extension CodexAppServer {
    /// Gives the app's requests their ids, and matches the server's responses to them. The ids count up from 1 and
    /// none is used twice. The ids of the server's own requests are not these and are never looked up here.
    struct Correlator: Sendable {
        /// A request that has no response yet.
        struct Pending: Equatable, Sendable {
            let id: RequestID
            let kind: ClientRequest.Kind
        }
        private var next: Int64 = 1
        private var waiting: [Int64: ClientRequest.Kind] = [:]
        init() {}

        /// The requests that have no response yet, the oldest first.
        var pending: [Pending] {
            waiting.sorted { $0.key < $1.key }.map { Pending(id: .int($0.key), kind: $0.value) }
        }

        /// Numbers a request and gives the line to write to the server's stdin.
        mutating func send(_ request: ClientRequest) throws -> (id: RequestID, line: Data) {
            let id = RequestID.int(next)
            let line = try CodexAppServer.line(request, id: id)
            waiting[next] = request.kind
            next += 1
            return (id, line)
        }

        /// The response that a line brings to one of the app's requests. Nil for every other line, and for an id the
        /// app does not wait for: a response that came twice, or one that came after `abandon`.
        mutating func settle(_ incoming: Incoming) -> Settled? {
            switch incoming {
            case .response(let id, let result):
                guard let kind = take(id) else { return nil }
                return Settled(id: id, kind: kind, reply: Reply(kind, result: result))
            case .failure(let id, let error):
                guard let kind = take(id) else { return nil }
                return Settled(id: id, kind: kind, reply: .failed(error))
            default:
                return nil
            }
        }

        /// Gives up every request that waits, as when the server has stopped. Their responses are not taken after this.
        mutating func abandon() -> [Pending] {
            defer { waiting = [:] }
            return pending
        }

        private mutating func take(_ id: RequestID) -> ClientRequest.Kind? {
            guard case .int(let number) = id else { return nil }
            return waiting.removeValue(forKey: number)
        }
    }

    /// A request of the app's and its response.
    struct Settled: Sendable {
        let id: RequestID
        let kind: ClientRequest.Kind
        let reply: Reply
    }

    /// The response to a request, read as that request's.
    enum Reply: Sendable {
        case initialize(InitializeResponse)
        case threadStart(ThreadOpened)
        case threadResume(ThreadOpened)
        case turnStart(TurnStartResponse)
        /// The turn stops. Its end still comes as `turn/completed`.
        case turnInterrupt
        case modelList(ModelListResponse)
        /// The thread went back. Its response has the thread as it is now, which the app does not read.
        case threadRevert
        case failed(RPCError)
        /// A result that does not read as its request's response, kept as it came.
        case unknown(JSON)

        init(_ kind: ClientRequest.Kind, result: JSON) {
            func read<T: Decodable>(_ make: (T) -> Reply) -> Reply {
                (try? result.decode(T.self)).map(make) ?? .unknown(result)
            }
            switch kind {
            case .initialize: self = read(Reply.initialize)
            case .threadStart: self = read(Reply.threadStart)
            case .threadResume: self = read(Reply.threadResume)
            case .turnStart: self = read(Reply.turnStart)
            case .turnInterrupt: self = .turnInterrupt
            case .modelList: self = read(Reply.modelList)
            case .threadRevert: self = .threadRevert
            // `{"turnId": …}`: the turn that runs, which the app knows.
            case .turnSteer, .other: self = .unknown(result)
            }
        }
    }
}

// MARK: Answers to the server's requests

extension CodexAppServer {
    /// Whether a command may run, the answer to `item/commandExecution/requestApproval`.
    enum CommandDecision: Equatable, Sendable, Encodable {
        /// It runs this once.
        case accept
        /// It runs, and commands like it run without asking for the rest of the session.
        case acceptForSession
        /// It does not run, and the agent goes on with its turn.
        case decline
        /// It does not run, and the turn stops.
        case cancel
        /// It runs, and Codex keeps a rule that lets commands that start with these words run without asking from now
        /// on: the words of `CommandApproval.proposedExecpolicyAmendment`.
        case acceptWithExecpolicyAmendment([String])

        private enum Keys: String, CodingKey {
            case acceptWithExecpolicyAmendment
            case amendment = "execpolicy_amendment"
        }
        func encode(to encoder: any Encoder) throws {
            let word: String
            switch self {
            case .accept: word = "accept"
            case .acceptForSession: word = "acceptForSession"
            case .decline: word = "decline"
            case .cancel: word = "cancel"
            case .acceptWithExecpolicyAmendment(let words):
                var values = encoder.container(keyedBy: Keys.self)
                var inner = values.nestedContainer(keyedBy: Keys.self, forKey: .acceptWithExecpolicyAmendment)
                try inner.encode(words, forKey: .amendment)
                return
            }
            var value = encoder.singleValueContainer()
            try value.encode(word)
        }
    }

    /// Whether files may change, the answer to `item/fileChange/requestApproval`.
    enum FileChangeDecision: String, Equatable, Sendable, Encodable {
        /// The changes are made.
        case accept
        /// The changes are made, and later changes to the same files are made without asking for the rest of the session.
        case acceptForSession
        /// They are not made, and the agent goes on with its turn.
        case decline
        /// They are not made, and the turn stops.
        case cancel
    }

    private struct Decision<Value: Encodable>: Encodable {
        let decision: Value
    }

    /// The line that answers whether a command may run.
    static func answer(_ id: RequestID, command decision: CommandDecision) throws -> Data {
        try line(Outgoing(id: id, result: Decision(decision: decision)))
    }

    /// The line that answers whether files may change.
    static func answer(_ id: RequestID, fileChange decision: FileChangeDecision) throws -> Data {
        try line(Outgoing(id: id, result: Decision(decision: decision)))
    }

    private struct UserInputAnswers: Encodable {
        struct Answer: Encodable { let answers: [String] }
        let answers: [String: Answer]
    }

    /// The line that answers request_user_input: what the person said to each question, by the question's id. A question
    /// left out was skipped, and none at all is the whole skipped: the model reads the answer as it is, `{"answers":{}}`.
    static func answer(_ id: RequestID, userInput answers: [String: [String]]) throws -> Data {
        try line(Outgoing(id: id, result: UserInputAnswers(answers: answers.mapValues { .init(answers: $0) })))
    }

    /// What becomes of what an MCP server, or Codex about one of its tools, asked: `decline` keeps the tool from running
    /// and lets the turn go on, `cancel` stops the turn.
    enum ElicitationAction: String, Equatable, Sendable, Encodable { case accept, decline, cancel }
    /// How an accepted tool is remembered: for the session, or in Codex's own `config.toml` from now on.
    enum ElicitationMemory: String, Equatable, Sendable, Encodable { case session, always }
    private struct ElicitationAnswer: Encodable {
        struct Meta: Encodable { let persist: ElicitationMemory }
        let action: ElicitationAction
        /// An accepted form has its fields' values: Codex's question about a tool has no fields.
        let content: [String: String]?
        let meta: Meta?
        enum CodingKeys: String, CodingKey { case action, content, meta = "_meta" }
    }

    /// The line that answers an elicitation.
    static func answer(_ id: RequestID, elicitation action: ElicitationAction, remember: ElicitationMemory? = nil) throws -> Data {
        try line(Outgoing(id: id, result: ElicitationAnswer(action: action, content: action == .accept ? [:] : nil,
                                                            meta: remember.map { .init(persist: $0) })))
    }

    /// The line that turns down a request of the server's that the app cannot answer, so that the server does not wait
    /// for an answer that never comes.
    static func refuse(_ id: RequestID, message: String, code: Int = RPCError.methodNotFound) throws -> Data {
        try line(Outgoing(id: id, error: RPCError(code: code, message: message)))
    }
}
