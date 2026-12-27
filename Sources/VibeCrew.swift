import Foundation

/// Mistral Vibe's subagents. Over ACP it says of one only that it began, in a call of its own that is over at once
/// ("agents.spawn"), and puts what one asks as if the main conversation asked it. No step comes, no end and no failure,
/// and `session/cancel` leaves all of them at work. But each has a session in Vibe's own store beside the main one, whose
/// journal says what it does as it does it: the store the app reads conversations from (`AcpHistory.vibe`,
/// mistral.vibe.unified-session-store/v1). That is an extra. Where it isn't there or has another form, the chat knows that
/// the agent began and nothing more. Seen with Mistral Vibe 3.2.4.
struct VibeCrew: Sendable {
    enum State: Equatable, Sendable {
        /// It has begun, and nothing says how it gets on.
        case begun
        case working
        case done
        case failed(String?)
        case stopped

        var ended: Bool { self != .begun && self != .working }
    }
    struct Step: Equatable, Sendable {
        var name: String
        var input: AcpJSON
    }
    struct Agent: Equatable, Sendable {
        /// Its session.
        let id: String
        /// The call that started it.
        let call: String
        let task: String
        let began: Date
        /// Since when it works, where it was heard of before it was known: it asked as it began.
        var since: Date?
        var state = State.begun
        /// It waits for the person's answer.
        var asks = false
        /// The newest call of its own.
        var step: Step?
        /// The last it said: its report, once it is done.
        var says: String?
        var ended: Date?
        /// The journal as it was last read: its files, and how long they were.
        fileprivate var read = ""
        /// Nothing more is expected of it.
        fileprivate(set) var forgone = false
    }

    /// Where Vibe keeps its sessions.
    var root: URL = VibeStore.root.appendingPathComponent("unified", isDirectory: true)
    private(set) var agents: [Agent] = []

    /// Those that no word of an end has come of. A Stop has to end them.
    var left: [Agent] { agents.filter { !$0.state.ended } }
    /// Those that are known to work.
    var working: [Agent] { agents.filter { $0.state == .working } }
    var roll: ChatCrew {
        agents.reduce(into: ChatCrew()) { roll, agent in
            switch agent.state {
            case .working: roll.working += 1
            case .done: roll.done += 1
            case .failed: roll.failed += 1
            case .begun, .stopped: break
            }
        }
    }
    /// Whether one began so short a time ago that its journal may not be there yet.
    func fresh(at now: Date = Date()) -> Bool { agents.contains { $0.state == .begun && now.timeIntervalSince($0.began) < Self.patience } }
    static let patience: TimeInterval = 5

    /// A turn begins: what ended before it is not of it.
    mutating func begin() { agents.removeAll { $0.state.ended } }
    mutating func began(_ session: String, call: String, task: String, since: Date? = nil, at now: Date = Date()) {
        guard ChatHistory.plain(session), !agents.contains(where: { $0.id == session }) else { return }
        agents.append(Agent(id: session, call: call, task: task, began: now, since: since))
    }
    /// Their program has gone, and they with it.
    mutating func leave(at now: Date = Date()) {
        for place in agents.indices where !agents[place].state.ended { (agents[place].state, agents[place].ended, agents[place].asks) = (.stopped, now, false) }
    }
    /// The tool that starts one.
    static let starting = "agents.spawn"

    /// Reads the journals of those that have not ended, where they grew. Returns the agents of which something is new.
    mutating func look(at now: Date = Date()) -> [Agent] {
        var news: [Agent] = []
        for place in agents.indices where !agents[place].state.ended {
            let files = journal(agents[place].id), stamp = files.map { $0.file.lastPathComponent + " \($0.size)" }.joined(separator: " ")
            guard !files.isEmpty, stamp != agents[place].read else { continue }
            let before = agents[place]
            agents[place].read = stamp
            agents[place].take(Self.read(Data(files.compactMap { Self.tail($0.file) }.joined(separator: Data("\n".utf8)))), at: now)
            var same = agents[place]
            same.read = before.read
            if same != before { news.append(agents[place]) }
        }
        return news
    }
    /// Those of which no journal came in time. It is known that they began, and no more. Each is returned once.
    mutating func forgo(at now: Date = Date()) -> [Agent] {
        var gone: [Agent] = []
        for place in agents.indices where agents[place].state == .begun && !agents[place].forgone && now.timeIntervalSince(agents[place].began) >= Self.patience {
            agents[place].forgone = true
            gone.append(agents[place])
        }
        return gone
    }
    /// The agent that a request is about. Vibe names in it only the step ("effect-…"), which is in that agent's journal.
    func owner(of step: String) -> Agent? {
        guard step.hasPrefix("effect-") else { return nil }
        let id = Data(step.dropFirst("effect-".count).utf8)
        return left.first { agent in journal(agent.id).contains { Self.tail($0.file)?.range(of: id) != nil } }
    }
    /// The newest parts of a session's journal, the older one first. Vibe begins a new one with each picture it takes of the
    /// session, also after its last word: that one stays empty. And the first records of one don't say how the session is.
    private func journal(_ session: String) -> [(file: URL, size: Int)] {
        AcpHistory.vibeJournal(root.appendingPathComponent("\(session)/journal", isDirectory: true)).suffix(3)
            .compactMap { file in Self.size(file).flatMap { $0 > 0 ? (file, $0) : nil } }.suffix(2)
    }

    // MARK: The journal

    /// What a journal said last.
    struct Said: Equatable {
        var state: State?
        var asks = false
        var step: Step?
        var says: String?
        var ended: Date?
    }
    /// How much of a journal's end is read: its records say all that is new, and a long output is one record.
    static let most = 512 << 10

    private static func size(_ file: URL) -> Int? { (try? fm.attributesOfItem(atPath: file.path))?[.size] as? Int }
    private static func tail(_ file: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > UInt64(most) ? size - UInt64(most) : 0)
        return try? handle.readToEnd()
    }
    /// The records of a journal's end, one a line: the first and the last may be cut off, and are no records then.
    static func read(_ data: Data) -> Said {
        var said = Said()
        let mark = Data("projection_delta".utf8)
        for line in data.split(separator: UInt8(ascii: "\n")) where line.range(of: mark) != nil {
            guard let record = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], record["type"] as? String == "projection_delta",
                  let steps = (record["payload"] as? [String: Any])?["delta"] as? [[String: Any]] else { continue }
            for step in steps {
                if let state = step["state"] as? [String: Any], step["op"] as? String == "set_envelope", (state["format"] as? String)?.hasPrefix("harness.public-session-state/v1") == true { said.take(state) }
                guard let entry = step["entry"] as? [String: Any], ["append_entry", "replace_entry"].contains(step["op"] as? String) else { continue }
                switch entry["type"] as? String {
                case "effect":
                    guard let detail = entry["detail"] as? [String: Any], let name = detail["toolName"] as? String, (entry["state"] as? [String: Any])?["status"] as? String == "running" else { continue }
                    said.step = Step(name: name, input: detail["input"].flatMap { try? JSONSerialization.data(withJSONObject: $0) }.flatMap { try? JSONDecoder().decode(AcpJSON.self, from: $0) } ?? .null)
                case "message" where entry["role"] as? String == "assistant":
                    let text = (entry["content"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
                    if !text.isEmpty { said.says = text }
                default: break
                }
            }
        }
        return said
    }
}

private extension VibeCrew.Said {
    /// The session's own state, as Vibe writes it with each change.
    mutating func take(_ envelope: [String: Any]) {
        let status = (envelope["session"] as? [String: Any])?["status"] as? [String: Any], turn = envelope["latestTurn"] as? [String: Any]
        func words(_ error: Any?) -> String? { error as? String ?? (error as? [String: Any])?["message"] as? String }
        asks = false
        switch status?["type"] as? String {
        case "running": state = .working
        case "blocked": (state, asks) = (.working, true)
        case "failed": state = .failed(words(status?["message"]) ?? words(turn?["error"]))
        case "idle", "archived":
            switch turn?["status"] as? String {
            case "completed": state = .done
            case "failed": state = .failed(words(turn?["error"]))
            case "interrupted": state = .stopped
            // Before its first turn it is idle too.
            default: return
            }
        default: return
        }
        ended = (turn?["completedAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1_000) }
    }
}
private extension VibeCrew.Agent {
    mutating func take(_ said: VibeCrew.Said, at now: Date) {
        if let state = said.state { self.state = state }
        asks = said.asks
        step = said.step ?? step
        says = said.says ?? says
        if state.ended { ended = said.ended ?? now }
    }
}
