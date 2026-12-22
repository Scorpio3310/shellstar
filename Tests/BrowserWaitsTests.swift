import AppKit
import Foundation
import WebKit

// What the browser waits for, and what it does not: a page out of view that runs while the agent works in it, answers to
// a click that come in every way pages have, waits that end when the page changes, and long text.
extension Tests {
    static func browserWaits(_ temp: URL) async throws {
        try await waitsInView(temp)
        try await waitsForSteps(temp)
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
        await tab.attend()
        let there = await pace(tab)
        check(there.state == "visible" && there.frames >= 1, "With the agent at work it counts as in view, and has drawn itself by the time the agent looks: \(there)")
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
        check(BrowserHub.unnumbered(#"progressbar "Upload" 40%"#) == BrowserHub.unnumbered(#"progressbar "Upload" 45%"#), "A bar that moves on is the same bar")
        check(["Tab", "Shift+Tab", "ArrowDown", "Meta+a", "PageDown", "End"].allSatisfy(BrowserHub.moves)
              && !["Enter", "Escape", "Space", "a", "Meta+Enter", "Backspace"].contains(where: BrowserHub.moves), "Keys that only move need not change anything")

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
}
