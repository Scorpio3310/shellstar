import Foundation

extension AcpHistory {
    /// Oh My Pi's conversation: a JSONL file in its working folder's own folder (`PiStore.omp`), named by the time it
    /// began and its id, `<time>_<id>.jsonl`, looked for in the chat's folder first and then in any.
    static func omp(_ session: String, folder: String?, in root: URL) -> [ChatEvent]? {
        ompFile(session, folder: folder, in: root).flatMap { ChatHistory.lines(of: $0) }.map { pi($0.lines, harness: "omp") }
    }

    /// The engine's models that a conversation of Oh My Pi's ran on, in the order they came: each change of the model
    /// is a record ("shellstar/<model>"), and each reply says its own.
    static func ompModels(_ session: String, folder: String?, in root: URL) -> [String] {
        let own = Recipe.provider + "/"
        var models: [String] = []
        for line in ompFile(session, folder: folder, in: root).flatMap({ ChatHistory.lines(of: $0) })?.lines ?? [] {
            guard line.contains("\"model\""), let record = object(line) else { continue }
            var model: String?
            if record["type"] as? String == "model_change", let said = record["model"] as? String, said.hasPrefix(own) {
                model = String(said.dropFirst(own.count))
            } else if let message = record["message"] as? [String: Any], message["provider"] as? String == Recipe.provider {
                model = message["model"] as? String
            }
            if let model, !model.isEmpty, !models.contains(model) { models.append(model) }
        }
        return models
    }

    private static func ompFile(_ session: String, folder: String?, in root: URL) -> URL? {
        guard UUID(uuidString: session) != nil else { return nil }
        var places = (folder.map(Histories.spellings) ?? []).map { PiStore.omp.folderName($0) }
        for other in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where !places.contains(other) { places.append(other) }
        let ending = "_" + session + ".jsonl"
        return places.lazy.compactMap { place -> URL? in
            let inside = root.appendingPathComponent(place, isDirectory: true)
            return Histories.entries(in: inside) { $0.hasSuffix(ending) }.first?.url
        }.first
    }

    /// Pi's records, which Oh My Pi keeps as Pi does: a "message" record for each message of the conversation, the
    /// person's, the assistant's with its text, thinking and calls, and a "toolResult" for each call's result. An
    /// assistant's message that was stopped says "aborted".
    static func pi(_ lines: [Substring], harness: String) -> [ChatEvent] {
        var built = Builder(harness)
        for line in lines {
            guard line.contains("\"message\""), let record = object(line), record["type"] as? String == "message",
                  let message = record["message"] as? [String: Any] else { continue }
            let content = message["content"]
            // When it was: the record's moment, or the message's own in milliseconds.
            defer { if let at = record["timestamp"] as? String { built.at(at) } else { built.at(epoch: message["timestamp"] as? Double) } }
            switch message["role"] as? String {
            case "user":
                built.prompt(texts(content) ?? "")
            case "assistant":
                if let model = message["model"] as? String, !model.isEmpty { built.model = model }
                for part in content as? [[String: Any]] ?? [] {
                    switch part["type"] as? String {
                    case "text": built.text(part["text"] as? String)
                    case "thinking": built.thinking(part["thinking"] as? String)
                    case "toolCall":
                        guard let id = part["id"] as? String, let name = part["name"] as? String else { continue }
                        built.call(id, name: name, input: part["arguments"])
                    default: break
                    }
                }
                if message["stopReason"] as? String == "aborted" { built.stopped() }
            case "toolResult":
                guard let id = message["toolCallId"] as? String else { continue }
                built.result(id, output: texts(content), failed: message["isError"] as? Bool == true, diff: (message["details"] as? [String: Any])?["diff"] as? String)
            default:
                break
            }
        }
        return built.end()
    }
}
