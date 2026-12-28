import Foundation

/// Copilot CLI's subagents. Over ACP it says all that they think, say and run, in the chat's own session, each piece marked with the
/// agent's id (`_meta`, "github.com/copilot", `agentId`). It doesn't say there which call started an agent, nor how one that works in
/// the background ended: of several started at once the last may speak first. Both are in the conversation's `events.jsonl`
/// (`CopilotStore`), which Copilot writes as it goes: "subagent.started", "subagent.completed", "subagent.failed". Seen with Copilot
/// CLI 1.0.129.
struct CopilotCrew: Sendable {
    struct Agent: Equatable, Sendable {
        /// The call that started it, and that of the agent that made the call, where it wasn't the main conversation.
        let call: String
        let by: String?
        let task: String
        let began: Date
        /// Copilot's own id of it, once it is known.
        var id: String?
        var state = ChatAgent.State.working
        /// What it does now, in the app's words, and since when it waits for the model.
        var step: String?
        var waits: Date?
        /// Its calls that run.
        var open: Set<String> = []
        /// The last it said: its report, once it is done.
        var says: String?
        var ended: Date?
    }
    /// What the record says of an agent.
    struct Word: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case started, done, stopped, failed(String?) }
        let agent: String, call: String
        let kind: Kind
        var at: Date?
    }

    private(set) var agents: [Agent] = []
    /// What came of an agent before it was known whose it is.
    private(set) var unplaced: [String: [AcpJSON]] = [:]
    /// More than this is not kept for an agent that nobody knows.
    private static let most = 2_000

    var working: [Agent] { agents.filter { $0.state == .working } }
    func agent(_ call: String) -> Agent? { agents.first { $0.call == call } }
    /// The call that started the agent.
    func call(of id: String) -> String? { agents.first { $0.id == id }?.call }
    /// The call of the main conversation that an agent's work belongs to.
    func root(of call: String) -> String {
        var call = call
        for _ in agents { if let above = agent(call)?.by { call = above } else { break } }
        return call
    }

    /// The agent an update is about. Nil where it is the main conversation's.
    static func id(of update: AcpJSON) -> String? { update["_meta"]?["github.com/copilot"]?["agentId"]?.string.flatMap { $0.isEmpty ? nil : $0 } }
    /// The agent that a call's answer names as started in the background: the call is over with that, and the agent isn't.
    static func background(_ output: String?) -> String? {
        guard let output, let found = output.prefix(400).firstMatch(of: /Agent started in background with agent_id: ([A-Za-z0-9\-_]+)/) else { return nil }
        return String(found.1)
    }

    mutating func begin() { agents.removeAll { $0.state != .working }; unplaced = [:] }
    mutating func began(_ call: String, by: String?, task: String, at now: Date = Date()) {
        guard agent(call) == nil else { return }
        agents.append(Agent(call: call, by: by, task: task, began: now, waits: now))
    }
    /// It is known whose words an agent's are. Returns what came of it before.
    mutating func know(_ id: String, _ call: String) -> [AcpJSON] {
        guard let place = agents.firstIndex(where: { $0.call == call }), agents[place].id == nil else { return [] }
        agents[place].id = id
        return unplaced.removeValue(forKey: id) ?? []
    }
    /// Whether a call is one of an agent's of whom it isn't known yet who started it.
    func keeps(_ call: String) -> Bool { unplaced.values.contains { $0.contains { $0["toolCallId"]?.string == call } } }
    mutating func keep(_ update: AcpJSON, of id: String) { if unplaced[id, default: []].count < Self.most { unplaced[id, default: []].append(update) } }
    /// The one agent that an unknown id can be, where the record says nothing: the only call that has no agent yet.
    var only: String? {
        let free = agents.filter { $0.id == nil && $0.state == .working }
        return free.count == 1 ? free[0].call : nil
    }

    /// An agent thinks or writes.
    mutating func speaks(_ call: String, thought: Bool) { change(call) { ($0.step, $0.waits) = (thought ? "Thinking" : "Writing", nil) } }
    mutating func said(_ call: String, _ words: String) { change(call) { $0.says = words } }
    mutating func runs(_ call: String, _ step: String, _ words: String) { change(call) { $0.open.insert(step); ($0.step, $0.waits) = (words, nil) } }
    /// A step of an agent's is over. With the last of those that ran it asks the model again.
    mutating func ran(_ call: String, _ step: String, at now: Date = Date()) {
        change(call) { agent in
            guard agent.open.remove(step) != nil, agent.open.isEmpty else { return }
            (agent.step, agent.waits) = (nil, now)
        }
    }
    /// An agent is through. False where that was known.
    mutating func ended(_ call: String, _ state: ChatAgent.State, says: String? = nil, at now: Date = Date()) -> Bool {
        guard agent(call)?.state == .working else { return false }
        change(call) { ($0.state, $0.step, $0.waits, $0.open, $0.ended, $0.says) = (state, nil, nil, [], now, says ?? $0.says) }
        return true
    }
    private mutating func change(_ call: String, _ change: (inout Agent) -> Void) {
        guard let place = agents.firstIndex(where: { $0.call == call }), agents[place].state == .working else { return }
        change(&agents[place])
    }

    // MARK: The record

    static func record(_ session: String, in root: URL) -> String? { UUID(uuidString: session) == nil ? nil : root.appendingPathComponent(session + "/events.jsonl").path }

    /// The main conversation's own messages that some lines of the record have, each written down once it is whole. Over the wire
    /// Copilot doesn't say that one is, and with agents at work the turn goes on long after it.
    static func whole(_ lines: [Data]) -> [String] {
        let mark = Data(#""type":"assistant.message""#.utf8)
        return lines.compactMap { line in
            guard line.range(of: mark) != nil, let record = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], record["type"] as? String == "assistant.message", record["agentId"] == nil,
                  let text = (record["data"] as? [String: Any])?["content"] as? String else { return nil }
            let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return words.isEmpty ? nil : words
        }
    }
    /// What some lines of the record say of agents.
    static func words(_ lines: [Data]) -> [Word] {
        let mark = Data(#""type":"subagent."#.utf8)
        return lines.compactMap { line in
            guard line.range(of: mark) != nil, let record = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let type = record["type"] as? String,
                  let agent = record["agentId"] as? String, let data = record["data"] as? [String: Any], let call = data["toolCallId"] as? String else { return nil }
            let kind: Word.Kind
            switch type {
            case "subagent.started": kind = .started
            case "subagent.completed": kind = data["cancelled"] as? Bool == true ? .stopped : .done
            case "subagent.failed": kind = .failed(data["error"] as? String ?? (data["error"] as? [String: Any])?["message"] as? String ?? data["message"] as? String)
            default: return nil
            }
            return Word(agent: agent, call: call, kind: kind, at: (record["timestamp"] as? String).flatMap(Histories.moment))
        }
    }

    /// How an agent of an earlier turn was left, and its last words.
    struct Past: Equatable, Sendable {
        var kind = Word.Kind.started
        var says: String?
    }
    /// The agents of a conversation, by the calls that started them.
    static func past(_ lines: [Data]) -> [String: Past] {
        var found: [String: Past] = [:], calls: [String: String] = [:]
        for word in words(lines) {
            calls[word.agent] = word.call
            found[word.call, default: Past()].kind = word.kind
        }
        let mark = Data(#""agentId":"#.utf8)
        for line in lines where !calls.isEmpty && line.range(of: mark) != nil {
            guard let record = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], record["type"] as? String == "assistant.message",
                  let call = (record["agentId"] as? String).flatMap({ calls[$0] }), let words = (record["data"] as? [String: Any])?["content"] as? String, words.contains(where: { !$0.isWhitespace }) else { continue }
            found[call]?.says = words
        }
        return found
    }
    static func past(_ session: String, in root: URL) -> [String: Past] {
        guard let path = record(session, in: root) else { return [:] }
        var tail = RecordTail(path)
        return past(tail.more(limit: 64 << 20))
    }
}

/// A file that another program writes line by line, read as it grows: each time the whole lines that have come since. Only a plain file
/// is read: no link is followed, and a pipe or a device in its place keeps nobody waiting. It waits for the disk.
struct RecordTail: Sendable, Equatable {
    let path: String
    /// Where the next line begins, and which file that was: one that was written anew is read from its start.
    private(set) var place: Int = 0
    private var file: UInt64 = 0
    /// Only the end of the file counts at first, this long.
    private var back: Int?

    init(_ path: String, back: Int? = nil) { (self.path, self.back) = (path, back) }

    mutating func more(limit: Int = 8 << 20) -> [Data] {
        let handle = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard handle >= 0 else { return [] }
        defer { close(handle) }
        var info = stat()
        guard fstat(handle, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return [] }
        let size = Int(info.st_size)
        if file != 0, UInt64(info.st_ino) != file || size < place { place = 0 }
        file = UInt64(info.st_ino)
        var cut = false
        if let back { (place, cut, self.back) = (max(0, size - back), size > back, nil) }
        if size - place > limit { (place, cut) = (size - limit, true) }
        guard size > place else { return [] }
        var data = Data(count: size - place), count = 0
        let start = place
        data.withUnsafeMutableBytes { bytes in
            while count < bytes.count {
                let more = pread(handle, bytes.baseAddress! + count, bytes.count - count, off_t(start + count))
                if more > 0 { count += more } else if more == 0 || errno != EINTR { break }
            }
        }
        data = data.prefix(count)
        // A line still being written is read once it is whole.
        guard let last = data.lastIndex(of: UInt8(ascii: "\n")) else { return [] }
        place += last + 1
        let lines = data[...last].split(separator: UInt8(ascii: "\n")).map { Data($0) }
        return cut ? Array(lines.dropFirst()) : lines
    }
}
