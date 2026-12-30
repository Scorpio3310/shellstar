import Foundation

/// JSON as a person writes it, with where each thing stands: so a mistake can be said by its line, and one value be changed with all else as it was.
/// `OrderedJSON` says neither. Comments and a comma after the last value are let through.
struct ThemeJSON: Sendable {
    /// What makes the text unreadable, and in which line.
    struct Mistake: Error, Equatable, Sendable { var line: Int, words: String }
    /// More names and values than any theme has, which has under a hundred. A file with more isn't gone through: it would keep the window waiting.
    static let most = 1_000

    indirect enum Value: Sendable {
        case object([Member]), array([Item]), text(String), number(Double)
        /// `true`, `false` or `null`.
        case word(String)
    }
    struct Item: Sendable {
        var value: Value
        /// Where it stands, in bytes, and the line it begins in.
        var range: Range<Int>, line: Int
    }
    struct Member: Sendable {
        var key: String
        /// Where the key begins.
        var start: Int, line: Int
        var item: Item
    }

    let bytes: [UInt8]
    let root: Item
    var members: [Member] { if case .object(let members) = root.value { members } else { [] } }

    init(_ text: String) throws(Mistake) {
        var reader = Reader(bytes: Array(text.utf8))
        root = try reader.document()
        bytes = reader.bytes
    }

    // MARK: One value changed

    /// The text with `value` at this place, which is JSON itself. What isn't there yet comes last in its group, and a group last in the file.
    func putting(_ value: String, group: String?, aliases: [String] = [], key: String) -> String {
        guard let group else { return with(value, key: key, in: root) }
        // The last of two that have one name is the one that counts.
        if let there = members.last(where: { $0.key == group || aliases.contains($0.key) }), case .object = there.item.value { return with(value, key: key, in: there.item) }
        let inner = step
        return with("{\n\(inner)\(inner)\(Self.quoted(key)): \(value)\n\(inner)}", key: group, in: root)
    }
    /// The text with this value wherever the whole theme has the name, also where that is there twice.
    func putting(_ value: String, everywhere key: String) -> String {
        var out = bytes
        for member in members.reversed() where member.key == key { out.replaceSubrange(member.item.range, with: value.utf8) }
        return text(out)
    }
    private func with(_ value: String, key: String, in item: Item) -> String {
        guard case .object(let members) = item.value else { return text(bytes) }
        if let there = members.last(where: { $0.key == key }) { return replacing(there.item.range, value) }
        let new = "\(Self.quoted(key)): \(value)"
        guard let last = members.last else {
            let outer = margin(item.range.lowerBound), inside = text(Array(bytes[item.range.dropFirst().dropLast()]))
            // What stands there without a name is somebody's note.
            let note = inside.allSatisfy(\.isWhitespace) ? "" : String(inside.reversed().drop(while: \.isWhitespace).reversed())
            return replacing(item.range, "{" + note + "\n\(outer)\(step)\(new)\n\(outer)}")
        }
        // On a line of its own where the last one has one.
        let lined = bytes[..<last.start].last { $0 != 0x20 && $0 != 0x09 } == 0x0A, end = last.item.range.upperBound
        let gap = lined ? "\n" + margin(last.start) : " "
        let comma = Self.comma(bytes, from: end, to: item.range.upperBound - 1), after = comma.map { $0 + 1 } ?? end
        // A note at the end of the line stays with what it was written beside.
        var place = after
        while place < bytes.count, bytes[place] == 0x20 || bytes[place] == 0x09 { place += 1 }
        if lined, let over = Reader.comment(bytes, place), !bytes[place ..< over].contains(0x0A) { place = bytes[over - 1] == 0x0D ? over - 1 : over } else { place = after }
        return text(Array(bytes[..<end])) + (comma == nil ? "," : "") + text(Array(bytes[end ..< place])) + gap + new + (comma == nil ? "" : ",") + text(Array(bytes[place...]))
    }
    private func replacing(_ range: Range<Int>, _ new: String) -> String { text(Array(bytes[..<range.lowerBound]) + Array(new.utf8) + Array(bytes[range.upperBound...])) }
    private func text(_ bytes: [UInt8]) -> String { String(decoding: bytes, as: UTF8.self) }
    /// What the line of this place begins with.
    private func margin(_ place: Int) -> String {
        let start = bytes[..<place].lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
        return text(Array(bytes[start...].prefix { $0 == 0x20 || $0 == 0x09 }))
    }
    /// How far a group's values stand in: as the first ones do.
    private var step: String {
        guard let first = members.first else { return "  " }
        let own = margin(first.start)
        return own.isEmpty ? "  " : own
    }
    private static func comma(_ bytes: [UInt8], from: Int, to: Int) -> Int? {
        var at = from
        while at < to {
            if bytes[at] == 0x2C { return at }
            if let after = Reader.comment(bytes, at) { at = after } else { at += 1 }
        }
        return nil
    }
    static func quoted(_ text: String) -> String { OrderedJSON.string(text).text }

    // MARK: Read

    private struct Reader {
        let bytes: [UInt8]
        var at = 0, line = 1
        /// The line that the last value or bracket ended in: a comma that is missing is missing there.
        private var ended = 1
        private var count = 0
        /// A theme has two levels, and one for its pairs.
        private static let depth = 16

        init(bytes: [UInt8]) { self.bytes = bytes }

        private var now: UInt8? { at < bytes.count ? bytes[at] : nil }
        private func mistake(_ words: String, _ line: Int? = nil) -> Mistake { Mistake(line: line ?? self.line, words: words) }

        mutating func document() throws(Mistake) -> Item {
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { at = 3 }
            skip()
            guard now != nil else { throw mistake("the file is empty", 1) }
            guard now == UInt8(ascii: "{") else { throw mistake("a theme begins with “{”") }
            let root = try value(0)
            skip()
            guard now == nil else { throw mistake("something stands after the last “}”") }
            return root
        }

        /// The end of the comment that begins here.
        static func comment(_ bytes: [UInt8], _ at: Int) -> Int? {
            guard at + 1 < bytes.count, bytes[at] == UInt8(ascii: "/") else { return nil }
            if bytes[at + 1] == UInt8(ascii: "/") { return bytes[at...].firstIndex(of: 0x0A) ?? bytes.count }
            guard bytes[at + 1] == UInt8(ascii: "*") else { return nil }
            var end = at + 2
            while end + 1 < bytes.count, bytes[end] != UInt8(ascii: "*") || bytes[end + 1] != UInt8(ascii: "/") { end += 1 }
            return min(end + 2, bytes.count)
        }
        private mutating func skip() {
            while let byte = now {
                if byte == 0x0A { line += 1; at += 1 } else if byte == 0x20 || byte == 0x09 || byte == 0x0D { at += 1 } else if let end = Self.comment(bytes, at) {
                    line += bytes[at ..< end].count { $0 == 0x0A }
                    at = end
                } else { return }
            }
        }

        private mutating func value(_ depth: Int) throws(Mistake) -> Item {
            skip()
            let start = at, first = line
            guard depth < Self.depth else { throw mistake("there are too many brackets in one another") }
            guard let byte = now else { throw mistake("a value is missing at the end", ended) }
            let value: Value
            switch byte {
            case UInt8(ascii: "{"): value = try object(depth)
            case UInt8(ascii: "["): value = try array(depth)
            case UInt8(ascii: "\""): value = .text(try string())
            case UInt8(ascii: "}"), UInt8(ascii: "]"), UInt8(ascii: ","): throw mistake("a value is missing", ended)
            default:
                let word = self.word()
                if ["true", "false", "null"].contains(word) { value = .word(word) } else if let number = Self.number(word) { value = .number(number) } else if word.first.map({ $0.isNumber || "+-.".contains($0) }) == true {
                    throw mistake("“\(Self.shown(word))” isn’t a number as JSON has it")
                } else { throw mistake("“\(Self.shown(word))” has to stand in straight quotation marks") }
            }
            ended = line
            return Item(value: value, range: start ..< at, line: first)
        }

        private mutating func object(_ depth: Int) throws(Mistake) -> Value {
            let opened = line
            at += 1
            var members: [Member] = []
            while true {
                skip()
                guard let byte = now else { throw mistake("the “{” of line \(opened) is never closed: a “}” is missing", ended) }
                if byte == UInt8(ascii: "}") { at += 1; return .object(members) }
                let start = at, first = line
                guard byte == UInt8(ascii: "\"") else {
                    if byte == UInt8(ascii: ",") { throw mistake("there is a comma too many") }
                    if byte == UInt8(ascii: "]") { throw mistake("a “]” stands where a “}” has to") }
                    let word = self.word()
                    throw mistake(word.isEmpty ? "a name is missing" : "“\(Self.shown(word))” has to stand in straight quotation marks")
                }
                let key = try string()
                ended = line
                skip()
                guard now == UInt8(ascii: ":") else { throw mistake("a colon is missing after “\(Self.shown(key))”", ended) }
                at += 1
                ended = line
                members.append(Member(key: key, start: start, line: first, item: try value(depth + 1)))
                try counted()
                try next(UInt8(ascii: "}"), after: opened)
            }
        }
        private mutating func array(_ depth: Int) throws(Mistake) -> Value {
            let opened = line
            at += 1
            var items: [Item] = []
            while true {
                skip()
                guard let byte = now else { throw mistake("the “[” of line \(opened) is never closed: a “]” is missing", ended) }
                if byte == UInt8(ascii: "]") { at += 1; return .array(items) }
                if byte == UInt8(ascii: ",") { throw mistake("there is a comma too many") }
                items.append(try value(depth + 1))
                try counted()
                try next(UInt8(ascii: "]"), after: opened)
            }
        }
        private mutating func counted() throws(Mistake) {
            count += 1
            guard count <= ThemeJSON.most else { throw mistake("it has more names than any theme, over \(ThemeJSON.most)") }
        }
        /// After a value comes a comma or the bracket that closes. That one stays for who reads on.
        private mutating func next(_ close: UInt8, after opened: Int) throws(Mistake) {
            skip()
            guard let byte = now else { return }
            if byte == UInt8(ascii: ",") { at += 1; return }
            guard byte != close else { return }
            if byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]") {
                throw mistake("a “\(Character(UnicodeScalar(byte)))” stands where a “\(Character(UnicodeScalar(close)))” has to")
            }
            throw mistake("a comma is missing", ended)
        }

        /// What goes on until a space, a bracket, a comma or a colon.
        private mutating func word() -> String {
            let start = at
            while let byte = now, byte > 0x20, !#",:{}[]"#.utf8.contains(byte) { at += 1 }
            return String(decoding: bytes[start ..< at], as: UTF8.self)
        }
        private static func shown(_ word: String) -> String { ThemeFile.clean(word, most: 30) }
        private static func number(_ word: String) -> Double? {
            guard word.count <= 40, word.wholeMatch(of: /-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/) != nil, let number = Double(word), number.isFinite else { return nil }
            return number
        }
        private mutating func string() throws(Mistake) -> String {
            at += 1
            var out: [UInt8] = []
            while let byte = now {
                at += 1
                switch byte {
                case UInt8(ascii: "\""): return String(decoding: out, as: UTF8.self)
                case 0x0A, 0x0D: throw mistake("a quotation mark is missing")
                case UInt8(ascii: "\\"):
                    guard let escape = now else { break }
                    at += 1
                    switch escape {
                    case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out.append(escape)
                    case UInt8(ascii: "n"): out.append(0x0A)
                    case UInt8(ascii: "t"): out.append(0x09)
                    case UInt8(ascii: "r"): out.append(0x0D)
                    case UInt8(ascii: "b"), UInt8(ascii: "f"): break
                    case UInt8(ascii: "u"): out += Array(String(try scalar()).utf8)
                    default: throw mistake("a “\\” stands before something it can’t")
                    }
                default: out.append(byte)
                }
            }
            throw mistake("a quotation mark is missing")
        }
        /// The letter of a \u, whose two halves are one.
        private mutating func scalar() throws(Mistake) -> Character {
            func half() -> UInt32? {
                guard at + 4 <= bytes.count, let found = UInt32(String(decoding: bytes[at ..< at + 4], as: UTF8.self), radix: 16) else { return nil }
                return found
            }
            guard let one = half() else { throw mistake("four figures have to follow “\\u”") }
            at += 4
            if 0xD800 ..< 0xDC00 ~= one, at + 1 < bytes.count, bytes[at] == UInt8(ascii: "\\"), bytes[at + 1] == UInt8(ascii: "u") {
                at += 2
                guard let other = half(), 0xDC00 ..< 0xE000 ~= other, let whole = UnicodeScalar(0x10000 + (one - 0xD800) << 10 + (other - 0xDC00)) else { throw mistake("four figures have to follow “\\u”") }
                at += 4
                return Character(whole)
            }
            return Character(UnicodeScalar(one) ?? "\u{FFFD}")
        }
    }
}
