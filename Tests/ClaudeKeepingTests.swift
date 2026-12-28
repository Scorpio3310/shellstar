import AppKit
import Foundation
import SwiftUI

/// Keep Chats: which chat Claude Code deletes first and when, the words for it, and the one line in its settings that keeps them.
/// Everything is in made-up folders with dated files and a clock of its own; the account's ~/.claude is never looked at.
/// SHELLSTAR_TEST_ONLY=keeping runs these alone, and SHELLSTAR_RENDER_ONLY=keeping draws the line, the sheet and the row.
extension Tests {
    static func claudeKeeping(_ root: URL) async throws {
        let base = root.appendingPathComponent("keeping")
        keepingWords()
        try keepingChats(base.appendingPathComponent("chats"))
        try keepingStates(base.appendingPathComponent("states"))
        keepingText()
        try keepingFile(base.appendingPathComponent("file"))
        try await keepingLooks(base.appendingPathComponent("looks"))
        try await keepingPage(base.appendingPathComponent("page"))
        try await keepingSheet(base.appendingPathComponent("sheet"))
        try await keepingSettings(base.appendingPathComponent("settings"))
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
        func going(_ projects: [String], records: [ViewChat] = [], now: Date = now, limits: [ClaudeKeeping.Limit] = [.init()]) -> ClaudeKeeping.Going? {
            ClaudeKeeping.going(projects.map(place), records: records, root: self.projects, now: now, calendar: Self.calendar, limits: limits)
        }
        /// A project's own number, in its shared settings.
        func own(_ project: String, _ days: Int?) throws {
            let file = URL(fileURLWithPath: folder(project) + "/.claude/settings.json")
            if let days { try put("{\"cleanupPeriodDays\":\(days)}", file) } else { try fm.removeItem(at: file) }
        }
        func put(_ text: String, _ file: URL) throws {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        var source: ClaudeKeeping.Source {
            .init(looks: true, places: { [places] in places }, root: { [projects] in projects }, now: { Self.now }, calendar: Self.calendar)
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
        check(long == "Claude Code deletes “" + Array(repeating: "abcdefghi", count: 20).joined(separator: " ") + "” in 2 days.", "A long title is whole in the sentence; the row cuts it: \(long)")
        check(line(Mac.at(2026, 12, 30), title: "**Bold**\n[a](b)\u{2028}now") == "Claude Code deletes “**Bold** [a](b) now” in 2 days.", "Marks in a title stay marks, and it is one line")

        func count(_ goes: Date, _ more: [(Date, String)] = [], title: String = "Fix the login loop") -> String { ClaudeKeeping.count(going(title, goes, more: more), now: Mac.now, calendar: Mac.calendar) }
        let soon = (0 ..< 11).map { (Mac.at(2027, 1, 4), "/s/\($0 % 3)") }
        check(count(Mac.at(2027, 1, 3)) == "“Fix the login loop” goes on 3 January.", "The sheet says of one when it goes")
        check(count(Mac.at(2027, 1, 3), [(Mac.at(2027, 1, 4), "/s/shop")]) == "2 chats go in the next 7 days, the first on 3 January.", "of several in one project how many")
        check(count(Mac.at(2027, 1, 3), soon) == "12 chats in 4 projects go in the next 7 days, the first on 3 January.", "and in how many projects: \(count(Mac.at(2027, 1, 3), soon))")
        check(count(Mac.at(2026, 12, 1)) == "“Fix the login loop” goes the next time it runs." && count(Mac.at(2026, 12, 1), past) == "12 chats in 2 projects go the next time it runs.", "Past the day it says the same as the line")
        check(count(Mac.at(2026, 12, 1), [(Mac.at(2026, 12, 2), "/s/shop"), (Mac.at(2027, 1, 2), "/s/site")]) == "2 chats go the next time it runs.", "with the same number")

        // By a project's own lower number, 14 days here: whose settings have it, or where Claude Code has to run for it.
        let shop = ClaudeKeeping.Place(folder: "/s/shop", name: "shop"), site = ClaudeKeeping.Place(folder: "/s/studio-site", name: "studio-site"), docs = ClaudeKeeping.Place(folder: "/s/docs", name: "docs")
        func theirs(_ by: [ClaudeKeeping.Place], _ goes: Date, of place: ClaudeKeeping.Place = shop, more: [(Date, String)] = []) -> ClaudeKeeping.Going {
            .init(title: "Fix the login loop", place: place, file: URL(fileURLWithPath: "/none"), all: ([(goes, place.folder)] + more).map { .init(time: $0.0.addingTimeInterval(-14 * 86400), folder: $0.1) }, limit: .init(days: 14, by: by))
        }
        let lines: [([ClaudeKeeping.Place], Date, ClaudeKeeping.Place, String, String)] = [
            ([site], Mac.at(2026, 12, 30), shop, "/s/shop", "\(begin) in 2 days, by studio-site's settings."), ([site], Mac.at(2026, 12, 29), shop, "/s/docs", "\(begin) in shop tomorrow, by studio-site's settings."),
            ([site], Mac.at(2026, 12, 28, 20), shop, "/s/studio-site", "\(begin) in shop today, by this project's settings."), ([docs], Mac.at(2026, 12, 30), shop, "/s/shop", "\(begin) in 2 days, by docs' settings."),
            ([shop], Mac.at(2026, 12, 30), shop, "/s/shop", "\(begin) in 2 days."), ([shop], Mac.at(2026, 12, 30), shop, "/s/docs", "\(begin) in shop in 2 days."), ([site, docs], Mac.at(2026, 12, 30), shop, "/s/shop", "\(begin) in 2 days, by the settings of 2 projects."),
            ([site], Mac.at(2026, 12, 1), shop, "/s/shop", "\(begin) the next time it runs in studio-site."), ([site], Mac.at(2026, 12, 1), shop, "/s/studio-site", "\(begin) in shop the next time it runs in this project."),
            ([shop], Mac.at(2026, 12, 1), shop, "/s/shop", "\(begin) the next time it runs in this project."), ([shop], Mac.at(2026, 12, 1), shop, "/s/docs", "\(begin) in shop the next time it runs there."), ([site, docs], Mac.at(2026, 12, 1), shop, "/s/shop", "\(begin) the next time it runs in one of 2 projects.")]
        for (by, goes, place, shown, words) in lines {
            let made = ClaudeKeeping.line(theirs(by, goes, of: place), shown: shown, now: Mac.now, calendar: Mac.calendar)
            check(made == words, "By a project's own number, the line says whose: \(made)")
        }
        let both = theirs([site], Mac.at(2026, 12, 1), more: [(Mac.at(2026, 12, 2), "/s/studio-site"), (Mac.at(2026, 12, 30), "/s/docs")]), coming = theirs([site], Mac.at(2027, 1, 3), more: [(Mac.at(2027, 1, 4), "/s/studio-site")])
        check(ClaudeKeeping.line(both, shown: "/s/shop", now: Mac.now, calendar: Mac.calendar) == "Claude Code deletes 2 chats the next time it runs in studio-site." && ClaudeKeeping.count(both, now: Mac.now, calendar: Mac.calendar) == "2 chats in 2 projects go the next time it runs in studio-site.", "Line and sheet say the same of several, with the same number")
        check(ClaudeKeeping.count(coming, now: Mac.now, calendar: Mac.calendar) == "2 chats in 2 projects go in the next 7 days, the first on 3 January, by studio-site's settings."
              && ClaudeKeeping.count(theirs([shop], Mac.at(2027, 1, 3)), now: Mac.now, calendar: Mac.calendar) == "“Fix the login loop” goes on 3 January.", "and the sheet names the project where it takes another one's chats")
        // Two projects with numbers of their own: where the one that one stands in takes the chat as well, the line names that one.
        func two(_ ages: [Double], _ first: Int = 8, _ second: Int = 9) -> ClaudeKeeping.Going {
            let low = first == second ? [ClaudeKeeping.Limit(days: first, by: [site, docs])] : [.init(days: first, by: [site]), .init(days: second, by: [docs])]
            return .init(title: "Fix the login loop", place: shop, file: URL(fileURLWithPath: "/none"), all: ages.map { .init(time: Mac.now.addingTimeInterval(-$0 * 86400), folder: "/s/shop") }, limit: low[0], theirs: low)
        }
        let standing: [(ClaudeKeeping.Going, String, String)] = [
            (two([11, 10]), "/s/docs", "Claude Code deletes 2 chats the next time it runs in this project."), (two([11, 10]), "/s/studio-site", "Claude Code deletes 2 chats the next time it runs in this project."),
            (two([11, 10]), "/s/shop", "Claude Code deletes 2 chats the next time it runs in studio-site."), (two([10, 8.5]), "/s/docs", "\(begin) in shop the next time it runs in this project."),
            (two([8.5]), "/s/docs", "\(begin) in shop the next time it runs in studio-site."), (two([6]), "/s/docs", "\(begin) in shop in 2 days, by studio-site's settings."),
            (two([6], 8, 8), "/s/docs", "\(begin) in shop in 2 days, by this project's settings."), (two([9], 8, 8), "/s/docs", "\(begin) in shop the next time it runs in this project."),
            (two([6], 8, 8), "/s/shop", "\(begin) in 2 days, by the settings of 2 projects.")]
        for (going, shown, words) in standing {
            let made = ClaudeKeeping.line(going, shown: shown, now: Mac.now, calendar: Mac.calendar)
            check(made == words, "In the project one stands in, what a chat begun there takes comes first: \(made)")
        }
        check(ClaudeKeeping.count(two([11, 10]), shown: "/s/docs", now: Mac.now, calendar: Mac.calendar) == "2 chats go the next time it runs in docs." && ClaudeKeeping.count(two([10, 8.5]), shown: "/s/docs", now: Mac.now, calendar: Mac.calendar) == "“Fix the login loop” goes the next time it runs in docs."
              && ClaudeKeeping.count(two([10, 8.5]), now: Mac.now, calendar: Mac.calendar) == "2 chats go the next time it runs in studio-site.", "The sheet opened there has the same number and names the same project, and the one from Settings the lowest")
        check(ClaudeKeeping.help(two([10]).on("/s/docs", Mac.now)) == "docs has a value of its own, 9 days: a chat begun there deletes older ones, in every project.", "and so does the line's help")

        check(ClaudeKeeping.help(both) == "studio-site has a value of its own, 14 days: a chat begun there deletes older ones, in every project." && ClaudeKeeping.help(going("Fix", Mac.now)) == "Claude Code deletes a chat 30 days after its last use, the next time it runs.", "The line's help says what it goes by")

        let said: [(ClaudeKeeping.State, String)] = [
            (.standard, "Claude Code deletes a chat 30 days after its last use."), (.set(days: 3650), "Claude Code deletes a chat 3650 days after its last use."),
            (.set(days: 1), "Claude Code deletes a chat 1 day after its last use."), (.managed(days: 14), "Your organization has Claude Code delete a chat 14 days after its last use."),
            (.managed(days: nil), "Your organization decides how long Claude Code keeps chats."), (.paused, "Claude Code can't use its settings file, and deletes nothing until it can.")]
        for (state, words) in said { check(ClaudeKeeping.sentence(state) == words, "What Claude Code does with its chats is said as it is: \(words)") }
        check(ClaudeKeeping.own([]) == nil && ClaudeKeeping.own([("studio-site", 14)]) == "studio-site has a value of its own, 14 days: a chat begun there still deletes older ones, in every project."
              && ClaudeKeeping.own([("a", 14), ("b", 1)]) == "2 projects have values of their own, the lowest 1 day: a chat begun there still deletes older ones, in every project.",
              "A project with a lower number of its own is named")
        check(ClaudeKeeping.fault(.kept) == nil && [ClaudeKeeping.Written.there(90), .there(nil), .readOnly, .broken, .changed, .unfit].allSatisfy { ClaudeKeeping.fault($0)?.contains("othing was written") == true },
              "Whatever keeps the line from being written, the sheet says that nothing was")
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

        // A lower number of one project's takes every project's chats sooner.
        mac = try KeepingMac(root.appendingPathComponent("own"))
        try mac.chat("shop", "Six days", days: 6)
        try mac.chat("shop", "Twelve days", days: 12)
        try mac.chat("site", "Eight days", days: 8)
        let low = [ClaudeKeeping.Limit(), .init(days: 14, by: [mac.place("site")])]
        check(mac.going(["shop", "site"]) == nil, "By Claude Code's own 30 days none of these goes within a week")
        let sooner = mac.going(["shop", "site"], limits: low)
        check(sooner?.title == "Twelve days" && sooner?.all.count == 2 && sooner?.limit.days == 14 && sooner?.limit.by == [mac.place("site")] && sooner?.turn == KeepingMac.now.addingTimeInterval(18 * 86400),
              "by the 14 days of one project two do, also in the other one, and any run takes the first in 18 days")
        try mac.chat("shop", "Twenty days", days: 20)
        check(mac.going(["shop", "site"], limits: low).map { ClaudeKeeping.line($0, shown: mac.folder("shop"), now: KeepingMac.now, calendar: KeepingMac.calendar) } == "Claude Code deletes “Twenty days” the next time it runs in site.", "One that is past it goes the next time Claude Code runs there: the line never says that there is time")
        try mac.chat("shop", "Thirty-one days", days: 31)
        try mac.chat("site", "Twenty-five days", days: 25)
        let any = mac.going(["shop", "site"], limits: low)
        check(any?.title == "Thirty-one days" && any?.limit == .init() && any?.all.count == 2 && any?.turn == nil && any.map { ClaudeKeeping.line($0, shown: mac.folder("shop"), now: KeepingMac.now, calendar: KeepingMac.calendar) } == "Claude Code deletes “Thirty-one days” the next time it runs.",
              "What is past the 30 days comes first, as any run takes it")
        check(mac.going(["shop", "site"], limits: [low[1]])?.all.count == 5 && mac.going(["shop"], limits: []) == nil, "Once Claude Code's own settings have a number, only the project's own is a danger")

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
        let lower = ClaudeKeeping.lower(names.map(own.place))
        check(lower.count == 1 && lower.first?.place == own.place("shop") && lower.first?.days == 5 && lower.first?.file.path == own.folder("shop") + "/.claude/settings.local.json", "Of the projects those with a lower number are told, the local file's before the shared one's")
        check(ClaudeKeeping.lower(names.map(own.place), than: 5).isEmpty && ClaudeKeeping.lower(names.map(own.place), than: 6).count == 1, "Lower than what holds now, where nothing is kept yet")
        let few = [("a", 5), ("b", 5), ("c", 9)].map { ClaudeKeeping.Own(place: own.place($0.0), days: $0.1, file: own.settings) }, least = [ClaudeKeeping.Limit(days: 5, by: [own.place("a"), own.place("b")]), .init(days: 9, by: [own.place("c")])]
        check(ClaudeKeeping.limits(.standard, []) == [.init()] && ClaudeKeeping.limits(.standard, few) == [.init()] + least && ClaudeKeeping.limits(.set(days: 3650), few) == least, "There is a warning by Claude Code's own days until somebody sets a number, and by the lowest of the projects' as long as one stands")
        check(ClaudeKeeping.limits(.set(days: 30), []).isEmpty && ClaudeKeeping.limits(.managed(days: 14), few).isEmpty && ClaudeKeeping.limits(.managed(days: nil), few).isEmpty && ClaudeKeeping.limits(.paused, few).isEmpty, "None by a number that holds for all, an organization's, which goes before a project's, or while nothing is deleted")
        check(ClaudeKeeping.Places.here.user == ClaudeSettings.user && ClaudeKeeping.Places.here.managed == ClaudeSettings.managed && !ClaudeKeeping.Source().looks, "The app looks where Claude Code does, and the checks nowhere by themselves")
    }

    // MARK: The one line

    private static func keepingText() {
        let line = #""cleanupPeriodDays": 3650"#
        /// The old text, what is to come of it, and whether exactly one line is new.
        let cases: [(name: String, old: String, new: String, one: Bool)] = [
            ("two spaces", "{\n  \"model\": \"x\",\n  \"env\": {}\n}\n", "{\n  \(line),\n  \"model\": \"x\",\n  \"env\": {}\n}\n", true),
            ("tabs", "{\n\t\"a\": 1\n}\n", "{\n\t\(line),\n\t\"a\": 1\n}\n", true),
            ("no newline at the end", "{\n    \"a\": 1\n}", "{\n    \(line),\n    \"a\": 1\n}", true),
            ("an empty line first", "{\n\n  \"a\": 1\n}\n", "{\n  \(line),\n\n  \"a\": 1\n}\n", true),
            ("blanks after the brace", "{  \n  \"a\": 1\n}\n", "{\n  \(line),  \n  \"a\": 1\n}\n", true),
            ("CRLF", "{\r\n  \"a\": 1\r\n}\r\n", "{\r\n  \(line),\r\n  \"a\": 1\r\n}\r\n", true),
            ("a byte order mark", "\u{FEFF}{\n  \"a\": 1\n}\n", "\u{FEFF}{\n  \(line),\n  \"a\": 1\n}\n", true),
            ("the key inside env", "{\n  \"env\": {\"cleanupPeriodDays\": \"5\"}\n}\n", "{\n  \(line),\n  \"env\": {\"cleanupPeriodDays\": \"5\"}\n}\n", true),
            ("braces, slashes and an emoji in strings", "{\n  \"a\": \"{ } // /* \\\" 😀\\u00e9\",\n  \"b\": [ {} ]\n}\n", "{\n  \(line),\n  \"a\": \"{ } // /* \\\" 😀\\u00e9\",\n  \"b\": [ {} ]\n}\n", true),
            ("numbers as they were written", "{\n  \"a\": 1.0e3, \"b\": 12345678901234567890\n}\n", "{\n  \(line),\n  \"a\": 1.0e3, \"b\": 12345678901234567890\n}\n", true),
            ("one line", "{\"a\":1}", "{\(line),\"a\":1}", false), ("nothing in it but a blank", "{ }\n", "{\n  \(line)\n }\n", false), ("one line with blanks", "{ \"a\": 1 }\n", "{ \(line), \"a\": 1 }\n", false),
            ("nothing in it", "{}\n", "{\n  \(line)\n}\n", false), ("nothing in it, CRLF", "{}\r\n", "{\r\n  \(line)\r\n}\r\n", false),
            ("an empty object over two lines", "{\n}\n", "{\n  \(line)\n}\n", true),
            ("blanks before the brace", "\n  {\n    \"a\": 1\n  }\n", "\n  {\n    \(line),\n    \"a\": 1\n  }\n", true),
            ("an empty file", "", "{\n  \(line)\n}\n", false), ("a mark alone", "\u{FEFF}", "\u{FEFF}{\n  \(line)\n}\n", false)]
        for item in cases {
            let old = Data(item.old.utf8), made = ClaudeKeeping.adding(to: old)
            check(made == Data(item.new.utf8), "\(item.name): the line stands first, laid out as the next one: \(flat(made.map { String(decoding: $0, as: UTF8.self) } ?? "nothing"))")
            guard let made else { continue }
            // Nothing else is new: with our piece cut out it is the old file, byte for byte.
            let same = zip(old, made).prefix { $0 == $1 }.count, tail = zip(old.reversed(), made.reversed()).prefix { $0 == $1 }.count
            check(same + tail >= old.count && made.count > old.count, "\(item.name): with the piece cut out the old file is there again")
            func lines(_ data: Data) -> [Data] { data.split(separator: 0x0A, omittingEmptySubsequences: false).map { Data($0) } }
            if item.one {
                var rest = lines(made)
                let new = rest.firstIndex { String(decoding: $0, as: UTF8.self).contains(line) && !lines(old).contains($0) }
                if let new { rest.remove(at: new) }
                check(rest.count == lines(old).count, "\(item.name): exactly one line is new")
            }
            let before = item.old.isEmpty || item.old == "\u{FEFF}" ? [:] : (try? JSONSerialization.jsonObject(with: Data(item.old.replacingOccurrences(of: "\u{FEFF}", with: "").utf8))) as? NSDictionary
            let after = ((try? JSONSerialization.jsonObject(with: Data(item.new.replacingOccurrences(of: "\u{FEFF}", with: "").utf8))) as? NSDictionary)?.mutableCopy() as? NSMutableDictionary
            check(after?["cleanupPeriodDays"] as? Int == 3650, "\(item.name): another reader finds the number too")
            after?.removeObject(forKey: "cleanupPeriodDays")
            check(after == before, "\(item.name): and everything else as it was")
        }
        // Bytes that are no text stay the bytes they were.
        let odd = Data("{\n  \"a\": \"".utf8) + Data([0xFF, 0xC3]) + Data("\"\n}\n".utf8)
        check(ClaudeKeeping.adding(to: odd) == Data("{\n  \(line),\n  \"a\": \"".utf8) + Data([0xFF, 0xC3]) + Data("\"\n}\n".utf8), "Bytes that are no letters stay as they are")
        for text in ["{\"cleanupPeriodDays\": 30}", "{\"cleanup\\u0050eriodDays\": 30}", "[]", "{\"a\":1,}", "{\"a\":1} x", "{// c\n\"a\":1}", "x", "7", "\"{\"", "{\"a\":1"] {
            check(ClaudeKeeping.adding(to: Data(text.utf8)) == nil, "Nothing is made of a file that has the key, or is no object: \(flat(text))")
        }
    }

    /// Everything there is to know of a file: that nothing was written is that all of it is as before.
    struct KeepingFile: Equatable {
        var data: Data?, inode: UInt64 = 0, mode: mode_t = 0, time: [Int] = [], links: UInt16 = 0, flags: UInt32 = 0, target: String?, beside: [String]
        init(_ url: URL) {
            var info = stat()
            if lstat(url.path, &info) == 0 {
                (inode, mode, links, flags) = (info.st_ino, info.st_mode, info.st_nlink, info.st_flags)
                time = [info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec, info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec]
            }
            data = try? Data(contentsOf: url)
            target = try? fm.destinationOfSymbolicLink(atPath: url.path)
            beside = ((try? fm.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []).sorted()
        }
    }

    private static func keepingFile(_ root: URL) throws {
        let old = "{\n  \"model\": \"x\"\n}\n", new = "{\n  \"cleanupPeriodDays\": 3650,\n  \"model\": \"x\"\n}\n"
        var made = 0
        func fresh(_ text: String? = old) throws -> KeepingMac {
            made += 1
            let mac = try KeepingMac(root.appendingPathComponent("\(made)"))
            if let text { try mac.put(text, mac.settings) }
            return mac
        }
        func text(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "nothing" }
        func beside(_ url: URL) -> [String] { KeepingFile(url).beside }

        for mode in [0o600, 0o644, 0o640] as [mode_t] {
            let mac = try fresh(), file = mac.settings
            chmod(file.path, mode)
            setxattr(file.path, "si.shellstar.check", "kept", 4, 0, 0)
            let before = KeepingFile(file)
            check(ClaudeKeeping.write(to: file) == .kept && text(file) == new, "The line is in the file: \(flat(text(file)))")
            let after = KeepingFile(file)
            check(after.mode == before.mode && after.beside == before.beside && getxattr(file.path, "si.shellstar.check", nil, 0, 0, 0) == 4, "with its rights (\(String(mode, radix: 8))) and attributes, and nothing beside it: \(after.beside)")
            check(ClaudeKeeping.state(mac.places) == .set(days: 3650), "and it is what Claude Code goes by")
            let again = KeepingFile(file)
            check(ClaudeKeeping.write(to: file) == .there(3650) && KeepingFile(file) == again, "A second time nothing is written")
        }
        // Who may read it besides its rights.
        let shared = try fresh(), acl = Process()
        acl.executableURL = URL(fileURLWithPath: "/bin/chmod")
        acl.arguments = ["+a", "everyone allow readattr", shared.settings.path]
        try acl.run()
        acl.waitUntilExit()
        chflags(shared.settings.path, UInt32(UF_HIDDEN))
        func rules(_ url: URL) -> String? { acl_get_file(url.path, ACL_TYPE_EXTENDED).flatMap { list in defer { acl_free(UnsafeMutableRawPointer(list)) }; return acl_to_text(list, nil).map { String(cString: $0) } } }
        let list = rules(shared.settings)
        check(list != nil && ClaudeKeeping.write(to: shared.settings) == .kept && rules(shared.settings) == list && KeepingFile(shared.settings).flags & UInt32(UF_HIDDEN) != 0, "An access list goes with it, and so does that it is hidden")

        // Links.
        let linked = try fresh(nil), dots = linked.root.appendingPathComponent("dotfiles/claude.json")
        try linked.put(old, dots)
        try fm.createSymbolicLink(atPath: linked.settings.path, withDestinationPath: "../dotfiles/claude.json")
        let link = KeepingFile(linked.settings)
        check(ClaudeKeeping.File(linked.settings).words.hasSuffix("claude/settings.json, a link to " + shortened(ClaudeKeeping.real(dots.path)!)), "The sheet says where a link leads: \(ClaudeKeeping.File(linked.settings).words)")
        check(ClaudeKeeping.write(to: linked.settings) == .kept && text(dots) == new && KeepingFile(linked.settings).target == link.target && KeepingFile(linked.settings).inode == link.inode && beside(dots) == ["claude.json"], "A link stays the link it was, and the file it leads to has the line")
        let whole = try fresh(nil), elsewhere = whole.root.appendingPathComponent("elsewhere")
        try fm.moveItem(at: whole.claude, to: elsewhere)
        try whole.put(old, elsewhere.appendingPathComponent("settings.json"))
        try fm.createSymbolicLink(at: whole.claude, withDestinationURL: elsewhere)
        check(ClaudeKeeping.write(to: whole.settings) == .kept && text(elsewhere.appendingPathComponent("settings.json")) == new && KeepingFile(whole.claude).target == elsewhere.path, "Nor does a link of the folder change")

        // No file yet.
        let none = try fresh(nil)
        check(!ClaudeKeeping.File(none.settings).there && ClaudeKeeping.write(to: none.settings) == .kept && text(none.settings) == "{\n  \"cleanupPeriodDays\": 3650\n}\n" && KeepingFile(none.settings).mode & 0o777 == 0o600, "Where there is no file, one is made with the line alone, for this account")
        let nothing = none.root.appendingPathComponent("new/.claude/settings.json")
        check(ClaudeKeeping.write(to: nothing) == .kept && beside(nothing) == ["settings.json"], "also where Claude Code has no folder yet")

        // What is left alone, in every byte and with its time.
        func untouched(_ mac: KeepingMac, at url: URL? = nil, _ outcome: ClaudeKeeping.Written, _ why: String) {
            let url = url ?? mac.settings, before = KeepingFile(url), said = ClaudeKeeping.write(to: mac.settings)
            check(said == outcome && KeepingFile(url) == before, "\(why): nothing is written, and nothing lies beside it (\(said))")
        }
        for (text, outcome) in [("{\"cleanupPeriodDays\": 90}", .there(90)), ("{\"cleanupPeriodDays\": 30}", .there(30)), ("{\"cleanupPeriodDays\": 0}", .there(nil)), ("{\"cleanupPeriodDays\": \"90\"}", .there(nil)),
                                ("{\"a\":", .broken), ("{\"a\":1,}", .broken), ("// mine\n{}", .broken), ("[]", .broken), ("no", .broken)] as [(String, ClaudeKeeping.Written)] {
            untouched(try fresh(text), outcome, "A file that says \(flat(text))")
        }
        let locked = try fresh()
        chmod(locked.settings.path, 0o444)
        untouched(locked, .readOnly, "A read-only file")
        let closed = try fresh()
        chmod(closed.claude.path, 0o555)
        untouched(closed, .readOnly, "A file in a read-only folder")
        chmod(closed.claude.path, 0o755)
        let shut = try fresh(nil)
        chmod(shut.claude.path, 0o555)
        untouched(shut, .readOnly, "No file, in a read-only folder")
        chmod(shut.claude.path, 0o755)
        let flagged = try fresh()
        chflags(flagged.settings.path, UInt32(UF_IMMUTABLE))
        untouched(flagged, .readOnly, "A file locked in the Finder")
        chflags(flagged.settings.path, 0)
        // As home-manager and the like have it: a link into a place that is only read.
        let store = try fresh(nil), managed = store.root.appendingPathComponent("store/settings.json")
        try store.put(old, managed)
        chmod(managed.path, 0o444)
        chmod(managed.deletingLastPathComponent().path, 0o555)
        try fm.createSymbolicLink(at: store.settings, withDestinationURL: managed)
        untouched(store, at: managed, .readOnly, "A link into a read-only place")
        check(KeepingFile(store.settings).target == managed.path, "whose link stays")
        chmod(managed.deletingLastPathComponent().path, 0o755)
        let dangling = try fresh(nil)
        try fm.createSymbolicLink(atPath: dangling.settings.path, withDestinationPath: "gone.json")
        untouched(dangling, .unfit, "A link that leads nowhere")
        let folder = try fresh(nil)
        try fm.createDirectory(at: folder.settings, withIntermediateDirectories: true)
        untouched(folder, .unfit, "A folder in its place")
        let pipe = try fresh(nil)
        mkfifo(pipe.settings.path, 0o600)
        let kind = KeepingFile(pipe.root.appendingPathComponent("none")), said = ClaudeKeeping.write(to: pipe.settings)
        check(said == .unfit && beside(pipe.settings) == ["projects", "settings.json"] && kind.data == nil, "A pipe in its place is left alone, and nobody waits for it")
        untouched(try fresh("{\"a\":\"" + String(repeating: "x", count: ClaudeKeeping.largest) + "\"}"), .unfit, "A file over 1 MB")
        let twice = try fresh(), second = twice.root.appendingPathComponent("second.json")
        check(Darwin.link(twice.settings.path, second.path) == 0, "A file can have a second name")
        untouched(twice, .unfit, "A file with a second name, which a new file would part from it")
        let secret = try fresh()
        chmod(secret.settings.path, 0o200)
        untouched(secret, .unfit, "A file that may not be read")
        chmod(secret.settings.path, 0o600)

        // Somebody else writes at the same moment.
        for step in [ClaudeKeeping.Step.read, .made] {
            let other = try fresh()
            var times = 0
            let once = ClaudeKeeping.write(to: other.settings) { if $0 == step { times += 1; if times == 1 { try! Data("{\n  \"model\": \"y\"\n}\n".utf8).write(to: other.settings) } } }
            check(once == .kept && text(other.settings) == new.replacingOccurrences(of: "x", with: "y") && beside(other.settings) == ["projects", "settings.json"], "What another program wrote meanwhile (\(step)) is there afterwards, with the line: \(flat(text(other.settings)))")
            let always = try fresh()
            var turn = 0
            let given = ClaudeKeeping.write(to: always.settings) { if $0 == step { turn += 1; try! Data("{\n  \"turn\": \(turn)\n}\n".utf8).write(to: always.settings) } }
            check(given == .changed && turn == 2 && text(always.settings) == "{\n  \"turn\": 2\n}\n" && beside(always.settings) == ["projects", "settings.json"], "and one that goes on writing keeps its file: after two tries nothing is written")
            // In place, as long as before and with the same time.
            let quiet = try fresh()
            KeepingMac.date(quiet.settings, KeepingMac.now)
            var done = false
            let hidden = ClaudeKeeping.write(to: quiet.settings) { now in
                guard now == step, !done else { return }
                done = true
                let file = open(quiet.settings.path, O_WRONLY)
                pwrite(file, "y", 1, 14)
                close(file)
                KeepingMac.date(quiet.settings, KeepingMac.now)
            }
            check(hidden == .kept && text(quiet.settings).contains("\"y\""), "A change that left the size and the time is seen as well: \(flat(text(quiet.settings)))")
        }
        let came = try fresh(nil)
        var first = true
        let theirs = ClaudeKeeping.write(to: came.settings) { if $0 == .made, first { first = false; try! Data(old.utf8).write(to: came.settings) } }
        check(theirs == .kept && text(came.settings) == new, "A file that came while one was made is not written over: it has the line")
        let gone = try fresh()
        var left = true
        let went = ClaudeKeeping.write(to: gone.settings) { if $0 == .made, left { left = false; try! fm.removeItem(at: gone.settings) } }
        check(went == .kept && text(gone.settings) == "{\n  \"cleanupPeriodDays\": 3650\n}\n", "One that went meanwhile is not brought back")

        // The same words in another file, with other rights: it is that one that stays.
        let same = try fresh()
        chmod(same.settings.path, 0o644)
        var swapped = false
        let other = ClaudeKeeping.write(to: same.settings) {
            guard $0 == .made, !swapped else { return }
            swapped = true
            try! fm.removeItem(at: same.settings)
            try! Data(old.utf8).write(to: same.settings)
            chmod(same.settings.path, 0o600)
        }
        check(other == .kept && text(same.settings) == new && KeepingFile(same.settings).mode & 0o777 == 0o600, "A file put there anew with the same words keeps the rights it has now")

        // A write that fails on the way: a disk that is full, here a limit on how long a file may be.
        let full = try fresh("{\n  \"a\": \"" + String(repeating: "x", count: 20_000) + "\"\n}\n"), before = KeepingFile(full.settings)
        var limit = rlimit()
        getrlimit(RLIMIT_FSIZE, &limit)
        let signal = Darwin.signal(SIGXFSZ, SIG_IGN)
        var small = rlimit(rlim_cur: 8_192, rlim_max: limit.rlim_max)
        setrlimit(RLIMIT_FSIZE, &small)
        let short = ClaudeKeeping.write(to: full.settings)
        setrlimit(RLIMIT_FSIZE, &limit)
        Darwin.signal(SIGXFSZ, signal)
        check(short == .unfit && KeepingFile(full.settings) == before, "A write that ends halfway leaves the old file whole, and no half of the new one: \(short)")
        // At every moment there is a whole file: another program that reads all the time never finds less.
        let read = try fresh(), path = read.settings.path, stop = Shared(false), wrong = Shared(0), looks = Shared(0)
        let reader = Thread {
            while !stop.get() {
                let now = fm.contents(atPath: path).map { String(decoding: $0, as: UTF8.self) }
                if now != old, now != new { wrong.update { $0 += 1 } }
                looks.update { $0 += 1 }
            }
        }
        reader.start()
        for _ in 0 ..< 60 {
            guard ClaudeKeeping.write(to: read.settings) == .kept else { wrong.update { $0 += 1000 }; break }
            let back = read.claude.appendingPathComponent("back")
            try old.write(to: back, atomically: false, encoding: .utf8)
            rename(back.path, path)
        }
        stop.set(true)
        check(wrong.get() == 0 && looks.get() > 60, "Whoever reads it while it is written finds the old file or the new one, never less: \(looks.get()) looks")
    }

    // MARK: In the app

    private static func soon(_ done: () -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + .seconds(20)
        while !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }
    /// A window that is never shown.
    @MainActor private final class KeepingWindow {
        let window: NSWindow
        init(_ view: some View, _ size: CGSize) {
            window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
        }
        var elements: [Element] { window.contentView?.layoutSubtreeIfNeeded(); return Tests.elements(window) }
        func has(_ text: String) -> Bool { elements.contains { $0.text == text } }
        func button(_ text: String) -> Element? { elements.first { $0.role == "AXButton" && $0.text == text } }
        var buttons: [String] { elements.filter { $0.role == "AXButton" && !$0.text.isEmpty }.map(\.text) }
        func end() { window.contentView = nil; window.close() }
    }

    private static func keepingLooks(_ root: URL) async throws {
        let mac = try KeepingMac(root)
        try mac.chat("shop", "Fix the login loop", days: 25)
        let scans = Shared(0), clock = Shared(KeepingMac.now)
        var source = mac.source
        source.root = { [projects = mac.projects] in scans.update { $0 += 1 }; return projects }
        source.now = { clock.get() }
        let keeper = ClaudeKeeper(source, letGo: false), places = [mac.place("shop"), mac.place("site")]
        await keeper.look(places, records: [])
        check(keeper.state == .standard && keeper.line?.title == "Fix the login loop" && scans.get() == 1, "The app looks which chat goes first")
        try mac.chat("site", "Older", days: 28)
        clock.set(KeepingMac.now.addingTimeInterval(3000))
        await keeper.look(places, records: [])
        check(keeper.line?.title == "Fix the login loop" && scans.get() == 1 && keeper.now == clock.get(), "Within an hour it reads no chats again, but counts the days by the clock")
        clock.set(KeepingMac.now.addingTimeInterval(3600))
        await keeper.look(places, records: [])
        check(keeper.line?.title == "Older" && scans.get() == 2, "after that it does")
        try fm.removeItem(at: keeper.going!.file)
        await keeper.look(places, records: [])
        check(keeper.line?.title == "Fix the login loop" && scans.get() == 3, "and at once when the chat it names has gone or was gone on with: the line never says what is no longer so")
        for (text, state) in [(#"{"cleanupPeriodDays":30}"#, .set(days: 30)), (#"{"cleanupPeriodDays":7}"#, .set(days: 7)), (#"{"cleanupPeriodDays":0}"#, .paused), (#"{"cleanupPeriodDays":"90"}"#, .paused), ("{", .paused)] as [(String, ClaudeKeeping.State)] {
            try mac.put(text, mac.settings)
            await keeper.look(places, records: [])
            check(keeper.state == state && keeper.line == nil && scans.get() == 3, "With a number in the settings, or settings that can't be read, no line comes and no chat is read: \(text)")
        }
        try mac.put("{}", mac.settings)
        for file in [mac.managed, mac.managed.deletingPathExtension().appendingPathExtension("d").appendingPathComponent("a.json"), mac.places.server] {
            try mac.put(#"{"cleanupPeriodDays":30}"#, file)
            await keeper.look(places, records: [])
            check(keeper.line == nil, "Nor with the organization's, wherever it stands: \(file.lastPathComponent)")
            try fm.removeItem(at: file)
        }
        await keeper.look(places, records: [])
        check(keeper.line?.title == "Fix the login loop", "Once none is there any more, the line is back")
        let refused = ClaudeKeeper(source, letGo: true), before = scans.get()
        await refused.look(places, records: [])
        check(refused.state == .standard && refused.line == nil && scans.get() == before, "After Don't Keep there is none, and no chat is read for it")
        await refused.look(places, records: [], anyway: true)
        check(refused.line == nil && refused.going?.title == "Fix the login loop", "The sheet, asked for in Settings, says the facts all the same")
        // Nothing near: that is looked for once an hour as well.
        let calm = try KeepingMac(root.appendingPathComponent("calm")), counts = Shared(0)
        try calm.chat("shop", "Twelve days", days: 12)
        var quiet = calm.source
        quiet.root = { [projects = calm.projects] in counts.update { $0 += 1 }; return projects }
        quiet.now = { clock.get() }
        clock.set(KeepingMac.now)
        let theirs = ClaudeKeeper(quiet, letGo: false), two = [calm.place("shop"), calm.place("site")]
        for _ in 0 ..< 4 { await theirs.look(two, records: []) }
        check(theirs.line == nil && counts.get() == 1, "With nothing near the chats are read once an hour too: \(counts.get())")
        func words() -> String? { theirs.line.map { ClaudeKeeping.line($0, shown: calm.folder("shop"), now: theirs.now, calendar: KeepingMac.calendar) } }
        try calm.own("site", 14)
        await theirs.look(two, records: [])
        check(words() == "Claude Code deletes “Twelve days” in 2 days, by site's settings." && theirs.own.map(\.days) == [14] && counts.get() == 2, "A project's lower number counts at the next look: \(words() ?? "no line")")
        try calm.put(#"{"cleanupPeriodDays":3650}"#, calm.settings)
        await theirs.look(two, records: [])
        check(theirs.state == .set(days: 3650) && words() == "Claude Code deletes “Twelve days” in 2 days, by site's settings.", "With ten years in Claude Code's own settings the line stays for what the project's number still takes")
        clock.set(KeepingMac.now.addingTimeInterval(3 * 86400))
        await theirs.look(two, records: [])
        check(words() == "Claude Code deletes “Twelve days” the next time it runs in site.", "and says so once it is past: \(words() ?? "no line")")
        try calm.put(#"{"cleanupPeriodDays":365}"#, calm.managed)
        await theirs.look(two, records: [])
        check(theirs.line == nil && theirs.own.isEmpty, "An organization's number goes before the project's")
        try fm.removeItem(at: calm.managed)
        try calm.own("site", nil)
        await theirs.look(two, records: [])
        check(theirs.line == nil && theirs.own.isEmpty, "Once the project's number is gone, so is the line")
        // From the moment on when any run takes the first chat, the line says that, and not an hour later.
        try calm.own("site", 14)
        try fm.removeItem(at: calm.settings)
        clock.set(KeepingMac.now.addingTimeInterval(18 * 86400 - 60))
        await theirs.look(two, records: [])
        let before30 = words(), read = counts.get()
        clock.set(KeepingMac.now.addingTimeInterval(18 * 86400 + 60))
        await theirs.look(two, records: [])
        check(before30 == "Claude Code deletes “Twelve days” the next time it runs in site." && words() == "Claude Code deletes “Twelve days” the next time it runs." && counts.get() == read + 1, "A chat that gets past the 30 days as well goes at any run from then on: \(before30 ?? "no line") \(words() ?? "no line")")
        let still = ClaudeKeeper(ClaudeKeeping.Source(), letGo: false)
        await still.look(places, records: [])
        check(still.state == nil && still.line == nil, "Until the app has looked it says nothing")
    }

    private static func keepingPage(_ root: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let mac = try KeepingMac(root.appendingPathComponent("claude-mac")), page = try await PageMac(root, "page", projects: ["shop", "site"]), state = page.state
        try mac.chat(page.path("shop"), "Fix the login loop", days: 29)
        let line = "Claude Code deletes “Fix the login loop” tomorrow.", nothing = KeepingFile(mac.settings)
        state.keeper.source = mac.source
        page.open("shop")
        state.chats = sample
        let shown = KeepingWindow(ProjectDetail(state: state), CGSize(width: 1100, height: 900))
        defer { shown.end() }
        check(await soon { shown.has(line) }, "The page has the line: \(shown.elements.map(\.text).filter { $0.contains("Claude Code") })")
        check(shown.button("Keep Chats…")?.enabled == true && shown.elements.first { $0.text == line }?.help == "Claude Code deletes a chat 30 days after its last use, the next time it runs.", "with its button, and what it goes by")
        let texts = shown.elements.map(\.text)
        check((texts.firstIndex(of: "Project Settings…") ?? 99) < (texts.firstIndex(of: line) ?? 0) && (texts.firstIndex(of: line) ?? 99) < (texts.firstIndex(of: "Keep Chats…") ?? 0), "VoiceOver reads it after the line under the field, whole, and then the button")
        // The page's own reading of the chats may come last, and it finds none here.
        func first() async -> CGFloat? {
            var height: CGFloat?
            _ = await soon {
                if state.chats.isEmpty { state.chats = sample }
                height = shown.elements.first { $0.text.contains(sample[0].title) }?.frame.minY
                return height != nil
            }
            return height
        }
        let with = await first()
        check(shown.has(line), "The line stands there while the chats are measured")
        state.letClaudeChatsGo()
        check(await soon { !shown.has(line) }, "After Don't Keep the line is gone")
        let without = await first()
        check(with != nil && with == without, "The chats stand at the same height with it and without: \(with ?? -1) and \(without ?? -2)")
        await state.settled()
        check(state.store.letsClaudeChatsGo && KeepingFile(mac.settings) == nothing, "The no is the app's own record, and nothing is written at Claude Code's")
        let later = PickerState(store: state.store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: { var made = inert; made.keeping = mac.source; return made }())
        later.reload()
        await later.lookAtKeeping()
        check(later.keeper.letGo && later.keeper.line == nil, "It holds after a new start too")
        state.resetSettings()
        await state.settled()
        check(!state.keeper.letGo && !state.store.letsClaudeChatsGo && KeepingFile(mac.settings) == nothing, "Reset to Defaults takes the no away, and leaves Claude Code's file alone")
        await state.lookAtKeeping()
        page.open("site")
        check(await soon { shown.has("Claude Code deletes “Fix the login loop” in shop tomorrow.") }, "Another project's page has the same line, with where the chat is")

        // Another project's lower number, and then ten years in Claude Code's own settings: the line stays with what is still in danger.
        try mac.own(page.path("site"), 14)
        page.open("shop")
        await state.lookAtKeeping()
        check(await soon { shown.has("Claude Code deletes “Fix the login loop” the next time it runs in site.") }, "The page's line goes by the lowest number that reaches the chat: \(shown.elements.map(\.text).filter { $0.contains("deletes") })")
        check(await state.keepClaudeChats() == .kept && state.keeper.state == .set(days: 3650), "Keep Chats writes its line")
        check(await soon { shown.has("Claude Code deletes “Fix the login loop” the next time it runs in site.") && shown.button("Keep Chats…") != nil }, "and the page's line stays while the project's number stands")
        // The words after keeping stand alone in that place, and the line comes back once they go: the chats stay where they are.
        let theirs = "Claude Code deletes “Fix the login loop” the next time it runs in site.", stood = await first()
        state.sayKept(ClaudeKeeping.keptButTheirs, for: .seconds(4))
        check(await soon { shown.has(ClaudeKeeping.keptButTheirs) && !shown.has(theirs) }, "Right after Keep Chats the words of success stand there, and no second line")
        let said = await first(), alone = shown.has(ClaudeKeeping.keptButTheirs) && !shown.has(theirs)
        check(await soon { shown.has(theirs) && !shown.has(ClaudeKeeping.keptButTheirs) }, "They go by themselves, and the line is there again")
        let back = await first()
        check(alone && stood != nil && stood == said && said == back, "and the chats stood at the same height all the while: \(stood ?? -1), \(said ?? -2), \(back ?? -3)")
        try mac.own(page.path("site"), nil)
        await state.lookAtKeeping()
        check(await soon { !shown.elements.contains { $0.text.hasPrefix("Claude Code deletes") } }, "Once that is gone too, the line goes")
        state.sayKept(ClaudeKeeping.kept, for: .milliseconds(20))
        try await Task.sleep(for: .milliseconds(300))
        check(state.notice == ClaudeKeeping.kept, "Words that no line has to follow stay until the next step, as all others do")
        state.notice = ""

        // One row, at the window's first width and at its least, whatever the names: what is under it stands still.
        state.keeper.source.looks = false
        let long = String(repeating: "Move the cart to signals ", count: 6), far = "a-project-with-a-long-name", other = "another-one-with-a-longer-name-still"
        func going(_ title: String, _ days: Double, in place: ClaudeKeeping.Place, more: Int = 0, by: [ClaudeKeeping.Place] = []) -> ClaudeKeeping.Going {
            let all = (0 ... more).map { _ in ClaudeKeeping.Going.One(time: KeepingMac.now.addingTimeInterval(-days * 86400), folder: place.folder) }
            return .init(title: title, place: place, file: URL(fileURLWithPath: "/none"), all: all, limit: by.isEmpty ? .init() : .init(days: 14, by: by))
        }
        let here = ClaudeKeeping.Place(folder: page.path("shop"), name: "shop"), there = ClaudeKeeping.Place(folder: "/far", name: far), third = ClaudeKeeping.Place(folder: "/third", name: other)
        let lines = [going("Round the cart per line", 15, in: here, by: [here]), going(long, 26, in: here), going(long, 15, in: here, by: [here]), going(long, 15, in: there, by: [here]), going(long, 15, in: there, by: [third]),
                     going(long, 10, in: there, by: [here]), going(long, 10, in: there, by: [third]), going(long, 15, in: there, by: [there, third]), going(long, 10, in: there, by: [there, third]), going(long, 15, in: there, more: 11, by: [there, third])]
        for size in [LauncherLayout.standard, LauncherLayout.minimum] {
            let width = size.width, narrow = KeepingWindow(ProjectDetail(state: state), CGSize(width: width - SidebarRoom.sidebar.ideal, height: size.height - 52))
            func stands() async -> CGFloat? {
                var found: CGFloat?
                _ = await soon {
                    if state.chats.isEmpty { state.chats = sample }
                    found = narrow.elements.first { $0.text.contains(sample[0].title) }?.frame.minY
                    return found != nil
                }
                return found
            }
            state.keeper.say(.standard, nil, now: KeepingMac.now)
            _ = await soon { !narrow.elements.contains { $0.text.hasPrefix("Claude Code deletes") } }
            let without = await stands()
            check(without != nil, "At \(Int(width)) points the page has its chats")
            for going in lines {
                state.keeper.say(.standard, going, now: KeepingMac.now)
                let whole = ClaudeKeeping.line(going, shown: here.folder, now: KeepingMac.now, calendar: state.keeper.source.calendar)
                check(await soon { narrow.has(whole) }, "At \(Int(width)) points VoiceOver has the line whole: \(whole.count) letters")
                let words = narrow.elements.first { $0.text == whole }?.frame ?? .zero, button = narrow.button("Keep Chats…")?.frame ?? .zero, edge = narrow.window.frame
                check(words.height > 10 && words.height < 20 && abs(words.midY - button.midY) < 2 && words.maxX < button.minX && button.width > 60 && words.minX >= edge.minX + ChatColumn.margin && button.maxX <= edge.maxX - ChatColumn.margin,
                      "and it is one row with its button, inside the page: \(words) \(button)")
                let with = await stands()
                check(with == without, "and the chats under it stand where they stood without it: \(with ?? -1) and \(without ?? -2)")
            }
            state.keeper.say(.standard, nil, now: KeepingMac.now)
            check(await soon { narrow.button("Keep Chats…") == nil }, "The line goes")
            let gone = await stands()
            check(gone == without, "and the chats stay again: \(gone ?? -1)")
            state.notice = ClaudeKeeping.keptButTheirs
            _ = await soon { narrow.has(ClaudeKeeping.keptButTheirs) }
            let said = await stands()
            check(said == without, "Nor do the words of success move them: \(said ?? -1)")
            state.notice = ""
            narrow.end()
        }
        // What is cut, and in which order: the chat's name, then the projects', then the end of the sentence. Never a word before it.
        let pieces: [(width: CGFloat, turn: Int)] = [(127, 0), (220, 1), (23, 0), (150, 2), (133, 0), (180, 2), (90, 3)]
        func cut(_ room: CGFloat?) -> [CGFloat] { KeepChatsWords.widths(pieces, room) }
        check(cut(nil) == pieces.map(\.width) && cut(923) == cut(nil) && KeepChatsWords.widths([(127, 0), (700, 1), (67, 3)], nil) == [127, 240, 67], "With room nothing is cut, but a name of more than 240 points")
        check(cut(900) == [127, 197, 23, 150, 133, 180, 90] && cut(767) == [127, 64, 23, 150, 133, 180, 90], "The chat's name gives way first: \(cut(900))")
        check(cut(700) == [127, 64, 23, 150, 133, 113, 90] && cut(549) == [127, 64, 23, 56, 133, 56, 90] && cut(481) == [127, 36, 23, 36, 133, 36, 90], "then the projects', the longer first, and once more both: \(cut(700)) \(cut(549)) \(cut(481))")
        check(cut(451) == [127, 36, 23, 36, 133, 36, 60] && cut(421) == [127, 26, 23, 26, 133, 26, 60] && KeepChatsWords.widths([(127, 0), (20, 1), (201, 3)], 330) == [127, 20, 183], "and last the end; a name that is short already stays: \(cut(451)) \(cut(421))")
    }

    private static func keepingSheet(_ root: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let page = try await PageMac(root, "sheet", projects: ["shop", "site"]), state = page.state
        func fresh(_ name: String, _ text: String?) throws -> KeepingMac {
            let mac = try KeepingMac(root.appendingPathComponent("sheet-" + name))
            if let text { try mac.put(text, mac.settings) }
            for (days, project) in [(26.0, "shop"), (25, "site")] { try mac.chat(page.path(project), "Fix the login loop", days: days) }
            state.keeper.source = mac.source
            return mac
        }
        var kept: [String] = []
        func open(_ written: ClaudeKeeping.Written? = nil) async -> KeepingWindow {
            let made = KeepingWindow(KeepChatsSheet(state: state, written: written) { kept.append($0) }, CGSize(width: 480, height: 420))
            _ = await soon { made.elements.contains { $0.text.contains("chats in 2 projects") } }
            return made
        }
        let old = "{\n  \"model\": \"x\"\n}\n"
        var mac = try fresh("a", old), before = KeepingFile(mac.settings), sheet = await open()
        let path = shortened(mac.settings.path)
        check(sheet.has("Claude Code deletes a chat 30 days after its last use. 2 chats in 2 projects go in the next 7 days, the first on 1 January."), "The sheet says what goes and when: \(sheet.elements.map(\.text).filter { !$0.isEmpty })")
        check(sheet.has("cleanupPeriodDays 3650, 10 years, in \(path)"), "VoiceOver reads the line, what it means and the file it goes into")
        check(sheet.buttons == ["Don't Keep", "Cancel", "Keep Chats"], "Its buttons are in this order: \(sheet.buttons)")
        check(await soon { sheet.elements.contains { $0.text.hasPrefix("This holds for every project, and outside Shellstar too.") && $0.text.contains(" The chats take ") } }, "and what comes with it, with the room they take once that is known")
        check(KeepingFile(mac.settings) == before, "Nothing is written by opening it")
        check(sheet.button("Cancel")?.press() == true && KeepingFile(mac.settings) == before && !state.keeper.letGo, "nor by Cancel, which is no answer either")
        check(sheet.button("Don't Keep")?.press() == true && state.keeper.letGo && KeepingFile(mac.settings) == before, "Don't Keep writes nothing there")
        await state.settled()
        check(sheet.button("Keep Chats")?.press() == true, "Keep Chats can be pressed")
        check(await soon { kept == ["Claude Code keeps its chats for 10 years now."] } && (try? String(contentsOf: mac.settings, encoding: .utf8)) == "{\n  \"cleanupPeriodDays\": 3650,\n  \"model\": \"x\"\n}\n", "and that writes the line")
        await state.settled()
        check(state.keeper.state == .set(days: 3650) && state.keeper.line == nil && !state.keeper.letGo && !state.store.letsClaudeChatsGo, "The app has read it again: no line any more, and no no")
        sheet.end()

        mac = try fresh("b", nil)
        before = KeepingFile(mac.settings)
        sheet = await open()
        check(sheet.has("Keep Chats makes Claude Code's settings file, with one line in it:") && KeepingFile(mac.settings) == before, "Where there is no file it says that one is made, and makes none before")
        sheet.end()

        mac = try fresh("c", old)
        chmod(mac.settings.path, 0o444)
        before = KeepingFile(mac.settings)
        sheet = await open()
        _ = sheet.button("Keep Chats")?.press()
        check(await soon { sheet.has("This file is read-only, so nothing was written. Add the line yourself, where the file is made.") } && kept.count == 1 && KeepingFile(mac.settings) == before, "When it can't write, the sheet stays and says why")
        check(sheet.buttons == ["Show File", "Copy Line", "Close"] && !sheet.elements.contains { $0.text.hasPrefix("This holds") }, "with ways on: \(sheet.buttons)")
        sheet.end()
        for (written, buttons) in [(.changed, ["Show File", "Try Again", "Close"]), (.there(90), ["Close"]), (.broken, ["Show File", "Copy Line", "Close"]), (.unfit, ["Show File", "Copy Line", "Close"])] as [(ClaudeKeeping.Written, [String])] {
            let failed = await open(written)
            check(failed.buttons == buttons && failed.has(ClaudeKeeping.fault(written)!), "\(ClaudeKeeping.fault(written)!) \(failed.buttons)")
            failed.end()
        }
        // A project with a lower number of its own.
        chmod(mac.settings.path, 0o644)
        try mac.put(#"{"cleanupPeriodDays":14}"#, URL(fileURLWithPath: page.path("site") + "/.claude/settings.json"))
        sheet = await open()
        check(await soon { sheet.elements.contains { $0.text.hasSuffix("site has a value of its own, 14 days: a chat begun there still deletes older ones, in every project.") } }, "It says which project deletes sooner all the same")
        _ = sheet.button("Keep Chats")?.press()
        check(await soon { kept.last == "Claude Code's own settings keep chats for 10 years now." } && state.keeper.line?.limit.by.map(\.name) == ["site"], "Once the line is written it says for whose settings that holds, as the page's line stays: \(kept.last ?? "nothing")")
        sheet.end()
        // What is left to do then is the project's own file, which the app doesn't write into.
        let theirs = URL(fileURLWithPath: page.path("site") + "/.claude/settings.json"), left = [KeepingFile(theirs), KeepingFile(mac.settings)]
        sheet = await open()
        check(await soon { sheet.has("2 chats in 2 projects go the next time Claude Code runs in site.") && sheet.has("site has a value of its own, 14 days: a chat begun there deletes older ones, in every project. Shellstar writes into no project's settings: raise the number there, or take the line out.") }, "The sheet says then what a project's own number still takes: \(sheet.elements.map(\.text).filter { !$0.isEmpty })")
        check(sheet.has("cleanupPeriodDays 14, 14 days, in \(shortened(theirs.path))") && sheet.has("Claude Code's own settings say 3650 days. A project's go before them.") && sheet.buttons == ["Don't Keep", "Show File", "Close"], "in which file it stands, and no button that would write: \(sheet.buttons)")
        check(sheet.button("Don't Keep")?.press() == true && state.keeper.letGo && state.keeper.line == nil && [KeepingFile(theirs), KeepingFile(mac.settings)] == left, "Don't Keep puts the line away here too, and neither file is touched")
        await state.settled()
        sheet.end()
        // Opened in a project that takes them too, the sheet names that one, with its file first.
        state.letClaudeChatsGo(false)
        try mac.own(page.path("shop"), 20)
        sheet = KeepingWindow(KeepChatsSheet(state: state, shown: page.path("shop")), CGSize(width: 480, height: 520))
        check(await soon { sheet.has("2 chats in 2 projects go the next time Claude Code runs in shop.") }, "The sheet has what the line on that page has: \(sheet.elements.map(\.text).filter { !$0.isEmpty })")
        let files = sheet.elements.map(\.text).filter { $0.hasPrefix("cleanupPeriodDays") }
        check(files.count == 2 && files[0].hasPrefix("cleanupPeriodDays 20,") && files[1].hasPrefix("cleanupPeriodDays 14,"), "and its file first: \(files)")
        sheet.end()
        try mac.own(page.path("shop"), nil)
        // Nothing in danger yet: then the words after keeping say it, as no line will.
        mac = try KeepingMac(root.appendingPathComponent("sheet-young"))
        try mac.put(old, mac.settings)
        try mac.chat(page.path("shop"), "Of yesterday", days: 1)
        state.letClaudeChatsGo(false)
        state.keeper.source = mac.source
        sheet = KeepingWindow(KeepChatsSheet(state: state) { kept.append($0) }, CGSize(width: 480, height: 420))
        check(await soon { sheet.elements.contains { $0.text.hasSuffix("still deletes older ones, in every project.") } && state.keeper.going == nil } && sheet.button("Keep Chats")?.press() == true, "With no chat near, the sheet says it all the same")
        check(await soon { kept.last == "Claude Code keeps its chats for 10 years now. site has a value of its own, 14 days: a chat begun there still deletes older ones, in every project." }, "and so do the words after keeping: ten years are not the whole truth then")
        sheet.end()
        await page.end()
    }

    private static func keepingSettings(_ root: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        for word in ["30 days", "delete", "transcript", "cleanupPeriodDays", "keep chats"] {
            check(SettingsCatalog.search(word).contains { $0.pane == .chats && $0.rows.contains { $0.id == "claude-chats" } }, "The search in Settings finds the row by \(word)")
        }
        let page = try await PageMac(root, "settings-row", projects: ["shop"]), state = page.state
        let cases: [(String, (KeepingMac) throws -> Void, String, [String])] = [
            ("nothing", { _ in }, "Claude Code deletes a chat 30 days after its last use.", ["Keep Chats…"]),
            ("a value", { try $0.put(#"{"cleanupPeriodDays":3650}"#, $0.settings) }, "Claude Code deletes a chat 3650 days after its last use.", ["Show File"]),
            ("managed", { try $0.put(#"{"cleanupPeriodDays":14}"#, $0.managed) }, "Your organization has Claude Code delete a chat 14 days after its last use.", []),
            ("broken", { try $0.put("{", $0.settings) }, "Claude Code can't use its settings file, and deletes nothing until it can.", ["Show File"])]
        for (name, make, words, buttons) in cases {
            let mac = try KeepingMac(root.appendingPathComponent("settings-" + name))
            try make(mac)
            let before = KeepingFile(mac.settings)
            state.keeper.source = mac.source
            let row = KeepingWindow(Form { SettingsRow(state: state, text: SettingsCatalog.row("claude-chats")) }.formStyle(.grouped), CGSize(width: 620, height: 140))
            check(await soon { row.has(words) && row.buttons == buttons } && row.has("Keep Claude Code's Chats"), "Settings, \(name): \(words) \(row.buttons)")
            row.end()
            let list = KeepingWindow(ChatBrowser(state: state), CGSize(width: 560, height: 420))
            check(await soon { list.elements.contains { $0.text == "Chats started in this folder appear here, whichever harness they ran in. " + words } }, "The empty list of Show All says the same")
            list.end()
            check(KeepingFile(mac.settings) == before, "and neither writes anything")
        }
        // A project with a number of its own: the row says it where that is lower than what holds, and the organization's goes before it.
        for (name, own, theirs, more) in [("standard", 14, nil, true), ("standard", 60, nil, false), ("set", 60, "settings", true), ("managed", 5, "managed", false)] as [(String, Int, String?, Bool)] {
            let mac = try KeepingMac(root.appendingPathComponent("own-\(name)-\(own)"))
            if let theirs { try mac.put(#"{"cleanupPeriodDays":90}"#, theirs == "managed" ? mac.managed : mac.settings) }
            try mac.put("{\"cleanupPeriodDays\":\(own)}", URL(fileURLWithPath: page.path("shop") + "/.claude/settings.json"))
            state.keeper.source = mac.source
            await state.lookAtKeeping()
            let words = ClaudeKeeping.sentence(ClaudeKeeping.state(mac.places)) + (more ? " shop has a value of its own, \(own) days: a chat begun there deletes older ones, in every project." : "")
            let row = KeepingWindow(Form { SettingsRow(state: state, text: SettingsCatalog.row("claude-chats")) }.formStyle(.grouped), CGSize(width: 620, height: 160))
            check(await soon { row.has(words) } && row.buttons == (name == "managed" ? [] : name == "standard" || more ? ["Keep Chats…"] : ["Show File"]), "Settings, with \(own) days in a project, \(name): \(words) \(row.buttons)")
            try? await Task.sleep(for: .milliseconds(150))
            check(row.has(words), "and it stays so")
            row.end()
        }
        await page.end()
    }

    // MARK: The pictures

    static func renderKeeping(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let root = fm.temporaryDirectory.appendingPathComponent("shellstar-keeping-" + UUID().uuidString), mac = try KeepingMac(root)
        defer { try? fm.removeItem(at: root) }
        func draw(_ name: String, width: CGFloat? = nil, _ view: some View) throws {
            let whole = view.frame(width: width).padding(24).background(ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))).environment(\.appearsActive, true)
            try render(AnyView(whole), "Keeping-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        func going(_ days: Double, _ title: String = "Fix the login loop", more: Int = 0) -> ClaudeKeeping.Going {
            let time = KeepingMac.now.addingTimeInterval((days - 30) * 86400)
            return .init(title: title, place: .init(folder: "/s/studio-site", name: "studio-site"), file: URL(fileURLWithPath: "/none"),
                         all: (0 ... more).map { .init(time: time, folder: $0 % 3 == 0 ? "/s/studio-site" : "/s/\($0 % 3)") })
        }
        func line(_ going: ClaudeKeeping.Going, shown: String = "/s/studio-site") -> some View {
            KeepChatsLine(going: going, folder: shown, now: KeepingMac.now, calendar: KeepingMac.calendar) {}.font(.system(size: ProjectLineType.size)).foregroundStyle(ChatInk.secondary)
        }
        let lines = VStack(spacing: 16) {
            line(going(6)); line(going(1)); line(going(0.2)); line(going(-3)); line(going(-3, more: 11)); line(going(1), shown: "")
        }
        try draw("lines", width: 560, lines.padding(18).background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        let third = ClaudeKeeping.Place(folder: "/s/three", name: "another-one-with-a-longer-name-still")
        var both = going(-3, String(repeating: "Move the cart to signals ", count: 3))
        both.limit = .init(days: 14, by: [third])
        for (name, width) in [("835", 545), ("least", 488)] as [(String, CGFloat)] {
            let rows = VStack(spacing: 16) { line(going(-3, "Round the cart per line")); line(going(4, String(repeating: "Move the cart to signals ", count: 3))); line(both, shown: ""); line(going(1)) }
            try draw("line-" + name, width: width + 48, rows.padding(.horizontal, 14).padding(.vertical, 18).background(ChatColumn.page))
        }
        try draw("line-narrow", width: 340, line(going(4, String(repeating: "Move the cart to signals ", count: 3)), shown: "").padding(18).background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        func sheet(_ written: ClaudeKeeping.Written? = nil, own: String? = nil) -> some View {
            KeepChatsSheet(state: state, written: written, size: 1_200_000_000, own: own).background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ChatLift.edge))
        }
        let before = state.keeper.source
        defer { state.keeper.source = before }
        var source = mac.source
        source.looks = false
        // The path of a home, not of this Mac's temporary folder.
        source.places = { var places = mac.places; places.user = URL(fileURLWithPath: home + "/.claude/settings.json"); return places }
        state.keeper.source = source
        state.keeper.say(.standard, going(6, more: 11), now: KeepingMac.now)
        try draw("sheet", sheet())
        try draw("sheet-own", sheet(own: ClaudeKeeping.own([("studio-site", 14)])))
        for (name, written) in [("read-only", .readOnly), ("broken", .broken), ("changed", .changed), ("there", .there(90)), ("unfit", .unfit)] as [(String, ClaudeKeeping.Written)] { try draw("sheet-" + name, sheet(written)) }
        // By a project's own number, and the sheet when nothing but that is left.
        let site = ClaudeKeeping.Place(folder: "/s/studio-site", name: "studio-site")
        func theirs(_ days: Double, more: Int = 0) -> ClaudeKeeping.Going {
            let time = KeepingMac.now.addingTimeInterval((days - 14) * 86400)
            return .init(title: "Fix the login loop", place: .init(folder: "/s/coffee-store", name: "coffee-store"), file: URL(fileURLWithPath: "/none"),
                         all: (0 ... more).map { .init(time: time, folder: $0 % 3 == 0 ? "/s/coffee-store" : "/s/\($0 % 3)") }, limit: .init(days: 14, by: [site]))
        }
        let own = [ClaudeKeeping.Own(place: site, days: 14, file: URL(fileURLWithPath: home + "/Sites/studio-site/.claude/settings.json"))]
        try draw("lines-own", width: 620, VStack(spacing: 16) {
            line(theirs(2), shown: "/s/coffee-store"); line(theirs(1), shown: ""); line(theirs(-2), shown: "/s/coffee-store"); line(theirs(-2, more: 4), shown: ""); line(theirs(-2), shown: "/s/studio-site")
        }.padding(18).background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        state.keeper.say(.set(days: 3650), theirs(-2, more: 4), own: own, now: KeepingMac.now)
        try draw("sheet-theirs", sheet())
        let text = SettingsCatalog.row("claude-chats")
        for (name, now) in [("own", ClaudeKeeping.State.standard), ("set-own", .set(days: 3650))] {
            state.keeper.say(now, nil, own: own, now: KeepingMac.now)
            try draw("row-" + name, width: 560, KeepChatsRow(state: state, text: text).padding(14).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous)))
        }
        for (name, now) in [("standard", .standard), ("set", .set(days: 3650)), ("managed", .managed(days: 14)), ("paused", .paused)] as [(String, ClaudeKeeping.State)] {
            state.keeper.say(now, nil, now: KeepingMac.now)
            try draw("row-" + name, width: 560, KeepChatsRow(state: state, text: text).padding(14).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous)))
        }
    }
}
