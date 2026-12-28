import Foundation

// A note on a line in Review: what the person says of it. While it waits on the composer it is an attachment, and as its
// message goes it is part of the words, so that every harness takes it and every harness's records have it:
//
//     [My note on src/cart.ts, line 39]
//         `const total = items.reduce((sum, i) => sum + i.price * i.count, 0);`
//       Why not reuse lineTotal here?
//
// The file's lines stand behind four spaces and between backquotes, the person's behind two. No line of a file can end its
// own quotation, so that nothing written there reads as the person's words, and a note is read back exactly
// (`ChatUndo.parted`).

struct ChatLineNote: Equatable, Sendable, Codable, Identifiable {
    /// A line as the file has it, without what ends it.
    struct Line: Equatable, Sendable, Codable {
        var text: String
        var removed = false
    }
    /// Where the lines are in the file now, as far as that is sure.
    enum Place: Equatable, Sendable, Codable {
        /// From this line to that one.
        case lines(Int, Int)
        /// They were taken out after this line, 0 being the file's start. Nil where that isn't sure.
        case removed(after: Int?)
        /// The file is not there any more.
        case deleted
        /// The lines are not in the file any more.
        case gone
        /// They are in more places than one and nothing tells which, or the file can't be read.
        case unsure
    }
    /// What stands beside the lines in the file that the change made, the nearest first, and the number of the first of them. By their
    /// marks alone (`File.mark`): a draft that is kept has no line of the file that the person didn't choose.
    struct Beside: Equatable, Sendable, Codable {
        var above: [UInt64] = [], below: [UInt64] = []
        /// Counted from 1. For lines that were taken out the number of the one before them.
        var number: Int?
    }
    /// How many of the lines above and below the note's, one after another, stand around another place with the same words too.
    struct Twin: Equatable, Sendable, Codable {
        var above: Int, below: Int

        /// Of many the ones that have the most in common.
        static func nearest(_ all: [Twin]) -> [Twin] {
            let most = Dictionary(all.map { ($0.above, $0.below) }, uniquingKeysWith: max)
            return most.keys.sorted().map { Twin(above: $0, below: most[$0] ?? 0) }
        }
    }

    var id = UUID()
    /// The file, as the change names it: whole, or in the chat's folder.
    var path: String
    var lines: [Line]
    /// How many more there were, of which the message had only the number.
    var more = 0
    /// Read back from a message: its lines are as they went there.
    var sent = false
    var now = Beside()
    /// The part of the file that Review showed them in, by what it says (`ChatRevert.key`), and the first of their rows there.
    var part: String?
    var row: Int?
    /// The same in the file before the change, for lines that were taken out: put back, they stand between these.
    var was: Beside?
    /// The other places of the same words, for `now` and for `was`, as they were when the lines were last found. A place is the note's
    /// only where more of what stood around it is there than around any of those: once its own line has gone, the other one stands in
    /// the file alone. Nil: nobody has looked yet.
    var twins: [Twin]?, wasTwins: [Twin]?
    var place = Place.unsure
    var words = ""

    /// Whether a rule is off, for the check that has to fall without it: SHELLSTAR_NOTES_WITHOUT names them.
    static func lacks(_ rule: String) -> Bool {
        #if TESTING
        without.contains(rule)
        #else
        false
        #endif
    }
    #if TESTING
    static let without = Set((ProcessInfo.processInfo.environment["SHELLSTAR_NOTES_WITHOUT"] ?? "").split(separator: ",").map(String.init))
    #endif

    /// The most notes that a message takes.
    static let most = 50
    /// The most lines of a selection that go, and the most characters of one.
    static let quotes = 10, longest = 200
    /// How many lines on each side tell one place from another.
    static let around = 8

    var removed: Bool { !lines.isEmpty && lines.allSatisfy(\.removed) }
    var count: Int { lines.count + more }
    var name: String { (path as NSString).lastPathComponent }

    /// What the person wrote, as it goes: without space around it, and without lines that are nothing but space.
    static func tidy(_ words: String) -> String {
        words.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { $0.allSatisfy(\.isWhitespace) ? "" : $0 }.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: From Review

extension ChatLineNote {
    /// The lines of a part of a file, by their places in it, with what stands beside them.
    init?(_ rows: ClosedRange<Int>, of hunk: DiffModel.Hunk, path: String, numbered: Bool) {
        guard hunk.lines.indices.contains(rows.lowerBound), hunk.lines.indices.contains(rows.upperBound) else { return nil }
        self.init(path: path, lines: hunk.lines[rows].map { Line(text: $0.text, removed: $0.kind == .removed) })
        (part, row) = (Self.part(hunk), rows.lowerBound)
        now = Self.beside(rows, in: hunk, without: .removed, from: hunk.newStart, numbered: numbered)
        if removed { was = Self.beside(rows, in: hunk, without: .added, from: hunk.oldStart, numbered: numbered) }
    }
    /// `without`: the lines that the side of the change doesn't have.
    private static func beside(_ rows: ClosedRange<Int>, in hunk: DiffModel.Hunk, without: DiffModel.Line.Kind, from start: Int, numbered: Bool) -> Beside {
        func near(_ lines: some Sequence<DiffModel.Line>) -> [UInt64] {
            var marks: [UInt64] = []
            for line in lines where line.kind != without && marks.count < around { marks.append(File.mark(File.bare(line.text))) }
            return marks
        }
        let before = hunk.lines[..<rows.lowerBound], own = hunk.lines[rows].contains { $0.kind != without }, count = before.count { $0.kind != without }
        // A side with no lines at all says the line before.
        let first = hunk.lines.contains { $0.kind != without } ? start : start + 1
        return Beside(above: near(before.reversed()), below: near(hunk.lines[(rows.upperBound + 1)...]), number: numbered ? first + count - (own ? 0 : 1) : nil)
    }

    static func part(_ hunk: DiffModel.Hunk) -> String { String(ChatRevert.key("", hunk).dropFirst().prefix { $0 != "#" }) }
    /// Under which rows of a file's parts each of the notes on it stands, by the parts. In the part it was written on; where that is
    /// another one by now, as once a turn is over, in the newest that has its lines.
    static func placed(_ notes: [ChatLineNote], in file: DiffModel, folder: String) -> [Int: [(note: ChatLineNote, rows: ClosedRange<Int>)]] {
        let own = notes.isEmpty ? [] : notes.filter { ChatUndo.key($0.path, folder: folder) == ChatUndo.key(file.path, folder: folder) }
        guard !own.isEmpty else { return [:] }
        let parts = file.hunks.map(part)
        return own.reduce(into: [:]) { all, note in
            // The part is the very one, so its rows are.
            if let index = parts.firstIndex(where: { $0 == note.part }), let row = note.row, file.hunks[index].lines.indices.contains(row + note.count - 1) {
                all[index, default: []].append((note, row ... row + note.count - 1))
            } else if let one = file.hunks.indices.reversed().lazy.compactMap({ index in note.rows(in: file.hunks[index]).map { (index, $0) } }).first {
                all[one.0, default: []].append((note, one.1))
            }
        }
    }

    /// Where the note's lines are among a part's: by themselves and by what stands beside them. Nil where they are not, or twice.
    func rows(in hunk: DiffModel.Hunk) -> ClosedRange<Int>? {
        guard more == 0, !lines.isEmpty, lines.count <= hunk.lines.count else { return nil }
        /// Read back, a line is without what it was moved in by.
        func same(_ line: DiffModel.Line, _ own: Line) -> Bool {
            (line.kind == .removed) == own.removed && (line.text == own.text || sent && File.bare(Self.plain(line.text)) == File.bare(Self.unguarded(own.text)))
        }
        let all = (0 ... hunk.lines.count - lines.count).filter { at in lines.indices.allSatisfy { same(hunk.lines[at + $0], lines[$0]) } }.map { $0 ... $0 + lines.count - 1 }
        guard all.count > 1, !sent else {
            guard let one = all.first, !sent, !(now.above.isEmpty && now.below.isEmpty), !Self.lacks("twins") else { return all.count == 1 ? all[0] : nil }
            // Alone in this part it may still be another line of the file.
            let here = Self.beside(one, in: hunk, without: .removed, from: 1, numbered: false)
            let above = zip(here.above, now.above).prefix { $0 == $1 }.count, below = zip(here.below, now.below).prefix { $0 == $1 }.count
            return ((removed ? nil : twins) ?? [Twin(above: 0, below: 0)]).allSatisfy { above > $0.above || below > $0.below } ? one : nil
        }
        func alike(_ rows: ClosedRange<Int>, _ count: Int) -> Bool {
            let here = Self.beside(rows, in: hunk, without: .removed, from: 1, numbered: false)
            return here.above.prefix(count) == now.above.prefix(count) && here.below.prefix(count) == now.below.prefix(count)
        }
        for count in [1, Self.around] {
            let near = all.filter { alike($0, count) }
            if near.count == 1 { return near[0] }
        }
        return nil
    }
}

// MARK: Where the lines are now

extension ChatLineNote {
    /// A file as it is now, its lines without the space around them, or why it can't be said.
    enum File: Sendable {
        case lines([ArraySlice<UInt8>])
        case missing
        /// It can't be read, is no text, or is larger than what the app looks through.
        case unread

        static let most = 20 << 20

        init(_ path: String) {
            let file = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
            guard file >= 0 else { self = [ENOENT, ENOTDIR].contains(errno) ? .missing : .unread; return }
            let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
            var info = stat()
            guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= Self.most,
                  let data = try? handle.read(upToCount: Self.most + 1) ?? Data(), data.count <= Self.most else { self = .unread; return }
            self.init(data)
        }
        init(_ data: Data) {
            guard !data.contains(0), String(data: data, encoding: .utf8) != nil else { self = .unread; return }
            var bytes = [UInt8](data)[...]
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
            if bytes.last == 0x0A { bytes = bytes.dropLast() } else if bytes.isEmpty { self = .lines([]); return }
            self = .lines(bytes.split(separator: 0x0A, omittingEmptySubsequences: false).map { File.bare($0) })
        }
        /// Without the space at both ends: a line that was only moved in or out is the same one.
        static func bare(_ line: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
            func blank(_ byte: UInt8) -> Bool { byte == 0x20 || (0x09 ... 0x0D).contains(byte) }
            guard let first = line.firstIndex(where: { !blank($0) }), let last = line.lastIndex(where: { !blank($0) }) else { return line.prefix(0) }
            return line[first ... last]
        }
        static func bare(_ text: String) -> ArraySlice<UInt8> { bare([UInt8](text.utf8)[...]) }
        /// A number for what a line says (FNV-1a), the same at every start of the app.
        static func mark(_ line: ArraySlice<UInt8>) -> UInt64 { line.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 } }
    }

    /// Where the lines are in the file: at one place, at none, or in several of which nothing says which.
    private enum Found { case at(Int), none, unsure }

    /// Looks the lines up by what they say, and where they are more than once by what stands beside them. The number that Review has
    /// is the one of the turn that made the change: it decides only between places that are alike in all of that.
    ///
    /// `back`: they were taken out, and are there again only between the same lines.
    private func find(_ lines: [String], _ beside: Beside, _ twins: inout [Twin]?, in all: [ArraySlice<UInt8>], back: Bool = false) -> Found {
        // A line that went to the model shortened may be another one that begins the same.
        if sent, more > 0 || lines.contains(where: Self.cut) { return .unsure }
        let wanted = lines.map { File.bare(sent ? Self.unguarded($0) : $0) }
        return find(wanted.count, beside, &twins, in: all, back: back) { line, index in
            line == wanted[index] || sent && !line.isEmpty && Self.plain(String(decoding: line, as: UTF8.self)).utf8.elementsEqual(wanted[index])
        }
    }
    private func find(_ count: Int, _ beside: Beside, _ twins: inout [Twin]?, in all: [ArraySlice<UInt8>], back: Bool = false, _ same: (ArraySlice<UInt8>, Int) -> Bool) -> Found {
        guard count > 0, count <= all.count else { return .none }
        let above = beside.above, below = beside.below, found = (0 ... all.count - count).filter { at in (0 ..< count).allSatisfy { same(all[at + $0], $0) } }
        guard !found.isEmpty else {
            if back { twins = [] }
            return .none
        }
        if Self.lacks("beside") { return .at(beside.number.map { $0 - 1 }.flatMap { found.contains($0) ? $0 : nil } ?? found[0]) }
        /// How many of the lines that stood above and below stand there, one after another.
        func alike(_ at: Int) -> Twin {
            let up = above.indices.prefix { at - 1 - $0 >= 0 && File.mark(all[at - 1 - $0]) == above[$0] }.count
            return Twin(above: up, below: below.indices.prefix { at + count + $0 < all.count && File.mark(all[at + count + $0]) == below[$0] }.count)
        }
        let near = found.map { (at: $0, beside: alike($0)) }, place = choose(near, beside, twins, back: back, says: { at in
            all[at ..< at + count].contains { $0.contains { $0 >= 0x80 || (0x30 ... 0x39).contains($0) || (0x61 ... 0x7A).contains($0 | 0x20) } }
        })
        if case .at(let at) = place { twins = Twin.nearest(near.filter { $0.at != at }.map(\.beside)) } else if back || twins == nil { twins = Twin.nearest(near.map(\.beside)) }
        return place
    }
    /// The one of the places that is the note's. `says`: whether its lines have a letter or a digit.
    private func choose(_ near: [(at: Int, beside: Twin)], _ beside: Beside, _ twins: [Twin]?, back: Bool, says: (Int) -> Bool) -> Found {
        let strict = !Self.lacks("twins"), full = Twin(above: beside.above.count, below: beside.below.count)
        let own = near.filter { one in !strict || twins?.allSatisfy { one.beside.above > $0.above || one.beside.below > $0.below } ?? true }
        if full != Twin(above: 0, below: 0) {
            let both = own.filter { $0.beside.above >= min(1, full.above) && $0.beside.below >= min(1, full.below) }, whole = near.filter { $0.beside == full }.map(\.at)
            // Review shows it as taken out: looked for the first time, it is back only with all that stood around it.
            if both.count == 1, !strict || !back || twins != nil || whole == [both[0].at] { return .at(both[0].at) }
            if both.count > 1, whole.count == 1 { return .at(whole[0]) }
            if whole.count > 1, let number = beside.number, whole.contains(number - 1) { return .at(number - 1) }
            if both.count > 1 || whole.count > 1 { return .unsure }
            // What stood right beside them was changed too: three lines in a row on the other side tell as well.
            let one = own.filter { max($0.beside.above, $0.beside.below) >= 3 }
            if !back, one.count == 1 { return .at(one[0].at) }
        }
        if back { return .none }
        // A bracket alone may be anybody's.
        guard near.count == 1, Self.lacks("bracket") || says(near[0].at) else { return .unsure }
        // Nothing that stood around it is left. It is still the one where there was no other, or, looked for the first time, at Review's number.
        let alone = twins.map(\.isEmpty) ?? beside.number.map { $0 - 1 == near[0].at } ?? (full == Twin(above: 0, below: 0))
        return alone || !strict ? .at(near[0].at) : .unsure
    }

    /// The place of the note's lines in the file as it is.
    func placed(in file: File) -> Place { looked(in: file).place }
    /// The note with that place, and with the others that have the same words.
    func looked(in file: File) -> ChatLineNote {
        var note = self
        note.place = note.look(in: file)
        return note
    }
    private mutating func look(in file: File) -> Place {
        var twins = twins, wasTwins = wasTwins
        defer { (self.twins, self.wasTwins) = (twins, wasTwins) }
        switch file {
        case .missing: return .deleted
        case .unread: return removed ? .removed(after: nil) : .unsure
        case .lines(let all):
            guard removed else {
                let own = lines.filter { !$0.removed }.map(\.text)
                switch find(own, now, &twins, in: all) {
                // Read back from a message, nothing tells it from another one but the number that it went with.
                case .at(let at): return !sent || place == .lines(at + 1, at + own.count) || Self.lacks("twins") ? .lines(at + 1, at + own.count) : .unsure
                case .none: return .gone
                case .unsure: return .unsure
                }
            }
            // Put back since, they are lines like any other.
            if let was, !Self.lacks("back"), case .at(let at) = find(lines.map(\.text), was, &wasTwins, in: all, back: true) { return .lines(at + 1, at + lines.count) }
            guard let before = now.above.first else {
                // Nothing stood over them: that is the file's start, if what came after them is still its first line.
                return now.number == 0 && now.below.first == all.first.map({ File.mark($0) }) ? .removed(after: 0) : .removed(after: nil)
            }
            let rest = Beside(above: Array(now.above.dropFirst()), below: now.below, number: now.number)
            if case .at(let at) = find(1, rest, &twins, in: all, { line, _ in File.mark(line) == before }) { return .removed(after: at + 1) }
            return .removed(after: nil)
        }
    }

    /// The notes with the places that their lines have now. Each file is read once. `moved`: where the chat moved a file that isn't
    /// where the note has it.
    @concurrent static func looked(_ notes: [ChatLineNote], folder: String, moved: [String: String] = [:]) async -> [ChatLineNote] {
        var files: [String: File] = [:]
        return notes.map { note in
            var note = note
            func read() -> File {
                let path = ChatRevert.url(note.path, folder: folder).path
                if let file = files[path] { return file }
                let file = File(path)
                files[path] = file
                return file
            }
            var file = read()
            if case .missing = file, let now = moved[ChatRevert.url(note.path, folder: folder).path], now != note.path {
                note.path = now
                file = read()
            }
            return note.looked(in: file)
        }
    }
}

// MARK: What the model gets

extension ChatLineNote {
    /// The note as it stands in the message.
    func told(_ folder: String) -> String {
        let own = words.components(separatedBy: "\n").map { $0.isEmpty ? "" : "  " + $0 }
        return (["[My note on " + head(folder) + "]"] + quoted(folder).map { "    " + $0 } + own).joined(separator: "\n")
    }
    /// The notes, then the rest of what the person wrote.
    static func told(_ notes: [ChatLineNote], _ text: String, folder: String) -> String {
        (notes.map { $0.told(folder) } + [text]).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// Where it is: "src/cart.ts, line 39".
    private func head(_ folder: String) -> String {
        // One read back is as it went, from the chat's folder.
        let file = Self.named(path.hasPrefix("/") || path.hasPrefix("~") ? ChatRevert.relative(path, folder: folder) : path), lines = count == 1 ? "a line" : "\(count) lines"
        switch place {
        case .lines(let first, let last): return file + (first == last ? ", line \(first)" : ", lines \(first) to \(last)")
        case .removed(let after): return lines + " removed from " + file + (after.map { $0 == 0 ? ", at its start" : ", after line \($0)" } ?? "")
        case .deleted: return lines + " of the deleted file " + file
        case .gone: return lines + " no longer in " + file
        case .unsure: return lines + " in " + file
        }
    }
    /// A path that would not read as one there stands between backquotes, as in the app's other lines (`ChatUndo.list`).
    private static func named(_ path: String) -> String {
        let listed = ChatUndo.list([path])
        guard listed == path, path.hasPrefix("@") || path.contains(" @") || path.contains("]") || path.prefixMatch(of: #/(a line|[0-9]+ lines) /#) != nil else { return listed }
        return "`" + path + "`"
    }

    /// The lines as they go: the first few, without what all of them are moved in by. `folder`: the one the harness works in.
    func quoted(_ folder: String) -> [String] {
        let shown = lines.prefix(Self.quotes), texts = shown.map(\.text), left = sent ? 0 : Self.shared(texts), mixed = !removed && lines.contains(where: \.removed)
        var all = shown.map { (mixed && $0.removed ? Self.gone : "") + Self.quote(Self.guarded(sent ? $0.text : Self.plain(String($0.text.unicodeScalars.dropFirst(left))), folder)) }
        let rest = count - shown.count
        if rest > 0 { all.append("and \(rest) more line" + (rest == 1 ? "" : "s")) }
        return all
    }
    private static let gone = "(removed) ", empty = "(an empty line)"
    /// How many blanks at their start all lines share that have anything else.
    private static func shared(_ texts: [String]) -> Int {
        var common: [Unicode.Scalar]?
        for text in texts {
            let blank = Array(text.unicodeScalars.prefix { $0 == " " || $0 == "\t" })
            guard text.unicodeScalars.contains(where: { !$0.properties.isWhitespace }) else { continue }
            common = common.map { was in Array(zip(was, blank).prefix { $0 == $1 }.map(\.0)) } ?? blank
        }
        return common?.count ?? 0
    }
    /// The line's text for the model: characters that don't show are blanks, and a very long one is cut.
    static func plain(_ text: String) -> String {
        var out = String.UnicodeScalarView(), count = 0, cut = false
        for letter in text {
            let scalars = letter.unicodeScalars
            guard count + scalars.count <= longest else { cut = true; break }
            count += scalars.count
            for scalar in scalars {
                var one = scalar
                switch scalar.properties.generalCategory {
                // What joins letters in Persian and in some emoji stays.
                case .control where scalar != "\t", .format where scalar.value != 0x200C && scalar.value != 0x200D, .lineSeparator, .paragraphSeparator: if !lacks("blanks") { one = " " }
                default: break
                }
                out.append(one)
            }
        }
        while let last = out.last, last.properties.isWhitespace { out.removeLast() }
        return String(out) + (cut ? "…" : "")
    }
    /// The text with another sign for each @ that a harness would take for the name of a file to read, as where an element is pointed at
    /// (`BrowserPick`): one after a blank, whatever follows it (Claude Code, which has more names than files), and any other that isn't
    /// within a word and has the name of something that is there after it (Mistral Vibe, Oh My Pi). The rest stay: `@State` is code.
    static func guarded(_ text: String, _ folder: String) -> String {
        guard text.contains("@"), !lacks("at") else { return text }
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            // The backquote stands before the first.
            let before = index > 0 ? scalars[index - 1] : "`", within = before.properties.isAlphabetic || before.properties.numericType != nil || before == "_"
            out.append(scalar == "@" && (before.properties.isWhitespace || !within && names(scalars[(index + 1)...], folder)) ? "＠" : scalar)
        }
        return String(out)
    }
    static func unguarded(_ text: String) -> String { text.replacingOccurrences(of: "＠", with: "@") }
    /// Whether what follows an @ is the name of a file or folder: all that is in quotation marks, or what stands before the next blank, as
    /// far as a name may go. Harnesses end one at other signs, so each place is tried where the letters of a path stop.
    private static func names(_ rest: ArraySlice<Unicode.Scalar>, _ folder: String) -> Bool {
        func there(_ name: ArraySlice<Unicode.Scalar>) -> Bool { !name.isEmpty && FileManager.default.fileExists(atPath: ChatRevert.url(String(String.UnicodeScalarView(name)), folder: folder).path) }
        let quotes: [Unicode.Scalar] = ["\"", "'", "`"]
        if let first = rest.first, quotes.contains(first) { return there(rest.dropFirst().prefix { $0 != first }) }
        let name = rest.prefix { !$0.properties.isWhitespace && !quotes.contains($0) }.prefix(1_024)
        func goes(_ index: Int) -> Bool {
            guard name.indices.contains(index) else { return false }
            let one = name[index]
            return one.properties.isAlphabetic || one.properties.numericType != nil || one.properties.generalCategory == .nonspacingMark || "_-/\\~".unicodeScalars.contains(one) || one == "." && goes(index + 1)
        }
        return name.indices.contains { !goes($0 + 1) && there(name[...$0]) }
    }
    /// Whether a line that was sent was cut there.
    private static func cut(_ text: String) -> Bool { text.hasSuffix("…") && text.unicodeScalars.count > longest / 2 }
    /// Between backquotes: one more of them than stand in a row in the line, and a blank on each side where the line begins or ends with one.
    private static func quote(_ text: String) -> String {
        guard !text.isEmpty else { return empty }
        if lacks("fence") { return "`" + text + "`" }
        var most = 0, row = 0
        for byte in text.utf8 { row = byte == 0x60 ? row + 1 : 0; most = max(most, row) }
        let fence = String(repeating: "`", count: most + 1), room = text.unicodeScalars.first == "`" || text.unicodeScalars.last == "`" ? " " : ""
        return fence + room + text + room + fence
    }
}

// MARK: Read back

extension ChatLineNote {
    /// The notes at the start of a message, and what comes after them. A message that only looks like one is left as it is.
    static func parted(_ text: String) -> (notes: [ChatLineNote], text: String) {
        guard text.hasPrefix("[My note ") else { return ([], text) }
        var lines = text.components(separatedBy: "\n")[...], notes: [ChatLineNote] = []
        while let note = read(&lines) {
            notes.append(note)
            lines = lines.drop(while: \.isEmpty)
        }
        return (notes, notes.isEmpty ? text : lines.joined(separator: "\n"))
    }
    private static func read(_ lines: inout ArraySlice<String>) -> ChatLineNote? {
        guard let first = lines.first, var note = heading(first) else { return nil }
        var rest = lines.dropFirst(), more = false
        while !more, let line = rest.first.flatMap({ behind(4, $0) }) {
            if let count = line.wholeMatch(of: /and ([0-9]{1,7}) more lines?/).flatMap({ Int($0.1) }), !note.lines.isEmpty { (note.more, more) = (count, true) } else {
                let gone = line.hasPrefix(Self.gone)
                guard let own = unquoted(gone ? String(line.dropFirst(Self.gone.count)) : line) else { return nil }
                note.lines.append(Line(text: own, removed: gone || note.removedAll))
            }
            rest = rest.dropFirst()
        }
        guard !note.lines.isEmpty, let begins = rest.first, behind(2, begins) != nil, behind(3, begins) == nil else { return nil }
        var words: [String] = []
        // An empty line is the note's own where the person's words go on after it.
        while let line = rest.first, let next = rest.first(where: { !$0.isEmpty }), behind(2, next) != nil {
            words.append(behind(2, line) ?? "")
            rest = rest.dropFirst()
        }
        note.words = words.joined(separator: "\n")
        note.sent = true
        lines = rest
        return note
    }
    /// What stands behind so many blanks. By bytes: a mark at the start of a line joins the blank before it.
    private static func behind(_ blanks: Int, _ line: String) -> String? {
        let bytes = line.utf8
        return bytes.count >= blanks && bytes.prefix(blanks).allSatisfy { $0 == 0x20 } ? String(line.unicodeScalars.dropFirst(blanks)) : nil
    }
    /// All of its lines were taken out, as its first line says.
    private var removedAll: Bool { if case .removed = place { true } else { false } }

    /// "[My note on src/cart.ts, line 39]". Also with which of several it is, should a model need to hear that.
    private static func heading(_ line: String) -> ChatLineNote? {
        guard line.hasSuffix("]"), let start = line.prefixMatch(of: #/\[My note (?:[0-9]+ of [0-9]+ )?on /#) else { return nil }
        let said = String(line[start.range.upperBound...].dropLast())
        func file(_ text: Substring) -> String? {
            let quoted = text.hasPrefix("`") && text.hasSuffix("`") && text.count > 2, path = quoted ? String(text.dropFirst().dropLast()) : String(text)
            return path.isEmpty || path.contains("`") || !quoted && named(path) != path ? nil : path
        }
        func note(_ path: Substring, _ place: Place) -> ChatLineNote? { file(path).map { ChatLineNote(path: $0, lines: [], place: place) } }
        if let match = said.prefixMatch(of: #/(?:a line|[0-9]+ lines) /#) {
            let rest = said[match.range.upperBound...]
            for (word, place) in [("removed from ", Place.removed(after: nil)), ("of the deleted file ", .deleted), ("no longer in ", .gone), ("in ", .unsure)] where rest.hasPrefix(word) {
                var path = rest.dropFirst(word.count), place = place
                if case .removed = place {
                    if path.hasSuffix(", at its start") { (path, place) = (path.dropLast(14), .removed(after: 0)) } else if let end = path.firstMatch(of: /, after line ([0-9]{1,9})$/), let line = Int(end.1) {
                        (path, place) = (path[..<end.range.lowerBound], .removed(after: line))
                    }
                }
                if let found = note(path, place) { return found }
            }
        }
        if let end = said.firstMatch(of: /, line ([0-9]{1,9})$/), let line = Int(end.1) { return note(said[..<end.range.lowerBound], .lines(line, line)) }
        if let end = said.firstMatch(of: /, lines ([0-9]{1,9}) to ([0-9]{1,9})$/), let first = Int(end.1), let last = Int(end.2), first <= last { return note(said[..<end.range.lowerBound], .lines(first, last)) }
        return nil
    }
    private static func unquoted(_ line: String) -> String? {
        if line == empty { return "" }
        // By scalars: a mark at the line's start joins the sign before it.
        let signs = line.unicodeScalars, fence = signs.prefix { $0 == "`" }.count
        guard fence > 0, signs.count > 2 * fence else { return nil }
        var own = signs.dropFirst(fence).dropLast(fence)
        // Only what `quote` put there ends with a blank.
        if own.first == " ", own.last == " ", own.count > 2 { own = own.dropFirst().dropLast() }
        return quote(String(own)) == line ? String(own) : nil
    }
}

// MARK: What the person sees of it

extension ChatLineNote {
    /// The chip's name: "cart.ts:39", "cart.ts, removed line". The name alone where the number isn't sure.
    var title: String {
        switch place {
        case .lines(let first, let last): name + (first == last ? ":\(first)" : ":\(first)–\(last)")
        case .removed: name + (count == 1 ? ", removed line" : ", \(count) removed lines")
        case .deleted: name + ", deleted"
        case .gone: name + (count == 1 ? ", line gone" : ", lines gone")
        case .unsure: name
        }
    }
    /// The same for VoiceOver: "cart.ts, line 39".
    var spoken: String {
        switch place {
        case .lines(let first, let last): name + (first == last ? ", line \(first)" : ", lines \(first) to \(last)")
        default: title
        }
    }
    /// Why there is no number, if there is none.
    func unplaced(_ harness: String) -> String? {
        let one = count == 1
        switch place {
        case .lines, .removed(after: .some): return nil
        case .removed: return "Where \(one ? "it" : "they") stood isn’t sure any more. \(harness) gets \(one ? "its" : "their") text without a number."
        case .deleted: return "The file isn’t there any more. \(harness) gets \(one ? "the line’s" : "the lines’") text without a number."
        case .gone: return "\(one ? "This line isn’t" : "These lines aren’t all") in the file any more. \(harness) gets \(one ? "its" : "their") text without a number."
        case .unsure: return "Which \(one ? "line" : "lines") of the file \(one ? "this is" : "these are") isn’t sure. \(harness) gets \(one ? "its" : "their") text without a number."
        }
    }
    /// All of it, over its chip: the file, the lines, the words.
    func details(_ folder: String, harness: String) -> String {
        let shown = lines.prefix(Self.quotes).map { ($0.removed ? "− " : "") + ChatMarks.shown(String($0.text.prefix(Self.longest))) }
        return ([ChatRevert.relative(path, folder: folder), unplaced(harness)].compactMap(\.self) + shown + ["", words]).joined(separator: "\n")
    }
}

// MARK: On the composer, and on its way

/// The field that is open on lines in Review.
struct ChatNoting: Equatable {
    /// The note it will be, or the one that waits already and is written again.
    var note: ChatLineNote
    var again = false
    /// What is in the field.
    var words = ""
    /// It is over the note's chip, and not in Review.
    var chip = false
    /// How often the field that is open was asked for again: it takes the keyboard anew.
    var asks = 0
}

extension ChatLineNote {
    static let full = "A message takes at most \(most) notes."
    /// "2 notes go with your next message".
    static func going(_ count: Int, short: Bool = false) -> String {
        (count == 1 ? "1 note" : "\(count) notes") + (short ? "" : (count == 1 ? " goes" : " go") + " with your next message")
    }
    /// What the person wrote of a message whose notes are still beside it.
    static func asked(_ text: String, _ files: [ChatAttachment]) -> String { (files.compactMap(\.note).map(\.words) + [text]).filter { !$0.isEmpty }.joined(separator: "\n\n") }
    /// The same of a message as it went, wherever in it notes stand: without their places, which are those of that moment, and the lines.
    static func asked(in said: String) -> String {
        guard said.contains("[My note ") else { return said }
        var lines = said.components(separatedBy: "\n")[...], words: [String] = []
        while let first = lines.first {
            if first.hasPrefix("[My note "), let note = read(&lines) { words.append(note.words) } else {
                words.append(first)
                lines = lines.dropFirst()
            }
        }
        return words.joined(separator: "\n")
    }

    /// About how many bytes it takes in the kept list.
    var size: Int { 200 + path.utf8.count + words.utf8.count + [now, was ?? Beside()].reduce(0) { $0 + 24 * ($1.above.count + $1.below.count) } + 30 * ((twins ?? []).count + (wasTwins ?? []).count) + lines.reduce(0) { $0 + $1.text.utf8.count + 30 } }
    /// The same note with no more of its lines than the model gets. Where they are can't be told by that.
    var short: ChatLineNote {
        var short = self
        let texts = lines.prefix(Self.quotes), left = Self.shared(texts.map(\.text))
        short.lines = sent ? Array(texts) : texts.map { Line(text: Self.plain(String($0.text.unicodeScalars.dropFirst(left))), removed: $0.removed) }
        short.more = count - texts.count
        (short.sent, short.now, short.was, short.part, short.row, short.place) = (true, Beside(), nil, nil, nil, removed ? .removed(after: nil) : .unsure)
        (short.twins, short.wasTwins) = (nil, nil)
        return short
    }
    /// With no more words than are kept of a draft.
    var mended: ChatLineNote {
        guard words.count > KeptComposer.longest else { return self }
        var whole = self
        whole.words = String(words.prefix(KeptComposer.longest))
        return whole
    }
    /// With as many of its words as go into so many bytes. Nil where none do.
    func cut(to room: Int) -> ChatLineNote? {
        var one = self
        one.words = KeptComposer.prefix(words, bytes: max(0, room - size + words.utf8.count))
        return one.words.isEmpty ? nil : one
    }
    /// Whether the app could have written it.
    var sound: Bool { !path.isEmpty && path.count < 4096 && !lines.isEmpty && lines.count <= 100_000 && (0 ... 10_000_000).contains(more) && !words.isEmpty && words.count <= KeptComposer.longest }
}

extension ChatSessionController {
    /// The notes that wait on the composer, in the order they were written.
    var notes: [ChatLineNote] { attachments.compactMap(\.note) }
    /// What is on the composer with what is in an open field, as a note.
    var noted: [ChatAttachment] {
        guard var note = noting?.note, let words = (noting?.words).map(ChatLineNote.tidy), !words.isEmpty else { return attachments }
        note.words = words
        guard noting?.again == true else { return attachments + [ChatAttachment(note)] }
        return attachments.map { $0.note?.id == note.id ? ChatAttachment(note) : $0 }
    }

    /// What goes of a message: its notes in front of its words, each with the place its lines have at this moment.
    func outgoing(_ text: String, _ files: [ChatAttachment]) async -> (text: String, files: [ChatAttachment]) {
        var files = files
        if files.contains(where: { $0.kind == .note }), !ChatLineNote.lacks("look") {
            let looked = await looked(files.compactMap(\.note))
            files = files.filter { $0.kind != .note } + looked.map { ChatAttachment($0) }
        }
        let message = Self.outgoing(text, files, folder: folder)
        return (message.text, message.attachments)
    }
    static func outgoing(_ text: String, _ files: [ChatAttachment], folder: String) -> ChatUserMessage {
        ChatUserMessage(text: ChatLineNote.told(files.compactMap(\.note), text, folder: folder), attachments: files.filter { $0.kind != .note })
    }
    private func looked(_ notes: [ChatLineNote]) async -> [ChatLineNote] {
        // A file that a command moved is named by where it is now.
        let moved = Dictionary(allChanges.files.compactMap { file in file.file.oldPath.map { (ChatRevert.url($0, folder: folder).path, file.file.path) } }) { $1 }
        return await ChatLineNote.looked(notes, folder: folder, moved: moved)
    }
    /// Looks up where the lines of the notes on the composer are now: the chips say what the model would get.
    func lookUpNotes() async {
        let mine = notes
        guard !mine.isEmpty else { return }
        for note in await looked(mine) {
            guard let index = attachments.firstIndex(where: { $0.note?.id == note.id }), var own = attachments[index].note else { continue }
            (own.place, own.path, own.twins, own.wasTwins) = (note.place, note.path, note.twins, note.wasTwins)
            if own != attachments[index].note { attachments[index].note = own }
        }
    }

    // MARK: The field

    /// Opens the field on lines of a part of a file. What is written in another one is a note first. Lines that have a note have that
    /// one in it.
    func note(on note: ChatLineNote) {
        if let open = noting, !open.again, open.note.path == note.path, open.note.lines == note.lines, open.note.now == note.now { return }
        guard keepNoting() else { return }
        if let mine = notes.first(where: { $0.path == note.path && $0.lines == note.lines && $0.now == note.now }) { return write(mine.id) }
        noting = ChatNoting(note: note)
        // The other places with the same words are counted while the line is there, before a Revert takes it out.
        Task {
            guard let seen = await looked([note]).first, noting?.note.id == note.id, noting?.again == false else { return }
            noting?.note.twins = seen.twins
            noting?.note.wasTwins = seen.wasTwins
        }
    }
    /// Opens the field on a note that waits: in Review, or over its chip.
    func write(_ note: UUID, chip: Bool = false) {
        guard noting?.note.id != note, keepNoting(), let mine = notes.first(where: { $0.id == note }) else { return }
        noting = ChatNoting(note: mine, again: true, words: mine.words, chip: chip)
    }
    /// The field goes if nothing was written in it since it opened: a second click wanted a word.
    func leaveNoting() { ChatNoteEarly.settle(); if let open = noting, open.words == (open.again ? open.note.words : "") { noting = nil } }
    /// Return in the field, and all that closes it but Escape: its words are a note, and without any it is none. False where the
    /// message takes no more: the field keeps them.
    @discardableResult func keepNoting() -> Bool {
        ChatNoteEarly.settle()
        guard let open = noting else { return true }
        let words = ChatLineNote.tidy(open.words)
        if open.again {
            noting = nil
            var note = open.note
            note.words = words
            if words.isEmpty { detach(ChatAttachment(note).id) } else if let index = attachments.firstIndex(where: { $0.note?.id == note.id }) { attachments[index].note?.words = words } else {
                // Its message has gone meanwhile: what was written stays.
                add([ChatAttachment(note)])
            }
            return true
        }
        guard !words.isEmpty else { noting = nil; return true }
        guard notes.count < ChatLineNote.most else { attachmentNote = ChatLineNote.full; return false }
        var note = open.note
        note.words = words
        noting = nil
        add([ChatAttachment(note)])
        Task { await lookUpNotes() }
        return true
    }
}
