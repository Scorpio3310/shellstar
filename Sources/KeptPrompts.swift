import AppKit
import Foundation
import NaturalLanguage
import SwiftUI

// Kept prompts: a message of the person's that they use again. Each is a text file of the app's own, `prompts/check-diff.md`,
// which `/check-diff` writes into the field of a chat, in every harness. Nothing here sends anything, starts anything or writes
// a harness's or a project's file. Any program with the person's rights can put a file there, so a prompt is words and nothing
// else, and it always stands in the field first, where one sees it.

/// A prompt as the `/` list shows it. Its text is read when it is chosen.
struct KeptPrompt: Equatable, Sendable, Identifiable {
    /// What follows the slash.
    var name: String
    var file: URL
    /// The project it is for, by its folder. Nil for every project.
    var project: String?
    /// The first line that has words, and the text as far as a tooltip goes.
    var line = "", start = ""
    /// The file is a link to one elsewhere: it is read, and never written.
    var link = false
    /// Why it can't be used. It has its row all the same: one who put it there would look for it, and its name is no other's.
    var flaw: KeptFlaw?
    var id: String { file.path }

    /// `release`, `release` for a project: the rows of the list need an id each, also where a harness has the name too.
    var command: ChatCommand {
        ChatCommand(name: name, description: flaw?.words ?? line, kind: .kept, source: project == nil ? .user : .project, path: file.path, text: flaw?.words ?? start, unusable: flaw != nil)
    }
}

/// The rules that the checks take away one at a time, to see that they fall without each: SHELLSTAR_TEST_WITHOUT=link. In the
/// app every one of them holds.
enum KeptRule: String {
    /// A harness's command goes before a prompt of its name; a prompt's name is written out before anything goes; a prompt that
    /// names itself can be sent.
    case harness, call, quote
    /// Nothing is written through a link, over a file that has changed or come since, or without the old one in the Trash.
    case link, changed, fresh, trash
    /// What hides words is left out, and the app's own lines are none of the message.
    case bare, parted
    /// A click for a menu on a message's words opens the message's.
    case menu
    /// A file that can't be used has a row that says why.
    case flaw
    /// Return runs no command that only has the letters of what is typed.
    case letters
    /// A prompt with a harness's name stands behind that command, however much of the name is typed.
    case behind
    /// Run Later takes no letters of a name while a list is open.
    case later
    /// The sheet asks before it closes over a text that was changed.
    case asks
    /// Nothing goes to the Trash through a folder that is a link.
    case away
    /// Return takes a command in a folder by the name it has there.
    case inner
    #if TESTING
    private static let without = ProcessInfo.processInfo.environment["SHELLSTAR_TEST_WITHOUT"]
    var holds: Bool { Self.without != rawValue }
    #else
    var holds: Bool { true }
    #endif
}

// MARK: Names

extension KeptPrompt {
    /// As long as the list's column shows whole.
    static let longestName = 24
    /// The most characters a prompt has, as the field keeps of a draft, and how many prompts of a folder are read.
    static let longest = KeptComposer.longest, most = 200

    /// The name that a text gives: "Check diff" is check-diff. Letters of any language and digits stay, small and composed; all
    /// else is one "-" between them. Empty when nothing is left. So it can be no path, and no hidden file.
    static func name(_ text: String) -> String {
        var parts: [String] = [], gap = false, bytes = 0
        for character in text.lowercased().precomposedStringWithCanonicalMapping {
            // What doesn't show, such as the joiner in an emoji, is no part of a name and no gap in one.
            let signs = character.unicodeScalars.filter { !$0.properties.isDefaultIgnorableCodePoint }
            guard let first = signs.first else { continue }
            guard letter(first) || first.properties.generalCategory == .decimalNumber, signs.dropFirst().allSatisfy({ letter($0) || marks($0) }) else { gap = true; continue }
            if gap, !parts.isEmpty { parts.append("-") }
            gap = false
            var piece = String.UnicodeScalarView()
            piece.append(contentsOf: signs)
            bytes += piece.reduce(0) { $0 + UTF8.width($1) }
            // A file's name has 255 bytes, and one letter can carry any number of marks.
            guard parts.count < longestName, bytes <= 180 else { break }
            parts.append(String(piece))
        }
        while parts.last == "-" { parts.removeLast() }
        return parts.joined().precomposedStringWithCanonicalMapping
    }
    private static func letter(_ scalar: Unicode.Scalar) -> Bool {
        [.uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter].contains(scalar.properties.generalCategory)
    }
    private static func marks(_ scalar: Unicode.Scalar) -> Bool { [.nonspacingMark, .spacingMark].contains(scalar.properties.generalCategory) }

    /// The name, or the next free one: release, release-2.
    static func free(_ name: String, _ taken: (String) -> Bool) -> String {
        guard !name.isEmpty, taken(name) else { return name }
        return (2...).lazy.map { number -> String in
            let end = "-\(number)"
            var start = String(name.prefix(longestName - end.count))
            while start.last == "-" { start.removeLast() }
            return start + end
        }.first { !taken($0) } ?? name
    }

    /// The name for a message: its first words that say something, three at most, as many as fit whole. What looks like a key is
    /// none of them: a file's name shows everywhere.
    static func suggested(for text: String, _ taken: (String) -> Bool) -> String {
        let start = String(text.prefix(1_000)), safe = holdsKey(start) ? withoutKey(start) ?? "" : start
        let words = safe.split(whereSeparator: \.isWhitespace).map { Self.name(String($0)) }.filter { !$0.isEmpty }
        let telling = words.filter { !small.contains($0) }
        // Only in English: "to" and "a" are words of other languages too, and say more there.
        let english = telling.count < words.count && !telling.isEmpty && NLLanguageRecognizer.dominantLanguage(for: safe) == .english
        var name = ""
        for word in (english ? telling : words).prefix(3) {
            guard name.isEmpty || name.count + 1 + word.count <= longestName else { break }
            name += (name.isEmpty ? "" : "-") + word
        }
        return free(name, taken)
    }
    /// English words that say nothing in a name of three.
    private static let small: Set = ["a", "an", "the", "this", "that", "these", "those", "it", "its", "i", "me", "my", "we", "us", "our", "you", "your", "of", "to", "in", "on",
                                     "at", "by", "for", "with", "and", "or", "as", "so", "is", "are", "be", "please", "just"]
}

// MARK: Words

extension KeptPrompt {
    /// What a file's text is as a prompt: line ends as Unix has them, no control characters, and nothing that hides words or
    /// turns their order (`ChatMarks.bared`). What is left out is never seen in the field, so it must not go to the model.
    static func clean(_ text: String) -> String {
        var lines = text
        if lines.unicodeScalars.contains("\r") { lines = lines.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") }
        var kept = String.UnicodeScalarView()
        for scalar in (KeptRule.bare.holds ? ChatMarks.bared(lines) : lines).unicodeScalars where scalar == "\n" || scalar == "\t" || scalar != "\u{FEFF}" && scalar.properties.generalCategory != .control { kept.append(scalar) }
        return String(kept).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The words of a message of the person's, without the lines the app put under them (`ChatUndo.parted`). Nil for one without
    /// words, and for one the app wrote itself.
    static func words(of message: String) -> String? {
        guard !CheckMessage.isOne(message) else { return nil }
        let words = clean(KeptRule.parted.holds ? ChatUndo.parted(message).text : message)
        return words.isEmpty ? nil : words
    }
    /// The first line with a letter or a digit in it, for the prompt's row.
    static func line(_ text: String) -> String {
        let lines = text.prefix(4_000).split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return String((lines.first { $0.contains { $0.isLetter || $0.isNumber } } ?? lines.first ?? "").prefix(200))
    }

    /// Whether the text looks as if it held a key or a password. A place to fill in is none: `API_KEY=___`.
    static func holdsKey(_ text: String) -> Bool { ChatSecrets.held(in: PromptBlanks.replaced(in: text, by: "<")) }
    /// The text with a place to fill in where the key was. Nil where that can't be done.
    static func withoutKey(_ text: String) -> String? {
        guard let masked = ChatSecrets.masked(text), masked != text else { return nil }
        let out = masked.replacingOccurrences(of: ChatSecrets.mark, with: PromptBlanks.sign)
        return holdsKey(out) ? nil : out
    }
}

/// The places to fill in: `___`, three underscores or more that touch no letter, digit or underscore. `__init__` is none.
enum PromptBlanks {
    static let sign = "___"
    private static let pattern = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{M}\p{N}_])_{3,}(?![\p{L}\p{N}_])"#)

    static func ranges(in text: String) -> [NSRange] {
        guard text.contains(sign) else { return [] }
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).map(\.range)
    }
    /// The next one after what is selected, and from the last on the first again.
    static func next(in text: String, after selected: NSRange) -> NSRange? {
        let all = ranges(in: text)
        return all.first { $0.location >= NSMaxRange(selected) && $0 != selected } ?? all.first
    }
    static func replaced(in text: String, by sign: String) -> String {
        guard text.contains(self.sign) else { return text }
        return pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: NSRegularExpression.escapedTemplate(for: sign))
    }
    /// A prompt with the words that were typed behind its name: in its first place, or after an empty line.
    static func filled(_ text: String, with words: String) -> String {
        guard !words.isEmpty else { return text }
        guard let first = ranges(in: text).first, let place = Range(first, in: text) else { return text + "\n\n" + words }
        return text.replacingCharacters(in: place, with: words)
    }
}

// MARK: On the disk

/// Why a file in the folder is no prompt that can be used.
enum KeptFlaw: Error, Equatable {
    case long, empty, foreign, odd
    /// A link to nothing.
    case lost
    case shut(Int32)
    /// There is no such file any more. No row says this: it has none.
    case gone

    var words: String {
        switch self {
        case .long: "Too long: \(KeptPrompt.longest.formatted(.number.locale(Locale(identifier: "en_US")))) characters at most"
        case .empty: "The file is empty"
        case .foreign: "The file is no text in UTF-8"
        case .odd: "No file with text"
        case .lost: "A link to a file that isn’t there"
        case .shut(let code): "Can’t be read: " + String(cString: strerror(code)).lowercased()
        case .gone: "No longer there"
        }
    }
}

/// Why a prompt was not kept.
enum KeptFault: LocalizedError, Equatable {
    /// The name has been taken since the sheet looked: it looks again, and asks.
    case taken
    /// The file is another than the one the sheet opened.
    case changed
    /// A file of that name is there which is no prompt the app can read.
    case there(String)
    /// The folder is a link: what is written there would be written somewhere else.
    case link(String)
    case system(Int32)

    var errorDescription: String? {
        switch self {
        case .taken: "Another prompt has this name now."
        case .changed: "The file has changed meanwhile."
        case .there(let file): "\(file) is there already, and is no prompt that can be read. Choose another name."
        case .link(let folder): "the folder \(folder) is a link to another place, and \(appName) writes only in its own."
        case .system(let code): String(cString: strerror(code)) + "."
        }
    }
}

/// The folder of the prompts: `prompts` beside the app's other choices, with a folder in it for each project that has its own.
/// Everything here reads or writes the disk: away from the main thread. A `~/.config` or `~/.config/shellstar` that is a link is
/// the person's arrangement and is followed; from `prompts` on, nothing is written through one.
struct KeptShelf: Sendable {
    let store: Store
    var trash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    var root: URL { store.file("prompts") }
    /// A project's folder is named so that one knows it, and by its path so that no other has it.
    static func folder(_ project: String) -> String {
        [KeptPrompt.name((project as NSString).lastPathComponent), Recipe.digest(project)].filter { !$0.isEmpty }.joined(separator: "-")
    }
    func folder(_ project: String?) -> URL { project.map { root.appendingPathComponent(Self.folder($0)) } ?? root }
    /// Whose prompts a chat in the folder has beside those for every project: its repository's, also in a worktree. Nil for a
    /// chat without a project.
    static func project(_ folder: String) -> String? { LooseChats.is(folder) ? nil : ProjectInstructions.owner(folder) }

    // MARK: Reading

    /// A file's text, and its bytes as they are. Nil for anything but a regular file, or a link to one, with words in UTF-8 and
    /// no more of them than a prompt has.
    static func read(_ file: URL) -> (text: String, data: Data, bare: Bool)? { try? look(file) }
    /// The same, or why not.
    static func look(_ file: URL) throws(KeptFlaw) -> (text: String, data: Data, bare: Bool) {
        var info = stat()
        guard stat(file.path, &info) == 0 else { throw errno != ENOENT ? .shut(errno) : isLink(file) ? .lost : .gone }
        // Never opened: a pipe would keep the read waiting.
        guard info.st_mode & S_IFMT == S_IFREG else { throw .odd }
        guard info.st_size > 0 else { throw .empty }
        guard info.st_size <= KeptPrompt.longest * 4 + 3 else { throw .long }
        let opened = open(file.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard opened >= 0 else { throw .shut(errno) }
        let handle = FileHandle(fileDescriptor: opened, closeOnDealloc: true)
        guard let data = try? handle.read(upToCount: KeptPrompt.longest * 4 + 4) else { throw .shut(EIO) }
        guard let whole = String(data: data, encoding: .utf8) else { throw .foreign }
        let text = KeptPrompt.clean(whole)
        guard !text.isEmpty else { throw .empty }
        guard text.count <= KeptPrompt.longest else { throw .long }
        return (text, data, ChatMarks.bared(whole) != whole)
    }
    private static func isFolder(_ file: URL) -> Bool {
        var info = stat()
        return stat(file.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
    static func isLink(_ file: URL) -> Bool {
        var info = stat()
        return lstat(file.path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK
    }

    /// The prompts of one folder by name, the first `KeptPrompt.most` of them. A file whose name is a prompt's as it stands has that
    /// name, and another that comes to the same has the next one: "My Notes.md" beside my-notes.md is /my-notes-2. One that can't be
    /// used is among them, with its flaw; a folder is none.
    func list(_ project: String?) -> [KeptPrompt] {
        let folder = folder(project)
        guard let found = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        let files = found.filter { !$0.hasPrefix(".") && $0.lowercased().hasSuffix(".md") }.sorted().map { file -> (file: String, stem: String, name: String) in
            let stem = String(file.dropLast(3))
            return (file, stem, KeptPrompt.name(stem))
        }.filter { !$0.name.isEmpty }
        var taken = Set<String>(), named: [(file: String, name: String)] = []
        for item in files.filter({ $0.stem == $0.name }) + files.filter({ $0.stem != $0.name }) {
            let name = KeptPrompt.free(item.name) { taken.contains($0) }
            taken.insert(name)
            named.append((item.file, name))
        }
        named.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        var prompts: [KeptPrompt] = []
        for (file, name) in named where prompts.count < KeptPrompt.most {
            let url = folder.appendingPathComponent(file)
            guard !Self.isFolder(url) else { continue }
            var prompt = KeptPrompt(name: name, file: url, project: project, link: Self.isLink(url))
            do throws(KeptFlaw) {
                let read = try Self.look(url)
                (prompt.line, prompt.start) = (KeptPrompt.line(read.text), String(read.text.prefix(600)))
            } catch {
                if error == .gone { continue }
                if KeptRule.flaw.holds { prompt.flaw = error } else { continue }
            }
            prompts.append(prompt)
        }
        return prompts
    }
    /// What a chat of the project has: the project's own, then those for every project whose name it has none of.
    func prompts(_ project: String?) -> [KeptPrompt] {
        let own = project.map { list($0) } ?? [], names = Set(own.map(\.name))
        return own + list(nil).filter { !names.contains($0.name) }
    }

    // MARK: Writing

    /// Keeps a new prompt. `over`: the one the person was told it replaces, which goes to the Trash.
    func keep(_ text: String, as name: String, for project: String?, over: KeptPrompt?) throws {
        try locked(project) { folder in
            let there = list(project).first { $0.name == name }
            if let there, there.flaw != nil { throw KeptFault.there(there.file.lastPathComponent) }
            guard there?.file == over?.file else { throw KeptFault.taken }
            try Self.put(text, as: name + ".md", in: folder, like: nil) { if let there, KeptRule.trash.holds { try trash(there.file) } }
        }
    }
    /// Changes a prompt: its text (nil leaves the file's as it is), its name, its place. `was`: the file as the sheet read it; one
    /// that is another by now is left alone, or with `anyway` goes to the Trash. `over`: as for a new one.
    func change(_ prompt: KeptPrompt, was: Data, text: String?, name: String, project: String?, over: KeptPrompt?, anyway: Bool = false) throws {
        let file = prompt.file.lastPathComponent, moves = name != prompt.name || project != prompt.project
        try locked(prompt.project) { folder in
            guard !Self.isLink(prompt.file) || !KeptRule.link.holds else { throw KeptFault.link(file) }
            // Everything is looked at before anything is written.
            let there = moves ? list(project).first { $0.name == name && $0.file != prompt.file } : nil
            if let there, there.flaw != nil { throw KeptFault.there(there.file.lastPathComponent) }
            guard there?.file == over?.file else { throw KeptFault.taken }
            let now = Self.read(prompt.file)?.data, gone = !FileManager.default.fileExists(atPath: prompt.file.path)
            guard gone || anyway || now == was || !KeptRule.changed.holds else { throw KeptFault.changed }
            // Gone meanwhile, the words in the sheet are the only ones.
            if gone || now != was {
                let words = text ?? KeptPrompt.clean(String(decoding: was, as: UTF8.self))
                try Self.put(words, as: file, in: folder, like: nil) { if !gone { try trash(prompt.file) } }
            } else if let text {
                try Self.put(text, as: file, in: folder, like: prompt.file)
            }
            guard moves else { return }
            let target = try opened(project)
            defer { close(target) }
            if let there { try trash(there.file) }
            guard renameatx_np(folder, file, target, name + ".md", UInt32(RENAME_EXCL)) == 0 else { throw errno == EEXIST ? KeptFault.there(name + ".md") : .system(errno) }
        }
    }
    /// Moves a prompt to the Trash. Of a link, the link alone. In a folder that is a link the file stands somewhere else, and stays.
    func remove(_ prompt: KeptPrompt) throws {
        try store.locked {
            for folder in [root] + (prompt.project.map { [folder($0)] } ?? []) where KeptRule.away.holds && Self.isLink(folder) { throw KeptFault.link(folder.lastPathComponent) }
            try trash(prompt.file)
        }
    }

    /// The folder open for writing, with nobody else of the app's writing meanwhile.
    private func locked(_ project: String?, _ work: (Int32) throws -> Void) throws {
        try store.locked {
            let folder = try opened(project)
            defer { close(folder) }
            try work(folder)
        }
    }
    /// The folder itself, made where there is none. What is written goes by its descriptor: into this one, whatever takes its
    /// name meanwhile.
    private func opened(_ project: String?) throws -> Int32 {
        func folder(_ name: String, in above: Int32) throws -> Int32 {
            if mkdirat(above, name, 0o700) != 0, errno != EEXIST { throw KeptFault.system(errno) }
            let opened = openat(above, name, O_RDONLY | O_DIRECTORY | (KeptRule.link.holds ? O_NOFOLLOW : 0) | O_CLOEXEC)
            guard opened < 0 else { return opened }
            let code = errno
            var info = stat()
            let link = fstatat(above, name, &info, AT_SYMLINK_NOFOLLOW) == 0 && info.st_mode & S_IFMT == S_IFLNK
            throw link ? KeptFault.link(name) : KeptFault.system(code)
        }
        let above = open(store.dir.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard above >= 0 else { throw KeptFault.system(errno) }
        defer { close(above) }
        let root = try folder(self.root.lastPathComponent, in: above)
        guard let project else { return root }
        defer { close(root) }
        let own = try folder(Self.folder(project), in: root)
        // Which project it is, for whoever looks in the folder, as the instructions have it.
        let said = openat(own, "project", O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        if said >= 0 { _ = Self.write(Data((project + "\n").utf8), to: said); close(said) }
        return own
    }
    /// Makes the file beside its place and puts it there in one step, whole or not at all. `like`: the file it takes the place of,
    /// whose rights and marks it keeps; without one it never lands on another. `first`: what has to be done before it has its place.
    private static func put(_ text: String, as name: String, in folder: Int32, like old: URL?, first: () throws -> Void = {}) throws {
        let beside = ".\(UUID().uuidString)"
        let file = openat(folder, beside, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw KeptFault.system(errno) }
        var placed = false
        defer {
            close(file)
            if !placed { unlinkat(folder, beside, 0) }
        }
        guard write(Data((text + "\n").utf8), to: file) else { throw KeptFault.system(errno) }
        if old != nil {
            let source = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard source >= 0 else { throw KeptFault.changed }
            defer { close(source) }
            var info = stat()
            guard fstat(source, &info) == 0, fcopyfile(source, file, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR)) == 0,
                  fchmod(file, info.st_mode & 0o7777) == 0 else { throw KeptFault.system(errno) }
        }
        guard fsync(file) == 0 else { throw KeptFault.system(errno) }
        try first()
        guard renameatx_np(folder, beside, folder, name, old == nil && KeptRule.fresh.holds ? UInt32(RENAME_EXCL) : 0) == 0 else { throw errno == EEXIST ? KeptFault.there(name) : .system(errno) }
        placed = true
    }
    private static func write(_ data: Data, to file: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            var from = 0
            while from < bytes.count {
                let count = Darwin.write(file, bytes.baseAddress! + from, bytes.count - from)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                from += count
            }
            return true
        }
    }
}

// MARK: In the window

/// The kept prompts as the window has them, by the folder of the chat that asks. They are read each time a `/` list opens, away
/// from the main thread: a file changed in an editor counts at once.
@MainActor @Observable final class KeptPrompts {
    @ObservationIgnored var shelf: KeptShelf
    private var lists: [String: [KeptPrompt]] = [:]
    @ObservationIgnored private var reading: [String: Task<Void, Never>] = [:]
    /// How long Return waits for a list that is being read.
    @ObservationIgnored var patience = Duration.seconds(2)

    init(_ store: Store) { shelf = KeptShelf(store: store) }

    func list(_ folder: String) -> [KeptPrompt] { lists[folder] ?? [] }

    /// Reads them again, after a read that is under way.
    @discardableResult func read(_ folder: String) -> Task<Void, Never> {
        let shelf = shelf, before = reading[folder]
        let task = Task { [weak self] in
            await before?.value
            let found = await Task.detached(priority: .userInitiated) { shelf.prompts(KeptShelf.project(folder)) }.value
            guard let self else { return }
            if lists[folder] != found { lists[folder] = found }
        }
        reading[folder] = task
        Task { [weak self] in
            await task.value
            if let self, reading[folder] == task { reading[folder] = nil }
        }
        return task
    }
    /// They are being read, or never were.
    func waits(_ folder: String) -> Bool { reading[folder] != nil || lists[folder] == nil }
    /// Waits for them, but not for a disk that doesn't answer.
    func settle(_ folder: String) async {
        if lists[folder] == nil, reading[folder] == nil { read(folder) }
        let clock = ContinuousClock(), end = clock.now + patience
        while waits(folder), clock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
        // Nothing came: what is typed is then what it says, a message.
        reading[folder] = nil
        if lists[folder] == nil { lists[folder] = [] }
    }
}

extension PickerState {
    /// The prompt that a draft calls by its name, `/check-diff only cart.ts`, with the words behind it. A harness's command of
    /// that name goes first, and a prompt that was just written into the field calls no other.
    func called(in conversation: ChatSessionController) -> (prompt: KeptPrompt, words: String)? {
        guard let typed = Self.call(conversation), let prompt = kept.list(conversation.folder).first(where: { $0.name == typed.name.lowercased() }) else { return nil }
        return (prompt, typed.arguments)
    }
    private static func call(_ conversation: ChatSessionController) -> (name: String, arguments: String)? {
        guard let typed = ChatSlashMenu.split(conversation.draft), !conversation.quotes || !KeptRule.quote.holds, !KeptPrompt.name(typed.name).isEmpty,
              !KeptRule.harness.holds || !conversation.everyCommand.contains(where: { $0.named(typed.name) }) else { return nil }
        return typed
    }
    /// Before what the field holds goes anywhere: a prompt that is called by its name is written into the field instead, and
    /// nothing is sent. `again`: what was asked, once the prompts have been read. True when that is all for now.
    func insertsCalled(in conversation: ChatSessionController, again: @escaping @MainActor () -> Void) -> Bool {
        guard KeptRule.call.holds else { return false }
        if let called = called(in: conversation) {
            insert(called.prompt, called.words, into: conversation)
            return true
        }
        guard kept.waits(conversation.folder), Self.call(conversation) != nil else { return false }
        let draft = conversation.draft
        Task {
            await kept.settle(conversation.folder)
            if conversation.draft == draft { again() }
        }
        return true
    }
    /// Writes a prompt into the field, in place of all that is there, with the words that were typed behind its name.
    func insert(_ prompt: KeptPrompt, _ words: String = "", into conversation: ChatSessionController) {
        let text: String
        do throws(KeptFlaw) { text = try KeptShelf.look(prompt.file).text } catch {
            conversation.draft = ChatCommand(name: prompt.name, description: "", kind: .kept).line(words)
            say("The prompt /\(prompt.name) " + (error == .gone ? "is no longer there." : "can’t be used. \(error.words)."), in: conversation)
            kept.read(conversation.folder)
            return
        }
        ChatComposerKeys.write(PromptBlanks.filled(text, with: words), in: conversation)
        AccessibilityNotification.Announcement("Prompt inserted, not sent.").post()
    }
    /// Under the chat, or on the project's page.
    func say(_ words: String, in conversation: ChatSessionController) {
        if conversation.page == nil { conversation.refuse(words) } else { notice = words }
    }
}
