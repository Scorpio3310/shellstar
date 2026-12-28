import Foundation

extension AcpHistory {
    /// Mistral Vibe's conversation: its folder in `unified` (`VibeStore.root`), a store of JSON files that its
    /// `CURRENT` file names the newest snapshot of (mistral.vibe.unified-session-store/v1, Mistral Vibe 3.2). The
    /// snapshot's manifest lists the chunks of its projection, files named by their SHA-256 that hold the entries the
    /// app shows: messages, and "effect" entries for the tools it ran, each with when it was made and last changed
    /// (`createdAt`, `updatedAt`, in milliseconds). What came after the snapshot is in its journal, as what each step did to
    /// those entries: all of a conversation whose program ended right after an answer, as when its chat was closed.
    static func vibe(_ session: String, in root: URL) -> [ChatEvent]? {
        guard UUID(uuidString: session) != nil, let entries = Self.entries(root.appendingPathComponent("unified/\(session)", isDirectory: true), of: session) else { return nil }
        return said(entries, in: root, by: Builder("vibe"))
    }
    /// What one of its subagents was told, said and did. `lives`: it is at work.
    static func vibe(agent: String, in root: URL, lives: Bool) -> [ChatEvent]? {
        guard agent.hasPrefix("child-"), VibeCrew.named(agent), let entries = Self.entries(root.appendingPathComponent("unified/\(agent)", isDirectory: true), of: agent) else { return nil }
        return said(entries, in: root, by: Builder("vibe", agent: true, lives: lives))
    }
    /// The subagent that a call of the conversation's started. The running chat has another id of the call than the records do.
    static func vibeAgent(of call: String, _ session: String, in root: URL) -> String? {
        guard UUID(uuidString: session) != nil, let entries = Self.entries(root.appendingPathComponent("unified/\(session)", isDirectory: true), of: session) else { return nil }
        return entries.last { $0["type"] as? String == "effect" && ($0["toolCallId"] as? String == call || $0["id"] as? String == call) }.flatMap { ($0["detail"] as? [String: Any])?["childSessionId"] as? String }
    }
    private static func said(_ entries: [[String: Any]], in root: URL, by builder: Builder) -> [ChatEvent] {
        var built = builder
        for entry in entries {
            defer {
                built.at(epoch: entry["createdAt"] as? Double)
                built.at(epoch: entry["updatedAt"] as? Double)
            }
            switch entry["type"] as? String {
            case "message":
                let content = entry["content"]
                switch entry["role"] as? String {
                case "user":
                    built.prompt(texts(content) ?? "")
                case "assistant":
                    built.thinking(texts(content, type: "thinking", key: "thinking") ?? texts(content, type: "reasoning"))
                    built.text(texts(content))
                    if let outcome = entry["outcome"] as? [String: Any], outcome["type"] as? String == "discarded" { built.stopped() }
                default:
                    break
                }
            case "reasoning":
                // A thought has an entry of its own, before the words it led to.
                built.thinking(entry["text"] as? String)
            case "effect":
                guard let detail = entry["detail"] as? [String: Any], let id = entry["toolCallId"] as? String ?? entry["id"] as? String else { continue }
                if detail["kind"] as? String == "subagent" { agent(id, detail, entry, in: root, onto: &built); continue }
                guard detail["kind"] as? String == "tool", entry["toolCallId"] is String else { continue }
                let name = detail["toolName"] as? String ?? entry["title"] as? String ?? "tool"
                built.call(id, name: name, input: detail["input"])
                let state = entry["state"] as? [String: Any], status = state?["status"] as? String
                guard let status, status != "pending", status != "running" else { continue }
                // One that the person stopped with its turn: it has no result, and ends as the turn does.
                if status == "cancelled" { built.stopped(); continue }
                let output = state?["output"] as? [String: Any], structured = output?["structured_content"] as? [String: Any]
                let said = [structured?["stdout"] as? String, structured?["stderr"] as? String].compactMap { $0 }.filter { !$0.isEmpty }
                let text = said.isEmpty ? texts(output?["content"]) : said.joined(separator: "\n")
                built.result(id, output: text, failed: status == "failed" || output?["type"] as? String == "error",
                             new: (structured?["file_existed"] as? Bool).map { !$0 })
            default:
                break
            }
        }
        return built.end()
    }

    /// The last words of a session, a subagent's report.
    static func vibeReport(_ folder: URL, of session: String) -> String? {
        entries(folder, of: session)?.last { $0["type"] as? String == "message" && $0["role"] as? String == "assistant" }.flatMap { texts($0["content"]) }
    }

    /// The entries of a session in its folder.
    private static func entries(_ folder: URL, of session: String) -> [[String: Any]]? {
        guard let current = Histories.object(at: folder.appendingPathComponent("CURRENT")),
              (current["session_id"] as? String).map({ $0 == session }) ?? true,
              let generation = current["generation"] as? String, ChatHistory.plain(generation),
              let manifest = Histories.object(at: folder.appendingPathComponent("generations/\(generation)/manifest.json")),
              let chunks = (manifest["projection_state"] as? [String: Any])?["chunks"] as? [String] else { return nil }
        var entries: [[String: Any]] = []
        for chunk in chunks {
            guard chunk.count == 64, chunk.unicodeScalars.allSatisfy({ ("0" ... "9").contains($0) || ("a" ... "f").contains($0) }),
                  let list = list(at: folder.appendingPathComponent("chunks/\(chunk).json")) else { return nil }
            entries += list
        }
        journal(folder.appendingPathComponent("journal", isDirectory: true), after: current["snapshot_sequence"] as? Int ?? .max, onto: &entries)
        return entries
    }

    /// A subagent of the conversation's: what it was to do, and how it ended and with what words, which its own journal says.
    /// Vibe's call was over as soon as it began.
    private static func agent(_ id: String, _ detail: [String: Any], _ entry: [String: Any], in root: URL, onto built: inout Builder) {
        var input = detail["input"]
        if var members = input as? [String: Any], members["name"] == nil, let name = (detail["agentName"] as? String).flatMap({ VibeCrew.name("Starting " + $0) }) {
            members["name"] = name
            input = members
        }
        built.call(id, name: detail["toolName"] as? String ?? "agents.spawn", input: input)
        let status = (entry["state"] as? [String: Any])?["status"] as? String
        guard status == "completed", let child = detail["childSessionId"] as? String else { return built.result(id, output: nil, failed: status == "failed") }
        let past = VibeCrew.past(child, in: root.appendingPathComponent("unified", isDirectory: true))
        var words = past.says, failed = false
        if case .failed(let why)? = past.state { (words, failed) = (why, true) }
        built.result(id, output: words, failed: failed)
        // One that Vibe left at work is over with its program, and one of which nothing is written down is not known to be.
        if let status = past.left { built.became(id, status) }
    }

    /// The files of a conversation's journal, oldest first: each is named after the number of its first record.
    static func vibeJournal(_ folder: URL) -> [URL] {
        ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter(vibeJournal).sorted().map(folder.appendingPathComponent)
    }
    static func vibeJournal(_ name: String) -> Bool { name.hasSuffix(".jsonl") && name.dropLast(6).allSatisfy(\.isNumber) }
    /// Does to the entries what the records after `last` say was done to them (`ProjectionOp` in Vibe's `_storage.py`). An
    /// entry is there once, by its id, should the snapshot hold it already. A line that was cut off as Vibe ended says nothing.
    private static func journal(_ folder: URL, after last: Int, onto entries: inout [[String: Any]]) {
        for file in vibeJournal(folder) {
            for line in ChatHistory.lines(of: file)?.lines ?? [] {
                guard let record = object(String(line)), let number = record["sequence"] as? Int, number > last, record["type"] as? String == "projection_delta",
                      let steps = (record["payload"] as? [String: Any])?["delta"] as? [[String: Any]] else { continue }
                for step in steps {
                    let entry = step["entry"] as? [String: Any]
                    let place = (step["id"] as? String ?? entry?["id"] as? String).flatMap { id in entries.lastIndex { $0["id"] as? String == id } }
                    switch step["op"] as? String {
                    case "append_entry", "replace_entry": if let entry, let place { entries[place] = entry } else if let entry { entries.append(entry) }
                    case "remove_entry": if let place { entries.remove(at: place) }
                    case "set_history_entries": if let all = step["entries"] as? [[String: Any]] { entries = all }
                    default: break
                    }
                }
            }
        }
    }
}
