import Foundation

/// What a conversation is made of, by the length of its text: the person's messages, the model's replies, its tool calls
/// and what they gave back. The chat's transcript keeps it up item by item, so that a long chat is never gone through
/// again to say it (see `ChatTranscript.weight`). In characters of ordinary text (`ContextMeasure`), each text read once when it is whole; one
/// that still comes counts by its bytes, which a string knows without being read. What a subagent does is left out: only what it comes back with is the conversation's. No text is kept here.
struct ContextWeight: Equatable, Sendable {
    var user = 0, assistant = 0, calls = 0, results = 0
    /// What was kept of the conversation from before it was compacted, a summary or its newest messages: worked out from the
    /// counts around that.
    var summary = 0
    /// How many tool calls.
    var count = 0
    /// What the model thought, as far as it is shown. Not among `bytes`: whether it is in the context is another matter (`ContextLedger`).
    var thinking = 0

    var bytes: Int { user + assistant + calls + results + summary }
    /// Roughly what it takes, by the characters a token has (`ContextReport.charactersPerToken`).
    var tokens: Int { ContextReport.tokens(characters: bytes) }
    var talk: ContextReport.Talk { .init(user: user, assistant: assistant, calls: calls, count: count, summary: summary) }

    static func + (one: Self, other: Self) -> Self { one.with(other, 1) }
    static func - (one: Self, other: Self) -> Self { one.with(other, -1) }
    /// With nothing below none, where what is taken away was said longer than it is said now.
    var floored: Self {
        Self(user: max(0, user), assistant: max(0, assistant), calls: max(0, calls), results: max(0, results), summary: max(0, summary), count: max(0, count), thinking: max(0, thinking))
    }
    static func += (one: inout Self, other: Self) { one = one + other }
    private func with(_ other: Self, _ sign: Int) -> Self {
        // However long a text is said to be, what comes of it can be added again.
        func sum(_ one: Int, _ other: Int) -> Int { min(max(one, -Self.most), Self.most) + sign * min(max(other, -Self.most), Self.most) }
        return Self(user: sum(user, other.user), assistant: sum(assistant, other.assistant), calls: sum(calls, other.calls), results: sum(results, other.results),
                    summary: sum(summary, other.summary), count: sum(count, other.count), thinking: sum(thinking, other.thinking))
    }
    private static let most = 1 << 56
}

extension ContextWeight {
    /// One item's, in a chat of `harness`.
    init(_ item: ChatItem, harness: String = "") {
        guard item.parent == nil else { return }
        switch item.content {
        // With what goes along in the message: a file's text, an element's line.
        case .user(let message):
            user = ContextMeasure.length(message.text)
            for attachment in message.attachments { user += attachment.length.characters ?? attachment.element.map { ContextMeasure.length($0.line) } ?? 0 }
        case .assistant(let text): assistant = Self.length(text.text, comes: text.streaming)
        case .tool(let call):
            // Where a harness doesn't say a call's input, what it says of the call stands for it.
            calls = Self.length(call.name, comes: true) + Self.length(call.input.isEmpty ? call.title : call.input, comes: call.inputState == .streaming)
            results = (harness == "hermes" ? Self.said(of: call.output) : nil) ?? Self.length(call.output, comes: [.pending, .running].contains(call.status))
            count = 1
        case .thinking(let thought): thinking = Self.length(thought.text, comes: thought.streaming)
        case .plan, .approval, .question, .notice, .compaction: break
        }
    }
    private static func length(_ text: String, comes: Bool) -> Int { comes ? text.utf8.count : ContextMeasure.length(text) }
    /// Something of it still comes: its texts count by their bytes until they are whole.
    static func comes(_ item: ChatItem) -> Bool {
        switch item.content {
        case .assistant(let text): text.streaming
        case .thinking(let thought): thought.streaming
        case .tool(let call): call.inputState == .streaming || [.pending, .running].contains(call.status)
        default: false
        }
    }
    /// How long an output was that the harness says only the start of. Hermes Agent ends the first 500 characters of one with
    /// "... (23996 chars total, truncated)", and the model has all of it (Hermes Agent 1.0.4). A page or a file may have such words as well, so they
    /// are heard of Hermes Agent alone, and never for less than what is there nor for more than any context holds.
    private static func said(of output: String) -> Int? {
        guard output.utf8.count < 2_000, let end = output.range(of: " chars total, truncated)", options: .backwards),
              let start = output[..<end.lowerBound].range(of: "... (", options: .backwards) else { return nil }
        guard let whole = Int(output[start.upperBound ..< end.lowerBound]), whole >= output.count else { return nil }
        return min(whole, 1 << 26)
    }
    /// What came last in a conversation: the newest reply, back to the message or the tool results it answers, and what the replies
    /// before it thought since the person's message. `message`: that message, by its id.
    /// `late`: the count comes after the reply's own calls have ended, as Codex's does. What they gave back is then in the
    /// reply's `results`, as it is not in the context yet.
    static func newest(_ turns: [ChatTurn], late: Bool = false, harness: String = "") -> (reply: ContextWeight, turn: Int, message: String?) {
        var reply = ContextWeight(), turn = 0, answered = false, ending = late
        for made in turns.reversed() {
            for item in made.items.reversed() where item.parent == nil {
                switch item.content {
                case .user: return (reply, turn, item.id)
                case .compaction(let compaction) where compaction.came: return (reply, turn, nil)
                case .tool(let call) where !answered && (ending || [.pending, .running].contains(call.status) && call.output.isEmpty): reply += ContextWeight(item, harness: harness)
                case .tool: answered = true
                case .assistant, .thinking:
                    ending = false
                    if answered { turn += ContextWeight(item).thinking } else { reply += ContextWeight(item) }
                default: break
                }
            }
        }
        return (reply, turn, nil)
    }
    /// Turns read back, from the last compaction on.
    static func of(_ turns: [ChatTurn], harness: String = "") -> ContextWeight {
        var all = ContextWeight()
        for turn in turns.reversed() {
            for item in turn.items.reversed() {
                if item.parent == nil, case .compaction(let compaction) = item.content, compaction.done { return all }
                all += ContextWeight(item, harness: harness)
            }
        }
        return all
    }
}

/// What of a chat's context is not its conversation: the system prompt, the tools and the instructions, as the first
/// count of a request says it, less the conversation until then. It stays the same as the conversation grows.
struct ContextBase: Equatable, Sendable {
    var fixed: Int
    /// What the conversation was thought to take when it was told apart. The estimate's error is in `fixed`: next to
    /// nothing after a first message, and much for a long chat that goes on here with no count of its beginning.
    var beside: Int
    /// The model it was counted with: another one has another tokenizer and may get other tools.
    var model: String
    /// The conversation was small beside it when it was told apart, so that what the estimate misses of that hardly counts.
    var sure = true
    /// What it could be, by how far the estimate of what was beside it may be off.
    var range = 0 ... Int.max
    /// Why it is a guess, in the popover's words.
    var doubt: Doubt?
    var guess: Bool { doubt != nil }
    enum Doubt: String, Sendable {
        /// What the harness usually takes, or a count from long after the chat began.
        case late = "System prompt is a guess: this chat began before the app counted."
        case opening = "System prompt is a guess: too much came with the first message to tell it apart."
        case thinking = "System prompt is a guess until the model’s thinking is told apart."
        /// Another chat's of the same harness and model.
        case borrowed = "System prompt is an estimate, taken from another chat."
    }

    /// What each harness's system prompt and tools take in an empty project with no settings of the person's, for a chat whose
    /// beginning nobody counted. Measured on 2026-12-27 in the macOS 27 VM with Qwen3's tokenizer (`Tests/live/run.sh <harness>
    /// installed context`), Copilot CLI's by its own count: Claude Code 2.1.353, Codex 0.179.0, Copilot CLI 1.0.129, Goose 1.63.0,
    /// Hermes Agent 1.0.4, Oh My Pi 19.7.0, OpenCode 1.19.6, Pi 1.10.0, Qwen Code 0.30.3 and Mistral Vibe 3.2.4. The
    /// project's instructions, skills and MCP servers add to it.
    static let usual: [String: Int] = [
        "claude": 12_900, "codex": 8_600, "copilot": 13_000, "goose": 4_400, "hermes": 10_700, "omp": 10_100, "opencode": 7_200,
        "pi": 1_300, "qwen": 10_300, "vibe": 10_400,
    ]
}

extension ContextReport {
    /// This total with what fills it, by the app's own estimate: the conversation is what the total has beyond the
    /// system prompt and the tools (`base`), shared between its messages and tool results by their length. Nil where
    /// the app has none of the conversation's text, or the total leaves nothing for it.
    /// `thinking` is what of it the model thought (`ContextLedger.thinking`), a part of the messages for itself.
    func filled(_ weight: ContextWeight, base: ContextBase?, thinking: Int = 0) -> ContextReport? {
        guard let base, weight.bytes > 0, total > base.fixed else { return nil }
        let thought = min(max(0, thinking), total - base.fixed)
        var next = Self.estimate(total: total - thought, window: window, fixed: base.fixed, memory: [], messages: weight.talk.characters, results: weight.results,
                                 rest: [.systemPrompt, .systemTools, .mcpTools, .memoryFiles, .skills], source: .chat, at: measuredAt,
                                 talk: weight.talk, harnessWindow: harnessWindow)
        (next.usable, next.claimed, next.doubt) = (usable, claimed, base.doubt)
        return next.with(thinking: thought)
    }
    /// The same with what its records tell of the system prompt, where they are not sure of it. `memory`: what of the memory files is not in that.
    func doubting(_ base: ContextBase?, memory: Int = 0) -> ContextReport {
        guard var base, !base.sure, base.doubt == .opening else { return self }
        base.fixed += memory
        base.range = base.range.lowerBound + memory ... base.range.upperBound + memory
        var next = self
        (next.unsure, next.doubt) = (base, base.doubt)
        return next
    }
    /// The same with a system prompt, tools and memory files of `base`, as the app knows them better: the rest is the first message's.
    func settled(_ base: ContextBase) -> ContextReport {
        guard let other = categories.firstIndex(where: { $0.kind == .other }), let messages = categories.firstIndex(where: { $0.kind == .messages }) else { return self }
        let more = max(categories[other].tokens - max(0, base.fixed - tokens(.memoryFiles)), -categories[messages].tokens)
        var next = self
        next.doubt = base.doubt
        next.categories[other].tokens -= more
        next.categories[messages].tokens += more
        if let user = next.categories[messages].items.firstIndex(where: { $0.name == Self.user }) { next.categories[messages].items[user].tokens = max(0, next.categories[messages].items[user].tokens + more) }
        return next
    }
    /// The same with what the model thought besides, in the total and among the messages.
    func with(thinking tokens: Int) -> ContextReport {
        guard tokens > 0 else { return self }
        var next = self
        next.total += tokens
        let index = next.categories.firstIndex { $0.kind == .messages } ?? next.categories.count
        if index == next.categories.count { next.categories.append(Part(kind: .messages, tokens: 0, exact: false)) }
        next.categories[index].tokens += tokens
        let place = next.categories[index].items.firstIndex { [Self.assistant, Self.user].contains($0.name) } ?? next.categories[index].items.count
        next.categories[index].items.insert(Item(name: Self.thinking, tokens: tokens), at: place)
        for free in next.categories.indices where next.categories[free].kind == .freeSpace { next.categories[free].tokens = max(0, next.categories[free].tokens - tokens) }
        next.categories = Self.arranged(next.categories)
        return next
    }

    /// The harness's last count with a newer total: every part beside the messages stands as it was counted, and the messages
    /// and tool results take the rest. What they grew by goes to what came since (`since`), by its length; where they
    /// shrank, as when a harness drops old tool results, each gives its share. Nil where the total leaves nothing for them.
    func grown(to newer: ContextReport, since: ContextWeight, thinking: Int = 0) -> ContextReport? {
        let kept = categories.filter { $0.kind.used && ![.messages, .toolResults].contains($0.kind) }
        let talk = newer.total - kept.reduce(0) { $0 + $1.tokens }
        guard talk > 0 else { return nil }
        let messages = categories.first { $0.kind == .messages } ?? Part(kind: .messages, tokens: 0, exact: true)
        func had(_ name: String) -> Int { messages.items.first { $0.name == name }?.tokens ?? 0 }
        let names = [Self.summary, Self.toolCalls, Self.thinking, Self.assistant, Self.user]
        let results = tokens(.toolResults), before = results + messages.tokens
        // The tool results first, then the messages' items; what the items don't have goes with the person's.
        var shares = [results] + names.map(had)
        shares[5] += messages.tokens - names.reduce(0) { $0 + had($1) }
        // What the model thought since is known better than by the texts' lengths.
        let thought = min(max(0, thinking), max(0, talk - before))
        shares[3] += thought
        let came = [since.results, since.summary, since.calls, 0, since.assistant, since.user].map { max(0, $0) }, all = came.reduce(0, +)
        if talk > before, all > 0 {
            for index in shares.indices { shares[index] += Int(Double(talk - before - thought) * Double(came[index]) / Double(all)) }
        } else if before > 0 {
            shares = shares.map { Int(Double($0) * Double(talk) / Double(before)) }
        }
        // What rounding left, and what nothing is known of.
        shares[5] += talk - shares.reduce(0, +)
        let calls = messages.items.first { $0.name == Self.toolCalls }?.count
        var parts = kept
        parts.append(Part(kind: .toolResults, tokens: shares[0], exact: false))
        parts.append(Part(kind: .messages, tokens: talk - shares[0], exact: false, items: zip(names, shares.dropFirst()).map { name, tokens in
            Item(name: name, tokens: tokens, count: name == Self.toolCalls ? calls.map { $0 + max(0, since.count) } : nil)
        }.filter { $0.tokens > 0 }))
        if let window = newer.window, window > 0 { parts.append(Part(kind: .freeSpace, tokens: max(0, window - newer.total), exact: true)) }
        var next = newer
        next.categories = Self.arranged(parts)
        next.source = source == .claudeCode ? .grown : source
        next.countedAt = source == .claudeCode ? measuredAt : nil
        // Where it wasn't sure of the system prompt, it is no surer now.
        (next.unsure, next.doubt) = (unsure, doubt)
        if let point = compactsAt { next = next.compacting(at: point, exact: true) }
        return next
    }
}
