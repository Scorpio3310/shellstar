import SwiftUI

// All that ran well between two texts of the agent is one line: "Read 2 files, added 4 files, ran a command · 1 min 25 s  +480".
// The work is how the answer came about, not the answer, and row after row of it outweighed the words. The line opens to a row
// for each step.
//
// While the turn runs the line counts on. What runs now has no row: the line at the turn's foot says it (`ChatPhaseLine`), and it
// comes in here once it is over. What has to be seen has a row of its own beside the line: what failed, what a Stop ended, an answer
// that lasts, a command that runs on, and what the person opened. Several that failed are one row too, so that a hard turn is no
// ladder. None of these parts the line in two: each row stands where the first of its steps came, and keeps its place, whatever
// comes after it. Only an agent's frame does, and a thought that the person opened.

/// Which of a group's steps (`ChatBlock.tools`) are one line, and which have a row of their own.
enum ChatRuns {
    /// What the column knows besides the steps themselves.
    struct Look {
        var folds = ChatFolds()
        /// The turn runs, or ended before the person's eyes (`ChatFolds.watched`).
        var live = false
        /// The turn runs, the group is the last of it, and the line at its foot says what goes on: more steps may come.
        var going = false
        /// How long each thought took (`ChatSessionController.thought`).
        var thought: [String: TimeInterval] = [:]
        /// What the person wrote with an answer, by the approval's id.
        var feedback: [String: String] = [:]
        var folder = ""
        var harness = "claude"
        /// The agents the engine told of: the calls that started them stand in a frame.
        var agents = ChatAgents()

        init(folds: ChatFolds = ChatFolds(), live: Bool = false, going: Bool = false, thought: [String: TimeInterval] = [:],
             feedback: [String: String] = [:], folder: String = "", harness: String = "claude", agents: ChatAgents = ChatAgents()) {
            (self.folds, self.live, self.going) = (folds, live, going)
            (self.thought, self.feedback, self.folder, self.harness, self.agents) = (thought, feedback, folder, harness, agents)
        }
        @MainActor init(_ conversation: ChatSessionController, live: Bool, going: Bool) {
            self.init(folds: conversation.folds, live: live, going: going, thought: conversation.thought,
                      feedback: conversation.feedback, folder: conversation.folder, harness: conversation.harness, agents: conversation.agents)
        }
    }

    /// A row of the group: a line for several steps, a step, a thought that has a line of its own, or what the harness said meanwhile.
    struct Row: Identifiable {
        enum Kind {
            case line(Line)
            case step(ChatSteps.Step)
            /// `fold`: what keeps it open, in a line that is open.
            case thought(ChatItem, fold: String?)
            case note(ChatItem, ChatNote)
        }
        var id: String
        var kind: Kind
        /// It stands in a line that is open.
        var inside = false
        /// It is the only step so far of a turn that runs: its row is as tall as the line that the next one makes of it.
        var newest = false
    }

    /// What the steps of a line have in common.
    enum Sort: String { case run, failed, stopped, denied, allowed
        /// A to-do list that the harness did not take. Nothing is lost by it, and nothing is there for the person to do: it says so
        /// quietly, and goes in with the others once a list was taken.
        case list
    }

    /// What a line tells of.
    struct Line {
        var sort = Sort.run
        var steps: [ChatSteps.Step]
        /// The steps that it opens to, for its fold.
        var run: [String]
        /// They run now, several at once, and nothing else says so: a card asks meanwhile.
        var now = false
        var open = false
        /// Steps among those that went well that failed. In a closed line they are put right, or they would have a row of their own.
        var failed = 0
        /// One of them still stands.
        var stands = false
        /// Why the last of them failed. One that wasn't done because of another says only that, and the reason is the other's.
        var why: String? { (steps.last { !ChatBrowserReply.undone($0.call) } ?? steps.last).flatMap { ChatToolWords.why($0.call) } }
    }

    /// Steps that stand together: from one that parts them, as an agent's frame does, to the next.
    private struct Part {
        /// No sort: the step has a row of its own.
        var steps: [(step: ChatSteps.Step, sort: Sort?)] = []
        var open = false
    }

    static func rows(_ items: [ChatItem], _ look: Look) -> [Row] {
        let steps = ChatSteps.of(items), stand = look.live ? [] : Set(ChatFolds.failures(items).map(\.id)), mended = replaced(steps)
        var rows: [Row] = [], part = Part()
        /// `after`: what was thought and said after the last step.
        func close(after: [ChatItem] = [], notes: [ChatItem] = []) {
            if part.steps.isEmpty { rows += after.map(own) + notes.compactMap { note($0) } } else { rows += Self.rows(of: part, after: after, notes: notes, failures: stand, look) }
            part = Part()
        }
        func own(_ thought: ChatItem) -> Row { Row(id: thought.id, kind: .thought(thought, fold: nil)) }
        for var step in steps {
            let apart = part.open ? [] : step.thoughts.filter { !tucks($0, look) }
            if !apart.isEmpty {
                close()
                rows += apart.map(own)
                step.thoughts.removeAll(where: apart.contains)
            }
            // An agent has its frame.
            if ChatCrewPart.starts(step, told: look.agents) {
                close(notes: step.notes)
                rows.append(Row(id: step.id, kind: .step(step)))
            } else {
                part.steps.append((step, mended.contains(step.id) ? .run : sort(step, failures: stand, look)))
                part.open = part.open || look.folds.runs(step.id)
            }
        }
        let after = ChatSteps.after(items), apart = part.open ? [] : after.filter { !tucks($0, look) }
        close(after: after.filter { !apart.contains($0) }, notes: ChatSteps.notes(items))
        return rows + apart.map(own)
    }

    /// The rows of steps that stand together.
    private static func rows(of part: Part, after: [ChatItem], notes: [ChatItem], failures: Set<String>, _ look: Look) -> [Row] {
        // What runs now is said at the turn's foot, and comes in here once it is over.
        let there = part.steps.filter { !look.going || !works($0.step.call) }, first = part.steps[0].step.id
        func line(_ steps: [ChatSteps.Step], _ sort: Sort = .run, run: [String], now: Bool = false, open: Bool) -> Row {
            let failed = sort == .run ? steps.filter { $0.call.status == .failed && !$0.call.denied && !ChatToolWords.lists.contains($0.call.name) } : []
            return Row(id: (now ? "now" : sort.rawValue) + ":" + first, kind: .line(Line(sort: sort, steps: steps, run: run, now: now, open: open, failed: failed.count,
                                                                                         stands: failed.contains { look.live || failures.contains($0.id) })))
        }
        func own(_ step: ChatSteps.Step, newest: Bool = false) -> Row { Row(id: step.id, kind: .step(step), newest: newest) }
        /// The rows that a line opens to, each thought and each note where it came.
        func opened(_ steps: [ChatSteps.Step], after: [ChatItem] = [], notes: [ChatItem] = []) -> [Row] {
            func thought(_ item: ChatItem) -> Row {
                Row(id: item.id, kind: .thought(item, fold: look.folds.shows(item.id, standard: false) ? nil : "in:" + item.id), inside: true)
            }
            return steps.flatMap { step -> [Row] in
                // A short thought is in its step, as in any other row.
                let apart = step.thoughts.filter { !brief($0, look) }
                var step = step
                step.thoughts.removeAll(where: apart.contains)
                return step.notes.compactMap { note($0, inside: true) } + apart.map(thought) + [Row(id: step.id, kind: .step(step), inside: true)]
            } + after.map(thought) + notes.compactMap { note($0, inside: true) }
        }
        let said = part.steps.flatMap(\.step.notes) + notes
        if part.open, there.count > 1 { return [line(there.map(\.step), run: part.steps.map(\.step.id), open: true)] + opened(there.map(\.step), after: after, notes: notes) }

        var rows: [Row] = [], sorts: Set<Sort> = [], lined = false
        for one in there {
            guard let sort = one.sort else { rows.append(own(one.step)); continue }
            guard sorts.insert(sort).inserted else { continue }
            var steps = there.filter { $0.sort == sort }.map(\.step)
            if sort == .run {
                // Only with nothing at the turn's foot to say it, as while a card asks.
                let now = steps.filter { works($0.call) && !($0.call.status == .pending && answered($0)) }
                steps.removeAll { works($0.call) }
                if steps.count > 1 { rows.append(line(steps, run: part.steps.map(\.step.id), open: false)); lined = true } else { rows += steps.map { own($0, newest: look.going) } }
                if now.count > 1 { rows.append(line(now, run: part.steps.map(\.step.id), now: true, open: false)) } else { rows += now.map { own($0) } }
            } else if steps.count > 1 {
                let ids = steps.map(\.id), open = ids.contains { look.folds.runs($0, sort) }
                rows += [line(steps, sort, run: ids, open: open)] + (open ? opened(steps) : [])
            } else { rows += steps.map { own($0) } }
        }
        // What was thought and said meanwhile is in the line, once there is one. What the harness says while the person looks on is seen.
        if !lined { rows += after.map { Row(id: $0.id, kind: .thought($0, fold: nil)) } }
        return lined && !look.live ? rows : rows + said.compactMap { note($0) }
    }
    private static func note(_ item: ChatItem, inside: Bool = false) -> Row? {
        guard case .notice(let said) = item.content else { return nil }
        return Row(id: item.id, kind: .note(item, said), inside: inside)
    }

    /// It is written, or runs.
    static func works(_ call: ChatToolCall) -> Bool { call.status == .running || call.status == .pending }

    /// Whether a thought goes with the step after it, however long it took. One that still comes is said at the turn's foot, and
    /// one that the person opened stays before their eyes.
    static func tucks(_ item: ChatItem, _ look: Look) -> Bool {
        guard case .thinking(let thinking) = item.content else { return true }
        return !thinking.streaming && (ChatFolds.opensThinking(thinking) || !look.folds.shows(item.id, standard: false))
    }
    private static func brief(_ item: ChatItem, _ look: Look) -> Bool {
        guard case .thinking(let thinking) = item.content else { return true }
        return ChatSteps.tucks(thinking, seconds: look.thought[item.id], opened: look.folds.shows(item.id, standard: false))
    }

    /// The to-do lists that were not taken and that a later one was in place of.
    private static func replaced(_ steps: [ChatSteps.Step]) -> Set<String> {
        let lists = steps.filter { ChatToolWords.lists.contains($0.call.name) }
        guard let last = lists.lastIndex(where: { $0.call.status == .done }) else { return [] }
        return Set(lists[..<last].filter { $0.call.status == .failed && !$0.call.denied }.map(\.id))
    }
    /// Which line a step is in. Nil for one that has a row of its own.
    private static func sort(_ step: ChatSteps.Step, failures: Set<String>, _ look: Look) -> Sort? {
        let call = step.call
        // An answer that said something, and what the person has open.
        if step.answers.contains(where: { $0.inner || !(look.feedback[$0.id] ?? "").isEmpty }) { return nil }
        if look.folds.kept.contains(step.id), look.live || look.folds.chosen[step.id] == true { return nil }
        // An answer that lasts stays in sight. The first use of each of a server's tools can have one.
        if [.done, .ranOn].contains(call.status), step.answers.contains(where: { ChatApprovalWords.mark($0.approval, harness: look.harness) != nil }) { return .allowed }
        return switch call.status {
        case .failed where call.denied: .denied
        // What failed and still stands. Put right by a later step of its kind it is no more than that it ran, once the person has moved on.
        case .failed: look.live || failures.contains(step.id) ? ChatToolWords.lists.contains(call.name) ? .list : .failed : .run
        case .cancelled: .stopped
        // It still runs after its turn, and has its Stop.
        case .runsOn: nil
        // It waits for the person.
        case .pending: !look.going && call.inputState != .streaming && !answered(step) ? nil : .run
        case .running, .done, .ranOn: .run
        }
    }

    /// The person has allowed it, and it is about to run.
    private static func answered(_ step: ChatSteps.Step) -> Bool { step.answers.contains { if case .chosen(let option)? = $0.approval.resolution { option != .deny } else { false } } }

    // MARK: What a line says

    enum Deed: Hashable {
        case command, file, search, web, page, list, added, edited, deleted
        /// `reads`: it only read what a page says.
        case browser(reads: Bool)
        /// Another server's tool, by the server's name.
        case server(String)
        /// A tool that is none of the harness's known ones, and whose server nobody knows.
        case tool
    }
    /// What a step did, and of what: a file read or edited twice is one file. A command can be several steps in the browser, and
    /// a change several files.
    static func deeds(_ call: ChatToolCall, folder: String) -> [(deed: Deed, of: String?)] {
        let browser = ChatMCPTool.steps(call, folder: folder)
        if !browser.isEmpty { return browser.map { (.browser(reads: [.text, .snapshot].contains($0.command)), nil) } }
        if let server = ChatMCPTool.server(call.name) { return [(.server(server), nil)] }
        let file = call.locations.first?.path ?? call.title
        switch call.kind {
        case .edit:
            guard !ChatToolWords.guessed(call) else { return [(.tool, nil)] }
            return call.diffs.isEmpty ? [(.edited, file)] : call.diffs.map { ($0.created ? .added : $0.deleted ? .deleted : .edited, $0.path) }
        // The list itself shows over the composer: the call that writes it has nothing more to say.
        case .other: return [(ChatToolWords.lists.contains(call.name) ? .list : .tool, nil)]
        case _ where !ChatToolWords.own(call): return [(.tool, nil)]
        case .execute: return [(.command, nil)]
        case .read: return [(.file, file)]
        case .search: return [(.search, nil)]
        case .fetch: return [(ChatToolWords.searches.contains(call.name) ? .web : .page, nil)]
        }
    }

    /// What steps did, by kind, each kind where it came first: so a line's beginning stays as it grows.
    struct Tally: Equatable {
        private(set) var order: [Deed] = []
        private var counts: [Deed: Int] = [:]
        /// The kinds of each step.
        private var steps: [Set<Deed>] = []

        init(_ steps: [ChatSteps.Step], folder: String) {
            var things: [Deed: Set<String>] = [:]
            for step in steps {
                let deeds = ChatRuns.deeds(step.call, folder: folder)
                self.steps.append(Set(deeds.map(\.deed)))
                for (deed, thing) in deeds {
                    if !order.contains(deed) { order.append(deed) }
                    if let thing { things[deed, default: []].insert(thing) } else { counts[deed, default: 0] += 1 }
                }
            }
            // A page is read to do something with it: beside other steps in the browser that is one of them.
            if let read = counts[.browser(reads: true)], let used = counts[.browser(reads: false)] {
                counts[.browser(reads: false)] = read + used
                counts[.browser(reads: true)] = nil
                let first = order.firstIndex { if case .browser = $0 { true } else { false } }!
                order[first] = .browser(reads: false)
                order = order.enumerated().filter { $0.offset == first || !($0.element == .browser(reads: false) || $0.element == .browser(reads: true)) }.map(\.element)
                self.steps = self.steps.map { $0.contains(.browser(reads: true)) ? $0.subtracting([.browser(reads: true)]).union([.browser(reads: false)]) : $0 }
            }
            // A file that was made and then changed is one that was made.
            if let added = things[.added], let edited = things[.edited] { things[.edited] = edited.subtracting(added) }
            for (deed, all) in things { counts[deed] = all.count }
            order.removeAll { (counts[$0] ?? 0) == 0 }
        }

        /// "Ran 4 commands, read 2 files". `most`: so many kinds, and of the others only how many steps they were, for a
        /// narrow column.
        func words(now: Bool = false, most: Int = .max) -> String {
            let shown = order.prefix(most)
            var parts = shown.map { phrase($0, counts[$0] ?? 0, alone: order.count == 1, now: now) }
            let left = order.count > most ? steps.count { $0.isDisjoint(with: shown) } : 0
            if left > 0 { parts.append(left == 1 ? "1 more step" : "\(left) more steps") }
            let line = parts.joined(separator: ", ")
            return line.prefix(1).uppercased() + line.dropFirst()
        }
    }
    private static func phrase(_ deed: Deed, _ count: Int, alone: Bool, now: Bool) -> String {
        let one = count == 1, times = one || now ? "" : " \(count) times", files = one ? "a file" : "\(count) files"
        return switch deed {
        case .command: (now ? "running " : "ran ") + (one ? "a command" : "\(count) commands")
        case .file: (now ? "reading " : "read ") + files
        case .added: (now ? "adding " : "added ") + files
        case .edited: (now ? "editing " : "edited ") + files
        case .deleted: (now ? "deleting " : "deleted ") + files
        case .search: (now ? "searching" : "searched") + " the project" + times
        case .web: (now ? "searching" : "searched") + " the web" + times
        case .page: (now ? "fetching " : "fetched ") + (one ? "a page" : "\(count) pages")
        case .browser(reads: true) where !alone: (now ? "reading" : "read") + " a page" + times
        case .browser: (now ? "using" : "used") + " the browser" + (alone && !one ? ": \(count) steps" : "")
        case .list: (now ? "updating" : "updated") + " the to-do list"
        case .server(let name): (now ? "using " : "used ") + name + times
        case .tool: (now ? "using " : "used ") + (alone ? (one ? "a tool" : "\(count) tools") : one ? "another tool" : "\(count) other tools")
        }
    }
    static func symbol(_ deed: Deed?) -> String {
        switch deed {
        case .command: ChatToolWords.symbol(.execute)
        case .file: ChatToolWords.symbol(.read)
        case .added, .edited, .deleted: ChatToolWords.symbol(.edit)
        case .search, .web: ChatToolWords.symbol(.search)
        case .page, .browser: ChatToolWords.symbol(.fetch)
        case .list: "checklist"
        case .server, .tool, nil: ChatToolWords.symbol(.other)
        }
    }
    /// The lines that the steps' changes added and removed. What failed changed nothing.
    static func lines(_ steps: [ChatSteps.Step]) -> (added: Int, removed: Int) {
        steps.reduce(into: (0, 0)) { sum, step in
            guard step.call.kind == .edit, step.call.status == .done else { return }
            for diff in step.call.diffs { sum.0 += diff.added; sum.1 += diff.removed }
        }
    }

    /// The steps as text, a line each, for Copy: a command as it was written.
    static func text(_ steps: [ChatSteps.Step], harness: String, folder: String) -> String {
        steps.map { step in
            ChatToolWords.command(step.call, harness: harness) ?? ChatToolWords.verb(step.call, folder: folder) + " " + ChatToolWords.title(step.call, folder: folder)
        }.joined(separator: "\n")
    }

    // MARK: Find

    /// What can be found in a group: each step's words and what the harness said meanwhile, by their ids.
    private static func said(_ items: [ChatItem], folder: String) -> [(id: String, text: String)] {
        ChatSteps.of(items).flatMap { step in step.notes.compactMap(told) + [(step.id, ChatToolWords.title(step.call, folder: folder))] } + ChatSteps.notes(items).compactMap(told)
    }
    private static func told(_ item: ChatItem) -> (id: String, text: String)? { if case .notice(let note) = item.content { (item.id, note.text) } else { nil } }
    /// What the group's rows say, as find looks through them and as they mark it.
    static func texts(_ items: [ChatItem], folder: String) -> [String] { said(items, folder: folder).map(\.text) }
    /// The row that has the match with this number among the group's.
    static func found(_ index: Int, _ query: String, in items: [ChatItem], folder: String) -> String? {
        var before = 0
        return said(items, folder: folder).first { one in
            before += ChatFinding.ranges(of: query, in: one.text).count
            return index < before
        }?.id
    }
    /// Which of the matches is the first in each row.
    static func firsts(_ query: String, in items: [ChatItem], folder: String) -> [String: Int] {
        var firsts: [String: Int] = [:], count = 0
        for one in said(items, folder: folder) {
            firsts[one.id] = count
            count += ChatFinding.ranges(of: query, in: one.text).count
        }
        return firsts
    }
    /// The fold of the line that has to open for a row to show: that of its failures or of what was stopped, or that of all. Nil where
    /// it has a row already.
    static func hides(_ row: String, in items: [ChatItem], _ look: Look) -> (run: [String], sort: Sort)? {
        let rows = rows(items, look)
        guard !rows.contains(where: { $0.id == row }) else { return nil }
        for one in rows { if case .line(let line) = one.kind, line.sort != .run, line.run.contains(row) { return (line.run, line.sort) } }
        let steps = ChatSteps.of(items), step = steps.contains { $0.id == row } ? row : steps.first { $0.notes.contains { $0.id == row } }?.id ?? steps.last?.id
        return step.map { ([$0], .run) }
    }
    /// About where a row stands in its group, from 0 at the top to 1 at the end: near enough to bring it into view.
    static func place(of row: String, in items: [ChatItem], _ look: Look) -> CGFloat {
        var over: CGFloat = 0, all: CGFloat = 0
        for one in rows(items, look) {
            if one.id == row { over = all + 13 }
            all += 26
            // What a step shows open: its header, and its output up to where that scrolls.
            if case .step(let shown) = one.kind, look.folds.opens(one.id) {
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
    @Environment(\.chatType) private var type

    var body: some View {
        switch line.sort {
        case .run: steps
        case .failed: several("failed", "xmark.circle", under: line.why)
        case .list: several("", "xmark.circle", words: line.steps.last.map { ChatToolWords.unlisted($0.call) + ", \(line.steps.count) times" },
                            under: line.steps.last.flatMap { ChatToolWords.why($0.call, plan: conversation.pinnedPlan?.todos) })
        case .stopped: several("stopped", "stop.circle")
        case .denied: several("denied", "hand.raised")
        case .allowed: several(allowed, "checkmark.circle")
        }
    }

    /// All that went well.
    private var steps: some View {
        let tally = ChatRuns.Tally(line.steps, folder: conversation.folder), words = tally.words(now: line.now), changed = ChatRuns.lines(line.steps)
        let time = line.now ? nil : conversation.meter.clock.words(line.steps), lines = changed.added + changed.removed > 0 ? changed : nil
        return button(copies: true) {
            ChatStepLine(symbol: ChatRuns.symbol(tally.order.first), open: line.open, holds: true, wraps: true) {
                // Whole where there is room, on two lines where there is not, and in the narrowest column the kinds that came first and
                // how many steps besides. The counts of a change are part of the words, and stay with them.
                ViewThatFits(in: .horizontal) {
                    text(words, time, lines).lineLimit(1)
                    ForEach([Int.max, 4, 3, 2, 1], id: \.self) { most in
                        let words = tally.words(now: line.now, most: most)
                        text(words, time, lines).lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(idealWidth: wrapped(words, time, lines))
                    }
                }
                if line.now { running }
            }
        }
        .accessibilityLabel([words + failed, time, lines.map { ChatCounts.said($0.added, $0.removed) }].compactMap { $0 }.joined(separator: ", "))
    }
    /// Several that didn't: a row for all of them, with the newest one's last word where they failed.
    private func several(_ word: String, _ symbol: String, words: String? = nil, under: String? = nil) -> some View {
        let words = words ?? "\(line.steps.count) steps \(word)"
        return button(copies: true) {
            ChatStepLine(symbol: symbol, open: line.open, holds: true, under: line.open ? nil : under) {
                Text(words).fontWeight(.medium).monospacedDigit().lineLimit(1).foregroundStyle(line.sort == .failed ? AnyShapeStyle(ChatColumn.removed) : AnyShapeStyle(ChatInk.secondary))
            }
        }
        .accessibilityLabel([words, under].compactMap { $0 }.joined(separator: ", "))
    }
    /// How long the steps' answers last, in the words of a single step's row, where it is the same for all.
    private var allowed: String {
        let marks = Set(line.steps.compactMap { step in step.answers.compactMap { ChatApprovalWords.mark($0.approval, harness: conversation.harness) }.last })
        return marks.count == 1 ? marks.first! : "allowed for longer"
    }
    private func button(copies: Bool, @ViewBuilder _ label: () -> some View) -> some View {
        Button(action: toggle, label: label)
            .buttonStyle(.plain)
            .contextMenu { Button("Copy Steps") { ChatCopy.put(ChatRuns.text(line.steps, harness: conversation.harness, folder: conversation.folder)) } }
            .help(line.open ? "Fold the steps away" : "Show every step")
            .accessibilityValue(line.open ? "Expanded" : "Collapsed")
            .accessibilityHint(line.open ? "Hides the steps" : "Shows the steps")
    }

    /// ", 1 failed", in red while one of them stands.
    private var failed: String { line.failed > 0 ? ", \(line.failed) failed" : "" }
    /// The time and the counts hold to the last word: a line breaks before that, and not in them.
    private static func tail(_ time: String?, _ lines: (added: Int, removed: Int)?) -> (time: String, added: String, removed: String) {
        let held = { (text: String) in text.replacingOccurrences(of: " ", with: "\u{A0}") }
        return (time.map { "\u{A0}·\u{A0}" + held($0) } ?? "", lines.map { $0.added > 0 ? "\u{A0}\u{A0}+" + ChatCounts.words($0.added) : "" } ?? "",
                lines.map { $0.removed > 0 ? "\u{A0}\($0.added > 0 ? "" : "\u{A0}")−" + ChatCounts.words($0.removed) : "" } ?? "")
    }
    private func text(_ words: String, _ time: String?, _ lines: (added: Int, removed: Int)?) -> some View {
        let tail = Self.tail(time, lines), end = line.stands ? Text(failed).foregroundStyle(ChatColumn.removed) : Text(failed)
        return Text("\(Text("\(Text(words))\(end)").fontWeight(.medium))\(Text(tail.time))\(Text(tail.added).foregroundStyle(ChatColumn.added))\(Text(tail.removed).foregroundStyle(ChatColumn.removed))")
            .monospacedDigit()
    }
    /// How wide the words have to be to go on two lines.
    private func wrapped(_ words: String, _ time: String?, _ lines: (added: Int, removed: Int)?) -> CGFloat {
        let tail = Self.tail(time, lines), whole = words + failed + tail.time + tail.added + tail.removed
        return ((whole as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: type.step, weight: .medium)]).width / 2 + type.step * 4).rounded(.up)
    }

    /// One clock for all, from when the first began.
    private var running: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let clock = conversation.meter.clock, first = line.steps.compactMap { step in clock.began[step.id].map { ($0, step.id) } }.min { $0.0 < $1.0 }?.1
            if let time = first.flatMap({ clock.words($0, running: true, at: conversation.halted ?? context.date) }) {
                Text(time).monospacedDigit().lineLimit(1)
            } else {
                ProgressView().controlSize(.mini)
            }
        }
        .layoutPriority(1)
    }
}
