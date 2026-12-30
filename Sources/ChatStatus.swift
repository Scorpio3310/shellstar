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
                .reduce(0) { $0 + (HookEvents.count(usage[$1]) ?? 0) }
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
    /// What a fact is about. The raw value is its name in the settings file, and the order of the cases
    /// is the bar's own order: the chat's facts first, then the Mac's.
    enum Kind: String, CaseIterable, Sendable {
        case model, effort, context, speed, prefill
        /// What the chat's model takes, of the memory oMLX allows its models, or what its whole server takes.
        case modelMemory = "model-memory"
        /// The Mac's processors, its graphics processor and its memory, the same under every chat.
        case cpu, gpu, memory

        /// What the bar shows until it is told otherwise: everything.
        static let standard = allCases
        /// Of the whole Mac rather than of the chat. One reading serves every chat.
        var load: Bool { [.cpu, .gpu, .memory].contains(self) }
        /// The name in Settings and in the bar's own menu.
        var title: String {
            switch self {
            case .model: "Model"
            case .effort: "Effort"
            case .context: "Context"
            case .speed: "Writing Speed"
            case .prefill: "Reading Speed"
            case .modelMemory: "Model Memory"
            case .cpu: "CPU"
            case .gpu: "GPU"
            case .memory: "Memory"
            }
        }
        /// What the checkbox for it adds to the bar.
        var help: String {
            switch self {
            case .model: "The model that gave the newest reply"
            case .effort: "The reasoning effort of the newest reply, under a terminal. In the Chat view the field says it"
            case .context: "How much of the context window the conversation takes"
            case .speed: "Tokens the engine generates a second: live while the model writes, else as it usually is. Where the engine doesn't say it, \(appName) counts the words as they come, in the Chat view, and marks the figure with ≈"
            case .prefill: "Prompt tokens the engine reads a second (prefill): live while it reads, else as it usually is. Where the engine doesn't say it, \(appName) times it, in the Chat view, once a reply is over whose tokens the harness counts"
            case .modelMemory: "The memory the model takes, or its server where only that can be told"
            case .cpu: "How busy the Mac's processors are, all of them together"
            case .gpu: "How busy the Mac's graphics processor is, which runs the models"
            case .memory: "The Mac's memory in use, of all it has, coloured when macOS runs short of it"
            }
        }
        /// Which facts a narrow bar keeps longest, 0 first. What is plainly the chat's own comes first;
        /// then the Mac's memory and graphics processor, which say whether a model has room to work;
        /// and last the figures that seldom change or that the window says elsewhere.
        var rank: Int {
            switch self {
            case .model: 0
            case .context: 1
            case .speed: 2
            case .memory: 3
            case .gpu: 4
            case .effort: 5
            case .cpu: 6
            case .modelMemory: 7
            case .prefill: 8
            }
        }

        /// The list in the settings file: one name a line, in the bar's order. A name that is not one of
        /// these is passed over, and so is one that came before.
        static func read(_ text: String) -> [Kind] {
            var seen = Set<Kind>()
            return text.split(whereSeparator: \.isNewline)
                .compactMap { Kind(rawValue: $0.trimmingCharacters(in: .whitespaces)) }
                .filter { seen.insert($0).inserted }
        }
        static func written(_ kinds: [Kind]) -> String { kinds.map { $0.rawValue + "\n" }.joined() }
        /// The list with one kind turned on or off. One that is turned on goes where it belongs in the
        /// bar's own order: after the shown kinds that come before it there. The others keep their places.
        static func toggled(_ kinds: [Kind], _ kind: Kind, on: Bool) -> [Kind] {
            guard on else { return kinds.filter { $0 != kind } }
            guard !kinds.contains(kind), let position = allCases.firstIndex(of: kind) else { return kinds }
            let before = Set(allCases.prefix(position))
            let index = (kinds.lastIndex { before.contains($0) }).map { $0 + 1 } ?? 0
            var result = kinds
            result.insert(kind, at: index)
            return result
        }
    }
    let kind: Kind
    let text: String
    /// What a bar too narrow for `text` says instead, where there is a shorter way to say it. Nil: there is none.
    var short: String? = nil
    /// The figure alone, where `text` has more to it: a bar with less room says that before it leaves out a fact.
    var brief: String? = nil
    /// The word before the figure where it is not the usual one of its kind.
    var named: String? = nil
    /// What the number is, for whoever rests the pointer on it or has it read out.
    let help: String
    /// The number is of this moment and changes from one second to the next.
    var live = false
    /// For the Mac's memory: how hard macOS is pressed for it. For the context: `warning` once it is almost full.
    /// It gives the item a colour and a mark.
    var pressure = MemoryPressure.normal
    /// For the context: how much of the window it takes, from 0 to 1 and over, for the small bar after its text. Nil
    /// while the window or the count is not known.
    var fraction: Double? = nil
    var id: Kind { kind }
    /// A context that something has counted: what fills it can be shown.
    var counted: Bool { kind == .context && short != nil }
    /// The word before the figure in the bar, which says what is counted. Nil where the text says it: a name, "CPU 9%".
    var word: String? {
        switch kind {
        case .context: "Context"
        case .speed: "Writes"
        case .prefill: "Reads"
        case .modelMemory: named ?? "Model"
        case .memory: "Memory"
        case .effort: "Effort"
        case .model, .cpu, .gpu: nil
        }
    }
    /// What the bar says: "Context 52K of 256K", "Writes 58 tok/s", "Memory 38 of 64 GB".
    var said: String { [word, text].compactMap { $0 }.joined(separator: " ") }
    /// The same in a bar with less and less room: the figure alone, without its word, then in its short form.
    func said(tight: Bool, short: Bool, brief: Bool = false) -> String {
        if short { return self.short ?? text }
        // "low" alone says nothing.
        guard brief, let figure = self.brief else { return tight && kind != .effort ? text : said }
        return tight ? figure : [word, figure].compactMap { $0 }.joined(separator: " ")
    }
    /// Whether the bar draws the symbol. A fact whose words say what it is has none, so that the bar is a line of words
    /// and figures; a warning always has its mark.
    var marked: Bool { pressure != .normal || kind == .model }
    var symbol: String {
        switch kind {
        case .model: "cube"
        case .effort: "brain"
        // A context that is almost full has the mark of a warning, so that the colour is not all that says so.
        case .context: pressure == .normal ? "text.alignleft" : "exclamationmark.triangle.fill"
        case .speed: "speedometer"
        case .prefill: "tray.and.arrow.down"
        case .modelMemory: "memorychip"
        case .cpu: "cpu"
        case .gpu: "rectangle.split.3x3"
        // Each level has a shape of its own, so that the colour is not the only thing that tells them apart.
        case .memory: switch pressure {
            case .normal: "memorychip.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .critical: "exclamationmark.octagon.fill"
            }
        }
    }

    /// The Mac's load, the same for every chat. A figure that macOS does not give is left out, such as
    /// a graphics processor that does not report how busy it is. The memory is said by its whole name: the model's
    /// own is on the bar too.
    /// None of these counts as live: they always are of this moment, and standing out would say nothing.
    static func load(_ load: SystemLoad) -> [StatusItem] {
        var items: [StatusItem] = []
        if let cpu = load.cpu {
            items.append(StatusItem(kind: .cpu, text: "CPU \(cpu)%", help: "How busy the Mac's processors are, all of them together, over the last second"))
        }
        if let gpu = load.gpu {
            items.append(StatusItem(kind: .gpu, text: "GPU \(gpu)%", help: "How busy the Mac's graphics processor is, which runs the models"))
        }
        if let used = load.used, let total = load.total {
            let pressure = switch load.pressure {
            case .normal: ""
            case .warning: ". Memory pressure is high: macOS compresses and swaps memory to make room"
            case .critical: ". Memory pressure is critical: macOS is out of room and may stop apps"
            }
            items.append(StatusItem(kind: .memory, text: "\(used) of \(total) GB",
                                    help: "The Mac's memory in use, of all it has: wired, active and compressed" + pressure,
                                    pressure: load.pressure))
        }
        return items
    }
    /// The items in the order of `kinds`, without those it leaves out.
    static func arranged(_ items: [StatusItem], as kinds: [Kind]) -> [StatusItem] {
        kinds.compactMap { kind in items.first { $0.kind == kind } }
    }
    /// What a bar with room for `count` items keeps: the most telling, in their places.
    static func fitting(_ items: [StatusItem], count: Int) -> [StatusItem] {
        let kept = Set(items.map(\.kind).sorted { $0.rank < $1.rank }.prefix(count))
        return items.filter { kept.contains($0.kind) }
    }

    /// How much of the context window a conversation may take before the bar and the chat's row say that it is
    /// almost full. Past this a long reply or a large file can fill it, and compacting still has room to work.
    static let almostFull = 0.85
    /// The model oMLX lists for a chat: the one that gave the newest reply, else the one the chat was started with.
    static func model(launched: String, facts: ChatFacts?, catalog: Catalog) -> Model? {
        let said = facts?.model ?? ""
        // Claude Code can write the name in another case than oMLX lists it.
        return catalog.model(said) ?? catalog.models.first {
            !said.isEmpty && ($0.id.caseInsensitiveCompare(said) == .orderedSame || $0.alias.caseInsensitiveCompare(said) == .orderedSame)
        } ?? (said.isEmpty ? catalog.model(launched) : nil)
    }
    /// Whether the conversation takes most of the model's context window. False while either is not known.
    static func crowded(tokens: Int, limit: Int?) -> Bool {
        guard let limit, limit > 0, tokens > 0 else { return false }
        return Double(tokens) >= Double(limit) * almostFull
    }
    static func crowded(launched: String, facts: ChatFacts?, catalog: Catalog, usage: HookUsage? = nil) -> Bool {
        crowded(tokens: tokens(facts: facts, usage: usage), limit: model(launched: launched, facts: facts, catalog: catalog)?.limit)
    }
    /// What the conversation takes. The harness's hooks say it after every request, its records only after a reply.
    static func tokens(facts: ChatFacts?, usage: HookUsage?) -> Int {
        usage.flatMap { $0.context > 0 ? $0.context : nil } ?? facts?.tokens ?? 0
    }

    /// A context window as the bar says it: "128K" and "1M" for the sizes engines list, in K of 1,024 tokens as the
    /// bar's tokens, "200K" and "1M" for the round thousands a model's maker names, and the nearest K for the rest, as
    /// the part of a window that Codex fills.
    static func window(_ size: Int) -> String {
        if size % 1024 == 0 { return Catalog.size(size) }
        if size % 1_000_000 == 0 { return "\(size / 1_000_000)M" }
        if size % 1_000 == 0, size < 1_000_000 { return "\(size / 1_000)K" }
        if size >= 1_048_576 { return String(format: "%.1fM", Double(size) / 1_048_576) }
        return "\(Int((Double(size) / 1024).rounded()))K"
    }

    /// ". The chat has read 1.2M tokens and written 34K so far", where a harness's hooks counted them.
    static func totals(_ usage: HookUsage?) -> String {
        guard let usage, usage.input > 0 || usage.output > 0 else { return "" }
        return ". The chat has read \(Chat.size(usage.input)) tokens and written \(Chat.size(usage.output)) so far"
    }

    /// What the engine says of the chat's model at this moment, by any of its names.
    static func pace(launched: String, facts: ChatFacts?, catalog: Catalog, live: [String: Pace]) -> Pace? {
        let said = facts?.model ?? "", known = model(launched: launched, facts: facts, catalog: catalog)
        return known.flatMap { live[$0.id] ?? ($0.alias.isEmpty ? nil : live[$0.alias]) } ?? live[known?.id ?? (said.isEmpty ? launched : said)]
    }

    /// A context whose window is known and whose count is not. Only a new chat's is empty for certain, and has an empty
    /// meter; any other has the window alone until it is counted.
    struct Uncounted: Equatable {
        var window: Int
        var new: Bool
    }

    /// The facts about a chat, in the bar's own order.
    /// `launched` is the model the chat was started with. A reply names the model that answered,
    /// which is another one after `/model`. `live` holds what oMLX does at this moment, `recent` the
    /// speeds of the last hours, `typical` those of a week. `window` is the context window the harness counts against,
    /// where it says one, which stands over the one the engine lists for the model.
    /// `newest` is the speed of the chat's newest reply, where the app timed it itself, as in the Chat view: it stands over
    /// the usual ones, so that the bar and the line under that reply say one speed. `counted` is how fast the model writes by
    /// the app's own count, where the engine doesn't say it (`WritingPace`). `uncounted` is the window of a chat
    /// whose context nothing has counted yet, or since it was compacted.
    static func line(launched: String, facts: ChatFacts?, catalog: Catalog, live: [String: Pace] = [:],
                     recent: [String: Speed] = [:], typical: [String: Speed] = [:], usage: HookUsage? = nil,
                     window: Int? = nil, newest: Speed? = nil, counted: ChatTurnMeter.Counted? = nil, uncounted: Uncounted? = nil, server: Int? = nil) -> [StatusItem] {
        let said = facts?.model ?? ""
        let known = model(launched: launched, facts: facts, catalog: catalog)
        let name = known?.id ?? (said.isEmpty ? launched : said)
        var items: [StatusItem] = []
        if !name.isEmpty {
            items.append(StatusItem(kind: .model, text: name, help: said.isEmpty
                ? "The model this chat was started with" : "The model that gave the newest reply"))
        }
        if let facts, !facts.effort.isEmpty {
            items.append(StatusItem(kind: .effort, text: facts.effort, help: "Reasoning effort of the newest reply"))
        }
        let tokens = Self.tokens(facts: facts, usage: usage)
        if tokens > 0 {
            let window = window.flatMap { $0 > 0 ? $0 : nil } ?? known?.limit
            let limit = window.map { " of " + Self.window($0) } ?? ""
            let full = crowded(tokens: tokens, limit: window)
            // Without a window to count against, the number says what it is.
            items.append(StatusItem(kind: .context, text: Chat.size(tokens) + (limit.isEmpty ? " tokens" : limit), short: Chat.size(tokens),
                                    help: "Tokens the conversation takes"
                + (limit.isEmpty ? "" : ", of the model's context window")
                + (full ? ", which is almost full" : "") + totals(usage),
                pressure: full ? .warning : .normal,
                fraction: window.flatMap { $0 > 0 ? Double(tokens) / Double($0) : nil }))
        } else if let uncounted {
            items.append(StatusItem(kind: .context, text: Self.window(uncounted.window),
                                    help: "Tokens the model's context window holds. What the conversation takes of it is said "
                                        + (uncounted.new ? "with the first reply" : "with the next reply"),
                                    fraction: uncounted.new ? 0 : nil))
        }
        // oMLX files its numbers under the name it was asked by.
        func speed(_ speeds: [String: Speed]) -> Speed? {
            guard let known else { return speeds[name] }
            return speeds[known.id] ?? (known.alias.isEmpty ? nil : speeds[known.alias])
        }
        // While the model works, each number is what oMLX measures right now. One that is not being
        // measured keeps what it usually is, so the line holds its shape between a prompt and its reply.
        let now = pace(launched: launched, facts: facts, catalog: catalog, live: live)
        let fresh = speed(recent), usual = fresh ?? speed(typical)
        let measured = newest.map { Speed(generation: $0.generation, prompt: $0.prompt ?? usual?.prompt, about: $0.about) } ?? usual
        let span = newest != nil ? "with the newest reply" : fresh != nil ? "in the last hours" : "over the last 7 days"
        // An estimate says whose it is.
        let ours = " Shellstar counts them as the words come, as \(catalog.engine) doesn't say"
        if let now, now.generation > 0 {
            items.append(StatusItem(kind: .speed, text: Speed.rounded(now.generation) + " tok/s",
                                    help: "Tokens generated a second right now, over every reply the model is writing", live: true))
        } else if let counted, counted.now || measured == nil {
            // What it wrote at a moment ago stays while a tool runs, where nothing better is known: the line holds its shape.
            items.append(StatusItem(kind: .speed, text: counted.speed.text, help: "About how many tokens the model writes a second "
                + (counted.now ? "right now." : "in this turn.") + ours, live: counted.now))
        } else if let measured {
            items.append(StatusItem(kind: .speed, text: measured.text, help: measured.about ? "About how many tokens the model wrote a second \(span)." + ours
                : "Tokens generated a second, as \(newest == nil ? catalog.engine : "Shellstar") measured \(span)"))
        }
        if let now, now.prompt > 0 {
            items.append(StatusItem(kind: .prefill, text: Speed.rounded(now.prompt) + " tok/s",
                                    help: "Prompt tokens read a second right now (prefill)", live: true))
        } else if let prompt = measured?.prompt {
            items.append(StatusItem(kind: .prefill, text: Speed.rounded(prompt) + " tok/s",
                                    help: "Prompt tokens read a second (prefill), not counting what the cache held"))
        }
        if let item = memory(known, in: catalog, server: server) { items.append(item) }
        return items
    }

    /// What the chat's model takes, as far as it is known: the engine's own figure for it, or what its server was measured to
    /// take, which is all its models' together and is called the server's.
    static func memory(_ known: Model?, in catalog: Catalog, server: Int? = nil) -> StatusItem? {
        if let known, let host = known.remote {
            return StatusItem(kind: .modelMemory, text: Model.elsewhere,
                              help: "\(catalog.engine) sends what this model is asked to \(host). It takes no memory of this Mac")
        }
        let own = known.map { $0.loaded ? catalog.memory($0) : "" } ?? ""
        // An endpoint's list has a model's weights at the most, and a chat on another engine than the window's has no list.
        // Ollama's says what each model takes: one that isn't loaded takes nothing, whatever else its server holds.
        if let server, known.map(catalog.weighs) ?? true {
            return StatusItem(kind: .modelMemory, text: Catalog.bytes(server), named: "Server",
                              help: "Memory the server takes on this Mac with all it has loaded, contexts too"
                                + (own.isEmpty ? "" : ". This model's weights are \(own) of it"))
        }
        guard let known, !own.isEmpty else { return nil }
        if catalog.weighs(known) {
            return StatusItem(kind: .modelMemory, text: own,
                              help: "The size of the model's weights. Its context takes memory on top, which the server doesn't say")
        }
        guard catalog.ceiling == nil else {
            return StatusItem(kind: .modelMemory, text: own, help: "Memory the model takes, of what \(catalog.engine) allows its models")
        }
        // Without a limit to set it against: how much of it the graphics processor doesn't have, and what the other loaded models take.
        let together = catalog.together.map(Catalog.bytes)
        let more = [known.outside.map { "\($0)% on CPU" }, together.map { "all models \($0)" }].compactMap { $0 }
        return StatusItem(kind: .modelMemory, text: ([own] + more).joined(separator: ", "), brief: more.isEmpty ? nil : own,
                          help: "Memory the model takes, as \(catalog.engine) counts it"
                            + (known.outside.map { ". \($0)% of it is on the processor, not in graphics memory, which is slower" } ?? "")
                            + (together.map { ". All models \(catalog.engine) has loaded take \($0)" } ?? "")
                            + (server.map { ". Measured on this Mac, its server takes \(Catalog.bytes($0)) now" } ?? ""))
    }
}
