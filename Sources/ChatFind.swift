import SwiftUI
import AppKit

// ⌘F in the Chat view: a find bar over the conversation, every match marked, the chosen one brighter, and ⌘G and ⇧⌘G
// (or Return and ⇧Return in the field) to go from match to match. It looks through what is read: the person's
// messages, the model's words with their code, plans, and what the steps' rows say. A line of several steps opens for the
// match in it.

/// The find bar's state, kept with the chat while it is in the Chat view.
struct ChatFind: Equatable, Sendable {
    var shown = false
    var query = ""
    /// The chosen match, counted over the whole conversation.
    var current = 0
    /// Goes up each time ⌘F asks for the field, so that the bar takes the keyboard again when it is open already.
    var asked = 0
    /// Goes up with Edit › Find Next, and down with Find Previous. The bar, which knows the matches, follows it.
    var steps = 0

    /// Opens the bar, with what it looked for last chosen.
    mutating func open() {
        shown = true
        asked += 1
    }
    mutating func close() {
        shown = false
    }
    /// What the column marks: nothing while the bar is closed.
    var looking: String? {
        let words = query.trimmingCharacters(in: .whitespaces)
        return shown && !words.isEmpty ? words : nil
    }
}

/// One match: in which block, and which of that block's matches it is.
struct ChatFindMatch: Equatable, Sendable {
    var block: String
    var index: Int
}

/// What the column marks in one block: the words looked for, and which of the block's matches is the chosen one.
struct ChatFindMark: Equatable, Sendable {
    var query: String
    var current: Int?
}

extension EnvironmentValues {
    /// The find bar's marks for the block that is drawn, or nil while nothing is looked for.
    @Entry var chatFindMark: ChatFindMark? = nil
}

enum ChatFinding {
    /// Where `query` is in `text`, whatever the case and the accents, in order and not overlapping.
    static func ranges(of query: String, in text: String) -> [Range<String.Index>] {
        guard !query.isEmpty else { return [] }
        var found: [Range<String.Index>] = [], from = text.startIndex
        while from < text.endIndex, let range = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: from ..< text.endIndex) {
            found.append(range)
            from = range.upperBound > range.lowerBound ? range.upperBound : text.index(after: range.lowerBound)
        }
        return found
    }

    /// The texts of a block that find looks through, in the order the block shows them, as it shows them.
    /// `folder`: the chat's, which the steps' rows leave out.
    static func texts(_ block: ChatBlock, folder: String = "") -> [String] {
        switch block {
        case .user(_, let message): ChatUndo.parted(message.text).searchable
        case .text(_, let text), .planned(_, let text): ChatMarkdown.segments(text.text).compactMap(\.searchable)
        case .approval(_, let approval): approval.plan.map { ChatMarkdown.segments($0).compactMap(\.searchable) } ?? []
        case .proposal(_, let plan, _): ChatMarkdown.segments(plan).compactMap(\.searchable)
        case .tools(let items): ChatRuns.texts(items, folder: folder)
        default: []
        }
    }

    /// Every match in the column, in its order. `kept` has how many each block had when it was last asked: the column asks
    /// at every word that comes, and only a block that is not as it was is gone through again.
    static func matches(_ blocks: [ChatBlock], _ query: String, folder: String = "", kept: Kept? = nil) -> [ChatFindMatch] {
        guard !query.isEmpty else { return [] }
        if let kept, kept.query != query { (kept.query, kept.counts) = (query, [:]) }
        var all: [ChatFindMatch] = []
        for block in blocks {
            let count: Int
            if let known = kept?.counts[block.id], known.block == block { count = known.count } else {
                count = texts(block, folder: folder).reduce(0) { $0 + ranges(of: query, in: $1).count }
                kept?.counts[block.id] = (block, count)
                kept?.made += 1
            }
            all += (0 ..< count).map { ChatFindMatch(block: block.id, index: $0) }
        }
        return all
    }
    /// How many matches each block has of what is looked for.
    final class Kept {
        fileprivate var query = "", counts: [String: (block: ChatBlock, count: Int)] = [:]
        /// How many times a block was gone through, for the checks.
        fileprivate(set) var made = 0
    }

    /// About where in a block one of its matches is, from its top to its end, for a reply that is taller than the window: by the lines of
    /// its texts, a long one counted as the lines it takes. A line of code is not as tall as one of a list, which has room under it.
    static func part(of index: Int, _ query: String, in pieces: [Piece]) -> CGFloat {
        func tall(_ text: Substring, _ piece: Piece) -> CGFloat {
            text.split(separator: "\n", omittingEmptySubsequences: false).reduce(piece.above) { $0 + piece.line * (piece.wraps ? 1 + CGFloat($1.utf8.count / 90) : 1) + piece.room }
        }
        let all = pieces.reduce(0) { $0 + tall($1.text[...], $1) }
        var left = index, over: CGFloat = 0
        for piece in pieces {
            let found = ranges(of: query, in: piece.text)
            if found.indices.contains(left) { return min(1, (over + tall(piece.text[..<found[left].lowerBound], piece) - (piece.line + piece.room) / 2) / all) }
            left -= found.count
            over += tall(piece.text[...], piece)
        }
        return 0.5
    }
    /// One of a block's texts with about how tall it is drawn, in points at the standard size: all that counts is how they stand to each other.
    struct Piece {
        var text: String
        var line: CGFloat = 22, room: CGFloat = 0, above: CGFloat = 0
        /// A long line takes several. Code goes on beside what shows.
        var wraps = true
    }
    /// A block's texts (`texts`), each as tall as its kind is.
    static func pieces(_ block: ChatBlock, folder: String = "") -> [Piece] {
        let words: String
        switch block {
        case .text(_, let text), .planned(_, let text): words = text.text
        case .approval(_, let approval) where approval.plan != nil: words = approval.plan ?? ""
        case .proposal(_, let plan, _): words = plan
        default: return texts(block, folder: folder).map { Piece(text: $0) }
        }
        return ChatMarkdown.segments(words).compactMap { segment in
            guard let text = segment.searchable else { return nil }
            guard case .alone(let block) = segment else { return Piece(text: text, room: 6) }
            if case .code = block.kind { return Piece(text: text, line: 17, above: 46, wraps: false) }
            return Piece(text: text, room: 9, above: 12)
        }
    }

    /// What one block marks, with the chosen match of the whole column.
    static func mark(_ block: String, query: String?, chosen: ChatFindMatch?) -> ChatFindMark? {
        guard let query else { return nil }
        return ChatFindMark(query: query, current: chosen?.block == block ? chosen?.index : nil)
    }

    /// `text` with its matches on a ground of their own, the chosen one brighter. `first` is the number of the block's
    /// matches before this text.
    /// `base`: the text already styled, as code is coloured, to mark on.
    static func marked(_ text: String, _ mark: ChatFindMark?, first: Int = 0, on base: AttributedString? = nil) -> AttributedString {
        var styled = base ?? AttributedString(text)
        guard let mark else { return styled }
        for (number, range) in ranges(of: mark.query, in: text).enumerated() {
            guard let lower = AttributedString.Index(range.lowerBound, within: styled),
                  let upper = AttributedString.Index(range.upperBound, within: styled) else { continue }
            let chosen = mark.current == first + number
            styled[lower ..< upper].backgroundColor = Color(nsColor: chosen ? ChatFinding.chosenGround : ChatFinding.ground)
            if chosen { styled[lower ..< upper].foregroundColor = .black }
        }
        return styled
    }

    /// The same in a text view's text.
    static func mark(_ text: NSMutableAttributedString, _ mark: ChatFindMark?, first: Int) {
        guard let mark else { return }
        let plain = text.string
        for (number, range) in ranges(of: mark.query, in: plain).enumerated() {
            let found = NSRange(range, in: plain), chosen = mark.current == first + number
            text.addAttribute(.backgroundColor, value: chosen ? chosenGround : ground, range: found)
            if chosen { text.addAttribute(.foregroundColor, value: NSColor.black, range: found) }
        }
    }

    /// A selection is drawn in the place of the grounds under it: it goes, as with Find in any text of macOS's, where the chosen match is
    /// one of the view's and touches it.
    @MainActor static func clear(_ view: NSTextView, _ mark: ChatFindMark?, first: Int) {
        guard let mark, let current = mark.current, view.selectedRange().length > 0 else { return }
        let found = ranges(of: mark.query, in: view.string), at = current - first
        guard found.indices.contains(at), let both = NSRange(found[at], in: view.string).intersection(view.selectedRange()), both.length > 0 else { return }
        view.setSelectedRange(NSRange(found[at].lowerBound ..< found[at].lowerBound, in: view.string))
    }

    /// The ground of a match, and of the chosen one: the system's find colour.
    static var ground: NSColor { NSColor.findHighlightColor.withAlphaComponent(0.38) }
    static var chosenGround: NSColor { NSColor.findHighlightColor }
}

/// The bar over the column: the field, how many matches there are and which is chosen, the arrows, and Done.
struct ChatFindBar: View {
    @Bindable var conversation: ChatSessionController
    /// Every match, in the column's order.
    let matches: [ChatFindMatch]
    @FocusState private var focused: Bool

    var body: some View {
        let count = matches.count, current = count == 0 ? 0 : min(conversation.find.current, count - 1)
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Find in Conversation", text: $conversation.find.query)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { step(1) }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    step(-1)
                    return .handled
                }
                .onKeyPress(.escape) {
                    close()
                    return .handled
                }
                .onChange(of: conversation.find.query) { conversation.find.current = 0 }
                .onChange(of: conversation.find.steps) { before, now in step(now - before) }
            if conversation.find.looking != nil {
                Text(count == 0 ? "No matches" : "\(current + 1) of \(count)")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary).fixedSize()
            }
            ControlGroup {
                Button("Previous Match", systemImage: "chevron.up") { step(-1) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Button("Next Match", systemImage: "chevron.down") { step(1) }
                    .keyboardShortcut("g", modifiers: .command)
            }
            .labelStyle(.iconOnly)
            .controlSize(.small)
            .fixedSize()
            .disabled(count == 0)
            // Escape closes the bar wherever the keys are, as Safari's does; in the field it is the field's own.
            Button("Done") { close() }
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 6)
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
        // ⌘F puts the keys in the field, also when they were in the composer. A field that slides in may not be in the
        // window yet when it appears, and focus asked then is lost: it is asked again as it comes in.
        .task(id: conversation.find.asked) {
            for wait in [0, 50, 100, 200] {
                try? await Task.sleep(for: .milliseconds(wait))
                focused = true
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Find in Conversation")
    }

    private func step(_ by: Int) {
        guard !matches.isEmpty else { return }
        conversation.find.current = (min(conversation.find.current, matches.count - 1) + by + matches.count) % matches.count
    }

    private func close() {
        conversation.find.close()
        // Its field goes, and what is typed next is a message.
        ChatAttachments.focus(conversation)
    }
}
