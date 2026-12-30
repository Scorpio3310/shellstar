import SwiftUI
import AppKit

// The cards of the reading column: tool calls in groups, a short diff, an approval and a question in the flow of the
// conversation, and what a turn changed.

/// Tool calls one after another, without a frame: they are how the answer came about, not the answer. Several that are over
/// are one line, which opens to a row for each; what the person has to see has its row either way (`ChatRuns`).
struct ChatToolGroup: View {
    let conversation: ChatSessionController
    let items: [ChatItem]
    /// The turn runs, or ended before the person's eyes: nothing in it closes by itself.
    var live = false
    /// More steps may come (`ChatRuns.Look.going`).
    var going = false
    @Environment(\.chatScroll) private var scroll
    @Environment(\.chatFindMark) private var mark

    var body: some View {
        let look = ChatRuns.Look(conversation, live: live, going: going)
        let firsts = mark.map { ChatRuns.firsts($0.query, in: items, folder: conversation.folder) } ?? [:]
        VStack(alignment: .leading, spacing: 0) {
            // Agents that were started one after another stand in one frame.
            ForEach(ChatCrewPart.of(ChatRuns.rows(items, look), told: conversation.agents)) { part in
                switch part.kind {
                case .crew(let steps): ChatCrewFrame(conversation: conversation, steps: steps)
                case .row(let one): row(one, look, firsts: firsts)
                }
            }
        }
    }

    private func row(_ row: ChatRuns.Row, _ look: ChatRuns.Look, firsts: [String: Int]) -> some View {
        Group {
            switch row.kind {
            case .line(let line):
                ChatRunLine(conversation: conversation, line: line) {
                    scroll.fold(opens: !line.open) { conversation.folds.run(line.run, open: !line.open, line.sort) }
                }
            case .thought(let item, let fold):
                if case .thinking(let thinking) = item.content { ChatThinkingView(conversation: conversation, id: item.id, thinking: thinking, fold: fold) }
            case .note(_, let note): ChatNoteView(note: note)
            case .step(let step):
                let open = look.folds.opens(step.id)
                ChatToolRow(conversation: conversation, id: step.id, call: step.call, open: open, thoughts: step.thoughts, children: step.inner.count,
                            under: row.newest ? nil : ChatToolWords.under(step, folder: look.folder, plan: ChatToolWords.missed(step.call) ? conversation.pinnedPlan?.todos : nil), answers: step.answers,
                            brief: step.call.kind == .execute && step.call.status == .running,
                            mark: mark, first: firsts[step.id] ?? 0) {
                    scroll.fold(opens: !open) {
                        if !row.inside { conversation.folds.keep(step.id) }
                        conversation.folds.toggle(step.id)
                    }
                }
            }
        }
        .modifier(ChatRunInside(inside: row.inside))
    }
}

/// The rows of an open line stand under its words, behind a bar that goes down from its mark.
private struct ChatRunInside: ViewModifier {
    let inside: Bool

    func body(content: Content) -> some View {
        content
            .padding(.leading, inside ? ChatStep.indent : 0)
            .overlay(alignment: .leading) {
                if inside { Rectangle().fill(ChatColumn.bar).frame(width: 1).padding(.leading, ChatStep.mark / 2 - 0.5).accessibilityHidden(true) }
            }
    }
}

/// One tool call: what it is, what it was about and how it went, and opened, its output or its diff.
struct ChatToolRow: View {
    let conversation: ChatSessionController
    let id: String
    let call: ChatToolCall
    let open: Bool
    /// The thoughts before it that have no line of their own: it shows them opened.
    var thoughts: [ChatItem] = []
    /// Steps of an agent the call started, and what it does now or came back with.
    var children = 0
    var under: String? = nil
    /// How the person answered, where it or its agent asked.
    var answers: [ChatSteps.Answer] = []
    /// A command that runs: it shows the newest lines it printed.
    var brief = false
    /// Find's marks, and which of the group's matches is the first in this row.
    var mark: ChatFindMark? = nil
    var first = 0
    let toggle: () -> Void
    /// What the open call shows first.
    var start = ChatToolTab.shown
    /// What the open call shows: its output or diff, or its input and output as the harness gave them.
    @State private var tab: ChatToolTab?
    @Environment(\.chatType) private var type

    var body: some View {
        let shows = ChatToolWords.opens(call), opens = shows || !thoughts.isEmpty, folder = conversation.folder
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: ChatStep.gap) {
                Button(action: toggle) {
                    ChatStepLine(symbol: ChatToolWords.symbol(call, folder: folder), open: open, opens: opens, holds: call.status == .failed && !call.denied, under: open ? nil : under) { line }
                }
                .buttonStyle(.plain)
                .allowsHitTesting(opens)
                .contextMenu { ChatToolMenu(call: call, harness: conversation.harness, folder: conversation.folder) }
                .accessibilityLabel(ChatToolWords.verb(call, folder: folder) + " " + ChatToolWords.title(call, folder: folder))
                .help((answers.map { ChatApprovalWords.answered($0.approval, harness: conversation.harness) }.filter { $0 != "Allowed once" } + thought).joined(separator: "\n"))
                .accessibilityValue(([ChatToolSummary.of(call)?.text, call.status == .running ? "Running" : conversation.meter.clock.words(id, running: false, at: .now),
                                      children > 0 ? (children == 1 ? "1 step" : "\(children) steps") : nil, under] + marks + thought).compactMap { $0 }.joined(separator: ", "))
                .accessibilityHint(opens ? (open ? "Hides the output" : "Shows the output") : "")
                if call.status == .runsOn {
                    Button("Stop") { Task { await conversation.end(command: id) } }
                        .buttonStyle(.plain).font(type.stepFont).foregroundStyle(Color(nsColor: .linkColor)).fixedSize()
                        .frame(minHeight: ChatStep.height(type))
                        .help(call.kind == .execute ? "Ends this command and what it started" : "Ends this and leaves the rest at work").accessibilityLabel("Stop " + ChatToolWords.title(call, folder: conversation.folder))
                }
            }
            // Under the words of its line, clear of the marks' column.
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(thoughts) { item in
                        if case .thinking(let thinking) = item.content {
                            ChatThinkingView(conversation: conversation, id: item.id, thinking: thinking, fold: "in:" + item.id)
                        }
                    }
                    if shows {
                        opened.padding(.top, 2).padding(.bottom, 8)
                            // What it waits to be allowed is read here too, in the app's own letters as on its card.
                            .transformEnvironment(\.chatType) { if waits { $0.theme = $0.theme.asked } }
                    }
                }
                .padding(.leading, ChatStep.indent)
            }
        }
    }

    /// Whether the person is asked about it now.
    private var waits: Bool {
        call.status == .pending || conversation.transcript.openTurn?.items.contains { if case .approval(let approval) = $0.content { approval.pending && approval.tool == id } else { false } } == true
    }

    /// A thought that went on for a while and has no line: "Thought for 9 s", for the row's help and for VoiceOver.
    private var thought: [String] {
        thoughts.compactMap { item in
            guard case .thinking(let thinking) = item.content, let seconds = conversation.thought[item.id], seconds >= ChatSteps.brief else { return nil }
            return ChatProgress.thought(thinking, seconds: seconds)
        }
    }

    /// What the open call shows, in one box with one header: what else there is to see at its left, and Copy at its right.
    @ViewBuilder private var opened: some View {
        let tabs = ChatToolTab.tabs(call), chosen = tab ?? start, shown = tabs.contains(chosen) ? chosen : tabs.first ?? .input
        let choice = ChatToolTabs(tabs: tabs, call: call, shown: Binding(get: { shown }, set: { tab = $0 }))
        // The command as it was written, where the line says it otherwise or may cut it.
        let whole = ChatToolWords.whole(call, harness: conversation.harness, folder: conversation.folder)
        switch shown {
        case .shown where call.kind == .edit && call.diffs.count == 1:
            ChatDiffView(diff: call.diffs[0], tabs: choice)
        case .shown where call.kind == .edit && !call.diffs.isEmpty:
            // Several files each have their name over their lines.
            VStack(alignment: .leading, spacing: 8) {
                choice.padding(.leading, 12)
                ForEach(Array(call.diffs.enumerated()), id: \.offset) { _, diff in ChatDiffView(diff: diff, path: true, folder: conversation.folder) }
            }
        case .shown, .output:
            ChatOutputView(output: call.output, tail: call.kind == .execute, command: ChatToolWords.command(call, harness: conversation.harness),
                           brief: brief, tabs: choice, whole: whole)
        case .input:
            ChatOutputView(output: ChatToolTab.input(call), label: "Copy Input", tabs: choice, whole: whole)
        }
    }

    /// The answers' words on the line: an answer that lasts, what a refusal said to do instead, and how much a subagent
    /// was refused.
    private var marks: [String] {
        var marks: [String] = []
        for answer in answers {
            if let mark = ChatApprovalWords.mark(answer.approval, harness: conversation.harness), !marks.contains(mark) { marks.append(mark) }
            if let said = conversation.feedback[answer.id], !said.isEmpty { marks.append("“\(said)”") }
        }
        let refused = answers.count { $0.inner && $0.approval.resolution == .chosen(.deny) }
        return refused > 0 ? marks + ["\(refused) denied"] : marks
    }

    /// The call in a line: "Ran npm test  12 passed". What came of it follows what it was, for the eye to read on.
    @ViewBuilder private var line: some View {
        let title = ChatToolWords.title(call, folder: conversation.folder)
        // Find's chosen match shows, also where the words are cut for want of room.
        let chosen = mark?.current.map { $0 >= first && $0 < first + ChatFinding.ranges(of: mark?.query ?? "", in: title).count } ?? false
        Text(ChatToolWords.verb(call, folder: conversation.folder)).fontWeight(.medium).fixedSize()
        // Commands and paths in the code font; what a subagent was set to do in words.
        (mark == nil ? Text(title) : Text(ChatFinding.marked(title, mark, first: first)))
            .font(ChatToolWords.prose(call, folder: conversation.folder) ? type.stepFont : type.outputFont)
            .lineLimit(chosen ? nil : 1).truncationMode(.middle)
            .padding(.leading, -3)
        if children > 0 {
            Text(children == 1 ? "1 step" : "\(children) steps").fixedSize()
        }
        if call.status == .running {
            // One clock, where the result will stand.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let time = conversation.meter.clock.words(id, running: true, at: context.date) {
                    Text(time).monospacedDigit().lineLimit(1)
                } else {
                    ProgressView().controlSize(.mini)
                }
            }
            .layoutPriority(1)
        } else if call.status == .pending, call.inputState == .streaming {
            ProgressView().controlSize(.mini)
        } else if call.status == .pending {
            Text("Waiting").foregroundStyle(ChatInk.warning).fixedSize()
        }
        if call.kind == .edit, call.status != .failed, !call.diffs.isEmpty {
            ChatCounts(added: call.diffs.reduce(0) { $0 + $1.added }, removed: call.diffs.reduce(0) { $0 + $1.removed })
        } else if let summary = ChatToolSummary.of(call) {
            Text(summary.text).monospacedDigit().fixedSize()
                .foregroundStyle(summary.tone == .bad ? ChatColumn.removed : summary.tone == .good ? ChatColumn.added : ChatInk.secondary)
        }
        if call.status != .running, let time = conversation.meter.clock.words(id, running: false, at: .now) {
            Text((ChatToolSummary.of(call) == nil ? "" : "· ") + time).monospacedDigit().fixedSize().padding(.leading, ChatToolSummary.of(call) == nil ? 0 : -4)
        }
        ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
            Text("· " + mark).lineLimit(1).truncationMode(.tail).padding(.leading, -4)
        }
    }
}

/// "+2 −1", in green and red.
struct ChatCounts: View {
    let added: Int
    let removed: Int
    /// A number as the English words around it write it, whatever the Mac's own language: "2,001".
    static func words(_ count: Int) -> String { count.formatted(.number.locale(Locale(identifier: "en_US"))) }

    var body: some View {
        // A count of none is left out.
        HStack(spacing: 5) {
            if added > 0 || removed == 0 { Text("+" + Self.words(added)).foregroundStyle(ChatColumn.added) }
            if removed > 0 { Text("−" + Self.words(removed)).foregroundStyle(ChatColumn.removed) }
        }
        .monospacedDigit().fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.said(added, removed))
    }
    /// The same for VoiceOver: "1 line added, 2 removed", and a count of none is left out too.
    static func said(_ added: Int, _ removed: Int) -> String {
        guard added > 0 || removed == 0 else { return "\(words(removed)) \(removed == 1 ? "line" : "lines") removed" }
        return "\(words(added)) \(added == 1 ? "line" : "lines") added" + (removed > 0 ? ", \(words(removed)) removed" : "")
    }
}

/// The line over what a box holds, the same over code, output and a diff: what it is at the left, and at the right what
/// to do with it, Copy at the end.
struct ChatWellHeader<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.chatType) private var type

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                leading().foregroundStyle(ChatInk.secondary)
                Spacer(minLength: 8)
                trailing()
            }
            .font(type.metaFont)
            .padding(.leading, 12).padding(.trailing, 4)
            .frame(minHeight: 28)
            Divider().opacity(0.6)
        }
    }
}

/// What an open call can show, at the left of its box's header, where a code block has its language: the chosen one in
/// the text's own ink, the others quiet. One alone is no choice, and says what the box holds.
struct ChatToolTabs: View {
    let tabs: [ChatToolTab]
    let call: ChatToolCall
    @Binding var shown: ChatToolTab
    @Environment(\.chatType) private var type

    var body: some View {
        if tabs.count < 2 {
            Text(shown.title(call)).font(type.metaFont).foregroundStyle(ChatInk.secondary).fixedSize()
        } else {
            HStack(spacing: 2) {
                ForEach(tabs, id: \.self) { tab in
                    Button { shown = tab } label: {
                        // As wide chosen as not: the others stay where they are.
                        Text(tab.title(call)).fontWeight(.medium).opacity(tab == shown ? 1 : 0)
                            .overlay { Text(tab.title(call)).opacity(tab == shown ? 0 : 1) }
                            .foregroundStyle(tab == shown ? Color.primary : ChatInk.secondary)
                            .padding(.horizontal, 6).frame(minHeight: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.title(call))
                    .accessibilityAddTraits(tab == shown ? .isSelected : [])
                }
            }
            .font(type.metaFont).fixedSize()
            // The words stand where one alone would.
            .padding(.leading, -6)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("What the call shows")
        }
    }
}

/// A tool call's output, in a box with a header. A command's shows its end, where the result is; other output its start.
/// Lines that a test runner marks as failed or passed are coloured. Long output opens to all of it, up to `most` lines,
/// by the button in the header that says how many there are; Copy takes the whole. `brief`: only the newest few lines,
/// for a command that prints as one looks on, so that the box stops growing and the page under it stays still.
struct ChatOutputView: View {
    let output: String
    var tail = false
    /// The command it is the output of, for Copy Command.
    var command: String? = nil
    /// What Copy copies.
    var label = "Copy Output"
    var brief = false
    /// What else the call can show.
    var tabs: ChatToolTabs? = nil
    /// The command as it was written, over the output, where the call's line says it otherwise.
    var whole: String? = nil
    /// In a sheet, which is no taller than its window (`SheetRoom`): the box is lower, and gives way before the words and
    /// the buttons around it do.
    var yields = false
    static let lines = 40
    /// As many as its box shows without scrolling, or so. With more, its head says how many there are.
    static let fits = 13
    static let few = 8
    /// The most lines an output shows opened. Copy takes all of it.
    static let most = 2_000
    @State private var all = false
    @Environment(\.chatType) private var type

    var body: some View {
        if brief, !all { newest } else { long }
    }

    private var long: some View {
        // The line break that an output ends with is not a line of it.
        let every = (output.hasSuffix("\n") ? output.dropLast() : output[...]).split(separator: "\n", omittingEmptySubsequences: false)
        let limit = all ? Self.most : Self.lines
        let shown = tail ? every.suffix(limit) : every.prefix(limit)
        let left = every.count - shown.count
        return box(all || every.count > Self.fits ? every.count : nil) {
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 0) {
                    if tail, left > 0 { more(left) }
                    Text(Self.styled(shown.joined(separator: "\n")))
                        .font(type.blockFont)
                        .lineSpacing(2).fixedSize().textSelection(.enabled)
                    if !tail, left > 0 { more(left) }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .shadedSideways()
            }
            // A command's result is at its end: the box opens there.
            .defaultScrollAnchor(tail ? .bottomLeading : .topLeading)
            // Three lines are in view however small the window is.
            .frame(minHeight: yields ? min(CGFloat(shown.count) * 15 + 18, 63) : nil, maxHeight: all ? 520 : yields ? 130 : 240)
            .fixedSize(horizontal: false, vertical: !yields)
        }
    }

    /// The newest lines, of an output that may be long and grows as it is drawn: only its end is gone through.
    private var newest: some View {
        let (lines, count) = Self.newest(output)
        return box(count > lines.count ? count : nil) {
            Text(Self.styled(lines.joined(separator: "\n")))
                .font(type.blockFont)
                .lineSpacing(2).fixedSize().textSelection(.enabled)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
        }
    }
    /// The last lines printed, `few` at most, and how many there are in all. A line of progress that a tool draws over
    /// itself, with a return and no new line, counts once, as it is now.
    static func newest(_ output: String) -> (lines: [String], count: Int) {
        // A return and a new line are one character in Swift, which `split` would pass over.
        let end = String(decoding: output.utf8.suffix(6_000), as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
        var lines = end.split(separator: "\n", omittingEmptySubsequences: false).map { String($0.split(separator: "\r").last ?? "") }
        var empty = 0
        while lines.last?.allSatisfy(\.isWhitespace) == true { lines.removeLast(); empty += 1 }
        let breaks = output.utf8.withContiguousStorageIfAvailable { $0.count { $0 == 0x0A } } ?? output.utf8.count { $0 == 0x0A }
        return (lines.suffix(few).map { String($0.prefix(400)) }, max(lines.count, breaks + 1 - empty))
    }

    /// The box and its header, with the way to all lines when there are more than it shows.
    private func box(_ count: Int?, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ChatWellHeader {
                if let tabs { tabs } else { Text("Output") }
            } trailing: {
                HStack(spacing: 2) {
                    if let count { ChatAllLines(count: count, all: $all) }
                    ChatCopyButton(text: output, label: label)
                }
            }
            if let whole { ChatWholeCommand(command: whole) }
            content()
        }
        .chatInset()
        .contextMenu {
            Button(label) { ChatCopy.put(output) }
            if let command { Button("Copy Command") { ChatCopy.put(command) } }
        }
    }

    private func more(_ count: Int) -> some View {
        Text(count == 1 ? "1 more line" : "\(count) more lines").font(type.metaFont).foregroundStyle(ChatInk.secondary).padding(.vertical, 2)
    }

    /// Test runners' marks for what failed and passed, and their counts, in red and green.
    static func styled(_ text: String) -> AttributedString {
        var styled = AttributedString(text)
        var lineStart = styled.startIndex
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let end = styled.index(lineStart, offsetByCharacters: line.count)
            let trimmed = line.drop(while: { $0 == " " })
            if trimmed.hasPrefix("×") || trimmed.hasPrefix("✗") || trimmed.hasPrefix("✕") || trimmed.hasPrefix("FAIL") {
                styled[lineStart ..< end].foregroundColor = ChatColumn.removed
            } else if trimmed.hasPrefix("✓") || trimmed.hasPrefix("✔") || trimmed.hasPrefix("PASS") {
                styled[lineStart ..< end].foregroundColor = ChatColumn.added
            }
            lineStart = end < styled.endIndex ? styled.index(afterCharacter: end) : end
        }
        for (word, colour) in [("failed", ChatColumn.removed), ("passed", ChatColumn.added)] {
            // From one to the next, so that a long output is gone through once.
            var last = text.startIndex, place = styled.startIndex
            for found in ChatToolSummary.counts(of: word, in: text) {
                let start = styled.index(place, offsetByCharacters: text.distance(from: last, to: found.lowerBound))
                let end = styled.index(start, offsetByCharacters: text.distance(from: found.lowerBound, to: found.upperBound))
                styled[start ..< end].foregroundColor = colour
                (last, place) = (found.upperBound, end)
            }
        }
        return styled
    }
}

/// A command as it was written, over what it printed. A long one is gone through in its own place.
struct ChatWholeCommand: View {
    let command: String
    @Environment(\.chatType) private var type

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("$").foregroundStyle(ChatInk.secondary).accessibilityHidden(true)
                    Text(ChatMarks.shown(command)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .font(type.blockFont).lineSpacing(2)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 130).fixedSize(horizontal: false, vertical: true)
            Divider().opacity(0.6)
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Command")
    }
}

/// A header's button that shows all of a long output or diff in its box, by how many lines there are, or its part again.
struct ChatAllLines: View {
    let count: Int
    @Binding var all: Bool
    @Environment(\.chatScroll) private var scroll

    var body: some View {
        Button { scroll.fold(opens: !all) { all.toggle() } } label: {
            Text(all ? "Show Less" : "Show All \(count.formatted(.number.locale(Locale(identifier: "en_US")))) Lines")
                .fixedSize().padding(.horizontal, 6).frame(minHeight: 22)
        }
        .buttonStyle(ChatActionStyle())
    }
}

/// A short diff: each line with its number, removed lines on red and added ones on green, edge to edge and square, and
/// scrolled sideways when a line is longer than the column. With `path`, the header names the file within the project,
/// with its counts; with `tabs`, it has what else its call can show. A diff without the file's numbers, as an ACP
/// harness's edit gives one, has no column for them.
struct ChatDiffView: View {
    let diff: DiffModel
    var path: Bool = false
    /// The project's folder, which the header's path is said from.
    var folder = ""
    var tabs: ChatToolTabs? = nil
    /// The most lines it shows, until all are asked for.
    var limit = 80
    /// In Review: its lines can be answered.
    var answered: ChatAnswered? = nil
    @State private var all = false
    @Environment(\.chatType) private var type

    var body: some View {
        let headed = path || tabs != nil
        let (lines, more) = ChatDiffLine.lines(diff, limit: all ? max(limit, ChatOutputView.most) : limit)
        VStack(alignment: .leading, spacing: 0) {
            if headed {
                ChatWellHeader {
                    if path {
                        ChatPathLink(path: diff.path, shown: ChatToolWords.short(diff.path, folder: folder))
                            .font(.system(size: type.meta, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    } else if let tabs {
                        tabs
                    }
                } trailing: {
                    HStack(spacing: 2) {
                        if more > 0 || all { ChatAllLines(count: lines.count + more, all: $all) }
                        // The call's own line has the counts of its one file.
                        if path { ChatCounts(added: diff.added, removed: diff.removed).padding(.horizontal, 6) }
                        if !diff.binary { ChatCopyButton(text: ChatDiffLine.text(diff), label: "Copy Changes") }
                    }
                }
            }
            if diff.binary {
                Text("A binary file changed.").font(type.stepFont).foregroundStyle(ChatInk.secondary).padding(8)
            }
            if !lines.isEmpty {
                let content = ChatDiffText.Content(lines: lines, path: diff.path, numbered: diff.numbered, size: type.block, table: type.theme.syntax)
                if let answered { ChatNotedLines(content: content, answered: answered) } else { ChatDiffText(content: content) }
            }
            if more > 0 {
                Text(more == 1 ? "1 more line" : "\(more) more lines").font(type.metaFont).foregroundStyle(ChatInk.secondary).padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
        .font(type.blockFont)
        .textSelection(.enabled)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .chatInset()
    }
}

/// A line of a diff on its ground, with its number where the numbers are the file's, for a card that has to show all of it:
/// it goes on in the next line where it is longer than the box.
struct ChatDiffRow: View {
    let row: ChatDiffLine
    let path: String
    let numbered: Bool
    @Environment(\.chatType) private var type

    var body: some View {
        if let line = row.line {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                // Without the file's numbers there is no column for them. An empty one, in selectable text, hung below the
                // line's baseline and made every row 28 points tall instead of 17.
                if numbered {
                    Text(row.number.map(String.init) ?? "").foregroundStyle(ChatInk.number)
                        .frame(width: 34 + max(0, (type.code - 12) * 2.5), alignment: .trailing).padding(.trailing, 8)
                }
                Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")
                    .foregroundStyle(line.kind == .added ? ChatColumn.added : line.kind == .removed ? ChatColumn.removed : .secondary)
                    .frame(width: 14, alignment: .leading)
                // An empty line is as tall as the others.
                Text(ChatSyntax.line(line.text.isEmpty ? " " : ChatMarks.shown(line.text), path: path, type.theme.syntax))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.trailing, 10)
            }
            .padding(.leading, numbered ? 0 : 12)
            .padding(.vertical, 1.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            // A colour given as a background takes the box's round corners, line for line: a shape is square.
            .background { Rectangle().fill(line.kind == .added ? ChatColumn.addedGround : line.kind == .removed ? ChatColumn.removedGround : .clear) }
        } else {
            Text("⋯").foregroundStyle(ChatInk.number).padding(.leading, numbered ? 30 : 12).padding(.vertical, 1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Asking the person

/// The key a card's button takes, as `ChatApprovalWords.key` gives it.
struct ChatCardShortcut: ViewModifier {
    let key: ChatCardKey
    func body(content: Content) -> some View {
        switch key {
        case .command: content.keyboardShortcut(.return, modifiers: .command)
        case .optionCommand: content.keyboardShortcut(.return, modifiers: [.command, .option])
        case .escape: content.keyboardShortcut(.cancelAction)
        case .none: content
        }
    }
}

/// The one look of every card that puts something to the person, an approval, a plan or a question: a symbol and the
/// question as its title, what it is about, and its answers in a row at the bottom, the one that says no at the left
/// and the default at the right. One that asks is in the orange of the sidebar's bell; one that only shows something,
/// as a plan Codex wrote, is quiet. Insets in it are rounded less than it is, by its padding. A theme of one's own changes none of
/// them but for the page and the grounds they stand on (`ChatTheme.asked`).
struct ChatAskingCard<Content: View, Leading: View, Trailing: View>: View {
    let symbol: String
    let title: String
    var asking = true
    /// Who asks, when a subagent does.
    var byline: String?
    /// Since when it asks.
    var since: Date?
    /// Where the buttons don't fit beside one another, the long ones have lines of their own over the first and the last.
    var apart = false
    @ViewBuilder let content: () -> Content
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.chatType) private var type

    /// The card's corners and padding, and those of what is set into it.
    static var radius: CGFloat { ChatRadius.card }
    static var inset: CGFloat { ChatRadius.well }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: symbol)
                    .foregroundStyle(asking ? AnyShapeStyle(ChatColumn.asking) : AnyShapeStyle(ChatInk.secondary))
                    .accessibilityHidden(true)
                Text(title).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                if let since {
                    Spacer(minLength: 8)
                    ChatAskedAgo(since: since)
                }
            }
            if let byline {
                Label(byline, systemImage: "person.2")
                    .font(type.stepFont).foregroundStyle(ChatInk.secondary).lineLimit(1).truncationMode(.tail)
                    .help("A subagent asks: \(byline)")
            }
            content()
            ChatCardButtons(apart: apart) {
                Group { leading() }.layoutValue(key: ChatCardButtons.AtRight.self, value: false)
                Group { trailing() }.layoutValue(key: ChatCardButtons.AtRight.self, value: true)
            }
            .controlSize(.regular)
        }
        .font(type.cardFont)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(asking ? ChatColumn.askingGround : ChatColumn.well.opacity(0.5), in: shape)
        .overlay(shape.strokeBorder(asking ? AnyShapeStyle(ChatColumn.asking.opacity(0.5)) : AnyShapeStyle(ChatColumn.line)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        // What is asked is in the app's own letters and inks, whatever a theme has.
        .transformEnvironment(\.chatType) { $0.theme = $0.theme.asked }
    }
}

/// A button for words that need more than one line, which macOS's own cuts instead: with its ground and its corners.
struct ChatTallButton: ButtonStyle {
    var main = false
    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 6, style: .continuous) }
    static var ground: Color { Color.primary.opacity(0.085) }
    static func words(_ title: String) -> some View {
        Text(title).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 4).contentShape(Rectangle())
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(main ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(main ? AnyShapeStyle(.tint) : AnyShapeStyle(Self.ground), in: Self.shape)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The buttons under a card, each as wide as its words: in one row, the first at the left and the others at the right, or
/// where they don't fit in rows. They are the same views in both, in the same order, for the keys and for VoiceOver.
struct ChatCardButtons: Layout {
    /// An approval's: the long answer, which is remembered, over Deny at the left and Allow Once at the right. Otherwise the
    /// ones at the right stay together, over the one at the left.
    var apart = false
    var gap: CGFloat = 8, line: CGFloat = 6

    struct AtRight: LayoutValueKey { static let defaultValue = true }

    /// The rows, each with the places of its buttons, for these widths.
    static func rows(_ widths: [CGFloat], right: [Bool], room: CGFloat, gap: CGFloat = 8, apart: Bool) -> [[Int]] {
        func width(_ row: [Int]) -> CGFloat { row.reduce(0) { $0 + widths[$1] } + gap * CGFloat(max(0, row.count - 1)) }
        func packed(_ places: [Int]) -> [[Int]] {
            places.reduce(into: []) { rows, place in
                if let last = rows.last, width(last + [place]) <= room { rows[rows.count - 1].append(place) } else { rows.append([place]) }
            }
        }
        let all = Array(widths.indices), left = all.filter { !right[$0] }, rest = all.filter { right[$0] }
        if width(all) <= room { return [all] }
        guard apart, let last = rest.last else { return packed(rest) + packed(left) }
        let foot = left + [last]
        return packed(rest.dropLast()) + (width(foot) <= room ? [foot] : packed(left) + [[last]])
    }

    /// One that is wider than the card even alone has the card's width, where its words take another line.
    private func proposal(_ view: LayoutSubview, _ room: CGFloat) -> ProposedViewSize {
        view.sizeThatFits(.unspecified).width <= room ? .unspecified : ProposedViewSize(width: room, height: nil)
    }
    private func sizes(_ subviews: Subviews, _ room: CGFloat) -> [CGSize] { subviews.map { $0.sizeThatFits(proposal($0, room)) } }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let room = proposal.width ?? .infinity, sizes = sizes(subviews, room)
        let rows = Self.rows(sizes.map(\.width), right: subviews.map { $0[AtRight.self] }, room: room, gap: gap, apart: apart)
        let height = rows.reduce(0) { $0 + ($1.map { sizes[$0].height }.max() ?? 0) } + line * CGFloat(max(0, rows.count - 1))
        let width = rows.map { row in row.reduce(0) { $0 + sizes[$1].width } + gap * CGFloat(max(0, row.count - 1)) }.max() ?? 0
        return CGSize(width: room.isFinite ? room : width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = sizes(subviews, bounds.width), right = subviews.map { $0[AtRight.self] }
        var top = bounds.minY
        for row in Self.rows(sizes.map(\.width), right: right, room: bounds.width, gap: gap, apart: apart) {
            let height = row.map { sizes[$0].height }.max() ?? 0
            func place(_ place: Int, _ x: CGFloat) { subviews[place].place(at: CGPoint(x: x, y: top + height / 2), anchor: .leading, proposal: self.proposal(subviews[place], bounds.width)) }
            var from = bounds.minX, to = bounds.maxX
            for one in row where !right[one] { place(one, from); from += sizes[one].width + gap }
            for one in row.reversed() where right[one] { to -= sizes[one].width; place(one, to); to -= gap }
            top += height + line
        }
    }
}

/// What a card that asks is about, set into it: a command, a plan.
private struct ChatCardInset: ViewModifier {
    var lined = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: ChatAskingCard<EmptyView, EmptyView, EmptyView>.inset, style: .continuous)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(lined ? AnyShapeStyle(ChatColumn.card) : AnyShapeStyle(ChatColumn.well), in: shape)
            .overlay { if lined { shape.strokeBorder(ChatColumn.line) } }
    }
}

/// An approval in the flow of the conversation: what the harness would do, and the answers it takes, in the harness's
/// own words where it has them. Every harness's card has the same row: Deny at the left; at the right the answer that is
/// remembered, its label saying what it lets through and for how long, with the other answers under its arrow, and
/// Allow Once last. In a narrow chat the one that is remembered goes over the two (`ChatCardButtons`). What to do
/// instead is written in the composer, and Deny or Return there sends it with the refusal. The first card that waits
/// takes the keys: ⌘↩ allows once, ⌥⌘↩ gives the answer that is remembered, Esc denies. A command longer than its box
/// scrolls in it, and no key allows it before its end has been in view: until then ⌘↩ goes a page on. Characters that
/// do not show are drawn as marks (`ChatMarks`). Once answered it is a word on its call's line (`ChatToolRow`), and a
/// line of its own only where the column has no such call.
struct ChatApprovalCard: View {
    let state: PickerState
    let conversation: ChatSessionController
    let id: String
    let approval: ChatApproval
    @Environment(\.chatType) private var type
    @State private var sending = false
    /// The text whose end has been in view, for each part of the card that can scroll. The text itself: another one in
    /// its place has not been.
    @State private var seen: [Part: String] = [:]
    /// Counted up by ⌘↩ while a part has more below: the part goes a page on.
    @State private var pages: [Part: Int] = [:]
    enum Part: CaseIterable { case command, detail }

    var body: some View {
        if approval.pending { card } else { answered }
    }

    private var call: ChatToolCall? {
        guard let tool = approval.tool, case .tool(let call)? = conversation.transcript.item(tool)?.content else { return nil }
        return call
    }

    private var card: some View {
        let call = self.call, harness = conversation.harness
        let change = ChatApprovalWords.change(call, of: approval)
        let command = change == nil ? ChatToolWords.command(call, harness: harness) : nil, purpose = ChatToolWords.purpose(call)
        let detail = ChatApprovalWords.detail(approval, apart: [change == nil ? purpose : nil, command], named: conversation.asker(of: id) != nil)
            .map { ChatMarks.shown(ChatToolWords.short($0, folder: conversation.folder)) }
        let answers = ChatApprovalWords.answers(approval, harness: harness, command: command)
        let written = change.map(ChatDiffLine.whole) ?? command.map { ChatToolWords.shown($0, of: call) }
            ?? ChatToolWords.short(ChatApprovalWords.summary(approval, call: call), folder: conversation.folder)
        let asked = ChatMarks.shown(written)
        // The first part whose end has not been in view, which ⌘↩ goes on in.
        let unseen: Part? = seen[.command] != asked ? .command : detail != nil && seen[.detail] != detail ? .detail : nil
        // Only the first card that waits takes the keys, and Esc is find's while its bar is up. What the composer holds
        // is the note that Deny sends.
        let keys = conversation.transcript.pendingApproval?.id == id
        let note = conversation.answering?.id == id ? conversation.note : ""
        return ChatAskingCard(symbol: "bell.fill", title: ChatApprovalWords.headline(approval), byline: conversation.asker(of: id),
                              since: conversation.meter.clock.asked[id], apart: true) {
            if let change {
                ChatCardChange(diffs: change, text: asked, folder: conversation.folder, pages: pages[.command] ?? 0, seen: { seen[.command] = $0 })
            } else {
                ChatApprovalText(text: asked, limit: 172, pages: pages[.command] ?? 0, seen: { seen[.command] = $0 }) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(asked)
                            .font(command == nil ? type.stepFont : type.codeFont).textSelection(.enabled)
                        Spacer(minLength: 8)
                        if let purpose {
                            Text(ChatMarks.shown(purpose)).font(type.metaFont).foregroundStyle(ChatInk.secondary).lineLimit(2).multilineTextAlignment(.trailing)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                }
                .modifier(ChatCardInset())
            }
            if let detail {
                ChatApprovalText(text: detail, limit: 120, pages: pages[.detail] ?? 0, seen: { seen[.detail] = $0 }) {
                    Text(detail).font(type.stepFont).foregroundStyle(ChatInk.secondary).textSelection(.enabled)
                }
            }
            ForEach(notes(call, command: command, answers: answers, marks: asked == written ? nil : ChatMarks.note(asked)), id: \.self) { note in
                Text(note).font(type.metaFont).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        } leading: {
            if let deny = answers.deny { denying(deny, answers, keys: keys, note: note) }
        } trailing: {
            allowing(answers, keys: keys, note: note, seen: unseen == nil)
        }
        .background {
            if keys, note.isEmpty, let unseen {
                Button("") { pages[unseen, default: 0] += 1 }.modifier(ChatCardShortcut(key: .command)).opacity(0).accessibilityHidden(true)
            }
        }
        .disabled(sending)
    }

    /// What the card says in a line of its own, where there is something: how the command runs, that it has characters
    /// that do not show, what the answers that are remembered let through, or why there are none.
    private func notes(_ call: ChatToolCall?, command: String?, answers: ChatApprovalWords.Answers, marks: String?) -> [String] {
        [ChatApprovalWords.elsewhere(approval, call: call, beside: conversation.asker(of: id) == nil),
         ChatToolWords.circumstances(call, harness: conversation.harness, folder: conversation.folder),
         marks,
         ChatApprovalWords.ruled(approval, answers: answers, harness: conversation.harness),
         ChatApprovalWords.withheld(approval, harness: conversation.harness, command: command) ? ChatApprovalWords.withheldWords : nil]
            .compactMap { $0 }
    }

    /// Deny, with what the composer holds as what to do instead. With a note written it is what the card is for: it
    /// takes ⌘↩, and the answers that allow take no keys.
    @ViewBuilder
    private func denying(_ deny: ChatApprovalWords.Answer, _ answers: ChatApprovalWords.Answers, keys: Bool, note: String) -> some View {
        let key = ChatApprovalWords.key(deny, of: answers, first: keys, note: note, finding: conversation.find.shown)
        let help = note.isEmpty ? deny.help : "Deny, and tell \(ChatApprovalWords.name(conversation.harness)) what you wrote below"
        // The blue button is the composer's then, which says the same: Deny with This.
        button(deny) { refuse(deny) }.help(help + key.hint).modifier(ChatCardShortcut(key: key))
    }

    /// The answers that allow: the one that is remembered, with the rest under its arrow, and Allow Once, the default.
    @ViewBuilder
    private func allowing(_ answers: ChatApprovalWords.Answers, keys: Bool, note: String, seen: Bool) -> some View {
        let remembered = answers.buttons.filter { $0.id != answers.once?.id }
        let rest = Array(remembered.dropFirst()) + answers.more
        if let first = remembered.first {
            let key = ChatApprovalWords.key(first, of: answers, first: keys, note: note, finding: conversation.find.shown, seen: seen)
            if rest.isEmpty {
                button(first) { answer(first) }.help(first.help + key.hint).modifier(ChatCardShortcut(key: key))
            } else {
                ViewThatFits(in: .horizontal) {
                    Menu {
                        menu(rest)
                    } label: {
                        Text(first.title)
                    } primaryAction: {
                        answer(first)
                    }
                    .menuStyle(.button).fixedSize()
                    HStack(spacing: 0) {
                        Button { answer(first) } label: { ChatTallButton.words(first.title) }.buttonStyle(.plain)
                        Rectangle().fill(ChatColumn.line).frame(width: 1, height: 16)
                        Menu { menu(rest) } label: { Image(systemName: "chevron.down").imageScale(.small).padding(.horizontal, 7).padding(.vertical, 5).contentShape(Rectangle()) }
                            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Other Answers")
                    }
                    .background(ChatTallButton.ground, in: ChatTallButton.shape)
                }
                .help(first.help + key.hint)
                // A menu takes no key of its own: a button that is not shown takes it for the answer.
                .background { Button("") { answer(first) }.modifier(ChatCardShortcut(key: key)).opacity(0).accessibilityHidden(true) }
            }
        } else if !rest.isEmpty {
            Menu("Other Answers") { menu(rest) }.menuStyle(.button).fixedSize()
        }
        if let once = answers.once {
            let key = ChatApprovalWords.key(once, of: answers, first: keys, note: note, finding: conversation.find.shown, seen: seen)
            let main = note.isEmpty && seen && conversation.sending == nil
            button(once, main: main) { answer(once) }.modifier(ChatCardShortcut(key: key))
                .help(once.help + (seen || !keys ? key.hint : ". There is more below: ⌘↩ goes on, and allows it at the end"))
        }
    }

    /// An answer's button, with its words whole: a harness's own can be longer than a narrow card.
    private func button(_ answer: ChatApprovalWords.Answer, main: Bool = false, _ action: @escaping () -> Void) -> some View {
        ViewThatFits(in: .horizontal) {
            if main { Button(answer.title, action: action).buttonStyle(.borderedProminent) } else { Button(answer.title, action: action) }
            Button(action: action) { ChatTallButton.words(answer.title) }.buttonStyle(ChatTallButton(main: main))
        }
    }

    /// Answers under the arrow, each with where it is kept.
    @ViewBuilder
    private func menu(_ answers: [ChatApprovalWords.Answer]) -> some View {
        ForEach(answers) { more in
            MenuButton(title: more.title, note: more.keeps) { answer(more) }.help(more.help)
        }
    }

    private var answered: some View {
        let allowed = approval.taken.map(\.kind.allows) ?? false
        let said = conversation.feedback[id].map { " · “\($0)”" } ?? ""
        return ChatStepLine(symbol: allowed ? "checkmark.circle" : "xmark.circle", opens: false) {
            // The harness's own words for the answer that was given, where it has them.
            Text((approval.taken?.label ?? ChatApprovalWords.resolved(approval, harness: conversation.harness)) + ": "
                 + ChatMarks.shown(ChatToolWords.short(ChatApprovalWords.summary(approval, call: call), folder: conversation.folder)) + said)
                .lineLimit(1).truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
    }

    private func answer(_ answer: ChatApprovalWords.Answer) {
        let id = id
        act { try await conversation.answer(id, choosing: answer.id, option: answer.option, own: !approval.choices.isEmpty) }
    }
    /// Deny, with what the composer holds when this is the card it answers.
    private func refuse(_ deny: ChatApprovalWords.Answer) {
        let id = id, approval = approval
        guard conversation.answering?.id == id else { return answer(deny) }
        act { try await conversation.refuse(id, approval) }
    }
    private func act(_ work: @escaping @MainActor () async throws -> Void) {
        sending = true
        Task {
            await conversation.asked(work)
            sending = false
        }
    }
}

/// The change a card asks about, whole: every line of every file, wrapped instead of cut, under the name of its file. A
/// long one scrolls in its box, with the card's buttons in view under it.
private struct ChatCardChange: View {
    let diffs: [DiffModel]
    /// What `seen` is told once its end has been in view.
    let text: String
    let folder: String
    var pages = 0
    let seen: (String) -> Void
    @Environment(\.chatType) private var type
    /// So many lines are there at first, and as many more each time their end is reached: a change can have thousands.
    @State private var lines = Self.page
    private static let page = 400

    /// A file's name, or one of its lines.
    private struct Row: Identifiable {
        var id: Int
        var diff: DiffModel
        var line: ChatDiffLine?
    }
    private var rows: [Row] {
        var rows: [Row] = []
        for diff in diffs {
            if diffs.count > 1 { rows.append(Row(id: rows.count, diff: diff)) }
            for line in ChatDiffLine.lines(diff, limit: .max).lines { rows.append(Row(id: rows.count, diff: diff, line: line)) }
        }
        return rows
    }

    var body: some View {
        let rows = rows
        VStack(spacing: 0) {
            // The one file's name stays over the lines as they scroll.
            if diffs.count == 1 { header(diffs[0]) }
            ChatApprovalText(text: text, limit: 320, long: rows.count > 30, more: rows.count > lines ? { lines += Self.page } : nil, pages: pages, seen: seen) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows.prefix(lines)) { row in
                        if let line = row.line {
                            ChatDiffRow(row: line, path: row.diff.path, numbered: row.diff.numbered)
                        } else {
                            header(row.diff)
                        }
                    }
                }
                .padding(.vertical, 5)
            }
        }
        .font(type.outputFont)
        .textSelection(.enabled)
        .chatInset()
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous))
    }

    private func header(_ diff: DiffModel) -> some View {
        ChatWellHeader {
            Text(ChatMarks.shown(ChatToolWords.short(diff.path, folder: folder)))
                .font(.system(size: type.meta, design: .monospaced)).lineLimit(2).truncationMode(.middle)
        } trailing: {
            ChatCounts(added: diff.added, removed: diff.removed).padding(.trailing, 8)
        }
    }
}

/// What an approval is about, whole: as tall as it is up to `limit`, and in a box that scrolls when it is taller, with a
/// button over its lower edge while there is more below. `seen` is told the text once its end has been in view, at once
/// for one that fits.
private struct ChatApprovalText<Content: View>: View {
    let text: String
    let limit: CGFloat
    /// It is taller than `limit` for sure: it is not laid out whole to find out.
    var long = false
    /// There is more than `content` has: asked for as its end is reached. Until all of it is there, its end is not the end.
    var more: (() -> Void)?
    /// Counted up to go a page on.
    var pages = 0
    let seen: (String) -> Void
    @ViewBuilder let content: () -> Content
    @State private var place = ScrollPosition(edge: .top)
    @State private var shown = Shown(offset: 0, height: 0, content: 0)

    struct Shown: Equatable {
        var offset, height, content: CGFloat
        /// Nothing is known before the first layout: then there is more.
        var ended: Bool { height > 0 && content > 0 && offset + height >= content - 2 }
    }

    var body: some View {
        ChatCapped(limit: limit) {
            if long {
                scrolled
            } else {
                ViewThatFits(in: .vertical) {
                    content().fixedSize(horizontal: false, vertical: true)
                        .onChange(of: text, initial: true) { seen(text) }
                    scrolled
                }
            }
        }
    }
    private var scrolled: some View {
        ScrollView {
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollPosition($place)
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: Shown.self) {
            Shown(offset: $0.contentOffset.y, height: $0.containerSize.height, content: $0.contentSize.height)
        } action: { _, now in
            shown = now
            guard now.ended else { return }
            if let more { more() } else { seen(text) }
        }
        .onChange(of: pages) { page() }
        .overlay(alignment: .bottomTrailing) {
            if !shown.ended || more != nil {
                Button(action: page) { Label("More", systemImage: "arrow.down") }
                    .buttonStyle(.bordered).controlSize(.small).buttonBorderShape(.capsule).background(ChatColumn.page, in: .capsule)
                    .padding(6)
                    .help("Show the next lines")
                    .accessibilityLabel("Show the next lines")
            }
        }
    }
    private func page() {
        withAnimation(ChatMotion.snappy) { place.scrollTo(y: min(shown.offset + max(shown.height - 24, 24), max(0, shown.content - shown.height))) }
    }
}
/// Offers its one view at most `limit` in height, where the column it stands in sets none.
private struct ChatCapped: Layout {
    let limit: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: limit)) ?? .zero
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: limit))
    }
}

/// What a tool call's menu does: copies its command, its output and its input, and opens, shows or attaches the file it
/// was about.
struct ChatToolMenu: View {
    let call: ChatToolCall
    let harness: String
    var folder = ""

    var body: some View {
        if let command = ChatToolWords.command(call, harness: harness) {
            Button("Copy Command") { ChatCopy.put(command) }
        }
        if !call.output.isEmpty {
            Button("Copy Output") { ChatCopy.put(call.output) }
        }
        if !call.input.isEmpty {
            Button("Copy Input") { ChatCopy.put(ChatToolTab.input(call)) }
        }
        if let file = ChatToolWords.file(call, folder: folder) {
            Divider()
            ChatFileMenu(url: file.url, line: file.line)
        } else if let path = call.locations.first?.path ?? (call.kind == .read || call.kind == .edit ? (call.arguments?["file_path"] as? String) : nil) {
            Button("Copy Path") { ChatCopy.put(path) }
        }
    }
}

/// What an open tool call shows: what the column makes of it (its output, or an edit's diff), or what the harness
/// gave: the input as the model wrote it, and the output as it came.
enum ChatToolTab: Hashable, Sendable {
    case shown, input, output

    /// The call's tabs, in their order. A call with nothing but its input shows that alone.
    static func tabs(_ call: ChatToolCall) -> [ChatToolTab] {
        let edit = call.kind == .edit && !call.diffs.isEmpty
        let input = call.inputState != .streaming && !call.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var tabs: [ChatToolTab] = []
        // What came of it first, the same for every tool: the output or the changes, then the input.
        if edit || !call.output.isEmpty { tabs.append(.shown) }
        if edit, !call.output.isEmpty { tabs.append(.output) }
        if input { tabs.append(.input) }
        return tabs
    }

    func title(_ call: ChatToolCall) -> String {
        switch self {
        case .shown: call.kind == .edit && !call.diffs.isEmpty ? "Changes" : "Output"
        case .input: "Input"
        case .output: "Output"
        }
    }

    /// The input as JSON set out over lines, or as it came where it is not JSON.
    static func input(_ call: ChatToolCall) -> String {
        guard let data = call.input.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return call.input }
        // A character that does not show is written as its escape, which says the same in JSON.
        return ChatMarks.escaped(String(decoding: pretty, as: UTF8.self))
    }
}

/// A plan the model asks to start on, as Claude Code's ExitPlanMode asks: the plan in Markdown, Keep Planning, and
/// Start in the mode chosen beside it. What to change is written in the composer, and Keep Planning or Return there sends
/// it. Once answered it is one line, which opens to the plan again.
struct ChatPlanCard: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let id: String
    let approval: ChatApproval
    let plan: String
    @State private var sending = false

    /// A plan longer than this scrolls inside the card.
    static let tallest: CGFloat = 360

    var body: some View {
        if approval.pending {
            card
        } else {
            ChatPlanLine(conversation: conversation, id: id,
                         words: ChatApprovalWords.planned(approval, feedback: conversation.feedback[id]),
                         accepted: approval.resolution.map { if case .chosen(let option) = $0 { option != .deny } else { false } } ?? false,
                         plan: approval.planless ? ChatApprovalWords.planTitle(approval, harness: conversation.harness) + "." : plan)
        }
    }

    private var card: some View {
        // What the composer holds is what to change, while this is the card it answers.
        let words = conversation.answering?.id == id ? conversation.note : ""
        // Only the first card that waits takes the keys, and Esc is find's while its bar is up.
        let keys = conversation.transcript.pendingApproval?.id == id
        // The mode Start goes on in, until the person picks another.
        let starts = ChatApprovalWords.starts(approval), start = conversation.starts[id] ?? ChatApprovalWords.start(approval)
        // Where no plan came the card says so, and Start is neither blue nor on a key.
        let planless = approval.planless
        return ChatAskingCard(symbol: "list.bullet.clipboard", title: ChatApprovalWords.planTitle(approval, harness: conversation.harness), since: conversation.meter.clock.asked[id]) {
            if planless { Text(ChatApprovalWords.noPlan).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true) } else { ChatPlanText(plan: plan) }
        } leading: {
            if approval.options.contains(.deny) {
                // With what to change written, Keep Planning takes ⌘↩, and Start takes no keys.
                let key = ChatApprovalWords.planKey(.deny, first: keys, feedback: words, finding: conversation.find.shown)
                Button(ChatApprovalWords.planRefusal(approval)) { keepPlanning() }
                    .help((words.isEmpty ? ChatApprovalWords.planHelp(.deny, harness: conversation.harness, planless: planless)
                           : "Plan on, and tell \(chat.harness.name) what you wrote below") + key.hint)
                    .modifier(ChatCardShortcut(key: key))
            }
        } trailing: {
            if starts.count > 1 {
                HStack(spacing: 4) {
                    Text("then").foregroundStyle(ChatInk.secondary)
                    Picker("Then", selection: Binding(get: { start ?? .session }, set: { conversation.starts[id] = $0 })) {
                        ForEach(starts, id: \.self) { Text(ChatApprovalWords.plan($0)).tag($0) }
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                    .help("The mode the work goes on in")
                }
            }
            if let start {
                let key = ChatApprovalWords.planKey(start, first: keys, feedback: words, finding: conversation.find.shown, planless: planless)
                // The mode that stands beside it at the press: ⌘↩ may have the action of an earlier drawing.
                let button = Button(ChatApprovalWords.planStart(approval)) { if let start = conversation.starts[id] ?? ChatApprovalWords.start(approval) { answer(start) } }
                    .help(ChatApprovalWords.planHelp(start, harness: conversation.harness, planless: planless) + key.hint)
                    .modifier(ChatCardShortcut(key: key))
                if words.isEmpty, conversation.sending == nil, !planless { button.buttonStyle(.borderedProminent) } else { button }
            }
        }
        .disabled(sending)
    }

    private func answer(_ option: ChatApproval.Option) {
        let id = id
        act { try await conversation.decide(id, option) }
    }
    private func keepPlanning() {
        let id = id, approval = approval
        guard conversation.answering?.id == id else { return answer(.deny) }
        act { try await conversation.refuse(id, approval) }
    }
    private func act(_ work: @escaping @MainActor () async throws -> Void) {
        sending = true
        Task {
            await conversation.asked(work)
            sending = false
        }
    }
}

/// A plan in a card: its Markdown in an inset, scrolling past `ChatPlanCard.tallest`.
struct ChatPlanText: View {
    let plan: String
    var streaming = false

    var body: some View {
        ScrollView {
            ChatMarkdownView(text: plan, streaming: streaming)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: ChatPlanCard.tallest)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(ChatCardInset(lined: true))
    }
}

/// A plan that was answered, or one from the records: how it went, in a line that opens to the plan.
struct ChatPlanLine: View {
    let conversation: ChatSessionController
    let id: String
    let words: String
    let accepted: Bool
    let plan: String
    @Environment(\.chatType) private var type
    @Environment(\.chatFindMark) private var mark
    @Environment(\.chatScroll) private var scroll

    var body: some View {
        // A match of find inside the plan opens it.
        let found = mark.map { mark in ChatMarkdown.segments(plan).contains { $0.searchable.map { !ChatFinding.ranges(of: mark.query, in: $0).isEmpty } ?? false } } ?? false
        let open = conversation.folds.shows(id, standard: false) || found
        VStack(alignment: .leading, spacing: 4) {
            Button {
                scroll.fold(opens: !open) { conversation.folds.flip(id) }
            } label: {
                ChatStepLine(symbol: accepted ? "checkmark.circle" : "list.bullet.clipboard", open: open) {
                    Text(words).lineLimit(1).truncationMode(.tail)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(words)
            .accessibilityHint(open ? "Hides the plan" : "Shows the plan")
            if open {
                ChatMarkdownView(text: plan)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line))
            }
        }
    }
}

/// A plan the model wrote that asks nothing, as Codex writes one in plan mode: the plan card's look, quiet, with the
/// plan as Markdown, Copy Plan, and Start, which asks the model to carry it out as Codex's own terminal does, while it is
/// the newest thing in the chat. What to change is the person's next message.
struct ChatPlannedCard: View {
    let state: PickerState
    let conversation: ChatSessionController
    let id: String
    let text: ChatText
    @Environment(\.chatType) private var type
    @State private var sending = false

    /// What Start sends: the words Codex's terminal sends when its plan is accepted.
    static let start = "Implement the plan."

    var body: some View {
        let name = Harness.named(conversation.harness).name
        // Start goes on from the newest turn, while nothing runs or waits.
        let newest = conversation.turns.last.map { conversation.newest($0.id) && $0.items.contains { $0.id == id } } ?? false
        ChatAskingCard(symbol: "list.bullet.clipboard", title: text.streaming ? "Writing a plan…" : "\(name)’s plan", asking: false) {
            ChatPlanText(plan: text.text, streaming: text.streaming)
        } leading: {
            if !text.streaming, newest {
                Text("Or say what to change.").font(type.stepFont).foregroundStyle(ChatInk.secondary).lineLimit(1)
            }
        } trailing: {
            if !text.streaming {
                Button("Copy Plan") { ChatCopy.put(text.text) }
                if newest {
                    ChatMainButton(title: "Start", conversation: conversation, enabled: !sending) { start() }
                        .help("Ask \(name) to carry out the plan")
                }
            }
        }
        .contextMenu {
            Button("Copy Plan") { ChatCopy.put(text.text) }
            Divider()
            Button("Copy Conversation as Markdown") { ChatCopy.put(ChatCopy.conversation(conversation.turns)) }
        }
    }

    private func start() {
        sending = true
        Task {
            await conversation.asked { try await conversation.send(Self.start) }
            sending = false
        }
    }
}

/// A question the harness asks, with its choices as radio buttons or checkboxes, room for the person's own answer, and
/// Skip and Answer.
struct ChatQuestionCard: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let id: String
    let question: ChatQuestion
    @Environment(\.chatType) private var type

    var body: some View {
        if question.pending { card } else {
            ChatStepLine(symbol: "questionmark.bubble", opens: false) { Text(ChatAnswers.resolved(question)).lineLimit(2) }
                .help(question.parts.map(\.text).joined(separator: "\n"))
                .accessibilityElement(children: .combine)
        }
    }

    private var answers: ChatAnswers { conversation.form(of: id, question) }

    private var card: some View {
        // The first question is the card's title; one after it heads its own choices.
        ChatAskingCard(symbol: "bell.fill", title: question.parts.first?.text ?? "\(chat.harness.name) asks", byline: conversation.asker(of: id),
                       since: conversation.meter.clock.asked[id]) {
            ForEach(Array(question.parts.enumerated()), id: \.offset) { index, part in
                VStack(alignment: .leading, spacing: 7) {
                    if index > 0 { Text(part.text).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true).padding(.top, 4) }
                    ForEach(part.choices, id: \.label) { choice in
                        Button {
                            var next = answers
                            next.choose(index, choice.label)
                            conversation.forms[id] = next
                        } label: {
                            choiceRow(part, picked: answers.picked(index, choice.label), choice.label, choice.detail)
                        }
                        .buttonStyle(.plain)
                    }
                    HStack(alignment: .center, spacing: 8) {
                        mark(part, picked: answers.writing[index])
                        TextField("Other…", text: Binding(get: { answers.other[index] }, set: { words in
                            var next = answers
                            next.other[index] = words
                            next.write(index, !words.isEmpty || next.writing[index])
                            conversation.forms[id] = next
                        }))
                        .textFieldStyle(.plain)
                    }
                }
            }
        } leading: {
            Button("Skip") { send(nil) }
                .help("Answer nothing, and let \(chat.harness.name) go on")
        } trailing: {
            ChatMainButton(title: "Answer", conversation: conversation, enabled: answers.ready) { send(answers) }
        }
    }

    private func choiceRow(_ part: ChatQuestion.Part, picked: Bool, _ label: String, _ detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            mark(part, picked: picked)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                if let detail { Text(detail).font(type.metaFont).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }

    private func mark(_ part: ChatQuestion.Part, picked: Bool) -> some View {
        Image(systemName: part.multiple ? (picked ? "checkmark.square.fill" : "square") : (picked ? "largecircle.fill.circle" : "circle"))
            .foregroundStyle(picked ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            .font(.body)
            .accessibilityHidden(true)
    }

    private func send(_ answers: ChatAnswers?) {
        let id = id, question = question
        Task {
            await conversation.asked { try await conversation.answer(id, answers, question: question) }
        }
    }
}

/// What a finished turn changed: how many files, the lines added and removed, and each file, one outside the project
/// marked so (`ChatTurnCard`). The line opens to the diffs; Undo puts the turn's files back as they were before it;
/// Review opens the chat's changes in the Review sheet, to take back what the person doesn't want. What all the turns
/// changed together, the strip over the composer says (`ChatChangesStrip`).
struct ChatChangesCard: View {
    let state: PickerState
    let conversation: ChatSessionController
    let turn: String
    /// The files the harness said it edited.
    let files: [DiffModel]
    /// A turn runs, so nothing is undone. The column says it: asked here, the card would be gone through at every word.
    let busy: Bool
    /// The newest card of the chat. Going on in a project takes the whole chat along, so it stands on this one alone.
    var last = true
    @Environment(\.chatScroll) private var scroll
    @State private var reviewing = false
    /// The changes a command made, read once the card is open.
    @State private var read: [UndoPath: DiffModel] = [:]

    /// Review is there to take changes back, which needs the folder: without it the card still opens to what was changed.
    /// With nothing taken back, what the harness said of this turn stands. The whole chat's changes are not worked out for
    /// that: they are other ones at every word that comes.
    var reviews: Bool {
        conversation.undo.reviews(turn, files) && state.available(conversation.folder) && (conversation.reverted.isEmpty || !conversation.standing.isEmpty)
    }

    var body: some View {
        let undo = conversation.undo, changes = undo.card(turn, files: files, said: conversation.said(turn), busy: busy, taken: conversation.taken)
        // An open card shows what is left of a file too.
        let read = conversation.taken.turns.isEmpty ? read : Dictionary(uniqueKeysWithValues: read.map { path, diff in
            (path, (undo.turns[turn] ?? undo.without[turn]).map { conversation.taken.left(diff, $0.id, path, conversation.reverted) } ?? diff)
        })
        let id = "changes:" + turn, open = conversation.folds.shows(id, standard: false), commits = changes.commits
        ChatTurnCard(changes: changes, folder: conversation.folder, open: open, read: read,
                     toggle: { scroll.fold(opens: !open) { conversation.folds.flip(id) } },
                     undo: { Task { await undo.undo(turn, edits: conversation.turns.first { $0.id == turn }.map(ChatUndo.edits) ?? []) } },
                     redo: { Task { await undo.redo(turn) } },
                     review: reviews ? { reviewing = true } : nil,
                     extras: LooseChats.is(conversation.folder) ? (last ? [GoOnButton.title] : [])
                         : !commits ? [] : state.chat(of: conversation).flatMap { state.git.offer(state.gitChat($0)) } == nil ? [] : ["Commit…"],
                     extra: {
                         // A chat without a project has Go On in a Project… where a project's has Commit….
                         if last { GoOnButton(state: state, conversation: conversation) }
                         if commits, let chat = state.chat(of: conversation) { GitCommitButton(desk: state.git, chat: state.gitChat(chat)) }
                     }, check: {
                         if let checker = conversation.checker, let run = checker.runs[turn] {
                             ChatCheckFoot(line: ChatCheckLine(run: run, open: conversation.checkOpen(turn), acts: checker.acts(turn), sends: checker.sends,
                                                               actions: conversation.checkActions(turn, state)))
                         }
                     })
            // Also for one that stayed when an open card's turn was undone.
            .task(id: open ? changes.rows.compactMap(\.kept) : []) {
                for path in open ? changes.rows.compactMap(\.kept) : [] where self.read[path] == nil { self.read[path] = await undo.difference(path, in: turn) }
            }
            .sheet(isPresented: $reviewing, onDismiss: { state.git.dismissed() }) {
                // The same sheet as from the window's header, on the sheet's own ground.
                ChatReviewSheet(state: state, conversation: conversation).transformEnvironment(\.chatType) { $0.reading = .plain }
            }
            .background {
                Color.clear.sheet(item: Binding(get: { undo.asking.flatMap { $0.id == turn ? $0 : nil } }, set: { if $0 == nil { undo.asking = nil } })) { ask in
                    ChatUndoSheet(ask: ask, project: URL(fileURLWithPath: conversation.folder).lastPathComponent, harness: Harness.named(conversation.harness).name,
                                  working: undo.working == turn, slow: undo.slow) { only in Task { await undo.confirm(only) } } close: { undo.asking = nil }
                        // A sheet of the window's own, not of the page.
                        .transformEnvironment(\.chatType) { $0.reading = .plain }
                }
            }
    }
}

extension ChatSessionController {
    /// Whether the check's line of a turn is open: a failure is, until the person closes it.
    func checkOpen(_ turn: String) -> Bool { checker.map { folds.shows($0.fold(turn), standard: $0.opens(turn)) } ?? false }
    func checkActions(_ turn: String, _ state: PickerState) -> ChatCheckActions {
        guard let checker else { return ChatCheckActions() }
        return ChatCheckActions(flip: { [weak self] in self?.folds.flip(checker.fold(turn)) },
                                stop: { checker.stopRun() }, runAgain: { checker.run(on: turn) }, sendBack: { checker.sendBack() },
                                edit: { [weak self] in if let self { state.showCheck(self.folder) } },
                                bring: { [weak self] name in
                                    guard let self else { return }
                                    let folder = self.folder
                                    Task { [weak self] in
                                        if let why = await ProjectNeeds.bring(name, to: folder) { self?.refuse(why) } else { checker.run(on: turn) }
                                    }
                                })
    }
}
