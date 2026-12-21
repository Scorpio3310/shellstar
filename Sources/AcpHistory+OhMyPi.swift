import Foundation

extension AcpHistory {
    /// Oh My Pi's conversation: a JSONL file in its working folder's own folder (`PiStore.omp`), named by the time it
    /// began and its id, `<time>_<id>.jsonl`, looked for in the chat's folder first and then in any.
    static func omp(_ session: String, folder: String?, in root: URL) -> [ChatEvent]? {
        guard UUID(uuidString: session) != nil else { return nil }
        var places = (folder.map(Histories.spellings) ?? []).map { PiStore.omp.folderName($0) }
        for other in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where !places.contains(other) { places.append(other) }
        let ending = "_" + session + ".jsonl"
        let file = places.lazy.compactMap { place -> URL? in
            let inside = root.appendingPathComponent(place, isDirectory: true)
            return Histories.entries(in: inside) { $0.hasSuffix(ending) }.first?.url
        }.first
        guard let file, let read = ChatHistory.lines(of: file) else { return nil }
        return pi(read.lines, harness: "omp")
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
                built.result(id, output: texts(content), failed: message["isError"] as? Bool == true)
            default:
                break
            }
        }
        return built.end()
    }
}
