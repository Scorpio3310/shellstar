import Foundation

/// Mistral Vibe's subagents. Over ACP it says of one only that it began, in a call of its own that is over at once
/// ("agents.spawn"), and puts what one asks as if the main conversation asked it. No step comes, no end and no failure,
/// and `session/cancel` leaves all of them at work. But each has a session in Vibe's own store beside the main one, whose
/// journal says what it does as it does it: the store the app reads conversations from (`AcpHistory.vibe`,
/// mistral.vibe.unified-session-store/v1). That is an extra. Where it isn't there or has another form, the chat knows that
/// the agent began and nothing more. The journal has each request to the model, too, and the answer once it is whole: until
/// then the agent waits for the model, and while it waits for the first one only Vibe's picture of the session says that it
/// works. Seen with Mistral Vibe 3.2.4 and 3.2.9.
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
        /// What the model called it.
        var name: String?
        let began: Date
        /// Since when it works, where it was heard of before it was known: it asked as it began.
        var since: Date?
        var state = State.begun
        /// It waits for the person's answer.
        var asks = false
        /// The newest call of its own.
        var step: Step?
        /// The request that the model has not answered yet. It may wait for its turn at the engine, be read or be answered: Vibe says
        /// nothing of the answer before it is whole.
        var asked: Asked?
        /// The last it said: its report, once it is done.
        var says: String?
        /// Its newest commands that failed or were refused, with none between them that ran.
        var fails = 0
        var ended: Date?
        /// The journal as it was last read: its files, and how long they were.
        fileprivate var read = ""
        /// Nothing more is expected of it.
        fileprivate(set) var forgone = false
        /// The person stopped it alone: however it ends, that was why.
        fileprivate(set) var dismissed = false
    }

    /// A request to the model, by Vibe's id of it, and since when.
    struct Asked: Equatable, Sendable {
        let id: String
        var since: Date?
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
    func fresh(at now: Date = Date()) -> Bool { agents.contains { $0.state == .begun && now.timeIntervalSince($0.began) < patience } }
    var patience: TimeInterval = 5

    /// A turn begins: what ended before it is not of it.
    mutating func begin() { agents.removeAll { $0.state.ended } }
    mutating func began(_ session: String, call: String, task: String, name: String? = nil, since: Date? = nil, at now: Date = Date()) {
        guard Self.named(session), !agents.contains(where: { $0.id == session }) else { return }
        agents.append(Agent(id: session, call: call, task: task, name: name, began: now, since: since))
    }
    /// The person stopped it. It ends before its next step (`VibeStop`).
    mutating func dismiss(_ session: String) -> Agent? {
        guard let place = agents.firstIndex(where: { $0.id == session && !$0.state.ended }) else { return nil }
        agents[place].dismissed = true
        return agents[place]
    }
    /// Their program has gone, and they with it.
    mutating func leave(at now: Date = Date()) {
        for place in agents.indices where !agents[place].state.ended { (agents[place].state, agents[place].ended, agents[place].asks, agents[place].asked) = (.stopped, now, false, nil) }
    }
    /// The tool that starts one.
    static let starting = "agents.spawn"
    /// What the model called one, from the title of the call: "Starting cart-review". Nil where that says nothing of it.
    static func name(_ title: String) -> String? {
        guard let verb = ["Starting ", "Started "].first(where: title.hasPrefix) else { return nil }
        let name = title.dropFirst(verb.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name.count > 60 || ["agent", "subagent", "an agent", "a subagent", "generic"].contains(name.lowercased()) ? nil : name
    }

    /// What was read of one's journal: `after` what had been read of it before, and `stamp` with this.
    struct Reading: Equatable, Sendable {
        let session: String, after: String, stamp: String
        let said: Said
    }
    /// Reads the journals of those that have not ended, where they grew. It waits for the disk: what has to answer the person
    /// meanwhile, a Stop above all, has it done `away`.
    func readings() -> [Reading] {
        left.compactMap { agent in
            guard let journal = Journal(agent.id, in: root) else { return nil }
            let current = Current(agent.id, in: root), stamp = [journal.stamp, current?.generation ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
            guard !stamp.isEmpty, stamp != agent.read else { return nil }
            return Reading(session: agent.id, after: agent.read, stamp: stamp, said: Self.said(journal, current))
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
            if agents[place].dismissed, agents[place].state.ended { agents[place].state = .stopped }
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
        for place in agents.indices where agents[place].state == .begun && !agents[place].forgone && now.timeIntervalSince(agents[place].began) >= patience {
            agents[place].forgone = true
            gone.append(agents[place])
        }
        return gone
    }
    /// The agent that a request is about. Vibe names in it only the step ("effect-…"), which is in that agent's journal. It makes that
    /// name from the id that the model's server gave the call, and some servers count those from one: then several agents have a step
    /// of the same name, and the one is meant whose step is to do what the request says. Nil where that isn't sure: more than one it can
    /// be, or a record that is still on its way. `asked`: the calls of those that have asked under this name before, one of which is
    /// meant only where its journal says that it asks again. `waits`: of those that wait for the answer. It waits for the disk, as
    /// `readings` does.
    func owner(of step: String, doing input: AcpJSON? = nil, but asked: Set<String> = [], waits: Set<String> = []) -> Agent? {
        guard let id = Self.mark(of: step) else { return nil }
        let named = left.compactMap { agent -> (agent: Agent, does: Bool?)? in
            guard !waits.contains(agent.call), let ends = Journal(agent.id, in: root)?.ends(), ends.contains(where: { $0.range(of: id) != nil }),
                  !asked.contains(agent.call) || Self.read(Data(ends.joined(separator: Data("\n".utf8)))).asks else { return nil }
            return (agent, Self.does(step, id, input, in: ends))
        }
        let sure = named.filter { $0.does == true }, fits = sure.isEmpty ? named.filter { $0.does == nil } : sure
        let new = fits.filter { !asked.contains($0.agent.call) }, left = new.isEmpty ? fits : new
        return left.count == 1 ? left[0].agent : nil
    }
    /// Whether the step a request is about is that of a subagent of which Vibe hasn't said yet who it is: one with a session in the store
    /// that isn't known here, begun since `date`. It waits for the disk.
    func isNew(_ step: String, doing input: AcpJSON? = nil, since date: Date) -> Bool {
        guard let id = Self.mark(of: step) else { return false }
        let known = Set(agents.map(\.id)), names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.contains { name in
            guard name.hasPrefix("child-"), !known.contains(name),
                  let made = (try? FileManager.default.attributesOfItem(atPath: root.path + "/" + name))?[.creationDate] as? Date, made >= date,
                  let ends = Journal(name, in: root)?.ends(), ends.contains(where: { $0.range(of: id) != nil }) else { return false }
            return Self.does(step, id, input, in: ends) != false
        }
    }
    private static func mark(of step: String) -> Data? { step.hasPrefix("effect-") ? Data(step.dropFirst("effect-".count).utf8) : nil }
    /// Whether a step in a journal is to do what a request says: all of that is in the step's input, which may have more. Nil where one
    /// of them doesn't say.
    private static func does(_ step: String, _ id: Data, _ input: AcpJSON?, in ends: [Data]) -> Bool? {
        guard case .object(let wanted)? = input, !wanted.isEmpty else { return nil }
        let mark = Data("projection_delta".utf8)
        var found: Bool?
        for line in ends.flatMap({ $0.split(separator: UInt8(ascii: "\n")) }) where line.range(of: id) != nil && line.range(of: mark) != nil {
            guard let record = (try? JSONDecoder().decode(AcpJSON.self, from: line)), let steps = record["payload"]?["delta"]?.array else { continue }
            for entry in steps.compactMap({ $0["entry"] }) where entry["id"]?.string == step {
                guard case .object(let does)? = entry["detail"]?["input"] else { continue }
                found = wanted.allSatisfy { $0.value == .null || does[$0.key] == $0.value }
            }
        }
        return found
    }

    // MARK: The journal

    /// What a journal said last.
    struct Said: Equatable {
        var state: State?
        var asks = false
        var step: Step?
        var says: String?
        var ended: Date?
        var fails = 0

        var asked: Asked?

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
    /// The records of a journal's end, one a line: the first and the last may be cut off, and are no records then. `after`: how the
    /// session is only those with a higher number say. What it did and said is in all of them.
    static func read(_ data: Data, after last: Int = -1) -> Said {
        var said = Said(), seen: Date?, commands: [(id: String, failed: Bool?)] = []
        let mark = Data("projection_delta".utf8)
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard line.range(of: mark) != nil else {
                if let asks = asks(line) { said.asks = asks; continue }
                // When a request was made isn't in its record: it was after what stands before it.
                if let (id, open) = request(line) { if open { said.asked = Asked(id: id, since: seen) } else if said.asked?.id == id { said.asked = nil } }
                continue
            }
            guard let record = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], record["type"] as? String == "projection_delta",
                  let steps = (record["payload"] as? [String: Any])?["delta"] as? [[String: Any]] else { continue }
            for step in steps {
                if let state = step["state"] as? [String: Any], step["op"] as? String == "set_envelope", (state["format"] as? String)?.hasPrefix("harness.public-session-state/v1") == true {
                    if record["sequence"] as? Int ?? .max > last { said.take(state) }
                    seen = seen ?? time((state["latestTurn"] as? [String: Any])?["startedAt"])
                }
                guard let entry = step["entry"] as? [String: Any], ["append_entry", "replace_entry"].contains(step["op"] as? String) else { continue }
                seen = time(entry["updatedAt"]) ?? time(entry["createdAt"]) ?? seen
                switch entry["type"] as? String {
                case "effect":
                    guard let detail = entry["detail"] as? [String: Any], let name = detail["toolName"] as? String, let state = entry["state"] as? [String: Any] else { continue }
                    let running = state["status"] as? String == "running"
                    // A command, and how it ended: each is written down as it begins and again as it is over.
                    if let id = entry["id"] as? String, name.hasSuffix("bash") || name.hasPrefix("process.") {
                        let failed: Bool? = running ? nil : state["status"] as? String == "failed" || state["decision"] as? String == "skip" || (state["display"] as? [String: Any])?["success"] as? Bool == false
                        if let place = commands.firstIndex(where: { $0.id == id }) { commands[place].failed = failed } else { commands.append((id, failed)) }
                    }
                    guard running else { continue }
                    said.step = Step(name: name, input: detail["input"].flatMap { try? JSONSerialization.data(withJSONObject: $0) }.flatMap { try? JSONDecoder().decode(AcpJSON.self, from: $0) } ?? .null)
                case "message" where entry["role"] as? String == "assistant":
                    let text = (entry["content"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
                    if !text.isEmpty { said.says = text }
                default: break
                }
            }
        }
        said.fails = commands.filter { $0.failed != nil }.reversed().prefix { $0.failed == true }.count
        return said
    }
    private static func time(_ value: Any?) -> Date? { (value as? Double).map { Date(timeIntervalSince1970: $0 / 1_000) } }

    /// A record that the person is asked (`callback_registered`), or that the answer is there (`callback_resolved`). The session's own
    /// state goes on saying "running" meanwhile (3.2.4 and 3.2.9).
    private static func asks(_ line: Data) -> Bool? {
        let end = line.suffix(48)
        return end.range(of: Data(#""type":"callback_registered""#.utf8)) != nil ? true : end.range(of: Data(#""type":"callback_resolved""#.utf8)) != nil ? false : nil
    }

    /// A record that asks the model (`action_intent`, "completion"), or one that something Vibe was to do is over (`action_result`): the id,
    /// and whether it is still open. The second kind has whole outputs in it, and its id at its start.
    private static func request(_ line: Data) -> (id: String, open: Bool)? {
        let end = line.suffix(48), open = end.range(of: Data(#""type":"action_intent""#.utf8)) != nil
        guard open || end.range(of: Data(#""type":"action_result""#.utf8)) != nil else { return nil }
        let head = line.prefix(400)
        guard let start = head.range(of: Data(#""action_id":""#.utf8))?.upperBound, let stop = head[start...].firstIndex(of: UInt8(ascii: "\"")) else { return nil }
        guard !open || head.range(of: Data(#""kind":"completion""#.utf8)) != nil else { return nil }
        return (String(decoding: head[start ..< stop], as: UTF8.self), open)
    }

    /// Vibe's newest picture of a session: which one it is, up to which record of the journal it goes, and how the session was. With
    /// each picture Vibe begins a new journal and lets the one before the last go. An agent that waits for the model's first answer
    /// has nothing in its journal that says that it works: the picture alone does.
    private struct Current {
        let generation: String, last: Int
        private let folder: String

        init?(_ session: String, in root: URL) {
            guard VibeCrew.named(session) else { return nil }
            folder = root.path + "/" + session
            guard let said = Self.object(folder + "/CURRENT"), said["session_id"] as? String == session, let generation = said["generation"] as? String, VibeCrew.named(generation) else { return nil }
            (self.generation, last) = (generation, said["snapshot_sequence"] as? Int ?? -1)
        }
        var picture: [String: Any]? { Self.object(folder + "/generations/\(generation)/projection-state.json")?["snapshot"] as? [String: Any] }
        private static func object(_ path: String) -> [String: Any]? { VibeCrew.plain(path, limit: 8 << 20).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } }
    }
    /// How a session is, by the picture and by what the journal says after it, which counts more; what it did and said, by the
    /// journal's end.
    private static func said(_ journal: Journal?, _ current: Current?) -> Said {
        guard let journal, !journal.parts.isEmpty else {
            var said = Said()
            if let picture = current?.picture { said.take(picture) }
            return said
        }
        var said = read(Data(journal.ends().joined(separator: Data("\n".utf8))), after: current?.last ?? -1)
        if said.state == nil, let picture = current?.picture {
            let asks = said.asks
            said.take(picture)
            if said.state == .working, asks { said.asks = true }
            if let asked = said.asked, asked.since == nil { said.asked?.since = time((picture["latestTurn"] as? [String: Any])?["startedAt"]) }
        }
        // Who has asked the model is at work, also where nothing else says so.
        if said.state == nil, said.asked != nil { said.state = .working }
        return said
    }

    // MARK: How one was left

    /// How a subagent was left, and its last words, once its program has gone. Its journal may say neither: with each picture of
    /// the session Vibe begins a new one and lets the older go, and one that was ended before the conversation was opened again
    /// (`VibeLeft`) is "interrupted" in the picture alone. What the journal says after the picture counts more. Without a word
    /// of its end nobody knows of one. It waits for the disk.
    static func past(_ session: String, in root: URL) -> Said {
        guard named(session) else { return Said() }
        var said = Self.said(Journal(session, in: root), Current(session, in: root))
        if said.says == nil, said.state == .done { said.says = AcpHistory.vibeReport(root.appendingPathComponent(session, isDirectory: true), of: session) }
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
        fails = said.fails
        // The same request as before keeps its time.
        asked = said.asked.map { request in asked?.id == request.id ? asked! : VibeCrew.Asked(id: request.id, since: request.since ?? now) }
        if state.ended { (ended, asked) = (said.ended ?? now, nil) }
    }
}
