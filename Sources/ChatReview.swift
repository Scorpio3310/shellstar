import SwiftUI
import AppKit
import CryptoKit

// What the chat changed, for every harness: a strip over the composer, "3 files changed +24 −7", and a sheet to read the
// changes file by file and to take back a part of a file, a whole file, or all of it. The changes are the ones on the turns'
// cards (ChatChangeList.swift), and here is how one of them is taken back by its lines; a part that was taken back is left
// out of them from then on.

/// Takes a change back in the file on disk: the lines it made are found and put back as they were. A file that has
/// changed there since is left as it is, and so is one where it is not sure which lines the change made, one outside the
/// chat's folder, and a file that may have been there before the chat.
enum ChatRevert {
    enum Failure: LocalizedError, Equatable {
        /// The lines the change made are not in the file any more.
        case changed(String)
        case missing(String)
        case binary(String)
        /// The lines the change made are in more than one place, and the change does not say which.
        case unsure(String)
        /// The change only took lines out, and does not say where from.
        case nowhere(String)
        /// The file is not in the chat's folder.
        case outside(String)
        /// The chat says it made the file, but the file is older than the chat, or its age is not known.
        case older(String)
        /// The file was written over whole, and what it held before is not known.
        case overwritten(String)
        /// The chat moved the file, and another is where it was.
        case taken(String)
        /// A turn is at work: its last picture would have it as the turn's own change.
        case atWork(String)

        var errorDescription: String? {
            switch self {
            case .changed(let name): "\(name) has changed there since, so that part could not be put back."
            case .missing(let name): "\(name) is not there any more."
            case .binary(let name): "\(name) is not text, so it cannot be put back here."
            case .unsure(let name): "The lines that part made are in more than one place in \(name), so which to put back is not known."
            case .nowhere(let name): "That part of \(name) only took lines out, and where from is not known, so it cannot be put back here."
            case .outside(let name): "\(name) is outside the chat’s folder, so it is not put back here."
            case .older(let name): "\(name) may have been there before the chat, so it does not go to the Trash. Delete it yourself if the chat made it."
            case .atWork(let name): "\(name) can be put back once the turn is over."
            case .taken(let name): "Another \(name) is where that file was, so it could not be moved back."
            case .overwritten(let name): "\(name) was written over whole, and what it held before is not known, so it cannot be put back here."
            }
        }
    }

    /// A part of a file by what it says: its file and a digest of its lines, and which of the parts that say the same
    /// it is.
    static func key(_ path: String, _ hunk: DiffModel.Hunk, _ occurrence: Int = 0) -> String {
        let lines = hunk.lines.map { ($0.kind == .added ? "+" : $0.kind == .removed ? "-" : " ") + $0.text }.joined(separator: "\n")
        let digest = SHA256.hash(data: Data(lines.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return path + "\u{1}" + digest + "#\(occurrence)"
    }
    /// A file's parts, each with its key, so that two parts alike are two.
    static func keyed(_ file: DiffModel) -> [(hunk: DiffModel.Hunk, key: String)] {
        var seen: [String: Int] = [:]
        return keyed(file, seen: &seen)
    }
    /// The same for the changes of one turn: `seen` counts the parts of the turns before it, which the chat's keys count
    /// too, and takes these in.
    static func keyed(_ file: DiffModel, seen: inout [String: Int]) -> [(hunk: DiffModel.Hunk, key: String)] {
        file.hunks.map { hunk in
            let said = key(file.path, hunk)
            let occurrence = seen[said, default: 0]
            seen[said] = occurrence + 1
            return (hunk, key(file.path, hunk, occurrence))
        }
    }
    /// The key of a whole file taken back that has no parts to tell by: one made empty.
    static func whole(_ path: String) -> String { path + "\u{1}*" }

    /// What is left of the changes once the parts in `reverted` are left out. A file left with no part goes, unless it
    /// had none to begin with: a binary file, or one made empty, which goes by its `whole` key. A file with parts goes
    /// by them alone: what the chat changes in it after it was taken back shows again.
    static func remaining(_ files: [DiffModel], reverted: Set<String>) -> [DiffModel] {
        var seen: [String: Int] = [:]
        return remaining(files, reverted: reverted, seen: &seen)
    }
    /// The same for the files of one turn, with the parts of the turns before it in `seen` (see `keyed`).
    static func remaining(_ files: [DiffModel], reverted: Set<String>, seen: inout [String: Int]) -> [DiffModel] {
        guard !reverted.isEmpty else { return files }
        return files.compactMap { file in
            if file.hunks.isEmpty { return reverted.contains(whole(file.path)) ? nil : file }
            var kept = file
            kept.hunks = keyed(file, seen: &seen).filter { !reverted.contains($0.key) && !reverted.contains(ChatTaken.beside + $0.key) }.map(\.hunk)
            return kept.hunks.isEmpty ? nil : kept
        }
    }

    /// A line of a file, and whether it ends as Windows ends lines: a file may have both kinds.
    private struct Row {
        var text: String
        var windows: Bool
        var whole: String { text + (windows ? "\r\n" : "\n") }
    }
    /// The lines of a text, and whether it ends with a line break. The last line without one counts as the line before.
    private static func rows(_ text: String) -> (rows: [Row], broken: Bool) {
        var rows = DiffModel.split(text).map { Row(text: String($0), windows: DiffModel.windows($0)) }
        let broken = text.last.map(DiffModel.breaks) ?? false
        if !broken, rows.count > 1 { rows[rows.count - 1].windows = rows[rows.count - 2].windows }
        return (rows, broken)
    }

    /// The text with the hunk taken back, or nil where it cannot be (see `undo`).
    static func reverted(_ text: String, _ hunk: DiffModel.Hunk, numbered: Bool = true) -> String? {
        try? undo(text, hunk, numbered: numbered, name: "")
    }

    /// The text with the hunk taken back. Where the lines it made are in one place, that is the place. Where they are in
    /// more, it is the one the hunk's number says, or the one of `places` where the caller knows better (see
    /// `places(_:of:reverted:)`), counted from 0; with none of them there, or two, it is not known which are the
    /// change's, and nothing is done. A change whose numbers are not the file's (`numbered` false) has only the first
    /// way. A change with no lines of its own, which only took lines out, is put back only into a file it left empty.
    ///
    /// The lines that stay keep their ends, and the end of the file stays as it is. A line put back ends as the change
    /// says it did, where it says so and the file still has such ends, else as the line it takes the place of.
    static func undo(_ text: String, _ hunk: DiffModel.Hunk, numbered: Bool, name: String, places: [Int]? = nil) throws -> String {
        var (all, broken) = rows(text)
        let made = hunk.lines.filter { $0.kind != .removed }.map(\.text)
        let at: Int
        if made.isEmpty {
            guard all.isEmpty else { throw Failure.nowhere(name) }
            at = 0
        } else {
            let found = found(made, in: all)
            guard let first = found.first else { throw Failure.changed(name) }
            if found.count == 1 {
                at = first
            } else {
                let right = numbered ? found.filter((places ?? [start(hunk)]).contains) : []
                guard right.count == 1 else { throw Failure.unsure(name) }
                at = right[0]
            }
        }
        let says = hunk.lines.contains(where: \.windows) && (made.count == all.count || all.contains(where: \.windows))
        var back: [Row] = [], next = at
        for line in hunk.lines {
            switch line.kind {
            case .context: back.append(all[next]); next += 1
            case .added: next += 1
            case .removed:
                let beside = next < all.count ? all[next] : all.last
                back.append(Row(text: line.text, windows: says ? line.windows : beside?.windows ?? false))
            }
        }
        all.replaceSubrange(at ..< next, with: back)
        guard let last = all.last else { return "" }
        return all.dropLast().map(\.whole).joined() + (broken || text.isEmpty ? last.whole : last.text)
    }

    /// Every place the lines are in the file.
    private static func found(_ lines: [String], in all: [Row]) -> [Int] {
        guard !lines.isEmpty, lines.count <= all.count else { return [] }
        return (0 ... all.count - lines.count).filter { at in lines.indices.allSatisfy { all[at + $0].text == lines[$0] } }
    }
    /// Where a hunk says it begins in the file it made, counted from 0.
    private static func start(_ hunk: DiffModel.Hunk) -> Int { max(0, hunk.newCount == 0 ? hunk.newStart : hunk.newStart - 1) }

    /// Where the lines of each of the `chosen` parts of a file are when they are taken back one after another, the last
    /// first, as `revert` does: where the part says, moved by the parts made after it that still stand. The parts before
    /// it that were taken back moved it too if that was done after it was made, which is not known, so both places are
    /// given.
    static func places(_ chosen: [Int], of hunks: [DiffModel.Hunk], reverted: Set<Int>) -> [[Int]] {
        var reverted = reverted, places = [[Int]](repeating: [], count: chosen.count)
        for (index, part) in chosen.enumerated().reversed() {
            let start = start(hunks[part])
            var place = start
            for later in hunks.indices.dropFirst(part + 1) where !reverted.contains(later) { place += moved(place, by: hunks[later]) }
            let before = hunks.indices.prefix(part).filter { reverted.contains($0) && Self.start(hunks[$0]) < start }
            let other = place - before.reduce(0) { $0 + hunks[$1].newCount - hunks[$1].oldCount }
            places[index] = other == place ? [place] : [place, other]
            reverted.insert(part)
        }
        return places
    }
    /// How far a hunk moves the line that was at `at`, counted from 0, when it was made.
    private static func moved(_ at: Int, by hunk: DiffModel.Hunk) -> Int {
        var line = start(hunk), moved = 0
        for change in hunk.lines where line <= at {
            switch change.kind {
            case .context: line += 1
            case .added: moved += 1
            case .removed:
                if line < at { moved -= 1 }
                line += 1
            }
        }
        return moved
    }

    /// The file's path on disk: as the change names it, absolute or in the project.
    static func url(_ path: String, folder: String) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        return expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : URL(fileURLWithPath: folder).appendingPathComponent(expanded)
    }
    /// Whether the file is inside the folder, with links followed: as the changes card and Review tell a file outside
    /// it (`ChatChanges.outside`), the folder itself not.
    static func inside(_ url: URL, folder: String) -> Bool {
        guard !folder.isEmpty else { return false }
        let root = ChatChanges.resolved(folder), path = ChatChanges.resolved(url.path)
        return path != root && ChatChanges.within(path, root)
    }

    /// A file's path in the project, as the harness names it; one outside it whole.
    static func relative(_ path: String, folder: String) -> String {
        let full = url(path, folder: folder).standardizedFileURL.path, root = URL(fileURLWithPath: folder).standardizedFileURL.path
        return full.hasPrefix(root + "/") ? String(full.dropFirst(root.count + 1)) : full
    }

    /// The message with a line after it that tells the harness of the files the person took its changes back from, so
    /// that it reads them again before it goes on with them. Without files, the message as it is.
    static func told(_ text: String, files: [String]) -> String {
        guard !files.isEmpty else { return text }
        let line = noteStart + list(files) + noteEnd
        return text.isEmpty ? line : text + "\n\n" + line
    }
    /// Names one after another, the last after "and".
    static func list(_ names: [String]) -> String {
        names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
    static let noteStart = "(I reverted your changes to "
    static let noteEnd = " in the Review sheet.)"

    /// A message the person sent and the note `told` put after it, apart: the bubble shows the note quietly, and Edit
    /// and Copy leave it out.
    static func parted(_ text: String) -> (text: String, note: String?) {
        let lines = text.components(separatedBy: "\n")
        guard let last = lines.last, last.hasPrefix(noteStart), last.hasSuffix(noteEnd) else { return (text, nil) }
        let files = String(last.dropFirst(noteStart.count).dropLast(noteEnd.count))
        let rest = lines.dropLast().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (rest, "Reverted " + files + " in the Review sheet")
    }

    /// Takes back parts of a file inside `folder`, the last made first, all or none. With `whole`, a file the chat made
    /// goes to the Trash once it holds only what the chat put in it and is no older than the chat (`since`, its first
    /// message; with none known it stays). A file the chat deleted is written again from the lines it had, unless it is
    /// there again; one it made and then deleted has nothing to put back. A file written over whole, whose old text is
    /// not known, stays as it is. `places` says where each part's lines are, as `places(_:of:reverted:)` gives them.
    ///
    /// With `whole`, a file the chat moved is moved back. A link stays a link, and the file it goes to is the one
    /// written. A byte order mark stays too.
    static func revert(_ hunks: [DiffModel.Hunk], of file: DiffModel, folder: String, whole: Bool = false, since: Date? = nil,
                       places: [[Int]]? = nil) throws {
        let url = url(file.path, folder: folder), name = url.lastPathComponent
        guard inside(url, folder: folder) else { throw Failure.outside(name) }
        if file.binary { throw Failure.binary(name) }
        let manager = FileManager.default, there = manager.fileExists(atPath: url.path)
        if file.created, file.deleted, !there { return }
        if file.deleted {
            guard !there else { throw Failure.changed(name) }
            // The part that deleted it holds its last lines; the parts before it are taken back from those.
            guard hunks == file.hunks, let last = file.hunks.last, last.newCount == 0 else { throw Failure.missing(name) }
            var text = last.lines.filter { $0.kind != .added }.map { Row(text: $0.text, windows: $0.windows).whole }.joined()
            for hunk in file.hunks.dropLast().reversed() { text = try undo(text, hunk, numbered: file.numbered, name: name) }
            try FileMask.makeFolder(url.deletingLastPathComponent())
            try text.write(to: url, atomically: true, encoding: .utf8)
            FileMask.open(url)
            return
        }
        // A file the chat did not make, written whole: all its lines are new, and what it held before is not known. The
        // harness may say so (`overwritten`); else a part that adds every line from nothing tells.
        if file.overwritten || !file.created && hunks.contains(where: { $0.oldStart == 0 && $0.lines.allSatisfy { $0.kind == .added } }) {
            throw Failure.overwritten(name)
        }
        guard there, let data = manager.contents(atPath: url.path) else { throw Failure.missing(name) }
        let mark = data.starts(with: byteOrderMark) ? byteOrderMark : Data()
        guard var text = String(data: data.dropFirst(mark.count), encoding: .utf8) else { throw Failure.binary(name) }
        for (index, hunk) in hunks.enumerated().reversed() {
            text = try undo(text, hunk, numbered: file.numbered, name: name, places: places?[index])
        }
        if whole, file.created {
            // Only what the chat put in it, and no older than the chat: else it was there before.
            guard text.isEmpty else { throw Failure.changed(name) }
            let made = (try? manager.attributesOfItem(atPath: url.path))?[.creationDate] as? Date
            guard let since, let made, made >= since.addingTimeInterval(-2) else { throw Failure.older(name) }
            try manager.trashItem(at: url, resultingItemURL: nil)
            return
        }
        // The whole of a file that the chat moved goes back to where it was.
        let old = whole ? file.oldPath.map { self.url($0, folder: folder) } : nil
        if let old {
            guard inside(old, folder: folder) else { throw Failure.outside(old.lastPathComponent) }
            // Only the case of its letters may have changed, on a disk that takes both for one name.
            guard !manager.fileExists(atPath: old.path) || old.path.lowercased() == url.path.lowercased() else { throw Failure.taken(old.lastPathComponent) }
        }
        try (mark + Data(text.utf8)).write(to: url.resolvingSymlinksInPath(), options: .atomic)
        if let old {
            try FileMask.makeFolder(old.deletingLastPathComponent())
            try manager.moveItem(at: url, to: old)
        }
    }
    private static let byteOrderMark = Data([0xEF, 0xBB, 0xBF])
}

/// The strip over the composer: how many files the whole chat has changed and by how many lines, and Review, which has the same
/// list.
struct ChatChangesStrip: View {
    let state: PickerState
    let conversation: ChatSessionController
    let files: [DiffModel]
    @State private var reviewing = false

    var body: some View {
        let list = conversation.steadyChanges ?? conversation.allChanges
        let least = conversation.least, outside = files.filter { list.outside.contains($0.path) }
        // The project's own names first: they are what the person looks for.
        let named = outside.isEmpty ? files : files.filter { !list.outside.contains($0.path) } + outside
        ChatChangesLine(count: files.count, word: files.isEmpty ? Self.word(of: conversation) : nil, reviews: !files.isEmpty || !list.maybe.isEmpty, least: !least.isEmpty, added: list.added, removed: list.removed, names: Self.names(named, folder: conversation.folder),
                        outside: ChatFileBadge.outside(outside.count, of: files.count),
                        help: Self.help(commands: conversation.blind == nil, least, ran: conversation.ranCommands)) { reviewing = true }
            .sheet(isPresented: $reviewing, onDismiss: { state.git.dismissed() }) {
                ChatReviewSheet(state: state, conversation: conversation).transformEnvironment(\.chatType) { $0.reading = .plain }
            }
    }
    static func words(_ count: Int, least: Bool = false) -> String { short(count, least: least) + " in this chat" }
    static func short(_ count: Int, least: Bool = false) -> String { files(count, least: least) + " changed" }
    static func files(_ count: Int, least: Bool = false) -> String { (least ? "At least " : "") + (count == 1 ? "1 file" : ChatCounts.words(count) + " files") }
    /// What it counts, and what it can't. `commands`: also what they changed, in every turn.
    static func help(commands: Bool = true, _ least: [String] = [], ran: Bool = false) -> String {
        ([commands ? "Every turn since the chat began, also what commands made, but not what you changed in between."
            : "Every turn since the chat began, but not what you changed in between."] + least + (ran ? [elsewhere] : [])).joined(separator: " ")
    }
    /// Why it has the edits alone, for some of the turns.
    static func blind(_ reason: UndoReason) -> String { "What some commands changed isn’t counted: " + reason.because }
    /// In a chat that ran commands: nobody tells the app of a file that a script writes by a path of its own.
    static let elsewhere = "A script can change files elsewhere that \(appName) doesn’t see."
    /// While a look at the folder is due and doesn't come, as on a busy Mac.
    static let overdue = "The folder hasn’t been looked through since the last steps, so what they changed may be missing."
    /// macOS has lost some of what happened or says it very late, a harness told of a command only long after that had written, or there were
    /// more files than a turn's list keeps.
    static let unheard = "More may have changed outside the project than is listed."
    static func writing(_ names: [String]) -> String {
        some(names) + (names.count == 1 ? " is still running, and may be changing files." : " are still running, and may be changing files.")
    }
    static func maybe(_ count: Int) -> String { (count == 1 ? "1 file" : ChatCounts.words(count) + " files") + " may have been changed by this chat or by somebody else." }
    /// The repositories inside the project of which it isn't known what changed there, and those too large to be sure of.
    static func unlisted(_ names: [String], unread: [String]) -> [String] {
        func once(_ names: [String]) -> [String] { var had = Set<String>(); return names.filter { had.insert($0).inserted } }
        let names = once(names), unread = once(unread).filter { !names.contains($0) }
        return [names.isEmpty ? nil : "Something changed in " + some(names) + (names.count == 1 ? ", a repository of its own, and which files isn’t known." : ", repositories of their own, and which files isn’t known."),
                unread.isEmpty ? nil : some(unread) + (unread.count == 1 ? " is" : " are") + " too large to look through, so changes there may be missing."].compactMap(\.self)
    }
    private static func some(_ names: [String]) -> String { ChatRevert.list(names.prefix(3) + (names.count > 3 ? ["\(names.count - 3) more"] : [])) }

    /// What the strip shows: all that the chat has changed and that is not back as it was, Review's own list. While a turn runs,
    /// whenever that is anything. At rest only where it says more than the newest turn's card, which stands right over it: a chat
    /// whose newest turn alone changed something has that card. Nothing while an earlier message is written again.
    @MainActor static func files(of conversation: ChatSessionController) -> [DiffModel] {
        // As a chat comes back its turns are looked up first, and a harness may say them again: a number that changes a moment
        // later is a wrong one. The last whole one stands meanwhile.
        guard conversation.editing == nil, let list = conversation.steadyChanges, !list.standing.isEmpty else { return [] }
        // The picture after a turn is being taken still: what its commands changed comes with that.
        if !conversation.repeating, conversation.openTurn != nil || !conversation.undo.ending.isEmpty { return list.standing }
        // What isn't sure, or goes on after the turn, no card says.
        guard let newest = list.turns.last?.id, list.by != [newest] || !list.maybe.isEmpty || list.unheard || conversation.undo.writing != nil else { return [] }
        return list.standing
    }

    /// What it says where no file is known to be the chat's: what may be, what the last turn left at work, or that a look at the folder
    /// is late. Nil where there is nothing to say of that.
    @MainActor static func word(of conversation: ChatSessionController) -> String? {
        guard conversation.editing == nil, let list = conversation.steadyChanges, list.standing.isEmpty else { return nil }
        if !list.maybe.isEmpty { return (list.maybe.count == 1 ? "1 file" : ChatCounts.words(list.maybe.count) + " files") + " may have been changed by this chat" }
        if let left = conversation.undo.writing { return some(left.names) + (left.names.count == 1 ? " is" : " are") + " still running" }
        if conversation.undo.overdue { return "Looking for changed files…" }
        return list.unheard ? "Files outside the project may have changed" : nil
    }

    /// The files' names, the first few.
    static func names(_ files: [DiffModel], folder: String) -> String {
        let names = files.prefix(3).map { ($0.path as NSString).lastPathComponent }
        return names.joined(separator: ", ") + (files.count > 3 ? " and \(files.count - 3) more" : "")
    }
}

/// What the strip says, on one line.
struct ChatChangesLine: View {
    let count: Int
    /// In place of all that, where no file is known to be the chat's. `reviews`: there is something for Review to show.
    var word: String?
    var reviews = true
    /// Something is known to be missing: `help` says what.
    var least = false
    let added: Int
    let removed: Int
    let names: String
    var outside: String?
    var help = ""
    let review: () -> Void
    @Environment(\.chatType) private var type

    var body: some View {
        Group {
            if let word { line(word, notes: false) } else {
                // Where the chat is narrow the files' names go first, then "in this chat", and never the button.
                ViewThatFits(in: .horizontal) {
                    line(ChatChangesStrip.words(count, least: least), names: true)
                    line(ChatChangesStrip.words(count, least: least))
                    line(ChatChangesStrip.short(count, least: least))
                    line(ChatChangesStrip.short(count, least: least), brief: true)
                    line(ChatChangesStrip.short(count, least: least), notes: false)
                }
            }
        }
        .font(.system(size: type.step))
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 6)
        .chatStripCard()
        .accessibilityElement(children: .combine)
    }

    private func line(_ words: String, names shown: Bool = false, notes: Bool = true, brief: Bool = false) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "plusminus").foregroundStyle(ChatInk.secondary).frame(width: 18).padding(.trailing, 2).accessibilityHidden(true)
                Text(words).fontWeight(.medium).lineLimit(1).truncationMode(.middle).fixedSize(horizontal: word == nil, vertical: true)
                if added + removed > 0 { ChatCounts(added: added, removed: removed).fixedSize() }
                if shown {
                    Text(names).foregroundStyle(ChatInk.secondary).lineLimit(1).truncationMode(.tail).frame(minWidth: 60, idealWidth: 60, maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(-1)
                }
                if notes, let outside { ChatFileBadge(words: brief ? outside.replacingOccurrences(of: " the project", with: "") : outside) }
            }
            // One for all of it: of two, one within the other, only the outer one shows.
            .contentShape(Rectangle())
            .help(help)
            if !shown { Spacer(minLength: 0) }
            if reviews {
                Button("Review", action: review)
                    .controlSize(.small).fixedSize()
                    .help("Read what the chat changed, and take back what you don’t want")
            }
        }
        // As high as with the button.
        .frame(minHeight: 20)
    }
}

/// A word or two by a changed file's name: New, Deleted, or that it is outside the project.
struct ChatFileBadge: View {
    let words: String

    var body: some View {
        Text(words).font(.caption.weight(.medium)).foregroundStyle(ChatInk.secondary)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(ChatColumn.well, in: Capsule())
    }

    static let outsideWords = "Outside the project"
    /// With what became of it, which no lines tell there.
    static func outside(_ file: DiffModel) -> String { file.deleted ? "Deleted, outside the project" : file.oldPath != nil ? "Renamed, outside the project" : outsideWords }
    /// What the strip says of the files outside the project, if any: that all are, or how many.
    static func outside(_ files: [DiffModel], folder: String) -> String? {
        outside(files.count { ChatChanges.outside($0.path, folder: folder) }, of: files.count)
    }
    static func outside(_ count: Int, of all: Int) -> String? {
        count == 0 ? nil : count == all ? outsideWords : "\(count) outside the project"
    }
}

/// The chat's changes, file by file, each part with Revert, each file with Open and Revert File. A file outside the
/// chat's folder is shown apart, with Open and no Revert.
struct ChatReviewSheet: View {
    let state: PickerState
    let conversation: ChatSessionController
    @Environment(\.dismiss) private var dismiss
    @State private var folded: Set<String> = []
    @State private var tops = ChatReviewTops()
    @State private var problem: String?
    @State private var asking: Asking?
    /// Whole files are being put back.
    @State private var working = false
    /// The list as it shows, and how many notes waited as the sheet came.
    @State private var list = ChatReviewList()
    @State private var noted: Set<UUID> = []

    /// A revert of more than a part, which is asked about first.
    enum Asking: Identifiable, Equatable {
        case file(DiffModel)
        case all
        var id: String { if case .file(let file) = self { "file:" + file.path } else { "all" } }
    }

    var body: some View {
        let shown = list.now(conversation), files = shown.files, places = shown.places, least = shown.least, inside = shown.inside, outside = shown.outside
        let waiting = conversation.notes.count
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Changes in This Chat").font(.headline).fixedSize()
                        if waiting > 0 { ChatNotesGo(count: waiting) }
                    }
                    HStack(spacing: 6) {
                        Text(Self.counted(files.count, outside: outside.count, least: !least.isEmpty)).foregroundStyle(ChatInk.secondary)
                        let added = files.reduce(0) { $0 + $1.added }, removed = files.reduce(0) { $0 + $1.removed }
                        // An empty file is a change without lines.
                        if added + removed > 0 { ChatCounts(added: added, removed: removed) }
                        if files.count > 1 {
                            let every = Set(files.map(\.path)), shut = every.isSubset(of: folded)
                            Button(shut ? "Open All" : "Fold All") { keep(); folded = shut ? [] : every }
                                .buttonStyle(ChatActionStyle())
                                .help(shut ? "Show every file’s changes" : "Show the files’ names alone")
                        }
                    }
                    .font(.callout)
                }
                Spacer()
                if working { ProgressView().controlSize(.small).accessibilityLabel("Putting files back") }
                if inside.count > 1 {
                    Button("Revert All…") { ask(.all) }.help(conversation.busy ? ChatTurnChanges.wait : "").disabled(working || conversation.busy || Self.going(inside, conversation.allChanges.owners).isEmpty)
                }
                if let chat = state.terminals.chats.first(where: { $0.conversation === conversation }) {
                    GitCommitButton(desk: state.git, chat: state.gitChat(chat), leave: { dismiss() })
                }
                // While the field is open Return and Escape are its own, and its button is the blue one.
                Button("Done") { dismiss() }.closesSheet(conversation.noting == nil) { dismiss() }
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            Divider()
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(ChatInk.secondary)
                    .padding(.horizontal, 18).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ChatColumn.removedGround)
            }
            if places.isEmpty {
                ContentUnavailableView("Nothing Changed", systemImage: "checkmark.circle",
                                       description: Text("What the chat changed has been taken back, or it changed nothing."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let others = shown.others {
                            Label(others, systemImage: "person.2").font(.callout).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 12).padding(.bottom, 12)
                        }
                        // Each place by itself. The project's own files alone need no word for it.
                        ForEach(places) { place in
                            if places.count > 1 || place.kind != .project {
                                HStack(alignment: .firstTextBaseline, spacing: 7) {
                                    Text(Self.title(place)).font(.subheadline.weight(.semibold)).fixedSize()
                                    Text(Self.caption(place)).font(.callout).foregroundStyle(ChatInk.secondary).lineLimit(2)
                                }
                                .padding(.horizontal, 1).padding(.top, place == places.first ? 0 : 6).padding(.bottom, 8)
                                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                            }
                            cards(place)
                        }
                        // What is missing, and what isn't counted.
                        ForEach(notes(least), id: \.self) { words in
                            Text(words).font(.callout).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 2).padding(.bottom, 8)
                        }
                    }
                    .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 4)
                    .background { ScrollKeys() }
                }
            }
        }
        .frame(minWidth: 640, idealWidth: 760, minHeight: 420, idealHeight: 620)
        .background(ChatColumn.page)
        // Of very many files the names come first.
        .onAppear {
            if files.count > Self.many { folded = Set(files.map(\.path)) }
            noted = Set(conversation.notes.map(\.id))
        }
        // However it closes, what is written in an open field is a note, and the composer has the keys for the rest of the message.
        .onDisappear {
            conversation.keepNoting()
            if !noted.isSuperset(of: conversation.notes.map(\.id)) { ChatAttachments.focus(conversation) }
        }
        .task(id: conversation.undo.carded) {
            await conversation.undo.read()
            await conversation.undo.judge(conversation.turns)
            await conversation.undo.pass(conversation.allChanges.files.map(\.file))
        }
        .environment(\.chatLinks, ChatLinks(folder: conversation.folder, editor: state.editor))
        .confirmationDialog(asking.map(title) ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            presenting: asking) { asked in
            Button(asked == .all ? "Revert All" : "Revert File", role: .destructive) { revert(asked) }
            Button("Cancel", role: .cancel) {}
        } message: { asked in
            Text(message(asked))
        }
    }

    /// "At least 6 files, 2 outside the project", "2 files outside the project".
    static func counted(_ count: Int, outside: Int, least: Bool) -> String {
        ChatChangesStrip.files(count, least: least) + (outside == 0 ? "" : outside == count ? " outside the project" : ", \(outside) outside the project")
    }
    /// What a place is called over its files, and what is to be known of it.
    static func title(_ place: ChangedPlace) -> String {
        switch place.kind {
        case .project, .repository: place.name
        case .outside: "Outside the Project"
        case .maybe: "May Be by This Chat"
        }
    }
    static func caption(_ place: ChangedPlace) -> String {
        switch place.kind {
        case .project: "The project’s own files"
        case .repository: "A repository in this folder"
        case .outside: "Shown here, and never taken back."
        case .maybe: "Or by you or another program. Not counted, and not taken back here."
        }
    }
    /// What is said under the files. Those that may be the chat's have a place of their own.
    private func notes(_ least: [String]) -> [String] {
        let maybe = conversation.allChanges.maybe.count, passed = UndoPassed.words(conversation.undo.passes) ?? (conversation.allChanges.ignored ? Self.ignored : nil)
        return least.filter { $0 != ChatChangesStrip.maybe(maybe) } + [passed, conversation.ranCommands ? ChatChangesStrip.elsewhere : nil].compactMap(\.self)
    }

    /// What is written in an open field becomes a note, before the list changes under it.
    private func keep() {
        if !conversation.keepNoting() { problem = ChatLineNote.full }
    }

    private func cards(_ place: ChangedPlace) -> some View {
        let files = place.files
        // What a card comes out at: where it is guessed wrong, the files under it jump once it is measured.
        let measures = ChatDiffBox.Measures(ChatType.standard.code)
        return LongRows(items: files, id: \.path, guess: { file in
            guard !folded.contains(file.path) else { return 49 }
            return 49 + (Self.words(file) == nil ? 0 : 30) + (doubt(file, in: place) == nil ? 0 : 30) + file.hunks.reduce(0) { $0 + 43 + measures.height($1.lines.count) } + ChatNotedLines.guess(conversation, file)
        }) { file in fileCard(file, in: place).padding(.bottom, 12) }
    }
    /// What a file's card says in place of its lines.
    private static func words(_ file: DiffModel) -> String? { file.words }
    /// That its changes may be somebody else's, over parts that go back without a question, and where Revert All leaves it.
    private func doubt(_ file: DiffModel, in place: ChangedPlace) -> String? {
        guard place.kind == .project || place.kind == .repository, file.stays == nil, let owner = conversation.allChanges.owners[file.path], owner.kind != .chat,
              owner.stays || file.parts && !file.hunks.isEmpty else { return nil }
        return owner.words(file)
    }
    /// What Revert All takes back.
    static func going(_ files: [DiffModel], _ owners: [String: ChatOwner]) -> [DiffModel] { files.filter { $0.stays == nil && owners[$0.path]?.stays != true } }
    /// The question says whose work the files may be: that is looked up first.
    private func ask(_ what: Asking) {
        Task {
            await conversation.undo.judge(conversation.turns)
            asking = what
        }
    }
    private static let many = 100
    /// How far a file's head has gone down its card to stay in view: at the top of the sheet while any of the card is there.
    nonisolated private static func kept(_ head: GeometryProxy) -> CGFloat {
        guard let shown = head.bounds(of: .scrollView(axis: .vertical)), let card = head.bounds(of: .named("card")) else { return 0 }
        return max(0, min(shown.minY, card.maxY - head.size.height))
    }
    private func fileCard(_ file: DiffModel, in place: ChangedPlace) -> some View {
        let open = !folded.contains(file.path), outside = place.kind == .outside || place.kind == .maybe
        // In a repository inside, a file goes by its name there.
        let home = place.kind == .repository ? conversation.folder + "/" + place.name : conversation.folder
        let url = ChatFiles.resolve(file.path, folder: conversation.folder)
        let own = ChatLineNote.placed(conversation.notes, in: file, folder: conversation.folder), written = conversation.noting.flatMap { $0.chip ? nil : $0 }.map { ChatLineNote.placed([$0.note], in: file, folder: conversation.folder) } ?? [:]
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    keep()
                    if open { tops.show(file.path) }
                    withAnimation(ChatMotion.snappy) {
                        if open { folded.insert(file.path) } else { folded.remove(file.path) }
                    }
                } label: {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(ChatInk.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(open ? "Hide the changes" : "Show the changes")
                ChatPathLink(path: file.path, shown: ChatToolWords.short(file.path, folder: home))
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle)
                if file.created { ChatFileBadge(words: "New") } else if file.deleted { ChatFileBadge(words: "Deleted") } else if let old = file.oldPath {
                    ChatFileBadge(words: (old as NSString).deletingLastPathComponent == (file.path as NSString).deletingLastPathComponent ? "Renamed" : "Moved")
                }
                Spacer(minLength: 8)
                if file.added + file.removed > 0 { ChatCounts(added: file.added, removed: file.removed).font(.callout) }
                if let url, !file.deleted {
                    Button("Open") { ChatFiles.open(url, line: file.hunks.first.map { max(1, $0.newStart) }, editor: state.editor) }
                        .controlSize(.small)
                }
                // What a repository inside has without lines to show isn't put back from here, and has no button for it.
                if !outside, file.stays != DiffModel.innerStays {
                    Button("Revert File…") { ask(.file(file)) }
                        .controlSize(.small)
                        .disabled(working || conversation.busy || file.stays != nil)
                        .help(file.stays ?? (conversation.busy ? ChatTurnChanges.wait : nil) ?? "Put this file back as it was before the chat changed it")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background { if open { ChatReviewHead() } }
            .visualEffect { head, place in head.offset(y: Self.kept(place)) }
            .zIndex(1)
            if open {
                if let words = Self.words(file) {
                    Text(words).font(.callout).foregroundStyle(ChatInk.secondary).padding(.horizontal, 12).padding(.vertical, 7)
                }
                if let words = doubt(file, in: place) {
                    Text(words).font(.callout).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12).padding(.vertical, 7)
                }
                ForEach(Array(file.hunks.enumerated()), id: \.offset) { index, hunk in
                    if index > 0 { Divider() }
                    hunkView(hunk, of: file, index: index, outside: outside, answered: ChatAnswered(conversation: conversation, hunk: hunk, path: file.path, numbered: file.numbered, notes: own[index] ?? [], open: written[index]?.first?.rows))
                }
            }
        }
        .background {
            let shape = RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous)
            shape.fill(ChatColumn.card).overlay(shape.strokeBorder(ChatColumn.line))
        }
        .background(alignment: .top) { ChatReviewTop(path: file.path, tops: tops).frame(height: 1) }
        .coordinateSpace(.named("card"))
    }

    private func hunkView(_ hunk: DiffModel.Hunk, of file: DiffModel, index: Int, outside: Bool, answered: ChatAnswered) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(file.numbered ? ChatReviewSheet.place(hunk) : "Change \(index + 1)")
                    .font(.caption).foregroundStyle(ChatInk.secondary)
                Spacer()
                if !outside, file.parts, file.stays == nil {
                    Button("Revert") { revert([index], of: file) }
                        .controlSize(.small).disabled(working || conversation.busy)
                        .help(conversation.busy ? ChatTurnChanges.wait : "Put these lines back as they were")
                }
            }
            ChatDiffView(diff: DiffModel(path: file.path, hunks: [hunk], numbered: file.numbered), limit: 4000, answered: answered)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    /// The chat's files in the project, which Review takes back, and the ones outside it, which it only shows; each in
    /// the order they first changed.
    static func parted(_ files: [DiffModel], folder: String) -> (inside: [DiffModel], outside: [DiffModel]) {
        var inside: [DiffModel] = [], outside: [DiffModel] = []
        for file in files {
            if ChatChanges.outside(file.path, folder: folder) { outside.append(file) } else { inside.append(file) }
        }
        return (inside, outside)
    }

    /// Where a part of a file is: "Lines 41–43".
    static func place(_ hunk: DiffModel.Hunk) -> String {
        let count = hunk.newCount
        if count == 0 { return hunk.newStart == 0 ? "The whole file" : "Removed after line \(hunk.newStart)" }
        return count == 1 ? "Line \(hunk.newStart)" : "Lines \(hunk.newStart)–\(hunk.newStart + count - 1)"
    }

    static let ignored = "Files that git ignores aren’t listed."
    /// That another chat was at work here too, before anything of its is put back.
    static func others(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        return ChatRevert.list(names.prefix(3) + (names.count > 3 ? ["\(names.count - 3) more"] : [])) + " worked here at the same time. Some of these changes may be " + (names.count == 1 ? "its own." : "theirs.")
    }

    /// Before a file that is new in the project goes to the Trash. One of its name that went outside meanwhile (`gone`) may be this one, moved here:
    /// then there is no other.
    static func made(_ file: DiffModel, gone: [String]) -> String {
        let name = (file.path as NSString).lastPathComponent
        guard let from = gone.filter({ ($0 as NSString).lastPathComponent == name }).min() else { return "The chat made this file. It goes to the Trash." }
        return "The chat may have moved this file here from \(((from as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath). It goes to the Trash, not back there."
    }

    private func title(_ asked: Asking) -> String {
        switch asked {
        case .all: "Revert all the chat’s changes?"
        case .file(let file): "Revert \((file.path as NSString).lastPathComponent)?"
        }
    }

    private func message(_ asked: Asking) -> String {
        let files: [DiffModel] = switch asked {
        case .all: conversation.standingParted.inside
        case .file(let file): [file]
        }
        return [Self.words(asked, conversation), Self.others(conversation.others(files))].compactMap(\.self).joined(separator: " ")
    }
    static func words(_ asked: Asking, _ conversation: ChatSessionController) -> String {
        let owners = conversation.allChanges.owners
        switch asked {
        case .all:
            let (inside, outside) = conversation.standingParted, stay = inside.filter { $0.stays != nil }, go = going(inside, owners)
            func named(_ files: [DiffModel], _ one: String, _ more: String) -> String? {
                files.isEmpty ? nil : ChatUndo.list(files.map { ChatRevert.relative($0.path, folder: conversation.folder) }) + (files.count == 1 ? one : more)
            }
            return [go.isEmpty ? nil : "Every file goes back as it was before the chat changed it, and files the chat made go to the Trash.",
                    named(go.filter { owners[$0.path]?.kind == .unsaid }, " goes back too and may be your work: a command changed it, or you did while a turn ran.",
                          " go back too and may be your work: a command changed them, or you did while a turn ran."),
                    named(go.filter { owners[$0.path]?.kind == .both }, " loses only the chat’s own edits, as a command changed it too, or you did.", " lose only the chat’s own edits, as a command changed them too, or you did."),
                    named(inside.filter { $0.stays == nil && owners[$0.path]?.stays == true }, " stays, as it may be your work or another chat’s. Revert File takes it back.",
                          " stay, as they may be your work or another chat’s. Revert File takes each of them back."),
                    stay.isEmpty ? nil : ChatUndo.list(stay.map { ChatRevert.relative($0.path, folder: conversation.folder) }) + (stay.count == 1 ? " can’t be put back and stays as it is." : " can’t be put back and stay as they are."),
                    outside.isEmpty ? nil : "Files outside the project stay as they are."].compactMap(\.self).joined(separator: " ")
        case .file(let file):
            if let owner = owners[file.path], owner.kind != .chat {
                let who = owner.words(file)
                if owner.kind == .both { return who + " Only the chat’s own edits go back, and the rest stays." }
                // Of a file that somebody changed since, or between two turns, only the turns' lines go back.
                return who + (file.created ? " It goes to the Trash." : file.deleted ? " It comes back as it was." : " What changed in the chat’s turns goes back, and the rest stays.")
            }
            if file.created { return Self.made(file, gone: conversation.undo.outsides.values.joined().filter { $0.kind == .deleted }.map(\.path)) }
            let moved = file.oldPath.map { "The chat moved this file. It goes back to \(ChatRevert.relative($0, folder: conversation.folder))." }
            if let moved, file.hunks.isEmpty { return moved }
            if file.deleted { return "The chat deleted this file. It comes back as it was." }
            if file.words != nil || !file.parts { return "It goes back as it was before the chat changed it." }
            return (moved.map { $0 + " " } ?? "") + (file.hunks.count == 1 ? "Its change goes back as it was before the chat made it." : "Its \(file.hunks.count) changes go back as they were before the chat made them.")
        }
    }

    private func revert(_ parts: [Int], of file: DiffModel) {
        keep()
        // It may have changed while the list stood still for a note.
        guard conversation.standing.first(where: { $0.path == file.path })?.hunks == file.hunks else {
            problem = "\((file.path as NSString).lastPathComponent) has changed meanwhile. Look at that part again."
            return
        }
        do {
            try conversation.revert(parts, of: file)
            problem = nil
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func revert(_ asked: Asking) {
        let files: [DiffModel] = switch asked {
        // What can't go back is named after it, and what may be somebody else's was in the question.
        case .all: conversation.standingParted.inside.filter { conversation.allChanges.owners[$0.path]?.stays != true }
        case .file(let file): [file]
        }
        keep()
        working = true
        Task {
            defer { working = false }
            let failed = await conversation.takeBack(files)
            problem = failed.isEmpty ? nil : failed.joined(separator: " ")
        }
    }
}

/// What Review shows. While a field is open that stands still: a line that a turn changes meanwhile would go from under the words
/// that are being written about it.
@MainActor private final class ChatReviewList {
    struct Shown {
        var files: [DiffModel], places: [ChangedPlace], least: [String], inside: [DiffModel], outside: [DiffModel], others: String?
    }
    private var last: Shown?

    func now(_ conversation: ChatSessionController) -> Shown {
        if let last, let open = conversation.noting, !open.chip, !ChatLineNote.lacks("still") { return last }
        let (inside, outside) = conversation.standingParted
        let files = conversation.standing
        let now = Shown(files: files, places: conversation.places, least: conversation.least, inside: inside, outside: outside, others: ChatReviewSheet.others(conversation.others(files)))
        last = now
        return now
    }
}

/// The ground of an open file's head, which the file's lines go under: the top of its card, with a line that parts it from them.
private struct ChatReviewHead: View {
    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: ChatRadius.card, topTrailingRadius: ChatRadius.card, style: .continuous)
        Rectangle().fill(ChatColumn.page).overlay(shape.fill(ChatColumn.card)).overlay(shape.strokeBorder(ChatColumn.line))
    }
}

/// Where the files' cards begin. A file's head may stand at the top of the sheet, far down its card: folded there, the card would
/// be out of view above, and the sheet in the middle of the next file. So the card's own top comes to the head first.
@MainActor private final class ChatReviewTops {
    fileprivate var views: [String: NSView] = [:]

    func show(_ path: String) {
        guard let view = views[path], let scroll = view.enclosingScrollView else { return }
        let clip = scroll.contentView, top = view.convert(view.bounds, to: clip).minY
        guard top < clip.bounds.minY else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: top))
        scroll.reflectScrolledClipView(clip)
    }
}
private struct ChatReviewTop: NSViewRepresentable {
    let path: String
    let tops: ChatReviewTops
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { tops.views[path] = view }
    static func dismantleNSView(_ view: NSView, coordinator: ()) {}
}
