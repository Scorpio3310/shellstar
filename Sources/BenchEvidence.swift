import Foundation

// What a result can bear out beside who solved more: whether one harness took longer than another for each task it
// solved, and how large a gap in success a plan can tell from chance. The tests are over tasks, as those of success are.

extension BenchStats {
    /// The widest gap in time per task solved among a result's harnesses, and how easily chance alone makes one as wide.
    struct TimeGap: Equatable, Sendable {
        /// The harness that took longest for each task it solved, and the one that took least.
        var slowest: String
        var quickest: String
        /// How many times as long the slowest took.
        var ratio: Double
        /// How often a gap this wide comes of harnesses that are all alike.
        var p: Double
        /// The tasks that every one of the harnesses ran: what is compared.
        var tasks: Int
        /// Whether it may be said that one took longer: alike harnesses get as much at most one time in twenty.
        var sure: Bool { p < 0.05 }
    }

    /// The widest gap in time per task solved on a model, over the tasks that every harness ran, among those that solved
    /// something. A nil model takes each task on each model as a task of its own. Nil where there are not two to compare.
    static func timeGap(_ result: BenchResult, model: String? = nil) -> TimeGap? {
        struct Cell { var wall = 0.0, solved = 0.0, runs = 0.0 }
        var cells: [(id: String, tasks: [String: Cell])] = []
        for harness in result.harnesses {
            var tasks: [String: Cell] = [:]
            for run in result.runs(of: harness.id, model: model) {
                let key = model == nil && result.matrix ? result.model(of: run) + "|" + run.task : run.task
                tasks[key, default: Cell()].wall += run.wall
                tasks[key]!.solved += run.outcome == .passed ? 1 : 0
                tasks[key]!.runs += 1
            }
            if !tasks.isEmpty { cells.append((harness.id, tasks)) }
        }
        guard let first = cells.first else { return nil }
        let common = cells.dropFirst().reduce(Set(first.tasks.keys)) { $0.intersection($1.tasks.keys) }.sorted()
        let able = cells.filter { cell in common.contains { (cell.tasks[$0]?.solved ?? 0) > 0 } }
        guard able.count >= 2, let gap = timeGap(wall: able.map { cell in common.map { cell.tasks[$0]!.wall / cell.tasks[$0]!.runs } },
                                                 solved: able.map { cell in common.map { cell.tasks[$0]!.solved / cell.tasks[$0]!.runs } })
        else { return nil }
        return TimeGap(slowest: able[gap.slowest].id, quickest: able[gap.quickest].id, ratio: gap.ratio, p: gap.p, tasks: common.count)
    }

    /// The same of plain figures: for each harness, each task's mean time and the share of its runs that solved it. If the
    /// harnesses were alike, any of a task's results could have been any harness's. So their names are shuffled within
    /// each task, and p is the share of shuffles whose widest gap is at least the real one: every way of it for two
    /// harnesses on up to 13 tasks, else 5,000 from a fixed seed. A shuffle that leaves a harness without a solved task
    /// counts as at least as wide. Over fewer than six tasks two harnesses can't come below 0.05, as in the test of success.
    static func timeGap(wall: [[Double]], solved: [[Double]]) -> (slowest: Int, quickest: Int, ratio: Double, p: Double)? {
        let harnesses = wall.count, tasks = wall.first?.count ?? 0
        guard harnesses >= 2, tasks > 0, solved.count == harnesses else { return nil }
        func widest(_ time: [Double], _ share: [Double]) -> Double {
            var low = Double.infinity, high = 0.0
            for index in 0 ..< harnesses {
                guard share[index] > 1e-12 else { return .infinity }
                let per = time[index] / share[index]
                low = min(low, per)
                high = max(high, per)
            }
            return low > 0 ? high / low : .infinity
        }
        let times = wall.map { $0.reduce(0, +) }, shares = solved.map { $0.reduce(0, +) }
        let real = widest(times, shares)
        guard real.isFinite else { return nil }
        let per = zip(times, shares).map { $0 / $1 }
        let slowest = per.indices.max { per[$0] < per[$1] }!, quickest = per.indices.min { per[$0] < per[$1] }!
        let least = real * (1 - 1e-12)
        var hits = 0, tried = 0
        if harnesses == 2, tasks <= 13 {
            // The first task's names stay: swapping every task's gives the same gap.
            for pattern in 0 ..< 1 << (tasks - 1) {
                var time = [0.0, 0.0], share = [0.0, 0.0]
                for task in 0 ..< tasks {
                    let swap = (pattern >> task) & 1
                    time[0] += wall[swap][task]; time[1] += wall[1 - swap][task]
                    share[0] += solved[swap][task]; share[1] += solved[1 - swap][task]
                }
                if widest(time, share) >= least { hits += 1 }
                tried += 1
            }
        } else {
            var chance = Chance(state: 0x5EED_71AE_2026_1222), order = Array(0 ..< harnesses)
            (hits, tried) = (1, 1)
            for _ in 0 ..< 5000 {
                var time = [Double](repeating: 0, count: harnesses), share = time
                for task in 0 ..< tasks {
                    order.shuffle(using: &chance)
                    for index in 0 ..< harnesses {
                        time[index] += wall[order[index]][task]
                        share[index] += solved[order[index]][task]
                    }
                }
                if widest(time, share) >= least { hits += 1 }
                tried += 1
            }
        }
        return (slowest, quickest, real, Double(hits) / Double(tried))
    }

    /// The same numbers every time, so that a result always says the same (SplitMix64).
    struct Chance: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// A tool of a harness's that failed every time it was called: a fault of the benchmark's own until shown otherwise.
    struct DeadTool: Equatable, Sendable {
        var harness: String
        /// The tool by its name, or "search" in a result from before each tool was counted.
        var tool: String
        var calls: Int
        /// What it said, where that is known.
        var error: String?
    }
    /// How often a tool must have been called, in all of a harness's runs, before failing every time says something.
    static let fewestCalls = 3
    /// The tools that failed every time, of each harness over all its runs. Tools for the web are left out: a run has no
    /// network, by design and for every harness alike. In a result from before each tool was counted only the searches can
    /// be told, by the steps: OpenCode's failed in every run then, as it had no ripgrep.
    static func deadTools(_ result: BenchResult) -> [DeadTool] {
        result.harnesses.flatMap { harness -> [DeadTool] in
            let runs = result.runs(of: harness.id)
            var uses: [String: BenchTools.Use] = [:]
            for (name, use) in runs.compactMap(\.tools.each).flatMap({ $0 }) {
                uses[name, default: .init()].calls += use.calls
                uses[name]!.failed += use.failed
                uses[name]!.error = use.error ?? uses[name]!.error
            }
            let older = runs.filter { $0.tools.each == nil }.flatMap(\.steps).filter { $0.kind == .searched }
            if uses.isEmpty, !older.isEmpty {
                uses["search"] = .init(calls: older.count, failed: older.count(where: \.failed), error: older.last(where: \.failed)?.result)
            }
            return uses.filter { name, use in use.calls >= fewestCalls && use.failed == use.calls && !name.lowercased().contains("web") }
                .map { DeadTool(harness: harness.id, tool: $0.key, calls: $0.value.calls, error: $0.value.error) }
                .sorted { ($0.calls, $1.tool) > ($1.calls, $0.tool) }
        }
    }

    /// The smallest gap in success, as a share, that a plan tells as Clear four times in five: `smallestGap`, which reckons
    /// as if the test were a normal one, times what the exact test over so few tasks needs beyond it. The factors come of
    /// 1,200 made-up results for each gap in steps of 5 points, with the default variances. Between the counts of tasks
    /// they are drawn in a line; past 20 tasks the last ones stay. Nil where no gap can be told: below six tasks, and
    /// where even one that solves everything beside one that solves nothing is not told that often.
    static func tellableGap(tasks: Int, repeats: Int, variances: Variances = Variances()) -> Double? {
        guard tasks >= fewestTasks, let plain = smallestGap(tasks: tasks, repeats: repeats, variances: variances) else { return nil }
        // By runs of each task: six tasks need all six won, which one run of each does not give four times in five.
        let known: [(tasks: Int, once: Double?, thrice: Double, five: Double)] = [(6, nil, 2.0, 1.88), (8, 1.42, 1.38, 1.29), (11, 1.4, 1.29, 1.17), (20, 1.13, 1.2, 1.25)]
        func factor(_ row: (tasks: Int, once: Double?, thrice: Double, five: Double)) -> Double? { repeats < 2 ? row.once : repeats < 4 ? row.thrice : row.five }
        let above = known.first { $0.tasks >= tasks } ?? known.last!, below = known.last { $0.tasks <= tasks } ?? above
        guard let high = factor(above), let low = factor(below) else { return nil }
        let part = above.tasks == below.tasks ? 0 : Double(tasks - below.tasks) / Double(above.tasks - below.tasks)
        let gap = plain * (low + (high - low) * part)
        return gap < 1 ? gap : nil
    }
}
