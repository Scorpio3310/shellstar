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
        check(texts.count == all.count && texts.allSatisfy { !$0.isSelectable && !$0.acceptsFirstResponder && $0.string == texts[0].string && $0.frame.size.height == texts[0].frame.size.height },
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
