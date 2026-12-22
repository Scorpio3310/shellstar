import Foundation

// What the app writes to Claude Code's standard input with `--input-format stream-json`: one JSON object a line. The
// shapes are the Agent SDKs' (see ClaudeStreamMessage.swift): the user message of SDKUserMessage, the control requests
// of SDKControlRequest, and a can_use_tool answer framed as the Python SDK frames it.

/// A message of the person's: text and images.
struct ClaudeStreamPrompt: Sendable, Equatable {
    /// When a message sent during a turn reaches the model: `now`, `next` or `later` (SDKUserMessage's `priority`).
    enum Priority: String, Sendable { case now, next, later }
    var text: String
    var images: [ClaudeStreamImage] = []
    var sessionID: String? = nil
    /// An id of the app's, which the echoed message and the turn's result (`user_message_uuids`) carry back.
    var uuid: String? = nil
    var priority: Priority? = nil
}

/// A request of the app's to the running Claude Code. Claude Code answers each with a `control_response` of its id.
enum ClaudeStreamControl: Sendable, Equatable {
    /// The first request of a session, before any message: Claude Code answers with its commands, models and account.
    case initialize
    /// Ends the turn that runs. The turn ends with an `error_during_execution` result. With `cancelQueued` the messages
    /// that wait to go into the turn, or to be the next one, go too, and the answer lists them (`cancelled`): without it
    /// Claude Code starts on them as soon as the turn has stopped. Only where `system/init` lists the capability
    /// `interrupt_cancel_queued_v1`.
    case interrupt(cancelQueued: Bool)
    /// Nil goes back to the default model.
    case setModel(String?)
    case setPermissionMode(ClaudeStreamPermissionMode)
    /// What fills the context window, by Claude Code's own count: the parts /context shows (see ClaudeStreamContextUsage).
    case contextUsage
    /// The reasoning effort for the next requests to the model, one of the model's `supportedEffortLevels` in
    /// `initialize`'s answer, as `--effort` sets it at the start (the `apply_flag_settings` request). Nil goes back to
    /// the default. Claude Code answers success to a level it does not have as well, and keeps the one before. A level alone
    /// turns ultracode off, so `ultracode` says it again where it is on (2.1.353).
    case effort(String?, ultracode: Bool = false)
    /// Ultracode on or off from the next message on. The effort stays (since 2.1.284).
    case ultracode(Bool)
    /// What Claude Code runs with now, from every place its settings come from. `applied` says the model and the effort of
    /// the next request, `effort` null for a model that takes none, and of ultracode whether it is on and can be. Nothing else of the answer is read: it holds the
    /// person's settings.
    case settings
    /// Puts the files back as they were at the person's message with this id, from the copies Claude Code keeps with
    /// `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING`. With `dryRun` it only says what would change: `canRewind`,
    /// `filesChanged`, `insertions` and `deletions`.
    case rewindFiles(String, dryRun: Bool)
    /// Takes the conversation back to before the person's message with this id: it and all after it go. Answers
    /// `rewound` and the message's words, `prefillText`.
    case rewindConversation(String)
    /// Any other request, by its subtype, with its fields: `get_settings`, `mcp_status`, `mcp_toggle`, `rename_session`.
    case other(String, [String: ClaudeStreamJSON] = [:])
}

/// The app's answer to a can_use_tool request.
enum ClaudeStreamPermissionAnswer: Sendable, Equatable {
    /// The tool runs with this input: the one asked about, or one the person changed. `remember` holds suggestions of
    /// the request's, sent back so that Claude Code does not ask again for calls like this one.
    case allow(input: ClaudeStreamJSON, remember: [ClaudeStreamJSON])
    /// The tool does not run, and the model reads the message. `interrupt` ends the turn as well.
    case deny(message: String, interrupt: Bool)
}

extension ClaudeStreamPermission {
    /// Lets the call run, with its own input unless another is given. Claude Code before 2.1.207 refused an allow without
    /// an input, so one is always sent.
    func allow(_ changed: ClaudeStreamJSON? = nil, remember: [ClaudeStreamJSON] = []) -> ClaudeStreamPermissionAnswer {
        .allow(input: changed ?? input, remember: remember)
    }

    /// Refuses the call. Without a message, the model reads the words the Python SDK sends.
    func deny(_ message: String = "", interrupt: Bool = false) -> ClaudeStreamPermissionAnswer {
        let words = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return .deny(message: words.isEmpty ? "Permission to use \(toolName) has been denied." : message, interrupt: interrupt)
    }

    /// What Claude Code's own answer says for a question the person skipped, with the annotation `unanswered: skipped`.
    static let skipped = "[No preference]"

    /// Answers AskUserQuestion: for each question's text the labels the person chose, or the words they typed. Several
    /// labels go as one text, joined with ", ", which the docs allow for a question with more than one choice. A
    /// question with nothing, or none in `answers`, is skipped as Claude Code skips one: "[No preference]" and the
    /// annotation `unanswered: skipped`. The model reads "The user skipped question 2; a skip is not a yes." then, and
    /// "The user did not answer the questions." when all are skipped; an empty answer alone would read as no question.
    func answer(_ answers: [String: [String]]) -> ClaudeStreamPermissionAnswer {
        var input = input.object ?? [:]
        var said: [String: ClaudeStreamJSON] = [:], notes = input["annotations"]?.object ?? [:]
        let asked = questions.map(\.question)
        for question in asked + answers.keys.filter({ !asked.contains($0) }).sorted() {
            let words = (answers[question] ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if words.isEmpty {
                said[question] = .string(Self.skipped)
                var note = notes[question]?.object ?? [:]
                note["unanswered"] = .string("skipped")
                notes[question] = .object(note)
            } else {
                said[question] = .string(words.joined(separator: ", "))
            }
        }
        input["answers"] = .object(said)
        if !notes.isEmpty { input["annotations"] = .object(notes) }
        return .allow(input: .object(input), remember: [])
    }

    /// Answers AskUserQuestion with a reply of the person's own in place of its choices: `response`, which the model reads
    /// as "The user responded: …". It reads nothing of `answers` then (2.1.354), so what they had ticked is written before
    /// their words, and stands in `answers` for Claude Code's records.
    func reply(_ words: String, with ticked: [[String]]) -> ClaudeStreamPermissionAnswer {
        var input = input.object ?? [:]
        let chosen = ChatAnswers.chosen(questions.map(\.question), ticked)
        input["answers"] = .object(Dictionary(chosen.map { ($0.question, .string($0.answer)) }, uniquingKeysWith: { first, _ in first }))
        input["response"] = .string(ChatAnswers.said(words, with: chosen))
        return .allow(input: .object(input), remember: [])
    }
    /// The reply of a message with files, which goes into the turn beside the answer.
    static let beside = "My answer is in the message that comes with this."
}

/// One line the app writes to Claude Code.
enum ClaudeStreamInput: Sendable, Equatable {
    case user(ClaudeStreamPrompt)
    case control(requestID: String, ClaudeStreamControl)
    /// The answer to Claude Code's can_use_tool request of this id.
    case permission(requestID: String, ClaudeStreamPermissionAnswer)
    /// An error for a request of Claude Code's that the app does not handle, so that Claude Code does not wait for it.
    case refusal(requestID: String, error: String)

    var json: ClaudeStreamJSON {
        switch self {
        case .user(let prompt):
            var content: ClaudeStreamJSON = .string(prompt.text)
            if !prompt.images.isEmpty {
                var parts: [ClaudeStreamJSON] = prompt.text.isEmpty ? [] : [.object(["type": .string("text"), "text": .string(prompt.text)])]
                for image in prompt.images {
                    parts.append(.object(["type": .string("image"), "source": .object([
                        "type": .string("base64"), "media_type": .string(image.mediaType), "data": .string(image.data),
                    ])]))
                }
                content = .array(parts)
            }
            var line: [String: ClaudeStreamJSON] = [
                "type": .string("user"),
                "message": .object(["role": .string("user"), "content": content]),
                "parent_tool_use_id": .null,
            ]
            if let session = prompt.sessionID { line["session_id"] = .string(session) }
            if let uuid = prompt.uuid { line["uuid"] = .string(uuid) }
            if let priority = prompt.priority { line["priority"] = .string(priority.rawValue) }
            return .object(line)
        case .control(let id, let control):
            let request: [String: ClaudeStreamJSON] = switch control {
            // The Python SDK sends `hooks` as null when it has none.
            case .initialize: ["subtype": .string("initialize"), "hooks": .null]
            case .interrupt(false): ["subtype": .string("interrupt")]
            case .interrupt(true): ["subtype": .string("interrupt"), "cancel_queued": .bool(true)]
            case .setModel(let model): ["subtype": .string("set_model"), "model": model.map { .string($0) } ?? .null]
            case .setPermissionMode(let mode): ["subtype": .string("set_permission_mode"), "mode": .string(mode.rawValue)]
            case .contextUsage: ["subtype": .string("get_context_usage")]
            case .effort(let level, let ultracode):
                ["subtype": .string("apply_flag_settings"), "settings": .object(["effortLevel": level.map { .string($0) } ?? .null]
                    .merging(ultracode ? ["ultracode": .bool(true)] : [:]) { own, _ in own })]
            case .ultracode(let on): ["subtype": .string("apply_flag_settings"), "settings": .object(["ultracode": .bool(on)])]
            case .settings: ["subtype": .string("get_settings")]
            case .rewindFiles(let message, let dryRun): ["subtype": .string("rewind_files"), "user_message_id": .string(message), "dry_run": .bool(dryRun)]
            case .rewindConversation(let message): ["subtype": .string("rewind_conversation"), "target_message_uuid": .string(message)]
            case .other(let subtype, let fields): fields.merging(["subtype": .string(subtype)]) { _, own in own }
            }
            return .object(["type": .string("control_request"), "request_id": .string(id), "request": .object(request)])
        case .permission(let id, let answer):
            var response: [String: ClaudeStreamJSON]
            switch answer {
            case .allow(let input, let remember):
                response = ["behavior": .string("allow"), "updatedInput": input]
                if !remember.isEmpty { response["updatedPermissions"] = .array(remember) }
            case .deny(let message, let interrupt):
                response = ["behavior": .string("deny"), "message": .string(message)]
                if interrupt { response["interrupt"] = .bool(true) }
            }
            return .object(["type": .string("control_response"), "response": .object([
                "subtype": .string("success"), "request_id": .string(id), "response": .object(response),
            ])])
        case .refusal(let id, let error):
            return .object(["type": .string("control_response"), "response": .object([
                "subtype": .string("error"), "request_id": .string(id), "error": .string(error),
            ])])
        }
    }

    /// The line as it is written: compact JSON and a newline.
    var line: Data { Data((json.text + "\n").utf8) }
}

/// Ids for the app's control requests, in the Python SDK's form: `req_1_` and eight hex digits.
struct ClaudeStreamRequestIDs: Sendable {
    private var count = 0

    mutating func next() -> String {
        count += 1
        return "req_\(count)_" + String(format: "%08x", UInt32.random(in: .min ... .max))
    }
}
