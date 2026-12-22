import Foundation

// Whether a file at a turn's end is what the harness said it made of it. The harness says its edits, and the pictures
// have the file before the turn and after it: what the edits make of the one has to be the other. When it isn't,
// somebody else changed the file during the turn too, the person or a command, and Undo asks before it takes that back.

/// The text of the files that a harness said it edited, before a turn and after it.
struct UndoTexts: Equatable, Sendable {
    enum Side: Equatable, Sendable {
        case text(Data)
        case absent
        /// Not to be compared: too large, a link, never copied, or with other permissions than it had.
        case other
    }
    /// The files that the paths the harness said mean, by the name that tells them apart on this volume.
    var names: [String: UndoPath] = [:]
    var before: [UndoPath: Side] = [:]
    var after: [UndoPath: Side] = [:]
    /// The volume takes names that differ only in their letters' case for one.
    var folds = false
    /// The largest file whose edits are gone through.
    static let most = 1 << 20

    func key(_ path: UndoPath) -> UndoPath { folds ? path.folded : path }
}

enum UndoEdits {
    /// The files that are at the turn's end just as the harness's edits leave them. An edit does not always say where it
    /// was made: each place where it can have been is tried, and the file at the end says whether one of them is right.
    static func explained(_ edits: [DiffModel], _ texts: UndoTexts) -> Set<UndoPath> {
        var sure = explained(edits, texts, tab: nil)
        // A harness may write the tabs that a line begins with as spaces in the change it says.
        let tabs = texts.after.values.contains { if case .text(let text) = $0 { text.contains(0x09) } else { false } }
        if tabs, sure.count < Set(texts.names.values).count {
            for spaces in [2, 4, 8] { sure.formUnion(explained(edits, texts, tab: spaces)) }
        }
        return sure
    }

    private typealias Text = [UInt8]
    private enum State {
        /// What the file may hold by now: more than one when an edit fits in more than one place.
        case texts([Text])
        case absent
        case unknown
    }
    /// How many of them are followed.
    private static let most = 64

    private static func explained(_ edits: [DiffModel], _ texts: UndoTexts, tab: Int?) -> Set<UndoPath> {
        var states: [UndoPath: State] = [:]
        func state(_ side: UndoTexts.Side?) -> State {
            switch side {
            case .text(let data): .texts([plain(Text(data), tab)])
            case .absent: .absent
            case .other, nil: .unknown
            }
        }
        for edit in edits {
            guard let name = texts.names[edit.path] else { continue }
            var now = states[name] ?? state(texts.before[name])
            if let from = edit.oldPath, let old = texts.names[from], old != name {
                now = states[old] ?? state(texts.before[old])
                states[old] = .absent
            }
            states[name] = made(edit, of: now, tab)
        }
        return Set(states.compactMap { name, may in
            switch (may, state(texts.after[name])) {
            case (.absent, .absent): return name
            case (.texts(let may), .texts(let now)): return may.contains(now[0]) ? name : nil
            default: return nil
            }
        })
    }

    /// What an edit makes of a file.
    private static func made(_ edit: DiffModel, of state: State, _ tab: Int?) -> State {
        if edit.deleted { return .absent }
        if edit.binary { return .unknown }
        func lines(_ hunk: DiffModel.Hunk, _ kind: DiffModel.Line.Kind) -> [Text] {
            hunk.lines.filter { $0.kind == .context || $0.kind == kind }.map { spaced(Text($0.text.utf8), tab) }
        }
        // Written whole: what it held before does not matter.
        if edit.created || edit.overwritten { return .texts([joined(edit.hunks.flatMap { lines($0, .added) })]) }
        var texts: [Text]
        switch state {
        case .texts(let known): texts = known
        case .absent: texts = [[]]
        case .unknown: return .unknown
        }
        // An edit that does not say what it changed. A file that only moved is as it was.
        if edit.hunks.isEmpty, edit.oldPath == nil { return .unknown }
        // Numbers are those of the file before the edit, so the last part goes first. Without numbers, a part may be of
        // what the one before it made.
        for hunk in edit.numbered ? edit.hunks.reversed() : edit.hunks {
            let old = lines(hunk, .removed), new = lines(hunk, .added)
            var next: [Text] = []
            for text in texts {
                for made in places(text, old, new, at: edit.numbered ? hunk.oldStart : nil) where next.count < most && !next.contains(made) { next.append(made) }
            }
            guard !next.isEmpty else { return .unknown }
            texts = next
        }
        return .texts(texts)
    }

    /// The text with `new` in the place of `old`: where the number says, else in each place where `old` is.
    private static func places(_ text: Text, _ old: [Text], _ new: [Text], at number: Int?) -> [Text] {
        if let number {
            var lines = text.isEmpty ? [] : text.split(separator: 0x0A, omittingEmptySubsequences: false).map(Text.init)
            let start = old.isEmpty ? number : number - 1
            if start >= 0, start + old.count <= lines.count, Array(lines[start ..< start + old.count]) == old {
                lines.replaceSubrange(start ..< start + old.count, with: new)
                return [joined(lines)]
            }
        }
        let from = joined(old), to = joined(new), found = from.isEmpty ? [] : ranges(of: from, in: text)
        if from.isEmpty { return text.isEmpty ? [to] : [] }
        // The words an edit replaces need not be whole lines, and the break after the last one is not said.
        var made: [Text] = []
        for at in found {
            let head = Text(text[..<at]), tail = Text(text[(at + from.count)...])
            made.append(head + to + tail)
            made.append(head + to + [0x0A] + tail)
            if tail.first == 0x0A { made.append(head + to + tail.dropFirst()) }
            if head.last == 0x0A { made.append(head.dropLast() + to + tail) }
        }
        if found.count > 1 {
            var all = Text(), last = 0
            for at in found where at >= last {
                all += text[last ..< at] + to
                last = at + from.count
            }
            made.append(all + text[last...])
        }
        // The break at the very end is no part of a text here, but a line that is empty is.
        return made + made.filter { $0.last == 0x0A }.map { Text($0.dropLast()) }
    }
    private static func ranges(of part: Text, in text: Text) -> [Int] {
        var found: [Int] = [], at = 0
        let whole = Data(text), wanted = Data(part)
        while found.count < most, at < whole.count, let range = whole.range(of: wanted, in: at ..< whole.count) {
            found.append(range.lowerBound)
            at = range.lowerBound + 1
        }
        return found
    }
    private static func joined(_ lines: [Text]) -> Text { Text(lines.joined(separator: [0x0A])) }

    /// A text as an edit says it: no edit says how its lines end, nor whether the last one does.
    private static func plain(_ text: Text, _ tab: Int?) -> Text {
        var plain = text
        if text.contains(0x0D) {
            plain = []
            plain.reserveCapacity(text.count)
            for (index, byte) in text.enumerated() where !(byte == 0x0D && index + 1 < text.count && text[index + 1] == 0x0A) { plain.append(byte) }
        }
        if plain.last == 0x0A { plain.removeLast() }
        guard tab != nil, plain.contains(0x09) else { return plain }
        return joined(plain.split(separator: 0x0A, omittingEmptySubsequences: false).map { spaced(Text($0), tab) })
    }
    private static func spaced(_ line: Text, _ tab: Int?) -> Text {
        guard let tab, line.first == 0x09 else { return line }
        let tabs = line.prefix { $0 == 0x09 }.count
        return Text(repeating: 0x20, count: tabs * tab) + Text(line.dropFirst(tabs))
    }
}
