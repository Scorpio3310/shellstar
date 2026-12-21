import SwiftUI
import AppKit

// What the chat changed, for every harness: a strip over the composer, "3 files changed +24 −7", and a sheet to read the
// changes file by file and to take back a part of a file, a whole file, or all of it. The changes are what the harness
// said its tools did (an edit's diff, Codex's turn diff); a part that was taken back is left out of them from then on.

/// Takes a change back in the file on disk: the lines it made are found, where the change says or nearest to it, and
/// put back as they were. A file that has changed there since is left as it is.
enum ChatRevert {
    enum Failure: LocalizedError, Equatable {
        /// The lines the change made are not in the file any more.
        case changed(String)
        case missing(String)
        case binary(String)

        var errorDescription: String? {
            switch self {
            case .changed(let name): "\(name) has changed there since, so that part could not be put back."
            case .missing(let name): "\(name) is not there any more."
            case .binary(let name): "\(name) is not text, so it cannot be put back here."
            }
        }
    }

    /// A part of a file by what it says, to know it again once taken back.
    static func key(_ path: String, _ hunk: DiffModel.Hunk) -> String {
        path + "\u{1}" + hunk.lines.map { ($0.kind == .added ? "+" : $0.kind == .removed ? "-" : " ") + $0.text }.joined(separator: "\n")
    }

    /// What is left of the changes once the parts in `reverted` are left out. A file left with no part goes, unless it
    /// had none to begin with: a binary file, or one made empty.
    static func remaining(_ files: [DiffModel], reverted: Set<String>) -> [DiffModel] {
        guard !reverted.isEmpty else { return files }
        return files.compactMap { file in
            if reverted.contains(key(file.path, DiffModel.Hunk(oldStart: 0, newStart: 0, lines: []))) { return nil }
            var kept = file
            kept.hunks = file.hunks.filter { !reverted.contains(key(file.path, $0)) }
            return kept.hunks.isEmpty && !file.hunks.isEmpty ? nil : kept
        }
    }
    /// The key of a whole file taken back, as a file with no parts of its own (a binary one, an empty one) is.
    static func whole(_ path: String) -> String { key(path, DiffModel.Hunk(oldStart: 0, newStart: 0, lines: [])) }

    /// The lines of a text, and whether it ends with a line break.
    private static func lines(_ text: String) -> (lines: [String], broken: Bool) {
        guard !text.isEmpty else { return ([], false) }
        var lines = text.components(separatedBy: "\n")
        let broken = lines.last == ""
        if broken { lines.removeLast() }
        return (lines, broken)
    }

    /// The text with the hunk taken back, or nil where the lines it made are not in the text.
    static func reverted(_ text: String, _ hunk: DiffModel.Hunk) -> String? {
        var (all, broken) = lines(text)
        let made = hunk.lines.filter { $0.kind != .removed }.map(\.text)
        let before = hunk.lines.filter { $0.kind != .added }.map(\.text)
        // Where the change says it is; with no line of its own, the line it comes after.
        let said = made.isEmpty ? hunk.newStart : max(0, hunk.newStart - 1)
        guard let at = place(made, in: all, near: said) else { return nil }
        all.replaceSubrange(at ..< at + made.count, with: before)
        if all.isEmpty { return "" }
        return all.joined(separator: "\n") + (broken || text.isEmpty ? "\n" : "")
    }

    /// Where the lines are in the file, nearest to `near` first.
    private static func place(_ lines: [String], in all: [String], near: Int) -> Int? {
        guard !lines.isEmpty else { return min(max(0, near), all.count) }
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

    /// The file's path on disk: as the change names it, absolute or in the project.
    static func url(_ path: String, folder: String) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        return expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : URL(fileURLWithPath: folder).appendingPathComponent(expanded)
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

    /// Takes back the parts of a file, the last made first, all or none. A file the chat made goes to the Trash; one it
    /// deleted is written again from the lines it had. Returns the keys of what was taken back.
    @discardableResult
    static func revert(_ hunks: [DiffModel.Hunk], of file: DiffModel, folder: String, whole: Bool = false) throws -> [String] {
        let url = url(file.path, folder: folder), name = url.lastPathComponent
        if file.binary { throw Failure.binary(name) }
        let manager = FileManager.default
        if whole, file.created {
            guard manager.fileExists(atPath: url.path) else { throw Failure.missing(name) }
            try manager.trashItem(at: url, resultingItemURL: nil)
            return file.hunks.map { key(file.path, $0) } + [Self.whole(file.path)]
        }
        if whole, file.deleted, !manager.fileExists(atPath: url.path) {
            let old = file.hunks.flatMap { $0.lines.filter { $0.kind != .added }.map(\.text) }
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (old.isEmpty ? "" : old.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            return file.hunks.map { key(file.path, $0) } + [Self.whole(file.path)]
        }
        guard let data = manager.contents(atPath: url.path) else { throw Failure.missing(name) }
        guard var text = String(data: data, encoding: .utf8) else { throw Failure.binary(name) }
        for hunk in hunks.reversed() {
            guard let next = reverted(text, hunk) else { throw Failure.changed(name) }
            text = next
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
        return hunks.map { key(file.path, $0) }
    }
}

extension ChatSessionController {
    /// What the chat changed that has not been taken back, file by file.
    var standing: [DiffModel] { ChatRevert.remaining(chatDiff, reverted: reverted) }

    /// Takes back one part of a file, or the whole file, and leaves it out of the changes from then on.
    func revert(_ hunks: [DiffModel.Hunk], of file: DiffModel, whole: Bool = false) throws {
        let keys = try ChatRevert.revert(hunks, of: file, folder: folder, whole: whole)
        reverted.formUnion(keys)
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
            Image(systemName: "plusminus").font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(files.count == 1 ? "1 file changed" : "\(files.count) files changed").fontWeight(.medium)
            ChatCounts(added: files.reduce(0) { $0 + $1.added }, removed: files.reduce(0) { $0 + $1.removed })
            Text(ChatChangesStrip.names(files, folder: conversation.folder))
                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            Button("Review") { reviewing = true }
                .controlSize(.small)
                .help("Read what the chat changed, and take back what you don’t want")
        }
        .font(.callout)
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 6)
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ChatColumn.line))
        .accessibilityElement(children: .combine)
        .sheet(isPresented: $reviewing) {
            ChatReviewSheet(state: state, conversation: conversation)
        }
    }

    /// The files' names, the first few.
    static func names(_ files: [DiffModel], folder: String) -> String {
        let names = files.prefix(3).map { ($0.path as NSString).lastPathComponent }
        return names.joined(separator: ", ") + (files.count > 3 ? " and \(files.count - 3) more" : "")
    }
}

/// The chat's changes, file by file, each part with Revert, each file with Open and Revert File.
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
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Changes in This Chat").font(.headline)
                    HStack(spacing: 6) {
                        Text(files.count == 1 ? "1 file" : "\(files.count) files").foregroundStyle(.secondary)
                        ChatCounts(added: files.reduce(0) { $0 + $1.added }, removed: files.reduce(0) { $0 + $1.removed })
                    }
                    .font(.callout)
                }
                Spacer()
                if files.count > 1 {
                    Button("Revert All…") { asking = .all }
                }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            Divider()
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.secondary)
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
                        ForEach(files, id: \.path) { file in fileCard(file) }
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

    private func fileCard(_ file: DiffModel) -> some View {
        let open = !folded.contains(file.path)
        let url = ChatFiles.resolve(file.path, folder: conversation.folder)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        if open { folded.insert(file.path) } else { folded.remove(file.path) }
                    }
                } label: {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(open ? "Hide the changes" : "Show the changes")
                ChatPathLink(path: file.path, shown: ChatToolWords.short(file.path, folder: conversation.folder))
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle)
                if file.created { badge("New") } else if file.deleted { badge("Deleted") }
                Spacer(minLength: 8)
                ChatCounts(added: file.added, removed: file.removed).font(.callout)
                if let url, !file.deleted {
                    Button("Open") { ChatFiles.open(url, line: file.hunks.first.map { max(1, $0.newStart) }, editor: state.editor) }
                        .controlSize(.small)
                }
                Button("Revert File…") { asking = .file(file) }
                    .controlSize(.small)
                    .disabled(file.binary)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            if open, !file.binary {
                ForEach(Array(file.hunks.enumerated()), id: \.offset) { index, hunk in
                    Divider()
                    hunkView(hunk, of: file, index: index)
                }
            }
        }
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ChatColumn.line))
    }

    private func hunkView(_ hunk: DiffModel.Hunk, of file: DiffModel, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(file.numbered ? ChatReviewSheet.place(hunk) : "Change \(index + 1)")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Revert") { revert([hunk], of: file) }
                    .controlSize(.small)
                    .help("Put these lines back as they were")
            }
            ChatDiffView(diff: DiffModel(path: file.path, hunks: [hunk], numbered: file.numbered), limit: 4000)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func badge(_ words: String) -> some View {
        Text(words).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(ChatColumn.well, in: Capsule())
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
            return "Every file goes back as it was before the chat changed it, and files the chat made go to the Trash."
        case .file(let file):
            if file.created { return "The chat made this file. It goes to the Trash." }
            return "Its \(file.hunks.count == 1 ? "change goes" : "\(file.hunks.count) changes go") back as they were before the chat made them."
        }
    }

    private func revert(_ hunks: [DiffModel.Hunk], of file: DiffModel) {
        do {
            try conversation.revert(hunks, of: file)
            problem = nil
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func revert(_ asked: Asking) {
        let files: [DiffModel] = switch asked {
        case .all: conversation.standing
        case .file(let file): [file]
        }
        var failed: [String] = []
        for file in files {
            do { try conversation.revert(file.hunks, of: file, whole: true) } catch {
                failed.append((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
        problem = failed.isEmpty ? nil : failed.joined(separator: " ")
    }
}
