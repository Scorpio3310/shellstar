import Foundation
import os
import SwiftUI
import AppKit

// The composer's `@`: the project's files and folders in a list above the composer, as the `/` menu is, found as the
// person types. The one chosen goes in the text as `@path`, the way Claude Code takes a file in its prompt and the
// way the other harnesses read a path; the composer shows the files the text mentions as chips above it.

/// The project's files, as git knows them where the folder is in a repository (tracked and untracked ones, without
/// what `.gitignore` leaves out), and as found on the disk elsewhere. Changed files first.
struct ChatFileIndex: Equatable, Sendable {
    /// Paths from the project's folder, files and folders alike: a folder's ends with a slash.
    var paths: [String] = []
    /// The files git says are changed, by their path.
    var changed: Set<String> = []
    /// More files than the index holds: the list stops at `limit`.
    var cut = false

    static let limit = 40_000

    /// Reads the folder's files. In a repository through git, where `Git.question` says git may be asked there;
    /// elsewhere, or when git does not answer in time, from the disk, without hidden files and the usual folders
    /// of what a build or a package manager made.
    @concurrent static func scan(_ folder: String, tool: String? = Git.tool(), patience: Duration = .seconds(4)) async -> ChatFileIndex {
        if let tool, let asked = Git.question(folder), let status = asked.firstIndex(of: "status") {
            let base = Array(asked[..<status])
            if let listed = await run(tool, base + ["ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", "."], patience: patience) {
                let files = listed.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
                let changes = await run(tool, base + ["status", "--porcelain", "-z", "--ignore-submodules=dirty", "--", "."], patience: patience)
                // git status names paths from the repository's top, and the project can be a folder in it.
                var inside = ""
                if let top = Git.place(for: folder)?.top.resolvingSymlinksInPath().path {
                    let here = URL(fileURLWithPath: folder).resolvingSymlinksInPath().path
                    if here.hasPrefix(top + "/") { inside = String(here.dropFirst(top.count + 1)) + "/" }
                }
                let changed = (changes.map(Self.changed) ?? []).compactMap { $0.hasPrefix(inside) ? String($0.dropFirst(inside.count)) : nil }
                return ChatFileIndex(files: files, changed: Set(changed))
            }
        }
        return walk(folder)
    }

    /// An index of these files, with their folders.
    init(files: [String], changed: Set<String> = []) {
        var folders = Set<String>(), seen = Set<String>(), paths: [String] = []
        for file in files where !file.isEmpty && seen.insert(file).inserted {
            if paths.count >= Self.limit { cut = true; break }
            paths.append(file)
            var parent = (file as NSString).deletingLastPathComponent
            while !parent.isEmpty, folders.insert(parent + "/").inserted { parent = (parent as NSString).deletingLastPathComponent }
        }
        self.paths = folders.sorted() + paths
        self.changed = changed
    }
    init() {}

    /// The paths `git status --porcelain -z` names, renamed ones by their new name.
    static func changed(_ output: Data) -> Set<String> {
        var found = Set<String>(), skip = false
        for entry in output.split(separator: 0) {
            if skip { skip = false; continue }
            let line = String(decoding: entry, as: UTF8.self)
            guard line.count > 3 else { continue }
            let code = line.prefix(2)
            found.insert(String(line.dropFirst(3)))
            // A rename or copy says the old name next, as an entry of its own.
            if code.contains("R") || code.contains("C") { skip = true }
        }
        return found
    }

    /// Folders that are what a tool made, not what the project is.
    static let skipped: Set<String> = ["node_modules", "build", "dist", ".build", "DerivedData", "Pods", "target", "vendor", "__pycache__", "venv"]

    /// The files of a folder that is no repository, as the disk has them.
    static func walk(_ folder: String) -> ChatFileIndex {
        guard let walker = FileManager.default.enumerator(atPath: folder) else { return ChatFileIndex() }
        var files: [String] = []
        while let path = walker.nextObject() as? String {
            let name = (path as NSString).lastPathComponent
            let type = walker.fileAttributes?[.type] as? FileAttributeType
            if type == .typeDirectory {
                // Hidden folders, what a tool made, and packages such as an app, whose insides are no project's files.
                if name.hasPrefix(".") || skipped.contains(name) || name.hasSuffix(".app") {
                    walker.skipDescendants()
                }
                continue
            }
            guard type == .typeRegular, !name.hasPrefix(".") else { continue }
            files.append(path)
            if files.count > limit { break }
        }
        var index = ChatFileIndex(files: files.sorted())
        index.cut = files.count > limit
        return index
    }

    /// git's output, or nil when it failed or took longer than `patience`.
    private static func run(_ tool: String, _ arguments: [String], patience: Duration) async -> Data? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        // As `Git.changes` asks: nothing of the app's own git settings, nothing fetched, no prompt.
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
            .merging(["GIT_NO_LAZY_FETCH": "1", "GIT_TERMINAL_PROMPT": "0"]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let output = pipe.fileHandleForReading
        let data = OSAllocatedUnfairLock(initialState: Data()), drained = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            var buffer = [UInt8](repeating: 0, count: 1 << 16)
            while case let count = read(output.fileDescriptor, &buffer, buffer.count), count > 0 {
                let chunk = Array(buffer[..<count])
                // Far more than an index holds: the rest is not read, and git is stopped at the deadline.
                if data.withLock({ $0.append(contentsOf: chunk); return $0.count }) > 64 << 20 { break }
            }
            drained.signal()
        }
        let deadline = ContinuousClock.now + patience
        while process.isRunning {
            if Task.isCancelled || ContinuousClock.now >= deadline {
                process.terminate()
                try? await Task.sleep(for: .milliseconds(200))
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                return nil
            }
            try? await Task.sleep(for: .milliseconds(15))
        }
        let complete = { drained.wait(timeout: .now() + 1) == .success }()
        guard complete, process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        return data.withLock { $0 }
    }

    /// The index of each folder, read again when it is older than `fresh`.
    @MainActor private static var kept: [String: (index: ChatFileIndex, at: ContinuousClock.Instant)] = [:]

    /// The folder's index as it was read last, if it was.
    @MainActor static func of(cached folder: String) -> ChatFileIndex? { kept[folder]?.index }

    /// The folder's index: the one read lately, or a new one.
    @MainActor static func of(_ folder: String, fresh: Duration = .seconds(15)) async -> ChatFileIndex {
        if let kept = kept[folder], ContinuousClock.now - kept.at < fresh { return kept.index }
        let index = await scan(folder)
        kept[folder] = (index, ContinuousClock.now)
        return index
    }
}

/// The `@` list for what the composer holds: the files and folders that match what follows the `@`.
struct ChatMentionMenu: Equatable {
    struct Row: Equatable, Identifiable {
        var path: String
        /// Where the typed letters matched in `path`, by offset.
        var matched: [Int] = []
        var changed = false

        var id: String { path }
        var folder: Bool { path.hasSuffix("/") }
        /// The file's own name.
        var name: String { folder ? (String(path.dropLast()) as NSString).lastPathComponent + "/" : (path as NSString).lastPathComponent }
        /// The folder it is in, or nothing at the project's top.
        var place: String {
            let parent = ((folder ? String(path.dropLast()) : path) as NSString).deletingLastPathComponent
            return parent.isEmpty ? "" : parent + "/"
        }
    }

    var query: String
    var rows: [Row]
    /// How many paths the index has, for the list's head.
    var total: Int

    static let most = 60

    /// The `@` that is being typed at the end of the text, and what follows it: an `@` at the start or after a space,
    /// and no space after it. Nil while there is none, as in an e-mail address.
    static func query(_ draft: String) -> (at: String.Index, query: String)? {
        guard let at = draft.lastIndex(of: "@") else { return nil }
        if at > draft.startIndex, !draft[draft.index(before: at)].isWhitespace { return nil }
        let rest = draft[draft.index(after: at)...]
        guard !rest.contains(where: \.isWhitespace), !rest.hasPrefix("\"") else { return nil }
        return (at, String(rest))
    }

    init(index: ChatFileIndex, query: String) {
        self.query = query
        total = index.paths.count
        let needle = query.lowercased()
        guard !needle.isEmpty else {
            // The changed files first, then what is at the project's top.
            let changed = index.paths.filter { index.changed.contains($0) }.sorted()
            let top = index.paths.filter { !index.changed.contains($0) }.sorted { Self.depth($0) != Self.depth($1) ? Self.depth($0) < Self.depth($1) : $0 < $1 }
            rows = (changed + top).prefix(Self.most).map { Row(path: $0, changed: index.changed.contains($0)) }
            return
        }
        var scored: [(score: Int, row: Row)] = []
        for path in index.paths {
            guard let (score, matched) = Self.match(path, needle) else { continue }
            scored.append((score, Row(path: path, matched: matched, changed: index.changed.contains(path))))
        }
        scored.sort {
            if $0.score != $1.score { return $0.score < $1.score }
            if $0.row.changed != $1.row.changed { return $0.row.changed }
            if $0.row.path.count != $1.row.path.count { return $0.row.path.count < $1.row.path.count }
            return $0.row.path < $1.row.path
        }
        rows = scored.prefix(Self.most).map(\.row)
    }

    private static func depth(_ path: String) -> Int { path.dropLast(path.hasSuffix("/") ? 1 : 0).count { $0 == "/" } }

    /// How well `path` matches, least best, and where: the name begins with it, has it, a part of the path begins
    /// with it, the path has it, or its letters are in it in order.
    static func match(_ path: String, _ needle: String) -> (Int, [Int])? {
        let lower = path.lowercased()
        let trimmed = path.hasSuffix("/") ? String(lower.dropLast()) : lower
        let nameStart = trimmed.lastIndex(of: "/").map { trimmed.distance(from: trimmed.startIndex, to: $0) + 1 } ?? 0
        let name = String(trimmed.dropFirst(nameStart))
        func span(_ start: Int) -> [Int] { Array(start ..< start + needle.count) }
        if name.hasPrefix(needle) { return (0, span(nameStart)) }
        if let range = name.range(of: needle) { return (1, span(nameStart + name.distance(from: name.startIndex, to: range.lowerBound))) }
        if let range = lower.range(of: needle) {
            let start = lower.distance(from: lower.startIndex, to: range.lowerBound)
            let partStart = start == 0 || Array(lower)[start - 1] == "/"
            return (partStart ? 2 : 3, span(start))
        }
        guard needle.count >= 2 else { return nil }
        var offsets: [Int] = [], wanted = needle.startIndex
        for (offset, character) in lower.enumerated() where wanted < needle.endIndex && character == needle[wanted] {
            offsets.append(offset)
            wanted = needle.index(after: wanted)
        }
        return wanted == needle.endIndex ? (4, offsets) : nil
    }
}

/// A mention of a file in the text.
enum ChatMention {
    /// `@path`, in quotes when the path has a space, as Claude Code reads it.
    static func token(_ path: String) -> String {
        path.contains(where: \.isWhitespace) ? "@\"\(path)\"" : "@" + path
    }

    /// The text with the `@` being typed at its end replaced by the mention of `path`, and a space after it.
    static func insert(_ path: String, into draft: String) -> String {
        guard let (at, _) = ChatMentionMenu.query(draft) else { return draft + token(path) + " " }
        return String(draft[..<at]) + token(path) + " "
    }

    /// The paths the text mentions with `@`, in order, each once: `@path` and `@"a path"`. Only those `exists` says
    /// are there count, so an e-mail address or a handle is no mention.
    static func paths(in text: String, exists: (String) -> Bool) -> [String] {
        var found: [String] = []
        let pattern = /(?:^|\s)@(?:"([^"\n]+)"|([^\s"]+))/
        for match in text.matches(of: pattern) {
            guard let path = (match.output.1 ?? match.output.2).map(String.init) else { continue }
            let clean = path.hasSuffix("/") || path.count < 2 ? path : String(path.trimmingSuffix { ",.;:!?)".contains($0) })
            if !found.contains(clean), exists(clean) { found.append(clean) }
        }
        return found
    }

    /// The paths the text mentions that are in `folder`.
    static func paths(in text: String, folder: String) -> [String] {
        paths(in: text) { path in
            let full = path.hasPrefix("/") ? path : (folder as NSString).appendingPathComponent(path)
            return FileManager.default.fileExists(atPath: full)
        }
    }

    /// The text without the mention of `path`.
    static func remove(_ path: String, from text: String) -> String {
        var text = text
        for token in [token(path) + " ", token(path)] {
            if let range = text.range(of: token) { text.removeSubrange(range); break }
        }
        return text
    }
}

private extension String {
    func trimmingSuffix(while drop: (Character) -> Bool) -> Substring {
        var end = endIndex
        while end > startIndex, drop(self[index(before: end)]) { end = index(before: end) }
        return self[..<end]
    }
}

// MARK: Views

/// The `@` list above the composer, in the `/` menu's style: the project's files, the chosen one marked.
struct ChatMentionMenuView: View {
    let menu: ChatMentionMenu
    let chosen: Int
    let loading: Bool
    var hover: (Int) -> Void = { _ in }
    let choose: (ChatMentionMenu.Row) -> Void

    var body: some View {
        let rows = menu.rows
        VStack(spacing: 0) {
            if rows.isEmpty {
                Text(loading ? "Reading the project’s files…" : menu.query.isEmpty ? "No files in this project" : "No file matches “@\(menu.query)”.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).frame(height: 40)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(sections, id: \.title) { section in
                                ChatPopoverHeader(title: section.title, note: section.note)
                                ForEach(section.rows, id: \.self) { index in
                                    ChatMentionRow(row: rows[index], selected: index == chosen, column: column)
                                        .id(rows[index].id)
                                        .onHover { if $0 { hover(index) } }
                                        .onTapGesture { choose(rows[index]) }
                                }
                            }
                        }
                        .padding(6)
                    }
                    .scrollIndicators(.automatic)
                    .frame(height: min(ChatSlashMenuView.tallest, height))
                    .onChange(of: chosen) { _, now in
                        guard rows.indices.contains(now) else { return }
                        proxy.scrollTo(rows[now].id)
                    }
                }
            }
            Divider().opacity(0.6)
            ChatKeyHints(hints: [("↑↓", "Choose"), ("⇥", "Insert"), ("↩", "Insert"), ("esc", "Close")])
        }
        .frame(width: ChatSlashMenuView.width)
        .chatPopoverCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Files to mention")
    }

    /// The changed files, then the rest, with nothing typed; the matches, with something.
    private var sections: [(title: String, note: String, rows: [Int])] {
        let rows = menu.rows
        let more = menu.total > rows.count ? "\(rows.count) of \(menu.total)" : "\(rows.count)"
        guard menu.query.isEmpty else { return [("Files and folders", more, Array(rows.indices))] }
        let changed = rows.indices.filter { rows[$0].changed }, rest = rows.indices.filter { !rows[$0].changed }
        return [("Changed", "uncommitted", changed), ("In this project", loading ? "reading…" : "\(menu.total) files and folders", rest)]
            .filter { !$0.rows.isEmpty }
    }

    var height: CGFloat {
        CGFloat(sections.count) * ChatSlashMenuView.headerHeight + CGFloat(menu.rows.count) * ChatSlashMenuView.rowHeight + 12
    }

    /// Where every row's folder starts: after the widest name of the list, at most `widestName`.
    var column: CGFloat {
        ChatPopoverColumn.width(menu.rows.map { ChatPopoverColumn.measure($0.name, .systemFont(ofSize: 13, weight: .bold)) }, most: Self.widestName)
    }
    static let widestName: CGFloat = 200
}

/// One file or folder in the `@` list: its symbol, its name with the matched letters bold, and where it is.
struct ChatMentionRow: View {
    let row: ChatMentionMenu.Row
    let selected: Bool
    /// The width of the name: the folder starts after it, in every row of the list.
    var column: CGFloat = ChatMentionMenuView.widestName

    var body: some View {
        let start = row.path.count - row.name.count
        HStack(spacing: 7) {
            Image(systemName: row.folder ? "folder" : ChatMentionRow.symbol(row.path))
                .font(.system(size: 12)).frame(width: 18).foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            Text(ChatMentionRow.bold(row.name, row.matched.map { $0 - start }))
                .lineLimit(1).truncationMode(.middle)
                .frame(width: column, alignment: .leading)
            Text(row.place).font(.caption).lineLimit(1).truncationMode(.head)
                .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                .frame(maxWidth: .infinity, alignment: .leading)
            if row.changed {
                Text("Changed").font(.caption2.weight(.medium))
                    .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.orange))
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 8).frame(height: ChatSlashMenuView.rowHeight)
        .background(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The letters at `offsets` bold.
    static func bold(_ text: String, _ offsets: [Int]) -> AttributedString {
        var result = AttributedString()
        let marked = Set(offsets)
        for (offset, character) in text.enumerated() {
            var piece = AttributedString(String(character))
            piece.font = .system(size: 13, weight: marked.contains(offset) ? .bold : .medium)
            result += piece
        }
        return result
    }

    static func symbol(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "ico": "photo"
        case "md", "txt", "rtf": "doc.text"
        case "json", "yml", "yaml", "toml", "plist", "xml": "curlybraces"
        case "": "doc"
        default: "chevron.left.forwardslash.chevron.right"
        }
    }
}

/// The files the text mentions, above it, each a chip with its name; × takes the mention out of the text.
struct ChatMentionChips: View {
    let paths: [String]
    let remove: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(paths, id: \.self) { path in
                    HStack(spacing: 4) {
                        Image(systemName: path.hasSuffix("/") ? "folder" : ChatMentionRow.symbol(path)).foregroundStyle(.secondary)
                        Text("@" + (path.hasSuffix("/") ? (String(path.dropLast()) as NSString).lastPathComponent + "/" : (path as NSString).lastPathComponent))
                            .lineLimit(1)
                        Button("Remove", systemImage: "xmark.circle.fill") { remove(path) }
                            .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                            .help("Take the mention out")
                    }
                    .font(.caption)
                    .padding(.leading, 8).padding(.trailing, 4).padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                    .help(path)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Mentions " + path)
                }
            }
        }
    }
}
