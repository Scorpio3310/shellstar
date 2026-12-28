import Foundation
import Synchronization

/// An earlier conversation in a project folder, as its harness recorded it. Its id is the harness's own name for it.
struct Chat: Identifiable, Equatable {
    let id: String
    var title: String
    var time: Date
    /// When its record was last written, for a harness whose own time of it can be an older one.
    var written: Date?
    var model = ""
    var branch = ""
    var tokens = 0
    /// The harness it ran in, by oMLX's name for it. It goes on in that harness, whichever one the project uses now.
    var harness = Harness.standard
    /// It was in the Chat view, as the app's own record says (`ViewChat`): it goes on there.
    var inView = false
    /// The last thing its harness said, in a line, where its records have that near their end.
    var said: String?
    /// The person's own name for it, and whether they pinned or hid it (`ChatLabels`). `name` is what the lists call it.
    var named: String?
    var pinned = false
    var hidden = false

    /// What tells it apart in a list of several harnesses' chats, where two harnesses could use the same id.
    var key: String { harness + "/" + id }

    /// Same units as a model's context window, so the two can be compared at a glance.
    var size: String { Chat.size(tokens) }
    /// To the nearest K of 1,024 tokens, as the context's popover rounds its rows: 15,327 tokens are "15K", not "14K".
    static func size(_ tokens: Int) -> String {
        let thousands = Int((Double(tokens) / 1024).rounded())
        if thousands >= 1024 { return String(format: "%.1fM", Double(tokens) / 1048576) }
        return tokens >= 1024 ? "\(thousands)K" : "\(tokens)"
    }
}

/// Reads the transcripts Claude Code keeps on this Mac. Nothing is written and nothing leaves the machine.
/// The record layout is internal to Claude Code, so every lookup tolerates missing or unknown fields.
enum Sessions {
    static let limit = 50
    private static let scanned = 150
    private static let head = 2 << 20, tail = 4 << 20, longest = 4 << 20
    private static let cache = Mutex<[String: (time: Date, size: Int, chat: Chat?)]>([:])

    static var root: URL {
        let custom = env["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : ($0 as NSString).expandingTildeInPath }
        return (custom.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? homeURL.appendingPathComponent(".claude"))
            .appendingPathComponent("projects", isDirectory: true)
    }

    /// Claude Code names a project's folder after its path, with every character
    /// other than an ASCII letter or digit replaced by a hyphen.
    /// It cuts a longer name there and puts a hash behind it that this app cannot reproduce.
    static let longestName = 200
    static func folderName(_ path: String) -> String {
        var name = ""
        for unit in path.utf16 {
            let plain = (48...57).contains(unit) || (65...90).contains(unit) || (97...122).contains(unit)
            name.append(plain ? Character(UnicodeScalar(UInt8(unit))) : "-")
        }
        return name
    }

    static func folders(for path: String, in root: URL = Sessions.root) -> [URL] {
        var paths = [path]
        if let real = realpath(path, nil) {
            paths.append(String(cString: real))
            free(real)
        }
        var names: [String] = [], forms: [String] = []
        for item in paths {
            // The file system and the open panel can disagree about how an accent is composed.
            for form in [item, item.precomposedStringWithCanonicalMapping, item.decomposedStringWithCanonicalMapping] {
                let name = folderName(form)
                forms.append(form)
                if !names.contains(name) { names.append(name) }
            }
        }
        let cut = names.filter { $0.count > longestName }.map { String($0.prefix(longestName)) }
        if !cut.isEmpty, let all = try? fm.contentsOfDirectory(atPath: root.path) {
            // Another project's can begin with the same 200. Its chats say where they were begun.
            names += all.filter { name in
                cut.contains { name.hasPrefix($0) } && !names.contains(name) && begun(in: root.appendingPathComponent(name, isDirectory: true), forms)
            }
        }
        return names.map { root.appendingPathComponent($0, isDirectory: true) }.filter { folder($0.path) }
    }

    /// Whether a folder's chats were begun in one of these. True as well where none says it.
    private static func begun(in folder: URL, _ paths: [String]) -> Bool {
        for file in Histories.entries(in: folder, { $0.hasSuffix(".jsonl") }).prefix(5) {
            guard let data = try? Data(contentsOf: file.url, options: .mappedIfSafe) else { continue }
            let opening = data.startIndex ..< min(data.endIndex, data.startIndex + (1 << 20))
            if let said = record("user", in: data, range: opening, newest: false)?["cwd"] as? String { return Histories.same(said, paths) }
        }
        return true
    }

    /// Terminal chats for a project, newest first.
    static func list(for path: String, in root: URL = Sessions.root) -> [Chat] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        var files: [(url: URL, id: String, time: Date, size: Int)] = []
        var seen = Set<String>()
        for dir in folders(for: path, in: root) {
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys))) ?? []
            for url in items where url.pathExtension == "jsonl" {
                // Only "<session id>.jsonl" is a chat. Set-aside copies and sidecar files are not.
                let id = url.deletingPathExtension().lastPathComponent
                guard UUID(uuidString: id) != nil, let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true, let time = values.contentModificationDate,
                      let size = values.fileSize, size > 0, seen.insert(id).inserted else { continue }
                files.append((url, id, time, size))
            }
        }
        files.sort { $0.time > $1.time }
        var chats: [Chat] = []
        for file in files.prefix(scanned) where chats.count < limit {
            let known = cache.withLock { $0[file.url.path] }
            let chat: Chat?
            if let known, known.time == file.time, known.size == file.size {
                chat = known.chat
            } else {
                chat = summary(file.url, id: file.id, time: file.time)
                cache.withLock { $0[file.url.path] = (file.time, file.size, chat) }
            }
            if let chat { chats.append(chat) }
        }
        return chats
    }

    static func summary(_ url: URL, id: String, time: Date) -> Chat? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { return nil }
        let start = data.startIndex, end = data.endIndex
        let opening = start ..< min(end, start + head), recent = max(start, end - tail) ..< end
        // A chat has at least one turn. Launching and quitting leaves a file without any.
        guard let first = record("user", in: data, range: opening, newest: false)
                ?? (opening.upperBound < end ? record("user", in: data, range: start ..< end, newest: false) : nil)
        else { return nil }
        // The desktop app and the Agent SDK store their sessions here too. Like Claude Code's
        // own picker, list only chats that were started in a terminal.
        if let entry = first["entrypoint"] as? String, entry != "cli" { return nil }
        let reply = record("assistant", in: data, range: recent, newest: true) {
            guard $0["isSidechain"] as? Bool != true,
                  let model = ($0["message"] as? [String: Any])?["model"] as? String else { return false }
            return !model.hasPrefix("<")
        }
        // Claude Code repeats the title records on every turn, so the newest copy is near the end.
        let named = tidy(record("custom-title", in: data, range: recent, newest: true)?["customTitle"])
            ?? tidy(record("ai-title", in: data, range: recent, newest: true)?["aiTitle"])
            ?? record("user", in: data, range: opening, newest: false) { prompt($0) != nil }.flatMap(prompt)
            ?? tidy(record("last-prompt", in: data, range: recent, newest: true)?["lastPrompt"])
        guard named != nil || reply != nil else { return nil }
        var chat = Chat(id: id, title: named ?? "Untitled chat", time: time)
        let message = reply?["message"] as? [String: Any]
        chat.model = message?["model"] as? String ?? ""
        chat.branch = (reply ?? first)["gitBranch"] as? String ?? ""
        // The last reply's usage is the size of the conversation that a resume has to load.
        if let usage = message?["usage"] as? [String: Any] {
            chat.tokens = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"]
                .reduce(0) { $0 + ((usage[$1] as? NSNumber)?.intValue ?? 0) }
        }
        chat.said = said(message) ?? record("assistant", in: data, range: recent, newest: true) { $0["isSidechain"] as? Bool != true && said($0["message"] as? [String: Any]) != nil }
            .flatMap { said($0["message"] as? [String: Any]) }
        return chat
    }
    /// The words of a reply, in a line. Nil for one that only calls a tool.
    private static func said(_ message: [String: Any]?) -> String? {
        guard let parts = message?["content"] as? [[String: Any]] else { return nil }
        return line(parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n"))
    }
    /// The first line of a reply that has words, without the marks that Markdown makes a heading, a list or a stress with.
    static func line(_ reply: String) -> String? {
        for row in reply.split(whereSeparator: \.isNewline) {
            var words = row.trimmingCharacters(in: .whitespaces)
            if words.hasPrefix("```") || words.allSatisfy({ "-*_=#|: ".contains($0) }) { continue }
            words = String(words.trimmingPrefix(/(?:#{1,6}|[-*+>]|[0-9]+[.)])\s+/)).replacing("**", with: "").replacing("`", with: "")
            if let line = tidy(words) { return line }
        }
        return nil
    }

    /// Finds one top-level record of a type without decoding the whole transcript, which can be tens of megabytes.
    static func record(_ type: String, in data: Data, range: Range<Data.Index>, newest: Bool,
                       where accept: ([String: Any]) -> Bool = { _ in true }) -> [String: Any]? {
        let needle = Data(("\"type\":\"" + type + "\"").utf8)
        var range = range
        guard !range.isEmpty else { return nil }
        for _ in 0 ..< 48 {
            guard let hit = data.range(of: needle, options: newest ? .backwards : [], in: range) else { return nil }
            let from = data[data.startIndex ..< hit.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
            let to = data[hit.upperBound ..< data.endIndex].firstIndex(of: 0x0A) ?? data.endIndex
            // Nested objects use the same key, so confirm the type at the top level.
            if to - from <= longest,
               let object = try? JSONSerialization.jsonObject(with: Data(data[from ..< to])) as? [String: Any],
               object["type"] as? String == type, accept(object) { return object }
            range = newest ? range.lowerBound ..< max(range.lowerBound, from) : min(range.upperBound, to) ..< range.upperBound
            if range.isEmpty { return nil }
        }
        return nil
    }

    /// The text of a prompt someone typed. Tool results, slash commands and injected notes are not prompts.
    static func prompt(_ record: [String: Any]) -> String? {
        guard record["isMeta"] as? Bool != true, record["isSidechain"] as? Bool != true,
              record["isCompactSummary"] as? Bool != true, record["toolUseResult"] == nil,
              let content = (record["message"] as? [String: Any])?["content"] else { return nil }
        let text: String
        if let plain = content as? String { text = plain }
        else if let parts = content as? [[String: Any]] {
            text = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: " ")
        } else { return nil }
        // What somebody else wrote to the chat is shown in it, and is not its title.
        let source = record["promptSource"] as? String, origin = (record["origin"] as? [String: Any])?["kind"] as? String
        guard ["typed", "queued"].contains(source ?? "typed"), !["peer", "channel"].contains(origin), !ClaudeSender.fromSession(text), ClaudeSender.shows(origin: origin, source: source, text: text) else { return nil }
        return tidy(text)
    }

    static func tidy(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let line = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            .components(separatedBy: .controlCharacters).joined()
        guard !line.isEmpty else { return nil }
        return line.count > 140 ? line.prefix(139) + "…" : line
    }
}
