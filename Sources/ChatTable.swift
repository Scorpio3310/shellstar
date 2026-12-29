import SwiftUI
import AppKit

// A Markdown table in the column: one frame round it, its header small and grey on a faint ground, a thin line between rows, and
// its words as the running text has them (see `ChatProse`). The whole table is one text view with TextKit's own cells, so that a
// selection goes across them, ⌘F marks in them, and a word that comes is laid out with its own row alone.

struct ChatTableView: View {
    let content: ChatTableText.Content
    /// The whole message as the model wrote it, and the conversation, for the menu.
    var markdown = ""
    var conversation: (@MainActor () -> String)? = nil
    var links: ChatLinks? = nil
    @Environment(\.chatScroll) private var scroll
    @State private var over = false
    /// Tab has come to the table: the copy button is the next stop, which it is only while it can be seen.
    @State private var entered = false
    @FocusState private var keyed: Bool
    @AccessibilityFocusState private var voiced: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous), shown = over || entered || keyed || voiced
        ChatTableText(content: content, markdown: markdown, conversation: conversation, links: links, scroll: scroll, entered: { entered = $0 })
            .overlay(alignment: .topTrailing) {
                ChatCopyButton(text: "", label: "Copy Table") { ChatCopy.put(ChatTable.whole(content)) }
                    .focused($keyed).accessibilityFocused($voiced)
                    // Over words that scroll under it, it has the header's ground.
                    .background { if shown { RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous).fill(ChatColumn.page).overlay(RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous).fill(ChatColumn.inset)) } }
                    // Not to be seen, but there: at 0 VoiceOver would not find it.
                    .opacity(shown ? 1 : 0.001)
                    .padding(.top, 3).padding(.trailing, ChatTable.beside(content))
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(ChatColumn.line, lineWidth: 1).allowsHitTesting(false) }
            .onHover { over = $0 }
    }

    /// A column whose cells are all figures: "1.9k", "~480", "0.2%", "$0.07".
    static func figures(_ rows: [[String]], _ column: Int) -> Bool {
        let cells = rows.compactMap { column < $0.count ? $0[column] : nil }.filter { !$0.isEmpty }
        return !cells.isEmpty && cells.allSatisfy(ChatTable.figure)
    }
}

/// A table's measures and its words as text.
enum ChatTable {
    /// The room beside a cell's words, and beside them where the column is narrow, as next to an open pane.
    static let side: CGFloat = 12, close: CGFloat = 9, narrow: CGFloat = 480
    /// The room over and under a row: of a single line, of more, and of the header.
    static let single: CGFloat = 5, several: CGFloat = 8, head: CGFloat = 6
    /// A column is never squeezed under its longest word, but no word asks for more than this.
    static let word: CGFloat = 140
    /// What the copy button takes of the last header's cell: its words keep out of there, on several lines too.
    static let button: CGFloat = 20

    static func columns(_ content: ChatTableText.Content) -> Int { max(content.header.count, content.rows.map(\.count).max() ?? 0) }
    static func figure(_ cell: String) -> Bool {
        cell.count <= 24 && cell.trimmingCharacters(in: CharacterSet(charactersIn: "~$€£%<>≈+−- ")).first?.isNumber == true
    }
    static func headFont(_ size: CGFloat) -> NSFont { .systemFont(ofSize: max(9, size - 1.5), weight: .semibold) }

    /// A cell's words without its Markdown.
    /// A cell with its breaks: "<br>" is the one a cell can have, and models write it often. In code it stays as it is written.
    static func broken(_ cell: String) -> String {
        guard cell.contains("<") else { return cell }
        return cell.replacing(/(`+)(?:(?!`).)+?\1(?!`)|\s*<[bB][rR]\s*\/?>\s*/) { $0.output.1 == nil ? "\u{2028}" : String($0.output.0) }
    }
    /// Where a column's words stand: as the line under the header says, ":-:" or "--:", else figures at the right. ":--" is what models
    /// write for any column, and says nothing.
    static func side(_ content: ChatTableText.Content, _ column: Int, figures: Bool) -> NSTextAlignment {
        let told = column < content.sides.count ? content.sides[column] : .natural
        return told != .natural ? told : figures ? .right : .natural
    }
    static func plain(_ cell: String) -> String { String(ChatMarkdown.parsed(cell).characters) }
    /// The text the view has, cell by cell: what find looks through.
    static func string(_ header: [String], _ rows: [[String]]) -> String {
        let count = max(header.count, rows.map(\.count).max() ?? 0)
        return ([header] + rows).map { row in (0 ..< count).map { ($0 < row.count ? plain(row[$0]) : "") + "\n" }.joined() }.joined()
    }

    /// How far the copy button stands from the frame's right edge: at it, or before the last header's words where those stand there.
    static func beside(_ content: ChatTableText.Content) -> CGFloat {
        guard let last = content.header.last, content.header.count == columns(content), side(content, content.header.count - 1, figures: ChatTableView.figures(content.rows, content.header.count - 1)) == .right else { return 3 }
        return close + ceil(ChatProse.inline(last, font: headFont(content.size), colour: .labelColor, look: content.look.line).size().width) + 5
    }

    // MARK: Copied

    /// Cells as they are copied: tabs between them and a line for each row, for a spreadsheet, and a table for what takes one.
    struct Copied: Equatable {
        var text: String
        var html: String?
    }
    static func whole(_ content: ChatTableText.Content) -> Copied {
        let count = columns(content), font = NSFont.systemFont(ofSize: content.size)
        let cells = ([content.header] + content.rows).map { row in (0 ..< count).map { ChatProse.inline($0 < row.count ? row[$0] : "", font: font, colour: .labelColor, look: content.look.line) as NSAttributedString } }
        return copied(cells, headed: true)
    }
    /// `headed`: the first row is the header's.
    static func copied(_ rows: [[NSAttributedString]], headed: Bool) -> Copied {
        func line(_ text: String) -> String { text.replacing(/[\t\n\r\u{2028}]+/, with: " ").trimmingCharacters(in: .whitespaces) }
        let text = rows.map { $0.map { line($0.string) }.joined(separator: "\t") }.joined(separator: "\n")
        let html = rows.enumerated().map { at, row in
            let tag = headed && at == 0 ? "th" : "td"
            return "<tr>" + row.map { "<\(tag)>\(marked($0, head: tag == "th"))</\(tag)>" }.joined() + "</tr>"
        }.joined()
        return Copied(text: text, html: "<meta charset=\"utf-8\"><table>\(html)</table>")
    }
    /// A cell's words with what they are: bold, italic, struck out, code and links. A header's are bold without being told.
    private static func marked(_ text: NSAttributedString, head: Bool) -> String {
        struct Look: Equatable { var code = false, bold = false, italic = false, struck = false, link: String? }
        var parts: [(look: Look, words: String)] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            let traits = (attributes[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? [], link = attributes[.link] as? URL
            // A link to a file of the project is of this app alone.
            let look = Look(code: attributes[.chatCode] != nil, bold: !head && traits.contains(.bold), italic: traits.contains(.italic), struck: attributes[.strikethroughStyle] != nil,
                            link: link.flatMap { ["http", "https", "mailto"].contains($0.scheme?.lowercased() ?? "") ? $0.absoluteString : nil })
            let words = (text.string as NSString).substring(with: range)
            // The room beside code is an attribute too, and parts no words.
            if let last = parts.indices.last, parts[last].look == look { parts[last].words += words } else { parts.append((look, words)) }
        }
        func safe(_ text: String) -> String {
            [("&", "&amp;"), ("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;"), ("\u{2028}", "<br>")].reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        }
        return parts.map { look, words in
            var out = safe(words.trimmingCharacters(in: CharacterSet(charactersIn: "\n\r")))
            guard !out.isEmpty else { return "" }
            for (on, tag) in [(look.code, "code"), (look.bold, "b"), (look.italic, "i"), (look.struck, "s")] where on { out = "<\(tag)>\(out)</\(tag)>" }
            return look.link.map { "<a href=\"\(safe($0))\">\(out)</a>" } ?? out
        }.joined()
    }
}

extension ChatCopy {
    @MainActor static func put(_ table: ChatTable.Copied, on board: NSPasteboard = .general) {
        board.clearContents()
        put(table, into: board)
    }
    @MainActor static func put(_ table: ChatTable.Copied, into board: NSPasteboard) {
        if let html = table.html {
            board.setString(html, forType: .html)
            board.setString(table.text, forType: .tabularText)
        }
        board.setString(table.text, forType: .string)
    }
}

/// How wide a table's columns are. Where all the words fit on single lines, each is as wide as its own. Else the short ones stay so,
/// and the long ones share what is left, none of them under its longest word.
///
/// While the table is written its columns only grow, in steps, and once they fill the room they stay: a word that comes moves its own
/// line and no other. Once it is written they are set right, unless that would move only little or under the reader's eyes.
struct ChatTableColumns: Equatable {
    struct Need: Equatable {
        /// The widest cell on a single line.
        var whole: CGFloat
        /// The longest word.
        var least: CGFloat
    }
    private(set) var widths: [CGFloat] = []
    private var needs: [Need] = [], room: CGFloat = 0, full = false, written = false
    static let step: CGFloat = 24

    static func shares(_ needs: [Need], room: CGFloat) -> [CGFloat] {
        guard needs.reduce(0, { $0 + $1.whole }) > room else { return needs.map(\.whole) }
        let leasts = needs.map { min($0.whole, $0.least) }
        // No room for the longest words side by side: the table scrolls.
        guard leasts.reduce(0, +) <= room else { return leasts }
        var widths = [CGFloat?](repeating: nil, count: needs.count), left = room
        while true {
            let open = widths.indices.filter { widths[$0] == nil }, share = left / CGFloat(max(1, open.count))
            let short = open.filter { needs[$0].whole <= share }
            guard !short.isEmpty, short.count < open.count else { break }
            for at in short { widths[at] = needs[at].whole; left -= needs[at].whole }
        }
        // A cell four times as long gets a column twice as wide.
        let open = widths.indices.filter { widths[$0] == nil }, weights = open.map { sqrt(needs[$0].whole) }, all = weights.reduce(0, +)
        var shares = weights.map { left * $0 / all }
        let short = open.indices.filter { shares[$0] < leasts[open[$0]] }, free = open.indices.filter { shares[$0] > leasts[open[$0]] }
        let lack = short.reduce(0) { $0 + leasts[open[$1]] - shares[$1] }, spare = free.reduce(0) { $0 + shares[$1] - leasts[open[$1]] }
        if lack > 0, spare > 0 {
            for at in short { shares[at] += (leasts[open[at]] - shares[at]) * min(1, spare / lack) }
            for at in free { shares[at] -= (shares[at] - leasts[open[at]]) * min(1, lack / spare) }
        }
        for (at, share) in zip(open, shares) { widths[at] = share.rounded(.down) }
        // A share for a short column that was squeezed all the same.
        return zip(widths, needs).map { min($0 ?? 0, $1.whole) }
    }

    /// Whether the widths are others now. `rows`: how many there are under the header; `held`: the reader is in the middle of the
    /// table, away from the column's end.
    mutating func fit(_ needs: [Need], room now: CGFloat, live: Bool, rows: Int, held: Bool) -> Bool {
        let before = widths, all = needs.reduce(0) { $0 + $1.whole }
        // Looked at again, as for find's marks, it stays as it is.
        if !live, written, needs == self.needs, room == now { return false }
        defer { (room, written, self.needs) = (now, !live, needs) }
        if live, widths.isEmpty { (widths, room) = (needs.map { _ in 0 }, now) }
        guard widths.count == needs.count, room == now, live || !written else {
            // Opened as it is, or in another room.
            widths = Self.shares(needs, room: now)
            full = all > now
            return widths != before
        }
        if live {
            // Before the first row is through nobody knows which of the columns are long: none takes more than an even part. With more
            // columns than have room that is nothing or less, and each has a step.
            let part = max(Self.step, (now / CGFloat(max(1, needs.count))).rounded(.down))
            let asked = rows < 2 ? needs.map { Need(whole: min($0.whole, part), least: min($0.least, part)) } : needs
            let aim = Self.shares(asked, room: now)
            let grown = zip(widths, aim).map { $1 > $0 ? ($1 / Self.step).rounded(.up) * Self.step : $0 }
            if grown.reduce(0, +) <= now {
                if !full { widths = grown }
            } else if !full || widths.indices.contains(where: { aim[$0] > widths[$0] && aim[$0] == asked[$0].whole }) {
                // The room is used up. After that it is shared once more only for a short column that needs a little more.
                widths = Self.shares(asked.enumerated().map { at, need in
                    Need(whole: need.whole <= part ? max(need.whole, min(widths[at], part)) : need.whole, least: need.least)
                }, room: now)
                full = rows >= 2
            }
        } else {
            let aim = Self.shares(needs, room: now), fits = all <= now
            // With every cell on a single line already nothing moves but the frame's edge. A line that would go from two to one takes all
            // the rows after it along: not under the eyes of somebody who reads there.
            if zip(widths, needs).allSatisfy({ $0 >= $1.whole }) || !held && (fits || zip(widths, aim).contains(where: { abs($0 - $1) >= Self.step })) { widths = aim }
            full = !fits
        }
        return widths != before
    }
}

/// The table's text view, in a scroll view of its own that lets it go sideways where the longest words don't fit side by side.
struct ChatTableText: NSViewRepresentable {
    struct Content: Equatable {
        var header: [String]
        var rows: [[String]]
        /// Where the line under the header sets a column's words.
        var sides: [NSTextAlignment] = []
        /// The size of the text, a step under the words around it.
        var size: CGFloat = ChatType.standard.words - 1
        var secondary = false
        /// The table is being written.
        var live = false
        var mark: ChatFindMark?
        /// The message's matches before the table.
        var first = 0
        /// The project's folder, for code that names its files.
        var folder: String?
        var reading = ChatReading.plain
        var own = ChatInks.standard
        /// The inks of its cells, and what is set apart in them. Words that stand back have one.
        var look: ChatLook.Cells {
            let cells = reading.look(own).cells
            return secondary ? cells.quiet : cells
        }
    }
    let content: Content
    let markdown: String
    var conversation: (@MainActor () -> String)?
    var links: ChatLinks?
    var scroll: ChatScroll?
    var entered: (@MainActor (Bool) -> Void)?

    func makeCoordinator() -> ChatProseText.Coordinator { ChatProseText.Coordinator() }
    func makeNSView(context: Context) -> ChatTableScroll {
        let view = ChatTableScroll()
        view.text.delegate = context.coordinator
        return view
    }
    func updateNSView(_ view: ChatTableScroll, context: Context) {
        let text = view.text
        text.markdown = markdown
        text.conversation = conversation
        text.links = links
        context.coordinator.links = links
        text.entered = entered
        text.away = { [weak scroll] in scroll?.pinned == false }
        text.show(content)
        if let chosen = content.mark?.current, chosen >= content.first { DispatchQueue.main.async { [weak text] in text?.reveal() } }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: ChatTableScroll, context: Context) -> CGSize? {
        view.fit(proposal.width.flatMap { $0.isFinite && $0 > 40 ? $0 : nil })
    }
}

final class ChatTableScroll: NSScrollView {
    let text = ChatTableTextView.make()
    private var shade: ChatShade?
    /// The gesture that goes on moves the table and not the column.
    private var sideways = false

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        borderType = .noBorder
        hasVerticalScroller = false
        hasHorizontalScroller = false
        automaticallyAdjustsContentInsets = false
        verticalScrollElasticity = .none
        documentView = text
        shade = ChatShade(self)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }

    /// How large the table is where it has `room`: no wider than its words need. Asked without one, it is as it was.
    func fit(_ room: CGFloat?) -> CGSize {
        let size = text.fitting(room ?? text.room ?? ChatColumn.width)
        if text.frame.size != size { text.setFrameSize(size) }
        return CGSize(width: min(size.width, text.room ?? size.width), height: size.height)
    }
    var wide: Bool { text.frame.width > contentView.bounds.width + 1 }
    /// A scroll view gives the text in it its own width, and so goes back to the text's start. Here both stay, and who has scrolled to
    /// the end stays at the end.
    override func tile() {
        let was = contentView.bounds.minX, end = was > 1 && was >= text.frame.width - contentView.bounds.width - 1
        super.tile()
        guard let size = text.measured else { return }
        if text.frame.size != size { text.setFrameSize(size) }
        let most = max(0, size.width - contentView.bounds.width), now = end ? most : min(was, most)
        guard abs(contentView.bounds.minX - now) > 0.1 else { return }
        contentView.scroll(to: NSPoint(x: now, y: 0))
        reflectScrolledClipView(contentView)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began || event.phase == .mayBegin || event.phase.isEmpty && event.momentumPhase.isEmpty {
            sideways = wide && abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        } else if event.phase == .changed, !sideways, wide, abs(event.scrollingDeltaX) > 2 * abs(event.scrollingDeltaY) { sideways = true }
        if sideways { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
    }
}

final class ChatTableTextView: ChatProseTextView {
    /// One row, with what is known of its cells, so that only a row that is not as it was is made again.
    private struct Row {
        var cells: [String]
        var words: [NSAttributedString]
        var whole: [CGFloat]
        /// How wide each cell's longest word is, measured once somebody asks.
        var least: [CGFloat]?
        let blocks: [NSTextTableBlock]
        /// The room over and under its words, and where it begins, in the text and in the view.
        var air: CGFloat = -1
        var start = 0
        var length: Int { words.reduce(0) { $0 + $1.length + 1 } }
    }
    private(set) var table: ChatTableText.Content?
    private var lines: [Row] = []
    private var grid = NSTextTable()
    private var sides: [NSTextAlignment] = []
    /// The columns whose cells are all figures: each digit is as wide as the others.
    private var figures: [Bool] = []
    private(set) var columns = ChatTableColumns()
    /// Each row's top, and the last one's end.
    private(set) var tops: [CGFloat] = []
    private(set) var room: CGFloat?
    private var side: CGFloat = 0
    /// The row from which on something is to be laid out.
    private var stale = 0
    /// Whether the reader has gone away from the column's end.
    var away: () -> Bool = { false }
    /// Told when the keyboard comes to the table by a key, not by a click, and when it leaves.
    var entered: (@MainActor (Bool) -> Void)?
    /// How many rows were made and how often the columns changed, for the checks.
    private(set) var made = 0, shifted = 0

    private static let edge = ChatProse.codeEdge

    static func make() -> ChatTableTextView {
        let storage = NSTextStorage(), layout = ChatProseLayout()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: ChatColumn.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = edge
        container.widthTracksTextView = false
        layout.addTextContainer(container)
        let view = ChatTableTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.autoresizingMask = []
        view.usesFindBar = false
        return view
    }
    // TextKit begins a table where a line's words begin; the frame begins there.
    override var textContainerOrigin: NSPoint { NSPoint(x: -Self.edge, y: 0) }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        if NSApp.currentEvent?.type == .keyDown { DispatchQueue.main.async { [weak self] in self?.entered?(true) } }
        return true
    }
    // Told a moment later, so that the button is still there as Tab goes on to it.
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        DispatchQueue.main.async { [weak self] in self?.entered?(false) }
        return true
    }

    // MARK: Its words

    func show(_ new: ChatTableText.Content) {
        guard table != new else { return }
        let old = table, count = ChatTable.columns(new)
        table = new
        measured = nil
        let figures = (0 ..< count).map { ChatTableView.figures(new.rows, $0) }, aligned = (0 ..< count).map { ChatTable.side(new, $0, figures: figures[$0]) }
        let anew = old == nil || count != sides.count || old?.size != new.size || old?.reading != new.reading || old?.own != new.own
        if anew || old?.secondary != new.secondary { show(new.look.line, size: new.size) }
        if anew {
            grid = NSTextTable()
            grid.numberOfColumns = count
            grid.layoutAlgorithm = .fixedLayoutAlgorithm
            grid.collapsesBorders = false
            grid.hidesEmptyCells = false
            (lines, styles) = ([], [:])
        }
        // A match may be anywhere, and a column that turned to the right has all its cells there.
        let all = anew || old?.mark != new.mark || old?.first != new.first && new.mark != nil || old?.secondary != new.secondary || old?.folder != new.folder || aligned != sides || figures != self.figures
        (sides, self.figures) = (aligned, figures)
        let rows = [new.header] + new.rows
        let same = all ? 0 : zip(lines, rows).prefix { $0.cells == $1 }.count
        guard same < rows.count || lines.count > rows.count else { return }
        let from = same < lines.count ? lines[same].start : lines.last.map { $0.start + $0.length } ?? 0
        let kept = lines
        lines.removeSubrange(same...)
        var start = from
        let text = NSMutableAttributedString()
        for at in same ..< rows.count {
            var row = line(rows[at], at: at, was: at < kept.count ? kept[at] : nil, count: count, new)
            row.start = start
            start += row.length
            for (column, words) in row.words.enumerated() {
                let cell = NSMutableAttributedString(attributedString: words)
                cell.append(NSAttributedString(string: "\n", attributes: [.font: font(at, new), .foregroundColor: NSColor.labelColor]))
                cell.addAttribute(.paragraphStyle, value: style(row.blocks[column], side: sides[column], head: at == 0, last: column == count - 1, size: new.size), range: NSRange(location: 0, length: cell.length))
                text.append(cell)
            }
            lines.append(row)
        }
        ChatFinding.mark(text, new.mark, first: new.first)
        stale = min(stale, same)
        shown.show(text, from: from, in: self)
        if old?.mark != new.mark { ChatFinding.clear(self, new.mark, first: new.first) }
        spoken = nil
    }

    private func font(_ row: Int, _ content: ChatTableText.Content) -> NSFont { row == 0 ? ChatTable.headFont(content.size) : .systemFont(ofSize: content.size) }
    private var styles: [ObjectIdentifier: NSParagraphStyle] = [:]
    /// One for each cell, always the same one: text that has it stays as it is laid out.
    private func style(_ block: NSTextTableBlock, side: NSTextAlignment, head: Bool, last: Bool, size: CGFloat) -> NSParagraphStyle {
        if let known = styles[ObjectIdentifier(block)], known.alignment == side { return known }
        let style = NSMutableParagraphStyle(), (height, spacing) = ChatProse.line(head ? ChatTable.headFont(size) : .systemFont(ofSize: size))
        style.textBlocks = [block]
        style.minimumLineHeight = height
        style.lineSpacing = head ? 0 : spacing
        style.alignment = side
        // In the middle the words keep out of both sides, to stand over the column's.
        if head, last {
            if side != .natural { (style.firstLineHeadIndent, style.headIndent) = (ChatTable.button, ChatTable.button) }
            if side != .right { style.tailIndent = -ChatTable.button }
        }
        styles[ObjectIdentifier(block)] = style
        return style
    }
    private func line(_ cells: [String], at row: Int, was: Row?, count: Int, _ content: ChatTableText.Content) -> Row {
        made += 1
        let blocks = was?.blocks ?? (0 ..< count).map { NSTextTableBlock(table: grid, startingRow: row, rowSpan: 1, startingColumn: $0, columnSpan: 1) }
        let look = content.look, colour = row == 0 ? look.head : look.words
        // All of the header is bold: what is so in it has no ground of its own.
        var set = look.line
        if row == 0 { (set.title, set.marker) = (nil, nil) }
        let words = (0 ..< count).map { column in
            let font = row > 0 && figures[column] ? NSFont.monospacedDigitSystemFont(ofSize: content.size, weight: .regular) : font(row, content)
            return ChatProse.inline(column < cells.count ? cells[column] : "", font: font, colour: colour, folder: content.folder, look: set) as NSAttributedString
        }
        var line = Row(cells: cells, words: words, whole: words.map(Self.width), blocks: blocks)
        if row == 0, let last = line.whole.indices.last { line.whole[last] += ChatTable.button * (sides[last] == .center ? 2 : 1) }
        line.air = was?.air ?? -1
        return line
    }
    /// How wide words are on a single line, as TextKit sets them: with code in them that isn't what `size()` says.
    private static func width(_ words: NSAttributedString) -> CGFloat {
        guard words.length > 0 else { return 0 }
        ruler.storage.setAttributedString(words)
        ruler.layout.ensureLayout(for: ruler.container)
        return ceil(ruler.layout.usedRect(for: ruler.container).width) + 1
    }
    private static let ruler = {
        let storage = NSTextStorage(), layout = NSLayoutManager(), container = NSTextContainer(size: NSSize(width: 100_000, height: 100_000))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        return (storage: storage, layout: layout, container: container)
    }()
    /// How wide the longest word of each cell is. Only the longest by its letters is measured.
    private func least(_ row: Row) -> [CGFloat] {
        zip(row.words, row.whole).map { words, whole in
            let text = words.string as NSString
            var longest = NSRange(location: 0, length: 0), from = 0
            while from < text.length {
                let gap = text.rangeOfCharacter(from: .whitespacesAndNewlines, range: NSRange(location: from, length: text.length - from)), end = gap.location == NSNotFound ? text.length : gap.location
                if end - from > longest.length { longest = NSRange(location: from, length: end - from) }
                from = end + 1
            }
            return min(ChatTable.word, whole, longest.length == 0 ? 0 : Self.width(words.attributedSubstring(from: longest)) + 2 * Self.edge)
        }
    }

    // MARK: Its room

    /// Sets the columns for `room` and lays out what is not as it was. How large the whole table is then.
    func fitting(_ room: CGFloat) -> CGSize {
        if let measured, self.room == room { return measured }
        guard let table, let layout = layoutManager, let container = textContainer, let storage = textStorage, !lines.isEmpty else { return .zero }
        let beside = room < ChatTable.narrow ? ChatTable.close : ChatTable.side, count = sides.count, inner = room - 2 * beside * CGFloat(count)
        var needs = (0 ..< count).map { column in ChatTableColumns.Need(whole: lines.reduce(0) { max($0, $1.whole[column]) }, least: 0) }
        if needs.reduce(0, { $0 + $1.whole }) > inner {
            for at in lines.indices where lines[at].least == nil {
                var words = least(lines[at])
                // A header over figures stays on one line: the button is before its words.
                if at == 0, let last = words.indices.last { words[last] = sides[last] == .right ? lines[at].whole[last] : words[last] + ChatTable.button * (sides[last] == .center ? 2 : 1) }
                lines[at].least = words
            }
            for column in needs.indices { needs[column].least = lines.reduce(0) { max($0, $1.least?[column] ?? 0) } }
        }
        // The reader has scrolled up from the end and sees some of it: there no line may move.
        let held = window != nil && !visibleRect.isEmpty && away()
        let other = columns.fit(needs, room: inner, live: table.live, rows: table.rows.count, held: held) || beside != side
        if other { shifted += 1; stale = 0 }
        side = beside
        self.room = room
        for at in lines.indices {
            let single = zip(lines[at].whole, columns.widths).allSatisfy { $0 <= $1 } && !lines[at].cells.contains { $0.contains("\u{2028}") }, air = at == 0 ? ChatTable.head : single ? ChatTable.single : ChatTable.several
            guard at >= stale || lines[at].air != air else { continue }
            stale = min(stale, at)
            lines[at].air = air
            // A line's own room is under its words: half of it is taken from there, so that they stand in the middle.
            let lead = at == 0 ? 0 : (ChatProse.line(.systemFont(ofSize: table.size)).spacing / 2).rounded(.down)
            for (column, block) in lines[at].blocks.enumerated() {
                block.verticalAlignment = .topAlignment
                block.setContentWidth(columns.widths[column], type: .absoluteValueType)
                for edge in [NSRectEdge.minX, .maxX] { block.setWidth(side, type: .absoluteValueType, for: .padding, edge: edge) }
                block.setWidth(air + lead, type: .absoluteValueType, for: .padding, edge: .minY)
                block.setWidth(air - lead, type: .absoluteValueType, for: .padding, edge: .maxY)
            }
        }
        let width = columns.widths.reduce(0, +) + 2 * side * CGFloat(count)
        // TextKit squeezes a table that has not the room of a line's ends besides its own width.
        container.size = NSSize(width: width + 2 * Self.edge + 1, height: .greatestFiniteMagnitude)
        if stale < lines.count {
            let from = lines[stale].start
            layout.invalidateLayout(forCharacterRange: NSRange(location: from, length: storage.length - from), actualCharacterRange: nil)
            layout.ensureLayout(for: container)
            tops = Array(tops.prefix(stale))
            for at in stale ..< lines.count {
                let words = NSRange(location: lines[at].start, length: lines[at].words[0].length + 1)
                let bounds = layout.boundsRect(for: lines[at].blocks[0], glyphRange: layout.glyphRange(forCharacterRange: words, actualCharacterRange: nil))
                tops.append(bounds.minY)
                if at == lines.count - 1 { tops.append(bounds.maxY) }
            }
            needsDisplay = true
        }
        stale = lines.count
        let size = CGSize(width: ceil(width), height: ceil(tops.last ?? 0))
        measured = size
        return size
    }

    // MARK: Its lines

    override func draw(_ dirty: NSRect) {
        if tops.count > 1 {
            let whole = NSRect(x: 0, y: 0, width: bounds.width, height: tops[1])
            let reading = table?.reading ?? .plain, line = ChatColumn.line.on(reading)
            ChatColumn.inset.on(reading).setFill()
            whole.intersection(dirty).fill(using: .sourceOver)
            for (at, top) in tops.dropFirst().dropLast().enumerated() where top >= dirty.minY - 1 && top <= dirty.maxY + 1 {
                if at == 0, let under = table?.look.under { under.setFill() } else { line.withAlphaComponent(line.alphaComponent * (at == 0 ? 1 : 0.7)).setFill() }
                NSRect(x: 0, y: top - (at == 0 ? 1 : 0), width: bounds.width, height: 1).fill(using: .sourceOver)
            }
        }
        super.draw(dirty)
    }

    // MARK: Copied

    /// The characters of each cell.
    private func cell(_ row: Int, _ column: Int) -> NSRange {
        NSRange(location: lines[row].start + lines[row].words.prefix(column).reduce(0) { $0 + $1.length + 1 }, length: lines[row].words[column].length)
    }
    /// What is selected: words of one cell, or cells of one or several rows, those before the first and after the last empty.
    func copied(_ selection: NSRange) -> ChatTable.Copied? {
        guard selection.length > 0, let storage = textStorage else { return nil }
        var parts: [(row: Int, column: Int, words: NSAttributedString)] = []
        for row in lines.indices where lines[row].start < NSMaxRange(selection) && lines[row].start + lines[row].length > selection.location {
            for column in sides.indices {
                let range = cell(row, column)
                guard let part = NSRange(location: range.location, length: range.length + 1).intersection(selection), part.length > 0 else { continue }
                parts.append((row, column, storage.attributedSubstring(from: NSIntersectionRange(part, range))))
            }
        }
        guard let first = parts.first, let last = parts.last else { return nil }
        // A drag that ends at the next cell's edge has none of its words.
        if parts.filter({ $0.words.length > 0 }).count == 1, let only = parts.first(where: { $0.words.length > 0 }), parts.count <= 2 { return ChatTable.Copied(text: only.words.string.replacing("\u{2028}", with: "\n")) }
        let columns = first.row == last.row ? first.column ... last.column : 0 ... sides.count - 1
        let rows = (first.row ... last.row).map { row in columns.map { column in parts.first { $0.row == row && $0.column == column }?.words ?? NSAttributedString() } }
        return ChatTable.copied(rows, headed: first.row == 0)
    }
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        copied(selectedRange()).map { $0.html == nil ? [.string] : [.html, .tabularText, .string] } ?? []
    }
    override func writeSelection(to board: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let copied = copied(selectedRange()) else { return false }
        board.declareTypes(types, owner: nil)
        ChatCopy.put(copied, into: board)
        return true
    }
    override func writeSelection(to board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard let copied = copied(selectedRange()) else { return false }
        switch type {
        case .html: return copied.html.map { board.setString($0, forType: .html) } ?? false
        case .string, .tabularText: return board.setString(copied.text, forType: type)
        default: return false
        }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        let item = NSMenuItem(title: "Copy Table", action: #selector(copyTable(_:)), keyEquivalent: "")
        item.target = self
        menu?.insertItem(item, at: menu?.items.firstIndex { $0.action == #selector(copyMarkdown(_:)) } ?? 0)
        return menu
    }
    @objc func copyTable(_ sender: Any?) { if let table { ChatCopy.put(ChatTable.whole(table)) } }

    // MARK: Found

    /// The chosen match comes into view, where the table goes sideways.
    func reveal() {
        guard let mark = table?.mark, let chosen = mark.current, let storage = textStorage, let layout = layoutManager, let container = textContainer, let clip = enclosingScrollView as? ChatTableScroll, clip.wide else { return }
        let found = ChatFinding.ranges(of: mark.query, in: storage.string), at = chosen - (table?.first ?? 0)
        guard found.indices.contains(at) else { return }
        let place = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: NSRange(found[at], in: storage.string), actualCharacterRange: nil), in: container)
        scrollToVisible(place.insetBy(dx: -20, dy: 0))
    }

    // MARK: For VoiceOver

    /// Each cell by itself, with its header's words before its own.
    private var spoken: [ChatTableCell]?
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? {
        guard let table else { return nil }
        return "Table, \(table.rows.count) \(table.rows.count == 1 ? "row" : "rows"), \(sides.count) \(sides.count == 1 ? "column" : "columns")"
    }
    override func accessibilityValue() -> String? { nil }
    override func accessibilityChildren() -> [Any]? {
        if let spoken { return spoken }
        let cells = lines.indices.flatMap { row in
            sides.indices.compactMap { column -> ChatTableCell? in
                let words = lines[row].words[column].string, head = lines[0].words[column].string
                guard !words.isEmpty else { return nil }
                return ChatTableCell(self, row, column, row == 0 || !head.contains(where: \.isLetter) ? words : head + ": " + words)
            }
        }
        spoken = cells
        return cells
    }
    /// Where a cell is in the view.
    fileprivate func place(_ row: Int, _ column: Int) -> NSRect {
        guard row + 1 < tops.count, column < columns.widths.count else { return .zero }
        let left = columns.widths.prefix(column).reduce(0) { $0 + $1 + 2 * side }
        return NSRect(x: left, y: tops[row], width: columns.widths[column] + 2 * side, height: tops[row + 1] - tops[row])
    }
}

/// A table's cell for VoiceOver.
final class ChatTableCell: NSAccessibilityElement {
    private weak var view: ChatTableTextView?
    private let row: Int, column: Int

    @MainActor init(_ view: ChatTableTextView, _ row: Int, _ column: Int, _ words: String) {
        (self.view, self.row, self.column) = (view, row, column)
        super.init()
        setAccessibilityRole(.staticText)
        setAccessibilityParent(view)
        setAccessibilityValue(words)
    }
    override func accessibilityFrame() -> NSRect {
        let (view, row, column) = (view, row, column)
        return MainActor.assumeIsolated {
            guard let view, let window = view.window else { return .zero }
            return window.convertToScreen(view.convert(view.place(row, column), to: nil))
        }
    }
}
