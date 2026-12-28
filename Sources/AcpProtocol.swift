import Foundation

// The Agent Client Protocol (ACP, agentclientprotocol.com) as the harnesses that speak it write it: JSON-RPC 2.0, one
// message a line, over the program's standard input and output. Checked against what these wrote in the VM, recorded in
// Tests/Fixtures/acp: Copilot CLI 1.0.129, Qwen Code 0.30.3, Mistral Vibe 3.2.4, Oh My Pi 19.7.0, Goose 1.63.0,
// OpenCode 1.19.6 and Hermes Agent's adapter 1.0.4, all protocol version 1. Each says the parts of it that it has, and
// some send their own as well: vendor notifications, `_meta` and a field of Qwen Code's beside the outcome of a
// permission. What this does not know is passed over, and a line that is no JSON (OpenCode writes its log lines there)
// is not an error.

/// A JSON value, as the harnesses write it.
typealias AcpJSON = ClaudeStreamJSON

enum Acp {
    static let protocolVersion = 1
    /// The JSON-RPC code for a method the app does not have.
    static let notFound = -32601
    /// The answer to a request the agent no longer waits on (`$/cancel_request`).
    static let requestCancelled = -32800
    /// The protocol's `auth_required`: the agent is not signed in, and says so to `session/new`, `session/load` or a prompt.
    static let authRequired = -32000

    /// One line of the program's, read.
    enum Incoming: Equatable, Sendable {
        /// The answer to one of the app's requests, by its id: its result, or the error's words.
        case response(id: Int, Result<AcpJSON, Failure>)
        case notification(method: String, params: AcpJSON)
        /// A request of the agent's, which waits for the app's answer under its id, as the agent wrote it.
        case request(id: AcpJSON, method: String, params: AcpJSON)
        /// Not JSON-RPC, or an answer to nothing the app asked.
        case unreadable
    }
    struct Failure: Error, Equatable, Sendable {
        var code: Int
        var message: String
        /// What the error's data says, in words: its `details`, `message` or `error.message`, or the data itself.
        var details: String? = nil

        /// What went wrong, in words: the message, or the data's words where the message is only JSON-RPC's "Internal
        /// error", as the ACP library answers an error it did not expect, with the error's own words in the data
        /// (Qwen Code's when the model's server fails).
        var words: String? {
            let said = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if let details, !details.isEmpty, said.isEmpty || said.caseInsensitiveCompare("Internal error") == .orderedSame { return details }
            return said.isEmpty ? details : said
        }

        /// The request itself was turned down, and nothing of it was begun.
        var refuses: Bool { [-32600, Acp.notFound, -32602].contains(code) || message.contains("already has an active") }

        /// What it says for the chat: its words, and for `auth_required` words that say a sign-in (`ChatProblem.signsIn`)
        /// whatever the agent's own are, such as Mistral Vibe's "Sign in to Mistral to continue.", after the protocol's
        /// name for it.
        var said: String {
            let words = self.words ?? "Error \(code)"
            guard code == Acp.authRequired, !ChatProblem.signsIn(words) else { return words }
            return "Authentication required: " + words
        }

        static func details(_ data: AcpJSON?) -> String? {
            guard let data, data != .null else { return nil }
            let said = data["details"]?.string ?? data["message"]?.string ?? data["error"]?["message"]?.string ?? data["error"]?.string
            let words = (said ?? Acp.plain(data))?.trimmingCharacters(in: .whitespacesAndNewlines)
            return words?.isEmpty == false ? words : nil
        }
    }

    static func read(_ line: Data) -> Incoming {
        guard let value = try? JSONDecoder().decode(AcpJSON.self, from: ChatJSON.mended(line)), case .object = value else { return .unreadable }
        if let method = value["method"]?.string {
            let params = value["params"] ?? .object([:])
            if let id = value["id"], id != .null { return .request(id: id, method: method, params: params) }
            return .notification(method: method, params: params)
        }
        guard let id = value["id"]?.int else { return .unreadable }
        if let error = value["error"] {
            return .response(id: id, .failure(Failure(code: error["code"]?.int ?? 0, message: error["message"]?.string ?? "",
                                                      details: Failure.details(error["data"]))))
        }
        return .response(id: id, .success(value["result"] ?? .null))
    }

    /// A line the app writes, without its break.
    static func request(_ id: Int, _ method: String, _ params: AcpJSON) -> Data {
        line(["jsonrpc": .string("2.0"), "id": .number(Double(id)), "method": .string(method), "params": params])
    }
    static func notification(_ method: String, _ params: AcpJSON) -> Data {
        line(["jsonrpc": .string("2.0"), "method": .string(method), "params": params])
    }
    static func result(_ id: AcpJSON, _ result: AcpJSON) -> Data {
        line(["jsonrpc": .string("2.0"), "id": id, "result": result])
    }
    static func error(_ id: AcpJSON, code: Int, _ message: String) -> Data {
        line(["jsonrpc": .string("2.0"), "id": id, "error": .object(["code": .number(Double(code)), "message": .string(message)])])
    }
    private static func line(_ members: [String: AcpJSON]) -> Data { Data(AcpJSON.object(members).text.utf8) }

    // MARK: What the app says first

    /// `initialize`: the app reads no files and runs no terminals for the agent, so that the harness does both itself,
    /// under the same sandbox and network wiring as in its terminal.
    static func initialize(name: String, title: String, version: String) -> AcpJSON {
        .object(["protocolVersion": .number(Double(protocolVersion)),
                 "clientCapabilities": .object(["fs": .object(["readTextFile": .bool(false), "writeTextFile": .bool(false)]),
                                                "terminal": .bool(false)]),
                 "clientInfo": .object(["name": .string(name), "title": .string(title), "version": .string(version)])])
    }

    /// What the agent said it can do, in `initialize`'s answer.
    struct Agent: Equatable, Sendable {
        var name = ""
        var version = ""
        var load = false
        var resume = false
        var list = false
        var fork = false
        var images = false
        var context = false

        init() {}
        init(_ result: AcpJSON) {
            let can = result["agentCapabilities"] ?? .object([:])
            name = result["agentInfo"]?["title"]?.string ?? result["agentInfo"]?["name"]?.string ?? ""
            version = result["agentInfo"]?["version"]?.string ?? ""
            load = can["loadSession"]?.bool ?? false
            let sessions = can["sessionCapabilities"]
            resume = sessions?["resume"] != nil
            list = sessions?["list"] != nil
            fork = sessions?["fork"] != nil
            images = can["promptCapabilities"]?["image"]?.bool ?? false
            context = can["promptCapabilities"]?["embeddedContext"]?.bool ?? false
        }
    }

    // MARK: A session's options

    /// A select option of the session's (`configOptions`), with its category: mode, model, thought_level, or none.
    struct Option: Equatable, Sendable {
        struct Choice: Equatable, Sendable {
            var value: String
            var name: String
            var description: String?
        }
        var id: String
        var name: String
        var category: String?
        var current: String?
        var choices: [Choice]

        init?(_ value: AcpJSON) {
            guard let id = value["id"]?.string else { return nil }
            self.id = id
            name = value["name"]?.string ?? id
            category = value["category"]?.string
            current = value["currentValue"]?.string
            // The values may come in groups, each with its own `options`.
            let listed = (value["options"]?.array ?? []).flatMap { $0["value"] == nil ? $0["options"]?.array ?? [] : [$0] }
            choices = listed.compactMap { choice in
                guard let value = choice["value"]?.string else { return nil }
                return Choice(value: value, name: choice["name"]?.string ?? value, description: choice["description"]?.string)
            }
        }
    }

    /// What `session/new`, `session/load` or a `config_option_update` says of the session's modes, models and options.
    struct Offer: Equatable, Sendable {
        var modes: [Option.Choice] = []
        var mode: String?
        var models: [Option.Choice] = []
        var model: String?
        var options: [Option] = []

        init() {}
        init(_ result: AcpJSON) {
            if let modes = result["modes"] {
                self.modes = (modes["availableModes"]?.array ?? []).compactMap { mode in
                    guard let id = mode["id"]?.string else { return nil }
                    return Option.Choice(value: id, name: mode["name"]?.string ?? id, description: mode["description"]?.string)
                }
                mode = modes["currentModeId"]?.string
            }
            if let models = result["models"] {
                self.models = (models["availableModels"]?.array ?? []).compactMap { model in
                    guard let id = model["modelId"]?.string else { return nil }
                    return Option.Choice(value: id, name: model["name"]?.string ?? id, description: model["description"]?.string)
                }
                model = models["currentModelId"]?.string
            }
            options = (result["configOptions"]?.array ?? []).compactMap(Option.init)
        }

        /// The option of a category, the first of them.
        func option(_ category: String) -> Option? { options.first { $0.category == category } }
    }

    // MARK: What the agent says as it works

    /// A tool call's kind, in the app's words: deleting and moving are edits, thinking and switching modes neither.
    static func kind(_ word: String?) -> ChatToolCall.Kind? {
        switch word {
        case "read": .read
        case "edit", "delete", "move": .edit
        case "search": .search
        case "execute": .execute
        case "fetch": .fetch
        case "think", "switch_mode", "other": .other
        default: nil
        }
    }

    /// The kind a tool's name says, for an agent that calls every tool `other`, as Goose does ("shell", "read_image"):
    /// by the first of its words that says one.
    static func kind(named name: String) -> ChatToolCall.Kind {
        let words = name.lowercased().split { !$0.isLetter }.map(String.init)
        for word in words {
            for (kind, names) in kinds where names.contains(word) { return kind }
        }
        return .other
    }
    /// With the words a title leads with, as Copilot CLI's "Viewing /path" and "Editing /path" do.
    private static let kinds: [(ChatToolCall.Kind, Set<String>)] = [
        (.other, ["todo", "todowrite", "todoread", "todos", "plan", "think", "task", "question", "ask"]),
        (.execute, ["shell", "bash", "exec", "command", "terminal", "run", "sh", "zsh", "running", "executing"]),
        (.edit, ["write", "edit", "multiedit", "patch", "replace", "create", "delete", "move", "rename", "apply",
                 "writing", "editing", "patching", "replacing", "creating", "deleting", "moving", "renaming"]),
        (.search, ["grep", "glob", "search", "find", "list", "ls", "rg", "searching", "finding", "listing"]),
        (.fetch, ["fetch", "web", "http", "browse", "url", "curl", "fetching", "browsing"]),
        (.read, ["read", "view", "cat", "open", "image", "reading", "viewing", "opening"]),
    ]

    static func status(_ word: String?) -> ChatToolCall.Status? {
        switch word {
        case "pending": .pending
        case "in_progress": .running
        case "completed": .done
        case "failed": .failed
        default: nil
        }
    }

    static func stop(_ word: String?) -> ChatTurn.Stop {
        switch word {
        case "cancelled": .cancelled
        case "max_tokens", "max_turn_requests": .maxTokens
        case "refusal": .refusal
        default: .endTurn
        }
    }

    /// The text of content blocks: a tool call's `content`, whose blocks are `{type: content, content: {type: text}}`,
    /// or a message's own blocks. Diffs and terminals are not text.
    static func text(_ content: AcpJSON?) -> String? {
        var parts: [String] = []
        for block in content?.array ?? (content.map { [$0] } ?? []) {
            let inner = block["type"]?.string == "content" ? block["content"] : block
            if inner?["type"]?.string == "text", let text = inner?["text"]?.string { parts.append(text) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// The diffs among a tool call's content blocks. A diff without old text says the file is new only where it was
    /// known not to be there as the call began; `existed` says whether a file was, nil where that is not known, as for a
    /// relative path or a call replayed as a session loads. A file not known to be new may have been written over,
    /// and Revert File then leaves it. Empty old text is a file that was there and empty, unless it was known not to be there.
    static func diffs(_ content: AcpJSON?, existed: (String) -> Bool? = { _ in nil }) -> [DiffModel] {
        (content?.array ?? []).compactMap { block in
            guard block["type"]?.string == "diff", let path = block["path"]?.string, let new = block["newText"]?.string else { return nil }
            let there = existed(path)
            guard let old = block["oldText"]?.string else { return DiffModel.writing(new, path: path, existed: there) }
            if old.isEmpty { return DiffModel.writing(new, path: path, previous: there == false ? nil : "") }
            return DiffModel.replacing(old, with: new, path: path)
        }
    }

    static func locations(_ value: AcpJSON?) -> [ChatLocation]? {
        guard let list = value?.array else { return nil }
        return list.compactMap { place in place["path"]?.string.map { ChatLocation(path: $0, line: place["line"]?.int) } }
    }

    /// A plan's entries as the to-do list.
    static func todos(_ entries: AcpJSON?) -> [ChatTodo] {
        (entries?.array ?? []).compactMap { entry in
            guard let text = entry["content"]?.string ?? entry["text"]?.string ?? entry["title"]?.string else { return nil }
            let status: ChatTodo.Status = switch entry["status"]?.string {
            case "in_progress", "active": .active
            case "completed", "done": .done
            default: .pending
            }
            return ChatTodo(text: text, status: status)
        }
    }

    /// The commands an agent offers (`available_commands_update`), which it runs when a prompt begins with one, as
    /// its terminal does. Its model command opens the app's model menu, which changes the model the same way.
    static func commands(_ list: AcpJSON?) -> [ChatCommand] {
        var seen: Set<String> = []
        return (list?.array ?? []).compactMap { command in
            guard var name = command["name"]?.string?.trimmingCharacters(in: .whitespaces) else { return nil }
            if name.hasPrefix("/") { name.removeFirst() }
            guard !name.isEmpty, !name.contains(" "), seen.insert(name).inserted else { return nil }
            return ChatCommand(name: name, description: command["description"]?.string ?? "",
                               argumentHint: command["input"]?["hint"]?.string ?? "",
                               kind: name == "model" ? .app(.model) : .engine)
        }
    }

    /// A value as text for a tool card: a string as it is, anything else as JSON.
    static func plain(_ value: AcpJSON?) -> String? {
        guard let value, value != .null else { return nil }
        if let text = value.string { return text }
        if case .object(let members) = value, members.isEmpty { return nil }
        return value.text
    }

    /// What a tool's raw output says, for one that gives no text content: a string, or the text of an object's
    /// `content`, `output` or `stdout`.
    static func output(_ raw: AcpJSON?) -> String? {
        guard let raw, raw != .null else { return nil }
        if let text = raw.string { return text.isEmpty ? nil : text }
        for key in ["content", "output", "stdout", "result"] {
            if let text = raw[key]?.string, !text.isEmpty { return text }
        }
        return nil
    }
}
