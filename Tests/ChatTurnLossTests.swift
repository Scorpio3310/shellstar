import AppKit
import SwiftUI

// Why a finished turn was slow, and above all when nothing is said of it: every cause has a check beside it in which something else
// was the reason. Part of SHELLSTAR_TEST_ONLY=chatmodel; =whyslow runs these and the turn's other figures alone.

/// A chat whose turns go by made-up times: what the harness says, and what the engine does meanwhile.
@MainActor private final class SlowChat {
    static let start = Date(timeIntervalSince1970: 1_000_000)
    let meter: ChatTurnMeter
    var now: TimeInterval = 0
    var turn = 0
    var way: ChatEngineSight.Way?
    private var open: String?

    init(_ way: ChatEngineSight.Way?, engine: String = "oMLX", model: String = "m", context: Int? = 42_900) {
        meter = ChatTurnMeter(scales: TokenScales())
        self.way = way
        meter.writer = ("claude", model)
        meter.sight = { [weak self] in self?.way.map { ChatEngineSight(way: $0, name: engine) } }
        // A turn from before, after which the conversation is this long.
        guard let context else { return }
        begin(); word(after: 2)
        told(input: 900, cached: nil, context: context)
        end(after: 1)
    }
    private func take(_ event: ChatEvent) { meter.take(event, turn: open, at: Self.start + now) }
    func begin() { turn += 1; open = "t\(turn)"; take(.turnStarted(id: open!)) }
    func word(after seconds: TimeInterval = 0) { now += seconds; take(.textDelta(id: "w\(now)", "Yes")) }
    func tool(for seconds: TimeInterval = 1) {
        take(.toolStarted(id: "c\(now)", name: "Read", kind: .read, title: "a"))
        let id = "c\(now)"
        now += seconds
        take(.toolFinished(id: id, output: "x", failed: false))
    }
    func told(input: Int?, cached: Int?, context: Int? = nil, output: Int = 9) { take(.usage(ChatUsage(input: input, cachedInput: cached, output: output, context: context))) }
    func say(_ event: ChatEvent) { take(event) }
    func pass(_ seconds: TimeInterval) { now += seconds }
    @discardableResult func end(after seconds: TimeInterval = 0, _ stop: ChatTurn.Stop = .endTurn) -> ChatTurnLoss? {
        now += seconds
        let id = open!
        open = nil
        meter.take(.turnEnded(stop, usage: nil), turn: nil, at: Self.start + now)
        return meter.figures[id]?.loss
    }
    var loss: ChatTurnLoss? { meter.figures["t\(turn)"]?.loss }

    /// What oMLX would answer now, by its own shape. `rows`: requests that are being read, each with the whole prompt, what of it the
    /// cache held, and for how long.
    func look(loading: Double? = nil, _ rows: [(id: String, prompt: Int, cached: Int?, elapsed: Double)] = [], waiting: [String] = [], writing: [String] = []) {
        var entry: [String: Any] = ["id": "m", "is_loading": loading != nil, "activities": [] as [Any]]
        entry["loading_elapsed_seconds"] = loading ?? NSNull()
        entry["waiting"] = waiting.map { ["request_id": $0, "queue_position": 1, "elapsed_seconds": 1.0, "prompt_tokens": 100] as [String: Any] }
        entry["generating"] = writing.map { ["request_id": $0, "generated_tokens": 5, "tokens_per_second": 30.0] as [String: Any] }
        entry["prefilling"] = rows.map { row -> [String: Any] in
            let left = row.prompt - (row.cached ?? 0)
            var made: [String: Any] = ["request_id": row.id, "processed": min(2048, left - 1), "total": left, "speed": 380.0, "eta": 9.0, "elapsed": row.elapsed, "phase": "prefill"]
            if let cached = row.cached { made["cached_tokens"] = cached; made["prompt_tokens"] = row.prompt }
            return made
        }
        let data = try! JSONSerialization.data(withJSONObject: ["active_models": ["models": [entry]]])
        meter.heard(EngineTurnActivity.omlx(data, model: ["m"]), at: Self.start + now)
    }
}

/// Keeps when it was asked.
private final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [Date] = []
    var times: [Date] { lock.withLock { asked } }
    var count: Int { times.count }
    func next() { lock.withLock { asked.append(Date()) } }
}

extension Tests {
    @MainActor static func chatTurnLoss() async throws {
        lossWords()
        lossHeights()
        lossMeasured()
        lossLine()
        lossCompacted()
        try await lossWatched()
    }

    // MARK: The words

    @MainActor private static func lossWords() {
        let read = ChatTurnLoss(cause: .read, seconds: 108, change: .effort, tokens: 40_800, engine: "oMLX")
        check(read.long == "1 min 48 s went to reading the chat again, after the effort changed" && read.middle == "1 min 48 s went to reading the chat again"
              && read.short == "read the chat again" && read.detail == "The model read 40,800 tokens a second time."
              && read.sentence == "1 min 48 s went to reading the chat again, after the effort changed.", "Reading again in words: whole, shorter, shortest, and its line in the tooltip")
        check(ChatTurnLoss(cause: .read, seconds: 300, change: .model, tokens: 212_000, requests: 6).detail == "The model read 212,000 tokens a second time, in 6 requests."
              && ChatTurnLoss(cause: .read, seconds: 300, change: .model).long == "5 min went to reading the chat again, after the model changed"
              && ChatTurnLoss(cause: .read, seconds: 61, change: .started("Claude Code")).long == "1 min 1 s went to reading the chat again, after Claude Code started again",
              "In several requests, and after another model or a new start")
        let both = ChatTurnLoss(cause: .loadedAndRead, seconds: 130, about: true, engine: "Ollama")
        check(both.long == "about 2 min 10 s went to loading the model and reading the chat again" && both.short == "loaded the model, read the chat again"
              && both.detail == "The model wasn't in memory when it was asked. How long Ollama keeps a resting model is its own setting, OLLAMA_KEEP_ALIVE. "
                + "Timed by the wait for its first word, as Ollama doesn't say what it does."
              && both.sentence.hasPrefix("About 2 min 10 s went"), "A load on Ollama: about how long, whose setting it is, and what the time is of")
        check(ChatTurnLoss(cause: .loaded, seconds: 72, engine: "oMLX").long == "1 min 12 s went to loading the model"
              && ChatTurnLoss(cause: .loaded, seconds: 72, engine: "oMLX").detail == "The model wasn't in memory when it was asked."
              && ChatTurnLoss(cause: .compacted, seconds: 100).long == "1 min 40 s went to compacting the conversation" && ChatTurnLoss(cause: .compacted, seconds: 100).detail == nil
              && ChatTurnLoss(cause: .waited("design-system"), seconds: 200).long == "waited 3 min 20 s for design-system first"
              && ChatTurnLoss(cause: .waited("design-system"), seconds: 200).short == "waited for design-system"
              && ChatTurnLoss(cause: .waited("design-system"), seconds: 200).detail == "The turn's time begins after the wait.", "Loading, compacting and the wait for another chat in words")
        let long = ChatTurnLoss.shortened("the-very-long-name-of-a-shop-with-a-garden")
        check(long.count == ChatTurnLoss.longest && long == "the-very-long-…with-a-garden" && ChatTurnLoss.shortened("design-system") == "design-system", "A long name is cut in its middle: \(long)")
        let every = [read, both] + [.loaded, .compacted, .waited("x")].map { ChatTurnLoss(cause: $0, seconds: 90) }
        check(every.allSatisfy { loss in ["because", "probably", "slow"].allSatisfy { !(loss.long + (loss.detail ?? "")).contains($0) } }, "Nothing is given as a reason that is none")
        // Said in tens of seconds where it is about, in minutes from ten on, and never more than what stands beside it.
        check(ChatTurnLoss.rounded(107.6, about: false, most: 161) == 108 && ChatTurnLoss.rounded(127, about: true, most: 186) == 130 && ChatTurnLoss.rounded(127, about: true, most: 128) == 120
              && ChatTurnLoss.rounded(640, about: false, most: 700) == 660 && ChatTurnLoss.rounded(640, about: false, most: 645) == 600 && ChatTurnLoss.rounded(599.7, about: false, most: 900) == 600
              && ChatTurnLoss.rounded(112.7, about: false, most: 112) == 112, "Rounded as it is said, and never past the turn's own time")
        check(!ChatTurnLoss.counts(59, of: 100) && ChatTurnLoss.counts(61, of: 300) && !ChatTurnLoss.counts(61, of: 2400) && ChatTurnLoss.counts(300, of: 10_800) && !ChatTurnLoss.counts(299, of: 10_800),
              "From a minute on, where it is a tenth of the turn, or five minutes")

        // MARK: The row
        let rows = ChatReplyFooter.rows("4:51 PM · 2 min 41 s · 38 tok/s", read)
        check(rows.map(\.text) == ["4:51 PM · 2 min 41 s · 38 tok/s · 1 min 48 s went to reading the chat again, after the effort changed",
                                   "4:51 PM · 2 min 41 s · 38 tok/s · 1 min 48 s went to reading the chat again", "4:51 PM · 2 min 41 s · 38 tok/s · read the chat again", "4:51 PM · 2 min 41 s · 38 tok/s"]
              && rows.map(\.whole) == [true, false, false, false] && ChatReplyFooter.rows("4:51 PM", nil) == [.init(text: "4:51 PM", whole: true)]
              && ChatReplyFooter.rows("4:51 PM", both).count == 3, "The row says as much as fits, down to what it says today, and as today where nothing is known")
        var figures = ChatTurnFigures(firstToken: 112, prefill: 380, generation: 38, output: 1204, cached: 0.05)
        check(ChatReplyFooter.help(took: 161, figures: figures) == "The turn took 2 min 41 s. " + figures.detail, "The tooltip without a cause is today's")
        figures.loss = read
        check(ChatReplyFooter.help(took: 161, figures: figures) == "The turn took 2 min 41 s. \(figures.detail)\nThe model read 40,800 tokens a second time."
              && ChatReplyFooter.help(took: 161, figures: figures, whole: false).hasPrefix("1 min 48 s went to reading the chat again, after the effort changed.\nThe turn took 2 min 41 s. ")
              && ChatReplyFooter.help(took: 161, figures: ChatTurnFigures(loss: ChatTurnLoss(cause: .compacted, seconds: 100))) == "The turn took 2 min 41 s.",
              "The tooltip: the whole sentence first where the row has less, then the figures, then the cause's own line")
        check(!ChatTurnFigures(loss: read).empty, "A turn of which only its loss is known has figures")
    }

    // MARK: oMLX

    @MainActor private static func lossMeasured() {
        /// A turn that waits 112 seconds for a prompt, and is over 48 seconds later.
        func turn(_ set: (SlowChat) -> Void = { _ in }, look: (SlowChat) -> Void, told: (Int, Int)? = nil, wait: TimeInterval = 112, rest: TimeInterval = 48) -> ChatTurnLoss? {
            let chat = SlowChat(.measured)
            set(chat)
            chat.begin()
            chat.pass(wait - 1)
            look(chat)
            chat.word(after: 1)
            if let told { chat.told(input: told.0, cached: told.1) }
            return chat.end(after: rest)
        }
        let again: [(id: String, prompt: Int, cached: Int?, elapsed: Double)] = [("a", 43_800, 2_100, 110)]
        let said = turn({ $0.meter.change(.effort) }, look: { $0.look(again, waiting: ["a"]) })
        check(said?.long == "1 min 48 s went to reading the chat again, after the effort changed" && said?.tokens == 40_800 && said?.about == false && said?.requests == 1,
              "oMLX read 41,700 tokens of a chat of 42,900 for 110 seconds: 40,800 of them a second time, for 1 min 48 s: \(said?.long ?? "nothing")")
        check(turn(look: { $0.look(again) })?.long == "1 min 48 s went to reading the chat again", "Where nothing was changed, no reason is said")
        // Something else was the reason.
        check(turn(look: { $0.look(again + [("b", 9_000, 0, 20)]) }) == nil && turn(look: { $0.look(again, writing: ["b"]) }) == nil && turn(look: { $0.look(again, waiting: ["b"]) }) == nil,
              "A second request on the model, read, written or waiting: nobody says which is this chat's, and nothing is said")
        check(turn({ $0.meter.agents(true) }, look: { $0.look(again) }) == nil, "With an agent of the chat at work the request may be the agent's")
        check(turn(look: { $0.look([("a", 3_000, 0, 70)]) }) == nil && turn(look: { $0.look([("a", 30_000, 0, 70)]) }) == nil, "A shorter prompt beside a long chat is a title or the like, and not the chat")
        check(turn(look: { $0.look([("a", 43_800, 2_100, 180)]) }) == nil, "A request that was read before this chat asked is another program's")
        check(turn(look: { $0.look(again) }, told: (1_900, 41_000)) != nil && turn(look: { $0.look(again) }, told: (900, 70_000)) == nil, "Nor is one that the harness counts otherwise")
        check(turn(look: { $0.look([("a", 43_800, nil, 110)]) }) == nil, "A row that doesn't say what the cache held, as Splash's, gives no cause")
        check(turn(look: { $0.look([("a", 160_000, 42_000, 110)]) }) == nil, "A long new message was read for the first time: that is no loss")
        check(turn(look: { $0.look([("a", 43_800, 28_000, 110)]) }) == nil, "A third of the chat read again is not the chat")
        check(turn(look: { _ in }) == nil, "A wait in which the engine said nothing has no cause, however long")
        let part = EngineTurnActivity.Reading(done: 2_048, total: 5_000, cached: 2_100, speed: 380, left: 9, prompt: 43_800, elapsed: 110, id: "a")
        check(turn(look: { $0.meter.heard(EngineTurnActivity(reading: part, requests: 1), at: SlowChat.start + $0.now) }) == nil, "A prompt of which only a part was picked and read, as SpecPrefill does, was not all read again")
        let twice = SlowChat(.measured)
        twice.begin(); twice.pass(70); twice.look([("a", 43_800, 2_100, 65)]); twice.pass(75); twice.look([("b", 43_800, 2_100, 70)]); twice.word(after: 1)
        check(twice.end(after: 5) == nil, "Two requests as long as the chat in one wait: one of them is not this chat's, or it was asked twice")
        let early = SlowChat(.measured)
        early.begin(); early.told(input: 49_000, cached: 41_000, context: 90_000); early.pass(111); early.look([("a", 90_000, 41_000, 110)]); early.word(after: 1)
        check(early.end(after: 5) == nil, "A count that comes before the first word may be of this request already: what is new in it is not called read again")
        let new = SlowChat(.measured, context: nil)
        new.begin(); new.pass(111); new.look([("a", 20_000, 0, 110)]); new.word(after: 1)
        check(new.end(after: 10) == nil, "A chat's first prompt is not read again")
        let cleared = SlowChat(.measured)
        cleared.say(.cleared(session: nil)); cleared.begin(); cleared.pass(111); cleared.look(again); cleared.word(after: 1)
        let edited = SlowChat(.measured)
        edited.meter.forget(); edited.begin(); edited.pass(111); edited.look(again); edited.word(after: 1)
        check(cleared.end(after: 9) == nil && edited.end(after: 9) == nil, "Nor is what follows a cleared conversation or an edited message, until the next count")
        let elsewhere = SlowChat(nil)
        elsewhere.begin(); elsewhere.pass(111); elsewhere.look(again); elsewhere.word(after: 1)
        check(elsewhere.end(after: 9) == nil, "Of a model on another computer nothing is said")

        // Loading.
        check(turn(look: { $0.look(loading: 72) })?.long == "1 min 12 s went to loading the model" && turn(look: { $0.look(loading: 500) })?.seconds == 111,
              "A load by the engine's own seconds, and never more of them than the chat waited")
        check(turn(look: { $0.look(loading: 50) }) == nil && turn({ $0.meter.agents(true) }, look: { $0.look(loading: 72) }) == nil, "Under a minute nothing is said")
        let one = SlowChat(.measured)
        one.begin(); one.pass(40); one.look(loading: 40); one.pass(46); one.look([("a", 42_900, 0, 45)]); one.word(after: 1)
        let sum = one.end(after: 20)
        check(sum?.long == "1 min 25 s went to loading the model and reading the chat again" && sum?.tokens == nil, "Loading and reading again in one wait are said together: \(sum?.long ?? "nothing")")
        let two = SlowChat(.measured)
        two.begin(); two.pass(41); two.look(loading: 40); two.word(after: 1); two.told(input: 900, cached: 42_000, context: 42_900)
        two.tool(); two.pass(46); two.look([("b", 42_900, 0, 45)]); two.word(after: 1)
        check(two.end(after: 20) == nil, "In two waits each stands for itself, and neither is a minute")

        // How long.
        func reads(_ seconds: Double, whole: TimeInterval) -> ChatTurnLoss? {
            turn(look: { $0.look([("a", 42_900, 0, seconds)]) }, wait: seconds + 2, rest: whole - seconds - 2)
        }
        check(reads(59, whole: 100) == nil && reads(61, whole: 300)?.seconds == 61 && reads(61, whole: 2_400) == nil && reads(301, whole: 10_800)?.seconds == 301,
              "59 seconds are not said, 61 of five minutes are, 61 of forty minutes explain nothing, and five minutes always do")
        // Every step read all of it again.
        let steps = SlowChat(.measured)
        steps.meter.change(.model)
        steps.begin()
        for index in 0 ..< 6 {
            if index > 0 { steps.tool() }
            steps.pass(20); steps.look([("r\(index)", 43_000, 0, 20)]); steps.word(after: 1); steps.told(input: 43_000, cached: 0, context: 43_000)
        }
        let many = steps.end(after: 1)
        check(many?.requests == 6 && many?.long == "2 min went to reading the chat again" && many?.detail?.hasSuffix("a second time, in 6 requests.") == true,
              "Six requests that each read the chat again are one cause, and what changed before the first is no reason of all: \(many?.long ?? "nothing")")
        // The reason.
        func after(_ changes: [ChatTurnLoss.Change]) -> ChatTurnLoss.Change? { turn({ chat in changes.forEach { chat.meter.change($0) } }, look: { $0.look(again) })?.change }
        check(after([.effort, .model]) == .model && after([.started("Pi"), .effort]) == .effort && after([.started("Pi")]) == .started("Pi") && after([]) == nil, "Of several reasons one is said: the model, else the effort, else the new start")
        let used = SlowChat(.measured)
        used.meter.change(.effort)
        used.begin(); used.word(after: 3); used.told(input: 900, cached: 42_000, context: 43_000)
        used.tool(); used.pass(111); used.look(again); used.word(after: 1)
        check(used.end(after: 5).map { $0.cause == .read && $0.change == nil } == true, "A change is a reason for the first request after it alone")
        let during = SlowChat(.measured)
        during.begin(); during.pass(100); during.meter.change(.effort); during.pass(11); during.look(again); during.word(after: 1)
        check(during.end(after: 5).map { $0.cause == .read && $0.change == nil } == true, "And not for one that had gone before it")
        let started = SlowChat(.measured)
        started.meter.starts("Claude Code", with: 42_900)
        started.begin(); started.pass(111); started.look(again); started.word(after: 1)
        check(started.end(after: 5)?.long == "1 min 48 s went to reading the chat again, after Claude Code started again", "A new run of the harness")
        // Stopped while it read, and before the engine had said anything.
        let stopped = SlowChat(.measured)
        stopped.begin(); stopped.pass(118); stopped.look([("a", 43_000, 0, 118)]); let half = stopped.end(after: 2, .cancelled)
        let silent = SlowChat(.measured)
        silent.begin(); silent.pass(118)
        check(half?.seconds == 118 && silent.end(after: 2, .cancelled) == nil, "A turn that was stopped as it read says what was measured until then, and nothing where nothing was")
        // The sentence and the figures beside it.
        let whole = SlowChat(.measured)
        whole.begin(); whole.pass(112.6); whole.look([("a", 42_900, 0, 112.6)]); whole.word()
        let last = whole.end(after: 0.2), shown = whole.meter.figures["t2"]?.firstToken.map(ChatTurnFigures.seconds)
        check(last?.seconds == 112 && shown == "1:52", "It is never longer than the first word's wait as the tooltip says it: \(last?.seconds ?? 0), \(shown ?? "")")
    }

    // MARK: The line

    @MainActor private static func lossLine() {
        func at(_ seconds: TimeInterval) -> Date { SlowChat.start + 100 + seconds }
        func held(_ name: String, since: TimeInterval = 0) -> ChatHeld { ChatHeld(ahead: .chats(name, more: 0), since: at(since)) }
        /// A message that waited so, and its turn of 48 seconds.
        func waited(_ steps: [(ChatHeld?, TimeInterval)], then: (SlowChat) -> Void = { _ in }, after: TimeInterval = 1) -> (loss: ChatTurnLoss?, first: TimeInterval?) {
            let chat = SlowChat(.counted)
            for (held, when) in steps { chat.meter.stands(held, at: at(when)) }
            chat.now = 100 + (steps.last?.1 ?? 0) + after
            then(chat)
            chat.begin(); chat.word(after: 3)
            let loss = chat.end(after: 45)
            return (loss, chat.meter.figures["t2"]?.firstToken)
        }
        let one = waited([(held("design-system"), 0), (nil, 200)])
        check(one.loss?.long == "waited 3 min 20 s for design-system first" && one.first == 3, "A message that waited for another chat says for whom and how long, and the turn's own time doesn't have it: \(one.loss?.long ?? "nothing")")
        check(waited([(held("a"), 0), (held("b"), 70), (held("c"), 140), (nil, 210)]).loss?.cause == .waited("other chats")
              && waited([(held("a"), 0), (held("b"), 60), (nil, 210)]).loss?.cause == .waited("b"), "Of several the one it waited for longest, or other chats where none is half of it")
        check(waited([(ChatHeld(ahead: .benchmark(about: "25 min"), since: at(0)), 0), (nil, 900)]).loss?.long == "waited 15 min for the benchmark first", "The benchmark")
        check(waited([(held("a"), 0), (nil, 59)]).loss == nil && waited([(held("a"), 0), (nil, 200)], then: { $0.meter.gaveUp() }).loss == nil
              && waited([(held("a"), 0), (nil, 200)], after: 400).loss == nil && waited([]).loss == nil,
              "Nothing under a minute, nor of a message that was put back into the composer, nor for a turn long after")
        let next = SlowChat(.counted)
        next.meter.stands(held("a"), at: at(0)); next.meter.stands(nil, at: at(200)); next.now = 301
        next.begin(); next.word(after: 3); next.end(after: 9)
        next.begin(); next.word(after: 3)
        check(next.end(after: 9) == nil, "The turn after it did not wait")
    }

    // MARK: Compacting

    @MainActor private static func lossCompacted() {
        func compacts(_ automatic: Bool, _ way: ChatEngineSight.Way? = .counted) -> SlowChat {
            let chat = SlowChat(way)
            chat.begin(); chat.pass(1)
            chat.say(.compaction(id: "z", ChatCompaction(automatic: automatic, before: nil, done: false)))
            chat.pass(100)
            chat.say(.compaction(id: "z", ChatCompaction(automatic: automatic, before: 90_000, done: true)))
            chat.pass(5)
            return chat
        }
        let chat = compacts(true), wait = chat.meter.waiting(at: SlowChat.start + chat.now)
        chat.word(); chat.told(input: 9_000, cached: 0, context: 9_000)
        check(chat.end(after: 40)?.long == "1 min 40 s went to compacting the conversation" && wait == 5, "The harness compacted by itself: how long that took, and the wait for the model begins after it")
        let hand = compacts(false)
        hand.word()
        check(hand.end(after: 40) == nil, "One the person asked for explains itself")
        let far = compacts(true, nil)
        far.word()
        check(far.end(after: 40)?.cause == .compacted, "Compacting is the harness's word, on every engine")
        // What was read while it compacted, and right after it, is not the chat read again.
        let reads = SlowChat(.measured)
        reads.begin(); reads.pass(1)
        reads.say(.compaction(id: "z", ChatCompaction(automatic: true, before: nil, done: false)))
        reads.pass(50); reads.look([("a", 43_800, 0, 50)])
        reads.say(.compaction(id: "z", ChatCompaction(automatic: true, before: 42_900, done: true)))
        reads.pass(70); reads.look([("b", 43_800, 0, 70)]); reads.word(after: 1)
        check(reads.end(after: 5) == nil, "What it reads to compact, and the summary after it, is not the chat read again")
        let lost = SlowChat(.counted)
        lost.begin(); lost.pass(1)
        lost.say(.compaction(id: "z", ChatCompaction(automatic: true, before: nil, done: false)))
        lost.word(after: 10)
        let went = lost.end(after: 400), stopped = SlowChat(.counted)
        stopped.begin(); stopped.say(.compaction(id: "z", ChatCompaction(automatic: true, before: nil, done: false)))
        check(went == nil && stopped.end(after: 90, .cancelled)?.seconds == 90, "A compaction that came to nothing is not timed to the turn's end, and one that was stopped is until then")
    }

    // MARK: Looking while nobody does

    /// Waits until this is so, on a busy Mac too.
    @MainActor private static func lossUntil(_ so: () -> Bool) async throws { for _ in 0 ..< 1_000 where !so() { try await Task.sleep(for: .milliseconds(10)) } }

    @MainActor private static func lossWatched() async throws {
        let meter = ChatTurnMeter(), watch = ChatTurnWatch(meter), asked = Asked()
        var runs = false
        watch.pause = 0.2
        watch.line = 0.1
        watch.runs = { runs }
        watch.asks = { .init(sight: ChatEngineSight(way: .measured, name: "oMLX"), activity: { asked.next(); return EngineTurnActivity(loading: .init(seconds: 0.01, left: nil)) }) }
        func tell(_ event: ChatEvent) { meter.take(event, turn: "t"); watch.follow() }
        /// How often the engine is asked in a while in which it would be asked three times, once what was under way is through.
        func more() async throws -> Int {
            try await Task.sleep(for: .milliseconds(150))
            let before = asked.count
            try await Task.sleep(for: .milliseconds(700))
            return asked.count - before
        }
        let began = Date()
        tell(.turnStarted(id: "t"))
        try await lossUntil { asked.count >= 3 }
        let times = asked.times, gaps = zip([began] + times, times).map { $1.timeIntervalSince($0) }
        check(times.count >= 3 && gaps.allSatisfy { $0 >= 0.19 }, "While no word has come the engine is asked again and again though nobody looks, and never sooner than it should be: \(gaps)")
        try await lossUntil { meter.losses.wait?.loading != nil }
        check(meter.losses.wait?.loading == 0.01 && meter.engine == nil, "What it says is counted, and not shown to anybody")
        tell(.textDelta(id: "w", "Yes"))
        let writes = try await more()
        tell(.toolStarted(id: "c", name: "Bash", kind: .execute, title: "npm test"))
        let works = try await more()
        check(writes == 0 && works == 0, "Not once while it writes or a tool runs: \(writes), \(works)")
        runs = true
        tell(.toolFinished(id: "c", output: "", failed: false))
        let beside = try await more()
        check(beside == 0, "Nor while another call of the turn still runs: \(beside)")
        runs = false
        let before = asked.count
        try await lossUntil { asked.count > before }
        check(asked.count > before, "And again once the model alone is waited for")
        // The line at the turn's foot asks by itself while it shows.
        watch.line = 60
        meter.heard(EngineTurnActivity())
        let shown = try await more()
        check(shown == 0, "Not where the line has just asked: \(shown)")
        watch.line = 0
        meter.take(.turnEnded(.endTurn, usage: nil), turn: nil)
        watch.follow()
        let over = try await more()
        check(over == 0, "And no more once the turn is over: \(over)")
    }
}
