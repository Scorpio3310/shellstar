import Foundation

extension AcpHistory {
    /// Mistral Vibe's conversation: its folder in `unified` (`VibeStore.root`), a store of JSON files that its
    /// `CURRENT` file names the newest snapshot of (mistral.vibe.unified-session-store/v1, Mistral Vibe 3.2). The
    /// snapshot's manifest lists the chunks of its projection, files named by their SHA-256 that hold the entries the
    /// app shows: messages, and "effect" entries for the tools it ran, each with when it was made and last changed
    /// (`createdAt`, `updatedAt`, in milliseconds). What came after the snapshot, in its recovery journal, is not read: a
    /// conversation that ended has its last turn in the snapshot.
    static func vibe(_ session: String, in root: URL) -> [ChatEvent]? {
        guard UUID(uuidString: session) != nil else { return nil }
        let folder = root.appendingPathComponent("unified/\(session)", isDirectory: true)
        guard let current = Histories.object(at: folder.appendingPathComponent("CURRENT")),
              (current["session_id"] as? String).map({ $0 == session }) ?? true,
              let generation = current["generation"] as? String, ChatHistory.plain(generation),
              let manifest = Histories.object(at: folder.appendingPathComponent("generations/\(generation)/manifest.json")),
              let chunks = (manifest["projection_state"] as? [String: Any])?["chunks"] as? [String] else { return nil }
        var entries: [[String: Any]] = []
        for chunk in chunks {
            guard chunk.count == 64, chunk.unicodeScalars.allSatisfy({ ("0" ... "9").contains($0) || ("a" ... "f").contains($0) }),
                  let list = list(at: folder.appendingPathComponent("chunks/\(chunk).json")) else { return nil }
            entries += list
        }
        var built = Builder("vibe")
        for entry in entries {
            defer {
                built.at(epoch: entry["createdAt"] as? Double)
                built.at(epoch: entry["updatedAt"] as? Double)
            }
            switch entry["type"] as? String {
            case "message":
                let content = entry["content"]
                switch entry["role"] as? String {
                case "user":
                    built.prompt(texts(content) ?? "")
                case "assistant":
                    built.thinking(texts(content, type: "thinking", key: "thinking") ?? texts(content, type: "reasoning"))
                    built.text(texts(content))
                    if let outcome = entry["outcome"] as? [String: Any], outcome["type"] as? String == "discarded" { built.stopped() }
                default:
                    break
                }
            case "effect":
                guard let detail = entry["detail"] as? [String: Any], detail["kind"] as? String == "tool",
                      let id = entry["toolCallId"] as? String else { continue }
                let name = detail["toolName"] as? String ?? entry["title"] as? String ?? "tool"
                built.call(id, name: name, input: detail["input"])
                let state = entry["state"] as? [String: Any], status = state?["status"] as? String
                guard let status, status != "pending", status != "running" else { continue }
                // One that the person stopped with its turn: it has no result, and ends as the turn does.
                if status == "cancelled" { built.stopped(); continue }
                let output = state?["output"] as? [String: Any], structured = output?["structured_content"] as? [String: Any]
                let said = [structured?["stdout"] as? String, structured?["stderr"] as? String].compactMap { $0 }.filter { !$0.isEmpty }
                let text = said.isEmpty ? texts(output?["content"]) : said.joined(separator: "\n")
                built.result(id, output: text, failed: status == "failed" || output?["type"] as? String == "error")
            default:
                break
            }
        }
        return built.end()
    }
}
