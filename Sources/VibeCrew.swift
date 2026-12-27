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
        guard Self.named(session), !agents.contains(where: { $0.id == session }) else { return }
        agents.append(Agent(id: session, call: call, task: task, began: now, since: since))
    }
    /// Their program has gone, and they with it.
    mutating func leave(at now: Date = Date()) {
        for place in agents.indices where !agents[place].state.ended { (agents[place].state, agents[place].ended, agents[place].asks) = (.stopped, now, false) }
    }
    /// The tool that starts one.
    static let starting = "agents.spawn"

    /// What was read of one's journal: `after` what had been read of it before, and `stamp` with this.
    struct Reading: Equatable, Sendable {
        let session: String, after: String, stamp: String
        let said: Said
    }
    /// Reads the journals of those that have not ended, where they grew. It waits for the disk: what has to answer the person
    /// meanwhile, a Stop above all, has it done `away`.
    func readings() -> [Reading] {
        left.compactMap { agent in
            guard let journal = Journal(agent.id, in: root), !journal.parts.isEmpty, journal.stamp != agent.read else { return nil }
            return Reading(session: agent.id, after: agent.read, stamp: journal.stamp, said: Self.read(Data(journal.ends().joined(separator: Data("\n".utf8)))))
        }
    }
    /// Takes what was read. Returns the agents of which something is new. What was read before the newest word on one, or of one
    /// that has ended since, is no news.
    mutating func take(_ readings: [Reading], at now: Date = Date()) -> [Agent] {
        var news: [Agent] = []
        for reading in readings {
            guard let place = agents.firstIndex(where: { $0.id == reading.session }), !agents[place].state.ended, agents[place].read == reading.after else { continue }
            let before = agents[place]
            agents[place].read = reading.stamp
            agents[place].take(reading.said, at: now)
            var same = agents[place]
            same.read = before.read
            if same != before { news.append(agents[place]) }
        }
        return news
    }
    /// Both at once, for records that nothing waits for.
    mutating func look(at now: Date = Date()) -> [Agent] { take(readings(), at: now) }

    /// Does what waits for the disk on a thread of its own, so that nobody else waits with it.
    static func away<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: work()) } }
    }

    /// Whether this can be a session's name: Vibe's are 36 long, its subagents' 30. It is a folder's name in the store.
    static func named(_ session: String) -> Bool {
        !session.isEmpty && session.count <= 80 && session.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
    }

    /// The newest file of a session's journal and its length, or nil where it has none.
    static func newest(_ session: String, in root: URL) -> (name: String, size: Int)? { Journal(session, in: root, empty: true)?.newest }

    /// Those of which no journal came in time. It is known that they began, and no more. Each is returned once.
    mutating func forgo(at now: Date = Date()) -> [Agent] {
        var gone: [Agent] = []
        for place in agents.indices where agents[place].state == .begun && !agents[place].forgone && now.timeIntervalSince(agents[place].began) >= Self.patience {
            agents[place].forgone = true
            gone.append(agents[place])
        }
        return gone
    }
    /// The agent that a request is about. Vibe names in it only the step ("effect-…"), which is in that agent's journal. It waits
    /// for the disk, as `readings` does.
    func owner(of step: String) -> Agent? {
        guard step.hasPrefix("effect-") else { return nil }
        let id = Data(step.dropFirst("effect-".count).utf8)
        return left.first { agent in Journal(agent.id, in: root)?.ends().contains { $0.range(of: id) != nil } == true }
    }

    // MARK: The journal

    /// What a journal said last.
    struct Said: Equatable {
        var state: State?
        var asks = false
        var step: Step?
        var says: String?
        var ended: Date?

        /// What the call that started it reads, once its program has gone, where that isn't what came of it: it was ended, or it was
        /// left at work, or nothing is known of its end.
        var left: ChatToolCall.Status? {
            switch state {
            case .done?, .failed?: nil
            case .stopped?: .cancelled
            case .working?, .begun?, nil: .ranOn
            }
        }
    }
    /// The records of a journal's end, one a line: the first and the last may be cut off, and are no records then. `after`: only
    /// those with a higher number.
    static func read(_ data: Data, after last: Int = -1) -> Said {
        var said = Said()
        let mark = Data("projection_delta".utf8)
        for line in data.split(separator: UInt8(ascii: "\n")) where line.range(of: mark) != nil {
            guard let record = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], record["type"] as? String == "projection_delta",
                  record["sequence"] as? Int ?? .max > last, let steps = (record["payload"] as? [String: Any])?["delta"] as? [[String: Any]] else { continue }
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

    // MARK: How one was left

    /// How a subagent was left, and its last words, once its program has gone. Its journal may say neither: with each picture of
    /// the session Vibe begins a new one and lets the older go, and one that was ended before the conversation was opened again
    /// (`VibeLeft`) is "interrupted" in the picture alone. What the journal says after the picture counts more. Without a word
    /// of its end nobody knows of one. It waits for the disk.
    static func past(_ session: String, in root: URL) -> Said {
        guard named(session) else { return Said() }
        let folder = root.path + "/" + session
        func object(_ path: String) -> [String: Any]? { plain(folder + "/" + path, limit: 8 << 20).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } }
        var said = Said(), last = -1
        if let current = object("CURRENT"), current["session_id"] as? String == session, let generation = current["generation"] as? String, named(generation),
           let picture = object("generations/\(generation)/projection-state.json")?["snapshot"] as? [String: Any] {
            said.take(picture)
            last = current["snapshot_sequence"] as? Int ?? -1
        }
        if let journal = Journal(session, in: root), !journal.parts.isEmpty {
            let end = Data(journal.ends().joined(separator: Data("\n".utf8))), later = read(end, after: last)
            if let state = later.state { (said.state, said.asks, said.ended) = (state, later.asks, later.ended) }
            said.says = read(end).says
        }
        if said.says == nil, said.state == .done { said.says = AcpHistory.vibeReport(URL(fileURLWithPath: folder, isDirectory: true), of: session) }
        return said
    }

    /// A plain file of the store: no link is followed, and a pipe keeps nobody waiting.
    static func plain(_ path: String, limit: Int) -> Data? {
        let file = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size < limit else { return nil }
        return try? FileHandle(fileDescriptor: file, closeOnDealloc: false).read(upToCount: Int(info.st_size))
    }
}

/// The newest parts of a subagent's journal, the older one first, open to be read. Vibe begins a new one with each picture it
/// takes of the session, also after its last word: that one stays empty. And the first records of one don't say how the session
/// is.
///
/// The files are another program's. Only plain ones are read, in their own folder: a link leads nowhere, a pipe or a device in
/// a journal's place is none and keeps nobody waiting, and of a long one the end is read.
private final class Journal {
    struct Part {
        let name: String, size: Int
        let file: Int32
    }
    let parts: [Part]
    /// How much of a file's end is read: its records say all that is new, and a long output is one record.
    private static let most = 512 << 10
    var stamp: String { parts.map { "\($0.name) \($0.size)" }.joined(separator: " ") }
    /// More files than this are no journal.
    private static let files = 20_000

    /// The newest file, which may be empty yet, where that was asked for.
    private(set) var newest: (name: String, size: Int)?

    init?(_ session: String, in root: URL, empty: Bool = false) {
        guard VibeCrew.named(session) else { return nil }
        let own = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        // Without a "/" at its end, with which a link would be followed.
        let above = open(root.path + "/" + session, own)
        guard above >= 0 else { return nil }
        defer { close(above) }
        let folder = openat(above, "journal", own)
        guard folder >= 0 else { return nil }
        guard let list = fdopendir(folder) else { close(folder); return nil }
        defer { closedir(list) }
        var names: [String] = [], seen = 0
        while let entry = readdir(list) {
            seen += 1
            guard seen <= Self.files else { return nil }
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) } }
            if AcpHistory.vibeJournal(name) { names.append(name) }
        }
        var parts: [Part] = []
        if empty, let last = names.max() {
            var info = stat()
            guard fstatat(folder, last, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
            newest = (last, info.st_mode & S_IFMT == S_IFREG ? Int(info.st_size) : -1)
        }
        for name in empty ? [] : names.sorted().suffix(3) {
            let file = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard file >= 0 else { continue }
            var info = stat()
            guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else { close(file); continue }
            parts.append(Part(name: name, size: Int(info.st_size), file: file))
        }
        for part in parts.dropLast(2) { close(part.file) }
        self.parts = parts.suffix(2)
    }
    deinit { for part in parts { close(part.file) } }

    /// The ends of the files, each as long as it was when it was opened. The files are open for as long as this is there, so they
    /// are read here and nowhere else.
    func ends() -> [Data] {
        withExtendedLifetime(self) {
            parts.map { part in
                let start = max(0, part.size - Self.most)
                var data = Data(count: part.size - start), count = 0
                data.withUnsafeMutableBytes { bytes in
                    while count < bytes.count {
                        let more = pread(part.file, bytes.baseAddress! + count, bytes.count - count, off_t(start + count))
                        if more > 0 { count += more } else if more == 0 || errno != EINTR { break }
                    }
                }
                return data.prefix(count)
            }
        }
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
