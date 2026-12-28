import Foundation

/// Subagents that work on in the background once the call that started them is over. Qwen Code, OpenCode 2 and Hermes Agent say so in
/// that call's answer, and end the reply meanwhile: the chat's turn goes on until they are through (`AcpEngine.holds`). How each gets on
/// is asked of Qwen Code itself, and read from the records of the two others. Seen with Qwen Code 0.30.3, OpenCode 2.6.7 and Hermes
/// Agent 1.0.4.
struct BackCrew: Sendable {
    struct Agent: Equatable, Sendable {
        /// The call that started it.
        let call: String
        /// What its harness calls it: the task (Qwen Code), its session (OpenCode 2), or the delegation, which may be several agents (Hermes Agent).
        let id: String
        let task: String
        let began: Date
        var ended: Date?
        var state = ChatAgent.State.working
        /// What it does now, in the app's words.
        var step: String?
        /// The person stopped it alone, and it hasn't ended yet.
        var halts = false
    }
    /// What is heard of one by its harness's name for it.
    struct Word: Equatable, Sendable {
        let id: String
        var state: ChatAgent.State
        var step: Step?
    }
    struct Step: Equatable, Sendable {
        let name: String, title: String
    }

    private(set) var agents: [Agent] = []
    var working: [Agent] { agents.filter { $0.state == .working } }
    func agent(_ call: String) -> Agent? { agents.first { $0.call == call } }
    func call(of id: String) -> String? { agents.first { $0.id == id }?.call }
    var roll: ChatCrew {
        agents.reduce(into: ChatCrew()) { roll, agent in
            switch agent.state {
            case .working: roll.working += 1
            case .done: roll.done += 1
            case .failed: roll.failed += 1
            default: break
            }
        }
    }

    /// A turn begins: what ended before it is not of it.
    mutating func begin() { agents.removeAll { $0.state != .working } }
    mutating func began(_ call: String, as id: String, task: String, at now: Date = Date()) -> Agent? {
        guard agent(call) == nil else { return nil }
        let agent = Agent(call: call, id: id, task: task, began: now)
        agents.append(agent)
        return agent
    }
    /// Each returns the agent where something of it is new.
    mutating func does(_ call: String, _ step: String?) -> Agent? { change(call) { $0.step = step } }
    mutating func halt(_ call: String, _ on: Bool = true) -> Agent? { change(call) { $0.halts = on } }
    /// However one ends that the person stopped alone, that was why.
    mutating func ended(_ call: String, _ state: ChatAgent.State, at now: Date = Date()) -> Agent? {
        change(call) { ($0.state, $0.ended, $0.step) = ($0.halts ? .stopped : state, now, nil) }
    }
    /// Their program has gone, or says no more of them.
    mutating func leave(_ state: ChatAgent.State = .stopped, at now: Date = Date()) -> [Agent] { working.map(\.call).compactMap { ended($0, state, at: now) } }
    private mutating func change(_ call: String, _ change: (inout Agent) -> Void) -> Agent? {
        guard let place = agents.firstIndex(where: { $0.call == call && $0.state == .working }) else { return nil }
        let before = agents[place]
        change(&agents[place])
        return agents[place] == before ? nil : agents[place]
    }

    // MARK: What the harnesses say

    /// Said after a Stop. Hermes Agent runs its subagents in a program for all its chats, and takes no word from outside that ends them (1.0.4).
    /// Its main agent can: the tool that starts them stops one too.
    static let hermesStays = "The agents in the background work on: Hermes Agent runs them in its gateway, where Stop doesn’t reach them. Ask it to stop them, and it does."

    /// The harness's name for an agent that goes on, by the answer of the call that started it. Nil for any other answer.
    static func id(_ harness: String, _ update: AcpJSON, call: String, text: String?) -> String? {
        let said = update["rawOutput"]
        switch harness {
        case "qwen":
            guard update["_meta"]?["toolName"]?.string == "agent", said?["status"]?.string == "background" || said?["executionMode"]?.string == "background" else { return nil }
            // Its id is in the words for the model. The list of tasks has the call beside it, so it is found there too.
            return text.flatMap { $0.range(of: "task_id: ") .map { range in String(text![range.upperBound...].prefix { !$0.isWhitespace }) } } ?? call
        case "opencode":
            guard let session = said?["metadata"]?["sessionID"]?.string, said?["metadata"]?["status"]?.string == "running", OpenCodeStore.names(session) else { return nil }
            return session
        case "hermes":
            guard let text, text.hasPrefix("{"), let answer = try? JSONDecoder().decode(AcpJSON.self, from: Data(text.utf8)),
                  answer["status"]?.string == "dispatched", answer["mode"]?.string == "background" else { return nil }
            return answer["delegation_id"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        default: return nil
        }
    }

    /// Qwen Code's own list of what goes on in a session (`qwen/status/session/tasks`): its agents, by the calls that started them.
    static func tasks(_ list: AcpJSON) -> [(call: String, word: Word)] {
        (list["tasks"]?.array ?? []).compactMap { task in
            guard task["kind"]?.string == "agent", let id = task["id"]?.string, let call = task["toolUseId"]?.string, let state = task["status"]?.string.flatMap(state) else { return nil }
            let newest = task["recentActivities"]?.array?.last
            return (call, Word(id: id, state: state, step: newest?["name"]?.string.map { Step(name: $0, title: newest?["description"]?.string ?? "") }))
        }
    }
    static func state(_ word: String) -> ChatAgent.State? {
        switch word {
        case "running", "pending", "paused": .working
        case "completed", "succeeded": .done
        case "failed", "error": .failed
        case "cancelled", "canceled", "interrupted", "aborted": .stopped
        default: nil
        }
    }
}

extension AcpHistory {
    /// How the agents of an OpenCode 2 conversation came back to it: each has a row of its own there once it is through ("synthetic", with
    /// `childID` and `state`). `rests`: the conversation itself is over, by its newest row. Nil where it can't be told.
    static func opencodeBack(_ session: String, at url: URL) -> (words: [BackCrew.Word], rests: Bool)? {
        guard OpenCodeStore.names(session) else { return nil }
        return Usage.consult(url) { database -> (words: [BackCrew.Word], rests: Bool)? in
            guard Histories.columns(of: "session_message", in: database).isSuperset(of: ["session_id", "type", "seq", "data"]) else { return nil }
            let query = "SELECT type, CASE WHEN type = 'synthetic' THEN data ELSE '' END FROM session_message WHERE session_id = ?1 ORDER BY seq DESC LIMIT 400"
            guard let found = Histories.rows(database, query, [session], { row in Histories.text(row, 0).map { ($0, Histories.text(row, 1) ?? "") } }), !found.isEmpty else { return nil }
            let words = found.compactMap { type, data -> BackCrew.Word? in
                guard type == "synthetic", let said = object(data)?["metadata"] as? [String: Any], said["source"] as? String == "subagent", let child = said["childID"] as? String else { return nil }
                return BackCrew.Word(id: child, state: (said["state"] as? String).flatMap(BackCrew.state) ?? .done)
            }
            return (words, found[0].0 == "idle")
        }
    }
    /// Whether a Hermes Agent conversation has a delegation's results by now, and whether it is over by its newest row: a reply that calls nothing.
    static func hermesBack(_ delegation: String, in session: String, at url: URL) -> (there: Bool, rests: Bool)? {
        Usage.consult(url) { database -> (there: Bool, rests: Bool)? in
            guard Histories.columns(of: "messages", in: database).isSuperset(of: ["id", "session_id", "role", "content", "tool_calls"]) else { return nil }
            let query = """
                SELECT CAST(COALESCE((SELECT 1 FROM messages WHERE session_id = ?1 AND role = 'user' AND instr(content, ?2) > 0 LIMIT 1), 0) AS TEXT),
                CAST(COALESCE((SELECT role = 'assistant' AND COALESCE(tool_calls, '') IN ('', '[]', 'null') FROM messages WHERE session_id = ?1 ORDER BY id DESC LIMIT 1), 0) AS TEXT)
                """
            return Histories.rows(database, query, [session, delegation]) { row in
                guard let there = Histories.text(row, 0), let rests = Histories.text(row, 1) else { return nil }
                return (there == "1", rests == "1")
            }?.first
        }
    }
}
