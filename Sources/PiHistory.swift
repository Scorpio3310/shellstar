import Foundation

/// A Pi conversation's messages as the events a run gives (see `PiRpcEngine`): what `get_messages` answers as a
/// program goes on with a conversation, and what the conversation's file holds (`ChatHistory`), whose `message` records
/// are the same messages. Each of the person's messages begins a turn; the assistant's replies, their tool calls and
/// the calls' results follow in it. Pi's system messages, which carry its prompt and tools, are not shown.
struct PiReplay {
    /// What the ids begin with.
    let tag: String
    let folder: String
    /// The model's context window, for the usage.
    var window: Int?
    private(set) var events: [ChatEvent] = []
    /// The newest reply's tokens and model.
    private(set) var usage: ChatUsage?
    private(set) var model: String?
    private var turn: String?
    private var stop: ChatTurn.Stop = .endTurn
    private var turns = 0, messages = 0, texts = 0, compactions = 0
    /// The calls of the open turn by their ids: their tool and input, for the diffs of their results.
    private var calls: [String: (tool: String, input: PiJSON?)] = [:]
    /// When the open turn's messages came, as Pi keeps it.
    private var times = ChatRecordTimes()

    init(tag: String, folder: String, window: Int? = nil) {
        self.tag = tag
        self.folder = folder
        self.window = window
    }

    /// One of Pi's messages (`AgentMessage`).
    mutating func take(_ message: PiJSON) {
        switch message["role"]?.string {
        case "user": user(message)
        case "assistant": assistant(message)
        case "toolResult": result(message)
        case "compactionSummary": compacted(before: message["tokensBefore"]?.int)
        default: break
        }
        if turn != nil { times.saw(epoch: message["timestamp"]?.double) }
    }

    /// Pi made the conversation shorter here.
    mutating func compacted(before: Int?) {
        compactions += 1
        if turn == nil { open() }
        emit(.compaction(id: "\(tag)-compaction-\(compactions)", ChatCompaction(automatic: false, before: before, done: true)))
    }

    /// The events, with the last turn closed.
    mutating func end() -> [ChatEvent] {
        if turn != nil { close() }
        return events
    }

    private mutating func user(_ message: PiJSON) {
        let text = PiRpc.text(message["content"], separator: "\n") ?? ""
        let pictures = (message["content"]?.array ?? []).count { $0["type"]?.string == "image" }
        guard !text.isEmpty || pictures > 0 else { return }
        if turn != nil { close() }
        open()
        messages += 1
        // Pi keeps a picture's bytes, not its file: the message says how many went with it, but for those of the
        // elements pointed at, whose chips stand for them.
        var said = ChatUserMessage.restored(text)
        let elements = said.attachments.count { $0.kind == .element && $0.path.isEmpty }
        let unnamed = pictures >= elements ? pictures - elements : pictures
        if unnamed > 0 { said.text += (said.text.isEmpty ? "" : "\n") + (unnamed == 1 ? "[1 picture]" : "[\(unnamed) pictures]") }
        emit(.user(id: "\(tag)-message-\(messages)", said))
    }

    private mutating func assistant(_ message: PiJSON) {
        if turn == nil { open() }
        for block in message["content"]?.array ?? [] {
            switch block["type"]?.string {
            case "text":
                guard let text = block["text"]?.string, !text.isEmpty else { continue }
                texts += 1
                emit(.text(id: "\(tag)-text-\(texts)", text))
            case "thinking":
                guard let text = block["thinking"]?.string, !text.isEmpty else { continue }
                texts += 1
                emit(.thinking(id: "\(tag)-thinking-\(texts)", text: text, summary: nil))
            case "toolCall":
                guard let id = block["id"]?.string, !id.isEmpty else { continue }
                let tool = block["name"]?.string ?? "tool", input = block["arguments"]
                calls[id] = (tool, input)
                emit(.toolStarted(id: id, name: tool, kind: PiRpc.kind(tool), title: PiRpc.title(tool, input: input, folder: folder)))
                emit(.toolInput(id: id, input.map(\.text)))
            default:
                continue
            }
        }
        if let model = message["model"]?.string, !model.isEmpty { self.model = model }
        if let usage = PiRpc.usage(message["usage"], window: window) { self.usage = usage }
        if let stop = PiRpc.stop(message["stopReason"]?.string, error: message["errorMessage"]?.string) { self.stop = stop }
    }

    private mutating func result(_ message: PiJSON) {
        guard let id = message["toolCallId"]?.string, !id.isEmpty else { return }
        let call = calls[id]
        if call == nil {
            let tool = message["toolName"]?.string ?? "tool"
            if turn == nil { open() }
            emit(.toolStarted(id: id, name: tool, kind: PiRpc.kind(tool), title: tool))
        }
        let failed = message["isError"]?.bool ?? false
        if !failed, let call {
            let diffs = PiRpc.diffs(result: message["details"], folder: folder)
                ?? PiRpc.diffs(call.tool, input: call.input, folder: folder)
            if !diffs.isEmpty { emit(.toolUpdated(id: id, ChatToolUpdate(diffs: diffs))) }
        }
        let output = PiRpc.output(message)
        emit(.toolFinished(id: id, output: output, failed: failed))
        // One that the person stopped has failed for Pi, and says so at its end.
        if failed, let output, ["Command aborted", "Operation aborted"].contains(where: output.hasSuffix) { emit(.toolUpdated(id: id, ChatToolUpdate(status: .cancelled))) }
    }

    private mutating func open() {
        turns += 1
        let id = "\(tag)-turn-\(turns)"
        turn = id
        stop = .endTurn
        calls = [:]
        emit(.turnStarted(id: id))
    }

    private mutating func close() {
        turn = nil
        for said in times.said() { emit(said) }
        emit(.turnEnded(stop, usage: nil))
    }

    private mutating func emit(_ event: ChatEvent) { events.append(event) }
}

/// A Pi conversation's file, read as the Chat view shows it after the app started again (see `ChatHistory`): a JSONL
/// file of records that form a tree by their `parentId`, of which the conversation is the branch that ends in the
/// newest record. Its `message` records are Pi's messages, its `compaction` records where Pi summed up what came
/// before, and its `thinking_level_change` records the reasoning effort (docs/session-format.md, Pi 1.10).
enum PiHistory {
    static func events(_ lines: [Substring], folder: String) -> (events: [ChatEvent], effort: String?, usage: ChatUsage?, model: String?) {
        var records: [PiJSON] = [], byID: [String: Int] = [:]
        for line in lines {
            guard let record = PiJSON.parse(line), let id = record["id"]?.string, record["type"]?.string != "session" else { continue }
            byID[id] = records.count
            records.append(record)
        }
        // The branch from the newest record back to the first, at most as many steps as there are records.
        var branch: [PiJSON] = [], next = records.indices.last
        while let index = next, branch.count < records.count {
            let record = records[index]
            branch.append(record)
            next = record["parentId"]?.string.flatMap { byID[$0] }
        }
        var replay = PiReplay(tag: "pi-history", folder: folder), effort: String?, model: String?
        for record in branch.reversed() {
            switch record["type"]?.string {
            case "message": if let message = record["message"] { replay.take(message) }
            case "compaction": replay.compacted(before: record["tokensBefore"]?.int)
            case "thinking_level_change": effort = record["thinkingLevel"]?.string ?? effort
            case "model_change": model = record["modelId"]?.string ?? model
            default: break
            }
        }
        if let level = effort, !ChatHistory.plain(level) { effort = nil }
        let events = replay.end()
        return (events, effort, replay.usage, replay.model ?? model)
    }
}

extension PiStore {
    /// The file of the conversation `session` that was begun in `folder`: `<time>_<id>.jsonl` in the folder's own
    /// folder of conversations. Nil when there is none.
    func file(of session: String, folder: String, in root: URL? = nil, home: String = home) -> URL? {
        guard KeptChat.named(session), !session.contains("/") else { return nil }
        let ending = "_" + session + ".jsonl"
        for place in places(folder, in: root, home: home) {
            if let name = (try? fm.contentsOfDirectory(atPath: place.path))?.first(where: { $0.hasSuffix(ending) }) {
                return place.appendingPathComponent(name)
            }
        }
        return nil
    }

    /// The conversation a Pi in `folder` has written to since it started (`started`, in microseconds, as the system
    /// counts): the newest file of the folder's conversations changed since then. Pi says nowhere which process has
    /// which conversation, so this is asked only for a folder in which one Pi chat runs, as for OpenCode. Nil until it
    /// has written: Pi writes a new conversation down with its first reply.
    func session(in folder: String, since started: Int64, in root: URL? = nil, home: String = home) -> String? {
        guard started > 0 else { return nil }
        // Two seconds allow for clocks that are read at different moments.
        let earliest = Date(timeIntervalSince1970: Double(started) / 1_000_000 - 2)
        var newest: (time: Date, id: String)?
        for place in places(folder, in: root, home: home) {
            for entry in Histories.entries(in: place, { $0.hasSuffix(".jsonl") }) where entry.time >= earliest {
                let name = entry.url.deletingPathExtension().lastPathComponent
                guard let cut = name.lastIndex(of: "_") else { continue }
                let id = String(name[name.index(after: cut)...])
                guard KeptChat.named(id), newest.map({ entry.time > $0.time }) ?? true else { continue }
                newest = (entry.time, id)
            }
        }
        return newest?.id
    }

    /// The folders a working folder's conversations can be in, as `list` looks for them.
    private func places(_ folder: String, in root: URL?, home: String) -> [URL] {
        if root == nil, let single { return [single] }
        let base = root ?? self.root
        return Histories.spellings(folder).map { folderName($0, home: home) }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .map { base.appendingPathComponent($0, isDirectory: true) }
    }
}
