import Foundation

// What of a conversation goes into the index (`ChatIndex`), how its words are written there so that they are found, and
// what a row shows of a place where something was said. Nothing here reads or writes a file.

/// Who said a piece of a conversation.
enum ChatSaid: Int, Sendable {
    case person = 0, model = 1
    /// The names of the files a turn changed.
    case files = 2
}

/// One piece of a conversation as the index keeps it: a message, a reply, a plan, or the names of a turn's changed files.
struct ChatPiece: Equatable, Sendable {
    /// The block of the Chat view it is in (`ChatBlock.id`).
    var place: String
    var who: ChatSaid
    var text: String
    /// When it was said, where the harness's records tell.
    var time: Date?
}

extension ChatPiece {
    /// The longest piece that is kept, in UTF-8 bytes: a log pasted into a message is not looked through to its end.
    static let longest = 200_000

    /// What a conversation's turns say: the person's messages, the model's words and plans as the Chat view shows them,
    /// and the names of the files a turn changed. Not what tools were given or gave back, not thinking, no picture, and
    /// nothing of what a subagent did inside its call.
    static func pieces(of turns: [ChatTurn], folder: String) -> [ChatPiece] {
        var pieces: [ChatPiece] = []
        for turn in turns {
            let blocks = ChatBlock.placed([turn], folder: folder).map(\.block)
            for block in blocks {
                let who: ChatSaid = if case .user = block { .person } else { .model }
                let text = ChatSecrets.masked(cut(texts(block).joined(separator: "\n")))
                guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                pieces.append(ChatPiece(place: block.id, who: who, text: text, time: who == .person ? turn.began : turn.ended ?? turn.began))
            }
            let files = ChatChanges.of(turn, in: folder).map { inside($0.path, folder) }.filter { !$0.isEmpty }
            guard !files.isEmpty else { continue }
            // The turn's changes card, or the calls that changed them when the turn has no card of its own.
            let card = blocks.last { if case .changes = $0 { true } else { false } }
                ?? blocks.last { if case .tools = $0 { true } else { false } } ?? blocks.last
            guard let card, let text = ChatSecrets.masked(cut(files.joined(separator: "\n"))) else { continue }
            pieces.append(ChatPiece(place: card.id, who: .files, text: text, time: turn.ended ?? turn.began))
        }
        return pieces
    }

    /// The words of a block: what ⌘F looks through (`ChatFinding.texts`), a table's row as one line, and the steps of a
    /// to-do list, which it does not look through. A block found by those opens without a mark in it.
    static func texts(_ block: ChatBlock) -> [String] {
        func shown(_ text: String) -> [String] {
            ChatMarkdown.segments(cut(text)).compactMap { segment in
                if case .alone(let block) = segment, case .table(let head, let rows, _) = block.kind { return ([head] + rows).map { $0.joined(separator: " · ") }.joined(separator: "\n").replacing("\u{2028}", with: " ") }
                return segment.searchable
            }
        }
        return switch block {
        case .text(_, let text), .planned(_, let text): shown(text.text)
        case .approval(_, let approval): approval.plan.map(shown) ?? []
        case .proposal(_, let plan, _): shown(plan)
        case .plan(_, let todos): todos.map(\.text)
        case .user: ChatFinding.texts(block)
        default: []
        }
    }

    /// A text's start, at most `longest` bytes of it, ending between two characters.
    static func cut(_ text: String) -> String {
        guard text.utf8.count > longest else { return text }
        // A character is at most four bytes.
        return (0 ... 3).lazy.compactMap { String(text.utf8.prefix(longest - $0)) }.first ?? ""
    }
    private static func inside(_ path: String, _ folder: String) -> String {
        path.hasPrefix(folder + "/") ? String(path.dropFirst(folder.count + 1)) : path
    }
}

// MARK: How words are found

/// The words of a text as the index holds them, and what was typed as a question to it. SQLite's `unicode61` takes a
/// run of letters and digits for a word, whatever the case and the accents. Two things it does not see are written out
/// for it: the parts of a name such as `expiredCoupon`, and Chinese and Japanese, which put no space between words.
enum ChatWords {
    /// Goes up with every change of `written`: an index made by another way is made again (`ChatIndex.layout`).
    static let way = 1

    /// A text as it goes into the index: each Chinese or Japanese character stands alone, so that any run of them is
    /// found, and the parts of names in camel case follow at the end.
    /// The same text always gives the same words: to take a text out, the index is told them again.
    static func written(_ text: String) -> String {
        var written = String.UnicodeScalarView(), word: [Unicode.Scalar] = [], parts: [String] = [], seen = Set<String>()
        func end() {
            for part in ChatWords.parts(word) where seen.insert(part).inserted { parts.append(part) }
            word.removeAll(keepingCapacity: true)
        }
        for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            if alone(scalar) {
                end()
                written.append(" "); written.append(scalar); written.append(" ")
            } else {
                // SQLite would take a zero for the text's end.
                written.append(scalar.value == 0 ? " " : scalar)
                if letter(scalar) { word.append(scalar) } else if !word.isEmpty { end() }
            }
        }
        end()
        guard !parts.isEmpty else { return String(written) }
        return String(written) + "\n" + parts.joined(separator: " ")
    }

    /// The parts of a name: "expired" and "Coupon" of `expiredCoupon`, "HTTP" and "Server" of `HTTPServer`. None for a
    /// word that is one part, and no part of a single letter.
    static func parts(_ word: [Unicode.Scalar]) -> [String] {
        guard word.count > 3 else { return [] }
        var parts: [String] = [], from = 0
        for at in 1 ..< word.count where upper(word[at]) {
            if lower(word[at - 1]) || upper(word[at - 1]) && at + 1 < word.count && lower(word[at + 1]) {
                parts.append(string(word[from ..< at]))
                from = at
            }
        }
        guard from > 0 else { return [] }
        parts.append(string(word[from...]))
        return parts.filter { $0.unicodeScalars.count > 1 }
    }

    /// What was typed as a question to the index: every word of it, wherever each is in one piece, the last as far as it
    /// is typed. Each goes in quotes, so that nothing typed is ever read as the index's own language: `NEAR`, `OR`, `*`,
    /// `-` and `"` are words or nothing. Nil when there is too little to look for: two letters, or one Chinese or
    /// Japanese character.
    static func question(_ typed: String) -> String? {
        let words = ChatWords.words(typed).map(quoted)
        guard !words.isEmpty, enough(typed) else { return nil }
        return words.joined(separator: " ") + "*"
    }
    /// The words that are typed, at most sixteen: a paragraph pasted into the field is looked for by its beginning.
    static func words(_ typed: String) -> [String] {
        let plain = String(String.UnicodeScalarView(typed.unicodeScalars.prefix(1000).map { hidden($0) ? " " : $0 }))
        return plain.split(whereSeparator: \.isWhitespace).filter { $0.unicodeScalars.contains(where: letter) }.prefix(16).map(String.init)
    }
    static func enough(_ typed: String) -> Bool {
        let scalars = words(typed).flatMap(\.unicodeScalars).filter(letter)
        return scalars.count > 1 || scalars.contains(where: alone)
    }
    private static func quoted(_ word: String) -> String {
        var inside = ""
        for scalar in word.precomposedStringWithCanonicalMapping.unicodeScalars {
            if alone(scalar) { inside += " \(scalar) " } else if scalar == "\"" { inside += "\"\"" } else { inside.unicodeScalars.append(scalar) }
        }
        return "\"" + inside + "\""
    }

    /// A Chinese character or a Japanese kana, which the index keeps as a word of its own.
    static func alone(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case ..<0x3005: false
        case 0x3005 ... 0x3007, 0x3041 ... 0x3096, 0x309D ... 0x309F, 0x30A1 ... 0x30FA, 0x30FC ... 0x30FF, 0x31F0 ... 0x31FF,
             0x3400 ... 0x4DBF, 0x4E00 ... 0x9FFF, 0xF900 ... 0xFAFF, 0xFF66 ... 0xFF9F, 0x20000 ... 0x323AF: true
        default: false
        }
    }
    /// What the index counts as part of a word: letters and digits. An emoji and a sign are between words.
    static func letter(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII { return ascii(scalar) }
        return switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber,
             .nonspacingMark, .spacingMark: true
        default: false
        }
    }
    private static func ascii(_ scalar: Unicode.Scalar) -> Bool {
        ("a" ... "z").contains(scalar) || ("A" ... "Z").contains(scalar) || ("0" ... "9").contains(scalar)
    }
    static func upper(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII ? ("A" ... "Z").contains(scalar) : scalar.properties.generalCategory == .uppercaseLetter
    }
    static func lower(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII ? ("a" ... "z").contains(scalar) : scalar.properties.generalCategory == .lowercaseLetter
    }
    private static func hidden(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control
    }
    private static func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String { String(String.UnicodeScalarView(scalars)) }
}

// MARK: What a row shows

/// The line of a row: the words that were looked for, with what stands around them, as plain text on one line.
struct ChatSnippet: Equatable, Sendable {
    var before = "", match = "", after = ""
    /// What ⌘F looks for in the chat once it is open: what was typed when it is there as it was typed, else one word of it.
    var find = ""

    /// How much of what comes before the match a row shows, and of what comes after, in characters.
    static let lead = 28, rest = 160

    static func of(_ text: String, for typed: String) -> ChatSnippet {
        guard let (range, find) = place(of: typed, in: text) else {
            return ChatSnippet(before: "", match: "", after: line(text, limit: rest, atEnd: true))
        }
        var from = text.index(range.lowerBound, offsetBy: -lead, limitedBy: text.startIndex) ?? text.startIndex
        if from > text.startIndex {
            // From a word's beginning, where there is one on the way.
            from = text[from ..< range.lowerBound].firstIndex(where: \.isWhitespace) ?? from
        }
        let before = line(String(text[from ..< range.lowerBound]), limit: lead + 1, atEnd: false)
        return ChatSnippet(before: (from > text.startIndex ? "…" + before.drop(while: \.isWhitespace) : before),
                           match: TerminalText.plain(String(text[range]), limit: 200),
                           after: line(String(text[range.upperBound...].prefix(rest * 2)), limit: rest, atEnd: true), find: find)
    }

    /// Where the words are: what was typed as it was typed, else the longest of its words that is there. At the
    /// beginning of a word, as the index finds them, before anywhere else.
    static func place(of typed: String, in text: String) -> (range: Range<String.Index>, find: String)? {
        let words = ChatWords.words(typed), whole = words.joined(separator: " ")
        // The parts of a word that a sign divides, as the index divides it.
        let parts = words.flatMap { $0.unicodeScalars.split { !ChatWords.letter($0) }.map { String(String.UnicodeScalarView($0)) } }
        let looked = [whole] + words.sorted { $0.count > $1.count } + parts.sorted { $0.count > $1.count }
        var elsewhere: (Range<String.Index>, String)?
        var tried = Set<String>()
        for find in looked where !find.isEmpty && tried.insert(find).inserted {
            // As ⌘F looks (`ChatFinding.ranges`), but not through all of a long text for a word that is everywhere in it.
            var from = text.startIndex
            for _ in 0 ..< 200 where from < text.endIndex {
                guard let range = text.range(of: find, options: [.caseInsensitive, .diacriticInsensitive], range: from ..< text.endIndex) else { break }
                if begins(text, at: range.lowerBound) { return (range, find) }
                if elsewhere == nil { elsewhere = (range, find) }
                from = range.upperBound > range.lowerBound ? range.upperBound : text.index(after: range.lowerBound)
            }
        }
        return elsewhere
    }
    /// Whether a word, or a part of a name in camel case, begins here.
    static func begins(_ text: String, at index: String.Index) -> Bool {
        guard index > text.startIndex, let last = text[..<index].unicodeScalars.last, let first = text[index...].unicodeScalars.first else { return true }
        return !ChatWords.letter(last) || ChatWords.alone(first) || ChatWords.alone(last) || ChatWords.upper(first)
    }

    /// Plain words on one line. Unlike `TerminalText.plain` it keeps a space at its edge, where the match goes on.
    private static func line(_ text: String, limit: Int, atEnd: Bool) -> String {
        let plain = TerminalText.plain(text, limit: limit)
        guard !plain.isEmpty else { return text.isEmpty ? "" : " " }
        let first = text.first?.isWhitespace == true && atEnd ? " " : "", last = text.last?.isWhitespace == true && !atEnd ? " " : ""
        return first + plain + last
    }
}

// MARK: What looks like a secret

extension ChatSecrets {
    static let mark = "•••"
    /// How many secrets one piece can hold and still go in.
    private static let most = 40
    /// What was put there, with nothing after it but signs: `•••}` is four signs long, and would pass for a value.
    private static let marked = try! NSRegularExpression(pattern: #"•••[}\])>,.;:!?"'`]*(?=\s|$)"#)
    private static func holds(_ text: String) -> Bool {
        held(in: text.contains(mark) ? marked.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "<") : text)
    }

    /// A text with what looks like a secret (`held`) replaced by "•••". Nil when it cannot be made free of them: such a
    /// piece stays out of the index. A help, not a promise: a secret that looks like any other word is not known for one.
    static func masked(_ text: String) -> String? {
        guard holds(text) else { return text }
        var lines = unkeyed(text).components(separatedBy: "\n"), left = most
        for index in lines.indices where holds(lines[index]) {
            guard let line = masked(line: lines[index], left: &left) else { return nil }
            lines[index] = line
        }
        // A name at the end of one line and its value on the next.
        while true {
            let all = lines.joined(separator: "\n")
            guard holds(all) else { return all }
            left -= 1
            guard left > 0 else { return nil }
            let last = first(in: 0 ..< lines.count) { holds(lines[0 ... $0].joined(separator: "\n")) }
            guard lines[last] != mark else { return nil }
            lines[last] = mark
        }
    }

    /// Without the private keys that are written out over several lines.
    private static func unkeyed(_ text: String) -> String {
        var text = text
        while let start = text.range(of: #"-----BEGIN [A-Z ]{0,40}PRIVATE KEY"#, options: .regularExpression) {
            let end = text.range(of: #"-----END [A-Z ]{0,40}PRIVATE KEY-{0,5}"#, options: .regularExpression, range: start.upperBound ..< text.endIndex)
            text.replaceSubrange(start.lowerBound ..< (end?.upperBound ?? text.endIndex), with: mark)
        }
        return text
    }

    private static func masked(line: String, left: inout Int) -> String? {
        var line = line, from = line.startIndex
        while holds(line) {
            left -= 1
            guard left > 0 else { return nil }
            // The first word by whose end the line holds one is the word it is in.
            let words = pieces(of: line)
            let word = words[first(in: 0 ..< words.count) { holds(String(line[..<words[$0].upperBound])) }]
            guard word.lowerBound >= from else { return mark }
            // What names it stays: `token=` and `"api_key":`, but not the start of a link or of the secret itself.
            var value = word.lowerBound
            if let sign = line[word].firstIndex(where: { $0 == "=" || $0 == ":" }), !line[sign...].hasPrefix("://"),
               !holds(String(line[...sign])), line.index(after: sign) < word.upperBound { value = line.index(after: sign) }
            var end = word.upperBound
            let rest = line[value...], before = line[..<value].lowercased()
            if let quote = rest.first, quote == "\"" || quote == "'" {
                end = max(end, rest.dropFirst().firstIndex(of: quote).map { line.index(after: $0) } ?? line.endIndex)
            } else if before.contains("cookie") || before.contains("authorization") {
                end = max(end, line[end...].firstIndex { $0 == "\"" || $0 == "'" } ?? line.endIndex)
            }
            let done = line.distance(from: line.startIndex, to: value) + mark.count
            line.replaceSubrange(value ..< end, with: mark)
            from = line.index(line.startIndex, offsetBy: done)
        }
        return line
    }
    /// A line's words, each without the space around it. A word also ends at `&` and `;`, and at a comma after a quote.
    private static func pieces(of line: String) -> [Range<String.Index>] {
        var words: [Range<String.Index>] = [], start: String.Index?, last: Character = " ", at = line.startIndex
        while at < line.endIndex {
            let character = line[at], ends = character.isWhitespace || character == "&" || character == ";" || character == "," && (last == "\"" || last == "'")
            if ends, let begun = start { words.append(begun ..< at); start = nil } else if !ends, start == nil { start = at }
            last = character
            at = line.index(after: at)
        }
        if let start { words.append(start ..< line.endIndex) }
        return words
    }
    /// The first of a range for which `holds` is true, when it is true for all that follow. The last, when it is for none.
    private static func first(in range: Range<Int>, _ holds: (Int) -> Bool) -> Int {
        var low = range.lowerBound, high = max(range.lowerBound, range.upperBound - 1)
        while low < high {
            let middle = (low + high) / 2
            if holds(middle) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
