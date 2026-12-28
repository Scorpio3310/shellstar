import Foundation

/// What an agent of a chat was told, thought, said and did, from its harness's own records. Every harness that has agents writes each
/// one's steps down as it works, and keeps them: Claude Code and Codex in a file of the agent's own, Mistral Vibe in a session of its
/// store, OpenCode in one of its database, Copilot CLI among the conversation's events. The agent is found by the call that started
/// it, which is all that a chat knows of one after a quit. The records are only read, by the readers that the chats' history has.
/// Seen with Claude Code 2.1.353, Codex 0.179.0, Mistral Vibe 3.2.4 and 3.2.9, OpenCode 1.19.6 and Copilot CLI 1.0.129.
enum AgentRecords {
    /// An agent, as a chat has it.
    struct Key: Hashable, Sendable {
        var harness: String
        /// The conversation, and the folder it runs in.
        var session: String
        var folder: String
        /// The call that started it, by the harness's id.
        var call: String
        /// The harness's own id of the agent, where the chat knows it.
        var agent: String?

        /// The harness's id of a call that a chat has under a name of its own, as one read from the records.
        static func call(_ id: String, _ harness: String) -> String {
            let mark = "history-\(harness)-tool-"
            return id.hasPrefix(mark) ? String(id.dropFirst(mark.count)) : id
        }
    }
    struct Places: Sendable {
        var claude = Sessions.root
        var codex = CodexStore.root
        var others = AcpHistory.Places()
    }
    /// Where the record of one agent is.
    enum Source: Hashable, Sendable {
        case claude(URL)
        case codex(URL)
        case vibe(String, URL)
        case opencode(String, URL)
        case copilot(agent: String, session: String, URL)
    }

    /// The harnesses whose agents can be read.
    static let harnesses: Set<String> = ["claude", "codex", "vibe", "opencode", "copilot"]

    /// Nil where the harness keeps none, or has not written it yet. It waits for the disk.
    static func find(_ key: Key, in places: Places = Places()) -> Source? {
        guard KeptChat.named(key.session), !key.call.isEmpty else { return nil }
        switch key.harness {
        case "claude": return claude(key, in: places.claude).map(Source.claude)
        case "codex":
            guard let agent = key.agent ?? codexAgent(of: key.call, key.session, in: places.codex) else { return nil }
            return CodexStore.rollout(of: agent, in: places.codex).map(Source.codex)
        case "vibe":
            guard let agent = key.agent ?? AcpHistory.vibeAgent(of: key.call, key.session, in: places.others.vibe), VibeCrew.named(agent) else { return nil }
            return .vibe(agent, places.others.vibe)
        case "opencode":
            for place in [places.others.opencode] + Fence.chats("opencode", root: places.others.fence) {
                if let agent = AcpHistory.opencodeAgent(of: key.call, key.session, at: place) { return .opencode(agent, place) }
            }
            return nil
        case "copilot":
            guard let path = CopilotCrew.record(key.session, in: places.others.copilot) else { return nil }
            var tail = RecordTail(path)
            guard let agent = key.agent ?? CopilotCrew.words(tail.more(limit: 64 << 20)).last(where: { $0.call == key.call })?.agent else { return nil }
            return .copilot(agent: agent, session: key.session, places.others.copilot)
        default: return nil
        }
    }

    /// Claude Code's file of an agent, `<conversation>/subagents/agent-<id>.jsonl`. The one beside it says which call started it.
    private static func claude(_ key: Key, in root: URL) -> URL? {
        guard UUID(uuidString: key.session) != nil, key.folder.hasPrefix("/"), let main = LiveSession.transcript(LiveSession.Entry(id: key.session, folder: key.folder), in: root) else { return nil }
        let folder = main.deletingPathExtension().appendingPathComponent("subagents", isDirectory: true)
        func file(_ agent: String) -> URL? {
            guard VibeCrew.named(agent) else { return nil }
            let url = folder.appendingPathComponent("agent-\(agent).jsonl")
            return fm.fileExists(atPath: url.path) ? url : nil
        }
        if let agent = key.agent, let found = file(agent) { return found }
        let ending = ".meta.json", names = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("agent-") && $0.hasSuffix(ending) }
        return names.lazy.compactMap { name -> URL? in
            guard let data = VibeCrew.plain(folder.path + "/" + name, limit: 1 << 20), let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], said["toolUseId"] as? String == key.call else { return nil }
            return file(String(name.dropFirst("agent-".count).dropLast(ending.count)))
        }.first
    }
    /// The thread that a call of a Codex conversation started, from what went back to the model of the call.
    private static func codexAgent(of call: String, _ session: String, in root: URL) -> String? {
        guard let url = CodexStore.rollout(of: session, in: root), let read = CodexHistory.lines(of: url, in: root) else { return nil }
        for line in read.lines where line.contains("agent_id") && line.contains(call) {
            guard let record = AcpHistory.object(line)?["payload"] as? [String: Any], record["type"] as? String == "function_call_output", record["call_id"] as? String == call,
                  let output = (record["output"] as? String).flatMap({ AcpHistory.object($0) }), let agent = output["agent_id"] as? String, UUID(uuidString: agent) != nil else { continue }
            return agent
        }
        return nil
    }

    /// What changes as the record grows. Nil where it is gone. It waits for the disk.
    static func stamp(_ source: Source) -> String? {
        switch source {
        case .claude(let url), .codex(let url): return size(url.path)
        case .copilot(_, let session, let root): return CopilotCrew.record(session, in: root).flatMap(size)
        case .vibe(let agent, let root): return VibeCrew.newest(agent, in: root.appendingPathComponent("unified", isDirectory: true)).map { "\($0.name) \($0.size)" }
        case .opencode(let agent, let url): return AcpHistory.opencodeStamp(agent, at: url)
        }
    }
    private static func size(_ path: String) -> String? {
        var info = Darwin.stat()
        return stat(path, &info) == 0 ? "\(info.st_ino) \(info.st_size)" : nil
    }

    /// The agent's conversation as its record has it by now. `lives`: it is at work, and what is open goes on. It waits for the disk.
    static func read(_ source: Source, folder: String, lives: Bool) -> ChatTranscript? {
        let harness: String, events: [ChatEvent]?
        switch source {
        case .claude(let url): (harness, events) = ("claude", ChatHistory.lines(of: url).map { ClaudeHistory.events($0.lines, folder: folder, cut: $0.cut, agent: true) })
        case .codex(let url): (harness, events) = ("codex", ChatHistory.lines(of: url).map { CodexHistory.events($0.lines, cut: $0.cut) })
        case .vibe(let agent, let root): (harness, events) = ("vibe", AcpHistory.vibe(agent: agent, in: root, lives: lives))
        case .opencode(let agent, let url): (harness, events) = ("opencode", AcpHistory.opencode(agent, at: url, agent: true, lives: lives))
        case .copilot(let agent, let session, let root): (harness, events) = ("copilot", AcpHistory.copilot(session, in: root, agent: agent, lives: lives))
        }
        guard let events, !events.isEmpty else { return nil }
        var made = ChatTranscript(session: ChatSession(harness: harness, folder: folder, model: "", permission: .ask))
        for event in events { made.apply(event) }
        return made
    }
}
