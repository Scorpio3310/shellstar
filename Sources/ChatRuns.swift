import SwiftUI

// The steps between two texts of the agent as one line: "Ran 4 commands, read 2 files · 48 s". The work is how the answer
// came about, not the answer, and row after row of it outweighed the words. The line opens to the rows.
//
// While the turn runs, the step that runs now stands under the line. Nothing jumps as steps come and go: the one that has just
// ended keeps its place, with what came of it, until the next begins, and goes into the line in the same moment. So there is
// one row under the line all along, and what is read above stays where it is.

/// Which of a group's steps (`ChatBlock.tools`) are one line, and which have a row of their own.
enum ChatRuns {
    /// What the column knows besides the steps themselves.
    struct Look {
        var folds = ChatFolds()
        /// The turn runs, or ended before the person's eyes (`ChatFolds.watched`).
        var live = false
        /// The turn runs and the group is the last of it: more steps may come.
        var going = false
        /// The commands that ran long (`ChatStepClock.long`).
        var long: Set<String> = []
        /// How long each thought took (`ChatSessionController.thought`).
        var thought: [String: TimeInterval] = [:]
        /// What the person wrote with an answer, by the approval's id.
        var feedback: [String: String] = [:]
        var folder = ""
        var harness = "claude"

        init(folds: ChatFolds = ChatFolds(), live: Bool = false, going: Bool = false, long: Set<String> = [], thought: [String: TimeInterval] = [:],
             feedback: [String: String] = [:], folder: String = "", harness: String = "claude") {
            (self.folds, self.live, self.going, self.long) = (folds, live, going, long)
            (self.thought, self.feedback, self.folder, self.harness) = (thought, feedback, folder, harness)
        }
        @MainActor init(_ conversation: ChatSessionController, live: Bool, going: Bool) {
            self.init(folds: conversation.folds, live: live, going: going, long: live ? conversation.meter.clock.long : [], thought: conversation.thought,
                      feedback: conversation.feedback, folder: conversation.folder, harness: conversation.harness)
        }
    }

    /// A row of the group: a line for several steps, a step, or a thought that has a line of its own.
    struct Row: Identifiable {
        enum Kind {
            case line(Line)
            case step(ChatSteps.Step)
            /// `fold`: what keeps it open, in a line that is open.
            case thought(ChatItem, fold: String?)
        }
        var id: String
        var kind: Kind
        /// It stands in a line that is open.
        var inside = false
        /// It is the newest step of a turn that runs: its row is as tall now as it will be, whatever comes of it.
        var newest = false
    }

    /// What a line tells of.
    struct Line {
        var steps: [ChatSteps.Step]
        /// All the steps that it opens to, for its fold.
        var run: [String]
        /// They run now, several at once.
        var now = false
        var open = false
        /// Steps that failed. In a closed line they are put right, or they would have a row of their own.
        var failed = 0
        /// One of them still stands.
        var stands = false
    }

    static func rows(_ items: [ChatItem], _ look: Look) -> [Row] {
        let steps = ChatSteps.of(items), stand = look.live ? [] : Set(ChatFolds.failures(items).map(\.id))
        var rows: [Row] = [], run: [ChatSteps.Step] = [], open = false
        /// `after`: what was thought after the last step.
        func close(last: Bool = false, after: [ChatItem] = []) {
            if !run.isEmpty { rows += Self.rows(of: run, after: after, open: open, going: last && look.going, failures: stand, look) } else { rows += after.map { own($0) } }
            (run, open) = ([], false)
        }
        func own(_ thought: ChatItem) -> Row { Row(id: thought.id, kind: .thought(thought, fold: nil)) }
        for var step in steps {
            let apart = open ? [] : step.thoughts.filter { !tucks($0, look) }
            if !apart.isEmpty {
                close()
                rows += apart.map(own)
                step.thoughts.removeAll(where: apart.contains)
            }
            let stands = stands(step, failures: stand, look)
            if stands == .always || stands == .now && !open {
                close()
                rows.append(Row(id: step.id, kind: .step(step)))
            } else {
                run.append(step)
                open = open || look.folds.runs(step.id)
            }
        }
        let after = ChatSteps.after(items), apart = open ? [] : after.filter { !tucks($0, look) }
        close(last: after.isEmpty, after: after.filter { !apart.contains($0) })
        return rows + apart.map(own)
    }

    /// The rows of steps that may be one line.
    private static func rows(of run: [ChatSteps.Step], after: [ChatItem], open: Bool, going: Bool, failures: Set<String>, _ look: Look) -> [Row] {
        guard run.count > 1 else { return run.map { row($0, newest: going) } + after.map { Row(id: $0.id, kind: .thought($0, fold: nil)) } }
        let ids = run.map(\.id), done = run.filter { !works($0.call) }, now = run.filter { works($0.call) }
        func line(_ steps: [ChatSteps.Step], now: Bool, open: Bool = false) -> Row {
            let failed = steps.filter { $0.call.status == .failed && !$0.call.denied }
            return Row(id: (now ? "now:" : "run:") + ids[0], kind: .line(Line(steps: steps, run: ids, now: now, open: open, failed: failed.count,
                                                                              stands: failed.contains { look.live || failures.contains($0.id) })))
        }
        guard !open else {
            // One that was opened before its step came stays open here.
            func inside(_ thought: ChatItem) -> Row {
                Row(id: thought.id, kind: .thought(thought, fold: look.folds.shows(thought.id, standard: false) ? nil : "in:" + thought.id), inside: true)
            }
            let all = run.flatMap { step -> [Row] in
                // A short thought is in its step, as in any other row.
                let apart = step.thoughts.filter { !brief($0, look) }
                var step = step
                step.thoughts.removeAll(where: apart.contains)
                return apart.map(inside) + [Row(id: step.id, kind: .step(step), inside: true)]
            }
            return [done.isEmpty ? line(now, now: true, open: true) : line(done, now: false, open: true)] + all + after.map(inside)
        }
        // The one that ended last stands until the next begins.
        let front = now.isEmpty && going ? Array(done.suffix(1)) : now, back = done.dropLast(now.isEmpty && going ? 1 : 0)
        return (back.count > 1 ? [line(Array(back), now: false)] : back.map { row($0, newest: going) })
            + (front.count > 1 ? [line(front, now: true)] : front.map { row($0, newest: going) })
    }
    private static func row(_ step: ChatSteps.Step, newest: Bool) -> Row { Row(id: step.id, kind: .step(step), newest: newest) }

    /// It is written, or runs.
    static func works(_ call: ChatToolCall) -> Bool { call.status == .running || call.status == .pending }

    /// Whether a thought goes with the step after it, however long it took: the row of a step that comes takes the place of
    /// the line that said it thinks. One that the person opened stays before their eyes, and a summary is written to be
    /// read, and parts two runs as words do.
    static func tucks(_ item: ChatItem, _ look: Look) -> Bool {
        guard case .thinking(let thinking) = item.content else { return true }
        return !thinking.streaming && !ChatFolds.opensThinking(thinking) && !look.folds.shows(item.id, standard: false)
    }
    private static func brief(_ item: ChatItem, _ look: Look) -> Bool {
        guard case .thinking(let thinking) = item.content else { return true }
        return ChatSteps.tucks(thinking, seconds: look.thought[item.id], opened: look.folds.shows(item.id, standard: false))
    }

    /// Why a step has a row of its own.
    private enum Stands { case never, now, always }
    private static func stands(_ step: ChatSteps.Step, failures: Set<String>, _ look: Look) -> Stands {
        let call = step.call
        guard step.inner.isEmpty, deed(call, folder: look.folder) != nil else { return .always }
        switch call.status {
        // What failed and still stands, was refused or stopped, or runs on after its turn.
        case .failed: if look.live || call.denied || failures.contains(step.id) { return .now }
        case .cancelled, .runsOn, .ranOn: return .now
        // It waits for the person.
        case .pending: if !look.going, call.inputState != .streaming { return .now }
        case .running, .done: break
        }
        // An answer that lasts, or that said something, and what the person has open.
        if step.answers.contains(where: { $0.inner || ChatApprovalWords.mark($0.approval, harness: look.harness) != nil || !(look.feedback[$0.id] ?? "").isEmpty }) { return .now }
        if look.folds.kept.contains(step.id), look.live || look.folds.chosen[step.id] == true { return .now }
        // A command that opened by itself, as it runs long and prints.
        if look.live, look.long.contains(step.id), look.folds.chosen[step.id] != false, !call.output.isEmpty { return .now }
        return .never
    }

    // MARK: What a line says

    enum Deed: Hashable { case command, file, search, web, page, browser, list }
    /// The kind of step that goes into a line. Nil for one that never does: an edit, a subagent, another server's tool.
    static func deed(_ call: ChatToolCall, folder: String) -> Deed? {
        ChatMCPTool.steps(call, folder: folder).isEmpty ? deed(call) : .browser
    }
    private static func deed(_ call: ChatToolCall) -> Deed? {
        guard call.kind == .other || ChatToolWords.own(call) else { return nil }
        switch call.kind {
        case .execute: return .command
        case .read: return .file
        case .search: return .search
        case .fetch: return ChatToolWords.searches.contains(call.name) ? .web : .page
        case .edit: return nil
        // The list itself shows over the composer: the call that writes it has nothing more to say.
        case .other: return ChatToolWords.lists.contains(call.name) ? .list : nil
        }
    }

    /// What steps did, by kind, each kind where it came first: so a line's beginning stays as it grows.
    struct Tally: Equatable {
        private(set) var order: [Deed] = []
        private var counts: [Deed: Int] = [:], calls: [Deed: Int] = [:]

        init(_ steps: [ChatSteps.Step], folder: String) {
            var files: Set<String> = []
            for step in steps {
                let browser = ChatMCPTool.steps(step.call, folder: folder).count
                guard let deed = browser > 0 ? .browser : ChatRuns.deed(step.call) else { continue }
                if calls[deed] == nil { order.append(deed) }
                calls[deed, default: 0] += 1
                // A file read in two parts is one file, and a command can be several steps in the browser.
                if deed == .file, !files.insert(step.call.locations.first?.path ?? step.call.title).inserted { continue }
                counts[deed, default: 0] += max(1, browser)
            }
        }

        /// "Ran 4 commands, read 2 files". `most`: so many kinds, and of the others only how many steps they were, for a
        /// narrow column.
        func words(now: Bool = false, most: Int = .max) -> String {
            var parts = order.prefix(most).map { phrase($0, counts[$0] ?? 0, alone: order.count == 1, now: now) }
            let left = order.dropFirst(most).reduce(0) { $0 + (calls[$1] ?? 0) }
            if left > 0 { parts.append(left == 1 ? "1 more step" : "\(left) more steps") }
            let line = parts.joined(separator: ", ")
            return line.prefix(1).uppercased() + line.dropFirst()
        }
    }
    private static func phrase(_ deed: Deed, _ count: Int, alone: Bool, now: Bool) -> String {
        let one = count == 1, times = one || now ? "" : " \(count) times"
        return switch deed {
        case .command: (now ? "running " : "ran ") + (one ? "a command" : "\(count) commands")
        case .file: (now ? "reading " : "read ") + (one ? "a file" : "\(count) files")
        case .search: (now ? "searching" : "searched") + " the project" + times
        case .web: (now ? "searching" : "searched") + " the web" + times
        case .page: (now ? "fetching " : "fetched ") + (one ? "a page" : "\(count) pages")
        case .browser: (now ? "using" : "used") + " the browser" + (alone && !one ? ": \(count) steps" : "")
        case .list: (now ? "updating" : "updated") + " the to-do list"
        }
    }
    static func symbol(_ deed: Deed?) -> String {
        switch deed {
        case .command: ChatToolWords.symbol(.execute)
        case .file: ChatToolWords.symbol(.read)
        case .search, .web: ChatToolWords.symbol(.search)
        case .page, .browser: ChatToolWords.symbol(.fetch)
        case .list: "checklist"
        case nil: ChatToolWords.symbol(.other)
        }
    }

    /// The steps as text, a line each, for Copy: a command as it was written.
    static func text(_ steps: [ChatSteps.Step], harness: String, folder: String) -> String {
        steps.map { step in
            ChatToolWords.command(step.call, harness: harness) ?? ChatToolWords.verb(step.call, folder: folder) + " " + ChatToolWords.title(step.call, folder: folder)
        }.joined(separator: "\n")
    }

    // MARK: Find

    /// What the group's rows say, a text for each step, as find looks through them and as they mark it.
    static func texts(_ items: [ChatItem], folder: String) -> [String] { ChatSteps.of(items).map { ChatToolWords.title($0.call, folder: folder) } }
    /// The step that has the match with this number among the group's.
    static func found(_ index: Int, _ query: String, in items: [ChatItem], folder: String) -> String? {
        var before = 0
        return ChatSteps.of(items).first { step in
            before += ChatFinding.ranges(of: query, in: ChatToolWords.title(step.call, folder: folder)).count
            return index < before
        }?.id
    }
    /// About where a step's row stands in its group, from 0 at the top to 1 at the end: near enough to bring it into view.
    static func place(of step: String, in items: [ChatItem], _ look: Look) -> CGFloat {
        let standard = ChatFolds.standard(items, live: look.live, long: look.long)
        var over: CGFloat = 0, all: CGFloat = 0
        for row in rows(items, look) {
            if row.id == step { over = all + 13 }
            all += 26
            // What a step shows open: its header, and its output up to where that scrolls.
            if case .step(let shown) = row.kind, look.folds.chosen[row.id] ?? standard.contains(row.id) {
                all += 40 + min(240, CGFloat(shown.call.output.utf8.prefix(20_000).count { $0 == 0x0A } + 1) * 17)
            }
        }
        return all > 0 ? over / all : 0.5
    }
}

extension ChatStepClock {
    /// How long the steps took, from the first one's beginning to the last one's end: the model's own time between them is
    /// part of it, and what they waited for the person is not. Nil where nobody saw them run, as in a chat from its records.
    func span(_ steps: [ChatSteps.Step]) -> TimeInterval? {
        var all: TimeInterval = 0, end: Date?
        for step in steps {
            guard let from = began[step.id], let long = took[step.id] else { continue }
            let to = from + long
            if let last = end {
                guard to > last else { continue }
                let asked = step.answers.compactMap { self.asked[$0.id] }.min() ?? from
                all += max(0, min(from, asked).timeIntervalSince(last)) + to.timeIntervalSince(max(from, last))
            } else { all = long }
            end = to
        }
        return end == nil ? nil : all
    }
    /// The same in words, once it is a second.
    func words(_ steps: [ChatSteps.Step]) -> String? { span(steps).flatMap { $0 >= 1 ? ChatTimes.length($0) : nil } }
}

/// The line of several steps. Its mark is that of what came first, and its chevron always shows, as it stands for others.
struct ChatRunLine: View {
    let conversation: ChatSessionController
    let line: ChatRuns.Line
    let toggle: () -> Void

    var body: some View {
        let tally = ChatRuns.Tally(line.steps, folder: conversation.folder), words = tally.words(now: line.now)
        let time = line.now ? nil : conversation.meter.clock.words(line.steps)
        Button(action: toggle) {
            ChatStepLine(symbol: ChatRuns.symbol(tally.order.first), open: line.open, holds: true) {
                // Whole where there is room; in a narrow column the kinds that came first, and how many steps besides.
                ViewThatFits(in: .horizontal) {
                    text(words)
                    text(tally.words(now: line.now, most: 2))
                    text(tally.words(now: line.now, most: 1))
                }
                if let time { Text("· " + time).monospacedDigit().fixedSize().padding(.leading, -4) }
                if line.now { running }
            }
        }
        .buttonStyle(.plain)
        .contextMenu { Button("Copy Steps") { ChatCopy.put(ChatRuns.text(line.steps, harness: conversation.harness, folder: conversation.folder)) } }
        .help(line.open ? "Fold the steps away" : "Show every step")
        .accessibilityLabel([words + failed, time].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(line.open ? "Expanded" : "Collapsed")
        .accessibilityHint(line.open ? "Hides the steps" : "Shows the steps")
    }

    /// ", 1 failed", in red while one of them stands.
    private var failed: String { line.failed > 0 ? ", \(line.failed) failed" : "" }
    private func text(_ words: String) -> some View {
        let end = line.stands ? Text(failed).foregroundStyle(ChatColumn.removed) : Text(failed)
        return Text("\(Text(words))\(end)").fontWeight(.medium).monospacedDigit().lineLimit(1)
    }

    /// One clock for all, from when the first began.
    private var running: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let clock = conversation.meter.clock, first = line.steps.compactMap { step in clock.began[step.id].map { ($0, step.id) } }.min { $0.0 < $1.0 }?.1
            if let time = first.flatMap({ clock.words($0, running: true, at: context.date) }) {
                Text(time).monospacedDigit().lineLimit(1)
            } else {
                ProgressView().controlSize(.mini)
            }
        }
        .layoutPriority(1)
    }
}
