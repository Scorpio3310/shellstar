import Foundation

// What an agent of a chat did: from what the chat hears of it while it works, and from its harness's records, also after a quit. The
// records in Tests/Fixtures/agents are from conversations with a canned model (28 December 2026: Claude Code 2.1.353, Codex 0.179.0,
// Mistral Vibe 3.2.9, OpenCode 1.19.6, Copilot CLI 1.0.129), cut to what is read. Part of SHELLSTAR_TEST_ONLY=crew.

extension Tests {
    @MainActor static func agentWork() async throws {
        let temp = fm.temporaryDirectory.appendingPathComponent("agent-records-" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: temp) }
        let places = try agentPlaces(temp)
        try await agentsAfterQuit(places)
        try agentRecordsApart(places, temp)
        try await agentWorkLive()
        try await agentWorkFollows(places, temp)
        agentPageWords()
    }

    private static let shop = "/Users/someone/shop"
    private static let conversations = ["claude": "42351b1b-3b62-447f-9064-1061e2741842", "codex": "01a2b9c6-d59c-78e2-ba03-a33068c6567e", "vibe": "c6ba85ed-742a-1233-f7e3-216cc7a3932c",
                                        "opencode": "ses_d462d70f9ffexc8cao5Xkyecgn", "copilot": "4da6e661-1ba7-41a6-8463-4b4c102a448e"]
    private static func agentPlaces(_ temp: URL) throws -> AgentRecords.Places {
        let kept = URL(fileURLWithPath: "Tests/Fixtures/agents", isDirectory: true)
        try fm.createDirectory(at: temp.appendingPathComponent("claude"), withIntermediateDirectories: true)
        try fm.copyItem(at: kept.appendingPathComponent("claude"), to: temp.appendingPathComponent("claude/-Users-someone-shop"))
        for name in ["codex", "vibe", "copilot"] { try fm.copyItem(at: kept.appendingPathComponent(name), to: temp.appendingPathComponent(name)) }
        let database = temp.appendingPathComponent("opencode.db")
        func quoted(_ value: Any?) -> String { value.map { $0 is NSNumber ? "\($0)" : "'" + "\($0)".replacingOccurrences(of: "'", with: "''") + "'" } ?? "NULL" }
        var statements = ["CREATE TABLE session (id TEXT PRIMARY KEY, parent_id TEXT, directory TEXT, title TEXT, time_created INTEGER, time_updated INTEGER)",
                          "CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, time_updated INTEGER, data TEXT)",
                          "CREATE TABLE part (id TEXT PRIMARY KEY, message_id TEXT, session_id TEXT, time_created INTEGER, time_updated INTEGER, data TEXT)"]
        for line in try String(contentsOf: kept.appendingPathComponent("opencode.jsonl"), encoding: .utf8).split(separator: "\n") {
            guard var row = AcpHistory.object(line), let table = row.removeValue(forKey: "table") as? String else { continue }
            let names = row.keys.sorted()
            statements.append("INSERT INTO \(table) (\(names.joined(separator: ", "))) VALUES (\(names.map { quoted(row[$0]) }.joined(separator: ", ")))")
        }
        _ = Self.database(database, statements)
        var places = AgentRecords.Places()
        places.claude = temp.appendingPathComponent("claude")
        places.codex = temp.appendingPathComponent("codex")
        places.others.vibe = temp.appendingPathComponent("vibe")
        places.others.copilot = temp.appendingPathComponent("copilot")
        places.others.opencode = database
        places.others.fence = temp.appendingPathComponent("fence")
        return places
    }

    /// What an agent's page would show, in short: thoughts in brackets, calls with a mark, and what they gave back.
    private static func shown(_ turns: [ChatTurn]) -> [String] {
        turns.flatMap(\.items).compactMap { item in
            switch item.content {
            case .assistant(let text): text.text
            case .thinking(let thought): "(" + (thought.summary ?? thought.text) + ")"
            case .tool(let call): "> \(call.title.split(separator: "/").last ?? "") \(call.status): \(call.output.split(separator: "\n").joined(separator: "|"))"
            default: nil
            }
        }
    }
    /// A chat as the app has it after a new start: its turns from the harness's records, and no program.
    @MainActor private static func restored(_ harness: String, _ places: AgentRecords.Places) -> ChatSessionController {
        let session = conversations[harness] ?? ""
        let chat = ChatSessionController(harness: harness, folder: shop, model: large, session: session) { _ in throw ChatEngineError.notRunning }
        chat.load(["claude", "codex"].contains(harness) ? ChatHistory.read(harness: harness, folder: shop, session: session, claude: places.claude, codex: places.codex, pictures: nil)
                  : AcpHistory.read(harness: harness, session: session, folder: shop, places: places.others))
        return chat
    }

    @MainActor private static func agentsAfterQuit(_ places: AgentRecords.Places) async throws {
        let run = "> echo first line; sleep 2; echo second line; sleep 2; echo third line done: first line|second line|third line"
        for harness in ["claude", "codex", "vibe", "opencode", "copilot"] {
            let chat = restored(harness, places), agents = ChatAgents.all(of: chat)
            check(agents.count == 2 && agents.allSatisfy { $0.state == .done } && agents.allSatisfy { $0.says?.isEmpty == false }, "Agents after a quit: \(harness): both are in the chat, done, each with its report: \(agents.map { "\($0.state) \($0.says ?? "-")" })")
            for (agent, word) in zip(agents, ["one", "two"]) {
                let work = AgentWork(agent, of: chat, places: places)
                await work.follow(agent, in: chat)
                let said = shown(work.conversation.turns)
                let fine = switch harness {
                case "opencode": said.count == 2 && said[0].hasPrefix("> touch allowed") && said[0].contains(" done: ") && said[1] == "The command said: (no output)"
                default: said.first == "(The person wants the sums checked. First I run the tests.)" && said.contains("I run the rounding tests first, step 1.") && said.contains(run) && said.last?.hasPrefix("## What I found, \(word)") == true
                }
                check(work.record == .found && fine, "Agents after a quit: \(harness): what agent \(word) thought, said and did: \(said)")
                check(work.conversation.transcript.openTurn == nil && work.conversation.turns.count == 1, "Agents after a quit: \(harness): and nothing of it is open: \(work.conversation.turns.count)")
            }
        }
    }

    private static func agentRecordsApart(_ places: AgentRecords.Places, _ temp: URL) throws {
        func key(_ harness: String, _ call: String, agent: String? = nil, session: String? = nil) -> AgentRecords.Key { .init(harness: harness, session: session ?? conversations[harness] ?? "", folder: shop, call: call, agent: agent) }
        let none = [key("claude", "toolu_other"), key("codex", "call_other"), key("vibe", "effect-other"), key("opencode", "call_other"), key("copilot", "call_other"), key("qwen", "x"), key("claude", "toolu_call0001a", session: "../../etc"),
                    key("vibe", "x", agent: "../secrets"), key("claude", "x", agent: "../../x")]
        let found = none.filter { key in AgentRecords.find(key, in: places).flatMap { AgentRecords.stamp($0) } != nil }
        check(found.isEmpty, "Agents' records: a call that started none has none, and nothing outside the store is read: \(found)")
        check(AgentRecords.Key.call("history-copilot-tool-call-1", "copilot") == "call-1" && AgentRecords.Key.call("call-1", "copilot") == "call-1", "Agents' records: a call from the records has the harness's id")
        check(AgentRecords.find(key("codex", "x", agent: "01a2b9c6-df25-7990-aaac-0339e39e05d8"), in: places).flatMap { AgentRecords.stamp($0) } != nil, "Agents' records: an agent that is known is found by its own id")
    }

    /// A chat whose engine says what its agents do: Claude Code's and Copilot's under the call, Codex's in a conversation of its own.
    @MainActor private static func agentWorkLive() async throws {
        // Of Vibe's the chat has the one step that was asked about, and the rest is in the record.
        let vibe = FakeChatEngine(harness: "vibe"), asks = ChatSessionController(harness: "vibe", folder: "/p", model: large, session: nil) { _ in vibe }
        try await asks.send("Go")
        await vibe.say(.toolStarted(id: "spawn", name: "agents.spawn", kind: .other, title: "Look at the cart"), .toolInput(id: "spawn", #"{"task":"Look at the cart"}"#),
                       .agent(ChatAgent(id: "spawn", call: "spawn", task: "Look at the cart", name: "reviewer-one", state: .working, began: Date(), asks: true)),
                       .child(of: "spawn", .toolStarted(id: "run", name: "bash", kind: .execute, title: "npm test")),
                       .child(of: "spawn", .approval(id: "ask", ChatApproval(tool: "run", kind: .execute, summary: "Run npm test"))))
        _ = await until { asks.pendingApproval != nil }
        check(asks.agents.all.first.map { AgentWork.said($0, in: asks) == nil } == true, "Agent at work: what Vibe asks about is not all that its agent does: the page goes by the record")
        check(asks.asker(of: "ask") == "Agent reviewer-one: Look at the cart", "Agent at work: a question says which agent asks, by its name: \(asks.asker(of: "ask") ?? "nobody")")
        // Two under one call ask together, and one of which nobody knows which it is.
        let several = FakeChatEngine(harness: "codex"), pair = ChatSessionController(harness: "codex", folder: "/p", model: large, session: nil) { _ in several }
        try await pair.send("Go")
        await several.say(.toolStarted(id: "lead-call", name: "spawn_agent", kind: .other, title: "Lead the others"), .agent(ChatAgent(id: "lead", call: "lead-call", task: "Lead the others", state: .working, asks: true)),
                        .agent(ChatAgent(id: "inner", call: "lead-call", by: "lead", task: "Check the codes", state: .working, asks: true)),
                        .child(of: "lead-call", .approval(id: "one", ChatApproval(tool: nil, kind: .execute, summary: "Run one", asker: .agent("inner")))), .child(of: "lead-call", .approval(id: "two", ChatApproval(tool: nil, kind: .execute, summary: "Run two", asker: .agent("lead")))),
                        .approval(id: "three", ChatApproval(tool: nil, kind: .execute, summary: "Run three", asker: .unknown)), .approval(id: "four", ChatApproval(tool: nil, kind: .execute, summary: "Run four")))
        _ = await until { pair.transcript.item("four") != nil }
        let names = ["one", "two", "three", "four"].map { pair.asker(of: $0) }
        check(names == ["Agent: Check the codes", "Agent: Lead the others", "An agent asks", nil], "Agent at work: each of two that ask together is named by itself, and none where it isn't sure: \(names)")

        let engine = FakeChatEngine(harness: "claude"), chat = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in engine }
        try await chat.send("Go")
        func agent(_ state: ChatAgent.State = .working) -> ChatAgent { ChatAgent(id: "task-1", call: "call-1", task: "Look at the cart", state: state, began: Date(), start: "call-1") }
        await engine.say(.toolStarted(id: "call-1", name: "Agent", kind: .other, title: "Look at the cart"), .toolInput(id: "call-1", #"{"description":"Look at the cart","prompt":"You are a reviewer. Look at the cart."}"#), .agent(agent()))
        _ = await until { chat.agents.all.count == 1 }
        check(AgentWork.said(agent(), in: chat) == nil, "Agent at work: before its first word there is nothing to show")
        await engine.say(.child(of: "call-1", .text(id: "w1", "I run the tests.")), .child(of: "call-1", .toolStarted(id: "run-1", name: "Bash", kind: .execute, title: "npm test")), .child(of: "call-1", .toolInput(id: "run-1", #"{"command":"npm test"}"#)),
                         .child(of: "call-1", .toolUpdated(id: "run-1", ChatToolUpdate(status: .running))), .child(of: "call-1", .approval(id: "ask", ChatApproval(tool: "run-1", kind: .execute, summary: "Run npm test", options: [.once, .deny]))),
                         .text(id: "m1", "They are on it."))
        _ = await until { chat.items.contains { $0.id == "m1" } }
        var said = AgentWork.said(agent(), in: chat)
        check(said.map { shown($0.turns).map { $0.prefix(16) } } == ["I run the tests.", "> npm test pendi"] || said?.turns.first?.items.map(\.id) == ["w1", "run-1"], "Agent at work: its words and steps, without the chat's and without the card, which is in the chat: \(said?.turns.first?.items.map(\.id) ?? [])")
        check(said?.openTurn != nil && said?.turns.first?.items.allSatisfy { $0.parent == nil } == true, "Agent at work: they are its own conversation's, which goes on")
        said = AgentWork.said(agent(.done), in: chat)
        check(said?.openTurn == nil && said?.turns.first?.stop == .endTurn, "Agent done: its conversation is over")
        let work = AgentWork(agent(), of: chat)
        if let said { work.show(said) }
        check(work.record == .found && work.conversation.turns.first?.items.count == 2 && !work.conversation.running, "Agent at work: its page has it in a conversation without a program")

        let codex = FakeChatEngine(harness: "codex"), other = ChatSessionController(harness: "codex", folder: "/p", model: large, session: nil) { _ in codex }
        try await other.send("Go")
        await codex.say(.toolStarted(id: "spawn", name: "spawn_agent", kind: .other, title: "Look"), .agent(ChatAgent(id: "thread-1", call: "spawn", task: "Look", state: .working)),
                        .work(of: "thread-1", .turnStarted(id: "t")), .work(of: "thread-1", .textDelta(id: "a", "I ")), .work(of: "thread-1", .textDelta(id: "a", "look.")),
                        .work(of: "thread-1", .toolStarted(id: "c", name: "commandExecution", kind: .execute, title: "ls")), .work(of: "thread-1", .toolUpdated(id: "c", ChatToolUpdate(status: .running))), .work(of: "thread-1", .toolOutputDelta(id: "c", "cart.ts\n")))
        _ = await until { if case .tool(let call)? = other.works["thread-1"]?.item("c")?.content { !call.output.isEmpty } else { false } }
        let own = AgentWork.said(ChatAgent(id: "thread-1", call: "spawn", task: "Look", state: .working), in: other)
        check(own.map { shown($0.turns) } == ["I look.", "> ls running: cart.ts"] && own?.openTurn != nil, "Agent at work: Codex's words as they come and what its command prints: \(own.map { shown($0.turns) } ?? [])")
        check(!other.items.contains { ["a", "c"].contains($0.id) } && other.transcript.turns.count == 1, "Agent at work: and none of it is in the chat's column: \(other.items.map(\.id))")
        let since = Date(timeIntervalSince1970: 100)
        var list = ChatAgents()
        list.take(ChatAgent(id: "x", call: "x", task: "x", state: .working, step: "Reading a"), at: since)
        list.take(ChatAgent(id: "x", call: "x", task: "x", state: .working, step: "Reading a", asks: true), at: since + 9)
        check(list.all[0].since == since, "Agent at work: a step keeps its time as other things change")
        list.take(ChatAgent(id: "x", call: "x", task: "x", state: .working, step: "Reading b"), at: since + 12)
        check(list.all[0].since == since + 12, "Agent at work: and the next one has its own")
    }

    /// Mistral Vibe's and OpenCode's agents at work are read as their records grow.
    @MainActor private static func agentWorkFollows(_ places: AgentRecords.Places, _ temp: URL) async throws {
        let child = "child-a6a6d9fcc46d3cc2e1187fd9", folder = temp.appendingPathComponent("vibe/unified/\(child)"), journal = folder.appendingPathComponent("journal/0000000000000006.jsonl")
        let whole = try String(contentsOf: journal, encoding: .utf8).split(separator: "\n").map { String($0) + "\n" }
        // As it was before Vibe's last picture of it: that one had no words yet.
        let generation = folder.appendingPathComponent("generations/0000000000000005")
        try fm.createDirectory(at: generation, withIntermediateDirectories: true)
        try Data(#"{"projection_state":{"chunks":[]}}"#.utf8).write(to: generation.appendingPathComponent("manifest.json"))
        try Data(#"{"generation":"0000000000000005","session_id":"\#(child)","snapshot_sequence":5}"#.utf8).write(to: folder.appendingPathComponent("CURRENT"))
        try fm.removeItem(at: folder.appendingPathComponent("journal/0000000000000035.jsonl"))
        try Data(whole[0].utf8).write(to: journal)
        let chat = ChatSessionController(harness: "vibe", folder: shop, model: large, session: conversations["vibe"]) { _ in throw ChatEngineError.notRunning }
        var agent = ChatAgent(id: "effect-1", call: "effect-1", task: "Look", state: .working, began: Date(), record: child)
        let work = AgentWork(agent, of: chat, places: places), following = Task { await work.follow(agent, in: chat) }
        _ = await until { work.record == .found }
        var said = shown(work.conversation.turns)
        check(said.count == 3 && said[1] == "I run the rounding tests first, step 1." && said[2].hasSuffix("running: ") && work.conversation.transcript.openTurn != nil, "Agent at work: Vibe's is read from its journal, and what runs in it runs: \(said)")
        try Data(whole.dropLast().joined().utf8).write(to: journal)
        _ = await until { work.conversation.turns.first?.items.count ?? 0 > 3 }
        said = shown(work.conversation.turns)
        check(said.contains { $0.hasSuffix("done: first line|second line|third line") } && said.contains("Now the file itself."), "Agent at work: and again as it grows: \(said)")
        following.cancel()
        await following.value
        try Data(whole.joined().utf8).write(to: journal)
        (agent.state, agent.ended) = (.done, Date() - 60)
        await work.follow(agent, in: chat)
        said = shown(work.conversation.turns)
        check(said.last?.hasPrefix("## What I found") == true && work.conversation.transcript.openTurn == nil, "Agent done: its report is the last of it: \(said.last ?? "-")")
        let gone = AgentWork(ChatAgent(id: "effect-2", call: "effect-2", task: "x", state: .done), of: chat, places: places)
        await gone.follow(ChatAgent(id: "effect-2", call: "effect-2", task: "x", state: .done), in: chat)
        check(gone.record == .none && gone.conversation.turns.isEmpty, "Agent done: of one that left no record nothing is shown")
        var doing = AcpHistory.opencodeDoing("ses_d462d6f4bffe9hyTl6C05vBwLO", at: places.others.opencode)
        check({ if case .waits = doing { true } else { false } }(), "Agent at work: OpenCode's waits for the model once its words are whole: \(doing.map { "\($0)" } ?? "-")")
        _ = database(places.others.opencode, [#"INSERT INTO part VALUES ('prt_z', 'm', 'ses_d462d6f4bffe9hyTl6C05vBwLO', 9999999999999, 9999999999999, '{"type":"tool","tool":"bash","callID":"c9","state":{"status":"running","input":{"command":"npm test"},"metadata":{"output":"one"}}}')"#])
        doing = AcpHistory.opencodeDoing("ses_d462d6f4bffe9hyTl6C05vBwLO", at: places.others.opencode)
        check(doing == .runs(name: "bash", title: "npm test"), "Agent at work: and runs what its newest step says: \(doing.map { "\($0)" } ?? "-")")
    }

    private static func agentPageWords() {
        let now = Date(timeIntervalSince1970: 1_000)
        var agent = ChatAgent(id: "a", call: "a", task: "Look", state: .working, began: now - 28)
        check(AgentPageWords.line(agent, place: 1, of: 3, at: now) == "At work for 28 s · agent 1 of 3", "Agent's page: \(AgentPageWords.line(agent, place: 1, of: 3, at: now))")
        agent.asks = true
        check(AgentPageWords.line(agent, place: 1, of: 1, at: now) == "Waiting for you", "Agent's page: one that asks says so: \(AgentPageWords.line(agent, place: 1, of: 1, at: now))")
        (agent.asks, agent.state, agent.ended) = (false, .done, now + 44)
        check(AgentPageWords.line(agent, place: 2, of: 3, at: now + 900) == "Done in 1 min 12 s · agent 2 of 3", "Agent's page: \(AgentPageWords.line(agent, place: 2, of: 3, at: now + 900))")
        agent.state = .working
        let words = [AgentPageWords.missing(agent, harness: "vibe", record: .found, runs: true), AgentPageWords.missing(agent, harness: "codex", record: .found, runs: true), AgentPageWords.missing(agent, harness: "vibe", record: .found, runs: false),
                     AgentPageWords.missing(agent, harness: "vibe", record: .none, runs: false)]
        check(words == ["Mistral Vibe hands over what a command prints once it has ended.", nil, nil, "Mistral Vibe has written nothing down of this agent yet."], "Agent's page: what is missing is said in one sentence, and nothing where nothing is: \(words)")
    }
}
