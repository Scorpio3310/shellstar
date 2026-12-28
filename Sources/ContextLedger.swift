import Foundation

/// Tells a chat's counts apart: what a request's prompt took without the reply, what of that is not the conversation (the
/// system prompt and the tools), and what a model that thinks thought, and whether that stays in the prompts after it.
///
/// A harness's count of a request mostly holds the prompt and the reply, and a local model's reply can be thinking for thousands of
/// tokens. The harnesses send it back with the next request, and whether it stays there is up to the model's own chat template:
/// some drop it, some keep it until the person's next message, some keep all of it. Nobody says which. So it is told
/// from the counts: from one to the next the prompt grows by the texts that came between, and by the thinking where it stays.
/// Everything is in tokens; the texts and the thinking come as the app estimates them (`ContextMeasure`).
struct ContextLedger: Equatable, Sendable {
    struct Count: Equatable, Sendable {
        /// The harness's count, and the prompt's part of it where it says that: the same where its count leaves the reply out.
        var context: Int
        var prompt: Int?
        /// The conversation's texts in the prompt, without any thinking, and the newest reply's words and calls.
        var text: Int, reply = 0
        /// The thinking as it was shown: the newest reply's, that of the turn's replies before it, and of the turns before.
        var thought = 0, turn = 0, past = 0
        /// The newest reply's thinking by the harness's own count.
        var said: Int?
        /// The person has written since the count before.
        var fresh = false
        /// Something in the texts has a size that the app can't tell: a picture, or a file that the harness reads by itself.
        var blind = false
        /// The conversation has only one message of the person's, and `alone`: nothing else is in the prompt.
        var begins = false, alone = false
        /// The conversation was compacted before the texts begin: what that kept of it is in the prompt too.
        var compacted = false
    }
    private struct Entry: Equatable, Sendable {
        var count: Count
        /// Thinking that was only counted and never shown, as in `Count.turn` and `Count.past`.
        var hiddenTurn = 0, hiddenPast = 0
    }

    private var first: Entry?, last: Entry?
    /// The first count since the conversation was compacted: what is in it beyond everything known is what that kept.
    private var cut: Entry?, cutting = false
    /// The newest reply's thinking in the newest count, and what of it was never shown.
    private var newest = 0, hidden = 0
    /// What of the thinking before it is in the newest prompt, followed from count to count. Nil where that began in the middle.
    private var inside: Int?
    /// Whether a turn's thinking stays in the turn's next prompts, and whether earlier turns' does. Nil: not told yet.
    private(set) var staysInTurn: Bool?, staysAfter: Bool?
    /// What a token of thinking is by the estimate, once a count has told it, and what the prompts' growth said of it until then.
    private var ratio = 1.0, told = false, grown = Growth()
    private struct Growth: Equatable, Sendable { var real = 0, shown = 0.0 }
    /// A reply was as long by the harness's count as what the app saw of it: this harness shows all that it counts.
    private var shows = false

    private func scaled(_ tokens: Int) -> Int { Int((Double(tokens) * ratio).rounded()) }
    private func turn(_ entry: Entry) -> Int { scaled(entry.count.turn) + entry.hiddenTurn }
    private func past(_ entry: Entry) -> Int { scaled(entry.count.past) + entry.hiddenPast }
    /// The prompt's part of a count: as the harness said it, else without the reply as the app saw it.
    private func prompt(_ count: Count) -> Int { count.prompt ?? max(0, count.context - count.reply - scaled(count.thought)) }

    // MARK: Counts

    /// The same count said again, as a harness does at a turn's end: nothing is learned from it.
    func repeats(_ count: Count) -> Bool {
        guard let last, last.count.context == count.context else { return false }
        return count.prompt == nil || count.prompt == last.count.prompt
    }
    /// What a reply took by the harness's word, also where that is no part of its count: it tells how large the shown thinking is.
    mutating func hear(output: Int, of reply: Int, thought: Int) {
        guard output > 0 else { return }
        if thought >= 100, output > reply { (ratio, told) = (min(3, max(0.3, Double(output - reply) / Double(thought))), true) }
        if thought >= 100 || output - reply <= max(200, 2 * reply) { shows = true }
    }
    /// The conversation was compacted without a word: its prompt is much smaller than the last one was, each without its reply and
    /// without what was thought in it, and much smaller than the texts are. The second is what tells it from thinking that a chat template
    /// dropped as the person wrote again: the texts are all still there then.
    func fell(_ count: Count) -> Bool {
        guard let last, let base else { return false }
        let had = prompt(last.count) - base.fixed - staying(beside: base.fixed), has = prompt(count) - base.fixed
        return had > 500 && has * 10 < had * 6 && has * 10 < (count.text + kept(beside: base.fixed)) * 6
    }
    /// The conversation was compacted: what the counts before said of its size says nothing of the next.
    mutating func restart() { (last, cut, cutting, newest, hidden, inside) = (nil, nil, true, 0, 0, nil) }

    mutating func take(_ count: Count) {
        if let prompt = count.prompt, count.context > prompt { hear(output: count.context - prompt, of: count.reply, thought: count.thought) }
        // Claude Code counts a request as it begins and again as its reply is there: its prompt is what it was. The reply may have been answered by
        // then, and what it thought be among the turn's.
        if let last, count.prompt != nil, last.count.prompt == count.prompt, !count.fresh {
            (newest, hidden) = thinking(of: count)
            self.last?.count.context = count.context
            return
        }
        // The same request counted better, as at a turn's end: it takes the count's place.
        let again = last.map { $0.count.prompt == nil && $0.count.context == count.context && count.prompt != nil } ?? false
        let before = again ? nil : last
        var entry = Entry(count: count, hiddenTurn: last?.hiddenTurn ?? 0, hiddenPast: last?.hiddenPast ?? 0)
        if !again {
            if count.fresh {
                entry.hiddenPast += entry.hiddenTurn + hidden
                entry.hiddenTurn = 0
            } else { entry.hiddenTurn += hidden }
        }
        (newest, hidden) = thinking(of: count)
        let all = turn(entry) + past(entry)
        if let before {
            let more = learn(from: before, to: entry)
            inside = inside.map { min(all, max(0, $0 + more)) }
        } else if !again { inside = nil }
        if all == 0 { inside = 0 }
        if cutting || again && cut == last || cut == nil && first == nil && count.compacted { cut = entry }
        // The first count tells the system prompt best, and a later one only where less stands beside it.
        if first == nil || again && first == last || base?.sure == false && cut == nil && doubt(entry) < doubt(first!) { first = entry }
        (last, cutting) = (entry, false)
    }
    /// The newest reply's thinking in its count, and what of that nobody showed.
    private func thinking(of count: Count) -> (all: Int, hidden: Int) {
        guard let prompt = count.prompt else { return (min(scaled(count.thought), count.context), 0) }
        let output = max(0, count.context - prompt), beyond = max(0, output - count.reply)
        if let said = count.said, said > 0 { return (min(said, output), count.thought == 0 ? min(said, output) : 0) }
        if count.thought > 0 { return (beyond, 0) }
        // A reply far longer than its words and calls was thinking too, also where nothing of it was shown.
        // Where the chat shows thinking at all, that is there already, before what its call gave back.
        return beyond > max(200, 2 * count.reply) ? (beyond, count.turn + count.past > 0 ? 0 : beyond) : (0, 0)
    }

    // MARK: Whether thinking stays

    /// What a chat template may do with the thinking, and at the last what only a harness's own estimate does (Copilot CLI's counts a turn's
    /// thinking when the turn is over).
    private static let ways = [(turn: false, after: false), (turn: true, after: false), (turn: true, after: true), (turn: false, after: true)]

    /// Which of the ways a template may take fits what the prompt grew by beyond the texts. Nothing is told where the
    /// texts' own estimate could be off by as much as the ways differ. Returns how much thinking came to it, or went.
    private mutating func learn(from before: Entry, to now: Entry) -> Int {
        let texts = now.count.text - before.count.text, rest = prompt(now.count) - prompt(before.count) - texts
        let turned = turn(now) - turn(before), passed = past(now) - past(before)
        let ways = Self.ways.map { (turn: $0.turn, after: $0.after, value: ($0.turn ? turned : 0) + ($0.after ? passed : 0)) }
        guard let best = ways.min(by: { abs(rest - $0.value) < abs(rest - $1.value) }) else { return 0 }
        let apart = max(200, abs(texts) / 2, told || grown.shown > 0 ? 0 : (abs(turned) + abs(passed)) / 3)
        let alike = ways.filter { abs($0.value - best.value) < apart }
        // As it was until now, where that fits as well.
        let more = (alike.first { $0.turn == staysInTurn && $0.after == staysAfter } ?? best).value
        // Between two ways it fits neither.
        if let next = ways.map({ abs($0.value - best.value) }).filter({ $0 >= apart }).min(), abs(rest - best.value) * 4 > next { return more }
        if alike.allSatisfy({ $0.turn == best.turn }) { staysInTurn = best.turn }
        if alike.allSatisfy({ $0.after == best.after }) { staysAfter = best.after }
        // Where the thinking is only shown and stays, the growth tells its size, better with each time.
        if !told, alike.count < ways.count, best.value > 500, abs(texts) * 5 < best.value {
            grown.real += rest
            grown.shown += Double(best.value) / ratio
            ratio = min(3, max(0.3, Double(grown.real) / grown.shown))
        }
        return more
    }

    // MARK: What it comes to

    /// What of a count is only estimated, beside the system prompt and the tools.
    private func doubt(_ entry: Entry) -> Int { entry.count.text + thinkingDoubt(entry) }
    private func thinkingDoubt(_ entry: Entry) -> Int {
        (staysInTurn == nil ? turn(entry) : 0) + (staysAfter == nil ? past(entry) : 0)
            + (entry.count.prompt == nil ? scaled(entry.count.thought) / (told ? 20 : 3) : 0)
    }
    private func staying(told entry: Entry) -> Int { (staysInTurn == true ? turn(entry) : 0) + (staysAfter == true ? past(entry) : 0) }

    /// What of the prompt is not the conversation, by the count that tells it best. Its `model` is the caller's to say.
    var base: ContextBase? {
        guard let first else { return nil }
        let count = first.count, whole = prompt(count), staying = staying(told: first), beside = doubt(first)
        let rest = whole - staying - count.text
        // Where the harness didn't say the prompt, all of the reply has to be known: that this harness shows what it counts.
        let open = count.prompt != nil || told || shows, unseen = count.blind || count.compacted
        // Sure is what the app keeps with the chat and lends to others: only where all that is estimated beside it is next to nothing.
        let sure = !unseen && open && beside <= max(300, whole / 20)
        // It could be more or less by what the texts may take: half as much again as they seem to, or, for a tokenizer that takes numbers
        // whole, a third.
        let low = unseen || !open ? 0 : rest - count.text / 2 - thinkingDoubt(first), high = whole - staying - count.text / 3 + (count.prompt == nil ? scaled(count.thought) / 3 : 0)
        return ContextBase(fixed: max(0, rest), beside: beside, model: "", sure: sure, range: max(0, low) ... max(0, low, high),
                           doubt: sure ? nil : count.begins && (unseen || count.text > max(300, whole / 20)) ? .opening : count.begins ? .thinking : .late)
    }
    /// What a compaction kept, beside a system prompt and tools of `fixed`.
    func kept(beside fixed: Int) -> Int { cut.map { max(0, prompt($0.count) - fixed - $0.count.text - staying(told: $0)) } ?? 0 }
    /// What the person's first message took beyond its estimate, or less than it: the first prompt had nothing else.
    func owed(beside fixed: Int) -> Int {
        guard cut == nil, let first, first.count.begins, first.count.alone else { return 0 }
        return prompt(first.count) - fixed - first.count.text
    }
    /// The thinking in the newest count: the reply's own, and what stays of the replies before.
    func thinking(beside fixed: Int) -> Int { newest + staying(beside: fixed) }
    private func staying(beside fixed: Int) -> Int {
        guard let last else { return 0 }
        func value(_ way: (turn: Bool, after: Bool)) -> Int { (way.turn ? turn(last) : 0) + (way.after ? past(last) : 0) }
        let left = max(0, prompt(last.count) - fixed - last.count.text - kept(beside: fixed) - owed(beside: fixed))
        if let staysInTurn, let staysAfter {
            // A harness may leave out a reply's thinking once, as Goose does in a turn of several calls: then what was followed is nearer.
            let told = value((staysInTurn, staysAfter))
            return inside.map { abs(left - $0) + last.count.text / 10 < abs(left - told) ? $0 : told } ?? told
        }
        // Not all is told yet: the way that is nearest to what the texts leave of the prompt, and never more than that.
        let ways = Self.ways.filter { (staysInTurn == nil || $0.turn == staysInTurn) && (staysAfter == nil || $0.after == staysAfter) }
        return min(left, (ways.map(value) + (inside.map { [$0] } ?? [])).min { abs(left - $0) < abs(left - $1) } ?? 0)
    }
}
