import AppKit
import SwiftUI

// The folder of themes: what the menu and the buttons under the colours of Your Own do with it, a file that is saved while a chat shows, one from somebody
// else, and the part of Settings itself. The folder is a check's own, and nothing goes to the real Trash or into an editor.

extension Tests {
    @MainActor private static func themePicker(_ store: Store, trash: URL? = nil) -> (state: PickerState, opened: () -> [URL]) {
        final class Opened { var all: [URL] = [] }
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert), opened = Opened()
        state.showTheme = { url, _ in opened.all.append(url) }
        state.trashTheme = { url in
            guard let trash else { throw CocoaError(.featureUnsupported) }
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
        }
        state.reload()
        return (state, { opened.all })
    }
    @MainActor private static func themeSoon(_ limit: Duration = .seconds(20), _ done: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + limit
        while !done() { if ContinuousClock.now > end { return false }; try? await Task.sleep(for: .milliseconds(5)) }
        return true
    }

    /// Made, chosen, renamed, reset, deleted and imported.
    @MainActor static func themeFolder(_ root: URL) async throws {
        let store = Store(root.appendingPathComponent("themes-folder")), folder = store.themes.url, trash = root.appendingPathComponent("themes-trash"), (state, opened) = themePicker(store, trash: trash)
        func text(_ file: String) -> String? { try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8) }
        func put(_ text: String, _ file: String) throws { try fm.createDirectory(at: folder, withIntermediateDirectories: true); try Data(text.utf8).write(to: folder.appendingPathComponent(file), options: .atomic) }
        func names() -> [String] { state.themes.all.map(\.name) }
        state.setReading(.own)
        await state.settled()
        check(state.themes.file == nil && state.themes.name == "My Theme" && !state.themeChanged && !fm.fileExists(atPath: folder.path) && state.theme == .standard, "At first there is no file, and Your Own is as in every version before")
        // The four colours alone are kept as ever, without a file for them.
        var inks = ChatInks.standard
        inks.heading = ChatInks.row[3].pair
        state.setReadingInks(inks)
        await state.settled()
        check(store.readingInks == inks && !fm.fileExists(atPath: folder.path) && state.themeChanged && state.theme == .own(inks), "Colours chosen in Settings need no file")
        // The button writes all of it the first time and opens it, and later only opens it.
        state.editTheme()
        await state.settled()
        let first = text("My Theme.json")
        check(first == ThemeFile.whole(.own(inks), name: "My Theme") && store.theme == "My Theme.json" && opened() == [folder.appendingPathComponent("My Theme.json")], "Edit as JSON writes everything there is, and opens it: \(opened())")
        check(state.themes.file == "My Theme.json" && state.theme.inks == inks && state.themes.read?.notes.isEmpty == true && state.themes.name == "My Theme", "And it is the theme that shows")
        try put("{\n  // mine\n  \"name\": \"Evening\",\n  \"base\": \"ink\",\n  \"spacing\": { \"line\": 26 }\n}\n", "My Theme.json")
        state.editTheme()
        await state.settled()
        check(text("My Theme.json")?.contains("// mine") == true && opened().count == 2, "It is opened again as it is")
        state.reload()
        check(state.theme.measure.line == 26 && state.theme.base == .ink && names() == ["Evening"], "What is saved there is read: \(state.theme.measure.line) \(state.theme.base) \(names()) \(state.themes.mistake ?? "")")
        check(state.readingInks != inks, "And the four rows show its colours")
        await state.settled()
        check(store.readingInks == state.theme.inks && ChatInks(text: (try? String(contentsOf: store.file(ReadingSettings.inks), encoding: .utf8)) ?? "") == state.readingInks, "Versions that know no themes have its four colours")

        // A colour from the rows goes into the file, and nothing else there changes, also what was saved in an editor a moment ago.
        inks = state.readingInks
        inks.link = .init(light: 0x112233, dark: 0xCCDDEE)
        try put("{\n  // mine\n  \"name\": \"Evening\",\n  \"base\": \"ink\",\n  \"spacing\": { \"line\": 30 }\n}\n", "My Theme.json")
        state.setReadingInks(inks)
        check(state.theme.inks == inks, "A colour of the rows is drawn at once")
        await state.settled()
        check(text("My Theme.json") == "{\n  // mine\n  \"name\": \"Evening\",\n  \"base\": \"ink\",\n  \"spacing\": { \"line\": 30 },\n  \"colours\": {\n    \"link\": { \"light\": \"#112233\", \"dark\": \"#CCDDEE\" }\n  }\n}\n", "And written where it belongs: \(text("My Theme.json") ?? "")")
        check(state.theme.measure.line == 30 && state.theme.inks == inks && store.readingInks == inks, "With what the editor saved")
        // One chosen, and the one before chosen again before it is written.
        var other = inks
        other.link = .init(light: 0x445566, dark: 0xCCDDEE)
        state.setReadingInks(other)
        await state.settled()
        state.setReadingInks(inks)
        await state.settled()
        check(state.theme.inks == inks && themeInks(text("My Theme.json")) == inks, "Back to the colour before is a change too")

        // New is a copy of the one that shows, with a name of its own.
        state.newTheme()
        await state.settled()
        check(names() == ["Evening", "Evening 2"] && state.themes.file == "Evening 2.json" && text("Evening 2.json")?.contains("// mine") == true && state.theme.measure.line == 30, "New Theme copies it, notes and all: \(names())")
        state.newTheme()
        await state.settled()
        check(names() == ["Evening", "Evening 2", "Evening 3"], "The next has the next number: \(names())")
        state.renameTheme("  Night/Day: \u{202E}one ")
        await state.settled()
        check(state.themes.name == "Night/Day: one" && state.themes.file == "Night-Day- one.json" && text("Evening 3.json") == nil && themeName(text("Night-Day- one.json")) == "Night/Day: one", "Renamed, in the file and for it: \(state.themes.name) \(state.themes.file ?? "")")
        state.renameTheme("evening")
        await state.settled()
        check(state.themes.name == "Night/Day: one" && state.settingsNotice.contains("already"), "A name that is taken isn't given twice: \(state.settingsNotice)")
        state.renameTheme("Night/day: one")
        await state.settled()
        check(state.themes.name == "Night/day: one" && names().count == 3, "Only another letter: \(names())")
        state.chooseTheme("My Theme.json")
        await state.settled()
        check(state.themes.name == "Evening" && store.theme == "My Theme.json" && themePicker(store).state.themes.name == "Evening", "Another one of the menu is chosen, and still after a restart")

        // Reset keeps the file as it was beside the others, and it isn't one of the menu.
        let before = text("My Theme.json")
        check(state.themeChanged, "There is something to reset")
        state.resetTheme()
        await state.settled()
        let aside = folder.appendingPathComponent(ThemeFolder.aside), kept = (try? fm.contentsOfDirectory(atPath: aside.path)) ?? []
        check(kept.count == 1 && kept[0].hasPrefix("My Theme 20") && (try? String(contentsOf: aside.appendingPathComponent(kept[0]), encoding: .utf8)) == before, "The old one is kept: \(kept)")
        check(state.themes.name == "Evening" && state.theme.measure == .standard && state.theme.inks == .standard && !state.themeChanged && names().count == 3 && store.readingInks == .standard, "And the theme is as in Colour, under its name")

        // Deleted: the next one by name, and in the end the four colours as in Colour.
        for _ in 0 ..< 3 { state.deleteTheme(); await state.settled(); _ = await themeSoon { state.themes.file != nil || state.themes.all.isEmpty }; await state.settled() }
        check(names().isEmpty && state.themes.file == nil && store.theme == nil && state.theme == .standard && state.themes.name == "My Theme", "With the last one gone Your Own is as at first: \(names())")
        check(((try? fm.contentsOfDirectory(atPath: trash.path)) ?? []).count == 3, "They went to the Trash")

        // Four colours that have no file yet aren't lost to another theme.
        state.setReadingInks(inks)
        await state.settled()
        try put("{ \"name\": \"Other\", \"base\": \"paper\" }", "other.json")
        state.reload()
        check(names() == ["Other"] && state.themes.file == nil && state.theme.inks == inks, "A file put there by hand is in the menu and chooses nothing: \(names())")
        state.chooseTheme("other.json")
        await state.settled()
        check(names() == ["My Theme", "Other"] && themeInks(text("My Theme.json")) == inks && state.theme.base == .paper, "The colours before it are a theme now: \(names())")
        // Two of one name say their files.
        try put("{ \"name\": \"Other\" }", "other copy.json")
        state.reload()
        check(names().contains("Other (other copy.json)") && names().contains("Other (other.json)"), "Two of one name are told apart: \(names())")
        try fm.removeItem(at: folder.appendingPathComponent("other copy.json"))
        try await themeImported(root, store, state)

        // A link stays one, and what it leads to is changed.
        let elsewhere = root.appendingPathComponent("themes-dotfiles")
        try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data("{ \"name\": \"Linked\" }".utf8).write(to: elsewhere.appendingPathComponent("mine.json"))
        try fm.createSymbolicLink(at: folder.appendingPathComponent("linked.json"), withDestinationURL: elsewhere.appendingPathComponent("mine.json"))
        state.reload()
        state.chooseTheme("linked.json")
        await state.settled()
        state.setReadingInks(inks)
        await state.settled()
        check((try? fm.destinationOfSymbolicLink(atPath: folder.appendingPathComponent("linked.json").path)) != nil && themeInks(try? String(contentsOf: elsewhere.appendingPathComponent("mine.json"), encoding: .utf8)) == inks, "A theme that is kept elsewhere is changed there")
        // About › Reset to Defaults.
        state.resetSettings()
        await state.settled()
        check(state.reading == .plain && state.theme == .plain && state.ownTheme.inks == .standard, "Reset to Defaults resets it too")
        check(ChatReading.allCases.filter { $0 != .own }.allSatisfy { reading in state.setReading(reading); return state.theme === ChatTheme.ready(reading) }, "In another style a theme changes nothing")
        await state.settled()
    }
    private static func themeInks(_ text: String?) -> ChatInks? { text.flatMap { try? ThemeFile($0) }?.theme.inks }
    private static func themeName(_ text: String?) -> String? { text.flatMap { try? ThemeFile($0) }?.name }

    /// A file from somebody else is read whole and checked before anything of it is copied.
    @MainActor private static func themeImported(_ root: URL, _ store: Store, _ state: PickerState) async throws {
        let folder = store.themes.url, from = root.appendingPathComponent("themes-from-elsewhere")
        try fm.createDirectory(at: from, withIntermediateDirectories: true)
        func files() -> [String] { ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
        func take(_ data: Data, _ name: String = "theme.json") async throws -> (new: [String], says: String) {
            let url = from.appendingPathComponent(name), had = files()
            try data.write(to: url)
            state.noteInSettings("")
            state.importTheme(url)
            await state.settled()
            return (files().filter { !had.contains($0) }, state.settingsNotice)
        }
        state.setReading(.plain)
        let good = try await take(Data("{ \"$schema\": \"https://example.com/x.json\", \"name\": \"Other\", \"base\": \"ink\", \"spacing\": { \"line\": 99 }, \"zebra\": 1 }".utf8))
        let copy = try? String(contentsOf: folder.appendingPathComponent("Other 2.json"), encoding: .utf8)
        check(good.new == ["Other 2.json"] && good.says.isEmpty && state.themes.name == "Other 2" && state.reading == .own && state.theme.base == .ink, "It is copied under a name that is free, and shows at once: \(good) \(state.themes.name)")
        check(copy?.contains("example.com") == false && copy?.contains(ThemeFile.schema) == true && copy?.contains("\"zebra\": 1") == true, "No address of somebody else's stays in it: \(copy ?? "")")
        check(state.themes.read?.notes.count == 2 && state.theme.measure.line == 40, "What isn't right in it is said: \(state.themes.read?.notes.map(\.text) ?? [])")
        let chosen = store.theme
        for (data, name, due) in [(Data("{ \"base\": \"ink\"".utf8), "half.json", "Line 1: the “{” of line 1 is never closed: a “}” is missing."), (Data("{ \"compilerOptions\": {} }".utf8), "tsconfig.json", "nothing in it is a theme’s."),
                                  (Data([0xFF, 0xFE, 0, 1]), "bytes.json", "it isn’t text."), (Data(("{ \"base\": \"ink\", \"name\": \"" + String(repeating: "x", count: ThemeFile.most) + "\" }").utf8), "large.json", "it is larger than a theme can be.")] {
            let bad = try await take(data, name)
            check(bad.new.isEmpty && bad.says == "“\(name)” wasn’t imported" + (due.hasPrefix("Line") ? ". " : ": ") + due && store.theme == chosen, "\(name) isn't copied, and why is said: \(bad)")
        }
        // A pipe would keep whoever reads it waiting.
        let pipe = from.appendingPathComponent("pipe.json")
        check(mkfifo(pipe.path, 0o600) == 0, "There is a pipe")
        state.importTheme(pipe)
        await state.settled()
        check(state.settingsNotice.hasSuffix("it can’t be opened."), "And isn't waited for: \(state.settingsNotice)")
        check(state.dropTheme([from.appendingPathComponent("picture.png")]) == false && state.dropTheme([URL(string: "https://example.com/a.json")!]) == false && state.dropTheme([from.appendingPathComponent("theme.json")]), "Only a file of the Mac's that ends in .json can be dropped")
        await state.settled()
        check(state.themes.name == "Other 3", "And is imported then: \(state.themes.name)")
        // A name that leads out of the folder stays a name.
        _ = try await take(Data("{ \"name\": \"../../evil\", \"base\": \"ink\" }".utf8))
        check(state.themes.name == "../../evil" && state.themes.file?.contains("/") == false && files().contains(state.themes.file ?? ""), "A name with a path in it leads nowhere: \(state.themes.file ?? "")")
    }

    /// A file that is saved shows at once, whichever way an editor saves it, and what is only half there never does.
    @MainActor static func themeWatched(_ root: URL) async throws {
        let store = Store(root.appendingPathComponent("themes-watched")), folder = store.themes.url, (state, _) = themePicker(store), file = folder.appendingPathComponent("My Theme.json")
        state.setReading(.own)
        state.editTheme()
        await state.settled()
        let watching = Task { await state.watchingThemes() }
        defer { watching.cancel() }
        _ = await themeSoon { state.themes.watchers > 0 }
        func theme(_ line: Int) -> String { "{\n  \"base\": \"colour\",\n  \"spacing\": { \"line\": \(line) }\n}\n" }
        var took: [String] = []
        func shows(_ line: CGFloat, _ how: String) async {
            let began = ContinuousClock.now, came = await themeSoon { state.theme.measure.line == line }
            took.append("\(how) \((ContinuousClock.now - began).formatted(.units(allowed: [.milliseconds])))")
            check(came && state.themes.mistake == nil, "\(how): it shows")
        }
        try Data(theme(23).utf8).write(to: file, options: .atomic)
        await shows(23, "Another file in its place")
        try Data(theme(24).utf8).write(to: file)
        await shows(24, "Written into")
        // Moved away, and the new one moved to its place a moment later, as some editors do.
        try fm.moveItem(at: file, to: folder.appendingPathComponent("My Theme.json~"))
        try await Task.sleep(for: .milliseconds(80))
        check(state.theme.measure.line == 24 && state.themes.file == "My Theme.json", "While it is away the look stays")
        try Data(theme(25).utf8).write(to: file)
        await shows(25, "Away and back")
        // Half of it, then all of it: nobody sees the half, nor a word about it.
        var seen: Set<String> = []
        let eye = Task { while !Task.isCancelled { seen.insert("\(state.theme.measure.line) \(state.themes.mistake ?? "")"); try? await Task.sleep(for: .milliseconds(2)) } }
        for line in [26, 27, 28] {
            let whole = Data(theme(line).utf8), handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: 0)
            try await Task.sleep(for: .milliseconds(60))
            try handle.write(contentsOf: whole.prefix(20))
            try await Task.sleep(for: .milliseconds(60))
            try handle.write(contentsOf: whole.dropFirst(20))
            try handle.close()
            await shows(CGFloat(line), "In parts")
        }
        eye.cancel()
        check(seen.isSubset(of: ["25.0 ", "26.0 ", "27.0 ", "28.0 "]), "Half a file never shows, and nothing is said of it: \(seen.sorted())")
        print("  a save shows after: " + took.joined(separator: ", "))

        // A mistake that stays is said with its line, and the look stays too, also when a colour is chosen meanwhile.
        let broken = "{\n  \"base\": \"colour\"\n  \"spacing\": { \"line\": 30 }\n}\n"
        try Data(broken.utf8).write(to: file, options: .atomic)
        check(await themeSoon { state.themes.mistake != nil } && state.themes.mistake == "Line 2: a comma is missing." && state.theme.measure.line == 28 && state.themes.stays, "It is said once it stays: \(state.themes.mistake ?? "")")
        check(ThemeNotes.words(state.themes).shown == ["Line 2: a comma is missing. Until that is mended, everything looks as before."], "In whole words")
        var inks = state.readingInks
        inks.code = .init(light: 0x112233, dark: 0xCCDDEE)
        let had = state.readingInks
        state.setReadingInks(inks)
        await state.settled()
        check((try? String(contentsOf: file, encoding: .utf8)) == broken && state.readingInks == had && !state.settingsNotice.isEmpty, "A file with a mistake isn't written in: \(state.settingsNotice)")
        try Data(theme(31).utf8).write(to: file, options: .atomic)
        await shows(31, "Mended")
        // More than three things are said as three and how many more.
        try Data("{ \"base\": \"ink\", \"a1\": 1, \"a2\": 1, \"a3\": 1, \"a4\": 1, \"a5\": 1, \"a6\": 1, \"a7\": 1, \"spacing\": { \"line\": 32 } }".utf8).write(to: file, options: .atomic)
        await shows(32, "With mistakes that aren't fatal")
        check(ThemeNotes.words(state.themes).shown.count == 3 && ThemeNotes.words(state.themes).more.count == 4, "Three are shown, and that there are 4 more: \(ThemeNotes.words(state.themes))")

        // Gone in Finder: the next one, without a word.
        try Data(theme(33).utf8).write(to: folder.appendingPathComponent("Zebra.json"))
        _ = await themeSoon { state.themes.all.count == 2 }
        try fm.moveItem(at: file, to: folder.appendingPathComponent("Another.json"))
        check(await themeSoon { state.themes.file == "Zebra.json" && state.theme.measure.line == 33 }, "Renamed in Finder, the next one by name shows: \(state.themes.file ?? "none")")
        await state.settled()
        check(state.settingsNotice.isEmpty || state.settingsNotice.contains("mistake"), "And nothing is said")
        try fm.removeItem(at: folder.appendingPathComponent("Another.json"))
        try fm.removeItem(at: folder.appendingPathComponent("Zebra.json"))
        check(await themeSoon { state.themes.file == nil && state.themes.all.isEmpty && state.theme == .standard }, "With none left it is as in Colour")
        await state.settled()
        check(store.theme == nil && store.readingInks == .standard, "And so after a restart")
        // Nothing watches once no view shows it.
        watching.cancel()
        check(await themeSoon { state.themes.watchers == 0 && state.themes.watch == nil }, "Without a view that shows it nothing is watched")
        // A theme with a mistake at the start of the app: there is no look from before.
        try store.setTheme("late.json")
        try Data(broken.utf8).write(to: folder.appendingPathComponent("late.json"))
        let late = themePicker(store).state
        late.setReading(.own)
        check(await themeSoon { late.themes.mistake != nil } && late.theme == .standard && ThemeNotes.words(late.themes).shown[0].hasSuffix("the four colours alone are used."), "At the start of the app the four colours stand in: \(ThemeNotes.words(late.themes).shown)")
    }

    /// An open chat takes another room at once: every text has it, also those that weren't built, and one stays about where one read.
    @MainActor static func themeOpen(_ root: URL) async throws {
        let long = ChatTurn(id: "long", items: [AsterRig.item("lu", .user(ChatUserMessage(text: "What was wrong?"))), AsterRig.item("la", .assistant(ChatText(text: longReport(160), streaming: false)))])
        let bench = AsterChat(root, AsterChat.turns(30) + [long] + AsterChat.turns(30).map { ChatTurn(id: "z" + $0.id, items: $0.items.map { AsterRig.item("z" + $0.id, $0.content) }) })
        await bench.settle()
        guard let column = bench.column, let document = column.documentView else { return check(false, "The column scrolls") }
        func texts() -> [ChatProseTextView] { bench.views(ChatProseTextView.self) }
        /// Which part of the long reply stands in the middle of the view, from 0 to 1.
        func stands() -> CGFloat? {
            guard let view = texts().max(by: { $0.frame.height < $1.frame.height }), view.frame.height > 2_000 else { return nil }
            return (column.contentView.bounds.midY - view.convert(.zero, to: document).y) / view.frame.height
        }
        bench.scroll(to: document.frame.height * 0.5)
        for _ in 0 ..< 6 { await bench.rest(80) }
        guard let was = stands() else { return check(false, "The long reply is in view") }
        let text = "{ \"base\": \"colour\", \"fonts\": { \"words\": \"serif\" }, \"sizes\": { \"words\": 1.3 }, \"spacing\": { \"line\": 30, \"paragraph\": 24, \"columnWidth\": 520 } }", store = bench.state.store
        try store.themes.put(text, in: "tall.json")
        try store.setTheme("tall.json")
        bench.state.setReading(.own)
        bench.state.lookAtThemes(sure: true)
        for _ in 0 ..< 10 { await bench.rest(80) }
        let theme = bench.state.theme, now = stands()
        check(theme.column == 520 && !texts().isEmpty && texts().allSatisfy { $0.content?.style.theme == theme && $0.frame.width <= 520 + 30 }, "Every text of the open chat has the theme and its column: \(texts().map(\.frame.width))")
        check(now.map { abs($0 - was) < 0.06 } == true, "What stood in the middle of the view is still about there: \(was), \(now ?? -1)")
        // What is known of the rows that aren't built is what they come out as, or near it.
        let guessed = bench.conversation.rows.heights.length
        for part in stride(from: CGFloat(0), through: 1, by: 0.02) { bench.scroll(to: document.frame.height * part); await bench.rest(20) }
        for _ in 0 ..< 4 { await bench.rest(60) }
        let real = bench.conversation.rows.heights.length
        check(abs(guessed - real) / real < 0.12, "The column was about as long as it turned out: \(guessed), \(real)")
        await bench.state.settled()
        await bench.close()
    }

    /// The part of Settings: what is there with Your Own and only then, and what its buttons do.
    @MainActor static func themePage(_ root: URL) async throws {
        let store = Store(root.appendingPathComponent("themes-page")), (state, opened) = themePicker(store)
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let remembered = UserDefaults.standard.string(forKey: SettingsNavigation.key)
        defer { UserDefaults.standard.set(remembered, forKey: SettingsNavigation.key) }
        state.settingsNavigation.show(.appearance)
        let window = LauncherWindow.make(root: SettingsView(state: state), size: LauncherLayout.settingsNow, minimum: LauncherLayout.settingsMinimum)
        defer { window.contentViewController = nil; window.close() }
        try await settle(window)
        func button(_ name: String) -> Element? { elements(window).first { $0.role == "AXButton" && $0.text == name } }
        check(button("Edit as JSON…") == nil && button("Reset") == nil && !elements(window).contains { $0.role == "AXMenuButton" && $0.text.hasPrefix("Theme") }, "Nothing of themes while another style is chosen")
        state.setReading(.own)
        await state.settled()
        try await settle(window)
        check(button("Edit as JSON…") != nil && button("Reset")?.enabled == false && state.themes.watchers == 1, "With Your Own the file's button and Reset, and the folder is looked after")
        check(button("Edit as JSON…")?.press() == true, "It can be pressed")
        await state.settled()
        try await settle(window)
        check(opened().count == 1 && state.themes.file == "My Theme.json", "The file is made and opened")
        try Data("{ \"base\": \"ink\", \"zebra\": 1 }".utf8).write(to: store.themes.url.appendingPathComponent("My Theme.json"), options: .atomic)
        _ = await themeSoon { state.themes.read?.notes.isEmpty == false }
        try await settle(window)
        check(elements(window).contains { $0.text.contains("“zebra” isn’t a name that counts here.") }, "What isn't right in it is said there: \(elements(window).map(\.text).filter { $0.contains("Line") })")
        check(button("Reset")?.enabled == true, "There is something to reset now")
        let words = ["theme", "JSON", "import", "column width"].filter { word in !SettingsCatalog.search(word).flatMap(\.rows).contains { $0.id == ReadingSettings.file } }
        check(words.isEmpty, "The search finds it: \(words)")
        state.setReading(.plain)
        await state.settled()
        try await settle(window)
        check(await themeSoon { state.themes.watchers == 0 }, "In another style nothing is watched")
    }
}
