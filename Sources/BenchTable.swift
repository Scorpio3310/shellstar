import Foundation

/// Some runs of one task: a model's with every harness, a harness's on every model, or one pair's.
struct BenchTile: Equatable {
    var runs: [BenchRun] = []
    /// Why this Mac can't run the task.
    var left: String?

    enum State: Equatable { case none, solved, sometimes, never }
    var solved: Int { runs.count { $0.outcome == .passed } }
    var share: Double { runs.isEmpty ? 0 : Double(solved) / Double(runs.count) }
    var state: State { runs.isEmpty ? .none : solved == runs.count ? .solved : solved == 0 ? .never : .sometimes }
    /// "9/12": the runs, never a percentage, so that one run is seen to be one.
    var count: String { "\(solved)/\(runs.count)" }
    /// Every run failed by the harness itself: that says nothing of the model.
    var harnessOnly: Bool { state == .never && runs.allSatisfy { $0.outcome.crash && !BenchStats.cutOff($0).is } }

    var words: String {
        switch state {
        case .none: left.map { "Not run: " + $0 } ?? "Not run yet"
        case .solved: runs.count == 1 ? "Solved in its one run" : "Solved in all \(runs.count) runs"
        case .never: runs.count == 1 ? "Not solved in its one run" : "Solved in none of \(runs.count) runs"
        case .sometimes: "Solved in \(solved) of \(runs.count) runs"
        }
    }
    /// The same with why the others failed, for the tooltip and VoiceOver.
    var whole: String {
        let reasons = BenchWhy.reasons(runs)
        return words + (reasons.isEmpty ? "" : ". Why not: " + reasons)
    }
}

/// A model's name in two short lines, "Qwen4" and "35B-A3B": a column has no room for the whole, which its tooltip has.
struct BenchModelName: Equatable {
    let family: String
    let size: String
    /// The quantization and what else follows.
    let rest: String

    init(_ id: String) {
        // A name with an owner, "mlx-community/Qwen3-8B-4bit", and Ollama's, "qwen3:8b-q4_K_M".
        let last = id.split(separator: "/").last.map(String.init) ?? id
        let parts = last.split(whereSeparator: { $0 == "-" || $0 == ":" }).map(String.init)
        guard let number = parts.firstIndex(where: { $0.range(of: #"^\d+(\.\d+)?[bB]$"#, options: .regularExpression) != nil }), number > 0 else {
            (family, size, rest) = ("", last, "")
            return
        }
        var end = number + 1
        if end < parts.count, parts[end].range(of: #"^[aA]\d+(\.\d+)?[bB]$"#, options: .regularExpression) != nil { end += 1 }
        family = parts[..<number].joined(separator: "-")
        size = parts[number ..< end].joined(separator: "-")
        rest = parts[end...].joined(separator: " ")
    }
    /// "Qwen4-35B-A3B", for a sentence.
    var short: String { family.isEmpty ? size : family + "-" + size }

    /// Short names for models shown together: where two are the same but for their quantization, each says its own.
    static func shorts(_ ids: [String]) -> [String: String] {
        let names = Dictionary(ids.map { ($0, BenchModelName($0)) }, uniquingKeysWith: { $1 })
        let shared = Dictionary(grouping: names.values, by: \.short).filter { $0.value.count > 1 }
        return names.mapValues { name in shared[name.short] == nil ? name.short : ([name.short, name.rest].filter { !$0.isEmpty }.joined(separator: " ")) }
    }
}

/// The tasks of a result against its models or its harnesses: what the window's Tasks page shows, worked out without a view.
struct BenchTable {
    enum By: String, CaseIterable { case models, harnesses }
    enum Order: String, CaseIterable {
        case differ, ability, suite
        var title: String {
            switch self {
            case .differ: "What Differs First"
            case .ability: "By Ability"
            case .suite: "As They Run"
            }
        }
    }
    struct Column: Identifiable, Equatable {
        var id: String
        var top: String
        var bottom: String
        /// Its size on the disk, for a model.
        var note = ""
        /// Its whole name, for the tooltip, the pane and VoiceOver.
        var full: String
        var model: String?
        var harness: String?
    }
    struct Group: Identifiable, Equatable {
        var title: String
        var tasks: [String]
        /// Shown as one line that opens.
        var folded = false
        var id: String { title }
    }

    let columns: [Column]
    private(set) var groups: [Group] = []
    /// The tasks this Mac can run.
    let tasks: [String]
    private let runs: [String: [BenchRun]]
    private let left: [String: String]
    /// The columns of which nothing ran, as each of their harnesses was left out after its warm-up.
    private let out: Set<String>

    /// `only`: the harness whose runs count where the columns are models, or the model where they are harnesses. Nil for all.
    init(_ result: BenchResult, by: By, only: String? = nil, order: Order, words: BenchWords = .shipped) {
        let sizes = Dictionary((result.setup.models ?? [.init(id: result.setup.model, sizeBytes: result.setup.sizeBytes)]).map { ($0.id, $0.sizeBytes) }, uniquingKeysWith: { $1 })
        switch by {
        case .models:
            let names = result.models.map { ($0, BenchModelName($0)) }, twins = Dictionary(grouping: names, by: \.1.short).filter { $0.value.count > 1 }
            columns = names.map { id, name in
                let size = sizes[id].flatMap { $0 }.map { "\(max(1, Int((Double($0) / 1e9).rounded()))) GB" } ?? ""
                return Column(id: id, top: name.family, bottom: name.size, note: twins[name.short] == nil ? size : name.rest, full: id, model: id, harness: only)
            }
        case .harnesses:
            columns = result.harnesses.map { harness in
                // "Claude Code" in two lines, as a model's name is.
                let words = harness.name.split(separator: " ", maxSplits: 1).map(String.init)
                return Column(id: harness.id, top: words.count > 1 ? words[0] : "", bottom: words.last ?? harness.name, full: harness.name, model: only, harness: harness.id)
            }
        }
        var runs: [String: [BenchRun]] = [:]
        let places = Dictionary(result.harnesses.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        for run in result.counted {
            let model = result.model(of: run)
            guard only == nil || only == (by == .models ? run.harness : model) else { continue }
            runs[run.task + "|" + (by == .models ? model : run.harness), default: []].append(run)
        }
        // A cell's runs by harness, then by model, each in the order it was repeated.
        let models = Dictionary(result.models.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        func place(_ run: BenchRun) -> (Int, Int, Int) { (places[run.harness] ?? 99, models[result.model(of: run)] ?? 99, run.repeat) }
        self.runs = runs.mapValues { $0.sorted { place($0) < place($1) } }
        left = Dictionary(result.skipped.map { ($0.task, $0.reason) }, uniquingKeysWith: { a, _ in a })
        out = Set(columns.filter { column in
            let pairs = (column.harness.map { [$0] } ?? result.harnesses.map(\.id)).flatMap { harness in (column.model.map { [$0] } ?? result.models).map { (harness, $0) } }
            return !pairs.isEmpty && pairs.allSatisfy { result.leftOut($0.0, on: $0.1) }
        }.map(\.id))
        tasks = result.suite.tasks.filter { [left] in left[$0] == nil }
        groups = arranged(order, all: result.suite.tasks, words: words, by: by)
    }

    /// Whether nothing of a column ran, as its harnesses were left out: what stands over the table says why.
    func gone(_ column: Column) -> Bool { out.contains(column.id) }
    func tile(_ task: String, _ column: Column) -> BenchTile {
        BenchTile(runs: runs[task + "|" + column.id] ?? [], left: left[task] ?? (out.contains(column.id) ? "left out after its warm-up" : nil))
    }

    private func arranged(_ order: Order, all: [String], words: BenchWords, by: By) -> [Group] {
        let out = all.filter { left[$0] != nil }, away = Group(title: "Not run on this Mac", tasks: out, folded: true)
        func filled(_ groups: [Group]) -> [Group] { groups.filter { !$0.tasks.isEmpty } }
        switch order {
        case .suite:
            return filled([Group(title: "In the order they run", tasks: tasks), away])
        case .ability:
            let known = BenchWords.Ability.allCases.map { ability in Group(title: ability.title, tasks: tasks.filter { words[$0]?.ability == ability }) }
            return filled(known + [Group(title: "Other tasks", tasks: tasks.filter { words[$0] == nil }), away])
        case .differ:
            let tiles = Dictionary(uniqueKeysWithValues: tasks.map { task in (task, columns.map { tile(task, $0) }) })
            func ran(_ task: String) -> [BenchTile] { tiles[task]!.filter { $0.state != .none } }
            let waiting = tasks.filter { ran($0).isEmpty }, tried = tasks.filter { !ran($0).isEmpty }
            let every = tried.filter { ran($0).allSatisfy { $0.state == .solved } }, none = tried.filter { ran($0).allSatisfy { $0.state == .never } }
            // The hardest first: the task that the smallest share of its runs solved, the columns weighing the same.
            func share(_ task: String) -> Double { ran(task).map(\.share).reduce(0, +) / Double(ran(task).count) }
            let rest = tried.filter { !every.contains($0) && !none.contains($0) }.enumerated().sorted { (share($0.element), $0.offset) < (share($1.element), $1.offset) }.map(\.element)
            let one = columns.count == 1, who = by == .models ? "model" : "harness"
            let whole = every.allSatisfy { ran($0).count == columns.count }
            // Where all is solved, there is nothing to fold it away for.
            return filled([Group(title: one ? "Solved sometimes" : "Not solved by all, the hardest first", tasks: rest),
                           Group(title: one ? "Not solved" : "Solved by none", tasks: none),
                           Group(title: one ? "Solved" : "Solved by every \(who)\(whole ? "" : " that ran it")" + (every.contains { task in ran(task).contains { $0.runs.count > 1 } } ? ", every time" : ""),
                                 tasks: every, folded: !one && !(rest.isEmpty && none.isEmpty)),
                           Group(title: "Not run yet", tasks: waiting), away])
        }
    }

    /// How many of the tasks a column solved in every run. Nil where none of them has run: a 0 says that it tried.
    func solved(_ column: Column) -> Int? { ran(column) > 0 ? tasks.count { tile($0, column).state == .solved } : nil }
    /// How many of the tasks have a run of a column that counts.
    func ran(_ column: Column) -> Int { tasks.count { !tile($0, column).runs.isEmpty } }
    /// Whether every column that has begun is through with every task, so that one number says what all of them are out of.
    var through: Bool { columns.allSatisfy { [0, tasks.count].contains(ran($0)) } }
    /// What stands before the columns' numbers, and each column's: "Solved, of 11" with "9", "0" and "–", or where some have
    /// run only a part, "Solved, of those run" with "4/6".
    var heading: String {
        let repeated = columns.contains { column in tasks.contains { tile($0, column).runs.count > 1 } }
        return (repeated ? "Solved every time" : "Solved") + (through ? ", of \(tasks.count)" : ", of those run")
    }
    func score(_ column: Column) -> String {
        guard let solved = solved(column) else { return "–" }
        return through ? "\(solved)" : "\(solved)/\(ran(column))"
    }
    /// The same for VoiceOver, with the time.
    func spoken(_ column: Column) -> String {
        guard let solved = solved(column) else { return "None of its tasks has run" }
        let ran = ran(column)
        return "Solved \(solved) of " + (ran == tasks.count ? "\(ran) \(ran == 1 ? "task" : "tasks")" : "the \(ran) \(ran == 1 ? "task" : "tasks") that ran")
            + (perSolved(column).map { ", \(BenchFormat.duration($0)) for each" } ?? "")
    }
    /// Seconds spent for each task solved, the runs that failed counted too, and each task once however often it ran.
    func perSolved(_ column: Column) -> Double? {
        var wall = 0.0, solved = 0.0
        for task in tasks {
            let tile = tile(task, column)
            guard !tile.runs.isEmpty else { continue }
            wall += tile.runs.map(\.wall).reduce(0, +) / Double(tile.runs.count)
            solved += tile.share
        }
        return solved > 0 ? wall / solved : nil
    }
    /// Where a person looks first: the hardest task that failed, on the last column that did, as the largest model often is.
    var first: (task: String, column: Column)? {
        for task in groups.filter({ !$0.folded }).flatMap(\.tasks) {
            if let column = columns.last(where: { [.never, .sometimes].contains(tile(task, $0).state) }) { return (task, column) }
        }
        return nil
    }
}

/// Where the table and the pane that explains a mark go, at any width: nothing is ever cut off.
struct BenchTasksLayout: Equatable {
    /// The pane stands beside the table, else under it.
    var beside: Bool
    var name: CGFloat
    var cell: CGFloat
    /// A cell has room for its count of runs beside its mark.
    var counts: Bool
    /// The table is wider than there is room, and scrolls sideways.
    var scrolls: Bool

    static let margin: CGFloat = 18
    static let pane: CGFloat = 320
    static let names: ClosedRange<CGFloat> = 150 ... 270
    /// The least a cell needs with its count, and with its mark alone.
    static let counted: CGFloat = 52
    static let marked: CGFloat = 34
    static let widest: CGFloat = 84

    static func make(width: CGFloat, columns: Int, paned: Bool) -> BenchTasksLayout {
        // One column is a list: what a mark can't say stands beside it, in the room that is left.
        if columns <= 1 {
            let beside = paned && width >= 440 + pane, room = width - (beside ? pane : 0) - margin * 2
            return BenchTasksLayout(beside: beside, name: min(names.upperBound, max(names.lowerBound, (room - 60) * 0.5)).rounded(.down), cell: 60, counts: true, scrolls: false)
        }
        let count = CGFloat(columns), least = names.lowerBound + count * counted + margin * 2
        let beside = paned && width >= max(least, 440) + pane
        let room = width - (beside ? pane : 0) - margin * 2
        if room >= names.lowerBound + count * counted {
            // What is left over goes to the names first, then to the cells.
            let name = min(names.upperBound, room - count * counted), cell = min(widest, (room - name) / count)
            return BenchTasksLayout(beside: beside, name: name, cell: cell.rounded(.down), counts: true, scrolls: false)
        }
        let cell = ((room - names.lowerBound) / count).rounded(.down)
        return BenchTasksLayout(beside: false, name: names.lowerBound, cell: max(marked, cell), counts: false, scrolls: cell < marked)
    }
    /// The table's own width.
    func width(columns: Int) -> CGFloat { name + cell * CGFloat(columns) }
}

/// What a result says, worked out once for as long as it stays as it is. The tests for chance behind it deal the runs out
/// thousands of times, and a view is drawn at every key and every move of the mouse.
@MainActor
enum BenchReading {
    private static var readings: [String: (mark: Int, value: Any)] = [:]
    /// How often something was worked out anew, for the checks.
    private(set) static var made = 0

    static func keep<Value>(_ what: String, of result: BenchResult, installed: [String: String] = [:], _ make: () -> Value) -> Value {
        var hasher = Hasher()
        hasher.combine(result.state)
        hasher.combine(installed)
        for run in result.runs {
            hasher.combine(run.task)
            hasher.combine(run.harness)
            hasher.combine(run.model)
            hasher.combine(run.repeat)
            hasher.combine(run.outcome)
            hasher.combine(run.wall)
        }
        let key = what + "|" + result.id, mark = hasher.finalize()
        if let kept = readings[key], kept.mark == mark, let value = kept.value as? Value { return value }
        // A window shows one result at a time: a few are enough to go back and forth.
        if readings.count > 12 { readings = [:] }
        let value = make()
        made += 1
        readings[key] = (mark, value)
        return value
    }
}

/// Who did best, in a line that is true: of the pairs that ran every task, ties named, and nobody called the best that the
/// tasks can't tell from the others.
struct BenchBest: Equatable {
    /// The line for a view, worked out once: see `BenchReading`.
    @MainActor static func kept(_ result: BenchResult) -> BenchBest? { BenchReading.keep("best", of: result) { of(result) } }

    var line: String
    var note: String

    static func of(_ result: BenchResult) -> BenchBest? {
        guard !result.suite.own else { return nil }
        let rows = BenchSummary.make(result).filter { $0.total > 0 }
        guard let most = rows.map(\.tasks).max(), most > 0 else { return nil }
        let whole = rows.filter { $0.tasks == most }, short = rows.filter { $0.tasks < most }
        let models = result.matrix, harnesses = result.harnesses.count > 1, names = BenchModelName.shorts(result.models)
        func name(_ row: BenchSummary) -> String {
            let model = names[row.model ?? result.setup.model] ?? result.setup.model
            return models && harnesses ? "\(model) with \(row.name)" : models ? model : row.name
        }
        let kind = models && harnesses ? "pairs of model and harness" : models ? "models" : "harnesses"
        func every(_ row: BenchSummary) -> Int { row.perTask.values.count { $0.solved == $0.runs } }
        let repeated = whole.contains { $0.mostRuns > 1 }
        // A result that was stopped has tasks that nobody has run: what it says is of the others.
        let skipped = Set(result.skipped.map(\.task)), ran = result.suite.tasks.count { !skipped.contains($0) } > most ? " that ran" : ""
        func amount(_ row: BenchSummary) -> String {
            let count = every(row)
            return count == most ? (most == 1 ? "the task" : "all \(most) tasks") + ran : "\(count) of \(most) \(most == 1 ? "task" : "tasks")" + ran + (repeated ? " every time" : "")
        }
        let ranked = whole.sorted { ($0.rate ?? 0, -($0.perSolved ?? .infinity)) > ($1.rate ?? 0, -($1.perSolved ?? .infinity)) }
        guard let top = ranked.first else { return nil }
        let out = short.isEmpty ? "" : " " + (short.count == 1 ? "\(name(short[0])) has" : "\(short.count) others have") + " not run every task, and \(short.count == 1 ? "is" : "are") left out."
        let once = repeated ? "" : " One run of each task is a first look."
        guard top.passed > 0 else { return BenchBest(line: "None of the \(most) tasks\(ran) was solved.", note: "Each mark says why." + out) }
        guard whole.count > 1 else {
            return BenchBest(line: "\(models ? name(top) : (names[result.setup.model] ?? result.setup.model) + " with " + top.name) solved \(amount(top)).",
                             note: ((repeated ? "" : "One run of each: a first look, as chance can go either way.") + out).trimmingCharacters(in: .whitespaces))
        }
        let level = ranked.filter { abs(($0.rate ?? 0) - (top.rate ?? 0)) < 1e-9 }, behind = ranked.dropFirst(level.count)
        let few = most < BenchStats.fewestTasks
        let tooFew = "\(most) \(most == 1 ? "task is" : "tasks are") too few to say who is better, however often they run."
        if level.count > 1 {
            let who = level.count == whole.count ? (whole.count == 2 ? "Both \(kind)" : "All \(whole.count) \(kind)") : level.count <= 3 && !(models && harnesses) ? BenchAdvisor.list(level.map(name)) : "\(spelled(level.count)) \(kind)"
            let alike = Set(level.map(every)).count == 1
            let line = "\(who) solved " + (alike ? amount(top) : "the same share of \(most) tasks") + "."
            // Named, where the line only counted them.
            let named = models && harnesses && level.count <= 4 ? BenchAdvisor.list(level.map(name)) + ". " : ""
            let close = behind.filter { BenchStats.paired(top.id, $0.id, top.perTask, $0.perTask).confidence == .tie }
            let note = few ? tooFew : close.isEmpty ? (behind.isEmpty ? "What sets them apart is time." : "The others solved fewer.")
                : (close.count == 1 ? "\(name(close[0])) is" : "\(close.count) more are") + " too close to call."
            return BenchBest(line: line, note: named + note + once + out)
        }
        let tests = behind.map { ($0, BenchStats.paired(top.id, $0.id, top.perTask, $0.perTask)) }, close = tests.filter { $0.1.confidence == .tie }.map(\.0)
        if few { return BenchBest(line: "\(name(top)) solved \(amount(top)).", note: tooFew + out) }
        guard close.isEmpty else {
            let who = close.count == 1 ? name(close[0]) + " can't" : "\(close.count) other \(kind) can't"
            return BenchBest(line: "No clear best. \(name(top)) solved \(amount(top)).", note: "With \(most) tasks, \(who) be told from it." + once + out)
        }
        // "The most" only where that is clear: a likely gap is wrong in up to one case in five.
        guard tests.allSatisfy({ $0.1.confidence == .clear }) else {
            return BenchBest(line: "\(name(top)) solved \(amount(top)), likely more than the others.", note: "Likely: " + BenchFormat.chance(.likely) + once + out)
        }
        return BenchBest(line: "\(name(top)) solved the most: \(amount(top)).", note: "Clear: " + BenchFormat.chance(.clear) + once + out)
    }
    private static func spelled(_ count: Int) -> String {
        let words = ["", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"]
        return count < words.count ? words[count] : String(count)
    }
}

extension BenchFormat {
    /// What Tie, Likely and Clear mean, in a sentence that ends with a full stop.
    static func chance(_ confidence: BenchStats.Confidence) -> String {
        switch confidence {
        case .tie: "the tasks can't tell these apart."
        case .likely: "a gap this large comes by chance up to one time in four."
        case .clear: "a gap this large comes by chance less than one time in twenty."
        }
    }
}
