import AppKit
import SwiftUI
import Synchronization
import WebKit

// An address that leads nowhere, by each way there is to it: the pane says what happened, and what the person typed stays
// in the field, to be corrected. All of it in the pane itself, with its field and its buttons, in a window never shown.
extension Tests {
    private static func offscreenReach<Content: View>(_ view: Content, _ size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    static func browserReach(_ temp: URL) async throws {
        let project = temp.appendingPathComponent("reach")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let server = try EngineServer()
        defer { server.stop() }
        server.put("/", title: "Home", "<h1>Home</h1>")
        server.put("/two", title: "Two", "<h1>Two</h1>")
        server.put("/slow", EngineServer.Page(body: "<title>Slow</title>done", delay: 2.5))
        let state = PickerState(store: Store(temp.appendingPathComponent("reach config")), handoff: { _ in fatalError("Unexpected launch") },
                                chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let hub = state.browsers, chat = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running), id = chat.id
        hub.policy.enabled = true
        state.terminals.add(chat)
        state.show(chat)
        hub.shown.insert(id)
        defer { hub.close(id) }
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = offscreenReach(BrowserPane(state: state, chat: chat), CGSize(width: 720, height: 560))
        defer { window.contentView = nil }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        guard let content = window.contentView, let field = all(content).compactMap({ $0 as? BrowserAddressField }).first else { return check(false, "The pane has its address field") }
        func type(_ text: String) {
            window.makeFirstResponder(field)
            guard let editor = window.firstResponder as? NSTextView else { return check(false, "The field takes the keyboard") }
            editor.string = text
            _ = (field.delegate as? BrowserAddress.Coordinator)?.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        }
        /// The line in the pane, whatever its words, as VoiceOver reads it: the text before its close button.
        func shown() -> String? {
            window.contentView?.layoutSubtreeIfNeeded()
            let found = elements(window)
            guard let close = found.firstIndex(where: { $0.role == "AXButton" && $0.text == "Dismiss" }) else { return nil }
            return found[..<close].last { $0.role == "AXStaticText" && !$0.text.isEmpty }?.text ?? "a line without words"
        }
        func press(_ button: String) -> Bool { window.contentView?.layoutSubtreeIfNeeded(); return elements(window).first { $0.role == "AXButton" && $0.text == button }?.press() == true }
        /// The line once it is there, and still there when WebKit has had its last word on the address.
        func said(_ words: String) async throws -> Bool {
            let came = await until { shown()?.contains(words) == true }
            guard came else { return false }
            try await Task.sleep(for: .milliseconds(400))
            return shown()?.contains(words) == true
        }
        func freePort() throws -> Int { let port = try BenchProxy.listen(); close(port.fd); return port.port }
        // These checks see the pane's line at all, and its button.
        hub.tabProblems[id] = "localhost:1 did not open. It is a check."
        let seen = await until { shown() == "localhost:1 did not open. It is a check." }
        check(seen && press("Dismiss"), "A line in the pane is seen here, and can be closed")
        check(await until { shown() == nil } && hub.tabProblems[id] == nil, "Closed, it is gone")

        let port = try freePort(), refused = "Could not connect to the server.", dead = "localhost:\(port)/cart"

        // Typed, with no page yet.
        type(dead)
        let first = try await said(refused)
        check(first && shown()?.contains(dead) == true, "Typed with no page open: the pane says what happened: \(shown() ?? "nothing")")
        check(field.stringValue == dead, "And the address stays in the field: \(field.stringValue)")
        window.makeFirstResponder(field)
        check((window.firstResponder as? NSTextView)?.string == dead, "There it can be corrected: \((window.firstResponder as? NSTextView)?.string ?? "-")")
        type(server.url("/").absoluteString)
        check(await until { hub.frontTab(id)?.title == "Home" && shown() == nil && field.stringValue == "127.0.0.1:\(server.port)" }, "Corrected, the page opens and the line goes: \(shown() ?? "") \(field.stringValue)")

        // Typed over a page.
        type(dead)
        let over = try await said(refused)
        check(over && hub.frontTab(id)?.title == "Home" && field.stringValue == dead, "Typed over a page it is the same, and the page stays: \(shown() ?? "nothing"), \(field.stringValue)")
        check(press("Dismiss"), "The line can be closed")
        check(await until { shown() == nil && field.stringValue == "127.0.0.1:\(server.port)" }, "Without it the field says where the page is: \(field.stringValue)")
        type("what is this")
        let words = try await said("search the web")
        check(words && field.stringValue == "what is this", "Words that are no address stay there too: \(shown() ?? "nothing"), \(field.stringValue)")
        // A second address while the first is on its way: only the second has something to say.
        type(server.url("/slow").absoluteString)
        try await Task.sleep(for: .milliseconds(300))
        type(server.url("/two").absoluteString)
        check(await until { hub.frontTab(id)?.title == "Two" }, "The second opens")
        try await Task.sleep(for: .milliseconds(400))
        check(shown() == nil && field.stringValue == "127.0.0.1:\(server.port)/two", "And nothing is said of the first: \(shown() ?? "nothing")")

        // Back, Forward and Reload, once the server of the page has stopped.
        let other = try EngineServer()
        // Not one that WebKit keeps: it brings the last pages back from memory, and asks no server for them.
        other.put("/", EngineServer.Page(body: "<title>Other</title><h1>Other</h1>", headers: ["Cache-Control": "no-store"]))
        let gone = "127.0.0.1:\(other.port)"
        type(other.url("/").absoluteString)
        check(await until { hub.frontTab(id)?.title == "Other" }, "Another server's page")
        let steps = 6
        for step in 1 ... steps {
            server.put("/step\(step)", title: "Step \(step)", "<h1>\(step)</h1>")
            type(server.url("/step\(step)").absoluteString)
            check(await until { hub.frontTab(id)?.title == "Step \(step)" }, "On to page \(step)")
        }
        other.stop()
        try await Task.sleep(for: .milliseconds(200))
        for step in (1 ..< steps).reversed() {
            check(await until { press("Back") }, "Back can be pressed")
            check(await until { hub.frontTab(id)?.title == "Step \(step)" && hub.frontTab(id)?.loading == false } && shown() == nil, "Back at page \(step)")
        }
        check(await until { press("Back") }, "Once more")
        let back = try await said(refused)
        check(back && shown()?.contains(gone) == true && hub.frontTab(id)?.title == "Step 1", "Back to a server that has stopped says so: \(shown() ?? "nothing"), \(hub.frontTab(id)?.title ?? "-")")
        let third = try EngineServer()
        third.put("/", title: "Third", "<h1>Third</h1>")
        type(third.url("/").absoluteString)
        check(await until { hub.frontTab(id)?.title == "Third" && shown() == nil }, "The next page takes the line away: \(shown() ?? "")")
        third.stop()
        try await Task.sleep(for: .milliseconds(200))
        check(await until { press("Reload Page") }, "Reload can be pressed")
        let again = try await said(refused)
        check(again && shown()?.contains("127.0.0.1:\(third.port)") == true, "Reload says it: \(shown() ?? "nothing")")
        hub.tabProblems[id] = nil
        hub.reload(id, hub.groups[id]!.front)
        let menu = try await said(refused)
        check(menu, "So does ⌘R, and Reload in the tab's menu: \(shown() ?? "nothing") (\(hub.tabProblems[id] ?? "no line"), \(hub.frontTab(id)?.url?.absoluteString ?? "no page"))")

        // The agent's own open, which until now was a step without a reason.
        type(server.url("/").absoluteString)
        check(await until { hub.frontTab(id)?.title == "Home" && shown() == nil }, "At home again")
        hub.handBack(id)
        func open(_ url: String, _ timeout: Double? = nil) async -> BrowserReply {
            await hub.perform(BrowserRequest(id: 1, command: .open, arguments: BrowserArguments(url: url, timeout: timeout), client: "codex"), for: chat)
        }
        let reply = await open("http://" + dead), agents = try await said(refused)
        check(!reply.ok && agents && shown()?.contains(dead) == true, "The agent's open: the person reads why as well: \(shown() ?? "nothing")")
        check(field.stringValue == "127.0.0.1:\(server.port)", "The field stays with the page: nobody typed that: \(field.stringValue)")
        _ = await open(server.url("/two").absoluteString)
        check(await until { shown() == nil && hub.frontTab(id)?.title == "Two" }, "The agent's next page takes the line away: \(shown() ?? "")")
        let late = await open(server.url("/slow").absoluteString, 1), waited = try await said("did not open within 1 second")
        check(!late.ok && waited, "One that does not answer in the agent's time: \(shown() ?? "nothing")")

        // A device on the local network that macOS keeps the app from: WebKit only says that it is not there, and the pane has
        // the reason that is known a moment later.
        let device = "http://[::ffff:7f00:1]:\(port)/"
        // This Mac by another number, which stands in for one.
        let before = BrowserWall.device
        BrowserWall.device = ("::ffff:7f00:1", #"\\[::ffff:7f00:1\\]"#)
        defer { BrowserWall.device = before }
        hub.held = { _, _ in true }
        _ = await open(device)
        let kept = try await said(LocalNetworkAsk.words)
        check(kept, "The agent's open of a device that macOS keeps away: \(shown() ?? "nothing")")
        hub.tabProblems[id] = nil
        type(device)
        let mine = try await said(LocalNetworkAsk.words)
        check(mine && field.stringValue.contains("7f00:1"), "And typed: \(shown() ?? "nothing"), \(field.stringValue)")
        hub.held = { _, _ in false }

        // The others in macOS's own words, as its errors have them.
        guard let tab = hub.frontTab(id) else { return }
        hub.takeOver(id)
        for (code, words) in [(NSURLErrorCannotFindHost, "That name was not found."), (NSURLErrorDNSLookupFailed, "That name was not found."), (NSURLErrorTimedOut, "timed out"), (NSURLErrorServerCertificateUntrusted, "certificate"), (NSURLErrorNotConnectedToInternet, "offline")] {
            hub.tabProblems[id] = nil
            let told = Bundle(identifier: "com.apple.CFNetwork")?.localizedString(forKey: "Err\(code)", value: nil, table: nil) ?? "-"
            tab.webView(tab.webView, didFailProvisionalNavigation: nil,
                        withError: NSError(domain: NSURLErrorDomain, code: code, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "https://shop.example/")!, NSLocalizedDescriptionKey: told]))
            let line = hub.tabProblems[id] ?? "nothing"
            check(line.hasPrefix("shop.example did not open. ") && line.localizedCaseInsensitiveContains(words), "Said in words: \(line)")
        }
        // Plain http, which macOS keeps from every site by its name: typed, a link's, or where a page sends on to. The line names the
        // address that was refused.
        for (address, words) in [("http://example.org/", "example.org did not open. Sites on the internet open only over a secure connection here. Try https://example.org/ instead."),
                                 ("http://example.org:80/a?b=1", "Try https://example.org/a?b=1 instead."), ("http://me:secret@example.org/a", "Try https://example.org/a instead."),
                                 ("http://example.org/" + String(repeating: "long/", count: 30), "Try https://example.org/ instead."), ("http://example.org:8080/", "only over a secure connection here."),
                                 ("http://shop.test/cart", "This Mac doesn’t answer for that name itself, so it opens only over a secure connection here. Try https://shop.test/cart instead.")] {
            hub.tabProblems[id] = nil
            tab.webView(tab.webView, didFailProvisionalNavigation: nil,
                        withError: NSError(domain: NSURLErrorDomain, code: NSURLErrorAppTransportSecurityRequiresSecureConnection,
                                           userInfo: [NSURLErrorFailingURLErrorKey: URL(string: address)!, NSLocalizedDescriptionKey: "App Transport Security policy requires the use of a secure connection."]))
            let line = hub.tabProblems[id] ?? "nothing"
            check(line.hasSuffix(words) && !line.contains("Transport") && !line.dropFirst(20).contains("secret"), "Plain http says what to try: \(line)")
        }
        // A device by its name, in a load that nobody waits for, such as a link's: macOS refuses to look it up, or no device has it.
        // WebKit says "DNS lookup error." of both.
        for (no, words) in [(true, LocalNetworkAsk.words), (false, "No device on your network has that name.")] {
            for code in [NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed] {
                hub.tabProblems[id] = nil
                let asked = Mutex<[String]>([])
                hub.held = { host, port in asked.withLock { $0.append("\(host):\(port)") }; return no }
                tab.webView(tab.webView, didFailProvisionalNavigation: nil,
                            withError: NSError(domain: NSURLErrorDomain, code: code, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "http://lb-device.local:18790/")!, NSLocalizedDescriptionKey: "DNS lookup error."]))
                let came = await until { hub.tabProblems[id] != nil }
                check(came && hub.tabProblems[id] == "lb-device.local:18790 did not open. " + words && asked.withLock { $0 } == ["lb-device.local:18790"], "A device's name (\(code), \(no ? "macOS says no" : "nobody has it")): \(hub.tabProblems[id] ?? "nothing"), \(asked.withLock { $0 })")
            }
        }
        hub.held = { _, _ in false }
    }
}
