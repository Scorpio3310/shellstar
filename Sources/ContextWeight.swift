import Foundation

/// What a conversation is made of, by the length of its text: the person's messages, the model's replies, its tool calls
/// and what they gave back. The chat's transcript keeps it up item by item, so that a long chat is never gone through
/// again to say it (see `ChatTranscript.weight`). Bytes of UTF-8, which a string knows without being read. Thinking is left out, as
/// earlier turns' is not sent to the model again, and so is what a subagent does: only what it comes back with is the
/// conversation's. No text is kept here.
struct ContextWeight: Equatable, Sendable {
    var user = 0, assistant = 0, calls = 0, results = 0
    /// What was kept of the conversation from before it was compacted, a summary or its newest messages: worked out from the
    /// counts around that.
    var summary = 0
    /// How many tool calls.
    var count = 0

    var bytes: Int { user + assistant + calls + results + summary }
    /// Roughly what it takes, by the characters a token has (`ContextReport.charactersPerToken`).
    var tokens: Int { ContextReport.tokens(characters: bytes) }
    var talk: ContextReport.Talk { .init(user: user, assistant: assistant, calls: calls, count: count, summary: summary) }

    static func + (one: Self, other: Self) -> Self { one.with(other, 1) }
    static func - (one: Self, other: Self) -> Self { one.with(other, -1) }
    /// With nothing below none, where what is taken away was said longer than it is said now.
    var floored: Self {
        Self(user: max(0, user), assistant: max(0, assistant), calls: max(0, calls), results: max(0, results), summary: max(0, summary), count: max(0, count))
    }
    static func += (one: inout Self, other: Self) { one = one + other }
    private func with(_ other: Self, _ sign: Int) -> Self {
        Self(user: user + sign * other.user, assistant: assistant + sign * other.assistant, calls: calls + sign * other.calls,
             results: results + sign * other.results, summary: summary + sign * other.summary, count: count + sign * other.count)
    }
}

extension ContextWeight {
    /// One item's.
    init(_ item: ChatItem) {
        guard item.parent == nil else { return }
        switch item.content {
        case .user(let message): user = message.text.utf8.count
        case .assistant(let text): assistant = text.text.utf8.count
        case .tool(let call):
            // Where a harness doesn't say a call's input, what it says of the call stands for it.
            calls = call.name.utf8.count + (call.input.isEmpty ? call.title : call.input).utf8.count
            results = Self.said(of: call.output) ?? call.output.utf8.count
            count = 1
        case .thinking, .plan, .approval, .question, .notice, .compaction: break
        }
    }
    /// How long an output was that the harness says only the start of. Hermes Agent ends the first 500 characters of one with
    /// "... (23996 chars total, truncated)", and the model has all of it (Hermes Agent 1.0.4).
    private static func said(of output: String) -> Int? {
        guard output.utf8.count < 2_000, let end = output.range(of: " chars total, truncated)", options: .backwards),
              let start = output[..<end.lowerBound].range(of: "... (", options: .backwards) else { return nil }
        return Int(output[start.upperBound ..< end.lowerBound])
    }
    /// Turns read back, from the last compaction on.
    static func of(_ turns: [ChatTurn]) -> ContextWeight {
        var all = ContextWeight()
        for turn in turns.reversed() {
            for item in turn.items.reversed() {
                if item.parent == nil, case .compaction(let compaction) = item.content, compaction.done { return all }
                all += ContextWeight(item)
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
    var sure: Bool { beside * 2 <= fixed }
    /// Nothing the app has counted says it: another chat's in another folder, or what the harness usually takes.
    var guess = false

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
    func filled(_ weight: ContextWeight, base: ContextBase?) -> ContextReport? {
        guard let base, weight.bytes > 0, total > base.fixed else { return nil }
        var next = Self.estimate(total: total, window: window, fixed: base.fixed, memory: [], messages: weight.talk.characters, results: weight.results,
                                 rest: [.systemPrompt, .systemTools, .mcpTools, .memoryFiles, .skills], source: .chat, at: measuredAt,
                                 talk: weight.talk, harnessWindow: harnessWindow)
        (next.usable, next.claimed, next.guessed) = (usable, claimed, base.guess)
        return next
    }

    /// The harness's last count with a newer total: every part beside the messages stands as it was counted, and the messages
    /// and tool results take the rest. What they grew by goes to what came since (`since`), by its length; where they
    /// shrank, as when a harness drops old tool results, each gives its share. Nil where the total leaves nothing for them.
    func grown(to newer: ContextReport, since: ContextWeight) -> ContextReport? {
        let kept = categories.filter { $0.kind.used && ![.messages, .toolResults].contains($0.kind) }
        let talk = newer.total - kept.reduce(0) { $0 + $1.tokens }
        guard talk > 0 else { return nil }
        let messages = categories.first { $0.kind == .messages } ?? Part(kind: .messages, tokens: 0, exact: true)
        func had(_ name: String) -> Int { messages.items.first { $0.name == name }?.tokens ?? 0 }
        let names = [Self.summary, Self.toolCalls, Self.assistant, Self.user]
        let results = tokens(.toolResults), before = results + messages.tokens
        // The tool results first, then the messages' items; what the items don't have goes with the person's.
        var shares = [results] + names.map(had)
        shares[4] += messages.tokens - names.reduce(0) { $0 + had($1) }
        let came = [since.results, since.summary, since.calls, since.assistant, since.user].map { max(0, $0) }, all = came.reduce(0, +)
        if talk > before, all > 0 {
            for index in shares.indices { shares[index] += Int(Double(talk - before) * Double(came[index]) / Double(all)) }
        } else if before > 0 {
            shares = shares.map { Int(Double($0) * Double(talk) / Double(before)) }
        }
        // What rounding left, and what nothing is known of.
        shares[4] += talk - shares.reduce(0, +)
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
        if let point = compactsAt { next = next.compacting(at: point, exact: true) }
        return next
    }
}
