import SwiftUI
import AppKit
import WebKit

extension Tests {
    static func browserPane(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("pane")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        // MARK: The width the terminal and the page share

        let standard = BrowserSplit.widths(1001, share: BrowserSplit.standard)
        check(standard == (550, 450), "The pane takes 45 % of the detail area at first, the divider aside")
        check(BrowserSplit.widths(1001, share: 0.95) == (360, 640) && BrowserSplit.widths(1001, share: 0.05) == (680, 320),
              "The divider stops where the terminal keeps 360 points and the pane 320")
        let narrow = BrowserSplit.widths(501, share: 0.45)
        check(narrow.terminal + narrow.pane == 500 && narrow.terminal > narrow.pane && narrow.pane > 200,
              "Too narrow for both, each gives up its part and neither vanishes")
        check(BrowserSplit.widths(1001, share: .nan) == standard && BrowserSplit.widths(0, share: 0.45) == (0, 0),
              "A share that is no number counts as the standard one, and no width gives no widths")
        let screen = CGRect(x: 0, y: 25, width: 1512, height: 919)
        check(LauncherLayout.widened(CGRect(x: 100, y: 200, width: 1000, height: 680), to: 1360, within: screen)
              == CGRect(x: 100, y: 200, width: 1360, height: 680)
              && LauncherLayout.widened(CGRect(x: 400, y: 200, width: 1000, height: 680), to: 1360, within: screen)
              == CGRect(x: 152, y: 200, width: 1360, height: 680),
              "The window grows to the right, and moves left only as far as it takes to stay on the screen")
        check(LauncherLayout.widened(CGRect(x: 0, y: 25, width: 1000, height: 680), to: 1700, within: screen).width == 1512
              && LauncherLayout.widened(CGRect(x: 0, y: 25, width: 1400, height: 680), to: 1360, within: screen).width == 1400,
              "It never grows wider than the screen, nor shrinks")

        // MARK: What the person types into the address field

        let addresses: [(String, String?)] = [
            ("localhost:5173", "http://localhost:5173"), ("localhost:5173/cart?id=3#top", "http://localhost:5173/cart?id=3#top"),
            ("localhost", "http://localhost"), ("LOCALHOST:3000", "http://LOCALHOST:3000"), ("127.0.0.1:8080/a", "http://127.0.0.1:8080/a"),
            ("[::1]:3000", "http://[::1]:3000"), ("shop.localhost", "http://shop.localhost"), ("app.test/login", "http://app.test/login"),
            ("192.168.1.20:4000", "http://192.168.1.20:4000"), ("example.com", "https://example.com"),
            ("example.com/docs/a b", nil), ("devbox:8080", "http://devbox:8080"), ("https://example.com/x", "https://example.com/x"),
            ("http://localhost:5173/", "http://localhost:5173/"), ("  example.org  ", "https://example.org"), ("about:blank", "about:blank"),
            ("file:///tmp/x.html", "file:///tmp/x.html"), ("/tmp/Črna mapa/index.html", URL(fileURLWithPath: "/tmp/Črna mapa/index.html").absoluteString),
            ("~/Sites/a.html", URL(fileURLWithPath: home + "/Sites/a.html").absoluteString),
            ("javascript:alert(1)", nil), ("data:text/html,hi", nil), ("ftp://example.com", nil), ("https://", nil),
            ("what is a cart", nil), ("cart", nil), ("", nil), ("localhost:99999", nil), ("localhost:port", nil), ("[::1", nil),
            (":3000", nil),
        ]
        for (typed, expected) in addresses {
            check(BrowserPane.address(typed)?.absoluteString == expected,
                  "Typed “\(typed)” opens \(expected ?? "nothing: it is no address")")
        }
        let shown: [(String, String)] = [
            ("http://localhost:5173/", "localhost:5173"), ("http://localhost:5173/cart/", "localhost:5173/cart/"),
            ("https://example.com/?q=1", "example.com/?q=1"), ("https://example.com/%C4%8Crna", "example.com/Črna"),
            ("about:blank", "about:blank"), ("file:///tmp/%C4%8Crna%20mapa/a.html", "/tmp/Črna mapa/a.html"),
        ]
        for (url, text) in shown {
            check(BrowserPane.display(URL(string: url)) == text, "The field shows \(url) as “\(text)” while it is not edited")
        }
        check(BrowserPane.display(nil) == "", "No page, no address")

        // MARK: Words

        check(BrowserPane.emptyLine(Harness.named("codex")) == "Codex opens pages here. You can also type an address above."
              && BrowserPane.emptyLine(Harness.named("hermes"), hermesSkill: true).contains("with the shellstar-browser command")
              && BrowserPane.emptyLine(Harness.named("hermes")).contains("Settings › Browser for Agents › Browser Skill for Hermes Agent")
              && BrowserPane.emptyLine(Harness.named("openclaw")).hasPrefix("OpenClaw cannot use the browser")
              && ["qwen", "omp", "goose", "pi", "vibe"].allSatisfy { BrowserPane.emptyLine(Harness.named($0)).hasPrefix(Harness.named($0).name + " opens pages here") }
              && BrowserPane.emptyLine(Harness.named("hermes"), chatView: true) == "Hermes Agent opens pages here. You can also type an address above.",
              "Before any page the pane says how pages are opened, in words for the harness at hand")
        check(BrowserHub.reason(BrowserError.navigation("Could not connect to the server.")) == "Could not connect to the server."
              && BrowserHub.reason(BrowserError.timeout("The page did not open within 5 minutes.")) == "The page did not open within 5 minutes.",
              "A failed navigation, and one that never answered, is said in the engine's words")
        let symbols = BrowserCommand.allCases.map(BrowserStepRow.symbol)
        check(Set(symbols).count == symbols.count && symbols.allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil },
              "Every command has a symbol of its own in the step list")

        // MARK: What the pane is made of

        let chat = OpenChat.still(folder: root.path, model: large, tool: "codex", phase: .running, title: "Check the cart")
        let hub = BrowserHub(persistent: false)
        let steps = (1 ... 8).map { BrowserStep(time: now, command: .click, summary: "Clicked \"Item \($0)\"", ok: $0 != 7) }
        let approval = BrowserApproval(url: URL(string: "https://example.com/")!, site: "example.com")
        let none = BrowserPane.parts(tab: nil, started: false, approval: nil, steps: [])
        check(none == BrowserPane.Parts(bar: false, page: false, approval: false, steps: []),
              "Before the chat has a tab: nobody has the browser yet, the line about how pages open, no question about a site and no steps")
        let tab = hub.tab(for: chat)
        check(BrowserPane.parts(tab: tab, started: false, approval: approval, steps: []) == BrowserPane.Parts(bar: true, page: false, approval: true, steps: [])
              && BrowserPane.parts(tab: tab, started: true, approval: nil, steps: steps) == BrowserPane.Parts(bar: true, page: true, approval: false, steps: Array(steps.suffix(5))),
              "With a tab: who has the browser; the page once it has one; the question over it while one waits; the latest five steps, the newest last")
        check(tab.webView.configuration.preferences.inactiveSchedulingPolicy == .throttle,
              "A page out of sight runs slower, but runs: a background tab's polling page stays current for the agent")

        // MARK: Show Browser and Hide Browser

        let state = PickerState(store: Store(root.appendingPathComponent("config")), handoff: { _ in fatalError("Unexpected launch") },
                                chats: { _ in [] }, fetch: { _, _ in fatalError("Unexpected request") }, services: inert)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        final class Target: NSObject { @objc func run(_ sender: NSMenuItem) {} }
        let target = Target()
        let menus = MainMenu.make(target: target, action: #selector(Target.run(_:)), browser: { state })
        let viewMenu = menus.bar.items.first { $0.title == "View" }?.submenu
        let item = viewMenu?.items.first { $0.action == #selector(BrowserMenu.toggle(_:)) }
        let titles = viewMenu?.items.map(\.title) ?? []
        check(item != nil && titles.firstIndex(of: "Show Browser") == titles.firstIndex(of: "Hide Status Bar").map { $0 + 1 }
              && item?.keyEquivalent == "b" && item?.keyEquivalentModifierMask == [.command, .option],
              "Show Browser is in the View menu after Hide Status Bar, with Option-Command-B")
        func leaves(_ menu: NSMenu) -> [NSMenuItem] { menu.items.flatMap { $0.submenu.map(leaves) ?? ($0.isSeparatorItem ? [] : [$0]) } }
        let keyed = leaves(menus.bar).filter { !$0.keyEquivalent.isEmpty }.map { "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }
        check(Set(keyed).count == keyed.count, "No other menu item has Option-Command-B")
        func offered() -> Bool { (item?.target as? NSMenuItemValidation)?.validateMenuItem(item!) == true }
        func choose() { (item?.target as? BrowserMenu)?.toggle(item!) }
        check(item?.target is BrowserMenu && !offered() && item?.title == "Show Browser" && !state.canToggleBrowser && !state.browserShown,
              "With no chat shown there is no browser to show")
        state.terminals.add(chat)
        state.show(chat)
        check(offered() && item?.title == "Show Browser" && state.canToggleBrowser && !state.browserShown,
              "With a chat shown, Show Browser is offered")
        choose()
        check(state.browsers.shown == [chat.id] && state.browserShown && offered() && item?.title == "Hide Browser",
              "Show Browser opens the pane of the chat shown, and the item becomes Hide Browser")
        let other = OpenChat.still(folder: root.path, model: large, phase: .running)
        state.terminals.add(other)
        state.show(other)
        check(!state.browserShown && offered() && item?.title == "Show Browser", "Each chat has a pane of its own: another chat's is not open")
        state.show(chat)
        // As a sheet would. `show(.models)` without a project would ask for a folder in a panel.
        state.screen = .models
        check(!offered() && item?.title == "Hide Browser", "A sheet leaves the item disabled, as it does the other commands")
        choose()
        check(state.browserShown, "And a disabled item does nothing")
        state.screen = .projects
        state.browsers.policy.enabled = false
        check(!offered() && !state.canToggleBrowser && !state.browserShown && item?.title == "Show Browser",
              "With the browser off in Settings there is nothing to show or hide")
        state.toggleBrowser()
        check(state.browsers.shown == [chat.id], "Nor does the toggle change anything then")
        state.browsers.policy.enabled = true
        choose()
        check(state.browsers.shown.isEmpty && !state.browserShown && item?.title == "Show Browser", "Hide Browser closes it again")
        do {
            // The window as the app makes it: with anything else in it the whole side pane would be grey in the View menu, and its keys dead.
            let own = LauncherWindow.make(root: PickerView(state: state))
            check(BrowserMenu.window() === state, "The menu finds the window's state through the window that shows it")
            own.contentViewController = nil
            own.close()
            check(BrowserMenu.window() !== state, "and none without one")
            let launcher = try String(contentsOfFile: "Sources/Launcher.swift", encoding: .utf8)
            check(launcher.contains("LauncherWindow.make(root: PickerView(state: state)"), "which is what the app puts into it")
        }

        // MARK: Expand Browser

        let expandItem = viewMenu?.items.first { $0.action == #selector(BrowserExpandMenu.expand(_:)) }
        func expandOffered() -> Bool { (expandItem?.target as? NSMenuItemValidation)?.validateMenuItem(expandItem!) == true }
        func expand() { (expandItem?.target as? BrowserExpandMenu)?.expand(expandItem!) }
        let titlesNow = viewMenu?.items.map(\.title) ?? []
        check(expandItem != nil && titlesNow.firstIndex(of: "Expand Browser") == titlesNow.firstIndex(of: "Show Browser").map { $0 + 1 },
              "Expand Browser follows Show Browser in the View menu: \(titlesNow)")
        check(expandItem?.keyEquivalent == "b" && expandItem?.keyEquivalentModifierMask == [.command, .option, .shift]
              && BrowserMenus.keys.contains { $0.key == "b" && $0.modifiers == [.command, .option, .shift] },
              "Its key is Shift-Option-Command-B, a key the page cannot keep: \(expandItem?.keyEquivalent ?? "-") \(expandItem?.keyEquivalentModifierMask.rawValue ?? 0)")
        check(!expandOffered() && !state.browserExpanded, "With the browser hidden there is nothing to expand")
        choose()
        check(expandOffered() && expandItem?.title == "Expand Browser", "With the browser shown, Expand Browser is offered")
        expand()
        check(state.browsers.expanded == [chat.id] && state.browserExpanded && expandOffered() && expandItem?.title == "Show Chat Beside Browser",
              "Expand Browser gives the shown chat's browser the whole area, and the item becomes Show Chat Beside Browser")
        state.show(other)
        check(!state.browserExpanded && !expandOffered() && expandItem?.title == "Expand Browser",
              "Each chat has its own: another chat, whose browser is hidden, is not expanded")
        state.show(chat)
        check(state.browserExpanded, "Back in the chat, its browser still has the whole area")
        expand()
        check(state.browsers.expanded.isEmpty && !state.browserExpanded && state.browserShown,
              "Show Chat Beside Browser puts the terminal back beside the browser, which stays shown")
        expand()
        choose()
        check(state.browsers.expanded.isEmpty && !state.browserShown && !expandOffered(),
              "Hide Browser hides it from the whole area too, and shown again it is beside the terminal")
        state.screen = .models
        choose()
        check(!state.browserShown, "And while a sheet is up, neither changes anything")
        state.screen = .projects
        let asked = state.browsers.addressFocus[chat.id] ?? 0
        state.browsers.expand(chat.id, true, keysInTerminal: true)
        check(state.browsers.addressFocus[chat.id] == asked + 1 && state.browsers.pageFocus[chat.id] == nil,
              "Expanded from the terminal, the keyboard goes to the address while the chat has no page")
        state.browsers.expand(chat.id, false, keysInTerminal: true)
        state.browsers.expand(chat.id, true, keysInTerminal: false)
        check(state.browsers.addressFocus[chat.id] == asked + 1, "From the page or the address, the keyboard stays where it is")
        state.browsers.expand(chat.id, false, keysInTerminal: true)
        state.browsers.expand(other.id, true, keysInTerminal: false)
        state.browsers.close(other.id)
        check(!state.browsers.expanded.contains(other.id), "A chat that closes takes its expanded browser with it")
        state.browsers.shown.insert(chat.id)
        state.browsers.expand(chat.id, true, keysInTerminal: false)
        state.browsers.shown.remove(chat.id)
        check(state.browsers.expanded.isEmpty,
              "A pane hidden by anything, such as a dev server's page that did not come, is beside the terminal when it shows again")
        check(!ChatDetail.asks(state, chat), "A running chat with nothing to say leaves the browser expanded")
        state.notice = "Something to read"
        check(ChatDetail.asks(state, chat), "A bar for the person under the terminal gives the terminal back")
        state.notice = ""

        // MARK: The pane beside the terminal

        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        func find<T: NSView>(_ type: T.Type, in view: NSView) -> [T] { all(view).compactMap { $0 as? T } }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1001, height: 640), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let detail = NSHostingView(rootView: ChatDetail(state: state, chat: chat)
            .environment(\.terminalStandIn, AnyView(Color.gray))
            .environment(\.browserHub, hub))
        window.contentView = detail
        detail.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        check(find(BrowserAddressField.self, in: detail).isEmpty && find(BrowserPageContainer.self, in: detail).isEmpty,
              "While the browser is hidden, the terminal side is all there is")
        hub.shown.insert(chat.id)
        check(await until { !find(BrowserAddressField.self, in: detail).isEmpty }, "Shown, the pane is beside the terminal")
        let field = find(BrowserAddressField.self, in: detail)[0]
        let place = field.convert(field.bounds, to: detail)
        // The field shares the toolbar with Back, Forward, the agent's mark, Website Data, Reload, Take Over, Point at
        // Element and Page Size (folded into one menu at this width), New Tab and Expand Browser.
        check(place.minX > 550 && place.maxX <= 1001 && place.width > 150, "The pane is on the right, at 45 % of the width: \(place)")
        hub.expanded.insert(chat.id)
        check(await until { field.convert(field.bounds, to: detail).minX < 200 }, "Expanded, the pane takes the whole width")
        check(find(BrowserAddressField.self, in: detail).count == 1 && find(BrowserAddressField.self, in: detail)[0] === field,
              "It is the same pane, not made again: its field, its page and the agent's pointer stay as they were")
        hub.expanded.remove(chat.id)
        check(await until { field.convert(field.bounds, to: detail).minX > 550 }, "And back, it is beside the terminal again, at its share")
        check(field.isBezeled == false && field.drawsBackground == false && field.alignment == .center,
              "The field has no bezel of its own: the toolbar's capsule is its frame, and it shows the address in the middle")
        check(find(BrowserPageContainer.self, in: detail).isEmpty && field.stringValue.isEmpty && field.placeholderString?.contains("localhost") == true,
              "Before any page: no page, an empty address field that says what to type")

        // A page, as the agent's first `open` would bring it. Nothing is asked of the network.
        tab.webView.loadHTMLString("<title>Cart</title><h1>Cart</h1><button>Pay</button>", baseURL: URL(string: "http://localhost:5173/cart")!)
        check(await until { !find(BrowserPageContainer.self, in: detail).isEmpty }, "Once the tab has a page, the pane shows it")
        let container = find(BrowserPageContainer.self, in: detail)[0]
        // Fitting the pane, the stage that holds the page fills it at its own scale.
        let stage = container.stage
        check(container.tab === tab && tab.webView.superview === stage && stage.frame == container.bounds && stage.bounds == container.bounds
              && tab.webView.frame == stage.bounds
              && stage.subviews.last.map { $0 === container.pickLayer && $0.frame == stage.bounds } == true
              && stage.subviews.dropLast().last === container.cursor && container.cursor?.frame == stage.bounds
              && tab.pointer === container.cursor && container.cursor?.label == "Codex",
              "The page takes the web view in, with the agent's pointer over it and the pick layer over that, all of its size, the pointer carrying the harness's name")
        check(await until { field.stringValue == "localhost:5173/cart" }, "The address field shows the page's address")
        func inPage() -> Bool { (window.firstResponder as? NSView).map { $0 === tab.webView || $0.isDescendant(of: tab.webView) } == true }
        check(window.makeFirstResponder(field) && !inPage(), "The keyboard is in another view: the address field")
        hub.pageFocus[chat.id, default: 0] += 1
        check(await until { inPage() }, "Asked from outside the pane, as when the terminal is set aside, the page takes the keyboard from it")
        check(await until { field.stringValue == "localhost:5173/cart" }, "And the field shows the page's address again")
        check(BrowserPane.keepsKeys(tab.webView) && !BrowserPane.keepsKeys(detail) && !BrowserPane.keepsKeys(nil) && !BrowserPane.keepsKeys(window),
              "The page's keys are its own, and only the page's and the field's are")
        check(window.makeFirstResponder(field), "The field takes the keyboard")
        let editor = window.firstResponder as? NSTextView
        check(editor?.string == "http://localhost:5173/cart" && editor?.selectedRange == NSRange(location: 0, length: 26) && BrowserPane.keepsKeys(editor),
              "Editing, the field has the whole address, chosen to be typed over, and keeps its keys")
        check(field.alignment == .left, "Edited, the address starts at the left, as Safari's does")
        // WebKit names a page's address before the page has come, and what the pane says goes as one comes.
        check(await until { tab.generation > 0 && !tab.loading }, "The page has come")
        editor?.string = "what is this"
        _ = (field.delegate as? BrowserAddress.Coordinator)?.control(field, textView: editor!, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        check(await until { window.firstResponder !== editor && field.stringValue == "what is this" } && tab.webView.url?.absoluteString == "http://localhost:5173/cart",
              "Return with words that are no address leaves the field, where they stay to be corrected, and opens nothing: \(field.stringValue), \(hub.tabProblems[chat.id] ?? "no line")")
        hub.tabProblems[chat.id] = nil
        check(await until { field.stringValue == "localhost:5173/cart" }, "Once the pane's line about them is closed, the field has the page's address again: \(field.stringValue)")
        let styled = field.attributedStringValue
        let hostColour = styled.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        let restColour = styled.attribute(.foregroundColor, at: styled.length - 1, effectiveRange: nil) as? NSColor
        check(field.alignment == .center && hostColour == .labelColor && restColour == .secondaryLabelColor,
              "Not edited, the field shows the host in the label's colour and the rest dimmer, in the middle")
        check(BrowserAddressField.parts("localhost:5173/cart?id=3") == ("localhost:5173", "/cart?id=3")
              && BrowserAddressField.parts("example.com") == ("example.com", "") && BrowserAddressField.parts("/tmp/a.html") == ("/tmp/a.html", "")
              && BrowserAddressField.parts("about:blank") == ("about:blank", "") && BrowserAddressField.parts("example.com#top") == ("example.com", "#top"),
              "The host is what comes before the path, and a file's path or about:blank is all host")
        check(window.makeFirstResponder(field), "The field takes the keyboard again")
        (window.firstResponder as? NSTextView)?.string = "example.com"
        _ = (field.delegate as? BrowserAddress.Coordinator)?.control(field, textView: window.firstResponder as! NSTextView,
                                                                    doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        check(window.firstResponder !== editor && field.stringValue == "localhost:5173/cart", "Escape gives up what was typed")
        // A click into the field, as AppKit hands it: the window makes the field the first responder, then gives it the
        // click, whose mouse-up waits in the queue. The first click takes the whole address; a second puts the caret.
        let spot = field.convert(NSPoint(x: 40, y: field.bounds.midY), to: nil)
        func mouse(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        NSApp.postEvent(mouse(.leftMouseUp), atStart: true)
        check(window.makeFirstResponder(field), "A click gives the field the keyboard first")
        field.mouseDown(with: mouse(.leftMouseDown))
        let clicked = window.firstResponder as? NSTextView
        check(clicked?.string == "http://localhost:5173/cart" && clicked?.selectedRange == NSRange(location: 0, length: 26),
              "The first click takes the whole address, ready to be typed over: \(String(describing: clicked?.selectedRange))")
        NSApp.postEvent(mouse(.leftMouseUp), atStart: true)
        field.mouseDown(with: mouse(.leftMouseDown))
        check((window.firstResponder as? NSTextView)?.selectedRange.length == 0, "A second click puts the caret where it is")
        window.makeFirstResponder(nil)

        // Back, Forward, Reload and a typed address are the person's: allowed whatever the policy says.
        hub.judge = { _, _ in .deny }
        let site = URL(string: "https://example.com/")!
        try await hub.steer(chat) { tab in
            check(await tab.admit?(site) == true, "While the person's own step runs, every page it leads to opens")
            try await hub.steer(chat) { tab in check(await tab.admit?(site) == true, "Also with two of them at once") }
            check(await tab.admit?(site) == true, "Until the last of them is done")
        }
        check(await tab.admit?(site) == false, "Then the hub's own rules are back")
        struct Refused: Error {}
        do {
            try await hub.steer(chat) { _ in throw Refused() }
            check(false, "A failed step says so")
        } catch {
            check(error is Refused && hub.tabs[chat.id] === tab, "A failed step says why, and the chat keeps its one tab")
        }
        check(await tab.admit?(site) == false, "And the hub's rules are back after a failure too")
        hub.judge = nil

        // The pane goes: the web view goes back to its tab.
        hub.shown.remove(chat.id)
        check(await until { find(BrowserPageContainer.self, in: detail).isEmpty }, "Hidden, the pane is gone")
        check(tab.webView.window !== window && tab.webView.superview !== container.stage && tab.pointer == nil && container.tab == nil,
              "Hidden, the pane lets the web view go, and the pointer with it")
        hub.shown.insert(chat.id)
        check(await until { find(BrowserPageContainer.self, in: detail).first?.tab === tab }, "Shown again, the page is back")
        check(tab.webView.window === window && tab.pointer != nil, "With its web view and a pointer")

        // A container on its own: taking a tab in, another, and letting go.
        let second = OpenChat.still(folder: root.path, model: large, phase: .running)
        let next = hub.tab(for: second)
        let alone = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        alone.isReleasedWhenClosed = false
        let box = BrowserPageContainer(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        alone.contentView = box
        box.show(next, label: "Claude Code")
        let first = box.cursor
        box.show(next, label: "Pi")
        check(next.webView.superview === box.stage && box.cursor === first && first?.label == "Pi" && next.pointer === first,
              "Shown again, the same tab keeps its pointer, which takes the new name")
        let masks = tab.webView.autoresizingMask
        box.show(tab, label: "Codex")
        check(tab.webView.superview === box.stage && next.webView.superview !== box.stage && next.pointer == nil && tab.pointer === box.cursor
              && box.cursor !== first && box.stage.subviews.count == 2,
              "Another tab takes the first one's place, and the first gets no pointer")
        check(find(BrowserPageContainer.self, in: detail).first.map { $0.tab == nil || tab.webView.superview !== $0.stage } == true,
              "The pane that showed it before has it no longer")
        // ⌘W in the page closes the front tab: the page that takes its place gets the keyboard, so that a second ⌘W
        // closes that tab too instead of asking to end the chat.
        let closingChat = OpenChat.still(folder: root.path, model: large, phase: .running)
        let closing = hub.tab(for: closingChat)
        box.show(closing, label: "Codex")
        check(alone.makeFirstResponder(closing.webView) && alone.firstResponder === closing.webView, "The page takes the keyboard")
        closing.close()
        box.show(tab, label: "Codex")
        check(alone.firstResponder === tab.webView, "Its page closed with the keyboard in it, the page that comes next gets the keyboard")
        let quietChat = OpenChat.still(folder: root.path, model: large, phase: .running)
        let quiet = hub.tab(for: quietChat)
        box.show(quiet, label: "Codex")
        alone.makeFirstResponder(nil)
        quiet.close()
        box.show(tab, label: "Codex")
        check(alone.firstResponder !== tab.webView, "Closed while the keyboard was elsewhere, the page that comes does not take it")
        hub.close(closingChat.id)
        hub.close(quietChat.id)
        box.release()
        check(tab.webView.superview !== box.stage && tab.pointer == nil && box.stage.subviews.isEmpty && box.tab == nil && tab.webView.autoresizingMask == masks,
              "Let go, the container keeps nothing, and the web view resizes as it did")
        box.release()
        check(box.stage.subviews.isEmpty, "Letting go twice is harmless")
        alone.close()

        // The step list: folded it says the newest, open it lists them.
        var open = false
        let list = NSHostingView(rootView: BrowserSteps(steps: Array(steps.suffix(5)), expanded: Binding(get: { open }, set: { open = $0 })))
        let folded = list.fittingSize
        open = true
        list.rootView = BrowserSteps(steps: Array(steps.suffix(5)), expanded: Binding(get: { open }, set: { open = $0 }))
        let unfolded = list.fittingSize
        check(folded.height > 20 && folded.height < 40 && unfolded.height > folded.height + 5 * 14,
              "The step list is one line folded, and a line for each step open")

        hub.shown.removeAll()
        window.contentView = nil
        window.close()
        hub.close(chat.id)
        hub.close(second.id)
        for each in state.terminals.chats { state.terminals.close(each) }
        check(hub.tabs.isEmpty && state.terminals.chats.isEmpty, "The checks leave no tab or chat behind")

        try await browserPaneToolbar(root, state: state)

        if ProcessInfo.processInfo.environment["SHELLSTAR_BROWSER_PICTURES"] == "1" {
            // The pictures turn the run loop themselves. Inside this task, or any block of the main queue, the
            // main queue would wait for them, and WebKit's answers come that way.
            let store = Store(root.appendingPathComponent("pictures"))
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                RunLoop.main.perform {
                    MainActor.assumeIsolated { do { try renderBrowser(store) } catch { fatalError("FAILED: \(error)") } }
                    done.resume()
                }
            }
        }
    }

    // MARK: The toolbar

    /// The toolbar at the pane's widths: who has the browser in the address, Expand Browser beside New Tab and no longer
    /// in the window's toolbar, and Point at Element with the sizes folded into ⋯ where the address needs the room.
    static func browserPaneToolbar(_ root: URL, state: PickerState) async throws {
        check(BrowserToolbar.fit(1000) == BrowserToolbar.Fit() && BrowserToolbar.fit(580) == BrowserToolbar.Fit()
              && BrowserToolbar.fit(579) == BrowserToolbar.Fit(compact: true) && BrowserToolbar.fit(480) == BrowserToolbar.Fit(compact: true)
              && BrowserToolbar.fit(479) == BrowserToolbar.Fit(compact: true, folded: true) && BrowserToolbar.fit(380) == BrowserToolbar.Fit(compact: true, folded: true)
              && BrowserToolbar.fit(379) == BrowserToolbar.Fit(compact: true, folded: true, least: true)
              && BrowserToolbar.fit(300) == BrowserToolbar.Fit(compact: true, folded: true, least: true),
              "Take Over says its words from a pane of 600 points on, Point at Element, the sizes and Open in Default Browser fold into ⋯ under 500, and New Tab and Expand Browser join them under 400")
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let chat = OpenChat.still(folder: root.path, model: large, tool: "codex", phase: .running, title: "Check the cart")
        let hub = BrowserHub(persistent: false)
        _ = hub.tab(for: chat)
        hub.shown.insert(chat.id)
        defer { hub.close(chat.id) }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        /// The toolbar in the pane's margins, in a window as wide as the pane.
        func toolbar(_ pane: CGFloat) async throws -> (window: NSWindow, field: CGFloat, found: [Element]) {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: pane, height: 46), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: BrowserToolbar(state: state, chat: chat, page: BrowserPageWatch(),
                                                                        site: AnyView(BrowserSiteButton(hub: hub, chat: chat, page: nil) { _ in }),
                                                                        go: { _ in }, submit: { _ in })
                .padding(.horizontal, BrowserTabStrip.inset).padding(.vertical, 8)
                .environment(\.browserHub, hub))
            try await settle(window)
            let field = all(window.contentView!).compactMap { $0 as? BrowserAddressField }.first
            return (window, field?.bounds.width ?? 0, elements(window))
        }
        var widths: [CGFloat: CGFloat] = [:]
        for pane in [BrowserSplit.pane, 380, 399, 400, 450, 499, 500, 503, 599, 600, 640, 1000] as [CGFloat] {
            let (window, field, found) = try await toolbar(pane)
            defer { window.contentView = nil; window.close() }
            widths[pane] = field
            let fit = BrowserToolbar.fit(pane - BrowserTabStrip.inset * 2)
            // A menu's help says what it holds.
            let more = found.contains { $0.role == "AXMenuButton" && $0.help.hasPrefix(fit.least ? BrowserMoreMenu.everything : BrowserMoreMenu.title) }
            let point = found.contains { $0.role == "AXButton" && $0.text == BrowserPickMenu.title }
            let size = found.contains { $0.role == "AXMenuButton" && ($0.help.hasPrefix("Lay the page out") || $0.help.hasPrefix("The page is laid out")) }
            check(more == fit.folded && point != fit.folded && size != fit.folded,
                  "At a pane of \(Int(pane)) points, Point at Element and Page Size are " + (fit.folded ? "folded into ⋯" : "buttons of their own")
                  + ": \(found.map { $0.text.isEmpty ? $0.help : $0.text }.filter { !$0.isEmpty })")
            check(found.contains { $0.role == "AXButton" && $0.text == BrowserOutside.title } != fit.folded,
                  "At a pane of \(Int(pane)) points, Open in Default Browser is " + (fit.folded ? "in ⋯" : "a button of its own"))
            let plus = found.first { $0.role == "AXButton" && $0.text == "New Tab" }, expand = found.first { $0.role == "AXButton" && $0.text == "Expand Browser" }
            if fit.least {
                check(plus == nil && expand == nil, "At a pane of \(Int(pane)) points, New Tab and Expand Browser are in ⋯ as well")
            } else {
                check(plus != nil && expand != nil && abs((expand?.frame.minX ?? 0) - (plus?.frame.maxX ?? -9)) < 1
                      && abs((expand?.frame.midY ?? 0) - (plus?.frame.midY ?? -9)) < 1 && (expand?.frame.maxX ?? .infinity) <= window.frame.maxX - BrowserTabStrip.inset + 1,
                      "At a pane of \(Int(pane)) points, Expand Browser is right after New Tab, in its capsule, and within the pane: \(String(describing: plus?.frame)) \(String(describing: expand?.frame))")
            }
            check(found.contains { $0.role == "AXButton" && $0.text == "Codex has the browser, waiting for its next step" }
                  && found.contains { $0.role == "AXButton" && $0.text == "Take Over" },
                  "At a pane of \(Int(pane)) points, the address starts with the agent's mark and ends with Take Over")
            if pane >= 450 {
                check(field > 150, "From a pane of 450 points up, the address field is wider than 150 points: \(Int(field)) at \(Int(pane))")
            }
        }
        check(widths[BrowserSplit.pane, default: 0] > 80 && widths[380, default: 0] > 120 && widths[400, default: 0] > 100,
              "At the narrowest the divider leaves the pane, \(Int(BrowserSplit.pane)) points, the address still shows: \(widths.sorted { $0.key < $1.key }.map { "\(Int($0.key)): \(Int($0.value))" })")
        print("Address field by pane width: \(widths.sorted { $0.key < $1.key }.map { "\(Int($0.key)) → \(Int($0.value))" }.joined(separator: ", "))")

        // Expand Browser in the pane does what View › Expand Browser does.
        let (window, _, found) = try await toolbar(503)
        defer { window.contentView = nil; window.close() }
        check(found.first { $0.role == "AXButton" && $0.text == "Expand Browser" }?.help == "Give the browser the chat's whole area (⇧⌥⌘B)",
              "Its help names the menu's key")
        check(found.first { $0.role == "AXButton" && $0.text == "Expand Browser" }?.press() == true && hub.expanded == [chat.id],
              "Expand Browser beside New Tab gives the browser the chat's whole area")
        try await settle(window)
        let back = elements(window).first { $0.role == "AXButton" && $0.text == "Show Chat Beside Browser" }
        check(back?.help == "Show the chat beside the browser (⇧⌥⌘B)" && back?.press() == true && hub.expanded.isEmpty,
              "Then it is Show Chat Beside Browser, which gives the terminal its share back")

        // While the agent works in a browser that nobody sees, the button in the bar, or the browser's name in the capsule, has a
        // dot in the agent's colour.
        func dotted(_ page: SidePane.Page?) async throws -> Int {
            let connections = NetworkHub()
            NetworkTab.show(chat.id, false, network: connections, browsers: hub)
            if let page { SidePane(chat: chat.id, network: connections, browsers: hub).show(page) }
            let bar = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
            bar.isReleasedWhenClosed = false
            bar.appearance = NSAppearance(named: .aqua)
            let bars = HStack { if page == nil { SidePaneButton(state: state, chat: chat) } else { SidePanePicker(state: state, chat: chat) } }
            let view = NSHostingView(rootView: bars.frame(width: 260, height: 40).environment(\.browserHub, hub).environment(\.networkHub, connections))
            bar.contentView = view
            defer { bar.contentView = nil; bar.close() }
            try await settle(bar)
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return -1 }
            view.cacheDisplay(in: view.bounds, to: rep)
            var count = 0
            for y in 0 ..< rep.pixelsHigh {
                for x in 0 ..< rep.pixelsWide {
                    guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), colour.alphaComponent > 0.9 else { continue }
                    if colour.saturationComponent > 0.3 { count += 1 }
                }
            }
            return count
        }
        check(try await dotted(nil) == 0, "Before the agent does anything the button has no dot")
        hub.step(chat.id, .click, "Clicked Pay", ok: true)
        check(BrowserBusyDot.latest(hub, chat.id) != nil, "A step of the agent's counts")
        let unseen = try await dotted(nil), behind = try await dotted(.network), seen = try await dotted(.browser)
        check(unseen > 20 && behind > 20 && seen == 0, "The dot is there with the pane closed, \(unseen) pixels, and with the network in view, \(behind), and not while the browser is: \(seen)")
        hub.shown.insert(chat.id)

        // Over the pane the bar has its two pages, and the browser's says that it is in view. Expand Browser is over the page.
        state.terminals.add(chat)
        state.show(chat)
        state.browsers.shown.insert(chat.id)
        defer {
            state.browsers.shown.remove(chat.id)
            state.terminals.close(chat)
        }
        let launcher = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(Color.gray)),
                                           size: LauncherLayout.browsing, appearance: nil)
        defer { launcher.contentViewController = nil; launcher.close() }
        launcher.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        let bar = elements(launcher), items = (launcher.toolbar?.items ?? []).map { [$0.label, $0.paletteLabel, $0.itemIdentifier.rawValue].joined(separator: " ") }
        let signs = SidePane.always.map { paneSign(bar, $0)?.value ?? "none" }
        check(state.browserShown && signs[0].hasPrefix("In view") && signs[1].hasPrefix("Behind") && launcher.toolbar?.items.last == ToolbarMarker.item(launcher, .tools)
              && bar.filter { $0.text == "Browser" && ["AXButton", "AXCheckBox"].contains($0.role) }.count == 1 && !items.contains { $0.contains("Expand") || $0.contains("Beside") },
              "With the browser shown, the bar has the side pane's two pages, of which the browser is in view, and its button last, and Expand Browser is not among them: \(signs), \(items)")
    }

    // MARK: Pictures

    /// The browser beside a chat, light and dark, with a page and the agent's pointer; the pane before any page;
    /// the step list, open and folded; the tabs in each of their states; the banners; the question over the page
    /// after the person's click; the question about a site over the page, as wide as in the window and narrow; and the top
    /// of the pane in each turn of who has the browser, with the mark's popover.
    static func renderBrowser(_ store: Store) throws {
        _ = NSApplication.shared
        @MainActor final class Shot { var image: NSImage?; var done = false }
        func turn(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
        func wait(_ limit: Double = 5, _ done: () -> Bool) {
            let end = Date(timeIntervalSinceNow: limit)
            while !done() && Date() < end { turn(0.02) }
        }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        /// WebKit's own picture of a page. Now and then it gives none, and does the next time.
        func picture(_ webView: WKWebView) -> NSImage? {
            for _ in 0 ..< 3 {
                let box = Shot()
                webView.takeSnapshot(with: nil) { image, _ in box.image = image; box.done = true }
                wait(10) { box.done }
                if let image = box.image { return image }
                turn(0.3)
            }
            return nil
        }

        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected launch during render") },
                                chats: { _ in sample }, fetch: { _, _ in fatalError("Unexpected request during render") }, services: inert)
        state.catalog = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let stamp = Int(Date().timeIntervalSince1970)
        state.projects = ["shellstar", "design-system", "coffee-store", "studio-site"].enumerated().map {
            Project(path: home + "/Sites/" + $0.element, time: stamp - [120, 2040, 7200, 172800][$0.offset], pinned: $0.offset < 1)
        }
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: state.projects[2].path, model: large, phase: .running, title: "Check the cart page")
        let fresh = OpenChat.still(folder: state.projects[0].path, model: medium, tool: "codex", phase: .running, title: "Add a login form")
        for each in [chat, fresh] { state.terminals.add(each) }
        state.chatFacts[chat.id] = ChatFacts(model: large, effort: "high", tokens: 38 * 1024)
        let hub = BrowserHub(persistent: false)
        hub.shown = [chat.id, fresh.id]
        let tab = hub.tab(for: chat)
        // The page is a string: the pictures ask nothing of the network.
        tab.webView.loadHTMLString(BrowserFixture.shop, baseURL: URL(string: "http://localhost:5173/cart")!)
        wait { tab.webView.url != nil && !tab.webView.isLoading }
        // The agent's reading commands leave steps in the list and the control strip awake. They change nothing
        // and ask nothing of the network. The hub's stand-in leaves no steps: the list is also drawn by itself below.
        @MainActor final class Count { var done = 0 }
        let count = Count()
        for (id, command) in [(1, BrowserCommand.status), (2, .snapshot)] {
            Task {
                _ = await hub.perform(BrowserRequest(id: id, command: command, client: chat.harness.name), for: chat)
                count.done += 1
            }
        }
        wait { count.done == 2 }
        // Two tabs of the person's beside the agent's: one with its page's icon, one with its site's tile.
        for (path, title, icon) in [("http://localhost:5173/stats", "Stats", false), ("https://docs.coffee.test/brewing", "Brewing Guide", true)] {
            guard let record = hub.newTab(chat) else { continue }
            let url = URL(string: path)!
            record.tab.webView.loadHTMLString("<title>\(title)</title>", baseURL: url)
            wait { record.tab.webView.url == url && !record.tab.webView.isLoading }
            if icon { record.tab.keepIcon(Self.pictureIcon(), of: url) }
        }
        hub.select(chat.id, "t1")
        // A new tab of the person's asks for the keyboard in its address field: the pictures show the field at rest.
        BrowserAddress.handled[chat.id] = hub.addressFocus[chat.id] ?? 0

        func picture(_ name: String, _ size: CGSize, _ appearance: NSAppearance?, chat shown: OpenChat) throws {
            state.show(shown)
            let root = PickerView(state: state)
                .environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))
                .environment(\.browserHub, hub)
                .environment(\.browserPaintsGlass, true)
            let window = LauncherWindow.make(root: root, size: size, appearance: appearance)
            defer { window.contentViewController = nil; window.close() }
            let view = window.contentView!
            view.layoutSubtreeIfNeeded()
            turn(0.25)
            window.displayIfNeeded()
            view.layoutSubtreeIfNeeded()
            let output = view.superview ?? view, bounds = output.bounds
            let page = all(output).compactMap { $0 as? BrowserPageContainer }.first
            if let pointer = page?.cursor {
                // Where the agent would click next: the button that pays.
                Task { await pointer.glide(to: CGPoint(x: 100, y: 375)) }
                turn(0.7)
            }
            var shot: NSImage?
            if let webView = page?.tab?.webView {
                // A page that was just laid out narrower is blank for a moment.
                turn(0.5)
                shot = picture(webView)
            }
            guard let rep = output.bitmapImageRepForCachingDisplay(in: bounds) else { fatalError("FAILED: No picture of the window") }
            appearance?.performAsCurrentDrawingAppearance { output.cacheDisplay(in: bounds, to: rep) }
            guard let graphics = NSGraphicsContext(bitmapImageRep: rep) else { fatalError("FAILED: No picture of the window") }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            func place(_ part: NSView) -> NSRect {
                var rect = part.convert(part.bounds, to: output)
                if output.isFlipped { rect.origin.y = bounds.height - rect.maxY }
                return rect
            }
            appearance?.performAsCurrentDrawingAppearance {
                // Off screen the sidebar's glass leaves its rows out. They are drawn by themselves, as the other pictures do. A
                // sidebar that gave way keeps its list, hidden: not drawn.
                if state.columns != .detailOnly, let list = all(output).compactMap({ $0 as? NSOutlineView }).first,
                   let rows = list.bitmapImageRepForCachingDisplay(in: list.bounds) {
                    let selected = list.selectedRow >= 0 ? list.rowView(atRow: list.selectedRow, makeIfNecessary: false) : nil
                    selected?.isSelected = false
                    list.cacheDisplay(in: list.bounds, to: rows)
                    if let selected, let under = NSGraphicsContext(bitmapImageRep: rows) {
                        if appearance?.name == .darkAqua { relighted(rows) }
                        var row = selected.convert(selected.bounds, to: list).insetBy(dx: 10, dy: 0)
                        if list.isFlipped { row.origin.y = list.bounds.height - row.maxY }
                        NSGraphicsContext.current = under
                        under.compositingOperation = .destinationOver
                        NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
                        NSBezierPath(roundedRect: row, xRadius: 8, yRadius: 8).fill()
                        NSGraphicsContext.current = graphics
                    }
                    rows.draw(in: place(list))
                    selected?.isSelected = true
                }
                // The page is drawn by WebKit's own process, which a picture of the window does not reach. Its
                // card's corners and edge are its layer's, which a picture of the window does not draw either.
                if let page, let shot, let webView = page.tab?.webView {
                    let card = NSBezierPath(roundedRect: place(page), xRadius: BrowserPageContainer.corner, yRadius: BrowserPageContainer.corner)
                    NSGraphicsContext.saveGraphicsState()
                    defer {
                        NSGraphicsContext.restoreGraphicsState()
                        NSColor.separatorColor.setStroke()
                        card.lineWidth = 0.5
                        card.stroke()
                    }
                    card.addClip()
                    shot.draw(in: place(webView))
                    if let cursor = page.cursor, let layer = cursor.layer {
                        cursor.displayIfNeeded()
                        let rect = place(cursor), context = graphics.cgContext
                        context.saveGState()
                        context.translateBy(x: rect.minX, y: rect.minY)
                        if cursor.isFlipped != layer.isGeometryFlipped {
                            context.translateBy(x: 0, y: rect.height)
                            context.scaleBy(x: 1, y: -1)
                        }
                        layer.render(in: context)
                        context.restoreGState()
                    }
                }
                NSColor.windowBackgroundColor.setFill()
                bounds.fill(using: .destinationOver)
            }
            NSGraphicsContext.restoreGraphicsState()
            let data = rep.representation(using: .png, properties: [:])!
            if data.count <= 9000 { check(false, "The picture " + name + " is not blank: \(data.count) bytes") }
            try data.write(to: URL(fileURLWithPath: "build/Preview-" + name + ".png"))
        }

        /// A part of the pane by itself, as wide as the pane in the window's picture.
        func part<Content: View>(_ root: Content, _ name: String, _ appearance: NSAppearance?, width: CGFloat = 503,
                                 then: ((NSView) -> Void)? = nil) throws {
            let view = NSHostingView(rootView: root.frame(width: width).environment(\.browserPaintsGlass, true))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = appearance
            window.contentView = view
            defer { window.contentView = nil; window.close() }
            view.layoutSubtreeIfNeeded()
            if let then {
                turn(0.1)
                then(view)
            }
            turn(0.1)
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds), let graphics = NSGraphicsContext(bitmapImageRep: rep)
            else { fatalError("FAILED: No picture of " + name) }
            appearance?.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            appearance?.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                view.bounds.fill(using: .destinationOver)
            }
            NSGraphicsContext.restoreGraphicsState()
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/Preview-" + name + ".png"))
        }
        /// The question over the page, as the person's click leaves it: the page from WebKit's own picture of it, since
        /// a picture of the window does not reach the page, with the question drawn over it.
        func asked(_ name: String, _ appearance: NSAppearance?) throws {
            guard let page = picture(tab.webView) else { fatalError("FAILED: No picture of the page") }
            hub.paused = [chat.id]
            defer { hub.paused = [] }
            let question = ZStack {
                Image(nsImage: page).resizable().aspectRatio(contentMode: .fill).frame(width: 503, height: 520, alignment: .top).clipped()
                BrowserTakeOverQuestion(hub: hub, chat: chat)
            }
            .frame(height: 520)
            try part(question, name, appearance)
        }
        /// The word at the page's foot after the person's scroll was kept from it, over the top of the page.
        func scrollHinted(_ name: String, _ appearance: NSAppearance?) throws {
            guard let page = picture(tab.webView) else { fatalError("FAILED: No picture of the page") }
            hub.scrollHeld = [chat.id]
            defer { hub.scrollHeld = [] }
            let hint = ZStack {
                Image(nsImage: page).resizable().aspectRatio(contentMode: .fill).frame(width: 503, height: 300, alignment: .topLeading).clipped()
                BrowserScrollHint(hub: hub, chat: chat)
            }
            .frame(height: 300)
            try part(hint, name, appearance)
        }
        /// The question about a site over the page, from the hub, as the agent's step leaves it: the page from WebKit's own
        /// picture, as `asked` has it, in its card on the pane's surface, with the time left at 1:52. `width`: the pane's.
        func siteAsked(_ name: String, _ appearance: NSAppearance?, address: String, width: CGFloat) throws {
            guard let page = picture(tab.webView) else { fatalError("FAILED: No picture of the page") }
            let asking = Task { _ = await tab.admit?(URL(string: address)!) }
            wait { hub.approvals[chat.id] != nil }
            defer {
                hub.decide(chat.id, .deny)
                wait { asking.isCancelled || hub.approvals[chat.id] == nil }
            }
            guard let deadline = hub.approvals[chat.id]?.deadline else { fatalError("FAILED: No question about " + address) }
            let card = width - 2 * BrowserPane.cardMargin
            let question = ZStack {
                Image(nsImage: page).resizable().aspectRatio(contentMode: .fill).frame(width: card, height: 600, alignment: .top).clipped()
                BrowserSiteQuestion(hub: hub, chat: chat, now: deadline.addingTimeInterval(-112))
            }
            .frame(width: card, height: 600)
            .clipShape(RoundedRectangle(cornerRadius: BrowserPageContainer.corner, style: .continuous))
            .padding(BrowserPane.cardMargin)
            .background(BrowserSurface.colour)
            try part(question, name, appearance, width: width)
        }
        // The site the dialog asks about first has its icon kept by a tab, as one the chat has shown; the second has none.
        hub.records(chat.id).last?.tab.keepIcon(Self.pictureIcon(), of: URL(string: "https://beans.example/")!)
        /// The top of the pane in one of whoever-has-the-browser's turns: the toolbar with the mark in the address, the
        /// tabs, and the top of the page from WebKit's own picture of it, at a pane's width.
        let pageShot: NSImage = {
            guard let image = picture(tab.webView) else { fatalError("FAILED: No picture of the page") }
            return image
        }()
        /// What the page itself asks the person, and the find bar, over the page in its card, at a pane's width.
        func over(_ name: String, _ appearance: NSAppearance?, width: CGFloat = 503, height: CGFloat = 420, _ shown: BrowserDialog? = nil) throws {
            hub.dialogs[chat.id] = shown.map { dialog in
                var dialog = dialog
                dialog.tab = "t1"
                return [dialog]
            }
            defer { hub.dialogs[chat.id] = nil }
            let card = width - 2 * BrowserPane.cardMargin
            let page = ZStack {
                Image(nsImage: pageShot).resizable().aspectRatio(contentMode: .fill).frame(width: card, height: height, alignment: .top).clipped()
                BrowserFindBar(hub: hub, chat: chat.id)
                BrowserDialogOverlay(hub: hub, chat: chat)
            }
            .frame(width: card, height: height)
            .clipShape(RoundedRectangle(cornerRadius: BrowserPageContainer.corner, style: .continuous))
            .padding(BrowserPane.cardMargin)
            .background(BrowserSurface.colour)
            try part(page, name, appearance, width: width)
        }
        func asks(_ suffix: String, _ appearance: NSAppearance?) throws {
            let place = "localhost:5173"
            try over("Browser-Dialog-Alert-" + suffix, appearance, BrowserDialog(kind: .alert, site: place, message: "Your cart was saved."))
            try over("Browser-Dialog-Confirm-" + suffix, appearance, width: BrowserSplit.pane,
                     BrowserDialog(kind: .confirm, site: place, message: "Remove Guji Natural from your cart?\nThis can’t be undone.", again: true))
            try over("Browser-Dialog-Prompt-" + suffix, appearance, BrowserDialog(kind: .prompt, site: place, message: "Name this order:", standard: "Office coffee"))
            try over("Browser-Dialog-Long-" + suffix, appearance, width: BrowserSplit.pane, height: 260,
                     BrowserDialog(kind: .confirm, site: "orders.a-shop-with-a-long-name.example", message: Array(repeating: "Every order placed today ships on Monday.", count: 14).joined(separator: " ")))
            try over("Browser-SignIn-" + suffix, appearance, BrowserDialog(kind: .signIn, site: "staging.beans.example", message: BrowserDialog.signInWords(plain: true, again: true)))
            hub.finds[chat.id] = BrowserFind(query: "Guji")
            try over("Browser-Find-" + suffix, appearance, height: 200)
            hub.finds[chat.id] = BrowserFind(query: "decaf", missing: true)
            try over("Browser-Find-Narrow-" + suffix, appearance, width: BrowserSplit.pane, height: 200)
            hub.finds[chat.id] = nil
            let lines = VStack(spacing: 0) {
                BrowserProblem(text: BrowserWall.refused(URL(string: "https://beans.example/")!)) {}.modifier(BrowserBannerPlace())
                BrowserMissingLine(sites: [.init(host: "fonts.googleapis.com")], asks: [["fonts.googleapis.com", "fonts.gstatic.com"]]).modifier(BrowserBannerPlace())
                BrowserMissingLine(sites: ["fonts.googleapis.com", "cdn.jsdelivr.net", "unpkg.com"].map { .init(host: $0) }, asks: [["fonts.googleapis.com"], ["cdn.jsdelivr.net"], ["unpkg.com"]]).modifier(BrowserBannerPlace())
                BrowserMissingLine(sites: [.init(host: "beans.example", secure: false)], why: NetworkWords.onlySecure).modifier(BrowserBannerPlace())
                BrowserMissingLine(sites: [.init(host: "fonts.googleapis.com")], open: true).modifier(BrowserBannerPlace())
                BrowserProblem(text: "localhost:5173 did not open. Could not connect to the server.") {}.modifier(BrowserBannerPlace())
                BrowserNotice(text: "Saved report.zip in Downloads.") {}.modifier(BrowserBannerPlace())
            }
            .padding(.top, 8).background(BrowserSurface.colour)
            try part(lines, "Browser-Lines-" + suffix, appearance)
            try part(lines, "Browser-Lines-Narrow-" + suffix, appearance, width: BrowserSplit.pane)
        }
        func top(_ name: String, _ appearance: NSAppearance?, width: CGFloat = 503, stepped: Date? = nil) throws {
            let watch = BrowserPageWatch()
            watch.follow(tab.webView)
            let pane = VStack(spacing: 0) {
                BrowserToolbar(state: state, chat: chat, page: watch,
                               site: AnyView(BrowserSiteButton(hub: hub, chat: chat, page: watch.url) { _ in }), stepped: stepped,
                               go: { _ in }, submit: { _ in })
                    .padding(.horizontal, BrowserTabStrip.inset).padding(.vertical, 8)
                    .zIndex(1)
                BrowserTabStrip(hub: hub, chat: chat)
                    .padding(.top, -BrowserTabStrip.bleed).padding(.bottom, 8 - BrowserTabStrip.bleed)
                Image(nsImage: pageShot).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: width - BrowserPane.cardMargin * 2, height: 170, alignment: .top).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: BrowserPageContainer.corner, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: BrowserPageContainer.corner, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
                    .padding(.horizontal, BrowserPane.cardMargin).padding(.bottom, BrowserPane.cardMargin)
            }
            .background(BrowserSurface.colour)
            .environment(\.browserHub, hub)
            try part(pane, name, appearance, width: width)
        }
        /// Each turn, light and dark: the agent working and waiting, the person with the browser, the person's words in the
        /// chat having handed it back, and the narrowest pane while the agent works.
        func turns(_ suffix: String, _ appearance: NSAppearance?) throws {
            hub.handBack(chat.id)
            try top("Browser-Top-Working-" + suffix, appearance, stepped: Date())
            try top("Browser-Top-Waiting-" + suffix, appearance, stepped: Date(timeIntervalSinceNow: -30))
            try top("Browser-Top-Narrowest-" + suffix, appearance, width: BrowserSplit.pane, stepped: Date())
            try top("Browser-Top-Wide-" + suffix, appearance, width: 680, stepped: Date())
            hub.takeOver(chat.id)
            try top("Browser-Top-Person-" + suffix, appearance)
            try top("Browser-Top-Person-Narrowest-" + suffix, appearance, width: BrowserSplit.pane)
            hub.notice = .seconds(120)
            hub.wrote(in: chat.id)
            try top("Browser-Top-WroteBack-" + suffix, appearance, stepped: Date(timeIntervalSinceNow: -30))
            try top("Browser-Top-WroteBack-Narrowest-" + suffix, appearance, width: BrowserSplit.pane, stepped: Date(timeIntervalSinceNow: -30))
            hub.handBack(chat.id)
            let last = BrowserStep(time: Date(timeIntervalSinceNow: -4), command: .click, summary: "Clicked \"Pay €46.50\"", ok: true)
            for (mode, name) in [(BrowserTurn.Mode.waiting, "Waiting"), (.person, "Person"),
                                 (.away(verb: "typing", title: "Brewing Guide", tab: "t3"), "Away")] {
                let popover = BrowserTurnPopover(turn: BrowserTurnShown(mode: mode, harness: chat.harness.name, step: last), hub: hub, chat: chat.id) {}
                    .background(Color(nsColor: .windowBackgroundColor))
                try part(popover, "Browser-Turn-Popover-\(name)-" + suffix, appearance, width: BrowserTurnPopover.width)
            }
        }
        // Every way a tab shows, a row for each moment: the agent at work in front; behind the person's tab; done
        // a while ago; and waiting while the person has the browser.
        let icon: NSImage? = Self.pictureIcon()
        func item(_ name: String, _ title: String, site: String, front: Bool = false, agents: Bool = false, asking: Bool = false,
                 live: Bool = false, paused: Bool = false, icon: NSImage? = nil) -> BrowserTabStrip.Item {
            BrowserTabStrip.Item(name: name, title: title, address: site, site: site, front: front, agents: agents, asking: asking,
                                 live: live, paused: paused, loading: false, icon: icon)
        }
        let rows: [[BrowserTabStrip.Item]] = [
            [item("t1", "Cart · Coffee Store", site: "localhost:5173", front: true, agents: true, live: true),
             item("t2", "Brewing Guide", site: "docs.coffee.test", icon: icon), item("t3", "Sign In", site: "accounts.example.com", asking: true)],
            [item("t1", "Brewing Guide", site: "docs.coffee.test", front: true, icon: icon),
             item("t2", "Cart · Coffee Store", site: "localhost:5173", agents: true, live: true), item("t3", "New Tab", site: "")],
            [item("t1", "Cart · Coffee Store", site: "localhost:5173", front: true, agents: true),
             item("t2", "Stats", site: "localhost:5173"), item("t3", "Brewing Guide", site: "docs.coffee.test", icon: icon)],
            [item("t1", "Cart · Coffee Store", site: "localhost:5173", front: true, agents: true, paused: true),
             item("t2", "Stats", site: "localhost:5173")],
        ]
        let tabStates = VStack(spacing: 12) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(spacing: BrowserTabStrip.spacing) {
                    ForEach(Array(rows[row].enumerated()), id: \.offset) { index, item in
                        BrowserTabButton(item: item, place: index + 1, count: rows[row].count, select: {}, close: {}, closeOthers: {}, reload: {})
                    }
                }
            }
        }
        .padding(.horizontal, BrowserTabStrip.inset).padding(.vertical, 12)
        .background(BrowserSurface.colour)
        // The toolbar by itself, at rest and while its address is edited.
        let watch = BrowserPageWatch()
        watch.follow(tab.webView)
        let toolbar = BrowserToolbar(state: state, chat: chat, page: watch,
                                     site: AnyView(BrowserSiteButton(hub: hub, chat: chat, page: watch.url) { _ in }), go: { _ in }, submit: { _ in })
            .padding(.horizontal, BrowserTabStrip.inset).padding(.vertical, 8)
            .background(BrowserSurface.colour)
            .environment(\.browserHub, hub)
        let banners = VStack(spacing: 0) {
            BrowserDevServerOffer(url: URL(string: "http://localhost:5173/")!, open: {}, dismiss: {}).modifier(BrowserBannerPlace())
            BrowserProblem(text: "Could not connect to the server.") {}.modifier(BrowserBannerPlace())
            BrowserNotice(text: "Cleared cookies and storage of localhost:5173.") {}.modifier(BrowserBannerPlace())
        }
        .padding(.top, 8)
        .background(BrowserSurface.colour)
        let start = Date(timeIntervalSinceNow: -40)
        let steps = [
            BrowserStep(time: start, command: .open, summary: "Opened localhost:5173/cart", ok: true),
            BrowserStep(time: start.addingTimeInterval(4), command: .snapshot, summary: "Read the page: 9 elements", ok: true),
            BrowserStep(time: start.addingTimeInterval(11), command: .fill, summary: "Filled \"Email for the receipt\"", ok: true),
            BrowserStep(time: start.addingTimeInterval(13), command: .click, summary: "Clicked \"Pay €46.50\"", ok: true),
            BrowserStep(time: start.addingTimeInterval(24), command: .wait, summary: "Waited 10 s for \"Thank you\": it did not show", ok: false),
        ]

        for dark in [false, true] {
            let suffix = dark ? "Dark" : "Light", appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            NSApp.appearance = appearance
            try picture("Browser-" + suffix, LauncherLayout.browsing, appearance, chat: chat)
            try picture("Browser-Empty-" + suffix, LauncherLayout.chat, appearance, chat: fresh)
            try picture("Browser-Narrowest-" + suffix, LauncherLayout.minimum, appearance, chat: chat)
            state.columns = .all
            hub.expanded.insert(chat.id)
            try picture("Browser-Expanded-" + suffix, LauncherLayout.browsing, appearance, chat: chat)
            hub.expanded.remove(chat.id)
            try part(BrowserSteps(steps: steps, expanded: .constant(true)), "Browser-Steps-" + suffix, appearance)
            try part(BrowserSteps(steps: steps, expanded: .constant(false)), "Browser-Steps-Folded-" + suffix, appearance)
            try asked("Browser-Ask-" + suffix, appearance)
            try scrollHinted("Browser-Scroll-" + suffix, appearance)
            try siteAsked("Browser-Site-" + suffix, appearance, address: "https://beans.example/checkout?cart=2", width: 503)
            try siteAsked("Browser-Site-Narrow-" + suffix, appearance, address: "https://www.24ur.com/novice/slovenija", width: BrowserSplit.pane)
            try part(toolbar, "Browser-Toolbar-" + suffix, appearance)
            try part(toolbar, "Browser-Toolbar-Editing-" + suffix, appearance) { view in
                if let field = all(view).compactMap({ $0 as? BrowserAddressField }).first { view.window?.makeFirstResponder(field) }
            }
            try part(tabStates, "Browser-Tabs-" + suffix, appearance)
            try turns(suffix, appearance)
            try asks(suffix, appearance)
            try part(banners, "Browser-Banners-" + suffix, appearance)
        }
        hub.close(chat.id)
        hub.close(fresh.id)
        for each in state.terminals.chats { state.terminals.close(each) }
    }

    /// A page's icon for the pictures, as the tab shows it: a coffee bean on a round square.
    static func pictureIcon() -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(red: 0.23, green: 0.16, blue: 0.13, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 32, height: 32), xRadius: 8, yRadius: 8).fill()
        NSColor(red: 0.85, green: 0.55, blue: 0.3, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 9, y: 6, width: 14, height: 20)).fill()
        NSColor(red: 0.23, green: 0.16, blue: 0.13, alpha: 1).setStroke()
        let crease = NSBezierPath()
        crease.move(to: NSPoint(x: 16, y: 7))
        crease.curve(to: NSPoint(x: 16, y: 25), controlPoint1: NSPoint(x: 12, y: 13), controlPoint2: NSPoint(x: 20, y: 19))
        crease.lineWidth = 2
        crease.stroke()
        NSGraphicsContext.restoreGraphicsState()
        rep.size = NSSize(width: 16, height: 16)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    /// Turns black into white and grey into its opposite, and leaves coloured pixels alone, as `render(_:)` does
    /// for the sidebar of a dark window, whose text is lit by a material that is not there off screen.
    static func relighted(_ rep: NSBitmapImageRep) {
        guard rep.bitsPerSample == 8, rep.samplesPerPixel == 4, !rep.isPlanar, let data = rep.bitmapData else { return }
        let alpha = rep.bitmapFormat.contains(.alphaFirst) ? 0 : 3, first = alpha == 0 ? 1 : 0
        for y in 0 ..< rep.pixelsHigh {
            for x in 0 ..< rep.pixelsWide {
                let pixel = data + y * rep.bytesPerRow + x * 4
                let colour = [pixel[first], pixel[first + 1], pixel[first + 2]]
                guard colour.max()! - colour.min()! < 24 else { continue }
                for i in 0 ..< 3 { pixel[first + i] = pixel[alpha] - min(pixel[alpha], colour[i]) }
            }
        }
    }
}

/// The page in the pictures: a small shop's cart, as a project's dev server would serve it.
enum BrowserFixture {
    static let shop = """
    <!doctype html><html><head><meta charset="utf-8"><title>Cart · Coffee Store</title>
    <style>
    body { font: 15px -apple-system, sans-serif; margin: 0; color: #1d1d1f; background: #fbfaf8; }
    header { display: flex; align-items: center; justify-content: space-between; padding: 14px 24px; background: #3b2a20; color: #fff; }
    header b { font-size: 17px; } header span { opacity: .8; font-size: 13px; }
    main { padding: 20px 24px; } h1 { font-size: 22px; margin: 0 0 14px; }
    .item { display: flex; justify-content: space-between; padding: 12px 0; border-bottom: 1px solid #e6e1da; }
    .item small { color: #6e6e73; display: block; margin-top: 2px; }
    .total { display: flex; justify-content: space-between; font-weight: 600; margin: 16px 0 18px; }
    button { font: inherit; font-weight: 600; color: #fff; background: #b4532a; border: 0; border-radius: 8px; padding: 10px 18px; }
    label { display: block; font-size: 13px; color: #6e6e73; margin: 0 0 6px; }
    input { font: inherit; width: 100%; box-sizing: border-box; padding: 8px 10px; border: 1px solid #d2ccc4; border-radius: 6px; margin-bottom: 16px; }
    </style></head><body>
    <header><b>Coffee Store</b><span>Cart (2)</span></header>
    <main><h1>Your cart</h1>
    <div class="item"><div>Ethiopia Yirgacheffe<small>250 g · whole beans</small></div><div>€14.50</div></div>
    <div class="item"><div>House Espresso<small>1 kg · ground</small></div><div>€32.00</div></div>
    <div class="total"><span>Total</span><span>€46.50</span></div>
    <label for="email">Email for the receipt</label><input id="email" type="email" value="ana@example.com">
    <button>Pay €46.50</button></main></body></html>
    """
}
