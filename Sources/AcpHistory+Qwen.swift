import Foundation

extension AcpHistory {
    /// Qwen Code's conversation: a JSONL file named by its id, in the `chats` folder of its working folder's own
    /// folder (`QwenStore`), looked for in the chat's folder first and then in any. Its records keep Gemini's shape: a
    /// "user" record that a person wrote (`real_user`), an "assistant" one whose parts are text, thoughts and calls, and
    /// a "tool_result" with the call's result, and a turn that was stopped or failed ends in a "turn_result" that says
    /// "cancelled" or "error". Each record says when it was written.
    static func qwen(_ session: String, folder: String?, in root: URL) -> [ChatEvent]? {
        guard UUID(uuidString: session) != nil else { return nil }
        let projects = root.appendingPathComponent("projects", isDirectory: true), name = session + ".jsonl"
        var places = (folder.map(Histories.spellings) ?? []).map(Sessions.folderName)
        for other in (try? fm.contentsOfDirectory(atPath: projects.path)) ?? [] where !places.contains(other) { places.append(other) }
        let file = places.lazy.map { projects.appendingPathComponent("\($0)/chats/\(name)") }.first { Histories.stamp($0) != nil }
        guard let file, let read = ChatHistory.lines(of: file) else { return nil }
        var built = Builder("qwen")
        for line in read.lines {
            guard let record = object(line), let type = record["type"] as? String else { continue }
            if let subtype = record["subtype"] as? String {
                let payload = record["systemPayload"] as? [String: Any], state = payload?["state"] as? String
                // The word that a task in the background is over, from which Qwen Code goes on by itself.
                if subtype == "notification", let told = payload?["displayText"] as? String, !told.isEmpty {
                    built.notice(told, warning: (payload?["backgroundTask"] as? [String: Any])?["status"] as? String == "failed")
                }
                // Written while a turn ran, and read after one of its steps.
                if subtype == "mid_turn_user_message", let words = payload?["displayText"] as? String { built.prompt(words, within: true) }
                if subtype == "turn_result" {
                    if state == "cancelled" { built.stopped() }
                    // A turn that failed, as the request to the model did: the words where Qwen kept them.
                    if state == "error" { built.failed(payload?["resultText"] as? String ?? payload?["error"] as? String) }
                    built.at(epoch: payload?["endedAt"] as? Double)
                }
                continue
            }
            let parts = (record["message"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            switch type {
            case "user":
                guard (record["provenance"] as? String ?? "real_user") == "real_user" else { continue }
                built.prompt(parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined(separator: "\n"))
            case "assistant":
                if let model = record["model"] as? String, !model.isEmpty { built.model = model }
                for part in parts {
                    if let call = part["functionCall"] as? [String: Any], let id = call["id"] as? String, let name = call["name"] as? String {
                        built.call(id, name: name, input: call["args"])
                    } else if part["thought"] as? Bool == true {
                        built.thinking(part["text"] as? String)
                    } else {
                        built.text(part["text"] as? String)
                    }
                }
            case "tool_result":
                guard let result = record["toolCallResult"] as? [String: Any], let id = result["callId"] as? String else { continue }
                let display = result["resultDisplay"]
                let response = parts.lazy.compactMap { ($0["functionResponse"] as? [String: Any])?["response"] as? [String: Any] }.first
                let output = display as? String ?? (display as? [String: Any])?["output"] as? String
                    ?? response?["output"] as? String ?? response?["error"] as? String
                built.result(id, output: output, failed: (result["status"] as? String).map { $0 != "success" } ?? false,
                             diff: (display as? [String: Any])?["fileDiff"] as? String)
            default:
                break
            }
            built.at(record["timestamp"] as? String)
        }
        return built.end()
    }
}
