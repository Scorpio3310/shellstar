import AppKit
import Foundation
import WebKit

// What the browser waits for, and what it does not: a page out of view that runs while the agent works in it, answers to
// a click that come in every way pages have, waits that end when the page changes, and long text.
extension Tests {
    static func browserWaits(_ temp: URL) async throws {
        try await waitsInView(temp)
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
}
