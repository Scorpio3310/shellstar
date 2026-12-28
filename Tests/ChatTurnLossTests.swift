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
    var crowded = false
    /// What of `now` the Mac slept through.
    var slept: TimeInterval = 0
    var way: ChatEngineSight.Way?
    private var open: String?

    init(_ way: ChatEngineSight.Way?, engine: String = "oMLX", model: String = "m", words: ChatCacheWord = ChatCacheWord(), context: Int? = 42_900, thinks: Bool? = nil) {
        meter = ChatTurnMeter(scales: TokenScales(), words: words)
        self.way = way
        meter.writer = ("claude", model)
        meter.sight = { [weak self] in self?.way.map { ChatEngineSight(way: $0, name: engine, key: model, thinks: thinks) } }
        meter.crowded = { [weak self] in self?.crowded ?? false }
        meter.slept = { [weak self] in self?.slept ?? 0 }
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
    func sleep(_ seconds: TimeInterval) { now += seconds; slept += seconds }
    @discardableResult func end(after seconds: TimeInterval = 0, _ stop: ChatTurn.Stop = .endTurn, usage: ChatUsage? = nil) -> ChatTurnLoss? {
        now += seconds
        let id = open!
        open = nil
        meter.take(.turnEnded(stop, usage: usage), turn: nil, at: Self.start + now)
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

/// Keeps when it was asked, and answers what it is told to.
private final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [Bool?], asked: [Date] = []
    init(_ answers: [Bool?] = []) { self.answers = answers }
    var times: [Date] { lock.withLock { asked } }
    var count: Int { times.count }
    func next() -> Bool? { lock.withLock { asked.append(Date()); return answers.isEmpty ? nil : answers.count == 1 ? answers[0] : answers.removeFirst() } }
}

extension Tests {
    @MainActor static func chatTurnLoss() async throws {
        lossWords()
        lossHeights()
        lossMeasured()
        lossLine()
        lossCompacted()
        lossCounted()
        lossAsleep()
        lossWhose()
        try await lossWatched()
        try await lossHolds()
        try await lossChosen()
    }

    /// The chat itself says what was chosen, also where the harness has said the new model before it answers.
    @MainActor private static func lossChosen() async throws {
        let engine = FakeChatEngine(efforts: ["low", "medium"]), chat = ChatSessionController(harness: "claude", folder: "/p", model: "a", session: nil) { _ in engine }
        chat.begin()
        try await lossUntil { chat.phase == .running }
        chat.meter.take(.turnStarted(id: "t"), turn: "t")
        /// What the next request has another of than the last one, once that is answered.
        func next() -> Set<ChatTurnLoss.Change> {
            chat.meter.take(.textDelta(id: "w", "Yes"), turn: "t")
            chat.meter.take(.turnEnded(.endTurn, usage: nil), turn: nil)
            chat.meter.take(.turnStarted(id: "t"), turn: "t")
            return Set(chat.meter.losses.wait?.changes ?? [])
        }
        try await chat.setModel("b")
        try await chat.setEffort("low")
        let other = next()
        try await chat.setModel("a")
        try await chat.setEffort("medium")
        try await chat.setModel("b")
        try await chat.setEffort("low")
        let back = next()
        try await chat.setEffort(nil)
        let own = next()
        check(other == [.model, .effort] && back.isEmpty && own == [.effort] && next().isEmpty, "What the chat's menus choose is compared with what the last request went with: \(other), \(back), \(own)")
        await chat.end()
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
        let said = turn({ $0.meter.change(.effort, from: "low", to: "medium") }, look: { $0.look(again, waiting: ["a"]) })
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
        steps.meter.change(.model, from: "n", to: "m")
        steps.begin()
        for index in 0 ..< 6 {
            if index > 0 { steps.tool() }
            steps.pass(20); steps.look([("r\(index)", 43_000, 0, 20)]); steps.word(after: 1); steps.told(input: 43_000, cached: 0, context: 43_000)
        }
        let many = steps.end(after: 1)
        check(many?.requests == 6 && many?.long == "2 min went to reading the chat again" && many?.detail?.hasSuffix("a second time, in 6 requests.") == true,
              "Six requests that each read the chat again are one cause, and what changed before the first is no reason of all: \(many?.long ?? "nothing")")
        // The reason.
        func after(_ changes: [ChatTurnLoss.Change]) -> ChatTurnLoss.Change? {
            turn({ chat in for change in changes { if case .started(let name) = change { chat.meter.starts(name, with: 42_900) } else { chat.meter.change(change, from: "a", to: "b") } } }, look: { $0.look(again) })?.change
        }
        check(after([.effort, .model]) == .model && after([.started("Pi"), .effort]) == .effort && after([.started("Pi")]) == .started("Pi") && after([]) == nil, "Of several reasons one is said: the model, else the effort, else the new start")
        // There and back before the next message: it goes with what the last one went with.
        func chosen(_ steps: [(ChatTurnLoss.Change, String?, String?)]) -> ChatTurnLoss.Change? { turn({ chat in steps.forEach { chat.meter.change($0, from: $1, to: $2) } }, look: { $0.look(again) })?.change }
        check(chosen([(.effort, "low", "medium"), (.effort, "medium", "low")]) == nil && chosen([(.model, "a", "b"), (.model, "b", "a")]) == nil && chosen([(.effort, nil, "low"), (.effort, "low", nil)]) == nil,
              "What was changed and put back before the message is no reason")
        check(chosen([(.effort, "low", "medium"), (.effort, "medium", "high")]) == .effort && chosen([(.model, "a", "b"), (.effort, "low", "high"), (.model, "b", "a")]) == .effort, "What is another one after two changes is")
        for back in [true, false] {
            let twice = SlowChat(.measured)
            twice.meter.change(.effort, from: "low", to: "medium")
            twice.begin(); twice.pass(1)
            // While the model is waited for: this request went with the medium one.
            twice.meter.change(.effort, from: "medium", to: "low")
            if !back { twice.meter.change(.effort, from: "low", to: "medium") }
            twice.word(after: 1); twice.told(input: 900, cached: 42_000, context: 43_000); twice.end(after: 5)
            twice.begin(); twice.pass(111); twice.look(again); twice.word(after: 1)
            let loss = twice.end(after: 5)
            check(loss?.cause == .read && loss?.change == (back ? .effort : nil), "Each message is told by the one before it: \(loss?.long ?? "nothing")")
        }
        let used = SlowChat(.measured)
        used.meter.change(.effort, from: "low", to: "medium")
        used.begin(); used.word(after: 3); used.told(input: 900, cached: 42_000, context: 43_000)
        used.tool(); used.pass(111); used.look(again); used.word(after: 1)
        check(used.end(after: 5).map { $0.cause == .read && $0.change == nil } == true, "A change is a reason for the first request after it alone")
        let during = SlowChat(.measured)
        during.begin(); during.pass(100); during.meter.change(.effort, from: "low", to: "medium"); during.pass(11); during.look(again); during.word(after: 1)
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

    // MARK: The harness's count

    @MainActor private static func lossCounted() {
        /// A wait of 120 seconds on Ollama, after which the harness counts this.
        func turn(_ words: ChatCacheWord = ChatCacheWord(), input: Int?, cached: Int?, model: String = "m", output: Int = 9, _ set: (SlowChat) -> Void = { _ in }, during: (SlowChat) -> Void = { _ in }) -> ChatTurnLoss? {
            let chat = SlowChat(.counted, engine: "Ollama", model: model, words: words)
            set(chat)
            chat.begin(); chat.pass(60); during(chat); chat.word(after: 60)
            chat.told(input: input, cached: cached, context: 43_000, output: output)
            return chat.end(after: 30)
        }
        let words = ChatCacheWord()
        check(turn(words, input: 43_000, cached: 0) == nil, "A count of 0 from an engine that never said more may be no count at all")
        check(turn(words, input: 1_000, cached: 42_000) == nil, "A chat that came from the cache was not read again")
        let said = turn(words, input: 43_000, cached: 0) { $0.meter.change(.model, from: "n", to: "m") }
        check(said?.long == "about 2 min went to reading the chat again, after the model changed" && said?.tokens == 42_900
              && said?.detail == "The model read 42,900 tokens a second time. Timed by the wait for its first word, as Ollama doesn't say what it does.",
              "Once it has said more, 0 is 0: \(said?.long ?? "nothing")")
        check(turn(words, input: 43_000, cached: 0, model: "other") == nil, "What one model's runner says vouches for no other's")
        check(turn(words, input: 43_000, cached: nil) == nil && turn(words, input: nil, cached: nil) == nil, "A count that is missing is none")
        check(turn(words, input: 100_000, cached: 40_000) == nil && turn(words, input: 14_000, cached: 29_000) == nil, "A long new message, or a third of the chat, is no loss")
        let part = turn(words, input: 60_000, cached: 2_900)
        check(part?.tokens == 40_000 && part?.seconds == 80, "The part of the wait that the new words took is not blamed on it: \(part?.seconds ?? 0)")
        check(turn(words, input: 43_000, cached: 0) { $0.crowded = true } == nil
              && turn(words, input: 43_000, cached: 0, during: { $0.crowded = true; $0.meter.beside(); $0.crowded = false }) == nil
              && turn(words, input: 43_000, cached: 0, during: { $0.meter.agents(true); $0.meter.agents(false) }) == nil,
              "While another chat or an agent was at work on the engine, the wait measures nothing")
        check(turn(words, input: 43_000, cached: 0, during: { $0.say(.notice(id: "r", ChatNote(level: .info, text: "Trying again", retry: .init(attempt: 1)))) }) == nil, "Nor where the harness waited to ask again")
        // A harness that keeps the thinking to itself, or sends a long call whole: the first word comes when most is written.
        let some = turn(words, input: 43_000, cached: 0, output: 251)
        check(turn(words, input: 43_000, cached: 0, output: 3_000) == nil && turn(words, input: 43_000, cached: 0, output: 451) == nil && some?.seconds == 90, "What the model wrote unseen is not blamed on reading, and where that may be most of the wait nothing is said: \(some?.seconds ?? 0)")
        // The harness's own start is no reading.
        check(turn(words, input: 43_000, cached: 0) { $0.meter.starts("Claude Code", with: 42_900) } == nil, "A harness that hasn't said that it runs may have been starting all that time")
        let up = turn(words, input: 43_000, cached: 0, { $0.meter.starts("Claude Code", with: 42_900) }, during: { $0.meter.started(at: SlowChat.start + $0.now - 20) })
        check(up?.long == "about 1 min 20 s went to reading the chat again, after Claude Code started again", "What it needed until it said so is left out: \(up?.long ?? "nothing")")

        // The model was not there, and is.
        func load(_ words: ChatCacheWord = ChatCacheWord(), context: Int? = 42_900, input: Int = 43_000, cached: Int? = nil, absent: Bool, came: Bool, late: Bool = false, _ set: (SlowChat) -> Void = { _ in }) -> SlowChat {
            let chat = SlowChat(.counted, engine: "Ollama", words: words, context: context)
            set(chat)
            chat.meter.goes()
            if absent { chat.meter.absent() }
            chat.begin(); chat.word(after: 131)
            let number = chat.meter.losses.answered?.number ?? 0
            if came, !late { chat.meter.came(in: number) }
            chat.told(input: input, cached: cached, context: input)
            chat.end(after: 50)
            if came, late { chat.meter.came(in: number) }
            return chat
        }
        let loaded = load(absent: true, came: true)
        check(loaded.loss?.long == "about 2 min 10 s went to loading the model and reading the chat again" && loaded.meter.figures["t2"]?.prefill == nil,
              "Ollama had let the model go: loading and reading, by the wait for the first word, which is no reading speed: \(loaded.loss?.long ?? "nothing")")
        check(load(absent: true, came: true, late: true).loss == loaded.loss && load(absent: true, came: true, late: true).meter.figures["t2"]?.prefill == nil, "Also where the answer comes after a short reply is over")
        check(load(absent: false, came: true).loss == nil && load(absent: true, came: false).loss == nil, "There before, or never found under that name: nothing is known of a load")
        check(load(context: nil, absent: true, came: true).loss == nil, "On a chat's first turn the harness's own long start can't be told from the load")
        check(load(absent: true, came: true) { $0.crowded = true }.loss == nil && load(cached: 40_000, absent: true, came: true).loss == nil,
              "Nor is it said beside another chat, or where the engine still had the chat after all")
        // A short chat, and a long message that is read for the first time.
        check(load(context: 5_000, input: 65_000, absent: true, came: true).loss == nil && load(context: 5_000, input: 65_000, absent: true, came: true, late: true).loss == nil
              && load(context: 5_000, input: 6_000, absent: true, came: true).loss?.cause == .loadedAndRead,
              "Most of the wait went to what was new: that is not the chat read again")
        // OpenCode and the like tell no tokens of a reply: then only what came first says whether the model was at it before.
        func untold(_ first: ChatEvent, thinks: Bool?, after: Int? = 43_100, atEnd: Bool = false) -> ChatTurnLoss? {
            let chat = SlowChat(.counted, engine: "Ollama", thinks: thinks)
            chat.meter.absent()
            chat.begin(); chat.pass(131); chat.say(first)
            chat.meter.came(in: chat.meter.losses.answered?.number ?? 0)
            if let after, !atEnd { chat.say(.usage(ChatUsage(context: after))) }
            return chat.end(after: 50, usage: atEnd ? ChatUsage(context: after) : nil)
        }
        let plain = ChatEvent.textDelta(id: "x", "Yes"), thought = ChatEvent.thinkingDelta(id: "x", "Let me see"), call = ChatEvent.toolStarted(id: "x", name: "write", kind: .edit, title: "a")
        check(untold(plain, thinks: false)?.cause == .loadedAndRead && untold(thought, thinks: true)?.cause == .loadedAndRead && untold(plain, thinks: true) == nil && untold(plain, thinks: nil) == nil
              && untold(call, thinks: false) == nil && untold(.text(id: "x", "Yes"), thinks: false) == nil,
              "A model that may have thought or written before anything showed: its wait is not called loading")
        check(untold(plain, thinks: false, atEnd: true)?.cause == .loadedAndRead && untold(plain, thinks: false, after: 90_000) == nil && untold(plain, thinks: false, after: 90_000, atEnd: true) == nil
              && untold(plain, thinks: false, after: nil) == nil, "They say how long the chat is then: not where much came to it, nor where that isn't said")
        let later = SlowChat(.counted, engine: "Ollama")
        later.meter.absent(); later.meter.goes()
        later.begin(); later.word(after: 128); later.meter.came(in: later.meter.losses.answered?.number ?? 0)
        check(later.end(after: 50) == nil, "What was seen before an earlier message says nothing of this one")
    }

    // MARK: Whose figures the engine's are

    @MainActor private static func lossWhose() {
        /// A turn in a harness that tells no tokens, of which the engine said this while it read and while it wrote.
        func turn(agents: Bool = false, _ look: (SlowChat) -> Void) -> ChatTurnFigures? {
            let chat = SlowChat(.measured, context: nil)
            chat.meter.agents(agents)
            chat.begin(); chat.pass(4)
            look(chat)
            chat.word(after: 1)
            for _ in 0 ..< 4 { chat.pass(1); chat.say(.textDelta(id: "w", " and one more word of it")) }
            chat.end(after: 1)
            return chat.meter.figures["t1"]
        }
        let own = turn { $0.look([("a", 40_000, 30_000, 3)]); $0.look(writing: ["a"]) }
        check(own?.cached == 0.75 && own?.prefill == 380 && own?.generation == 30, "What the engine says of the one request on the model is this chat's: \(String(describing: own))")
        let beside = turn { $0.look([("a", 40_000, 30_000, 3), ("b", 9_000, 0, 1)]); $0.look(writing: ["a", "b"]) }, agent = turn(agents: true) { $0.look([("a", 40_000, 30_000, 3)]); $0.look(writing: ["a"]) }
        check([beside, agent].allSatisfy { $0?.cached == nil && $0?.prefill == nil && $0?.about == true && $0?.generation != 30 && ($0?.output ?? 0) > 10 },
              "Of two requests, or beside an agent, none of it is: the app's own count stands, and is marked: \(String(describing: beside)), \(String(describing: agent))")
        let started = turn { $0.look(writing: ["a"]) }
        check(started?.about == true && (started?.output ?? 0) > 10, "Nor are the five tokens that it had written at the last look all of a longer reply: \(started?.output ?? 0)")
    }

    // MARK: The Mac's sleep

    /// The lid was closed for a night in the middle of it.
    @MainActor private static func lossAsleep() {
        let night: TimeInterval = 8 * 3_600
        func load(before: TimeInterval, after: TimeInterval) -> (loss: ChatTurnLoss?, figures: ChatTurnFigures?) {
            let chat = SlowChat(.counted, engine: "Ollama")
            chat.meter.absent()
            chat.begin(); chat.pass(before); chat.sleep(night); chat.word(after: after)
            chat.meter.came(in: chat.meter.losses.answered?.number ?? 0)
            chat.told(input: 43_000, cached: nil, context: 43_000)
            return (chat.end(after: 30), chat.meter.figures["t2"])
        }
        let long = load(before: 60, after: 70)
        check(long.loss?.long == "about 2 min 10 s went to loading the model and reading the chat again" && load(before: 20, after: 20).loss == nil,
              "A night's sleep is no reading: \(long.loss?.long ?? "nothing"), \(load(before: 20, after: 20).loss?.long ?? "nothing")")
        check(long.figures?.firstToken == night + 130, "The first word came when it came: \(long.figures?.firstToken ?? 0)")
        let reads = SlowChat(.counted, engine: "Ollama")
        reads.begin(); reads.pass(5); reads.sleep(night); reads.word(after: 5); reads.told(input: 5_000, cached: 40_000, context: 45_000)
        reads.end(after: 3)
        check(reads.meter.figures["t2"]?.prefill == 500, "Nor does the reading speed have the night in it: \(reads.meter.figures["t2"]?.prefill ?? 0) tok/s")
        for way in [ChatEngineSight.Way.measured, .counted] {
            let chat = SlowChat(way)
            chat.begin(); chat.pass(1)
            chat.say(.compaction(id: "z", ChatCompaction(automatic: true, before: nil, done: false)))
            chat.pass(20); chat.sleep(night); chat.pass(50)
            chat.say(.compaction(id: "z", ChatCompaction(automatic: true, before: 90_000, done: true)))
            chat.word(after: 5)
            let loss = chat.end(after: 40)
            check(loss?.long == "1 min 10 s went to compacting the conversation", "Nor compacting: \(loss?.long ?? "nothing")")
        }
        let line = SlowChat(.counted), since = SlowChat.start + line.now
        line.meter.stands(ChatHeld(ahead: .chats("design-system", more: 0), since: since), at: since)
        line.pass(100); line.sleep(night); line.pass(100)
        line.meter.stands(nil, at: SlowChat.start + line.now)
        line.begin(); line.word(after: 3)
        let waited = line.end(after: 45)
        check(waited?.long == "waited 3 min 20 s for design-system first", "Nor the wait for another chat: \(waited?.long ?? "nothing")")
        // What was asleep before the message counts for nothing either, and the engine's own times are held against the time awake.
        let later = SlowChat(.measured)
        later.sleep(night)
        later.begin(); later.pass(111); later.look([("a", 43_800, 2_100, 110)]); later.word(after: 1)
        check(later.end(after: 48)?.long == "1 min 48 s went to reading the chat again", "A chat of the day after")
        let moment = LaterMoment.now()
        check(moment.slept == moment.slept.rounded() && moment.slept >= 0 && LaterMoment.now().slept - moment.slept < 2, "The Mac's own sleep, in whole seconds: \(moment.slept)")
        check(abs(later.meter.wall(SlowChat.start + 5).timeIntervalSince(SlowChat.start) - night - 5) < 0.001, "And a moment without it as the wall's clock had it")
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
        watch.asks = { .init(sight: ChatEngineSight(way: .measured, name: "oMLX", key: "m"), activity: { _ = asked.next(); return EngineTurnActivity(loading: .init(seconds: 0.01, left: nil)) }) }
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

        // Whether the model is there: asked as the message goes and once after the first word, and of nobody but an engine on this Mac.
        func goes(_ answers: [Bool?], way: ChatEngineSight.Way?, steps: Int = 1) async throws -> (asked: Int, wait: ChatTurnLosses.Wait?) {
            let meter = ChatTurnMeter(), watch = ChatTurnWatch(meter), asked = Asked(answers)
            watch.asks = { way.map { .init(sight: ChatEngineSight(way: $0, name: "Ollama", key: "m"), holds: { asked.next() }) } }
            /// Until it has been asked so often, and what it answered is taken in.
            func asks(_ count: Int) async throws {
                try await lossUntil { asked.count >= count || way != .counted }
                try await Task.sleep(for: .milliseconds(80))
            }
            watch.goes()
            try await asks(1)
            meter.take(.turnStarted(id: "t"), turn: "t"); watch.follow()
            for step in 0 ..< steps {
                meter.take(.textDelta(id: "w\(step)", "Yes"), turn: "t"); watch.follow()
                meter.take(.textDelta(id: "w\(step)", "."), turn: "t"); watch.follow()
            }
            try await asks(answers.first == false ? 2 : 1)
            return (asked.count, meter.losses.answered)
        }
        let came = try await goes([false, true], way: .counted), there = try await goes([true], way: .counted), never = try await goes([false, false], way: .counted)
        check(came.asked == 2 && came.wait?.absent == true && came.wait?.came == true && there.asked == 1 && there.wait?.absent == false && never.asked == 2 && never.wait?.came == false,
              "A model is looked for as the message goes, and again only where it was missing: \(came.asked), \(there.asked), \(never.asked)")
        let silent = try await goes([nil], way: .counted), measured = try await goes([false], way: .measured), cloud = try await goes([false], way: nil)
        check(silent.asked == 1 && silent.wait?.absent == false && measured.asked == 0 && cloud.asked == 0, "One that doesn't say is asked no more, oMLX says it otherwise, and a cloud model or another computer is not asked at all")
    }

    // MARK: Whether an engine has a model in memory

    @MainActor private static func lossHolds() async throws {
        let router = Data(#"{"data": [{"id": "a", "status": {"value": "loaded"}}, {"id": "b", "status": {"value": "unloaded"}}, {"id": "c", "status": {"value": "loading"}}, {"id": "d"}]}"#.utf8)
        func llama(_ name: String) -> Bool? { EndpointEngine.holds([name], in: router, preset: .llama) }
        let studio = Data(#"{"models": [{"key": "a", "loaded_instances": [{"id": "a"}]}, {"key": "b", "loaded_instances": []}, {"key": "c"}]}"#.utf8)
        func lm(_ name: String) -> Bool? { EndpointEngine.holds([name], in: studio, preset: .lmstudio) }
        check(llama("a") == true && llama("b") == false && llama("c") == false && llama("d") == nil && llama("x") == nil, "llama-server's router says which model it has, and a server of one model says nothing of it")
        check(lm("a") == true && lm("b") == false && lm("c") == nil && lm("x") == nil && EndpointEngine.holds(["a"], in: Data("[]".utf8), preset: .lmstudio) == nil, "LM Studio by the instances it has loaded")
    }
}
