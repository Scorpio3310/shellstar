import Foundation
import SQLite3

/// How fast a model has been on this Mac, in tokens per second.
struct Speed: Equatable {
    var generation: Double
    /// Reading a prompt, not counting what the cache already held. Nil when too little was timed.
    var prompt: Double? = nil

    var text: String { Speed.rounded(generation) + " tok/s" }
    static func rounded(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f", value) : String(Int(value.rounded()))
    }
}

/// Reads the hourly totals oMLX keeps for each model. The file belongs to oMLX: it is opened
/// read-only and nothing is ever written to it.
enum Usage {
    /// A handful of short replies says little. Below this much timed work there is no typical speed.
    static let enough = (seconds: 10.0, tokens: 200.0)

    static var database: URL {
        LocalSettings.location().file.deletingLastPathComponent().appendingPathComponent("usage.sqlite3")
    }
    static func rate(tokens: Double, seconds: Double) -> Double? {
        guard seconds >= enough.seconds, tokens >= enough.tokens else { return nil }
        return tokens / seconds
    }
    /// The typical speed of each model since a moment, a week ago by default. Empty when the history
    /// is missing, has another layout, or cannot be read right now. `meanwhile` is for the checks: it runs
    /// between the reading of a file that nobody has open and the look at whether somebody wrote to it.
    static func speeds(at url: URL = Usage.database, since: Date = Date().addingTimeInterval(-7 * 86400),
                       meanwhile: () -> Void = {}) -> [String: Speed] {
        // Opening a file that is not there must not create it.
        guard fm.fileExists(atPath: url.path) else { return [:] }
        // While oMLX has the file open, its write-ahead log and the log's index lie beside it, and a
        // connection reads through them. A connection that finds the log without the index makes one,
        // and this app creates nothing in oMLX's folder. So without both the file is read as it stands.
        let open = ["-wal", "-shm"].allSatisfy { fm.fileExists(atPath: url.path + $0) }
        if open, let found = read(url, since: since, settled: false) { return found }
        // oMLX removes the log when it closes the file, and the file is whole then. Should oMLX write
        // to it in that very moment, the answer is dropped.
        func stamp() -> [AnyHashable?] {
            let values = try? fm.attributesOfItem(atPath: url.path)
            return [values?[.modificationDate] as? Date, values?[.size] as? Int]
        }
        let before = stamp(), found = read(url, since: since, settled: true)
        meanwhile()
        guard let found, stamp() == before else { return [:] }
        return found
    }

    /// Nil when the history cannot be opened or does not have the expected table and columns.
    private static func read(_ url: URL, since: Date, settled: Bool) -> [String: Speed]? {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        let name = settled ? url.absoluteString + "?immutable=1" : url.path
        guard sqlite3_open_v2(name, &database, SQLITE_OPEN_READONLY | (settled ? SQLITE_OPEN_URI : 0), nil) == SQLITE_OK
            else { return nil }
        // oMLX writes every few seconds. Wait briefly for it, then go without.
        sqlite3_busy_timeout(database, 250)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let query = """
            SELECT model_id, SUM(completion_tokens), SUM(generation_seconds),
                   SUM(prompt_tokens - cached_tokens), SUM(prefill_seconds)
            FROM model_usage_hourly WHERE timestamp_hour >= ?1 GROUP BY model_id
            """
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_int64(statement, 1, Int64(since.timeIntervalSince1970))
        var result: [String: Speed] = [:]
        var code = sqlite3_step(statement)
        while code == SQLITE_ROW {
            if let id = sqlite3_column_text(statement, 0).map({ String(cString: $0) }),
               let generation = rate(tokens: sqlite3_column_double(statement, 1), seconds: sqlite3_column_double(statement, 2)) {
                result[id] = Speed(generation: generation, prompt: rate(tokens: sqlite3_column_double(statement, 3),
                                                                        seconds: sqlite3_column_double(statement, 4)))
            }
            code = sqlite3_step(statement)
        }
        return code == SQLITE_DONE ? result : nil
    }
}
