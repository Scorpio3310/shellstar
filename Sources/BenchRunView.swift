import AppKit
import SwiftUI

/// The small headings over the parts of an explained run.
struct BenchPart<Content: View, Trailing: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ChatInk.secondary).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                trailing
            }
            content
        }
    }
}
extension BenchPart where Trailing == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, content: content, trailing: { EmptyView() })
    }
}

/// A run explained: why it failed in a sentence, what the ticket asked for and it doesn't do, its last steps, what it changed
/// and what its model wrote last. What a result from before doesn't have is said to be missing where a person would look for it.
struct BenchRunWhy: View {
    let run: BenchRun
    var notes: BenchNotes?
    /// Lines of each file's change, and the last steps, shown before Show All.
    var lines = 14
    var latest = 4
    @State private var allTests = false
    @State private var allSteps = false
    @State private var allWords = false
    @State private var showsOutput = false

    static let mostTests = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(BenchWhy.line(run) ?? "Solved in \(BenchFormat.duration(run.wall)).").font(.headline).fixedSize(horizontal: false, vertical: true)
                if let beside = BenchWhy.beside(run) { quiet(beside) }
                // A crash always says why, in the harness's own words.
                if let error = run.error, run.outcome.crash || run.outcome == .infra || run.outcome == .memory, !BenchStats.cutOff(run).is { quiet(error).textSelection(.enabled) }
            }
            tests
            steps
            change
            if let words = notes?.words {
                BenchPart(title: notes?.thinking == true ? "What it thought last" : "What it said last") {
                    Text(words).font(.callout).textSelection(.enabled).lineLimit(allWords ? nil : 4).fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(notes?.thinking == true ? AnyShapeStyle(ChatInk.secondary) : AnyShapeStyle(.primary))
                } trailing: {
                    if words.count > 280 { BenchMore(all: $allWords, count: nil) }
                }
            }
            if let output { outputPart(output) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var tests: some View {
        let failing = BenchWhy.failing(run), undone = allTests ? failing.undone : Array(failing.undone.prefix(Self.mostTests))
        if !failing.undone.isEmpty {
            BenchPart(title: "What it doesn't do yet") {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(undone.enumerated()), id: \.offset) { sign("xmark", $0.element) }
                    if BenchWhy.kept(run) == true { sign("checkmark", "Everything that worked before still does").foregroundStyle(ChatInk.secondary) }
                }
            } trailing: {
                if failing.undone.count > Self.mostTests { BenchMore(all: $allTests, count: failing.undone.count) }
            }
        }
        if !failing.broken.isEmpty {
            BenchPart(title: "What worked before and doesn't now") {
                VStack(alignment: .leading, spacing: 5) { ForEach(Array(failing.broken.prefix(allTests ? 99 : Self.mostTests).enumerated()), id: \.offset) { sign("xmark", $0.element) } }
            }
        }
    }
    @ViewBuilder private var steps: some View {
        if !run.steps.isEmpty {
            let harness = BenchHarness.named(run.harness), summary = harness?.summarizes == true
            BenchPart(title: allSteps ? "Steps" : summary ? "Tools it used" : "Last steps") {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array((allSteps || summary ? run.steps : run.steps.suffix(latest)).enumerated()), id: \.offset) { BenchStepRow(step: $0.element) }
                    if summary { quiet("\(harness?.name ?? "It") says only which tools it used, as it ends, not each call.") }
                }
            } trailing: {
                if run.steps.count > latest, !summary { BenchMore(all: $allSteps, count: run.steps.count) }
            }
        } else if run.outcome != .unstarted, run.outcome != .infra {
            if run.tools.calls > 0 { BenchPart(title: "Last steps") { quiet("The harness reported no steps.") } }
            else if run.diff == nil, notes == nil { quiet("This result has no steps of the run and not what it changed: it is from an earlier version, or git was missing.") }
        }
    }
    @ViewBuilder private var change: some View {
        if let diff = run.diff, run.outcome != .unstarted {
            if diff.files == 0 {
                BenchPart(title: "What it changed") { Text("Nothing").font(.callout) }
            } else if let change = notes?.change, !change.isEmpty {
                let files = DiffModel.parse(change).map(Self.dedent)
                BenchPart(title: "What it changed") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(files.enumerated()), id: \.offset) { ChatDiffView(diff: $0.element, path: true, limit: lines) }
                        if let whole = notes?.changeBytes {
                            quiet("The beginning of it: the first \(BenchFormat.kilobytes(change.utf8.count)) of \(BenchFormat.kilobytes(whole)).")
                        }
                    }
                } trailing: {
                    if diff.files > 1 { Text(BenchWhy.count(diff.files, "file") + ", +\(diff.added) −\(diff.removed)").font(.subheadline.monospacedDigit()).foregroundStyle(ChatInk.secondary) }
                }
            } else {
                BenchPart(title: "What it changed") {
                    Text(BenchWhy.count(diff.files, "file") + ", +\(diff.added) −\(diff.removed)").font(.callout.monospacedDigit())
                    quiet("The change itself was not kept with this result." + (fm.fileExists(atPath: run.files.folder) ? " Its folder is still there: Show in Finder." : ""))
                }
            }
        }
    }
    /// The tests' own words: kept with the run, or for an older result while its folder is there.
    private var output: String? {
        guard run.outcome != .passed else { return nil }
        if let kept = notes?.output { return kept.isEmpty ? nil : kept }
        guard notes == nil, let log = try? String(contentsOfFile: run.files.verify, encoding: .utf8) else { return nil }
        return BenchNotes.tail(BenchNotes.output(log, verdict: run.verdict))
    }
    private func outputPart(_ output: String) -> some View {
        BenchPart(title: "What the hidden tests printed") {
            if showsOutput {
                ScrollView {
                    Text(output).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .frame(maxHeight: 220).chatInset()
            }
        } trailing: {
            Button(showsOutput ? "Hide" : "Show") { showsOutput.toggle() }.buttonStyle(.link).font(.subheadline)
        }
    }

    private func quiet(_ words: String) -> some View { Text(words).font(.callout).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true) }
    private func sign(_ symbol: String, _ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 8.5, weight: .bold)).foregroundStyle(ChatInk.secondary).frame(width: 10).accessibilityHidden(true)
            Text(words).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
    /// A change without the indentation that all its lines share: in a narrow pane it would be all one sees.
    static func dedent(_ diff: DiffModel) -> DiffModel {
        var diff = diff
        let depth = diff.hunks.flatMap(\.lines).filter { !$0.text.allSatisfy(\.isWhitespace) }.map { $0.text.prefix { $0 == " " }.count }.min() ?? 0
        guard depth > 0 else { return diff }
        for hunk in diff.hunks.indices {
            for line in diff.hunks[hunk].lines.indices { diff.hunks[hunk].lines[line].text = String(diff.hunks[hunk].lines[line].text.dropFirst(depth)) }
        }
        return diff
    }
}

/// "Show All 34", "Show Fewer".
struct BenchMore: View {
    @Binding var all: Bool
    let count: Int?
    var body: some View {
        Button(all ? "Show Fewer" : count.map { "Show All \($0)" } ?? "Show All") { all.toggle() }.buttonStyle(.link).font(.subheadline)
    }
}

/// A task as a person knows it: its name, what it is about, and its ticket in a sentence, with the whole ticket behind it.
struct BenchTaskHead: View {
    let task: String
    var tasks: [String: BenchTask] = [:]
    var words = BenchTaskHead.standard
    @State private var ticket: String?

    #if TESTING
    /// The words for a picture: a check has no app around it to read them from.
    static var checked: BenchWords?
    static var standard: BenchWords { checked ?? .shipped }
    #else
    static var standard: BenchWords { .shipped }
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(BenchGrid.name(task, tasks)).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            if !facts.isEmpty { Text(facts).font(.subheadline).foregroundStyle(ChatInk.secondary) }
            if let sentence = words[task]?.ticket { Text(sentence).font(.callout).fixedSize(horizontal: false, vertical: true).padding(.top, 2) }
            if let info = tasks[task] {
                Button("Show Ticket") { ticket = (try? info.instruction()) ?? "The ticket can't be read." }.buttonStyle(.link).font(.callout)
                    .help("The words that every harness gets")
                    .popover(isPresented: Binding(get: { ticket != nil }, set: { if !$0 { ticket = nil } }), arrowEdge: .leading) {
                        ScrollView {
                            Text(ticket ?? "").font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16)
                        }
                        .frame(width: 460, height: 420)
                    }
            }
        }
    }
    private var facts: String {
        guard !BenchOwn.valid(task) else { return "Your own task" }
        return [words[task]?.ability.title, tasks[task].map(BenchGrid.label)].compactMap(\.self).joined(separator: " · ")
    }
}

extension BenchFormat {
    /// "7 KB", in the units of memory, as the limit of 64 KB is.
    static func kilobytes(_ bytes: Int) -> String { "\(max(1, Int((Double(bytes) / 1024).rounded()))) KB" }
}

// MARK: One run

/// A run in its sheet: what the task was, why it failed, and every figure there is of it.
struct BenchRunDetail: View {
    let run: BenchRun
    let result: BenchResult?
    /// The tasks by their ids, for their names and tickets.
    var tasks: [String: BenchTask] = [:]
    var notes: (BenchRun) -> BenchNotes? = { _ in nil }
    let close: () -> Void
    @State private var kept: BenchNotes?
    @State private var figures = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 10) {
                        BenchTaskHead(task: run.task, tasks: tasks)
                        Spacer(minLength: 0)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        BenchTileMark(tile: BenchTile(runs: [run])).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                        Text(who).font(.callout)
                        Spacer(minLength: 8)
                        Text(BenchWhy.outcome(run)).font(.callout).foregroundStyle(ChatInk.secondary)
                    }
                    Divider()
                    BenchRunWhy(run: run, notes: kept)
                    DisclosureGroup("Figures", isExpanded: $figures) { figuresGrid.padding(.top, 8) }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 600)
            .scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: run.files.folder)]) }
                    .help(there ? run.files.folder : "The run's folder is gone. What is shown here stays.")
                    .disabled(!there)
                Button("Open Event Log") { NSWorkspace.shared.open(URL(fileURLWithPath: run.files.events)) }
                    .disabled(!fm.fileExists(atPath: run.files.events))
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 640)
        .onAppear { kept = notes(run) }
    }
    private var there: Bool { fm.fileExists(atPath: run.files.folder) }

    private var figuresGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            row("Hidden Tests", tests)
            if let regression = run.regression {
                row("Broke", regression == 0 ? "No test that passed before"
                    : BenchRunDetail.count(regression, "test") + " that passed before" + (run.verdict.tests == 0 ? ": no test passed at all" : ""))
            }
            if let use = run.testUse {
                row("Its Tests", use.runs == 0 ? "Never ran them"
                    : "Ran them " + (use.runs == 1 ? "once" : "\(use.runs) times")
                      + (use.endedGreen.map { $0 ? ", ending green" : ", ending red" } ?? "")
                      + (use.doneWhileRed ? ", and said it was done while they were red" : ""))
            }
            // Requests at once, as OpenCode's title beside its work, add up to more than the run took.
            row("Time", BenchFormat.duration(run.wall) + (run.modelSeconds.map { model in
                model >= run.wall * 0.95 ? ", nearly all of it waiting for the model" : ", \(BenchFormat.duration(model)) in the model"
            } ?? ""))
            row("Tokens", run.server.map { "\(BenchFormat.tokens($0.prompt)) in (\(BenchFormat.tokens($0.cached)) cached), \(BenchFormat.tokens($0.completion)) out, " + BenchRunDetail.count($0.requests, "request") } ?? "Unknown")
            row("Tools", tools)
            if let diff = run.diff { row("Changes", BenchRunDetail.count(diff.files, "file") + ", +\(diff.added) −\(diff.removed)") }
            // A failed run's problem is often its score again, which the tests' row says already. A crash always says why.
            if let error = run.error, error != run.verdict.problem || run.outcome.crash { row("Ended", error) }
            if let sampling = run.sampling, let said = BenchSampling.detail(sampling) { row("Sampling", said) }
            if let counted = BenchRunDetail.counted(run) { row("Counted", counted) }
            if let conditions = BenchRunDetail.conditions(run) { row("Conditions", conditions) }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    static func count(_ n: Int, _ noun: String) -> String { BenchWhy.count(n, noun) }

    /// "Qwen3-8B with Pi · run 2 of 3 · 3 min 10 s": the run where a task ran more than once, and the harness's version where
    /// its runs are of more than one.
    private var who: String { Self.who(run, in: result) }
    static func who(_ run: BenchRun, in result: BenchResult?) -> String {
        var harness = result?.name(of: run.harness) ?? Harness.named(run.harness).name
        if let result, result.versions(of: run.harness).count > 1, let version = result.version(of: run) { harness += " \(version)" }
        var parts = [(result.map { $0.model(of: run) + " with " } ?? "") + harness]
        if let repeats = result?.repeats(of: run.task), repeats > 1 { parts.append("run \(run.repeat) of \(repeats)") }
        parts.append(BenchFormat.duration(run.wall))
        return parts.joined(separator: " · ")
    }
    /// The hidden tests' score, by group where they print groups: "Target 3 of 8, keep 10 of 10 passed".
    private var tests: String {
        let edited = run.verdict.editedTests ? ", its tests were edited" : ""
        if let tampered = run.verdict.tampered {
            return "None counted: they were tampered with, " + BenchVerdict.short(tampered)
        }
        if let groups = run.verdict.groups, !groups.isEmpty {
            let text = groups.map { "\($0.name) \($0.tests) of \($0.total)" }.joined(separator: ", ")
            return text.prefix(1).uppercased() + text.dropFirst() + " passed" + edited
        }
        return run.verdict.total.map { "\(run.verdict.tests ?? 0) of \($0) passed" + edited } ?? "No score"
    }
    /// The calls, then only the kinds of failure there were.
    private var tools: String {
        let tools = run.tools
        let failures = [(tools.invalid, "malformed"), (tools.editFailed, tools.editFailed == 1 ? "edit not applied" : "edits not applied"),
                        (tools.commandFailed, tools.commandFailed == 1 ? "command failed" : "commands failed"), (tools.denied, "denied")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        return BenchRunDetail.count(tools.calls, "call") + (failures.isEmpty ? "" : ": " + failures.joined(separator: ", "))
    }
    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
