import Foundation
import SQLite3

// The conversations of the ACP harnesses as their own records keep them (`AcpHistory`), read from sessions of the live
// check in the VM against the canned model (Tests/Fixtures/acp-history), each cut to what the readers read and with its
// folder made neutral. A database's rows are kept as the SQL that makes them. Each session has the same four turns: a
// greeting, a command, a long answer the person stopped, and a greeting after the chat was resumed.

private let historyFolder = "/Users/someone/shellstar-check/acp-live/proj"
private let historyAsked = ["Say hello", "[cmd echo made-by-the-harness > made.txt && echo made] Run it", "[slow] Write a long story",
                            "After resuming, say hello"]

extension Tests {
    static func acpHistories() throws {
        let temp = fm.temporaryDirectory.appendingPathComponent("shellstar-acp-history-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        scratch.append(temp)
        let fixtures = URL(fileURLWithPath: "Tests/Fixtures/acp-history", isDirectory: true)
        func made(_ name: String) -> URL {
            let url = temp.appendingPathComponent(name + ".db")
            let statements = (try? String(contentsOf: fixtures.appendingPathComponent(name + ".sql"), encoding: .utf8)) ?? ""
            sqlite3_close(database(url, [statements]))
            return url
        }
        var places = AcpHistory.Places()
        places.copilot = fixtures.appendingPathComponent("copilot")
        places.qwen = fixtures.appendingPathComponent("qwen")
        places.vibe = fixtures.appendingPathComponent("vibe")
        places.omp = fixtures.appendingPathComponent("omp")
        places.hermes = made("hermes")
        places.goose = made("goose")
        places.opencode = made("opencode")
        places.fence = temp.appendingPathComponent("fence")
        // A command that the person stopped, in Mistral Vibe's store as Tests/live/run.sh recorded it.
        let halted = "8bb9037b-822e-a75d-752f-977efb4779b6", piece = String(repeating: "7", count: 64), stores = temp.appendingPathComponent("vibe-stopped")
        for (path, text) in [
            ("CURRENT", #"{"session_id":"\#(halted)","generation":"0000000000000014"}"#),
            ("generations/0000000000000014/manifest.json", #"{"projection_state":{"chunks":["\#(piece)"]}}"#),
            ("chunks/\(piece).json", #"""
            [{"content":[{"text":"[cmd sleep 8] Run this long one","type":"text"}],"createdAt":1797930308879,"role":"user","type":"message","updatedAt":1797930308879},
             {"createdAt":1797930309027,"detail":{"input":{"command":"sleep 8"},"kind":"tool","toolName":"file_system.bash"},"generationStatus":"completed","state":{"display":{"message":"client interrupt","success":false},"outputText":"","reason":"client interrupt","status":"cancelled"},"title":"file_system.bash","toolCallId":"call_fake0024","type":"effect","updatedAt":1797930309214}]
            """#),
        ] {
            let file = stores.appendingPathComponent("unified/\(halted)/" + path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        var cut = places
        cut.vibe = stores
        let ended = AcpHistory.read(harness: "vibe", session: halted, places: cut)?.turns ?? []
        check(ended.map(\.stop) == [.cancelled] && ended.flatMap(\.items).contains { if case .tool(let call) = $0.content { call.status == .cancelled } else { false } },
              "vibe: a stopped command reads Stopped from the records too: \(ended.map(\.stop))")
        // One whose program ended right after its answer: the snapshot is still the empty first one, and all of it in the
        // journal, as it was recorded; and what else a step can do to an entry.
        let early = "195fe40e-4fac-2f42-5152-b6d902ce8371"
        let recordedLines = [
            #"{"sequence":3,"type":"projection_delta","payload":{"delta":[{"op":"append_entry","entry":{"id":"u","type":"message","role":"user","content":[{"text":"Please greet quinceopenchat","type":"text"}],"createdAt":1797936785030,"updatedAt":1797936785030}},{"op":"set_envelope","state":{}}]}}"#,
            #"{"sequence":4,"type":"action_intent","payload":{"action_id":"a"}}"#,
            #"{"sequence":5,"type":"projection_delta","payload":{"delta":[{"op":"append_entry","entry":{"id":"e","type":"effect","toolCallId":"c","detail":{"kind":"tool","toolName":"bash","input":{"command":"ls"}},"state":{"status":"running"}}},{"op":"append_entry","entry":{"id":"x","type":"message","role":"assistant","content":[{"text":"Never mind","type":"text"}]}}]}}"#,
            #"{"sequence":6,"type":"projection_delta","payload":{"delta":[{"op":"replace_entry","id":"e","entry":{"id":"e","type":"effect","toolCallId":"c","detail":{"kind":"tool","toolName":"bash","input":{"command":"ls"}},"state":{"status":"completed","output":{"content":[{"type":"text","text":"a.txt"}]}}}},{"op":"remove_entry","id":"x"}]}}"#,
            #"{"sequence":7,"type":"projection_delta","payload":{"delta":[{"op":"append_entry","entry":{"id":"a","type":"message","role":"assistant","outcome":{"type":"committed"},"content":[{"text":"Hello from the canned model.","type":"text"}],"createdAt":1797936785121,"updatedAt":1797936785121}}]}}"#,
        ]
        let whole = ["Please greet quinceopenchat", "a.txt", "Hello from the canned model."], entries = recordedLines[0].components(separatedBy: #""entry":"#)[1].components(separatedBy: #"},{"op":"set_envelope""#)[0]
        let chunk = String(repeating: "ab", count: 32), end = Data(recordedLines[4].utf8)
        func write(_ path: String, _ data: Data) throws {
            let file = stores.appendingPathComponent("unified/\(early)/" + path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        // The number of the last record in the snapshot, what the snapshot holds, how much of the last line was written, and
        // what is to be read: nothing in the snapshot; the last line cut off as the program was killed, once within a letter;
        // a snapshot that holds the prompt already although its number says less; one that says the journal is all in it.
        let accent = Data(#"{"sequence":7,"type":"projection_delta","payload":{"delta":[{"op":"append_entry","entry":{"id":"a","content":[{"text":"caf\#u{E9}"#.utf8).dropLast()
        for (what, last, held, tail, words) in [("only in the journal", 0, false, end, whole), ("a line cut off", 0, false, end.prefix(end.count / 2), Array(whole.prefix(2))),
                                                ("a letter cut off", 0, false, Data(accent), Array(whole.prefix(2))), ("in both", 0, true, end, whole),
                                                ("in the snapshot alone", 7, true, end, Array(whole.prefix(1)))] as [(String, Int, Bool, Data, [String])] {
            try write("CURRENT", Data(#"{"session_id":"\#(early)","generation":"0000000000000000","snapshot_sequence":\#(last)}"#.utf8))
            try write("generations/0000000000000000/manifest.json", Data(#"{"projection_state":{"chunks":[\#(held ? "\"\(chunk)\"" : "")]}}"#.utf8))
            try write("chunks/\(chunk).json", Data("[\(entries)]".utf8))
            try write("journal/0000000000000001.jsonl", Data((recordedLines[..<2].joined(separator: "\n") + "\n").utf8))
            try write("journal/0000000000000005.jsonl", Data((recordedLines[2 ..< 4].joined(separator: "\n") + "\n").utf8) + tail)
            let said = (AcpHistory.read(harness: "vibe", session: early, places: cut)?.turns ?? []).flatMap(\.items).compactMap { item -> String? in
                switch item.content {
                case .user(let message): message.text
                case .assistant(let text): text.text
                case .tool(let call): call.status == .done ? call.output : "\(call.status)"
                default: nil
                }
            }
            check(said == words, "vibe: a turn, \(what), is read once and as far as it goes: \(said)")
        }
        // Its record has no title yet: the list takes the prompt from the summary beside it, and no other conversation's.
        try write("meta.json", Data(#"{"session_id":"\#(early)","title":null,"first_prompt_preview":null,"start_time":"2026-12-22T10:53:04.585000+00:00","end_time":"2026-12-22T10:53:05.030000+00:00","environment":{"working_directory":"/p/early"},"origin_directory":"/p/early"}"#.utf8))
        func titles() -> [String] { VibeStore.list(for: "/p/early", in: stores).map(\.title) }
        // Its program was killed before it wrote that summary: the conversation itself says what was asked, or that nothing was.
        try write("generations/0000000000000000/manifest.json", Data(#"{"projection_state":{"chunks":[]}}"#.utf8))
        try write("CURRENT", Data(#"{"session_id":"\#(early)","generation":"0000000000000000","snapshot_sequence":0}"#.utf8))
        check(titles() == ["Please greet quinceopenchat"], "vibe: one that only its journal knows is listed under its prompt: \(titles())")
        for number in ["0000000000000001", "0000000000000005"] { try write("journal/\(number).jsonl", Data()) }
        check(titles().isEmpty, "vibe: a conversation in which nothing was asked is not in the list")
        for (owner, titles) in [("0b97b053-01cc-f3f7-3639-93d9392014c3", [String]()), (early, ["Please greet quinceopenchat"])] {
            try write("listing-summary.json", Data(#"{"summary_version":1,"entry":{"session_id":"\#(owner)","session":{"id":"\#(owner)","title":null,"preview":"Please greet quinceopenchat"}}}"#.utf8))
            check(VibeStore.list(for: "/p/early", in: stores).map(\.title) == titles, "vibe: one without a title is listed under its prompt: \(titles)")
        }
        let sessions = [
            ("copilot", "5c64551e-270e-4b2d-b02b-597ce3b2c9a0"), ("qwen", "1fb09b38-2046-4d6e-95a3-d452d8a0ab4b"),
            ("vibe", "7e6f1860-f0fe-d9f8-11ea-1822725548e6"), ("omp", "01a29678-2d72-74e3-b3d9-809c27c176fc"),
            ("hermes", "local-aaec15c25e6f129fcc4cc2a34867395396c20122f3fcab14f10ca4af85d3ea63"), ("goose", "20261221_3"),
            ("opencode", "ses_d6987b209ffeDUZzDde9y4uy3r"),
        ]
        for (harness, session) in sessions {
            for folder in [historyFolder, nil] {
                let history = AcpHistory.read(harness: harness, session: session, folder: folder, places: places)
                let turns = history?.turns ?? []
                let items = turns.flatMap(\.items)
                let users = items.compactMap { if case .user(let message) = $0.content { message.text } else { nil } }
                let texts = items.compactMap { if case .assistant(let text) = $0.content { text.text } else { nil } }
                let calls = items.compactMap { if case .tool(let call) = $0.content { call } else { nil } }
                let label = "\(harness)\(folder == nil ? " (found in any folder)" : "")"
                check(users == historyAsked && turns.count == 4, "acp history: \(label): its turns, prompts as typed: \(users)")
                // The canned model answers a greeting so, and what came after the long answer as its history leads it.
                check(texts.first == "Hello from the canned model." && texts.count >= 3 && turns.last?.items.count ?? 0 >= 2,
                      "acp history: \(label): the answers: \(texts)")
                let call = calls.first
                check(calls.count == 1 && call?.kind == .execute && call?.status == .done
                      && call?.title.hasPrefix("echo made-by-the-harness") == true && call?.output.contains("made") == true
                      && call?.input.contains("echo made-by-the-harness") == true,
                      "acp history: \(label): the command, with its input and output: \(calls)")
                check(calls.first.map { !$0.output.contains("<shellId:") && !$0.output.contains("exit_code") } ?? false,
                      "acp history: \(label): the output as the command said it")
                // Goose keeps no word that a reply was stopped.
                let stops = turns.map(\.stop)
                let stopped: [ChatTurn.Stop?] = [.endTurn, .endTurn, harness == "goose" ? .endTurn : .cancelled, .endTurn]
                check(stops == stopped, "acp history: \(label): the stopped turn: \(stops)")
                check(history.flatMap(AcpHistory.title) == "Say hello", "acp history: \(label): what a list calls it")
            }
        }
        // Qwen Code went on by itself once a task in the background was over: its word for it is a notice, and what it
        // said then a turn of its own, as in the running chat.
        let ran = AcpHistory.read(harness: "qwen", session: "288a0f60-effb-4984-ba33-a0aa2094b264", places: places)?.turns ?? []
        let notices = ran.map { $0.items.compactMap { if case .notice(let note) = $0.content { note.text } else { nil } } }
        let after = (ran.last?.items ?? []).compactMap { if case .assistant(let text) = $0.content { text.text } else { nil } }
        check(ran.count == 2 && notices == [["Background shell \"A canned call\" completed."], []] && after == ["Hello from the canned model."],
              "acp history: qwen: a task in the background that is over: \(notices) \(after)")
        // What is not there, or not a conversation of the harness's.
        check(AcpHistory.read(harness: "qwen", session: "2fb09b38-2046-4d6e-95a3-d452d8a0ab4b", folder: historyFolder, places: places) == nil,
              "acp history: a conversation that is not there")
        check(AcpHistory.read(harness: "goose", session: "../20261221_3", places: places) == nil
              && AcpHistory.read(harness: "copilot", session: "../../etc", places: places) == nil,
              "acp history: an id that names no conversation")
        check(AcpHistory.read(harness: "pi", session: "01a29678-2d72-74e3-b3d9-809c27c176fc", places: places) == nil,
              "acp history: a harness without a reader")
        // What the harnesses add to a prompt is left out.
        check(AcpHistory.gooseTyped("<turn-context>\n<current-time>now</current-time>\n</turn-context>").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              && AcpHistory.gooseTyped("Say hello") == "Say hello", "acp history: Goose's turn context")
        check(AcpHistory.copilotOutput("made\n<shellId: 0 completed with exit code 0>") == "made", "acp history: Copilot's line for the model")
        check(AcpHistory.title(name: "bash", ["command": "ls -la\nrm x"]) == "ls -la" && AcpHistory.title(name: "read", nil) == "read",
              "acp history: a call's title")

        // When each turn was, where the records say: Goose's rows in seconds (QA round 4, N7).
        let geese = AcpHistory.read(harness: "goose", session: "20261221_3", folder: historyFolder, places: places)?.turns ?? []
        check(geese.first?.began == Date(timeIntervalSince1970: 1_797_820_792) && geese.first?.ended == Date(timeIntervalSince1970: 1_797_820_793)
              && geese.last?.began == Date(timeIntervalSince1970: 1_797_820_795),
              "acp history: Goose's turns have the times of their messages: \(geese.map { ($0.began, $0.ended) })")
        // OpenCode's messages and Mistral Vibe's entries say theirs in milliseconds (QA round 5, R5).
        func near(_ date: Date?, _ ms: Double) -> Bool { date.map { abs($0.timeIntervalSince1970 - ms / 1000) < 0.002 } ?? false }
        let codes = AcpHistory.read(harness: "opencode", session: "ses_d6987b209ffeDUZzDde9y4uy3r", folder: historyFolder, places: places)?.turns ?? []
        check(codes.count == 4 && near(codes.first?.began, 1_797_820_796_785) && near(codes.first?.ended, 1_797_820_797_182)
              && near(codes.last?.began, 1_797_820_800_625) && near(codes.last?.ended, 1_797_820_801_019),
              "acp history: OpenCode's turns have the times of their messages: \(codes.map { ($0.began, $0.ended) })")
        // A reply that stopped at its limit: OpenCode's agent says only that its turn ended, and its records say why.
        let session = "ses_d6987b209ffeDUZzDde9y4uy3r", short = temp.appendingPathComponent("cut.db")
        try fm.copyItem(at: places.opencode, to: short)
        check(OpenCodeStore.cut(session, at: short) == false && OpenCodeStore.cut("ses_none1", at: short) == nil, "acp history: a reply that ended by itself was not cut")
        sqlite3_close(database(short, ["UPDATE message SET data = json_set(data, '$.finish', 'length') WHERE id IN (SELECT id FROM message ORDER BY time_created DESC, id DESC LIMIT 1)"]))
        var shortPlaces = places
        shortPlaces.opencode = short
        let shortened = AcpHistory.read(harness: "opencode", session: session, folder: historyFolder, places: shortPlaces)?.turns.map(\.stop)
        check(OpenCodeStore.cut(session, at: short) == true && shortened == [.endTurn, .endTurn, .cancelled, .maxTokens],
              "acp history: OpenCode's reply that stopped at its limit is known: \(shortened ?? [])")
        // Version 2 of OpenCode keeps its conversations in tables of its own, in the same file, also beside version 1's: what
        // was said, what was refused, a program with what it is, a thought; the list, a chat's figures and its conversation.
        let second = made("opencode2"), recorded = "ses_d63c72791ffeJNR4I34tnKIIi8"
        var secondPlaces = places
        secondPlaces.opencode = second
        let newer = AcpHistory.read(harness: "opencode", session: recorded, folder: historyFolder, places: secondPlaces)
        let steps = (newer?.turns ?? []).map { turn in
            turn.items.map { item -> String in
                switch item.content {
                case .user(let said): "user " + said.text
                case .assistant(let said): "text " + said.text
                case .thinking(let said): "thought " + said.text
                case .tool(let call): "\(call.kind) \(call.title) \(call.denied ? "denied" : "\(call.status)") \(call.output)"
                default: "other"
                }
            }
        }
        check(steps.count == 4 && steps[0] == ["user [cmd touch made.txt] Go", "execute touch made.txt denied The user declined this tool call"]
              && steps[1] == ["user [tool note hello] Go", "execute a program done noted: hello", "text The program said: noted: hello"]
              && steps[2].count == 3 && steps[2][1].hasPrefix("read ") && steps[2][2].hasPrefix("edit ") && steps[2][2].hasSuffix("denied The user declined this tool call")
              && steps[3] == ["user [think] Go", "thought The person wants a short greeting.", "text Hi! I thought about it first."]
              && newer?.turns.map(\.stop) == [.cancelled, .endTurn, .cancelled, .endTurn] && newer?.model == "demo-model" && near(newer?.turns.first?.began, 1_797_917_302_930),
              "acp history: OpenCode 2's conversation: \(steps) \(newer?.turns.map(\.stop) ?? [])")
        func looks(_ url: URL, _ what: String) {
            let chats = OpenCodeStore.list(for: historyFolder, at: url)
            check(chats.map(\.id) == [recorded] && chats.first?.title == "Canned title" && chats.first?.tokens == 3739 && chats.first?.model == "demo-model"
                  && OpenCodeStore.facts(of: recorded, at: url) == ChatFacts(model: "demo-model", tokens: 3739) && OpenCodeStore.has(recorded, at: url) && !OpenCodeStore.has("ses_none1", at: url)
                  && OpenCodeStore.session(in: historyFolder, since: 1_797_917_300_000_000, at: url) == recorded && OpenCodeStore.session(in: "/elsewhere", since: 1_797_917_300_000_000, at: url) == nil,
                  "acp history: OpenCode 2's chats are listed and known by their conversation, \(what): \(chats)")
            var kept = ViewChatPresence.Places()
            kept.acp.opencode = url
            func presence(_ session: String, in folder: String? = nil) -> ViewChatPresence {
                .of(ViewChat(folder: folder ?? historyFolder, harness: "opencode", session: session, title: "x", time: Date()), places: kept)
            }
            // The recorded project's folder isn't on this Mac: a chat kept to it would be in a database that is found by it.
            check(presence(recorded) == .there && presence("ses_gone1", in: FileManager.default.temporaryDirectory.path) == .gone && presence("ses_gone1") == .unknown,
                  "acp history: and one that is not there any more is told, where the project is, \(what)")
        }
        looks(second, "alone")
        check(OpenCodeStore.cut(recorded, at: second) == false, "acp history: and OpenCode 2's last reply was not cut")
        let brief = temp.appendingPathComponent("cut-second.db")
        try fm.copyItem(at: second, to: brief)
        sqlite3_close(database(brief, ["UPDATE session_message SET data = json_set(data, '$.finish', 'length') WHERE session_id = '\(recorded)' AND seq = (SELECT max(seq) FROM session_message WHERE session_id = '\(recorded)' AND type = 'assistant')"]))
        var briefPlaces = places
        briefPlaces.opencode = brief
        let briefly = AcpHistory.read(harness: "opencode", session: recorded, folder: historyFolder, places: briefPlaces)?.turns.map(\.stop)
        check(OpenCodeStore.cut(recorded, at: brief) == true && briefly?.contains(.maxTokens) == true, "acp history: and one of its that was is known too: \(briefly ?? [])")
        // As a file that version 2 took over from version 1 may have both: a conversation in both is listed once, as version 2 has it.
        let brought = temp.appendingPathComponent("brought.db")
        try fm.copyItem(at: second, to: brought)
        sqlite3_close(database(brought, ["CREATE TABLE session (id text PRIMARY KEY, parent_id text, directory text NOT NULL, title text NOT NULL, time_updated integer NOT NULL, time_archived integer)",
                                         "CREATE TABLE message (id text PRIMARY KEY, session_id text NOT NULL, time_created integer NOT NULL, data text NOT NULL)",
                                         "INSERT INTO session VALUES ('\(recorded)', NULL, '\(historyFolder)', 'As version 1 had it', 1797917999999, NULL)"]))
        looks(brought, "beside version 1's")
        let vibeSession = "7e6f1860-f0fe-d9f8-11ea-1822725548e6"
        let vibe = temp.appendingPathComponent("vibe-times", isDirectory: true)
        try fm.createDirectory(at: vibe.appendingPathComponent("unified"), withIntermediateDirectories: true)
        try fm.copyItem(at: fixtures.appendingPathComponent("vibe/unified/" + vibeSession), to: vibe.appendingPathComponent("unified/" + vibeSession))
        let chunks = vibe.appendingPathComponent("unified/\(vibeSession)/chunks", isDirectory: true)
        for file in try fm.contentsOfDirectory(at: chunks, includingPropertiesForKeys: nil) {
            let entries = (try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]]) ?? []
            let timed = entries.enumerated().map { index, entry in
                entry.merging(["createdAt": 1_797_820_800_000.0 + Double(index) * 1000, "updatedAt": 1_797_820_800_400.0 + Double(index) * 1000]) { $1 }
            }
            try JSONSerialization.data(withJSONObject: timed).write(to: file)
        }
        var timedPlaces = places
        timedPlaces.vibe = vibe
        let vibes = AcpHistory.read(harness: "vibe", session: vibeSession, folder: historyFolder, places: timedPlaces)?.turns ?? []
        check(vibes.count == 4 && near(vibes.first?.began, 1_797_820_800_000) && near(vibes.first?.ended, 1_797_820_801_400)
              && near(vibes.last?.began, 1_797_820_807_000) && near(vibes.last?.ended, 1_797_820_808_400),
              "acp history: Mistral Vibe's turns have the times of their entries: \(vibes.map { ($0.began, $0.ended) })")
        // QA round 6, S4: Copilot CLI writes its session's own events after the last turn, its shutdown as the app quits.
        // The turn ends where its last part does, not at the quit.
        let copilotSession = "6d3cadcf-5420-48a2-a129-f4af17e529ce"
        let copilotFolder = temp.appendingPathComponent("copilot-times/" + copilotSession, isDirectory: true)
        try fm.createDirectory(at: copilotFolder, withIntermediateDirectories: true)
        let copilotEvents: [[String: Any]] = [
            ["type": "session.start", "timestamp": "2026-12-21T05:56:00.000Z", "data": [:]],
            ["type": "user.message", "timestamp": "2026-12-21T05:57:10.000Z", "data": ["content": "Say hello again"]],
            ["type": "assistant.turn_start", "timestamp": "2026-12-21T05:57:10.100Z", "data": [:]],
            ["type": "assistant.message", "timestamp": "2026-12-21T05:57:10.900Z", "data": ["content": "hello again"]],
            ["type": "assistant.turn_end", "timestamp": "2026-12-21T05:57:11.000Z", "data": [:]],
            ["type": "session.usage_checkpoint", "timestamp": "2026-12-21T05:57:11.100Z", "data": [:]],
            ["type": "session.mode_changed", "timestamp": "2026-12-21T06:07:04.000Z", "data": [:]],
            ["type": "session.shutdown", "timestamp": "2026-12-21T06:07:05.000Z", "data": [:]],
        ]
        try (copilotEvents.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n") + "\n")
            .write(to: copilotFolder.appendingPathComponent("events.jsonl"), atomically: true, encoding: .utf8)
        var copilotPlaces = places
        copilotPlaces.copilot = copilotFolder.deletingLastPathComponent()
        let copilots = AcpHistory.read(harness: "copilot", session: copilotSession, places: copilotPlaces)?.turns ?? []
        check(copilots.count == 1 && copilots.first?.began == Histories.moment("2026-12-21T05:57:10.000Z")
              && copilots.first?.ended == Histories.moment("2026-12-21T05:57:11.000Z"),
              "acp history: Copilot's turn ends with its last part, not with the session's shutdown: \(copilots.map { ($0.began, $0.ended) })")
        // QA round 6, S5: Oh My Pi's stopped reply has the times of its records.
        let ompLines: [[String: Any]] = [
            ["type": "session", "timestamp": "2026-12-21T02:39:48.082Z"],
            ["type": "message", "timestamp": "2026-12-21T02:39:49.543Z", "message": ["role": "user", "timestamp": 1_797_820_789_541.0,
                                                                                     "content": [["type": "text", "text": "[slow] Write a long story"]]]],
            ["type": "message", "timestamp": "2026-12-21T02:39:50.500Z", "message": ["role": "assistant", "timestamp": 1_797_820_789_543.0, "stopReason": "aborted",
                                                                                     "content": [["type": "text", "text": "word0 word1 "]]]],
            ["type": "mode_change", "timestamp": "2026-12-21T02:39:50.544Z"],
            ["type": "message", "timestamp": "2026-12-21T02:39:52.182Z", "message": ["role": "user", "timestamp": 1_797_820_792_149.0,
                                                                                     "content": [["type": "text", "text": "After resuming, say hello"]]]],
        ]
        let ompRead = ChatHistory.of(AcpHistory.pi(ompLines.map { Substring(String(decoding: try! JSONSerialization.data(withJSONObject: $0), as: UTF8.self)) },
                                                    harness: "omp"), harness: "omp", folder: historyFolder).turns
        check(ompRead.first?.stop == .cancelled && ompRead.first?.began == Histories.moment("2026-12-21T02:39:49.543Z")
              && ompRead.first?.ended == Histories.moment("2026-12-21T02:39:50.500Z"),
              "acp history: Oh My Pi's stopped reply has its times: \(ompRead.map { ($0.stop, $0.began, $0.ended) })")
        // A Qwen Code turn whose request failed ends in its error, with the words Qwen kept, and its times.
        let qwen = temp.appendingPathComponent("qwen-failed", isDirectory: true), id = "3fb09b38-2046-4d6e-95a3-d452d8a0ab4b"
        let chats = qwen.appendingPathComponent("projects/-somewhere/chats", isDirectory: true)
        try fm.createDirectory(at: chats, withIntermediateDirectories: true)
        let lines: [[String: Any]] = [
            ["type": "user", "timestamp": "2026-12-21T01:00:00.000Z", "message": ["parts": [["text": "Is the server up?"]]]],
            ["type": "system", "subtype": "ui_telemetry", "timestamp": "2026-12-21T01:00:03.000Z", "systemPayload": [:]],
            ["type": "system", "subtype": "turn_result", "timestamp": "2026-12-21T01:00:05.000Z",
             "systemPayload": ["promptId": "p-1", "state": "error", "resultText": "502: connect ECONNREFUSED 127.0.0.1:8000", "endedAt": 1_797_814_806_000.0]],
            ["type": "user", "timestamp": "2026-12-21T01:01:00.000Z", "message": ["parts": [["text": "Try again"]]]],
            ["type": "assistant", "timestamp": "2026-12-21T01:01:02.000Z", "message": ["parts": [["text": "It is up now."]]]],
        ]
        let text = lines.map { String(decoding: try! JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]), as: UTF8.self) }.joined(separator: "\n")
        try (text + "\n").write(to: chats.appendingPathComponent(id + ".jsonl"), atomically: true, encoding: .utf8)
        var failing = places
        failing.qwen = qwen
        let read = AcpHistory.read(harness: "qwen", session: id, folder: nil, places: failing)?.turns ?? []
        let start = Histories.moment("2026-12-21T01:00:00.000Z")
        check(read.map(\.stop) == [.error("502: connect ECONNREFUSED 127.0.0.1:8000"), .endTurn]
              && read.first?.began == start && read.first?.ended == Date(timeIntervalSince1970: 1_797_814_806)
              && read.last?.began == Histories.moment("2026-12-21T01:01:00.000Z") && read.last?.ended == Histories.moment("2026-12-21T01:01:02.000Z"),
              "acp history: Qwen's failed turn keeps its error and both turns their times: \(read.map { ($0.stop, $0.began, $0.ended) })")
        check(ChatBlock.of(read).contains { if case .problem = $0 { true } else { false } }, "acp history: the failed turn has its error card")
    }

    /// A chat read from an ACP agent's records knows the agent's own edits, as the running chat does: also a file outside the
    /// project, which no picture has. The calls and the results are as each agent wrote them, seen on 27 December 2026.
    static func acpOwnEdits() throws {
        let temp = fm.temporaryDirectory.appendingPathComponent("shellstar-acp-own-edits-" + UUID().uuidString, isDirectory: true)
        scratch.append(temp)
        let session = "344a4edf-51fb-4a46-9ce9-8424b7ebde48", folder = "/tmp/shop", chats = temp.appendingPathComponent("projects/" + Sessions.folderName(folder) + "/chats")
        try fm.createDirectory(at: chats, withIntermediateDirectories: true)
        func call(_ id: String, _ name: String, _ arguments: String) -> String {
            #"{"type":"assistant","message":{"role":"model","parts":[{"functionCall":{"id":"\#(id)","name":"\#(name)","args":\#(arguments)}}]}}"#
        }
        func result(_ id: String, _ status: String, _ words: String, _ display: String) -> String {
            #"{"type":"tool_result","message":{"role":"user","parts":[{"functionResponse":{"id":"\#(id)","response":{"output":"\#(words)"}}}]},"toolCallResult":{"callId":"\#(id)","status":"\#(status)","resultDisplay":\#(display)}}"#
        }
        let lines = [
            #"{"type":"user","message":{"role":"user","parts":[{"text":"Go"}]}}"#,
            call("c1", "edit", #"{"file_path":"/tmp/shop/late.ts","old_string":"const late = 1","new_string":"const late = 2"}"#),
            result("c1", "success", "The file: /tmp/shop/late.ts has been updated.", #"{"fileDiff":"Index: late.ts\n===================================================================\n--- late.ts\tCurrent\n+++ late.ts\tProposed\n@@ -7,2 +7,2 @@\n // late\n-const late = 1\n+const late = 2\n","fileName":"late.ts"}"#),
            call("c2", "write_file", #"{"file_path":"/tmp/next-door/out.ts","content":"export const out = 1\n"}"#),
            result("c2", "success", "Successfully created and wrote to new file: /tmp/next-door/out.ts.", #"{"fileDiff":"Index: out.ts\n===================================================================\n--- out.ts\tOriginal\n+++ out.ts\tWritten\n@@ -0,0 +1,1 @@\n+export const out = 1\n","fileName":"out.ts"}"#),
            call("c3", "edit", #"{"file_path":"/tmp/shop/never.ts","old_string":"a","new_string":"b"}"#),
            result("c3", "error", "Failed to edit, could not find the string to replace.", #""Failed to edit""#),
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: chats.appendingPathComponent(session + ".jsonl"))
        var places = AcpHistory.Places()
        places.qwen = temp
        let turns = AcpHistory.read(harness: "qwen", session: session, folder: folder, places: places)?.turns ?? []
        let files = turns.first.map { ChatChanges.of($0, in: folder) } ?? []
        check(files.map(\.path) == ["/tmp/shop/late.ts", "/tmp/next-door/out.ts"], "acp: Qwen Code's records say what its own tools edited, and not what failed: \(files.map(\.path))")
        check(files.first.map { $0.hunks.first?.newStart == 7 && $0.added == 1 && $0.removed == 1 && !$0.created } == true
              && files.last.map { $0.created && !$0.overwritten && $0.added == 1 && ChatChanges.outside($0.path, folder: folder) } == true, "acp: with its lines and their numbers, and that a file is new")

        // Copilot CLI writes what a subagent is told, says and runs into the chat's own file, by the subagent's id.
        let copilot = temp.appendingPathComponent("copilot/" + session)
        try fm.createDirectory(at: copilot, withIntermediateDirectories: true)
        let told = [
            #"{"type":"user.message","data":{"content":"Go"}}"#,
            #"{"type":"tool.execution_start","data":{"toolCallId":"t1","toolName":"task","arguments":{"description":"Change a line","prompt":"Change the one line","agent_type":"general-purpose"}}}"#,
            #"{"type":"subagent.started","agentId":"a1","data":{"toolCallId":"t1"}}"#,
            #"{"type":"user.message","agentId":"a1","data":{"content":"Change the one line","source":"agent-1"}}"#,
            #"{"type":"tool.execution_start","agentId":"a1","data":{"toolCallId":"t2","toolName":"edit","arguments":{"path":"/tmp/shop/agent.ts","old_str":"1","new_str":"2"}}}"#,
            #"{"type":"tool.execution_complete","agentId":"a1","data":{"toolCallId":"t2","success":true,"result":{"content":"File /tmp/shop/agent.ts updated with changes."}}}"#,
            #"{"type":"assistant.message","agentId":"a1","data":{"content":"agent.ts is changed."}}"#,
            #"{"type":"tool.execution_complete","data":{"toolCallId":"t1","success":true,"result":{"content":"agent.ts is changed."}}}"#,
            #"{"type":"assistant.message","data":{"content":"Done."}}"#,
            #"{"type":"user.message","data":{"content":"And the rest"}}"#,
            #"{"type":"assistant.message","data":{"content":"All done."}}"#,
        ]
        try Data((told.joined(separator: "\n") + "\n").utf8).write(to: copilot.appendingPathComponent("events.jsonl"))
        places.copilot = temp.appendingPathComponent("copilot")
        let own = AcpHistory.read(harness: "copilot", session: session, places: places)?.turns ?? []
        check(own.count == 2 && own.first.map { $0.items.count == 3 } == true, "acp: a subagent of Copilot CLI's makes no turn of the chat's: \(own.map(\.items.count))")

        func edits(_ harness: String, _ name: String, _ given: [String: Any], _ output: String, failed: Bool = false, diff: String? = nil, edited: Bool = true) -> [DiffModel] {
            var built = AcpHistory.Builder(harness)
            built.prompt("Go")
            built.call("c", name: name, input: given)
            built.result("c", output: output, failed: failed, diff: diff, edited: edited)
            var transcript = ChatTranscript(session: ChatSession(harness: harness, folder: "/p", model: "m", permission: .ask))
            for event in built.end() { transcript.apply(event) }
            return transcript.turns.first.map { ChatChanges.of($0) } ?? []
        }
        let text = "export const made = 1\n"
        for (harness, name, given, output, new) in [
            ("copilot", "create", ["path": "/p/a.ts", "file_text": text], "Created file /p/a.ts with 22 characters", true),
            ("goose", "write", ["path": "/p/a.ts", "content": text], "Created /p/a.ts (1 lines)", true),
            ("vibe", "write_file", ["path": "/p/a.ts", "content": text], #"{"bytes_written":22,"file_existed":false,"path":"/p/a.ts"}"#, true),
            ("vibe", "write_file", ["path": "/p/a.ts", "content": text], #"{"bytes_written":22,"file_existed":true,"path":"/p/a.ts"}"#, false),
            ("opencode", "write", ["filePath": "/p/a.ts", "content": text], "Wrote file successfully.", false),
            ("omp", "write", ["path": "/p/a.ts", "content": text], "Successfully wrote 22 bytes to a.ts", false),
            ("hermes", "write_file", ["path": "/p/a.ts", "content": text], #"{"bytes_written": 22, "dirs_created": true}"#, false),
        ] as [(String, String, [String: Any], String, Bool)] {
            let made = edits(harness, name, given, output)
            check(made.count == 1 && made[0].path == "/p/a.ts" && made[0].added == 1 && made[0].created == new && made[0].overwritten != new, "acp: \(harness)'s write is read, new only where it says so: \(made.map { ($0.created, $0.added) })")
        }
        for (harness, name, given) in [("copilot", "edit", ["path": "/p/a.ts", "old_str": "1", "new_str": "2"]), ("goose", "edit", ["path": "/p/a.ts", "before": "1", "after": "2"]),
                                       ("vibe", "edit", ["file_path": "/p/a.ts", "old_string": "1", "new_string": "2"]), ("opencode", "edit", ["filePath": "/p/a.ts", "oldString": "1", "newString": "2"]),
                                       ("hermes", "patch", ["path": "/p/a.ts", "old_string": "1", "new_string": "2"])] {
            let made = edits(harness, name, given, "done")
            check(made.count == 1 && made[0].added == 1 && made[0].removed == 1 && !made[0].created, "acp: \(harness)'s edit is read: \(made.map(\.added))")
        }
        check(edits("omp", "edit", ["input": "@@:open /p/a.ts\n@@:find\n1\n@@:rep\n2\n", "path": "/p/a.ts"], "[/p/a.ts]\n1:2", diff: "@@ -1 +1 @@\n-1\n+2\n").first?.added == 1, "acp: Oh My Pi's edit by the diff its records keep")
        // As Mistral Vibe keeps it: no words, and that the file was not there beside them.
        var vibe = AcpHistory.Builder("vibe")
        vibe.prompt("Go")
        vibe.call("c", name: "file_system.write_file", input: ["path": "/p/a.ts", "content": text])
        vibe.result("c", output: nil, failed: false, new: true)
        check(vibe.end().contains { if case .toolUpdated(_, let update) = $0 { update.diffs?.first?.created == true } else { false } }, "acp: Mistral Vibe's records say apart from the words that a file is new")
        // Said again as the conversation goes on, a new file reads as one that was there and empty: who saw it made knows better.
        let again = DiffModel.writing(text, path: "/p/a.ts", previous: ""), seen = DiffModel.writing(text, path: "/p/a.ts")
        check(!again.created && again.knownBetter(by: seen) && !seen.knownBetter(by: again) && !DiffModel.replacing("1", with: "2", path: "/p/a.ts").knownBetter(by: seen)
              && !again.knownBetter(by: .writing("another\n", path: "/p/a.ts")), "acp: a new file stays one when the harness says its turns again")
        check(edits("hermes", "patch", ["path": "/p/a.ts", "old_string": "1", "new_string": "2"], "no", edited: false).isEmpty
              && edits("goose", "write", ["path": "/p/a.ts", "content": text], "no", failed: true).isEmpty && edits("goose", "shell", ["command": "make"], "ok").isEmpty,
              "acp: a write that failed changed nothing, and a command says nothing of files")
    }

    /// A Hermes Agent conversation that was compacted reads as Hermes shows it. It compacts in place, keeping the turns it
    /// takes out of the context and copying the last ones, or goes on in a session of its own; an undone turn stays in the
    /// table too, and a subagent's session is a child of the one that called it.
    static func acpHermesCompacted() throws {
        let temp = fm.temporaryDirectory.appendingPathComponent("shellstar-acp-hermes-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        scratch.append(temp)
        func id(_ digit: Int) -> String { "local-" + String(repeating: String(digit), count: 64) }
        /// A row: its session, who said it, what and when, whether it is in the context, was compacted, and is the summary.
        typealias Row = (session: Int, role: String, text: String, at: Int, active: Int, compacted: Int, summary: Int)
        func read(_ name: String, _ session: Int, _ rows: [Row], indexed: Bool) -> [String] {
            let url = temp.appendingPathComponent(name)
            let more = indexed ? ", display_identity BLOB, display_order INTEGER, display_metadata TEXT" : ""
            var first: [String: Int] = [:]
            let values = rows.enumerated().map { index, row -> String in
                let words = "\(row.role)-\(row.text)-\(row.at)"
                let place = first[words] ?? index + 1
                first[words] = place
                let shown = indexed ? ", CAST('\(words)' AS BLOB), \(place), " + (row.text == "For the model" ? "'{\"model_only\":true}'" : "NULL") : ""
                return "('\(id(row.session))', '\(row.role)', '\(row.text)', \(row.at), \(row.active), \(row.compacted), \(row.summary)\(shown))"
            }
            sqlite3_close(database(url, [
                "CREATE TABLE sessions (id TEXT PRIMARY KEY, source TEXT, parent_session_id TEXT, end_reason TEXT, model_config TEXT)",
                """
                INSERT INTO sessions VALUES ('\(id(1))', 'local', NULL, 'compression', NULL),
                  ('\(id(2))', 'local', '\(id(1))', NULL, '{"model":"demo-model"}'),
                  ('\(id(3))', 'subagent', '\(id(1))', NULL, '{"_delegate_from":"\(id(1))"}'),
                  ('\(id(4))', 'local', '\(id(1))', NULL, '{"_branched_from":"\(id(1))"}'), ('\(id(5))', 'tool', '\(id(1))', NULL, 'not json')
                """,
                "CREATE TABLE messages (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL, role TEXT NOT NULL, content TEXT, timestamp REAL NOT NULL, "
                    + "active INTEGER NOT NULL DEFAULT 1, compacted INTEGER NOT NULL DEFAULT 0, _compressed_summary INTEGER NOT NULL DEFAULT 0\(more))",
                "INSERT INTO messages (session_id, role, content, timestamp, active, compacted, _compressed_summary\(indexed ? ", display_identity, display_order, display_metadata" : "")) VALUES "
                    + values.joined(separator: ", "),
            ]))
            var places = AcpHistory.Places()
            places.hermes = url
            places.fence = url
            return (AcpHistory.read(harness: "hermes", session: id(session), places: places)?.turns ?? []).flatMap(\.items).compactMap { item in
                switch item.content {
                case .user(let message): message.text
                case .assistant(let text): text.text
                default: nil
                }
            }
        }
        // In place: the first two turns out of the context, the third copied after the summary, a fourth, and one undone.
        let inPlace: [Row] = [
            (2, "user", "First", 1, 0, 1, 0), (2, "assistant", "One", 2, 0, 1, 0), (2, "user", "Again", 3, 0, 1, 0), (2, "assistant", "Two", 4, 0, 1, 0),
            (2, "user", "Third", 5, 0, 1, 0), (2, "assistant", "Three", 6, 0, 1, 0), (2, "user", "The summary", 7, 1, 0, 1),
            (2, "user", "Third", 5, 1, 0, 0), (2, "assistant", "Three", 6, 1, 0, 0), (2, "user", "Again", 8, 1, 0, 0), (2, "assistant", "Four", 9, 1, 0, 0),
            (2, "user", "Undone", 10, 0, 0, 0), (2, "assistant", "Never said", 11, 0, 0, 0),
        ]
        let wanted = ["First", "One", "Again", "Two", "Third", "Three", "Again", "Four"]
        let indexed = read("in-place.db", 2, inPlace + [(2, "user", "For the model", 12, 1, 0, 0)], indexed: true), older = read("older.db", 2, inPlace, indexed: false)
        check(indexed == wanted && older == wanted,
              "acp history: Hermes's compacted turns show once, in their place, and undone ones not at all: \(indexed) | \(older)")
        // A kept turn that was undone after the compaction does not come back by its first copy.
        let undone = read("undone.db", 2, inPlace.map { $0.summary == 0 && $0.active == 1 && $0.at < 7 ? ($0.session, $0.role, $0.text, $0.at, 0, 0, 0) : $0 }, indexed: true)
        check(undone == ["First", "One", "Again", "Two", "Again", "Four"], "acp history: nor does one undone later, by its first copy: \(undone)")
        // In a session of its own, which begins with the summary and the last turn; the subagent's, a branch's and a tool's
        // sessions are not the conversation.
        let rotated: [Row] = [
            (1, "user", "First", 1, 1, 0, 0), (1, "assistant", "One", 2, 1, 0, 0), (3, "user", "Look for the bug, the model wrote", 3, 1, 0, 0),
            (3, "assistant", "Found it", 4, 1, 0, 0), (4, "user", "In a branch", 5, 1, 0, 0), (5, "user", "A tool", 6, 1, 0, 0),
            (2, "user", "The summary", 7, 1, 0, 1), (2, "user", "First", 1, 1, 0, 0), (2, "assistant", "One", 2, 1, 0, 0), (2, "user", "Second", 8, 1, 0, 0),
            (2, "assistant", "Two", 9, 1, 0, 0),
        ]
        let whole = read("rotated.db", 1, rotated, indexed: true)
        check(whole == ["First", "One", "Second", "Two"], "acp history: one that went on in a new session has no subagent's prompt in it: \(whole)")
    }

    /// An element pointed at and a picture the model couldn't see come back as their chips in a conversation opened again:
    /// from the harness's records, and as its agent says the session again.
    static func acpElementsRestored() async throws {
        let line = #"[Browser: button "Sign In" [t1:e7] · #signin · localhost:5173/login]"#
        let words = line + "\nMake it blue\n[Image: /k/shot.png]"
        func fine(_ message: ChatUserMessage?, picture: String) -> Bool {
            message?.text == "Make it blue" && message?.attachments.map(\.kind) == [.element, .image] && message?.attachments.first?.element?.line == line
                && message?.attachments.first?.path == picture && message?.attachments.last?.path == "/k/shot.png" && message?.attachments.last?.blind == true
        }
        func person(_ events: [ChatEvent]) -> ChatUserMessage? { events.compactMap { if case .user(_, let message) = $0 { message } else { nil } }.last }
        var kept = AcpHistory.Builder("copilot")
        kept.prompt(words)
        check(fine(person(kept.end()), picture: ""), "acp history: an element pointed at comes back as its chip: \(person(kept.end()).map { "\($0)" } ?? "-")")

        func string(_ text: String) -> String { AcpJSON.string(text).text }
        func chunk(_ content: String) -> String {
            #"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"user_message_chunk","content":\#(content)}}}"#
        }
        let script = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#),
            .agent(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/load","params":{"sessionId":"ses_1"}}"#),
            .agent(chunk(#"{"type":"text","text":\#(string(words))}"#)),
            .agent(chunk(#"{"type":"image","mimeType":"image/png","data":"","uri":"file:///k/element.png"}"#)),
            .agent(#"{"jsonrpc":"2.0","id":2,"result":{\#(AcpScript.asking("opencode"))}}"#),
        ])
        let engine = AcpEngine(harness: "opencode") { _, _ in script.connection }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask, resume: "ses_1"))
        await watch.quiet()
        let said = person(watch.events)
        check(fine(said, picture: "/k/element.png") && watch.chat.turns.count == 1,
              "acp: an agent that says the session again gives the element its chip and its picture: \(said.map { "\($0)" } ?? "-")")
        await engine.stop()

        // Pi and Oh My Pi keep a picture's bytes, not its file: the element's has the chip for it, another is counted.
        func pi(_ pictures: Int) -> ChatUserMessage? {
            let image = #"{"type":"image","data":"AAAA","mimeType":"image/png"}"#
            let content = ([#"{"type":"text","text":\#(string(words))}"#] + Array(repeating: image, count: pictures)).joined(separator: ",")
            var history = PiReplay(tag: "pi", folder: "/p")
            history.take(PiJSON.parse(#"{"role":"user","content":[\#(content)]}"#)!)
            return person(history.end())
        }
        check(fine(pi(1), picture: "") && fine(pi(0), picture: "") && pi(2)?.text == "Make it blue\n[1 picture]",
              "pi: an element pointed at comes back as its chip, and its picture is not counted: \(pi(1).map { "\($0)" } ?? "-") \(pi(2)?.text ?? "-")")
    }

    /// The lists the sidebar reads have the Chat view's own conversations too: Hermes Agent's gateway keeps them as
    /// "local" with "acp" as the surface that began them, Goose as sessions of type "acp".
    static func acpListed() throws {
        let temp = fm.temporaryDirectory.appendingPathComponent("shellstar-acp-listed-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        scratch.append(temp)
        let folder = "/Users/someone/proj", other = "/Users/someone/notes"
        func hermes(_ name: String, created: Bool) -> URL {
            let url = temp.appendingPathComponent(name)
            let surface = created ? ", created_source TEXT" : ""
            func row(_ id: String, _ source: String, _ made: String, _ at: Int, in cwd: String) -> String {
                "('\(id)', '\(source)'\(created ? ", '\(made)'" : ""), '\(cwd)', \(at), 2, 'Chat \(id.suffix(4))', \(at))"
            }
            let hex = { (n: Int) in "local-" + String(repeating: String(n), count: 16) }
            sqlite3_close(database(url, [
                "CREATE TABLE sessions (id TEXT PRIMARY KEY, source TEXT NOT NULL\(surface), cwd TEXT, started_at REAL NOT NULL, message_count INTEGER, title TEXT, last_activity_at REAL)",
                "INSERT INTO sessions (id, source\(created ? ", created_source" : ""), cwd, started_at, message_count, title, last_activity_at) VALUES "
                    + [row(hex(1), "cli", "cli", 1_797_400_001, in: folder), row(hex(2), "local", "acp", 1_797_400_002, in: folder), row(hex(3), "local", "cli", 1_797_400_003, in: folder),
                       row(hex(4), "acp", "acp", 1_797_400_004, in: folder), row(hex(5), "local", "telegram", 1_797_400_005, in: folder), row(hex(6), "telegram", "telegram", 1_797_400_006, in: folder),
                       row(hex(7), "oneshot", "oneshot", 1_797_400_007, in: folder), row(hex(8), "local", "acp", 1_797_400_008, in: other)].joined(separator: ", "),
            ]))
            return url
        }
        let listed = HermesStore.list(for: folder, at: hermes("state.db", created: true)).map { String($0.id.prefix(7)) }
        check(listed == ["local-4", "local-3", "local-2", "local-1"],
              "Hermes Agent's list has the Chat view's conversations, kept as local by its gateway, and its terminal's: \(listed)")
        let older = HermesStore.list(for: folder, at: hermes("old.db", created: false)).map { String($0.id.prefix(7)) }
        check(older == ["local-4", "local-1"], "Without the surface that began them, a local one is not taken for a terminal's: \(older)")

        let goose = temp.appendingPathComponent("sessions.db")
        sqlite3_close(database(goose, [
            "CREATE TABLE sessions (id TEXT PRIMARY KEY, name TEXT NOT NULL DEFAULT '', session_type TEXT NOT NULL DEFAULT 'user', working_dir TEXT NOT NULL, updated_at TIMESTAMP)",
            "CREATE TABLE messages (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL, role TEXT NOT NULL, content_json TEXT NOT NULL, created_timestamp INTEGER NOT NULL)",
            """
            INSERT INTO sessions (id, name, session_type, working_dir, updated_at) VALUES ('20261221_1', 'In the terminal', 'user', '\(folder)', '2026-12-21 10:00:00'),
              ('20261221_2', 'In the Chat view', 'acp', '\(folder)', '2026-12-21 11:00:00'), ('20261221_3', 'A helper', 'sub_agent', '\(folder)', '2026-12-21 12:00:00'),
              ('20261221_4', 'Scheduled', 'scheduled', '\(folder)', '2026-12-21 13:00:00')
            """,
            "INSERT INTO messages (session_id, role, content_json, created_timestamp) VALUES " + (1 ... 4).map {
                "('20261221_\($0)', 'user', '[{\"type\":\"text\",\"text\":\"Hi\"}]', \(1_797_400_000 + $0))"
            }.joined(separator: ", "),
        ]))
        let geese = GooseStore.list(for: folder, at: goose).map(\.title)
        check(geese == ["In the Chat view", "In the terminal"], "Goose's list has the Chat view's conversations, not a helper's or a job's: \(geese)")
    }

    /// A file written whole is taken for one the call made only where that is known: the agent says so, or the file was
    /// not there as the call began. One written over is marked so, for Review not to send it to the Trash.
    static func acpOverwrites() async throws {
        func diff(_ old: String?) -> AcpJSON {
            var block: [String: AcpJSON] = ["type": .string("diff"), "path": .string("/p/a.txt"), "newText": .string("new\n")]
            if let old { block["oldText"] = .string(old) }
            return .array([.object(block)])
        }
        let said = Acp.diffs(diff(nil)), there = Acp.diffs(diff(nil)) { _ in true }
        let absentWhole = Acp.diffs(diff(nil)) { _ in false }
        check(said.first.map { !$0.created && $0.overwritten } == true && there.first?.created == false && there.first?.overwritten == true
              && absentWhole.first.map { $0.created && !$0.overwritten } == true,
              "acp: a diff without old text is a new file only where the file was known not to be there; unknown is written over, which Revert leaves")
        // Written whole at a path whose state is not known (relative, or replayed as a session loads): Revert File
        // leaves it and says why, and never sends it to the Trash.
        let folder = fm.temporaryDirectory.appendingPathComponent("shellstar-acp-revert-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        scratch.append(folder)
        let written = folder.appendingPathComponent("notes.txt")
        try Data("new\n".utf8).write(to: written)
        let unsure = Acp.diffs(.array([.object(["type": .string("diff"), "path": .string("notes.txt"), "newText": .string("new\n")])])).first
        var refusal: ChatRevert.Failure?
        if let unsure {
            do { try ChatRevert.revert(unsure.hunks, of: unsure, folder: folder.path, whole: true, since: .distantPast) } catch { refusal = error as? ChatRevert.Failure }
        }
        check(unsure?.overwritten == true && refusal == .overwritten("notes.txt") && fm.fileExists(atPath: written.path),
              "acp: Revert File leaves a file written whole whose state was not known: \(String(describing: refusal))")
        let empty = Acp.diffs(diff("")), absent = Acp.diffs(diff("")) { _ in false }
        check(empty.first.map { !$0.created && !$0.overwritten && $0.added == 1 && $0.removed == 0 } == true && absent.first?.created == true,
              "acp: empty old text is a file that was there and empty, unless it was not there")
        let input = AcpJSON.parse(#"{"path":"/p/README.md","file_text":"Hello\n"}"#)
        let unknown = AcpHarness.diffs(input: input, output: nil), new = AcpHarness.diffs(input: input, output: nil) { _ in false }
        let over = AcpHarness.diffs(input: input, output: nil) { _ in true }
        check(unknown.first.map { !$0.created && $0.overwritten } == true && new.first.map { $0.created && !$0.overwritten } == true
              && over.first.map { !$0.created && $0.overwritten } == true,
              "acp: Goose's and Oh My Pi's write is a new file only where the file was not there")
        check(DiffModel.writing("a", path: "/p/a").created && !DiffModel.writing("a", path: "/p/a").overwritten
              && DiffModel.writing("a", path: "/p/a", previous: "b").created == false,
              "A harness that knows a file is new still says so")

        // The engine looks at the files as it first hears of a call.
        let temp = fm.temporaryDirectory.appendingPathComponent("shellstar-acp-overwrite-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        scratch.append(temp)
        let kept = temp.appendingPathComponent("README.md").path, made = temp.appendingPathComponent("new.md").path
        try Data("Old\n".utf8).write(to: URL(fileURLWithPath: kept))
        func update(_ id: String, _ status: String, _ fields: String) -> AcpScript.Step {
            .agent(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"tool_call\#(status == "pending" ? "" : "_update")","toolCallId":"\#(id)","kind":"edit","title":"write","status":"\#(status)"\#(fields)}}}"#)
        }
        let hello = #"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#
        let script = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#), .agent(hello),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#), .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking("goose"))}}"#),
            .app(#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[{"type":"text","text":"Go"}]}}"#),
            update("w1", "pending", #","rawInput":{"path":"\#(kept)","file_text":"New\n"}"#),
            update("w1", "completed", ""),
            update("w2", "pending", #","rawInput":{"path":"\#(made)","file_text":"Made\n"}"#),
            update("w2", "completed", ""),
            update("w3", "pending", #","content":[{"type":"diff","path":"\#(kept)","newText":"Said new\n"}]"#),
            update("w3", "completed", ""),
            .agent(#"{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}"#),
        ])
        let engine = AcpEngine(harness: "goose") { _, _ in script.connection }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: temp.path, model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        let chat = await watch.wait { $0.turns.last?.stop != nil }
        let diffs = chat.turns.flatMap(\.items).compactMap { item -> DiffModel? in if case .tool(let call) = item.content { call.diffs.first } else { nil } }
        check(diffs.map(\.path) == [kept, made, kept] && diffs.map(\.created) == [false, true, false] && diffs.map(\.overwritten) == [true, false, true],
              "acp: a file that was there is written over, one that was not is made, whatever the agent says: \(diffs.map { ($0.created, $0.overwritten) })")
        await engine.stop()
    }

    /// The launcher's stand-in for a harness starts the ACP agent omlx-cli has no word for. The script makes it, and
    /// takes it away as it ends, also when the agent never started.
    static func acpStandInFolder() throws {
        let script = try String(contentsOfFile: "Shellstar.command", encoding: .utf8)
        var functions = ""
        for name in ["whole_paths", "clear_of_project", "stand_in", "drop_stand_in", "cleanup", "embedded_tool", "embedded_chat"] {
            guard let start = script.range(of: "\n\(name)() {"), let end = script[start.upperBound...].range(of: "\n}\n") else {
                return check(false, "acp: the launcher has \(name)")
            }
            functions += String(script[start.lowerBound ..< end.upperBound])
        }
        guard let asked = script.range(of: "\nruns_omlx() {"), let line = script[asked.upperBound...].firstIndex(of: "\n") else {
            return check(false, "acp: the launcher has runs_omlx")
        }
        functions += script[asked.lowerBound ..< line]
        let temp = fm.temporaryDirectory.appendingPathComponent("shellstar-acp-standin-" + UUID().uuidString, isDirectory: true)
        let programs = temp.appendingPathComponent("bin"), kept = temp.appendingPathComponent("temp")
        for folder in [programs, kept] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        scratch.append(temp)
        for name in ["hermes", "vibe", "vibe-acp", "vibe-app-server"] {
            let program = programs.appendingPathComponent(name)
            try "#!/bin/sh\necho \"\(name) $* $PATH\"\n".write(to: program, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        }
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", functions + """

            PIPED=1; ENGINE=omlx; OMLX_CLI=/bin/omlx-cli; LAUNCHER=(/bin/omlx-cli); PIPE_WORDS=(acp); STAND_IN=""
            stand_in hermes
            made=$STAND_IN; [ -x "$made/hermes" ] && printf 'made|'
            ( clear_of_project /; case "$PATH" in "$made:"*) printf 'path|' ;; esac )
            "$made/hermes" chat --tui acp; "$made/hermes" --version
            drop_stand_in; [ -e "$made" ] || printf 'gone|'
            stand_in vibe; "$STAND_IN/vibe" acp; drop_stand_in
            PIPE_WORDS=(app-server); stand_in vibe; "$STAND_IN/vibe" app-server; drop_stand_in
            PIPE_WORDS=(); stand_in hermes; "$STAND_IN/hermes" chat acp; drop_stand_in
            stand_in absent; printf '%s|' "${STAND_IN:-none}"
            ENGINE=ollama; stand_in hermes; printf '%s|' "${STAND_IN:-none}"
            """]
        let path = programs.path + ":/usr/bin:/bin"
        process.environment = ["PATH": path, "TMPDIR": kept.path]
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        check(said == "made|path|hermes acp \(path)\nhermes --version \(path)\ngone|vibe-acp  \(path)\nvibe-app-server  \(path)\nhermes chat acp \(path)\nnone|none|",
              "acp: the stand-in's folder is made, on omlx-cli's PATH, starts the agent or the program itself, and is taken away: \(said)")
        let left = (try? fm.contentsOfDirectory(atPath: kept.path)) ?? []
        check(left.isEmpty, "acp: no folder of the stand-in is left: \(left)")
        func body(_ name: String) -> String {
            guard let start = functions.range(of: "\n\(name)() {"), let end = functions[start.upperBound...].range(of: "\n}\n") else { return "" }
            return String(functions[start.lowerBound ..< end.upperBound])
        }
        let chat = body("embedded_chat")
        check(body("cleanup").contains("\n  drop_stand_in\n") && !body("embedded_tool").contains("stand_in \"$")
              && (chat.range(of: "stand_in \"$TOOL\"").map { $0.lowerBound < (chat.range(of: "embedded_tool \"$@\"")?.lowerBound ?? chat.startIndex) } ?? false),
              "acp: the script makes the stand-in before the tool runs beside it, and its exit takes it away")
    }

    /// A harness the app's helper becomes starts with no signal blocked, though the helper works out what to run on a
    /// thread of the concurrency pool, whose signals are. Goose's agent, started with SIGCHLD blocked, never heard that
    /// a command it ran had ended, and no harness heard the app's HUP or TERM.
    static func acpSignals() throws {
        let me = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: me)
        process.arguments = [me]
        process.environment = ["SHELLSTAR_TEST_STANDIN": "become", "SHELLSTAR_TEST_THEN": "mask", "PATH": "/usr/bin:/bin"]
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        let blocked = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        check(process.terminationStatus == 0 && blocked == "\n", "acp: the harness the helper becomes has no signal blocked: \(blocked)")
    }

    /// The folder's instructions reach Goose's agent on pipes through its Top Of Mind extension, after the person's own.
    static func acpGooseInstructions() throws {
        let script = try String(contentsOfFile: "Shellstar.command", encoding: .utf8)
        guard let start = script.range(of: "acp_folder_words() {"),
              let end = script.range(of: "\n}\n", range: start.upperBound ..< script.endIndex) else {
            check(false, "acp: the launcher's acp_folder_words")
            return
        }
        let function = String(script[start.lowerBound ..< end.upperBound])
        func run(_ tool: String, piped: Bool, own: String?) -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            let body = function + """
                PIPED=\(piped ? 1 : 0); POST_WORDS=(); INSTRUCTION_WORDS=(--system=$'First\\nline' --system=Second --other)
                acp_folder_words \(tool)
                printf '%s|' "${#INSTRUCTION_WORDS[@]}" "${GOOSE_MOIM_MESSAGE_TEXT-unset}"
                """
            process.arguments = ["-c", body]
            var environment = ["PATH": "/usr/bin:/bin"]
            if let own { environment["GOOSE_MOIM_MESSAGE_TEXT"] = own }
            process.environment = environment
            let out = Pipe()
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return "" }
            process.waitUntilExit()
            return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        check(run("goose", piped: true, own: nil) == "0|First\nline\n\nSecond|", "acp: Goose's agent gets the instructions as its top of mind")
        check(run("goose", piped: true, own: "Mine") == "0|Mine\n\nFirst\nline\n\nSecond|", "acp: after the person's own")
        check(run("goose", piped: false, own: nil) == "3|unset|", "acp: Goose's terminal keeps its --system")
        check(run("qwen", piped: true, own: nil) == "3|unset|", "acp: another harness's instructions stay as they were")
    }

    /// Hermes Agent says once, as a new chat begins, that it runs commands without asking; OpenCode is sent the cancel
    /// once more before its program is ended.
    static func acpCaveatsAndCancel() async throws {
        let hello = #"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#
        for resume in [nil, "ses_1"] as [String?] {
            let opened = resume == nil ? #"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking("hermes"))}}"# : #"{"jsonrpc":"2.0","id":2,"result":{\#(AcpScript.asking("hermes"))}}"#
            let script = AcpScript([
                .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#), .agent(hello),
                .app(resume == nil ? #"{"jsonrpc":"2.0","id":2,"method":"session/new"}"# : #"{"jsonrpc":"2.0","id":2,"method":"session/load","params":{"sessionId":"ses_1"}}"#),
                .agent(opened),
            ])
            let engine = AcpEngine(harness: "hermes") { _, _ in script.connection }
            let watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask, resume: resume))
            await watch.quiet()
            let notes = watch.events.compactMap { if case .notice(_, let note) = $0 { note } else { nil } }
            let said = notes.filter { $0.text.contains("Runs commands without asking") }
            check(resume == nil ? said.count == 1 && said[0].level == .info : said.isEmpty,
                  "acp: Hermes says it runs commands without asking \(resume == nil ? "once, in a new chat" : "not again, in a loaded one"): \(notes)")
            await engine.stop()
        }
        for (harness, again) in [("opencode", true), ("goose", false)] {
            let cancel = #"{"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":"ses_1"}}"#
            var steps: [AcpScript.Step] = [
                .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#), .agent(hello),
                .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#), .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking(harness))}}"#),
                .app(#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[{"type":"text","text":"Go"}]}}"#),
                .agent(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Working"}}}}"#),
                .app(cancel),
            ]
            if again { steps.append(.app(cancel)) }
            let script = AcpScript(steps)
            let engine = AcpEngine(harness: harness, grace: .milliseconds(150)) { _, _ in script.connection }
            let watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
            try await engine.send(ChatUserMessage(text: "Go"))
            await watch.quiet()
            await engine.interrupt()
            let chat = await watch.wait(.seconds(3))
            let cancels = script.log.filter { $0.contains("session/cancel") }.count
            check(cancels == (again ? 2 : 1) && script.mismatches.isEmpty && script.stops == 1 && chat.turns.last?.stop == .cancelled,
                  "acp: \(harness) is sent the cancel \(again ? "twice" : "once") before its program is ended: \(script.log.suffix(3)) \(script.mismatches)")
        }
        // A turn that ends after the first cancel is not cancelled again.
        let script = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#), .agent(hello),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#), .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking("opencode"))}}"#),
            .app(#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[{"type":"text","text":"Go"}]}}"#),
            .app(#"{"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":"ses_1"}}"#),
            .agent(#"{"jsonrpc":"2.0","id":3,"result":{"stopReason":"cancelled"}}"#),
        ])
        let engine = AcpEngine(harness: "opencode", grace: .milliseconds(150)) { _, _ in script.connection }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await engine.interrupt()
        try await Task.sleep(for: .milliseconds(300))
        check(script.mismatches.isEmpty && script.stops == 0 && watch.chat.turns.last?.stop == .cancelled,
              "acp: OpenCode's turn that stopped is left alone: \(script.mismatches)")
        await engine.stop()
    }
}
