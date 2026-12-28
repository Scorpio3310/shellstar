// The main checks, part 6: Tests/SwiftTests.swift calls them. In files of their own, so that they are compiled side by side.
import SwiftUI
import AppKit
import Synchronization
import Network
import SQLite3
import IOKit.pwr_mgt

extension Tests {
    // MARK: Typical speed

    static func usage(_ temp: URL, catalog: Catalog) async throws {
        let dir = temp.appendingPathComponent("usage")
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        func sql(_ url: URL, _ statements: String) {
            var database: OpaquePointer?
            precondition(sqlite3_open(url.path, &database) == SQLITE_OK
                         && sqlite3_exec(database, statements, nil, nil, nil) == SQLITE_OK, String(cString: sqlite3_errmsg(database)))
            sqlite3_close(database)
        }
        // The table as oMLX 0.8.6 creates it.
        let layout = """
            PRAGMA journal_mode=WAL;
            CREATE TABLE model_usage_hourly (timestamp_hour INTEGER NOT NULL, model_id TEXT NOT NULL, requests INTEGER NOT NULL,
                prompt_tokens INTEGER NOT NULL, completion_tokens INTEGER NOT NULL, cached_tokens INTEGER NOT NULL,
                prefill_seconds REAL NOT NULL, generation_seconds REAL NOT NULL, request_seconds REAL NOT NULL,
                timed_requests INTEGER NOT NULL, PRIMARY KEY (timestamp_hour, model_id)) WITHOUT ROWID;
            """
        let hour = Int(now.timeIntervalSince1970) / 3600 * 3600
        func row(_ hoursAgo: Int, _ model: String, prompt: Int, completion: Int, cached: Int, prefill: Double, generation: Double) -> String {
            "INSERT INTO model_usage_hourly VALUES (\(hour - hoursAgo * 3600), '\(model)', 4, \(prompt), \(completion), \(cached), "
                + "\(prefill), \(generation), \(prefill + generation), 4);"
        }
        let history = dir.appendingPathComponent("usage.sqlite3")
        sql(history, layout + [
            row(2, large, prompt: 50000, completion: 3000, cached: 40000, prefill: 20, generation: 60),
            row(30, large, prompt: 8000, completion: 1200, cached: 2000, prefill: 12, generation: 40),
            row(24 * 30, large, prompt: 1, completion: 100000, cached: 0, prefill: 1, generation: 100),
            row(1, "brief", prompt: 900, completion: 150, cached: 0, prefill: 1, generation: 3),
            row(24 * 9, "last-month", prompt: 90000, completion: 9000, cached: 0, prefill: 90, generation: 90),
            row(5, "smaller", prompt: 400, completion: 800, cached: 300, prefill: 0.5, generation: 20),
        ].joined() + "PRAGMA wal_checkpoint(TRUNCATE);")
        let week = now.addingTimeInterval(-7 * 86400)
        let expected = [large: Speed(generation: 42, prompt: 500), "smaller": Speed(generation: 40)]
        check(Usage.rate(tokens: 4200, seconds: 100) == 42 && Usage.rate(tokens: 4200, seconds: 9) == nil
              && Usage.rate(tokens: 150, seconds: 100) == nil && Usage.rate(tokens: 0, seconds: 0) == nil,
              "Speed is tokens over seconds, and too little timed work is no speed")
        check(Usage.speeds(at: history, since: week) == expected,
              "A week of generation per model: old hours and thin data are left out, and prompt speed leaves out cached tokens")
        // oMLX removes the write-ahead log each time it closes the file. That is the state the app usually finds.
        for suffix in ["-wal", "-shm"] { try? fm.removeItem(atPath: history.path + suffix) }
        let before = try Data(contentsOf: history)
        check(Usage.speeds(at: history, since: week) == expected, "The history is read the same without its write-ahead log")
        check(try Data(contentsOf: history) == before && fm.contentsOfDirectory(atPath: dir.path) == ["usage.sqlite3"],
              "Reading changes nothing in the history and leaves nothing beside it")
        // oMLX writing in the moment the file is read as it stands: the answer could be half old and half new.
        let caught = Usage.speeds(at: history, since: week) {
            try? fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: history.path)
        }
        check(caught.isEmpty && Usage.speeds(at: history, since: week) == expected,
              "A history that changed while it was read gives no answer that time, and the next reading has it")
        // While oMLX has the file open, its log and the log's index lie beside it, and the last hour is only in the log.
        let live = dir.appendingPathComponent("live/usage.sqlite3"), left = dir.appendingPathComponent("left/usage.sqlite3")
        for url in [live, left] { try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: false) }
        try fm.copyItem(at: history, to: live)
        var writer: OpaquePointer?
        precondition(sqlite3_open(live.path, &writer) == SQLITE_OK && sqlite3_exec(writer, "PRAGMA wal_autocheckpoint=0;"
            + row(1, "fresh", prompt: 9000, completion: 3000, cached: 0, prefill: 30, generation: 60), nil, nil, nil) == SQLITE_OK)
        func beside(_ url: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []).sorted() }
        check(beside(live) == ["usage.sqlite3", "usage.sqlite3-shm", "usage.sqlite3-wal"]
              && Usage.speeds(at: live, since: week)["fresh"] == Speed(generation: 50, prompt: 300),
              "While oMLX has the history open, what it has only logged so far is read too")
        // A log without its index, as a crash or a copy leaves it. A connection that finds one makes the index.
        for suffix in ["", "-wal"] { try fm.copyItem(atPath: live.path + suffix, toPath: left.path + suffix) }
        check(Usage.speeds(at: left, since: week) == expected && beside(left) == ["usage.sqlite3", "usage.sqlite3-wal"],
              "A log left behind without its index is not opened: the file is read as it stands, and nothing is created beside it")
        sqlite3_close(writer)
        check(Speed(generation: 42.4).text == "42 tok/s" && Speed(generation: 8.46).text == "8.5 tok/s"
              && Speed(generation: 99.6).text == "100 tok/s", "Speeds are rounded to what the eye can use")
        let absent = dir.appendingPathComponent("absent.sqlite3"), other = dir.appendingPathComponent("other.sqlite3")
        let narrow = dir.appendingPathComponent("narrow.sqlite3"), junk = dir.appendingPathComponent("junk.sqlite3")
        sql(other, "CREATE TABLE something_else (a);")
        sql(narrow, "CREATE TABLE model_usage_hourly (timestamp_hour INTEGER, model_id TEXT, completion_tokens INTEGER);"
            + "INSERT INTO model_usage_hourly VALUES (\(hour), 'x', 5000);")
        try Data(String(repeating: "not a database ", count: 400).utf8).write(to: junk)
        check(Usage.speeds(at: absent, since: week).isEmpty && !fm.fileExists(atPath: absent.path), "No history shows nothing and creates nothing")
        check([other, narrow, junk].allSatisfy { Usage.speeds(at: $0, since: week).isEmpty },
              "A history without the table, without a column, or that is not a database shows nothing")
        check(Usage.database.lastPathComponent == "usage.sqlite3" && Usage.database.deletingLastPathComponent().path == temp.path,
              "The history is looked for beside oMLX's settings, wherever those were said to be")

        // The line under a chat asks how fast a model is right now. Ten past noon, so that "today" is the same on every run.
        let lately = dir.appendingPathComponent("lately.sqlite3")
        let noon = Calendar.current.startOfDay(for: now).addingTimeInterval(12 * 3600 + 600)
        let noonHour = Int(noon.timeIntervalSince1970) / 3600 * 3600
        func at(_ hoursAgo: Int, _ model: String, prompt: Int, completion: Int, cached: Int, prefill: Double, generation: Double) -> String {
            "INSERT INTO model_usage_hourly VALUES (\(noonHour - hoursAgo * 3600), '\(model)', 4, \(prompt), \(completion), \(cached), "
                + "\(prefill), \(generation), \(prefill + generation), 4);"
        }
        sql(lately, layout + [
            at(0, "now", prompt: 5000, completion: 300, cached: 1000, prefill: 2, generation: 4),
            at(1, "now", prompt: 100, completion: 1000, cached: 0, prefill: 1, generation: 100),
            at(1, "before", prompt: 100, completion: 100, cached: 100, prefill: 1, generation: 5),
            at(0, "thin", prompt: 10, completion: 10, cached: 0, prefill: 0, generation: 1),
            at(1, "thin", prompt: 10, completion: 90, cached: 0, prefill: 0, generation: 3),
            at(6, "morning", prompt: 4000, completion: 600, cached: 0, prefill: 4, generation: 30),
            at(20, "yesterday", prompt: 4000, completion: 600, cached: 0, prefill: 4, generation: 30),
            at(0, "silent", prompt: 4000, completion: 0, cached: 0, prefill: 4, generation: 5),
        ].joined() + "PRAGMA wal_checkpoint(TRUNCATE);")
        check(Usage.recent(at: lately, now: noon) == ["now": Speed(generation: 75, prompt: 2000), "before": Speed(generation: 20),
                                                       "thin": Speed(generation: 25), "morning": Speed(generation: 20, prompt: 1000)],
              "Right now is the hour that runs, else since the hour before, else today: a few seconds of generation are enough, and yesterday is not now")
        check(Usage.recent(at: history, now: now)["brief"] == Speed(generation: 50, prompt: 900) && Usage.speeds(at: history, since: week)["brief"] == nil,
              "Three seconds of work an hour ago are a speed for right now and too little for a typical one")
        check(Usage.recent(at: absent).isEmpty && !fm.fileExists(atPath: absent.path) && [other, narrow, junk].allSatisfy { Usage.recent(at: $0).isEmpty },
              "And without a history that can be read there is no speed for right now either")

        var services = inert
        services.speeds = { _ in Usage.speeds(at: history, since: week) }
        let window = PickerState(store: Store(dir.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in catalog }, services: services)
        window.catalog = catalog
        window.reload()
        await window.settled()
        let first = catalog.model(large)!, second = catalog.model(medium)!
        check(window.speed(first)?.text == "42 tok/s" && window.speed(second)?.text == "40 tok/s" && window.speed(catalog.model("mini")!) == nil,
              "A model's speed is found by its id or its alias")
        check(window.facts(first) == ["Loaded", "24 of 48 GB", "42 tok/s"] && window.explanation(first).contains("generates 42 tokens a second")
              && window.explanation(first).contains("reads 500"), "The selected model's row ends with its typical speed")
    }
}
