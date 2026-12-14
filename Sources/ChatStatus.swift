import Foundation
import Synchronization

/// What Claude Code's own records say about the newest reply of a chat that runs right now.
struct ChatFacts: Equatable, Sendable {
    /// The model that gave the newest reply. Empty until there is one.
    var model = ""
    /// The reasoning effort of that reply, in Claude Code's word for it. Empty when it does not say.
    var effort = ""
    /// What the conversation took of the context window with that reply.
    var tokens = 0
}

/// Finds the Claude Code session that runs in a chat and reads what its newest reply says.
/// Claude Code lists every running session in a file named after its process, and keeps the
/// conversation in a transcript. Both are its own: they are only read, nothing leaves the Mac,
/// and of a conversation only the newest reply's model, effort and token counts are looked at.
/// The layout is internal to Claude Code, so an answer that is missing or unknown shows nothing.
enum LiveSession {
    /// A running session: the name of its transcript, and the folder it was started in.
    struct Entry: Equatable, Sendable {
        let id: String
        let folder: String
    }

    private static let cache = Mutex<[String: (time: Date, size: Int, facts: ChatFacts)]>([:])

    /// Where Claude Code lists its running sessions, beside its transcripts.
    static var registry: URL {
        Sessions.root.deletingLastPathComponent().appendingPathComponent("sessions", isDirectory: true)
    }

    /// The session that one of these processes runs: the oldest of them, should there be several.
    /// A file that an earlier process with the same number left behind names a session that began
    /// before this process did, and is passed over.
    static func entry(for processes: [ProcessEntry], in registry: URL = LiveSession.registry) -> Entry? {
        for process in processes.sorted(by: { $0.started < $1.started }) {
            let file = registry.appendingPathComponent("\(process.pid).json")
            guard let values = try? fm.attributesOfItem(atPath: file.path), let size = values[.size] as? Int,
                  size > 0, size <= 1 << 20, let data = try? Data(contentsOf: file),
                  let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (record["pid"] as? NSNumber)?.int32Value == process.pid,
                  let id = record["sessionId"] as? String, UUID(uuidString: id) != nil,
                  let folder = record["cwd"] as? String, folder.hasPrefix("/") else { continue }
            // Milliseconds since 1970, against the kernel's microseconds. Two seconds allow for rounding.
            if let began = (record["startedAt"] as? NSNumber)?.doubleValue, process.started > 0,
               began / 1000 < Double(process.started) / 1_000_000 - 2 { continue }
            return Entry(id: id, folder: folder)
        }
        return nil
    }

    static func transcript(_ entry: Entry, in root: URL = Sessions.root) -> URL? {
        Sessions.folders(for: entry.folder, in: root).map { $0.appendingPathComponent(entry.id + ".jsonl") }
            .first { fm.fileExists(atPath: $0.path) }
    }

    /// The newest reply in a transcript. Nil until the conversation has one.
    /// A transcript that has not changed since the last look is not read again.
    static func facts(in url: URL) -> ChatFacts? {
        guard let values = try? fm.attributesOfItem(atPath: url.path), let time = values[.modificationDate] as? Date,
              let size = values[.size] as? Int, size > 0 else { return nil }
        if let known = cache.withLock({ $0[url.path] }), known.time == time, known.size == size { return known.facts }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { return nil }
        // The newest reply is at the end. Replies of helpers and notes that Claude Code wrote itself do not count.
        let recent = max(data.startIndex, data.endIndex - (4 << 20)) ..< data.endIndex
        guard let reply = Sessions.record("assistant", in: data, range: recent, newest: true, where: {
            guard $0["isSidechain"] as? Bool != true,
                  let model = ($0["message"] as? [String: Any])?["model"] as? String else { return false }
            return !model.hasPrefix("<")
        }) else { return nil }
        let message = reply["message"] as? [String: Any]
        var facts = ChatFacts(model: word(message?["model"], limit: 120), effort: word(reply["effort"] ?? reply["perTurnEffort"], limit: 16))
        if let usage = message?["usage"] as? [String: Any] {
            facts.tokens = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"]
                .reduce(0) { $0 + max(0, (usage[$1] as? NSNumber)?.intValue ?? 0) }
        }
        cache.withLock {
            // One entry for each chat that was ever shown is plenty. Past that, start over.
            if $0.count > 64 { $0.removeAll() }
            $0[url.path] = (time, size, facts)
        }
        return facts
    }
    /// A name from a file somebody else wrote, as far as it can be shown: one short word of plain characters.
    private static func word(_ value: Any?, limit: Int) -> String {
        guard let text = value as? String, !text.isEmpty, text.count <= limit,
              text.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 32 && $0.value < 127 }) else { return "" }
        return text
    }

    /// The conversation that runs under a chat's shell, by Claude Code's name for it. Nil when
    /// Claude Code does not run there or has not said yet.
    static func id(of leader: ProcessEntry, registry: URL = LiveSession.registry) -> String? {
        let table = ProcessTree.table()
        guard table.contains(leader) else { return nil }
        return entry(for: ProcessTree.members(of: leader.pid, in: table), in: registry)?.id
    }

    /// What is known about the chat whose shell is `leader`. Nil when Claude Code does not run there,
    /// and without a model while the conversation has no reply yet.
    static func facts(of leader: ProcessEntry, registry: URL = LiveSession.registry, root: URL = Sessions.root) -> ChatFacts? {
        let table = ProcessTree.table()
        guard table.contains(leader), let entry = entry(for: ProcessTree.members(of: leader.pid, in: table), in: registry)
            else { return nil }
        return transcript(entry, in: root).flatMap(facts) ?? ChatFacts()
    }
}

/// One fact in the line under a chat.
struct StatusItem: Identifiable, Equatable {
    enum Kind: String, CaseIterable { case model, effort, context, speed, prefill, memory }
    let kind: Kind
    let text: String
    /// What the number is, for whoever rests the pointer on it or has it read out.
    let help: String
    /// The number is of this moment and changes from one second to the next.
    var live = false
    var id: Kind { kind }
    var symbol: String {
        switch kind {
        case .model: "cpu"
        case .effort: "brain"
        case .context: "text.alignleft"
        case .speed: "speedometer"
        case .prefill: "tray.and.arrow.down"
        case .memory: "memorychip"
        }
    }

    /// The line for a chat, most telling fact first, so that a narrow window drops from the end.
    /// `launched` is the model the chat was started with. A reply names the model that answered,
    /// which is another one after `/model`. `live` holds what oMLX does at this moment, `recent` the
    /// speeds of the last hours, `typical` those of a week.
    static func line(launched: String, facts: ChatFacts?, catalog: Catalog, live: [String: Pace] = [:],
                     recent: [String: Speed] = [:], typical: [String: Speed] = [:]) -> [StatusItem] {
        let said = facts?.model ?? ""
        // Claude Code can write the name in another case than oMLX lists it.
        let known = catalog.model(said) ?? catalog.models.first {
            !said.isEmpty && ($0.id.caseInsensitiveCompare(said) == .orderedSame || $0.alias.caseInsensitiveCompare(said) == .orderedSame)
        } ?? (said.isEmpty ? catalog.model(launched) : nil)
        let name = known?.id ?? (said.isEmpty ? launched : said)
        var items: [StatusItem] = []
        if !name.isEmpty {
            items.append(StatusItem(kind: .model, text: name, help: said.isEmpty
                ? "The model this chat was started with" : "The model that gave the newest reply"))
        }
        if let facts, !facts.effort.isEmpty {
            items.append(StatusItem(kind: .effort, text: facts.effort, help: "Reasoning effort of the newest reply"))
        }
        if let facts, facts.tokens > 0 {
            let limit = known?.limit.map { " of " + Catalog.size($0) } ?? ""
            items.append(StatusItem(kind: .context, text: Chat.size(facts.tokens) + limit, help: "Tokens the conversation takes"
                + (limit.isEmpty ? "" : ", of the model's context window")))
        }
        // oMLX files its numbers under the name it was asked by.
        func speed(_ speeds: [String: Speed]) -> Speed? {
            guard let known else { return speeds[name] }
            return speeds[known.id] ?? (known.alias.isEmpty ? nil : speeds[known.alias])
        }
        // While the model works, each number is what oMLX measures right now. One that is not being
        // measured keeps what it usually is, so the line holds its shape between a prompt and its reply.
        let now = known.flatMap { live[$0.id] ?? ($0.alias.isEmpty ? nil : live[$0.alias]) } ?? live[name]
        let fresh = speed(recent), measured = fresh ?? speed(typical)
        let span = fresh != nil ? "in the last hours" : "over the last 7 days"
        if let now, now.generation > 0 {
            items.append(StatusItem(kind: .speed, text: Speed.rounded(now.generation) + " tok/s",
                                    help: "Tokens generated a second right now, over every reply the model is writing", live: true))
        } else if let measured {
            items.append(StatusItem(kind: .speed, text: measured.text, help: "Tokens generated a second, as oMLX measured \(span)"))
        }
        if let now, now.prompt > 0 {
            items.append(StatusItem(kind: .prefill, text: "prefill " + Speed.rounded(now.prompt) + " tok/s",
                                    help: "Prompt tokens read a second right now", live: true))
        } else if let prompt = measured?.prompt {
            items.append(StatusItem(kind: .prefill, text: "prefill " + Speed.rounded(prompt) + " tok/s",
                                    help: "Prompt tokens read a second, not counting what the cache held"))
        }
        if let known, known.loaded {
            let memory = catalog.memory(known)
            if !memory.isEmpty {
                items.append(StatusItem(kind: .memory, text: memory, help: "Memory the model takes"
                    + (catalog.ceiling == nil ? "" : ", of what oMLX allows its models")))
            }
        }
        return items
    }
}
