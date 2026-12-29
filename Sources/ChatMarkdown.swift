import SwiftUI
import AppKit

// The model's Markdown, read into blocks. A block knows what it stands in, the items of lists and the quotes, so that what
// goes on under an item is drawn in it. How the blocks look is ChatProse.swift's and ChatReading.swift's.

/// Markdown as the model writes it: paragraphs, headings, lists, quotes and code blocks, with bold, italics, links and
/// inline code in a paragraph. What is not Markdown shows as it was written.
enum ChatMarkdown {
    /// One block of a text, in the order they are read. An item is a block of its own, and what else belongs to it (more
    /// paragraphs, a list, code) are the blocks after it that stand in it.
    struct Block: Equatable, Sendable {
        var kind: Kind
        /// What it stands in, from the outside in. Nothing, for most.
        var place: [Level] = []

        var heads: Bool { if case .heading = kind { true } else { false } }
    }
    enum Kind: Equatable, Sendable {
        /// The lines of a paragraph stay lines, here and in an item.
        case paragraph(String)
        case heading(Int, String)
        case item(Item)
        /// Its lines without the indent of its fence, and the first word after that.
        case code(String, language: String = "")
        case rule
        /// A table: its header's cells, and each row's.
        case table([String], [[String]], [NSTextAlignment] = [])
    }
    /// An item: its mark, and its words on the mark's line with those that go on right under it.
    struct Item: Equatable, Sendable {
        var mark: Mark
        var words: String
        var list = List()
        /// The first of its list.
        var first = true
    }
    enum Mark: Equatable, Sendable {
        case bullet
        /// As it was written, without the dot.
        case number(String)
        /// A box, ticked or not.
        case task(Bool)
    }
    /// What an item's look depends on of the others in its list.
    struct List: Equatable, Sendable {
        /// How many figures the longest of its numbers has. None in a list of bullets.
        var figures = 0
        /// One of its items has more than its line: words under it, a list, code. The items then stand further apart.
        var roomy = false
    }
    enum Level: Equatable, Sendable {
        case item(List)
        case quote
    }

    static func blocks(_ text: String) -> [Block] {
        var reader = Reader()
        let text = text.utf8.contains(0x0D) ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
        for line in text.components(separatedBy: "\n") { reader.take(line) }
        return reader.done()
    }

    /// Reads a text line by line, as CommonMark has it as far as models write it.
    private struct Reader {
        /// How many quotes this one is in.
        private let depth: Int
        private var blocks: [Block] = []
        /// By block: the item it stands in, and an item's own list. What there is to know of a list is known at its end.
        private var stands: [(within: Int?, own: Int?)] = []
        private var lists: [List] = []
        /// Every item: its list, and the item it is in.
        private var items: [(list: Int, outer: Int?)] = []

        /// An item that more can belong to: which it is, its list, and the columns where its mark and its words stand.
        private struct Open { var item: Int, list: Int, mark: Int, words: Int }
        private var open: [Open] = []
        /// The lines of the paragraph that is being read, or of the item whose mark this is.
        private var words: [String] = []
        private var mark: Mark?
        /// That item is the first of its list.
        private var first = false
        /// The lines of the code block, the table or the quote that is being read.
        private var code: [String]?
        private var fence = "", language = "", indent = 0
        private var table: [String] = []
        private var quote: [String] = []

        init(depth: Int = 0) { self.depth = depth }

        /// Items deeper than this in others stand beside each other: the column has no room for more.
        private static let deepest = 6

        // MARK: A line

        mutating func take(_ raw: String) {
            let (column, line) = Self.trimmed(raw)
            // Each line is added where the others are: a copy of them all for each took a long block's time by its length's square.
            if code != nil {
                if line.hasPrefix(fence) && line.drop(while: { $0 == fence.first }).isEmpty { closeCode() } else { code?.append(indent == 0 ? raw : Self.without(indent, raw)) }
                return
            }
            guard let letter = line.utf8.first else { return close() }
            switch letter {
            case UInt8(ascii: "|"):
                // Lines that start with a bar are a table when the second is the line under its header; else they are words.
                if table.isEmpty { close(); leave(column) }
                table.append(line)
                return
            case UInt8(ascii: ">") where depth < 3:
                if quote.isEmpty { close(); leave(column) }
                let rest = line.dropFirst()
                quote.append(String(rest.first == " " ? rest.dropFirst() : rest))
                return
            default:
                closeTable()
                closeQuote()
            }
            if Self.fences(line[...]) { return begin(code: line, at: column) }
            if line.utf8.count == 3, line == "---" || line == "***" || line == "___" { flush(); leave(column); return add(.rule) }
            if letter == UInt8(ascii: "#"), let hashes = line.firstIndex(where: { $0 != "#" }), line[hashes] == " " {
                let level = line.distance(from: line.startIndex, to: hashes)
                if level <= 6 { flush(); leave(column); return add(.heading(level, line[hashes...].trimmingCharacters(in: .whitespaces))) }
            }
            if let (mark, wide, rest) = item(letter, line) { return begin(mark, rest, at: column, words: column + wide) }
            // Right under words it goes on with them, wherever it stands; after an empty line it is in the items it is indented to.
            if words.isEmpty {
                leave(column)
            } else if mark != nil, !words[0].isEmpty, let last = open.last, !line.utf8.allSatisfy({ (0x30 ... 0x39).contains($0) }) {
                // Figures alone are most often the next item's number, whose dot is still on its way: the list would jump at each.
                lists[last.list].roomy = true
            }
            words.append(line)
        }

        mutating func done() -> [Block] {
            if code != nil { closeCode() }
            close()
            // Most texts have no list, and their blocks are right as they are.
            guard !lists.isEmpty else { return blocks }
            var places = [[Level]?](repeating: nil, count: items.count)
            func place(_ item: Int) -> [Level] {
                if let known = places[item] { return known }
                let own = (items[item].outer.map(place) ?? []) + [.item(lists[items[item].list])]
                places[item] = own
                return own
            }
            for index in blocks.indices {
                let (within, own) = stands[index]
                if let within { blocks[index].place = blocks[index].place.isEmpty ? place(within) : place(within) + blocks[index].place }
                if let own, case .item(var item) = blocks[index].kind {
                    item.list = lists[own]
                    blocks[index].kind = .item(item)
                }
            }
            return blocks
        }

        // MARK: Items

        /// The mark at a line's start, how many columns after it the words begin, and those; nil where there is none.
        private func item(_ letter: UInt8, _ line: String) -> (Mark, Int, Substring)? {
            var mark = Mark.bullet, after = line.startIndex
            switch letter {
            case UInt8(ascii: "-"), UInt8(ascii: "*"), UInt8(ascii: "+"):
                after = line.utf8.index(after: after)
            case UInt8(ascii: "0") ... UInt8(ascii: "9"), 0x80...:
                guard let dot = line.firstIndex(where: { !$0.isNumber }), dot > line.startIndex, line[dot] == "." || line[dot] == ")" else { return nil }
                let number = line[..<dot]
                // "It opened in" and on the next line "2024. A year later" is a year and no list.
                guard number.count <= 9, number.count < 4 || words.isEmpty || isOpen(numbered: true) else { return nil }
                mark = .number(String(number))
                after = line.index(after: dot)
            default:
                return nil
            }
            let rest = line.utf8[after...], wide = line.utf8.distance(from: line.startIndex, to: after), blanks = rest.prefix { $0 == 0x20 || $0 == 0x09 }.count
            // The mark alone is an item whose words haven't come yet, where there is a list for it to be in.
            if rest.isEmpty { return (mark == .bullet ? !open.isEmpty : isOpen(numbered: true)) ? (mark, wide + 1, "") : nil }
            guard blanks > 0 else { return nil }
            let words = Substring(rest.dropFirst(blanks)), column = wide + (blanks > 4 ? 1 : blanks)
            if mark == .bullet, words.utf8.first == UInt8(ascii: "["), let box = ["[ ]", "[x]", "[X]"].first(where: words.hasPrefix), words.count == 3 || words.dropFirst(3).first == " " {
                return (.task(box != "[ ]"), column, words.dropFirst(4))
            }
            return (mark, column, words)
        }
        private func isOpen(numbered: Bool) -> Bool { open.contains { (lists[$0.list].figures > 0) == numbered } }

        private mutating func begin(_ mark: Mark, _ rest: Substring, at column: Int, words: Int) {
            flush()
            let numbered = if case .number = mark { true } else { false }
            // From two columns after another's mark on it is under that one. A number has to come to the other's words, as models write
            // "  2." under "1." too.
            var beside: Open?
            while let last = open.last, open.count >= Self.deepest || column < last.mark + 2 || (numbered && lists[last.list].figures > 0 && column < last.words) {
                beside = open.removeLast()
            }
            if let outer = open.last { lists[outer.list].roomy = true }
            var list = lists.count
            first = true
            if let beside, (lists[beside.list].figures > 0) == numbered { (list, first) = (beside.list, false) } else { lists.append(List()) }
            if case .number(let number) = mark { lists[list].figures = max(lists[list].figures, number.count) }
            items.append((list, open.last?.item))
            open.append(Open(item: items.count - 1, list: list, mark: column, words: words))
            self.mark = mark
            // "1. ```sh" has code in place of words.
            let coded = Self.fences(rest)
            self.words.append(coded ? "" : String(rest))
            if coded { begin(code: String(rest), at: words) }
        }
        /// Out of the items that what begins at this column isn't in. It is in one from two columns after its mark on: there the words
        /// of a bullet stand, and what models write under a number often does too.
        private mutating func leave(_ column: Int) {
            while let last = open.last, column < last.mark + 2 { open.removeLast() }
        }

        // MARK: Blocks

        private mutating func add(_ kind: Kind, in quoted: [Level] = []) {
            if let last = open.last { lists[last.list].roomy = true }
            blocks.append(Block(kind: kind, place: quoted))
            stands.append((open.last?.item, nil))
        }
        /// What was read as words is a block.
        private mutating func flush() {
            guard !words.isEmpty else { return }
            // An item that was a mark alone has its words from the next line.
            if words.count > 1, words[0].isEmpty { words.removeFirst() }
            let all = words.count == 1 ? words[0] : words.joined(separator: "\n")
            words.removeAll(keepingCapacity: true)
            guard let mark, let own = open.last else { return add(.paragraph(all)) }
            self.mark = nil
            blocks.append(Block(kind: .item(Item(mark: mark, words: all, first: first))))
            stands.append((items[own.item].outer, own.list))
        }
        /// An empty line, or another kind of block: what was being read is over.
        private mutating func close() {
            closeTable()
            closeQuote()
            flush()
        }

        private static func fences(_ words: Substring) -> Bool {
            guard let letter = words.utf8.first, letter == UInt8(ascii: "`") || letter == UInt8(ascii: "~") else { return false }
            // With another backtick on its line it is code among words: ```npm install``` puts them in place.
            return words.hasPrefix("~~~") || words.hasPrefix("```") && !words.drop { $0 == "`" }.contains("`")
        }
        private mutating func begin(code line: String, at column: Int) {
            flush()
            leave(column)
            (code, fence, indent) = ([], String(line.prefix(3)), column)
            let info = line.drop { $0 == fence.first }.trimmingCharacters(in: .whitespaces)
            language = String(info.prefix { !$0.isWhitespace && $0 != "{" && $0 != "," }).lowercased()
        }
        private mutating func closeCode() {
            add(.code(code?.joined(separator: "\n") ?? "", language: language))
            code = nil
        }
        private mutating func closeQuote() {
            guard !quote.isEmpty else { return }
            var inner = Reader(depth: depth + 1)
            for line in quote { inner.take(line) }
            quote = []
            for block in inner.done() { add(block.kind, in: [.quote] + block.place) }
        }
        private mutating func closeTable() {
            guard !table.isEmpty else { return }
            defer { table = [] }
            guard table.count >= 2, table[1].allSatisfy({ "|-: ".contains($0) }), table[1].contains("-") else {
                words = table
                return flush()
            }
            let sides = Self.cells(table[1]).map(Self.side)
            add(.table(Self.cells(table[0]).map(ChatTable.broken), table.dropFirst(2).map { Self.cells($0).map(ChatTable.broken) }, sides.allSatisfy { $0 == .natural } ? [] : sides))
        }
        private static func cells(_ line: String) -> [String] {
            // "\\|" is a bar in a cell's words and parts no cells.
            var inner = Substring(line.replacingOccurrences(of: "\\|", with: "\u{1}"))
            if inner.hasPrefix("|") { inner = inner.dropFirst() }
            if inner.hasSuffix("|") { inner = inner.dropLast() }
            return inner.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{1}", with: "|") }
        }
        private static func side(_ cell: String) -> NSTextAlignment { cell.count < 2 || !cell.hasSuffix(":") ? .natural : cell.hasPrefix(":") ? .center : .right }

        // MARK: Columns

        /// How far in a line begins, where a tab goes on to the next fourth column, and the line without the blanks around it.
        private static func trimmed(_ raw: String) -> (column: Int, line: String) {
            var column = 0, from = raw.utf8.startIndex
            let end = raw.utf8.endIndex
            while from < end, raw.utf8[from] == 0x20 || raw.utf8[from] == 0x09 {
                column += raw.utf8[from] == 0x20 ? 1 : 4 - column % 4
                from = raw.utf8.index(after: from)
            }
            guard from < end else { return (column, "") }
            // A line that begins and ends with a letter of ASCII has nothing more to take off: most do, and the rest is slow.
            let sound = 0x21 ... 0x7E as ClosedRange<UInt8>
            guard sound.contains(raw.utf8[from]), sound.contains(raw.utf8[raw.utf8.index(before: end)]) else { return (column, raw.trimmingCharacters(in: .whitespaces)) }
            return (column, column == 0 ? raw : String(raw[from...]))
        }
        /// A line of code without the indent of its fence. One that has less loses what it has.
        private static func without(_ indent: Int, _ raw: String) -> String {
            var column = 0, at = raw.utf8.startIndex
            while at < raw.utf8.endIndex, column < indent {
                let letter = raw.utf8[at]
                guard letter == 0x20 || letter == 0x09 else { break }
                column += letter == 0x20 ? 1 : 4 - column % 4
                at = raw.utf8.index(after: at)
            }
            // Of a tab that goes on past it the rest stays.
            return String(repeating: " ", count: max(0, column - indent)) + raw[at...]
        }
    }

    /// A paragraph's text with its inline Markdown, inline code on a ground of its own.
    static func inline(_ text: String, size: CGFloat = NSFont.systemFontSize) -> AttributedString {
        var styled = parsed(text)
        for run in styled.runs where run.inlinePresentationIntent?.contains(.code) == true {
            styled[run.range].font = .system(size: size * 0.92, design: .monospaced)
            styled[run.range].backgroundColor = ChatColumn.well
        }
        return styled
    }
}

extension ChatMarkdown {
    /// A part of a message that is drawn by itself.
    enum Segment: Equatable {
        /// Blocks of running text.
        case prose([Block])
        /// Code, a table or a rule.
        case alone(Block)

        var first: Block? { switch self { case .prose(let blocks): blocks.first; case .alone(let block): block } }
        var last: Block? { switch self { case .prose(let blocks): blocks.last; case .alone(let block): block } }
    }

    /// The message's blocks, running text gathered.
    static func segments(_ text: String) -> [Segment] {
        var segments: [Segment] = [], prose: [Block] = []
        func flush() {
            if !prose.isEmpty { segments.append(.prose(prose)) }
            prose = []
        }
        for block in blocks(text) {
            switch block.kind {
            case .code, .table, .rule: flush(); segments.append(.alone(block))
            default: prose.append(block)
            }
        }
        flush()
        return segments
    }
}
