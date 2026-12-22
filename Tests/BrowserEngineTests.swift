import AppKit
import WebKit
import Network
import Synchronization

/// A web server on a loopback port of its own, for the engine's checks: pages by path, some answers held back.
final class EngineServer: Sendable {
    struct Page: Sendable {
        var status = 200
        var type = "text/html; charset=utf-8"
        var body = ""
        var headers: [String: String] = [:]
        /// Seconds the answer is held back.
        var delay = 0.0
    }
    let pages = Mutex<[String: Page]>([:])
    /// The paths asked for, in order.
    let asked = Mutex<[String]>([])
    private let listener: NWListener
    var port: Int { Int(listener.port?.rawValue ?? 0) }

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        // WebKit opens spare connections and closes them later, maybe after the check let this server go.
        listener.newConnectionHandler = { [weak self] connection in
            guard self != nil else { connection.cancel(); return }
            connection.start(queue: .global())
            Self.read(connection, Data()) { [weak self] request in
                // A connection closed without asking for anything gets no answer.
                guard let self, request.range(of: Data("\r\n\r\n".utf8)) != nil else { connection.cancel(); return }
                self.answer(request, on: connection)
            }
        }
        listener.start(queue: .global())
        ready.wait()
    }
    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)" + path)! }
    func put(_ path: String, _ page: Page) { pages.withLock { $0[path] = page } }
    func put(_ path: String, title: String, _ body: String) {
        put(path, Page(body: "<!doctype html><html><head><meta charset=\"utf-8\"><title>\(title)</title>"
                       + "<style>body{margin:0;font:16px -apple-system}</style></head><body>\(body)</body></html>"))
    }
    func stop() { listener.cancel() }
    func asked(_ path: String) -> Bool { asked.withLock { $0.contains(path) } }

    private static func read(_ connection: NWConnection, _ buffer: Data, then: @escaping @Sendable (Data) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            if buffer.range(of: Data("\r\n\r\n".utf8)) != nil || done || error != nil { then(buffer) } else { read(connection, buffer, then: then) }
        }
    }
    private func answer(_ request: Data, on connection: NWConnection) {
        let line = String(decoding: request, as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
        let target = line.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        let path = target.components(separatedBy: "?").first ?? target
        asked.withLock { $0.append(path) }
        let page = pages.withLock { $0[path] } ?? Page(status: 404, body: "<!doctype html><title>Not Found</title>Not found")
        let body = Data(page.body.utf8)
        var head = "HTTP/1.1 \(page.status) Engine\r\nContent-Type: \(page.type)\r\nContent-Length: \(body.count)\r\n"
            + "Cache-Control: no-store\r\nConnection: close\r\n"
        for (name, value) in page.headers { head += "\(name): \(value)\r\n" }
        let reply = Data((head + "\r\n").utf8) + body
        DispatchQueue.global().asyncAfter(deadline: .now() + page.delay) {
            connection.send(content: reply, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

/// Stands in for the agent's pointer, and writes down what the engine asked of it.
@MainActor final class EnginePointer: BrowserPointer {
    var events: [String] = []
    func glide(to point: CGPoint) async { events.append("glide \(Int(point.x.rounded())),\(Int(point.y.rounded()))") }
    func press() async { events.append("press") }
    func typing() { events.append("typing") }
    func rest() { events.append("rest") }
    func say(_ words: String?) { events.append("say " + (words ?? "nothing")) }
    func mark(_ box: CGRect?, corner: CGFloat?) {
        marked = box
        events.append(box.map { "mark \(Int($0.width))x\(Int($0.height))" } ?? "mark nothing")
    }
    var marked: CGRect?
    func follow(_ box: CGRect?) {
        if marked != nil { marked = box }
        events.append(box.map { "follow \(Int($0.minX)),\(Int($0.minY))" } ?? "follow nothing")
    }
    func hide() { events.append("hide") }
}

/// What the tab told the hub, in place of a hub.
@MainActor final class EngineRecord {
    var changes = 0
    var sawLoading = false
    var acted = 0
    /// The person's presses the tab asked about, and whether it keeps them from the page.
    var pressed: [BrowserPress] = []
    var holds = false
    var admitted: [URL] = []
    /// How long the person takes to answer.
    var hold = Duration.zero
    func decide(_ url: URL) async -> Bool {
        admitted.append(url)
        if hold > .zero { try? await Task.sleep(for: hold) }
        return !url.path.hasPrefix("/blocked")
    }
}

extension Tests {
    static func browserEngine(_ temp: URL) async throws {
        let server = try EngineServer()
        defer { server.stop() }
        enginePages(server)
        let project = temp.appendingPathComponent("engine project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let tab = BrowserTab(chat: UUID(), project: project.path, store: .nonPersistent())
        let pointer = EnginePointer(), record = EngineRecord()
        tab.pointer = pointer
        tab.changed = { [weak tab] in
            record.changes += 1
            if tab?.loading == true { record.sawLoading = true }
        }
        tab.userActed = { record.acted += 1 }
        tab.userPressed = { press in
            record.pressed.append(press)
            return record.holds
        }
        tab.admit = { url in await record.decide(url) }

        // The web view and where it lives.
        let scripts = tab.webView.configuration.userContentController.userScripts
        check(tab.webView is BrowserWebView && tab.webView.isInspectable
              && tab.webView.configuration.applicationNameForUserAgent == "Version/\(BrowserTab.safariVersion) Safari/605.1.15 Shellstar",
              "The tab's web view tells the person's events from the engine's, can be inspected, and names Safari's version and Shellstar in its user agent")
        check(BrowserTab.version("27.3.1") == "27.3" && BrowserTab.version("26") == "26.0" && BrowserTab.version("27.3") == "27.3"
              && BrowserTab.version(nil) == nil && BrowserTab.version("") == nil && BrowserTab.version("27.x") == nil && BrowserTab.version("２７.3") == nil
              && BrowserTab.safariVersion.split(separator: ".").count == 2,
              "Safari's version is its first two numbers, and nothing that is not a version is taken for one")
        check(scripts.count == (PageScripts.library.isEmpty ? 2 : 3) && scripts.allSatisfy { $0.injectionTime == .atDocumentStart && !$0.isForMainFrameOnly }
              && scripts.contains { $0.source == PageScripts.library } == !PageScripts.library.isEmpty,
              "The page library, when there is one, and the engine's hooks go into every frame at document start")
        check(tab.webView.window != nil && tab.webView.window?.isVisible == false, "A new tab's web view waits in a window of its own that is never shown")

        // Opening, going back and forth.
        try await tab.open(server.url("/one"))
        check(tab.url == server.url("/one") && tab.title == "One" && !tab.loading && tab.generation == 1,
              "open loads a page and keeps the URL, title and loading state current, and a commit raises the generation")
        check(record.changes > 0 && record.sawLoading && record.admitted == [server.url("/one")],
              "Changes are announced, loading shows while it lasts, and the page was put to admit first")
        try await tab.open(server.url("/two"))
        check(tab.title == "Two" && tab.generation == 2, "A second page is a second commit")
        try await tab.back()
        check(tab.url == server.url("/one") && tab.title == "One" && tab.generation == 3, "back goes to the earlier page")
        try await tab.forward()
        check(tab.url == server.url("/two") && tab.generation == 4, "forward goes to the later page")
        try await tab.reload()
        check(tab.url == server.url("/two") && tab.title == "Two" && tab.generation == 5, "reload loads the page again as a new document")
        do {
            try await tab.forward()
            check(false, "forward without a later page fails")
        } catch BrowserError.navigation(let words) {
            check(words.contains("no later page"), "forward without a later page says there is none")
        }

        // Moves inside one document keep its refs.
        try await tab.open(server.url("/one"))
        let firstOne = tab.generation
        await tab.click(at: try await enginePoint(tab, "#jump"))
        check(await until(.seconds(3)) { tab.url?.fragment == "below" } && tab.generation == firstOne,
              "A link to an anchor changes the URL but not the document")
        _ = try await tab.evaluate("history.pushState({}, '', '/one/pushed')", in: .page)
        check(await until(.seconds(3)) { tab.url == server.url("/one/pushed") } && tab.generation == firstOne,
              "A route the page pushes is the same document too")
        let sameStart = ContinuousClock.now
        try await tab.back()
        check(tab.url?.fragment == "below" && tab.generation == firstOne && ContinuousClock.now - sameStart < .seconds(2),
              "back within a document comes back at once, without a commit")

        // What admit refuses, and schemes that are not pages.
        try await tab.open(server.url("/one"))
        let before = (tab.url, tab.generation)
        let refusedAt = ContinuousClock.now
        do {
            try await tab.open(server.url("/blocked/page"), timeout: .seconds(20))
            check(false, "A page admit refuses does not open")
        } catch BrowserError.navigation(let words) {
            check(words.hasPrefix("Not allowed") && tab.url == before.0 && tab.generation == before.1 && record.admitted.last == server.url("/blocked/page")
                  && ContinuousClock.now - refusedAt < .seconds(2) && !server.asked("/blocked/page"),
                  "A page admit refuses fails at once, is never asked of the server, and the tab stays where it was")
        }
        await tab.click(at: try await enginePoint(tab, "#blocked"))
        await tab.settle()
        check(record.admitted.last == server.url("/blocked/link") && tab.url == before.0 && tab.generation == before.1,
              "A link of the page's own is put to admit too, and refused it goes nowhere")
        do {
            try await tab.open(server.url("/redirect"))
            check(false, "A redirect to a refused page does not open")
        } catch BrowserError.navigation(let words) {
            check(words.hasPrefix("Not allowed") && Array(record.admitted.suffix(2)) == [server.url("/redirect"), server.url("/blocked/target")]
                  && !server.asked("/blocked/target"),
                  "A server's redirect is put to admit as well, and a refused target stops the page")
        }
        try await tab.open(server.url("/moved"))
        check(Array(record.admitted.suffix(2)) == [server.url("/moved"), server.url("/two")] && tab.url == server.url("/two") && tab.title == "Two",
              "An admitted redirect is put to admit at each step and ends on its target")
        record.hold = .milliseconds(1200)
        let held = ContinuousClock.now
        try await tab.open(server.url("/two"), timeout: .milliseconds(800))
        record.hold = .zero
        check(tab.title == "Two" && ContinuousClock.now - held >= .milliseconds(1200),
              "Time spent waiting for the person's answer does not count against the timeout")
        do {
            try await tab.open(URL(string: "mailto:someone@example.com")!)
            check(false, "A mailto: address does not open")
        } catch BrowserError.navigation(let words) {
            check(words.contains("http, https and file") && tab.title == "Two", "Only http, https and file pages open, and the words say so")
        }
        _ = tab.takeConsole()
        try await tab.open(server.url("/one"))
        await tab.click(at: try await enginePoint(tab, "#mail"))
        await tab.settle()
        check(tab.url == server.url("/one") && tab.takeConsole().contains { $0.level == "warn" && $0.text.hasPrefix("Refused to open mailto:") },
              "A page's own mailto: link is refused and the console says so")

        // Failures to load.
        let gone = try EngineServer()
        let nowhere = gone.url("/")
        gone.stop()
        try? await Task.sleep(for: .milliseconds(100))
        do {
            try await tab.open(nowhere, timeout: .seconds(10))
            check(false, "A server that is not there fails")
        } catch BrowserError.navigation(let words) {
            check(!words.isEmpty && !words.lowercased().contains("cancel"), "A server that is not there fails with the system's words: \(words)")
        }
        let hanging = ContinuousClock.now
        do {
            try await tab.open(server.url("/hang"), timeout: .seconds(1))
            check(false, "A page that never answers times out")
        } catch BrowserError.timeout(let words) {
            check(words.contains("1 second") && ContinuousClock.now - hanging < .seconds(3), "A page that never answers times out when it should")
        }
        check(await until(.seconds(3)) { !tab.loading }, "A page that timed out stops loading")

        // A trusted click, with the pointer first.
        try await tab.open(server.url("/click"))
        let button = try await enginePoint(tab, "#buy")
        pointer.events = []
        await tab.click(at: button)
        let clicked = await engineValue(tab, "window.clicked && [window.clicked.trusted, Math.round(window.clicked.x), Math.round(window.clicked.y)].join(' ')")
        check(clicked == "true \(Int(button.x.rounded())) \(Int(button.y.rounded()))",
              "A click reaches the page as a trusted event where it was aimed, and is seen before click returns: \(clicked)")
        check(pointer.events == ["glide \(Int(button.x.rounded())),\(Int(button.y.rounded()))", "press", "rest"],
              "The pointer glides to the point and shows the press before the click, then rests: \(pointer.events)")

        // Typing and keys.
        try await tab.open(server.url("/form"))
        await tab.click(at: try await enginePoint(tab, "#name"))
        pointer.events = []
        await tab.type("Črna mapa 👍 ok")
        check(await engineValue(tab, "document.querySelector('#name').value") == "Črna mapa 👍 ok",
              "Typing carries accents and emoji, and the field has them all when type returns")
        check(await engineValue(tab, "window.keys.length > 10 && window.keys.every(Boolean)") == "true" && pointer.events == ["typing", "rest"],
              "Every key the page saw was trusted, and the pointer showed the typing")
        try await tab.press("Enter")
        check(await engineValue(tab, "window.submitted") == "1", "Enter in a field submits its form")
        await tab.click(at: try await enginePoint(tab, "#email"))
        let stopped = SyntheticInput.stopped
        try await tab.press("Meta+a")
        await tab.type("new@example.com")
        check(await engineValue(tab, "document.querySelector('#email').value") == "new@example.com" && SyntheticInput.stopped > stopped,
              "Meta+a the page leaves alone selects the field's text, typing replaces it, and the unhandled key went no further")
        try await tab.press("Shift+Tab")
        check(await engineValue(tab, "document.activeElement.id") == "name", "Shift+Tab moves the focus back")
        try await tab.press("Tab")
        check(await engineValue(tab, "document.activeElement.id") == "email", "Tab moves it forward")
        // Tabbing into a field selects its text, as in Safari. The arrow ends the selection.
        try await tab.press("ArrowRight")
        try await tab.press("Backspace")
        try await tab.press("ArrowLeft")
        try await tab.press("Shift+x")
        check(await engineValue(tab, "document.querySelector('#email').value") == "new@example.cXo",
              "Backspace deletes, ArrowLeft moves the caret, and Shift gives a capital")
        try await tab.press("Meta+Shift+ArrowLeft")
        let selected = await engineValue(tab, "(() => { const e = document.querySelector('#email'); return e.selectionStart + '-' + e.selectionEnd })()")
        try await tab.press("Delete")
        let left = await engineValue(tab, "document.querySelector('#email').value")
        try await tab.press("Delete")
        let emptied = await engineValue(tab, "document.querySelector('#email').value")
        check(selected == "0-14" && left == "o" && emptied == "",
              "Meta+Shift+ArrowLeft selects to the start of the line and Delete deletes forward, as on a Mac: \(selected) \(left) \(emptied)")
        await tab.click(at: try await enginePoint(tab, "#notes"))
        await tab.type("line one\nline two\t!")
        let focusedAfterNotes = await engineValue(tab, "document.activeElement.id")
        let notes = await engineValue(tab, "document.querySelector('#notes').value")
        check(notes == "line one\nline two" && focusedAfterNotes == "after",
              "A line break in typed text is Enter, which a text area keeps, and a tab moves on: \(notes.debugDescription) \(focusedAfterNotes)")
        check(await engineValue(tab, "window.modifiers.join(' ')") == "Meta Shift", "Modifier keys reach the page as keys of their own")
        for bad in ["Hyper+a", "Wobble", ""] {
            do {
                try await tab.press(bad)
                check(false, "\(bad) is not a key")
            } catch BrowserError.unsupported(let words) {
                check(words.contains("Enter, Tab"), "A key that does not exist is refused with names that do: \"\(bad)\"")
            }
        }

        // The person's own events, and the agent's.
        check(record.acted == 0, "Nothing the agent did counted as the person's doing")
        try await tab.open(server.url("/form"))
        let field = try await enginePoint(tab, "#name"), window = tab.webView.window!
        let inWindow = tab.webView.convert(NSPoint(x: field.x, y: field.y), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            if type == .leftMouseDown { tab.webView.mouseDown(with: event) } else { tab.webView.mouseUp(with: event) }
        }
        check(record.acted == 1, "The person's click in the page hands the browser to them")
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: "q", charactersIgnoringModifiers: "q",
                                         isARepeat: false, keyCode: 12)!
            if type == .keyDown { tab.webView.keyDown(with: event) } else { tab.webView.keyUp(with: event) }
        }
        check(record.acted == 2, "So does a key the person types")
        // A shortcut of the app's, typed while the page has the keyboard, is the menu's: Settings opens and the agent
        // keeps the browser. Paste changes the page: the person's doing.
        let menuBefore = NSApp.mainMenu, menuTarget = EngineMenuTarget(), bar = NSMenu(), appMenu = NSMenu()
        let settings = NSMenuItem(title: "Settings…", action: #selector(EngineMenuTarget.hit(_:)), keyEquivalent: ",")
        settings.target = menuTarget
        appMenu.addItem(settings)
        bar.addItem(withTitle: "App", action: nil, keyEquivalent: "").submenu = appMenu
        NSApp.mainMenu = bar
        window.makeFirstResponder(tab.webView)
        func shortcut(_ key: String, _ code: UInt16) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                             windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                             isARepeat: false, keyCode: code)!
        }
        check(BrowserWebView.inMenu(shortcut(",", 43), bar) && !BrowserWebView.inMenu(shortcut("k", 40), bar),
              "⌘, is a shortcut of the app's menu, ⌘K is not")
        _ = tab.webView.performKeyEquivalent(with: shortcut(",", 43))
        check(record.acted == 2, "⌘, in the page is the app's: the agent keeps the browser")
        _ = tab.webView.performKeyEquivalent(with: shortcut("k", 40))
        check(record.acted == 3, "⌘K no menu has is the page's own shortcut: the person's doing")
        _ = tab.webView.performKeyEquivalent(with: shortcut("v", 9))
        check(record.acted == 4, "⌘V in the page pastes into it: the person's doing")
        withExtendedLifetime(menuTarget) {}
        NSApp.mainMenu = menuBefore
        try await Task.sleep(for: .milliseconds(50))
        record.acted = 2
        check(record.pressed == [.button, .key(12, repeated: false)], "Each was asked about first, and went on to the page")
        let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -10, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:))!
        tab.webView.scrollWheel(with: wheel)
        check(record.acted == 2 && record.pressed.count == 2, "A scroll of the person's is no step in the page: it neither takes over nor asks")
        await tab.click(at: field)
        await tab.type("x")
        try await tab.press("Escape")
        await tab.scroll(by: CGVector(dx: 0, dy: 50))
        check(record.acted == 2 && record.pressed.count == 2, "The agent's clicks, keys and scrolls never count as the person's")

        // A press the hub keeps from the page: it never gets there, nor its release, and nothing counts as taking over.
        record.holds = true
        let email = try await enginePoint(tab, "#email"), atEmail = tab.webView.convert(NSPoint(x: email.x, y: email.y), to: nil)
        let keysBefore = await engineValue(tab, "keys.length"), nameBefore = await engineValue(tab, "document.querySelector('#name').value")
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: atEmail, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: tab.webView.mouseDown(with: event)
            case .leftMouseDragged: tab.webView.mouseDragged(with: event)
            default: tab.webView.mouseUp(with: event)
            }
        }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: "w", charactersIgnoringModifiers: "w",
                                         isARepeat: false, keyCode: 13)!
            if type == .keyDown { tab.webView.keyDown(with: event) } else { tab.webView.keyUp(with: event) }
        }
        try await Task.sleep(for: .milliseconds(150))
        check(record.pressed == [.button, .key(12, repeated: false), .button, .key(13, repeated: false)] && record.acted == 2,
              "A click and a key the hub holds back are asked about once each, and do not take the browser over")
        let focusHeld = await engineValue(tab, "document.activeElement.id"), keysHeld = await engineValue(tab, "keys.length")
        let nameHeld = await engineValue(tab, "document.querySelector('#name').value")
        check(focusHeld == "name" && keysHeld == keysBefore && nameHeld == nameBefore,
              "Neither reaches the page: the focus stays in the field it was in, and the page hears no key: \(focusHeld), \(keysHeld) keys")
        record.holds = false

        // The hub can hold the engine's own steps back: a click that does not go on is not made, and typing stops.
        tab.proceeds = { false }
        await tab.click(at: email)
        await tab.type("yz")
        let focusStill = await engineValue(tab, "document.activeElement.id"), nameStill = await engineValue(tab, "document.querySelector('#name').value")
        check(focusStill == "name" && nameStill == nameBefore, "While the engine may not go on, its click and its keys stay out of the page")
        tab.proceeds = { true }

        // A ⌘-click may open a tab: it goes to the page, and is asked about only once no tab came of it. While the hub
        // asks, it then pauses the agent instead of taking the browser over unasked; otherwise it takes it over, as before.
        func commandClick() {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: atEmail, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 1)!
                if type == .leftMouseDown { tab.webView.mouseDown(with: event) } else { tab.webView.mouseUp(with: event) }
            }
        }
        record.holds = true
        commandClick()
        check(record.pressed.count == 4 && record.acted == 2, "A ⌘-click is not asked about at first, and waits for the tab it may open")
        check(await until(.seconds(3)) { record.pressed.count == 5 } && record.pressed.last == .button && record.acted == 2,
              "No tab came of it: it is asked about as a click, and while the hub asks it does not take the browser over")
        record.holds = false
        commandClick()
        check(await until(.seconds(3)) { record.acted == 3 } && record.pressed.count == 6, "When nothing asks, it takes the browser over, as before")

        // In a window of the person's: the focus stays where it was, and the web view comes back when let go.
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560), styleMask: [.titled], backing: .buffered, defer: true)
        host.isReleasedWhenClosed = false
        host.autorecalculatesKeyViewLoop = false
        let terminal = NSTextView(frame: NSRect(x: 0, y: 520, width: 200, height: 20))
        let address = NSTextField(frame: NSRect(x: 300, y: 520, width: 200, height: 20))
        host.contentView?.addSubview(terminal)
        host.contentView?.addSubview(address)
        host.contentView?.addSubview(tab.webView)
        tab.webView.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        terminal.nextKeyView = tab.webView
        tab.webView.nextKeyView = address
        address.nextKeyView = terminal
        let made = host.makeFirstResponder(terminal)
        check(made && (tab.webView as? BrowserWebView)?.keepsFocusAway == true && tab.webView.acceptsFirstResponder,
              "In the person's window WebKit cannot take the focus, and the person's own click still can")
        await tab.click(at: try await enginePoint(tab, "#email"))
        try await tab.press("Meta+a")
        await tab.type("in the pane")
        let paneValue = await engineValue(tab, "document.querySelector('#email').value")
        check(paneValue == "in the pane" && host.firstResponder === terminal && !host.isVisible,
              "In the person's window the agent clicks and types into the page without taking the focus from the person's terminal")
        await tab.click(at: try await enginePoint(tab, "#after"))
        try await tab.press("Tab")
        try? await Task.sleep(for: .milliseconds(200))
        let outside = await engineValue(tab, "document.activeElement.tagName")
        check(outside == "BODY" && host.firstResponder === terminal && tab.webView.nextValidKeyView == nil,
              "A Tab past the page's last field leaves the page without moving the focus of the person's window")
        host.makeFirstResponder(tab.webView)
        check(tab.webView.nextValidKeyView === address, "When the person has the page, Tab leads on to the window's next view as usual")
        host.makeFirstResponder(terminal)
        tab.park()
        check(tab.webView.window !== host && tab.webView.window?.isVisible == false && tab.webView.bounds.size == NSSize(width: 700, height: 500)
              && (tab.webView as? BrowserWebView)?.keepsFocusAway == false,
              "park takes the web view back into the tab's own hidden window at the size the person last saw")
        host.close()
        tab.webView.removeFromSuperview()
        await tab.click(at: try await enginePoint(tab, "#name"))
        let focusedAfterPark = await engineValue(tab, "document.activeElement.id")
        check(tab.webView.window != nil && focusedAfterPark == "name",
              "A web view no pane holds goes back to the tab's window before the agent's next click")

        // Scrolling.
        try await tab.open(server.url("/tall"))
        await tab.scroll(by: CGVector(dx: 0, dy: 150), at: try await enginePoint(tab, "#box"))
        check(await engineValue(tab, "Math.round(document.querySelector('#box').scrollTop) + ' ' + Math.round(scrollY)") == "150 0",
              "A scroll at a point moves the box under it, not the page")
        await tab.scroll(by: CGVector(dx: 0, dy: 400))
        check(await engineValue(tab, "Math.round(scrollY)") == "400", "A positive dy scrolls further down the page, by the points asked for")
        await tab.scroll(by: CGVector(dx: 0, dy: -100))
        check(await engineValue(tab, "Math.round(scrollY)") == "300", "A negative dy scrolls back up")
        await tab.scroll(by: CGVector(dx: 250, dy: 0))
        check(await engineValue(tab, "Math.round(scrollX) + ' ' + Math.round(scrollY)") == "250 300", "A positive dx scrolls further right")
        try await tab.open(server.url("/wheel"))
        await tab.scroll(by: CGVector(dx: 0, dy: 300))
        check(await engineValue(tab, "Math.round(scrollY)") == "300", "A page that keeps the wheel to itself is scrolled by script")

        // Pictures.
        try await tab.open(server.url("/tall"))
        _ = try await tab.evaluate("scrollTo(0, 1000)", in: .page)
        let size = tab.webView.bounds.size
        let viewportShot = try await tab.screenshot(full: false)
        let viewportImage = NSBitmapImageRep(data: viewportShot)
        check(viewportShot.starts(with: [0x89, 0x50, 0x4E, 0x47]) && viewportImage?.pixelsWide == Int(size.width) && viewportImage?.pixelsHigh == Int(size.height)
              && engineRed(viewportImage, 10, 10) == false, "A picture of the viewport is a PNG of its size, of what is in view")
        let fullShot = try await tab.screenshot(full: true)
        let fullImage = NSBitmapImageRep(data: fullShot)
        let scrolledAfter = await engineValue(tab, "Math.round(scrollY)")
        check(fullShot.starts(with: [0x89, 0x50, 0x4E, 0x47]) && fullImage?.pixelsWide == 3000 && fullImage?.pixelsHigh == BrowserTab.tallest
              && engineRed(fullImage, 10, 10) == true && engineRed(fullImage, 10, BrowserTab.tallest - 10) == false && scrolledAfter == "1000",
              "A picture of the whole page is as wide as the document, from its top down to the tallest a picture gets, and leaves the scroll where it was")
        try await tab.open(server.url("/lower"))
        let lowerImage = NSBitmapImageRep(data: try await tab.screenshot(full: true))
        check(lowerImage?.pixelsHigh == 1600 && engineRed(lowerImage, 10, 10) == true && engineRed(lowerImage, 10, 800) == false && engineRed(lowerImage, 10, 1590) == true,
              "Of a page no taller than that, it goes to the bottom")

        // The console.
        _ = tab.takeConsole()
        let errorsBefore = tab.errorCount
        try await tab.open(server.url("/console"))
        check(await until(.seconds(5)) { tab.errorCount - errorsBefore >= 4 }, "The page's errors are counted as they come")
        // The picture's request and the picture's error event come in either order: both have arrived once it is quiet.
        await tab.settle()
        let console = tab.takeConsole()
        func has(_ level: String, _ text: String) -> Bool { console.contains { $0.level == level && $0.text == text } }
        check(has("log", "hello {\"a\":1}") && has("info", "info line") && has("warn", "careful") && has("error", "Error: bad thing") && has("log", "cart has 3 items"),
              "Console messages keep their level, and their arguments are written out as a developer would read them")
        check(console.contains { $0.level == "exception" && $0.text.hasPrefix("Error: boom") }
              && has("exception", "Unhandled promise rejection: Error: nope")
              && has("error", "Failed to load resource: the server responded with a status of 404 (Not Found): \(server.url("/missing.png").absoluteString)")
              && !console.contains { $0.text.hasPrefix("Failed to load img") },
              "Uncaught errors, rejected promises and resources that did not load are recorded, a picture's failed request once, with its status")
        check(console.contains { $0.text.count == BrowserTab.lineLimit && $0.text.hasPrefix("xxxx") && $0.text.hasSuffix("…") }
              && console.allSatisfy { Date().timeIntervalSince($0.time) < 60 },
              "A long line is cut at the limit")
        check(tab.takeConsole().isEmpty, "takeConsole gives each line once")
        _ = try await tab.evaluate("for (let i = 0; i < 700; i++) console.log('line ' + i)", in: .page)
        check(await until(.seconds(5)) { tab.droppedLines == 200 }, "More lines than the limit let the oldest go, and say how many")
        let flood = tab.takeConsole()
        check(flood.count == BrowserTab.consoleLimit && flood.first?.text == "line 200" && flood.last?.text == "line 699" && tab.droppedLines == 0,
              "At most the limit of lines is kept, the newest")

        // Requests, and the console lines a browser writes for those that fail.
        check(tab.watchesRequests, "WebKit reports the page's requests to the tab")
        let other = try EngineServer()
        defer { other.stop() }
        other.put("/api/nocors", EngineServer.Page(type: "application/json", body: "{}"))
        server.put("/guarded", EngineServer.Page(body: """
            <!doctype html><meta http-equiv="Content-Security-Policy" content="img-src 'self'"><title>Guarded</title>
            <img src="\(other.url("/held.png").absoluteString)">
            <script>fetch('\(other.url("/api/nocors").absoluteString)').catch(() => {})</script>
            """))
        _ = tab.takeConsole()
        _ = tab.takeRequests()
        try await tab.open(server.url("/network"))
        var traffic: [BrowserRequestLine] = []
        var pending: [BrowserRequestLine] = []
        func request(_ path: String) -> BrowserRequestLine? { traffic.last { $0.url == server.url(path).absoluteString } }
        check(await until(.seconds(5)) {
            let taken = tab.takeRequests()
            traffic += taken.done
            pending = taken.pending
            return ["/nope.png", "/plain.txt", "/api/broken", "/api/data?token=abc123&page=2", "/go", "/api/save"].allSatisfy { request($0) != nil }
        }, "The page's requests are reported as they are done: \(traffic.map(\.url))")
        let document = request("/network"), image = request("/nope.png"), broken = request("/api/broken"), moved = request("/go"), saved = request("/api/save")
        check(document?.kind == "document" && document?.status == 200 && document?.method == "GET" && image?.kind == "image" && image?.status == 404
              && request("/plain.txt")?.kind == "script" && request("/plain.txt")?.mime == "text/plain"
              && broken?.kind == "fetch" && broken?.status == 500 && broken?.failed == true && saved?.kind == "xhr" && saved?.method == "POST"
              && saved?.status == 201 && saved?.failed == false && moved?.moved == server.url("/api/data").absoluteString && moved?.status == 200
              && traffic.allSatisfy { $0.done && $0.took! >= .zero && !$0.cancelled } && pending.isEmpty,
              "Each request has its method, kind, status and type, a redirection says where it went, and a failure is an answer of 400 and up: "
              + traffic.map { "\($0.method) \($0.status ?? -1) \($0.kind) \($0.url) \($0.mime ?? "-") → \($0.moved ?? "-") \($0.cancelled ? "cancelled" : "")" }.joined(separator: "; ")
              + " / under way: \(pending.map(\.url))")
        await tab.settle()
        let lines = tab.takeConsole()
        func said(_ text: String) -> Bool { lines.contains { $0.level == "error" && $0.text == text } }
        check(said("Failed to load resource: the server responded with a status of 404 (Not Found): \(server.url("/nope.png").absoluteString)")
              && said("Failed to load resource: the server responded with a status of 500 (Internal Server Error): \(server.url("/api/broken").absoluteString)")
              && said("Failed to load script: \(server.url("/plain.txt").absoluteString) (the server answered 200 with text/plain)")
              && !lines.contains { $0.text.contains("/api/save") || $0.text.contains("/api/data") || $0.text.hasPrefix("Failed to load img") },
              "A request that failed writes the line a browser's console shows, once, and a script the page refused says what the server sent: \(lines.map(\.text))")
        check(tab.takeRequests().done.isEmpty, "Each request is given once")

        let errorsGuarded = tab.errorCount
        try await tab.open(server.url("/guarded"))
        let refusalStart = "Refused to load \(other.url("/held.png").absoluteString) because it does not appear in the img-src directive"
        check(await until(.seconds(5)) { tab.errorCount - errorsGuarded >= 2 }, "A refused cross-origin request and a refusal of the page's own policy count as errors")
        await tab.settle()
        let guarded = tab.takeConsole()
        let refusedRequest = guarded.first { $0.text.hasPrefix("Fetch API cannot load \(other.url("/api/nocors").absoluteString): ") }
        check(refusedRequest?.level == "error" && refusedRequest?.text.contains("is not allowed by Access-Control-Allow-Origin") == true,
              "A fetch that CORS refuses says so in WebKit's words: \(guarded.map(\.text))")
        check(guarded.filter { $0.text.contains("/held.png") }.map(\.level) == ["error"]
              && guarded.contains { $0.text.hasPrefix(refusalStart + " of the Content Security Policy.") } && !other.asked("/held.png"),
              "What the Content Security Policy refuses is in the console once, in place of the picture's own error, and was never asked for: \(guarded.map(\.text))")
        let nocors = tab.takeRequests().done.first { $0.url == other.url("/api/nocors").absoluteString }
        check(nocors?.failed == true && nocors?.failure?.contains("Access-Control-Allow-Origin") == true && other.asked("/api/nocors"),
              "In the list of requests the refused one is failed, with the reason")

        // Dialogs, file choosers, downloads and new windows.
        try await tab.open(server.url("/dialogs"))
        await tab.click(at: try await enginePoint(tab, "#ask"))
        check(await engineValue(tab, "JSON.stringify(window.answers)") == "[true,false,null]",
              "With nobody to ask, an alert is closed, and a confirm and a prompt are answered Cancel")
        await tab.click(at: try await enginePoint(tab, "#file"))
        await tab.settle()
        let dialogs = tab.takeConsole().filter { $0.level == "dialog" }.map(\.text)
        check(Array(dialogs.prefix(3)) == ["alert \"Hello\" not shown", "confirm \"Sure?\" answered Cancel", "prompt \"Name?\" answered Cancel"]
              && dialogs.last?.hasPrefix("File chooser cancelled") == true,
              "Each dialog and the file chooser are recorded in the console: \(dialogs)")
        await tab.click(at: try await enginePoint(tab, "#zip"))
        await tab.click(at: try await enginePoint(tab, "#attribute"))
        await tab.settle()
        let downloads = tab.takeConsole().filter { $0.level == "dialog" && $0.text.hasPrefix("Download of") }
        check(downloads.count == 2 && tab.url == server.url("/dialogs") && server.asked.withLock { !$0.contains("/report.csv") },
              "A link to a file and a link with download are cancelled, recorded, and leave the page where it is")
        do {
            try await tab.open(server.url("/file.zip"))
            check(false, "Opening a download fails")
        } catch BrowserError.navigation(let words) {
            check(words.contains("download"), "Opening a download says it is one: \(words)")
        }
        try await tab.open(server.url("/windows"))
        await tab.click(at: try await enginePoint(tab, "#blank"))
        await tab.settle()
        check(tab.url == server.url("/two") && record.admitted.last == server.url("/two"), "A link to a new window opens in this tab, through admit")
        try await tab.back()
        await tab.click(at: try await enginePoint(tab, "#open"))
        await tab.settle()
        check(tab.url == server.url("/one"), "So does window.open")

        // Settling waits for what the page fetches.
        try await tab.open(server.url("/fetch"))
        for (button, output) in [("#fetch", "#out"), ("#xhr", "#out2")] {
            await tab.click(at: try await enginePoint(tab, button))
            let started = ContinuousClock.now
            await tab.settle()
            let waited = ContinuousClock.now - started, shown = await engineValue(tab, "document.querySelector('\(output)').textContent")
            check(waited >= .milliseconds(500) && shown == "done",
                  "settle waits until the page's \(button == "#fetch" ? "fetch" : "XMLHttpRequest") has come back")
        }
        await tab.click(at: try await enginePoint(tab, "#forever"))
        var started = ContinuousClock.now
        await tab.settle(timeout: .milliseconds(600))
        check(ContinuousClock.now - started < .milliseconds(1200), "settle stops waiting at its timeout")
        started = ContinuousClock.now
        await tab.settle(timeout: .seconds(8))
        check(ContinuousClock.now - started < .seconds(5), "A request open for long, such as a long poll, stops holding the page up")

        // Scripts.
        let sum = try await tab.evaluate("return a + b", arguments: ["a": 2, "b": 3], in: .page) as? Int
        let nothing = try await tab.evaluate("return undefined", in: .page)
        let empty = try await tab.evaluate("return null", in: .page)
        check(sum == 5 && nothing == nil && empty == nil, "evaluate runs a function body with arguments and gives its value, and nil for undefined and null")
        for world in [WKContentWorld.page, PageScripts.world] {
            let value = try await tab.evaluate("return [1, 'a', true, null, { k: 2.5, list: [false] }]", in: world)
            let items = value as? [Any], object = items?.last as? [String: Any]
            check(value.map(JSONSerialization.isValidJSONObject) == true && items?.count == 5 && items?[0] as? Int == 1 && items?[1] as? String == "a"
                  && items?[2] as? Bool == true && items?[3] is NSNull && object?["k"] as? Double == 2.5 && (object?["list"] as? [Bool]) == [false],
                  "evaluate gives plain JSON values in \(world === WKContentWorld.page ? "the page's world" : "the agent's world")")
        }
        _ = try await tab.evaluate("globalThis.agentOnly = 1", in: PageScripts.world)
        check(await engineValue(tab, "typeof agentOnly") == "undefined", "A world of its own is out of the page's sight")
        do {
            _ = try await tab.evaluate("throw new Error('staleRef e9')", in: PageScripts.world)
            check(false, "An exception in the page fails")
        } catch BrowserError.script(let words) {
            check(words == "Error: staleRef e9", "An exception becomes a script error with the page's own words")
        }
        do {
            _ = try await tab.evaluate("return document.body", in: .page)
            check(false, "A value that cannot leave the page fails")
        } catch BrowserError.script(let words) {
            check(!words.isEmpty, "A value that cannot leave the page fails with words")
        }

        // Pages on the disk.
        let file = project.appendingPathComponent("index.html")
        try Data("<!doctype html><title>Local file</title><img src=\"pixel.svg\">".utf8).write(to: file)
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1\" height=\"1\"/>".utf8).write(to: project.appendingPathComponent("pixel.svg"))
        try await tab.open(file)
        let picture = await engineValue(tab, "document.images[0].complete && document.images[0].naturalWidth")
        check(tab.title == "Local file" && tab.url?.isFileURL == true && picture == "1",
              "A page in the project folder opens with the folder's files")

        // Closing.
        tab.close()
        check(tab.webView.superview == nil && tab.webView.window == nil && tab.webView.configuration.userContentController.userScripts.isEmpty,
              "close lets the web view go and takes its scripts away")
        do {
            try await tab.open(server.url("/one"))
            check(false, "A closed tab opens nothing")
        } catch BrowserError.navigation(let words) {
            check(words.contains("closed"), "A closed tab says so")
        }
        do {
            _ = try await tab.evaluate("return 1", in: .page)
            check(false, "A closed tab runs no script")
        } catch BrowserError.script { check(true, "A closed tab runs no script") }
        await tab.click(at: .zero)
        await tab.type("nothing")
        await tab.scroll(by: CGVector(dx: 0, dy: 10))
        tab.park()
        check(tab.webView.window == nil && record.acted == 3, "Input to a closed tab does nothing, and parking it does not bring it back")
    }

    /// The pages the engine's checks open.
    static func enginePages(_ server: EngineServer) {
        server.put("/one", title: "One", """
            <a id="two" href="/two">Two</a> <a id="jump" href="#below">Below</a> <a id="blocked" href="/blocked/link">Blocked</a>
            <a id="mail" href="mailto:someone@example.com">Mail</a><div style="height:1200px"></div><p id="below">Below</p>
            """)
        server.put("/two", title: "Two", "<p>Second page</p>")
        server.put("/one/pushed", title: "Pushed", "<p>Pushed</p>")
        server.put("/redirect", EngineServer.Page(status: 302, body: "", headers: ["Location": "/blocked/target"]))
        server.put("/moved", EngineServer.Page(status: 301, body: "", headers: ["Location": "/two"]))
        server.put("/hang", EngineServer.Page(body: "late", delay: 20))
        server.put("/click", title: "Click", """
            <button id="buy" style="position:absolute;left:300px;top:200px;width:160px;height:60px">Add to cart</button>
            <script>document.querySelector('#buy').addEventListener('click', e => window.clicked = { trusted: e.isTrusted, x: e.clientX, y: e.clientY })</script>
            """)
        server.put("/form", title: "Form", """
            <form onsubmit="window.submitted = (window.submitted || 0) + 1; return false">
            <input id="name" placeholder="Name"> <input id="email" value="old@example.com"><br>
            <textarea id="notes"></textarea> <input id="after"> <button id="go">Go</button></form>
            <script>
            window.keys = []; window.modifiers = [];
            addEventListener('keydown', e => { window.keys.push(e.isTrusted); if (['Meta', 'Shift'].includes(e.key) && !window.modifiers.includes(e.key)) window.modifiers.push(e.key) }, true);
            </script>
            """)
        server.put("/tall", title: "Tall", """
            <div style="height:60px;background:#ff0000"></div>
            <div id="box" style="position:absolute;left:20px;top:120px;width:200px;height:200px;overflow:auto"><div style="height:2000px"></div></div>
            <div style="position:absolute;left:0;top:3940px;width:100%;height:60px;background:#ff0000"></div>
            <div style="height:3940px;width:3000px"></div>
            """)
        server.put("/lower", title: "Lower", """
            <div style="height:60px;background:#ff0000"></div><div style="height:1480px"></div><div style="height:60px;background:#ff0000"></div>
            """)
        server.put("/wheel", title: "Wheel", """
            <div style="height:5000px"></div><script>addEventListener('wheel', e => e.preventDefault(), { passive: false })</script>
            """)
        server.put("/console", title: "Console", """
            <img src="/missing.png">
            <script>
            console.log('hello', { a: 1 }); console.info('info line'); console.warn('careful'); console.error(new Error('bad thing'));
            console.log('%s has %d items', 'cart', 3); console.log('x'.repeat(5000));
            setTimeout(() => { throw new Error('boom') }); Promise.reject(new Error('nope'));
            </script>
            """)
        server.put("/network", title: "Network", """
            <img src="/nope.png">
            <script type="module" src="/plain.txt"></script>
            <script>
            fetch('/api/broken').catch(() => {}); fetch('/api/data?token=abc123&page=2').catch(() => {}); fetch('/go').catch(() => {});
            const request = new XMLHttpRequest(); request.open('POST', '/api/save'); request.send('a=1');
            </script>
            """)
        server.put("/plain.txt", EngineServer.Page(type: "text/plain", body: "console.log('ran')"))
        server.put("/api/broken", EngineServer.Page(status: 500, type: "application/json", body: "{\"error\":\"boom\"}"))
        server.put("/api/data", EngineServer.Page(type: "application/json", body: "{\"items\":[]}"))
        server.put("/go", EngineServer.Page(status: 302, body: "", headers: ["Location": "/api/data"]))
        server.put("/api/save", EngineServer.Page(status: 201, type: "application/json", body: "{}"))
        server.put("/dialogs", title: "Dialogs", """
            <button id="ask">Ask</button> <input id="file" type="file"> <a id="zip" href="/file.zip">Zip</a>
            <a id="attribute" href="/report.csv" download>Report</a>
            <script>document.querySelector('#ask').onclick = () => { window.answers = [alert('Hello') === undefined, confirm('Sure?'), prompt('Name?', 'Ada')] }</script>
            """)
        server.put("/file.zip", EngineServer.Page(type: "application/zip", body: "PK", headers: ["Content-Disposition": "attachment; filename=\"file.zip\""]))
        server.put("/report.csv", EngineServer.Page(type: "text/csv", body: "a,b"))
        server.put("/windows", title: "Windows", """
            <a id="blank" href="/two" target="_blank">New window</a> <button id="open" onclick="window.open('/one')">Open</button>
            """)
        server.put("/slow", EngineServer.Page(type: "text/plain", body: "done", delay: 0.8))
        server.put("/fetch", title: "Fetch", """
            <button id="fetch">Fetch</button> <button id="xhr">XHR</button> <button id="forever">Forever</button> <p id="out"></p> <p id="out2"></p>
            <script>
            document.querySelector('#fetch').onclick = () => fetch('/slow').then(r => r.text()).then(t => document.querySelector('#out').textContent = t);
            document.querySelector('#xhr').onclick = () => { const r = new XMLHttpRequest(); r.open('GET', '/slow');
              r.onload = () => document.querySelector('#out2').textContent = r.responseText; r.send() };
            document.querySelector('#forever').onclick = () => fetch('/hang');
            </script>
            """)
    }

    /// The middle of the first element that matches, in viewport CSS pixels.
    static func enginePoint(_ tab: BrowserTab, _ selector: String) async throws -> CGPoint {
        let box = try await tab.evaluate("const r = document.querySelector(s).getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]",
                                         arguments: ["s": selector], in: .page) as? [Any]
        let numbers = box?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
        check(numbers.count == 2, "The element \(selector) is on the page")
        return CGPoint(x: numbers[0], y: numbers[1])
    }

    /// A JavaScript expression of the page as text.
    static func engineValue(_ tab: BrowserTab, _ expression: String) async -> String {
        (try? await tab.evaluate("return String(\(expression))", in: .page)) as? String ?? "nil"
    }

    /// Whether a pixel of a picture, from its top left, is the red of the test pages.
    static func engineRed(_ image: NSBitmapImageRep?, _ x: Int, _ y: Int) -> Bool? {
        guard let colour = image?.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return nil }
        return colour.redComponent > 0.7 && colour.greenComponent < 0.4 && colour.blueComponent < 0.4
    }
}

/// A menu item's target in the checks: counts its clicks.
@MainActor final class EngineMenuTarget: NSObject {
    var hits = 0
    @objc func hit(_ sender: Any?) { hits += 1 }
}
