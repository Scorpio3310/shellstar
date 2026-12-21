import Foundation
import SQLite3

extension AcpHistory {
    /// Hermes Agent's conversation: the rows of its `messages` table (`HermesStore.database`, schema 35), with those of
    /// the sessions it went on in after it compacted this one (`end_reason` "compression"), oldest first. An assistant's
    /// row holds its text, its reasoning and its calls (`tool_calls`, as OpenAI's API writes them), a "tool" row a
    /// call's result, and a reply that was stopped says "interrupted". The summary a compacted session begins with is
    /// Hermes's own, and is left out.
    static func hermes(_ session: String, at url: URL) -> [ChatEvent]? {
        guard HermesStore.names(session) else { return nil }
        return Usage.consult(url) { database -> [ChatEvent]? in
            let has = Histories.columns(of: "messages", in: database), sessions = Histories.columns(of: "sessions", in: database)
            guard has.isSuperset(of: ["id", "session_id", "role", "content"]) else { return nil }
            func column(_ name: String) -> String { has.contains(name) ? name : "NULL" }
            let lineage = sessions.isSuperset(of: ["id", "parent_session_id", "end_reason"]) ? """
                UNION SELECT child.id FROM lineage JOIN sessions parent ON parent.id = lineage.id
                JOIN sessions child ON child.parent_session_id = parent.id WHERE parent.end_reason = 'compression'
                """ : ""
            let own = has.contains("_compressed_summary") ? "AND _compressed_summary = 0" : ""
            let query = """
                WITH RECURSIVE lineage(id) AS (SELECT ?1 \(lineage))
                SELECT role, content, \(column("tool_calls")), \(column("tool_call_id")), \(column("finish_reason")),
                       \(column("reasoning")), \(column("reasoning_content"))
                FROM messages WHERE session_id IN (SELECT id FROM lineage) \(own) ORDER BY id DESC LIMIT \(rows)
                """
            typealias Row = (role: String, content: String?, calls: String?, call: String?, finish: String?, reasoning: String?)
            guard let found = Histories.rows(database, query, [session], { row -> Row? in
                guard let role = Histories.text(row, 0) else { return nil }
                return (role, Histories.text(row, 1), Histories.text(row, 2), Histories.text(row, 3), Histories.text(row, 4),
                        Histories.text(row, 5) ?? Histories.text(row, 6))
            }) else { return nil }
            var built = Builder("hermes")
            for row in found.reversed() {
                switch row.role {
                case "user":
                    // A prompt with a picture is a list of parts.
                    let content = row.content ?? ""
                    built.prompt(content.hasPrefix("[") ? texts(list(content)) ?? content : content)
                case "assistant":
                    built.thinking(row.reasoning)
                    built.text(row.content)
                    for call in list(row.calls) ?? [] {
                        let function = call["function"] as? [String: Any]
                        guard let id = call["id"] as? String ?? call["call_id"] as? String, let name = function?["name"] as? String else { continue }
                        built.call(id, name: name, input: function?["arguments"])
                    }
                    if row.finish == "interrupted" { built.stopped() }
                case "tool":
                    guard let id = row.call else { continue }
                    // A command's result is a JSON object of its output, its exit code and its error.
                    let result = row.content.flatMap(object)
                    let output = result.map { [$0["output"] as? String, $0["error"] as? String].compactMap { $0 }.joined(separator: "\n") }
                    let code = (result?["exit_code"] as? NSNumber)?.intValue
                    built.result(id, output: output ?? row.content, failed: code.map { $0 != 0 } ?? false)
                default:
                    break
                }
            }
            return built.end()
        }
    }
}
