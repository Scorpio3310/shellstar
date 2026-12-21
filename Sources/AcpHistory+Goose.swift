import Foundation
import SQLite3

extension AcpHistory {
    /// Goose's conversation: the rows of its `messages` table (`GooseStore.database`), oldest first, each a list of
    /// parts (`content_json`, Goose 1.63). A person's message is its text parts; a "toolRequest" part is a call and a
    /// "toolResponse" part, in a message of the user's, its result. Goose adds a message of its own to each prompt, the
    /// turn's context (`<turn-context>`), and asks for confirmations in messages of their own: those are left out.
    static func goose(_ session: String, at url: URL) -> [ChatEvent]? {
        guard GooseStore.names(session) else { return nil }
        return Usage.consult(url) { database -> [ChatEvent]? in
            let has = Histories.columns(of: "messages", in: database)
            guard has.isSuperset(of: ["id", "session_id", "role", "content_json"]) else { return nil }
            // When each message was, in seconds, where the table has it.
            let when = has.contains("created_timestamp") ? "created_timestamp" : "NULL"
            let query = "SELECT role, content_json, \(when) FROM messages WHERE session_id = ?1 ORDER BY id DESC LIMIT \(rows)"
            guard let found = Histories.rows(database, query, [session], { row -> (String, [[String: Any]], Double?)? in
                guard let role = Histories.text(row, 0), let parts = list(Histories.text(row, 1)) else { return nil }
                return (role, parts, sqlite3_column_type(row, 2) == SQLITE_NULL ? nil : sqlite3_column_double(row, 2))
            }) else { return nil }
            var built = Builder("goose")
            for (role, parts, time) in found.reversed() {
                defer { built.at(epoch: time) }
                for part in parts {
                    switch part["type"] as? String {
                    case "text":
                        guard let text = part["text"] as? String else { continue }
                        if role == "user" { built.prompt(gooseTyped(text)) } else { built.text(text) }
                    case "thinking":
                        built.thinking(part["thinking"] as? String)
                    case "toolRequest":
                        let value = (part["toolCall"] as? [String: Any])?["value"] as? [String: Any]
                        guard let id = part["id"] as? String, let name = value?["name"] as? String else { continue }
                        built.call(id, name: name, input: value?["arguments"])
                    case "toolResponse":
                        guard let id = part["id"] as? String else { continue }
                        let result = part["toolResult"] as? [String: Any], value = result?["value"] as? [String: Any]
                        let output = texts(value?["content"]) ?? (value?["error"] as? String) ?? (result?["error"] as? String)
                        built.result(id, output: output, failed: result?["status"] as? String == "error" || value?["isError"] as? Bool == true)
                    default:
                        break
                    }
                }
            }
            return built.end()
        }
    }

    /// A message of the person's without the turn's context that Goose put in it.
    static func gooseTyped(_ text: String) -> String {
        var text = text
        while let start = text.range(of: "<turn-context>") {
            let end = text.range(of: "</turn-context>", range: start.upperBound ..< text.endIndex)?.upperBound ?? text.endIndex
            text.removeSubrange(start.lowerBound ..< end)
        }
        return text
    }
}
