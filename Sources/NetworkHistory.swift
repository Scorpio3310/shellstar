import Foundation
import SQLite3

/// The chats' connections on disk, for the Network History window: for each chat its project, harness, model and
/// engine, and for each connection its host, address, port, program chain, cause, bytes and times. Never what was
/// sent or received, no header and no path: a tool call's URL or command, which the window shows while the chat
/// runs, is not kept.
///
/// Raw connections are kept 30 days, at most 5,000 a chat (past that, a count and bytes per host), and day totals
/// per harness, project, cause and host for 12 months. The file stays under 50 MB: past that the oldest chats'
/// connections go first. It is written in the background and read on demand; every call is safe from any thread.
final class NetworkHistory: @unchecked Sendable {
    /// Where the history is, unless `SHELLSTAR_NETWORK_HISTORY` names another file.
    static var standardFile: URL {
        if let named = env["SHELLSTAR_NETWORK_HISTORY"], named.hasPrefix("/") { return URL(fileURLWithPath: named) }
        #if TESTING
        // The checks never touch the person's own history.
        return fm.temporaryDirectory.appendingPathComponent("shellstar-network-\(getpid())/network.sqlite")
        #else
        return homeURL.appendingPathComponent("Library/Application Support/Shellstar/network.sqlite")
        #endif
    }
    /// Clear Network History while the history is not open: the file goes.
    static func remove(_ file: URL = standardFile) {
        for name in [file.path, file.path + "-journal", file.path + "-wal", file.path + "-shm"] { try? fm.removeItem(atPath: name) }
    }
    static let rawDays = 30
    static let dailyMonths = 12

    let file: URL
    /// Raw connections kept for one chat, and the bytes the file may hold. The checks make them small.
    let perChat: Int
    let most: Int64
    /// Every use of `database` is on this queue.
    private let queue = DispatchQueue(label: "Shellstar.network.history", qos: .utility)
    private var database: OpaquePointer?
    /// Connections waiting to be written, by the chat's run and id.
    private var pending: [FlowKey: NetFlow] = [:]
    /// When they are.
    private var due: DispatchTime?
    /// The open ones as they were last written.
    private var written: [FlowKey: NetFlow] = [:]
    /// How many seconds news waits, for more to be written with it. While a model answers, its connection's bytes change every
    /// second, and each write is a transaction that waits for the disk: bytes alone wait longer. The checks make both small.
    private let soon: Double, later: Double
    #if TESTING
    /// How often something was written.
    private var transactions = 0
    var writes: Int { queue.sync { transactions } }
    #endif
    /// Each run's connections on disk, and those past the cap that wait to end before they are counted.
    private var counts: [UUID: Int] = [:]
    private var overflow: [UUID: [Int64: NetFlow]] = [:]
    private struct FlowKey: Hashable { var run: UUID; var id: Int64 }
    /// The run a connection belongs to.
    private static func key(_ flow: NetFlow) -> UUID { flow.run ?? flow.chat }

    /// The record of one run of a chat. A chat may start again in its row, with another model or with Block Internet:
    /// each run is kept and added up on its own.
    struct Chat: Sendable, Equatable, Identifiable {
        /// The chat, the same for each of its runs.
        var id: UUID
        /// The project folder.
        var project: String
        /// The harness, by oMLX's name for it.
        var harness: String
        var model: String
        var engine: String
        var started: Date
        /// Nil while it runs.
        var ended: Date?
        var blocked: Bool
        /// The run. Nil: the chat's only one, as in the histories of versions before 1.0.
        var run: UUID? = nil
        /// What its connections are kept under.
        var key: UUID { run ?? id }
    }
    /// Connections to one host for one cause, added up.
    struct Total: Sendable, Equatable, Hashable {
        var cause: NetCause
        var host: String
        var flows: Int
        var sent: Int64
        var received: Int64
    }

    /// Opens the history, making the file and its folder when there are none. Nil when it cannot be opened.
    init?(file: URL = NetworkHistory.standardFile, perChat: Int = 5_000, most: Int64 = 50 << 20, soon: Double = 2, later: Double = 15) {
        (self.soon, self.later) = (soon, later)
        self.file = file
        self.perChat = perChat
        self.most = most
        let folder = file.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        let opened: Bool = queue.sync {
            var handle: OpaquePointer?
            guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
                  let handle else { sqlite3_close(handle); return false }
            database = handle
            sqlite3_busy_timeout(handle, 1000)
            chmod(file.path, 0o600)
            let made = run("PRAGMA auto_vacuum = INCREMENTAL") && run("PRAGMA journal_mode = DELETE") && run("""
                CREATE TABLE IF NOT EXISTS chats(id TEXT PRIMARY KEY, project TEXT NOT NULL, harness TEXT NOT NULL, model TEXT NOT NULL,
                    engine TEXT NOT NULL, started REAL NOT NULL, ended REAL, blocked INTEGER NOT NULL DEFAULT 0,
                    rolled INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE IF NOT EXISTS flows(chat TEXT NOT NULL, id INTEGER NOT NULL, started REAL NOT NULL, ended REAL, host TEXT,
                    address TEXT NOT NULL, port INTEGER NOT NULL, seen TEXT NOT NULL, chain TEXT NOT NULL, cause TEXT NOT NULL,
                    sent INTEGER NOT NULL, received INTEGER NOT NULL, outcome TEXT NOT NULL, PRIMARY KEY(chat, id));
                CREATE INDEX IF NOT EXISTS flows_started ON flows(started);
                CREATE TABLE IF NOT EXISTS more(chat TEXT NOT NULL, day TEXT NOT NULL, cause TEXT NOT NULL, host TEXT NOT NULL,
                    flows INTEGER NOT NULL, sent INTEGER NOT NULL, received INTEGER NOT NULL, PRIMARY KEY(chat, day, cause, host));
                CREATE TABLE IF NOT EXISTS daily(day TEXT NOT NULL, harness TEXT NOT NULL, project TEXT NOT NULL, cause TEXT NOT NULL,
                    host TEXT NOT NULL, flows INTEGER NOT NULL, sent INTEGER NOT NULL, received INTEGER NOT NULL,
                    PRIMARY KEY(day, harness, project, cause, host));
                CREATE INDEX IF NOT EXISTS chats_started ON chats(started);
                """)
            // `id` is the run, as `flows.chat` and `more.chat` name it, and `chat` the chat. A history from before has no
            // such column yet, and its chats had one run each. Where it is there already, this fails and changes nothing.
            _ = run("ALTER TABLE chats ADD COLUMN chat TEXT")
            return made
        }
        guard opened else { queue.sync { sqlite3_close(database); database = nil }; return nil }
    }
    deinit { if let database { sqlite3_close(database) } }

    // MARK: Writing

    /// A run of a chat has started, or goes on being kept.
    func began(_ chat: Chat) {
        queue.async { [self] in
            _ = execute("INSERT INTO chats(id, project, harness, model, engine, started, ended, blocked, rolled, chat) "
                        + "VALUES (?1, ?2, ?3, ?4, ?5, ?6, NULL, ?7, 0, ?8) ON CONFLICT(id) DO UPDATE SET ended = NULL, blocked = ?7",
                        [.text(chat.key.uuidString), .text(chat.project), .text(chat.harness), .text(chat.model), .text(chat.engine),
                         .real(chat.started.timeIntervalSince1970), .integer(chat.blocked ? 1 : 0), .text(chat.id.uuidString)])
            counts[chat.key] = nil
        }
    }
    /// A connection, new or with news: written within a few seconds, with the others that came meanwhile; one that has only
    /// carried more, a little later.
    func keep(_ flow: NetFlow) {
        queue.async { [self] in
            let key = FlowKey(run: Self.key(flow), id: flow.id), before = pending[key] ?? written[key]
            pending[key] = flow
            let time = DispatchTime.now() + (before.map { Self.onlyCarried($0, flow) } == true ? later : soon)
            if let due, due <= time { return }
            due = time
            // A time that was put forward finds nothing due when it comes.
            queue.asyncAfter(deadline: time) { [self] in
                if let due, due <= .now() { write() }
            }
        }
    }
    /// Whether nothing that is kept has changed but the bytes.
    private static func onlyCarried(_ old: NetFlow, _ new: NetFlow) -> Bool {
        old.ended == new.ended && old.outcome == new.outcome && old.cause == new.cause && old.host == new.host && old.address == new.address
            && old.port == new.port && old.seenBy == new.seenBy && old.chain == new.chain && old.started == new.started
    }
    /// A run has ended, by its `Chat.key`: what waits is written, and its day totals are added up. The chat may be running
    /// again by then, as another run.
    func ended(_ run: UUID, at time: Date = Date()) {
        queue.async { [self] in
            write()
            for (_, flow) in overflow[run] ?? [:] { count(flow) }
            overflow[run] = nil
            counts[run] = nil
            written = written.filter { $0.key.run != run }
            _ = execute("UPDATE chats SET ended = ?2 WHERE id = ?1 AND ended IS NULL", [.text(run.uuidString), .real(time.timeIntervalSince1970)])
            // What was still open when the chat ended is closed with it.
            _ = execute("UPDATE flows SET ended = ?2, outcome = 'closed' WHERE chat = ?1 AND ended IS NULL",
                        [.text(run.uuidString), .real(time.timeIntervalSince1970)])
            roll(run)
        }
    }
    /// Waits until everything asked for so far is on disk.
    func settle() { queue.sync { write() } }

    private func write() {
        due = nil
        guard !pending.isEmpty else { return }
        #if TESTING
        transactions += 1
        #endif
        let flows = pending.values.sorted { $0.id < $1.id }
        pending = [:]
        _ = run("BEGIN")
        for flow in flows {
            store(flow)
            written[FlowKey(run: Self.key(flow), id: flow.id)] = flow.ended == nil ? flow : nil
        }
        _ = run("COMMIT")
    }
    private func store(_ flow: NetFlow) {
        let run = Self.key(flow)
        if overflow[run]?[flow.id] != nil {
            if flow.ended != nil { overflow[run]?[flow.id] = nil; count(flow) } else { overflow[run]?[flow.id] = flow }
            return
        }
        let known = counts[run] ?? storedCount(run)
        let values: [Value] = [.text(run.uuidString), .integer(flow.id), .real(flow.started.timeIntervalSince1970),
                               flow.ended.map { .real($0.timeIntervalSince1970) } ?? .null, flow.host.map { .text($0) } ?? .null,
                               .text(flow.address), .integer(Int64(flow.port)), .text(flow.seenBy.rawValue),
                               .text(flow.chain.joined(separator: " ")), .text(Self.code(flow.cause)), .integer(flow.sent),
                               .integer(flow.received), .text(Self.code(flow.outcome))]
        let updated = execute("UPDATE flows SET started = ?3, ended = ?4, host = ?5, address = ?6, port = ?7, seen = ?8, chain = ?9, "
                              + "cause = ?10, sent = ?11, received = ?12, outcome = ?13 WHERE chat = ?1 AND id = ?2", values)
        guard updated == 0 else { return }
        guard known < perChat else {
            // Past the cap: counted per host once it ends.
            if flow.ended != nil { count(flow) } else { overflow[run, default: [:]][flow.id] = flow }
            return
        }
        if execute("INSERT OR IGNORE INTO flows(chat, id, started, ended, host, address, port, seen, chain, cause, sent, received, outcome) "
                   + "VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)", values) > 0 {
            counts[run] = known + 1
        }
    }
    private func storedCount(_ run: UUID) -> Int {
        let found = rows("SELECT COUNT(*) FROM flows WHERE chat = ?1", [.text(run.uuidString)]) { Int(sqlite3_column_int64($0, 0)) }.first ?? 0
        counts[run] = found
        return found
    }
    /// Of the connections kept, those that got somewhere: what Block Internet or a blocked site stopped, and what nobody answered, went nowhere.
    private static let went = "outcome != 'blocked' AND NOT (outcome IN ('refused', 'failed') AND sent + received = 0)"
    /// A connection past the cap: only its host, cause and bytes are added to the chat's "and N more".
    private func count(_ flow: NetFlow) {
        guard flow.outcome != .blocked, !flow.silent else { return }
        _ = execute("INSERT INTO more(chat, day, cause, host, flows, sent, received) VALUES (?1, ?2, ?3, ?4, 1, ?5, ?6) "
                    + "ON CONFLICT(chat, day, cause, host) DO UPDATE SET flows = flows + 1, sent = sent + ?5, received = received + ?6",
                    [.text(Self.key(flow).uuidString), .text(Self.day(flow.started)), .text(Self.code(flow.cause)), .text(flow.name),
                     .integer(flow.sent), .integer(flow.received)])
    }

    /// Adds up an ended run's connections into the day totals, once.
    private func roll(_ run: UUID) {
        let id = run.uuidString
        guard let (harness, project) = rows("SELECT harness, project FROM chats WHERE id = ?1 AND rolled = 0", [.text(id)], {
            (Histories.text($0, 0) ?? "", Histories.text($0, 1) ?? "")
        }).first else { return }
        var totals: [[String]: (Int64, Int64, Int64)] = [:]
        for (started, cause, host, sent, received) in rows("SELECT started, cause, COALESCE(host, address), sent, received FROM flows WHERE chat = ?1 AND " + Self.went,
                                                           [.text(id)], { statement in
            (sqlite3_column_double(statement, 0), Histories.text(statement, 1) ?? "unknown", Histories.text(statement, 2) ?? "",
             sqlite3_column_int64(statement, 3), sqlite3_column_int64(statement, 4))
        }) {
            let key = [Self.day(Date(timeIntervalSince1970: started)), cause, Self.hostOnly(host)]
            let old = totals[key] ?? (0, 0, 0)
            totals[key] = (old.0 + 1, old.1 + sent, old.2 + received)
        }
        for (day, cause, host, flows, sent, received) in rows("SELECT day, cause, host, flows, sent, received FROM more WHERE chat = ?1",
                                                              [.text(id)], { statement in
            (Histories.text(statement, 0) ?? "", Histories.text(statement, 1) ?? "unknown", Histories.text(statement, 2) ?? "",
             sqlite3_column_int64(statement, 3), sqlite3_column_int64(statement, 4), sqlite3_column_int64(statement, 5))
        }) {
            let key = [day, cause, Self.hostOnly(host)]
            let old = totals[key] ?? (0, 0, 0)
            totals[key] = (old.0 + flows, old.1 + sent, old.2 + received)
        }
        _ = self.run("BEGIN")
        for (key, value) in totals {
            _ = execute("INSERT INTO daily(day, harness, project, cause, host, flows, sent, received) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8) "
                        + "ON CONFLICT(day, harness, project, cause, host) DO UPDATE SET flows = flows + ?6, sent = sent + ?7, received = received + ?8",
                        [.text(key[0]), .text(harness), .text(project), .text(key[1]), .text(key[2]), .integer(value.0), .integer(value.1),
                         .integer(value.2)])
        }
        _ = execute("UPDATE chats SET rolled = 1 WHERE id = ?1", [.text(id)])
        _ = self.run("COMMIT")
    }

    /// Once a day, and as the app starts: chats a crash left open are ended at their last connection and added up,
    /// and what is past its time, or past the size, goes. `running` are the runs that go on, by their `Chat.key`.
    func tidy(running: Set<UUID> = [], now: Date = Date()) {
        queue.async { [self] in
            write()
            let open = rows("SELECT id, started FROM chats WHERE ended IS NULL OR rolled = 0", []) { statement in
                (Histories.text(statement, 0).flatMap(UUID.init(uuidString:)), sqlite3_column_double(statement, 1))
            }
            for case let (id?, started) in open where !running.contains(id) {
                let last = rows("SELECT MAX(COALESCE(ended, started)) FROM flows WHERE chat = ?1", [.text(id.uuidString)]) {
                    sqlite3_column_type($0, 0) == SQLITE_NULL ? nil : sqlite3_column_double($0, 0)
                }.first ?? nil
                _ = execute("UPDATE chats SET ended = ?2 WHERE id = ?1 AND ended IS NULL", [.text(id.uuidString), .real(last ?? started)])
                _ = execute("UPDATE flows SET ended = COALESCE(ended, started), outcome = CASE outcome WHEN 'open' THEN 'closed' ELSE outcome END "
                            + "WHERE chat = ?1", [.text(id.uuidString)])
                roll(id)
            }
            prune(now: now)
        }
    }
    private func prune(now: Date) {
        let calendar = Calendar(identifier: .gregorian)
        let raw = now.addingTimeInterval(-Double(Self.rawDays) * 86_400).timeIntervalSince1970
        let daily = calendar.date(byAdding: .month, value: -Self.dailyMonths, to: now) ?? now
        _ = run("BEGIN")
        // Raw connections of chats that ended long enough ago, with what is counted past the cap.
        _ = execute("DELETE FROM flows WHERE chat IN (SELECT id FROM chats WHERE rolled = 1 AND COALESCE(ended, started) < ?1)", [.real(raw)])
        _ = execute("DELETE FROM more WHERE chat IN (SELECT id FROM chats WHERE rolled = 1 AND COALESCE(ended, started) < ?1)", [.real(raw)])
        // Of chats that the history was cleared of while they ran, as versions before 1.0.4 did.
        _ = run("DELETE FROM flows WHERE chat NOT IN (SELECT id FROM chats); DELETE FROM more WHERE chat NOT IN (SELECT id FROM chats)")
        _ = execute("DELETE FROM daily WHERE day < ?1", [.text(Self.day(daily))])
        _ = execute("DELETE FROM chats WHERE rolled = 1 AND COALESCE(ended, started) < ?1", [.real(daily.timeIntervalSince1970)])
        _ = run("COMMIT")
        // Past the size: the oldest ended chats' connections go, a chat at a time, then the oldest day totals.
        var rounds = 0
        while used() > most, rounds < 10_000 {
            rounds += 1
            if let oldest = rows("SELECT id FROM chats WHERE rolled = 1 AND id IN (SELECT DISTINCT chat FROM flows) ORDER BY started LIMIT 1", [],
                                 { Histories.text($0, 0) }).first {
                _ = execute("DELETE FROM flows WHERE chat = ?1", [.text(oldest)])
                _ = execute("DELETE FROM more WHERE chat = ?1", [.text(oldest)])
            } else if let day = rows("SELECT MIN(day) FROM daily", [], { Histories.text($0, 0) }).first {
                _ = execute("DELETE FROM daily WHERE day = ?1", [.text(day)])
            } else { break }
            _ = run("PRAGMA incremental_vacuum")
        }
        _ = run("PRAGMA incremental_vacuum")
    }
    /// Bytes the file's pages hold, without its free ones.
    func used() -> Int64 {
        let pages = rows("PRAGMA page_count", []) { sqlite3_column_int64($0, 0) }.first ?? 0
        let free = rows("PRAGMA freelist_count", []) { sqlite3_column_int64($0, 0) }.first ?? 0
        let size = rows("PRAGMA page_size", []) { sqlite3_column_int64($0, 0) }.first ?? 4096
        return (pages - free) * size
    }
    var size: Int64 { queue.sync { used() } }

    /// Clear Network History: everything goes, and the file is made small again. A chat that runs is still known by its record: what it reaches
    /// from now on is found by that, and goes with it when its time is up.
    func clear() {
        queue.sync {
            pending = [:]
            written = [:]
            overflow = [:]
            counts = [:]
            _ = run("DELETE FROM flows; DELETE FROM more; DELETE FROM daily; DELETE FROM chats WHERE ended IS NOT NULL")
            _ = run("VACUUM")
        }
    }

    // MARK: Reading

    /// The chats' runs that started between `from` and `to`, of one harness or one project when given, the newest first.
    func chats(from: Date, to: Date, harness: String? = nil, project: String? = nil) -> [Chat] {
        queue.sync {
            write()
            return rows("SELECT COALESCE(chat, id), project, harness, model, engine, started, ended, blocked, id FROM chats WHERE started >= ?1 AND started < ?2 "
                        + "AND (?3 IS NULL OR harness = ?3) AND (?4 IS NULL OR project = ?4) ORDER BY started DESC",
                        [.real(from.timeIntervalSince1970), .real(to.timeIntervalSince1970), harness.map { .text($0) } ?? .null,
                         project.map { .text($0) } ?? .null]) { statement in
                guard let id = Histories.text(statement, 0).flatMap(UUID.init(uuidString:)) else { return nil }
                return Chat(id: id, project: Histories.text(statement, 1) ?? "", harness: Histories.text(statement, 2) ?? "",
                            model: Histories.text(statement, 3) ?? "", engine: Histories.text(statement, 4) ?? "",
                            started: Date(timeIntervalSince1970: sqlite3_column_double(statement, 5)),
                            ended: sqlite3_column_type(statement, 6) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(statement, 6)),
                            blocked: sqlite3_column_int64(statement, 7) != 0, run: Histories.text(statement, 8).flatMap(UUID.init(uuidString:)))
            }
        }
    }
    /// Whether Block Internet was ever used: a chat ran with it, or a connection was stopped by it.
    func everBlocked() -> Bool {
        queue.sync {
            write()
            return rows("SELECT EXISTS(SELECT 1 FROM chats WHERE blocked != 0) OR EXISTS(SELECT 1 FROM flows WHERE outcome = 'blocked')", []) { sqlite3_column_int64($0, 0) != 0 }.first ?? false
        }
    }
    /// Of the newest chats of a harness in a folder, the newest first and at most `count`, whether Block Internet was on: as
    /// noted, or as a connection of theirs shows that it stopped. An older version noted none that was switched on while it ran.
    func blocked(harness: String, project: String, newest count: Int) -> [Bool] {
        queue.sync {
            write()
            return rows("SELECT MAX(c.blocked) != 0 OR EXISTS(SELECT 1 FROM flows AS f JOIN chats AS r ON f.chat = r.id "
                        + "WHERE f.outcome = 'blocked' AND COALESCE(r.chat, r.id) = COALESCE(c.chat, c.id)) FROM chats AS c "
                        + "WHERE c.harness = ?1 AND c.project = ?2 GROUP BY COALESCE(c.chat, c.id) ORDER BY MAX(c.started) DESC LIMIT ?3",
                        [.text(harness), .text(project), .integer(Int64(count))]) { sqlite3_column_int64($0, 0) != 0 }
        }
    }
    /// The runs of the chat `?1`.
    private static let runs = "(SELECT id FROM chats WHERE COALESCE(chat, id) = ?1)"
    /// One chat's connections as kept, the newest first, and what was counted past the cap.
    func flows(chat: UUID) -> (flows: [NetFlow], more: [Total]) {
        queue.sync {
            write()
            let flows = rows("SELECT id, started, ended, host, address, port, seen, chain, cause, sent, received, outcome FROM flows "
                             + "WHERE chat IN " + Self.runs + " ORDER BY started DESC, id DESC", [.text(chat.uuidString)]) { statement -> NetFlow? in
                NetFlow(id: sqlite3_column_int64(statement, 0), chat: chat, started: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
                        ended: sqlite3_column_type(statement, 2) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(statement, 2)),
                        host: Histories.text(statement, 3), address: Histories.text(statement, 4) ?? "", port: Int(sqlite3_column_int64(statement, 5)),
                        seenBy: NetSource(rawValue: Histories.text(statement, 6) ?? "") ?? .proxy,
                        chain: (Histories.text(statement, 7) ?? "").split(separator: " ").map(String.init),
                        cause: Self.cause(Histories.text(statement, 8) ?? ""), sent: sqlite3_column_int64(statement, 9),
                        received: sqlite3_column_int64(statement, 10), outcome: Self.outcome(Histories.text(statement, 11) ?? ""))
            }
            let more = rows("SELECT cause, host, SUM(flows), SUM(sent), SUM(received) FROM more WHERE chat IN " + Self.runs + " GROUP BY cause, host",
                            [.text(chat.uuidString)], Self.total)
            return (flows, more)
        }
    }
    /// One chat's connections added up by cause and host, the most bytes first.
    func totals(chat: UUID) -> [Total] {
        queue.sync {
            write()
            let raw = rows("SELECT cause, COALESCE(host, address), COUNT(*), SUM(sent), SUM(received) FROM flows WHERE chat IN " + Self.runs + " AND " + Self.went + " "
                           + "GROUP BY cause, COALESCE(host, address)", [.text(chat.uuidString)], Self.total)
            let more = rows("SELECT cause, host, SUM(flows), SUM(sent), SUM(received) FROM more WHERE chat IN " + Self.runs + " GROUP BY cause, host",
                            [.text(chat.uuidString)], Self.total)
            return Self.merged(raw + more)
        }
    }
    /// Every chat's connections between `from` and `to`, of one harness or one project when given, added up by
    /// cause and host, the most bytes first. Whole days: the day totals of ended chats, and the connections of
    /// chats that are not added up yet.
    func totals(from: Date, to: Date, harness: String? = nil, project: String? = nil) -> [Total] {
        queue.sync {
            write()
            let filter: [Value] = [harness.map { .text($0) } ?? .null, project.map { .text($0) } ?? .null]
            let days = rows("SELECT cause, host, SUM(flows), SUM(sent), SUM(received) FROM daily WHERE day >= ?1 AND day <= ?2 "
                            + "AND (?3 IS NULL OR harness = ?3) AND (?4 IS NULL OR project = ?4) GROUP BY cause, host",
                            [.text(Self.day(from)), .text(Self.day(to))] + filter, Self.total)
            let open = rows("SELECT f.cause, COALESCE(f.host, f.address), COUNT(*), SUM(f.sent), SUM(f.received) FROM flows f "
                            + "JOIN chats c ON c.id = f.chat WHERE c.rolled = 0 AND " + Self.went + " AND f.started >= ?1 AND f.started < ?2 "
                            + "AND (?3 IS NULL OR c.harness = ?3) AND (?4 IS NULL OR c.project = ?4) GROUP BY f.cause, COALESCE(f.host, f.address)",
                            [.real(from.timeIntervalSince1970), .real(to.timeIntervalSince1970)] + filter, Self.total)
            return Self.merged(days + open.map { var total = $0; total.host = Self.hostOnly(total.host); return total })
        }
    }

    private static func total(_ statement: OpaquePointer) -> Total? {
        Total(cause: cause(Histories.text(statement, 0) ?? ""), host: Histories.text(statement, 1) ?? "", flows: Int(sqlite3_column_int64(statement, 2)),
              sent: sqlite3_column_int64(statement, 3), received: sqlite3_column_int64(statement, 4))
    }
    private static func merged(_ totals: [Total]) -> [Total] {
        var result: [String: Total] = [:]
        for total in totals {
            let key = code(total.cause) + "\n" + total.host
            if var known = result[key] {
                known.flows += total.flows
                known.sent += total.sent
                known.received += total.received
                result[key] = known
            } else { result[key] = total }
        }
        return result.values.sorted { ($0.sent + $0.received, $1.host) > ($1.sent + $1.received, $0.host) }
    }

    // MARK: Words on disk

    /// A cause as the history writes it: `harness:telemetry`, `command:npm install`, `model`.
    static func code(_ cause: NetCause) -> String {
        switch cause {
        case .model: "model"
        case .harness(let what): what.map { "harness:" + $0 } ?? "harness"
        case .tool(let name): "tool:" + name
        case .command(let words): "command:" + words
        case .mcp(let name): "mcp:" + name
        case .unknown: "unknown"
        }
    }
    static func cause(_ code: String) -> NetCause {
        let parts = code.split(separator: ":", maxSplits: 1).map(String.init)
        let words = parts.count > 1 ? parts[1] : nil
        switch parts.first ?? "" {
        case "model": return .model
        case "harness": return .harness(words)
        case "tool": return words.map { .tool($0) } ?? .unknown
        case "command": return words.map { .command($0) } ?? .unknown
        case "mcp": return words.map { .mcp($0) } ?? .unknown
        default: return .unknown
        }
    }
    /// An outcome, without the words of a failure.
    static func code(_ outcome: NetOutcome) -> String {
        switch outcome {
        case .open: "open"
        case .closed: "closed"
        case .refused: "refused"
        case .blocked: "blocked"
        case .failed: "failed"
        }
    }
    static func outcome(_ code: String) -> NetOutcome {
        switch code {
        case "open": .open
        case "refused": .refused
        case "blocked": .blocked
        case "failed": .failed("")
        default: .closed
        }
    }
    /// The local day a time falls on, `2026-12-17`.
    static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    /// A host without its port: an address seen without a name is kept by its address alone.
    static func hostOnly(_ name: String) -> String {
        if name.hasPrefix("["), let close = name.firstIndex(of: "]") { return String(name[name.index(after: name.startIndex) ..< close]) }
        if name.filter({ $0 == ":" }).count == 1, let colon = name.lastIndex(of: ":"), Int(name[name.index(after: colon)...]) != nil {
            return String(name[..<colon])
        }
        return name
    }

    // MARK: SQLite

    enum Value {
        case text(String), integer(Int64), real(Double), null
    }
    private func run(_ sql: String) -> Bool {
        guard let database else { return false }
        return sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK
    }
    /// Runs one statement and returns how many rows it changed, or -1.
    @discardableResult private func execute(_ sql: String, _ values: [Value]) -> Int {
        guard let database, let statement = prepare(sql, values) else { return -1 }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else { return -1 }
        return Int(sqlite3_changes(database))
    }
    private func rows<Row>(_ sql: String, _ values: [Value], _ read: (OpaquePointer) -> Row?) -> [Row] {
        guard let statement = prepare(sql, values) else { return [] }
        defer { sqlite3_finalize(statement) }
        var result: [Row] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let row = read(statement) { result.append(row) }
        }
        return result
    }
    private func prepare(_ sql: String, _ values: [Value]) -> OpaquePointer? {
        guard let database else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { sqlite3_finalize(statement); return nil }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let at = Int32(index + 1)
            switch value {
            case .text(let text): sqlite3_bind_text(statement, at, text, -1, transient)
            case .integer(let number): sqlite3_bind_int64(statement, at, number)
            case .real(let number): sqlite3_bind_double(statement, at, number)
            case .null: sqlite3_bind_null(statement, at)
            }
        }
        return statement
    }
}

// MARK: What the Network History window reads

extension NetworkHistory: NetworkHistoryReading {
    /// The lines of a period. Days whose connections are still kept give a line per chat, from the connections; older
    /// days give the day's sums, with no chat. A chat's connections past `perChat` count by the day they were added up.
    func entries(_ query: NetworkHistoryQuery) async throws -> [NetworkHistoryEntry] { lines(query) }

    func lines(_ query: NetworkHistoryQuery, now: Date = Date()) -> [NetworkHistoryEntry] {
        let calendar = Calendar.current
        // The first whole day whose connections are all still kept: the day totals stand for the days before it.
        let cutoff = calendar.startOfDay(for: now.addingTimeInterval(-Double(Self.rawDays) * 86_400))
        let kept = calendar.date(byAdding: .day, value: 1, to: cutoff) ?? now
        let from = max(query.since, kept)
        let filter: [Value] = [query.harness.map { .text($0) } ?? .null, query.project.map { .text($0) } ?? .null,
                               query.chat.map { .text($0.uuidString) } ?? .null]
        return queue.sync {
            write()
            var result: [String: NetworkHistoryEntry] = [:]
            func add(_ line: NetworkHistoryEntry) {
                let key = [Self.day(line.day), line.chat?.uuidString ?? "", line.harness, line.project, Self.code(line.cause), line.host]
                    .joined(separator: "\n")
                if var known = result[key] {
                    known.flows += line.flows
                    known.sent += line.sent
                    known.received += line.received
                    result[key] = known
                } else {
                    result[key] = line
                }
            }
            func date(_ day: String) -> Date? {
                let parts = day.split(separator: "-").compactMap { Int($0) }
                guard parts.count == 3 else { return nil }
                return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
            }
            let read = { (statement: OpaquePointer, chat: Int32) -> NetworkHistoryEntry? in
                guard let day = Histories.text(statement, 0).flatMap(date) else { return nil }
                return NetworkHistoryEntry(day: day, chat: chat < 0 ? nil : Histories.text(statement, chat).flatMap(UUID.init(uuidString:)),
                                           harness: Histories.text(statement, 2) ?? "", project: Histories.text(statement, 3) ?? "",
                                           host: Self.hostOnly(Histories.text(statement, 5) ?? ""),
                                           cause: Self.cause(Histories.text(statement, 4) ?? ""), flows: Int(sqlite3_column_int64(statement, 6)),
                                           sent: sqlite3_column_int64(statement, 7), received: sqlite3_column_int64(statement, 8))
            }
            let match = "(?2 IS NULL OR c.harness = ?2) AND (?3 IS NULL OR c.project = ?3) AND (?4 IS NULL OR COALESCE(c.chat, c.id) = ?4)"
            for line in rows("SELECT date(f.started, 'unixepoch', 'localtime'), COALESCE(c.chat, c.id), c.harness, c.project, f.cause, COALESCE(f.host, f.address), "
                             + "COUNT(*), SUM(f.sent), SUM(f.received) FROM flows f JOIN chats c ON c.id = f.chat WHERE " + Self.went + " AND f.started >= ?1 AND " + match
                             + " GROUP BY 1, f.chat, f.cause, COALESCE(f.host, f.address)",
                             [.real(from.timeIntervalSince1970)] + filter, { read($0, 1) }) { add(line) }
            for line in rows("SELECT m.day, COALESCE(c.chat, c.id), c.harness, c.project, m.cause, m.host, SUM(m.flows), SUM(m.sent), SUM(m.received) "
                             + "FROM more m JOIN chats c ON c.id = m.chat WHERE m.day >= ?1 AND " + match + " GROUP BY m.day, m.chat, m.cause, m.host",
                             [.text(Self.day(from))] + filter, { read($0, 1) }) { add(line) }
            if query.chat == nil, query.since < kept {
                for line in rows("SELECT day, '', harness, project, cause, host, flows, sent, received FROM daily WHERE day >= ?1 AND day < ?2 "
                                 + "AND (?3 IS NULL OR harness = ?3) AND (?4 IS NULL OR project = ?4)",
                                 [.text(Self.day(query.since)), .text(Self.day(kept))] + filter.prefix(2), { read($0, -1) }) { add(line) }
            }
            return result.values.sorted { ($0.day, $0.host) > ($1.day, $1.host) }
        }
    }

    func choices() async throws -> NetworkHistoryChoices {
        queue.sync {
            write()
            let text = { (statement: OpaquePointer) in Histories.text(statement, 0) }
            let harnesses = rows("SELECT harness FROM chats UNION SELECT harness FROM daily", [], text)
            let projects = rows("SELECT project FROM chats UNION SELECT project FROM daily", [], text)
            return NetworkHistoryChoices(harnesses: Array(Set(harnesses.filter { !$0.isEmpty })).sorted(),
                                         projects: Array(Set(projects.filter { !$0.isEmpty })).sorted())
        }
    }
}

/// The history the Network History window reads: the one on disk while Keep Network History is on, else nothing.
struct HubNetworkHistory: NetworkHistoryReading {
    let hub: NetworkHub
    func entries(_ query: NetworkHistoryQuery) async throws -> [NetworkHistoryEntry] {
        guard let history = await hub.history else { return [] }
        return try await history.entries(query)
    }
    func choices() async throws -> NetworkHistoryChoices {
        guard let history = await hub.history else { return NetworkHistoryChoices() }
        return try await history.choices()
    }
}
