import AppKit
import UniformTypeIdentifiers

// What the menu of themes and the buttons under the colours do (Settings › Appearance › Reading, while Your Own is the style).

extension PickerState {
    /// What a chat's words and its page are made of now.
    var theme: ChatTheme { .of(reading, own: ownTheme) }
    var ownTheme: ChatTheme { themes.drawn(readingInks) }

    /// One change of the themes after another, away from the main thread. What it says it chose is chosen and shown.
    private func changeThemes(_ words: String, _ change: @escaping @Sendable (Store) throws -> String?, then: (@MainActor (String?) -> Void)? = nil) {
        keepWaitingInks()
        themeSaves += 1
        enqueue { [self] in
            let store = store
            do {
                let file = try await Task.detached(priority: .userInitiated) { try change(store) }.value
                noteInSettings("")
                themeSaves -= 1
                lookAtThemes(sure: true)
                then?(file)
            } catch {
                themeSaves -= 1
                noteInSettings((error as? ThemeRefusal)?.words ?? explain(error, words))
                lookAtThemes(sure: true)
            }
        }
    }

    /// Another theme of the menu.
    func chooseTheme(_ file: String) {
        guard file != themes.file else { return }
        let first = firstTheme()
        changeThemes("Could not choose the theme.") { store in
            _ = try first?.write(store)
            try store.setTheme(file)
            return file
        }
    }
    /// The next one where the chosen one has gone, or Colour's own colours without another.
    func takeTheme(_ next: String?) {
        changeThemes("Could not choose the theme.") { store in
            try store.setTheme(next)
            if next == nil { try store.setReadingInks(.standard) }
            return next
        }
    }

    /// The four colours as a file, before another theme takes their place: chosen once, they aren't lost.
    private func firstTheme(always: Bool = false) -> FirstTheme? {
        guard themes.file == nil, always || readingInks != .standard else { return nil }
        return FirstTheme(theme: ownTheme, known: themes.all)
    }
    struct FirstTheme: Sendable {
        var theme: ChatTheme, known: [ThemeKeeper.Theme]
        /// The themes there are then, the new one last.
        func write(_ store: Store) throws -> [ThemeKeeper.Theme] { known + [try Self.add(ThemeKeeper.first, known, store) { ThemeFile.whole(theme, name: $0) }] }
        static func add(_ name: String, _ known: [ThemeKeeper.Theme], _ store: Store, _ text: (String) throws -> String) throws -> ThemeKeeper.Theme {
            var made: ThemeKeeper.Theme?
            try store.locked { made = try store.themes.add(name, among: known, text) }
            guard let made else { throw LauncherError.locked }
            return made
        }
    }

    /// A copy of the one that is shown.
    func newTheme() {
        let first = firstTheme(always: true), shown = themes.file, theme = ownTheme, known = themes.all, called = themes.name
        changeThemes("Could not make a theme.") { store in
            let there = try first?.write(store) ?? known
            let made = try FirstTheme.add((first == nil ? nil : there.last?.name) ?? called, there, store) { name in
                // As the person wrote it, with all they noted in it. One that can't be read now is copied as it is drawn.
                shown.flatMap { try? store.themes.text($0) }.flatMap { try? ThemeFile.naming(name, in: $0) } ?? ThemeFile.whole(theme, name: name)
            }
            try store.setTheme(made.file)
            return made.file
        }
    }
    /// Another name, in the file and for it.
    func renameTheme(_ said: String) {
        let name = ThemeFile.clean(said)
        guard !name.isEmpty, name != themes.name else { return }
        let first = firstTheme(always: true), chosen = themes.file, others = themes.all.filter { $0.file != chosen }
        guard !others.contains(where: { $0.name.lowercased() == name.lowercased() }) else { noteInSettings("There is a theme named \(name) already."); return }
        let file = ThemeFolder.file(ThemeFolder.free(name, among: others))
        changeThemes("Could not rename the theme.") { store in
            guard let shown = try first?.write(store).last?.file ?? chosen else { return nil }
            let folder = store.themes, text = try folder.text(shown)
            guard let named = try? ThemeFile.naming(name, in: text) else { throw ThemeRefusal(words: "The theme has a mistake in it. Mend that first, then rename it.") }
            try store.locked {
                try folder.put(named, in: shown)
                if file != shown { try folder.rename(shown, to: file) }
            }
            try store.setTheme(file)
            return file
        }
    }
    /// To the Trash, from where it can be put back.
    func deleteTheme() {
        guard let file = themes.file else { return }
        let trash = trashTheme
        changeThemes("Could not move the theme to the Trash.") { store in
            try trash(store.themes.url.appendingPathComponent(file))
            return nil
        }
    }
    /// All as in Colour again, under the same name. The file as it was is kept beside the others, in a folder of its own.
    func resetTheme() {
        guard let file = themes.file else { setReadingInks(.standard); return }
        let name = themes.read?.name ?? themes.name
        changeThemes("Could not reset the theme.") { store in
            let folder = store.themes, aside = folder.url.appendingPathComponent(ThemeFolder.aside), dates = DateFormatter()
            (dates.locale, dates.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyy-MM-dd HH.mm.ss")
            try store.locked {
                try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let date = dates.string(from: Date())
                let stem = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent, called = "\(stem) \(date)"
                let copies = (1 ... 99).map { (at: Int) -> URL in aside.appendingPathComponent(at == 1 ? "\(called).json" : "\(called) \(at).json") }
                guard let copy = copies.first(where: { !FileManager.default.fileExists(atPath: $0.path) }) else { throw ThemeRefusal(words: "Could not keep the theme as it was, so nothing was reset.") }
                // Whatever is in it, also what isn't a theme any more.
                try FileManager.default.copyItem(at: folder.place(file), to: copy)
                try folder.put(ThemeFile.whole(.standard, name: name), in: file)
            }
            return file
        }
    }
    /// Whether Reset would change something.
    var themeChanged: Bool { themes.file == nil ? readingInks != .standard : themes.mistake != nil || ownTheme != .own(ThemeFile.standardValues) }

    // MARK: From elsewhere

    func importTheme() {
        let panel = NSOpenPanel()
        (panel.canChooseFiles, panel.canChooseDirectories, panel.allowsMultipleSelection) = (true, false, false)
        (panel.allowedContentTypes, panel.prompt, panel.message) = ([.json], "Import", "Choose a theme to import.")
        if panel.runModal() == .OK, let url = panel.url { importTheme(url) }
    }
    /// A file from anywhere: read whole and checked before anything of it is written, then copied and shown. It has values alone, and the one address an
    /// editor may follow, `$schema`, is always the app's own.
    func importTheme(_ url: URL) {
        let first = firstTheme(), known = themes.all
        changeThemes("Could not import the theme.", { store in
            let shown = ThemeFile.clean(url.lastPathComponent, most: 40), scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var text: String
            do throws(ThemeFolder.Unread) { text = try ThemeFolder.text(url) } catch {
                let why = switch error {
                case .large: "it is larger than a theme can be"
                case .notText: "it isn’t text"
                case .gone: "it can’t be opened"
                }
                throw ThemeRefusal(words: "“\(shown)” wasn’t imported: \(why).")
            }
            let read: ThemeFile
            do throws(ThemeJSON.Mistake) { read = try ThemeFile(text) } catch { throw ThemeRefusal(words: "“\(shown)” wasn’t imported. \(ThemeFile.Note(line: error.line, words: error.words).text).") }
            guard read.known else { throw ThemeRefusal(words: "“\(shown)” wasn’t imported: nothing in it is a theme’s.") }
            text = try ThemeFile.pointing(text)
            let said = read.name ?? ThemeFile.clean(url.deletingPathExtension().lastPathComponent), there = try first?.write(store) ?? known
            let made = try FirstTheme.add(said.isEmpty ? ThemeKeeper.first : said, there, store) { $0 == read.name ? text : try ThemeFile.naming($0, in: text) }
            try store.setTheme(made.file)
            return made.file
        }, then: { [self] _ in setReading(.own) })
    }
    /// What was dropped on the page of Settings.
    func dropTheme(_ urls: [URL]) -> Bool {
        guard let url = urls.first(where: { $0.isFileURL && $0.pathExtension.lowercased() == "json" }) else { return false }
        importTheme(url)
        return true
    }

    // MARK: In an editor

    /// Opens the theme's file, which is written first with all there is in it where Your Own is still four colours alone.
    func editTheme() {
        guard let file = themes.file, !themes.away else {
            let theme = ownTheme, name = themes.name, known = themes.all
            return changeThemes("Could not write the theme’s file.", { store in
                let made = try FirstTheme.add(name, known, store) { ThemeFile.whole(theme, name: $0) }
                try store.setTheme(made.file)
                return made.file
            }, then: { [self] file in if let file { openTheme(store.themes.url.appendingPathComponent(file)) } })
        }
        openTheme(store.themes.url.appendingPathComponent(file))
    }
    private func openTheme(_ url: URL) { showTheme(url, editor) }
    func revealTheme() {
        let folder = store.themes.url
        if let file = themes.file { NSWorkspace.shared.activateFileViewerSelecting([folder.appendingPathComponent(file)]) } else {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            NSWorkspace.shared.open(folder)
        }
    }
}

/// Why something with a theme isn't done, in whole words.
struct ThemeRefusal: Error { var words: String }

extension ThemeFile {
    /// What Reset writes.
    static let standardValues = (try? ThemeFile(whole(.standard, name: ThemeKeeper.first)))?.values ?? ChatThemeValues(ChatInks.standard)
    /// The text with the app's own schema, if it names one.
    static func pointing(_ text: String) throws(ThemeJSON.Mistake) -> String {
        try ThemeJSON(text).putting(ThemeJSON.quoted(schema), everywhere: "$schema")
    }
}
