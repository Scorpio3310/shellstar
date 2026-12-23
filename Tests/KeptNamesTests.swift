import Foundation
import SQLite3

// Whether a chat is found again: every harness the app can read, in folders whose names have signs that each harness writes
// in a way of its own. The harnesses' ways are written down here once more, apart from the app's code. Those that name a
// folder by the project's path write from inside the fence that the app starts them under, where a wrong name is refused.

extension Tests {
    /// A project's folder: its path as the app has it, and as a process in it reads it, which is how it stands on the disk.
    private struct NamedFolder {
        var what: String
        var path: String
        var own = ""
    }

    /// Claude Code and Qwen Code: every UTF-16 unit but an ASCII letter or digit is a hyphen, so an emoji is two. Claude Code
    /// 2.1.353 composes the name first, cuts it at 200 and adds a hash: a path of 201 signs ended in "-cdzvp". Qwen Code
    /// 0.30.3 takes the name as it stands on the disk. Tried in the VM, on 22 December 2026.
    private static func hyphens(_ path: String) -> String {
        path.utf16.map { unit in
            switch unit { case 48 ... 57, 65 ... 90, 97 ... 122: String(UnicodeScalar(UInt8(unit))); default: "-" }
        }.joined()
    }
    /// Pi 1.10.0: `--${cwd.replace(/^[/\\]/, "").replace(/[/\\:]/g, "-")}--`.
    private static func pis(_ path: String) -> String { "--" + slashes(path.dropFirst()) + "--" }
    private static func slashes(_ path: Substring) -> String { String(path.map { "/\\:".contains($0) ? "-" : $0 }) }

    private static func line(_ object: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self) + "\n"
    }
    private static func piSaid(_ id: String, _ folder: String) -> String {
        line(["type": "session", "version": 3, "id": id, "timestamp": "2026-12-21T02:04:57.447Z", "cwd": folder])
            + line(["type": "message", "id": "e1", "message": ["role": "user", "content": [["type": "text", "text": "Which beans?"]]]])
            + line(["type": "message", "id": "e2", "parentId": "e1", "message": ["role": "assistant", "model": "demo-model", "content": [["type": "text", "text": "Yirgacheffe."]]]])
    }
    /// A map as the usual writers of YAML write it: a line ends before the word that would pass its 80th sign.
    private static func yaml(_ key: String, _ value: String) -> String {
        var lines = [key + ":"]
        for word in value.split(separator: " ", omittingEmptySubsequences: false) {
            if lines[lines.count - 1].count + word.count > 80, lines[lines.count - 1] != key + ":" { lines.append(" ") }
            lines[lines.count - 1] += " " + word
        }
        return lines.joined(separator: "\n") + "\n"
    }
    private static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "''") + "'" }

    static func keptNames(_ temp: URL) async throws {
        let base = URL(fileURLWithPath: Fence.real(temp.path)).appendingPathComponent("names-" + UUID().uuidString.prefix(8)), home = base.appendingPathComponent("home")
        let sites = home.path + "/Sites", caches = base.appendingPathComponent("fences"), temporary = base.appendingPathComponent("T")
        for folder in [sites, caches.path, temporary.path] { try fm.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        /// Two that are longer than Claude Code's names, with the same 200 signs before the cut.
        func long(_ count: Int, _ sign: String) -> String {
            let common = sites + "/A folder " + String(repeating: "x", count: max(1, 205 - sites.count - 10))
            return common + "/" + String(repeating: sign, count: count - common.count - 1)
        }
        var folders = [("a plain name", sites + "/a"), ("a space", sites + "/b shop"), ("a dot", sites + "/c.shop"), ("an underscore", sites + "/d_shop"),
                       ("an umlaut", sites + "/e M\u{FC}ller"), ("an umlaut of two signs", sites + "/f Mu\u{308}ller"), ("an umlaut that the app writes in two signs", sites + "/i Mu\u{308}ller"), ("an apostrophe", sites + "/g Anna's"),
                       ("an emoji", sites + "/h \u{1F6D2}"), ("a long path", long(230, "l")), ("a longer path", long(330, "m"))].map { NamedFolder(what: $0, path: $1) }
        check(sites.count < 190 && folders[9].path.count == 230 && folders[10].path.count == 330 && Set(folders.map(\.path)).count == folders.count, "names: the folders are as long as they should be: \(sites.count)")
        for (index, folder) in folders.enumerated() {
            // Made with these very bytes, which FileManager would write in its own way.
            var made = ""
            for part in folder.path.dropFirst(home.path.count + 1).split(separator: "/") {
                made += "/" + (folder.what.hasPrefix("an umlaut that") ? String(part).precomposedStringWithCanonicalMapping : String(part))
                _ = mkdir(home.path + made, 0o755)
            }
            let said = await BenchProcess.run(["/bin/pwd", "-P"], environment: ["PATH": "/bin"], directory: folder.path)?.output ?? ""
            folders[index].own = said.trimmingCharacters(in: .newlines)
        }
        check(folders.allSatisfy { $0.own.hasPrefix(sites + "/") && $0.own == $0.path } && folders[4].own.utf8.count < folders[5].own.utf8.count && folders[6].own.utf8.count < folders[6].path.utf8.count,
              "names: a process in each says its name as the disk has it, in the signs it was made with")

        func place(_ path: String) -> URL { home.appendingPathComponent(path) }
        var acp = AcpHistory.Places()
        acp.copilot = place(".copilot/session-state")
        acp.qwen = place(".qwen")
        acp.vibe = place(".vibe/logs/session")
        acp.omp = place(".omp/agent/sessions")
        acp.hermes = place(".hermes/state.db")
        acp.goose = place(".local/share/goose/sessions/sessions.db")
        acp.opencode = place(".local/share/opencode/opencode.db")
        acp.fence = caches
        let places = ChatRecords.Places(claude: place(".claude/projects"), codex: place(".codex"), pi: place(".pi/agent/sessions"), acp: acp, home: home.path)
        for url in [places.claude, places.pi, acp.qwen, acp.omp, acp.vibe, acp.copilot, acp.goose.deletingLastPathComponent(), acp.hermes.deletingLastPathComponent(), acp.opencode.deletingLastPathComponent(), places.codex] {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
        func write(_ text: String, _ url: URL) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        func plan(_ harness: String, _ folder: String, session: String? = nil) -> FencePlan {
            var plan = FencePlan(project: folder, cache: Fence.cacheFolder(for: folder, harness: harness, root: caches).path, tag: "shellstar-names", harness: harness,
                                 home: home.path, account: home.path, temporary: temporary.path, path: [], developer: nil)
            plan.session = session
            return plan
        }
        /// A file that a process inside the fence writes, and the folder for it. What it said when it could not.
        func kept(_ start: Fence.Start, _ text: String, _ folder: String, _ name: String, in project: String) async -> String? {
            let script = #"mkdir -p "$1" && printf '%s' "$3" > "$1/$2""#
            let result = await BenchProcess.run([Fence.sandbox, "-p", start.profile, "/bin/sh", "-c", script, "sh", folder, name, text],
                                                environment: ["HOME": home.path, "PATH": "/usr/bin:/bin"].merging(start.environment) { $1 }, directory: project, patience: .seconds(120))
            return result?.ending.status == 0 ? nil : result.map { String($0.errors.suffix(120)) } ?? "no sandbox"
        }

        var written: [String: [Int: Set<String>]] = [:], refused: [String: [String]] = [:], number = 0
        /// The conversation's id, which the folder's list is to have.
        func new(_ harness: String, _ folder: Int, _ id: (Int) -> String = { "4c1f7a52-3b8e-4d61-9a0e-" + String(format: "%012d", $0) }) -> String {
            number += 1
            written[harness, default: [:]][folder, default: []].insert(id(number))
            return id(number)
        }

        // MARK: Those that name a folder by the path

        for (index, folder) in folders.enumerated() {
            for harness in ["claude", "qwen", "pi", "omp"] {
                let start = try Fence.start(plan(harness, folder.path))
                let own: String, name: (String) -> String, text: (String) -> String
                switch harness {
                case "claude":
                    let hyphens = hyphens(folder.own.precomposedStringWithCanonicalMapping)
                    own = places.claude.path + "/" + (hyphens.count > 200 ? hyphens.prefix(200) + "-cdzv" + String(index, radix: 36) : hyphens)
                    name = { $0 + ".jsonl" }
                    text = { line(["type": "user", "sessionId": $0, "cwd": folder.own, "timestamp": "2026-12-21T02:04:57.447Z", "message": ["role": "user", "content": "Which beans?"]])
                        + line(["type": "assistant", "sessionId": $0, "cwd": folder.own, "timestamp": "2026-12-21T02:04:58.447Z", "message": ["role": "assistant", "model": "demo-model", "content": [["type": "text", "text": "Yirgacheffe."]]]]) }
                case "qwen":
                    own = acp.qwen.path + "/projects/" + hyphens(folder.own) + "/chats"
                    name = { $0 + ".jsonl" }
                    text = { _ in line(["type": "user", "cwd": folder.own, "timestamp": "2026-12-21T02:04:57.447Z", "uuid": "u", "message": ["role": "user", "parts": [["text": "Which beans?"]]]]) }
                case "pi":
                    own = start.environment["PI_CODING_AGENT_SESSION_DIR"] ?? ""
                    name = { "2026-12-21T02-04-57-447Z_\($0).jsonl" }
                    text = { piSaid($0, folder.own) }
                default:
                    own = (start.environment["XDG_DATA_HOME"] ?? "") + "/omp/sessions/-" + slashes(folder.own.dropFirst(home.path.count + 1))
                    name = { "2026-12-21T02-04-57-447Z_\($0).jsonl" }
                    text = { piSaid($0, folder.own) }
                }
                // Where the harness's own name is longer than macOS takes it keeps nothing, whoever starts it.
                guard own.split(separator: "/").allSatisfy({ $0.utf8.count <= 255 }) else {
                    check(harness != "pi" && harness != "claude", "names: \(harness) has a folder for \(folder.what)")
                    continue
                }
                let id = new(harness, index)
                if let words = await kept(start, text(id), own, name(id), in: folder.path) { refused[harness, default: []].append(folder.what + ": " + words) }
                // And without the fence, where Pi and Oh My Pi go by their own names alone.
                let alone = harness == "pi" ? places.pi.path + "/" + pis(folder.own) : acp.omp.path + "/-" + slashes(folder.own.dropFirst(home.path.count + 1))
                guard ["pi", "omp"].contains(harness), (alone as NSString).lastPathComponent.utf8.count <= 255 else { continue }
                if harness == "pi" { check(own == alone, "names: Pi keeps the chats of \(folder.what) in one folder, with the fence and without: \((own as NSString).lastPathComponent.suffix(40))") }
                let free = new(harness, index)
                try write(text(free), URL(fileURLWithPath: alone + "/" + name(free)))
            }
        }
        for harness in ["claude", "qwen", "pi", "omp"] {
            check(refused[harness] == nil, "names: \(harness) can write its chats from inside the fence, whatever the folder is called: \(refused[harness]?.joined(separator: "; ") ?? "")")
        }

        // MARK: Those that keep the path as a value

        var rows: [String: [String]] = [:]
        for (index, folder) in folders.enumerated() {
            let codex = new("codex", index), rollout = places.codex.path + "/sessions/2026/12/20/rollout-2026-12-20T17-47-06-\(codex).jsonl", path = quoted(folder.own)
            try write(line(["type": "session_meta", "payload": ["id": codex, "cwd": folder.own]]), URL(fileURLWithPath: rollout))
            rows["codex", default: []].append("INSERT INTO threads VALUES ('\(codex)', \(quoted(rollout)), 1797785300, 'cli', \(path), 'Beans')")
            rows["hermes", default: []].append("INSERT INTO sessions (id, cwd, source, started_at, title) VALUES ('\(new("hermes", index) { "20261221_024500_" + String(format: "%06x", $0) })', \(path), 'acp', 1797820000, 'Beans')")
            let goose = new("goose", index) { "20261221_\($0)" }
            rows["goose", default: []] += ["INSERT INTO sessions VALUES ('\(goose)', 'Beans', 1, 'acp', \(path), '2026-12-21 02:39:00')", "INSERT INTO messages VALUES ('\(goose)', 'user')"]
            func session(_ id: String) -> String { "INSERT INTO session VALUES ('\(id)', NULL, \(path), 'Beans', 1797820800000, NULL)" }
            rows["opencode", default: []].append(session(new("opencode", index) { "ses_free\($0)" }))
            // A kept chat's is in a database of its own.
            let inside = URL(fileURLWithPath: try Fence.start(plan("opencode", folder.path)).environment["OPENCODE_DB"] ?? "")
            let own = new("opencode", index) { "ses_kept\($0)" }
            sqlite3_close(database(inside, [openCodeTable, session(own)]))
            check(Fence.began(own, harness: "opencode", in: folder.path, root: caches) == true, "names: opencode's kept chat of \(folder.what) goes on in the fence")
            let copilot = new("copilot", index), vibe = new("vibe", index)
            try write("id: \(copilot)\n" + yaml("cwd", folder.own) + "name: Beans\n", acp.copilot.appendingPathComponent(copilot + "/workspace.yaml"))
            try write(line(["type": "session.start", "data": ["context": [:]]]), acp.copilot.appendingPathComponent(copilot + "/events.jsonl"))
            try write("1", acp.vibe.appendingPathComponent("unified/\(vibe)/CURRENT"))
            try write(line(["session_id": vibe, "title": "Beans", "environment": ["working_directory": folder.own]]), acp.vibe.appendingPathComponent("unified/\(vibe)/meta.json"))
        }
        for (harness, url, tables) in [
            ("codex", places.codex.appendingPathComponent("state_5.sqlite"), ["CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL, updated_at INTEGER NOT NULL, source TEXT NOT NULL, cwd TEXT NOT NULL, title TEXT NOT NULL)"]),
            ("hermes", acp.hermes, ["CREATE TABLE sessions (id TEXT PRIMARY KEY, parent_session_id TEXT, end_reason TEXT, cwd TEXT, source TEXT, started_at REAL, title TEXT, message_count INTEGER DEFAULT 2)",
                                    "CREATE TABLE messages (id INTEGER PRIMARY KEY, session_id TEXT NOT NULL, role TEXT NOT NULL, content TEXT, timestamp REAL NOT NULL)"]),
            ("goose", acp.goose, ["CREATE TABLE sessions (id TEXT PRIMARY KEY, name TEXT, user_set_name BOOLEAN, session_type TEXT, working_dir TEXT NOT NULL, updated_at TIMESTAMP)",
                                  "CREATE TABLE messages (session_id TEXT NOT NULL, role TEXT NOT NULL)"]),
            ("opencode", acp.opencode, [openCodeTable]),
        ] { sqlite3_close(database(url, tables + (rows[harness] ?? []))) }

        // MARK: What the app finds

        func list(_ harness: String, _ path: String) -> [Chat] {
            switch harness {
            case "claude": Sessions.list(for: path, in: places.claude)
            case "codex": CodexStore.list(for: path, in: places.codex)
            case "pi": PiStore.pi.list(for: path, in: places.pi, home: home.path)
            case "omp": ([acp.omp] + Fence.chats("omp", in: path, root: caches)).flatMap { PiStore.omp.list(for: path, in: $0, home: home.path) }
            case "qwen": QwenStore.list(for: path, in: acp.qwen)
            case "copilot": CopilotStore.list(for: path, in: acp.copilot)
            case "vibe": VibeStore.list(for: path, in: acp.vibe)
            case "hermes": HermesStore.list(for: path, at: acp.hermes)
            case "goose": GooseStore.list(for: path, at: acp.goose)
            case "opencode": ([acp.opencode] + Fence.chats("opencode", in: path, root: caches)).flatMap { OpenCodeStore.list(for: path, at: $0) }
            default: []
            }
        }
        let all = ChatRecords.Folders(folders.map(\.path)), survey = ChatRecords.survey(all, views: [], places: places)
        var searched: [String: Set<String>] = [:]
        for record in survey.records { if let about = ChatRecords.about(record, all) { searched[record.harness + about.folder, default: []].insert(record.session) } }
        for harness in Histories.readable.sorted() {
            var unlisted: [String] = [], unsearched: [String] = [], gone: [String] = [], cannot: [String] = []
            for (index, folder) in folders.enumerated() {
                guard let ids = written[harness]?[index] else { cannot.append(folder.what); continue }
                if Set(list(harness, folder.path).map(\.id)) != ids { unlisted.append(folder.what) }
                if searched[harness + folder.path, default: []] != ids { unsearched.append(folder.what) }
                for id in ids {
                    if case .there = ChatRecords.look(harness, id, folder: folder.path, places: places) { continue }
                    gone.append(folder.what)
                }
            }
            check(cannot == (["qwen", "omp"].contains(harness) ? cannot.filter { $0 == "a longer path" } : []), "names: \(harness) wrote a chat in every folder it can: not in \(cannot)")
            check(unlisted.isEmpty, "names: \(harness): the project's list has its chats, and no other's: not for \(unlisted.joined(separator: ", "))")
            check(unsearched.isEmpty, "names: \(harness): search finds them: not for \(unsearched.joined(separator: ", "))")
            check(gone.isEmpty, "names: \(harness): an open chat finds its conversation again after a restart: not for \(gone.joined(separator: ", "))")
        }

        // MARK: The name that Pi's folder had in the fence before

        // The two projects' names meet only in a path without other signs, and the checks' own folder may have one: /var/folders/_8.
        let plain = URL(fileURLWithPath: "/private/tmp/shellstar-names-" + UUID().uuidString.prefix(8))
        scratch.append(plain)
        defer { try? fm.removeItem(at: plain) }
        let shop = plain.path + "/k shop", twin = plain.path + "/k-shop", old = "4c1f7a52-3b8e-4d61-9a0e-0000000000a1", other = "4c1f7a52-3b8e-4d61-9a0e-0000000000a2"
        let before = places.pi.appendingPathComponent(PiStore.keptNameBefore(shop), isDirectory: true)
        for folder in [shop, twin] { try fm.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try write(piSaid(old, shop), before.appendingPathComponent("2026-12-21T02-04-57-447Z_\(old).jsonl"))
        try write(piSaid(other, twin), before.appendingPathComponent("2026-12-21T03-04-57-447Z_\(other).jsonl"))
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 5)], ofItemAtPath: before.path + "/2026-12-21T03-04-57-447Z_\(other).jsonl")
        check(before.lastPathComponent == pis(twin) && PiStore.pi.list(for: shop, in: places.pi).map(\.id) == [old] && PiStore.pi.list(for: twin, in: places.pi).map(\.id) == [other],
              "names: a chat from a folder that was named otherwise is in the list, and the other project whose folder that is keeps its own")
        let since = Int64(Date().timeIntervalSince1970 * 1_000_000) - 60_000_000
        check(PiStore.pi.session(in: shop, since: since, in: places.pi) == old && PiStore.pi.session(in: twin, since: since, in: places.pi) == other
              && PiStore.pi.file(of: other, folder: shop, in: places.pi) == nil, "names: and a running chat is never taken for the other project's")
        let both = ChatRecords.Folders([shop, twin]), found = ChatRecords.survey(both, views: [], places: places).records.compactMap { record in ChatRecords.about(record, both).map { record.session + $0.folder } }
        check(Set(found).isSuperset(of: [old + shop, other + twin]), "names: search has each under its own project")
        func leads(_ session: String?) throws -> String { (try Fence.start(plan("pi", shop, session: session)).environment["PI_CODING_AGENT_SESSION_DIR"] ?? "") }
        check(try leads(old) == before.path && leads(nil) == places.pi.path + "/" + pis(shop) && leads(other) == leads(nil), "names: Pi goes on with it where it lies, and begins the next one under its own name")
        let goes = try Fence.start(plan("pi", shop, session: old))
        check(await kept(goes, piSaid(old, shop), before.path, "2026-12-21T02-04-57-447Z_\(old).jsonl", in: shop) == nil, "names: and can write it there")

        // The word to the launcher has the conversation, and one from before it could is still read.
        let ask = Fence.Ask(project: shop, chat: "7", nonce: "n", harness: "pi")
        check(Fence.Ask.of([Fence.Ask.variable: ask.words]) == ask && Fence.Word.off.going(on: old) == .off && Fence.Word.kept(ask).going(on: nil) == .kept(ask), "names: a new chat's word says no conversation")
        if case .kept(let going) = Fence.Word.kept(ask).going(on: old) {
            check(Fence.Ask.of([Fence.Ask.variable: going.words])?.session == old, "names: one that goes on says which")
        } else { check(false, "names: one that goes on is kept") }
    }
    private static let openCodeTable = "CREATE TABLE session (id text PRIMARY KEY, parent_id text, directory text NOT NULL, title text NOT NULL, time_updated integer NOT NULL, time_archived integer)"
}
