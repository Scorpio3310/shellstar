import AppKit
import SwiftUI
import WebKit

// A key the agent presses stays in the page. AppKit makes a second Escape of one the page has no use for, and offers it to all
// that the window holds: the app took it for the person's and asked them whether they take over, and the No of a card that
// asks them was pressed by it. And ⌘W of the agent's was the menu's Close.

/// The person's side of a window: what was asked, and which of its buttons and menu items were pressed.
@MainActor private final class PersonSide: NSObject {
    var asked: [BrowserPress] = [], acted = 0, pressed: [String] = []
    @objc func hit(_ sender: NSButton) { pressed.append(sender.title) }
    @objc func choose(_ sender: NSMenuItem) { pressed.append("menu " + sender.title) }
    func take() -> String {
        defer { (asked, acted, pressed) = ([], 0, []) }
        return ((asked.isEmpty ? [] : ["asked \(asked.count)"]) + (acted == 0 ? [] : ["taken over"]) + pressed).joined(separator: ", ")
    }
}
/// A window that says it is in view and never is, as the browser's own for its pages: AppKit offers a key to the buttons of no other.
private final class UnseenWindow: NSWindow { override var isVisible: Bool { true } }
/// The answers of a card that asks the person, with the keys it gives them (`ChatCardShortcut`), and a sheet's Done.
private struct PersonCard: View {
    let side: PersonSide
    var body: some View {
        VStack {
            Button("No") { side.pressed.append("No") }.modifier(ChatCardShortcut(key: .escape))
            Button("Allow") { side.pressed.append("Allow") }.modifier(ChatCardShortcut(key: .command))
            Button("Always") { side.pressed.append("Always") }.modifier(ChatCardShortcut(key: .optionCommand))
            Button("Yes") { side.pressed.append("Yes") }.keyboardShortcut(.defaultAction)
        }
    }
}

extension Tests {
    static func browserAgentKeys(_ temp: URL) async throws {
        let project = temp.appendingPathComponent("agent keys")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let server = try EngineServer()
        defer { server.stop() }
        server.put("/", title: "Keys", """
            <p><input id="field"> <textarea id="area"></textarea> <button id="button">Button</button></p><dialog id="dialog"><input id="inside"></dialog>
            <script>window.heard = []; addEventListener('keydown', (event) => window.heard.push((event.metaKey ? 'Meta+' : '') + event.key))</script>
            """)
        let side = PersonSide(), tab = BrowserTab(chat: UUID(), project: project.path, store: .nonPersistent())
        defer { tab.close() }
        guard let web = tab.webView as? BrowserWebView else { return check(false, "The page's view is the browser's own") }
        web.holdsBack = { side.asked.append($0); return true }
        web.personActed = { side.acted += 1 }
        try await tab.open(server.url("/"))
        await tab.attend()
        defer { tab.unattend(after: .zero) }

        // The app's menu, with the shortcuts that go to it before the page, and the ones every app has.
        let bar = NSMenu(), menu = NSMenu(), before = NSApp.mainMenu
        for (key, modifiers) in BrowserMenus.keys + [("q", .command), (",", .command), ("h", .command), ("n", .command), (".", .command)] {
            let item = menu.addItem(withTitle: "\(modifiers.rawValue >> 17) \(key)", action: #selector(PersonSide.choose(_:)), keyEquivalent: key)
            (item.keyEquivalentModifierMask, item.target) = (modifiers, side)
        }
        bar.addItem(withTitle: "App", action: nil, keyEquivalent: "").submenu = menu
        NSApp.mainMenu = bar
        defer { NSApp.mainMenu = before }

        // A window as the app's: a card that asks, the pane, a field for the person's words. It is never ordered in.
        let window = UnseenWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let container = BrowserPageContainer(frame: NSRect(x: 0, y: 0, width: 600, height: 700)), composer = NSTextField(frame: NSRect(x: 650, y: 20, width: 200, height: 24))
        let card = NSHostingView(rootView: PersonCard(side: side))
        card.frame = NSRect(x: 650, y: 200, width: 200, height: 220)
        for view in [card, container, composer] as [NSView] { window.contentView?.addSubview(view) }
        for (row, (title, key)) in [("Cancel", "\u{1b}"), ("Done", "\r")].enumerated() {
            let button = NSButton(title: title, target: side, action: #selector(PersonSide.hit(_:)))
            button.frame = NSRect(x: 650, y: 60 + row * 40, width: 100, height: 30)
            button.keyEquivalent = key
            window.contentView?.addSubview(button)
        }
        defer {
            container.release()
            window.close()
        }

        func focus(_ id: String) async {
            _ = try? await tab.evaluate("""
                const dialog = document.getElementById('dialog')
                if (dialog.open && id !== 'inside') dialog.close()
                if (id === 'inside' && !dialog.open) dialog.showModal()
                document.getElementById(id).focus()
                window.heard = []
                """, arguments: ["id": id], in: .page)
        }
        /// The person's own key, as a keyboard sends it.
        func key(_ type: NSEvent.EventType, _ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: tab.webView.window?.windowNumber ?? 1,
                             context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }
        let keys = ["Escape", "Meta+.", "Enter", "Meta+Enter", "Alt+Meta+Enter", "Space", "Tab", "Shift+Tab", "Control+a", "Meta+Backspace", "Alt+ArrowLeft", "PageDown",
                    "Meta+w", "Meta+t", "Meta+Shift+t", "Meta+q", "Meta+,", "Meta+h", "Meta+n"]
        for place in ["in its own window", "in the pane, with the person's keys in the page", "in the pane, with their keys in the composer"] {
            if place != "in its own window" {
                if tab.holder == nil { container.show(tab, label: "Codex"); window.layoutIfNeeded() }
                window.makeFirstResponder(place.hasSuffix("composer") ? composer : tab.webView)
            }
            for id in ["field", "area", "button", "inside"] {
                var told: [String] = [], unheard: [String] = []
                for name in keys {
                    await focus(id)
                    try await tab.press(name)
                    await tab.settle(timeout: .milliseconds(500))
                    let said = side.take()
                    if !said.isEmpty { told.append("\(name): \(said)") }
                    if await engineValue(tab, "String(window.heard.length)") == "0" { unheard.append(name) }
                }
                check(told.isEmpty, "The page \(place), the focus on its \(id): no key of the agent's is asked about, or presses a button or a menu item of the app: \(told)")
                check(unheard.isEmpty, "The page \(place), the focus on its \(id): it hears each of them: not \(unheard)")
            }
            await focus("inside")
            try await tab.press("Escape")
            await tab.settle(timeout: .milliseconds(500))
            check(await engineValue(tab, "String(document.getElementById('dialog').open)") == "false", "The page \(place): the agent's Escape still closes the page's own dialog")
            _ = side.take()
            web.keyDown(with: key(.keyDown, "\u{1b}", 53))
            web.keyUp(with: key(.keyUp, "\u{1b}", 53))
            check(side.take() == "asked 1", "The page \(place): the person's own Escape right after the agent's is asked about")
        }

        // The page says whether it had a use for a key, for the reply.
        await focus("button")
        try await tab.press("Meta+w")
        let unused = tab.unusedKey
        await focus("field")
        try await tab.press("x")
        check(unused && !tab.unusedKey, "The page has no use for ⌘W, and one for a letter in its field")
        _ = try? await tab.evaluate("addEventListener('keydown', (event) => { if (event.metaKey && event.key === 'w') event.preventDefault() })", in: .page)
        try await tab.press("Meta+w")
        check(!tab.unusedKey && side.take().isEmpty, "A page that takes ⌘W for itself has it")
        let say = BrowserHub.Speech("codex"), cli = BrowserHub.Speech("shellstar-browser")
        check(BrowserHub.outside("Meta+w", say) == "close a tab with browser_tabs and close" && BrowserHub.outside("cmd+T", cli) == "open a tab with shellstar-browser tabs and new"
              && BrowserHub.outside("F5", say) == "load the page again with browser_reload" && BrowserHub.outside("Meta+q", say) == ""
              && ["Meta+a", "Meta+c", "Escape", "Enter", "w", "Meta+ArrowLeft", "Meta+s"].allSatisfy { BrowserHub.outside($0, say) == nil }, "A shortcut of a browser's own window names the tool for it, one of the page's nothing")

        // Text, clicks and the wheel stay in the page too: over the edge there are the composer, the buttons and what the pane stands in.
        for place in [composer, tab.webView] as [NSView] {
            window.makeFirstResponder(place)
            _ = try? await tab.evaluate("document.activeElement.blur()", in: .page)
            await tab.type("nowhere\n")
            for point in [CGPoint(x: 700, y: 590), CGPoint(x: 700, y: 400), CGPoint(x: 599, y: 699), CGPoint(x: -20, y: 20)] { await tab.click(at: point) }
            check(composer.stringValue.isEmpty && composer.currentEditor()?.string.isEmpty != false && side.take().isEmpty,
                  "Text typed with nothing focused in the page, and clicks past its edge, reach nothing beside it: \(composer.stringValue)")
        }
        container.release()
        let outer = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 700)), tall = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 4000))
        outer.documentView = tall
        outer.hasVerticalScroller = true
        container.frame = NSRect(x: 0, y: 1500, width: 600, height: 600)
        tall.addSubview(container)
        window.contentView?.addSubview(outer)
        container.show(tab, label: "Codex")
        outer.contentView.scroll(to: NSPoint(x: 0, y: 1500))
        for step in [-3000.0, 3000, 3000] { await tab.scroll(by: CGVector(dx: 0, dy: step)); await tab.settle(timeout: .milliseconds(300)) }
        check(outer.contentView.bounds.origin.y == 1500, "The wheel over the end of the page moves nothing around it: \(outer.contentView.bounds.origin.y)")
        container.removeFromSuperview()
        outer.removeFromSuperview()
        window.contentView?.addSubview(container)
        container.frame = NSRect(x: 0, y: 0, width: 600, height: 700)

        // The person's keys do all they did, with the page in the pane: Escape the page has no use for presses the card's No, and ⌘W is the menu's.
        window.makeFirstResponder(tab.webView)
        web.holdsBack = { _ in false }
        await focus("field")
        web.keyDown(with: key(.keyDown, "\u{1b}", 53))
        web.keyUp(with: key(.keyUp, "\u{1b}", 53))
        for _ in 0 ..< 200 where side.pressed.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        check(side.pressed == ["No"], "The person's Escape that the page has no use for goes on to the window, as before: \(side.pressed)")
        _ = side.take()
        _ = web.performKeyEquivalent(with: key(.keyDown, "w", 13, .command))
        check(side.pressed.count == 1 && side.pressed[0].hasSuffix(" w"), "The person's ⌘W in the page is the menu's, as before: \(side.pressed)")
        // An Escape without a window and a time, as an assistive program may send it, is the person's unless a key of the agent's is out.
        _ = side.take()
        web.holdsBack = { side.asked.append($0); return true }
        let bare = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: -1, context: nil,
                                    characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        _ = web.performKeyEquivalent(with: bare)
        check(side.take() == "asked 1", "An Escape without a window or a time counts as the person's when no key of the agent's is out")
    }
}
