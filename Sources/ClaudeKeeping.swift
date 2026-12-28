import Foundation
import Synchronization

/// How long Claude Code keeps its chats on this Mac, which of them it deletes first, and the one line in its own settings
/// that has it keep them.
///
/// Claude Code deletes a transcript whose file hasn't changed for `cleanupPeriodDays`, 30 when nothing is set: in a sweep after
/// a session of it has started, in the Chat view within seconds, and in every project at once, whichever the session is in
/// (tried with 2.1.353). Of all its settings files only this one number is taken. Nothing is written.
enum ClaudeKeeping {
    static let key = "cleanupPeriodDays"
    /// Claude Code's own number of days when nothing is set.
    static let standard = 30
    /// What Keep Chats writes, ten years: Claude Code takes no "never", and names this number itself.
    static let long = 3650
    /// How many days before the first chat goes the line comes.
    static let notice = 7
    /// A settings file larger than this is not Claude Code's.
    static let largest = 1 << 20
    private static let day: TimeInterval = 86400

    // MARK: How long it keeps them

    /// What Claude Code's settings say of it at this moment.
    enum State: Equatable, Sendable {
        /// Nothing: it deletes a chat after 30 days.
        case standard
        /// The person's own file has a number.
        case set(days: Int)
        /// Somebody who looks after this Mac has decided. Nil where the number can't be told.
        case managed(days: Int?)
        /// The person's file can't be read, or has a number that Claude Code refuses. It deletes nothing then.
        case paused
    }

    /// Where that can stand, the strongest first. A project's own files are not among them (see `lower`).
    struct Places: Sendable {
        /// What Claude Code has kept of the settings that an organization's server gives it.
        var server: URL
        /// A configuration profile's, for this account and for the Mac.
        var profiles: [URL]
        /// The administrator's file. More of them can be in `managed-settings.d` beside it.
        var managed: URL
        var user: URL

        static var here: Places {
            let managed = ClaudeSettings.managed, user = ClaudeSettings.user, profile = "com.anthropic.claudecode.plist"
            // Another file is named for the checks and the pictures, which never read this Mac's: then nor are its profiles.
            let profiles = env["SHELLSTAR_CLAUDE_MANAGED_SETTINGS"] == nil
                ? ["/Library/Managed Preferences/\(NSUserName())", "/Library/Managed Preferences"].map { URL(fileURLWithPath: $0, isDirectory: true) }
                : [managed.deletingLastPathComponent()]
            return Places(server: user.deletingLastPathComponent().appendingPathComponent("remote-settings.json"),
                          profiles: profiles.map { $0.appendingPathComponent(profile) }, managed: managed, user: user)
        }
    }

    static func state(_ places: Places) -> State {
        if let managed = managed(places) { return managed }
        switch read(places.user) {
        case .none: return .standard
        case .unreadable: return .paused
        case .data(let data):
            guard let members = members(data) else { return .paused }
            guard let value = members[member: key] else { return .standard }
            return days(value).map { .set(days: $0) } ?? .paused
        }
    }

    private static func managed(_ places: Places) -> State? {
        // How that file is laid out is Claude Code's own affair. That the number is named in it is enough.
        if case .data(let data) = read(places.server), data.range(of: Data("\"\(key)\"".utf8)) != nil { return .managed(days: nil) }
        for profile in places.profiles {
            guard case .data(let data) = read(profile),
                  let said = (try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])?[key] else { continue }
            return .managed(days: (said as? NSNumber).flatMap { days(.literal($0.stringValue)) })
        }
        let more = places.managed.deletingPathExtension().appendingPathExtension("d")
        let names = ((try? fm.contentsOfDirectory(atPath: more.path)) ?? []).filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.sorted()
        // The last of them wins, and each of them over the file itself.
        for file in names.reversed().map({ more.appendingPathComponent($0) }) + [places.managed] {
            guard case .data(let data) = read(file), let value = members(data)?[member: key] else { continue }
            return .managed(days: days(value))
        }
        return nil
    }

    /// The projects whose own settings have a lower number than `than`, by their folders. A chat begun in one of them deletes by
    /// that number, and in every project (tried with 2.1.353).
    static func lower(_ folders: [String], than: Int = long) -> [(folder: String, days: Int)] {
        folders.compactMap { folder in
            for name in ["settings.local.json", "settings.json"] {
                let file = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(".claude", isDirectory: true).appendingPathComponent(name)
                guard case .data(let data) = read(file), let value = members(data)?[member: key] else { continue }
                return days(value).flatMap { $0 < than ? (folder, $0) : nil }
            }
            return nil
        }
    }

    private enum Contents { case none, unreadable, data(Data) }
    /// A regular file only, and a small one: a pipe or a device would keep the read waiting.
    private static func read(_ url: URL) -> Contents {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return errno == ENOENT || errno == ENOTDIR ? .none : .unreadable }
        guard info.st_mode & S_IFMT == S_IFREG, Int(info.st_size) <= largest, let handle = try? FileHandle(forReadingFrom: url) else { return .unreadable }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: largest + 1) ?? Data(), data.count <= largest else { return .unreadable }
        return .data(data)
    }

    private static let mark = Data([0xEF, 0xBB, 0xBF])
    private static func white(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D }
    /// Where the settings begin: behind the mark that some editors put first.
    private static func start(_ data: Data) -> Data.Index { data.starts(with: mark) ? data.startIndex + mark.count : data.startIndex }

    /// What a settings file holds, read as strictly as Claude Code reads it. Nil when it is no JSON, or no object.
    private static func members(_ data: Data) -> [OrderedJSON.Member]? {
        guard case .object(let members)? = OrderedJSON.parse(String(decoding: data[start(data)...], as: UTF8.self)) else { return nil }
        return members
    }
    /// A number of days that Claude Code takes: a whole one, at least 1.
    private static func days(_ value: OrderedJSON) -> Int? {
        guard case .literal(let text) = value, let number = Double(text), number >= 1, number == number.rounded() else { return nil }
        return Int(min(number, 1_000_000_000))
    }

    // MARK: Which chats go

    /// A project's folder, and what the app calls it.
    struct Place: Equatable, Sendable {
        var folder: String
        var name: String
    }
    /// The chats that go within the next days: which of them first, and of all of them when, and in which project.
    struct Going: Equatable, Sendable {
        struct One: Equatable, Sendable {
            /// When its file last changed.
            var time: Date
            var folder: String
            var goes: Date { time.addingTimeInterval(TimeInterval(standard) * day) }
        }
        /// The first one's.
        var title: String
        var place: Place
        var file: URL
        /// The one that goes first is the first.
        var all: [One]

        var goes: Date { all[0].goes }
        /// Those that the next sweep takes.
        func past(_ now: Date) -> [One] { all.filter { $0.goes <= now } }
        /// Whether its first one is still as it was read. One that was gone on with goes later, and one that is gone doesn't.
        var stands: Bool {
            var info = stat()
            return lstat(file.path, &info) == 0 && Date(info) == all[0].time
        }
    }

    /// The chats of these folders that go within a week. Only those that the app lists: begun in a terminal, or in its own
    /// record (`ViewChat`), and not those of Claude Desktop, which Claude Code keeps. `Sessions.list` can't say it, as it reads
    /// only the newest. A file is opened only once it is old enough.
    static func going(_ places: [Place], records: [ViewChat], root: URL, now: Date, calendar: Calendar = .current) -> Going? {
        let mine = Dictionary(records.filter { $0.harness == Harness.standard }.map { ($0.session.lowercased(), $0.title) }) { first, _ in first }
        var seen = Set<String>(), found: [(title: String, place: Place, file: URL, one: Going.One)] = []
        for place in places {
            for folder in Sessions.folders(for: place.folder, in: root) where seen.insert(folder.path).inserted {
                for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".jsonl") {
                    let id = String(name.dropLast(6)), file = folder.appendingPathComponent(name)
                    var info = stat()
                    guard UUID(uuidString: id) != nil, lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else { continue }
                    let one = Going.One(time: Date(info), folder: place.folder)
                    guard soon(one.goes, now, calendar), let title = title(file, id: id, time: one.time, size: Int(info.st_size), recorded: mine[id.lowercased()]) else { continue }
                    found.append((title, place, file, one))
                }
            }
        }
        // The same one each time among those of the same moment.
        found.sort { ($0.one.time, $0.file.path) < ($1.one.time, $1.file.path) }
        guard let first = found.first else { return nil }
        return Going(title: first.title, place: first.place, file: first.file, all: found.map(\.one))
    }
    private static func soon(_ goes: Date, _ now: Date, _ calendar: Calendar) -> Bool {
        goes.timeIntervalSince(now) <= TimeInterval(notice) * day && days(until: goes, from: now, calendar) <= notice
    }

    private static let titles = Mutex<[String: (time: Date, size: Int, title: String?)]>([:])
    /// What the app calls a chat. Nil for one that it doesn't list, or that Claude Code keeps.
    private static func title(_ file: URL, id: String, time: Date, size: Int, recorded: String?) -> String? {
        let key = file.path + "\n" + (recorded ?? "")
        if let known = titles.withLock({ $0[key] }), known.time == time, known.size == size { return known.title }
        var title = recorded ?? Sessions.summary(file, id: id, time: time)?.title
        if title != nil, ofDesktop(file) { title = nil }
        titles.withLock {
            if $0.count > 4000 { $0.removeAll() }
            $0[key] = (time, size, title)
        }
        return title
    }
    /// Claude Desktop keeps its chats in the same folders. Claude Code leaves those alone that were begun or last gone on with there.
    static let desktop = "claude-desktop"
    private static func ofDesktop(_ file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        let opening = data.startIndex ..< min(data.endIndex, data.startIndex + (2 << 20)), recent = max(data.startIndex, data.endIndex - (4 << 20)) ..< data.endIndex
        func by(_ range: Range<Data.Index>, newest: Bool) -> Bool {
            ["user", "assistant"].contains { type in
                Sessions.record(type, in: data, range: range, newest: newest) { $0["entrypoint"] is String }?["entrypoint"] as? String == desktop
            }
        }
        return by(opening, newest: false) || by(recent, newest: true)
    }

    /// What Claude Code's transcripts take on the disk, with what is kept beside them in the same folders.
    static func size(_ root: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey]
        guard let all = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var sum: Int64 = 0
        for case let file as URL in all {
            guard !Task.isCancelled else { return 0 }
            if let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true { sum += Int64(values.fileSize ?? 0) }
        }
        return sum
    }
}

// MARK: What is said of it

extension ClaudeKeeping {
    /// Dates and sizes are written as the words around them are, whatever the Mac's own language.
    private static let english = Locale(identifier: "en_GB")

    /// Days by the calendar: tomorrow is 1, however few hours it is away.
    static func days(until date: Date, from now: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }
    private static func quoted(_ title: String) -> String {
        let line = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return "“" + (line.count > 40 ? line.prefix(40).trimmingCharacters(in: .whitespaces) + "…" : line) + "”"
    }
    private static func number(_ count: Int, _ word: String) -> String { "\(count) \(word)\(count == 1 ? "" : "s")" }

    /// The line on a project's page: the chat that goes first, of all projects, and when. `shown` is the page's folder.
    static func line(_ going: Going, shown: String, now: Date, calendar: Calendar = .current) -> String {
        let past = going.past(now).count
        if past > 1 { return "Claude Code deletes \(past) chats the next time it runs." }
        let what = "Claude Code deletes \(quoted(going.title))" + (going.place.folder == shown ? "" : " in \(going.place.name)")
        if past == 1 { return what + " the next time it runs." }
        let days = days(until: going.goes, from: now, calendar)
        return what + (days < 1 ? " today." : days == 1 ? " tomorrow." : " in \(days) days.")
    }
    static let lineHelp = "Claude Code deletes a chat \(standard) days after its last use, the next time it runs."

    /// The sheet's sentence of how many go, and when.
    static func count(_ going: Going, now: Date, calendar: Calendar = .current) -> String {
        let past = going.past(now), all = past.isEmpty ? going.all : past
        let projects = Set(all.map(\.folder)).count
        let who = all.count == 1 ? quoted(going.title) : "\(all.count) chats" + (projects > 1 ? " in \(projects) projects" : "")
        let verb = all.count == 1 ? " goes" : " go"
        guard past.isEmpty else { return who + verb + " the next time it runs." }
        let date = going.goes.formatted(Date.FormatStyle(locale: english, calendar: calendar, timeZone: calendar.timeZone).day().month(.wide))
        return who + verb + (all.count == 1 ? " on \(date)." : " in the next \(notice) days, the first on \(date).")
    }

    /// What Claude Code does with its chats, as its settings are now: the row in Settings, and the empty list of Show All.
    static func sentence(_ state: State) -> String {
        switch state {
        case .standard: "Claude Code deletes a chat \(standard) days after its last use."
        case .set(let days): "Claude Code deletes a chat \(number(days, "day")) after its last use."
        case .managed(let days?): "Your organization has Claude Code delete a chat \(number(days, "day")) after its last use."
        case .managed: "Your organization decides how long Claude Code keeps chats."
        case .paused: "Claude Code can't use its settings file, and deletes nothing until it can."
        }
    }

    /// The projects that have a lower number of their own. `still`: said beside Keep Chats, which doesn't change that.
    static func own(_ lower: [(name: String, days: Int)], still: Bool = true) -> String? {
        guard let least = lower.min(by: { $0.days < $1.days }) else { return nil }
        let deletes = "a chat begun there \(still ? "still " : "")deletes older ones, in every project."
        return lower.count == 1 ? "\(least.name) has a value of its own, \(number(least.days, "day")): " + deletes
            : "\(lower.count) projects have values of their own, the lowest \(number(least.days, "day")): " + deletes
    }
    static func size(_ bytes: Int64) -> String { "The chats take \(bytes.formatted(.byteCount(style: .file).locale(Locale(identifier: "en_US")))) now." }
}

private extension Date {
    init(_ info: stat) { self.init(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000) }
}
