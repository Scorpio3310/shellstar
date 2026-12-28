import Foundation
import SQLite3

/// How fast a model has been on this Mac, in tokens per second.
struct Speed: Equatable {
    var generation: Double
    /// Reading a prompt, not counting what the cache already held. Nil when too little was timed.
    var prompt: Double? = nil
    /// Counted by the app itself, where neither the engine nor the harness tells the tokens: an estimate, which says so
    /// wherever it shows.
    var about = false

    /// "58 tok/s", "≈ 24 tok/s". An estimate has no tenths, but for a model so slow that they are most of it.
    var text: String { (about ? "≈ " + (generation < 3 ? Speed.rounded(generation) : String(Speed.whole(generation))) : Speed.rounded(generation)) + " tok/s" }
    static func rounded(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f", value) : String(whole(value))
    }
    /// A speed in whole tokens, whatever a file or an engine gave for it.
    static func whole(_ value: Double) -> Int { Int(min(max(0, value), 1e12).rounded()) }
}

/// How fast a model works at this very moment, as oMLX measures it over the last seconds.
struct Pace: Equatable, Sendable {
    /// Tokens written a second, over every reply under way.
    var generation = 0.0
    /// Prompt tokens read a second, over every prompt being read.
    var prompt = 0.0
    var working: Bool { generation > 0 || prompt > 0 }

    /// What the status bar makes of each model's figures: the two numbers as they read, or nothing
    /// for one that is not being measured. Two answers that give the same are the same to the eye.
    static func shown(_ paces: [String: Pace]) -> [String: [String]] {
        paces.mapValues { pace in [pace.generation, pace.prompt].map { $0 > 0 ? Speed.rounded($0) : "" } }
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
        let found = consult(url, meanwhile: meanwhile) { totals($0, since: Int64(since.timeIntervalSince1970)) } ?? [:]
        return found.compactMapValues { total in
            rate(tokens: total.completion, seconds: total.generation).map {
                Speed(generation: $0, prompt: rate(tokens: total.prompt, seconds: total.prefill))
            }
        }
    }
    /// How fast each model is right now: in the hour that runs, else since the hour before, else today.
    /// A few seconds of generation are enough here, because the number is about now and not about what
    /// is typical. A model that has not answered today is left out.
    static func recent(at url: URL = Usage.database, now: Date = Date()) -> [String: Speed] {
        // oMLX names an hour by the second it begins.
        let hour = Int64(now.timeIntervalSince1970) / 3600 * 3600
        let day = Int64(Calendar.current.startOfDay(for: now).timeIntervalSince1970)
        return consult(url) { database in
            var result: [String: Speed] = [:]
            for since in [hour, hour - 3600, day] {
                guard let found = totals(database, since: since) else { return nil }
                for (model, total) in found where result[model] == nil && total.generation >= 3 && total.completion > 0 {
                    result[model] = Speed(generation: total.completion / total.generation,
                                          prompt: total.prefill > 0 && total.prompt > 0 ? total.prompt / total.prefill : nil)
                }
            }
            return result
        } ?? [:]
    }

    /// Asks the history one thing. Nil when it is missing or cannot be read right now. The harnesses'
    /// own databases are read the same way: they belong to another program too, and that program may
    /// be writing to them at this moment.
    static func consult<Value>(_ url: URL, meanwhile: () -> Void = {}, _ ask: (OpaquePointer) -> Value?) -> Value? {
        // Opening a file that is not there must not create it.
        guard fm.fileExists(atPath: url.path) else { return nil }
        // While oMLX has the file open, its write-ahead log and the log's index lie beside it, and a
        // connection reads through them. A connection that finds the log without the index makes one,
        // and this app creates nothing in oMLX's folder. So without both the file is read as it stands.
        let open = ["-wal", "-shm"].allSatisfy { fm.fileExists(atPath: url.path + $0) }
        if open, let found = connect(url, settled: false, ask) { return found }
        // oMLX removes the log when it closes the file, and the file is whole then. Should oMLX write
        // to it in that very moment, the answer is dropped.
        func stamp() -> [AnyHashable?] {
            let values = try? fm.attributesOfItem(atPath: url.path)
            return [values?[.modificationDate] as? Date, values?[.size] as? Int]
        }
        let before = stamp(), found = connect(url, settled: true, ask)
        meanwhile()
        guard let found, stamp() == before else { return nil }
        return found
    }
    private static func connect<Value>(_ url: URL, settled: Bool, _ ask: (OpaquePointer) -> Value?) -> Value? {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        let name = settled ? url.absoluteString + "?immutable=1" : url.path
        guard sqlite3_open_v2(name, &database, SQLITE_OPEN_READONLY | (settled ? SQLITE_OPEN_URI : 0), nil) == SQLITE_OK,
              let database else { return nil }
        // oMLX writes every few seconds. Wait briefly for it, then go without.
        sqlite3_busy_timeout(database, 250)
        return ask(database)
    }

    /// What a model did in the hours that were asked for.
    private struct Totals {
        var completion: Double, generation: Double
        /// Prompt tokens that were read, without the ones the cache held, and the seconds that took.
        var prompt: Double, prefill: Double
    }
    /// Nil when the history does not have the expected table and columns.
    private static func totals(_ database: OpaquePointer, since: Int64) -> [String: Totals]? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let query = """
            SELECT model_id, SUM(completion_tokens), SUM(generation_seconds),
                   SUM(prompt_tokens - cached_tokens), SUM(prefill_seconds)
            FROM model_usage_hourly WHERE timestamp_hour >= ?1 GROUP BY model_id
            """
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_int64(statement, 1, since)
        var result: [String: Totals] = [:]
        var code = sqlite3_step(statement)
        while code == SQLITE_ROW {
            if let id = sqlite3_column_text(statement, 0).map({ String(cString: $0) }) {
                result[id] = Totals(completion: sqlite3_column_double(statement, 1), generation: sqlite3_column_double(statement, 2),
                                    prompt: sqlite3_column_double(statement, 3), prefill: sqlite3_column_double(statement, 4))
            }
            code = sqlite3_step(statement)
        }
        return code == SQLITE_DONE ? result : nil
    }
}
