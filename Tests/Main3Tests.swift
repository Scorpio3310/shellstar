// The main checks, part 3: Tests/SwiftTests.swift calls them. In files of their own, so that they are compiled side by side.
import SwiftUI
import AppKit
import Synchronization
import Network
import SQLite3
import IOKit.pwr_mgt

extension Tests {
    // MARK: The conversations Codex and OpenCode keep

    /// A database as another program would leave it. The connection stays open for as long as the
    /// caller keeps it, as that program's would while it runs.
    static func database(_ url: URL, wal: Bool = false, _ statements: [String]) -> OpaquePointer? {
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else { fatalError("FAILED: A database for the checks opens") }
        for statement in (wal ? ["PRAGMA journal_mode=WAL", "PRAGMA wal_autocheckpoint=0"] : []) + statements {
            guard sqlite3_exec(handle, statement, nil, nil, nil) == SQLITE_OK else {
                fatalError("FAILED: \(statement.prefix(80)): \(String(cString: sqlite3_errmsg(handle)))")
            }
        }
        return handle
    }

    static func histories(_ temp: URL, catalog result: Catalog) async throws {
        let root = temp.appendingPathComponent("histories")
        let shop = root.appendingPathComponent("Projects/shop"), notes = root.appendingPathComponent("Projects/notes")
        for folder in [shop, notes] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        guard let real = realpath(shop.path, nil).map({ pointer -> String in defer { free(pointer) }; return String(cString: pointer) }) else {
            fatalError("FAILED: The checks' folder has a real path")
        }
        check(Histories.spellings(shop.path).first == shop.path && Histories.spellings(shop.path).contains(real)
              && Histories.spellings("/nowhere/\u{10D}aj").map { Array($0.unicodeScalars).count } == [12, 13] && Histories.marks(3) == "?1, ?2, ?3",
              "A folder is looked for as it was opened, as the system resolves it, and with its accents composed either way")

        // MARK: Codex

        let codex = root.appendingPathComponent("codex-home"), day = codex.appendingPathComponent("sessions/2026/12/13")
        try fm.createDirectory(at: day, withIntermediateDirectories: true)
        let named = "01a27362-2101-7e63-8f91-e4d91ada16ce", plain = "01a27361-1902-70e1-bcf4-377ac3e8b553"
        let helper = "01a2735e-d4a6-76b3-b987-8b131ea4b2d7", outside = "01a27356-baf4-7b53-93e7-7730e58b69e4"
        let batch = "01a27354-3960-7680-9eab-15bb88378fd1", shelved = "01a27355-660d-78c2-991f-15d9f4b16728"
        let elsewhere = "01a27300-0000-7000-8000-000000000001"
        func rollout(_ id: String, _ lines: [String]) throws -> String {
            let file = day.appendingPathComponent("rollout-2026-12-13T23-09-00-\(id).jsonl")
            try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
            return file.path
        }
        let count = #"{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":4200,"output_tokens":264,"total_tokens":4464},"last_token_usage":{"input_tokens":1444,"cached_input_tokens":544,"output_tokens":44,"total_tokens":1488},"model_context_window":31129}}}"#
        let namedFile = try rollout(named, [
            #"{"timestamp":"2026-12-14T07:09:00.566Z","ordinal":0,"type":"session_meta","payload":{"id":"\#(named)","cwd":"\#(shop.path)","source":"cli"}}"#,
            #"{"type":"turn_context","payload":{"cwd":"\#(shop.path)","model":"old-model","effort":"low"}}"#,
            #"{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":900}}}}"#,
            #"{"type":"turn_context","payload":{"cwd":"\#(shop.path)","model":"demo-model","effort":"high"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"say \"type\":\"token_count\" please"}]}}"#,
            count,
            // Neither of these is Codex's own count: one is not an event, the other is a record of another kind inside one.
            #"{"type":"token_count","payload":{"info":{"last_token_usage":{"total_tokens":7}}}}"#,
            #"{"type":"event_msg","payload":{"type":"task_complete","note":{"type":"token_count"}}}"#,
        ])
        let plainFile = try rollout(plain, [#"{"type":"turn_context","payload":{"model":"other-model"}}"#])
        let helperFile = try rollout(helper, [#"{"type":"turn_context","payload":{"model":"demo-model"}}"#, count])
        let strayFile = root.appendingPathComponent("rollout-2026-12-13T23-09-00-\(outside).jsonl")
        try (count + "\n").write(to: strayFile, atomically: true, encoding: .utf8)
        check(CodexStore.facts(in: URL(fileURLWithPath: namedFile)) == ChatFacts(model: "demo-model", effort: "high", tokens: 1488)
              && CodexStore.facts(in: URL(fileURLWithPath: plainFile)) == ChatFacts(model: "other-model")
              && CodexStore.facts(in: root.appendingPathComponent("gone.jsonl")) == nil,
              "A conversation's file says the model and effort of its newest turn, and what the conversation took of the context window with its newest reply")
        check(CodexStore.id(of: URL(fileURLWithPath: namedFile)) == named && CodexStore.id(of: URL(fileURLWithPath: "/x/rollout-\(named)x.jsonl")) == nil
              && CodexStore.id(of: URL(fileURLWithPath: "/x/\(named).jsonl")) == nil
              && CodexStore.rollout(namedFile, in: codex)?.path == namedFile && CodexStore.rollout(strayFile.path, in: codex) == nil
              && CodexStore.rollout(codex.path + "/sessions/../../x.jsonl", in: codex) == nil && CodexStore.rollout("sessions/x.jsonl", in: codex) == nil
              && CodexStore.rollout(codex.path + "/sessions/a/b.txt", in: codex) == nil,
              "A file is a conversation's when it lies in Codex's own folder and ends with the conversation's id")

        let layout = """
            CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
              source TEXT NOT NULL, cwd TEXT NOT NULL, title TEXT NOT NULL, tokens_used INTEGER NOT NULL DEFAULT 0, archived INTEGER NOT NULL DEFAULT 0,
              git_branch TEXT, first_user_message TEXT NOT NULL DEFAULT '', model TEXT, updated_at_ms INTEGER, preview TEXT NOT NULL DEFAULT '',
              name TEXT, attached_thread_parent_id TEXT)
            """
        func thread(_ id: String, _ file: String, made: Int, changed: Int, source: String = "cli", folder: URL = shop, title: String,
                    name: String? = nil, model: String? = "demo-model", branch: String? = nil, archived: Int = 0, parent: String? = nil) -> String {
            func quoted(_ text: String?) -> String { text.map { "'" + $0.replacingOccurrences(of: "'", with: "''") + "'" } ?? "NULL" }
            return """
                INSERT INTO threads (id, rollout_path, created_at, updated_at, source, cwd, title, tokens_used, archived, git_branch, first_user_message,
                  model, updated_at_ms, preview, name, attached_thread_parent_id)
                VALUES (\(quoted(id)), \(quoted(file)), \(made), \(changed / 1000), \(quoted(source)), \(quoted(folder.path)), \(quoted(title)), 4464, \(archived),
                  \(quoted(branch)), \(quoted(title)), \(quoted(model)), \(changed), \(quoted(title)), \(quoted(name)), \(quoted(parent)))
                """
        }
        // An older list beside the one in use, and names that only look like one.
        sqlite3_close(database(codex.appendingPathComponent("state_4.sqlite"),
                               [layout, thread(elsewhere, namedFile, made: 1, changed: 1_797_000_000_000, title: "From the older list")]))
        for name in ["state_x.sqlite", "state_12.txt", "state_.sqlite", "thread_history_1.sqlite"] {
            try "".write(to: codex.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        // Codex leaves what it wrote in the write-ahead log, so the list is read through that log.
        let writer = database(codex.appendingPathComponent("state_5.sqlite"), wal: true, [
            layout,
            thread(named, namedFile, made: 1_797_232_140, changed: 1_797_232_165_599, title: "SLOWTURN say hi from the TUI", name: "Greet from fake title", branch: "main"),
            thread(plain, plainFile, made: 1_797_232_072, changed: 1_797_232_073_046, title: "Say   hello\nfrom the TUI", model: nil),
            thread(outside, strayFile.path, made: 1_797_232_090, changed: 1_797_232_100_000, title: "It's kept elsewhere", name: "", model: "two words"),
            thread(helper, helperFile, made: 1_797_232_150, changed: 1_797_232_170_000, title: "A helper's own thread", parent: named),
            thread(batch, namedFile, made: 1_797_231_229, changed: 1_797_232_180_000, source: "exec", title: "Say hello"),
            thread(shelved, namedFile, made: 1_797_231_306, changed: 1_797_232_190_000, title: "Put away", archived: 1),
            thread(elsewhere, namedFile, made: 1_797_231_300, changed: 1_797_232_200_000, folder: notes, title: "In another folder"),
            thread("not-an-id", namedFile, made: 1_797_231_300, changed: 1_797_232_210_000, title: "No id of Codex's"),
        ])
        check(CodexStore.database(in: codex)?.lastPathComponent == "state_5.sqlite" && CodexStore.database(in: root) == nil
              && fm.fileExists(atPath: codex.path + "/state_5.sqlite-wal") && fm.fileExists(atPath: codex.path + "/state_5.sqlite-shm"),
              "Codex's list is the state file with the highest number")
        let found = CodexStore.list(for: shop.path, in: codex)
        check(found.map(\.id) == [named, outside, plain] && found.map(\.title) == ["Greet from fake title", "It's kept elsewhere", "Say hello from the TUI"],
              "Codex's chats in a folder, newest first, under the name Codex gave each or else its first prompt. Not the archived ones, a helper's, `codex exec` runs or another folder's")
        check(found.map(\.model) == ["demo-model", "", "other-model"] && found.map(\.branch) == ["main", "", ""] && found.map(\.tokens) == [1488, 0, 0]
              && found[0].time == Date(timeIntervalSince1970: 1_797_232_165.599),
              "Each with its model, branch and time, and with the size its own file says. A file outside Codex's folder is not read")
        check(CodexStore.list(for: notes.path, in: codex).map(\.title) == ["In another folder"] && CodexStore.list(for: root.path, in: codex).isEmpty
              && CodexStore.list(for: shop.path, in: root).isEmpty, "Another folder has its own, and a folder Codex never ran in has none")
        check(CodexStore.facts(of: named, in: codex) == ChatFacts(model: "demo-model", effort: "high", tokens: 1488)
              && CodexStore.facts(of: outside, in: codex) == nil && CodexStore.facts(of: "x' OR '1'='1", in: codex) == nil
              && CodexStore.facts(of: "01a27300-0000-7000-8000-00000000ffff", in: codex) == nil,
              "One conversation's figures are found by its id, and by nothing that is not one")

        // The process that writes a conversation holds its file open.
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/bin/sh")
        holder.arguments = ["-c", "exec /bin/sleep 60 3>>\"$0\"", namedFile]
        holder.standardInput = FileHandle.nullDevice
        holder.standardOutput = FileHandle.nullDevice
        holder.standardError = FileHandle.nullDevice
        try holder.run()
        defer { if holder.isRunning { holder.terminate() } }
        let name = URL(fileURLWithPath: namedFile).lastPathComponent
        check(await until { ProcessTree.files(of: holder.processIdentifier).contains { $0.hasSuffix("/" + name) } }
              && ProcessTree.files(of: 0).isEmpty && ProcessTree.files(of: 1).isEmpty && ProcessTree.files(of: 99_999_999).isEmpty,
              "The system says which files a process of one's own has open, by name")
        guard let leader = ProcessTree.entry(holder.processIdentifier) else { fatalError("FAILED: The process that holds the file runs") }
        check(CodexStore.session(of: leader, in: codex) == named && CodexStore.session(of: leader, in: root) == nil,
              "So the conversation of a running Codex is the one whose file its process holds open")
        check(CodexStore.session(of: leader, in: codex, files: { _ in ["/etc/hosts", strayFile.path, helperFile, namedFile, plainFile, namedFile] }) == named
              && CodexStore.session(of: leader, in: codex, files: { _ in [plainFile, "/dev/null"] }) == plain
              && CodexStore.session(of: leader, in: codex, files: { _ in [] }) == nil
              && CodexStore.session(of: leader, in: codex, files: { _ in [helperFile, try! rollout(batch, ["{}"])] }) == nil,
              "With several files open it is the newest that someone began in the terminal, and with none of those it is not known")
        holder.terminate()
        holder.waitUntilExit()
        check(CodexStore.session(of: leader, in: codex, files: { _ in [namedFile] }) == nil, "A process that has gone has no conversation")
        // Codex has gone. What it left beside its list is read through all the same.
        sqlite3_close(writer)
        check(CodexStore.list(for: shop.path, in: codex).map(\.id) == [named, outside, plain], "Once Codex has closed its list it reads the same")
        // A list that was tidied up has no log beside it, and is read as it stands.
        var tidy: OpaquePointer?
        guard sqlite3_open(codex.path + "/state_5.sqlite", &tidy) == SQLITE_OK,
              sqlite3_exec(tidy, "PRAGMA wal_checkpoint(TRUNCATE)", nil, nil, nil) == SQLITE_OK else { fatalError("FAILED: The list is tidied up") }
        sqlite3_close(tidy)
        for suffix in ["-wal", "-shm"] { try? fm.removeItem(atPath: codex.path + "/state_5.sqlite" + suffix) }
        check(CodexStore.list(for: shop.path, in: codex).map(\.id) == [named, outside, plain] && CodexStore.facts(of: named, in: codex)?.tokens == 1488
              && !fm.fileExists(atPath: codex.path + "/state_5.sqlite-wal") && !fm.fileExists(atPath: codex.path + "/state_5.sqlite-shm"),
              "A list without a log beside it is read as it stands, and nothing is made beside it")

        // An earlier layout has fewer columns, and a later one may lack the ones this needs.
        let early = root.appendingPathComponent("codex-early"), odd = root.appendingPathComponent("codex-odd")
        for folder in [early, odd] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        sqlite3_close(database(early.appendingPathComponent("state_2.sqlite"), [
            "CREATE TABLE threads (id TEXT PRIMARY KEY, cwd TEXT, updated_at INTEGER, title TEXT)",
            "INSERT INTO threads VALUES ('\(named)', '\(shop.path)', 1797232165, 'An early chat'), ('\(plain)', '\(shop.path)', 0, 'Without a time'), ('\(batch)', '\(shop.path)', 5, '')",
        ]))
        sqlite3_close(database(odd.appendingPathComponent("state_9.sqlite"), ["CREATE TABLE threads (id TEXT PRIMARY KEY, folder TEXT, updated_at INTEGER)",
                                                                              "CREATE TABLE other (id TEXT)"]))
        try "not a database".write(to: odd.appendingPathComponent("state_10.sqlite"), atomically: true, encoding: .utf8)
        let earlier = CodexStore.list(for: shop.path, in: early)
        check(earlier == [Chat(id: named, title: "An early chat", time: Date(timeIntervalSince1970: 1_797_232_165))]
              && CodexStore.list(for: shop.path, in: odd).isEmpty && CodexStore.facts(of: named, in: early) == nil && CodexStore.session(of: leader, in: odd) == nil,
              "A list with fewer columns shows less, and one that cannot be read, or is kept another way, shows nothing")

        // MARK: OpenCode

        let data = root.appendingPathComponent("data/opencode")
        try fm.createDirectory(at: data, withIntermediateDirectories: true)
        let spoken = "ses_d8ca1c199ffem3B4urW3MF7Vn9", child = "ses_d8ca14d09ffeJHlRrKa0Tf3j1x", fresh = "ses_d8ca0710bffejH1pzpShBV58A1"
        let put = "ses_d8ca1a0cdffe2pc3eEG92MUUOE", other = "ses_d8ca4463cffedp0R53MYgTvLNT"
        func reply(_ total: Int, done: Bool = true) -> String {
            let tokens = done ? #"{"total":\#(total),"input":\#(total - 603),"output":37,"reasoning":15,"cache":{"write":15,"read":536}}"#
                              : #"{"input":0,"output":0,"reasoning":0,"cache":{"write":0,"read":0}}"#
            return #"{"role":"assistant","agent":"build","tokens":\#(tokens),"modelID":"demo-model","providerID":"omlx"\#(done ? #","finish":"stop""# : "")}"#
        }
        let asked = #"{"role":"user","agent":"build","model":{"providerID":"omlx","modelID":"demo-model"}}"#
        let book = data.appendingPathComponent("opencode.db")
        let keeper = database(book, wal: true, [
            """
            CREATE TABLE session (id text PRIMARY KEY, project_id text NOT NULL, parent_id text, directory text NOT NULL, title text NOT NULL,
              tokens_input integer DEFAULT 0 NOT NULL, model text, time_created integer NOT NULL, time_updated integer NOT NULL, time_archived integer)
            """,
            "CREATE TABLE message (id text PRIMARY KEY, session_id text NOT NULL, time_created integer NOT NULL, time_updated integer NOT NULL, data text NOT NULL)",
            "CREATE TABLE credential (id text PRIMARY KEY, value text NOT NULL)",
            """
            INSERT INTO session VALUES
              ('\(spoken)', 'global', NULL, '\(shop.path)', 'Greeting  smoke test', 469243800, '{"id":"demo-model","providerID":"omlx","variant":"default"}', 1797231885926, 1797231895477, NULL),
              ('\(child)', 'global', '\(spoken)', '\(shop.path)', 'A helper''s session', 0, NULL, 1797231890000, 1797231899999, NULL),
              ('\(fresh)', 'global', NULL, '\(shop.path)', 'New session - 2026-12-14T07:05:07.562Z', 0, NULL, 1797231800000, 1797231800500, NULL),
              ('\(put)', 'global', NULL, '\(shop.path)', 'Put away', 0, NULL, 1797231700000, 1797231899000, 1797231899500),
              ('\(other)', 'global', NULL, '\(notes.path)', 'In another folder', 0, 'not a record', 1797231720899, 1797231721438, NULL),
              ('ses bad id', 'global', NULL, '\(shop.path)', 'No id of OpenCode''s', 0, NULL, 1797231600000, 1797231898000, NULL)
            """,
            """
            INSERT INTO message VALUES
              ('msg_1', '\(spoken)', 1, 1, '\(asked)'), ('msg_2', '\(spoken)', 2, 2, '\(reply(1056))'), ('msg_3', '\(spoken)', 3, 3, '\(asked)'),
              ('msg_4', '\(spoken)', 4, 4, '\(reply(1136))'), ('msg_5', '\(spoken)', 5, 5, '\(asked)'), ('msg_6', '\(spoken)', 6, 6, '\(reply(0, done: false))'),
              ('msg_7', '\(spoken)', 7, 7, 'not a record'), ('msg_8', '\(other)', 8, 8, '\(reply(4000))')
            """,
        ])
        let kept = OpenCodeStore.list(for: shop.path, at: book)
        check(kept.map(\.id) == [spoken, fresh] && kept.map(\.title) == ["Greeting smoke test", "New session - 2026-12-14T07:05:07.562Z"]
              && kept.map(\.model) == ["demo-model", ""] && kept.map(\.tokens) == [1136, 0] && kept[0].time == Date(timeIntervalSince1970: 1_797_231_895.477)
              && kept[0].branch.isEmpty,
              "OpenCode's chats in a folder, newest first, with the model and the size of the newest reply that was finished. Not the archived ones, a helper's or another folder's")
        check(OpenCodeStore.list(for: notes.path, at: book).map(\.tokens) == [4000] && OpenCodeStore.list(for: root.path, at: book).isEmpty
              && OpenCodeStore.facts(of: spoken, at: book) == ChatFacts(model: "demo-model", tokens: 1136) && OpenCodeStore.facts(of: fresh, at: book) == nil
              && OpenCodeStore.facts(of: "ses_x' OR '1'='1", at: book) == nil,
              "One conversation's figures are found by its id: what its newest reply read and wrote, not what the session has used in all")
        let began: Int64 = 1_797_231_890_000_000
        check(OpenCodeStore.session(in: shop.path, since: began, at: book) == spoken
              && OpenCodeStore.session(in: shop.path, since: began + 7_477_000, at: book) == spoken
              && OpenCodeStore.session(in: shop.path, since: began + 7_500_000, at: book) == nil
              && OpenCodeStore.session(in: notes.path, since: began, at: book) == nil && OpenCodeStore.session(in: shop.path, since: 0, at: book) == nil
              && OpenCodeStore.session(in: shop.path, since: 1_797_231_000_000_000, at: book) == spoken,
              "The conversation of a running OpenCode is the one that changed last in its folder since the chat began. A helper's does not count, nor one put away")
        sqlite3_close(keeper)
        let bare = root.appendingPathComponent("bare.db"), junk = root.appendingPathComponent("junk.db")
        sqlite3_close(database(bare, ["CREATE TABLE session (id text PRIMARY KEY, title text)", "CREATE TABLE message (id text, session_id text)"]))
        try "not a database".write(to: junk, atomically: true, encoding: .utf8)
        check(OpenCodeStore.list(for: shop.path, at: book).map(\.id) == [spoken, fresh]
              && [bare, junk, root.appendingPathComponent("gone.db")].allSatisfy {
                  OpenCodeStore.list(for: shop.path, at: $0).isEmpty && OpenCodeStore.facts(of: spoken, at: $0) == nil
                      && OpenCodeStore.session(in: shop.path, since: began, at: $0) == nil
              } && !fm.fileExists(atPath: root.path + "/gone.db"),
              "A store that is missing, cannot be read or is kept another way shows nothing, and nothing is made in its place")

        // MARK: In the window

        // A third folder, whose project uses Hermes Agent, and Hermes's own record of a chat there.
        let blog = root.appendingPathComponent("Projects/blog"), told = "20261216_101500_a1b2c3"
        try fm.createDirectory(at: blog, withIntermediateDirectories: true)
        let hermesBook = root.appendingPathComponent("hermes.db")
        sqlite3_close(database(hermesBook, [
            "CREATE TABLE sessions (id TEXT PRIMARY KEY, source TEXT, cwd TEXT, started_at REAL, title TEXT, message_count INTEGER)",
            "INSERT INTO sessions VALUES ('\(told)', 'cli', '\(blog.path)', 1797232300, 'Hello, and does the search work?', 4)",
        ]))
        let store = Store(root.appendingPathComponent("settings"))
        let script = root.appendingPathComponent("stub.command")
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        for (index, folder) in [blog, notes, shop].enumerated() {
            try #"echo "RAN:$2:$5:$6"; IFS= read -r line; exit 0"#.write(to: folder.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
            try store.record(folder.path, time: 99 + index, limit: 10)
            try store.assign(folder.path, model: large)
        }
        try store.assign(shop.path, harness: "codex")
        try store.assign(notes.path, harness: "opencode")
        try store.assign(blog.path, harness: "hermes")
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        let asks = Shared<[String]>([]), places = Shared<[String?]>([])
        var services = inert
        services.history = { tool, path in
            asks.update { $0.append(tool + ":" + URL(fileURLWithPath: path).lastPathComponent) }
            switch tool {
            case "codex": return CodexStore.list(for: path, in: codex)
            case "opencode": return OpenCodeStore.list(for: path, at: book)
            case "hermes": return HermesStore.list(for: path, at: hermesBook)
            default: return []
            }
        }
        services.identify = { _, tool, folder in
            places.update { $0.append(folder.map { URL(fileURLWithPath: $0).lastPathComponent }) }
            return tool == "codex" ? plain : folder == nil ? nil : spoken
        }
        services.figures = { tool, id in tool == "codex" ? CodexStore.facts(of: id, in: codex) : OpenCodeStore.facts(of: id, at: book) }
        let shared = services
        func opened() -> PickerState {
            let made = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") },
                                   chats: { path in asks.update { $0.append("claude:" + URL(fileURLWithPath: path).lastPathComponent) }; return [] },
                                   fetch: { _, _ in result }, services: shared, setup: setup)
            made.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
            made.catalog = result
            made.reload()
            made.restoreChats()
            return made
        }
        let window = opened()
        check(await until { window.chatsRestored } && window.selected?.path == shop.path && window.tool == "codex", "A project that uses Codex")
        let listed = await until { window.chats.map(\.key) == ["codex/" + named, "codex/" + outside, "codex/" + plain, "opencode/" + spoken, "opencode/" + fresh] }
        check(listed && Set(asks.get()) == Set(Histories.readable.map { $0 + ":shop" }) && window.enabled(.resume),
              "Its recent chats are those of every harness whose records are read: Codex's from Codex's list, and OpenCode's from OpenCode's, newest first")
        window.perform(.resume)
        check(window.screen == .chats && window.chatOptions.count == 5 && window.highlightedChat == "codex/" + named, "Resume lists them in the window")
        window.chatSearch = "opencode"
        check(window.chatOptions.map(\.id) == [spoken, fresh], "The list's search finds a harness's chats by its name")
        window.chatSearch = ""
        window.resume(window.chats[0])
        await window.settled()
        guard let first = window.terminals.chats.first else { fatalError("FAILED: A Codex chat opens") }
        let handed = await until { screen(first).contains("RAN:resume:codex:" + named) }
        check(handed && first.session == named && first.mode == .resume && window.screen == .projects,
              "A click goes on with that very conversation, which Codex is asked for by its id")
        window.show(first)
        await window.observe()
        check(window.chatFacts[first.id] == ChatFacts(model: "other-model") && places.get().last == "shop"
              && window.status(of: first).first?.text == "other-model",
              "The line under a running Codex chat follows the conversation its process writes, which may be another by now")
        for _ in 0 ..< 5 { await window.remember() }
        await window.settled()
        // Its name is kept with it, as it was given to the chat when it was chosen from the list.
        check(first.session == plain && store.openChats().map { KeptChat(folder: $0.folder, harness: $0.harness, model: $0.model, session: $0.session) }
              == [KeptChat(folder: shop.path, harness: "codex", model: large, session: plain)],
              "and that is the conversation the next start would go on with")
        window.select(Project(path: notes.path))
        check(await until { window.chats.map(\.id) == [elsewhere, other] } && window.tool == "opencode" && asks.get().contains("opencode:notes")
              && window.enabled(.resume) && window.harness.resumes.isEmpty,
              "A project that uses OpenCode lists its chats, so Resume is there though OpenCode has no list to open")
        window.resume(window.chats[1])
        await window.settled()
        guard let second = window.terminals.chats.last, second !== first else { fatalError("FAILED: An OpenCode chat opens") }
        let spokenTo = await until { screen(second).contains("RAN:resume:opencode:" + other) }
        check(spokenTo && second.session == other, "and a click opens that conversation by OpenCode's own id")
        window.show(second)
        await window.observe()
        check(window.chatFacts[second.id] == ChatFacts(model: "demo-model", tokens: 1136) && places.get().last == "notes",
              "The line under the only OpenCode chat in a folder shows the conversation that changes there")
        window.launch("new")
        await window.settled()
        guard let third = window.terminals.chats.last, third !== second else { fatalError("FAILED: A second OpenCode chat opens") }
        _ = await until { screen(third).contains("RAN:new:opencode:") }
        window.show(third)
        await window.observe()
        check(window.chatFacts[third.id] == nil && places.get().last == .some(nil),
              "With two OpenCode chats in one folder nobody can say which conversation is whose, and the line shows only what oMLX measures")
        window.launch("resume", chat: named)
        await window.settled()
        check(window.notice.hasPrefix("OpenCode cannot resume a chat") && window.terminals.chats.count == 3, "An id that is not one of OpenCode's starts nothing")
        window.freeze()
        await window.settled()
        window.terminals.endAll()
        _ = await until { !window.terminals.busy }
        check(store.openChats().map(\.session) == [plain, other, nil] && store.openChats().map(\.harness) == ["codex", "opencode", "opencode"],
              "What was open is kept with the conversation each chat was last known to be")

        // The next start.
        try store.keep(chats: [KeptChat(folder: shop.path, harness: "codex", model: large, session: named),
                               KeptChat(folder: notes.path, harness: "opencode", model: large, session: other)])
        let later = opened()
        let titled = await until { later.terminals.chats.map(\.title) == ["Greet from fake title", "In another folder"] }
        check(titled && later.terminals.chats.allSatisfy { $0.dormant && later.resumes($0) },
              "At the next start each is listed under the title its own harness keeps for it")
        guard let again = later.terminals.chats.first else { fatalError("FAILED: A kept Codex chat is listed") }
        later.resume(in: again)
        await later.settled()
        let went = await until { screen(again).contains("RAN:resume:codex:" + named) }
        check(went && !again.dormant && again.session == named, "and Continue goes on with that very conversation")

        // A chat of another harness than the project's goes on in the harness it ran in, and the project keeps its own.
        let listedThere = await until { later.chats.contains { $0.id == spoken } }
        guard listedThere, let theirs = later.chats.first(where: { $0.id == spoken }) else {
            fatalError("FAILED: OpenCode's chats are listed in a project that uses Codex")
        }
        later.resume(theirs)
        await later.settled()
        guard let crossed = later.terminals.chats.last, crossed !== again else { fatalError("FAILED: An OpenCode chat opens in a project that uses Codex") }
        check(await until { screen(crossed).contains("RAN:resume:opencode:" + spoken) } && crossed.tool == "opencode" && crossed.session == spoken
              && later.tool == "codex" && crossed.subtitle == "Greeting smoke test",
              "An OpenCode chat in a project that uses Codex goes on in OpenCode, by its id, and its row is called what OpenCode calls it")
        // Codex's own Continue takes the folder's newest, so Continue asks it for that.
        check(later.lastChat == nil && later.newestOwnChat?.id == named, "Continue in a project that uses Codex is Codex's own")
        // Hermes Agent's own Continue takes the repository's newest, which may be another folder's. So Continue opens the
        // folder's newest by its id, read from the folder as Continue is pressed: before the list is read too.
        check(Harness.named("hermes").continuesByID && Harness.named("copilot").continuesByID && Harness.named("goose").continuesByID
              && !Harness.named("claude").continuesByID && Harness.named("claude").continuesItself && !Harness.named("hermes").continuesItself
              && !Harness.named("openclaw").continuesByID && !Harness.named("openclaw").continuesItself,
              "Hermes Agent, Copilot CLI and Goose go on with the folder's newest chat by its id. Claude Code with its own Continue")
        let looked = asks.get().filter { $0 == "hermes:blog" }.count
        later.select(Project(path: blog.path))
        check(later.tool == "hermes" && later.lastChat == nil && later.enabled(.continueChat),
              "While the list of a project that uses Hermes Agent is read, Continue is there")
        let open = later.terminals.chats.count
        later.perform(.continueChat)
        check(await until { later.terminals.chats.count == open + 1 }, "A Hermes chat opens")
        guard let continued = later.terminals.chats.last, continued !== crossed else { fatalError("FAILED: A Hermes chat opens") }
        check(await until { screen(continued).contains("RAN:resume:hermes:" + told) } && continued.mode == .resume
              && !screen(continued).contains("RAN:continue") && continued.subtitle == "Hello, and does the search work?"
              && asks.get().filter { $0 == "hermes:blog" }.count > looked,
              "Continue reads the folder's newest Hermes chat then, and asks Hermes for it by its own id, never with Hermes's own --continue")
        check(await until { later.lastChat?.id == told } && later.enabled(.continueChat), "Once the list is read, Continue names that chat")
        later.terminals.endAll()
        _ = await until { !later.terminals.busy }

        // An ended Hermes or Copilot chat whose conversation is not known: Resume goes on with the folder's newest of its
        // harness by its id, and with none it starts nothing. Neither harness's own --continue runs.
        try store.keep(chats: [KeptChat(folder: blog.path, harness: "hermes", model: large), KeptChat(folder: blog.path, harness: "copilot", model: large)])
        let last = opened()
        check(await until { last.chatsRestored && last.terminals.chats.count == 2 }, "The kept chats are listed")
        let hermesRow = last.terminals.chats[0], copilotRow = last.terminals.chats[1]
        check(!last.resumes(hermesRow) && last.goesOn(hermesRow) && !last.resumes(copilotRow) && last.goesOn(copilotRow),
              "Without a known conversation, Resume is still offered under them")
        last.resume(in: hermesRow)
        check(await until { screen(hermesRow).contains("RAN:resume:hermes:" + told) } && !screen(hermesRow).contains("RAN:continue")
              && hermesRow.mode == .resume && hermesRow.session == told,
              "Resume under the ended Hermes chat goes on with the folder's newest Hermes chat by its id")
        last.resume(in: copilotRow)
        check(await until { last.notice == "There is no earlier Copilot CLI chat in this folder to continue." }
              && copilotRow.dormant && !screen(copilotRow).contains("RAN:"),
              "Under the ended Copilot chat, with no Copilot chat in the folder, nothing starts and the window says why")
        last.terminals.endAll()
        _ = await until { !last.terminals.busy }
        try store.keep(chats: [])

        // A list read again for another folder stops between two harnesses: what is left of the one before is not read.
        let gate = DispatchSemaphore(value: 0), slow = Shared<[String]>([]), once = Shared(true)
        var held = inert
        held.history = { tool, path in
            let place = URL(fileURLWithPath: path).lastPathComponent
            slow.update { $0.append(tool + ":" + place) }
            // The first of them waits until the checks let it go.
            if tool == "codex" && place == "shop" && once.get() { once.set(false); gate.wait() }
            return []
        }
        let blocked = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in [] },
                                  fetch: { _, _ in result }, services: held, setup: setup)
        blocked.catalog = result
        blocked.reload()
        blocked.select(Project(path: shop.path))
        check(await until { slow.get().contains("codex:shop") }, "The list's readers start")
        blocked.select(Project(path: notes.path))
        gate.signal()
        let all = Set(Histories.readable.subtracting(["claude"]).map { $0 + ":notes" })
        let done = await until { all.isSubset(of: Set(slow.get())) }
        try? await Task.sleep(for: .milliseconds(200))
        check(done && !slow.get().contains { $0.hasSuffix(":shop") && $0 != "codex:shop" },
              "The readers that had not begun for the folder before do not run, and every one runs for the folder chosen since")
    }

    // MARK: The other harnesses' records

    /// The records of the harnesses other than Claude Code, Codex and OpenCode, all made up here: each reader finds a
    /// folder's chats, calls them what the harness calls them, and passes over what the harness's own list leaves out.
    static func otherHistories(_ temp: URL) throws {
        let root = temp.appendingPathComponent("other-histories")
        let shop = root.appendingPathComponent("Projects/shop"), notes = root.appendingPathComponent("Projects/notes")
        for folder in [shop, notes] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        func write(_ url: URL, _ lines: [String], time: TimeInterval) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: url.path)
        }
        // One record a line, as the harnesses write them: no blanks between a key and its value.
        func json(_ object: [String: Any]) -> String {
            guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
                fatalError("FAILED: A made-up record is written")
            }
            return String(decoding: data, as: UTF8.self)
        }
        let first = "019b2c4e-7a10-7c3e-9a41-5d2f0c8e6b11", second = "019b2a1d-3f22-7b90-8c13-2e7d9a4f0c22"
        let third = "019b2a00-0000-7000-8000-000000000003", fourth = "019b2a00-0000-7000-8000-000000000004"
        let fifth = "019b2a00-0000-7000-8000-000000000005", sixth = "019b2a00-0000-7000-8000-000000000006"

        // MARK: Pi and Oh My Pi

        check(PiStore.pi.folderName("/Users/someone/Sites/x") == "--Users-someone-Sites-x--"
              && PiStore.omp.folderName("/Users/someone/Sites/x", home: "/Users/someone") == "-Sites-x"
              && PiStore.omp.folderName("/Users/someone", home: "/Users/someone") == "-"
              && PiStore.omp.folderName("/opt/x:y", home: "/Users/someone") == "--opt-x-y--"
              && PiStore.omp.folderName("/Users/someoneelse/x", home: "/Users/someone") == "--Users-someoneelse-x--",
              "Pi names a folder's own folder after its whole path, and Oh My Pi after its place in the home folder")
        func header(_ id: String, _ folder: URL, _ extra: [String: Any] = [:]) -> String {
            json(["type": "session", "version": 3, "id": id, "timestamp": "2026-12-16T10:00:00.000Z", "cwd": folder.path].merging(extra) { $1 })
        }
        func said(_ role: String, _ text: String, model: String? = nil, usage: [String: Any]? = nil) -> String {
            var message: [String: Any] = ["role": role, "content": [["type": "text", "text": text]]]
            if let model { message["model"] = model }
            if let usage { message["usage"] = usage }
            return json(["type": "message", "id": "m", "message": message])
        }
        let pi = root.appendingPathComponent("pi/sessions"), piShop = pi.appendingPathComponent(PiStore.pi.folderName(shop.path))
        try write(piShop.appendingPathComponent("2026-12-16T10-00-00-000Z_\(first).jsonl"), [
            header(first, shop),
            said("user", "Can someone look at the   search page?"),
            said("assistant", "Yes.", model: "demo-model", usage: ["input": 1000, "output": 200, "cacheRead": 300, "cacheWrite": 0]),
            json(["type": "session_info", "name": "Plan the hotel search page"]),
        ], time: 1_797_400_000)
        try write(piShop.appendingPathComponent("2026-12-15T10-00-00-000Z_\(second).jsonl"), [
            header(second, shop),
            json(["type": "session_info", "name": "An old name"]),
            said("user", "Rename the booking fields"),
            // An empty name takes the name away again.
            json(["type": "session_info", "name": ""]),
        ], time: 1_797_300_000)
        try write(piShop.appendingPathComponent("2026-12-14T10-00-00-000Z_\(third).jsonl"), [header(third, shop)], time: 1_797_350_000)
        try write(piShop.appendingPathComponent("2026-12-14T11-00-00-000Z_\(fourth).jsonl"), [header(fourth, notes), said("user", "Elsewhere")],
                  time: 1_797_360_000)
        try write(piShop.appendingPathComponent("2026-12-14T12-00-00-000Z_\(first)/\(fifth).jsonl"), [header(fifth, shop), said("user", "A helper")],
                  time: 1_797_370_000)
        try write(piShop.appendingPathComponent("not-an-id.jsonl"), [header("not-an-id", shop), said("user", "No id")], time: 1_797_380_000)
        let pis = PiStore.pi.list(for: shop.path, in: pi)
        check(pis.map(\.id) == [first, second] && pis.map(\.title) == ["Plan the hotel search page", "Rename the booking fields"]
              && pis[0].model == "demo-model" && pis[0].tokens == 1500 && pis[0].time == Date(timeIntervalSince1970: 1_797_400_000)
              && pis[1].model.isEmpty && pis[1].tokens == 0,
              "Pi's chats in a folder, newest first, under the name each was given or else its first prompt, with the newest reply's model and size")
        check(PiStore.pi.list(for: notes.path, in: pi).isEmpty && PiStore.pi.list(for: shop.path, in: root).isEmpty
              && PiStore.pi.list(for: shop.path, in: pi).map(\.id) == [first, second],
              "Not an empty one, a helper's, one begun in another folder or one without an id. A folder Pi never ran in has none, and a second look reads the same")

        // A long conversation: its name is looked for in the last 4 MiB of its file, then in the first 2 MiB, never in all
        // of it, as a file without one would be searched whole for every list.
        let big = root.appendingPathComponent("Projects/big")
        try fm.createDirectory(at: big, withIntermediateDirectories: true)
        let piBig = pi.appendingPathComponent(PiStore.pi.folderName(big.path))
        let pad = json(["type": "custom", "pad": String(repeating: "x", count: 1 << 20)])
        func padding(_ megabytes: Int) -> [String] { Array(repeating: pad, count: megabytes) }
        let late = "019b2a00-0000-7000-8000-000000000011", early = "019b2a00-0000-7000-8000-000000000012"
        let middle = "019b2a00-0000-7000-8000-000000000013"
        try write(piBig.appendingPathComponent("2026-12-16T10-00-00-000Z_\(late).jsonl"),
                  [header(late, big), said("user", "First words")] + padding(7) + [json(["type": "session_info", "name": "Named at the end"])],
                  time: 1_797_400_000)
        try write(piBig.appendingPathComponent("2026-12-16T09-00-00-000Z_\(early).jsonl"),
                  [header(early, big), said("user", "First words"), json(["type": "session_info", "name": "Named at the start"])] + padding(7),
                  time: 1_797_390_000)
        try write(piBig.appendingPathComponent("2026-12-16T08-00-00-000Z_\(middle).jsonl"),
                  [header(middle, big), said("user", "Only its first words")] + padding(3)
                  + [json(["type": "session_info", "name": "Named in the middle"])] + padding(5), time: 1_797_380_000)
        check(PiStore.pi.list(for: big.path, in: pi).map(\.title) == ["Named at the end", "Named at the start", "Only its first words"],
              "In a long Pi conversation the name is found near its end or its start. One only in the middle is not looked for")
        check(Histories.before(10 ..< 20, within: 0 ..< 5) == 0 ..< 5 && Histories.before(3 ..< 20, within: 0 ..< 5) == 0 ..< 3
              && Histories.before(0 ..< 20, within: 0 ..< 5).isEmpty,
              "The start is read only as far as the end part has not read it already")

        // Where Pi and Oh My Pi keep them.
        let user = "/Users/someone"
        check(PiStore.pi.root(environment: [:], home: user).path == user + "/.pi/agent/sessions"
              && PiStore.omp.root(environment: [:], home: user).path == user + "/.omp/agent/sessions"
              && PiStore.pi.root(environment: ["PI_CODING_AGENT_DIR": "/elsewhere/agent"], home: user).path == "/elsewhere/agent/sessions"
              && PiStore.pi.root(environment: ["PI_CODING_AGENT_DIR": ""], home: user).path == user + "/.pi/agent/sessions",
              "Pi's sessions are in ~/.pi/agent, or in the folder PI_CODING_AGENT_DIR names")
        check(PiStore.omp.root(environment: ["PI_CONFIG_DIR": ".omp-work"], home: user).path == user + "/.omp-work/agent/sessions"
              && PiStore.pi.root(environment: ["PI_CONFIG_DIR": ".omp-work"], home: user).path == user + "/.pi/agent/sessions"
              && PiStore.omp.root(environment: ["PI_CODING_AGENT_DIR": "/elsewhere/agent", "PI_CONFIG_DIR": ".omp-work"], home: user).path
                  == "/elsewhere/agent/sessions",
              "Oh My Pi's are in ~/.omp/agent, in the folder of the home folder PI_CONFIG_DIR names, or where PI_CODING_AGENT_DIR says, as Oh My Pi reads both. Pi reads only its own")

        let omp = root.appendingPathComponent("omp/sessions"), ompShop = omp.appendingPathComponent(PiStore.omp.folderName(shop.path, home: root.path))
        try write(ompShop.appendingPathComponent("2026-12-16T09-00-00-000Z_\(first).jsonl"), [
            json(["type": "title", "v": 1, "title": "Draft the release notes", "pad": String(repeating: " ", count: 40)]),
            header(first, shop, ["title": "An older title"]), said("user", "Write the notes"),
        ], time: 1_797_390_000)
        try write(ompShop.appendingPathComponent("2026-12-16T08-00-00-000Z_\(second).jsonl"), [
            header(second, shop, ["origin": "chrome"]), said("user", "From the browser"),
        ], time: 1_797_395_000)
        try write(ompShop.appendingPathComponent("2026-12-16T07-00-00-000Z_\(third).jsonl"), [header(third, shop), said("user", "A plain prompt")],
                  time: 1_797_380_000)
        let omps = PiStore.omp.list(for: shop.path, in: omp, home: root.path)
        check(ompShop.lastPathComponent == "-Projects-shop" && omps.map(\.id) == [first, third] && omps.map(\.title) == ["Draft the release notes", "A plain prompt"],
              "Oh My Pi's, under the title at the head of each file. Not one that another program began")

        // MARK: Qwen Code

        let qwen = root.appendingPathComponent("qwen"), chats = qwen.appendingPathComponent("projects/\(Sessions.folderName(shop.path))/chats")
        func record(_ type: String, _ fields: [String: Any], folder: URL = shop) -> String {
            json(["type": type, "cwd": folder.path, "timestamp": "2026-12-16T10:00:00.000Z", "uuid": "u"].merging(fields) { $1 })
        }
        func prompt(_ text: String, folder: URL = shop) -> String {
            record("user", ["message": ["role": "user", "parts": [["text": text]]]], folder: folder)
        }
        try write(chats.appendingPathComponent(first + ".jsonl"), [
            prompt("Speed up the image pipeline"),
            record("assistant", ["model": "demo-model", "message": ["role": "model", "parts": [["text": "Sure."]]]]),
        ], time: 1_797_400_000)
        try write(chats.appendingPathComponent(second + ".jsonl"), [
            prompt("Make the checks quicker"),
            record("system", ["subtype": "custom_title", "systemPayload": ["customTitle": "An old title"]]),
            record("system", ["subtype": "custom_title", "systemPayload": ["customTitle": "Quicker checks"]]),
        ], time: 1_797_390_000)
        try write(chats.appendingPathComponent(third + ".jsonl"), [
            record("system", ["subtype": "session_source", "systemPayload": ["sourceType": "agent-host"]]), prompt("From a host"),
        ], time: 1_797_395_000)
        try write(chats.appendingPathComponent(fourth + ".jsonl"), [prompt("A plain prompt")], time: 1_797_380_000)
        try write(chats.appendingPathComponent(fourth + ".title.json"), [json(["version": 1, "displayName": "Named beside it"])], time: 1_797_380_000)
        try write(chats.appendingPathComponent(first + "-agent-tester.jsonl"), [prompt("A helper")], time: 1_797_410_000)
        try write(chats.appendingPathComponent("archive/" + fifth + ".jsonl"), [prompt("Put away")], time: 1_797_410_000)
        try write(chats.appendingPathComponent(sixth + ".jsonl"), [prompt("Elsewhere", folder: notes)], time: 1_797_410_000)
        let qwenBig = qwen.appendingPathComponent("projects/\(Sessions.folderName(big.path))/chats")
        func titled(_ title: String) -> String {
            record("system", ["subtype": "custom_title", "systemPayload": ["customTitle": title]], folder: big)
        }
        try write(qwenBig.appendingPathComponent(late + ".jsonl"), [prompt("First words", folder: big)] + padding(7) + [titled("Titled at the end")],
                  time: 1_797_400_000)
        try write(qwenBig.appendingPathComponent(early + ".jsonl"), [prompt("First words", folder: big), titled("Titled at the start")] + padding(7),
                  time: 1_797_390_000)
        try write(qwenBig.appendingPathComponent(middle + ".jsonl"),
                  [prompt("Only its first words", folder: big)] + padding(3) + [titled("Titled in the middle")] + padding(5), time: 1_797_380_000)
        check(QwenStore.list(for: big.path, in: qwen).map(\.title) == ["Titled at the end", "Titled at the start", "Only its first words"],
              "In a long Qwen Code conversation the title is found near its end or its start, and not looked for in all of it")
        let qwens = QwenStore.list(for: shop.path, in: qwen)
        check(qwens.map(\.id) == [first, second, fourth] && qwens.map(\.title) == ["Speed up the image pipeline", "Quicker checks", "Named beside it"]
              && qwens[0].model == "demo-model" && QwenStore.list(for: notes.path, in: qwen).isEmpty,
              "Qwen Code's chats in a folder, under the newest title each was given. Not an agent host's, a helper's, a put-away one or another folder's")

        // MARK: Copilot CLI

        let copilot = root.appendingPathComponent("copilot/session-state")
        func workspace(_ id: String, _ lines: [String], events: [String], time: TimeInterval, detached: Bool = false) throws {
            let folder = copilot.appendingPathComponent(id)
            try write(folder.appendingPathComponent("workspace.yaml"), lines, time: time)
            if !events.isEmpty { try write(folder.appendingPathComponent("events.jsonl"), events, time: time) }
            if detached { try write(folder.appendingPathComponent(".detached"), [""], time: time) }
        }
        let start = json(["type": "session.start", "data": ["sessionId": "s", "context": ["cwd": shop.path]]])
        func asked(_ text: String) -> String { json(["type": "user.message", "data": ["content": text]]) }
        try workspace(first, ["id: \(first)", "cwd: \(shop.path)", "branch: main", "name: \"Fix the login redirect loop\"", "user_named: true",
                              "created_at: 2026-12-16T10:00:00.000Z"], events: [start, asked("Please fix it")], time: 1_797_400_000)
        try workspace(second, ["id: \(second)", "cwd: '\(shop.path)'", "summary_count: 0"],
                      events: [start, asked("Why does someone's cart empty?<reminder>Be brief</reminder>")], time: 1_797_390_000)
        try workspace(third, ["id: \(third)", "cwd: \(shop.path)", "name: Detached"], events: [start, asked("A background job")],
                      time: 1_797_395_000, detached: true)
        try workspace(fourth, ["id: \(fourth)", "cwd: \(notes.path)", "name: Elsewhere"], events: [], time: 1_797_396_000)
        try workspace(fifth, ["id: \(fifth)", "cwd: \(shop.path)"], events: [start], time: 1_797_397_000)
        try workspace(sixth, ["id: \(sixth)", "name: |", "  Two lines", "  of a name"], events: [start, asked("Something")], time: 1_797_380_000)
        try workspace("not-an-id", ["cwd: \(shop.path)", "name: No id"], events: [start], time: 1_797_398_000)
        let copilots = CopilotStore.list(for: shop.path, in: copilot)
        check(copilots.map(\.id) == [first, second, sixth] && copilots.map(\.title) == ["Fix the login redirect loop", "Why does someone's cart empty?", "Two lines of a name"]
              && copilots[0].branch == "main" && CopilotStore.list(for: notes.path, in: copilot).map(\.id) == [fourth],
              "Copilot CLI's chats in a folder, under their name or else the first prompt without what Copilot added to it. Not a background agent's or an empty one")
        check(CopilotStore.yaml("a: 'It''s'\nb: \"say \\\"hi\\\"\"\nc: ~\n  d: nested\n# e: a note\nf: null\ng: plain text\n")
              == ["a": "It's", "b": "say \"hi\"", "g": "plain text"], "Copilot's workspace file is read as the plain map it is")

        // MARK: Mistral Vibe

        let vibe = root.appendingPathComponent("vibe/logs/session")
        func meta(_ id: String, _ fields: [String: Any], current: Bool = true, time: TimeInterval = 1_797_000_000) throws {
            let folder = vibe.appendingPathComponent("unified/" + id)
            try write(folder.appendingPathComponent("meta.json"), [json(["session_id": id].merging(fields) { $1 })], time: time)
            if current { try write(folder.appendingPathComponent("CURRENT"), ["journal/0001"], time: time) }
        }
        try meta(first, ["title": "Hello, and does the search work?", "start_time": "2026-12-16T10:00:00.123456+00:00",
                         "end_time": "2026-12-16T10:30:00.123456+00:00", "environment": ["working_directory": shop.path], "origin_directory": shop.path])
        // Moved to another folder since it began: Vibe offers it in both.
        try meta(second, ["title": NSNull(), "first_prompt_preview": "Draft the release notes", "end_time": "2026-12-15T09:00:00+00:00",
                          "environment": ["working_directory": notes.path], "origin_directory": shop.path])
        try meta(third, ["title": "Put away", "archived_at": "2026-12-16T11:00:00+00:00", "environment": ["working_directory": shop.path]])
        try meta(fourth, ["title": "Never saved", "environment": ["working_directory": shop.path]], current: false)
        try meta("child-0123456789abcdef01234567", ["title": "A helper", "environment": ["working_directory": shop.path]])
        try meta(fifth, ["title": "Without a time", "environment": ["working_directory": shop.path]], time: 1_797_000_000)
        let vibes = VibeStore.list(for: shop.path, in: vibe)
        check(vibes.map(\.id) == [first, second, fifth] && vibes.map(\.title) == ["Hello, and does the search work?", "Draft the release notes", "Without a time"]
              && abs(vibes[0].time.timeIntervalSince1970 - 1_797_417_000.123) < 0.01 && vibes[1].time == Date(timeIntervalSince1970: 1_797_325_200)
              && vibes[2].time == Date(timeIntervalSince1970: 1_797_000_000) && VibeStore.list(for: notes.path, in: vibe).map(\.id) == [second],
              "Mistral Vibe's chats in a folder, by the time each was last at work. Not a put-away one, one never saved or a helper's")

        // MARK: Hermes Agent

        let hermes = root.appendingPathComponent("hermes/state.db")
        try fm.createDirectory(at: hermes.deletingLastPathComponent(), withIntermediateDirectories: true)
        sqlite3_close(database(hermes, [
            """
            CREATE TABLE sessions (id TEXT PRIMARY KEY, source TEXT NOT NULL, model TEXT, parent_session_id TEXT, started_at REAL NOT NULL,
              ended_at REAL, end_reason TEXT, message_count INTEGER DEFAULT 0, cwd TEXT, git_branch TEXT, title TEXT, last_activity_at REAL,
              archived INTEGER DEFAULT 0, hidden INTEGER DEFAULT 0)
            """,
            "CREATE TABLE messages (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL, role TEXT NOT NULL, content TEXT, timestamp REAL NOT NULL)",
            """
            INSERT INTO sessions VALUES
              ('20261216_101500_a1b2c3', 'cli', 'demo-model', NULL, 1797400000, 1797401000, 'compression', 12, '\(shop.path)', 'main',
               'Hello, and does the search work?', 1797401000, 0, 0),
              ('20261216_111500_d4e5f6', 'cli', 'demo-model', '20261216_101500_a1b2c3', 1797401000, NULL, NULL, 4, '\(shop.path)', 'main', NULL, 1797405000, 0, 0),
              ('20261214_183000_abcdef', 'tui', NULL, NULL, 1797300000, 1797301000, 'user_exit', 2, '\(shop.path)', NULL, NULL, NULL, 0, 0),
              ('20261214_190000_aaaaaa', 'telegram', NULL, NULL, 1797302000, NULL, NULL, 2, '\(shop.path)', NULL, 'From a chat app', 1797302000, 0, 0),
              ('20261214_191000_bbbbbb', 'cli', NULL, NULL, 1797303000, NULL, NULL, 2, '\(shop.path)', NULL, 'Put away', 1797303000, 1, 0),
              ('20261214_192000_cccccc', 'cli', NULL, NULL, 1797304000, NULL, NULL, 0, '\(shop.path)', NULL, 'Nothing said', 1797304000, 0, 0),
              ('20261214_193000_dddddd', 'cli', NULL, NULL, 1797305000, NULL, NULL, 2, '\(notes.path)', NULL, 'In another folder', 1797305000, 0, 0),
              ('20261214_194000_eeeeee', 'cli', NULL, '20261214_183000_abcdef', 1797306000, NULL, NULL, 2, '\(shop.path)', NULL, 'A branch', 1797306000, 0, 0),
              ('cron_0123456789ab_20261214_195000', 'cli', NULL, NULL, 1797307000, NULL, NULL, 2, '\(shop.path)', NULL, 'Not a terminal one', 1797307000, 0, 0)
            """,
            """
            INSERT INTO messages (session_id, role, content, timestamp) VALUES
              ('20261214_183000_abcdef', 'user', 'Draft   the release notes', 1797300001), ('20261214_183000_abcdef', 'assistant', 'Done.', 1797300002)
            """,
        ]))
        let told = HermesStore.list(for: shop.path, at: hermes)
        check(told.map(\.id) == ["20261216_101500_a1b2c3", "20261214_183000_abcdef"] && told.map(\.title) == ["Hello, and does the search work?", "Draft the release notes"]
              && told[0].time == Date(timeIntervalSince1970: 1_797_405_000) && told[0].model == "demo-model" && told[0].branch == "main"
              && told[1].time == Date(timeIntervalSince1970: 1_797_301_000) && HermesStore.list(for: notes.path, at: hermes).map(\.title) == ["In another folder"],
              "Hermes Agent's chats begun in a terminal in a folder. One that went on after it was compacted is listed once, with the time of its newest part")
        check(HermesStore.list(for: shop.path, at: root.appendingPathComponent("gone.db")).isEmpty && !fm.fileExists(atPath: root.path + "/gone.db"),
              "Not a chat app's, a put-away one, an empty one, a branch or a scheduled job's. Without the database there are none, and none is made")
        // What a compacted conversation's subagent, branch, reset and tool wrote is not its own: not its time, and not a
        // reason to list one in which nothing was said.
        let forked = root.appendingPathComponent("hermes/forked.db")
        func session(_ digit: Int) -> String { "20261216_10150\(digit)_a1b2c3" }
        sqlite3_close(database(forked, [
            """
            CREATE TABLE sessions (id TEXT PRIMARY KEY, source TEXT NOT NULL, parent_session_id TEXT, started_at REAL NOT NULL, end_reason TEXT,
              message_count INTEGER DEFAULT 0, cwd TEXT, title TEXT, last_activity_at REAL, model_config TEXT)
            """,
            """
            INSERT INTO sessions VALUES
              ('\(session(1))', 'cli', NULL, 1797400000, 'compression', 12, '\(shop.path)', 'Compacted', 1797401000, NULL),
              ('\(session(2))', 'cli', '\(session(1))', 1797401000, NULL, 4, '\(shop.path)', NULL, 1797402000, '{"model":"demo-model"}'),
              ('\(session(3))', 'subagent', '\(session(1))', 1797401000, NULL, 4, '\(shop.path)', NULL, 1797403000, '{"_delegate_from":"\(session(1))"}'),
              ('\(session(4))', 'cli', '\(session(1))', 1797401000, NULL, 4, '\(shop.path)', NULL, 1797404000, '{"_branched_from":"\(session(1))"}'),
              ('\(session(5))', 'cli', '\(session(1))', 1797401000, NULL, 4, '\(shop.path)', NULL, 1797405000, '{"_reset_from":"\(session(1))"}'),
              ('\(session(6))', 'tool', '\(session(1))', 1797401000, NULL, 4, '\(shop.path)', NULL, 1797406000, 'not json'),
              ('\(session(7))', 'cli', NULL, 1797400000, 'compression', 0, '\(shop.path)', 'Nothing said', 1797400000, NULL),
              ('\(session(8))', 'cli', '\(session(7))', 1797401000, NULL, 4, '\(shop.path)', NULL, 1797407000, '{"_branched_from":"\(session(7))"}')
            """,
        ]))
        let whole = HermesStore.list(for: shop.path, at: forked)
        check(whole.map(\.title) == ["Compacted"] && whole.first?.time == Date(timeIntervalSince1970: 1_797_402_000),
              "A compacted Hermes chat's time is its own newest part's, not a subagent's, a branch's, a reset's or a tool's: \(whole.map { "\($0.title) \($0.time.timeIntervalSince1970)" })")
        // The list reads the database of the home the browser's skill goes to: HERMES_HOME, else ~/.hermes, or there the
        // profile active_profile names.
        let person = root.appendingPathComponent("person"), standard = person.appendingPathComponent(".hermes")
        try fm.createDirectory(at: standard.appendingPathComponent("profiles/work"), withIntermediateDirectories: true)
        func stateDB(_ environment: [String: String]) -> String {
            HermesStore.database(home: HermesBrowser.home(environment: environment, user: person.path)).path
        }
        check(stateDB([:]) == standard.path + "/state.db" && stateDB(["HERMES_HOME": hermes.deletingLastPathComponent().path]) == hermes.path,
              "Hermes's chats are read from ~/.hermes/state.db, or from the home HERMES_HOME names")
        try Data("work\n".utf8).write(to: standard.appendingPathComponent("active_profile"))
        let active = HermesBrowser.home(environment: [:], user: person.path)
        check(active == standard.path + "/profiles/work" && stateDB([:]) == active + "/state.db"
              && HermesBrowser.skillFolder(home: active).hasPrefix(active + "/skills/"),
              "With a profile made the active one, from that profile's own database, the home the skill goes to")
        check(HermesStore.database == HermesStore.database(home: HermesBrowser.current)
              && HermesBrowser.current == HermesBrowser.home(environment: ProcessInfo.processInfo.environment, user: NSHomeDirectory()),
              "The app reads both from one place")

        // MARK: Goose

        let goose = root.appendingPathComponent("goose/sessions.db")
        try fm.createDirectory(at: goose.deletingLastPathComponent(), withIntermediateDirectories: true)
        sqlite3_close(database(goose, [
            """
            CREATE TABLE sessions (id TEXT PRIMARY KEY, name TEXT NOT NULL DEFAULT '', user_set_name BOOLEAN DEFAULT FALSE,
              session_type TEXT NOT NULL DEFAULT 'user', working_dir TEXT NOT NULL, created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
              updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP, archived_at TIMESTAMP)
            """,
            """
            CREATE TABLE messages (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL, role TEXT NOT NULL, content_json TEXT NOT NULL,
              created_timestamp INTEGER NOT NULL)
            """,
            """
            INSERT INTO sessions (id, name, user_set_name, session_type, working_dir, updated_at, archived_at) VALUES
              ('20261216_1', 'CLI Session', 0, 'user', '\(shop.path)', '2026-12-16 10:00:00', NULL),
              ('20261216_2', 'Release checklist', 0, 'user', '\(shop.path)', '2026-12-16 09:00:00', NULL),
              ('20261216_3', 'A helper', 0, 'sub_agent', '\(shop.path)', '2026-12-16 11:00:00', NULL),
              ('20261216_4', 'Put away', 1, 'user', '\(shop.path)', '2026-12-16 11:00:00', '2026-12-16 12:00:00'),
              ('20261216_5', 'Nothing said', 1, 'user', '\(shop.path)', '2026-12-16 11:00:00', NULL),
              ('20261216_6', 'Elsewhere', 1, 'user', '\(notes.path)', '2026-12-16 11:00:00', NULL),
              ('my-own-name', 'Named by someone', 1, 'user', '\(shop.path)', '2026-12-16 11:00:00', NULL),
              ('20261215_1', 'CLI Session', 1, 'user', '\(shop.path)', '2026-12-15 08:00:00', NULL)
            """,
            """
            INSERT INTO messages (session_id, role, content_json, created_timestamp) VALUES
              ('20261216_1', 'user', '[{"type":"text","text":"Speed up the build"}]', 1797400000),
              ('20261216_1', 'assistant', '[{"type":"text","text":"Done."}]', 1797400100),
              ('20261216_2', 'user', '[{"type":"text","text":"What is left?"}]', 1797390000000),
              ('20261216_3', 'user', '[]', 1797410000), ('20261216_4', 'user', '[]', 1797410000),
              ('20261216_6', 'user', '[]', 1797410000), ('my-own-name', 'user', '[]', 1797410000),
              ('20261215_1', 'user', '[{"type":"text","text":"Kept its first name"}]', 1797310000)
            """,
        ]))
        let geese = GooseStore.list(for: shop.path, at: goose)
        check(geese.map(\.id) == ["20261216_1", "20261216_2", "20261215_1"] && geese.map(\.title) == ["Speed up the build", "Release checklist", "CLI Session"]
              && geese[0].time == Date(timeIntervalSince1970: 1_797_400_100) && geese[1].time == Date(timeIntervalSince1970: 1_797_390_000),
              "Goose's chats in a folder, by their newest message, under the name Goose or someone gave them, or else the first prompt")
        check(GooseStore.list(for: notes.path, at: goose).map(\.id) == ["20261216_6"] && GooseStore.list(for: shop.path, at: hermes).isEmpty,
              "Not a helper's, a put-away one, one where nothing was said, or one whose id Goose would not take. A database of another kind shows nothing")
        // Goose keeps the extensions a conversation began with (as 1.63 writes them), and does not start with another of the same name.
        let keeping = root.appendingPathComponent("goose/keeping.db"), socket = "/S/browser.sock"
        func kept(_ program: String) -> String {
            #"{"enabled_extensions.v0":{"extensions":[{"type":"platform","name":"developer"},{"type":"stdio","name":"shellstar-browser","cmd":""# + program
                + #"","args":["--mcp","--socket","/S/browser.sock"],"envs":{},"timeout":300}]}}"#
        }
        sqlite3_close(database(keeping, [
            "CREATE TABLE sessions (id TEXT PRIMARY KEY, extension_data TEXT DEFAULT '{}')",
            "INSERT INTO sessions VALUES ('20261222_1', '\(kept("/A/shellstar-browser"))'), ('20261222_2', '\(kept("/Old/shellstar-browser"))'), ('20261222_3', '{}'), ('20261222_4', 'x')",
        ]))
        let ours = ["--with-extension", "shellstar-browser:'/A/shellstar-browser' '--mcp' '--socket' '/S/browser.sock'"]
        func words(_ words: [String], at url: URL = keeping) -> [String] {
            Recipe.gooseWords(words, environment: [BrowserWire.helperVariable: "/A/shellstar-browser", BrowserWire.socketVariable: socket], sessions: url)
        }
        let again = ["--resume", "--session-id"]
        check(words(again + ["20261222_1"] + ours + ["--debug"]) == again + ["20261222_1", "--debug"],
              "A Goose conversation that has the chat's browser already is not given it again")
        check(words(again + ["20261222_2"] + ours) == again + ["20261222_2", "--with-extension", "shellstar_browser" + ours[1].dropFirst(17)],
              "One that keeps it from another place gets this chat's by the browser's other name")
        check(["20261222_3", "20261222_4", "20261222_9"].allSatisfy { words(again + [$0] + ours) == again + [$0] + ours } && words(ours) == ours
              && words(again + ["20261222_1"]) == again + ["20261222_1"] && words(again + ["20261222_1"] + ours, at: goose) == again + ["20261222_1"] + ours
              && words(again + ["20261222_1", "--with-extension", "theirs:npx x"]) == again + ["20261222_1", "--with-extension", "theirs:npx x"],
              "A new one, one without it, and another extension keep their words")
        check(Histories.moment("2026-12-16 10:00:00") == Date(timeIntervalSince1970: 1_797_415_200) && Histories.moment("2026-12-16T10:00:00Z") == Histories.moment("2026-12-16 10:00:00")
              && Histories.moment("2026-12-16T10:00:00.500+00:00")?.timeIntervalSince1970 == 1_797_415_200.5 && Histories.moment("soon") == nil && Histories.moment(nil) == nil,
              "Times written as text are read in the ways the harnesses write them")
    }
}
