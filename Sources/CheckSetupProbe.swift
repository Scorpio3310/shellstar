import Foundation

/// Check Setup's one request to the model: does a tool call come back as one?
///
/// A harness acts only on the tool calls the engine reads out of the model's reply. When the engine does not read them,
/// because its chat template or parser does not fit the model, the call arrives as text and the harness does nothing.
/// The test sends one short request with a single test tool, through the same API the project's harness uses, and looks
/// for the call in the answer. It sends a fixed prompt and nothing of the person's, and it is sent only for a model that
/// is loaded already, so that the check never loads one by itself.
enum ToolProbe {
    /// The way of asking that a harness uses.
    enum Route: String, Sendable {
        case messages = "/v1/messages", responses = "/v1/responses", chat = "/v1/chat/completions"
    }
    struct Request: Equatable, Sendable {
        /// The engine's address without `/v1`.
        var base: String
        var key: String
        /// A custom endpoint on another computer, which the person has confirmed chats may go to.
        var remote = false
        var route: Route
        var model: String
        var patience: TimeInterval = ToolProbe.patience
    }
    enum Result: Equatable, Sendable {
        /// The engine read a call to the test tool, with arguments that are JSON.
        case called
        /// The call is in the reply's text: the engine did not read it as one.
        case text
        /// The engine read a call, but not one a harness could use. The words say why.
        case malformed(String)
        /// No call and no sign of one.
        case noCall
        /// The reply reached its limit before any call.
        case truncated
        /// An error, with its HTTP status and what the engine said, cut short.
        case refused(Int, String)
        case timeout
        case unreachable
    }

    static let tool = "shellstar_check"
    static let prompt = "This is a test of tool calls. Call the \(tool) tool once, with word set to \"ready\". Do not write anything else."
    static let description = "Confirms that tool calls work. Call it when you are asked to."
    /// The most a reply may write: enough for a model that thinks before it calls.
    static let limit = 1024
    static let patience: TimeInterval = 60

    /// Which API the harness's requests go to on this engine. Codex takes only the Responses API, Claude Code only
    /// Anthropic's Messages API. Copilot CLI uses the Responses API where the engine answers it, as oMLX does.
    static func route(for tool: String, kind: EngineKind, wires: Recipe.Wires = .all) -> Route {
        switch tool {
        case "claude": .messages
        case "codex": .responses
        case "copilot": kind == .omlx || wires.contains(.responses) ? .responses : .chat
        default: .chat
        }
    }

    static func body(_ route: Route, model: String) -> Data {
        let schema: [String: Any] = ["type": "object", "properties": ["word": ["type": "string"]], "required": ["word"]]
        let request: [String: Any]
        switch route {
        case .messages:
            request = ["model": model, "max_tokens": limit, "stream": false,
                       "messages": [["role": "user", "content": prompt]],
                       "tools": [["name": tool, "description": description, "input_schema": schema]],
                       "tool_choice": ["type": "auto"]]
        case .responses:
            request = ["model": model, "max_output_tokens": limit, "stream": false, "store": false, "input": prompt,
                       "tools": [["type": "function", "name": tool, "description": description, "parameters": schema]],
                       "tool_choice": "auto"]
        case .chat:
            request = ["model": model, "max_tokens": limit, "stream": false,
                       "messages": [["role": "user", "content": prompt]],
                       "tools": [["type": "function", "function": ["name": tool, "description": description, "parameters": schema]]],
                       "tool_choice": "auto"]
        }
        return (try? JSONSerialization.data(withJSONObject: request, options: [.sortedKeys])) ?? Data()
    }

    /// What an answer says. Only the shape of the reply and the tool's name are looked at.
    static func read(_ route: Route, code: Int, data: Data) -> Result {
        guard code == 200 else { return .refused(code, words(data)) }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .malformed("its answer is not JSON") }
        var calls: [(name: String, arguments: Any?)] = [], texts: [String] = [], cut = false
        switch route {
        case .messages:
            for case let block as [String: Any] in json["content"] as? [Any] ?? [] {
                switch block["type"] as? String {
                case "tool_use": calls.append((block["name"] as? String ?? "", block["input"]))
                case "text": texts.append(block["text"] as? String ?? "")
                default: break
                }
            }
            cut = json["stop_reason"] as? String == "max_tokens"
        case .responses:
            for case let item as [String: Any] in json["output"] as? [Any] ?? [] {
                switch item["type"] as? String {
                case "function_call": calls.append((item["name"] as? String ?? "", item["arguments"]))
                case "message":
                    for case let part as [String: Any] in item["content"] as? [Any] ?? [] { texts.append(part["text"] as? String ?? "") }
                default: break
                }
            }
            cut = json["status"] as? String == "incomplete"
        case .chat:
            let choice = (json["choices"] as? [Any])?.first as? [String: Any]
            let message = choice?["message"] as? [String: Any]
            for case let call as [String: Any] in message?["tool_calls"] as? [Any] ?? [] {
                let function = call["function"] as? [String: Any]
                calls.append((function?["name"] as? String ?? "", function?["arguments"]))
            }
            texts.append(message?["content"] as? String ?? "")
            cut = choice?["finish_reason"] as? String == "length"
        }
        if let call = calls.first {
            guard call.name == tool else { return .malformed("it named a tool that was not offered") }
            // An object as it is, or a string that must read as one.
            if call.arguments is [String: Any] { return .called }
            if let text = call.arguments as? String, let inner = text.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: inner)) is [String: Any] { return .called }
            return .malformed("its arguments are not valid JSON")
        }
        // The marks the common chat templates write a call with, or the call's JSON itself.
        let said = texts.joined(separator: "\n"), tight = said.filter { !$0.isWhitespace }
        if ["<tool_call", "<function", "[TOOL_CALLS]", "<|tool_call"].contains(where: said.contains)
            || tight.contains("\"name\":\"\(tool)\"") { return .text }
        return cut ? .truncated : .noCall
    }

    /// What an error answer says, in one short line: OpenAI's and Anthropic's `error.message`, or FastAPI's `detail`.
    static func words(_ data: Data) -> String {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let said = (json?["error"] as? [String: Any])?["message"] as? String ?? json?["error"] as? String ?? json?["detail"] as? String ?? ""
        let line = said.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.controlCharacters)).filter { !$0.isEmpty }
            .joined(separator: " ")
        return line.count > 160 ? line.prefix(159) + "…" : line
    }

    /// What came of the test, how long the answer took, and how many tokens it was, where the engine says.
    struct Answer: Equatable, Sendable {
        var result: Result
        var seconds = 0.0
        var written: Int?
        /// Tokens a second, the short prompt's reading among them. Nil for an answer too short to tell.
        var speed: Double? {
            guard let written, written >= 12, seconds > 0.02 else { return nil }
            return Double(written) / seconds
        }
    }

    /// Sends the test through the engine's own loopback link, and reads the answer.
    static func send(_ request: Request) async -> Result { await ask(request).result }
    static func ask(_ request: Request) async -> Answer {
        guard let link = ServerLink(base: URL(string: request.base), token: request.key, wait: request.patience, total: request.patience,
                                    remote: request.remote) else { return Answer(result: .unreachable) }
        defer { link.close() }
        let clock = SuspendingClock(), began = clock.now
        do {
            let (code, data) = try await link.send(request.route.rawValue, method: "POST", body: body(request.route, model: request.model))
            return Answer(result: read(request.route, code: code, data: data), seconds: BenchRunner.seconds(clock.now - began), written: written(data))
        } catch {
            return Answer(result: (error as? URLError)?.code == .timedOut ? .timeout : .unreachable, seconds: BenchRunner.seconds(clock.now - began))
        }
    }
    /// The tokens a reply says it wrote: `completion_tokens` of chat completions, `output_tokens` of the two others.
    static func written(_ data: Data) -> Int? {
        let usage = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["usage"] as? [String: Any]
        return usage?["completion_tokens"] as? Int ?? usage?["output_tokens"] as? Int
    }

    /// Where the test goes for an engine: oMLX's address and key from its settings, as `omlx-cli` reads them, and for the
    /// others the address and key the app's own recipes give a harness. Nil when that cannot be told.
    static func request(for engine: any Engine, tool: String, model: String) -> Request? {
        if engine.kind == .omlx {
            guard let settings = try? LocalSettings.load(), ServerLink.loopback(settings.host) else { return nil }
            return Request(base: settings.address, key: settings.token, route: route(for: tool, kind: .omlx), model: model)
        }
        guard let target = engine.target else { return nil }
        return Request(base: target.base, key: target.key, remote: !engine.local,
                       route: route(for: tool, kind: engine.kind, wires: target.wires), model: model)
    }
}

/// The version an engine says it is, where it says it: oMLX in `/api/status`, Ollama in `/api/version`.
enum EngineVersion {
    static func read(_ engine: any Engine) async -> String? {
        let link: ServerLink?, endpoint: String
        switch engine.kind {
        case .omlx:
            guard let settings = try? LocalSettings.load() else { return nil }
            link = ServerLink(settings, wait: 2, total: 3)
            endpoint = "/api/status"
        case .ollama:
            guard let ollama = engine as? OllamaEngine else { return nil }
            link = ServerLink(base: ollama.base, token: ollama.token, wait: 2, total: 3)
            endpoint = "/api/version"
        case .endpoint: return nil
        }
        guard let link else { return nil }
        defer { link.close() }
        guard let (code, data) = try? await link.send(endpoint), code == 200 else { return nil }
        return read(data)
    }
    /// The `version` field, when it looks like one.
    static func read(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var text = json["version"] as? String else { return nil }
        if text.hasPrefix("v") { text.removeFirst() }
        guard (1 ... 32).contains(text.count), text.first?.isNumber == true,
              text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-+".contains($0)) }) else { return nil }
        return text
    }
}
