import AppKit
import Foundation
import Network
import WebKit

// What the browser waits for, and what it does not: a page out of view that runs while the agent works in it, answers to
// a click that come in every way pages have, waits that end when the page changes, and long text.
/// A server that answers each word it gets over a WebSocket a little later.
private final class WaitsSocket: Sendable {
    private let listener: NWListener
    var port: Int { Int(listener.port?.rawValue ?? 0) }
    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            Self.answer(connection)
        }
        listener.start(queue: .global())
        ready.wait()
    }
    func stop() { listener.cancel() }
    private static func answer(_ connection: NWConnection) {
        connection.receiveMessage { data, _, _, error in
            guard let data, !data.isEmpty, error == nil else { connection.cancel(); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) {
                let words = NWConnection.ContentContext(identifier: "words", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
                connection.send(content: Data("Answered".utf8), contentContext: words, completion: .idempotent)
            }
            answer(connection)
        }
    }
}

extension Tests {
    static func browserWaits(_ temp: URL) async throws {
        try await waitsInView(temp)
        try await waitsForSteps(temp)
        try await waitsForWords(temp)
        try await waitsForHands(temp)
        try await waitsForLongText(temp)
        try await waitsForBusyPages(temp)
        try await waitsForGuesses(temp)
    }

    /// What a page has counted since it was last asked: whether it is in view, its frames, and what its transition did.
    private static func pace(_ tab: BrowserTab) async -> (state: String, frames: Int) {
        let words = await engineValue(tab, "document.visibilityState + ' ' + frames").split(separator: " ")
        _ = try? await tab.evaluate("frames = 0", in: .page)
        return (words.first.map(String.init) ?? "", words.last.flatMap { Int($0) } ?? -1)
    }

    /// Whether an expression of the page's comes to a value, in ten seconds.
    static func waitsFor(_ tab: BrowserTab, _ expression: String, _ wanted: String) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if await engineValue(tab, expression) == wanted { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    /// The app hidden, or its window in the Dock, with the page in the pane: it goes on in its tab's own window while the agent
    /// works there, and is back in the pane, under the agent's pointer, once the window is.
    private static func waitsPutAway(_ temp: URL, _ page: URL) async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let container = BrowserPageContainer(frame: NSRect(x: 0, y: 0, width: 600, height: 400)), hidden = Shared(true)
        container.isAway = { _ in hidden.get() }
        window.contentView = container
        let tab = BrowserTab(chat: UUID(), project: temp.path, store: .nonPersistent())
        defer { container.release(); tab.close(); window.close() }
        try await tab.open(page)
        container.show(tab, label: "Pi")
        window.makeFirstResponder(tab.webView)
        let center = NotificationCenter.default, size = tab.webView.frame.size
        center.post(name: NSApplication.didHideNotification, object: nil)
        check(!container.lent && tab.webView.superview === container.stage, "Put away with nobody at work the page stays where it is")
        // However long this Mac takes for a frame: that it is waited for is what counts.
        tab.drawingLimit = .seconds(30)
        await tab.attend()
        let there = await pace(tab)
        check(container.lent && tab.webView.window !== window && tab.webView.frame.size == size && there.state == "visible" && there.frames >= 1,
              "Once the agent works in it, it runs in its tab's own window, at the size it had: \(there)")
        container.show(tab, label: "Pi")
        check(container.lent && tab.webView.window !== window, "The pane that is drawn again meanwhile leaves it there")
        hidden.set(false)
        center.post(name: NSApplication.willUnhideNotification, object: nil)
        check(!container.lent && tab.webView.superview === container.stage && container.cursor.map { container.stage.subviews.firstIndex(of: tab.webView)! < container.stage.subviews.firstIndex(of: $0)! } == true
              && tab.pointer === container.cursor && window.firstResponder === tab.webView && tab.webView.frame.size == size,
              "As the app comes back so does the page, under the pointer, with the keyboard it had")
        hidden.set(true)
        center.post(name: NSWindow.didMiniaturizeNotification, object: window)
        check(container.lent, "Into the Dock while the agent works, it goes at once")
        center.post(name: NSWindow.didDeminiaturizeNotification, object: NSWindow())
        check(container.lent, "Another window that comes back is none of its")
        center.post(name: NSWindow.didDeminiaturizeNotification, object: window)
        check(!container.lent && tab.webView.window === window, "Its own is")
        center.post(name: NSWindow.didMiniaturizeNotification, object: window)
        container.release()
        center.post(name: NSWindow.didDeminiaturizeNotification, object: window)
        check(!container.lent && tab.webView.window !== window && container.stage.subviews.allSatisfy { $0 !== tab.webView }, "A pane that closed meanwhile takes nothing back")
        tab.unattend(after: .zero)
    }

    /// A page in a window never shown, or behind another, runs as one in view for as long as the agent works in it.
    static func waitsInView(_ temp: URL) async throws {
        let server = try EngineServer()
        defer { server.stop() }
        server.put("/moves", title: "Moves", """
            <div id="box" style="width:20px;height:20px;background:red;opacity:1;transition:opacity .15s"></div><p id="out"></p>
            <script>
            var frames = 0; const frame = () => { frames++; requestAnimationFrame(frame) }; frame();
            const box = document.getElementById('box');
            box.ontransitionend = () => { document.getElementById('out').textContent = 'Faded' };
            </script>
            """)
        let tab = BrowserTab(chat: UUID(), project: temp.path, store: .nonPersistent())
        defer { tab.close() }
        try await tab.open(server.url("/moves"))
        _ = await pace(tab)
        try await Task.sleep(for: .milliseconds(400))
        let alone = await pace(tab)
        check(!tab.attended && alone.state == "hidden" && alone.frames == 0, "A page nobody sees and no agent works in draws nothing: \(alone)")
        tab.drawingLimit = .seconds(30)
        let drew = await tab.attend()
        let there = await pace(tab)
        check(drew && !tab.late && there.state == "visible" && there.frames >= 1, "With the agent at work it counts as in view, and has drawn itself by the time the agent looks: \(there)")
        _ = try await tab.evaluate("document.getElementById('box').style.opacity = 0", in: .page)
        check(await waitsFor(tab, "document.getElementById('out').textContent", "Faded"), "Its transitions come to their end")
        let shown = (CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid() }
        check(tab.webView.window?.isVisible == true && NSApp.keyWindow !== tab.webView.window && shown.isEmpty,
              "Its window says so to WebKit and is still not on the screen: \(shown.count)")

        // A command that begins before the rest is over keeps the page in view.
        tab.unattend(after: .milliseconds(200))
        await tab.attend()
        try await Task.sleep(for: .milliseconds(500))
        check(tab.attended, "The next command in time keeps it so")
        await tab.attend()
        tab.unattend(after: .milliseconds(50))
        try await Task.sleep(for: .milliseconds(300))
        check(tab.attended, "One of two commands that ends takes nothing away from the other")
        tab.unattend(after: .milliseconds(50))
        check(await until(.seconds(10)) { !tab.attended }, "It ends a while after the agent's last command")
        check(await waitsFor(tab, "document.visibilityState", "hidden") && tab.webView.window?.isVisible == false,
              "The page is out of view again")
        _ = await pace(tab)
        try await Task.sleep(for: .milliseconds(400))
        let after = await pace(tab)
        check(after.frames == 0, "And costs nothing: \(after)")
        await tab.attend()
        tab.unattend(after: .milliseconds(50))
        tab.close()
        check(tab.webView.window?.isVisible != true, "A closed tab is in view for nobody")

        try await waitsPutAway(temp, server.url("/moves"))

        // A page that can't draw itself in time: the agent goes on, and the tab knows it until the frames have come.
        let slow = BrowserTab(chat: UUID(), project: temp.path, store: .nonPersistent())
        defer { slow.close() }
        try await slow.open(server.url("/moves"))
        slow.unattend(after: .zero)
        slow.drawingLimit = .milliseconds(300)
        let busy = Task { _ = try? await slow.evaluate("const begun = Date.now(); while (Date.now() - begun < 6000);", in: .page) }
        try await Task.sleep(for: .milliseconds(50))
        let came = await slow.attend()
        check(!came && slow.late, "A page too busy to draw is not waited on for ever, and is known to be late")
        check(await until(.seconds(30)) { !slow.late }, "Until it has drawn itself")
        await busy.value
        slow.unattend(after: .zero)

        // WebKit's picture is asked for again when it gives none.
        struct None: Error {}
        final class Count { var value = 0 }
        let asked = Count()
        let picture = try await BrowserTab.pictured { () -> Int in
            asked.value += 1
            if asked.value < 3 { throw None() }
            return asked.value
        }
        check(picture == 3, "A picture that fails twice is there the third time")
        asked.value = 0
        do {
            _ = try await BrowserTab.pictured { () -> Int in asked.value += 1; throw None() }
            check(false, "A picture that never comes is an error")
        } catch { check(asked.value == 3 && error is None, "One that never comes is asked for three times, and said") }

        // Through the hub: the commands that read a page or work in it, and no other.
        let without: Set<BrowserCommand> = [.status, .show, .tabs, .console, .network, .clearData]
        check(BrowserCommand.allCases.allSatisfy { BrowserHub.attends($0) != without.contains($0) }, "Only what looks at the page brings it into view")
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/moves", title: "Moves", "<button onclick=\"requestAnimationFrame(() => requestAnimationFrame(() => out.textContent = 'Drawn'))\">Go</button><p id=\"out\" role=\"status\"></p>")
        let opened = await bench.open("/moves")
        check(bench.hub.tabs[bench.chat.id]?.attended == true, "An open leaves the page in view for the agent's next command")
        let reply = await bench.send(.click, BrowserArguments(ref: AnswersBench.ref(opened, #"button "Go""#)))
        check(reply.text.contains("Drawn"), "What a page draws two frames after a click is in the click's reply: \(reply.text)")
        // The agent hears of a page that had not drawn itself: once, until it has.
        guard let shown = bench.hub.tabs[bench.chat.id] else { fatalError("FAILED: the tab is there") }
        shown.unattend(after: .zero)
        check(await until(.seconds(30)) { !shown.attended }, "The agent has gone")
        check(await waitsFor(shown, "document.visibilityState", "hidden"), "And the page is out of view")
        shown.drawingLimit = .zero
        let first = await bench.send(.snapshot).text
        check(first.contains(BrowserHub.undrawnWords) && first.contains("Go"), "A page read before it could draw itself is said to be: \(first)")
        check(await until(.seconds(30)) { !shown.late }, "It draws itself a moment later")
        shown.drawingLimit = .seconds(30)
        let next = await bench.send(.snapshot).text
        check(!next.contains(BrowserHub.undrawnWords), "And nothing more is said of it: \(next)")
    }

    /// What pages do after a click, in the ways they do it: the click's reply has it, and there is an end to the waiting.
    static func waitsForSteps(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        let server = bench.server, json = "application/json"
        server.put("/quick", EngineServer.Page(type: json, body: "{}", delay: 0.06))
        server.put("/slow", EngineServer.Page(type: json, body: "{}", delay: 0.4))
        server.put("/slower", EngineServer.Page(type: json, body: "{}", delay: 1.2))
        server.put("/late", EngineServer.Page(body: "<!doctype html><title>Late</title><h1>Done</h1>", delay: 0.5))
        server.put("/part.js", EngineServer.Page(type: "text/javascript", body: "export const show = () => done()", delay: 0.2))
        server.put("/styled.css", EngineServer.Page(type: "text/css", body: "p{color:red}", delay: 0.2))
        func page(_ code: String, _ before: String = "") {
            server.put("/scene", title: "Scene", """
                <button onclick="go()">Go</button><p id="out"></p><div id="box" style="width:10px;height:10px;opacity:1;transition:opacity .2s;background:red"></div>
                <script>const out = document.getElementById('out'), box = document.getElementById('box'); window.done = () => { out.textContent = 'Done' }
                let asked = 0; setInterval(() => { if (asked && Date.now() - asked > 100) { asked = 0; window.slowly() } }, 20); \(before)
                function go() { \(code) }</script>
                """)
        }
        func click() async -> BrowserReply {
            let opened = await bench.open("/scene")
            return await bench.send(.click, BrowserArguments(ref: AnswersBench.ref(opened, #"button "Go""#)))
        }
        // Those that give the app no sign are looked for a second time, by the clock: a Mac under load gets three tries.
        let ways: [(String, String, Bool)] = [
            ("at once", "done()", false),
            ("in a promise", "Promise.resolve().then(() => 0).then(done)", false),
            ("in a message, as React does", "const c = new MessageChannel(); c.port1.onmessage = done; c.port2.postMessage(0)", false),
            ("two frames later", "requestAnimationFrame(() => requestAnimationFrame(done))", false),
            ("when the page is idle", "(window.requestIdleCallback || setTimeout)(done)", false),
            ("after 0 ms", "setTimeout(done, 0)", false),
            ("after 100 ms", "setTimeout(done, 100)", false),
            ("after 250 ms", "setTimeout(done, 250)", false),
            ("after 400 ms", "setTimeout(done, 400)", false),
            ("after three timers, one by the other", "setTimeout(() => setTimeout(() => setTimeout(done, 90), 90), 90)", false),
            ("after a fetch of 60 ms", "fetch('/quick').then(done)", false),
            ("after a fetch of 400 ms", "fetch('/slow').then(done)", false),
            ("after a fetch of 1,200 ms", "out.textContent = 'Loading'; fetch('/slower').then(done)", false),
            ("after three fetches in a row", "out.textContent = 'Loading'; fetch('/slow').then(() => fetch('/slow')).then(() => fetch('/quick')).then(done)", false),
            ("after a timer, then a fetch, as a search does", "setTimeout(() => fetch('/quick').then(done), 300)", false),
            ("after a fetch, then a timer", "out.textContent = 'Loading'; fetch('/slow').then(() => setTimeout(done, 150))", false),
            ("after an XHR", "const x = new XMLHttpRequest(); x.open('GET', '/quick'); x.onload = done; x.send()", false),
            ("from a module loaded for it", "out.textContent = 'Loading'; import('/part.js?' + Math.random()).then((m) => m.show())", false),
            ("once a style sheet has come", "out.textContent = 'Loading'; const l = document.createElement('link'); l.rel = 'stylesheet'; l.href = '/styled.css?' + Math.random(); l.onload = done; document.head.append(l)", false),
            ("once a transition has ended", "out.textContent = 'Fading'; box.style.opacity = 0; box.ontransitionend = done", false),
            ("on another page", "location.href = '/late'", false),
            ("on another page, after 150 ms", "setTimeout(() => location.href = '/late', 150)", false),
            ("on another page, after a fetch", "fetch('/quick').then(() => location.href = '/late')", false),
            ("from a worker", "out.textContent = 'Working'; const w = new Worker(URL.createObjectURL(new Blob(['onmessage = () => setTimeout(() => postMessage(0), 150)']))); w.onmessage = done; w.postMessage(0)", false),
            ("with no sign before it, as a server's push", "window.slowly = done; asked = Date.now()", true),
            ("beside a clock that ticks", "done(); setInterval(() => out.dataset.time = Date.now(), 50)", false),
            ("beside an animation without end", "done(); const turn = () => { box.style.width = (Date.now() % 100) + 'px'; requestAnimationFrame(turn) }; turn()", false),
            ("beside a spinner", "done(); box.animate([{ transform: 'none' }, { transform: 'rotate(360deg)' }], { duration: 400, iterations: Infinity })", false),
        ]
        for (name, code, timed) in ways {
            page(code)
            var reply = await click()
            for _ in 0 ..< 2 where timed && !reply.text.contains("Done") { reply = await click() }
            check(reply.ok && reply.text.contains("Done") && !reply.text.contains("still"), "What comes of a click \(name) is in the click's reply: \(reply.text)")
        }
        page("")
        var reply = await click()
        check(reply.text.contains("Nothing changed") && !reply.text.contains("still"), "A click that does nothing is said to have done nothing: \(reply.text)")

        // A page that asks its server for the same thing on and on is not at work for the step.
        page("done()", "setInterval(() => fetch('/quick?' + Date.now()), 100);")
        reply = await click()
        check(reply.text.contains("Done") && !reply.text.contains("still"), "A page that polls does not hold up the reply: \(reply.text)")
        check(bench.hub.tabs[bench.chat.id]?.restless == false, "And counts as at rest")
        // One that never comes to rest: the waiting ends, and the reply says that the page goes on.
        page("done(); let n = 0; const on = () => fetch('/none/' + (++n)).then(on, on); on()")
        reply = await click()
        check(reply.ok && reply.text.contains("Done") && reply.text.contains("The page is still working: wait for what you expect"),
              "A page that never comes to rest is answered for all the same, and the reply says so: \(reply.text)")
        check(bench.hub.tabs[bench.chat.id]?.restless == true, "It counts as not at rest")
        page("done()")
        reply = await click()
        check(reply.text.contains("Done") && !reply.text.contains("still") && bench.hub.tabs[bench.chat.id]?.restless == false,
              "The next page starts afresh: \(reply.text)")
        // It says itself that it is busy: a little longer for that.
        page("window.slowly = () => { box.removeAttribute('aria-busy'); done() }; box.textContent = 'x'; box.setAttribute('aria-busy', 'true'); asked = Date.now() + 400")
        reply = await click()
        for _ in 0 ..< 2 where !reply.text.contains("Done") { reply = await click() }
        check(reply.text.contains("Done") && !reply.text.contains("Still busy"), "A page that says it is busy is looked at again until it is done: \(reply.text)")
        // A button that is disabled while it saves, by a clock of the page's own.
        page("const save = document.querySelector('button'); save.disabled = true; window.slowly = () => { save.disabled = false; done() }; asked = Date.now() + 200")
        reply = await click()
        for _ in 0 ..< 2 where !reply.text.contains("Done") { reply = await click() }
        check(reply.text.contains("Done") && !reply.text.contains("still"), "A button that goes disabled for as long as it saves is looked at again: \(reply.text)")
        check(BrowserHub.unnumbered(#"progressbar "Upload" 40%"#) == BrowserHub.unnumbered(#"progressbar "Upload" 45%"#), "A bar that moves on is the same bar")
        check(["Tab", "Shift+Tab", "ArrowDown", "Meta+a", "PageDown", "End"].allSatisfy(BrowserHub.moves)
              && !["Enter", "Escape", "Space", "a", "Meta+Enter", "Backspace"].contains(where: BrowserHub.moves), "Keys that only move need not change anything")

        // A page that talks to its server over a WebSocket, and shows something else at once.
        let socket = try WaitsSocket()
        defer { socket.stop() }
        server.put("/socket", title: "Socket", """
            <button onclick="out.textContent = 'Asking'; socket.send('ask')">Go</button><p id="out"></p><p id="line"></p>
            <script>const out = document.getElementById('out'), socket = new WebSocket('ws://127.0.0.1:\(socket.port)/');
            socket.onopen = () => { document.getElementById('line').textContent = 'Connected' }; socket.onmessage = (event) => { out.textContent = event.data }</script>
            """)
        let line = await bench.open("/socket")
        reply = await bench.send(.wait, BrowserArguments(text: "Connected", timeout: 10))
        check(reply.ok, "The page has its socket: \(reply.text)")
        reply = await bench.send(.click, BrowserArguments(ref: AnswersBench.ref(line, #"button "Go""#)))
        check(reply.text.contains("New text: Answered"), "What a server answers over a WebSocket is in the click's reply: \(reply.text)")

        // The page's own functions do as they did.
        server.put("/hooks", title: "Hooks", "<p>Hooks</p>")
        await bench.open("/hooks")
        guard let tab = bench.hub.tabs[bench.chat.id] else { fatalError("FAILED: the tab is there") }
        let kept = try await tab.evaluate("""
            const got = [];
            const id = setTimeout(function (a, b) { got.push(a + b, this === window) }, 1, 2, 3);
            const gone = setTimeout(() => got.push('cancelled'), 1); clearTimeout(gone); clearTimeout(undefined);
            setTimeout("window.fromText = 'text'", 1);
            await new Promise((done) => setTimeout(done, 60));
            const x = new XMLHttpRequest(); x.open('GET', '/quick', false); x.send();
            return [typeof id, ...got, window.fromText, x.status, (await fetch(new Request('/quick'))).status].join(' ');
            """, in: .page) as? String
        check(kept == "number 5 true text 200 200", "Timers and requests work for the page as they did: \(kept ?? "nil")")
    }

    /// `wait` and `wait_for` hear of a text or an element from the page itself, as it comes.
    static func waitsForWords(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/words", title: "Words", """
            <button onclick="setTimeout(flash, 700)">Go</button><p id="out"></p><p id="box" style="display:none"><a href="/after">Onward</a></p>
            <script>
            const out = document.getElementById('out'), box = document.getElementById('box');
            // Shows for a moment only: whoever looks now and then misses it more often than not.
            const flash = () => { out.textContent = 'Now or never'; setTimeout(() => { out.textContent = '' }, 90) };
            </script>
            """)
        bench.server.put("/after", title: "After", "<p id='p'></p><script>setTimeout(() => { document.getElementById('p').textContent = 'Arrived' }, 400)</script>")
        var opened = await bench.open("/words")
        guard let tab = bench.hub.tabs[bench.chat.id] else { fatalError("FAILED: the tab is there") }
        var seen = 0
        for _ in 0 ..< 6 {
            _ = try await tab.evaluate("setTimeout(flash, 400)", in: .page)
            if await bench.send(.wait, BrowserArguments(text: "Now or never", timeout: 3)).ok { seen += 1 }
        }
        check(seen >= 5, "wait is told of a text by the page, also of one that shows for a moment: \(seen) of 6")
        _ = try await tab.evaluate("setInterval(() => { out.dataset.time = Date.now() }, 5); setTimeout(() => { out.textContent = 'Beside the clock' }, 300)", in: .page)
        var reply = await bench.send(.wait, BrowserArguments(text: "beside the CLOCK", timeout: 10))
        check(reply.ok && reply.text.contains("The page shows the text"), "A page that changes all the time is waited on too: \(reply.text)")
        reply = await bench.send(.wait, BrowserArguments(text: "Never at all", timeout: 0.6))
        check(!reply.ok && reply.error == .timeout && reply.text.contains("does not show the text"), "A text that never comes runs out of time: \(reply.text)")

        // An element that is there and not shown yet.
        _ = try await tab.evaluate("box.style.display = 'block'", in: .page)
        opened = await bench.send(.snapshot).text
        let onward = AnswersBench.ref(opened, #"link "Onward""#)
        _ = try await tab.evaluate("box.style.display = 'none'; setTimeout(() => { box.style.display = 'block' }, 300)", in: .page)
        reply = await bench.send(.wait, BrowserArguments(ref: onward, timeout: 10))
        check(reply.ok && reply.text.contains("The page shows \(onward)"), "wait hears of an element that shows: \(reply.text)")
        _ = try await tab.evaluate("setTimeout(() => box.remove(), 200); box.style.display = 'none'", in: .page)
        reply = await bench.send(.wait, BrowserArguments(ref: onward, timeout: 10))
        check(reply.error == .staleRef, "One that goes for good ends the wait: \(reply.text)")

        // Another page comes in between, and its text and address are waited for as well.
        _ = try await tab.evaluate("setTimeout(() => { location.href = '/after' }, 200)", in: .page)
        reply = await bench.send(.wait, BrowserArguments(url: "/after", text: "Arrived", timeout: 10))
        check(reply.ok && reply.text.contains("Arrived"), "A wait goes on over to the next page: \(reply.text)")
        opened = await bench.open("/words")
        reply = await bench.send(.click, BrowserArguments(ref: AnswersBench.ref(opened, #"button "Go""#), waitFor: "Now or never"))
        check(reply.ok && reply.text.contains("The page shows the text \"Now or never\" (after"), "wait_for hears of it the same way: \(reply.text)")
    }

    /// The click's events, with the press shown beside them, and a scroll where nothing can scroll.
    static func waitsForHands(_ temp: URL) async throws {
        let server = try EngineServer()
        defer { server.stop() }
        server.put("/hands", title: "Hands", """
            <button id="go" style="margin:60px">Go</button><div id="log"></div>
            <script>
            window.log = []; window.wheels = 0;
            for (const kind of ['mousemove', 'mousedown', 'mouseup', 'click']) addEventListener(kind, (event) => log.push(kind + (event.isTrusted ? '' : '?')), true);
            // What a press begins is there before the button comes up, as a menu that opens on it needs.
            addEventListener('mousedown', () => Promise.resolve().then(() => log.push('pressed')));
            addEventListener('wheel', () => wheels++);
            </script>
            """)
        let tab = BrowserTab(chat: UUID(), project: temp.path, store: .nonPersistent())
        defer { tab.close() }
        let pointer = EnginePointer()
        tab.pointer = pointer
        try await tab.open(server.url("/hands"))
        for round in 1 ... 3 {
            pointer.events = []
            _ = try await tab.evaluate("log.length = 0", in: .page)
            await tab.click(at: try await enginePoint(tab, "#go"))
            let log = await engineValue(tab, "log.join(' ')")
            check(log.hasSuffix("mousedown pressed mouseup click") && !log.contains("?"),
                  "Click \(round) comes to the page in a hand's order, each part once the page has the one before: \(log)")
            check(pointer.events.count == 3 && pointer.events[0].hasPrefix("glide") && pointer.events[1...] == ["press", "rest"],
                  "The pointer glides there and shows the press: \(pointer.events)")
        }
        // The page fits: the wheel goes to it all the same, as a map would want, and nobody waits for it to move.
        func room() async -> Bool? {
            (try? await tab.evaluate(BrowserTab.roomScript, arguments: ["x": 200, "y": 300, "dx": 0, "dy": 300], in: BrowserTab.engineWorld)) as? Bool
        }
        let none = await room()
        check(none == false, "Nothing there has room to scroll")
        await tab.scroll(by: CGVector(dx: 0, dy: 300))
        check(await waitsFor(tab, "wheels > 0", "true"), "A page with nothing to scroll still gets the wheel")
        check(await engineValue(tab, "scrollY") == "0", "And does not move")
        _ = try await tab.evaluate("document.getElementById('log').innerHTML = '<div style=\"height:400px;overflow:auto\"><p style=\"height:2000px\">Long</p></div>'", in: .page)
        let some = await room()
        check(some == true, "A box under the point has")
        await tab.scroll(by: CGVector(dx: 0, dy: 300), at: CGPoint(x: 200, y: 300))
        check(await waitsFor(tab, "document.querySelector('#log > div').scrollTop > 0", "true"), "And is scrolled")
    }

    /// A long text goes in whole between its first characters and its last, and the page hears of it as of any entry.
    static func waitsForLongText(_ temp: URL) async throws {
        let long = String(repeating: "All work and no play makes a long text. ", count: 5) + "Čez cesto 🙂 gre."
        let parts = BrowserTab.typed(long)
        check(parts.count == 3 && parts[0] == .keys("All work and") && parts[2] == .keys("."), "Its first twelve characters and its last go by key: \(parts.count)")
        let whole = parts.map { switch $0 { case .keys(let some), .whole(let some): some } }.joined()
        check(whole == long && BrowserTab.typed("Short\ntext") == [.keys("Short\ntext")], "Nothing of it is lost, and a short text goes by key alone")
        check(BrowserTab.typed(String(repeating: "x", count: 40) + "\n" + String(repeating: "y", count: 40)).dropFirst(2).first == .keys("\n"),
              "A line break goes by key, wherever it is")
        check(BrowserTab.typed(String(repeating: "x", count: 1300)).count == 5, "A very long one goes in pieces, so that the person can step in")

        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/entry", title: "Entry", """
            <label>Line <input id="line"></label> <label>Secret <input id="secret" type="password"></label>
            <label>State <input id="state"></label> <label>Short <input id="short" maxlength="100"></label>
            <label>Area <textarea id="area" rows="5" cols="60"></textarea></label>
            <div id="rich" role="textbox" aria-label="Rich" contenteditable="true"></div>
            <div id="stern" role="textbox" aria-label="Stern" contenteditable="true"></div>
            <script>
            window.log = []; window.keys = 0;
            for (const kind of ['beforeinput', 'input', 'change']) {
              document.getElementById('line').addEventListener(kind, (event) => log.push(kind + (event.isTrusted ? '' : '?') + (event.inputType ? ':' + event.inputType : '')));
            }
            addEventListener('keydown', () => keys++, true);
            // As React keeps a field: it knows the value it set last, hears an input only when the value is another, and
            // writes its state back into the field.
            const field = document.getElementById('state'), own = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
            let known = '';
            Object.defineProperty(field, 'value', { configurable: true, get() { return own.get.call(this) }, set(value) { known = String(value); own.set.call(this, value) } });
            window.state = '';
            document.addEventListener('input', (event) => {
              if (event.target !== field || own.get.call(field) === known) return;
              state = known = own.get.call(field);
              Promise.resolve().then(() => { field.value = state });
            });
            // An editor that takes one character at a time.
            document.getElementById('stern').addEventListener('beforeinput', (event) => { if (event.data && Array.from(event.data).length > 1) event.preventDefault() });
            window.struck = ''; window.heard = [];
            for (const kind of ['keydown', 'beforeinput']) document.getElementById('stern').addEventListener(kind, (event) => heard.push(event.key || event.data || event.inputType), true);
            </script>
            """)
        let opened = await bench.open("/entry")
        guard let tab = bench.hub.tabs[bench.chat.id] else { fatalError("FAILED: the tab is there") }
        func fill(_ name: String, _ text: String) async -> BrowserReply {
            await bench.send(.fill, BrowserArguments(ref: AnswersBench.ref(opened, "textbox \"\(name)\""), text: text))
        }
        func held(_ id: String) async -> String { await engineValue(tab, "document.getElementById('\(id)').value") }

        var reply = await fill("Line", long)
        check(reply.ok && reply.text.contains("Filled") && !reply.text.contains("something else"), "A long text fills a one-line field: \(reply.text.prefix(200))")
        check(await held("line") == long, "And is all there, letters no key has and emoji too")
        let struck = Int(await engineValue(tab, "keys")) ?? 0
        check(struck >= 13 && struck < 40, "By a few keys, not by one for each character: \(struck)")
        _ = await bench.send(.press, BrowserArguments(key: "Tab"))
        let log = await engineValue(tab, "Array.from(new Set(log)).join(' ')"), count = Int(await engineValue(tab, "log.filter((each) => each === 'change').length")) ?? 0
        check(log == "beforeinput:insertText input:insertText change" && count == 1,
              "The page gets the events of a real entry, trusted ones, and one change as the field is left: \(log), \(count)")

        reply = await fill("State", long)
        check(await engineValue(tab, "state") == long, "A field that a framework keeps, as React does, has the text in its state")
        check(await held("state") == long && reply.ok && !reply.text.contains("something else"), "And shows it")
        reply = await fill("Secret", long)
        let secret = await bench.send(.snapshot)
        check(await held("secret") == long, "A password field takes it too")
        let shown = secret.text.components(separatedBy: "\n").first { $0.contains("textbox \"Secret\"") } ?? "none"
        check(reply.ok && !reply.text.contains("All work") && shown.contains("••••") && !shown.contains("All"), "And its text is shown nowhere: \(shown)")
        reply = await fill("Short", long)
        check(await held("short") == String(long.prefix(100)) && reply.text.contains("something else"), "A field keeps its own limit, and the reply says that it holds something else")

        let letter = "Dear Ada,\n\n" + long + "\nYours\n" + String(repeating: "P.S. ", count: 20)
        reply = await fill("Area", letter)
        check(await held("area") == letter, "A letter keeps its lines in a text area")
        reply = await fill("Rich", letter)
        check(await engineValue(tab, "document.getElementById('rich').innerText.split('\\n').map((line) => line.replace(/\\u00a0/g, ' ').trim()).filter(Boolean).join('|')")
              == letter.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "|"), "And in an editor: \(reply.text.prefix(120))")
        reply = await fill("Stern", long)
        let stern = await engineValue(tab, "document.getElementById('stern').innerText.replace(/\\u00a0/g, ' ')")
        let last = await engineValue(tab, "heard.slice(-12).join(' ')")
        check(stern == long, "An editor that takes no text whole gets it by key: \(stern.count) of \(long.count) characters, ending in \(stern.suffix(24).debugDescription); the last it heard: \(last); the reply: \(reply.text.prefix(120))")

        // Nothing there takes text: a page that listens to the keys themselves gets each one.
        _ = try await tab.evaluate("document.activeElement.blur(); addEventListener('keydown', (event) => { struck += event.key })", in: .page)
        let plain = String(repeating: "wasd", count: 20)
        _ = await bench.send(.type, BrowserArguments(text: plain))
        let heard = await engineValue(tab, "struck")
        check(heard == plain, "A page that listens to keys hears every one of a long text: \(heard)")
    }

    /// A page that stands still while it is typed into, for longer than keys usually take: the text is all there once the command
    /// is through, in its order and once.
    static func waitsForBusyPages(_ temp: URL) async throws {
        let long = String(repeating: "All work and no play makes a long text. ", count: 5) + "Čez cesto 🙂 gre."
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/busy", title: "Busy", """
            <div id="late" role="textbox" aria-label="Late" contenteditable="true"></div>
            <div id="slow" role="textbox" aria-label="Slow" contenteditable="true"></div>
            <div id="after" role="textbox" aria-label="After" contenteditable="true"></div>
            <div id="own" role="textbox" aria-label="Own" contenteditable="true"></div>
            <script>
            const hold = (time) => { const end = performance.now() + time; while (performance.now() < end) {} };
            const late = document.getElementById('late');
            late.addEventListener('beforeinput', (event) => { if (event.data && Array.from(event.data).length > 1) event.preventDefault() });
            // One key is in the page then, and those behind it wait in WebKit's queue, which a script passes.
            late.addEventListener('keydown', (event) => { if (late.innerText.includes('🙂')) hold(event.key === ' ' ? 2600 : 700) });
            document.getElementById('slow').addEventListener('beforeinput', (event) => { if (event.data && event.data.length > 20) hold(900) });
            // The first key there is the one that selects what the field holds.
            let first = true;
            document.getElementById('after').addEventListener('keydown', () => { if (first) { first = false; hold(2600) } });
            const own = document.getElementById('own');
            own.addEventListener('beforeinput', (event) => {
              if (event.inputType !== 'insertText') return;
              event.preventDefault(); own.textContent += event.data; getSelection().selectAllChildren(own); getSelection().collapseToEnd();
            });
            </script>
            """)
        let opened = await bench.open("/busy")
        guard let tab = bench.hub.tabs[bench.chat.id] else { fatalError("FAILED: the tab is there") }
        for (id, name, text, what) in [("after", "After", "abc🙂defČghi", "A page that stands still at the first key is waited for at the next ones all the same"),
                                       ("late", "Late", String(long.dropLast()), "One that stands still for seconds at a key has the rest of the text too, once it is typed"),
                                       ("slow", "Slow", long, "A page that takes its time over a text inserted whole has it once"),
                                       ("own", "Own", long, "And so has an editor that puts it in by itself")] {
            // As `fill` does it, but looked at as soon as the last key is said to be there: what a reply asks of the page takes time,
            // in which some more get through.
            let reply = await bench.send(.click, BrowserArguments(ref: AnswersBench.ref(opened, "textbox \"\(name)\"")))
            try await tab.press("Meta+a")
            await tab.type(text)
            let now = await engineValue(tab, "document.getElementById('\(id)').innerText.replace(/\\u00a0/g, ' ')")
            check(now == text && reply.ok, "\(what): \(now.count) of \(text.count) characters, ending in \(now.suffix(24).debugDescription)")
        }
    }

    /// A text that was guessed, on a page that has done its work and says something else: the wait ends, with what it says.
    static func waitsForGuesses(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/report", title: "Report", """
            <button id="make" onclick="make()">Make Report</button> <button disabled>Older</button><p id="out"></p><p id="more"></p>
            <script>
            const out = document.getElementById('out'), button = document.getElementById('make'), more = document.getElementById('more');
            // By a clock of the page's own, in steps, as a server tells of a long job.
            const steps = []; setInterval(() => { if (steps.length && Date.now() > steps[0][0]) steps.shift()[1]() }, 20);
            const at = (time, step) => steps.push([Date.now() + time, step]);
            window.make = () => {
              button.disabled = true; out.textContent = 'Making the report';
              at(2500, () => { out.textContent = 'Almost there' });
              at(3500, () => { button.disabled = false; out.textContent = 'Report ready: RPT-3141' });
            };
            </script>
            """)
        func make() async -> (reply: BrowserReply, tab: BrowserTab) {
            let opened = await bench.open("/report")
            guard let tab = bench.hub.tabs[bench.chat.id] else { fatalError("FAILED: the tab is there") }
            return (await bench.send(.click, BrowserArguments(ref: AnswersBench.ref(opened, #"button "Make Report""#))), tab)
        }
        var (reply, tab) = await make()
        check(reply.text.contains("Still busy"), "The click's reply says that the page is at work: \(reply.text)")
        reply = await bench.send(.wait, BrowserArguments(text: "Report generated", timeout: 60))
        check(!reply.ok && reply.error == .timeout && reply.text.contains("has finished what it was doing") && reply.text.contains("New text: Report ready: RPT-3141")
              && !reply.text.contains("Waited 60 seconds"), "A text guessed wrong is not waited for once the page has done its work, and the reply has what it says: \(reply.text)")
        // Asked again, the agent means it: the page is at rest, and the whole time is given.
        _ = try await tab.evaluate("at(1500, () => { more.textContent = 'Report generated' })", in: .page)
        reply = await bench.send(.wait, BrowserArguments(text: "Report generated", timeout: 30))
        check(reply.ok, "A second wait for it goes on, and gets what comes late: \(reply.text)")

        (reply, tab) = await make()
        reply = await bench.send(.wait, BrowserArguments(text: "Report ready", timeout: 30))
        check(reply.ok && reply.text.contains("RPT-3141"), "The right text is waited for through the steps of the work: \(reply.text)")
        // A page that was never at work, and changes all the same: the whole time.
        _ = try await tab.evaluate("at(200, () => { more.textContent = 'Something else' })", in: .page)
        reply = await bench.send(.wait, BrowserArguments(text: "Mail sent", timeout: 2.5))
        check(reply.error == .timeout && reply.text.contains("Waited 2.5 seconds") && reply.text.contains("Something else"),
              "On a page that was not at work the wait runs to its end: \(reply.text)")
        // A request that takes long is work as well, and one still on its way is no rest.
        bench.server.put("/export", EngineServer.Page(type: "application/json", body: "{}", delay: 4))
        _ = await bench.open("/report")
        _ = try await tab.evaluate("fetch('/export').then(() => { out.textContent = 'Exported 58 rows' }); more.textContent = 'Exporting'", in: .page)
        reply = await bench.send(.wait, BrowserArguments(text: "Export complete", timeout: 60))
        check(reply.text.contains("has finished what it was doing") && reply.text.contains("New text: Exported 58 rows"),
              "A long request is waited for to its end, and no longer: \(reply.text)")
        // wait_for of a click, the same.
        bench.hub.expecting = .seconds(60)
        let opened = await bench.open("/report")
        reply = await bench.send(.click, BrowserArguments(ref: AnswersBench.ref(opened, #"button "Make Report""#), waitFor: "Report generated"))
        check(reply.ok && reply.text.contains("RPT-3141") && reply.text.contains("nothing more changes"), "wait_for ends the same way: \(reply.text)")
    }
}
