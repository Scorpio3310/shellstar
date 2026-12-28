import SwiftUI
import AppKit

// Notes on lines in Review (ChatLineNote.swift), as the person sees them: the field and the notes under the lines of a diff, how many
// there are, the field over a note's chip on the composer, and the notes in the person's bubble once they are sent.

// MARK: The field

/// The field a note is written in, in Review and over the note's chip. Return keeps it, Escape leaves it.
struct ChatNoteField: View {
    let conversation: ChatSessionController
    let harness: String
    @FocusState private var focused: Bool
    @Environment(\.chatType) private var type
    /// When its own handling last took Return: the field's submit that follows the same key does nothing more, as in the composer.
    @State private var returned: ContinuousClock.Instant?

    /// As tall as it is with one line in it.
    static let least: CGFloat = 32

    var body: some View {
        let open = conversation.noting, words = ChatLineNote.tidy(open?.words ?? ""), shape = RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous)
        VStack(alignment: .leading, spacing: 4) {
            field(open, words)
                .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 6)
                .background(ChatColumn.card, in: shape)
                .overlay(shape.strokeBorder(focused ? AnyShapeStyle(.tint) : AnyShapeStyle(ChatColumn.line), lineWidth: focused ? 1.5 : 1))
            // The words stay in it.
            if open?.again == false, conversation.attachmentNote == ChatLineNote.full { Text(ChatLineNote.full).font(.system(size: type.meta)).foregroundStyle(ChatInk.secondary) }
        }
        .defaultFocus($focused, true)
        // As in the conversation's search: a field that has just come in, in a panel or while the click that opened it isn't over, may not
        // take the keyboard at once. One that is changed goes on at its end.
        .task {
            for wait in [0, 50, 100, 200] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard !Task.isCancelled else { return }
                if !focused { focused = true }
                ChatComposerKeys.toEnd()
            }
        }
        // Another line's note in the same place on the sheet is another field.
        .id(open?.note.id)
    }

    private func field(_ open: ChatNoting?, _ words: String) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Note", text: Binding(get: { conversation.noting?.words ?? "" }, set: { conversation.noting?.words = $0 }), prompt: Text("Note for \(harness)…").foregroundStyle(ChatInk.secondary), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: type.words - 1))
                .lineLimit(1 ... 6)
                .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                .focused($focused)
                .onKeyPress(.return, phases: .down) { press in
                    switch ChatComposerKeys.enter(press.modifiers, composing: ChatComposerKeys.composing()) {
                    case .send:
                        returned = .now
                        close(keeping: true)
                    case .newline: ChatComposerKeys.newline(in: Binding(get: { conversation.noting?.words ?? "" }, set: { conversation.noting?.words = $0 }))
                    case .pass:
                        returned = nil
                        return .ignored
                    }
                    return .handled
                }
                .onKeyPress(.escape, phases: .down) { _ in
                    guard !ChatComposerKeys.composing() else { return .ignored }
                    close(keeping: false)
                    return .handled
                }
                .onSubmit {
                    defer { returned = nil }
                    if let returned, ContinuousClock.now - returned < .milliseconds(100) { return }
                    close(keeping: true)
                }
                .accessibilityLabel("Note on " + (open?.note.spokenBehind ?? ""))
            // Only with words in it. A note that is emptied goes with Return.
            if !words.isEmpty {
                Button(open?.again == true ? "Save" : "Add") { close(keeping: true) }
                    .buttonStyle(.borderedProminent).controlSize(.small).fixedSize()
                    .help((open?.again == true ? "Keep it like this" : "It goes with your next message") + " (Return)")
            }
        }
    }
    /// From over a chip the keyboard goes back to the composer.
    private func close(keeping: Bool) {
        let chip = conversation.noting?.chip == true
        if keeping { conversation.keepNoting() } else { conversation.noting = nil }
        if chip { ChatAttachments.focus(conversation) }
    }
}

extension ChatLineNote {
    /// "line 39 of cart.ts", where the field says what it is on.
    var spokenBehind: String {
        if case .lines(let first, let last) = place { return (first == last ? "line \(first)" : "lines \(first) to \(last)") + " of " + name }
        if !removed, let number = now.number { return (count == 1 ? "line \(number)" : "lines \(number) to \(number + lines.count { !$0.removed } - 1)") + " of " + name }
        return (removed ? (count == 1 ? "a removed line" : "\(count) removed lines") : count == 1 ? "a line" : "\(count) lines") + " of " + name
    }
}

// MARK: On the composer

/// The field over a note's chip, with where the note is and the lines it is on: also when Review doesn't list those any more.
struct ChatNotePopover: ViewModifier {
    let conversation: ChatSessionController
    let note: ChatLineNote?

    func body(content: Content) -> some View {
        content.panel(isPresented: Binding(get: { note != nil && conversation.noting?.chip == true && conversation.noting?.note.id == note?.id }, set: { shown in
            guard !shown, conversation.noting?.chip == true else { return }
            // Escape leaves the note as it was; a click elsewhere loses nothing.
            guard let event = NSApp.currentEvent, event.type == .keyDown, PopoverEscape.escape(event) else { conversation.keepNoting(); return }
            conversation.noting = nil
            ChatAttachments.focus(conversation)
        }), arrowEdge: .top) {
            if let note { ChatNotePanel(conversation: conversation, note: note) }
        }
    }
}

private struct ChatNotePanel: View {
    let conversation: ChatSessionController
    let note: ChatLineNote
    @Environment(\.chatType) private var type

    var body: some View {
        let harness = Harness.named(conversation.harness).name
        let line: Int? = if case .lines(let first, _) = note.place { first } else { nil }
        VStack(alignment: .leading, spacing: 8) {
            ChatPathLink(path: note.path, shown: ChatRevert.relative(ChatRevert.url(note.path, folder: conversation.folder).path, folder: conversation.folder) + (line.map { ":\($0)" } ?? ""), line: line)
                .font(.system(size: type.meta, design: .monospaced)).foregroundStyle(ChatInk.secondary).lineLimit(1).truncationMode(.middle)
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(note.lines.prefix(4).enumerated()), id: \.offset) { _, line in
                    HStack(spacing: 5) {
                        if line.removed { Text("−").foregroundStyle(ChatColumn.removed) }
                        Text(ChatSyntax.line(line.text.isEmpty ? " " : ChatMarks.shown(String(line.text.prefix(ChatLineNote.longest))), path: note.path)).lineLimit(1).truncationMode(.tail)
                    }
                }
                if note.count > 4 { Text("and \(note.count - 4) more").foregroundStyle(ChatInk.secondary) }
            }
            .font(type.codeFont)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(ChatColumn.inset, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
            if let why = note.unplaced(harness) {
                Text(why).font(.system(size: type.meta)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ChatNoteField(conversation: conversation, harness: harness)
        }
        .padding(12)
        .frame(width: 380)
        .background(ChatNoteKeys())
    }
}

/// Gives the panel's window the keyboard, which the composer under it has.
private struct ChatNoteKeys: NSViewRepresentable {
    func makeNSView(context: Context) -> Keys { Keys() }
    func updateNSView(_ view: Keys, context: Context) {}

    final class Keys: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            Task { [weak self] in self?.window?.makeKey() }
        }
    }
}

// MARK: In the bubble

/// What the person sent: each note under its place, then the rest of the message under a thin line.
struct ChatNotedWords<Rest: View>: View {
    let notes: [ChatLineNote]
    let folder: String
    let mark: ChatFindMark?
    /// There is more than notes.
    let rest: Bool
    @ViewBuilder let words: () -> Rest
    @Environment(\.chatType) private var type

    var body: some View {
        if notes.isEmpty { words() } else {
            ChatHugged(spacing: 9) {
                ForEach(Array(notes.enumerated()), id: \.offset) { index, note in
                    let before = mark.map { mark in notes[..<index].reduce(0) { $0 + ChatFinding.ranges(of: mark.query, in: $1.words).count } } ?? 0
                    let line: Int? = if case .lines(let first, _) = note.place { first } else { nil }
                    VStack(alignment: .leading, spacing: 1) {
                        ChatPathLink(path: note.path, shown: note.title, line: line)
                            .font(.system(size: type.meta, design: .monospaced)).foregroundStyle(ChatInk.secondary)
                            .help(([note.path] + note.lines.map { ($0.removed ? "− " : "") + $0.text } + (note.more > 0 ? ["and \(note.more) more"] : [])).joined(separator: "\n"))
                            .accessibilityLabel("Note on " + note.spoken)
                        Text(ChatFinding.marked(note.words, mark, first: before))
                            .font(type.wordsFont).lineSpacing(3)
                            .textSelection(.enabled)
                    }
                }
                if rest {
                    Rectangle().fill(ChatColumn.line).frame(height: 1).layoutValue(key: ChatHuggedRule.self, value: true).accessibilityHidden(true)
                    words()
                }
            }
        }
    }
}

private struct ChatHuggedRule: LayoutValueKey { static let defaultValue = false }

/// Views one under the other, as wide as the widest of them. A rule between them is as wide, and makes them no wider: a bubble stays as
/// wide as its words.
private struct ChatHugged: Layout {
    var spacing: CGFloat

    private func sizes(_ proposal: ProposedViewSize, _ subviews: Subviews) -> (width: CGFloat, heights: [CGFloat]) {
        let own = ProposedViewSize(width: proposal.width, height: nil), sizes = subviews.map { $0[ChatHuggedRule.self] ? CGSize(width: 0, height: 1) : $0.sizeThatFits(own) }
        return (sizes.map(\.width).max() ?? 0, sizes.map(\.height))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (width, heights) = sizes(proposal, subviews)
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let heights = sizes(ProposedViewSize(width: bounds.width, height: nil), subviews).heights
        var top = bounds.minY
        for (view, height) in zip(subviews, heights) {
            view.place(at: CGPoint(x: bounds.minX, y: top), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: height))
            top += height + spacing
        }
    }
}

// MARK: In Review

/// A part of a file whose lines can be answered, with the notes on it.
struct ChatAnswered {
    let conversation: ChatSessionController
    let hunk: DiffModel.Hunk
    let path: String
    let numbered: Bool
    var notes: [(note: ChatLineNote, rows: ClosedRange<Int>)] = []
    /// The rows that the open field is on.
    var open: ClosedRange<Int>?

    var harness: String { Harness.named(conversation.harness).name }
    @MainActor func write(_ rows: ClosedRange<Int>) {
        guard let note = ChatLineNote(rows, of: hunk, path: path, numbered: numbered) else { return }
        conversation.note(on: note)
    }
}

/// The lines of a part, each note and the field in the room under the last of its lines. They stand over the box, where the code begins,
/// and stay there while the code scrolls sideways.
struct ChatNotedLines: View {
    let content: ChatDiffText.Content
    let answered: ChatAnswered
    /// How tall each one came out. Until then it is taken for one line.
    @State private var heights: [String: CGFloat] = [:]
    @Environment(\.chatType) private var type

    private struct Spot: Identifiable {
        /// Nil for the field.
        var note: ChatLineNote?
        var row: Int
        var id: String { note?.id.uuidString ?? "field" }
    }
    /// The room over and under each, and at the box's right edge.
    private static let gap: CGFloat = 4, edge: CGFloat = 9

    /// About what the notes on a file take, before they are measured.
    @MainActor static func guess(_ conversation: ChatSessionController, _ file: DiffModel) -> CGFloat {
        let notes = conversation.notes
        guard !notes.isEmpty else { return 0 }
        return ChatLineNote.placed(notes, in: file, folder: conversation.folder).values.joined().reduce(0) { $0 + ChatNoteRow.guess($1.note.words) + 2 * gap }
    }

    var body: some View {
        let conversation = answered.conversation, open = answered.open, again = conversation.noting?.again == true ? conversation.noting?.note.id : nil
        // By their rows, in the order they were written; a note that is written again is the field.
        let spots = (answered.notes.compactMap { $0.note.id == again && open != nil ? nil : Spot(note: $0.note, row: $0.rows.upperBound) } + (open.map { [Spot(row: $0.upperBound)] } ?? []))
            .filter { content.lines.indices.contains($0.row) }.enumerated().sorted { ($0.element.row, $0.offset) < ($1.element.row, $1.offset) }.map(\.element)
        let measures = ChatDiffBox.Measures(content.size), tall = { (spot: Spot) in (heights[spot.id] ?? spot.note.map { ChatNoteRow.guess($0.words) } ?? ChatNoteField.least) + 2 * Self.gap }
        let rooms = ChatDiffRooms(spots.reduce(into: [:]) { $0[$1.row, default: 0] += tall($1) })
        let answers = ChatDiffAnswers(rooms: rooms, said: Dictionary(answered.notes.map { ($0.rows.upperBound, $0.note.words) }) { $0 + " " + $1 }, name: answered.harness, open: open,
                                      write: answered.write, leave: { conversation.leaveNoting() }, close: { keeping in
            guard conversation.noting?.chip == false else { return false }
            if keeping { conversation.keepNoting() } else { conversation.noting = nil }
            return true
        })
        ZStack(alignment: .topLeading) {
            ChatDiffText(content: content, answers: answers)
            ForEach(Array(spots.enumerated()), id: \.element.id) { index, spot in
                let over = spots[..<index].filter { $0.row == spot.row }.reduce(0) { $0 + tall($1) }
                Group {
                    if let note = spot.note {
                        ChatNoteRow(note: note, change: { conversation.write(note.id) }, remove: { conversation.detach(ChatAttachment(note).id) })
                    } else {
                        ChatNoteField(conversation: conversation, harness: answered.harness)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[spot.id] = $0 }
                .padding(.leading, ChatDiffBox.gutter(content, measures)).padding(.trailing, Self.edge)
                .offset(y: ChatDiffBox.pad + rooms.top(spot.row, measures.line) + measures.line + over + Self.gap)
            }
        }
    }
}

/// A note under its line: the words, all of them, the pencil and ×. A click on the words is the pencil.
private struct ChatNoteRow: View {
    let note: ChatLineNote
    let change: () -> Void
    let remove: () -> Void
    @Environment(\.chatType) private var type

    /// About how tall it is: a line of the sheet at its usual width has some ninety letters.
    static func guess(_ words: String) -> CGFloat {
        14 + words.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { $0 + CGFloat(1 + $1.count / 90) } * 16
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous)
        HStack(alignment: .top, spacing: 2) {
            Button(action: change) {
                Text(note.words).font(.system(size: type.words - 1)).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 3)
            .accessibilityLabel("Note on " + note.spoken + ": " + note.words)
            .accessibilityHint("Changes it")
            ChatIconButton(symbol: "pencil", label: "Change the Note", action: change)
            ChatIconButton(symbol: "xmark", label: "Remove the Note", action: remove)
        }
        .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 4)
        .background(ChatColumn.card, in: shape)
        .overlay(shape.strokeBorder(ChatColumn.line))
        .accessibilityElement(children: .contain)
    }
}

/// Beside Review's title, while notes wait.
struct ChatNotesGo: View {
    let count: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(ChatLineNote.going(count)).fixedSize()
            Text(ChatLineNote.going(count, short: true)).fixedSize().help(ChatLineNote.going(count))
        }
        .font(.callout).foregroundStyle(ChatInk.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChatLineNote.going(count))
    }
}
