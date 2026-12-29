import AppKit
import SwiftUI

// The row Reading of Settings › Chats: the file it is kept in, its two cards, and an open chat that follows. Part of
// SHELLSTAR_TEST_ONLY=reading. The windows are never shown, and what is said in them is made up.

extension Tests {
    @MainActor static func readingSetting(_ root: URL) async throws {
        let store = Store(root.appendingPathComponent("reading"))
        func picker() -> PickerState {
            let one = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
            one.reload()
            return one
        }
        let state = picker(), before = store.signature, file = store.file(ReadingSettings.file)
        check(state.reading == .plain && ChatReading.allCases.first == .plain, "Plain at first")
        state.setReading(.colour)
        check(state.reading == .colour, "The other at once")
        await state.settled()
        check((try? String(contentsOf: file, encoding: .utf8)) == "colour\n" && store.signature != before && picker().reading == .colour, "Kept in a file of its own, and there after a restart")
        try store.setReading(.plain)
        state.reload()
        check(state.reading == .plain, "A change from elsewhere is taken in")
        for data in [Data([0xFF, 0xFE, 0x00]), Data("comfortable".utf8), Data()] {
            try data.write(to: file)
            check(picker().reading == .plain, "A file that nobody can read is Plain")
        }
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        check(picker().reading == .plain, "So is a folder in its place")
        try FileManager.default.removeItem(at: file)
        state.setReading(.colour)
        await state.settled()
        state.resetSettings()
        await state.settled()
        check(state.reading == .plain && store.reading == .plain, "Reset to Defaults puts Plain back")

        let missing = ["font", "text", "spacing", "line height", "density", "compact", "colour", "color", "readability", "reading", "style"].filter { word in !SettingsCatalog.search(word).flatMap(\.rows).contains { $0.id == ReadingSettings.file } }
        check(missing.isEmpty && SettingsCatalog.sections(in: .chats).prefix(2).map(\.title) == ["Chats", "Reading"], "The search finds it by each word: \(missing)")

        // The row in the window: two cards, a click, the arrows, and what VoiceOver has.
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let remembered = UserDefaults.standard.string(forKey: SettingsNavigation.key)
        defer { UserDefaults.standard.set(remembered, forKey: SettingsNavigation.key) }
        state.settingsNavigation.show(.chats)
        let window = LauncherWindow.make(root: SettingsView(state: state), size: LauncherLayout.settingsNow, minimum: LauncherLayout.settingsMinimum)
        defer { window.contentViewController = nil; window.close() }
        try await settle(window)
        func cards() -> [Element] { ChatReading.allCases.compactMap { reading in elements(window).first { $0.role == "AXButton" && $0.text == reading.name + ". " + reading.line } } }
        func chosen() -> [Bool] { cards().map { unsafeBitCast($0.object, to: ChosenNode.self).isAccessibilitySelected?() ?? false } }
        let all = ChatReading.allCases
        check(cards().count == all.count && chosen() == all.map { $0 == .plain }, "A card for each by its name and line, and which is chosen: \(cards().map(\.text)), \(chosen())")
        check(!elements(window).contains { $0.text.contains("What was wrong") || $0.text.contains("ROAST3") }, "The words in them are a picture")
        let texts = (window.contentView?.descendants ?? []).compactMap { $0 as? ChatProseTextView }
        check(texts.count >= 4 && texts.allSatisfy { !$0.isSelectable && !$0.acceptsFirstResponder && $0.string == texts[0].string && $0.frame.size.height == texts[0].frame.size.height },
              "Each draws the reply by the chat's own view, as tall in all: \(texts.map(\.frame.size))")
        check(cards().last?.press() == true, "A click chooses")
        await state.settled()
        try await settle(window)
        check(state.reading == all.last && store.reading == all.last && chosen() == all.map { $0 == all.last }, "And is kept: \(chosen())")

        // Tab comes to the row in a window that has the keys, which no check has. The arrows choose what stands on their side.
        check([.leftArrow, .upArrow].allSatisfy { ReadingSettingLine.chosen(by: $0, from: .marker) == .colour && ReadingSettingLine.chosen(by: $0, from: .plain) == .plain }
              && [.rightArrow, .downArrow].allSatisfy { ReadingSettingLine.chosen(by: $0, from: .marker) == .ink && ReadingSettingLine.chosen(by: $0, from: all[all.count - 1]) == all.last }
              && ReadingSettingLine.chosen(by: .space, from: .plain) == nil, "The arrows go from one to the next, and stay at an end")
    }

    // MARK: One's own colours

    /// The colours to choose from, what makes one easy to read, and the file.
    @MainActor static func readingOwn() {
        let least = ChatInks.row.map { min(ChatInks.ratio($0.pair.light, dark: false), ChatInks.ratio($0.pair.dark, dark: true)) }
        check(ChatInks.row.count == 8 && least.allSatisfy { $0 >= 5.85 }, "The eight colours are easy to read on both pages: \(least.map { ($0 * 10).rounded() / 10 })")
        check(ChatInks.ratio(0xFFFFFF, dark: false) == 1 && abs(ChatInks.ratio(0, dark: false) - 21) < 0.001 && !ChatInks.reads(0x7A5A3C, dark: true) && ChatInks.reads(0x7A5A3C, dark: false), "The ratio is the terminal's own, on the page of the look")
        for ink: UInt32 in [0x7A5A3C, 0xFF0000, 0x0000FF, 0xFFFF00, 0x1E1E1E, 0xFFFFFF, 0x808080, 0x5FD37A] {
            for dark in [false, true] {
                let mended = ChatInks.mended(ink, dark: dark), ratio = ChatInks.ratio(mended, dark: dark)
                // The nearest: a step less wouldn't do. As it was where it did.
                check(ratio >= 4.6 && (ChatInks.ratio(ink, dark: dark) >= 4.6 ? mended == ink : ratio < 4.95), String(format: "#%06X becomes #%06X, %.2f to 1", ink, mended, ratio))
                func hue(_ hex: UInt32) -> CGFloat? { let own = ChatInks.shade(hex).usingColorSpace(.sRGB)!; return own.saturationComponent < 0.05 ? nil : own.hueComponent }
                if let was = hue(ink), let now = hue(mended) { check(min(abs(was - now), 1 - abs(was - now)) < 0.02, String(format: "And keeps its hue, #%06X", mended)) }
            }
        }
        var inks = ChatInks.standard
        (inks.code.dark, inks.link.light) = (0x7A5A3C, 0x123456)
        check(ChatInks(text: inks.text) == inks && inks.text.split(separator: "\n").count == 4, "What is written is read again: \(inks.text)")
        check(ChatInks(text: "") == .plain && ChatInks(text: "nothing of the kind\n\u{0}\u{1}\nheading #12345 #FFFFFF\ncode #GGGGGG #FFFFFF\nmark\nlink 1 2 3") == .plain, "What can't be read is as in Plain")
        check(ChatInks(text: "link #0B6E75 #4FC7CF\nheading #FFF\n").link == ChatInks.row[3].pair && ChatInks(text: "link #0B6E75 #4FC7CF\nheading #FFF\n").heading == ChatInks.plain.heading, "And what can be stays")
        check(ChatInks.hex(NSColor(displayP3Red: 1, green: 0, blue: 0, alpha: 0.5)) == 0xFF0000 && ChatInks.hex(NSColor(white: 0.5, alpha: 1)).map { $0 >> 16 == $0 & 0xFF } == true, "A colour of the picker's is one that a screen has")

        // What is drawn: the four, and nothing else.
        let own = ChatReading.own.look(inks), colour = ChatReading.colour.look, same = ChatReading.own.look(inks)
        func shown(_ colour: NSColor?, _ dark: Bool) -> UInt32? {
            var found: UInt32?
            NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { found = colour.flatMap(ChatInks.hex) }
            return found
        }
        check(shown(own.line.code.ink, true) == 0x7A5A3C && shown(own.line.code.ink, false) == inks.code.light && shown(own.line.link.ink, false) == 0x123456 && shown(own.heading, true) == inks.heading.dark
              && shown(own.mark, false) == inks.mark.light && shown(own.cells.line.code.ink, true) == 0x7A5A3C, "Each colour is where it belongs, in cells too, each for its look")
        check(own.words === colour.words && own.line.title === colour.line.title && own.headings == colour.headings && own.line.code.size == colour.line.code.size, "The words, the sizes and the letters are Colour's")
        check(own.heading === same.heading && own.line.link.line === same.line.link.line, "The same colours are the same, so that text that has them is not laid out again")
        check(ChatType.beside(terminal: 13, reading: .plain, own: inks) == .beside(terminal: 13), "In another style they change nothing")
        let before = ChatColumn.strong
        defer { ChatColumn.strong = before }
        ChatColumn.strong = true
        let strong = ChatInks.Part.allCases.flatMap { part in [false, true].map { dark in ChatInks.ratio(shown(inks.shade(part), dark) ?? 0, dark: dark) } }
        check(strong.allSatisfy { $0 >= 7 }, "Increase Contrast wins over them: \(strong.map { ($0 * 10).rounded() / 10 })")
    }

    /// The file, a picker that sends many colours, quitting, and Reset to Defaults.
    @MainActor static func readingOwnKept(_ root: URL) async throws {
        let store = Store(root.appendingPathComponent("reading-own")), file = store.file(ReadingSettings.inks)
        func picker() -> PickerState {
            let one = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
            one.reload()
            return one
        }
        let state = picker()
        check(state.readingInks == .standard && !fm.fileExists(atPath: file.path), "Colour's at first, and no file for it")
        var inks = ChatInks.standard, written = Set<Data>()
        for step: UInt32 in 0 ..< 200 {
            inks.heading.dark = 0x400000 + step
            state.setReadingInks(inks)
            if let data = try? Data(contentsOf: file) { written.insert(data) }
            if step % 50 == 0 { await Task.yield() }
        }
        check(state.readingInks == inks && written.isEmpty && state.busy, "The picker's colours are drawn at once and not written while more come")
        state.reload()
        check(state.readingInks == inks, "What is on its way isn't taken back by what the file says")
        // As quitting does it.
        let finished = await state.finished(within: .seconds(20))
        check(finished && store.readingInks == inks && picker().readingInks == inks, "Quitting waits for the last one")
        try store.setReadingInks(.plain)
        state.reload()
        check(state.readingInks == .plain, "A change from elsewhere is taken in")
        for data in [Data([0xFF, 0xFE, 0x00]), Data("teal".utf8), Data()] {
            try data.write(to: file)
            check(picker().readingInks == .plain, "A file that nobody can read is Plain's colours")
        }
        try fm.removeItem(at: file)
        try fm.createDirectory(at: file, withIntermediateDirectories: true)
        check(picker().readingInks == .plain, "So is a folder in its place")
        state.setReadingInks(inks)
        await state.settled()
        check(state.readingInks == .plain && state.settingsNotice != "", "What can't be kept isn't shown as if it were: \(state.settingsNotice)")
        try fm.removeItem(at: file)
        state.setReading(.own)
        state.setReadingInks(inks)
        await state.settled()
        check(store.reading == .own && store.readingInks == inks, "The style and its colours are kept")
        state.resetSettings()
        await state.settled()
        check(state.reading == .plain && store.readingInks == .standard && state.readingInks == .standard, "Reset to Defaults puts both back")
    }

    /// An open chat follows at once, and what was read stays where it was.
    @MainActor static func readingPlace(_ root: URL) async throws {
        func texts(_ bench: AsterChat) -> [ChatProseTextView] { bench.views(ChatProseTextView.self) }
        let long = ChatTurn(id: "long", items: [AsterRig.item("lu", .user(ChatUserMessage(text: "What was wrong?"))), AsterRig.item("la", .assistant(ChatText(text: longReport(160), streaming: false)))])
        let bench = AsterChat(root, AsterChat.turns(4) + [long] + AsterChat.turns(3).map { ChatTurn(id: "z" + $0.id, items: $0.items.map { AsterRig.item("z" + $0.id, $0.content) }) })
        await bench.settle()
        guard let column = bench.column else { return check(false, "The column scrolls") }
        /// The line at the view's upper third, and where it stands in the window.
        func seen() -> (words: String, y: CGFloat)? {
            let clip = column.contentView, line = clip.bounds.minY + clip.bounds.height / 3
            for view in texts(bench) {
                let y = view.convert(NSPoint(x: 0, y: 0), to: column.documentView).y
                guard y <= line, y + view.frame.height > line, let layout = view.layoutManager, let container = view.textContainer else { continue }
                let glyph = layout.glyphIndex(for: NSPoint(x: 60, y: line - y), in: container), rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                return ((view.string as NSString).substring(with: NSRange(location: layout.characterIndexForGlyph(at: glyph), length: 12)), y + rect.minY - clip.bounds.minY)
            }
            return nil
        }
        func stands(_ words: String, near y: CGFloat) -> CGFloat? {
            texts(bench).flatMap { view -> [CGFloat] in
                guard let layout = view.layoutManager else { return [] }
                let from = view.convert(NSPoint(x: 0, y: 0), to: column.documentView).y - column.contentView.bounds.minY
                return ChatFinding.ranges(of: words, in: view.string).map { from + layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: NSRange($0, in: view.string).location), effectiveRange: nil).minY }
            }.min { abs($0 - y) < abs($1 - y) }
        }
        let end = column.documentView!.frame.height
        for part in [0.3, 0.5, 0.7] {
            bench.scroll(to: end * part)
            for _ in 0 ..< 5 { await bench.rest(80) }
            guard let was = seen() else { check(false, "There is text at \(part)"); continue }
            for reading in ChatReading.allCases.reversed() {
                bench.state.setReading(reading)
                for _ in 0 ..< 8 { await bench.rest(60) }
                let now = stands(was.words, near: was.y)
                check(texts(bench).allSatisfy { $0.content?.style.reading == reading } && now.map { abs($0 - was.y) <= 1 } == true,
                      "At \(part) of the chat every text is \(reading.name) at once, and what was read stays where it was: \(was) \(now ?? -1)")
            }
        }
        // One's own colours, while they are the style.
        bench.state.setReading(.own)
        for _ in 0 ..< 8 { await bench.rest(60) }
        var inks = ChatInks.standard
        inks.heading = ChatInks.row[3].pair
        let was = seen()
        bench.state.setReadingInks(inks)
        for _ in 0 ..< 8 { await bench.rest(60) }
        let heads = texts(bench).compactMap { view -> NSColor? in
            let at = (view.string as NSString).range(of: "Orders, part")
            return at.length == 0 ? nil : view.textStorage?.attribute(.foregroundColor, at: at.location, effectiveRange: nil) as? NSColor
        }
        check(!heads.isEmpty && heads.allSatisfy { $0 === ChatReading.own.look(inks).heading } && was.map(\.y) == seen().map(\.y), "Another colour is in an open chat at once, and moves nothing: \(heads.count) headings")
        // At its end it stays there.
        bench.conversation.sends += 1
        for _ in 0 ..< 5 { await bench.rest(80) }
        bench.state.setReading(.colour)
        for _ in 0 ..< 8 { await bench.rest(60) }
        check(abs(ChatScrollEnd(column).gap) <= 1, "At its end the column keeps to it: \(ChatScrollEnd(column).gap)")
        await bench.state.settled()
        await bench.close()
    }
}

@objc private protocol ChosenNode {
    @objc optional func isAccessibilitySelected() -> Bool
}
