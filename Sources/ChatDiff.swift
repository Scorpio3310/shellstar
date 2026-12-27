import Foundation

/// What a change does to one file, as hunks of lines, for the Chat view's tool cards and a turn's list of changes.
/// It is made from a harness's edit (the text it replaces and the text it puts there, or a file it writes) or read
/// from a unified diff, as git and Codex write them.
struct DiffModel: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case context, added, removed }
        var kind: Kind
        var text: String
        /// The line ended as Windows ends lines, "\r\n", in the text the change was made from. A harness that gives
        /// its lines one by one does not say.
        var windows = false

        init(kind: Kind, text: String, windows: Bool = false) {
            self.kind = kind; self.text = text; self.windows = windows
        }
        /// A line of a text as `split` gives it.
        init(kind: Kind, _ line: Substring) {
            self.init(kind: kind, text: String(line), windows: DiffModel.windows(line))
        }
    }
    /// A run of changed lines with some unchanged ones around them.
    struct Hunk: Equatable, Sendable {
        /// Where it begins in the old file and in the new one, counted from 1. A side without lines here says the line
        /// before, as a unified diff does: 0 for a file that is new.
        var oldStart: Int
        var newStart: Int
        var lines: [Line]
        var oldCount: Int { lines.count(where: { $0.kind != .added }) }
        var newCount: Int { lines.count(where: { $0.kind != .removed }) }
    }
    /// The file, as the harness or the diff names it.
    var path: String
    /// Where the file was before, when the change moved it.
    var oldPath: String?
    var hunks: [Hunk] = []
    /// The file was not there before. Only when that is known: the harness says so, or the file was not there as the
    /// change began.
    var created = false
    var deleted = false
    /// The whole file was written over, and what it held before is not known: every line shows as new, and the file
    /// cannot be put back as it was. Never with `created`.
    var overwritten = false
    /// The file is not text, and only that it changed is known.
    var binary = false
    /// Whether the line numbers are the file's. An edit seen without its file is counted from its own first line.
    var numbered = true
    /// What stands where its lines would, when it has none to show: why there are none, or that they are being read. Its
    /// numbers are in `counted` then.
    var words: String?
    var counted: Counted?
    /// Its parts can be taken back one by one. Else it is only taken back whole.
    var parts = true
    /// Why it can't be taken back at all.
    var stays: String?

    var added: Int { counted?.added ?? hunks.reduce(0) { $0 + $1.lines.count(where: { $0.kind == .added }) } }
    var removed: Int { counted?.removed ?? hunks.reduce(0) { $0 + $1.lines.count(where: { $0.kind == .removed }) } }

    /// How many unchanged lines stand around a change.
    static let context = 3
    /// The most pairs of lines that are compared to find the smallest change. Beyond that the old lines go and the
    /// new ones come as two blocks, which is still right, only longer.
    static let comparisons = 1_000_000

    /// An edit that puts `new` where `old` was, as Claude Code's Edit tool makes one. `line` is where `old` begins in
    /// the file, when that is known.
    static func replacing(_ old: String, with new: String, path: String, line: Int? = nil) -> DiffModel {
        let start = max(line ?? 1, 1)
        let lines = compare(split(old), split(new))
        return DiffModel(path: path, hunks: hunks(lines, oldStart: start, newStart: start), numbered: line != nil)
    }
    /// A whole file written. `previous` is what it held before, when known. Without it every line is new, and
    /// `existed` says whether the file was there: one that was not is new (`created`); one that was, or one nobody knows
    /// of (nil), was written over (`overwritten`). The default is for a caller that knows the file is new.
    static func writing(_ content: String, path: String, previous: String? = nil, existed: Bool? = false) -> DiffModel {
        let lines = compare(split(previous ?? ""), split(content))
        return DiffModel(path: path, hunks: hunks(lines, oldStart: 1, newStart: 1), created: previous == nil && existed == false,
                         overwritten: previous == nil && existed != false)
    }

    /// Whether this is a file written whole over nobody knows what, or over nothing, and `seen` the very same write, made by one who
    /// saw what was there: each line that `seen` has of the new file stands here in its place. Said again, a new file reads as one
    /// that was there and empty.
    func knownBetter(by seen: DiffModel) -> Bool {
        let bare = seen.created && !created && !hunks.contains { $0.lines.contains { $0.kind == .removed } }
        guard overwritten || bare, !seen.overwritten, !seen.deleted, !seen.binary, seen.numbered, seen.path == path else { return false }
        let whole = hunks.flatMap(\.lines).filter { $0.kind != .removed }.map(\.text)
        if seen.created, seen.added != whole.count { return false }
        return seen.hunks.allSatisfy { hunk in
            let lines = hunk.lines.filter { $0.kind != .removed }.map(\.text), start = max(hunk.newStart, 1) - 1
            return lines.isEmpty || start + lines.count <= whole.count && lines == Array(whole[start ..< start + lines.count])
        }
    }

    /// Text as lines, without their ends. The break at the end of the last one does not make another. "\r\n" is one
    /// character in Swift, and not "\n": a file with Windows line ends, or with some, has its lines too.
    static func split(_ text: String) -> [Substring] {
        guard let last = text.last else { return [] }
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: breaks)
        if breaks(last) { lines.removeLast() }
        return lines
    }
    /// Whether a character ends a line.
    static func breaks(_ character: Character) -> Bool { character == "\n" || character == "\r\n" }
    /// Whether a line that `split` gave ends as Windows ends lines, as the text it is of has it.
    static func windows(_ line: Substring) -> Bool {
        line.endIndex < line.base.endIndex && line.base[line.endIndex] == "\r\n"
    }

    /// The fewest lines that turn `old` into `new`: what both start and end with stays, and the rest is compared line
    /// by line for the longest common part.
    static func compare(_ old: [Substring], _ new: [Substring]) -> [Line] {
        var head = 0
        while head < old.count, head < new.count, old[head] == new[head] { head += 1 }
        var tail = 0
        while tail < old.count - head, tail < new.count - head, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        let a = Array(old[head ..< old.count - tail]), b = Array(new[head ..< new.count - tail])
        var lines = old[..<head].map { Line(kind: .context, $0) }
        if a.isEmpty || b.isEmpty || a.count * b.count > comparisons {
            lines += a.map { Line(kind: .removed, $0) } + b.map { Line(kind: .added, $0) }
        } else {
            lines += common(a, b)
        }
        lines += old[(old.count - tail)...].map { Line(kind: .context, $0) }
        return lines
    }
    /// The longest common subsequence, by the table of its lengths from the end. Removed lines come before added ones.
    private static func common(_ a: [Substring], _ b: [Substring]) -> [Line] {
        let width = b.count + 1
        var table = [Int32](repeating: 0, count: (a.count + 1) * width)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i * width + j] = a[i] == b[j] ? table[(i + 1) * width + j + 1] + 1
                    : max(table[(i + 1) * width + j], table[i * width + j + 1])
            }
        }
        var lines: [Line] = [], i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i] == b[j] {
                lines.append(Line(kind: .context, a[i])); i += 1; j += 1
            } else if i < a.count, j == b.count || table[(i + 1) * width + j] >= table[i * width + j + 1] {
                lines.append(Line(kind: .removed, a[i])); i += 1
            } else {
                lines.append(Line(kind: .added, b[j])); j += 1
            }
        }
        return lines
    }

    /// The lines of a whole comparison as hunks, each change with `context` unchanged lines around it. Changes that
    /// close together share a hunk.
    static func hunks(_ lines: [Line], oldStart: Int, newStart: Int, context: Int = context) -> [Hunk] {
        var numbers: [(old: Int, new: Int)] = [], old = oldStart, new = newStart
        for line in lines {
            numbers.append((old, new))
            if line.kind != .added { old += 1 }
            if line.kind != .removed { new += 1 }
        }
        let changed = lines.indices.filter { lines[$0].kind != .context }
        guard let first = changed.first else { return [] }
        var result: [Hunk] = []
        func add(_ range: Range<Int>) {
            var hunk = Hunk(oldStart: numbers[range.lowerBound].old, newStart: numbers[range.lowerBound].new, lines: Array(lines[range]))
            if hunk.oldCount == 0 { hunk.oldStart -= 1 }
            if hunk.newCount == 0 { hunk.newStart -= 1 }
            result.append(hunk)
        }
        var start = max(first - context, 0), end = min(first + context + 1, lines.count)
        for index in changed.dropFirst() {
            if index - context <= end {
                end = min(index + context + 1, lines.count)
            } else {
                add(start ..< end)
                start = index - context
                end = min(index + context + 1, lines.count)
            }
        }
        add(start ..< end)
        return result
    }

    /// A unified diff, one model for each file in it. Hunks without a file's header are taken as `path`'s, as Codex
    /// gives a file change's own hunks. Lines that are not part of a diff are passed over, so text that is cut off or
    /// not a diff at all gives what could be read of it, or nothing.
    static func parse(_ text: String, path: String? = nil) -> [DiffModel] {
        var files: [DiffModel] = [], file: DiffModel?, hunk: Hunk?
        // What the hunk's header says is still to come of each side. A line inside a hunk can look like a header.
        var oldLeft = 0, newLeft = 0
        func closeHunk() {
            if let done = hunk { file?.hunks.append(done) }
            hunk = nil
            oldLeft = 0; newLeft = 0
        }
        func closeFile() {
            closeHunk()
            if let done = file { files.append(done) }
            file = nil
        }
        // The break at the end of the last line does not make an empty line, which a hunk that was cut would take.
        for row in split(text) {
            // Cut in the middle of a Windows line end.
            let line = row.hasSuffix("\r") ? row.dropLast() : row
            if hunk != nil, oldLeft > 0 || newLeft > 0 {
                // Some tools leave the space off an empty unchanged line.
                let mark = line.first ?? " ", rest = String(line.dropFirst()), windows = windows(row)
                switch mark {
                case " " where oldLeft > 0 && newLeft > 0:
                    hunk?.lines.append(Line(kind: .context, text: rest, windows: windows)); oldLeft -= 1; newLeft -= 1; continue
                case "-" where oldLeft > 0:
                    hunk?.lines.append(Line(kind: .removed, text: rest, windows: windows)); oldLeft -= 1; continue
                case "+" where newLeft > 0:
                    hunk?.lines.append(Line(kind: .added, text: rest, windows: windows)); newLeft -= 1; continue
                case "\\": continue
                default: closeHunk()
                }
            }
            if line.hasPrefix("diff --git ") {
                closeFile()
                file = DiffModel(path: gitPath(String(line.dropFirst("diff --git ".count))))
            } else if line.hasPrefix("--- ") {
                // A header without "diff --git" begins a file of its own, as `diff -u` writes it.
                if file == nil || !(file?.hunks.isEmpty ?? true) || hunk != nil { closeFile(); file = DiffModel(path: "") }
                let name = headerPath(line.dropFirst(4))
                if name == nil { file?.created = true } else { file?.oldPath = name }
            } else if line.hasPrefix("+++ ") {
                if file == nil { file = DiffModel(path: "") }
                if let name = headerPath(line.dropFirst(4)) { file?.path = name } else { file?.deleted = true }
            } else if line.hasPrefix("@@ "), let header = range(line) {
                closeHunk()
                if file == nil { file = DiffModel(path: path ?? "") }
                hunk = Hunk(oldStart: header.oldStart, newStart: header.newStart, lines: [])
                oldLeft = header.old; newLeft = header.new
            } else if line.hasPrefix("new file mode") {
                file?.created = true
            } else if line.hasPrefix("deleted file mode") {
                file?.deleted = true
            } else if line.hasPrefix("rename from ") {
                file?.oldPath = String(line.dropFirst("rename from ".count))
            } else if line.hasPrefix("rename to ") {
                file?.path = String(line.dropFirst("rename to ".count))
            } else if line.hasPrefix("Binary files ") || line == "GIT binary patch" {
                file?.binary = true
            }
        }
        closeFile()
        // The old name is kept only when the file moved.
        return files.map { file in
            var file = file
            if file.path.isEmpty, let old = file.oldPath { file.path = old }
            if file.oldPath == file.path || file.created || file.deleted { file.oldPath = nil }
            return file
        }
    }
    /// The name in a "---" or "+++" line, without git's "a/" and "b/" and without a date after a tab. Nil for
    /// /dev/null, the side of a file that is new or gone.
    private static func headerPath(_ text: Substring) -> String? {
        let name = text.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        if name == "/dev/null" { return nil }
        return name.hasPrefix("a/") || name.hasPrefix("b/") ? String(name.dropFirst(2)) : name
    }
    /// The new name in "a/x b/x". A name with a space in it is told apart by being the same on both sides.
    private static func gitPath(_ text: String) -> String {
        guard text.hasPrefix("a/") else { return text }
        let rest = text.dropFirst(2)
        var cut = rest.startIndex
        while let found = rest[cut...].range(of: " b/") {
            if rest[..<found.lowerBound] == rest[found.upperBound...] { return String(rest[found.upperBound...]) }
            cut = found.upperBound
        }
        return rest.range(of: " b/").map { String(rest[$0.upperBound...]) } ?? String(rest)
    }
    /// "@@ -1,3 +1,4 @@ section": where the hunk begins on each side and how many lines it has there. A count that is
    /// left out is 1.
    private static func range(_ line: Substring) -> (oldStart: Int, old: Int, newStart: Int, new: Int)? {
        let words = line.split(separator: " ")
        guard words.count >= 4, words[0] == "@@", words[3] == "@@" || words[3].hasPrefix("@@"),
              words[1].hasPrefix("-"), words[2].hasPrefix("+") else { return nil }
        func side(_ word: Substring) -> (Int, Int)? {
            let parts = word.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
            guard let start = Int(parts[0]), start >= 0 else { return nil }
            guard parts.count > 1 else { return (start, 1) }
            guard parts.count == 2, let count = Int(parts[1]), count >= 0 else { return nil }
            return (start, count)
        }
        guard let old = side(words[1]), let new = side(words[2]) else { return nil }
        return (old.0, old.1, new.0, new.1)
    }
}
