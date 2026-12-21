import SwiftUI
import AppKit
import CryptoKit

// What the chat changed, for every harness: a strip over the composer, "3 files changed +24 −7", and a sheet to read the
// changes file by file and to take back a part of a file, a whole file, or all of it. The changes are what the harness
// said its tools did (an edit's diff, Codex's turn diff); a part that was taken back is left out of them from then on.

/// Takes a change back in the file on disk: the lines it made are found, where the change says or nearest to it, and
/// put back as they were. A file that has changed there since is left as it is, and so is one where it is not sure
/// which lines the change made, one outside the chat's folder, and a file that may have been there before the chat.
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

        var errorDescription: String? {
            switch self {
            case .changed(let name): "\(name) has changed there since, so that part could not be put back."
            case .missing(let name): "\(name) is not there any more."
            case .binary(let name): "\(name) is not text, so it cannot be put back here."
            case .unsure(let name): "The lines that part made are in more than one place in \(name), so which to put back is not known."
            case .nowhere(let name): "That part of \(name) only took lines out, and where from is not known, so it cannot be put back here."
            case .outside(let name): "\(name) is outside the chat’s folder, so it is not put back here."
            case .older(let name): "\(name) may have been there before the chat, so it does not go to the Trash. Delete it yourself if the chat made it."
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
        return file.hunks.map { hunk in
            let said = key(file.path, hunk)
            let occurrence = seen[said, default: 0]
            seen[said] = occurrence + 1
            return (hunk, key(file.path, hunk, occurrence))
        }
    }
    /// The key of a whole file taken back.
    static func whole(_ path: String) -> String { path + "\u{1}*" }

    /// What is left of the changes once the parts in `reverted` are left out. A file left with no part goes, unless it
    /// had none to begin with: a binary file, or one made empty.
    static func remaining(_ files: [DiffModel], reverted: Set<String>) -> [DiffModel] {
        guard !reverted.isEmpty else { return files }
        return files.compactMap { file in
            if reverted.contains(whole(file.path)) { return nil }
            var kept = file
            kept.hunks = keyed(file).filter { !reverted.contains($0.key) }.map(\.hunk)
            return kept.hunks.isEmpty && !file.hunks.isEmpty ? nil : kept
        }
    }

    /// The lines of a text, and whether it ends with a line break.
    private static func lines(_ text: String) -> (lines: [String], broken: Bool) {
        guard !text.isEmpty else { return ([], false) }
        var lines = text.components(separatedBy: "\n")
        let broken = lines.last == ""
        if broken { lines.removeLast() }
        return (lines, broken)
    }

    /// The text with the hunk taken back, or nil where it cannot be (see `undo`).
    static func reverted(_ text: String, _ hunk: DiffModel.Hunk, numbered: Bool = true) -> String? {
        try? undo(text, hunk, numbered: numbered, name: "")
    }

    /// The text with the hunk taken back. The lines it made are looked for where it says, or nearest to that; a change
    /// whose numbers are not the file's (`numbered` false) is taken back only where its lines are once. A change with
    /// no lines of its own, which only took lines out, is put back only into a file it left empty.
    static func undo(_ text: String, _ hunk: DiffModel.Hunk, numbered: Bool, name: String) throws -> String {
        var (all, broken) = lines(text)
        let made = hunk.lines.filter { $0.kind != .removed }.map(\.text)
        let before = hunk.lines.filter { $0.kind != .added }.map(\.text)
        let at: Int
        if made.isEmpty {
            guard all.isEmpty else { throw Failure.nowhere(name) }
            at = 0
        } else if numbered {
            guard let found = place(made, in: all, near: max(0, hunk.newStart - 1)) else { throw Failure.changed(name) }
            at = found
        } else {
            let found = places(made, in: all)
            guard let first = found.first else { throw Failure.changed(name) }
            guard found.count == 1 else { throw Failure.unsure(name) }
            at = first
        }
        all.replaceSubrange(at ..< at + made.count, with: before)
        if all.isEmpty { return "" }
        return all.joined(separator: "\n") + (broken || text.isEmpty ? "\n" : "")
    }

    /// Where the lines are in the file, nearest to `near` first.
    private static func place(_ lines: [String], in all: [String], near: Int) -> Int? {
        guard lines.count <= all.count else { return nil }
        let last = all.count - lines.count
        let start = min(max(0, near), last)
        func fits(_ at: Int) -> Bool { all[at ..< at + lines.count].elementsEqual(lines) }
        for distance in 0 ... max(start, last - start) {
            if start - distance >= 0, fits(start - distance) { return start - distance }
            if distance > 0, start + distance <= last, fits(start + distance) { return start + distance }
        }
        return nil
    }
    /// Every place the lines are in the file.
    private static func places(_ lines: [String], in all: [String]) -> [Int] {
        guard !lines.isEmpty, lines.count <= all.count else { return [] }
        return (0 ... all.count - lines.count).filter { all[$0 ..< $0 + lines.count].elementsEqual(lines) }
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
    /// not known, stays as it is.
    static func revert(_ hunks: [DiffModel.Hunk], of file: DiffModel, folder: String, whole: Bool = false, since: Date? = nil) throws {
        let url = url(file.path, folder: folder), name = url.lastPathComponent
        guard inside(url, folder: folder) else { throw Failure.outside(name) }
        if file.binary { throw Failure.binary(name) }
        let manager = FileManager.default, there = manager.fileExists(atPath: url.path)
        if file.created, file.deleted, !there { return }
        if file.deleted {
            guard !there else { throw Failure.changed(name) }
            // The part that deleted it holds its last lines; the parts before it are taken back from those.
            guard hunks == file.hunks, let last = file.hunks.last, last.newCount == 0 else { throw Failure.missing(name) }
            let lines = last.lines.filter { $0.kind != .added }.map(\.text)
            var text = lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
            for hunk in file.hunks.dropLast().reversed() { text = try undo(text, hunk, numbered: file.numbered, name: name) }
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return
        }
        // A file the chat did not make, written whole: all its lines are new, and what it held before is not known. The
        // harness may say so (`overwritten`); else a part that adds every line from nothing tells.
        if file.overwritten || !file.created && hunks.contains(where: { $0.oldStart == 0 && $0.lines.allSatisfy { $0.kind == .added } }) {
            throw Failure.overwritten(name)
        }
        guard there, let data = manager.contents(atPath: url.path) else { throw Failure.missing(name) }
        guard var text = String(data: data, encoding: .utf8) else { throw Failure.binary(name) }
        for hunk in hunks.reversed() { text = try undo(text, hunk, numbered: file.numbered, name: name) }
        if whole, file.created {
            // Only what the chat put in it, and no older than the chat: else it was there before.
            guard text.isEmpty else { throw Failure.changed(name) }
            let made = (try? manager.attributesOfItem(atPath: url.path))?[.creationDate] as? Date
            guard let since, let made, made >= since.addingTimeInterval(-2) else { throw Failure.older(name) }
            try manager.trashItem(at: url, resultingItemURL: nil)
            return
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}

extension ChatSessionController {
    /// What the chat changed that has not been taken back, file by file.
    var standing: [DiffModel] { ChatRevert.remaining(chatDiff, reverted: reverted) }

    /// When the chat began, as far as the app saw it: its first message of the app's runs.
    var began: Date? { seen.values.min() }

    /// Takes back parts of one of the `standing` files, by their places in it, or the whole file, and leaves them out
    /// of the changes from then on. The next message tells the harness.
    func revert(_ parts: [Int], of file: DiffModel, whole: Bool = false) throws {
        guard let full = chatDiff.first(where: { $0.path == file.path }) else { return }
        let left = ChatRevert.keyed(full).filter { !reverted.contains($0.key) }
        let chosen = whole ? left : parts.filter(left.indices.contains).map { left[$0] }
        try ChatRevert.revert(chosen.map(\.hunk), of: file, folder: folder, whole: whole, since: began)
        reverted.formUnion(chosen.map(\.key))
        if whole { reverted.insert(ChatRevert.whole(file.path)) }
        let path = ChatRevert.relative(file.path, folder: folder)
        if !untold.contains(path) { untold.append(path) }
    }
}

/// The strip over the composer: how many files the chat changed and by how many lines, and Review.
struct ChatChangesStrip: View {
    let state: PickerState
    let conversation: ChatSessionController
    let files: [DiffModel]
    @State private var reviewing = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "plusminus").font(.callout).foregroundStyle(ChatInk.secondary).accessibilityHidden(true)
            Text(files.count == 1 ? "1 file changed" : "\(files.count) files changed").fontWeight(.medium)
            ChatCounts(added: files.reduce(0) { $0 + $1.added }, removed: files.reduce(0) { $0 + $1.removed })
            Text(ChatChangesStrip.names(files, folder: conversation.folder))
                .foregroundStyle(ChatInk.secondary).lineLimit(1).truncationMode(.tail)
            if let outside = ChatFileBadge.outside(files, folder: conversation.folder) { ChatFileBadge(words: outside) }
            Spacer(minLength: 8)
            Button("Review") { reviewing = true }
                .controlSize(.small)
                .help("Read what the chat changed, and take back what you don’t want")
        }
        .font(.callout)
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 6)
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line))
        .accessibilityElement(children: .combine)
        .sheet(isPresented: $reviewing) {
            ChatReviewSheet(state: state, conversation: conversation)
        }
    }

    /// What the strip shows: what the turn that runs has changed so far and the person has not taken back. Nothing
    /// while an earlier message is written again, nor once the turn is over, also after a move to the terminal and
    /// back or a relaunch: the turn's card in the column says it then.
    @MainActor static func files(of conversation: ChatSessionController) -> [DiffModel] {
        guard conversation.editing == nil, let open = conversation.transcript.openTurn else { return [] }
        return ChatRevert.remaining(ChatChanges.of(open, in: conversation.folder), reverted: conversation.reverted)
    }

    /// The files' names, the first few.
    static func names(_ files: [DiffModel], folder: String) -> String {
        let names = files.prefix(3).map { ($0.path as NSString).lastPathComponent }
        return names.joined(separator: ", ") + (files.count > 3 ? " and \(files.count - 3) more" : "")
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
    /// What the strip says of the files outside the project, if any: that all are, or how many.
    static func outside(_ files: [DiffModel], folder: String) -> String? {
        let count = files.filter { ChatChanges.outside($0.path, folder: folder) }.count
        if count == 0 { return nil }
        return count == files.count ? outsideWords : "\(count) outside the project"
    }
}

/// The chat's changes, file by file, each part with Revert, each file with Open and Revert File. A file outside the
/// chat's folder is shown apart, with Open and no Revert.
struct ChatReviewSheet: View {
    let state: PickerState
    let conversation: ChatSessionController
    @Environment(\.dismiss) private var dismiss
    @State private var folded: Set<String> = []
    @State private var problem: String?
    @State private var asking: Asking?

    /// A revert of more than a part, which is asked about first.
    enum Asking: Identifiable, Equatable {
        case file(DiffModel)
        case all
        var id: String { if case .file(let file) = self { "file:" + file.path } else { "all" } }
    }

    var body: some View {
        let files = conversation.standing
        let (inside, outside) = Self.parted(files, folder: conversation.folder)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Changes in This Chat").font(.headline)
                    HStack(spacing: 6) {
                        Text(files.count == 1 ? "1 file" : "\(files.count) files").foregroundStyle(ChatInk.secondary)
                        ChatCounts(added: files.reduce(0) { $0 + $1.added }, removed: files.reduce(0) { $0 + $1.removed })
                    }
                    .font(.callout)
                }
                Spacer()
                if inside.count > 1 {
                    Button("Revert All…") { asking = .all }
                }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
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
            if files.isEmpty {
                ContentUnavailableView("Nothing Changed", systemImage: "checkmark.circle",
                                       description: Text("What the chat changed has been taken back, or it changed nothing."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(inside, id: \.path) { file in fileCard(file) }
                        // A write outside the chat's folder shows with the rest, where the person looks, and is not
                        // put back from here: Open shows it.
                        if !outside.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Outside the Project").font(.subheadline.weight(.semibold))
                                Text("Changed outside the chat’s folder. Review doesn’t take these back; open them to check.")
                                    .font(.callout).foregroundStyle(ChatInk.secondary)
                            }
                            .padding(.top, inside.isEmpty ? 0 : 8)
                            .accessibilityElement(children: .combine)
                            ForEach(outside, id: \.path) { file in fileCard(file, outside: true) }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(minWidth: 640, idealWidth: 760, minHeight: 420, idealHeight: 620)
        .background(ChatColumn.page)
        .environment(\.chatLinks, ChatLinks(folder: conversation.folder, editor: state.editor))
        .confirmationDialog(asking.map(title) ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            presenting: asking) { asked in
            Button(asked == .all ? "Revert All" : "Revert File", role: .destructive) { revert(asked) }
            Button("Cancel", role: .cancel) {}
        } message: { asked in
            Text(message(asked))
        }
    }

    private func fileCard(_ file: DiffModel, outside: Bool = false) -> some View {
        let open = !folded.contains(file.path)
        let url = ChatFiles.resolve(file.path, folder: conversation.folder)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        if open { folded.insert(file.path) } else { folded.remove(file.path) }
                    }
                } label: {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(ChatInk.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(open ? "Hide the changes" : "Show the changes")
                ChatPathLink(path: file.path, shown: ChatToolWords.short(file.path, folder: conversation.folder))
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle)
                if file.created { ChatFileBadge(words: "New") } else if file.deleted { ChatFileBadge(words: "Deleted") }
                Spacer(minLength: 8)
                ChatCounts(added: file.added, removed: file.removed).font(.callout)
                if let url, !file.deleted {
                    Button("Open") { ChatFiles.open(url, line: file.hunks.first.map { max(1, $0.newStart) }, editor: state.editor) }
                        .controlSize(.small)
                }
                if !outside {
                    Button("Revert File…") { asking = .file(file) }
                        .controlSize(.small)
                        .disabled(file.binary)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            if open, !file.binary {
                ForEach(Array(file.hunks.enumerated()), id: \.offset) { index, hunk in
                    Divider()
                    hunkView(hunk, of: file, index: index, outside: outside)
                }
            }
        }
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line))
    }

    private func hunkView(_ hunk: DiffModel.Hunk, of file: DiffModel, index: Int, outside: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(file.numbered ? ChatReviewSheet.place(hunk) : "Change \(index + 1)")
                    .font(.caption).foregroundStyle(ChatInk.secondary)
                Spacer()
                if !outside {
                    Button("Revert") { revert([index], of: file) }
                        .controlSize(.small)
                        .help("Put these lines back as they were")
                }
            }
            ChatDiffView(diff: DiffModel(path: file.path, hunks: [hunk], numbered: file.numbered), limit: 4000)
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
        if count == 0 { return "Removed after line \(hunk.newStart)" }
        return count == 1 ? "Line \(hunk.newStart)" : "Lines \(hunk.newStart)–\(hunk.newStart + count - 1)"
    }

    private func title(_ asked: Asking) -> String {
        switch asked {
        case .all: "Revert all the chat’s changes?"
        case .file(let file): "Revert \((file.path as NSString).lastPathComponent)?"
        }
    }

    private func message(_ asked: Asking) -> String {
        switch asked {
        case .all:
            let outside = !Self.parted(conversation.standing, folder: conversation.folder).outside.isEmpty
            return "Every file goes back as it was before the chat changed it, and files the chat made go to the Trash."
                + (outside ? " Files outside the project stay as they are." : "")
        case .file(let file):
            if file.created { return "The chat made this file. It goes to the Trash." }
            return "Its \(file.hunks.count == 1 ? "change goes" : "\(file.hunks.count) changes go") back as they were before the chat made them."
        }
    }

    private func revert(_ parts: [Int], of file: DiffModel) {
        do {
            try conversation.revert(parts, of: file)
            problem = nil
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func revert(_ asked: Asking) {
        let files: [DiffModel] = switch asked {
        case .all: Self.parted(conversation.standing, folder: conversation.folder).inside
        case .file(let file): [file]
        }
        var failed: [String] = []
        for file in files {
            do { try conversation.revert([], of: file, whole: true) } catch {
                failed.append((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
        problem = failed.isEmpty ? nil : failed.joined(separator: " ")
    }
}
