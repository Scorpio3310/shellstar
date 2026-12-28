import Foundation
import Synchronization

/// How long Claude Code keeps its chats on this Mac, which of them it deletes first, and the one line in its own settings
/// that has it keep them.
///
/// Claude Code deletes a transcript whose file hasn't changed for `cleanupPeriodDays`, 30 when nothing is set: in a sweep after
/// a session of it has started, in the Chat view within seconds, and in every project at once, whichever the session is in
/// (tried with 2.1.353). Of all its settings files only this one number is taken. Nothing here writes but `write`, and that is
/// called by Keep Chats alone.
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

    /// A project whose own settings have a number, and in which file.
    struct Own: Equatable, Sendable {
        var place: Place
        var days: Int
        var file: URL
    }
    /// The projects whose own settings have a lower number than `than`, the lowest first. A chat begun in one of them deletes by
    /// that number, and in every project (tried with 2.1.353).
    static func lower(_ places: [Place], than: Int = long) -> [Own] {
        places.compactMap { place in
            for name in ["settings.local.json", "settings.json"] {
                let file = URL(fileURLWithPath: place.folder, isDirectory: true).appendingPathComponent(".claude", isDirectory: true).appendingPathComponent(name)
                guard case .data(let data) = read(file), let value = members(data)?[member: key] else { continue }
                return days(value).flatMap { $0 < than ? Own(place: place, days: $0, file: file) : nil }
            }
            return nil
        }.sorted { ($0.days, $0.place.folder) < ($1.days, $1.place.folder) }
    }
    /// The number that holds in a chat begun in a project without one of its own. Nil where no project's counts: an
    /// organization's goes before them all, and with settings that can't be read nothing is deleted.
    static func general(_ state: State) -> Int? {
        switch state {
        case .standard: standard
        case .set(let days): days
        case .managed, .paused: nil
        }
    }

    /// By what chats go: a number of days, and the projects whose own settings have it. None: Claude Code's own 30 days, for a
    /// chat begun anywhere else.
    struct Limit: Equatable, Sendable {
        var days = standard
        var by: [Place] = []
    }
    /// What there is to warn of, with the settings as they are. A number that somebody has set for all is their word, and no
    /// reason for a line. A project's lower one is, as it takes the others' chats too. `own` has only those (`lower`).
    static func limits(_ state: State, _ own: [Own]) -> [Limit] {
        guard general(state) != nil else { return [] }
        let theirs = Dictionary(grouping: own, by: \.days).sorted { $0.key < $1.key }.map { Limit(days: $0.key, by: $0.value.map(\.place)) }
        return (state == .standard ? [Limit()] : []) + theirs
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
        }
        /// The first one's.
        var title: String
        var place: Place
        var file: URL
        /// The one that goes first is the first.
        var all: [One]
        /// The number they go by.
        var limit = Limit()
        /// All that the projects' own settings have, the lowest first.
        var theirs: [Limit] = []
        /// When the first is past Claude Code's own days as well, and any run of it takes it. Nil where it goes by those already.
        var turn: Date? = nil

        var goes: Date { goes(all[0]) }
        private func goes(_ one: One) -> Date { ClaudeKeeping.goes(one.time, limit) }
        /// Those that the next sweep takes, where that number holds.
        func past(_ now: Date) -> [One] { all.filter { goes($0) <= now } }
        /// The same for somebody who stands in a project: what a chat begun there takes comes before what one elsewhere does.
        func on(_ shown: String, _ now: Date) -> Going {
            guard !limit.by.isEmpty, let mine = theirs.first(where: { $0.by.contains { $0.folder == shown } }) else { return self }
            var made = self
            if mine.days != limit.days {
                made.all = all.filter { ClaudeKeeping.goes($0.time, mine) <= now }
                guard !made.all.isEmpty else { return self }
            }
            made.limit = Limit(days: mine.days, by: mine.by.filter { $0.folder == shown })
            return made
        }
        /// Whether its first one is still as it was read. One that was gone on with goes later, and one that is gone doesn't.
        var stands: Bool {
            var info = stat()
            return lstat(file.path, &info) == 0 && Date(info) == all[0].time
        }
    }

    /// The chats of these folders that go within a week. Only those that the app lists: begun in a terminal, or in its own
    /// record (`ViewChat`), and not those of Claude Desktop, which Claude Code keeps. `Sessions.list` can't say it, as it reads
    /// only the newest. A file is opened only once it is old enough.
    ///
    /// They go by the lowest of the limits. But what is past Claude Code's own days comes first: any run of it takes that, and
    /// not only one in the project with the lower number.
    static func going(_ places: [Place], records: [ViewChat], root: URL, now: Date, calendar: Calendar = .current, limits: [Limit] = [Limit()]) -> Going? {
        guard var limit = limits.min(by: { $0.days < $1.days }) else { return nil }
        let mine = Dictionary(records.filter { $0.harness == Harness.standard }.map { ($0.session.lowercased(), $0.title) }) { first, _ in first }
        var seen = Set<String>(), found: [(title: String, place: Place, file: URL, one: Going.One)] = []
        for place in places {
            for folder in Sessions.folders(for: place.folder, in: root) where seen.insert(folder.path).inserted {
                for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".jsonl") {
                    let id = String(name.dropLast(6)), file = folder.appendingPathComponent(name)
                    var info = stat()
                    guard UUID(uuidString: id) != nil, lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else { continue }
                    let one = Going.One(time: Date(info), folder: place.folder)
                    guard soon(goes(one.time, limit), now, calendar), let title = title(file, id: id, time: one.time, size: Int(info.st_size), recorded: mine[id.lowercased()]) else { continue }
                    found.append((title, place, file, one))
                }
            }
        }
        // The same one each time among those of the same moment.
        found.sort { ($0.one.time, $0.file.path) < ($1.one.time, $1.file.path) }
        guard let first = found.first else { return nil }
        var turn: Date?
        if !limit.by.isEmpty, let all = limits.first(where: \.by.isEmpty) {
            let past = goes(first.one.time, all)
            if past <= now {
                limit = all
                found.removeAll { !soon(goes($0.one.time, all), now, calendar) }
            } else { turn = past }
        }
        return Going(title: first.title, place: first.place, file: first.file, all: found.map(\.one), limit: limit, theirs: limits.filter { !$0.by.isEmpty }.sorted { $0.days < $1.days }, turn: turn)
    }
    private static func goes(_ time: Date, _ limit: Limit) -> Date { time.addingTimeInterval(TimeInterval(limit.days) * day) }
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

// MARK: The one line

extension ClaudeKeeping {
    /// The line as the sheet shows it, and as it is written.
    static func words(_ days: Int = long) -> String { "\"\(key)\": \(days)" }

    /// A settings file with the line in it, directly after its first brace, laid out as the line that was the first one. Every
    /// other byte stays as it was. Nil for what is no JSON or no object, and for a file that has the key.
    static func adding(_ days: Int = long, to data: Data) -> Data? {
        let start = start(data), body = data[start...]
        let line = words(days)
        // To Claude Code an empty file is a broken one, and it deletes nothing (tried with 2.1.353). This mends it.
        guard let open = body.firstIndex(where: { !white($0) }) else { return data[..<start] + Data("{\n  \(line)\n}\n".utf8) + body }
        guard let members = members(data), members[member: key] == nil else { return nil }
        let rest = data[data.index(after: open)...], gap = rest.prefix { white($0) }
        // The line break before what is the first line now, and how far that stands in.
        let last = gap.lastIndex { $0 == 0x0A || $0 == 0x0D }
        let indent = last.map { gap[gap.index(after: $0)...] } ?? (members.isEmpty ? Data() : gap)
        let crlf = data.range(of: Data("\r\n".utf8)) != nil
        let end = last.map { at in gap[at] == 0x0A && at > gap.startIndex && gap[at - 1] == 0x0D ? gap[(at - 1) ... at] : gap[at ... at] } ?? Data((crlf ? "\r\n" : "\n").utf8)
        let piece = if members.isEmpty { end + indent + Data("  \(line)".utf8) + (last == nil ? end : Data()) }
            else { (last == nil ? Data() : end) + indent + Data("\(line),".utf8) }
        let made = data[...open] + piece + rest
        // What it says now is what it said before and the line, by the same reader.
        guard self.members(Data(made)) == [OrderedJSON.Member(key, .literal(String(days)))] + members else { return nil }
        return Data(made)
    }

    /// What came of writing.
    enum Written: Equatable, Sendable {
        case kept
        /// A number stands there already. Nil for one that Claude Code refuses.
        case there(Int?)
        case readOnly, broken, changed
        /// Not a file that could be changed and stay what it is.
        case unfit
    }
    /// Where the checks come between: the file has been read, and the new one lies ready beside it.
    enum Step { case read, made }

    /// Puts the line into the person's settings file. The new file is made beside the old one, with its rights and attributes, and
    /// takes its place in one step, so that there is the whole old one or the whole new one at any moment. A link stays one: the
    /// file it leads to is changed. A file that has changed since it was read is read once more, and then left alone.
    static func write(_ days: Int = long, to url: URL, between: (Step) -> Void = { _ in }) -> Written {
        attempt(days, url, again: false, between) ?? attempt(days, url, again: true, between) ?? .changed
    }

    /// Nil when the file has changed meanwhile.
    private static func attempt(_ days: Int, _ url: URL, again: Bool, _ between: (Step) -> Void) -> Written? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return errno == ENOENT ? begin(days, url, between) : .unfit }
        // A link that leads nowhere is nobody's file to make.
        guard let path = real(url.path), stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return .unfit }
        let folder = (path as NSString).deletingLastPathComponent
        guard access(path, W_OK) == 0, access(folder, W_OK) == 0, info.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND | SF_IMMUTABLE | SF_APPEND) == 0 else { return .readOnly }
        // Under a second name, or as somebody else's, it would not stay what it is.
        guard info.st_nlink == 1, info.st_uid == geteuid(), info.st_size <= largest else { return .unfit }
        let old = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard old >= 0 else { return .unfit }
        defer { close(old) }
        guard fstat(old, &info) == 0 else { return .unfit }
        let stamp = ClaudeSettings.Stamp(info)
        guard let data = contents(old), stands(path, stamp, data) else { return nil }
        if data[start(data)...].contains(where: { !white($0) }) {
            guard let members = members(data) else { return .broken }
            if let value = members[member: key] {
                let said = self.days(value)
                return again && said == days ? .kept : .there(said)
            }
        }
        guard let made = adding(days, to: data) else { return .broken }
        between(.read)
        return place(made, days, at: path, in: folder, like: (old, info), between) { real(url.path) == path && stands(path, stamp, data) }
    }

    /// Claude Code has no settings file yet: one with this line alone. Never over one that has come since.
    private static func begin(_ days: Int, _ url: URL, _ between: (Step) -> Void) -> Written? {
        let folder = url.deletingLastPathComponent()
        var info = stat()
        if lstat(folder.path, &info) != 0, errno == ENOENT {
            guard (try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else { return .readOnly }
        }
        guard let place = real(folder.path), stat(place, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return .unfit }
        guard access(place, W_OK) == 0 else { return .readOnly }
        guard let made = adding(days, to: Data()) else { return .unfit }
        between(.read)
        let path = (place as NSString).appendingPathComponent(url.lastPathComponent)
        return self.place(made, days, at: path, in: place, like: nil, between) { true }
    }

    /// Makes the new file beside `path` and puts it there, if what is there `stands`. Nothing stays beside it, whatever happens.
    private static func place(_ data: Data, _ days: Int, at path: String, in folder: String, like old: (file: Int32, info: stat)?,
                              _ between: (Step) -> Void, stands: () -> Bool) -> Written? {
        let beside = (folder as NSString).appendingPathComponent(".settings.json.\(UUID().uuidString).shellstar")
        let file = open(beside, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard file >= 0 else { return [EACCES, EPERM, EROFS].contains(errno) ? .readOnly : .unfit }
        var placed = false
        defer {
            close(file)
            if !placed { unlink(beside) }
        }
        let whole = data.withUnsafeBytes { bytes in
            var from = 0
            while from < bytes.count {
                let count = Darwin.write(file, bytes.baseAddress! + from, bytes.count - from)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                from += count
            }
            return true
        }
        guard whole else { return .unfit }
        if let old {
            var mine = stat()
            // Hidden, and left out of dumps: what else is there is macOS's own.
            let flags = UInt32(UF_HIDDEN | UF_NODUMP)
            guard fcopyfile(old.file, file, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR)) == 0, fstat(file, &mine) == 0,
                  mine.st_gid == old.info.st_gid || fchown(file, uid_t.max, old.info.st_gid) == 0,
                  fchmod(file, old.info.st_mode & 0o7777) == 0,
                  old.info.st_flags & flags == mine.st_flags & flags || fchflags(file, mine.st_flags & ~flags | old.info.st_flags & flags) == 0
            else { return .unfit }
        }
        guard fsync(file) == 0, lseek(file, 0, SEEK_SET) == 0, contents(file) == data else { return .unfit }
        between(.made)
        guard stands() else { return nil }
        // Where there was none, one that has come since stays.
        guard renamex_np(beside, path, old == nil ? UInt32(RENAME_EXCL) : 0) == 0 else { return errno == EEXIST ? nil : .unfit }
        placed = true
        guard case .data(let now) = read(URL(fileURLWithPath: path)), let said = members(now)?[member: key], self.days(said) == days else { return nil }
        return .kept
    }

    static func real(_ path: String) -> String? {
        guard let found = realpath(path, nil) else { return nil }
        defer { free(found) }
        return String(cString: found)
    }
    /// All of an open file. Nil when it can't be read, or is longer than settings are.
    private static func contents(_ file: Int32) -> Data? {
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: largest * 2) ?? Data(), data.count <= largest * 2 else { return nil }
        return data
    }
    /// Whether the file is still the one that was read, in every byte.
    private static func stands(_ path: String, _ stamp: ClaudeSettings.Stamp, _ data: Data) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0, ClaudeSettings.Stamp(info) == stamp, case .data(let now) = read(URL(fileURLWithPath: path)) else { return false }
        return now == data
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
        let line = tidy(title)
        return "“" + (line.count > 40 ? line.prefix(40).trimmingCharacters(in: .whitespaces) + "…" : line) + "”"
    }
    private static func tidy(_ title: String) -> String { title.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// A piece of the line on a project's page: words, or a name that can be cut where the row is too short for it.
    enum Part: Equatable {
        case words(String), chat(String), project(String)
        var text: String { switch self { case .words(let text), .chat(let text), .project(let text): text } }
    }
    static func text(_ parts: [Part]) -> String { parts.map(\.text).joined() }
    /// Words that follow words are one piece.
    private static func joined(_ parts: [Part]) -> [Part] {
        parts.reduce(into: []) { all, part in
            if case .words(let more) = part, case .words(let before)? = all.last { all[all.count - 1] = .words(before + more) } else { all.append(part) }
        }
    }
    private static func number(_ count: Int, _ word: String) -> String { "\(count) \(word)\(count == 1 ? "" : "s")" }

    /// Where Claude Code has to run for it: nothing where it is anywhere. `said`: the project that the words have just named.
    private static func place(_ limit: Limit, shown: String = "", said: String = "") -> [Part] {
        guard let first = limit.by.first else { return [] }
        if limit.by.count > 1 { return [.words(" in one of \(limit.by.count) projects")] }
        return first.folder == shown ? [.words(" in this project")] : first.folder == said ? [.words(" there")] : [.words(" in "), .project(first.name)]
    }
    /// Whose settings have the number, where they take a chat of another project's.
    private static func source(_ limit: Limit, of chats: [Going.One], shown: String = "") -> [Part] {
        guard let first = limit.by.first else { return [] }
        if limit.by.count > 1 { return [.words(", by the settings of \(limit.by.count) projects")] }
        if chats.allSatisfy({ $0.folder == first.folder }) { return [] }
        return first.folder == shown ? [.words(", by this project's settings")] : [.words(", by "), .project(first.name), .words("\(first.name.hasSuffix("s") ? "'" : "'s") settings")]
    }

    /// The line on a project's page: the chat that goes first, of all projects, and when. `shown` is the page's folder. In its pieces,
    /// with every name whole: the row cuts them where it has to (`KeepChatsWords`).
    static func parts(_ going: Going, shown: String, now: Date, calendar: Calendar = .current) -> [Part] {
        let going = going.on(shown, now), past = going.past(now).count
        if past > 1 { return joined([.words("Claude Code deletes \(past) chats the next time it runs")] + place(going.limit, shown: shown) + [.words(".")]) }
        let what: [Part] = [.words("Claude Code deletes “"), .chat(tidy(going.title)), .words("”")] + (going.place.folder == shown ? [] : [.words(" in "), .project(going.place.name)])
        if past == 1 { return joined(what + [.words(" the next time it runs")] + place(going.limit, shown: shown, said: going.place.folder) + [.words(".")]) }
        let days = days(until: going.goes, from: now, calendar)
        return joined(what + [.words(days < 1 ? " today" : days == 1 ? " tomorrow" : " in \(days) days")] + source(going.limit, of: [going.all[0]], shown: shown) + [.words(".")])
    }
    /// The same as one sentence, whole: what VoiceOver says and the tooltip has.
    static func line(_ going: Going, shown: String, now: Date, calendar: Calendar = .current) -> String { text(parts(going, shown: shown, now: now, calendar: calendar)) }
    /// What the line goes by.
    static func help(_ going: Going) -> String {
        own(going.limit.by.map { ($0.name, going.limit.days) }, still: false) ?? "Claude Code deletes a chat \(standard) days after its last use, the next time it runs."
    }

    /// The sheet's sentence of how many go, and when, as the line on the page it was opened from has it. `it`: Claude Code by its name, where no sentence before has it.
    static func count(_ going: Going, shown: String = "", now: Date, calendar: Calendar = .current, it: String = "it") -> String {
        let going = going.on(shown, now), past = going.past(now), all = past.isEmpty ? going.all : past
        let projects = Set(all.map(\.folder)).count
        let who = all.count == 1 ? quoted(going.title) : "\(all.count) chats" + (projects > 1 ? " in \(projects) projects" : "")
        let verb = all.count == 1 ? " goes" : " go"
        guard past.isEmpty else { return who + verb + " the next time \(it) runs\(text(place(going.limit)))." }
        let date = going.goes.formatted(Date.FormatStyle(locale: english, calendar: calendar, timeZone: calendar.timeZone).day().month(.wide))
        return who + verb + (all.count == 1 ? " on \(date)" : " in the next \(notice) days, the first on \(date)") + text(source(going.limit, of: all)) + "."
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

    /// Why nothing was written. Nil when it was.
    static func fault(_ written: Written) -> String? {
        switch written {
        case .kept: nil
        case .readOnly: "This file is read-only, so nothing was written. Add the line yourself, where the file is made."
        case .broken: "Claude Code's settings aren't valid JSON, so nothing was written. Claude Code deletes nothing until that is mended."
        case .changed: "The file was changed at the same moment, so nothing was written."
        case .there(let days?): "It says \(number(days, "day")) already. Nothing was written."
        case .there: "It has a number of days already. Nothing was written."
        case .unfit: "\(appName) can't change this file and leave it as it is, so nothing was written. Add the line yourself, where the file is made."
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
    /// The row in Settings › Chats. Its line is `sentence`, of the settings as they are now.
    static let row = SettingText(id: "claude-chats", pane: .chats, section: "Chats", title: "Keep Claude Code's Chats", detail: sentence(.standard),
                                 help: "Claude Code deletes a chat once it hasn't been used for a number of days, the next time it runs, in every project. Keep Chats… shows the one line it adds to Claude Code's own settings to keep them for ten years, and in which file. Nothing is written before you press Keep Chats there.",
                                 keywords: ["30 days", "delete", "transcript", "cleanupPeriodDays", "history", "remove", "clean up", "retention", "old chats"])
    static let kept = "Claude Code keeps its chats for 10 years now."
    /// The same while the line stays, for what a project's own number still takes.
    static let keptButTheirs = "Claude Code's own settings keep chats for 10 years now."
    static func span(_ days: Int) -> String { number(days, "day") }
}

private extension Date {
    init(_ info: stat) { self.init(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000) }
}
