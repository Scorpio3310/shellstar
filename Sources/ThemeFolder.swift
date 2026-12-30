import Foundation
import Observation

// Where the themes of one's own lie: `themes` in the settings folder, a file each, and `reading-theme` with the name of the file that is chosen. Without
// one Your Own is Colour with the four colours of `reading-colours`, as in every version before; with one these are written beside it, for those versions.

struct ThemeFolder: Sendable {
    static let name = "themes"
    /// The file beside the folder that says which theme is chosen.
    static let chosen = "reading-theme"
    /// Where Reset keeps a theme as it was. What lies in a folder is no theme of the menu.
    static let aside = "Before Reset"
    /// More than anybody has. What is beyond isn't looked at.
    static let most = 200

    let url: URL

    /// What tells a file from the one that was there before: editors put another in its place.
    struct Mark: Equatable, Sendable {
        var changed: Int, nanoseconds: Int, size: Int64, number: UInt64
        /// When something else of it was changed, such as who may read it.
        var touched: Int, touchedNanoseconds: Int
        init(_ info: stat) {
            (changed, nanoseconds, size, number) = (info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec, info.st_size, UInt64(info.st_ino))
            (touched, touchedNanoseconds) = (info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec)
        }
    }
    enum Unread: Error, Equatable { case gone, large, notText }

    /// The files that may be themes, by name.
    func files() -> [(file: String, mark: Mark)] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).filter { !$0.hasPrefix(".") && $0.lowercased().hasSuffix(".json") }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.prefix(Self.most).compactMap { name in mark(name).map { (name, $0) } }
    }
    private func mark(_ file: String) -> Mark? {
        var info = stat()
        guard stat(url.appendingPathComponent(file).path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return Mark(info)
    }
    func text(_ file: String) throws(Unread) -> String { try Self.text(url.appendingPathComponent(file)) }
    /// All of a file that is no larger than a theme may be. Never a pipe or a device, which could keep the app waiting.
    static func text(_ url: URL) throws(Unread) -> String {
        let open = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard open >= 0 else { throw .gone }
        defer { close(open) }
        var info = stat()
        guard fstat(open, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw .gone }
        guard info.st_size <= ThemeFile.most else { throw .large }
        var bytes = [UInt8](repeating: 0, count: ThemeFile.most + 1), count = 0
        while count < bytes.count {
            let read = bytes[count...].withUnsafeMutableBytes { Darwin.read(open, $0.baseAddress, $0.count) }
            guard read >= 0 else { throw .gone }
            if read == 0 { break }
            count += read
        }
        guard count <= ThemeFile.most else { throw .large }
        guard let text = String(bytes: bytes[..<count], encoding: .utf8) else { throw .notText }
        return text
    }

    /// Where the file is in truth: people keep their settings elsewhere and link to them, and a link has to stay one.
    func place(_ file: String) -> URL { url.appendingPathComponent(file).resolvingSymlinksInPath() }
    func put(_ text: String, in file: String) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data(text.utf8).write(to: place(file), options: .atomic)
    }

    /// A new file under a name that is free, and never over one that is there: the app may not have seen it yet, or another copy of the app has just made
    /// it. `known`: the themes as the app knows them. `text`: what is in it, by the name it gets.
    func add(_ name: String, among known: [ThemeKeeper.Theme], _ text: (String) throws -> String) throws -> ThemeKeeper.Theme {
        let manager = FileManager.default, draft = url.appendingPathComponent(".new-" + UUID().uuidString)
        try manager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: draft) }
        var taken = known
        for _ in 0 ... Self.most {
            let theme = ThemeKeeper.Theme(file: Self.file(Self.free(name, among: taken)), name: Self.free(name, among: taken))
            let data = Data(try text(theme.name).utf8), place = url.appendingPathComponent(theme.file)
            try data.write(to: draft)
            if renamex_np(draft.path, place.path, UInt32(RENAME_EXCL)) == 0 { return theme }
            var why = errno
            // Not every disk can rename so. A file can be made only where none is on all of them.
            if why == ENOTSUP {
                do { try data.write(to: place, options: .withoutOverwriting); return theme } catch CocoaError.fileWriteFileExists { why = EEXIST }
            }
            guard why == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: why) ?? .EIO) }
            taken.append(theme)
        }
        throw POSIXError(.EEXIST)
    }
    func rename(_ file: String, to other: String) throws {
        let (from, to) = (url.appendingPathComponent(file).path, url.appendingPathComponent(other).path)
        // Never over another one. Where only small and large letters are otherwise, the Mac takes the two for one file.
        let done = file.lowercased() == other.lowercased() ? Darwin.rename(from, to) : renamex_np(from, to, UInt32(RENAME_EXCL))
        guard done == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// A name for the file of a theme, and one that no other has: "My Theme", "My Theme 2".
    static func file(_ name: String) -> String {
        var plain = String(name.map { "/:\\".contains($0) ? "-" : $0 }).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        // A file's name has room for 255 bytes, and a letter may have many.
        while plain.utf8.count > 180 { plain.removeLast() }
        return (plain.isEmpty ? "Theme" : plain) + ".json"
    }
    static func free(_ name: String, among taken: [ThemeKeeper.Theme]) -> String {
        let names = Set(taken.flatMap { [$0.name.lowercased(), $0.file.lowercased()] })
        func isFree(_ name: String) -> Bool { !names.contains(name.lowercased()) && !names.contains(file(name).lowercased()) }
        guard !isFree(name) else { return name }
        // "My Theme 2" is followed by "My Theme 3".
        let parts = name.split(separator: " "), number = parts.count > 1 ? parts.last.flatMap { Int($0) } : nil
        let stem = number == nil ? name : parts.dropLast().joined(separator: " ")
        return ((number ?? 1) + 1 ... Self.most * 10).lazy.map { "\(stem) \($0)" }.first(where: isFree) ?? stem + " " + UUID().uuidString
    }
}

extension Store {
    var themes: ThemeFolder { ThemeFolder(url: file(ThemeFolder.name)) }
    /// The four colours in the chosen theme's file, all else in it as the person wrote it, and beside it in the file that every version knows. `was`: what
    /// the file had as it was read last. Only what is otherwise than there is written, as somebody may be changing the rest in an editor.
    func keep(_ inks: ChatInks, where was: ChatInks?) throws {
        if let file = theme, let was, inks != was {
            guard let text = try? ThemeFile.putting(inks, where: was, in: try themes.text(file)) else { throw ThemeRefusal(words: "The theme’s file can’t be changed while there is a mistake in it.") }
            try locked { try themes.put(text, in: file) }
        }
        try setReadingInks(inks)
    }
    /// The name of the chosen theme's file.
    var theme: String? {
        guard let said = try? String(contentsOf: file(ThemeFolder.chosen), encoding: .utf8), case let name = said.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { return nil }
        return name
    }
    func setTheme(_ name: String?) throws {
        try locked {
            if let name { try Data((name + "\n").utf8).write(to: file(ThemeFolder.chosen), options: .atomic) } else if FileManager.default.fileExists(atPath: file(ThemeFolder.chosen).path) {
                try FileManager.default.removeItem(at: file(ThemeFolder.chosen))
            }
        }
    }
}

/// The themes there are, and what the chosen one says.
@MainActor @Observable final class ThemeKeeper {
    struct Theme: Identifiable, Equatable, Sendable {
        var file: String, name: String
        var id: String { file }
    }
    /// All of them, by name.
    private(set) var all: [Theme] = []
    /// The file of the chosen one. Nil: the four colours alone.
    private(set) var file: String?
    /// What it says, or said before somebody made a mistake in it.
    private(set) var read: ThemeFile?
    /// The four colours that the file has, as far as is known.
    @ObservationIgnored var inks: ChatInks?
    /// Why it can't be read as it is now.
    private(set) var mistake: String?
    /// What was drawn before the mistake is still drawn.
    var stays: Bool { mistake != nil && read != nil }
    var name: String { file.map { file in all.first { $0.file == file }?.name ?? Self.stem(file) } ?? Self.first }
    /// The whole folder isn't there, as while it is put in place anew. What was chosen stays, and what it said.
    private(set) var away = false
    private static func stem(_ file: String) -> String { ThemeFile.clean(URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent) }
    /// What the theme is called that the app writes first.
    nonisolated static let first = "My Theme"

    @ObservationIgnored private var names: [String: (mark: ThemeFolder.Mark, name: String)] = [:]
    @ObservationIgnored private var mark: ThemeFolder.Mark?
    /// Asks for another look a moment later.
    @ObservationIgnored fileprivate(set) var second: Task<Void, Never>?
    /// How many views are there that show the theme, and what watches the folder for them.
    @ObservationIgnored fileprivate(set) var watchers = 0
    @ObservationIgnored fileprivate(set) var watch: FolderWatch?
    @ObservationIgnored fileprivate var watched: Set<String> = []

    enum Look: Equatable {
        case done
        /// Something isn't right that may be so for a moment alone, as while an editor puts the new file in the old one's place.
        case unsure
        /// The chosen file isn't there any more, and this one comes next, if there is one.
        case gone(next: String?)
    }

    /// Looks what is in the folder now. `sure`: what isn't right was so a moment ago too.
    func look(_ store: Store, sure: Bool) -> Look {
        let folder = store.themes, chosen = store.theme, files = folder.files()
        let gone = chosen != nil && files.isEmpty && !FileManager.default.fileExists(atPath: folder.url.path)
        if gone != away { away = gone }
        guard !away else {
            if file == nil { file = chosen }
            if !all.isEmpty { all = [] }
            return .done
        }
        var kept: [String: (mark: ThemeFolder.Mark, name: String)] = [:]
        /// The chosen one, as it was read just now for its name.
        var found: Result<ThemeJSON, any Error>?
        for (file, mark) in files {
            if let known = names[file], known.mark == mark { kept[file] = known; continue }
            let text = Result { try ThemeJSON(try folder.text(file)) }
            if file == chosen { found = text }
            // One that can't be read now keeps the name it had.
            let own = (try? text.get()).map { ThemeFile.name($0) ?? "" } ?? names[file]?.name ?? ""
            kept[file] = (mark, own.isEmpty ? Self.stem(file) : own)
        }
        names = kept
        // Two of one name, as after Duplicate in Finder, say their files too.
        let count = Dictionary(kept.values.map { ($0.name, 1) }, uniquingKeysWith: +)
        let list = files.compactMap { file, _ in kept[file].map { Theme(file: file, name: count[$0.name] == 1 ? $0.name : "\($0.name) (\(file))") } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if list != all { all = list }
        guard let chosen else {
            if file != nil || read != nil || mistake != nil { (file, read, mistake, mark, inks) = (nil, nil, nil, nil, nil) }
            return .done
        }
        guard let now = files.first(where: { $0.file == chosen })?.mark else {
            guard sure else { return .unsure }
            return .gone(next: (files.first { $0.file.localizedStandardCompare(chosen) == .orderedDescending } ?? files.first)?.file)
        }
        if file == chosen, mark == now { return .done }
        do {
            let new = ThemeFile(try found?.get() ?? ThemeJSON(try folder.text(chosen)))
            (file, read, mistake, mark, inks) = (chosen, new, nil, now, new.theme.inks)
        } catch {
            guard sure else { return .unsure }
            if file != chosen { (read, inks) = (nil, nil) }
            (file, mark) = (chosen, now)
            mistake = switch error {
            case let error as ThemeJSON.Mistake: ThemeFile.Note(line: error.line, words: error.words).text + "."
            case ThemeFolder.Unread.large: "The file is larger than a theme can be, \(ThemeFile.most >> 10) KB."
            case ThemeFolder.Unread.notText: "The file isn’t text in UTF-8."
            default: "The file can’t be opened."
            }
        }
        return .done
    }

    /// What a chat is drawn with. `inks`: the four colours as Settings has them, which may be ahead of the file for a moment.
    func drawn(_ inks: ChatInks) -> ChatTheme {
        guard let read else { return .own(inks) }
        return inks == read.theme.inks ? read.theme : .own(read.values.with(inks, where: read.theme.inks))
    }
}

/// Tells when something in a folder changes, a moment after it does.
@MainActor final class FolderWatch {
    private var stream: FSEventStreamRef?
    private let changed: @MainActor () -> Void

    init?(_ folders: [String], changed: @escaping @MainActor () -> Void) {
        self.changed = changed
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        // Each file by itself: writing into one changes nothing of its folder.
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            let watch = Unmanaged<FolderWatch>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watch.changed() }
        }, &context, folders as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.05, flags) else { return nil }
        // On the main queue, on which it is stopped too: nothing comes after that.
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.stream = stream
    }
    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}

// MARK: Looked at while it shows

extension PickerState {
    /// How long something that isn't right may be on its way: an editor that writes a file anew has it half there meanwhile, or not at all.
    static let themeRest = Duration.milliseconds(400)

    /// Reads the themes again, and what isn't right once more a moment later, before it is said.
    func lookAtThemes(sure: Bool = false) {
        // What was chosen in Settings and isn't written yet goes before what the file says.
        guard inkSaves == 0, themeSaves == 0 else { return }
        switch themes.look(store, sure: sure) {
        case .done:
            themes.second?.cancel()
            themes.second = nil
            followTheme()
        case .unsure:
            guard themes.second == nil else { return }
            themes.second = Task { [weak self] in
                try? await Task.sleep(for: Self.themeRest)
                guard !Task.isCancelled, let self else { return }
                themes.second = nil
                lookAtThemes(sure: true)
            }
        case .gone(let next):
            takeTheme(next)
        }
    }
    /// The four rows show what the file has, and `reading-colours` has it too.
    private func followTheme() {
        let kept = store.readingInks, inks = themes.read?.theme.inks ?? kept
        if readingInks != inks { readingInks = inks }
        if inks != kept { keepBeside(inks) }
        watchThemes()
    }

    /// As long as a view shows the theme, a file that is saved is read at once. Without one the look every few seconds is enough.
    func watchingThemes() async {
        themes.watchers += 1
        lookAtThemes()
        watchThemes()
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3_600)) }
        themes.watchers -= 1
        if themes.watchers == 0 { themes.watch?.stop(); themes.watch = nil; themes.watched = [] }
    }
    private func watchThemes() {
        guard themes.watchers > 0 else { return }
        let folder = store.themes
        // A link may lead to another folder.
        let folders = Set([folder.url.resolvingSymlinksInPath().path] + (themes.file.map { [folder.place($0).deletingLastPathComponent().path] } ?? []))
        guard folders != themes.watched || themes.watch == nil, FileManager.default.fileExists(atPath: folder.url.path) else { return }
        themes.watch?.stop()
        themes.watched = folders
        themes.watch = FolderWatch(folders.sorted()) { [weak self] in self?.lookAtThemes() }
    }
}
