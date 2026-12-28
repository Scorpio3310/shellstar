import Foundation
import Synchronization

/// How full a chat's context is and what fills it, for Claude Code's and Codex's conversations. The total is always the
/// harness's own count of its newest request to the model. What fills it is Claude Code's own count where it can be had
/// (`claudeCode`), and otherwise an estimate from the conversation's file (`ContextTally`): what the file holds is
/// counted in characters, the part that does not grow with the conversation, the system prompt and the tools, is what
/// the conversation's first request took beyond its first prompt, and the rest of the total is shared between the
/// messages and the tool results in proportion to their characters. Every estimated part says so.
struct ContextReport: Equatable, Sendable {
    /// What a part of the context holds, in the order a harness fills the context.
    enum Kind: CaseIterable, Sendable {
        case systemPrompt, systemTools, mcpTools, memoryFiles, skills, messages, toolResults
        /// What is not counted apart. In an estimate, the rest that the system prompt and the tools take, together.
        case other
        /// What is left of the window.
        case freeSpace
        /// The room that Claude Code keeps for compacting the conversation: it compacts before the window is full.
        case autoCompactBuffer

        var title: String {
            switch self {
            case .systemPrompt: "System prompt"
            case .systemTools: "System tools"
            case .mcpTools: "MCP tools"
            case .memoryFiles: "Memory files"
            case .skills: "Skills"
            case .messages: "Messages"
            case .toolResults: "Tool results"
            case .other: "Other"
            case .freeSpace: "Free space"
            case .autoCompactBuffer: "Auto-compact buffer"
            }
        }
        /// Taken by the conversation, rather than left free or kept back.
        var used: Bool { self != .freeSpace && self != .autoCompactBuffer }
    }

    /// One part of the context.
    struct Part: Equatable, Sendable {
        var kind: Kind
        var tokens: Int
        /// Counted by the harness or worked out from its counts alone. False for an estimate.
        var exact: Bool
        /// The other kinds this part holds, where they could not be told apart: an estimate's rest holds the system
        /// prompt, the tools and the skills together.
        var includes: [Kind] = []
        /// What it is made of, where that is known: the memory files by their paths, the MCP tools by their servers and
        /// the skills by their names, largest first, and the messages as the tool calls, the model's replies and the
        /// person's prompts, in that order.
        var items: [Item] = []
    }
    struct Item: Equatable, Sendable {
        var name: String
        var tokens: Int
        /// How many there are of it, where it says: an MCP server's tools, or the tool calls.
        var count: Int? = nil
    }
    /// The names of the messages' items, in their order.
    static let toolCalls = "Tool calls", assistant = "Assistant", user = "User", summary = "Kept from earlier", thinking = "Thinking"
    /// Where the figures come from.
    enum Source: Sendable {
        /// Claude Code's own count, as `/context` gives it: in the Chat view its answer to `get_context_usage`. Every
        /// part is exact.
        case claudeCode
        /// Claude Code's transcript. The total is Claude Code's own count; the parts are estimates.
        case claudeTranscript
        /// Codex's rollout file. The total and the window are Codex's own counts; the parts are estimates.
        case codexRollout
        /// Claude Code's own last count while a turn works: its system prompt, tools, skills and memory files, and the
        /// messages as what the newest total has beside them (see `grown`).
        case grown
        /// The app's own estimate from what it has of the chat (`ContextWeight`). The total is the harness's own count.
        case chat
        /// The harness's own count of its newest request, with nothing on what fills it: a chat whose text the app does
        /// not have, or whose file has not been read yet.
        case total
    }

    /// Tokens the conversation takes: what its newest request to the model took.
    var total: Int
    /// The model's context window, where it is known: Codex's own, else the one the app knows for the chat's model.
    var window: Int?
    /// The harness itself said the window, rather than the app's list of the engine's models.
    var harnessWindow = false
    /// What fills the context and what is left of the window, in the order the harness fills it. A part the conversation
    /// takes is left out when it takes no tokens; the free space and the buffer for compacting stay at none, for a full
    /// window says so.
    var categories: [Part]
    var source: Source
    /// When the harness counted the total.
    var measuredAt: Date
    /// Where Claude Code begins compacting the conversation by itself, in tokens: where its own count says, or where its
    /// rule puts it for the window (`claudeCompaction`). Nil while it is off or not known, and for Codex.
    var compactsAt: Int? = nil
    /// The part of the window the harness fills, where it says one smaller than the model's window: Codex keeps the rest
    /// of it to itself (see `codexWindow`).
    var usable: Int? = nil
    /// The larger window the harness counts against, where the engine holds the model to a smaller one, `window` (see
    /// `capped`). Nil where there was none larger.
    var claimed: Int? = nil
    /// When the parts beside the messages were counted, where the total is newer than they are (`grown`).
    var countedAt: Date? = nil
    /// Nobody counted what the system prompt and the tools take in this chat (`ContextBase.guess`).
    var doubt: ContextBase.Doubt?
    var guessed: Bool { doubt != nil }
    /// What the harness's records tell of the system prompt, the tools and the memory files, where so much came with the first message that
    /// it is not sure (see `settled`).
    var unsure: ContextBase?

    /// Every part is counted, none estimated.
    var exact: Bool { categories.allSatisfy(\.exact) }
    /// How much of the window the conversation takes, from 0 to 1 and over. Nil while the window is not known.
    var fraction: Double? {
        guard let window, window > 0 else { return nil }
        return Double(total) / Double(window)
    }
    /// The context is almost full, as the status bar says it (see `StatusItem.almostFull`).
    var crowded: Bool { StatusItem.crowded(tokens: total, limit: window) }
    /// The tokens of one kind, whichever parts hold it as their own.
    func tokens(_ kind: Kind) -> Int { categories.reduce(0) { $0 + ($1.kind == kind ? $1.tokens : 0) } }
}

extension ContextReport {
    /// Characters a token, roughly, for prose and code alike. Only the estimates use it: the totals are counted by the model.
    static let charactersPerToken = 4
    static func tokens(characters: Int) -> Int { characters > 0 ? (characters - 1) / charactersPerToken + 1 : 0 }

    /// An estimate around an exact total. `fixed` is the part of the total that does not grow with the conversation: the
    /// system prompt, the tools and the memory files. `memory` is what the memory files are thought to take of it, and
    /// `rest` the kinds that the remainder of it holds. The remainder of the total is the conversation, shared between
    /// its messages and its tool results in proportion to their characters, so that the parts add up to the total.
    /// `talk` says what the messages are made of, for their items.
    static func estimate(total: Int, window: Int?, fixed: Int, memory: [Item], messages: Int, results: Int,
                         rest: [Kind], source: Source, at: Date, talk: Talk? = nil, harnessWindow: Bool = false) -> ContextReport {
        let total = max(0, total), fixed = min(max(0, fixed), total)
        let remembered = min(memory.reduce(0) { $0 + $1.tokens }, fixed)
        let conversation = total - fixed, shared = max(0, messages) + max(0, results)
        let answered = shared == 0 ? 0 : Int((Double(conversation) * Double(max(0, results)) / Double(shared)).rounded())
        var parts = [
            Part(kind: .other, tokens: fixed - remembered, exact: false, includes: rest),
            Part(kind: .memoryFiles, tokens: remembered, exact: false, items: memory.sorted { $0.tokens > $1.tokens }),
            Part(kind: .messages, tokens: conversation - answered, exact: false, items: talk.map { items(conversation - answered, $0) } ?? []),
            Part(kind: .toolResults, tokens: answered, exact: false),
        ]
        // What is left of the window is the model's own count taken from the window: no estimate.
        if let window, window > 0 { parts.append(Part(kind: .freeSpace, tokens: max(0, window - total), exact: true)) }
        return ContextReport(total: total, window: window, harnessWindow: harnessWindow && window != nil, categories: arranged(parts),
                             source: source, measuredAt: at)
    }
    /// What the messages' characters are, as the conversation's file holds them: the person's prompts, the model's
    /// replies and its tool calls, and how many calls.
    struct Talk: Equatable, Sendable {
        var user = 0, assistant = 0, calls = 0, count = 0
        /// What was kept of the conversation from before it was compacted.
        var summary = 0
        var characters: Int { user + assistant + calls + summary }
    }
    /// The messages' tokens shared between their tool calls, the model's replies and the person's prompts by their
    /// characters, so that the items add up to the part. None when there is nothing to share.
    static func items(_ tokens: Int, _ talk: Talk) -> [Item] {
        guard tokens > 0, talk.characters > 0 else { return [] }
        func share(_ characters: Int) -> Int { Int((Double(tokens) * Double(characters) / Double(talk.characters)).rounded()) }
        let calls = min(share(talk.calls), tokens), assistant = min(share(talk.assistant), tokens - calls)
        let summary = min(share(talk.summary), tokens - calls - assistant)
        return [Item(name: Self.summary, tokens: summary), Item(name: toolCalls, tokens: calls, count: talk.count), Item(name: Self.assistant, tokens: assistant),
                Item(name: user, tokens: tokens - calls - assistant - summary)].filter { $0.tokens > 0 || ($0.name == toolCalls && talk.count > 0) }
    }
    /// The harness's own count alone: Chat mode's engine says the total and the window, and nothing of what fills it.
    static func total(_ total: Int, window: Int?, harnessWindow: Bool = false, at: Date) -> ContextReport? {
        guard total > 0 else { return nil }
        let free = window.flatMap { $0 > 0 ? [Part(kind: .freeSpace, tokens: max(0, $0 - total), exact: true)] : nil } ?? []
        return ContextReport(total: total, window: window.flatMap { $0 > 0 ? $0 : nil }, harnessWindow: harnessWindow && window != nil,
                             categories: arranged(free), source: .total, measuredAt: at)
    }

    /// Claude Code's own count, one category at a time, by the name `/context` shows (`System prompt`) or by its id in
    /// the Agent SDK's `getContextUsage()` (`system_prompt`). Every part is exact. `toolResults` is what of the messages
    /// were tool results, where the count says it. `window` is Claude Code's, else the free space and the buffer added
    /// to what is used. `servers` are the MCP tools by their servers and `memory` the memory files by their paths, where
    /// the count lists them. Nil when nothing is used.
    static func claudeCode(_ counted: [(name: String, tokens: Int)], window: Int? = nil, toolResults: Int? = nil,
                           servers: [Item] = [], memory: [Item] = [], at: Date) -> ContextReport? {
        var tokens: [Kind: Int] = [:]
        for (name, count) in counted where count > 0 {
            guard let kind = kind(claude: name) else { continue }
            tokens[kind, default: 0] += count
        }
        if let results = toolResults, results > 0, let messages = tokens[.messages] {
            tokens[.toolResults, default: 0] += min(results, messages)
            tokens[.messages] = messages - min(results, messages)
        }
        let total = tokens.reduce(0) { $0 + ($1.key.used ? $1.value : 0) }
        guard total > 0 else { return nil }
        let kept = tokens[.freeSpace] != nil || tokens[.autoCompactBuffer] != nil
        let listed: [Kind: [Item]] = [.mcpTools: servers, .memoryFiles: memory]
        let parts = tokens.map { Part(kind: $0.key, tokens: $0.value, exact: true,
                                      items: (listed[$0.key] ?? []).filter { $0.tokens > 0 }.sorted { $0.tokens > $1.tokens }) }
        let whole = window ?? (kept ? tokens.values.reduce(0, +) : nil)
        // Compacting begins where the buffer does.
        let point = tokens[.autoCompactBuffer].flatMap { buffer in whole.map { $0 - buffer } }
        return ContextReport(total: total, window: whole, harnessWindow: whole != nil, categories: arranged(parts),
                             source: .claudeCode, measuredAt: at, compactsAt: point)
    }
    /// Claude Code's own count in the Chat view: its answer to the `get_context_usage` request, the parts /context shows.
    /// Every part is exact. The answer's parts leave the messages out, and its total with them: the messages are the
    /// sum of their breakdown (tool results, tool calls, the model's replies and the person's prompts, without what
    /// Claude Code adds to them itself), and the total is the answer's and theirs together, as /context says it. Where
    /// Claude Code counts the messages among its parts, as it does once a request has been answered, those are taken as
    /// they are, with what its total holds beyond its parts. The tools whose definitions wait until they are looked for
    /// take nothing of the context and are left out. The buffer kept for compacting and what is free take the rest of the
    /// window, so that every part adds up to it. Nil when nothing is used.
    static func claudeCode(_ usage: ClaudeStreamContextUsage, at: Date) -> ContextReport? {
        let talk = usage.messages
        let said = usage.parts.filter { kind(claude: $0.id) == .messages }.reduce(0) { $0 + max(0, $1.tokens) }
        var conversation = said > 0 ? said : talk?.total ?? 0
        var total = usage.total + (said > 0 ? 0 : conversation)
        guard total > 0 else { return nil }
        let window = usage.window > 0 ? usage.window : nil
        // The MCP tools by their servers: the server a tool names, else the one its name holds (`mcp__server__tool`).
        var servers: [String: Item] = [:]
        for tool in usage.mcpTools {
            let named = tool.name.components(separatedBy: "__")
            let server = tool.source ?? (named.count > 2 && named[0] == "mcp" ? named[1] : "MCP")
            var item = servers[server] ?? Item(name: server, tokens: 0, count: 0)
            item.tokens += tool.tokens
            item.count = (item.count ?? 0) + 1
            servers[server] = item
        }
        let listed: [Kind: [Item]] = [
            .mcpTools: Array(servers.values),
            .memoryFiles: usage.memoryFiles.map { Item(name: $0.name, tokens: $0.tokens) },
            .skills: usage.skills.map { Item(name: $0.name, tokens: $0.tokens) },
        ]
        var tokens: [Kind: Int] = [:]
        for part in usage.parts where part.tokens > 0 && part.kind != "deferred" {
            guard let kind = kind(claude: part.id), ![.messages, .toolResults, .freeSpace].contains(kind) else { continue }
            tokens[kind, default: 0] += part.tokens
        }
        // Past its auto-compact point Claude Code's parts stop at the point, while its total, the model's own count of the
        // newest request, goes on: the rest of it is messages its parts leave out (Claude Code 2.1.353 says 111,553 of
        // 131,072 with parts of 98,072, its point). They go back to the messages, so that the parts add up to the total.
        let buffer = tokens.removeValue(forKey: .autoCompactBuffer) ?? 0
        let counted = tokens.values.reduce(0, +) + conversation
        if total > counted { conversation += total - counted } else { total = counted }
        var parts = tokens.map { Part(kind: $0.key, tokens: $0.value, exact: true,
                                      items: (listed[$0.key] ?? []).filter { $0.tokens > 0 }.sorted { $0.tokens > $1.tokens }) }
        // The messages: their tool results apart, and the rest as the tool calls, the replies and the prompts.
        let results = min(talk?.toolResults ?? 0, conversation), rest = conversation - results
        var items: [Item] = []
        if let talk {
            let calls = min(talk.toolCalls, rest), assistant = min(talk.assistant, rest - calls)
            items = [Item(name: toolCalls, tokens: calls), Item(name: Self.assistant, tokens: assistant),
                     Item(name: user, tokens: rest - calls - assistant)].filter { $0.tokens > 0 }
        }
        parts += [Part(kind: .messages, tokens: rest, exact: true, items: items), Part(kind: .toolResults, tokens: results, exact: true)]
        // The buffer and the free space share what the conversation leaves of the window, so that the parts, the buffer
        // and the free space add up to it: past the point the buffer is what is left, and nothing is free.
        let left = window.map { max(0, $0 - total) }
        if buffer > 0 { parts.append(Part(kind: .autoCompactBuffer, tokens: left.map { min(buffer, $0) } ?? buffer, exact: true)) }
        if let left { parts.append(Part(kind: .freeSpace, tokens: max(0, left - buffer), exact: true)) }
        // Where it compacts, as Claude Code says it, while its count keeps the buffer apart.
        let point = buffer > 0 ? usage.compactsAt ?? window.map { $0 - buffer } : nil
        return ContextReport(total: total, window: window, harnessWindow: window != nil, categories: arranged(parts),
                             source: .claudeCode, measuredAt: at, compactsAt: point)
    }
    /// The report with the room Claude Code keeps at the window's end for compacting, from `threshold` on, taken from
    /// what is free: the conversation may have taken some of it already. `exact` when Claude Code said the point itself,
    /// rather than its rule giving it. The same report where the window is not known or the point is not in it, and for
    /// Claude Code's own count, which says its buffer itself.
    func compacting(at threshold: Int, exact: Bool) -> ContextReport {
        guard source != .claudeCode, let window, threshold > 0, threshold < window else { return self }
        let left = max(0, window - total), buffer = window - threshold
        var next = self
        next.categories = Self.arranged(categories.filter { $0.kind.used } + [
            Part(kind: .freeSpace, tokens: max(0, left - buffer), exact: exact),
            Part(kind: .autoCompactBuffer, tokens: min(buffer, left), exact: exact),
        ])
        next.compactsAt = threshold
        return next
    }
    /// The report against the window the engine holds the model to, where that is smaller than the one the harness or the
    /// list counts against: oMLX refuses a prompt past its `max_context_window`, and Ollama runs a model at its own
    /// `num_ctx`. The free space and the room kept for compacting are of that window, and a compacting point past it goes:
    /// the engine refuses before the harness would compact. `claimed` keeps the larger window. Unchanged where the
    /// engine's is not smaller, or not known.
    func capped(at limit: Int?) -> ContextReport {
        guard let limit, limit > 0, let window, limit < window else { return self }
        var next = self
        next.window = limit
        next.claimed = claimed ?? window
        next.harnessWindow = false
        if let usable, usable > limit { next.usable = nil }
        let point = compactsAt.flatMap { $0 < limit ? $0 : nil }
        next.compactsAt = point
        let room = categories.filter { !$0.kind.used }
        guard !room.isEmpty else { return next }
        let left = max(0, limit - total), buffer = point.map { limit - $0 } ?? 0, exact = room.allSatisfy(\.exact)
        next.categories = Self.arranged(categories.filter(\.kind.used)
            + [Part(kind: .freeSpace, tokens: max(0, left - buffer), exact: exact)]
            + (point == nil ? [] : [Part(kind: .autoCompactBuffer, tokens: min(buffer, left), exact: exact)]))
        return next
    }

    /// Where Claude Code begins compacting by itself in a window, by its rule, for when nothing it said is known: it keeps
    /// 13,000 tokens and room for the summary, its replies' longest up to 20,000, at the window's end. Claude Code 2.1.353
    /// keeps 33,000 of 131,072 and of 1,000,000, 29,000 with replies of 16,000 at most, and 21,000 with 8,000. The
    /// replies' longest is the one the app gives an engine's chats (`EngineRun.output`), and Claude Code's own 32,000
    /// gives the same room. Nil where that leaves nothing.
    static func claudeCompaction(window: Int) -> Int? {
        let point = window - 13_000 - min(EngineRun.output(window), 20_000)
        return point > 0 ? point : nil
    }
    /// The window a Codex chat's context is counted against, from the one the engine lists for the model (`listed`) and
    /// Codex's own (`own`). Codex fills only part of the model's window, 95% of it (its `effective_context_window_percent`),
    /// and says that part: 124,518 of 131,072. Where its window is that part of the listed one, the model's window stands,
    /// as in the status bar, and Codex's part is said apart (`usable`). Any other window of Codex's is the one it was
    /// given, and stands. `harness` when the window is the one Codex said.
    static func codexWindow(own: Int?, listed: Int?) -> (window: Int?, usable: Int?, harness: Bool) {
        let own = own.flatMap { $0 > 0 ? $0.asTokens : nil }, listed = listed.flatMap { $0 > 0 ? $0.asTokens : nil }
        guard let own else { return (listed, nil, false) }
        guard let listed, own < listed, abs(own - listed * codexShare / 100) <= 1 else { return (own, nil, true) }
        return (listed, own, false)
    }
    /// The share of the model's window, in percent, that Codex fills.
    static let codexShare = 95
    /// A category of Claude Code's count, by its name or its id. Nil for one that is not in the context: the tools whose
    /// definitions Claude Code holds back until they are looked for. One that is not known here is `other`.
    static func kind(claude name: String) -> Kind? {
        let words = name.lowercased().replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .split(separator: " ").joined(separator: " ")
        if words.contains("deferred") { return nil }
        switch words {
        case "system prompt": return .systemPrompt
        case "system tools": return .systemTools
        case "mcp tools", "mcp instructions": return .mcpTools
        case "memory files", "memory": return .memoryFiles
        case "skills": return .skills
        case "messages": return .messages
        case "tool results": return .toolResults
        case "free space": return .freeSpace
        case "autocompact buffer", "auto compact buffer", "compact buffer": return .autoCompactBuffer
        default: return .other
        }
    }

    /// The parts in the order the harness fills the context, a part that holds several kinds where the first of them
    /// goes, without the parts of no tokens.
    static func arranged(_ parts: [Part]) -> [Part] {
        func place(_ part: Part) -> Int {
            (part.includes + [part.kind]).compactMap { Kind.allCases.firstIndex(of: $0) }.min() ?? Kind.allCases.count
        }
        return parts.filter { $0.tokens > 0 || !$0.kind.used }.sorted { place($0) < place($1) }
    }
}

/// What a conversation's file has said so far, kept between reads so that each read goes on where the last one stopped:
/// a file is read from its start once, and again only when it was replaced or cut short. Claude Code writes its
/// transcript and Codex its rollout one record a line, and only adds to them. Of each record only its kind, the length
/// of its text and its token counts are kept, and the path of the AGENTS.md that Codex names: no text.
struct ContextTally: Sendable {
    enum Harness: Sendable { case claude, codex }
    let harness: Harness
    /// The file that was read, by its number on its volume, and how far: to the end of its last whole line.
    private(set) var file: UInt64 = 0
    private(set) var offset: UInt64 = 0
    /// How large the file was, and when it changed, at the last read.
    private var seen: UInt64 = 0
    private var stamp: Date?
    /// Characters since the conversation began or was last compacted: of the messages and the tool calls, what of them
    /// is whose, of the tool results, and of the memory files where the file holds them (Codex's AGENTS.md).
    private var messages = 0, results = 0, memory = 0
    private var talk = ContextReport.Talk()
    /// Codex's AGENTS.md as it keeps it with the conversation, for a rollout without the message that carries it.
    private var instructions = 0
    private var memoryName = "AGENTS.md"
    /// The newest request to the model, and what the file held before its reply.
    private var newest: Request?
    /// What the counts tell apart: what a request took beyond what the file held, the system prompt and the tools, and for Claude Code the
    /// memory files, and what of the model's thinking is in it.
    private var ledger = ContextLedger()
    /// Characters of the newest reply: its words and calls, its thinking, and what its calls gave back, which is not sent yet. And of
    /// the thinking of the replies before it, in this turn and in the turns before.
    private var said = 0, thought = 0, unsent = 0, turnThought = 0, pastThought = 0
    /// The newest reply has been answered, by its calls or the person: what the model writes next is another. The person wrote since the
    /// newest count.
    private var answered = true, wrote = false
    /// How often the person wrote since the conversation began.
    private var asks = 0
    /// Something went along with the person's messages whose size nobody says: a picture, or a file that is no text.
    private var blind = false
    /// Codex: nothing has been asked of the model since the conversation was compacted. What it counts until then is its own estimate, without the tools.
    private var uncounted = false
    /// Codex: the newest reply as it was when its tokens were noted, before what its calls gave back (`token_usage_record`).
    private var noted: (total: Int, request: Request, count: ContextLedger.Count)?
    /// The reply that Claude Code's newest records are of. It writes a record for each part of a reply.
    private var reply: String?
    private var replying = false

    struct Request: Sendable {
        var total: Int
        /// Codex: the window it holds the conversation against.
        var window: Int?
        var at: Date?
        var messages: Int, results: Int, memory: Int
        var talk = ContextReport.Talk()
    }

    init(_ harness: Harness) { self.harness = harness }

    /// The longest record that is read. A longer one is passed over: its characters are not counted.
    static let longest = 32 << 20

    /// Reads what the file gained since the last read. True when it ended at least one more line.
    mutating func read(_ url: URL) -> Bool {
        guard let values = try? fm.attributesOfItem(atPath: url.path), let size = (values[.size] as? NSNumber)?.uint64Value,
              let number = (values[.systemFileNumber] as? NSNumber)?.uint64Value else { return false }
        let time = values[.modificationDate] as? Date
        // Another file under the name, or one that was cut short, is read from its start.
        if number != file || size < offset {
            self = ContextTally(harness)
            file = number
        }
        guard size > offset, size != seen || time != stamp else { return false }
        seen = size
        stamp = time
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil else { return false }
        var line = Data(), start = offset, base = offset, overlong = false
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            var from = chunk.startIndex
            while let end = chunk[from...].firstIndex(of: 0x0A) {
                if !overlong {
                    line.append(chunk[from ..< end])
                    take(line)
                }
                line.removeAll(keepingCapacity: true)
                overlong = false
                start = base + UInt64(end - chunk.startIndex) + 1
                from = end + 1
            }
            if !overlong {
                line.append(chunk[from...])
                if line.count > Self.longest { overlong = true; line = Data() }
            }
            base += UInt64(chunk.count)
        }
        // A line that is still being written is read again once it ends.
        let advanced = start > offset
        offset = start
        return advanced
    }

    // MARK: The records

    private static let claudeKinds = [#""type":"user""#, #""type":"assistant""#, "compact_boundary"].map { Data($0.utf8) }
    /// What the person named with @ in a message has a record of its own, among those of Claude Code's own notes.
    private static let attached = Data(#""type":"attachment""#.utf8), named = ["file", "directory", "mcp_resource"].map { Data(#""type":"\#($0)""#.utf8) }
    private static let codexKinds = [#""type":"response_item""#, #""type":"token_count""#, #""type":"token_usage_record""#, #""type":"compacted""#,
                                     #""type":"session_meta""#].map { Data($0.utf8) }

    private mutating func take(_ line: Data) {
        // Most records are of no interest, and some are large: only those that may be are decoded.
        let kinds = harness == .claude ? Self.claudeKinds : Self.codexKinds
        guard kinds.contains(where: { line.range(of: $0) != nil })
                || harness == .claude && line.range(of: Self.attached) != nil && Self.named.contains(where: { line.range(of: $0) != nil }),
              let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        switch harness {
        case .claude: claude(record)
        case .codex: codex(record)
        }
    }
    private mutating func compacted() {
        messages = 0
        talk = ContextReport.Talk()
        results = 0
        memory = 0
        newest = nil
        // The system prompt and the tools stay what the first request told.
        ledger.restart()
        uncounted = true
        (said, thought, unsent, turnThought, pastThought) = (0, 0, 0, 0, 0)
        (answered, wrote, blind) = (true, false, false)
        noted = nil
        reply = nil
        replying = false
    }
    /// The model writes: after an answer it is another reply.
    private mutating func writes() {
        uncounted = false
        guard answered else { return }
        turnThought += thought
        (said, thought, unsent, answered) = (0, 0, 0, false)
    }
    /// The person writes: another turn. `note`: what Claude Code says in the person's place, as of a picture.
    private mutating func asked(note: Bool = false) {
        if !note { asks += 1 }
        pastThought += turnThought + thought
        (said, thought, unsent, turnThought) = (0, 0, 0, 0)
        (answered, wrote) = (true, true)
    }
    private func count(_ context: Int, prompt: Int, memory: Int = 0, reasoning: Int? = nil) -> ContextLedger.Count {
        let tokens = ContextReport.tokens
        return .init(context: context, prompt: prompt, text: tokens(messages + results + memory - said - unsent), reply: tokens(said), thought: tokens(thought),
                     turn: tokens(turnThought), past: tokens(pastThought), said: reasoning, fresh: wrote, blind: blind, begins: asks == 1)
    }

    /// One record of Claude Code's transcript. A helper's records (`isSidechain`) are not the conversation's, nor are
    /// Claude Code's own notes in place of a reply (a model such as `<synthetic>`). Thinking is left out: what a model
    /// thought in earlier turns is not sent to it again.
    private mutating func claude(_ record: [String: Any]) {
        guard record["isSidechain"] as? Bool != true else { return }
        switch record["type"] as? String {
        case "system":
            if record["subtype"] as? String == "compact_boundary" { compacted() }
        case "user":
            replying = false
            let content = (record["message"] as? [String: Any])?["content"], note = record["isMeta"] as? Bool == true
            if let text = content as? String { asked(note: note); said(user: ContextMeasure.length(text)) }
            for block in content as? [[String: Any]] ?? [] {
                switch block["type"] as? String {
                case "text": asked(note: note); said(user: Self.characters(block["text"]))
                case "image", "document": blind = true
                case "tool_result": answered = true; results += Self.characters(block["content"])
                default: break
                }
            }
        case "attachment":
            guard let sent = record["attachment"] as? [String: Any] else { return }
            switch sent["type"] as? String {
            case "file":
                let content = sent["content"] as? [String: Any], file = content?["file"] as? [String: Any]
                guard content?["type"] as? String == "text", let text = file?["content"] as? String else { blind = true; return }
                said(user: ContextMeasure.length(Self.numbered(text, from: (file?["startLine"] as? NSNumber)?.intValue ?? 1)))
            case "directory": said(user: Self.characters(sent["content"]))
            case "mcp_resource": blind = true
            default: break
            }
        case "assistant":
            guard let message = record["message"] as? [String: Any], let model = message["model"] as? String,
                  !model.hasPrefix("<") else { return }
            let id = message["id"] as? String
            let fresh = id.map { $0 != reply } ?? !replying
            if fresh, let usage = message["usage"] as? [String: Any] {
                // What the request took is what the model read: the input, and what the cache held or was given.
                let total = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
                    .reduce(0) { $0 + (HookEvents.count(usage[$1]) ?? 0) }
                if total > 0 {
                    answered = true
                    writes()
                    newest = Request(total: total, at: Self.moment(record["timestamp"]), messages: messages, results: results, memory: 0, talk: talk)
                    // Its count is the prompt's alone, before anything of the reply.
                    ledger.take(count(total, prompt: total))
                    wrote = false
                    reply = id
                }
            }
            replying = true
            for block in message["content"] as? [[String: Any]] ?? [] {
                switch block["type"] as? String {
                case "text": said(assistant: Self.characters(block["text"]))
                case "tool_use": called(Self.characters(block["name"]) + Self.encoded(block["input"]))
                case "thinking": thought += Self.characters(block["thinking"])
                default: break
                }
            }
        default: break
        }
    }

    /// One line of Codex's rollout. Of the messages only the person's and the model's count: the developer messages are
    /// Codex's own instructions, with the system prompt, and so is its note of the folder and the sandbox. Reasoning is
    /// encrypted and cannot be counted.
    private mutating func codex(_ record: [String: Any]) {
        let payload = record["payload"] as? [String: Any] ?? [:]
        switch record["type"] as? String {
        case "session_meta": instructions = Self.characters(payload["instructions"])
        case "response_item": item(payload)
        case "compacted":
            compacted()
            // The history the summary replaced the conversation with, where Codex keeps it, else the summary.
            if let history = payload["replacement_history"] as? [[String: Any]] {
                for entry in history { item(entry) }
            } else {
                said(user: Self.characters(payload["message"]))
            }
        case "event_msg":
            guard payload["type"] as? String == "token_count", let info = payload["info"] as? [String: Any],
                  let last = info["last_token_usage"] as? [String: Any] else { return }
            // The newest request's own count, not the conversation's sum over all its requests.
            let total = HookEvents.count(last["total_tokens"])
                ?? (HookEvents.count(last["input_tokens"]) ?? 0) + (HookEvents.count(last["output_tokens"]) ?? 0)
            guard total > 0, !uncounted else { return }
            // It may come after what the reply's calls gave back: what the file held as the tokens were noted is what was counted.
            var (request, counted) = noted.flatMap { $0.total == total ? ($0.request, $0.count) : nil } ?? taken(last, total: total)
            request.window = HookEvents.count(info["model_context_window"]).flatMap { $0 > 0 ? $0 : nil }
            request.at = Self.moment(record["timestamp"])
            newest = request
            noted = nil
            counted.fresh = counted.fresh || wrote
            if !ledger.repeats(counted) { ledger.take(counted) }
            wrote = false
        case "token_usage_record":
            guard let last = payload["usage"] as? [String: Any] else { return }
            let total = HookEvents.count(last["total_tokens"]) ?? 0
            guard total > 0 else { return }
            let (request, counted) = taken(last, total: total)
            noted = (total, request, counted)
        default: break
        }
    }
    /// A file's text as Claude Code gives it to the model: each line with its number.
    private static func numbered(_ text: String, from first: Int) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { "\(first.asTokens + $0.offset)\t\($0.element)" }.joined(separator: "\n")
    }
    /// What the file held of the conversation as Codex counted a request.
    private func taken(_ usage: [String: Any], total: Int) -> (Request, ContextLedger.Count) {
        let known = memoryCharacters, prompt = HookEvents.count(usage["input_tokens"]) ?? 0
        return (Request(total: total, at: nil, messages: messages, results: results, memory: known, talk: talk),
                count(total, prompt: prompt > 0 ? min(prompt, total) : total, memory: known, reasoning: HookEvents.count(usage["reasoning_output_tokens"])))
    }
    private mutating func item(_ item: [String: Any]) {
        switch item["type"] as? String {
        case "message":
            let role = item["role"] as? String
            guard role == "user" || role == "assistant" else { return }
            let content = item["content"] as? [[String: Any]], parts = content?.compactMap { $0["text"] as? String }
            let text = parts?.joined() ?? (item["content"] as? String) ?? ""
            if role == "user", text.hasPrefix("# AGENTS.md instructions") || text.hasPrefix("<user_instructions>") {
                memory += ContextMeasure.length(text)
                // "# AGENTS.md instructions for /path/to/project", where Codex says whose.
                let head = text.prefix { $0 != "\n" }
                if let range = head.range(of: " for /") {
                    memoryName = head[head.index(after: range.lowerBound)...].dropFirst(4).trimmingCharacters(in: .whitespaces) + "/AGENTS.md"
                }
                return
            }
            if role == "user", text.hasPrefix("<environment_context>") { return }
            if role == "user", content?.contains(where: { $0["type"] as? String == "input_image" }) == true { blind = true }
            if role == "user" { asked(); said(user: ContextMeasure.length(text)) } else { writes(); said(assistant: ContextMeasure.length(text)) }
        case "reasoning":
            writes()
            let shown = Self.characters(item["content"])
            thought += shown > 0 ? shown : Self.characters(item["summary"])
        case "function_call": writes(); called(Self.characters(item["name"]) + Self.characters(item["arguments"]))
        case "custom_tool_call": writes(); called(Self.characters(item["name"]) + Self.characters(item["input"]))
        case "local_shell_call": writes(); called(Self.encoded(item["action"]))
        case "function_call_output", "custom_tool_call_output":
            let length = Self.characters(item["output"])
            results += length
            unsent += length
            answered = true
        default: break
        }
    }
    /// A message's characters, the person's or the model's.
    private mutating func said(user: Int = 0, assistant: Int = 0) {
        messages += user + assistant
        said += assistant
        talk.user += user
        talk.assistant += assistant
    }
    /// A tool call's characters.
    private mutating func called(_ characters: Int) {
        messages += characters
        said += characters
        talk.calls += characters
        talk.count += 1
    }
    /// Codex's AGENTS.md: the message that carries it, else what the rollout keeps of it.
    private var memoryCharacters: Int { memory > 0 ? memory : instructions }

    /// The length of the text in a value as a harness stores it, in characters of ordinary text (`ContextMeasure`): a string, or the text of its parts. An image or an
    /// id is not text the model reads.
    static func characters(_ value: Any?) -> Int {
        switch value {
        case let text as String: ContextMeasure.length(text)
        case let list as [Any]: list.reduce(0) { $0 + characters($1) }
        case let object as [String: Any]: ["text", "content", "output"].reduce(0) { $0 + characters(object[$1]) }
        default: 0
        }
    }
    /// The characters of a tool call's input, as the model wrote it.
    private static func encoded(_ value: Any?) -> Int {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: .withoutEscapingSlashes) else {
            return characters(value)
        }
        return ContextMeasure.length(String(decoding: data, as: UTF8.self))
    }
    private static func moment(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text))
    }

    // MARK: The report

    /// Claude Code's report: `memory` is what its memory files take, as `ClaudeMemory` finds them. Nil until the
    /// conversation has a reply, and again after it was compacted until the next one.
    func claudeReport(window: Int?, memory: [ContextReport.Item]) -> ContextReport? {
        guard let newest else { return nil }
        let fixed = ledger.base?.fixed ?? 0, thinking = min(ledger.thinking(beside: fixed), max(0, newest.total - fixed))
        return ContextReport.estimate(total: newest.total - thinking, window: window, fixed: fixed, memory: memory, messages: newest.messages,
                                      results: newest.results, rest: [.systemPrompt, .systemTools, .mcpTools, .skills],
                                      source: .claudeTranscript, at: newest.at ?? stamp ?? .distantPast, talk: newest.talk).with(thinking: thinking).doubting(ledger.base)
    }
    /// Codex's report. Its window is the model's, `window`, with Codex's own part of it said apart, else Codex's own (see
    /// `ContextReport.codexWindow`). Nil until the conversation has a count.
    func codexReport(window: Int?) -> ContextReport? {
        guard let newest else { return nil }
        let memory = ContextReport.tokens(characters: newest.memory)
        let counted = ContextReport.codexWindow(own: newest.window, listed: window)
        let own = ledger.base?.fixed ?? 0, fixed = own + memory, thinking = min(ledger.thinking(beside: own), max(0, newest.total - fixed))
        var report = ContextReport.estimate(total: newest.total - thinking, window: counted.window, fixed: fixed,
                                            memory: memory > 0 ? [ContextReport.Item(name: memoryName, tokens: memory)] : [],
                                            messages: newest.messages, results: newest.results, rest: [.systemPrompt, .systemTools, .mcpTools],
                                            source: .codexRollout, at: newest.at ?? stamp ?? .distantPast, talk: newest.talk,
                                            harnessWindow: counted.harness).with(thinking: thinking).doubting(ledger.base, memory: memory)
        report.usable = counted.usable
        return report
    }
}

/// The reports of the conversations that were looked at, each kept with its file's tally so that a report asked for
/// again reads only what was written since. They are asked for on what the app already hears of a chat: a request's
/// count from its hooks or Claude Code's status line, and a turn's end. A file that has not changed costs one look at
/// its size.
enum ContextReading {
    private struct Entry: Sendable {
        var tally: ContextTally
        var memory: [ContextReport.Item] = []
        var measured = false
    }
    private static let entries = Mutex<[String: Entry]>([:])

    /// What fills a Claude Code conversation's context, from its transcript. `folder` is where the conversation runs,
    /// whose memory files it loaded; `window` is the context window the app knows for its model. The memory files
    /// are looked at again only when the transcript changed.
    static func claude(transcript url: URL, folder: String, window: Int?,
                       memory: (String) -> [ClaudeMemory.File] = { ClaudeMemory.files(for: $0) }) -> ContextReport? {
        entries.withLock { all in
            var entry = all[url.path] ?? Entry(tally: ContextTally(.claude))
            if entry.tally.read(url) || !entry.measured {
                entry.memory = memory(folder).map { ContextReport.Item(name: $0.path, tokens: ContextReport.tokens(characters: $0.characters)) }
                entry.measured = true
            }
            keep(entry, url, in: &all)
            return entry.tally.claudeReport(window: window, memory: entry.memory)
        }
    }
    /// What fills a Codex conversation's context, from its rollout. Codex says its window itself; `window` stands in
    /// while it has not.
    static func codex(rollout url: URL, window: Int?) -> ContextReport? {
        entries.withLock { all in
            var entry = all[url.path] ?? Entry(tally: ContextTally(.codex))
            _ = entry.tally.read(url)
            keep(entry, url, in: &all)
            return entry.tally.codexReport(window: window)
        }
    }
    private static func keep(_ entry: Entry, _ url: URL, in entries: inout [String: Entry]) {
        // One entry for each conversation that was looked at is plenty. Past that, start over.
        if entries[url.path] == nil, entries.count >= 64 { entries.removeAll() }
        entries[url.path] = entry
    }
    /// Forgets every tally, so that the next report reads its file from the start.
    static func forget() { entries.withLock { $0.removeAll() } }
}

/// The instructions that Claude Code loads into every conversation in a folder, as files: an administrator's
/// CLAUDE.md, the person's own and their rules, the CLAUDE.md, `.claude/CLAUDE.md` and CLAUDE.local.md of the folder
/// and of each folder above it, and their AGENTS.md and `.claude/AGENTS.md`, which Claude Code reads beside them in the
/// chats the app starts (`ProjectInstructions.claudeBridge`), the folder's rules, the files these import with `@path`, and the first 200 lines of
/// the project's auto memory. Rules for some paths only, which load when Claude Code works on those, are left out, and
/// so are the CLAUDE.md files of the folders below, which load when it reads their files. Only their sizes are kept.
enum ClaudeMemory {
    struct File: Equatable, Sendable {
        let path: String
        let characters: Int
    }
    /// Imports are followed this many hops deep, as in Claude Code: a file it loads, its import, and so on, four times.
    static let depth = 4
    /// A larger file is counted by its size and not read.
    static let largest = 1 << 20
    /// Of the auto memory's index Claude Code loads this many lines.
    static let autoMemoryLines = 200

    /// Rule folders are looked into this many levels deep, links to folders included.
    static let ruleDepth = 8
    /// Of the entries in rule folders this many are looked at, so that a link to a large folder costs little.
    static let ruleEntries = 4000

    /// `config` is Claude Code's own folder, `managed` the administrator's, and `projects` where Claude Code keeps its
    /// conversations and the projects' auto memory. The folders above `folder` are looked at up to `top`, which is not.
    /// A file reached through a link, a rule folder that is a link, and a file a memory file imports count like any
    /// other, by where they really are, once each and through no loop. They count only inside `home`, `folder` and
    /// `managed`, so that neither a link nor an `@path` makes the app read the rest of the disk.
    static func files(for folder: String, config: URL = Sessions.root.deletingLastPathComponent(),
                      managed: URL = ClaudeSettings.managed.deletingLastPathComponent(), projects: URL = Sessions.root,
                      top: String = "/", home: URL = homeURL) -> [File] {
        var found: [File] = [], seen = Set<String>()
        func real(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }
        let roots = ([home, managed] + (folder.hasPrefix("/") ? [URL(fileURLWithPath: folder, isDirectory: true)] : []))
            .map { real($0) }.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        func inside(_ path: String) -> Bool { roots.contains { (path + "/").hasPrefix($0) } }
        /// Whether a file named at `url` and really at `path` is one the count may read: where it is named, or through a
        /// link or an import only inside the roots. Resolving drops `/private` from `/private/var` and `/private/tmp`,
        /// which are no links of the person's.
        func allowed(_ url: URL, at path: String, imported: Bool = false) -> Bool {
            var named = url.standardizedFileURL.path
            if named.hasPrefix("/private/") { named.removeFirst("/private".count) }
            return (!imported && named == path) || inside(path)
        }
        func add(_ url: URL, depth: Int = 0, lines: Int? = nil, imported: Bool = false) {
            let path = real(url)
            guard depth <= Self.depth, allowed(url, at: path, imported: imported), seen.insert(path).inserted,
                  let values = try? fm.attributesOfItem(atPath: path), values[.type] as? FileAttributeType == .typeRegular,
                  let size = (values[.size] as? NSNumber)?.intValue, size > 0 else { return }
            // Only markdown is read, for its imports: another file is counted by its size.
            let markdown = [url, URL(fileURLWithPath: path)].contains { $0.pathExtension.lowercased() == "md" }
            guard size <= Self.largest, markdown, var text = try? String(contentsOf: URL(fileURLWithPath: path), encoding: .utf8) else {
                found.append(File(path: path, characters: size))
                return
            }
            if let lines { text = text.split(separator: "\n", maxSplits: lines, omittingEmptySubsequences: false).prefix(lines).joined(separator: "\n") }
            found.append(File(path: path, characters: text.utf16.count))
            for file in imports(in: text, from: URL(fileURLWithPath: path).deletingLastPathComponent(), home: home) {
                add(file, depth: depth + 1, imported: true)
            }
        }
        // Claude Code follows links in a rules folder, to files and to folders, and the rules folder can be one itself.
        func rules(in folder: URL) {
            var all: [URL] = [], walked = Set<String>(), left = Self.ruleEntries
            func walk(_ place: URL, depth: Int) {
                let path = real(place)
                guard depth <= Self.ruleDepth, allowed(place, at: path), walked.insert(path).inserted,
                      let names = try? fm.contentsOfDirectory(atPath: path) else { return }
                for name in names.sorted() where left > 0 {
                    left -= 1
                    let item = place.appendingPathComponent(name)
                    var folder: ObjCBool = false
                    guard fm.fileExists(atPath: item.path, isDirectory: &folder) else { continue }
                    if folder.boolValue { walk(item, depth: depth + 1) } else if item.pathExtension.lowercased() == "md" { all.append(item) }
                }
            }
            walk(folder, depth: 0)
            for rule in all.sorted(by: { $0.path < $1.path }).prefix(200) where allowed(rule, at: real(rule)) && !scoped(rule) { add(rule) }
        }
        add(managed.appendingPathComponent("CLAUDE.md"))
        add(config.appendingPathComponent("CLAUDE.md"))
        rules(in: config.appendingPathComponent("rules", isDirectory: true))
        // From the top down to the folder, as Claude Code finds them on its way up.
        var chain: [URL] = [], place = URL(fileURLWithPath: folder, isDirectory: true).standardizedFileURL
        let stop = URL(fileURLWithPath: top, isDirectory: true).standardizedFileURL.path
        while folder.hasPrefix("/"), place.path != stop, place.path != "/" {
            chain.insert(place, at: 0)
            place = place.deletingLastPathComponent()
        }
        for place in chain {
            add(place.appendingPathComponent("CLAUDE.md"))
            add(place.appendingPathComponent(".claude/CLAUDE.md"))
            add(place.appendingPathComponent("CLAUDE.local.md"))
            add(place.appendingPathComponent("AGENTS.md"))
            add(place.appendingPathComponent(".claude/AGENTS.md"))
        }
        if folder.hasPrefix("/") { rules(in: URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(".claude/rules", isDirectory: true)) }
        if let project = Sessions.folders(for: folder, in: projects).first {
            add(project.appendingPathComponent("memory/MEMORY.md"), lines: autoMemoryLines)
        }
        return found
    }

    /// The files a memory file imports: `@path` with a space or the line's start before it, relative to the file's
    /// folder unless it starts with `/` or `~/`. Not in code: a fenced block or a span in backticks.
    static func imports(in text: String, from folder: URL, home: URL = homeURL) -> [URL] {
        var found: [URL] = [], fenced = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { fenced.toggle(); continue }
            guard !fenced, line.contains("@") else { continue }
            // What is between backticks is code.
            let prose = line.split(separator: "`", omittingEmptySubsequences: false).enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
            for part in prose {
                for word in part.split(whereSeparator: \.isWhitespace) where word.hasPrefix("@") && word.count > 1 {
                    var path = String(word.dropFirst())
                    while let last = path.last, ".,;:!?)]}\"'".contains(last) { path.removeLast() }
                    guard !path.isEmpty else { continue }
                    let url = path.hasPrefix("~/") ? home.appendingPathComponent(String(path.dropFirst(2)))
                        : path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder.appendingPathComponent(path)
                    found.append(url)
                }
            }
        }
        return found
    }

    /// A rule that names the paths it is for in its front matter, which Claude Code loads only for those.
    static func scoped(_ rule: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: rule) else { return false }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
        guard head.hasPrefix("---") else { return false }
        let matter = head.dropFirst(3).components(separatedBy: "\n---").first ?? ""
        return matter.split(separator: "\n").contains { $0.hasPrefix("paths:") }
    }
}

extension LiveSession {
    /// What fills the context of the Claude Code conversation under a chat's shell, from its transcript. Nil when
    /// Claude Code does not run there or its conversation has no reply yet. `window` is the context window the app
    /// knows for the chat's model.
    static func context(of leader: ProcessEntry, window: Int?, registry: URL = LiveSession.registry,
                        root: URL = Sessions.root) -> ContextReport? {
        let table = ProcessTree.table()
        guard table.contains(leader), let entry = entry(for: ProcessTree.members(of: leader.pid, in: table), in: registry),
              let url = transcript(entry, in: root) else { return nil }
        return ContextReading.claude(transcript: url, folder: entry.folder, window: window)
    }
}

extension CodexStore {
    /// What fills the context of one Codex conversation, by its id, from its rollout. Nil when the list does not have
    /// it or it has no count yet.
    static func context(of session: String, window: Int?, in root: URL = CodexStore.root) -> ContextReport? {
        rollout(of: session, in: root).flatMap { ContextReading.codex(rollout: $0, window: window) }
    }
}
