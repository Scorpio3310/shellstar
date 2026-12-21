import Foundation
import SQLite3

extension AcpHistory {
    /// OpenCode's conversation: its `message` rows (`OpenCodeStore.database`, OpenCode 1.19) and each message's `part`
    /// rows, oldest first. A person's message is its text parts, but those OpenCode made itself (`synthetic`); an
    /// assistant's has text, reasoning and "tool" parts, each a call with its state, input and output. A reply that was
    /// stopped carries a `MessageAbortedError`. Each message says when it was made and finished (`time`, milliseconds).
    static func opencode(_ session: String, at url: URL) -> [ChatEvent]? {
        guard OpenCodeStore.names(session) else { return nil }
        return Usage.consult(url) { database -> [ChatEvent]? in
            let message = Histories.columns(of: "message", in: database), part = Histories.columns(of: "part", in: database)
            guard message.isSuperset(of: ["id", "session_id", "time_created", "data"]),
                  part.isSuperset(of: ["id", "message_id", "data"]) else { return nil }
            let query = """
                SELECT m.id, m.data, p.data FROM message m LEFT JOIN part p ON p.message_id = m.id
                WHERE m.id IN (SELECT id FROM message WHERE session_id = ?1 ORDER BY time_created DESC, id DESC LIMIT \(rows))
                ORDER BY m.time_created, m.id, p.id
                """
            guard let found = Histories.rows(database, query, [session], { row -> (String, String?, String?)? in
                guard let id = Histories.text(row, 0) else { return nil }
                return (id, Histories.text(row, 1), Histories.text(row, 2))
            }) else { return nil }
            var built = Builder("opencode")
            var current: String?, info: [String: Any]?, typed: [String] = []
            // A message is said once its parts are all in.
            func said() {
                guard let info else { return }
                if info["role"] as? String == "user" { built.prompt(typed.joined(separator: "\n")) }
                if let model = info["modelID"] as? String, !model.isEmpty { built.model = model }
                if (info["error"] as? [String: Any])?["name"] as? String == "MessageAbortedError" { built.stopped() }
                let time = info["time"] as? [String: Any]
                built.at(epoch: time?["created"] as? Double)
                built.at(epoch: time?["completed"] as? Double)
            }
            for (id, data, piece) in found {
                if id != current {
                    said()
                    current = id
                    info = data.flatMap(object)
                    typed = []
                }
                guard let piece = piece.flatMap(object) else { continue }
                let user = info?["role"] as? String == "user"
                switch piece["type"] as? String {
                case "text":
                    guard piece["synthetic"] as? Bool != true, piece["ignored"] as? Bool != true, let text = piece["text"] as? String else { continue }
                    if user { typed.append(text) } else { built.text(text) }
                case "reasoning":
                    built.thinking(piece["text"] as? String)
                case "tool":
                    guard let call = piece["callID"] as? String, let name = piece["tool"] as? String else { continue }
                    let state = piece["state"] as? [String: Any], status = state?["status"] as? String
                    built.call(call, name: name, input: state?["input"])
                    if status == "completed" { built.result(call, output: state?["output"] as? String, failed: false) }
                    if status == "error" { built.result(call, output: state?["error"] as? String, failed: true) }
                default:
                    break
                }
            }
            said()
            return built.end()
        }
    }
}
