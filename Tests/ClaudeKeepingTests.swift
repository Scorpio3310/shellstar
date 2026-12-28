import AppKit
import Foundation
import SwiftUI

/// Keep Chats: which chat Claude Code deletes first and when, the words for it, and the one line in its settings that keeps them.
/// Everything is in made-up folders with dated files and a clock of its own; the account's ~/.claude is never looked at.
/// SHELLSTAR_TEST_ONLY=keeping runs these alone.
extension Tests {
    static func claudeKeeping(_ root: URL) async throws {
        let base = root.appendingPathComponent("keeping")
        keepingWords()
        try keepingChats(base.appendingPathComponent("chats"))
        try keepingStates(base.appendingPathComponent("states"))
    }

    // MARK: A Mac of its own

    /// Claude Code's folder and projects on a made-up Mac, at ten in the morning of 28 December.
    struct KeepingMac {
        let root: URL
        var claude: URL { root.appendingPathComponent("claude") }
        var projects: URL { claude.appendingPathComponent("projects") }
        var settings: URL { claude.appendingPathComponent("settings.json") }
        var managed: URL { root.appendingPathComponent("admin/managed-settings.json") }
        var profile: URL { root.appendingPathComponent("profiles/com.anthropic.claudecode.plist") }
        var places: ClaudeKeeping.Places {
            .init(server: claude.appendingPathComponent("remote-settings.json"), profiles: [root.appendingPathComponent("none.plist"), profile], managed: managed, user: settings)
        }
        static let calendar: Calendar = { var made = Calendar(identifier: .gregorian); made.timeZone = TimeZone(identifier: "Europe/Ljubljana")!; return made }()
        static func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 10, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
        }
        static let now = at(2026, 12, 28)

        init(_ root: URL) throws {
            self.root = root
            try fm.createDirectory(at: projects, withIntermediateDirectories: true)
        }
        func folder(_ name: String) -> String { name.hasPrefix("/") ? name : root.appendingPathComponent("Sites/" + name).path }
        func place(_ name: String) -> ClaudeKeeping.Place { .init(folder: folder(name), name: name) }
        /// A transcript whose file last changed so many days ago.
        @discardableResult func chat(_ project: String, _ title: String, days: Double, id: String = UUID().uuidString.lowercased(), first: String = "cli", last: String = "cli", now: Date = now) throws -> URL {
            let folder = projects.appendingPathComponent(Sessions.folderName(folder(project)))
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            func row(_ value: [String: Any]) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self) }
            let rows = try [row(["type": "user", "entrypoint": first, "cwd": self.folder(project), "message": ["role": "user", "content": title]]),
                            row(["type": "assistant", "entrypoint": last, "message": ["role": "assistant", "model": "demo", "content": [["type": "text", "text": "Done."]]]])]
            let file = folder.appendingPathComponent(id + ".jsonl")
            try (rows.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
            Self.date(file, now.addingTimeInterval(-days * 86400))
            return file
        }
        static func date(_ file: URL, _ time: Date) {
            let whole = timeval(tv_sec: Int(time.timeIntervalSince1970), tv_usec: 0)
            _ = [whole, whole].withUnsafeBufferPointer { utimes(file.path, $0.baseAddress) }
        }
        func going(_ projects: [String], records: [ViewChat] = [], now: Date = now) -> ClaudeKeeping.Going? {
            ClaudeKeeping.going(projects.map(place), records: records, root: self.projects, now: now, calendar: Self.calendar)
        }
        func put(_ text: String, _ file: URL) throws {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
    }

    /// A file's text as a check can say it, in one line.
    private static func flat(_ text: String) -> String { text.replacing("\r", with: "").replacing("\n", with: "⏎") }

    // MARK: The words

    private static func keepingWords() {
        typealias Mac = KeepingMac
        func going(_ title: String = "Fix the login loop", _ goes: Date, more: [(Date, String)] = []) -> ClaudeKeeping.Going {
            let all = [(goes, "/s/shop")] + more
            return .init(title: title, place: .init(folder: "/s/shop", name: "shop"), file: URL(fileURLWithPath: "/none"),
                         all: all.map { .init(time: $0.0.addingTimeInterval(-30 * 86400), folder: $0.1) })
        }
        func line(_ goes: Date, _ now: Date = Mac.now, shown: String = "/s/shop", title: String = "Fix the login loop", more: [(Date, String)] = []) -> String {
            ClaudeKeeping.line(going(title, goes, more: more), shown: shown, now: now, calendar: Mac.calendar)
        }
        let begin = "Claude Code deletes “Fix the login loop”"
        for days in 2 ... 7 { check(line(Mac.at(2026, 12, 28 + days)) == "\(begin) in \(days) days.", "\(days) days before, the line says so") }
        check(line(Mac.at(2026, 12, 29, 0, 5)) == "\(begin) tomorrow." && line(Mac.at(2026, 12, 29, 23, 55)) == "\(begin) tomorrow.", "Tomorrow is the next day by the calendar, however few hours it is away")
        check(line(Mac.at(2026, 12, 28, 23, 59)) == "\(begin) today." && line(Mac.at(2026, 12, 28, 10, 1)) == "\(begin) today.", "and today is the same one")
        check(line(Mac.at(2026, 12, 28, 23, 59), Mac.at(2026, 12, 28, 23, 58)) == "\(begin) today." && line(Mac.at(2026, 12, 29, 0, 1), Mac.at(2026, 12, 28, 23, 58)) == "\(begin) tomorrow.", "also a moment before midnight")
        check(line(Mac.now) == "\(begin) the next time it runs." && line(Mac.at(2026, 11, 1)) == "\(begin) the next time it runs.", "Past it, it goes the next time Claude Code runs")
        let past = (0 ..< 11).map { _ in (Mac.at(2026, 12, 20), "/s/site") }
        check(line(Mac.at(2026, 12, 1), more: past) == "Claude Code deletes 12 chats the next time it runs.", "and of several the line says how many")
        check(line(Mac.at(2026, 12, 1), more: [(Mac.at(2026, 12, 30), "/s/site")]) == "\(begin) the next time it runs.", "One that goes later isn't counted with them")
        check(line(Mac.at(2026, 12, 29), shown: "/s/site") == "\(begin) in shop tomorrow." && line(Mac.now, shown: "") == "\(begin) in shop the next time it runs.", "On another project's page the line says in which one it is")
        // The clocks go forward on 28 March 2027 at two in the morning, and back on 31 October.
        check(line(Mac.at(2027, 3, 29, 0, 30), Mac.at(2027, 3, 27, 23, 30)) == "\(begin) in 2 days." && line(Mac.at(2027, 11, 1, 0, 10), Mac.at(2027, 10, 31, 0, 10)) == "\(begin) tomorrow.", "Over a change of the clocks the days are the calendar's")
        let long = line(Mac.at(2026, 12, 30), title: String(repeating: "abcdefghi ", count: 20))
        check(long == "Claude Code deletes “abcdefghi abcdefghi abcdefghi abcdefghi…” in 2 days.", "A long title is cut after 40 characters: \(long)")
        check(line(Mac.at(2026, 12, 30), title: "**Bold**\n[a](b)\u{2028}now") == "Claude Code deletes “**Bold** [a](b) now” in 2 days.", "Marks in a title stay marks, and it is one line")

        func count(_ goes: Date, _ more: [(Date, String)] = [], title: String = "Fix the login loop") -> String { ClaudeKeeping.count(going(title, goes, more: more), now: Mac.now, calendar: Mac.calendar) }
        let soon = (0 ..< 11).map { (Mac.at(2027, 1, 4), "/s/\($0 % 3)") }
        check(count(Mac.at(2027, 1, 3)) == "“Fix the login loop” goes on 3 January.", "The sheet says of one when it goes")
        check(count(Mac.at(2027, 1, 3), [(Mac.at(2027, 1, 4), "/s/shop")]) == "2 chats go in the next 7 days, the first on 3 January.", "of several in one project how many")
        check(count(Mac.at(2027, 1, 3), soon) == "12 chats in 4 projects go in the next 7 days, the first on 3 January.", "and in how many projects: \(count(Mac.at(2027, 1, 3), soon))")
        check(count(Mac.at(2026, 12, 1)) == "“Fix the login loop” goes the next time it runs." && count(Mac.at(2026, 12, 1), past) == "12 chats in 2 projects go the next time it runs.", "Past the day it says the same as the line")
        check(count(Mac.at(2026, 12, 1), [(Mac.at(2026, 12, 2), "/s/shop"), (Mac.at(2027, 1, 2), "/s/site")]) == "2 chats go the next time it runs.", "with the same number")

        let said: [(ClaudeKeeping.State, String)] = [
            (.standard, "Claude Code deletes a chat 30 days after its last use."), (.set(days: 3650), "Claude Code deletes a chat 3650 days after its last use."),
            (.set(days: 1), "Claude Code deletes a chat 1 day after its last use."), (.managed(days: 14), "Your organization has Claude Code delete a chat 14 days after its last use."),
            (.managed(days: nil), "Your organization decides how long Claude Code keeps chats."), (.paused, "Claude Code can't use its settings file, and deletes nothing until it can.")]
        for (state, words) in said { check(ClaudeKeeping.sentence(state) == words, "What Claude Code does with its chats is said as it is: \(words)") }
        check(ClaudeKeeping.own([]) == nil && ClaudeKeeping.own([("studio-site", 14)]) == "studio-site has a value of its own, 14 days: a chat begun there still deletes older ones, in every project."
              && ClaudeKeeping.own([("a", 14), ("b", 1)]) == "2 projects have values of their own, the lowest 1 day: a chat begun there still deletes older ones, in every project.",
              "A project with a lower number of its own is named")
    }

    // MARK: Which chats

    private static func keepingChats(_ root: URL) throws {
        var mac = try KeepingMac(root.appendingPathComponent("a"))
        try mac.chat("shop", "Twenty-two days", days: 22)
        check(mac.going(["shop"]) == nil, "A chat of 22 days ago is no reason for a line")
        try mac.chat("shop", "Twenty-three days", days: 23)
        check(mac.going(["shop"])?.title == "Twenty-three days" && mac.going(["shop"])?.all.count == 1, "One of 23 days ago is, a week before it goes")
        try mac.chat("site", "The oldest", days: 28)
        try mac.chat("notes", "In between", days: 25)
        let first = mac.going(["shop", "site", "notes"])
        check(first?.title == "The oldest" && first?.place == mac.place("site") && first?.all.count == 3 && Set(first?.all.map(\.folder) ?? []).count == 3, "Of all projects the oldest is the one that is named")
        check(first.map { ClaudeKeeping.line($0, shown: mac.folder("shop"), now: KeepingMac.now, calendar: KeepingMac.calendar) } == "Claude Code deletes “The oldest” in site in 2 days.", "also from another project's page")
        check(mac.going(["shop", "shop"])?.all.count == 1 && mac.going([]) == nil && mac.going(["gone"]) == nil, "A folder counts once, and one that isn't there for nothing")

        mac = try KeepingMac(root.appendingPathComponent("b"))
        let folder = mac.projects.appendingPathComponent(Sessions.folderName(mac.folder("shop")))
        let agent = try mac.chat("shop", "Of an agent", days: 29, id: "agent-1234")
        try fm.createDirectory(at: folder.appendingPathComponent("0/subagents"), withIntermediateDirectories: true)
        let inner = folder.appendingPathComponent("0/subagents/\(UUID().uuidString).jsonl")
        try fm.copyItem(at: agent, to: inner)
        KeepingMac.date(inner, KeepingMac.now.addingTimeInterval(-29 * 86400))
        try mac.chat("shop", "By another program", days: 29, first: "sdk-py", last: "sdk-py")
        try mac.chat("shop", "Begun in Claude Desktop", days: 29, first: "claude-desktop")
        try mac.chat("shop", "Gone on with in Claude Desktop", days: 29, last: "claude-desktop")
        let target = try mac.chat("site", "Behind a link", days: 29)
        try fm.createSymbolicLink(at: folder.appendingPathComponent(UUID().uuidString + ".jsonl"), withDestinationURL: target)
        check(mac.going(["shop"]) == nil, "Not counted: a file that is no chat, a subagent's, one of another program's, and those of Claude Desktop, which Claude Code keeps: \(mac.going(["shop"])?.title ?? "")")
        let id = UUID().uuidString.lowercased()
        try mac.chat("shop", "Its first message", days: 27, id: id, first: "sdk-cli", last: "sdk-cli")
        check(mac.going(["shop"]) == nil, "One of claude -p that the app doesn't know isn't listed")
        let record = ViewChat(folder: mac.folder("shop"), harness: "claude", session: id, title: "From the Chat view", time: KeepingMac.now)
        check(mac.going(["shop"], records: [record])?.title == "From the Chat view", "One of the Chat view's counts, by the name it has there")
        let desktop = UUID().uuidString.lowercased()
        try mac.chat("shop", "Moved on", days: 29, id: desktop, first: "sdk-cli", last: "claude-desktop")
        check(mac.going(["shop"], records: [record, ViewChat(folder: mac.folder("shop"), harness: "claude", session: desktop, title: "Moved on", time: KeepingMac.now)])?.title == "From the Chat view",
              "but not once it was gone on with in Claude Desktop")

        mac = try KeepingMac(root.appendingPathComponent("c"))
        for index in 0 ..< 60 { try mac.chat("shop", "Chat \(index)", days: Double(index) / 10) }
        let old = try mac.chat("shop", "Under them all", days: 29)
        let found = mac.going(["shop"])
        check(Sessions.list(for: mac.folder("shop"), in: mac.projects).contains { $0.title == "Under them all" } == false && found?.title == "Under them all", "With more than fifty newer ones, which are all the list reads, the oldest is still found")
        check(found?.stands == true, "It stands as long as its file does")
        KeepingMac.date(old, KeepingMac.now)
        check(found?.stands == false && mac.going(["shop"]) == nil, "and not once it was gone on with")
        try fm.removeItem(at: old)
        check(found?.stands == false, "nor once it is gone")
        // An hour before or after a change of the clocks the week is the calendar's and the hours' both.
        let spring = KeepingMac.at(2027, 3, 21, 23, 30)
        try mac.chat("spring", "Over the change", days: 23, now: spring)
        check(mac.going(["spring"], now: spring) == nil && mac.going(["spring"], now: spring.addingTimeInterval(3600)) != nil, "No line says 8 days")
    }

    // MARK: What the settings say

    private static func keepingStates(_ root: URL) throws {
        var made = 0
        func mac() throws -> KeepingMac { made += 1; return try KeepingMac(root.appendingPathComponent("\(made)")) }
        func user(_ text: String) throws -> ClaudeKeeping.State { let mac = try mac(); try mac.put(text, mac.settings); return ClaudeKeeping.state(mac.places) }
        check(ClaudeKeeping.state(try mac().places) == .standard, "Without a settings file Claude Code goes by its own 30 days")
        check(try user(#"{"model":"x"}"#) == .standard && user(#"{"env":{"cleanupPeriodDays":5},"x":["cleanupPeriodDays"]}"#) == .standard, "nor does one without the number at its top say otherwise")
        check(try user(#"{"cleanupPeriodDays":30}"#) == .set(days: 30) && user(#"{"a":1,"cleanupPeriodDays":7.0}"#) == .set(days: 7) && user("\u{FEFF}{\r\n\"cleanupPeriodDays\" : 3650}") == .set(days: 3650), "A number of the person's own is read, whatever it is")
        // Each of these was tried with Claude Code 2.1.353: it deletes nothing.
        for text in [#"{"cleanupPeriodDays":0}"#, #"{"cleanupPeriodDays":"90"}"#, #"{"cleanupPeriodDays":null}"#, #"{"cleanupPeriodDays":1.5}"#, "{\"model\":", "{\n// mine\n\"a\":1}", "{\"a\":1,}", "", "[]"] {
            check(try user(text) == .paused, "One that Claude Code refuses or can't read deletes nothing: \(flat(text))")
        }
        let closed = try mac()
        try closed.put("{}", closed.settings)
        chmod(closed.settings.path, 0)
        let folder = try mac()
        try fm.createDirectory(at: folder.settings, withIntermediateDirectories: true)
        let large = try mac()
        try large.put("{\"a\":\"" + String(repeating: "x", count: ClaudeKeeping.largest) + "\"}", large.settings)
        check(ClaudeKeeping.state(closed.places) == .paused && ClaudeKeeping.state(folder.places) == .paused && ClaudeKeeping.state(large.places) == .paused, "Nor does one that may not be read, a folder in its place, or one that is no settings file")

        func managed(_ write: (KeepingMac) throws -> Void) throws -> ClaudeKeeping.State { let mac = try mac(); try mac.put(#"{"cleanupPeriodDays":9}"#, mac.settings); try write(mac); return ClaudeKeeping.state(mac.places) }
        check(try managed { try $0.put(#"{"cleanupPeriodDays":14}"#, $0.managed) } == .managed(days: 14), "The administrator's file goes before the person's")
        check(try managed { try $0.put(#"{"cleanupPeriodDays":14}"#, $0.managed); try $0.put(#"{"cleanupPeriodDays":15}"#, $0.managed.deletingPathExtension().appendingPathExtension("d").appendingPathComponent("10-a.json"))
            try $0.put(#"{"cleanupPeriodDays":16}"#, $0.managed.deletingPathExtension().appendingPathExtension("d").appendingPathComponent("20-b.json")) } == .managed(days: 16), "the last of the files beside it before that")
        check(try managed { mac in try mac.put("", mac.profile); try PropertyListSerialization.data(fromPropertyList: ["cleanupPeriodDays": 21], format: .binary, options: 0).write(to: mac.profile); try mac.put(#"{"cleanupPeriodDays":14}"#, mac.managed) } == .managed(days: 21), "a configuration profile before both")
        check(try managed { try $0.put(#"{"settings":{"cleanupPeriodDays":3}}"#, $0.places.server) } == .managed(days: nil), "and the organization's server before all of them, whose number isn't guessed")
        check(try managed { try $0.put(#"{"cleanupPeriodDays":"soon"}"#, $0.managed) } == .managed(days: nil) && managed { try $0.put(#"{"other":1}"#, $0.managed); try $0.put("{}", $0.places.server) } == .set(days: 9), "A number that can't be told is still the organization's, and files without one say nothing")

        let own = try mac(), names = ["shop", "site", "notes", "loose"]
        try own.put(#"{"cleanupPeriodDays":14}"#, URL(fileURLWithPath: own.folder("shop") + "/.claude/settings.json"))
        try own.put(#"{"cleanupPeriodDays":5}"#, URL(fileURLWithPath: own.folder("shop") + "/.claude/settings.local.json"))
        try own.put(#"{"cleanupPeriodDays":3650}"#, URL(fileURLWithPath: own.folder("site") + "/.claude/settings.json"))
        try own.put(#"{"model":"x"}"#, URL(fileURLWithPath: own.folder("notes") + "/.claude/settings.json"))
        let lower = ClaudeKeeping.lower(names.map(own.folder))
        check(lower.count == 1 && lower.first?.folder == own.folder("shop") && lower.first?.days == 5, "Of the projects those with a lower number are told, the local file's before the shared one's")
        check(ClaudeKeeping.lower(names.map(own.folder), than: 5).isEmpty && ClaudeKeeping.lower(names.map(own.folder), than: 6).count == 1, "Lower than what holds now, where nothing is kept yet")
        check(ClaudeKeeping.Places.here.user == ClaudeSettings.user && ClaudeKeeping.Places.here.managed == ClaudeSettings.managed, "The app looks where Claude Code does")
    }
}
