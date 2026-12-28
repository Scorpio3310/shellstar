import Foundation
import SQLite3

extension AcpHistory {
    /// OpenCode's conversation: its `message` rows (`OpenCodeStore.database`, OpenCode 1.19) and each message's `part`
    /// rows, oldest first. A person's message is its text parts, but those OpenCode made itself (`synthetic`); an
    /// assistant's has text, reasoning and "tool" parts, each a call with its state, input and output. A reply that was
    /// stopped carries a `MessageAbortedError`. Each message says when it was made and finished (`time`, milliseconds).
    /// `agent`: the session is a subagent's, which `lives` while it is at work.
    static func opencode(_ session: String, at url: URL, agent: Bool = false, lives: Bool = false) -> [ChatEvent]? {
        guard OpenCodeStore.names(session) else { return nil }
        return Usage.consult(url) { database -> [ChatEvent]? in
            if OpenCodeStore.holds(session, in: database) { return agent ? nil : opencodeSecond(session, in: database) }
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
            var built = Builder("opencode", agent: agent, lives: lives)
            var current: String?, info: [String: Any]?, typed: [String] = []
            // A message is said once its parts are all in.
            func said() {
                guard let info else { return }
                if info["role"] as? String == "user" { built.prompt(typed.joined(separator: "\n")) }
                if let model = info["modelID"] as? String, !model.isEmpty { built.model = model }
                if let finish = info["finish"] as? String { built.finished(cut: finish == "length") }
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
                    if status == "running", lives { built.printed(call, (state?["metadata"] as? [String: Any])?["output"] as? String) }
                default:
                    break
                }
            }
            said()
            return built.end()
        }
    }

    /// The subagent that a call of the conversation's started, by its session: OpenCode 1 has it with the call from the moment it begins.
    static func opencodeAgent(of call: String, _ session: String, at url: URL) -> String? {
        guard OpenCodeStore.names(session) else { return nil }
        return Usage.consult(url) { database -> String? in
            guard Histories.columns(of: "part", in: database).isSuperset(of: ["session_id", "data"]) else { return nil }
            let query = "SELECT json_extract(data, '$.state.metadata.sessionId') FROM part WHERE session_id = ?1 AND json_valid(data) AND json_extract(data, '$.callID') = ?2 LIMIT 1"
            return Histories.rows(database, query, [session, call]) { Histories.text($0, 0) }?.first.flatMap { OpenCodeStore.names($0) ? $0 : nil }
        }
    }
    /// What an agent at work does by the newest parts of its session.
    enum Doing: Equatable, Sendable {
        case waits(Date?)
        case thinks, writes
        case runs(name: String, title: String)
    }
    static func opencodeDoing(_ session: String, at url: URL) -> Doing? {
        guard OpenCodeStore.names(session) else { return nil }
        return Usage.consult(url) { database -> Doing? in
            guard Histories.columns(of: "part", in: database).isSuperset(of: ["id", "session_id", "time_created", "data"]) else { return nil }
            let query = "SELECT data FROM part WHERE session_id = ?1 ORDER BY time_created DESC, id DESC LIMIT 24"
            guard let found = Histories.rows(database, query, [session], { Histories.text($0, 0) }) else { return nil }
            var waits: Doing?
            for part in found.lazy.compactMap(object) {
                let time = part["time"] as? [String: Any], state = part["state"] as? [String: Any]
                func date(_ value: Any?) -> Date? { (value as? Double).map { Date(timeIntervalSince1970: $0 / 1_000) } }
                switch part["type"] as? String {
                case "tool":
                    let status = state?["status"] as? String
                    // Of several at once one may still run where the newest is over.
                    if status == "running" || status == "pending" {
                        let name = part["tool"] as? String ?? "tool"
                        return .runs(name: name, title: title(name: name, state?["input"] as? [String: Any]))
                    }
                    waits = waits ?? .waits(date((state?["time"] as? [String: Any])?["end"]))
                case "reasoning", "text":
                    if let waits { return waits }
                    guard let time else { return .waits(nil) }
                    if time["end"] == nil { return part["type"] as? String == "text" ? .writes : .thinks }
                    return .waits(date(time["end"]))
                default: continue
                }
            }
            return waits ?? .waits(nil)
        }
    }
    /// Whether the session has a message with those words that was written down since then. Only that session's own parts are read, and the
    /// database is opened for reading alone. Nil where it can't be told: it can't be opened, has another shape, or doesn't know the session.
    static func opencodeHas(_ text: String, in session: String, since: Date, at url: URL) -> Bool? {
        Usage.consult(url) { database -> Bool? in
            guard Histories.columns(of: "part", in: database).isSuperset(of: ["session_id", "time_created", "data"]) else { return nil }
            let query = """
                SELECT CAST(COUNT(*) AS TEXT), CAST(COALESCE(SUM(time_created >= CAST(?2 AS INTEGER) AND json_valid(data) AND json_extract(data, '$.type') = 'text'
                AND json_extract(data, '$.text') = ?3), 0) AS TEXT) FROM part WHERE session_id = ?1
                """
            guard let found = Histories.rows(database, query, [session, String(Int((since.timeIntervalSince1970 - 1) * 1000)), text], { row -> (all: String, same: String)? in
                guard let all = Histories.text(row, 0), let same = Histories.text(row, 1) else { return nil }
                return (all, same)
            })?.first, found.all != "0" else { return nil }
            return found.same != "0"
        }
    }
    /// What changes with everything OpenCode writes down of a session: how many parts it has, and when the newest was written.
    static func opencodeStamp(_ session: String, at url: URL) -> String? {
        guard OpenCodeStore.names(session) else { return nil }
        return Usage.consult(url) { database -> String? in
            guard Histories.columns(of: "part", in: database).isSuperset(of: ["session_id", "time_updated"]) else { return nil }
            return Histories.rows(database, "SELECT CAST(COUNT(*) AS TEXT) || ' ' || CAST(COALESCE(MAX(time_updated), 0) AS TEXT) FROM part WHERE session_id = ?1", [session]) { Histories.text($0, 0) }?.first
        }
    }

    /// The same from version 2's tables (OpenCode 2.6.6): `session_message` rows by their `seq`, a "user" one with its text,
    /// an "assistant" one for each request to the model, with its parts in `session_part` by their `ordinal`, or in itself
    /// where it was brought over from version 1; and an "idle" one as the turn ends, which says how.
    private static func opencodeSecond(_ session: String, in database: OpaquePointer) -> [ChatEvent]? {
        let parted = Histories.columns(of: "session_part", in: database).isSuperset(of: ["message_id", "ordinal", "data"])
        let query = """
            SELECT m.id, m.type, m.data, \(parted ? "p.data" : "NULL") FROM session_message m
            \(parted ? "LEFT JOIN session_part p ON p.message_id = m.id" : "")
            WHERE m.id IN (SELECT id FROM session_message WHERE session_id = ?1 ORDER BY seq DESC LIMIT \(rows))
            ORDER BY m.seq\(parted ? ", p.ordinal" : "")
            """
        guard let found = Histories.rows(database, query, [session], { row -> (id: String, type: String, data: String?, part: String?)? in
            guard let id = Histories.text(row, 0), let type = Histories.text(row, 1) else { return nil }
            return (id, type, Histories.text(row, 2), Histories.text(row, 3))
        }) else { return nil }
        var built = Builder("opencode"), current: String?, info: [String: Any]?
        func add(_ piece: [String: Any]) {
            switch piece["type"] as? String {
            case "text": built.text(piece["text"] as? String)
            case "reasoning": built.thinking(piece["text"] as? String)
            case "tool":
                guard let call = piece["id"] as? String, let name = piece["name"] as? String else { return }
                let state = piece["state"] as? [String: Any], status = state?["status"] as? String
                built.call(call, name: name, input: state?["input"])
                let words = (state?["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
                if status == "completed" { built.result(call, output: words, failed: false) }
                if status == "error" {
                    built.result(call, output: (state?["error"] as? [String: Any])?["message"] as? String ?? words, failed: true)
                }
            default: break
            }
        }
        for row in found {
            if row.id != current {
                current = row.id
                info = row.data.flatMap(object)
                switch row.type {
                case "user":
                    if info?["synthetic"] as? Bool != true { built.prompt(info?["text"] as? String ?? "") }
                case "assistant":
                    if let model = (info?["model"] as? [String: Any])?["id"] as? String, !model.isEmpty { built.model = model }
                    if let finish = info?["finish"] as? String { built.finished(cut: finish == "length") }
                    for piece in info?["content"] as? [[String: Any]] ?? [] { add(piece) }
                case "idle":
                    // As the running chat has it, which version 2 also ends so when the person refuses a call.
                    if info?["outcome"] as? String == "interrupted" { built.stopped() }
                default: break
                }
                let time = info?["time"] as? [String: Any]
                built.at(epoch: time?["created"] as? Double)
                built.at(epoch: time?["completed"] as? Double)
            }
            if row.type == "assistant", let piece = row.part.flatMap(object) { add(piece) }
        }
        return built.end()
    }
}
