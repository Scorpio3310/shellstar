import Foundation

// Whether a model has what the benchmark's tasks ask of it: time limits that go by its speed on this Mac, a context large
// enough, tool calls, and a warm-up each harness comes through. What a result keeps of it, and the words for it.

// MARK: Time limits by a model's speed

extension BenchPlan {
    /// The Patience a model this many times slower than the reference speed needs. Of 355 runs that solved their task,
    /// replayed at other Macs' speeds, a model 2.7 times slower would have ended only 25 to 78 of 100 inside Patience 1×.
    /// By these steps it is 95 or more of 100 up to 4 times slower, and 76 to 99 beyond. A model whose speed isn't known
    /// has the tasks' own limits.
    static func patience(slowness: Double?) -> Double {
        guard let slowness, slowness.isFinite else { return 1 }
        return slowness < 1.5 ? 1 : slowness < 2.5 ? 2 : 4
    }
    /// A model's Patience: by its own speed, or the one the person chose for all.
    func patience(of model: String) -> Double { bySpeed ? Self.patience(slowness: slowness[model]) : patience }

    /// Lets each model's Patience go by its speed: as Shellstar measured it, else as earlier results counted it. One whose
    /// speed neither knows is measured as the benchmark warms it up.
    mutating func fit(speeds: [String: Speed], history: [BenchResult]) {
        bySpeed = true
        slowness = [:]
        for chosen in lineup { slowness[chosen.id] = Self.slowness(speeds[chosen.id] ?? Self.speed(of: chosen.id, in: history)) }
        patience = lineup.map { patience(of: $0.id) }.max() ?? 1
    }
    /// A model's speed: writing as `BenchPace` timed it, and reading from the harnesses' own prompts in the warm-ups. Nil
    /// where its writing wasn't timed.
    static func speed(writing: Double?, warm: BenchUsage?) -> Speed? {
        guard let writing, writing > 0 else { return nil }
        let fresh = warm.map { $0.prompt - $0.cached } ?? 0, reading = warm?.reading ?? 0
        return Speed(generation: writing, prompt: fresh >= 1000 && reading > 0 ? Double(fresh) / reading : nil)
    }

    /// "1×", "2×".
    static func times(_ patience: Double) -> String { String(format: "%g×", patience) }
    /// What the time limits will be and why, before the start. Empty where the person chose Patience.
    var patienceText: String {
        guard bySpeed else { return "" }
        guard lineup.count == 1 else {
            let known = lineup.filter { slowness[$0.id] != nil }.map { "\($0.id) \(Self.times(patience(of: $0.id)))" }
            let open = lineup.filter { slowness[$0.id] == nil }.map(\.id)
            return "Each model's time limits go by its speed on this Mac" + (known.isEmpty ? "" : ": " + BenchAdvisor.list(known)) + "."
                + (open.isEmpty ? "" : " \(BenchAdvisor.list(open)) \(open.count == 1 ? "is" : "are") measured once loaded.")
        }
        guard let slow = slowness[model] else { return "The time limits go by \(model)'s speed on this Mac, which is measured once it is loaded." }
        let patience = patience(of: model)
        return patience == 1 ? "Each task has its own time limit: \(model) is fast enough for it on this Mac."
            : "Each task has \(Self.times(patience)) its time limit: on this Mac \(model) is about \(String(format: "%.1f", slow)) times slower than the limits were made for."
    }
}

/// How fast a loaded model writes, timed by two replies to one small task of code, a short one and a long one: what the
/// engine takes for any reply, and for reading the prompt, is in both and falls out. One short reply won't do: Qwen3 4B
/// wrote its 20 tokens of a tool call at 9 and at 60 tokens a second, where it writes a task at 120.
enum BenchPace {
    static let prompt = "Write a Python class for a bank account, with deposits, withdrawals, a history of both, and a test for each."
    static let short = 16, long = 272

    static func body(_ route: ToolProbe.Route, model: String, limit: Int) -> Data {
        var request: [String: Any] = ["model": model, "stream": false]
        switch route {
        case .responses:
            request["input"] = prompt
            request["max_output_tokens"] = limit
            request["store"] = false
        case .messages, .chat:
            request["messages"] = [["role": "user", "content": prompt]]
            request["max_tokens"] = limit
        }
        return (try? JSONSerialization.data(withJSONObject: request, options: [.sortedKeys])) ?? Data()
    }
    /// The tokens a reply says it wrote: `completion_tokens` of chat completions, `output_tokens` of the two others.
    static func written(_ data: Data) -> Int? {
        let usage = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["usage"] as? [String: Any]
        return usage?["completion_tokens"] as? Int ?? usage?["output_tokens"] as? Int
    }
    /// Tokens a second between two replies. Nil where they are too near each other to tell.
    static func speed(short: (written: Int, seconds: Double), long: (written: Int, seconds: Double)) -> Double? {
        let written = long.written - short.written, seconds = long.seconds - short.seconds
        return written >= 64 && seconds > 0.05 ? Double(written) / seconds : nil
    }
    static func measure(_ request: ToolProbe.Request) async -> Double? {
        func timed(_ limit: Int) async -> (written: Int, seconds: Double)? {
            let clock = SuspendingClock(), began = clock.now
            guard let (code, data) = try? await ToolProbe.post(request, body(request.route, model: request.model, limit: limit)), code == 200,
                  let written = written(data) else { return nil }
            return (written, BenchRunner.seconds(clock.now - began))
        }
        // Twice, and the faster counts: another program may take the Mac for a moment, and nothing makes a model too fast.
        var best: Double?
        for _ in 1 ... 2 {
            guard let first = await timed(short), let second = await timed(long) else { return best }
            if let speed = speed(short: first, long: second) { best = max(best ?? 0, speed) }
        }
        return best
    }
}

// MARK: Context and tool calls

extension BenchPlan {
    /// A caution before the start for a model whose context is under 64K. Of 358 runs of the Work suite 54 in 100 had a
    /// larger prompt than that. Nil where every model holds more, or doesn't say.
    var narrow: String? {
        guard suite.id != BenchOwn.suite else { return nil }
        let small = lineup.filter { ($0.window ?? .max) < 64 * 1024 }
        guard !small.isEmpty else { return nil }
        let names = BenchAdvisor.list(small.map { "\($0.id) (\(Catalog.size($0.window ?? 0)))" })
        return "\(names) \(small.count == 1 ? "has" : "have") a context under 64K. About half the runs of these tasks grow past that, so a harness "
            + "has to shorten its conversation on the way, or fails. The result then says as much of the context as of the model."
    }
    /// What to expect of a small model, said before the start: a 4B solved none of Quick's and Classic's tasks in our own
    /// checks (22 December 2026, Qwen3 4B in Pi and OpenCode, 20 runs, six of them ended by the engine's memory guard), and
    /// no model from 5B to 26B has been tried. Nil for a larger one, for one whose size nothing says, and for the
    /// person's own tasks.
    var small: String? {
        guard suite.id != BenchOwn.suite else { return nil }
        let little = lineup.filter { (Self.billions($0) ?? .infinity) < 15 }.map(\.id)
        guard !little.isEmpty else { return nil }
        return "\(BenchAdvisor.list(little)) \(little.count == 1 ? "is a small model" : "are small models") for these tasks: in our own tests a 4B solved none of Quick or Classic."
    }
    /// A model's size in billions of parameters: as its name says it ("qwen3.5:9b", "Qwen4-35B-A3B", "gemma-4-e4b"), else
    /// reckoned from its file, as if at 4 bits. The active part of a mixture of experts, "A3B", is not its size.
    static func billions(_ model: BenchSetup.Model) -> Double? {
        let parts = model.id.lowercased().split { !($0.isLetter || $0.isNumber || $0 == ".") }
        let named = parts.compactMap { part -> Double? in
            guard part.last == "b" else { return nil }
            return Double(part.dropLast().drop { $0 == "e" })
        }
        if let largest = named.max() { return largest }
        return model.sizeBytes.map { Double($0) / 1_000_000_000 / 0.58 }
    }
    /// Why a model's tasks are not run after the tool question.
    static func noTools(_ model: String, text: Bool, engine: String) -> String {
        text ? "\(model) wrote its tool call as text, and \(engine) didn't read it as one. A harness can't work without tool calls."
            : "\(model) made no tool call when it was asked for one, twice. A harness can't work without them."
    }
}

// MARK: What a result keeps

extension BenchResult {
    /// Whether each model's time limits went by its speed on this Mac.
    var bySpeed: Bool { settings.patienceBy == "speed" }
    /// What the result keeps of one of its models: its own entry, or in a result of one model what `setup` and `settings` say.
    func facts(of id: String) -> BenchSetup.Model {
        if let own = setup.models?.first(where: { $0.id == id }) { return own }
        return BenchSetup.Model(id: setup.model, window: setup.window, sizeBytes: setup.sizeBytes, effort: setup.effort, toolCheck: setup.toolCheck,
                                patience: bySpeed ? settings.patience : nil, slowness: settings.slowness)
    }
    /// Writes down what was learnt of one of its models. Patience and slowness of the whole are the slowest model's.
    mutating func note(_ id: String, _ change: (inout BenchSetup.Model) -> Void) {
        var facts = facts(of: id)
        change(&facts)
        if let index = setup.models?.firstIndex(where: { $0.id == id }) { setup.models?[index] = facts }
        if id == setup.model {
            setup.effort = facts.effort
            setup.toolCheck = facts.toolCheck
        }
        guard bySpeed else { return }
        let all = setup.models ?? [facts]
        settings.patience = all.compactMap(\.patience).max() ?? 1
        settings.slowness = all.compactMap(\.slowness).max()
    }
    /// Writes down a harness's warm-up on a model.
    mutating func warm(_ harness: String, _ model: String, _ cold: BenchColdStart) {
        guard let index = harnesses.firstIndex(where: { $0.id == harness }) else { return }
        if model == setup.model { harnesses[index].coldStart = cold }
        if matrix { harnesses[index].coldStarts = (harnesses[index].coldStarts ?? [:]).merging([model: cold]) { $1 } }
    }
    /// The Patience a model's tasks had.
    func patience(of model: String) -> Double { bySpeed ? facts(of: model).patience ?? 1 : settings.patience }
    /// Whether a harness's tasks on a model were not run, and whether any were not.
    func leftOut(_ harness: String, on model: String) -> Bool { coldStart(of: harness, model: model)?.leftOut == true }
    /// Whether what stopped the result says this already, as it does where nothing ran at all: once is enough.
    func says(_ item: BenchAdvice) -> Bool { state != .finished && problem?.contains(item.line ?? item.text) == true }
    var leftOut: Bool { harnesses.contains { harness in models.contains { leftOut(harness.id, on: $0) } } }

    /// "Patience 2× for this Mac's speed", "Patience 1× to 4× by each model's speed", or "Patience 2×" where the person chose it.
    var patienceWords: String {
        guard bySpeed else { return "Patience " + BenchPlan.times(settings.patience) }
        let each = models.map(patience(of:)), low = each.min() ?? 1, high = each.max() ?? 1
        return low == high ? "Patience \(BenchPlan.times(high)) for this Mac's speed"
            : "Patience \(BenchPlan.times(low)) to \(BenchPlan.times(high)) by each model's speed"
    }
}

extension BenchAdvisor {
    /// The harnesses that were left out, one line for each reason.
    static func leftOut(_ result: BenchResult) -> [BenchAdvice] {
        var found: [(why: String, who: [String])] = []
        for model in result.models {
            for harness in result.harnesses where result.leftOut(harness.id, on: model) {
                let why = BenchFormat.sentence(result.coldStart(of: harness.id, model: model)?.error ?? "It ended without a result")
                let who = harness.name + (result.matrix ? " on \(model)" : "")
                if let index = found.firstIndex(where: { $0.why == why }) { found[index].who.append(who) } else { found.append((why, [who])) }
            }
        }
        return found.map { why, who in
            let line = "\(list(who)) \(who.count == 1 ? "was" : "were") left out: \(why)"
            return BenchAdvice(kind: .leftOut, text: line + " That counts neither for nor against \(who.count == 1 ? "it" : "them").", line: line)
        }
    }
    /// What to say where results that stand side by side had other time limits, or a result's own models did. Nil where
    /// they were the same.
    static func limits(of results: [BenchResult]) -> String? {
        let each = results.flatMap { result in result.models.map { (model: $0, patience: result.patience(of: $0), own: result.bySpeed || result.settings.patience == 1) } }
        guard Set(each.map(\.patience)).count > 1 else { return nil }
        var said: [String] = []
        for one in each {
            let words = "\(one.model) \(BenchPlan.times(one.patience))" + (one.own ? "" : " (chosen by hand)")
            if !said.contains(words) { said.append(words) }
        }
        return "The time limits differed: \(list(said)). " + (each.allSatisfy(\.own) ? "Each had what its speed on that Mac asks for."
            : "A longer limit lets a model finish what a shorter one cuts off.")
    }
}
