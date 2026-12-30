import AppKit
import SwiftUI

// The row Reading of Settings › Appearance: the files it is kept in, its preview and tiles, the colours of Your Own, and an open chat that follows. Part of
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
        check(missing.isEmpty && SettingsCatalog.row(ReadingSettings.file).pane == .appearance, "The search finds it by each word: \(missing)")

        // The row in the window: a preview and a tile for each, a click, the arrows, and what VoiceOver has.
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let remembered = UserDefaults.standard.string(forKey: SettingsNavigation.key)
        defer { UserDefaults.standard.set(remembered, forKey: SettingsNavigation.key) }
        state.settingsNavigation.show(.appearance)
        let window = LauncherWindow.make(root: SettingsView(state: state), size: LauncherLayout.settingsNow, minimum: LauncherLayout.settingsMinimum)
        defer { window.contentViewController = nil; window.close() }
        try await settle(window)
        let all = ChatReading.allCases
        func tiles() -> [Element] { all.compactMap { reading in elements(window).first { $0.role == "AXButton" && $0.text == reading.name + ". " + reading.line } } }
        func chosen() -> [Bool] { tiles().map { unsafeBitCast($0.object, to: ChosenNode.self).isAccessibilitySelected?() ?? false } }
        /// The preview's own text: the last of the views that lie over each other there, the others being as tall as it may be.
        func preview() -> ChatProseTextView? { (window.contentView?.descendants ?? []).compactMap { $0 as? ChatProseTextView }.first { $0.content?.style.reading == state.reading && !$0.isHiddenOrHasHiddenAncestor } }
        check(tiles().count == all.count && chosen() == all.map { $0 == .plain }, "A tile for each by its name and line, and which is chosen: \(tiles().map(\.text)), \(chosen())")
        check(!elements(window).contains { $0.text.contains("What was wrong") || $0.text.contains("ROAST3") || $0.text == "Aa" }, "The preview and what is in the tiles are pictures")
        check(preview().map { !$0.isSelectable && !$0.acceptsFirstResponder && $0.string.contains("ROAST3") } == true, "The preview is drawn by the chat's own view")
        for reading in [ChatReading.marker, .ink, .own, .colour] {
            check(tiles()[all.firstIndex(of: reading)!].press() == true, "A click chooses")
            await state.settled()
            try await settle(window)
            check(state.reading == reading && store.reading == reading && chosen() == all.map { $0 == reading } && preview()?.content?.style.reading == reading, "\(reading.name) is kept, and the preview has it at once: \(chosen())")
        }

        // What it shows is as wide as the window, at its own size and at its narrowest, with the colours of Your Own too.
        for size in [LauncherLayout.settingsNow, LauncherLayout.settingsMinimum] {
            window.setContentSize(size)
            for reading in [ChatReading.own, .colour] {
                state.setReading(reading)
                await state.settled()
                try await settle(window)
                let split = (window.contentView?.descendants ?? []).compactMap { $0 as? NSSplitView }.first, whole = split.map { $0.convert($0.bounds, to: nil) } ?? .zero
                let parts = split?.arrangedSubviews.map { $0.convert($0.bounds, to: nil) } ?? []
                check(whole.minX >= -1 && whole.maxX <= size.width + 1 && parts.count == 2 && parts.allSatisfy { $0.minX >= -1 && $0.maxX <= size.width + 1 }, "\(reading.name): the page keeps to a window \(Int(size.width)) wide: \(whole) \(parts)")
            }
        }
        window.setContentSize(LauncherLayout.settingsNow)
        try await settle(window)

        // One height, whatever the style, and nothing cut off: at the narrowest, the usual and a wide window.
        for width in [LauncherLayout.settingsMinimum.width, LauncherLayout.settings.width, 1_200] {
            let room = width - LauncherLayout.settingsSidebar - 70
            let heights = all.map { reading -> CGFloat in
                let host = NSHostingView(rootView: ReadingPreview(reading: reading, own: .standard).frame(width: room))
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                let page = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
                page.isReleasedWhenClosed = false
                page.contentView = host
                defer { page.contentView = nil; page.close() }
                host.layoutSubtreeIfNeeded()
                let texts = host.descendants.compactMap { $0 as? ChatProseTextView }
                let inside = texts.allSatisfy { text in
                    guard let layout = text.layoutManager, let container = text.textContainer else { return false }
                    layout.ensureLayout(for: container)
                    return host.bounds.contains(text.convert(NSRect(x: 0, y: 0, width: text.bounds.width, height: layout.usedRect(for: container).height), to: host))
                }
                check(inside && !texts.isEmpty, "\(reading.name) in a window \(Int(width)) wide: nothing is cut off")
                return host.fittingSize.height
            }
            check(Set(heights).count == 1 && heights[0] >= ReadingPreview.tall && (width < LauncherLayout.settings.width || heights[0] == ReadingPreview.tall), "The preview is as tall in every style, in a window \(Int(width)) wide: \(heights)")
        }

        // Tab comes to the tiles in a window that has the keys, which no check has.
        func next(_ key: KeyEquivalent, _ now: ChatReading) -> ChatReading? { ReadingTiles.chosen(by: key, from: now, of: all) }
        check([.leftArrow, .upArrow].allSatisfy { next($0, .marker) == .colour && next($0, .plain) == .plain } && [.rightArrow, .downArrow].allSatisfy { next($0, .marker) == .ink && next($0, all[all.count - 1]) == all.last }
              && next(.space, .plain) == nil, "The arrows go from one to the next, and stay at an end")

        // Side by side where there is room, else in two rows as even as they can be.
        func rows(_ styles: [ChatReading], _ width: CGFloat) -> [Int] {
            let host = NSHostingView(rootView: ReadingTiles(styles: styles, chosen: .plain) { _ in }.frame(width: width))
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let page = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            page.isReleasedWhenClosed = false
            page.contentView = host
            defer { page.contentView = nil; page.close() }
            host.layoutSubtreeIfNeeded()
            return Dictionary(grouping: elements(page).filter { $0.role == "AXButton" }.map { ($0.frame.maxY / 20).rounded() }) { $0 }.sorted { $0.key > $1.key }.map(\.value.count)
        }
        let many = all.count, five = Array(all.prefix(5))
        check(rows(all, 480) == [many] && rows(five, 320) == [3, 2] && rows(all, 200) == [(many + 1) / 2, many / 2], "In one row at the window's size, in two in the First Steps' column and wherever there is less room: \(rows(all, 480)), \(rows(five, 320)), \(rows(all, 200))")

        // The colours of Your Own: only while it is the style, by name, and which is chosen.
        func names() -> [String] { elements(window).filter { $0.role == "AXButton" }.map(\.text) }
        check(!names().contains("Violet") && !names().contains { $0.hasPrefix("Other colour") }, "No colours to choose while another is the style")
        state.setReading(.own)
        await state.settled()
        try await settle(window)
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        check(names().filter { $0 == "Violet, chosen" }.count == 2 && names().contains("Green, chosen") && names().contains("Blue, chosen") && names().filter { $0.hasPrefix("Rust") }.count == 4
              && ChatInks.Part.allCases.allSatisfy { names().contains("Other colour for " + $0.name) }, "Four rows of eight colours and the picker, which begin with Colour's: \(names())")
        func button(_ name: String, _ at: Int = 0) -> Element? { let found = elements(window).filter { $0.role == "AXButton" && $0.text == name }; return at < found.count ? found[at] : nil }
        check(button("Reset")?.enabled == false, "Nothing to reset")
        check(button("Teal")?.press() == true, "A colour can be chosen")
        await state.settled()
        try await settle(window)
        var due = ChatInks.standard
        due.heading[dark: dark] = ChatInks.row[3].pair[dark: dark]
        check(state.readingInks == due && store.readingInks == due && names().contains("Teal, chosen") && preview()?.content?.style.theme == .own(due), "It is for headings, in the look that is chosen alone, kept, and in the preview")
        check(!names().contains { $0.hasPrefix("Make It Readable") } && elements(window).filter { $0.text.hasSuffix(": easy to read") }.count == 4, "All are easy to read")
        // What the picker sends.
        due.code[dark: dark] = 0x7A7A7A
        state.setReadingInks(due)
        await state.settled()
        try await settle(window)
        check(names().contains("Other colour for Code, chosen") && ChatInks.reads(0x7A7A7A, dark: dark) == !elements(window).contains { $0.text.hasSuffix("Code: hard to read") }, "A colour of the picker's is chosen there")
        due.code[dark: dark] = dark ? 0x3A2A1C : 0xF0E0A0
        state.setReadingInks(due)
        await state.settled()
        try await settle(window)
        check(elements(window).contains { $0.text.hasSuffix("Code: hard to read") } && elements(window).filter { $0.text.hasSuffix(": easy to read") }.count == 3 && button("Make It Readable: Code") != nil, "One that is hard to read says so, and stays")
        check(button("Make It Readable: Code")?.press() == true, "It can be mended")
        await state.settled()
        try await settle(window)
        check(ChatInks.reads(state.readingInks.code[dark: dark], dark: dark) && store.readingInks == state.readingInks && button("Make It Readable: Code") == nil, "Then it is easy to read")
        // The Mac's picker, open for one of them, goes with the Settings window.
        do {
            let settings = SettingsWindow.make(state: state), front = InkPanel.shared.front
            defer { settings.contentViewController = nil; InkPanel.shared.front = front }
            InkPanel.shared.front = { _ in }
            var taken: [UInt32] = []
            InkPanel.shared.open(0x123456, title: "Code") { taken.append($0) }
            NSColorPanel.shared.color = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
            InkPanel.shared.take(.shared)
            check(taken == [0xFF0000], "The picker's colour is taken: \(taken)")
            settings.close()
            NSColorPanel.shared.color = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
            InkPanel.shared.take(.shared)
            check(taken == [0xFF0000], "and none any more once Settings has closed: \(taken)")
        }
        check(button("Reset")?.enabled == true && button("Reset")?.press() == true, "Reset can be used now")
        await state.settled()
        try await settle(window)
        check(state.readingInks == .standard && store.readingInks == .standard && state.reading == .own, "Both looks are as at first, and the style stays")

        // The Mac's picker, without showing it: what it sends goes where it was opened for, and nowhere once it was left.
        var sent: [UInt32] = []
        let front = InkPanel.shared.front
        defer { InkPanel.shared.front = front }
        var fronted = 0
        InkPanel.shared.front = { _ in fronted += 1 }
        InkPanel.shared.open(0x112233, title: "Code") { sent.append($0) }
        NSColorPanel.shared.color = ChatInks.shade(0x445566)
        InkPanel.shared.take(NSColorPanel.shared)
        InkPanel.shared.take(NSColorPanel.shared)
        check(sent == [0x445566] && fronted == 1, "A colour comes once: \(sent)")
        InkPanel.shared.leave()
        NSColorPanel.shared.color = ChatInks.shade(0x778899)
        InkPanel.shared.take(NSColorPanel.shared)
        check(sent == [0x445566] && !NSColorPanel.shared.isVisible, "And none after it was left")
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
        let look = ChatReading.own.look(inks), strong = [look.heading, look.line.code.ink, look.mark, look.line.link.ink].flatMap { ink in [false, true].map { dark in ChatInks.ratio(shown(ink, dark) ?? 0, dark: dark) } }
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
