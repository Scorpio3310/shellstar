import Foundation

// What Claude Code writes on its standard output when the app drives it headless, as
// `claude -p --input-format stream-json --output-format stream-json --verbose --include-partial-messages`:
// one JSON object a line. Nothing here starts a process; this is the wire format only.
//
// Where the shapes come from, read on 2026-12-20:
// - The Claude Agent SDK for TypeScript, @anthropic-ai/claude-agent-sdk 0.3.353: sdk.d.ts (SDKMessage and its members,
//   SDKControlRequest and SDKControlResponse, PermissionResult, PermissionUpdate) and sdk-tools.d.ts (the tools' inputs
//   and outputs, FileEditOutput's structuredPatch among them).
// - The Python SDK, claude-agent-sdk 0.2.200 (GitHub, main): types.py, _internal/query.py and _internal/permissions.py
//   for how a control request is framed and how can_use_tool is answered, _internal/transport/subprocess_cli.py for the
//   flags and the line framing.
// - Anthropic's streaming docs for the `stream_event` payloads, and the Agent SDK pages on streaming output, streaming
//   input and approvals.
// - Claude Code 2.1.346's own lines, recorded for the benchmark (Tests/BenchFixtures/claude-*.jsonl): the init, an
//   assistant message per content block, tool results with `tool_use_result`, an API error, `api_retry` and
//   `thinking_tokens`.
// The control protocol is versioned by the CLI, not documented on its own. Lines and fields that are not known decode
// as `unknown`, so a newer Claude Code never stops the stream.

/// A JSON value as Claude Code writes it. Tool inputs, permission suggestions and the lines this file does not know stay
/// in this form, so that they can be shown, compared and sent back as they came.
enum ClaudeStreamJSON: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([ClaudeStreamJSON])
    case object([String: ClaudeStreamJSON])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([ClaudeStreamJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: ClaudeStreamJSON].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// The value of a JSON text, or nil when the text is not JSON.
    static func parse(_ text: some StringProtocol) -> ClaudeStreamJSON? {
        try? JSONDecoder().decode(ClaudeStreamJSON.self, from: ChatJSON.mended(text))
    }

    /// Compact JSON with the keys in order, so that the same value is always the same text.
    var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    subscript(key: String) -> ClaudeStreamJSON? {
        if case .object(let members) = self { members[key] } else { nil }
    }
    var string: String? { if case .string(let value) = self { value } else { nil } }
    var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    var double: Double? { if case .number(let value) = self { value } else { nil } }
    /// A whole number, and only a whole number.
    var int: Int? {
        guard case .number(let value) = self, value.rounded() == value, abs(value) < 9e15 else { return nil }
        return Int(value)
    }
    var array: [ClaudeStreamJSON]? { if case .array(let value) = self { value } else { nil } }
    var object: [String: ClaudeStreamJSON]? { if case .object(let value) = self { value } else { nil } }
}

/// A permission mode, as `--permission-mode`, the init line and `set_permission_mode` spell it. A mode a newer Claude
/// Code adds is kept as it is written.
struct ClaudeStreamPermissionMode: RawRepresentable, Sendable, Hashable, Codable {
    var rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// Asks before anything the settings do not allow.
    static let ask = Self(rawValue: "default")
    static let acceptEdits = Self(rawValue: "acceptEdits")
    static let plan = Self(rawValue: "plan")
    static let auto = Self(rawValue: "auto")
    static let dontAsk = Self(rawValue: "dontAsk")
    static let bypassPermissions = Self(rawValue: "bypassPermissions")
}

// MARK: Reading leniently

private extension KeyedDecodingContainer {
    /// A field's value, or nil when it is missing, null or of another type than the one asked for. A field that changed
    /// its type in a newer Claude Code costs that field, not the line.
    func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }
}

/// Keys spelled the way the line spells them, for the lines read field by field.
private struct ClaudeStreamKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ name: String) { stringValue = name }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

private typealias Fields = KeyedDecodingContainer<ClaudeStreamKey>

private extension KeyedDecodingContainer where Key == ClaudeStreamKey {
    func string(_ name: String) -> String? { lenient(String.self, ClaudeStreamKey(name)) }
    func int(_ name: String) -> Int? { lenient(ClaudeStreamJSON.self, ClaudeStreamKey(name))?.int }
    func double(_ name: String) -> Double? { lenient(Double.self, ClaudeStreamKey(name)) }
    func bool(_ name: String) -> Bool? { lenient(Bool.self, ClaudeStreamKey(name)) }
    func strings(_ name: String) -> [String] { lenient([String].self, ClaudeStreamKey(name)) ?? [] }
    func json(_ name: String) -> ClaudeStreamJSON? { lenient(ClaudeStreamJSON.self, ClaudeStreamKey(name)) }
    func value<T: Decodable>(_ type: T.Type, _ name: String) -> T? { lenient(type, ClaudeStreamKey(name)) }
    /// The items of an array that decode, without the ones that do not.
    func items<T: Decodable>(_ type: T.Type, _ name: String) -> [T] {
        (lenient([Lenient<T>].self, ClaudeStreamKey(name)) ?? []).compactMap(\.value)
    }
    func nested(_ name: String) -> Fields? { try? nestedContainer(keyedBy: ClaudeStreamKey.self, forKey: ClaudeStreamKey(name)) }
}

/// One item of an array, or nil when it does not decode.
private struct Lenient<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

// MARK: Lines

/// One line of Claude Code's output.
enum ClaudeStreamMessage: Sendable, Equatable, Decodable {
    /// `system`/`init`: the session starts, with its id, model, tools and MCP servers.
    case initialized(ClaudeStreamInit)
    /// `system`/`api_retry`: a request to the model failed and is tried again.
    case retry(ClaudeStreamRetry)
    /// `system`/`compact_boundary`: the conversation was compacted.
    case compaction(ClaudeStreamCompaction)
    /// `system`/`status`: compacting or requesting, and the permission mode when it changed.
    case status(ClaudeStreamStatus)
    /// `system`/`thinking_tokens`: about how many tokens the model has thought so far in this reply, also when the
    /// thinking itself is not shown.
    case thinkingTokens(Int)
    /// Any other `system` line: hooks, tasks, notifications.
    case system(subtype: String, raw: ClaudeStreamJSON)
    /// `stream_event`: a raw event of the Messages API stream, with `--include-partial-messages`.
    case streamEvent(ClaudeStreamPartial)
    /// `assistant`: one complete content block of a reply. A reply of a text and a tool call comes as two of them,
    /// with the reply's one id.
    case assistant(ClaudeStreamAssistant)
    /// `user`: tool results, the person's own message echoed with `--replay-user-messages`, and text Claude Code adds.
    case user(ClaudeStreamUser)
    /// `result`: a turn has ended.
    case result(ClaudeStreamResult)
    /// `control_request`: Claude Code asks the app, as for a tool's permission.
    case controlRequest(ClaudeStreamControlRequest)
    /// `control_response`: Claude Code answers a request of the app.
    case controlResponse(ClaudeStreamControlResponse)
    /// `control_cancel_request`: Claude Code no longer waits for the answer to one of its requests.
    case controlCancel(requestID: String)
    case keepAlive
    /// A line of JSON this file does not know, or one whose fields do not fit.
    case unknown(type: String, raw: ClaudeStreamJSON)
    /// A line that is not JSON, such as the words oMLX's launcher prints before Claude Code starts.
    case notJSON(String)

    /// The message one line holds, or nil for an empty line. Never fails: what does not decode is `unknown` or `notJSON`.
    static func decode(line: some StringProtocol) -> ClaudeStreamMessage? {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let message = try? JSONDecoder().decode(ClaudeStreamMessage.self, from: ChatJSON.mended(text)) { return message }
        guard let raw = ClaudeStreamJSON.parse(text) else { return .notJSON(text) }
        return .unknown(type: raw["type"]?.string ?? "", raw: raw)
    }

    static func decode(line: Data) -> ClaudeStreamMessage? {
        decode(line: String(decoding: line, as: UTF8.self))
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        let type = fields.string("type") ?? ""
        func raw() throws -> ClaudeStreamJSON { try ClaudeStreamJSON(from: decoder) }
        switch type {
        case "system":
            switch fields.string("subtype") ?? "" {
            case "init": self = .initialized(try ClaudeStreamInit(from: decoder))
            case "api_retry": self = .retry(try ClaudeStreamRetry(from: decoder))
            case "compact_boundary": self = .compaction(try ClaudeStreamCompaction(from: decoder))
            case "status": self = .status(try ClaudeStreamStatus(from: decoder))
            case "thinking_tokens": self = .thinkingTokens(fields.int("estimated_tokens") ?? 0)
            case let subtype: self = .system(subtype: subtype, raw: try raw())
            }
        case "stream_event": self = .streamEvent(try ClaudeStreamPartial(from: decoder))
        case "assistant": self = .assistant(try ClaudeStreamAssistant(from: decoder))
        case "user": self = .user(try ClaudeStreamUser(from: decoder))
        case "result": self = .result(try ClaudeStreamResult(from: decoder))
        case "control_request": self = .controlRequest(try ClaudeStreamControlRequest(from: decoder))
        case "control_response": self = .controlResponse(try ClaudeStreamControlResponse(from: decoder))
        case "control_cancel_request": self = .controlCancel(requestID: fields.string("request_id") ?? "")
        case "keep_alive": self = .keepAlive
        default: self = .unknown(type: type, raw: try raw())
        }
    }
}

// MARK: System lines

/// The session as it starts.
struct ClaudeStreamInit: Sendable, Equatable, Decodable {
    struct Server: Sendable, Equatable, Decodable {
        var name: String
        /// `connected`, `failed`, `needs-auth`, `pending`.
        var status: String
    }
    var sessionID: String
    var model: String
    var cwd: String
    var tools: [String]
    var mcpServers: [Server]
    var permissionMode: ClaudeStreamPermissionMode?
    /// Claude Code's version, such as `2.1.346`.
    var version: String?
    /// Behaviours a client may rely on, such as `interrupt_receipt_v1`: what to check instead of the version.
    var capabilities: [String]
    var slashCommands: [String]
    var agents: [String]
    var skills: [String]
    var outputStyle: String?
    /// Where the key comes from: `none` when a local engine is set through the environment.
    var apiKeySource: String?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        sessionID = fields.string("session_id") ?? ""
        model = fields.string("model") ?? ""
        cwd = fields.string("cwd") ?? ""
        tools = fields.strings("tools")
        mcpServers = fields.items(Server.self, "mcp_servers")
        permissionMode = fields.value(ClaudeStreamPermissionMode.self, "permissionMode")
        version = fields.string("claude_code_version")
        capabilities = fields.strings("capabilities")
        slashCommands = fields.strings("slash_commands")
        agents = fields.strings("agents")
        skills = fields.strings("skills")
        outputStyle = fields.string("output_style")
        apiKeySource = fields.string("apiKeySource")
    }
}

/// A request to the model that is tried again.
struct ClaudeStreamRetry: Sendable, Equatable, Decodable {
    var attempt: Int
    var maxRetries: Int?
    var delayMilliseconds: Int?
    /// The HTTP status, nil when the engine could not be reached at all.
    var errorStatus: Int?
    /// What went wrong, in the words of SDKAssistantMessageError: `rate_limit`, `overloaded`, `server_error`, `unknown`.
    var error: String?
    /// When a usage limit is over, as the line gives it (seconds since 1970, guessed from the field's name).
    var resetsAt: Double?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        attempt = fields.int("attempt") ?? 0
        maxRetries = fields.int("max_retries")
        delayMilliseconds = fields.int("retry_delay_ms")
        errorStatus = fields.int("error_status")
        error = fields.string("error")
        resetsAt = fields.nested("usage_limit")?.double("resets_at")
    }
}

/// The conversation was compacted: by hand with /compact, or on its own when the context was almost full.
struct ClaudeStreamCompaction: Sendable, Equatable, Decodable {
    /// `manual` or `auto`.
    var trigger: String?
    var tokensBefore: Int?
    var tokensAfter: Int?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self), metadata = fields.nested("compact_metadata")
        trigger = metadata?.string("trigger")
        tokensBefore = metadata?.int("pre_tokens")
        tokensAfter = metadata?.int("post_tokens")
    }
}

struct ClaudeStreamStatus: Sendable, Equatable, Decodable {
    /// `compacting`, `requesting`, or nil when neither.
    var status: String?
    var permissionMode: ClaudeStreamPermissionMode?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        status = fields.string("status")
        permissionMode = fields.value(ClaudeStreamPermissionMode.self, "permissionMode")
    }
}

// MARK: Content

/// Tokens of one request, or of a turn in a result. A field the line leaves out stays nil, never 0.
struct ClaudeStreamUsage: Sendable, Equatable, Decodable {
    var input: Int?
    var output: Int?
    var cacheRead: Int?
    var cacheWrite: Int?

    init(input: Int? = nil, output: Int? = nil, cacheRead: Int? = nil, cacheWrite: Int? = nil) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        input = fields.int("input_tokens")
        output = fields.int("output_tokens")
        cacheRead = fields.int("cache_read_input_tokens")
        cacheWrite = fields.int("cache_creation_input_tokens")
    }

    /// Every prompt token, cached or not: what the request's context held.
    var prompt: Int? {
        guard input != nil || cacheRead != nil || cacheWrite != nil else { return nil }
        return (input ?? 0) + (cacheRead ?? 0) + (cacheWrite ?? 0)
    }

    /// These counts with the newer ones laid over them. The counts of `message_delta` add up from the start of the reply.
    func updated(with newer: ClaudeStreamUsage?) -> ClaudeStreamUsage {
        guard let newer else { return self }
        return ClaudeStreamUsage(input: newer.input ?? input, output: newer.output ?? output,
                                 cacheRead: newer.cacheRead ?? cacheRead, cacheWrite: newer.cacheWrite ?? cacheWrite)
    }
}

/// An image, as a user message or a tool result carries it: base64 data and its type.
struct ClaudeStreamImage: Sendable, Equatable {
    /// `image/png`, `image/jpeg`, `image/gif`, `image/webp`.
    var mediaType: String
    /// The image's bytes in base64.
    var data: String

    init(mediaType: String, data: String) {
        self.mediaType = mediaType
        self.data = data
    }

    init(mediaType: String, bytes: Data) {
        self.init(mediaType: mediaType, data: bytes.base64EncodedString())
    }
}

/// A tool call in a reply.
struct ClaudeStreamToolUse: Sendable, Equatable {
    var id: String
    var name: String
    /// An object. Empty while a streamed call has only begun.
    var input: ClaudeStreamJSON
    /// A tool the API runs itself, as web search (`server_tool_use`), rather than Claude Code.
    var server = false
}

/// The answer to a tool call.
struct ClaudeStreamToolResult: Sendable, Equatable {
    var toolUseID: String
    /// Text and images. A result that is a plain string is one text block.
    var content: [ClaudeStreamBlock]
    var isError: Bool

    /// The text blocks, one after another.
    var text: String {
        content.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n")
    }
}

/// One block of a message's content.
enum ClaudeStreamBlock: Sendable, Equatable, Decodable {
    case text(String)
    /// The model's thinking. The text can be empty when the display setting leaves it out; the signature is the API's.
    case thinking(String, signature: String)
    /// Thinking the API sends encrypted.
    case redactedThinking(String)
    case toolUse(ClaudeStreamToolUse)
    case toolResult(ClaudeStreamToolResult)
    case image(ClaudeStreamImage)
    case unknown(type: String, raw: ClaudeStreamJSON)

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        let type = fields.string("type") ?? ""
        switch type {
        case "text":
            self = .text(fields.string("text") ?? "")
        case "thinking":
            self = .thinking(fields.string("thinking") ?? "", signature: fields.string("signature") ?? "")
        case "redacted_thinking":
            self = .redactedThinking(fields.string("data") ?? "")
        case "tool_use", "server_tool_use", "mcp_tool_use":
            self = .toolUse(ClaudeStreamToolUse(id: fields.string("id") ?? "", name: fields.string("name") ?? "",
                                                input: fields.json("input") ?? .object([:]), server: type != "tool_use"))
        case "tool_result":
            var content: [ClaudeStreamBlock] = []
            if let text = fields.string("content") {
                content = [.text(text)]
            } else {
                content = fields.items(ClaudeStreamBlock.self, "content")
            }
            self = .toolResult(ClaudeStreamToolResult(toolUseID: fields.string("tool_use_id") ?? "", content: content,
                                                      isError: fields.bool("is_error") ?? false))
        case "image":
            if let source = fields.nested("source"), source.string("type") == "base64",
               let media = source.string("media_type"), let data = source.string("data") {
                self = .image(ClaudeStreamImage(mediaType: media, data: data))
            } else {
                self = .unknown(type: type, raw: try ClaudeStreamJSON(from: decoder))
            }
        default:
            self = .unknown(type: type, raw: try ClaudeStreamJSON(from: decoder))
        }
    }

    /// The block's type as the API names it, for telling blocks of one kind apart from others.
    var kind: String {
        switch self {
        case .text: "text"
        case .thinking: "thinking"
        case .redactedThinking: "redacted_thinking"
        case .toolUse(let call): call.server ? "server_tool_use" : "tool_use"
        case .toolResult: "tool_result"
        case .image: "image"
        case .unknown(let type, _): type
        }
    }
}

/// Content that is either a string or a list of blocks, as a user message's is.
private func blocks(_ fields: Fields?, _ name: String) -> [ClaudeStreamBlock] {
    guard let fields else { return [] }
    if let text = fields.string(name) { return [.text(text)] }
    return fields.items(ClaudeStreamBlock.self, name)
}

// MARK: Messages

/// One complete content block of a reply, or a reply Claude Code made up itself for an error.
struct ClaudeStreamAssistant: Sendable, Equatable, Decodable {
    /// The reply's id: the same for every block of one reply, and the id of its `message_start`.
    var messageID: String
    var model: String?
    var content: [ClaudeStreamBlock]
    var stopReason: String?
    var usage: ClaudeStreamUsage?
    /// The Agent tool call a subagent's message belongs to; nil in the main conversation.
    var parentToolUseID: String?
    var sessionID: String?
    var uuid: String?
    /// What went wrong, in the words of SDKAssistantMessageError: `model_not_found`, `server_error`, `rate_limit`.
    var error: String?
    /// The message stands for an error and was never the model's: its model is `<synthetic>`.
    var isAPIError: Bool
    var apiErrorStatus: Int?
    /// Claude Code's word for a request that never got an answer, as `connection_failed`.
    var apiError: String?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self), message = fields.nested("message")
        messageID = message?.string("id") ?? ""
        model = message?.string("model")
        content = blocks(message, "content")
        stopReason = message?.string("stop_reason")
        usage = message?.value(ClaudeStreamUsage.self, "usage")
        parentToolUseID = fields.string("parent_tool_use_id")
        sessionID = fields.string("session_id")
        uuid = fields.string("uuid")
        error = fields.string("error")
        isAPIError = fields.bool("is_api_error_message") ?? false
        apiErrorStatus = fields.int("api_error_status")
        apiError = fields.string("api_error")
        // Nothing to show: Claude Code's stand-in for the reply to an interrupted turn (see `unanswered`).
        if synthetic, !isAPIError, error == nil, content == [.text(Self.unanswered)] { content = [] }
    }

    /// Made by Claude Code rather than by the model, as for an engine that refused or could not be reached.
    var synthetic: Bool { model == "<synthetic>" }
    /// What Claude Code 2.1.353 writes in place of the reply to a turn that was interrupted, as it goes on with the
    /// conversation (`--resume`): the turn ended with the person's stop, and no reply came. Its record holds it as a
    /// reply of `<synthetic>`'s; the app reads it as one without words, live and from the transcript alike.
    static let unanswered = "No response requested."
}

/// Who wrote a line that stands in the person's name. Claude Code writes such lines itself: that an agent, a workflow or a
/// command in the background has ended (`<task-notification>`), reminders to the model, the output of its own commands. They
/// go by the sender that newer versions name (`origin`), whatever the words are: a person who pastes such a text sees their
/// message, and so does one whose other session or channel sends it. Only where no sender is named do the words decide.
enum ClaudeSender {
    /// Whether the sender a line names is Claude Code. False for the person ("human"), for who writes from elsewhere ("peer",
    /// "channel"), for one the app has never heard of, and for a line that names none: what isn't known to be Claude Code's
    /// is shown.
    static func named(_ origin: String?) -> Bool { origin == "task-notification" }

    /// The forms of what Claude Code writes down in the person's name without saying so: a command that it ran itself, as
    /// written down and with its output, and a Stop.
    static func form(_ text: String) -> Bool {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["<local-command-stdout>", "<local-command-stderr>", "<local-command-caveat>", "<command-name>", "<command-message>", "<command-args>", "<bash-input>", "<bash-stdout>",
                "<bash-stderr>", "<user-memory-input>", stop].contains { words.hasPrefix($0) }
    }
    /// Claude Code's word that the person stopped a turn, where no other sender is named.
    static func stop(_ origin: String?, _ text: String) -> Bool { origin == nil && text.hasPrefix(stop) }
    private static let stop = "[Request interrupted by user"

    /// Whether a line is Claude Code's own.
    static func own(_ origin: String?, _ text: String) -> Bool { origin == nil ? form(text) : named(origin) }

    /// Whether a record of a conversation is a message to show. `source` is its `promptSource`: what was typed in the terminal,
    /// queued there, or sent from the Chat view, which runs Claude Code as its SDK does. Older versions name neither: there
    /// words that begin with a tag are Claude Code's, but for those of another session.
    static func shows(origin: String?, source: String?, text: String) -> Bool {
        guard !own(origin, text) else { return false }
        if origin != nil { return true }
        if let source { return ["typed", "queued", "sdk"].contains(source) }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") || fromSession(text)
    }
    /// What another session wrote, in the form that Claude Code gives it.
    static func fromSession(_ text: String) -> Bool {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.hasPrefix("<cross-session-message ") || words.hasPrefix("<cross-session-message>")
    }
}

/// A user message: tool results, the person's own words, or text Claude Code adds to the conversation.
struct ClaudeStreamUser: Sendable, Equatable, Decodable {
    var content: [ClaudeStreamBlock]
    var parentToolUseID: String?
    var sessionID: String?
    var uuid: String?
    /// The app's own message, echoed with `--replay-user-messages`.
    var isReplay: Bool
    /// Text Claude Code added, such as a skill's instructions, and not the person's.
    var isSynthetic: Bool
    /// What the tool returned, in its own shape (sdk-tools.d.ts): for Bash `stdout`, `stderr` and `interrupted`, for
    /// Edit and Write the file and a `structuredPatch`.
    var toolUseResult: ClaudeStreamJSON?
    /// The command Claude Code ran itself whose output this message is, such as `model` after a `set_model` request or
    /// `compact` after /compact (`local_command_run`). It comes as an echo of a message nobody sent.
    var localCommand: String?
    /// Who wrote it, where Claude Code says so, such as `task-notification` (`ClaudeSender`).
    var origin: String?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        content = blocks(fields.nested("message"), "content")
        parentToolUseID = fields.string("parent_tool_use_id")
        sessionID = fields.string("session_id")
        uuid = fields.string("uuid")
        isReplay = fields.bool("isReplay") ?? false
        isSynthetic = fields.bool("isSynthetic") ?? false
        toolUseResult = fields.json("tool_use_result")
        localCommand = fields.nested("local_command_run")?.string("command")
        origin = fields.json("origin")?["kind"]?.string
    }

    /// Claude Code's own words in the conversation rather than the person's: that an agent has ended, a reminder, a local
    /// command's output, or the command as Claude Code writes it down (`<command-name>/context</command-name>…`).
    var harness: Bool { origin == nil && (isSynthetic || localCommand != nil) || ClaudeSender.own(origin, text) }

    var toolResults: [ClaudeStreamToolResult] {
        content.compactMap { if case .toolResult(let result) = $0 { result } else { nil } }
    }

    /// The text blocks, one after another.
    var text: String {
        content.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n")
    }

    /// The change an Edit or a Write made, when this message holds its result.
    var filePatch: ClaudeStreamFilePatch? { toolUseResult.flatMap(ClaudeStreamFilePatch.init) }
}

/// The change an Edit or Write made to a file, as Claude Code reports it in the tool's result.
struct ClaudeStreamFilePatch: Sendable, Equatable {
    /// One hunk of a unified diff. Each line starts with a space, `-` or `+`.
    struct Hunk: Sendable, Equatable {
        var oldStart: Int
        var oldLines: Int
        var newStart: Int
        var newLines: Int
        var lines: [String]
    }
    var filePath: String
    var hunks: [Hunk]
    /// A Write that made a new file.
    var created: Bool
    /// The person changed the edit before it was made.
    var userModified: Bool

    init?(_ result: ClaudeStreamJSON) {
        guard let path = result["filePath"]?.string, let patch = result["structuredPatch"]?.array else { return nil }
        filePath = path
        hunks = patch.compactMap { hunk in
            guard let oldStart = hunk["oldStart"]?.int, let oldLines = hunk["oldLines"]?.int,
                  let newStart = hunk["newStart"]?.int, let newLines = hunk["newLines"]?.int else { return nil }
            return Hunk(oldStart: oldStart, oldLines: oldLines, newStart: newStart, newLines: newLines,
                        lines: hunk["lines"]?.array?.compactMap(\.string) ?? [])
        }
        created = result["type"]?.string == "create"
        userModified = result["userModified"]?.bool ?? false
    }

    var added: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.hasPrefix("+") }.count } }
    var removed: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.hasPrefix("-") }.count } }
}

/// The tokens and cost of one model in a result.
struct ClaudeStreamModelUsage: Sendable, Equatable, Decodable {
    var input: Int?
    var output: Int?
    var cacheRead: Int?
    var cacheWrite: Int?
    var costUSD: Double?
    var contextWindow: Int?
    var maxOutputTokens: Int?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        input = fields.int("inputTokens")
        output = fields.int("outputTokens")
        cacheRead = fields.int("cacheReadInputTokens")
        cacheWrite = fields.int("cacheCreationInputTokens")
        costUSD = fields.double("costUSD")
        contextWindow = fields.int("contextWindow")
        maxOutputTokens = fields.int("maxOutputTokens")
    }
}

/// A tool call the permissions refused during a turn.
struct ClaudeStreamDenial: Sendable, Equatable, Decodable {
    var toolName: String
    var toolUseID: String
    var toolInput: ClaudeStreamJSON

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        toolName = fields.string("tool_name") ?? ""
        toolUseID = fields.string("tool_use_id") ?? ""
        toolInput = fields.json("tool_input") ?? .object([:])
    }
}

/// The end of a turn.
struct ClaudeStreamResult: Sendable, Equatable, Decodable {
    /// `success`, `error_during_execution` (as after an interrupt), `error_max_turns`, `error_max_budget_usd`,
    /// `error_max_structured_output_retries`. A turn the engine refused still says `success`, with `isError`.
    var subtype: String
    var isError: Bool
    /// The last reply's text, on success.
    var result: String?
    /// What went wrong, on the error subtypes.
    var errors: [String]
    var durationMilliseconds: Int?
    var apiMilliseconds: Int?
    var turns: Int?
    var sessionID: String?
    var stopReason: String?
    /// What the session has cost so far: Claude Code 2.1.353 adds every turn to it, those of earlier runs of a resumed
    /// session too.
    var costUSD: Double?
    /// The turn's tokens: those of all its requests to the model, added up.
    var usage: ClaudeStreamUsage?
    /// Each model's tokens and cost in the session so far, like `costUSD`.
    var modelUsage: [String: ClaudeStreamModelUsage]
    /// Each model's tokens and cost since the result before this one (`model_usage_since_last_result`): this turn's.
    var turnModelUsage: [String: ClaudeStreamModelUsage]?
    var permissionDenials: [ClaudeStreamDenial]
    /// Why the loop stopped: `completed`, `api_error`, and others.
    var terminalReason: String?
    var apiErrorStatus: Int?
    var apiError: String?
    var uuid: String?
    /// Claude Code began the turn by itself, to tell the model how work in the background ended (`origin`).
    var ofTasks: Bool

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        subtype = fields.string("subtype") ?? ""
        ofTasks = fields.json("origin")?["kind"]?.string == "task-notification"
        isError = fields.bool("is_error") ?? false
        result = fields.string("result")
        errors = fields.strings("errors")
        durationMilliseconds = fields.int("duration_ms")
        apiMilliseconds = fields.int("duration_api_ms")
        turns = fields.int("num_turns")
        sessionID = fields.string("session_id")
        stopReason = fields.string("stop_reason")
        costUSD = fields.double("total_cost_usd")
        usage = fields.value(ClaudeStreamUsage.self, "usage")
        modelUsage = (fields.value([String: Lenient<ClaudeStreamModelUsage>].self, "modelUsage") ?? [:]).compactMapValues(\.value)
        turnModelUsage = fields.value([String: Lenient<ClaudeStreamModelUsage>].self, "model_usage_since_last_result")?.compactMapValues(\.value)
        permissionDenials = fields.items(ClaudeStreamDenial.self, "permission_denials")
        terminalReason = fields.string("terminal_reason")
        apiErrorStatus = fields.int("api_error_status")
        apiError = fields.string("api_error")
        uuid = fields.string("uuid")
    }

    /// The turn did not end as it should: an error subtype, or an error beside `success`.
    var failed: Bool { isError || subtype != "success" }
}

// MARK: Stream events

/// A raw event of the Messages API stream and the session it belongs to.
struct ClaudeStreamPartial: Sendable, Equatable, Decodable {
    var event: ClaudeStreamEvent
    /// Always nil: Claude Code streams the main conversation only, and a subagent's messages come complete.
    var parentToolUseID: String?
    var sessionID: String?
    var uuid: String?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        event = fields.value(ClaudeStreamEvent.self, "event") ?? .unknown(type: "", raw: .null)
        parentToolUseID = fields.string("parent_tool_use_id")
        sessionID = fields.string("session_id")
        uuid = fields.string("uuid")
    }
}

/// An event of the Messages API stream.
enum ClaudeStreamEvent: Sendable, Equatable, Decodable {
    case messageStart(id: String, model: String?, usage: ClaudeStreamUsage?)
    case blockStart(index: Int, block: ClaudeStreamBlock)
    case blockDelta(index: Int, delta: ClaudeStreamDelta)
    case blockStop(index: Int)
    /// The reply's stop reason and its usage so far; the counts add up from the reply's start.
    case messageDelta(stopReason: String?, usage: ClaudeStreamUsage?)
    case messageStop
    case ping
    case error(type: String, message: String)
    /// An event a newer API adds.
    case unknown(type: String, raw: ClaudeStreamJSON)

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        let type = fields.string("type") ?? ""
        let index = fields.int("index") ?? 0
        switch type {
        case "message_start":
            let message = fields.nested("message")
            self = .messageStart(id: message?.string("id") ?? "", model: message?.string("model"),
                                 usage: message?.value(ClaudeStreamUsage.self, "usage"))
        case "content_block_start":
            self = .blockStart(index: index, block: fields.value(ClaudeStreamBlock.self, "content_block") ?? .unknown(type: "", raw: .null))
        case "content_block_delta":
            self = .blockDelta(index: index, delta: fields.value(ClaudeStreamDelta.self, "delta") ?? .unknown(type: "", raw: .null))
        case "content_block_stop":
            self = .blockStop(index: index)
        case "message_delta":
            self = .messageDelta(stopReason: fields.nested("delta")?.string("stop_reason"),
                                 usage: fields.value(ClaudeStreamUsage.self, "usage"))
        case "message_stop":
            self = .messageStop
        case "ping":
            self = .ping
        case "error":
            let error = fields.nested("error")
            self = .error(type: error?.string("type") ?? "", message: error?.string("message") ?? "")
        default:
            self = .unknown(type: type, raw: try ClaudeStreamJSON(from: decoder))
        }
    }
}

/// What one `content_block_delta` adds to its block.
enum ClaudeStreamDelta: Sendable, Equatable, Decodable {
    case text(String)
    case thinking(String)
    /// A thinking block's signature, just before the block ends.
    case signature(String)
    /// A piece of a tool call's input, as JSON text that need not be whole.
    case inputJSON(String)
    case unknown(type: String, raw: ClaudeStreamJSON)

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        let type = fields.string("type") ?? ""
        switch type {
        case "text_delta": self = .text(fields.string("text") ?? "")
        case "thinking_delta": self = .thinking(fields.string("thinking") ?? "")
        case "signature_delta": self = .signature(fields.string("signature") ?? "")
        case "input_json_delta": self = .inputJSON(fields.string("partial_json") ?? "")
        default: self = .unknown(type: type, raw: try ClaudeStreamJSON(from: decoder))
        }
    }
}

// MARK: Control

/// A request of Claude Code's that waits for the app's answer, sent back with the same id.
struct ClaudeStreamControlRequest: Sendable, Equatable, Decodable {
    enum Request: Sendable, Equatable {
        case canUseTool(ClaudeStreamPermission)
        /// Hook callbacks, MCP messages for servers in the app, and requests a newer Claude Code adds. The app answers
        /// them with an error rather than leave Claude Code waiting.
        case other(subtype: String, raw: ClaudeStreamJSON)
    }
    var requestID: String
    var request: Request

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        requestID = fields.string("request_id") ?? ""
        let inner = fields.json("request") ?? .null
        let subtype = inner["subtype"]?.string ?? ""
        if subtype == "can_use_tool", let permission = fields.value(ClaudeStreamPermission.self, "request") {
            request = .canUseTool(permission)
        } else {
            request = .other(subtype: subtype, raw: inner)
        }
    }
}

/// Claude Code asks whether a tool may run, with `--permission-prompt-tool stdio`. AskUserQuestion asks its questions
/// this way too.
struct ClaudeStreamPermission: Sendable, Equatable, Decodable {
    var toolName: String
    var input: ClaudeStreamJSON
    var toolUseID: String?
    /// Rules that would allow the call from now on, as PermissionUpdate objects. Sent back as they are to remember one.
    var suggestions: [ClaudeStreamJSON]
    /// The path outside the allowed folders that made Claude Code ask.
    var blockedPath: String?
    var decisionReason: String?
    var title: String?
    var displayName: String?
    var description: String?
    /// The subagent that asks, nil for the main conversation.
    var agentID: String?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self)
        toolName = fields.string("tool_name") ?? ""
        input = fields.json("input") ?? .object([:])
        toolUseID = fields.string("tool_use_id")
        suggestions = fields.value([ClaudeStreamJSON].self, "permission_suggestions") ?? []
        blockedPath = fields.string("blocked_path")
        decisionReason = fields.string("decision_reason")
        title = fields.string("title")
        displayName = fields.string("display_name")
        description = fields.string("description")
        agentID = fields.string("agent_id")
    }

    /// AskUserQuestion's questions, empty for any other tool.
    var questions: [ClaudeStreamQuestion] {
        guard toolName == "AskUserQuestion" else { return [] }
        return input["questions"]?.array?.compactMap(ClaudeStreamQuestion.init) ?? []
    }
}

/// A model of `initialize`'s answer: an alias such as `opus` or `default`, the model it stands for, and the reasoning
/// efforts it takes.
struct ClaudeStreamModel: Sendable, Equatable {
    var value: String
    var resolved: String?
    var supportsEffort: Bool
    /// Least first, such as low, medium, high, xhigh and max.
    var levels: [String]

    init(value: String, resolved: String? = nil, supportsEffort: Bool, levels: [String]) {
        (self.value, self.resolved, self.supportsEffort, self.levels) = (value, resolved, supportsEffort, levels)
    }

    init?(_ json: ClaudeStreamJSON) {
        guard let value = json["value"]?.string else { return nil }
        self.init(value: value, resolved: json["resolvedModel"]?.string, supportsEffort: json["supportsEffort"]?.bool ?? false,
                  levels: json["supportedEffortLevels"]?.array?.compactMap(\.string) ?? [])
    }

    /// The model of these that `name` is: by its alias, by the model it stands for, then by that without the window's
    /// "[1m]". A name none of them is, is the default's.
    static func find(_ name: String, in models: [ClaudeStreamModel]) -> ClaudeStreamModel? {
        func bare(_ text: String) -> String { text.hasSuffix("[1m]") ? String(text.dropLast(4)) : text }
        return models.first { $0.value == name } ?? models.first { $0.resolved == name }
            ?? models.first { $0.resolved.map(bare) == bare(name) } ?? models.first { $0.value == "default" }
    }
}

/// One of AskUserQuestion's questions.
struct ClaudeStreamQuestion: Sendable, Equatable {
    struct Option: Sendable, Equatable {
        var label: String
        var description: String
    }
    /// The question, and the key its answer goes under.
    var question: String
    /// A short label, at most 12 characters.
    var header: String
    var options: [Option]
    var multiSelect: Bool

    init?(_ json: ClaudeStreamJSON) {
        guard let question = json["question"]?.string else { return nil }
        self.question = question
        header = json["header"]?.string ?? ""
        options = json["options"]?.array?.compactMap { option in
            option["label"]?.string.map { Option(label: $0, description: option["description"]?.string ?? "") }
        } ?? []
        multiSelect = json["multiSelect"]?.bool ?? false
    }
}

/// What fills the context window, by Claude Code's own count: its answer to the `get_context_usage` request, the parts
/// /context shows as a table. Recorded from Claude Code 2.1.353: `categories` (id, name, tokens, kind), `totalTokens`,
/// `maxTokens`, `percentage`, `autoCompactThreshold`, `model`, the skills and memory files and MCP tools one by one, and
/// `messageBreakdown`, the messages' tokens by what they are. Parts with nothing in them are left out, and so are the
/// messages: in 2.1.353 the request's `categories` and `totalTokens` leave them out, while /context counts them as a part
/// of its own (the sum of `messages`, so `total + messages.total` is the total /context says). A memory file came as
/// `{path, type: "Project", tokens}`, with a part `memory_files`; MCP tools were not recorded, and are read by `name`
/// and `serverName`.
struct ClaudeStreamContextUsage: Sendable, Equatable {
    struct Part: Sendable, Equatable {
        /// `system_prompt`, `system_tools`, `system_tools_deferred`, `mcp_tools`, `memory_files`, `skills`, `messages`,
        /// `autocompact_buffer`, `free_space`, and others a newer Claude Code adds.
        var id: String
        /// Claude Code's own name for it, as /context says it.
        var name: String
        var tokens: Int
        /// `used`, `deferred` (tools whose definitions load when they are needed), `buffer` (kept free for the automatic
        /// compaction) or `free`.
        var kind: String
    }
    /// One skill, memory file or MCP tool, by its name and what it takes.
    struct Entry: Sendable, Equatable {
        var name: String
        var tokens: Int
        /// Where it comes from: a skill's source (`built-in`, a plugin's), a memory file's kind, an MCP tool's server.
        var source: String?
    }
    /// The messages' tokens by what they are.
    struct Messages: Sendable, Equatable {
        var toolCalls: Int
        var toolResults: Int
        /// What Claude Code adds to the messages itself: reminders, a file an @-mention read, the skills' list.
        var attachments: Int
        var assistant: Int
        var user: Int
        /// What the conversation's own messages take, without what Claude Code adds to them: /context's Messages.
        var total: Int { toolCalls + toolResults + assistant + user }
    }
    var parts: [Part]
    /// What the conversation takes of the window now.
    var total: Int
    var window: Int
    var percentage: Double?
    /// Where the automatic compaction begins, in tokens, while it is on.
    var compactsAt: Int?
    var model: String?
    var skills: [Entry]
    var memoryFiles: [Entry]
    var mcpTools: [Entry]
    var messages: Messages?
    /// The whole answer, for what this does not read.
    var raw: ClaudeStreamJSON

    init?(_ json: ClaudeStreamJSON?) {
        guard let json, let categories = json["categories"]?.array, let total = json["totalTokens"]?.int?.asTokens, let window = json["maxTokens"]?.int?.asTokens else { return nil }
        parts = categories.compactMap { part in
            guard let id = part["id"]?.string, let tokens = part["tokens"]?.int?.asTokens else { return nil }
            return Part(id: id, name: part["name"]?.string ?? id, tokens: tokens, kind: part["kind"]?.string ?? "used")
        }
        self.total = total
        self.window = window
        percentage = json["percentage"]?.double
        compactsAt = json["isAutoCompactEnabled"]?.bool == false ? nil : json["autoCompactThreshold"]?.int?.asTokens
        model = json["model"]?.string
        func entries(_ list: ClaudeStreamJSON?, name: String, source: String) -> [Entry] {
            (list?.array ?? []).compactMap { entry in
                guard let label = entry[name]?.string ?? entry["name"]?.string, let tokens = entry["tokens"]?.int?.asTokens else { return nil }
                return Entry(name: label, tokens: tokens, source: entry[source]?.string)
            }
        }
        skills = entries(json["skills"]?["skillFrontmatter"], name: "name", source: "source")
        memoryFiles = entries(json["memoryFiles"], name: "path", source: "type")
        mcpTools = entries(json["mcpTools"], name: "name", source: "serverName")
        messages = json["messageBreakdown"].map { breakdown in
            func tokens(_ name: String) -> Int { (breakdown[name]?.int ?? 0).asTokens }
            return Messages(toolCalls: tokens("toolCallTokens"), toolResults: tokens("toolResultTokens"), attachments: tokens("attachmentTokens"),
                            assistant: tokens("assistantMessageTokens"), user: tokens("userMessageTokens"))
        }
        raw = json
    }
}

/// Claude Code's answer to a request of the app's, by the request's id.
struct ClaudeStreamControlResponse: Sendable, Equatable, Decodable {
    enum Outcome: Sendable, Equatable {
        /// Done, with what the request returns, such as `initialize`'s commands and models.
        case success(ClaudeStreamJSON?)
        case error(String)
    }
    var requestID: String
    var outcome: Outcome

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ClaudeStreamKey.self), response = fields.nested("response")
        requestID = response?.string("request_id") ?? ""
        if response?.string("subtype") == "error" {
            outcome = .error(response?.string("error") ?? "")
        } else {
            outcome = .success(response?.json("response"))
        }
    }
}

// MARK: What the app does not know

extension ClaudeStreamMessage {
    /// Messages, and `system` lines by their subtype, that the app knows of and shows nothing of.
    static let passed: Set<String> = [
        "auth_status", "command_lifecycle", "conversation_reset", "prompt_suggestion", "rate_limit_event", "tool_progress", "tool_use_summary",
        "system/commands_changed", "system/elicitation_complete", "system/files_persisted", "system/hook_progress", "system/hook_response",
        "system/hook_started", "system/local_command_output", "system/notification", "system/permission_denied", "system/session_state_changed",
        "system/session_title_changed", "system/background_tasks_changed", "system/task_notification", "system/task_progress", "system/task_started", "system/task_updated",
    ]

    /// The names of what the line has that the app does not know. The tools the API runs itself have a result block each,
    /// `web_search_tool_result`, whose end the engine shows.
    var unread: [ChatUnread.Name] {
        func blocks(_ content: [ClaudeStreamBlock]) -> [ChatUnread.Name] {
            content.compactMap { if case .unknown(let type, _) = $0, !type.hasSuffix("_tool_result") { .init(.content, type) } else { nil } }
        }
        switch self {
        case .unknown(let type, _): return Self.passed.contains(type) ? [] : [.init(.message, type)]
        case .system(let subtype, _): return Self.passed.contains("system/" + subtype) ? [] : [.init(.message, "system/" + subtype)]
        case .assistant(let message): return blocks(message.content)
        case .controlRequest(let request):
            if case .other(let subtype, _) = request.request { return [.init(.request, subtype)] }
        case .streamEvent(let partial):
            switch partial.event {
            case .unknown(let type, _): return [.init(.message, "stream_event/" + type)]
            case .blockStart(_, let block): return blocks([block])
            case .blockDelta(_, .unknown(let type, _)): return [.init(.content, type)]
            default: break
            }
        default: break
        }
        return []
    }
}
