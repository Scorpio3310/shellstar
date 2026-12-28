import Foundation
import SQLite3

extension AcpHistory {
    /// Whether the session, or the one that a compaction went on in, has a message of the person's with those words since then. Nil where it
    /// can't be told, as with `opencodeHas`.
    static func hermesHas(_ text: String, in session: String, since: Date, at url: URL) -> Bool? {
        Usage.consult(url) { database -> Bool? in
            guard Histories.columns(of: "messages", in: database).isSuperset(of: ["session_id", "role", "content", "timestamp"]) else { return nil }
            let next = Histories.columns(of: "sessions", in: database).isSuperset(of: ["id", "parent_session_id"]) ? " OR session_id IN (SELECT id FROM sessions WHERE parent_session_id = ?1)" : ""
            let query = """
                SELECT CAST(COUNT(*) AS TEXT), CAST(COALESCE(SUM(role = 'user' AND timestamp >= CAST(?2 AS REAL) AND instr(content, ?3) > 0), 0) AS TEXT)
                FROM messages WHERE session_id = ?1\(next)
                """
            guard let found = Histories.rows(database, query, [session, String(since.timeIntervalSince1970 - 1), text], { row -> (all: String, same: String)? in
                guard let all = Histories.text(row, 0), let same = Histories.text(row, 1) else { return nil }
                return (all, same)
            })?.first, found.all != "0" else { return nil }
            return found.same != "0"
        }
    }

    /// Hermes Agent's conversation: the rows of its `messages` table (`HermesStore.database`, schema 35), with those of
    /// the sessions it went on in after it compacted this one (`end_reason` "compression"), oldest first, as Hermes
    /// itself shows it (`_dedupe_display_generations` in its `_store/messages.py`). A compaction keeps the turns it takes
    /// out of the context (`compacted`) and copies the last ones, so each message shows once, in its first one's place;
    /// one that was undone, or whose newest copy was (neither `active` nor `compacted`), doesn't show. An assistant's
    /// row holds its text, its reasoning and its calls (`tool_calls`, as OpenAI's API writes them), a "tool" row a
    /// call's result, and a reply that was stopped says "interrupted". The summary a compacted session begins with is
    /// Hermes's own, and is left out.
    static func hermes(_ session: String, at url: URL) -> [ChatEvent]? {
        guard HermesStore.names(session) else { return nil }
        return Usage.consult(url) { database -> [ChatEvent]? in
            let has = Histories.columns(of: "messages", in: database), sessions = Histories.columns(of: "sessions", in: database)
            guard has.isSuperset(of: ["id", "session_id", "role", "content"]) else { return nil }
            func column(_ name: String) -> String { has.contains(name) ? name : "NULL" }
            // A session's children are also its subagents', its branches and what began after a reset, each marked so in
            // its `model_config` with this one's id (`_non_continuation_child_sql` in Hermes's `_schema_ddl.py`).
            let forks = sessions.contains("model_config") ? ["_delegate_from", "_branched_from", "_reset_from"].map {
                " AND COALESCE(json_extract(CASE WHEN json_valid(child.model_config) THEN child.model_config ELSE '{}' END, '$.\($0)'), '') != parent.id"
            }.joined() : ""
            let tools = sessions.contains("source") ? " AND COALESCE(child.source, '') != 'tool'" : ""
            let lineage = sessions.isSuperset(of: ["id", "parent_session_id", "end_reason"]) ? """
                UNION SELECT child.id FROM lineage JOIN sessions parent ON parent.id = lineage.id
                JOIN sessions child ON child.parent_session_id = parent.id WHERE parent.end_reason = 'compression'\(forks)\(tools)
                """ : ""
            var own = has.contains("_compressed_summary") ? " AND _compressed_summary = 0" : ""
            // A message for the model alone, which Hermes shows nobody.
            if has.contains("display_metadata") {
                own += " AND COALESCE(json_extract(CASE WHEN json_valid(display_metadata) THEN display_metadata ELSE '{}' END, '$.model_only'), 0) = 0"
            }
            let active = has.contains("active") ? "active" : "1", compacted = has.contains("compacted") ? "compacted" : "0"
            // The copies of a message have one identity, or, where Hermes has not written it, the same words at the same moment.
            let identity = column("display_identity")
            let same = (["role", "content", "timestamp", "tool_call_id", "tool_calls"].filter(has.contains) + (has.contains("timestamp") ? [] : ["id"]))
                .map { "CASE WHEN \(identity) IS NULL THEN \($0) END" }.joined(separator: ", ")
            let query = """
                WITH RECURSIVE lineage(id) AS (SELECT ?1 \(lineage)),
                copies AS (SELECT id, MIN(COALESCE(\(column("display_order")), id)) OVER same AS place,
                                  ROW_NUMBER() OVER (same ORDER BY \(active) DESC, id DESC) AS copy,
                                  FIRST_VALUE(\(active) = 1 OR \(compacted) = 1) OVER (same ORDER BY id DESC) AS kept
                           FROM messages WHERE session_id IN (SELECT id FROM lineage)\(own)
                           WINDOW same AS (PARTITION BY \(identity), \(same)))
                SELECT role, content, \(column("tool_calls")), \(column("tool_call_id")), \(column("finish_reason")),
                       \(column("reasoning")), \(column("reasoning_content"))
                FROM copies JOIN messages ON messages.id = copies.id WHERE copy = 1 AND kept ORDER BY place DESC, messages.id DESC LIMIT \(rows)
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
                    built.result(id, output: output ?? row.content, failed: code.map { $0 != 0 } ?? false,
                                 edited: result?["success"] as? Bool != false && (result?["error"] as? String)?.isEmpty != false)
                default:
                    break
                }
            }
            return built.end()
        }
    }
}
