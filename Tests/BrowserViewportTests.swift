import Foundation
import AppKit
import SwiftUI
import WebKit

// Page sizes: the sizes themselves, the tab's own window, the pane's stage, clicks at every scale, the agent's
// `resize`, and the menu.
extension Tests {
    static func browserViewport(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("viewport")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        viewportSizes()
        viewportPlacement()
        try await viewportParked(root)
        try await viewportStage(root)
        try await viewportClicks(root)
        try await viewportAgent(root)
        try await viewportMenu(root)
        try await viewportPane(root)
    }

    static func viewportNear(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) < 0.001 && abs(a.height - b.height) < 0.001 }

    /// Waits until something the page says is true, at most `limit`.
    static func viewportUntil(_ limit: Duration = .seconds(15), _ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), deadline = clock.now + limit
        while clock.now < deadline {
            if await done() { return true }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return await done()
    }

    /// The page in the checks: buttons at three corners and the middle, wherever the viewport ends, and a box that scrolls.
    static let viewportPage = """
        <!doctype html><html><head><meta charset="utf-8"><title>Sizes</title>
        <style>body { margin: 0; font: 15px -apple-system } button { position: fixed; width: 90px; height: 40px }
        #box { position: fixed; left: 6px; top: 56px; width: 90px; height: 80px; overflow: auto }</style></head><body>
        <button id="near" style="left: 6px; top: 6px">Near</button>
        <button id="middle" style="left: calc(50% - 45px); top: calc(50% - 20px)">Middle</button>
        <button id="far" style="right: 6px; bottom: 6px">Far</button>
        <button id="low" style="left: 6px; bottom: 6px">Low</button>
        <div id="box"><div style="height: 2000px">Tall</div></div>
        <script>
        window.clicks = [];
        addEventListener('click', e => window.clicks.push((e.target.id || e.target.tagName) + ':' + e.isTrusted), true);
        </script></body></html>
        """

    // MARK: The sizes

    private static func viewportSizes() {
        let phone = BrowserViewport(size: CGSize(width: 390, height: 844), device: "phone")
        check(BrowserViewport.named("phone") == phone && BrowserViewport.named(" PHONE ") == phone && BrowserViewport.named("Phone") == phone,
              "A device is found by its id, case and spaces aside")
        check(BrowserViewport.named("tablet landscape")?.device == "tablet-landscape" && BrowserViewport.named("Tablet, Landscape")?.device == "tablet-landscape"
              && BrowserViewport.named("Small Phone")?.device == "phone-small" && BrowserViewport.named("phone_large")?.device == "phone-large",
              "And by the menu's name for it, with spaces, commas or underscores")
        check(BrowserViewport.named("fit") == .fit && BrowserViewport.named("Fit to Pane") == .fit && BrowserViewport.named("phablet") == nil
              && BrowserViewport.named("") == nil,
              "fit is the pane's own size, and a name the browser does not know is nothing")
        check(BrowserViewport.sized(width: 390, height: 844) == phone && BrowserViewport.sized(width: 500, height: 700) == BrowserViewport(size: CGSize(width: 500, height: 700))
              && BrowserViewport.sized(width: 200, height: 4000) != nil && BrowserViewport.sized(width: 199, height: 800) == nil
              && BrowserViewport.sized(width: 800, height: 4001) == nil && BrowserViewport.sized(width: -390, height: 844) == nil,
              "A width and height of a device's are that device; each side is from 200 to 4000")
        check(phone.label == "Phone (390 × 844)" && BrowserViewport.sized(width: 500, height: 700)?.label == "500 × 700" && BrowserViewport.fit.label == "Fit to Pane",
              "A size reads as its device and numbers, its numbers, or Fit to Pane")
        check(phone.caption(scale: 0.74) == "Phone · 390 × 844 · 74 %" && phone.caption(scale: 1) == "Phone · 390 × 844"
              && phone.caption(scale: 0.998) == "Phone · 390 × 844 · 99 %" && BrowserViewport.sized(width: 500, height: 700)?.caption(scale: 0.5) == "500 × 700 · 50 %"
              && BrowserViewport.fit.caption(scale: 1) == "",
              "The caption names the size, and the share only when the page shows smaller")
        check(phone.rotated == BrowserViewport(size: CGSize(width: 844, height: 390)) && phone.rotated.rotated == phone
              && BrowserViewport.named("tablet")?.rotated.device == "tablet-landscape" && BrowserViewport.fit.rotated == .fit,
              "Rotate turns the size on its side, a tablet into the landscape one, and leaves Fit alone")
    }

    // MARK: Where the stage goes

    private static func viewportPlacement() {
        let phone = BrowserViewport.named("phone")!, line: CGFloat = 14
        let margin = BrowserPageContainer.margin, gap = BrowserPageContainer.gap
        let fit = BrowserPageContainer.placement(of: .fit, in: CGSize(width: 503, height: 640), caption: line)
        check(fit.stage == CGRect(x: 0, y: 0, width: 503, height: 640) && fit.scale == 1, "Fitting the pane, the stage is the pane")
        for room in [CGSize(width: 503, height: 640), CGSize(width: 320, height: 400), CGSize(width: 900, height: 700), CGSize(width: 2000, height: 1400),
                     CGSize(width: 700, height: 3000)] {
            for layout in [phone, BrowserViewport.named("tablet")!, BrowserViewport.named("desktop")!, BrowserViewport.sized(width: 300, height: 300)!] {
                let size = layout.size!
                let (stage, scale) = BrowserPageContainer.placement(of: layout, in: room, caption: line)
                let expected = min(1, (room.width - margin * 2) / size.width, (room.height - margin * 2 - gap - line) / size.height)
                check(abs(scale - expected) < 0.0001 && scale <= 1, "\(layout.label) in \(Int(room.width))×\(Int(room.height)) shows at \(scale), never larger than its pixels")
                check(abs(stage.width - size.width * scale) < 0.001 && abs(stage.height - size.height * scale) < 0.001,
                      "\(layout.label) in \(Int(room.width))×\(Int(room.height)) is made smaller evenly")
                check(abs(stage.midX - room.width / 2) <= 1 && abs((stage.minY + (stage.height + gap + line) / 2) - room.height / 2) <= 1
                      && stage.minX >= margin - 1 && stage.maxY + gap + line <= room.height - margin + 1,
                      "\(layout.label) in \(Int(room.width))×\(Int(room.height)) is in the middle with its caption, inside the margins")
            }
        }
    }

    // MARK: The tab's own window

    private static func viewportParked(_ root: URL) async throws {
        let tab = BrowserTab(chat: UUID(), project: root.path, store: .nonPersistent())
        defer { tab.close() }
        var changes = 0
        tab.changed = { changes += 1 }
        let window = tab.webView.window
        check(tab.layout == .fit && tab.webView.bounds.size == BrowserTab.standardSize && window?.isVisible == false,
              "A new tab fits its own window, which is never shown, at the standard size")
        tab.webView.loadHTMLString(viewportPage, baseURL: URL(string: "http://localhost:5173/")!)
        check(await until { tab.url != nil && !tab.loading }, "The page of the checks opens")
        let phone = BrowserViewport.named("phone")!
        changes = 0
        tab.resize(phone)
        check(tab.layout == phone && changes == 1 && tab.webView.window === window && window?.contentView?.bounds.size == CGSize(width: 390, height: 844)
              && tab.webView.bounds.size == CGSize(width: 390, height: 844),
              "Laid out at a phone's size away from the pane, the tab's own window takes that size, and the change is told")
        check(await viewportUntil { await engineValue(tab, "innerWidth + 'x' + innerHeight") == "390x844" }, "The page itself is 390 by 844 CSS pixels")
        // The page may have told of changes of its own while it was waited for. A size tells its change at once.
        let before = changes
        tab.resize(phone)
        check(changes == before, "The same size again changes nothing")
        let tablet = BrowserViewport.named("tablet")!
        tab.resize(tablet)
        check(tab.webView.bounds.size == CGSize(width: 820, height: 1180) && changes == before + 1, "Another size, another window size")
        tab.resize(.fit)
        check(tab.layout == .fit && tab.webView.bounds.size == BrowserTab.standardSize && window?.contentView?.bounds.size == BrowserTab.standardSize,
              "Fit again, it gets the size it had before")
        check(await viewportUntil { await engineValue(tab, "innerWidth") == "1280" }, "And the page lays itself out at it")

        // In a window of the person's at the pane's size, then a size of its own, then back in the tab's window.
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: .borderless, backing: .buffered, defer: true)
        host.isReleasedWhenClosed = false
        defer { host.close() }
        host.contentView?.addSubview(tab.webView)
        tab.webView.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        tab.resize(phone)
        check(tab.webView.window === host && tab.webView.frame.size == CGSize(width: 700, height: 500),
              "A window that is not the tab's and not the pane's keeps the web view as it is")
        tab.park()
        check(tab.webView.window === window && tab.webView.bounds.size == CGSize(width: 390, height: 844),
              "park honours the size the page is laid out at")
        tab.resize(.fit)
        check(tab.webView.bounds.size == CGSize(width: 700, height: 500), "Fit again away from the pane: the size the page last had while it fitted")
        host.contentView?.addSubview(tab.webView)
        tab.webView.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        tab.park()
        check(tab.webView.bounds.size == CGSize(width: 640, height: 480), "Parked while it fits, it keeps the size the person last saw, as before")
        tab.webView.removeFromSuperview()
        tab.resize(tablet)
        check(tab.webView.frame.size == CGSize(width: 820, height: 1180), "A web view nobody holds takes the size at once")
        await tab.click(at: CGPoint(x: 10, y: 10))
        check(tab.webView.window === window && tab.webView.bounds.size == CGSize(width: 820, height: 1180),
              "And goes back to the tab's window at that size before the agent's next click")
        tab.close()
        tab.resize(phone)
        check(tab.layout == tablet, "A closed tab takes no new size")
    }

    // MARK: The pane's stage

    /// A window that is never shown, with a page container of a size in it, as the pane has one.
    private static func viewportWindow(_ size: CGSize) -> (NSWindow, BrowserPageContainer) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: CGSize(width: 2400, height: 1600)), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(origin: .zero, size: CGSize(width: 2400, height: 1600)))
        window.contentView = content
        let container = BrowserPageContainer(frame: NSRect(x: 40, y: 30, width: size.width, height: size.height))
        content.addSubview(container)
        return (window, container)
    }

    private static func viewportStage(_ root: URL) async throws {
        let tab = BrowserTab(chat: UUID(), project: root.path, store: .nonPersistent())
        defer { tab.close() }
        let (window, container) = viewportWindow(CGSize(width: 503, height: 640))
        defer { container.release(); window.close() }
        container.show(tab, label: "Codex")
        let stage = container.stage
        check(tab.holder === container && tab.webView.superview === stage && stage.frame == container.bounds && stage.bounds == container.bounds
              && container.scale == 1 && container.caption.isHidden && container.layer?.backgroundColor == nil,
              "Fitting the pane, the stage fills the container at its own scale, with no caption and no backdrop")
        tab.resize(BrowserViewport.named("phone")!)
        let expected = BrowserPageContainer.placement(of: tab.layout, in: container.bounds.size, caption: container.caption.frame.height).scale
        check(viewportNear(stage.bounds.size, CGSize(width: 390, height: 844)) && abs(container.scale - expected) < 0.0001 && container.scale < 1
              && abs(stage.frame.width - 390 * container.scale) < 0.01 && abs(stage.frame.height - 844 * container.scale) < 0.01,
              "At a phone's size the stage is 390 by 844 CSS pixels, shown smaller evenly in a pane that is too small")
        check(tab.webView.frame == CGRect(x: 0, y: 0, width: 390, height: 844) && container.cursor?.frame == tab.webView.frame
              && tab.webView.bounds.size == CGSize(width: 390, height: 844),
              "The page and the pointer are the stage's size: points are CSS pixels")
        let percent = Int((container.scale * 100).rounded())
        check(!container.caption.isHidden && container.caption.stringValue == "Phone · 390 × 844 · \(percent) %"
              && container.caption.frame.maxY <= stage.frame.minY && container.layer?.backgroundColor != nil,
              "A caption under the page names its size and share, on a backdrop: \(container.caption.stringValue)")
        // What the person sees: the page's layer where the stage's frame is, so that what is drawn is where events go.
        // AppKit moves the layers when the window is next drawn.
        container.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        if let layer = tab.webView.layer, let base = container.layer {
            let shown = layer.convert(layer.bounds, to: base)
            check(abs(shown.width - stage.frame.width) < 0.5 && abs(shown.height - stage.frame.height) < 0.5
                  && abs(shown.minX - stage.frame.minX) < 0.5,
                  "The page is drawn smaller as the stage is, where its frame is: \(shown) and \(stage.frame)")
        }
        container.setFrameSize(CGSize(width: 1400, height: 1200))
        check(container.scale == 1 && stage.frame.size == CGSize(width: 390, height: 844) && container.caption.stringValue == "Phone · 390 × 844"
              && abs(stage.frame.midX - 700) <= 1,
              "In a pane with room the page shows at its own size, in the middle, never larger")
        container.setFrameSize(CGSize(width: 330, height: 420))
        check(container.scale < 0.5 && viewportNear(stage.bounds.size, CGSize(width: 390, height: 844)) && stage.frame.maxX <= container.bounds.width
              && stage.frame.minY >= 0, "A pane that shrinks makes the page smaller again, inside the pane: \(container.scale) \(stage.frame) \(stage.bounds)")
        check(await viewportUntil { await engineValue(tab, "innerWidth + 'x' + innerHeight") == "390x844" || tab.url == nil },
              "The web view's size is the layout's whatever the scale")
        tab.resize(.fit)
        check(stage.frame == container.bounds && viewportNear(stage.bounds.size, container.bounds.size) && container.scale == 1 && container.caption.isHidden
              && tab.webView.frame.size == container.bounds.size,
              "Back to Fit to Pane, the page fills the pane as before")
        tab.resize(BrowserViewport.named("desktop")!)
        container.release()
        check(tab.holder == nil && tab.webView.window !== window && tab.webView.bounds.size == CGSize(width: 1440, height: 900),
              "Let go, the tab's own window takes the page at its size")
        container.show(tab, label: "Codex")
        check(tab.webView.superview === stage && viewportNear(stage.bounds.size, CGSize(width: 1440, height: 900)), "Taken in again, the stage has the size")
        tab.resize(.fit)
    }

    // MARK: Clicks at every scale

    private static func viewportClicks(_ root: URL) async throws {
        let hub = BrowserHub(persistent: false)
        let chat = OpenChat.still(folder: root.path, model: large, tool: "codex", phase: .running, title: "Sizes")
        let tab = hub.tab(for: chat)
        defer { hub.close(chat.id) }
        let (window, container) = viewportWindow(CGSize(width: 503, height: 640))
        defer { container.release(); window.close() }
        container.show(tab, chat: chat, hub: hub, label: "Codex")
        // The pointer jumps, so that two dozen clicks do not wait for its glides.
        container.cursor?.reduceMotion = { true }
        tab.webView.loadHTMLString(viewportPage, baseURL: URL(string: "http://localhost:5173/")!)
        check(await until { tab.url != nil && !tab.loading }, "The page of the checks opens in the pane")
        let frameView = window.contentView!.superview!
        let stage = container.stage
        check(container.pickLayer.map { $0.superview === stage && stage.subviews.last === $0 && $0.frame == tab.webView.frame } == true
              && stage.subviews.dropLast().last === container.cursor,
              "The pick layer is on the stage over the pointer, of the page's size")

        let cases: [(BrowserViewport, CGSize)] = [
            (.fit, CGSize(width: 503, height: 640)),
            (BrowserViewport.named("phone")!, CGSize(width: 503, height: 640)),
            (BrowserViewport.named("phone")!, CGSize(width: 1000, height: 1100)),
            (BrowserViewport.named("tablet")!, CGSize(width: 503, height: 640)),
            (BrowserViewport.named("desktop")!, CGSize(width: 420, height: 380)),
            (BrowserViewport.sized(width: 300, height: 260)!, CGSize(width: 900, height: 700)),
        ]
        var scales: Set<Int> = []
        for (layout, room) in cases {
            container.setFrameSize(room)
            tab.resize(layout)
            let size = layout.size ?? room
            let words = "\(layout.label) in \(Int(room.width))×\(Int(room.height))"
            check(await viewportUntil { await engineValue(tab, "innerWidth + 'x' + innerHeight") == "\(Int(size.width))x\(Int(size.height))" },
                  "\(words): the page is laid out at its size")
            let scale = container.scale
            scales.insert(Int((scale * 100).rounded()))
            check(viewportNear(stage.bounds.size, size) && tab.webView.frame.size == size && abs(stage.frame.width - size.width * scale) < 0.01, "\(words): the stage shows at \(scale)")
            for id in ["near", "middle", "far", "low"] {
                let point = try await enginePoint(tab, "#" + id)
                // Where the element is in the window, worked out from the stage's place and scale alone.
                let inContainer = NSPoint(x: stage.frame.minX + point.x * scale, y: stage.frame.maxY - point.y * scale)
                let inWindow = container.convert(inContainer, to: nil)
                let converted = tab.webView.convert(point, to: nil)
                check(abs(converted.x - inWindow.x) < 0.5 && abs(converted.y - inWindow.y) < 0.5,
                      "\(words): the page's point of #\(id) converts to where the stage shows it")
                // The agent's click, through the engine, with the pointer gliding there first.
                _ = await engineValue(tab, "window.clicks = []")
                await tab.click(at: point)
                check(await engineValue(tab, "window.clicks.join(' ')") == "\(id):true", "\(words): the agent's click lands on #\(id)")
                if let cursor = container.cursor, let spot = cursor.spot {
                    let tip = cursor.convert(spot, to: nil)
                    check(abs(tip.x - inWindow.x) < 0.5 && abs(tip.y - inWindow.y) < 0.5, "\(words): the agent's pointer is shown on #\(id)")
                }
                // The person's click: what the window's hit test finds there gets the mouse.
                hub.handBack(chat.id)
                _ = await engineValue(tab, "window.clicks = []")
                let hit = frameView.hitTest(frameView.convert(inWindow, from: nil))
                check(hit.map { $0 === tab.webView || $0.isDescendant(of: tab.webView) } == true, "\(words): a person's click on #\(id) goes to the page")
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                    if type == .leftMouseDown { hit?.mouseDown(with: event) } else { hit?.mouseUp(with: event) }
                }
                check(await viewportUntil(.seconds(3)) { await engineValue(tab, "window.clicks.join(' ')") == "\(id):true" },
                      "\(words): the person's click lands on #\(id)")
                check(hub.owner(of: chat.id) == .user, "\(words): and hands the browser to the person")
                if let pick = container.pickLayer {
                    let there = pick.convert(inWindow, from: nil), y = pick.isFlipped ? there.y : pick.bounds.height - there.y
                    check(abs(there.x - point.x) < 0.5 && abs(y - point.y) < 0.5, "\(words): the pick layer reads #\(id) at the page's point")
                }
            }
        }
        check(scales.count >= 4 && scales.contains(100), "The clicks were tried at several scales: \(scales.sorted())")

        // Scrolling and pictures at a scale.
        hub.handBack(chat.id)
        container.setFrameSize(CGSize(width: 503, height: 640))
        tab.resize(BrowserViewport.named("phone")!)
        check(container.scale < 1, "The phone is shown smaller for the rest")
        let box = try await enginePoint(tab, "#box")
        await tab.scroll(by: CGVector(dx: 0, dy: 90), at: box)
        check(await engineValue(tab, "Math.round(document.querySelector('#box').scrollTop) + ' ' + Math.round(scrollY)") == "90 0",
              "A scroll at a point scrolls the box under it at that scale")
        let picture = try await tab.screenshot(full: false)
        check(BrowserHub.pixels(picture).map { $0.width == 390 && $0.height == 844 } == true,
              "A screenshot is of the page's CSS pixels, not of the smaller stage")
        check(hub.owner(of: chat.id) == .agent, "The engine's scroll and picture are not the person's doing")
        tab.resize(.fit)
    }

    // MARK: The agent's resize

    private static func viewportAgent(_ root: URL) async throws {
        let hub = BrowserHub(persistent: false)
        let chat = OpenChat.still(folder: root.path, model: large, tool: "codex", phase: .running, title: "Sizes")
        defer { hub.close(chat.id) }
        var serial = 0
        func send(_ arguments: BrowserArguments, client: String = "Codex", command: BrowserCommand = .resize) async -> BrowserReply {
            serial += 1
            return await hub.perform(BrowserRequest(id: serial, command: command, arguments: arguments, client: client), for: chat)
        }
        var steps: [String] { (hub.steps[chat.id] ?? []).map { ($0.ok ? "" : "! ") + $0.summary } }

        // Before any page.
        check(hub.tabs[chat.id] == nil, "The chat has no tab yet")
        var reply = await send(BrowserArguments(device: "phone"))
        check(reply.ok && reply.text == "The page is laid out at Phone (390 × 844) now. No page is open yet: open one with browser_open.",
              "resize before any page makes the tab and says so: \(reply.text)")
        check(hub.tabs[chat.id]?.layout == BrowserViewport.named("phone") && hub.shown.contains(chat.id) && steps == ["Resized to Phone (390 × 844)"],
              "The tab is laid out at the phone's size, the pane shows, and the step is in the list")
        reply = await send(BrowserArguments(device: "Phone"), client: "shellstar-browser")
        check(reply.ok && reply.text == "The page is laid out at Phone (390 × 844) already. No page is open yet: open one with shellstar-browser open."
              && steps.count == 1,
              "The same size again says so, in the command line's words, and leaves no step: \(reply.text)")
        reply = await send(BrowserArguments(), command: .status)
        check(reply.text.contains("The page is laid out at Phone (390 × 844), not the pane's size."), "status says the size: \(reply.text)")

        // With a page.
        let tab = hub.tabs[chat.id]!
        tab.webView.loadHTMLString(viewportPage, baseURL: URL(string: "http://localhost:5173/")!)
        check(await until { tab.url != nil && !tab.loading }, "A page opens")
        reply = await send(BrowserArguments(width: 500, height: 700))
        check(reply.ok && reply.text.hasPrefix("The page is laid out at 500 × 700 now.") && steps.last == "Resized to 500 × 700",
              "A width and height lay the page out at them: \(reply.text)")
        check(await engineValue(tab, "innerWidth + 'x' + innerHeight") == "500x700", "The page is 500 by 700 when the reply comes")
        reply = await send(BrowserArguments(device: "tablet landscape", width: 300, height: 300))
        check(reply.ok && reply.text.hasPrefix("The page is laid out at Tablet, Landscape (1180 × 820) now."),
              "A device goes before a width and height: \(reply.text)")
        reply = await send(BrowserArguments(width: 820, height: 1180))
        check(reply.ok && reply.text.hasPrefix("The page is laid out at Tablet (820 × 1180) now.") && steps.last == "Resized to Tablet (820 × 1180)",
              "A device's width and height are that device: \(reply.text)")
        reply = await send(BrowserArguments(), command: .status)
        check(reply.text.contains("The page is laid out at Tablet (820 × 1180), not the pane's size."), "status says the new size")
        reply = await send(BrowserArguments(device: "fit"))
        check(reply.ok && reply.text.hasPrefix("The page fits the pane again (1280 × 800).") && steps.last == "Fitted the page to the pane"
              && tab.layout == .fit,
              "fit goes back to the size the page had: \(reply.text)")
        reply = await send(BrowserArguments(), command: .status)
        check(!reply.text.contains("laid out at"), "status says nothing of the size while the page fits")
        reply = await send(BrowserArguments(device: "fit"))
        check(reply.ok && reply.text == "The page fits the pane already (1280 × 800)." && steps.last == "Fitted the page to the pane",
              "fit again says so: \(reply.text)")
        hub.shown.remove(chat.id)
        reply = await send(BrowserArguments(device: "fit"))
        check(reply.ok && reply.text == "The page fits the pane already: it takes the pane's size when the pane shows.",
              "With the pane hidden, fit names no size the person would not see: \(reply.text)")
        hub.shown.insert(chat.id)

        // Failures, in words a small model can act on.
        let devices = "Name a device: phone-small (375 × 667), phone (390 × 844), phone-large (430 × 932), tablet (820 × 1180), "
            + "tablet-landscape (1180 × 820), laptop (1280 × 800), desktop (1440 × 900); or give width and height in CSS pixels, "
            + "each from 200 to 4000; or fit for the pane's own size."
        let failures: [(BrowserArguments, String)] = [
            (BrowserArguments(device: "phablet"), "\"phablet\" is not a size the browser knows. " + devices),
            (BrowserArguments(), "Say what size to lay the page out at. " + devices),
            (BrowserArguments(height: 844), "Give both width and height, not one of them. " + devices),
            (BrowserArguments(width: 100, height: 844), "100 × 844 cannot be laid out: width and height are each from 200 to 4000 CSS pixels. " + devices),
            (BrowserArguments(width: 5000, height: 5000), "5000 × 5000 cannot be laid out: width and height are each from 200 to 4000 CSS pixels. " + devices),
        ]
        // Other names for a size, where they mean one: each is said.
        let taken: [(BrowserArguments, String, String)] = [
            (BrowserArguments(device: "iPhone 15"), "Took device \"iPhone 15\" as phone.\nThe page is laid out at Phone (390 × 844) now.", "390 × 844"),
            (BrowserArguments(device: "iphone-15-pro-max"), "Took device \"iphone-15-pro-max\" as phone-large.\n", "430 × 932"),
            (BrowserArguments(device: "mobile"), "Took device \"mobile\" as phone.\n", "390 × 844"),
            (BrowserArguments(device: "iPad landscape"), "Took device \"iPad landscape\" as tablet-landscape.\n", "1180 × 820"),
            (BrowserArguments(device: "375x667"), "Took device \"375x667\" as a width and height.\nThe page is laid out at Small Phone (375 × 667) now.", "375 × 667"),
            (BrowserArguments(width: 500), "The page is laid out at 500 × 667 now.", "500 × 667"),
            (BrowserArguments(device: "reset"), "Took device \"reset\" as fit.\nThe page fits the pane again", ""),
        ]
        for (arguments, words, size) in taken {
            reply = await send(arguments)
            check(reply.ok && reply.text.hasPrefix(words) && (tab.layout.size.map(BrowserViewport.numbers) ?? "") == size,
                  "A size by another name is taken, and said: \(reply.text)")
        }
        for (arguments, words) in failures {
            let before = steps.count
            reply = await send(arguments)
            check(!reply.ok && reply.error == .badRequest && reply.text == words && steps.count == before + 1 && steps.last == "! Could not change the page's size"
                  && tab.layout == .fit,
                  "A size the browser cannot use is refused in words that say what it can: \(reply.text)")
        }
        hub.takeOver(chat.id)
        reply = await send(BrowserArguments(device: "phone"))
        check(!reply.ok && reply.error == .userControl && tab.layout == .fit, "While the person has the browser the agent cannot change its size")
        hub.handBack(chat.id)
        hub.policy.enabled = false
        reply = await send(BrowserArguments(device: "phone"))
        check(!reply.ok && reply.error == .off, "Nor while the browser is off")
        hub.policy.enabled = true
        check(BrowserTool.all.contains { $0.command == .resize } && BrowserHub.changing.contains(.resize), "resize is a tool, and one that changes the page")
    }

    // MARK: The menu

    private static func viewportMenu(_ root: URL) async throws {
        let fit = BrowserViewportMenu.items(.fit)
        check(fit.map(\.title) == ["Fit to Pane", "Small Phone (375 × 667)", "Phone (390 × 844)", "Large Phone (430 × 932)", "Tablet (820 × 1180)",
                                   "Tablet, Landscape (1180 × 820)", "Laptop (1280 × 800)", "Desktop (1440 × 900)", "Custom Size…"],
              "The menu has Fit to Pane, the devices with their sizes and Custom Size…, and no Rotate while the page fits")
        check(fit.filter(\.checked).map(\.id) == ["fit"] && fit.filter(\.divided).map(\.id) == ["phone-small", "custom"],
              "A check mark on Fit to Pane, and lines before the devices and before Custom Size…")
        check(fit.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil }, "Every item's symbol is one the system has")
        let phone = BrowserViewportMenu.items(BrowserViewport.named("phone")!)
        check(phone.filter(\.checked).map(\.id) == ["phone"] && phone.last?.title == "Rotate" && phone.last?.action == .rotate,
              "At a phone's size, the phone has the check mark, and Rotate is offered")
        let own = BrowserViewportMenu.items(BrowserViewport.sized(width: 500, height: 700)!)
        check(own.filter(\.checked).map(\.id) == ["custom"] && own.last?.title == "Rotate", "A size of the person's own checks Custom Size…")

        let hub = BrowserHub(persistent: false)
        let chat = OpenChat.still(folder: root.path, model: large, tool: "codex", phase: .running, title: "Sizes")
        defer { hub.close(chat.id) }
        let tablet = phone.first { $0.id == "tablet" }!
        check(!BrowserViewportMenu.choose(tablet.action, hub: hub, chat: chat) && hub.tabs[chat.id]?.layout == BrowserViewport.named("tablet"),
              "Choosing a device lays the chat's tab out at it, made if the chat had none")
        BrowserViewportMenu.choose(.rotate, hub: hub, chat: chat)
        check(hub.tabs[chat.id]?.layout == BrowserViewport.named("tablet-landscape"), "Rotate turns the tablet on its side")
        BrowserViewportMenu.choose(.size(BrowserViewport.named("phone")!), hub: hub, chat: chat)
        BrowserViewportMenu.choose(.rotate, hub: hub, chat: chat)
        check(hub.tabs[chat.id]?.layout == BrowserViewport(size: CGSize(width: 844, height: 390)), "And a phone into a size of its own")
        check(BrowserViewportMenu.choose(.custom, hub: hub, chat: chat) && hub.tabs[chat.id]?.layout.size == CGSize(width: 844, height: 390),
              "Custom Size… asks first and changes nothing yet")
        check(hub.owner(of: chat.id) == .agent && (hub.steps[chat.id] ?? []).isEmpty, "The person's choice of size is not a step of the agent's, nor taking over")
        BrowserViewportMenu.choose(.size(.fit), hub: hub, chat: chat)
        check(hub.tabs[chat.id]?.layout == .fit, "Fit to Pane goes back")

        // Custom Size…
        let tab = hub.tabs[chat.id]!
        check(BrowserCustomSize.start(.fit, tab: tab) == BrowserTab.standardSize && BrowserCustomSize.start(BrowserViewport.named("phone")!, tab: tab) == CGSize(width: 390, height: 844)
              && BrowserCustomSize.start(.fit, tab: nil) == CGSize(width: 390, height: 844),
              "Custom Size… starts from the size the page has now")
        tab.webView.removeFromSuperview()
        tab.webView.setFrameSize(CGSize(width: 150, height: 5000))
        check(BrowserCustomSize.start(.fit, tab: tab) == CGSize(width: 200, height: 4000), "Within the limits")
        tab.park()
        check(BrowserCustomSize.size(width: 375, height: 600) == BrowserViewport.sized(width: 375, height: 600) && BrowserCustomSize.size(width: 199, height: 600) == nil
              && BrowserCustomSize.size(width: 4000, height: 4001) == nil && BrowserCustomSize.size(width: 375, height: 667)?.device == "phone-small",
              "It takes sizes from 200 to 4000 only, and a device's size is that device")
        var chosen: [BrowserViewport?] = []
        let popover = NSHostingView(rootView: BrowserCustomSize(start: CGSize(width: 390, height: 844)) { chosen.append($0) })
        check(popover.fittingSize.width >= 200 && popover.fittingSize.height > 80, "The popover lays itself out: \(popover.fittingSize)")
        _ = chosen
    }

    // MARK: In the pane

    private static func viewportPane(_ root: URL) async throws {
        let state = PickerState(store: Store(root.appendingPathComponent("config")), handoff: { _ in fatalError("Unexpected launch") },
                                chats: { _ in [] }, fetch: { _, _ in fatalError("Unexpected request") }, services: inert)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: root.path, model: large, tool: "codex", phase: .running, title: "Sizes")
        state.terminals.add(chat)
        state.show(chat)
        let hub = BrowserHub(persistent: false)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1001, height: 640), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let detail = NSHostingView(rootView: ChatDetail(state: state, chat: chat)
            .environment(\.terminalStandIn, AnyView(Color.gray))
            .environment(\.browserHub, hub))
        window.contentView = detail
        defer {
            hub.shown.removeAll()
            window.contentView = nil
            window.close()
            hub.close(chat.id)
            for each in state.terminals.chats { state.terminals.close(each) }
        }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let tab = hub.tab(for: chat)
        hub.shown.insert(chat.id)
        tab.webView.loadHTMLString(viewportPage, baseURL: URL(string: "http://localhost:5173/")!)
        check(await until { all(detail).contains { ($0 as? BrowserPageContainer)?.tab === tab } }, "The pane shows the page")
        let container = all(detail).compactMap { $0 as? BrowserPageContainer }.first!
        check(container.stage.frame == container.bounds && container.caption.isHidden, "Fitting the pane, the page is all the pane shows")
        let reply = await hub.perform(BrowserRequest(id: 1, command: .resize, arguments: BrowserArguments(device: "phone"), client: "Codex"), for: chat)
        check(reply.ok && viewportNear(container.stage.bounds.size, CGSize(width: 390, height: 844)) && container.scale < 1
              && container.caption.stringValue.hasPrefix("Phone · 390 × 844 · ") && container.stage.frame.maxX <= container.bounds.width,
              "The agent's resize lays the page out in the pane at once, smaller to fit: \(container.caption.stringValue)")
        check(await engineValue(tab, "innerWidth") == "390", "And the page is a phone's width when the reply comes")
        detail.layoutSubtreeIfNeeded()
        check(viewportNear(container.stage.bounds.size, CGSize(width: 390, height: 844)) && container.stage.frame.width < container.bounds.width,
              "SwiftUI laying the pane out again keeps the stage")
        BrowserViewportMenu.choose(.size(.fit), hub: hub, chat: chat)
        check(container.stage.frame == container.bounds && container.scale == 1 && container.caption.isHidden, "The person's Fit to Pane fills the pane again")
    }
}
