import AppKit
import SwiftUI

/// Escape closes the innermost thing that is open, and never the main window. SHELLSTAR_TEST_ONLY=escape runs these alone.
extension Tests {
    static func escapeCloses(_ root: URL) async throws {
        escapePopovers()
        try escapeSheets()
        try await escapeWindow(root)
        try escapeSources()
    }

    private static func pressed(_ code: UInt16, _ letter: String, _ flags: NSEvent.ModifierFlags = [], held: Bool = false, in window: NSWindow? = nil) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window?.windowNumber ?? 0, context: nil,
                         characters: letter, charactersIgnoringModifiers: letter, isARepeat: held, keyCode: code)!
    }
    private static func escape(held: Bool = false) -> NSEvent { pressed(53, "\u{1B}", held: held) }
    private static func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView()
        return window
    }

    private static func escapePopovers() {
        let main = window(), first = window(), second = window(), sheet = window(), settings = window()
        // Windows that nobody sees stand for the popovers, which hang on the main one.
        let look = PopoverEscape.look
        defer { PopoverEscape.look = look }
        PopoverEscape.look = { ($0 !== settings, $0 === first || $0 === second ? main : nil) }
        var closed: [String] = []
        func open(_ name: String, in window: NSWindow) -> PopoverEscape.Watcher {
            let watcher = PopoverEscape.Watcher { closed.append(name) }
            window.contentView!.addSubview(watcher)
            return watcher
        }
        let outer = open("outer", in: first), inner = open("inner", in: second)
        check(!PopoverEscape.takes(escape(), in: settings) && !PopoverEscape.takes(escape(), in: sheet) && closed.isEmpty,
              "Escape in another window or in a sheet closes no popover behind it")
        check(!PopoverEscape.takes(pressed(53, "\u{1B}", .command), in: main) && !PopoverEscape.takes(pressed(36, "\r"), in: main) && closed.isEmpty,
              "Only Escape alone closes one")
        check(PopoverEscape.takes(escape(), in: main) && closed == ["inner"], "The keyboard is in the window, and Escape closes the popover opened last")
        check(PopoverEscape.takes(escape(held: true), in: main) && closed == ["inner"], "A held Escape closes no more than that, and goes to nobody else: over a chat it would stop the reply")
        inner.removeFromSuperview()
        check(PopoverEscape.takes(escape(), in: first) && closed == ["inner", "outer"], "Then the one under it, also with the keyboard in it")
        outer.removeFromSuperview()
        check(!PopoverEscape.takes(escape(), in: main) && !PopoverEscape.takes(escape(held: true), in: main), "With none left Escape goes on to whom it is for")

        let panel = open("panel", in: main)
        check(!PopoverEscape.takes(escape(), in: sheet) && PopoverEscape.takes(escape(), in: main) && closed.last == "panel", "A panel over the composer goes the same way, but not from a sheet over it")
        // Add Site… in the project's Network sheet: the popover goes, and the sheet only with the next Escape.
        let site = window()
        PopoverEscape.look = { (true, $0 === site ? sheet : nil) }
        let adding = open("site", in: site)
        check(PopoverEscape.takes(escape(), in: sheet) && closed.last == "site", "A popover over a sheet closes before the sheet")
        adding.removeFromSuperview()
        check(!PopoverEscape.takes(escape(), in: sheet), "and the next Escape is the sheet's")
        PopoverEscape.look = { ($0 !== settings, nil) }
        // An input method's own Escape.
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        main.contentView!.addSubview(text)
        main.makeFirstResponder(text)
        text.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        check(text.hasMarkedText() && !PopoverEscape.takes(escape(), in: main), "While an input method composes, Escape is its own")
        text.unmarkText()
        panel.removeFromSuperview()
        check(!PopoverEscape.takes(escape(), in: main), "A panel that is gone takes no key")
        for each in [main, first, second, sheet, settings, site] { each.contentView = nil; each.close() }
    }

    private static func escapeSheets() throws {
        var closed = 0
        let host = window()
        host.contentView = NSHostingView(rootView: Button("Done") { closed += 1 }.closesSheet { closed += 10 }.frame(width: 200, height: 60))
        host.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        _ = host.contentView?.performKeyEquivalent(with: escape())
        check(closed == 10, "A sheet with one button left closes with Escape: \(closed)")
        _ = host.contentView?.performKeyEquivalent(with: pressed(36, "\r"))
        check(closed == 11, "and with Return: \(closed)")
        host.contentView = nil
        host.close()
    }

    private static func escapeWindow(_ root: URL) async throws {
        let base = root.appendingPathComponent("escape"), shop = base.appendingPathComponent("shop")
        try fm.createDirectory(at: shop, withIntermediateDirectories: true)
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let state = PickerState(store: Store(base.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in sample }, fetch: { _, _ in result }, services: inert)
        var quits = 0
        state.quit = { quits += 1 }
        state.closeWindow = { quits += 100 }
        state.catalog = result
        func press(_ focus: KeyFocus = .window) async -> Bool {
            let taken = state.key(escape(), focus: focus)
            await state.settled()
            return taken
        }
        // A window without a project, a project's page with nothing written, and the same from a button, a list or the search.
        check(await press() && quits == 0, "In a window without a project Escape closes nothing")
        state.choose(shop.path)
        state.pickModel(large)
        await state.settled()
        for focus in [KeyFocus.window, .control, .text, .field, .terminal, .composing] { _ = await press(focus) }
        check(quits == 0 && state.path == shop.path && state.terminals.chats.isEmpty, "On a project's page, with no chat open, Escape never closes the window, wherever the keyboard is")
        // Every sheet the window has, one step at a time.
        for screen in [Screen.models, .chats, .options, .instructions] {
            state.show(screen)
            check(state.screen == screen, "The sheet opens: \(screen)")
            _ = await press()
            check(state.screen == .projects && quits == 0, "Escape closes the sheet \(screen), and the window stays")
            _ = await press()
            check(quits == 0, "also when it is pressed once more")
        }
        state.drafts.choosing = true
        state.search = "sh"
        check(await press() && !state.drafts.choosing && state.search == "sh" && quits == 0, "The panel of harness, model and engine closes before the search is cleared")
        check(await press() && state.search.isEmpty && quits == 0, "then the search")
        check(await press() && quits == 0, "and then nothing more")
        let chat = OpenChat.still(folder: shop.path, model: large, phase: .running)
        state.terminals.add(chat)
        state.show(chat)
        check(await !press() && quits == 0, "Over a chat the key goes on: a card may be denied with it")
        state.terminals.close(chat)
    }

    /// What keeps the rule for what is written next.
    private static func escapeSources() throws {
        var popovers: [String] = [], alone: [String] = []
        for name in try fm.contentsOfDirectory(atPath: "Sources").sorted() where name.hasSuffix(".swift") {
            let lines = try String(contentsOfFile: "Sources/" + name, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                if name != "PopoverEscape.swift", line.contains(".popover(") || line.contains("NSPopover") { popovers.append("\(name):\(index + 1)") }
                // The panels over the composer have their own watcher, and the update's and the benchmark's are windows of their own.
                if !["ChatPanels.swift", "UpdateWindow.swift", "BenchRunView.swift"].contains(name), line.contains(".keyboardShortcut(.defaultAction)"),
                   ["\"Done\"", "\"OK\"", "\"Close\""].contains(where: line.contains) { alone.append("\(name):\(index + 1)") }
            }
        }
        check(popovers.isEmpty, "Every popover is made with `panel`, which Escape closes: \(popovers)")
        check(alone.isEmpty, "A sheet's only button closes it with Escape too (`closesSheet`): \(alone)")
        let launcher = try String(contentsOfFile: "Sources/Launcher.swift", encoding: .utf8)
        let first = launcher.range(of: "PopoverEscape.takes(event, in: source)"), then = launcher.range(of: "terminals.intercept(event")
        check(first != nil && then != nil && first!.lowerBound < then!.lowerBound, "The innermost popover is asked before the terminal and the window")
    }
}
