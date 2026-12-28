import Foundation
import SQLite3
import Synchronization

// The records of the harnesses other than Claude Code, Codex and OpenCode, which Histories.swift reads. Each section
// says where its harness keeps a conversation, how one is told to be of a folder, and what is left out of the list as
// the harness's own list leaves it out. As there, every field may be missing, and a record that cannot be read is
// passed over.

/// What was read of one record, kept for as long as the record stays as it was. A folder's list is read again after
/// every turn of a chat in it, and most of the files in it have not changed since.
final class RecordCache<Value: Sendable>: Sendable {
    private let entries = Mutex<[String: (time: Date, size: Int, value: Value?)]>([:])

    func value(_ path: String, time: Date, size: Int, read: () -> Value?) -> Value? {
        if let known = entries.withLock({ $0[path] }), known.time == time, known.size == size { return known.value }
        let value = read()
        entries.withLock {
            if $0.count > 4096 { $0.removeAll() }
            $0[path] = (time, size, value)
        }
        return value
    }
}

/// A conversation as a record says it, with the folder the record says it ran in.
struct FoundChat: Sendable {
    var chat: Chat
    var folder: String
}

extension Histories {
    /// How many records of a harness that keeps one store for every folder are looked at, newest first. A folder's
    /// own chats are among the newest of them unless it has not been worked in for a long while.
    static let scanned = 600

    /// The entries of a folder with their time and size, newest first. `keep` says which, by name.
    static func entries(in folder: URL, _ keep: (String) -> Bool) -> [(url: URL, time: Date, size: Int)] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        return items.compactMap { url -> (URL, Date, Int)? in
            guard keep(url.lastPathComponent), let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let time = values.contentModificationDate, let size = values.fileSize, size > 0 else { return nil }
            return (url, time, size)
        }.sorted { $0.1 > $1.1 }
    }
    /// The time and size of a file, when it is one.
    static func stamp(_ url: URL) -> (time: Date, size: Int)? {
        guard let values = try? fm.attributesOfItem(atPath: url.path), values[.type] as? FileAttributeType == .typeRegular,
              let time = values[.modificationDate] as? Date, let size = values[.size] as? Int else { return nil }
        return (time, size)
    }
    /// Whether a record's folder is the project's, in any of the ways it may be written.
    static func same(_ recorded: String, _ spellings: [String]) -> Bool {
        let trimmed = recorded.count > 1 && recorded.hasSuffix("/") ? String(recorded.dropLast()) : recorded
        return spellings.contains(trimmed)
    }
    /// The text of a message as a harness keeps it: plain text, or a list of parts of which the text ones count.
    static func text(of content: Any?) -> String? {
        if let plain = content as? String { return Sessions.tidy(plain) }
        guard let parts = content as? [[String: Any]] else { return nil }
        let texts = parts.compactMap { part -> String? in
            guard part["type"] == nil || part["type"] as? String == "text" else { return nil }
            return part["text"] as? String
        }
        return texts.isEmpty ? nil : Sessions.tidy(texts.joined(separator: " "))
    }
    /// A number from a record, as JSON gives it.
    static func count(_ value: Any?) -> Int { max(0, (value as? NSNumber)?.intValue ?? 0) }
    /// A real number from a row: SQLite keeps a time as either kind.
    static func real(_ statement: OpaquePointer, _ column: Int32) -> Double? {
        switch sqlite3_column_type(statement, column) {
        case SQLITE_FLOAT, SQLITE_INTEGER: sqlite3_column_double(statement, column)
        default: nil
        }
    }
    /// A moment written as text: ISO 8601 with or without its fraction of a second, or SQLite's own
    /// `2026-12-16 10:00:00`, which is in UTC.
    static func moment(_ text: String?) -> Date? {
        guard var text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty, text.count <= 40 else { return nil }
        // Python writes six digits of a second's fraction, and Foundation reads three.
        text = text.replacingOccurrences(of: #"\.([0-9]{3})[0-9]+"#, with: ".$1", options: .regularExpression)
        let precise = ISO8601DateFormatter(), plain = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = precise.date(from: text) ?? plain.date(from: text) { return date }
        let sqlite = DateFormatter()
        sqlite.locale = Locale(identifier: "en_US_POSIX")
        sqlite.timeZone = TimeZone(identifier: "UTC")
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm:ss.SSS"] {
            sqlite.dateFormat = format
            if let date = sqlite.date(from: text) { return date }
        }
        return nil
    }
    /// The first line of a file, read as a record. Nil when it is not one.
    static func firstRecord(in data: Data, limit: Int = 1 << 20) -> [String: Any]? {
        let end = data[data.startIndex ..< min(data.endIndex, data.startIndex + limit)].firstIndex(of: 0x0A) ?? data.endIndex
        guard end - data.startIndex <= limit else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(data[data.startIndex ..< end])) as? [String: Any]
    }
    /// The part of a file's opening that comes before its end part: what is left to look at after the end, at most
    /// the opening's size. Empty when the end part takes in the whole file.
    static func before(_ recent: Range<Data.Index>, within opening: Range<Data.Index>) -> Range<Data.Index> {
        opening.lowerBound ..< max(opening.lowerBound, min(opening.upperBound, recent.lowerBound))
    }
    /// A small JSON file, read whole.
    static func object(at url: URL, limit: Int = 1 << 20) -> [String: Any]? {
        guard let stamp = stamp(url), stamp.size <= limit, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

// MARK: Pi and Oh My Pi

/// Pi's conversations, and those of Oh My Pi, which keeps Pi's layout: a JSONL file a conversation, in a folder of its
/// own for each working folder. The first record that is a `session` says the conversation's id and the folder it ran
/// in. Pi keeps them in `~/.pi/agent/sessions`, which `PI_CODING_AGENT_DIR` moves and `PI_CODING_AGENT_SESSION_DIR`
/// replaces with one folder for all of them; Oh My Pi in `~/.omp/agent/sessions`. Oh My Pi reads the same
/// `PI_CODING_AGENT_DIR` for its own agent folder, and `PI_CONFIG_DIR` names its folder in the home folder in place
/// of `.omp` (packages/utils/src/dirs.ts, Oh My Pi 19.7). A folder named in Pi's settings instead is not looked for,
/// and neither is one of Oh My Pi's profiles or its XDG folders.
enum PiStore: Sendable {
    case pi, omp

    private static let cache = RecordCache<FoundChat>()
    private static let head = 2 << 20, tail = 4 << 20

    /// The folder that holds a folder of conversations for each working folder.
    var root: URL { root(environment: env, home: home) }
    func root(environment: [String: String], home: String) -> URL {
        func given(_ name: String) -> String? { environment[name].flatMap { $0.isEmpty ? nil : $0 } }
        let agent = given("PI_CODING_AGENT_DIR").map { ($0 as NSString).expandingTildeInPath }
            ?? (home as NSString).appendingPathComponent((self == .pi ? ".pi" : given("PI_CONFIG_DIR") ?? ".omp") + "/agent")
        return URL(fileURLWithPath: agent, isDirectory: true).appendingPathComponent("sessions", isDirectory: true)
    }
    /// Pi's one folder for every conversation, when it is told to keep them so.
    var single: URL? {
        guard self == .pi, let custom = env["PI_CODING_AGENT_SESSION_DIR"], !custom.isEmpty else { return nil }
        return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// The name of a working folder's own folder. Pi writes the whole path between two pairs of hyphens, with each
    /// separator a hyphen. Oh My Pi writes a folder in the home folder from there, after one hyphen, and any other
    /// as Pi does (packages/coding-agent/src/session/session-paths.ts).
    func folderName(_ path: String, home: String = home) -> String {
        func flat(_ text: Substring) -> String {
            String(text.map { $0 == "/" || $0 == "\\" || $0 == ":" ? "-" : $0 })
        }
        let relative = path.dropFirst(path.hasPrefix("/") ? 1 : 0)
        guard self == .omp else { return "--" + flat(relative) + "--" }
        if path == home { return "-" }
        if path.hasPrefix(home + "/") { return "-" + flat(path.dropFirst(home.count + 1)) }
        return "--" + flat(relative) + "--"
    }

    /// The conversations that were begun in this folder, newest first.
    func list(for path: String, in root: URL? = nil, home: String = home) -> [Chat] {
        let spellings = Histories.spellings(path)
        // Only the files beside each other are conversations. A helper's are in a folder named after the file of the
        // conversation it helped, and Oh My Pi's put-away ones are compressed. Whose a file is, its own record says below.
        let files = places(path, in: root, home: home).flatMap { Histories.entries(in: $0.url) { $0.hasSuffix(".jsonl") } }.sorted { $0.time > $1.time }
        var chats: [Chat] = [], seen = Set<String>()
        for file in files.prefix(Histories.scanned) where chats.count < Sessions.limit {
            let found = PiStore.cache.value(file.url.path, time: file.time, size: file.size) { summary(file.url, time: file.time) }
            guard let found, Histories.same(found.folder, spellings), seen.insert(found.chat.id).inserted else { continue }
            chats.append(found.chat)
        }
        return chats
    }

    /// One conversation's id, folder, title, model and size. Nil for a file without a turn, or one another program began.
    func summary(_ url: URL, time: Date) -> FoundChat? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { return nil }
        let start = data.startIndex, end = data.endIndex
        let opening = start ..< min(end, start + PiStore.head), recent = max(start, end - PiStore.tail) ..< end
        guard let header = Sessions.record("session", in: data, range: opening, newest: false),
              let id = header["id"] as? String, UUID(uuidString: id) != nil, let folder = header["cwd"] as? String,
              // Oh My Pi says so of a conversation that its browser extension or another program began.
              header["origin"] == nil else { return nil }
        func role(_ record: [String: Any]) -> String? { (record["message"] as? [String: Any])?["role"] as? String }
        let prompt = Sessions.record("message", in: data, range: opening, newest: false) {
            role($0) == "user" && Histories.text(of: ($0["message"] as? [String: Any])?["content"]) != nil
        }.flatMap { Histories.text(of: ($0["message"] as? [String: Any])?["content"]) }
        let reply = Sessions.record("message", in: data, range: recent, newest: true) { role($0) == "assistant" }?["message"] as? [String: Any]
        var named: String?
        if self == .omp {
            // Oh My Pi writes its title in a slot at the head of the file, and in the header when the file was begun.
            named = Sessions.tidy(Sessions.record("title", in: data, range: start ..< min(end, start + 4096), newest: false)?["title"])
                ?? Sessions.tidy(header["title"])
        } else if let info = Sessions.record("session_info", in: data, range: recent, newest: true)
                    ?? Sessions.record("session_info", in: data, range: Histories.before(recent, within: opening), newest: true) {
            // The newest name counts, and an empty one takes the name away again. Pi adds the record as the conversation
            // is named, most often near its start or its end, so the end of the file is looked at and then its start,
            // never all of it: a file without the record would be searched whole, many megabytes for every list.
            named = Sessions.tidy(info["name"])
        }
        guard named != nil || prompt != nil || reply != nil else { return nil }
        var chat = Chat(id: id, title: named ?? prompt ?? "Untitled chat", time: time)
        chat.model = Histories.word(reply?["model"], limit: 120)
        if let usage = reply?["usage"] as? [String: Any] {
            // What the newest reply read and wrote: the size of the conversation a model has to take in to go on.
            chat.tokens = ["input", "output", "cacheRead", "cacheWrite"].reduce(0) { $0 + Histories.count(usage[$1]) }
        }
        return FoundChat(chat: chat, folder: folder)
    }
}

// MARK: Qwen Code

/// Qwen Code's conversations: a JSONL file each, in `~/.qwen/projects/<folder>/chats`, where the folder's path has
/// every character but an ASCII letter or digit turned into a hyphen, as Claude Code names its folders
/// (packages/core/src/utils/paths.ts, Qwen Code 0.30). `QWEN_RUNTIME_DIR` or `QWEN_HOME` move `~/.qwen`; a folder
/// named in Qwen Code's settings instead is not looked for. Every record says the folder it was written in.
enum QwenStore {
    private static let cache = RecordCache<FoundChat>()
    private static let head = 2 << 20, tail = 4 << 20

    static var root: URL {
        let custom = [env["QWEN_RUNTIME_DIR"], env["QWEN_HOME"]].lazy.compactMap { $0 }.first { !$0.isEmpty }
        return custom.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            ?? homeURL.appendingPathComponent(".qwen", isDirectory: true)
    }

    static func list(for path: String, in root: URL = QwenStore.root) -> [Chat] {
        let spellings = Histories.spellings(path)
        let folders = spellings.map(Sessions.folderName).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .map { root.appendingPathComponent("projects/\($0)/chats", isDirectory: true) }
        // A conversation's file is named by its id. Beside it are its title and other small files, and the put-away
        // ones are in a folder of their own.
        let files = folders.flatMap { Histories.entries(in: $0) { $0.hasSuffix(".jsonl") && UUID(uuidString: String($0.dropLast(6))) != nil } }
            .sorted { $0.time > $1.time }
        var chats: [Chat] = []
        for file in files.prefix(Histories.scanned) where chats.count < Sessions.limit {
            let found = cache.value(file.url.path, time: file.time, size: file.size) { summary(file.url, time: file.time) }
            guard let found, Histories.same(found.folder, spellings) else { continue }
            chats.append(found.chat)
        }
        return chats
    }

    /// The conversation that the Qwen Code under a chat's shell is on. It writes a small file beside each conversation it
    /// opens, `<id>.runtime.json`, with its own process, and leaves it there when it quits or goes on to another
    /// (packages/core/src/utils/runtimeStatus.ts, Qwen Code 0.30.3): of those its process wrote, the newest says it. Nil
    /// until something of the conversation is written down.
    static func session(of leader: ProcessEntry, in path: String, at root: URL = QwenStore.root,
                        table: [ProcessEntry] = ProcessTree.table()) -> String? {
        guard table.contains(leader) else { return nil }
        let own = Dictionary(([leader] + ProcessTree.members(of: leader.pid, in: table)).map { ($0.pid, $0.started) }, uniquingKeysWith: { a, _ in a })
        let folders = Histories.spellings(path).map(Sessions.folderName).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .map { root.appendingPathComponent("projects/\($0)/chats", isDirectory: true) }
        var newest: (id: String, began: Double)?
        for file in folders.flatMap({ Histories.entries(in: $0) { $0.hasSuffix(".runtime.json") } }) {
            // Files of processes that have gone stay there: only the ones written since the chat began are read.
            guard file.time.timeIntervalSince1970 * 1_000_000 + 2_000_000 >= Double(leader.started), let record = Histories.object(at: file.url), let id = record["session_id"] as? String, UUID(uuidString: id) != nil,
                  file.url.lastPathComponent == id + ".runtime.json",
                  let pid = (record["pid"] as? NSNumber)?.int32Value, let started = own[pid],
                  let began = (record["started_at"] as? NSNumber)?.doubleValue,
                  // An earlier process may have had the same number. Two seconds allow for clocks read at different moments.
                  began * 1_000_000 + 2_000_000 >= Double(started), began > newest?.began ?? 0 else { continue }
            newest = (id, began)
        }
        guard let id = newest?.id, folders.contains(where: { fm.fileExists(atPath: $0.appendingPathComponent(id + ".jsonl").path) }) else { return nil }
        return id
    }

    /// Nil for a conversation that an agent host began rather than someone in a terminal, and one without a prompt.
    static func summary(_ url: URL, time: Date) -> FoundChat? {
        let id = url.deletingPathExtension().lastPathComponent
        guard UUID(uuidString: id) != nil, let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty,
              let first = Histories.firstRecord(in: data), first["type"] as? String != "managed_session_header_v1",
              let folder = first["cwd"] as? String else { return nil }
        let start = data.startIndex, end = data.endIndex, opening = start ..< min(end, start + head)
        let recent = max(start, end - tail) ..< end
        func payload(_ record: [String: Any]) -> [String: Any]? { record["systemPayload"] as? [String: Any] }
        let source = Sessions.record("system", in: data, range: opening, newest: false) { $0["subtype"] as? String == "session_source" }
        if let kind = source.flatMap(payload)?["sourceType"] as? String, ["agent", "agent-host"].contains(kind) { return nil }
        let prompt = Sessions.record("user", in: data, range: opening, newest: false) { $0["subtype"] == nil }.flatMap { record in
            Histories.text(of: (record["message"] as? [String: Any])?["parts"]) ?? Sessions.tidy(payload(record)?["displayText"])
        }
        // The newest title counts. A title that was only kept beside the file is the next best. Qwen Code adds the record
        // as the conversation is named, so the end of the file is looked at and then its start, never all of it: a file
        // without the record would be searched whole, many megabytes for every list.
        func titled(_ record: [String: Any]) -> Bool { record["subtype"] as? String == "custom_title" }
        let named = (Sessions.record("system", in: data, range: recent, newest: true, where: titled)
                     ?? Sessions.record("system", in: data, range: Histories.before(recent, within: opening), newest: true, where: titled))
            .flatMap { Sessions.tidy(payload($0)?["customTitle"]) }
            ?? Sessions.tidy(Histories.object(at: url.deletingPathExtension().appendingPathExtension("title.json"))?["displayName"])
        guard named != nil || prompt != nil else { return nil }
        var chat = Chat(id: id, title: named ?? prompt ?? "Untitled chat", time: time)
        if let reply = Sessions.record("assistant", in: data, range: recent, newest: true) {
            chat.model = Histories.word(reply["model"], limit: 120)
            chat.tokens = Histories.count((reply["usageMetadata"] as? [String: Any])?["promptTokenCount"])
                + Histories.count((reply["usageMetadata"] as? [String: Any])?["candidatesTokenCount"])
        }
        return FoundChat(chat: chat, folder: folder)
    }
}

// MARK: Copilot CLI

/// Copilot CLI's conversations: a folder each in `~/.copilot/session-state`, named by its id, which `COPILOT_HOME`
/// moves. Its `workspace.yaml` says the folder it ran in, its name and its times, and its `events.jsonl` what was said.
/// One store holds every folder's, so the newest are read and the folder's are kept.
enum CopilotStore {
    private static let cache = RecordCache<FoundChat>()

    static var root: URL {
        let custom = env["COPILOT_HOME"].flatMap { $0.isEmpty ? nil : ($0 as NSString).expandingTildeInPath }
        return (custom.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? homeURL.appendingPathComponent(".copilot", isDirectory: true))
            .appendingPathComponent("session-state", isDirectory: true)
    }

    static func list(for path: String, in root: URL = CopilotStore.root) -> [Chat] {
        let spellings = Histories.spellings(path)
        let names = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        // A conversation that a background agent began on its own is marked as such, and Copilot leaves it out of its list.
        let sessions = names.filter { UUID(uuidString: $0) != nil }.compactMap { name -> (folder: URL, time: Date, size: Int)? in
            let folder = root.appendingPathComponent(name, isDirectory: true)
            guard !fm.fileExists(atPath: folder.appendingPathComponent(".detached").path),
                  let workspace = Histories.stamp(folder.appendingPathComponent("workspace.yaml")) else { return nil }
            let events = Histories.stamp(folder.appendingPathComponent("events.jsonl"))
            return (folder, max(workspace.time, events?.time ?? .distantPast), workspace.size + (events?.size ?? 0))
        }.sorted { $0.time > $1.time }
        var chats: [Chat] = []
        for session in sessions.prefix(Histories.scanned) where chats.count < Sessions.limit {
            let found = cache.value(session.folder.path, time: session.time, size: session.size) { summary(session.folder, time: session.time) }
            guard let found, Histories.same(found.folder, spellings) else { continue }
            chats.append(found.chat)
        }
        return chats
    }

    /// Nil for a conversation without a name or a prompt: Copilot leaves those out of its list too.
    static func summary(_ folder: URL, time: Date) -> FoundChat? {
        let id = folder.lastPathComponent
        guard UUID(uuidString: id) != nil, let stamp = Histories.stamp(folder.appendingPathComponent("workspace.yaml")), stamp.size <= 1 << 20,
              let text = try? String(contentsOf: folder.appendingPathComponent("workspace.yaml"), encoding: .utf8) else { return nil }
        let fields = yaml(text)
        let events = try? Data(contentsOf: folder.appendingPathComponent("events.jsonl"), options: .mappedIfSafe)
        let opening = events.map { $0.startIndex ..< min($0.endIndex, $0.startIndex + (2 << 20)) }
        // The folder is in the workspace's record, and in the first event, which begins the session.
        let start = events.flatMap { Histories.firstRecord(in: $0) }
        guard let place = fields["cwd"] ?? ((start?["data"] as? [String: Any])?["context"] as? [String: Any])?["cwd"] as? String else { return nil }
        let prompt = events.flatMap { data in opening.flatMap { Sessions.record("user.message", in: data, range: $0, newest: false) } }
            .flatMap { record -> String? in
                // What Copilot adds to a prompt of its own accord follows it, and is not part of what someone typed.
                guard var typed = (record["data"] as? [String: Any])?["content"] as? String else { return nil }
                for mark in ["<system_reminder>", "<reminder>"] { if let cut = typed.range(of: mark) { typed = String(typed[..<cut.lowerBound]) } }
                return Sessions.tidy(typed)
            }
        let named = Sessions.tidy(fields["name"]) ?? Sessions.tidy(fields["summary"])
        guard named != nil || prompt != nil else { return nil }
        var chat = Chat(id: id, title: named ?? prompt ?? "Untitled chat", time: time)
        chat.branch = Sessions.tidy(fields["branch"]) ?? ""
        return FoundChat(chat: chat, folder: place)
    }

    /// The plain `key: value` lines of a YAML map, which is what Copilot writes there. A value may be quoted, or be a
    /// block of the lines indented under it. Anything else is passed over.
    static func yaml(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        let lines = text.components(separatedBy: .newlines)
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            guard let first = line.first, first != " ", first != "#", let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("|") || value.hasPrefix(">") {
                var block: [String] = []
                while index < lines.count, lines[index].first == " " || lines[index].isEmpty {
                    block.append(lines[index].trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                value = block.joined(separator: " ")
            } else if !value.isEmpty, value != "null", value != "~" {
                // A long value goes on in the lines under it, broken where it had a space.
                while index < lines.count, lines[index].first == " " {
                    value += " " + lines[index].trimmingCharacters(in: .whitespaces)
                    index += 1
                }
                if value.count >= 2, let quote = value.first, quote == "\"" || quote == "'", value.last == quote {
                    value = String(value.dropFirst().dropLast())
                    value = quote == "'" ? value.replacingOccurrences(of: "''", with: "'")
                        : value.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
                }
            }
            if !key.isEmpty, fields[key] == nil, value != "null", value != "~" { fields[key] = value }
        }
        return fields
    }
}

// MARK: Mistral Vibe

/// Mistral Vibe's conversations: a folder each in `~/.vibe/logs/session/unified`, named by its id, with a `meta.json`
/// that says its title, its times and the folder it works in and began in (vibe/app_server/_session_data_store.py,
/// Mistral Vibe 3.2). `VIBE_HOME` moves `~/.vibe`; a folder named in its settings instead is not looked for. A folder
/// without its `CURRENT` file was never saved, and a helper's is named `child-…`. One whose program ended right after its
/// answer has no title there, and its first prompt in the `listing-summary.json` beside it, or in its journal alone.
enum VibeStore {
    private static let cache = RecordCache<FoundChat>()

    static var root: URL {
        let custom = env["VIBE_HOME"].flatMap { $0.isEmpty ? nil : ($0 as NSString).expandingTildeInPath }
        return (custom.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? homeURL.appendingPathComponent(".vibe", isDirectory: true))
            .appendingPathComponent("logs/session", isDirectory: true)
    }

    static func list(for path: String, in root: URL = VibeStore.root) -> [Chat] {
        let spellings = Histories.spellings(path), unified = root.appendingPathComponent("unified", isDirectory: true)
        let names = (try? fm.contentsOfDirectory(atPath: unified.path)) ?? []
        let sessions = names.filter { UUID(uuidString: $0) != nil }.compactMap { name -> (meta: URL, time: Date, size: Int)? in
            let folder = unified.appendingPathComponent(name, isDirectory: true), meta = folder.appendingPathComponent("meta.json")
            guard fm.fileExists(atPath: folder.appendingPathComponent("CURRENT").path), let stamp = Histories.stamp(meta) else { return nil }
            let listing = Histories.stamp(folder.appendingPathComponent(listing))
            return (meta, max(stamp.time, listing?.time ?? .distantPast), stamp.size + (listing?.size ?? 0))
        }.sorted { $0.time > $1.time }
        var chats: [Chat] = []
        for session in sessions.prefix(Histories.scanned) {
            guard let found = cache.value(session.meta.path, time: session.time, size: session.size, read: { summary(session.meta, time: session.time, journal: false) })
                ?? untitled(session.meta, time: session.time) else { continue }
            // A session that moved to another folder is offered in both, as Vibe offers it.
            let places = found.folder.split(separator: "\n").map(String.init)
            if places.contains(where: { Histories.same($0, spellings) }) { chats.append(found.chat) }
        }
        return Array(chats.sorted { $0.time > $1.time }.prefix(Sessions.limit))
    }

    /// One that is titled by what its journal says, which is read again once that grew.
    private static func untitled(_ meta: URL, time: Date) -> FoundChat? {
        guard let file = AcpHistory.vibeJournal(meta.deletingLastPathComponent().appendingPathComponent("journal", isDirectory: true)).last, let stamp = Histories.stamp(file) else { return nil }
        return cache.value(file.path, time: stamp.time, size: stamp.size) { summary(meta, time: max(time, stamp.time)) }
    }

    /// Nil for a conversation that was put away, or has neither a title nor a prompt. `journal`: whether to look for the
    /// prompt in the conversation itself, where nothing else says it.
    static func summary(_ meta: URL, time: Date, journal: Bool = true) -> FoundChat? {
        let id = meta.deletingLastPathComponent().lastPathComponent
        guard let fields = Histories.object(at: meta), (fields["session_id"] as? String).map({ $0 == id }) ?? true,
              UUID(uuidString: id) != nil, fields["archived_at"] as? String == nil else { return nil }
        let places = [(fields["environment"] as? [String: Any])?["working_directory"], fields["origin_directory"]].compactMap { $0 as? String }
        guard !places.isEmpty, let title = Sessions.tidy(fields["title"]) ?? Sessions.tidy(fields["first_prompt_preview"]) ?? preview(meta, id) ?? (journal ? asked(meta, id) : nil) else { return nil }
        let ended = Histories.moment(fields["end_time"] as? String) ?? Histories.moment(fields["start_time"] as? String)
        var chat = Chat(id: id, title: title, time: ended ?? time)
        chat.written = time
        chat.model = Histories.word(fields["model"] ?? (fields["config"] as? [String: Any])?["active_model"], limit: 120)
        return FoundChat(chat: chat, folder: places.joined(separator: "\n"))
    }
    private static func asked(_ meta: URL, _ id: String) -> String? {
        let root = meta.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for item in AcpHistory.vibe(id, in: root).map({ ChatHistory.of($0, harness: "vibe", folder: "") })?.turns.first?.items ?? [] {
            if case .user(let said) = item.content { return Sessions.tidy(said.text) }
        }
        return nil
    }
    static let listing = "listing-summary.json"
    private static func preview(_ meta: URL, _ id: String) -> String? {
        let entry = Histories.object(at: meta.deletingLastPathComponent().appendingPathComponent(listing))?["entry"] as? [String: Any]
        return entry?["session_id"] as? String == id ? Sessions.tidy((entry?["session"] as? [String: Any])?["preview"]) : nil
    }
}

// MARK: Hermes Agent

/// Hermes Agent's conversations, which it keeps in one database in its home: `~/.hermes/state.db`, which `HERMES_HOME`
/// moves, or the one of the profile that `active_profile` names. The home is found as the browser's skill finds it
/// (`HermesBrowser.home`), so the list and the skill never read two different ones.
/// The same database holds what its messaging gateway and its scheduled jobs say, so only the sessions begun in a
/// terminal or over ACP, as the Chat view begins them, count (persistence/sqlite/_schema_ddl.py, schema 35). Where its
/// gateway keeps a session, its source is "local" and the surface that began it is its `created_source`, as Hermes's
/// own lists read them (hermes_cli/gateway_session_store.py, `SurfaceLabelReader`). When a conversation grows too long Hermes goes on
/// with it in a session of its own, one that names the first as its parent, and goes back to the newest of them when
/// the first is resumed. The list shows the first, with the time of the newest.
enum HermesStore {
    static var database: URL { database(home: HermesBrowser.current) }
    static func database(home: String) -> URL { URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("state.db") }
    /// Whether this could be Hermes's name for a conversation: the date and time, then a few letters and digits, as in
    /// `20261216_101500_a1b2c3`, or since Hermes Agent 1.0, in its terminal and over ACP alike, `local-` and 16 to 64
    /// hexadecimal digits.
    static func names(_ id: String) -> Bool {
        if id.hasPrefix("local-") {
            let digits = id.dropFirst("local-".count)
            return (16 ... 64).contains(digits.count) && digits.unicodeScalars.allSatisfy { ("a" ... "f").contains($0) || ("0" ... "9").contains($0) }
        }
        let parts = id.split(separator: "_", omittingEmptySubsequences: false)
        return parts.count == 3 && parts[0].count == 8 && parts[1].count == 6 && (4 ... 32).contains(parts[2].count)
            && parts[0].allSatisfy(\.isASCII) && parts[0].allSatisfy(\.isNumber) && parts[1].allSatisfy(\.isASCII) && parts[1].allSatisfy(\.isNumber)
            && parts[2].unicodeScalars.allSatisfy { ("a" ... "f").contains($0) || ("0" ... "9").contains($0) }
    }

    /// Where the model of a conversation was, as Hermes keeps it with that. Nil before its first turn, and in a version that doesn't.
    static func engine(of id: String, at url: URL = HermesStore.database) -> URL? {
        guard names(id) else { return nil }
        return Usage.consult(url) { database -> String? in
            guard Histories.columns(of: "sessions", in: database).isSuperset(of: ["id", "billing_base_url"]) else { return nil }
            return Histories.rows(database, "SELECT billing_base_url FROM sessions WHERE id = ?1", [id]) { Histories.text($0, 0) }?.first
        }.flatMap(URL.init(string:))
    }

    static func list(for path: String, at url: URL = HermesStore.database) -> [Chat] {
        let folders = Histories.spellings(path)
        return Usage.consult(url) { database -> [Chat]? in
            let has = Histories.columns(of: "sessions", in: database)
            guard has.isSuperset(of: ["id", "cwd", "started_at"]) else { return nil }
            func column(_ name: String) -> String { has.contains(name) ? "part." + name : "NULL" }
            func own(_ name: String) -> String { has.contains(name) ? "root." + name : "NULL" }
            var wanted = ["cwd IN (\(Histories.marks(folders.count)))"]
            if has.contains("source") {
                let surfaces = "'cli', 'tui', 'acp'"
                wanted.append(has.contains("created_source")
                    ? "(source IN (\(surfaces)) OR (source = 'local' AND created_source IN (\(surfaces))))" : "source IN (\(surfaces))")
            }
            if has.contains("parent_session_id") { wanted.append("parent_session_id IS NULL") }
            for flag in ["archived", "hidden"] where has.contains(flag) { wanted.append("\(flag) = 0") }
            // A conversation's continuations after it was compacted, and not the sessions its subagents, its branches, a
            // reset or a tool began, as `AcpHistory.hermes` reads it. Without the columns that tell them, the first alone.
            let forks = has.contains("model_config") ? ["_delegate_from", "_branched_from", "_reset_from"].map {
                " AND COALESCE(json_extract(CASE WHEN json_valid(child.model_config) THEN child.model_config ELSE '{}' END, '$.\($0)'), '') != parent.id"
            }.joined() : ""
            let tools = has.contains("source") ? " AND COALESCE(child.source, '') != 'tool'" : ""
            let lineage = has.isSuperset(of: ["parent_session_id", "end_reason"]) ? """
                UNION SELECT lineage.root, child.id FROM lineage
                JOIN sessions parent ON parent.id = lineage.id JOIN sessions child ON child.parent_session_id = parent.id
                WHERE parent.end_reason = 'compression'\(forks)\(tools)
                """ : ""
            let query = """
                WITH RECURSIVE lineage(root, id) AS (SELECT id, id FROM sessions WHERE \(wanted.joined(separator: " AND ")) \(lineage))
                SELECT root.id, \(own("title")), \(own("model")), \(own("git_branch")),
                       MAX(COALESCE(\(column("last_activity_at")), \(column("ended_at")), part.started_at)) AS moment, SUM(\(column("message_count")))
                FROM lineage JOIN sessions root ON root.id = lineage.root JOIN sessions part ON part.id = lineage.id
                GROUP BY root.id ORDER BY moment DESC LIMIT \(Sessions.limit)
                """
            guard var chats = Histories.rows(database, query, folders, { row -> Chat? in
                guard let id = Histories.text(row, 0), names(id), let moment = Histories.real(row, 4), moment > 0 else { return nil }
                // A session that was begun and left before anything was said.
                if let said = Histories.real(row, 5), said <= 0 { return nil }
                var chat = Chat(id: id, title: Sessions.tidy(Histories.text(row, 1)) ?? "", time: Date(timeIntervalSince1970: moment))
                chat.model = Histories.word(Histories.text(row, 2), limit: 120)
                chat.branch = Sessions.tidy(Histories.text(row, 3)) ?? ""
                return chat
            }) else { return nil }
            // One without a title is called by its first prompt, as Hermes's own list calls it.
            let messages = Histories.columns(of: "messages", in: database).isSuperset(of: ["session_id", "role", "content"])
            for index in chats.indices where chats[index].title.isEmpty {
                let first = !messages ? nil : Histories.rows(database, "SELECT content FROM messages WHERE session_id = ?1 AND role = 'user' ORDER BY rowid LIMIT 1",
                                                             [chats[index].id]) { Histories.text($0, 0) }?.first
                chats[index].title = first.flatMap { text in
                    (text.hasPrefix("[") ? (try? JSONSerialization.jsonObject(with: Data(text.utf8))).flatMap(Histories.text(of:)) : nil) ?? Sessions.tidy(text)
                } ?? "Untitled chat"
            }
            return chats
        } ?? []
    }
}

// MARK: Goose

/// Goose's conversations, which it keeps in one database: `~/.local/share/goose/sessions/sessions.db`, which
/// `XDG_DATA_HOME` moves, and `GOOSE_PATH_ROOT` with it (crates/goose/src/config/paths.rs, Goose 1.64). Only the sessions
/// someone began count, in its terminal or over ACP as the Chat view begins them (`session_type` "acp"): not a
/// helper's, a scheduled job's or one the desktop app or another program began.
enum GooseStore {
    static var database: URL {
        if let root = env["GOOSE_PATH_ROOT"], root.hasPrefix("/") {
            return URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("data/sessions/sessions.db")
        }
        let custom = env["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
        let data = custom.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? homeURL.appendingPathComponent(".local/share", isDirectory: true)
        return data.appendingPathComponent("goose/sessions/sessions.db")
    }
    /// Whether this could be Goose's name for a conversation: the day and a count, as in `20261216_3`.
    static func names(_ id: String) -> Bool {
        let parts = id.split(separator: "_", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[0].count == 8 && (1 ... 6).contains(parts[1].count)
            && parts.allSatisfy { $0.unicodeScalars.allSatisfy { ("0" ... "9").contains($0) } }
    }

    /// The command and the words of an extension that Goose keeps with a conversation, by its name: an extension of its own
    /// that the conversation began with (`--with-extension`, or ACP's `mcpServers`) starts again whenever it goes on.
    static func program(of name: String, in id: String, at url: URL = GooseStore.database) -> [String]? {
        guard names(id) else { return nil }
        return Usage.consult(url) { database -> [String]? in
            guard Histories.columns(of: "sessions", in: database).isSuperset(of: ["id", "extension_data"]) else { return nil }
            return Histories.rows(database, "SELECT extension_data FROM sessions WHERE id = ?", [id]) { row -> [String]? in
                let kept = Histories.text(row, 0).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any] ?? [:]
                return kept.values.lazy.compactMap { ($0 as? [String: Any])?["extensions"] as? [[String: Any]] }.joined()
                    .first { $0["name"] as? String == name }
                    .flatMap { entry in (entry["cmd"] as? String).map { [$0] + (entry["args"] as? [String] ?? []) } }
            }?.first
        }
    }

    static func list(for path: String, at url: URL = GooseStore.database) -> [Chat] {
        let folders = Histories.spellings(path)
        return Usage.consult(url) { database -> [Chat]? in
            let has = Histories.columns(of: "sessions", in: database), said = Histories.columns(of: "messages", in: database)
            guard has.isSuperset(of: ["id", "working_dir", "updated_at"]), said.isSuperset(of: ["session_id", "role"]) else { return nil }
            func column(_ name: String) -> String { has.contains(name) ? "s." + name : "NULL" }
            var wanted = ["s.working_dir IN (\(Histories.marks(folders.count)))", "EXISTS (SELECT 1 FROM messages m WHERE m.session_id = s.id)"]
            if has.contains("session_type") { wanted.append("s.session_type IN ('user', 'acp')") }
            if has.contains("archived_at") { wanted.append("s.archived_at IS NULL") }
            let latest = said.contains("created_timestamp") ? "(SELECT MAX(m.created_timestamp) FROM messages m WHERE m.session_id = s.id)" : "NULL"
            let first = said.contains("content_json")
                ? "(SELECT m.content_json FROM messages m WHERE m.session_id = s.id AND m.role = 'user' ORDER BY m.rowid LIMIT 1)" : "NULL"
            let query = """
                SELECT s.id, \(column("name")), \(column("user_set_name")), s.updated_at, \(latest), \(first)
                FROM sessions s WHERE \(wanted.joined(separator: " AND ")) ORDER BY s.updated_at DESC LIMIT \(Sessions.limit * 4)
                """
            let chats = Histories.rows(database, query, folders) { row -> Chat? in
                guard let id = Histories.text(row, 0), names(id) else { return nil }
                // Goose sorts by the newest message. Its times are seconds, or milliseconds in some versions.
                var moment = Histories.real(row, 4).map { $0 > 1e10 ? $0 / 1000 : $0 }
                if moment == nil { moment = Histories.moment(Histories.text(row, 3))?.timeIntervalSince1970 ?? Histories.real(row, 3) }
                guard let moment, moment > 0 else { return nil }
                // Until it names a session itself or someone does, Goose calls each one "CLI Session".
                let name = Sessions.tidy(Histories.text(row, 1)), chosen = Histories.number(row, 2) == 1
                let prompt = Histories.text(row, 5).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }.flatMap(Histories.text(of:))
                let title = (chosen || name != "CLI Session" ? name : nil) ?? prompt ?? name ?? "Untitled chat"
                return Chat(id: id, title: title, time: Date(timeIntervalSince1970: moment))
            }
            return chats.map { Array($0.sorted { $0.time > $1.time }.prefix(Sessions.limit)) }
        } ?? []
    }
}
