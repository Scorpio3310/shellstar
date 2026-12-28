import Foundation
import SQLite3
import Synchronization

/// The earlier conversations of a harness in a folder, as the harness itself records them.
/// Claude Code keeps a transcript per conversation, which `Sessions` reads. Codex, OpenCode, Hermes
/// Agent and Goose each keep a database, and the others a file or a folder per conversation (see
/// Histories+Harnesses.swift). All of it is theirs: it is only read, nothing is written and nothing
/// leaves the Mac. The layouts are internal to each program, so every lookup tolerates a table,
/// a column or a field that is missing, and then shows less or nothing.
enum Histories {
    /// The harnesses whose records the launcher can read. OpenClaw is not among them: it keeps its
    /// sessions per agent, and nothing in them says which folder one ran in.
    static let readable: Set<String> = ["claude", "codex", "opencode", "hermes", "pi", "vibe", "copilot", "qwen", "omp", "goose"]
    /// Those of them for which the launcher can also tell which conversation a running chat is (see `Harness.reportsSession`).
    static let identified: Set<String> = ["claude", "codex", "opencode"]
    /// And the ones whose running conversation is found for Resume and a move only: nothing else is read of theirs.
    static let found: Set<String> = identified.union(["pi", "qwen"])
    /// The harnesses that say themselves which process has which conversation. The others' is taken to be the one that
    /// changed last in the folder, which is right only while no second chat of theirs is there (`PickerState.sole`).
    static let exact: Set<String> = ["claude", "codex", "qwen"]

    /// A harness's conversations in a folder, newest first, each marked as that harness's.
    static func list(_ tool: String, for path: String) -> [Chat] {
        let found: [Chat] = switch tool {
        case "claude": Sessions.list(for: path)
        case "codex": CodexStore.list(for: path)
        case "opencode": OpenCodeStore.list(for: path)
        case "hermes": HermesStore.list(for: path)
        case "pi": PiStore.pi.list(for: path)
        case "omp": ([nil] + Fence.chats("omp", in: path).map(Optional.some)).flatMap { PiStore.omp.list(for: path, in: $0) }.sorted { $0.time > $1.time }
        case "qwen": QwenStore.list(for: path)
        case "copilot": CopilotStore.list(for: path)
        case "vibe": VibeStore.list(for: path)
        case "goose": GooseStore.list(for: path)
        default: []
        }
        return found.map { var chat = $0; chat.harness = tool; return chat }
    }

    /// Where the records are read: one reader at a time, on a queue of its own. A reader waits on files and databases,
    /// and on the concurrency pool, whose threads are few, it would keep them from the work that waits for them, such
    /// as the browser's answers to the chats (`BrowserControl`).
    nonisolated static let queue = DispatchQueue(label: "shellstar.histories", qos: .userInitiated)
    /// Runs a reader on that queue. Nil when the task that asked was cancelled before the reader began, which then
    /// does not run: a list asked for again, for another folder, does not wait for the readers of the one before.
    /// A reader that has begun runs to its end.
    static func reading<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T? {
        let cancelled = Flag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<T?, Never>) in
                queue.async { done.resume(returning: cancelled.isSet ? nil : work()) }
            }
        } onCancel: {
            cancelled.set()
        }
    }
    /// A flag that is set once, from any thread.
    final class Flag: Sendable {
        private let value = Mutex(false)
        var isSet: Bool { value.withLock { $0 } }
        func set() { value.withLock { $0 = true } }
    }

    /// The ways one folder may be written in somebody else's records: as it was opened, as the
    /// file system resolves it, and with its accents composed either way.
    static func spellings(_ path: String) -> [String] {
        var paths = [path]
        if let real = realpath(path, nil) {
            paths.append(String(cString: real))
            free(real)
        }
        var all: [String] = []
        for item in paths {
            // Swift takes the two ways of composing an accent for one text. A database compares bytes.
            for form in [item, item.precomposedStringWithCanonicalMapping, item.decomposedStringWithCanonicalMapping]
            where !all.contains(where: { $0.utf8.elementsEqual(form.utf8) }) { all.append(form) }
        }
        return all
    }

    /// Whether a project's folder can be followed to where it really is. A harness that names a record's place after the folder names
    /// it after that. With a link on the way to a disk that is away the place isn't known, and of what isn't found there nothing is
    /// known to be gone.
    static func leads(_ path: String) -> Bool {
        guard let real = realpath(path, nil) else { return false }
        free(real)
        return true
    }
    /// Whether a place is there and can't be looked into.
    static func shut(_ place: URL) -> Bool { access(place.path, F_OK) == 0 && access(place.path, R_OK | X_OK) != 0 }

    // MARK: Reading a database that belongs to another program

    /// The columns a table has. Empty when the table is not there.
    static func columns(of table: String, in database: OpaquePointer) -> Set<String> {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        // The name is one of this file's own words, never anything that was read.
        guard sqlite3_prepare_v2(database, "PRAGMA table_info(\(table))", -1, &statement, nil) == SQLITE_OK else { return [] }
        var names = Set<String>()
        while sqlite3_step(statement) == SQLITE_ROW {
            if let name = sqlite3_column_text(statement, 1) { names.insert(String(cString: name)) }
        }
        return names
    }
    /// Runs a query with text values bound to `?1`, `?2` and so on, and hands each row to `read`.
    /// Nil when the query cannot be prepared or does not run to its end.
    static func rows<Row>(_ database: OpaquePointer, _ query: String, _ values: [String],
                          _ read: (OpaquePointer) -> Row?) -> [Row]? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        // SQLite copies the text, so it need not outlive the call.
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient) == SQLITE_OK else { return nil }
        }
        var result: [Row] = []
        var code = sqlite3_step(statement)
        while code == SQLITE_ROW {
            if let row = read(statement) { result.append(row) }
            code = sqlite3_step(statement)
        }
        return code == SQLITE_DONE ? result : nil
    }
    static func text(_ statement: OpaquePointer, _ column: Int32) -> String? {
        guard sqlite3_column_type(statement, column) == SQLITE_TEXT, let value = sqlite3_column_text(statement, column) else { return nil }
        return String(cString: value)
    }
    static func number(_ statement: OpaquePointer, _ column: Int32) -> Int64? {
        sqlite3_column_type(statement, column) == SQLITE_INTEGER ? sqlite3_column_int64(statement, column) : nil
    }
    /// `?1, ?2, …` for a list of values.
    static func marks(_ count: Int, from first: Int = 1) -> String {
        (first ..< first + count).map { "?\($0)" }.joined(separator: ", ")
    }
    /// A name from a record somebody else wrote, as far as it can be shown: one short word of plain characters.
    static func word(_ value: Any?, limit: Int) -> String {
        guard let text = value as? String, !text.isEmpty, text.count <= limit,
              text.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 32 && $0.value < 127 }) else { return "" }
        return text
    }
}

/// Codex's conversations. It lists them in `~/.codex/state_<n>.sqlite`, one row a conversation, and
/// writes each to a "rollout" file under `~/.codex/sessions`. `CODEX_HOME` moves the folder.
enum CodexStore {
    private static let cache = Mutex<[String: (time: Date, size: Int, facts: ChatFacts)]>([:])

    static var root: URL {
        let custom = env["CODEX_HOME"].flatMap { $0.isEmpty ? nil : ($0 as NSString).expandingTildeInPath }
        return custom.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? homeURL.appendingPathComponent(".codex", isDirectory: true)
    }
    /// The list of conversations. Its name carries the number of its layout, and the highest is the one in use.
    static func database(in root: URL = CodexStore.root) -> URL? {
        let names = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        let numbered = names.compactMap { name -> (Int, String)? in
            guard name.hasPrefix("state_"), name.hasSuffix(".sqlite"), let number = Int(name.dropFirst(6).dropLast(7)) else { return nil }
            return (number, name)
        }
        return numbered.max { $0.0 < $1.0 }.map { root.appendingPathComponent($0.1) }
    }

    /// The conversations that were started in a terminal in this folder, newest first. Like Codex's
    /// own list, without the archived ones, the ones a helper ran, and `codex exec` runs.
    static func list(for path: String, in root: URL = CodexStore.root) -> [Chat] {
        guard let url = database(in: root) else { return [] }
        let folders = Histories.spellings(path)
        struct Row { var chat: Chat; var rollout: String? }
        let found: [Row] = Usage.consult(url) { database in
            let has = Histories.columns(of: "threads", in: database)
            guard has.isSuperset(of: ["id", "cwd", "updated_at"]) else { return nil }
            func column(_ name: String) -> String { has.contains(name) ? name : "NULL" }
            var wanted = ["cwd IN (\(Histories.marks(folders.count)))"]
            if has.contains("archived") { wanted.append("archived = 0") }
            if has.contains("source") { wanted.append("source = 'cli'") }
            if has.contains("attached_thread_parent_id") { wanted.append("attached_thread_parent_id IS NULL") }
            let query = """
                SELECT id, \(column("name")), \(column("title")), \(column("preview")), \(column("first_user_message")),
                       \(column("model")), \(column("git_branch")), \(column("rollout_path")), \(column("updated_at_ms")), updated_at
                FROM threads WHERE \(wanted.joined(separator: " AND "))
                ORDER BY COALESCE(\(column("updated_at_ms")), updated_at * 1000) DESC LIMIT \(Sessions.limit)
                """
            return Histories.rows(database, query, folders) { row in
                guard let id = Histories.text(row, 0), UUID(uuidString: id) != nil else { return nil }
                // The name someone gave it or Codex made up, else how it began.
                guard let title = (1 ... 4).lazy.compactMap({ Sessions.tidy(Histories.text(row, $0)) }).first else { return nil }
                let moment = Histories.number(row, 8).map { Double($0) / 1000 } ?? Histories.number(row, 9).map(Double.init) ?? 0
                guard moment > 0 else { return nil }
                var chat = Chat(id: id, title: title, time: Date(timeIntervalSince1970: moment))
                chat.model = Histories.word(Histories.text(row, 5), limit: 120)
                chat.branch = Sessions.tidy(Histories.text(row, 6)) ?? ""
                return Row(chat: chat, rollout: Histories.text(row, 7))
            }
        } ?? []
        return found.map { row in
            var chat = row.chat
            // How large the conversation is now is in its own file, with the newest reply.
            if let file = row.rollout.flatMap({ rollout($0, in: root) }), let facts = facts(in: file) {
                chat.tokens = facts.tokens
                if chat.model.isEmpty { chat.model = facts.model }
            }
            return chat
        }
    }

    /// A conversation's file, when the path is one inside Codex's own folder, however that folder is written.
    static func rollout(_ path: String, in root: URL = CodexStore.root) -> URL? {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard path.hasPrefix("/"), url.pathExtension == "jsonl" else { return nil }
        let sessions = root.appendingPathComponent("sessions", isDirectory: true).standardizedFileURL.path
        let inside = Histories.spellings(sessions).contains { url.path.hasPrefix($0 + "/") }
        return inside ? url : nil
    }
    /// The conversation a file is of: Codex ends the file's name with the conversation's id. A conversation that went back
    /// to an earlier message goes on in a new file, whose name has an id of its own after the conversation's:
    /// `rollout-<time>-<conversation>_<file>.jsonl` (`thread/revert`, Codex 0.179).
    static func id(of rollout: URL) -> String? {
        let name = rollout.deletingPathExtension().lastPathComponent.prefix { $0 != "_" }
        guard name.hasPrefix("rollout-"), name.count > 36 else { return nil }
        let id = String(name.suffix(36))
        return UUID(uuidString: id) != nil ? id : nil
    }

    /// The conversation that the Codex under a chat's shell writes right now. Codex says nowhere
    /// which process has which conversation, but it holds the conversation's file open for as long
    /// as it writes to it, and the system says which files a process has open. Nil when no Codex
    /// runs there or it has not begun a conversation yet.
    static func session(of leader: ProcessEntry, in root: URL = CodexStore.root,
                        files: (pid_t) -> [String] = ProcessTree.files) -> String? {
        let table = ProcessTree.table()
        guard table.contains(leader) else { return nil }
        var open: [String] = []
        for process in ProcessTree.members(of: leader.pid, in: table) {
            for path in files(process.pid) where path.hasSuffix(".jsonl") {
                if let id = rollout(path, in: root).flatMap(id(of:)), !open.contains(id) { open.append(id) }
            }
        }
        guard open.count > 1 else { return open.first }
        // A conversation's helpers have files of their own. The list says which one someone began in the terminal.
        guard let url = database(in: root) else { return nil }
        let main: [String]? = Usage.consult(url) { database in
            let has = Histories.columns(of: "threads", in: database)
            guard has.isSuperset(of: ["id", "created_at"]) else { return nil }
            var wanted = ["id IN (\(Histories.marks(open.count)))"]
            if has.contains("source") { wanted.append("source = 'cli'") }
            if has.contains("attached_thread_parent_id") { wanted.append("attached_thread_parent_id IS NULL") }
            return Histories.rows(database, "SELECT id FROM threads WHERE \(wanted.joined(separator: " AND ")) ORDER BY created_at DESC, id DESC", open) {
                Histories.text($0, 0)
            }
        }
        return main?.first
    }
    /// The newest reply of one conversation, by its id. Nil when the list does not have it or it has no turn yet.
    static func facts(of session: String, in root: URL = CodexStore.root) -> ChatFacts? {
        rollout(of: session, in: root).flatMap(facts(in:))
    }

    /// The newest reply in a conversation's file: the model and effort of its turn, and what the
    /// conversation took of the context window with it. Nil until there is a turn.
    /// A file that has not changed since the last look is not read again.
    static func facts(in url: URL) -> ChatFacts? {
        guard let values = try? fm.attributesOfItem(atPath: url.path), let time = values[.modificationDate] as? Date,
              let size = values[.size] as? Int, size > 0 else { return nil }
        if let known = cache.withLock({ $0[url.path] }), known.time == time, known.size == size { return known.facts }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { return nil }
        let recent = max(data.startIndex, data.endIndex - (4 << 20)) ..< data.endIndex
        let turn = Sessions.record("turn_context", in: data, range: recent, newest: true)?["payload"] as? [String: Any]
        let count = event("token_count", in: data, range: recent)
        guard turn != nil || count != nil else { return nil }
        var facts = ChatFacts(model: Histories.word(turn?["model"], limit: 120), effort: Histories.word(turn?["effort"], limit: 16))
        if let last = (count?["info"] as? [String: Any])?["last_token_usage"] as? [String: Any] {
            facts.tokens = max(0, (last["total_tokens"] as? NSNumber)?.intValue ?? 0)
        }
        cache.withLock {
            if $0.count > 128 { $0.removeAll() }
            $0[url.path] = (time, size, facts)
        }
        return facts
    }
    /// The newest event of one kind. Codex wraps its events: the kind is one level down, in the payload.
    static func event(_ kind: String, in data: Data, range: Range<Data.Index>) -> [String: Any]? {
        let needle = Data(("\"type\":\"" + kind + "\"").utf8)
        var range = range
        for _ in 0 ..< 48 {
            guard let hit = data.range(of: needle, options: .backwards, in: range) else { return nil }
            let from = data[data.startIndex ..< hit.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
            let to = data[hit.upperBound ..< data.endIndex].firstIndex(of: 0x0A) ?? data.endIndex
            if to - from <= 4 << 20, let object = try? JSONSerialization.jsonObject(with: Data(data[from ..< to])) as? [String: Any],
               object["type"] as? String == "event_msg", let payload = object["payload"] as? [String: Any],
               payload["type"] as? String == kind { return payload }
            range = range.lowerBound ..< max(range.lowerBound, from)
            if range.isEmpty { return nil }
        }
        return nil
    }
}

/// OpenCode's conversations, which it keeps in one database: `~/.local/share/opencode/opencode.db`.
/// `XDG_DATA_HOME` moves `~/.local/share`. The same file holds OpenCode's accounts and credentials.
/// Nothing here asks for those tables. Version 1 keeps its conversations in `session`, their messages in `message` and
/// `part`; version 2 (2.6.6), which takes over the same file, in `session_v2`, `session_message` and `session_part`.
enum OpenCodeStore {
    /// The tables of conversations the database has, version 2's first: one of version 1's that is in both is version 2's.
    static func tables(in database: OpaquePointer) -> [String] {
        ["session_v2", "session"].filter { Histories.columns(of: $0, in: database).isSuperset(of: ["id", "directory", "title", "time_updated"]) }
    }
    /// What the tables of conversations say, each asked with `ask`, a conversation once. Nil where there is none, or one
    /// can't be read.
    static func gathered<Found>(in database: OpaquePointer, id: (Found) -> String, _ ask: (String, Set<String>) -> [Found]?) -> [Found]? {
        let tables = tables(in: database)
        guard !tables.isEmpty else { return nil }
        var found: [Found] = [], seen: Set<String> = []
        for table in tables {
            guard let rows = ask(table, Histories.columns(of: table, in: database)) else { return nil }
            found += rows.filter { seen.insert(id($0)).inserted }
        }
        return found
    }

    static var database: URL {
        let custom = env["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
        let data = custom.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? homeURL.appendingPathComponent(".local/share", isDirectory: true)
        return data.appendingPathComponent("opencode/opencode.db")
    }
    /// Whether this could be OpenCode's name for a conversation: `ses_` and then letters and digits.
    static func names(_ id: String) -> Bool {
        id.hasPrefix("ses_") && (8 ... 64).contains(id.count) && id.dropFirst(4).unicodeScalars.allSatisfy {
            ("a" ... "z").contains($0) || ("A" ... "Z").contains($0) || ("0" ... "9").contains($0)
        }
    }

    /// The conversations that were started in this folder, newest first. Without the archived ones
    /// and the ones a helper of another conversation ran.
    static func list(for path: String) -> [Chat] {
        // The project's kept chats have a database of their own (`Fence.chats`).
        ([database] + Fence.chats("opencode", in: path)).flatMap { list(for: path, at: $0) }.sorted { $0.time > $1.time }
    }
    static func list(for path: String, at url: URL) -> [Chat] {
        let folders = Histories.spellings(path)
        return Usage.consult(url) { database -> [Chat]? in
            let all = gathered(in: database, id: \Chat.id) { table, has -> [Chat]? in
                var wanted = ["directory IN (\(Histories.marks(folders.count)))"]
                if has.contains("parent_id") { wanted.append("parent_id IS NULL") }
                if has.contains("time_archived") { wanted.append("time_archived IS NULL") }
                let query = """
                    SELECT id, title, time_updated, \(has.contains("model") ? "model" : "NULL") FROM \(table)
                    WHERE \(wanted.joined(separator: " AND ")) ORDER BY time_updated DESC LIMIT \(Sessions.limit)
                    """
                return Histories.rows(database, query, folders) { row -> Chat? in
                    guard let id = Histories.text(row, 0), names(id), let moment = Histories.number(row, 2), moment > 0 else { return nil }
                    var chat = Chat(id: id, title: Sessions.tidy(Histories.text(row, 1)) ?? "Untitled chat",
                                    time: Date(timeIntervalSince1970: Double(moment) / 1000))
                    // The model is a small record of its own: `{"id": …, "providerID": …}`.
                    if let record = Histories.text(row, 3).flatMap({ try? JSONSerialization.jsonObject(with: Data($0.utf8)) }) as? [String: Any] {
                        chat.model = Histories.word(record["id"] ?? record["modelID"], limit: 120)
                    }
                    return chat
                }
            }
            guard var chats = all.map({ Array($0.sorted { $0.time > $1.time }.prefix(Sessions.limit)) }) else { return nil }
            for index in chats.indices {
                guard let facts = facts(of: chats[index].id, in: database) else { continue }
                chats[index].tokens = facts.tokens
                if chats[index].model.isEmpty { chats[index].model = facts.model }
            }
            return chats
        } ?? []
    }

    /// The newest reply of a conversation: its model, and what the conversation took of the context
    /// window with it. Nil when it has no reply, or the messages are kept another way.
    static func facts(of session: String, in database: OpaquePointer) -> ChatFacts? {
        guard names(session) else { return nil }
        // The newest few messages are enough: a reply is at most a prompt away from the end.
        var query = "SELECT data, 0 FROM message WHERE session_id = ?1 ORDER BY time_created DESC LIMIT 12"
        if holds(session, in: database) {
            query = "SELECT data, type = 'assistant' FROM session_message WHERE session_id = ?1 ORDER BY seq DESC LIMIT 12"
        } else {
            guard Histories.columns(of: "message", in: database).isSuperset(of: ["session_id", "time_created", "data"]) else { return nil }
        }
        let replies = Histories.rows(database, query, [session]) { row -> ChatFacts? in
            guard let text = Histories.text(row, 0), text.utf8.count <= 1 << 20,
                  let record = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  record["role"] as? String == "assistant" || Histories.number(row, 1) == 1, let tokens = record["tokens"] as? [String: Any] else { return nil }
            func count(_ value: Any?) -> Int { max(0, (value as? NSNumber)?.intValue ?? 0) }
            let cache = tokens["cache"] as? [String: Any]
            // What the reply read and wrote. A reply that was cut off before it counted says nothing.
            let whole = count(tokens["input"]) + count(tokens["output"]) + count(tokens["reasoning"]) + count(cache?["read"]) + count(cache?["write"])
            let total = max(count(tokens["total"]), whole)
            guard total > 0 else { return nil }
            return ChatFacts(model: Histories.word(record["modelID"] ?? (record["model"] as? [String: Any])?["id"], limit: 120), tokens: total)
        }
        return replies?.first
    }
    /// Whether the conversation is one of version 2's, whose messages are in `session_message`.
    static func holds(_ session: String, in database: OpaquePointer) -> Bool {
        guard Histories.columns(of: "session_v2", in: database).contains("id"),
              Histories.columns(of: "session_message", in: database).isSuperset(of: ["id", "session_id", "type", "seq", "data"]) else { return false }
        return Histories.rows(database, "SELECT 1 FROM session_v2 WHERE id = ?1", [session]) { _ in true }?.isEmpty == false
    }
    /// Whether the newest reply of a conversation stopped at its limit of tokens. Version 1's agent says only that its turn
    /// ended; version 2 has the model go on by itself, and may stop there all the same.
    static func cut(_ session: String, in folder: String) -> Bool {
        (Fence.chats("opencode", in: folder) + [database]).lazy.compactMap { cut(session, at: $0) }.first ?? false
    }
    /// Nil where the database does not have the conversation.
    static func cut(_ session: String, at url: URL) -> Bool? {
        guard names(session) else { return nil }
        return Usage.consult(url) { database -> Bool? in
            let second = holds(session, in: database)
            guard second || Histories.columns(of: "message", in: database).isSuperset(of: ["id", "session_id", "time_created", "data"]) else { return nil }
            let query = second ? "SELECT data FROM session_message WHERE session_id = ?1 AND type = 'assistant' ORDER BY seq DESC LIMIT 1"
                : "SELECT data FROM message WHERE session_id = ?1 ORDER BY time_created DESC, id DESC LIMIT 1"
            guard let newest = Histories.rows(database, query, [session], { Histories.text($0, 0) })?.first else { return nil }
            return AcpHistory.object(newest)?["finish"] as? String == "length"
        }
    }
    static func facts(of session: String) -> ChatFacts? {
        ([database] + Fence.chats("opencode")).lazy.compactMap { facts(of: session, at: $0) }.first
    }
    static func facts(of session: String, at url: URL) -> ChatFacts? {
        Usage.consult(url) { facts(of: session, in: $0) }
    }
    /// Whether the database has the conversation.
    static func has(_ session: String, at url: URL) -> Bool {
        guard names(session) else { return false }
        return Usage.consult(url) { database in
            gathered(in: database, id: \String.self) { table, _ in
                Histories.rows(database, "SELECT id FROM \(table) WHERE id = ?1", [session]) { Histories.text($0, 0) }
            }.map { !$0.isEmpty }
        } ?? false
    }
    /// The conversation that changed last in a folder since a moment, which is when a chat's shell
    /// began (in microseconds, as the system counts). OpenCode says nowhere which process has which
    /// conversation, so this is asked only for a folder in which one OpenCode chat runs, and it
    /// is that chat's as long as no OpenCode outside the launcher works in the same folder.
    /// Nil until the chat has written to a conversation.
    static func session(in folder: String, since started: Int64) -> String? {
        // A kept chat writes only to its own database, which nothing else writes to.
        (Fence.chats("opencode", in: folder) + [database]).lazy.compactMap { session(in: folder, since: started, at: $0) }.first
    }
    static func session(in folder: String, since started: Int64, at url: URL) -> String? {
        guard started > 0 else { return nil }
        let folders = Histories.spellings(folder)
        // Milliseconds here. Two seconds allow for clocks that are read at different moments.
        let earliest = started / 1000 - 2000
        let found: [String]? = Usage.consult(url) { database in
            gathered(in: database, id: \String.self) { table, has in
                var wanted = ["directory IN (\(Histories.marks(folders.count)))", "time_updated >= \(earliest)"]
                if has.contains("parent_id") { wanted.append("parent_id IS NULL") }
                if has.contains("time_archived") { wanted.append("time_archived IS NULL") }
                return Histories.rows(database, "SELECT id FROM \(table) WHERE \(wanted.joined(separator: " AND ")) ORDER BY time_updated DESC LIMIT 8", folders) {
                    Histories.text($0, 0).flatMap { names($0) ? $0 : nil }
                }
            }
        }
        return found?.first
    }
}
