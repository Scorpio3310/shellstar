import Foundation
import SQLite3
import SwiftUI

// Search Inside Chats: what goes into the index and what does not, how it is found, what becomes of it when records
// change or go, and that it is gone once it is deleted. Every record here is made up, in a folder of the run's own:
// `SearchWorld` names a place for every harness, and stops when one of them is not inside that folder.

/// A made-up home with two projects and the records of every harness.
@MainActor
struct SearchWorld {
    let root: URL
    let shop: String, notes: String
    var places: ChatRecords.Places
    let index: URL
    /// The folder of the recorded fixtures of the ACP harnesses.
    static let live = "/Users/someone/shellstar-check/acp-live/proj"

    init(_ temp: URL, _ name: String) throws {
        root = temp.appendingPathComponent("search-" + name + "-" + UUID().uuidString.prefix(8), isDirectory: true)
        (shop, notes) = (root.path + "/Projects/shop", root.path + "/Projects/notes")
        for folder in [shop, notes] { try fm.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        func place(_ path: String) -> URL { home.appendingPathComponent(path) }
        var acp = AcpHistory.Places()
        acp.copilot = place("copilot/session-state")
        acp.qwen = place("qwen")
        acp.vibe = place("vibe/logs/session")
        acp.omp = place("omp/agent/sessions")
        acp.hermes = place("hermes/state.db")
        acp.goose = place("goose/sessions.db")
        acp.opencode = place("opencode/opencode.db")
        acp.fence = place("fence")
        places = ChatRecords.Places(claude: place("claude/projects"), codex: place("codex"), pi: place("pi/agent/sessions"), acp: acp, home: home.path)
        index = root.appendingPathComponent("support/Search", isDirectory: true)
        let all = [places.claude, places.codex, places.pi, acp.copilot, acp.qwen, acp.vibe, acp.omp, acp.hermes, acp.goose, acp.opencode, acp.fence, index]
        let mirror = Mirror(reflecting: acp).children.compactMap { $0.value as? URL }
        Tests.check(all.count == 12 && mirror.count == 8 && (all + mirror).allSatisfy { $0.path.hasPrefix(root.path + "/") } && places.home.hasPrefix(root.path + "/"),
                    "search: every place of the made-up home \(name) is inside the run's own folder")
    }

    enum Line {
        case person(String), model(String), thinking(String)
        case tool(input: String, output: String)
        case edit(String)
        case raw(String)
    }
    nonisolated static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            fatalError("FAILED: A made-up record is written")
        }
        return String(decoding: data, as: UTF8.self)
    }
    static func id(_ number: Int) -> String { "4c1f7a52-3b8e-4d61-9a0e-" + String(format: "%012d", number) }

    /// The lines of a Claude Code transcript. `from` numbers them, for one that goes on.
    static func claude(_ id: String, _ said: [Line], from: Int = 0, time: TimeInterval = 1_797_400_000) -> [String] {
        said.enumerated().flatMap { offset, line -> [String] in
            let at = from + offset, stamp = Date(timeIntervalSince1970: time + Double(at)).formatted(.iso8601)
            func user(_ content: Any, _ mark: String = "u") -> String {
                json(["type": "user", "uuid": "\(mark)-\(at)", "sessionId": id, "entrypoint": "cli", "timestamp": stamp, "message": ["role": "user", "content": content]])
            }
            func reply(_ block: [String: Any]) -> String {
                json(["type": "assistant", "uuid": "a-\(at)", "sessionId": id, "timestamp": stamp,
                      "message": ["id": "msg-\(at)", "role": "assistant", "model": "demo-model", "content": [block]]])
            }
            switch line {
            case .person(let text): return [user(text)]
            case .model(let text): return [reply(["type": "text", "text": text])]
            case .thinking(let text): return [reply(["type": "thinking", "thinking": text, "signature": "x"])]
            case .tool(let input, let output):
                return [reply(["type": "tool_use", "id": "toolu-\(at)", "name": "Bash", "input": ["command": input]]),
                        user([["type": "tool_result", "tool_use_id": "toolu-\(at)", "content": output, "is_error": false]], "r")]
            case .edit(let file):
                return [reply(["type": "tool_use", "id": "toolu-\(at)", "name": "Edit", "input": ["file_path": file, "old_string": "oldstring", "new_string": "newstring"]]),
                        json(["type": "user", "uuid": "r-\(at)", "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "toolu-\(at)", "content": "Updated.", "is_error": false]]],
                              "toolUseResult": ["filePath": file, "oldString": "oldstring", "newString": "newstring",
                                                "structuredPatch": [["oldStart": 1, "oldLines": 1, "newStart": 1, "newLines": 1, "lines": ["-oldstring", "+newstring"]]]]])]
            case .raw(let text): return [text]
            }
        }
    }
    func transcript(_ number: Int, _ folder: String) -> URL {
        places.claude.appendingPathComponent(Sessions.folderName(folder)).appendingPathComponent(Self.id(number) + ".jsonl")
    }
    /// Writes a transcript of Claude Code's, whole.
    @discardableResult func claude(_ number: Int, _ said: [Line], in folder: String? = nil, time: TimeInterval = 1_797_400_000) throws -> URL {
        let file = transcript(number, folder ?? shop)
        try write(file, Self.claude(Self.id(number), said, time: time).joined(separator: "\n") + "\n", time: time)
        return file
    }
    func write(_ file: URL, _ text: String, time: TimeInterval? = nil) throws {
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        if let time { try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: file.path) }
    }
    static func add(_ text: String, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    var folders: [String] { [shop, notes, Self.live] }
    func made(told: @escaping @Sendable (ChatIndex.Standing) -> Void = { _ in }, free: @escaping @Sendable (URL) -> Int64 = { _ in .max }, pages: Int? = nil) -> ChatIndex {
        ChatIndex(folder: index, places: places, free: free, pages: pages, told: told)
    }
    /// An index of all there is.
    func filled() async -> ChatIndex {
        let index = made()
        index.look(folders, views: [], make: true)
        await index.settled()
        return index
    }
    func sessions(_ index: ChatIndex, _ typed: String, _ most: Int = 200) async -> [String] {
        await index.find(typed, in: folders, most: most)?.hits.map(\.session) ?? ["not answered"]
    }
    func finds(_ index: ChatIndex, _ typed: String) async -> Bool { await !sessions(index, typed).isEmpty }

    /// The eight-byte pieces of `words` that are in the raw bytes of any file in the index's folder.
    func left(of words: [String]) -> Int {
        var wanted = Set<UInt64>()
        for word in words {
            let bytes = Array(word.utf8)
            // FTS5 writes only what differs from the word before: the end of a word is there whatever comes before it.
            wanted.insert(bytes.suffix(8).reduce(0) { $0 << 8 | UInt64($1) })
        }
        var found = Set<UInt64>()
        let files = (try? fm.contentsOfDirectory(at: index, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            var last: UInt64 = 0
            for byte in (try? Data(contentsOf: file)) ?? Data() {
                last = last << 8 | UInt64(byte)
                if wanted.contains(last) { found.insert(last) }
            }
        }
        return found.count
    }
    /// Asks the index's file directly, as another program would.
    func ask(_ sql: String) -> [String] {
        var handle: OpaquePointer?, statement: OpaquePointer?, rows: [String] = []
        defer { sqlite3_finalize(statement); sqlite3_close(handle) }
        guard sqlite3_open_v2(index.appendingPathComponent(ChatIndex.name).path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return ["not opened"] }
        sqlite3_busy_timeout(handle, 5000)
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return [String(cString: sqlite3_errmsg(handle))] }
        var code = sqlite3_step(statement)
        while code == SQLITE_ROW {
            rows.append((0 ..< sqlite3_column_count(statement)).map { column in sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }.joined(separator: "|"))
            code = sqlite3_step(statement)
        }
        return code == SQLITE_DONE ? rows : rows + [String(cString: sqlite3_errmsg(handle))]
    }
}

/// Made-up words that no text has by chance, the same ones in every run.
private struct SearchWords {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 1 }
    mutating func word() -> String {
        String(String.UnicodeScalarView((0 ..< 14).map { _ in
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Unicode.Scalar(UInt8(97 + state % 26))
        }))
    }
    /// In families that differ in the last letter, as `coupon` and `coupons` do: only then does FTS5 write a word whole
    /// where it says which word a page of its lists begins with.
    mutating func words(_ count: Int) -> [String] {
        var all: [String] = []
        while all.count < count { let word = word(); all += "abcdef".map { word.dropLast() + String($0) } }
        return Array(all.prefix(count))
    }
}

extension Tests {
    /// SHELLSTAR_TEST_ONLY=search
    static func chatIndex(_ temp: URL) async throws {
        searchQuestions()
        searchSnippets()
        searchSecrets()
        searchPieces()
        try await searchHarnesses(temp)
        try await searchLists(temp)
        try await searchTyped(temp)
        try await searchOff(temp)
        try await searchChanges(temp)
        try await searchOdd(temp)
        try await searchMany(temp)
        try await searchWaits(temp)
        try await searchTrouble(temp)
        try await searchTwo(temp)
        try await searchDeleted(temp)
        try await searchState(temp)
        try searchPlace(temp)
        searchShown()
        try await searchWindow(temp)
    }

    // MARK: Words

    private static func searchQuestions() {
        let typed: [(String, String?)] = [
            ("coupon", "\"coupon\"*"), ("expired coupon", "\"expired\" \"coupon\"*"), ("say \"no", "\"say\" \"\"\"no\"*"), ("NEAR(a b)", "\"NEAR(a\" \"b)\"*"),
            ("a* OR b", "\"a*\" \"OR\" \"b\"*"), ("- ^ * \" ( )", nil), ("", nil), ("c", nil), ("ab", "\"ab\"*"), ("🎉", nil), ("🎉 ok", "\"ok\"*"),
            ("退", "\" 退 \"*"), ("退货", "\" 退  货 \"*"), ("a\u{0}b", "\"a\" \"b\"*"), ("text : x", "\"text\" \"x\"*"),
        ]
        let wrong = typed.filter { ChatWords.question($0.0) != $0.1 }
        check(wrong.isEmpty, "search: what is typed goes to the index as words in quotes, the last as far as it is typed; too little asks nothing"
              + wrong.map { "; \($0.0): \(ChatWords.question($0.0) ?? "nil")" }.joined())
        check(ChatWords.words(String(repeating: "word ", count: 5000)).count == 16, "search: a pasted paragraph is looked for by its first sixteen words")
        check(ChatWords.written("expiredCoupon in HTTPServerError, iPhone, plain") == "expiredCoupon in HTTPServerError, iPhone, plain\nexpired Coupon HTTP Server Error Phone"
              && ChatWords.written("退货ok") == " 退  货 ok" && ChatWords.written("a\u{0}b") == "a b" && ChatWords.written("cafe\u{301}") == "caf\u{E9}",
              "search: the parts of a name in camel case are written out, and each Chinese or Japanese character alone")
    }

    private static func searchSnippets() {
        let long = "The checkout fails when the cart is empty and then the expired coupon is applied twice, which nobody saw before the release of the spring version of the shop."
        let cut = ChatSnippet.of(long, for: "expired coupon")
        check(cut.before == "…cart is empty and then the " && cut.match == "expired coupon" && cut.after.hasPrefix(" is applied twice,") && cut.find == "expired coupon",
              "search: a row's line begins shortly before the words, at a word, after \"…\": \(cut.before)|\(cut.match)|\(cut.after)")
        let first = ChatSnippet.of("Expired Coupons are kept.\nNew line", for: "expired coup")
        check(first.before.isEmpty && first.match == "Expired Coup" && first.after == "ons are kept. New line", "search: at the beginning there is no \"…\", and a line break is a space")
        let apart = ChatSnippet.of("The coupon of last year has expired.", for: "expired coupon")
        check(apart.match == "expired" && apart.find == "expired", "search: words that stand apart: the longest of them is shown and looked for: \(apart.match)")
        check(ChatSnippet.of("Čebela žanje", for: "cebela").match == "Čebela" && ChatSnippet.of("uncouponed coupon", for: "coupon").before == "uncouponed "
              && ChatSnippet.of("let expiredCoupon = 1", for: "coupon").match == "Coupon" && ChatSnippet.of("nothing here", for: "coupon").after == "nothing here",
              "search: whatever the marks and the case, at a word's beginning before the middle of another")
        let evil = ChatSnippet.of("a [link](https://x.test) \u{1B}[31m **coupon** \u{202E}evil", for: "coupon")
        check(!(evil.before + evil.match + evil.after).unicodeScalars.contains { $0.value == 0x1B || $0.value == 0x202E },
              "search: characters that a terminal acts on or that turn the text are not in a row")
    }

    private static func searchSecrets() {
        let key = "sk-ant-" + "REDACTED"
        let cases: [(String, String)] = [
            ("use \(key) please", "use ••• please"), ("export API_KEY=\(key) and go", "export API_KEY=••• and go"),
            ("the password: hunter22x\nnext line", "the password: •••\nnext line"), ("plain words", "plain words"),
            ("{\"api_key\": \"abcd 1234 efgh\"}, then", "{\"api_key\": •••}, then"),
            ("(password: hunter22x) and secret=\"part\"rest1 go", "(password: ••• and secret=••• go"), ("password=\"abcd\", secret='efgh1', then", "password=•••, secret=•••, then"),
        ]
        for (text, wanted) in cases {
            let masked = ChatSecrets.masked(text)
            check(masked == wanted, "search: what looks like a secret is left out and the words around it stay: \(masked ?? "nil")")
        }
        let block = "before\n-----BEGIN RSA PRIVATE KEY-----\nMIIabcdef\nghijkl\n-----END RSA PRIVATE KEY-----\nafter"
        check(ChatSecrets.masked(block) == "before\n•••\nafter", "search: a private key over several lines is left out whole")
        let many = (0 ..< 200).map { "token=abcdef\($0)xyz" }.joined(separator: "\n"), all = ChatSecrets.masked(many)
        check(all.map { !$0.contains("abcdef") } ?? true, "search: a text full of secrets goes in without any of them, or not at all")
    }

    private static func searchPieces() {
        func item(_ id: String, _ content: ChatItem.Content, parent: String? = nil) -> ChatItem { ChatItem(id: id, content: content, parent: parent) }
        var call = ChatToolCall(name: "Bash", kind: .execute, title: "titleword", input: #"{"command":"inputword"}"#, inputState: .whole, status: .done)
        call.output = "outputword"
        var turn = ChatTurn(id: "t", items: [
            item("p", .user(ChatUserMessage(text: "personword"))), item("h", .thinking(ChatThinking(text: "thinkingword", streaming: false))), item("c", .tool(call)),
            item("a", .assistant(ChatText(text: "modelword in **bold**\n\n| headword | b |\n|---|---|\n| cellword | c |\n\n```swift\nlet codeword = 1\n```", streaming: false))),
            item("s", .assistant(ChatText(text: "helperword", streaming: false)), parent: "c"), item("l", .plan([ChatTodo(text: "stepword", status: .done)])),
        ], stop: .endTurn)
        turn.diffs = [DiffModel(path: "/p/src/changedword.ts", hunks: [])]
        (turn.began, turn.ended) = (Date(timeIntervalSince1970: 10), Date(timeIntervalSince1970: 20))
        let pieces = ChatPiece.pieces(of: [turn], folder: "/p"), all = pieces.map(\.text).joined(separator: "\n")
        check(["personword", "modelword", "headword", "cellword", "codeword", "stepword", "src/changedword.ts"].allSatisfy(all.contains)
              && !["titleword", "inputword", "outputword", "thinkingword", "helperword", "**"].contains(where: all.contains),
              "search: the person's and the model's words, tables, code, steps and changed files go in; tools, thinking and a helper's words do not: \(all)")
        check(pieces.first?.who == .person && pieces.first?.time == Date(timeIntervalSince1970: 10) && pieces.last?.who == .files && pieces.dropFirst().allSatisfy { $0.time == Date(timeIntervalSince1970: 20) },
              "search: each piece knows who said it and when")
        let big = ChatPiece.cut(String(repeating: "č", count: 150_000))
        check(big.utf8.count <= ChatPiece.longest && big.utf8.count > ChatPiece.longest - 4 && big.last == "č", "search: a very long text is kept to its first 200 KB, up to a whole character")
    }

    // MARK: Every harness

    /// One conversation of each harness: Claude Code's, Codex's and Pi's made up here, the others the recorded ones.
    static func searchFill(_ world: SearchWorld) throws {
        let live = SearchWorld.live, fixtures = URL(fileURLWithPath: "Tests/Fixtures", isDirectory: true)
        try world.claude(1, [.person("The persimmonclaude is broken"), .thinking("thoughtword"), .tool(input: "cat inputword", output: "outputword"),
                             .edit(world.shop + "/src/couponrules.ts"), .model("I fixed the medlarclaude.")])
        // Codex: the recorded rollout, in this world's folder.
        let codex = "01a29459-8c23-7921-8a89-ef969940d507"
        let rollout = try String(contentsOf: fixtures.appendingPathComponent("codex-rollout/restored-0.179.0.jsonl"), encoding: .utf8)
            .replacingOccurrences(of: "/Users/someone/projects/webshop", with: world.shop).replacingOccurrences(of: "The person wants a short greeting.", with: "thoughtword")
            .replacingOccurrences(of: "Hello from the terminal", with: "The persimmoncodex is broken").replacingOccurrences(of: "I thought about it first.", with: "It is the medlarcodex.")
        let file = world.places.codex.appendingPathComponent("sessions/2026/12/20/rollout-2026-12-20T17-47-06-\(codex).jsonl")
        try world.write(file, rollout, time: 1_797_785_300)
        sqlite3_close(database(world.places.codex.appendingPathComponent("state_5.sqlite"), [searchThreads,
            searchThread(codex, file.path, world.shop, "Greeting", at: 1_797_785_300)]))
        // Pi.
        let pi = "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"
        try world.write(world.places.pi.appendingPathComponent(PiStore.pi.folderName(world.shop)).appendingPathComponent("2026-12-21T02-04-57-447Z_\(pi).jsonl"),
                        searchPi(pi, world.shop, "The persimmonpi is broken", "I fixed the medlarpi."), time: 1_797_390_000)
        // The recorded ones, with the rows and files that their harnesses' lists read.
        let acp = world.places.acp, recorded = fixtures.appendingPathComponent("acp-history")
        func copy(_ name: String, _ to: URL) throws {
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: recorded.appendingPathComponent(name), to: to)
        }
        try copy("copilot", acp.copilot)
        try copy("qwen", acp.qwen)
        try copy("vibe", acp.vibe)
        try copy("omp", acp.omp)
        try world.write(acp.copilot.appendingPathComponent("5c64551e-270e-4b2d-b02b-597ce3b2c9a0/workspace.yaml"), "id: 5c64551e-270e-4b2d-b02b-597ce3b2c9a0\ncwd: \(live)\nname: Copilot's chat\n")
        try world.write(acp.vibe.appendingPathComponent("unified/7e6f1860-f0fe-d9f8-11ea-1822725548e6/meta.json"),
                        SearchWorld.json(["session_id": "7e6f1860-f0fe-d9f8-11ea-1822725548e6", "title": "Vibe's chat", "environment": ["working_directory": live]]))
        func book(_ name: String, _ url: URL, _ more: [String]) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            sqlite3_close(database(url, [try String(contentsOf: recorded.appendingPathComponent(name + ".sql"), encoding: .utf8)] + more))
        }
        try book("hermes", acp.hermes, ["source TEXT DEFAULT 'acp'", "started_at REAL DEFAULT 1797820000", "title TEXT DEFAULT 'Hermes''s chat'", "message_count INTEGER DEFAULT 8",
                                        "last_activity_at REAL", "archived INTEGER DEFAULT 0", "hidden INTEGER DEFAULT 0"].map { "ALTER TABLE sessions ADD COLUMN " + $0 })
        try book("goose", acp.goose, [
            "CREATE TABLE sessions (id TEXT PRIMARY KEY, name TEXT NOT NULL DEFAULT '', user_set_name BOOLEAN DEFAULT FALSE, session_type TEXT NOT NULL DEFAULT 'user', working_dir TEXT NOT NULL, updated_at TIMESTAMP, archived_at TIMESTAMP)",
            "INSERT INTO sessions VALUES ('20261221_3', 'Goose''s chat', 1, 'acp', '\(live)', '2026-12-21 02:39:00', NULL)",
        ])
        try book("opencode", acp.opencode, [
            "CREATE TABLE session (id text PRIMARY KEY, parent_id text, directory text NOT NULL, title text NOT NULL, time_updated integer NOT NULL, time_archived integer)",
            "INSERT INTO session VALUES ('ses_d6987b209ffeDUZzDde9y4uy3r', NULL, '\(live)', 'OpenCode''s chat', 1797820800000, NULL)",
        ])
    }
    static let searchThreads = """
        CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL, updated_at INTEGER NOT NULL, source TEXT NOT NULL, cwd TEXT NOT NULL, title TEXT NOT NULL,
          archived INTEGER NOT NULL DEFAULT 0, first_user_message TEXT NOT NULL DEFAULT '', updated_at_ms INTEGER, preview TEXT NOT NULL DEFAULT '', name TEXT, attached_thread_parent_id TEXT)
        """
    static func searchThread(_ id: String, _ file: String, _ folder: String, _ title: String, at: Int, source: String = "cli", archived: Int = 0, parent: String? = nil) -> String {
        "INSERT INTO threads VALUES ('\(id)', '\(file)', \(at), '\(source)', '\(folder)', '\(title)', \(archived), '\(title)', \(at)000, '', NULL, \(parent.map { "'\($0)'" } ?? "NULL"))"
    }
    static func searchPi(_ id: String, _ folder: String, _ asked: String, _ said: String) -> String {
        [SearchWorld.json(["type": "session", "version": 3, "id": id, "timestamp": "2026-12-21T02:04:57.447Z", "cwd": folder]),
         SearchWorld.json(["type": "message", "id": "e1", "parentId": NSNull(), "message": ["role": "user", "content": [["type": "text", "text": asked]]]]),
         SearchWorld.json(["type": "message", "id": "e2", "parentId": "e1", "message": ["role": "assistant", "model": "demo-model", "stopReason": "toolUse",
             "content": [["type": "thinking", "thinking": "thoughtword"], ["type": "toolCall", "id": "call_1", "name": "bash", "arguments": ["command": "inputword"]]]]]),
         SearchWorld.json(["type": "message", "id": "e3", "parentId": "e2", "message": ["role": "toolResult", "toolCallId": "call_1", "toolName": "bash", "content": [["type": "text", "text": "outputword"]]]]),
         SearchWorld.json(["type": "message", "id": "e4", "parentId": "e3", "message": ["role": "assistant", "model": "demo-model", "stopReason": "stop", "content": [["type": "text", "text": said]]]]),
        ].joined(separator: "\n") + "\n"
    }

    private static func searchHarnesses(_ temp: URL) async throws {
        let world = try SearchWorld(temp, "harnesses")
        try searchFill(world)
        let index = await world.filled(), standing = index.standing
        check(standing.chats == 10 && standing.made && standing.trouble == nil && standing.bytes > 0, "search: one conversation of each of the ten harnesses is in the index: \(standing)")
        for harness in ["claude", "codex", "pi"] {
            let person = await index.find("persimmon" + harness, in: world.folders)?.hits ?? [], model = await index.find("medlar" + harness, in: world.folders)?.hits ?? []
            check(person.map(\.harness) == [harness] && person.first?.who == .person && person.first?.folder == world.shop
                  && model.map(\.harness) == [harness] && model.first?.who == .model, "search: \(harness): the person's words and the model's are found")
        }
        let recorded = await index.find("canned", in: world.folders, most: 50)?.hits ?? []
        check(Set(recorded.map(\.harness)) == AcpHistory.harnesses && recorded.count == 7 && recorded.allSatisfy { $0.folder == SearchWorld.live && $0.snippet.match == "canned" },
              "search: the seven others' recorded conversations are found by the model's words: \(recorded.map(\.harness))")
        // One that the person hid is in no answer, and not counted, also where it is not among the first rows.
        let vibe = recorded.first { $0.harness == "vibe" }?.id ?? ""
        let left = await index.find("canned", in: world.folders, most: 1, leaving: [vibe]), all = await index.find("canned", in: world.folders, most: 50, leaving: [vibe])
        check(left?.chats == 6 && all?.hits.count == 6 && all?.hits.contains { $0.id == vibe } == false, "search: a hidden chat is not found, and the number is of the others: \(left?.chats ?? -1), \(all?.hits.map(\.harness) ?? [])")
        let asked = await index.find("write a long story", in: world.folders, most: 50)?.hits ?? []
        check(Set(asked.map(\.harness)) == AcpHistory.harnesses && asked.allSatisfy { $0.who == .person && $0.snippet.match == "Write a long story" }, "search: and by the person's: \(asked.map(\.harness))")
        for word in ["outputword", "inputword", "thoughtword"] {
            check(await !world.finds(index, word) && world.left(of: [word]) == 0, "search: what a tool was given or gave back and what the model thought are nowhere in the index: \(word)")
        }
        let file = await index.find("couponrules", in: world.folders)?.hits ?? []
        check(file.first?.who == .files && file.first?.place.files == true && file.first?.snippet.before == "src/", "search: a changed file is found by its name")
        // Only in the folders that were asked for.
        check(await index.find("canned", in: [world.shop])?.hits.isEmpty == true, "search: a chat of a folder that is not asked for is not shown")
        // OpenCode and Oh My Pi keep the conversations of chats that are kept to their project apart, one place to a project.
        func inside(_ harness: String, _ path: String) -> URL { Fence.cacheFolder(for: world.shop, harness: harness, root: world.places.acp.fence).appendingPathComponent(path) }
        let kept = (opencode: "ses_d6987b209ffeKeptKept9y4uy3", omp: SearchWorld.id(77))
        try fm.createDirectory(at: inside("opencode", "opencode"), withIntermediateDirectories: true)
        let rows = try String(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/acp-history/opencode.sql"), encoding: .utf8)
            .replacingOccurrences(of: "ses_d6987b209ffeDUZzDde9y4uy3r", with: kept.opencode).replacingOccurrences(of: "canned", with: "quinceopencode")
        sqlite3_close(database(inside("opencode", "opencode/opencode.db"), [rows,
            "CREATE TABLE session (id text PRIMARY KEY, parent_id text, directory text NOT NULL, title text NOT NULL, time_updated integer NOT NULL, time_archived integer)",
            "INSERT INTO session VALUES ('\(kept.opencode)', NULL, '\(world.shop)', 'A kept chat', 1797820800000, NULL)"]))
        try world.write(inside("omp", "data/omp/sessions/" + PiStore.omp.folderName(world.shop, home: world.places.home) + "/2026-12-22T10-00-00-000Z_\(kept.omp).jsonl"),
                        searchPi(kept.omp, world.shop, "The quinceomp is broken", "I fixed it."))
        index.look(world.folders, views: [])
        await index.settled()
        for (harness, session) in [("opencode", kept.opencode), ("omp", kept.omp)] {
            let hits = await index.find("quince" + harness, in: world.folders)?.hits ?? []
            check(hits.map(\.session) == [session] && hits.first?.folder == world.shop, "search: \(harness)'s chats that are kept to their project are found: \(hits.map(\.session))")
            let turns = AcpHistory.read(harness: harness, session: session, folder: world.shop, places: world.places.acp)?.turns ?? []
            check(!turns.isEmpty && turns[0].items.contains { if case .user = $0.content { true } else { false } }, "and are read, though the harness has other chats in its own place: \(harness) \(turns.count)")
            if case .there = ChatRecords.look(harness, session, folder: world.shop, places: world.places) {} else { check(false, "and are looked at one by one: \(harness)") }
        }
        try fm.removeItem(at: world.places.acp.fence)
        index.look(world.folders, views: [])
        await index.settled()
        check(index.standing.chats == 10, "search: and leave the index when they are gone")
        // A project opened by a link to a disk that is away for a while.
        let disk = world.root.appendingPathComponent("disk"), pulled = world.root.appendingPathComponent("pulled"), linked = world.root.path + "/code/till"
        try fm.createDirectory(at: disk.appendingPathComponent("till"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: world.root.path + "/code", withDestinationPath: disk.path)
        let there = try world.claude(77, [.person("The quincelink is stuck"), .model("Yes.")], in: ClaudeKeeping.real(linked) ?? ""), listed = world.folders + [linked]
        index.look(listed, views: [])
        await index.settled()
        check(index.standing.chats == 11, "search: the chats of a linked project are read: \(index.standing.chats)")
        try fm.moveItem(at: disk, to: pulled)
        index.look(listed, views: [])
        await index.settled()
        let away = ChatRecords.survey(ChatRecords.Folders(listed), views: [ViewChat(folder: linked, harness: "claude", session: SearchWorld.id(77), title: "x", time: Date())], places: world.places)
        check(index.standing.chats == 11 && away.unsure.isEmpty, "search: with its disk away they stay, and no harness is called unreadable: \(index.standing.chats), \(away.unsure)")
        check(ChatRecords.look("claude", SearchWorld.id(77), folder: linked, places: world.places) == .away, "search: nor is one of them called gone")
        try fm.moveItem(at: pulled, to: disk)
        try fm.removeItem(at: there)
        index.look(listed, views: [])
        await index.settled()
        check(index.standing.chats == 10, "search: one that was deleted there leaves the index: \(index.standing.chats)")
        // A folder that left the app, and one that came back.
        index.look([world.shop], views: [])
        await index.settled()
        check(index.standing.chats == 3 && world.ask("SELECT COUNT(*) FROM chat WHERE folder = '\(SearchWorld.live)'") == ["0"], "search: the chats of a project that was removed leave the index")
        index.look(world.folders, views: [])
        await index.settled()
        check(index.standing.chats == 10, "search: and are read again when it is back")
        index.stop()
        // Pi told to keep all its conversations in one folder.
        var together = try SearchWorld(temp, "together")
        together.places.piTogether = true
        for (number, folder) in [together.shop, together.notes, "/elsewhere"].enumerated() {
            let id = SearchWorld.id(number)
            try together.write(together.places.pi.appendingPathComponent("2026-12-21T02-04-57-447Z_\(id).jsonl"), searchPi(id, folder, "togetherword\(number)", "ok"), time: 1_797_390_000)
        }
        let one = await together.filled()
        check(one.standing.chats == 2, "search: Pi's conversations in one folder of its own are told apart by the folder each names: \(one.standing.chats)")
        one.stop()
    }

    /// The index goes by the same rules as the app's own lists of earlier chats.
    private static func searchLists(_ temp: URL) async throws {
        let world = try SearchWorld(temp, "lists"), acp = world.places.acp
        try searchFill(world)
        let (a, b, c, d, e) = (SearchWorld.id(11), SearchWorld.id(12), SearchWorld.id(13), SearchWorld.id(14), SearchWorld.id(15))
        try world.claude(2, [.person("Elsewhere"), .model("Yes")], in: world.notes)
        try world.claude(3, [.raw(#"{"type":"user","uuid":"u","entrypoint":"sdk-cli","message":{"role":"user","content":"Another program's"}}"#), .model("Yes")])
        try world.claude(4, [.raw(#"{"type":"summary","summary":"Nothing said"}"#)])
        try world.write(world.places.claude.appendingPathComponent(Sessions.folderName(world.shop) + "/not-an-id.jsonl"), #"{"type":"user","message":{"role":"user","content":"x"}}"#)
        // Codex: archived, a helper's, `codex exec`, another folder, a file that is gone.
        var threads: [String] = []
        for (index, (id, folder, source, archived, parent)) in [(a, world.shop, "cli", 1, nil), (b, world.shop, "cli", 0, a), (c, world.shop, "exec", 0, nil), (d, world.notes, "cli", 0, nil), (e, "/elsewhere", "cli", 0, nil)].enumerated()
            as EnumeratedSequence<[(String, String, String, Int, String?)]> {
            let file = world.places.codex.appendingPathComponent("sessions/2026/12/20/rollout-2026-12-20T18-00-00-\(id).jsonl")
            try world.write(file, #"{"timestamp":"2026-12-20T18:00:00.000Z","type":"session_meta","payload":{"id":"\#(id)","cwd":"\#(folder)"}}"# + "\n")
            threads.append(searchThread(id, file.path, folder, "Thread \(index)", at: 1_797_780_000 + index, source: source, archived: archived, parent: parent))
        }
        sqlite3_close(database(world.places.codex.appendingPathComponent("state_5.sqlite"), threads))
        sqlite3_close(database(acp.opencode, ["""
            INSERT INTO session VALUES ('ses_aaaaaaaaaaaaaaaaaaaaaaaaaa', NULL, '\(world.shop)', 'New session', 1797820800001, NULL), ('ses_bbbbbbbbbbbbbbbbbbbbbbbbbb', NULL, '\(world.shop)', 'Put away', 1797820800002, 5),
              ('ses_cccccccccccccccccccccccccc', 'ses_aaaaaaaaaaaaaaaaaaaaaaaaaa', '\(world.shop)', 'A helper', 1797820800003, NULL), ('ses bad id', NULL, '\(world.shop)', 'No id', 1797820800004, NULL),
              ('ses_dddddddddddddddddddddddddd', NULL, '/elsewhere', 'Elsewhere', 1797820800005, NULL)
            """, """
            CREATE TABLE session_v2 (id text PRIMARY KEY, parent_id text, directory text NOT NULL, title text, time_updated integer NOT NULL, time_archived integer)
            """, """
            INSERT INTO session_v2 VALUES ('ses_eeeeeeeeeeeeeeeeeeeeeeeeee', NULL, '\(world.shop)', 'From version 2', 1797820900001, NULL), ('ses_ffffffffffffffffffffffffff', NULL, '\(world.shop)', 'Put away in version 2', 1797820900002, 5),
              ('ses_aaaaaaaaaaaaaaaaaaaaaaaaaa', NULL, '\(world.shop)', 'New name in version 2', 1797820900003, NULL)
            """]))
        sqlite3_close(database(acp.hermes, ["""
            INSERT INTO sessions (id, source, parent_session_id, started_at, end_reason, message_count, cwd, title, last_activity_at, archived, hidden) VALUES
              ('20261216_101500_a1b2c3', 'cli', NULL, 1797400000, 'compression', 12, '\(world.shop)', 'Went on', 1797401000, 0, 0),
              ('20261216_111500_d4e5f6', 'cli', '20261216_101500_a1b2c3', 1797401000, NULL, 4, '\(world.shop)', NULL, 1797405000, 0, 0),
              ('20261214_190000_aaaaaa', 'telegram', NULL, 1797302000, NULL, 2, '\(world.shop)', 'From a chat app', 1797302000, 0, 0),
              ('20261214_191000_bbbbbb', 'cli', NULL, 1797303000, NULL, 2, '\(world.shop)', 'Put away', 1797303000, 1, 0),
              ('20261214_192000_cccccc', 'cli', NULL, 1797304000, NULL, 0, '\(world.shop)', 'Nothing said', 1797304000, 0, 0),
              ('20261214_193000_dddddd', 'tui', NULL, 1797305000, NULL, 2, '\(world.notes)', 'In another folder', 1797305000, 0, 0)
            """]))
        sqlite3_close(database(acp.goose, [
            """
            INSERT INTO sessions VALUES ('20261216_1', 'CLI Session', 0, 'user', '\(world.shop)', '2026-12-16 10:00:00', NULL), ('20261216_3', 'A helper', 0, 'sub_agent', '\(world.shop)', '2026-12-16 11:00:00', NULL),
              ('20261216_4', 'Put away', 1, 'user', '\(world.shop)', '2026-12-16 11:00:00', '2026-12-16 12:00:00'), ('20261216_5', 'Nothing said', 1, 'user', '\(world.shop)', '2026-12-16 11:00:00', NULL),
              ('20261216_6', 'Elsewhere', 1, 'user', '\(world.notes)', '2026-12-16 11:00:00', NULL)
            """,
            """
            INSERT INTO messages (session_id, role, content_json, created_timestamp) VALUES ('20261216_1', 'user', '[{"type":"text","text":"Speed up the build"}]', 1797400000),
              ('20261216_3', 'user', '[]', 1797410000), ('20261216_4', 'user', '[]', 1797410000), ('20261216_6', 'user', '[{"type":"text","text":"Elsewhere"}]', 1797410000)
            """,
        ]))
        // Pi and Oh My Pi: one without a prompt, a helper's in a folder below, one begun elsewhere. Copilot and Vibe: detached, put away.
        for store in [(PiStore.pi, world.places.pi), (PiStore.omp, acp.omp)] {
            let own = store.1.appendingPathComponent(store.0.folderName(world.shop, home: world.places.home))
            try world.write(own.appendingPathComponent("2026-12-16T10-00-00-000Z_\(a).jsonl"), searchPi(a, world.shop, "Plan the page", "ok"))
            try world.write(own.appendingPathComponent("2026-12-16T10-00-00-000Z_\(b).jsonl"), SearchWorld.json(["type": "session", "version": 3, "id": b, "cwd": world.shop]) + "\n")
            try world.write(own.appendingPathComponent("2026-12-16T10-00-00-000Z_\(c).jsonl"), searchPi(c, world.notes, "Begun elsewhere", "ok"))
            try world.write(own.appendingPathComponent("2026-12-16T10-00-00-000Z_\(a)/\(d).jsonl"), searchPi(d, world.shop, "A helper", "ok"))
        }
        try world.write(acp.copilot.appendingPathComponent(a + "/workspace.yaml"), "cwd: \(world.shop)\nname: Detached\n")
        try world.write(acp.copilot.appendingPathComponent(a + "/.detached"), "")
        try world.write(acp.copilot.appendingPathComponent(b + "/workspace.yaml"), "cwd: \(world.shop)\n")
        try world.write(acp.copilot.appendingPathComponent(b + "/events.jsonl"), #"{"type":"session.start","data":{"context":{"cwd":"\#(world.shop)"}}}"# + "\n")
        for (id, more) in [(a, ["archived_at": "2026-12-16T10:00:00Z"]), (b, [:])] {
            try world.write(acp.vibe.appendingPathComponent("unified/\(id)/CURRENT"), "1")
            try world.write(acp.vibe.appendingPathComponent("unified/\(id)/meta.json"),
                            SearchWorld.json(["session_id": id, "title": "A session", "environment": ["working_directory": world.shop], "origin_directory": world.notes].merging(more) { $1 }))
        }
        let qwen = acp.qwen.appendingPathComponent("projects/\(Sessions.folderName(world.shop))/chats")
        func prompt(_ text: String, _ folder: String) -> String {
            SearchWorld.json(["type": "user", "cwd": folder, "timestamp": "2026-12-16T10:00:00.000Z", "uuid": "u", "message": ["role": "user", "parts": [["text": text]]]]) + "\n"
        }
        try world.write(qwen.appendingPathComponent(a + ".jsonl"), prompt("Speed up", world.shop))
        try world.write(qwen.appendingPathComponent(b + ".jsonl"), prompt("Begun elsewhere", world.notes))
        try world.write(qwen.appendingPathComponent(c + "-agent-tester.jsonl"), prompt("A helper", world.shop))
        try world.write(qwen.appendingPathComponent("archive/" + d + ".jsonl"), prompt("Put away", world.shop))

        let folders = ChatRecords.Folders(world.folders), survey = ChatRecords.survey(folders, views: [], places: world.places)
        var own: [String: Set<String>] = [:]
        for record in survey.records {
            guard let about = ChatRecords.about(record, folders) else { continue }
            own[record.harness, default: []].insert("\(about.folder) \(record.session) \(about.title.isEmpty ? "-" : about.title)")
        }
        check(survey.unsure.isEmpty, "search: every harness's records can be read: \(survey.unsure)")
        for harness in Histories.readable.sorted() {
            var listed = Set<String>()
            for folder in world.folders {
                let chats: [Chat] = switch harness {
                case "claude": Sessions.list(for: folder, in: world.places.claude)
                case "codex": CodexStore.list(for: folder, in: world.places.codex)
                case "pi": PiStore.pi.list(for: folder, in: world.places.pi)
                case "omp": PiStore.omp.list(for: folder, in: acp.omp, home: world.places.home)
                case "qwen": QwenStore.list(for: folder, in: acp.qwen)
                case "copilot": CopilotStore.list(for: folder, in: acp.copilot)
                case "vibe": VibeStore.list(for: folder, in: acp.vibe)
                case "hermes": HermesStore.list(for: folder, at: acp.hermes)
                case "goose": GooseStore.list(for: folder, at: acp.goose)
                case "opencode": OpenCodeStore.list(for: folder, at: acp.opencode)
                default: []
                }
                listed.formUnion(chats.map { "\(folder) \($0.id) \($0.title)" })
            }
            // Two known differences. A session of Vibe's that names two folders is listed in both and is in the index once.
            // Goose's and Hermes's first prompt, which names a chat without a name, is read with the conversation.
            if harness == "vibe" { listed = listed.filter { !$0.hasPrefix(world.notes) } }
            let found = own[harness] ?? []
            func bare(_ rows: Set<String>) -> Set<String> { Set(rows.map { $0.split(separator: " ").prefix(harness == "goose" ? 2 : 3).joined(separator: " ") }) }
            check(!listed.isEmpty && bare(found) == bare(listed), "search: \(harness): the index takes the conversations that the app lists, and no others: \(found.symmetricDifference(listed).sorted())")
        }
        // One that began in the Chat view is in the index though its harness's list leaves it out.
        let views = [ViewChat(folder: world.shop, harness: "claude", session: SearchWorld.id(3), title: "From the Chat view", time: Date()),
                     ViewChat(folder: world.shop, harness: "claude", session: SearchWorld.id(99), title: "Gone", time: Date()),
                     ViewChat(folder: "/elsewhere", harness: "claude", session: SearchWorld.id(3), title: "Elsewhere", time: Date())]
        let index = world.made()
        index.look(world.folders, views: views, make: true)
        await index.settled()
        let hit = await index.find("another program", in: world.folders)?.hits.first
        check(hit?.session == SearchWorld.id(3) && hit?.title == "From the Chat view", "search: a conversation of the Chat view's goes in under the title it has there")
        index.stop()
    }

    // MARK: What is typed

    private static func searchTyped(_ temp: URL) async throws {
        let world = try SearchWorld(temp, "typed")
        try world.claude(1, [.person("He said \"quoted\" and star* NEAR the OR gate AND NOT col:umn ^caret (paren) -minus C++ semi;colon 100% under_score it's"), .model("ok")])
        try world.claude(2, [.person("Čebela žanje šopek"), .model("Đorđe je tu, c\u{030C}as")])
        try world.claude(3, [.person("退货政策在哪里"), .model("クーポンが期限切れです")])
        try world.claude(4, [.person("쿠폰이 만료되었습니다"), .model("คูปองหมดอายุ")])
        try world.claude(5, [.person("let expiredCoupon = HTTPServerError in checkout.ts 🎉"), .model("fine")])
        try world.claude(6, [.person("nothing\u{0}hidden"), .model("Straße ÉCOLE")])
        let index = await world.filled()
        let found: [(Int, [String])] = [
            (1, ["\"quoted\"", "quoted", "star*", "NEAR", "near the", "OR gate", "AND NOT", "col:umn", "^caret", "(paren", "-minus", "C++ semi", "semi;colon", "100%", "under_score", "score", "it's", "\"quot",
                 "NEAR(the gate, 2)", "text : quoted", "' OR 1=1 -- quoted", "gate; DROP TABLE turn"]),
            (2, ["čebela", "cebela", "ČEBELA", "c\u{030C}ebela", "ceb", "zanj", "žanje šop", "sopek ceb", "đor", "čas"]),
            (3, ["退货", "货政", "政策在哪里", "策", "クーポン", "期限", "ポン", "切れ"]),
            (4, ["쿠폰", "쿠폰이 만료", "คูปอง"]),
            (5, ["expiredCoupon", "expiredcoup", "coupon", "expired", "expiredC", "server", "HTTPS", "checkout.ts", "checkout.t", "🎉 checkout"]),
            (6, ["nothing", "hidden", "ecole", "école"]),
        ]
        // `HTTPS` is the beginning of `HTTPServerError`. What asks for words that are not there finds nothing.
        let none = ["dorde", "폰이", "strasse", "quoted missing", "gate 退货", "ebela", "text : quotedx"]
        var wrong: [String] = []
        for (number, typed) in found {
            for words in typed where words != "NEAR(the gate, 2)" && !words.hasPrefix("text :") && !words.hasPrefix("' OR") && !words.hasPrefix("gate; DROP") {
                let sessions = await world.sessions(index, words)
                if sessions != [SearchWorld.id(number)] { wrong.append("\(words): \(sessions)") }
            }
        }
        for words in none where await world.finds(index, words) { wrong.append("found: " + words) }
        check(wrong.isEmpty, "search: signs, the index's own words, half words, Slovenian letters with and without their marks, Chinese, Japanese and names in camel case are found as typed: \(wrong)")
        // Words the index's own language has a meaning for are only words, and what cannot be found does no harm.
        for words in ["NEAR(the gate, 2)", "text : quoted", "' OR 1=1 -- quoted", "gate; DROP TABLE turn", "\"", "\"\"\"", "***", "🎉", "", " ", "\u{0}", "\u{200B}", String(repeating: "\"*(", count: 20_000), String(repeating: "word ", count: 20_000)] {
            _ = await index.find(words, in: world.folders)
        }
        check(index.standing.trouble == nil && world.ask("SELECT COUNT(*) FROM turn").first == "12", "search: whatever is typed, the index stays as it was")
        let rows = await index.find("gate", in: world.folders)?.hits.first
        check(rows?.snippet.match == "gate" && rows?.id == "claude/" + SearchWorld.id(1), "search: and answers the next question")
        // The last one asked wins: those before it are not answered.
        let answers = await index.find(all: ["čebela", "gate", "coupon"], in: world.folders)
        check(answers.map { $0?.typed } == [nil, nil, "coupon"] && answers.last??.hits.map(\.session) == [SearchWorld.id(5)], "search: of several questions in a row only the last is answered")
        index.stop()
        check(await index.find("gate", in: world.folders) == nil, "search: after quitting nothing is answered")
    }

    // MARK: Off, and the file

    private static func searchOff(_ temp: URL) async throws {
        let world = try SearchWorld(temp, "off")
        try world.claude(1, [.person("coupon"), .model("ok")])
        let index = world.made()
        index.wake()
        index.look(world.folders, views: [])
        index.ended(harness: "claude", session: SearchWorld.id(1), folder: world.shop, title: "x")
        await index.settled()
        check(await index.find("coupon", in: world.folders)?.hits == [] && !fm.fileExists(atPath: world.index.path) && !fm.fileExists(atPath: world.index.deletingLastPathComponent().path),
              "search: without a yes nothing is made, whatever is asked of it")
        index.look(world.folders, views: [], make: true)
        await index.settled()
        func mode(_ url: URL) -> Int { ((try? fm.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber)?.intValue ?? -1 }
        let files = try fm.contentsOfDirectory(at: world.index, includingPropertiesForKeys: nil)
        check(files.contains { $0.lastPathComponent == ChatIndex.name } && files.count >= 3 && mode(world.index) == 0o700 && files.allSatisfy { mode($0) == 0o600 },
              "search: the index can be read by the person's account alone: \(files.map { "\($0.lastPathComponent) \(String(mode($0), radix: 8))" })")
        check(try world.index.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true, "search: and backups leave it out")
        check(world.ask("PRAGMA secure_delete") != ["not opened"] && world.ask("PRAGMA auto_vacuum") == ["2"] && world.ask("PRAGMA journal_mode") == ["wal"], "search: it gives back the room of what is taken out")
        index.stop()
        // The first yes: nothing that was waiting to be done takes the index for one that another copy deleted.
        let fresh = try SearchWorld(temp, "fresh"), heard = Shared<[ChatIndex.Trouble]>([])
        try fresh.claude(1, [.person("coupon"), .model("ok")])
        for _ in 0 ..< 20 {
            let first = fresh.made { standing in if let trouble = standing.trouble { heard.update { $0.append(trouble) } } }
            first.hold(true)
            first.hold(false)
            first.look(fresh.folders, views: [], make: true)
            first.hold(true)
            first.hold(false)
            await first.settled()
            check(first.standing.chats == 1 && heard.get().isEmpty, "search: a yes makes the index before anything is asked of it: \(first.standing) \(heard.get())")
            check(await first.delete(), "search: and deletes it")
        }
    }

    // MARK: Records that change

    private static func searchChanges(_ temp: URL) async throws {
        let world = try SearchWorld(temp, "changes")
        let first = try world.claude(1, [.person("alphaword"), .model("betaword")]), second = try world.claude(2, [.person("gammaword"), .model("ok")])
        let index = await world.filled()
        func look() async { index.look(world.folders, views: []); await index.settled() }
        let ids = world.ask("SELECT turn.id FROM turn JOIN chat ON chat.id = turn.chat WHERE session = '\(SearchWorld.id(1))' ORDER BY at")
        // It goes on: only what is new is put in.
        try SearchWorld.add(SearchWorld.claude(SearchWorld.id(1), [.person("deltaword"), .model("epsilonword")], from: 10).joined(separator: "\n") + "\n", to: first)
        await look()
        let grown = world.ask("SELECT turn.id FROM turn JOIN chat ON chat.id = turn.chat WHERE session = '\(SearchWorld.id(1))' ORDER BY at")
        check(await world.sessions(index, "epsilonword") == [SearchWorld.id(1)] && ids.count == 2 && grown.count == 4 && Array(grown.prefix(2)) == ids,
              "search: of a chat that went on only what is new is put in")
        // Half a line at its end, as while it is written.
        let line = SearchWorld.claude(SearchWorld.id(1), [.person("zetaword")], from: 20)[0] + "\n"
        try SearchWorld.add(String(line.prefix(line.count / 2)), to: first)
        await look()
        let half = await world.finds(index, "zetaword")
        check(await world.finds(index, "epsilonword") && !half, "search: half a line at the end of a record is left for the next look")
        try SearchWorld.add(String(line.dropFirst(line.count / 2)), to: first)
        await look()
        check(await world.finds(index, "zetaword"), "search: and read once it is whole")
        // It shrinks, as after a revert.
        try world.claude(1, [.person("alphaword"), .model("etaword")], time: 1_797_500_000)
        await look()
        let replaced = await world.finds(index, "epsilonword")
        check(await world.finds(index, "etaword") && !replaced && world.left(of: ["epsilonword", "deltaword", "betaword"]) == 0,
              "search: what is no longer in a record is not in the index either, nor in its bytes")
        // It is deleted, by Claude Code itself or by someone.
        try fm.removeItem(at: second)
        await look()
        check(await !world.finds(index, "gammaword") && index.standing.chats == 1 && world.left(of: ["gammaword"]) == 0, "search: a chat that is gone is gone from the index and its bytes with the next look")
        // Taken out at once when it turns out to be gone before a look.
        index.forget(harness: "claude", session: SearchWorld.id(1))
        await index.settled()
        check(await !world.finds(index, "etaword") && index.standing.chats == 0 && world.left(of: ["etaword", "alphaword"]) == 0, "search: or at once, when it was found to be gone")
        // A turn ended: the chat is read without a look at the others.
        try world.claude(3, [.person("thetaword"), .model("ok")])
        try world.claude(4, [.person("iotaword"), .model("ok")])
        index.ended(harness: "claude", session: SearchWorld.id(3), folder: world.shop, title: "x")
        await index.settled()
        let untold = await world.finds(index, "iotaword")
        check(await world.finds(index, "thetaword") && !untold, "search: when a turn ends, that chat is read again and no other")
        // A record that grows while it is read, again and again, is whole in the end.
        let growing = world.transcript(5, world.shop), total = 300
        try world.claude(5, [.person("growing0word"), .model("ok")])
        let writer = Task.detached {
            for number in 1 ... total { try await SearchWorld.add(SearchWorld.claude(SearchWorld.id(5), [.person("growing\(number)word")], from: number * 2).joined() + "\n", to: growing) }
        }
        for _ in 0 ..< 20 { await look() }
        try await writer.value
        await look()
        check(world.ask("SELECT COUNT(DISTINCT text) FROM turn WHERE text LIKE 'growing%word'") == ["\(total + 1)"] && index.standing.trouble == nil,
              "search: a record that grows while it is read is whole after the last look: \(world.ask("SELECT COUNT(*) FROM turn WHERE text LIKE 'growing%word'"))")
        // Nobody could look into the folder just now: nothing is taken for gone.
        let folder = first.deletingLastPathComponent(), before = index.standing.chats
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        await look()
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        check(before > 2 && index.standing.chats == before, "search: when a harness's records cannot be read just now, its chats stay in the index")
        index.stop()
    }

    private static func searchOdd(_ temp: URL) async throws {
        let world = try SearchWorld(temp, "odd"), folder = world.transcript(1, world.shop).deletingLastPathComponent()
        try world.claude(1, [.person("goodword"), .model("ok")])
        // Broken ones, each in its own way.
        try world.write(world.transcript(2, world.shop), "not a record at all\n{\"type\":\"user\"")
        try world.write(world.transcript(3, world.shop), "")
        try Data((0 ..< 200_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: world.transcript(4, world.shop))
        try world.claude(5, [.person("middleword"), .raw("{{{ broken"), .raw(#"{"type":"assistant","message":{"content":7}}"#), .model("afterword")])
        try fm.createDirectory(at: world.transcript(6, world.shop), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: world.transcript(7, world.shop), withDestinationURL: folder.appendingPathComponent("nowhere"))
        check(mkfifo(world.transcript(8, world.shop).path, 0o600) == 0, "search: a pipe in a record's place, for the check below")
        // One of 200 MB: its beginning, a hole, and its end.
        let big = try world.claude(9, [.person("oldestword"), .model("ok")])
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: 200 << 20)
        try handle.close()
        try SearchWorld.add("\n" + SearchWorld.claude(SearchWorld.id(9), [.person("newestword"), .model("ok")], from: 50).joined(separator: "\n") + "\n", to: big)
        // One with a very long message, and one with a secret in it.
        let key = "sk-ant-" + "REDACTED"
        try world.claude(10, [.person("longword " + String(repeating: "lorem ipsum ", count: 100_000)), .model("ok")])
        try world.claude(11, [.person("deploy it with \(key) please"), .model("I used \(key), and API_KEY=\(key).")])
        let index = await world.filled()
        check(index.standing.made && index.standing.trouble == nil, "search: records that are broken, empty, a folder, a link to nowhere or a pipe do not stop the others: \(index.standing)")
        let middle = await world.finds(index, "middleword"), after = await world.finds(index, "afterword")
        check(await world.finds(index, "goodword") && middle && after, "search: what can be read of a broken record is found")
        let newest = await index.find("newestword", in: world.folders)?.hits.first
        let oldest = await world.finds(index, "oldestword")
        check(newest?.cut == true && newest?.title == "oldestword" && !oldest, "search: of a record of 200 MB the newest part is found, and its row says that the beginning is not")
        check(await world.finds(index, "longword") && index.standing.bytes < 20 << 20, "search: a message of a megabyte is kept to its beginning")
        let masked = await index.find("deploy", in: world.folders)?.hits.first
        let secret = await world.finds(index, "abcdefghijkl")
        check(masked?.snippet.after.contains("•••") == true && world.left(of: [key]) == 0 && !secret, "search: a key that was said in a chat is nowhere in the index: \(masked?.snippet.after ?? "")")
        // One that is passed over is not read again until it changes.
        check(world.ask("SELECT COUNT(*) FROM passed WHERE tries >= \(ChatIndex.tries)") == ["2"], "search: a record that is no chat is remembered: \(world.ask("SELECT key, tries FROM passed"))")
        try world.claude(2, [.person("repairedword"), .model("ok")], time: 1_797_600_000)
        index.look(world.folders, views: [])
        await index.settled()
        check(await world.finds(index, "repairedword") && world.ask("SELECT COUNT(*) FROM passed") == ["1"], "search: and read when it is one after all")
        index.stop()
        // A record that the app went down with, again and again, is passed over the next time.
        try world.claude(12, [.person("crashword"), .model("ok")])
        let folders = ChatRecords.Folders(world.folders), stamp = ChatRecords.survey(folders, views: [], places: world.places).records.first { $0.session == SearchWorld.id(12) }?.stamp ?? ""
        _ = world.ask("INSERT INTO passed VALUES('claude/\(SearchWorld.id(12))', '\(stamp)', \(ChatIndex.tries))")
        try world.claude(13, [.person("nextword"), .model("ok")])
        let again = await world.filled()
        let next = await world.finds(again, "nextword")
        check(await !world.finds(again, "crashword") && next, "search: a record that ended the app three times is passed over, and the ones after it are read")
        again.stop()
    }

    private static func searchMany(_ temp: URL) async throws {
        let world = try SearchWorld(temp, "many"), total = 2000
        for number in 0 ..< total { try world.claude(number, [.person("record \(number) numbered\(number)word"), .model("sharedword")], time: 1_797_000_000 + Double(number)) }
        let seen = Shared<[Int]>([])
        let index = world.made { standing in if standing.of > 0, !standing.made { seen.update { $0.append(standing.done) } } }
        index.look(world.folders, views: [], make: true)
        await index.settled()
        check(index.standing.chats == total && index.standing.of == total && index.standing.done == total, "search: two thousand records are all in: \(index.standing)")
        check(seen.get() == seen.get().sorted() && Set(seen.get()).count > total / 2, "search: and how far it is goes up one by one")
        let answer = await index.find("sharedword", in: world.folders, most: 5)
        check(answer?.chats == total && answer?.hits.count == 5 && answer?.hits.map(\.session) == (0 ..< 5).map { SearchWorld.id(total - 1 - $0) }, "search: as good ones come newest first, and the row under them knows how many there are")
        // Nothing changed: nothing is read again.
        let before = world.ask("SELECT MAX(id), COUNT(*) FROM turn")
        index.look(world.folders, views: [])
        await index.settled()
        check(world.ask("SELECT MAX(id), COUNT(*) FROM turn") == before && index.standing.done == total, "search: a second look reads none of them again")
        // A word that was said more often than is weighed as one types: the rows say so, and Show All goes through all.
        func record(_ session: String, _ time: Double) -> ChatRecord { ChatRecord(harness: "claude", session: session, stamp: "1", time: Date(timeIntervalSince1970: time), folder: world.shop) }
        let often = (0 ..< ChatIndex.weighed).map { ChatPiece(place: "b\($0)", who: .model, text: "oftenword", time: Date(timeIntervalSince1970: 1_797_300_000 + Double($0))) }
        check(await index.put([(record("often", 1_797_310_000), "Often", often), (record("once", 1_797_200_000), "Once", [ChatPiece(place: "b", who: .model, text: "oftenword", time: Date(timeIntervalSince1970: 1_797_200_000))])]),
              "search: a chat that says a word \(ChatIndex.weighed) times, and an older one")
        let quick = await index.find("oftenword", in: world.folders), whole = await index.find("oftenword", in: world.folders, most: ChatSearch.many, all: true)
        check(quick?.capped == true && quick?.chats == 1 && whole?.capped == false && whole?.hits.map(\.session) == ["often", "once"] && answer?.capped == false, "search: Show All finds the older one too, and the rows do not claim a number")
        index.stop()
    }

    // MARK: Waiting, stopping, going on

    private static func searchWaits(_ temp: URL) async throws {
        let world = try SearchWorld(temp, "waits")
        for number in 0 ..< 12 { try world.claude(number, [.person("word\(number)"), .model("ok")]) }
        let holder = Shared<ChatIndex?>(nil), stops = Shared<Int>(3)
        let index = world.made { standing in if standing.done == stops.get(), standing.of > 0 { holder.get()?.hold(true) } }
        holder.set(index)
        index.hold(true)
        index.look(world.folders, views: [], make: true)
        await index.settled()
        check(ChatIndex.there(world.index) && index.standing.chats == 0, "search: a yes while a chat works makes the index, and reads nothing yet")
        index.hold(false)
        await index.settled()
        check(index.standing.chats == 3 && !index.standing.made && index.standing.done == 3 && index.standing.of == 12, "search: when a chat begins to work, reading stops after the conversation it is at: \(index.standing)")
        check(await world.sessions(index, "word").count == 3, "search: what was read so far is found already")
        stops.set(-1)
        index.hold(false)
        await index.settled()
        check(index.standing.chats == 12 && index.standing.made, "search: and goes on when none works")
        holder.set(nil)
        index.stop()
        // Quitting in the middle, and the next start.
        let second = try SearchWorld(temp, "quits")
        for number in 0 ..< 12 { try second.claude(number, [.person("word\(number)"), .model("ok")]) }
        let quits = Shared<ChatIndex?>(nil)
        let first = second.made { standing in if standing.done == 5 { quits.get()?.stop(within: 0) } }
        quits.set(first)
        first.look(second.folders, views: [], make: true)
        await first.settled()
        quits.set(nil)
        let kept = second.ask("SELECT COUNT(*) FROM chat"), whole = second.ask("SELECT COUNT(*) FROM turn")
        check(kept == ["5"] && whole == ["10"], "search: quitting in the middle leaves whole conversations: \(kept) \(whole)")
        let steps = Shared<[Int]>([]), next = second.made { standing in steps.update { $0.append(standing.done) } }
        next.wake()
        await next.settled()
        check(next.standing.chats == 5 && !next.standing.made, "search: the next start finds them")
        next.look(second.folders, views: [])
        await next.settled()
        check(next.standing.chats == 12 && next.standing.made && steps.get().first { $0 > 0 } == 5, "search: and goes on where it was, without the ones it has: \(steps.get())")
        next.stop()
    }

    // MARK: When something is wrong

    private static func searchTrouble(_ temp: URL) async throws {
        let world = try SearchWorld(temp, "trouble"), file = world.index.appendingPathComponent(ChatIndex.name)
        for number in 0 ..< 40 { try world.claude(number, [.person("word\(number) " + String(repeating: "filling words here ", count: 60)), .model("replyword")]) }
        await world.filled().stop()
        // Another version's layout, newer or older: made again, and what it had is not carried over.
        for number in [1, 9999] {
            _ = world.ask("INSERT INTO turn VALUES(77, 77, 0, 0, 'x', 'strangerword')")
            _ = world.ask("PRAGMA user_version = \(number)")
            let index = world.made()
            index.wake()
            await index.settled()
            check(index.standing.chats == 0 && !index.standing.made && index.standing.trouble == nil && world.left(of: ["strangerword"]) == 0, "search: an index of another version's (\(number)) is made again, not read")
            index.look(world.folders, views: [])
            await index.settled()
            check(await world.sessions(index, "word7") == [SearchWorld.id(7)] && index.standing.made, "search: from the records")
            index.stop()
        }
        // A damaged file: its head, its middle, cut off.
        let sound = try Data(contentsOf: file)
        for (name, damage) in [("its head", { (data: inout Data) in data.replaceSubrange(0 ..< 200, with: Data(repeating: 0x41, count: 200)) }),
                               ("its middle", { data in data.replaceSubrange(4096 ..< data.count, with: Data(repeating: 0x5A, count: data.count - 4096)) }),
                               ("its end", { data in data = data.prefix(data.count / 3) })] as [(String, (inout Data) -> Void)] {
            var data = sound
            damage(&data)
            for ending in ["-wal", "-shm"] { try? fm.removeItem(atPath: file.path + ending) }
            try data.write(to: file)
            let index = world.made()
            index.wake()
            _ = await index.find("word7", in: world.folders)
            index.look(world.folders, views: [])
            await index.settled()
            // A cut file may only show it when the part that is gone is asked for.
            if index.standing.trouble == nil { for number in 0 ..< 40 { _ = await index.find("word\(number)", in: world.folders) }; await index.settled() }
            check(index.standing.trouble == .damaged, "search: a file with damage to \(name) is said to be damaged: \(index.standing)")
            check(await index.find("word7", in: world.folders)?.hits.isEmpty != false, "search: and answers nothing false")
            index.remake(world.folders, views: [])
            await index.settled()
            check(await world.sessions(index, "word7") == [SearchWorld.id(7)] && index.standing.trouble == nil && index.standing.chats == 40, "search: Make It Again makes it from the records")
            index.stop()
        }
        // A link in the file's place is not followed: the empty file it points to gets no tables.
        let linked = try SearchWorld(temp, "linked"), other = linked.root.appendingPathComponent("other")
        try linked.claude(1, [.person("couponword"), .model("ok")])
        try linked.write(other, "")
        try fm.createDirectory(at: linked.index, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linked.index.appendingPathComponent(ChatIndex.name), withDestinationURL: other)
        let through = linked.made()
        through.look(linked.folders, views: [])
        await through.settled()
        let refused = through.standing.trouble
        through.remake(linked.folders, views: [])
        await through.settled()
        let own = Histories.stamp(other)?.size == 0
        check(refused == .damaged && own && through.standing.chats == 1, "search: a link in the file's place is refused, and made again it is a file of its own: \(String(describing: refused)) \(own) \(through.standing)")
        through.stop()
        // Little room on the disk: it waits, and goes on when there is room.
        let small = try SearchWorld(temp, "disk"), room = Shared<Int64>(.max), fills = Shared(true)
        for number in 0 ..< 10 { try small.claude(number, [.person("word\(number)"), .model("ok")]) }
        let index = small.made(told: { standing in if standing.done == 4, standing.of > 0, fills.get() { room.set(1 << 30) } }, free: { _ in room.get() })
        index.look(small.folders, views: [], make: true)
        await index.settled()
        check(index.standing.trouble == .lowDisk && index.standing.chats == 4 && !index.standing.made, "search: with less than 2 GB free nothing more is added: \(index.standing)")
        check(await small.sessions(index, "word").count == 4, "search: what is there is still found")
        fills.set(false)
        room.set(.max)
        index.look(small.folders, views: [])
        await index.settled()
        check(index.standing.trouble == nil && index.standing.chats == 10 && index.standing.made, "search: and it goes on when there is room: \(index.standing)")
        index.stop()
        // A disk that is full in the middle of a conversation: none is in by half.
        let full = try SearchWorld(temp, "full")
        var words = SearchWords(5)
        for number in 0 ..< 30 { try full.claude(number, (0 ..< 10).flatMap { _ in [SearchWorld.Line.person(words.words(40).joined(separator: " ")), .model("ok")] }) }
        let tight = full.made(pages: 60)
        tight.look(full.folders, views: [], make: true)
        await tight.settled()
        let counts = full.ask("SELECT COUNT(*) FROM turn GROUP BY chat")
        check(tight.standing.trouble == .lowDisk && !counts.isEmpty && counts.count < 30 && counts.allSatisfy { $0 == "20" }, "search: a full disk leaves whole conversations and says so: \(tight.standing), \(counts)")
        tight.stop()
        let roomy = await full.filled()
        check(roomy.standing.chats == 30 && roomy.standing.trouble == nil && full.ask("SELECT COUNT(*) FROM turn") == ["600"], "search: and all are in once there is room")
        roomy.stop()
    }

    // MARK: Two copies of the app

    private static func searchTwo(_ temp: URL) async throws {
        let world = try SearchWorld(temp, "two")
        try world.claude(1, [.person("firstword"), .model("ok")])
        let one = await world.filled(), two = world.made()
        two.wake()
        await two.settled()
        check(await world.finds(two, "firstword") && two.standing.chats == 1, "search: another copy of the app answers from the same index")
        // While one copy is at it the other does not write.
        let lock = Darwin.open(world.index.appendingPathComponent("lock").path, O_RDWR | O_CREAT, 0o600)
        check(lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) == 0, "search: when nothing is to be done the lock is free")
        try world.claude(2, [.person("secondword"), .model("ok")])
        two.look(world.folders, views: [])
        await two.settled()
        check(await !world.finds(two, "secondword") && two.standing.trouble == nil, "search: while another copy makes the index this one only answers")
        close(lock)
        two.look(world.folders, views: [])
        await two.settled()
        let other = await world.finds(one, "secondword")
        check(await world.finds(two, "secondword") && other, "search: and what one of them puts in both find")
        // One deletes it: the other lets go of it and makes none.
        let held = Darwin.open(world.index.appendingPathComponent(ChatIndex.name).path, O_RDONLY)
        check(await one.delete() && !fm.fileExists(atPath: world.index.path), "search: one copy deletes it")
        check(held >= 0 && lseek(held, 0, SEEK_END) == 0, "search: and a file that another copy still has open is empty")
        close(held)
        check(await two.find("firstword", in: world.folders)?.hits.isEmpty == true, "search: the other finds nothing any more")
        two.look(world.folders, views: [])
        await two.settled()
        check(two.standing.trouble == .gone && !fm.fileExists(atPath: world.index.path), "search: and does not make it again by itself: \(two.standing)")
        // Turned on again in one copy, the other takes it up.
        let three = await world.filled()
        two.look(world.folders, views: [])
        await two.settled()
        check(await world.finds(two, "firstword") && two.standing.trouble == nil, "search: made again by one copy, it is there for the other")
        // Made anew while the other has the old one open.
        _ = await three.delete()
        let four = await world.filled()
        check(await world.finds(two, "secondword"), "search: also when it was made anew in between")
        two.stop()
        four.stop()
    }

    // MARK: Deleted is deleted

    private static func searchDeleted(_ temp: URL) async throws {
        // One chat of many leaves the index: none of its words stays anywhere in its files. FTS5 keeps a word that
        // begins a page of its lists in a table of its own, so many words and several sets of them are tried.
        for seed in 1 ... 6 as ClosedRange<UInt64> {
            let world = try SearchWorld(temp, "bytes\(seed)")
            var words = SearchWords(seed)
            let gone = words.words(3000), stays = words.words(3000)
            func pieces(_ words: [String]) -> [ChatPiece] {
                stride(from: 0, to: words.count, by: 30).map { ChatPiece(place: "b\($0)", who: .model, text: words[$0 ..< min($0 + 30, words.count)].joined(separator: " "), time: Date(timeIntervalSince1970: 1_797_000_000 + Double($0))) }
            }
            let index = world.made()
            index.look([], views: [], make: true)
            await index.settled()
            func record(_ session: String) -> ChatRecord { ChatRecord(harness: "claude", session: session, stamp: "1", time: Date(timeIntervalSince1970: 1_797_000_000), folder: world.shop) }
            check(await index.put([(record("goes"), "Goes", pieces(gone)), (record("stays"), "Stays", pieces(stays))]), "search: two chats of 3,000 words each go in")
            _ = await index.find(gone[0], in: world.folders)
            check(world.left(of: gone) == gone.count && world.left(of: stays) == stays.count, "search: all their words are in the files' bytes")
            index.forget(harness: "claude", session: "goes")
            await index.settled()
            let left = world.left(of: gone), kept = world.left(of: stays)
            let log = Histories.stamp(world.index.appendingPathComponent(ChatIndex.name + "-wal"))?.size
            check(log == 0, "search: the log, which had them as they went in, is empty: \(log ?? -1)")
            check(left == 0 && kept == stays.count, "search: once one is taken out none of its words is in the files, the log or the memory file (set \(seed)): \(left) left, \(kept) of the other's")
            let taken = await world.finds(index, gone[1234])
            check(await world.sessions(index, stays[1234]) == ["stays"] && !taken, "search: and the other is found as before")
            // The app went before it had cleaned up: the next look does it.
            if seed == 1 {
                check(await index.put([(record("goes"), "Goes", pieces(gone))]), "search: put in again")
                index.stop()
                _ = world.ask("DELETE FROM turn WHERE chat = (SELECT id FROM chat WHERE session = 'goes')")
                _ = world.ask("INSERT OR REPLACE INTO meta VALUES('owed', 1)")
                let next = world.made()
                next.look([world.shop], views: [])
                await next.settled()
                check(world.ask("SELECT COUNT(*) FROM meta WHERE name = 'owed'") == ["0"], "search: what was still to be cleaned up is cleaned up with the next look")
                next.stop()
            } else {
                let file = Darwin.open(world.index.appendingPathComponent(ChatIndex.name).path, O_RDONLY), log = Darwin.open(world.index.appendingPathComponent(ChatIndex.name + "-wal").path, O_RDONLY)
                check(await index.delete(), "search: deleting it takes the folder away")
                check(!fm.fileExists(atPath: world.index.path) && lseek(file, 0, SEEK_END) == 0 && (log < 0 || lseek(log, 0, SEEK_END) == 0), "search: and what was open of it is empty")
                close(file)
                if log >= 0 { close(log) }
            }
        }
        // Deleting while it is being made.
        let world = try SearchWorld(temp, "making")
        for number in 0 ..< 200 { try world.claude(number, [.person("word\(number)"), .model("ok")]) }
        let index = world.made()
        index.look(world.folders, views: [], make: true)
        check(await index.delete() && !fm.fileExists(atPath: world.index.path), "search: it can be deleted while it is being made")
        index.look(world.folders, views: [], make: true)
        await index.settled()
        check(!fm.fileExists(atPath: world.index.path), "search: and is not made again by what was still to be done")
    }

    // MARK: The feature

    /// Waits for what comes over the main queue. The limit only ends a check that has failed.
    private static func searchUntil(_ seconds: Int = 60, _ done: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while !done() {
            if ContinuousClock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(3))
        }
        return true
    }

    private static func searchState(_ temp: URL) async throws {
        let world = try SearchWorld(temp, "state")
        for number in 0 ..< 8 { try world.claude(number, [.person("coupon number\(number)word"), .model("ok")], time: 1_797_400_000 + Double(number)) }
        guard let defaults = LooseDefaults(suiteName: nil) else { return check(false, "search: settings for the checks") }
        let listed = Shared([world.shop, world.notes]), named = Shared("coupon")
        func made() -> ChatSearch {
            ChatSearch(folder: world.index, places: world.places, defaults: defaults, pause: .zero, free: { _ in .max }, source: .init(folders: { listed.get() }, views: { [] }, named: { $0 == named.get() }))
        }
        let search = made()
        search.begin()
        search.type("coupon")
        check(!search.on && search.below == .offer && search.hits.isEmpty && !fm.fileExists(atPath: world.index.path), "search: off at first: the sidebar only offers it, and nothing is made")
        search.type("")
        check(search.below == .nothing, "search: and only while something is looked for")
        let missing = ChatSearch(folder: nil, places: world.places, defaults: defaults), homeless = ChatSearch(folder: world.index, places: nil, defaults: defaults)
        for one in [missing, homeless] { one.begin(); one.type("coupon"); one.turnOn(); one.look() }
        check(!missing.available && !homeless.available && !missing.on && !homeless.on && homeless.below == .nothing && !fm.fileExists(atPath: world.index.path), "search: without a place for everything there is no search, and nothing falls back to one")
        // Yes.
        search.type("coupon")
        search.turnOn()
        check(search.on && search.below == .chats, "search: after the yes it is on")
        check(await searchUntil { search.standing.made && search.answer?.chats == 8 || !search.on }, "search: the index is made, or it is off again")
        check(search.on, "search: a yes stays a yes: the index is not taken for one that was deleted before it is made")
        check(await searchUntil { search.answer?.chats == 8 }, "search: and what was typed is answered as the chats are read, without another key: \(search.standing)")
        check(search.hits.count == ChatSearch.few && search.making == nil, "search: five rows, the best first")
        check(search.chosen == nil, "search: where a project has the words in its name, Return stays the project's")
        // The keys.
        let ids = search.hits.map(\.id)
        check(!search.move(-1) && search.chosen == nil && search.move(1) && search.chosen == ids[0] && search.move(1) && search.chosen == ids[1] && search.move(-1) && search.chosen == ids[0]
              && !search.move(-1) && search.chosen == nil, "search: the arrows go into the rows and out of them again")
        for _ in 0 ..< 9 { _ = search.move(1) }
        check(search.chosen == ids[4] && search.hit?.id == ids[4], "search: and stay at the last")
        await search.showAll()
        check(search.all?.hits.count == 8 && search.chosen == ids[4], "search: Show All has them all, at the same row")
        search.closeAll()
        // Quick typing: the last wins.
        for text in ["n", "nu", "num", "number3", "number5word"] { search.type(text) }
        await search.settled()
        check(search.answer?.typed == "number5word" && search.hits.map(\.session) == [SearchWorld.id(5)], "search: the last one typed wins")
        check(search.chosen == search.hits.first?.id, "search: and its first row is the one Return opens, as no project has that name")
        check(!search.move(-1) && search.chosen == nil, "search: up from it to the projects")
        search.type("x")
        check(search.below == .nothing && search.answer == nil, "search: a single letter looks for nothing")
        search.type("  number5word ")
        await search.settled()
        check(search.typed == "number5word" && search.hits.count == 1, "search: space around the words does not matter")
        // A row whose chat is gone.
        guard let hit = search.hits.first else { return check(false, "search: a row to open") }
        check(await search.stillThere(hit), "search: a chat that is there is opened")
        try fm.removeItem(at: world.transcript(5, world.shop))
        check(await !search.stillThere(hit) && search.hits.isEmpty && search.answer?.chats == 0, "search: one that is gone is not, and its row goes")
        await search.rested()
        check(world.left(of: ["number5word"]) == 0, "search: with its words")
        // A chat works.
        search.hold(true)
        try world.claude(20, [.person("coupon latecomerword"), .model("ok")])
        listed.set([world.shop])
        search.type("")
        search.type("latecomerword")
        await search.rested()
        await search.settled()
        check(search.hits.isEmpty, "search: while a chat works no record is read")
        search.hold(false)
        await search.rested()
        check(await searchUntil { search.hits.count == 1 }, "search: afterwards the rows that are shown are brought up to date")
        // Another start.
        search.quit()
        try world.claude(21, [.person("coupon absentword"), .model("ok")])
        let next = made()
        next.begin()
        check(next.on, "search: it is on after another start")
        await next.rested()
        check(await searchUntil { next.standing.chats == 9 }, "search: and takes in what was said without the app: \(next.standing)")
        check(ChatSearchSetting.counts(next.standing) == "9 chats, less than 1 MB.", "search: Settings says how much it holds: \(ChatSearchSetting.counts(next.standing) ?? "nil")")
        // Another copy deletes it.
        check(ChatIndex.wipe(world.index), "search: deleted by another copy")
        next.look()
        check(await searchUntil { !next.on } && next.answer == nil && !fm.fileExists(atPath: world.index.path), "search: it is off here too then")
        // On and off.
        next.turnOn()
        await next.rested()
        await next.turnOff()
        check(!next.on && !next.stuck && next.standing == ChatIndex.Standing() && !fm.fileExists(atPath: world.index.path), "search: switched off, the index is deleted")
        // An index that cannot be deleted is not said to be.
        next.turnOn()
        await next.rested()
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: world.index.deletingLastPathComponent().path)
        await next.turnOff()
        let stuck = next.on && next.stuck
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: world.index.deletingLastPathComponent().path)
        check(stuck, "search: an index that could not be deleted stays on, and says so")
        await next.turnOff()
        check(!next.on && !next.stuck, "search: until it can be")
        next.type("coupon")
        next.dismiss()
        check(next.below == .nothing && !made().offered, "search: ✕ puts the offer away for good")
    }

    // MARK: The place in the chat

    private static func searchPlace(_ temp: URL) throws {
        func turn(_ id: String, _ asked: String, _ said: String, tag: String = "") -> ChatTurn {
            ChatTurn(id: tag + id, items: [ChatItem(id: tag + id + "-u", content: .user(ChatUserMessage(text: asked))), ChatItem(id: tag + id + "-a", content: .assistant(ChatText(text: said, streaming: false)))], stop: .endTurn)
        }
        func blocks(_ turns: [ChatTurn]) -> [ChatBlock] { ChatBlock.placed(turns, folder: "/p").map(\.block) }
        let turns = [turn("1", "Look at the coupon", "The coupon has expired."), turn("2", "Yes", "Done."), turn("3", "Yes", "The coupon is fine, coupon.")]
        let pieces = ChatPiece.pieces(of: turns, folder: "/p"), now = blocks(turns), query = "coupon", matches = ChatFinding.matches(now, query)
        func spot(_ at: Int) -> ChatSpot { ChatSpot(block: pieces[at].place, at: at, text: ChatSpot.start(of: pieces[at].text)) }
        let third = ChatFinding.spot(spot(5), in: now, matches: matches)
        check(third?.block == "3-a" && third?.match == 2 && matches[2].block == "3-a" && matches[2].index == 0, "search: a place is found by its block, with the find bar's match that is in it")
        // The same chat open since before: its blocks have other names.
        let other = blocks([turn("1", "Look at the coupon", "The coupon has expired.", tag: "x"), turn("2", "Yes", "Done.", tag: "x"), turn("3", "Yes", "The coupon is fine, coupon.", tag: "x")])
        check(ChatFinding.spot(spot(5), in: other, matches: ChatFinding.matches(other, query))?.block == "x3-a", "search: by its words when the blocks are named differently")
        check(ChatFinding.spot(spot(2), in: other, matches: [])?.block == "x2-u" && ChatFinding.spot(spot(4), in: other, matches: [])?.block == "x3-u", "search: and of the same words twice the one at its place")
        check(ChatFinding.spot(spot(5), in: blocks([turns[1]]), matches: []) == nil && ChatFinding.spot(spot(5), in: [], matches: []) == nil, "search: a place that is not there any more is none")
        var file = spot(3)
        (file.files, file.text) = (true, "src/a.ts")
        check(ChatFinding.spot(file, in: now, matches: matches)?.block == "2-a" && ChatFinding.spot(file, in: now, matches: matches)?.match == 2, "search: a changed file is a place without a match, and the find bar goes on from there")
        // A secret in the piece: what comes before it is enough to find it.
        let key = "sk-ant-" + "REDACTED", secret = [turn("1", "Hello", "Set it with \(key) now")]
        let piece = ChatPiece.pieces(of: secret, folder: "/p")[1]
        check(ChatSpot.start(of: piece.text) == "Set it with " && ChatFinding.spot(ChatSpot(block: "gone", at: 1, text: ChatSpot.start(of: piece.text)), in: blocks(secret), matches: [])?.block == "1-a", "search: a piece with a secret left out is found by what comes before it")
    }

    private static func searchShown() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Ljubljana") ?? .gmt
        let now = Date(timeIntervalSince1970: 1_797_854_400)
        func day(_ back: Double) -> String { ChatHitRow.day(now.addingTimeInterval(-back * 86_400), now: now, calendar: calendar) }
        check([day(0), day(-0.1), day(1), day(9), day(400)] == ["today", "today", "yesterday", "Dec 12", "Nov 16, 2025"], "search: the days of the rows: \([day(0), day(-0.1), day(1), day(9), day(400)])")
        var hit = ChatHit(harness: "claude", session: "x", folder: "/p", title: "T", time: now, place: ChatSpot(block: "b"))
        hit.who = .person
        check(ChatHitRow(hit: hit, project: "coffee-store", now: now).detail == "coffee-store · Claude · today" && ChatHitRow(hit: hit, project: "coffee-store", available: false, now: now).detail == "coffee-store · The folder is gone",
              "search: under a row: the project, the harness and the day, or that the folder is gone")
        check(ChatSearchSetting.counts(ChatIndex.Standing(chats: 1930, bytes: 107_000_000)) == "1,930 chats, 107 MB." && ChatSearchSetting.counts(ChatIndex.Standing(chats: 1, bytes: 2_400_000)) == "1 chat, 2 MB."
              && ChatSearchSetting.counts(ChatIndex.Standing()) == nil, "search: how much it holds, in words")
        // The offer has all of its words in a sidebar as narrow as it can be: on two lines, not cut off.
        guard let defaults = LooseDefaults(suiteName: nil) else { return check(false, "search: settings for the offer") }
        let off = ChatSearch(folder: nil, places: nil, defaults: defaults)
        func tall(_ width: CGFloat) -> CGFloat { NSHostingView(rootView: ChatSearchOffer(search: off).frame(width: width)).fittingSize.height }
        check(tall(SidebarRoom.sidebar.least - 36) > tall(400) + 8, "search: where the sidebar is narrow the offer's button is under its words: \(tall(SidebarRoom.sidebar.least - 36)), \(tall(400))")
        check(ChatHit.tag("claude/x") == "said:claude/x" && !ChatHit.tag("a").hasPrefix("/"), "search: a row's name in the sidebar's list is no project's")
    }

    // MARK: In the window

    /// A view in a window that is never shown.
    private static func searchHost(_ content: some View, _ size: CGSize) -> (view: NSView, window: NSWindow) {
        let host = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return (host, window)
    }
    private static func searchClose(_ window: NSWindow) {
        window.contentView = nil
        window.close()
    }
    private static func searchView<Kind: NSView>(in view: NSView, _ kind: Kind.Type) -> Kind? {
        (view as? Kind) ?? view.subviews.lazy.compactMap { searchView(in: $0, kind) }.first
    }
    /// The words a view shows, as VoiceOver has them, once they are there.
    private static func searchTexts(_ host: (view: NSView, window: NSWindow), _ ready: ([String]) -> Bool = { !$0.isEmpty }) async -> [String] {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        var texts: [String] = []
        _ = await searchUntil(20) {
            host.view.layoutSubtreeIfNeeded()
            texts = elements(host.window).map(\.text).filter { !$0.isEmpty }
            return ready(texts)
        }
        return texts
    }

    /// The search beside the projects of a window: its keys, a chat opened at the place, a turn's end, and the reset.
    private static func searchWindow(_ temp: URL) async throws {
        let world = try SearchWorld(temp, "window"), places = world.places
        for number in 0 ..< 3 {
            try world.claude(number, [.person("Look at the door"), .model("Nothing there."), .person("And now?"), .model("The gatewayword of the shop, \(number).")],
                             time: 1_797_400_000 + Double(number) * 100)
        }
        guard let defaults = LooseDefaults(suiteName: nil) else { return check(false, "search: settings for the window's checks") }
        let store = Store(world.root.appendingPathComponent("settings"))
        try fm.createDirectory(at: store.dir, withIntermediateDirectories: true)
        try store.record(world.shop, time: 1000, limit: 50)
        try store.record(world.notes, time: 900, limit: 50)
        let old = world.root.path + "/Projects/old"
        try fm.createDirectory(atPath: old, withIntermediateDirectories: true)
        try store.record(old, time: 800, limit: 50)
        try world.claude(9, [.person("Hello"), .model("The leftoverword.")], in: old, time: 1_797_100_000)
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in result }, services: inert)
        state.catalog = result
        state.quit = {}
        // Every place that a chat's turns are read from is handed in, and nothing can start.
        let terminals = state.terminals, started = Shared(0)
        terminals.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in })
        terminals.chatMode.engine = { _, _ in started.update { $0 += 1 }; throw ChatEngineError.unsupported("start in a check") }
        terminals.chatMode.history = { harness, folder, session in
            harness == "claude" ? ChatHistory.read(harness: harness, folder: folder, session: session, claude: places.claude, codex: places.codex, pictures: nil) : nil
        }
        terminals.chatMode.recorded = { harness, folder, session in ChatSurface.recorded(harness: harness, folder: folder, session: session, claude: places.claude) }
        state.reload()
        await state.settled()
        check(!state.inside.available, "search: a window of the checks has no records to look in until they are handed in")
        state.inside = ChatSearch(folder: world.index, places: places, defaults: defaults, pause: .zero, free: { _ in .max })
        state.beginSearch()
        func press(_ code: UInt16) -> Bool {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                               characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) else { return false }
            return state.key(event, focus: .text)
        }
        let down: UInt16 = 125, up: UInt16 = 126, enter: UInt16 = 36, inside = state.inside
        state.searching = true
        state.search = "shop"
        check(inside.below == .offer && state.listSelection == world.shop && !fm.fileExists(atPath: world.index.path), "search: the window's search offers it, and makes nothing by itself")
        inside.turnOn()
        check(await searchUntil { inside.standing.made && inside.hits.count == 3 }, "search: with a yes the chats of the window's projects are found")

        // The arrows. A project has the word in its name, so the keyboard begins there.
        check(inside.chosen == nil && state.listSelection == world.shop, "search: a project with the word in its name stays selected")
        let tags = inside.hits.map(\.tag)
        check(press(down) && state.listSelection == tags[0] && press(down) && state.listSelection == tags[1] && press(up) && state.listSelection == tags[0],
              "search: down from the last project goes into the rows of In Chats")
        check(press(up) && inside.chosen == nil && state.listSelection == world.shop, "search: up from the first goes back to the projects")
        // What the sidebar draws: a ground behind the row that Return opens, and behind no other. Its list draws no selection.
        let sidebar = searchHost(SidebarList(state: state, selection: Binding(get: { state.listSelection }, set: { _ in })), CGSize(width: SidebarRoom.sidebar.ideal, height: 420))
        func grounds() -> [Int] {
            sidebar.view.layoutSubtreeIfNeeded()
            guard let list = searchView(in: sidebar.view, NSOutlineView.self), let rep = list.bitmapImageRepForCachingDisplay(in: list.bounds) else { return [] }
            list.cacheDisplay(in: list.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / list.bounds.width
            return (0 ..< list.numberOfRows).filter { row in
                let place = list.rect(ofRow: row)
                return (rep.colorAt(x: Int((place.maxX - 20) * scale), y: Int((place.maxY - 4) * scale))?.alphaComponent ?? 0) > 0.05
            }
        }
        var drawn: [[Int]] = []
        for (code, rows) in [(nil, [0]), (down, [2]), (down, [3]), (up, [2]), (up, [0])] as [(UInt16?, [Int])] {
            if let code { _ = press(code) }
            _ = await searchUntil(5) { grounds() == rows }
            drawn.append(grounds())
        }
        check(drawn == [[0], [2], [3], [2], [0]], "search: the row that Return opens is marked in the sidebar, the project or the chat, and no other: \(drawn)")
        searchClose(sidebar.window)
        for _ in 0 ..< 9 { _ = press(down) }
        check(state.listSelection == tags[2], "search: down stops at the last")

        // Return opens the chat at the place. Nothing starts.
        state.search = "gatewayword"
        check(await searchUntil { inside.answer?.typed == "gatewayword" && inside.hits.count == 3 } && inside.chosen == inside.hits[0].id && state.listSelection == inside.hits[0].tag,
              "search: without such a project the first row is Return's")
        let beside = searchHost(ProjectDetail(state: state), CGSize(width: 700, height: 500))
        let page = await searchTexts(beside)
        check(state.selected == nil && page.contains("Found in 3 Chats") && !page.contains("No Matching Projects"), "search: the page beside the list says that it was found: \(page)")
        searchClose(beside.window)
        let hit = inside.hits[0]
        check(press(enter) && !terminals.chats.contains { $0.running }, "search: Return is taken")
        check(await searchUntil { terminals.shown?.conversation?.fromSearch == true }, "search: and opens the chat")
        guard let chat = terminals.shown, let conversation = chat.conversation else { return check(false, "search: a chat that was opened") }
        check(chat.surface == .chat && chat.tool == "claude" && chat.conversationID == hit.session && chat.folder == world.shop && state.path == world.shop,
              "search: in the Chat view and in its project")
        check(await searchUntil { conversation.loaded && !conversation.turns.isEmpty } && conversation.phase == .resting && started.get() == 0 && conversation.find.shown
              && conversation.find.query == "gatewayword", "search: its turns are read, no harness starts, and the find bar has the words")
        let blocks = ChatBlock.placed(conversation.turns, folder: chat.folder).map(\.block)
        let found = conversation.sought.flatMap { ChatFinding.spot($0, in: blocks, matches: ChatFinding.matches(blocks, conversation.find.query)) }
        let there = blocks.first { $0.id == found?.block }.map { ChatPiece.texts($0).joined() } ?? ""
        check(found?.match == 0 && there.hasPrefix("The gatewayword of the shop"), "search: the place is the reply with the word, and the find bar's match in it: \(there)")
        state.open(found: hit)
        state.open(found: hit)
        try await Task.sleep(for: .milliseconds(50))
        check(await searchUntil { terminals.shown === chat } && terminals.chats.count == 1, "search: opened again it is the same chat")

        // The work of a turn that is over is folded: a place in it opens the turn, and one outside leaves it closed.
        let steps = (0 ..< 5).map { SearchWorld.Line.tool(input: "ls \($0)", output: "x") }
        try world.claude(7, [.person("Mend it"), .model("First the midwayword.")] + steps + [.edit(world.shop + "/src/mend.ts"), .model("It is mended now.")], time: 1_797_300_000)
        state.reopen(Chat(id: SearchWorld.id(7), title: "Mend it", time: Date(timeIntervalSince1970: 1_797_300_000), harness: "claude"))
        guard let mended = terminals.shown, mended !== chat, let rest = mended.conversation, await searchUntil(60, { rest.loaded && !rest.turns.isEmpty }) else {
            return check(false, "search: a chat with work in it")
        }
        let said = ChatPiece.pieces(of: rest.turns, folder: world.shop)
        func open(_ words: String) -> (words: String, opened: Bool) {
            rest.folds = ChatFolds()
            guard let piece = said.firstIndex(where: { $0.text.hasPrefix(words) }), let turn = rest.turns.last?.id else { return ("no such piece", false) }
            let at = said[..<piece].filter { $0.who != .files }.count
            let found = rest.open(at: ChatSpot(block: said[piece].place, at: at, text: ChatSpot.start(of: said[piece].text)), matches: [])
            let block = ChatBlock.placed(rest.turns, folder: world.shop).first { $0.id == found?.block }
            return (block.map { ChatPiece.texts($0.block).joined() } ?? "", rest.folds.shows(ChatWork.id(turn), standard: false))
        }
        check(open("First the midwayword.") == ("First the midwayword.", true) && open("It is mended") == ("It is mended now.", false),
              "search: a place in the folded work of a turn opens it: \(open("First the midwayword.")), \(open("It is mended"))")
        terminals.close(mended)
        terminals.show(chat)

        // The column itself, in a window that is never shown: it opens where the words were said, far from the last question,
        // where any other chat opens, and stays where the person scrolls it from there.
        let long = (1 ... 40).map { "Paragraph \($0) of an answer that is longer than any window shows at once, so that its start and its end are far apart." }.joined(separator: "\n\n")
        try world.claude(8, [.person("Where is it?"), .model(long), .person("And there?"), .model("The columnword is in here."), .person("What else?"), .model(long), .person("Thanks"), .model(long)],
                         time: 1_797_200_000)
        state.reopen(Chat(id: SearchWorld.id(8), title: "Where", time: Date(timeIntervalSince1970: 1_797_200_000), harness: "claude"))
        guard let far = terminals.shown, far !== chat, let talk = far.conversation else { return check(false, "search: a long chat") }
        talk.look(for: "columnword", at: ChatSpot(block: "another name", at: 3, text: "The columnword is in here."))
        let (host, window) = searchHost(ChatConversationView(state: state, chat: far, conversation: talk), CGSize(width: 760, height: 620))
        enhancedAccessibility(true)
        /// How far the words are from the window's middle, as a part of its height.
        func off() -> CGFloat? {
            elements(window).first { $0.text.contains("columnword is in here") && $0.frame.height > 0 }.map { ($0.frame.midY - window.frame.midY) / window.frame.height }
        }
        func pass(_ times: Int) async throws { for _ in 0 ..< times { try await Task.sleep(for: .milliseconds(50)); host.layoutSubtreeIfNeeded() } }
        check(await searchUntil { host.layoutSubtreeIfNeeded(); return talk.loaded && talk.sought == nil }, "search: the column takes the place once the turns are there")
        try await pass(24)
        let middle = off()
        check(middle.map { abs($0) < 0.25 } == true, "search: the column shows the words in its middle: \(String(describing: middle))")
        guard let column = searchView(in: host, ChatScrollWatch.Finder.self)?.enclosingScrollView else { return check(false, "search: the column is there") }
        let place = column.contentView.bounds.minY
        column.contentView.scroll(to: NSPoint(x: 0, y: place + 400))
        column.reflectScrolledClipView(column.contentView)
        try await pass(8)
        check(abs(column.contentView.bounds.minY - place - 400) <= 1, "search: and goes where the person scrolls it: \(column.contentView.bounds.minY - place)")
        enhancedAccessibility(false)
        let writes = "Claude Code starts when you send a message", gone = "The folder is gone"
        let under = await searchTexts((host, window)) { texts in
            // To the end of the column, which is longer once what is there has been laid out.
            let end = ChatScrollEnd(column)
            if !texts.contains(writes), end.gap > 1 {
                column.contentView.scroll(to: NSPoint(x: 0, y: end.length - end.room))
                column.reflectScrolledClipView(column.contentView)
            }
            return texts.contains(writes)
        }
        let composer = "Message to Claude Code", field = under.contains(composer)
        check(under.contains(writes) && !under.contains(gone) && field, "search: under it one can write, and is told that nothing runs yet: \(field), \(under.suffix(12)), \(ChatScrollEnd(column).gap)")
        searchClose(window)
        terminals.close(far)

        // A chat of a folder that is not there any more: it can be read, and says why it can't go on.
        try fm.removeItem(atPath: old)
        state.reload()
        await state.settled()
        check(await searchUntil { !state.available(old) }, "search: a project whose folder went")
        state.search = "leftoverword"
        check(await searchUntil { inside.answer?.typed == "leftoverword" && inside.hits.count == 1 } && inside.found == "Found in 1 Chat", "search: its chat is still found")
        if let left = inside.hits.first { state.open(found: left) }
        check(await searchUntil { terminals.shown?.folder == old && terminals.shown?.conversation?.loaded == true }, "search: and opens")
        guard let kept = terminals.shown, let read = kept.conversation else { return check(false, "search: a chat without its folder") }
        let last = searchHost(ChatConversationView(state: state, chat: kept, conversation: read), CGSize(width: 760, height: 620))
        let told = await searchTexts(last) { $0.contains(gone) }
        check(told.contains(gone) && told.contains { $0.contains("The leftoverword.") } && !told.contains(writes) && !told.contains(composer) && told.contains("Look Again"),
              "search: it is there to be read, and in the composer's place stands that the folder is gone: \(told)")
        searchClose(last.window)
        terminals.close(kept)
        state.search = "gatewayword"
        check(await searchUntil { inside.answer?.typed == "gatewayword" && inside.hits.count == 3 }, "search: the rows from before")
        terminals.show(chat)

        // A chat that is gone.
        guard let lost = inside.hits.last else { return check(false, "search: a last row") }
        try fm.removeItem(at: places.claude.appendingPathComponent(Sessions.folderName(world.shop)).appendingPathComponent(lost.session + ".jsonl"))
        state.open(found: lost)
        check(await searchUntil { inside.hits.count == 2 } && terminals.chats.count == 1 && terminals.shown === chat, "search: a chat that is gone does not open, and its row goes")

        // What a turn said is found once it has ended, without a look at all the records.
        state.search = "afterwardsword"
        await inside.rested()
        await inside.settled()
        check(inside.hits.isEmpty, "search: what was not said yet is not found")
        let more = SearchWorld.claude(hit.session, [.person("One more"), .model("An afterwardsword.")], from: 4, time: 1_797_500_000)
        try SearchWorld.add(more.joined(separator: "\n") + "\n", to: places.claude.appendingPathComponent(Sessions.folderName(world.shop)).appendingPathComponent(hit.session + ".jsonl"))
        terminals.turned(chat)
        await inside.rested()
        state.search = ""
        state.search = "afterwardsword"
        await inside.settled()
        check(inside.hits.map(\.session) == [hit.session], "search: a turn's words are found once it has ended")

        // ← and → belong to the projects above: the shop has a chat under it now. While something is looked for every project
        // shows open, and one that ← folds is folded once the search is over.
        state.search = "shop"
        check(await searchUntil { inside.answer?.typed == "shop" && !inside.hits.isEmpty }, "search: the rows for the project's name")
        terminals.show(nil)
        inside.chosen = inside.hits.first?.id
        check(!state.step(left: true, every: false) && !state.step(left: true, every: true) && state.folded.isEmpty, "search: ← on a row of In Chats folds no project")
        inside.chosen = nil
        check(state.listSelection == world.shop && state.step(left: true, every: false) && state.folded == [world.shop], "search: on the project it does")
        state.fold(world.shop, false)

        // While a chat works nothing is read.
        let busy = OpenChat.still(folder: world.notes, model: large, phase: .running, activity: .working)
        terminals.add(busy)
        check(await searchUntil { inside.working }, "search: the index waits while a chat of the window works")
        terminals.close(busy)
        check(await searchUntil { !inside.working }, "search: and goes on when none does")

        // Reset to Defaults.
        check(inside.on && fm.fileExists(atPath: world.index.path), "search: it is on before the reset")
        state.resetSettings()
        check(await searchUntil { !inside.on } && !fm.fileExists(atPath: world.index.path) && state.settingsNotice.isEmpty, "search: Reset to Defaults switches it off and deletes the index")
        await state.settled()
        for chat in terminals.chats { terminals.close(chat) }
        inside.quit()
    }
}
