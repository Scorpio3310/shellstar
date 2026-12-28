import Foundation
import SQLite3

// Which conversations there are for the index (`ChatIndex`) to read: those of every harness whose records the app
// reads, in the folders it lists. The rules for what belongs to a folder and what is left out are those of the lists
// of earlier chats (Histories.swift, Histories+Harnesses.swift), but a list stops at the newest fifty of one folder,
// and here every conversation of every folder is gone through at once. Everything is only read.

/// A conversation as a look at the records found it, before anything in it was read.
struct ChatRecord: Sendable, Equatable {
    var harness: String
    /// The harness's own name for it.
    var session: String
    /// What changes whenever the record does: its files' times and sizes, or its newest message and how many there are.
    var stamp: String
    var time: Date
    /// The project folder, as the app lists it. Nil where only the record itself says it (`ChatRecords.about`).
    var folder: String?
    /// What it is called, where the look tells already.
    var title: String?
    /// The file the record begins with. Nil for a row of a database.
    var file: URL?
    /// It is longer than what is read of it.
    var cut = false
    /// What the app's own record says of a conversation of the Chat view's, which the harness's own list may leave out.
    var view: ChatRecords.About?

    var key: String { harness + "/" + session }
}

private let ownHome = home

enum ChatRecords {
    /// Where every harness keeps its conversations. All of it is given, always: a check that left one out would read
    /// the person's own chats, so the test program has no standard places.
    struct Places: Sendable {
        var claude: URL
        var codex: URL
        var pi: URL
        /// Pi was told to keep all conversations in this one folder (`PiStore.single`).
        var piTogether = false
        var acp: AcpHistory.Places
        /// The home folder, from which Oh My Pi names its folders.
        var home: String

        #if !TESTING
        static var standard: Places {
            Places(claude: Sessions.root, codex: CodexStore.root, pi: PiStore.pi.single ?? PiStore.pi.root, piTogether: PiStore.pi.single != nil,
                   acp: AcpHistory.Places(), home: ownHome)
        }
        #endif
    }

    /// What a look found: the conversations, newest first, and the harnesses whose records are there but could not be
    /// read just now. Of those nothing is known to be gone.
    struct Survey: Sendable {
        var records: [ChatRecord] = []
        var unsure: Set<String> = []
        /// The projects' folders that can't be followed to where they are, as with a link to a disk that is away.
        var away: Set<String> = []

        /// Whether a conversation that isn't among the records may be there all the same.
        func untold(_ harness: String, _ folder: String) -> Bool { unsure.contains(harness) || away.contains(folder) && ChatRecords.named.contains(harness) }
    }
    /// The harnesses that name a record's place after the project's folder.
    static let named: Set<String> = ["claude", "pi", "omp"]
    /// What a record says of itself.
    struct About: Sendable, Equatable {
        var folder: String
        var title: String
    }

    /// The folders of the app's projects, each in every way a record may write it.
    struct Folders: Sendable {
        let paths: [String]
        /// The same for the same folders, now and the next time the app runs.
        let mark: String
        private let spelled: [String: String]
        init(_ paths: [String]) {
            self.paths = paths
            mark = String(paths.sorted().joined(separator: "\0").utf8.reduce(UInt64(0xCBF2_9CE4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }, radix: 36)
            var spelled: [String: String] = [:]
            for path in paths { for form in Histories.spellings(path) where spelled[form] == nil { spelled[form] = path } }
            self.spelled = spelled
        }
        /// The project folder a record means. Nil when it is none of the app's.
        func named(_ recorded: String) -> String? {
            spelled[recorded.count > 1 && recorded.hasSuffix("/") ? String(recorded.dropLast()) : recorded]
        }
    }

    /// Goes through every harness's records. `views` are the Chat view's conversations, which some harnesses' own lists
    /// leave out; `stop` is asked between two harnesses.
    static func survey(_ folders: Folders, views: [ViewChat], places: Places, stop: () -> Bool = { false }) -> Survey {
        var survey = Survey(away: Set(folders.paths.filter { !Histories.leads($0) })), seen = Set<String>()
        let listed = Set(folders.paths)
        let views = views.filter { listed.contains($0.folder) && Histories.readable.contains($0.harness) }
        let known = Dictionary(views.map { ($0.harness + "/" + $0.session, About(folder: $0.folder, title: Sessions.tidy($0.title) ?? "")) }) { first, _ in first }
        func add(_ record: ChatRecord) {
            guard seen.insert(record.key).inserted else { return }
            var record = record
            record.view = known[record.key]
            survey.records.append(record)
        }
        for harness in Histories.readable.sorted() where !stop() {
            guard let found = list(harness, folders, places) else { survey.unsure.insert(harness); continue }
            found.forEach(add)
        }
        for view in views where !seen.contains(view.harness + "/" + view.session) && !stop() {
            switch look(view.harness, view.session, folder: view.folder, places: places) {
            case .there(let record): add(record)
            case .unknown: survey.unsure.insert(view.harness)
            case .gone, .away: break
            }
        }
        survey.records.sort { $0.time > $1.time }
        return survey
    }

    // MARK: One harness

    /// A harness's conversations in the folders. Nil when its records are there and could not be read.
    private static func list(_ harness: String, _ folders: Folders, _ places: Places) -> [ChatRecord]? {
        switch harness {
        case "claude":
            return each(folders) { folder in
                Sessions.folders(for: folder, in: places.claude).map { ($0, { UUID(uuidString: String($0.dropLast(6))) != nil }) }
            } name: { $0 }.map { mark($0, harness) }
        case "qwen":
            return each(folders) { folder in
                named(Histories.spellings(folder).map(Sessions.folderName)).map {
                    (places.acp.qwen.appendingPathComponent("projects/\($0)/chats", isDirectory: true), { UUID(uuidString: String($0.dropLast(6))) != nil })
                }
            } name: { $0 }.map { mark($0, harness) }
        case "pi", "omp":
            let store: PiStore = harness == "pi" ? .pi : .omp, root = harness == "pi" ? places.pi : places.acp.omp
            if harness == "pi", places.piTogether {
                return each(Folders([""])) { _ in [(root, { _ in true })] } name: { session(ofPi: $0) }.map { records in
                    mark(records.map { var record = $0; record.folder = nil; return record }, harness)
                }
            }
            return each(folders) { folder in
                ([root] + kept(harness, in: folder, places)).flatMap { root in store.places(folder, in: root, home: places.home).map { ($0.url, $0.keeps) } }
            } name: { session(ofPi: $0) }.map { mark($0, harness) }
        case "copilot":
            guard let names = names(in: places.acp.copilot) else { return nil }
            return names.filter { UUID(uuidString: $0) != nil }.compactMap { name in
                // One that a background agent began on its own is marked so, and Copilot leaves it out of its list.
                guard !fm.fileExists(atPath: places.acp.copilot.appendingPathComponent(name + "/.detached").path),
                      fm.fileExists(atPath: places.acp.copilot.appendingPathComponent(name + "/workspace.yaml").path) else { return nil }
                return there(look(harness, name, folder: nil, places: places))
            }
        case "vibe":
            guard let names = names(in: places.acp.vibe.appendingPathComponent("unified", isDirectory: true)) else { return nil }
            return names.filter { UUID(uuidString: $0) != nil }.compactMap { name in
                guard fm.fileExists(atPath: places.acp.vibe.appendingPathComponent("unified/\(name)/meta.json").path) else { return nil }
                return there(look(harness, name, folder: nil, places: places))
            }
        default:
            guard let rows = rows(harness, places: places) else { return nil }
            return rows.compactMap { row in
                guard let folder = folders.named(row.folder) else { return nil }
                return row.record(harness, folder: folder, places: places)
            }
        }
    }

    /// Whether one conversation is there now, as `ViewChatPresence` says it, with its record.
    enum Look: Sendable, Equatable {
        case there(ChatRecord), gone
        /// Its place is there and can't be read just now.
        case unknown
        /// Its place isn't there, or can't be known: the harness's folder or the project's is away. Nothing is known to be gone.
        case away
    }
    static func look(_ harness: String, _ session: String, folder: String?, places: Places) -> Look {
        guard KeptChat.named(session) else { return .gone }
        func record(_ files: [URL], begins: URL) -> Look {
            let stamps = files.map(Histories.stamp)
            guard let own = Histories.stamp(begins), own.size > 0 else { return .gone }
            return .there(ChatRecord(harness: harness, session: session, stamp: stamps.map(written).joined(separator: " "),
                                     time: stamps.compactMap { $0?.time }.max() ?? own.time, folder: folder, file: begins,
                                     cut: stamps.contains { ($0?.size ?? 0) > ChatHistory.most }))
        }
        /// Not there, or its place cannot be looked into. `named`: that has its name from the project's folder.
        func missing(_ root: URL, own: [URL] = [], named: Bool = false) -> Look {
            if ([root] + own).contains(where: Histories.shut) { return .unknown }
            return readable(root) == true && (!named || folder.map(Histories.leads) ?? false) ? .gone : .away
        }
        switch harness {
        case "claude":
            guard let folder else { return .away }
            guard let file = LiveSession.transcript(LiveSession.Entry(id: session, folder: folder), in: places.claude) else {
                return missing(places.claude, own: Sessions.folders(for: folder, in: places.claude), named: true)
            }
            return record([file], begins: file)
        case "pi" where places.piTogether:
            guard let name = names(in: places.pi)?.first(where: { $0.hasSuffix("_" + session + ".jsonl") }) else { return missing(places.pi) }
            let file = places.pi.appendingPathComponent(name)
            return record([file], begins: file)
        case "pi", "omp":
            guard let folder else { return .away }
            let store: PiStore = harness == "pi" ? .pi : .omp, root = harness == "pi" ? places.pi : places.acp.omp
            guard let file = ([root] + kept(harness, in: folder, places)).lazy.compactMap({ store.file(of: session, folder: folder, in: $0, home: places.home) }).first else {
                return missing(root, own: store.places(folder, in: root, home: places.home).map(\.url), named: true)
            }
            return record([file], begins: file)
        case "qwen":
            let projects = places.acp.qwen.appendingPathComponent("projects", isDirectory: true)
            guard let all = names(in: projects) else { return .unknown }
            // Its own folder first. The Chat view's may be named after a folder that was moved since.
            let own = folder.map { named(Histories.spellings($0).map(Sessions.folderName)) } ?? []
            for name in own + all.sorted() {
                let file = projects.appendingPathComponent("\(name)/chats/\(session).jsonl")
                if fm.fileExists(atPath: file.path) { return record([file], begins: file) }
            }
            return missing(projects)
        case "copilot":
            let folder = places.acp.copilot.appendingPathComponent(session, isDirectory: true)
            let events = folder.appendingPathComponent("events.jsonl"), workspace = folder.appendingPathComponent("workspace.yaml")
            return fm.fileExists(atPath: events.path) ? record([events, workspace], begins: events) : missing(places.acp.copilot)
        case "vibe":
            let unified = places.acp.vibe.appendingPathComponent("unified", isDirectory: true)
            let folder = unified.appendingPathComponent(session, isDirectory: true), current = folder.appendingPathComponent("CURRENT")
            let journal = AcpHistory.vibeJournal(folder.appendingPathComponent("journal", isDirectory: true)).last
            let files = [current, folder.appendingPathComponent("meta.json"), folder.appendingPathComponent(VibeStore.listing)] + (journal.map { [$0] } ?? [])
            return fm.fileExists(atPath: current.path) ? record(files, begins: current) : missing(unified)
        case "codex":
            if let rows = rows(harness, only: session, places: places), let row = rows.first {
                return row.record(harness, folder: folder, places: places).map(Look.there) ?? .gone
            }
            guard let file = CodexStore.rollout(of: session, in: places.codex) else { return missing(places.codex.appendingPathComponent("sessions")) }
            return record([file], begins: file)
        default:
            guard let rows = rows(harness, only: session, places: places) else { return .unknown }
            guard let row = rows.first else {
                let database = harness == "opencode" ? places.acp.opencode : harness == "hermes" ? places.acp.hermes : places.acp.goose
                return fm.fileExists(atPath: database.path) ? .gone : .away
            }
            return row.record(harness, folder: folder, places: places).map(Look.there) ?? .gone
        }
    }

    /// The folder and the title of a record, as its harness's list says them. Nil for one the list leaves out: a chat
    /// that another program began, one without a prompt, one of a folder the app does not list.
    /// But one that began in the Chat view belongs here whatever its harness's list says of it.
    static func about(_ record: ChatRecord, _ folders: Folders) -> About? {
        guard var said = said(record, folders).map({ About(folder: $0.folder, title: $0.chat.title) }) else { return record.view }
        if said.title.isEmpty { said.title = record.view?.title ?? "" }
        return said
    }
    /// The same with all that a list says of it, as its harness's own list has it: for the list of all chats (`ChatRoll`). What a
    /// look at a database didn't ask, as it would have for every row, is asked here for the one.
    static func chat(_ record: ChatRecord, _ folders: Folders, places: Places) -> (folder: String, chat: Chat)? {
        guard var (folder, chat) = said(record, folders) ?? record.view.map({ ($0.folder, Chat(id: record.session, title: $0.title, time: record.time)) }) else { return nil }
        more(&chat, record, folder, places)
        if chat.title.isEmpty { chat.title = record.view.map(\.title).flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled chat" }
        (chat.harness, chat.inView, chat.said) = (record.harness, record.view != nil, nil)
        return (folder, chat)
    }
    /// The model, the branch and the size of a conversation whose harness keeps a database, and the first prompt of one that has no
    /// title, by the rules of those harnesses' lists.
    private static func more(_ chat: inout Chat, _ record: ChatRecord, _ folder: String, _ places: Places) {
        let session = record.session
        switch record.harness {
        case "codex":
            guard let facts = record.file.flatMap(CodexStore.facts(in:)) else { return }
            (chat.model, chat.tokens) = (facts.model, facts.tokens)
        case "opencode":
            guard let facts = ([places.acp.opencode] + kept(record.harness, in: folder, places)).lazy.compactMap({ OpenCodeStore.facts(of: session, at: $0) }).first else { return }
            (chat.model, chat.tokens) = (facts.model, facts.tokens)
        case "hermes":
            let found: (model: String, branch: String, first: String?)? = Usage.consult(places.acp.hermes) { database in
                let has = Histories.columns(of: "sessions", in: database)
                func column(_ name: String) -> String { has.contains(name) ? name : "NULL" }
                let own = Histories.rows(database, "SELECT \(column("model")), \(column("git_branch")) FROM sessions WHERE id = ?1", [session]) {
                    (Histories.word(Histories.text($0, 0), limit: 120), Sessions.tidy(Histories.text($0, 1)) ?? "")
                }?.first
                let asks = chat.title.isEmpty && Histories.columns(of: "messages", in: database).isSuperset(of: ["session_id", "role", "content"])
                let first = !asks ? nil : Histories.rows(database, "SELECT content FROM messages WHERE session_id = ?1 AND role = 'user' ORDER BY rowid LIMIT 1", [session]) { Histories.text($0, 0) }?.first
                return (own?.0 ?? "", own?.1 ?? "", first)
            }
            guard let found else { return }
            (chat.model, chat.branch) = (found.model, found.branch)
            if let text = found.first { chat.title = (text.hasPrefix("[") ? written(text) : nil) ?? Sessions.tidy(text) ?? "" }
        case "goose" where chat.title.isEmpty:
            let first: String? = Usage.consult(places.acp.goose) { database in
                guard Histories.columns(of: "messages", in: database).contains("content_json") else { return nil }
                return Histories.rows(database, "SELECT content_json FROM messages WHERE session_id = ?1 AND role = 'user' ORDER BY rowid LIMIT 1", [session]) { Histories.text($0, 0) }?.first
            }
            chat.title = first.flatMap(written) ?? "CLI Session"
        default: break
        }
    }
    /// The words of a prompt that is kept as JSON.
    private static func written(_ text: String) -> String? { (try? JSONSerialization.jsonObject(with: Data(text.utf8))).flatMap(Histories.text(of:)) }

    private static func said(_ record: ChatRecord, _ folders: Folders) -> (folder: String, chat: Chat)? {
        // A row of a database said it all already.
        if let folder = record.folder, let title = record.title { return (folder, Chat(id: record.session, title: title, time: record.time)) }
        func found(_ found: FoundChat?) -> (folder: String, chat: Chat)? {
            guard let found else { return nil }
            // A session of Mistral Vibe's can name two folders.
            let named = found.folder.split(separator: "\n").lazy.compactMap { folders.named(String($0)) }.first
            // One that lies under a folder but names another is in no list, and nothing would open it.
            guard let named, record.folder == nil || record.folder == named else { return nil }
            return (named, found.chat)
        }
        guard let file = record.file else { return nil }
        return switch record.harness {
        case "claude": Sessions.summary(file, id: record.session, time: record.time).flatMap { chat in record.folder.map { ($0, chat) } }
        case "pi": found(PiStore.pi.summary(file, time: record.time))
        case "omp": found(PiStore.omp.summary(file, time: record.time))
        case "qwen": found(QwenStore.summary(file, time: record.time))
        case "copilot": found(CopilotStore.summary(file.deletingLastPathComponent(), time: record.time))
        case "vibe": found(VibeStore.summary(file.deletingLastPathComponent().appendingPathComponent("meta.json"), time: record.time))
        default: nil
        }
    }

    /// The conversation itself, as the Chat view reads it, without writing its pictures anywhere.
    static func read(_ record: ChatRecord, folder: String, places: Places) -> ChatHistory? {
        switch record.harness {
        case "claude", "codex":
            return ChatHistory.read(harness: record.harness, folder: folder, session: record.session, claude: places.claude, codex: places.codex, pictures: nil)
        case "pi":
            return record.file.flatMap { ChatHistory.lines(of: $0) }.map { ChatHistory.of(PiHistory.events($0.lines, folder: folder).events, harness: "pi", folder: folder) }
        default:
            // `ChatHistory.read` looks for these in the home folder, whatever it is given.
            return AcpHistory.read(harness: record.harness, session: record.session, folder: folder, places: places.acp)
        }
    }

    /// Where the chats that are kept to the project have their conversations, of a harness that then keeps them apart.
    private static func kept(_ harness: String, in folder: String? = nil, _ places: Places) -> [URL] {
        folder.map { Fence.chats(harness, in: $0, root: places.acp.fence) } ?? Fence.chats(harness, root: places.acp.fence)
    }

    // MARK: Files

    /// The files of every folder, each as a record. Nil when a place is there and cannot be read.
    private static func each(_ folders: Folders, _ at: (String) -> [(URL, (String) -> Bool)], name: (String) -> String?) -> [ChatRecord]? {
        var records: [ChatRecord] = []
        for folder in folders.paths {
            for (place, keep) in at(folder) {
                guard readable(place) != false else { return nil }
                for entry in Histories.entries(in: place, { $0.hasSuffix(".jsonl") && keep($0) }) {
                    guard let session = name(entry.url.deletingPathExtension().lastPathComponent), KeptChat.named(session) else { continue }
                    records.append(ChatRecord(harness: "", session: session, stamp: written((entry.time, entry.size)), time: entry.time, folder: folder,
                                              file: entry.url, cut: entry.size > ChatHistory.most))
                }
            }
        }
        return records
    }
    private static func mark(_ records: [ChatRecord], _ harness: String) -> [ChatRecord] {
        records.map { var record = $0; record.harness = harness; return record }
    }
    private static func there(_ look: Look) -> ChatRecord? { if case .there(let record) = look { record } else { nil } }
    /// Pi names a conversation's file by its time and its id.
    private static func session(ofPi name: String) -> String? {
        name.lastIndex(of: "_").map { String(name[name.index(after: $0)...]) }.flatMap { UUID(uuidString: $0) == nil ? nil : $0 }
    }
    private static func named(_ names: [String]) -> [String] { names.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    private static func written(_ stamp: (time: Date, size: Int)?) -> String {
        stamp.map { "\(Int64(($0.time.timeIntervalSince1970 * 1_000_000).rounded())).\($0.size)" } ?? "-"
    }
    /// Whether a folder can be looked into. Nil when there is none, as where a project's path makes a longer name than macOS
    /// takes: one such project must not keep a harness's other chats out of the search.
    private static func readable(_ folder: URL) -> Bool? {
        access(folder.path, F_OK) != 0 && [ENOENT, ENAMETOOLONG].contains(errno) ? nil : access(folder.path, R_OK | X_OK) == 0
    }
    /// The names in a folder: none when it is not there, nil when it cannot be read.
    private static func names(in folder: URL) -> [String]? {
        guard readable(folder) != nil else { return [] }
        return try? fm.contentsOfDirectory(atPath: folder.path)
    }

    // MARK: Databases

    /// A conversation as a harness's database lists it.
    private struct Row {
        var session: String
        var folder: String
        var title: String?
        var moment: Double
        var count: Int64
        var rollout: String?

        func record(_ harness: String, folder: String?, places: Places) -> ChatRecord? {
            var record = ChatRecord(harness: harness, session: session, stamp: "\(Int64((moment * 1000).rounded())).\(count)",
                                    time: Date(timeIntervalSince1970: moment), folder: folder, title: title ?? "", cut: count > AcpHistory.rows)
            guard harness == "codex" else { return record }
            // Codex keeps the list in its database and the conversation in a file: without the file there is none.
            guard let file = rollout.flatMap({ CodexStore.rollout($0, in: places.codex) }), let stamp = Histories.stamp(file), stamp.size > 0 else { return nil }
            record.file = file
            record.stamp = written(stamp)
            record.cut = stamp.size > ChatHistory.most
            return record
        }
    }

    /// The conversations of a harness that keeps a database: all that its own list shows, or `only` one, whatever began
    /// it. Nil when the database is there and could not be read.
    private static func rows(_ harness: String, only: String? = nil, places: Places) -> [Row]? {
        let database: URL?, read: (OpaquePointer) -> [Row]?
        var more: [URL] = []
        switch harness {
        case "codex": (database, read) = (CodexStore.database(in: places.codex), { codex($0, only) })
        case "opencode": (database, read, more) = (places.acp.opencode, { opencode($0, only) }, kept(harness, places))
        case "hermes": (database, read) = (places.acp.hermes, { hermes($0, only) })
        case "goose": (database, read) = (places.acp.goose, { goose($0, only) })
        default: return []
        }
        var found: [Row] = []
        for place in ([database].compactMap { $0 } + more) where fm.fileExists(atPath: place.path) {
            guard let rows = Usage.consult(place, read) else { return nil }
            found += rows
        }
        return found
    }

    // The words of the four queries are those of the lists (`CodexStore.list`, `OpenCodeStore.list`, `HermesStore.list`,
    // `GooseStore.list`), for every folder at once and without a limit. A check holds the two against each other.

    private static func codex(_ database: OpaquePointer, _ only: String?) -> [Row]? {
        let has = Histories.columns(of: "threads", in: database)
        guard has.isSuperset(of: ["id", "cwd", "updated_at", "rollout_path"]) else { return nil }
        func column(_ name: String) -> String { has.contains(name) ? name : "NULL" }
        var wanted = only == nil ? ["1"] : ["id = ?1"]
        if only == nil {
            if has.contains("archived") { wanted.append("archived = 0") }
            if has.contains("source") { wanted.append("source = 'cli'") }
            if has.contains("attached_thread_parent_id") { wanted.append("attached_thread_parent_id IS NULL") }
        }
        let query = """
            SELECT id, cwd, \(column("name")), \(column("title")), \(column("preview")), \(column("first_user_message")),
                   \(column("updated_at_ms")), updated_at, rollout_path FROM threads WHERE \(wanted.joined(separator: " AND "))
            """
        return Histories.rows(database, query, only.map { [$0] } ?? []) { row in
            guard let id = Histories.text(row, 0), UUID(uuidString: id) != nil, let folder = Histories.text(row, 1) else { return nil }
            let title = (2 ... 5).lazy.compactMap { Sessions.tidy(Histories.text(row, $0)) }.first
            let moment = Histories.number(row, 6).map { Double($0) / 1000 } ?? Histories.number(row, 7).map(Double.init) ?? 0
            guard only != nil || title != nil && moment > 0 else { return nil }
            return Row(session: id, folder: folder, title: title, moment: moment, count: 0, rollout: Histories.text(row, 8))
        }
    }

    private static func opencode(_ database: OpaquePointer, _ only: String?) -> [Row]? {
        OpenCodeStore.gathered(in: database, id: \Row.session) { table, has -> [Row]? in
            var wanted = only == nil ? ["1"] : ["id = ?1"]
            if only == nil {
                if has.contains("parent_id") { wanted.append("parent_id IS NULL") }
                if has.contains("time_archived") { wanted.append("time_archived IS NULL") }
            }
            let message = table == "session" ? "message" : "session_message"
            let messages = Histories.columns(of: message, in: database).contains("session_id")
            let count = messages ? "(SELECT COUNT(*) FROM \(message) WHERE \(message).session_id = \(table).id)" : "0"
            return Histories.rows(database, "SELECT id, directory, title, time_updated, \(count) FROM \(table) WHERE \(wanted.joined(separator: " AND "))",
                                  only.map { [$0] } ?? []) { row -> Row? in
                guard let id = Histories.text(row, 0), OpenCodeStore.names(id), let folder = Histories.text(row, 1),
                      let moment = Histories.number(row, 3), moment > 0 else { return nil }
                return Row(session: id, folder: folder, title: Sessions.tidy(Histories.text(row, 2)) ?? "Untitled chat", moment: Double(moment) / 1000,
                           count: Histories.number(row, 4) ?? 0)
            }
        }
    }

    private static func hermes(_ database: OpaquePointer, _ only: String?) -> [Row]? {
        let has = Histories.columns(of: "sessions", in: database)
        guard has.isSuperset(of: ["id", "cwd", "started_at"]) else { return nil }
        func column(_ name: String) -> String { has.contains(name) ? "part." + name : "NULL" }
        var wanted = only == nil ? ["1"] : ["id = ?1"]
        if only == nil {
            if has.contains("source") {
                let surfaces = "'cli', 'tui', 'acp'"
                wanted.append(has.contains("created_source")
                    ? "(source IN (\(surfaces)) OR (source = 'local' AND created_source IN (\(surfaces))))" : "source IN (\(surfaces))")
            }
            if has.contains("parent_session_id") { wanted.append("parent_session_id IS NULL") }
            for flag in ["archived", "hidden"] where has.contains(flag) { wanted.append("\(flag) = 0") }
        }
        let lineage = has.isSuperset(of: ["parent_session_id", "end_reason"]) ? """
            UNION SELECT lineage.root, child.id FROM lineage
            JOIN sessions parent ON parent.id = lineage.id JOIN sessions child ON child.parent_session_id = parent.id
            WHERE parent.end_reason = 'compression'
            """ : ""
        let query = """
            WITH RECURSIVE lineage(root, id) AS (SELECT id, id FROM sessions WHERE \(wanted.joined(separator: " AND ")) \(lineage))
            SELECT root.id, root.cwd, \(has.contains("title") ? "root.title" : "NULL"),
                   MAX(COALESCE(\(column("last_activity_at")), \(column("ended_at")), part.started_at)), SUM(\(column("message_count")))
            FROM lineage JOIN sessions root ON root.id = lineage.root JOIN sessions part ON part.id = lineage.id GROUP BY root.id
            """
        return Histories.rows(database, query, only.map { [$0] } ?? []) { row in
            guard let id = Histories.text(row, 0), HermesStore.names(id), let moment = Histories.real(row, 3), moment > 0 else { return nil }
            let said = Histories.real(row, 4)
            if only == nil, let said, said <= 0 { return nil }
            return Row(session: id, folder: Histories.text(row, 1) ?? "", title: Sessions.tidy(Histories.text(row, 2)), moment: moment,
                       count: Int64(max(0, min(said ?? 0, 1e9))))
        }
    }

    private static func goose(_ database: OpaquePointer, _ only: String?) -> [Row]? {
        let has = Histories.columns(of: "sessions", in: database), said = Histories.columns(of: "messages", in: database)
        guard has.isSuperset(of: ["id", "working_dir", "updated_at"]), said.isSuperset(of: ["session_id", "role"]) else { return nil }
        func column(_ name: String) -> String { has.contains(name) ? "s." + name : "NULL" }
        var wanted = only == nil ? ["EXISTS (SELECT 1 FROM messages m WHERE m.session_id = s.id)"] : ["s.id = ?1"]
        if only == nil {
            if has.contains("session_type") { wanted.append("s.session_type IN ('user', 'acp')") }
            if has.contains("archived_at") { wanted.append("s.archived_at IS NULL") }
        }
        let latest = said.contains("created_timestamp") ? "(SELECT MAX(m.created_timestamp) FROM messages m WHERE m.session_id = s.id)" : "NULL"
        let query = """
            SELECT s.id, s.working_dir, \(column("name")), \(column("user_set_name")), s.updated_at, \(latest),
                   (SELECT COUNT(*) FROM messages m WHERE m.session_id = s.id) FROM sessions s WHERE \(wanted.joined(separator: " AND "))
            """
        return Histories.rows(database, query, only.map { [$0] } ?? []) { row in
            guard let id = Histories.text(row, 0), GooseStore.names(id) else { return nil }
            var moment = Histories.real(row, 5).map { $0 > 1e10 ? $0 / 1000 : $0 }
            if moment == nil { moment = Histories.moment(Histories.text(row, 4))?.timeIntervalSince1970 ?? Histories.real(row, 4) }
            guard let moment, moment > 0 else { return nil }
            // Until it has a name of its own Goose calls each one "CLI Session": its first prompt names it then.
            let name = Sessions.tidy(Histories.text(row, 2)), chosen = Histories.number(row, 3) == 1
            return Row(session: id, folder: Histories.text(row, 1) ?? "", title: chosen || name != "CLI Session" ? name : nil, moment: moment,
                       count: Histories.number(row, 6) ?? 0)
        }
    }
}
