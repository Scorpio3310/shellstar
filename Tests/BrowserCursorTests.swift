import AppKit
import SwiftUI
import QuartzCore

/// A stand-in for the page under the pointer: a flat colour.
private final class CursorPage: NSView {
    init(frame: NSRect, colour: NSColor) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = colour.cgColor
    }
    required init?(coder: NSCoder) { nil }
}

extension Tests {
    static func browserCursor(_ temp: URL) async throws {
        // Pictures of the pointer and the bar, for looking at the design, only when asked for.
        if let folder = ProcessInfo.processInfo.environment["SHELLSTAR_CURSOR_PICTURES"] {
            try await cursorPictures(URL(fileURLWithPath: folder), temp)
        }
        try await cursorPointer()
        try await cursorReducedMotion()
        try await cursorBar(temp)
    }

    // MARK: The pointer

    /// A window that is never shown, with a page and the pointer over it, as the pane has them.
    private static func cursorStage(_ colour: NSColor, size: CGSize = CGSize(width: 480, height: 320),
                                    appearance: NSAppearance? = nil) -> (NSWindow, CursorPage, AgentCursorView) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        let page = CursorPage(frame: NSRect(origin: .zero, size: size), colour: colour)
        let cursor = AgentCursorView(frame: page.bounds)
        cursor.autoresizingMask = [.width, .height]
        page.addSubview(cursor)
        window.contentView = page
        cursor.label = "Codex"
        cursor.reduceMotion = { false }
        return (window, page, cursor)
    }

    /// The colour at a point of a view, in its points from the top left, as it is drawn now.
    private static func cursorPixels(_ view: NSView) -> (CGPoint) -> NSColor {
        view.layoutSubtreeIfNeeded()
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        return { point in
            let x = min(max(Int(point.x * scale), 0), rep.pixelsWide - 1), y = min(max(Int(point.y * scale), 0), rep.pixelsHigh - 1)
            return rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) ?? .clear
        }
    }

    private static func cursorDistance(_ one: NSColor, _ other: NSColor) -> CGFloat {
        let a = one.usingColorSpace(.sRGB) ?? one, b = other.usingColorSpace(.sRGB) ?? other
        return max(abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent), abs(a.blueComponent - b.blueComponent))
    }

    /// How far the pixels around a tip get from the page's colour, at most, darker and lighter.
    private static func cursorContrast(_ pixels: (CGPoint) -> NSColor, tip: CGPoint, page: NSColor) -> (darker: CGFloat, lighter: CGFloat) {
        func light(_ colour: NSColor) -> CGFloat { (colour.redComponent + colour.greenComponent + colour.blueComponent) / 3 }
        let ground = light(page.usingColorSpace(.sRGB)!)
        var darker: CGFloat = 0, lighter: CGFloat = 0
        for y in stride(from: tip.y - 4, through: tip.y + 23, by: 0.5) {
            for x in stride(from: tip.x - 4, through: tip.x + 19, by: 0.5) {
                let value = light(pixels(CGPoint(x: x, y: y)))
                darker = max(darker, ground - value)
                lighter = max(lighter, value - ground)
            }
        }
        return (darker, lighter)
    }

    private static func cursorAccent(_ view: NSView) -> NSColor {
        var accent = NSColor.systemBlue
        view.effectiveAppearance.performAsCurrentDrawingAppearance { accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue }
        return accent
    }

    private static func cursorPointer() async throws {
        let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let (window, page, cursor) = cursorStage(white)
        defer { window.close() }
        cursor.idle = .milliseconds(500)
        let accent = cursorAccent(cursor)

        // A person's click on the page while the pointer is over it.
        check(cursor.hitTest(NSPoint(x: 100, y: 60)) == nil && page.hitTest(NSPoint(x: 100, y: 60)) === page && !cursor.isAccessibilityElement(),
              "The agent's pointer never takes a click: what is under it gets it")
        // A window sends a mouse-down to what its frame view's hit test finds. (A window that is never shown
        // drops the events themselves, so the routing is asked about directly.)
        let frame = window.contentView?.superview
        check(frame?.hitTest(page.convert(NSPoint(x: 100, y: 260), to: frame)) === page
              && frame?.hitTest(page.convert(NSPoint(x: 2, y: 2), to: frame)) === page,
              "A person's click anywhere on the page goes through the pointer's overlay to the page")
        check(cursor.isFlipped && cursor.layer != nil && cursor.clipsToBounds && cursor.layerContentsRedrawPolicy == .never,
              "The overlay is a flipped layer of its own that is never redrawn, and keeps what it shows inside the page")

        let before = cursorPixels(page)
        check(!cursor.showing && cursor.spot == nil && cursor.pointer.opacity == 0
              && cursorDistance(before(CGPoint(x: 104, y: 68)), white) < 0.02,
              "Before the agent acts there is no pointer on the page")

        // The first glide.
        let first = CGPoint(x: 100, y: 60)
        let clock = ContinuousClock()
        let took = await clock.measure { await cursor.glide(to: first) }
        let glide = cursor.pointer.animation(forKey: "glide") as? CAKeyframeAnimation
        let fade = cursor.pointer.animation(forKey: "fade") as? CABasicAnimation
        check(cursor.spot == first && cursor.pointer.position == first && cursor.showing && cursor.pointer.opacity == 1,
              "A glide ends at the target, in the page's points from the top left")
        check(glide != nil && fade?.toValue as? Float == 1 && fade?.fromValue as? Float == 0 && (glide?.duration ?? 0) >= 0.08
              && took >= .seconds(glide?.duration ?? 1) * 0.9 && took < .seconds(1),
              "The first glide fades in on its way, and returns when the pointer is there")
        if let path = glide?.path {
            var points: [CGPoint] = []
            path.applyWithBlock { element in
                let count = element.pointee.type == .addQuadCurveToPoint ? 2 : element.pointee.type == .closeSubpath ? 0 : 1
                for index in 0 ..< count { points.append(element.pointee.points[index]) }
            }
            let entry = points.first ?? .zero
            check(points.count == 3 && points.last == first && hypot(entry.x - first.x, entry.y - first.y) > 50
                  && hypot(entry.x - first.x, entry.y - first.y) < 60 && entry.x > first.x && entry.y > first.y,
                  "The first time it comes from a little way off, towards the middle of the page, along a slight curve")
        }
        check(glide?.timingFunction == AgentCursorView.glideTiming && glide?.calculationMode == .paced,
              "It eases in and out along the curve")

        // Where it is drawn, and that it reads on a white page. The accent colour is compared with a swatch of it
        // drawn the same way, since an off-screen picture is in the colour space of no particular display.
        let swatch = CALayer()
        swatch.frame = CGRect(x: 440, y: 10, width: 20, height: 20)
        swatch.backgroundColor = accent.cgColor
        page.layer?.addSublayer(swatch)
        let drawn = cursorPixels(page), paint = drawn(CGPoint(x: 450, y: 300))
        check(cursorDistance(paint, accent) < 0.3 && cursorDistance(drawn(CGPoint(x: first.x + 3.2, y: first.y + 5.1)), paint) < 0.04,
              "The arrow is drawn in the accent colour just below and to the right of the tip, so the overlay's origin is its top left")
        check(cursorDistance(drawn(CGPoint(x: first.x - 6, y: first.y - 6)), white) < 0.03
              && cursorDistance(drawn(CGPoint(x: first.x + 3, y: first.y - 8)), white) < 0.03
              && cursorDistance(drawn(CGPoint(x: first.x - 8, y: first.y + 10)), white) < 0.03,
              "Nothing is drawn above the tip or to its left, where the arrow does not reach")
        let onWhite = cursorContrast(drawn, tip: first, page: white)
        check(onWhite.darker > 0.45, "On a white page the pointer has a dark outline that stands out")
        let badge = CGPoint(x: first.x + AgentCursorView.badgeOffset.x + 3.5, y: first.y + AgentCursorView.badgeOffset.y + 9)
        check(cursorDistance(drawn(badge), paint) < 0.04 && cursor.badge.bounds.width > 40 && !cursor.badge.isHidden,
              "The harness's name is beside the pointer, below and to its right, in the accent colour")

        // A glide while it is up, and the durations.
        let second = CGPoint(x: 300, y: 200)
        let again = await clock.measure { await cursor.glide(to: second) }
        let next = cursor.pointer.animation(forKey: "glide") as? CAKeyframeAnimation
        var start = CGPoint.zero
        next?.path?.applyWithBlock { element in if element.pointee.type == .moveToPoint { start = element.pointee.points[0] } }
        let expected = AgentCursorView.duration(for: hypot(second.x - first.x, second.y - first.y))
        check(cursor.spot == second && start == first && abs((next?.duration ?? 0) - expected) < 0.001
              && again >= .seconds(expected) * 0.9 && again < .seconds(expected + 0.4),
              "The next glide starts where the pointer is and takes as long as its distance asks")
        check(AgentCursorView.duration(for: 0) == 0.08 && AgentCursorView.duration(for: 5) < 0.1
              && AgentCursorView.duration(for: 300) > AgentCursorView.duration(for: 100)
              && abs(AgentCursorView.duration(for: 900) - 0.25) < 1e-9 && abs(AgentCursorView.duration(for: 5000) - 0.25) < 1e-9,
              "A glide takes 80 ms for a hop and 250 ms across a page at most, longer the further it goes")
        let still = await clock.measure { await cursor.glide(to: second) }
        check(cursor.pointer.animation(forKey: "glide") == nil && still < .milliseconds(50), "A glide to where it already is returns at once")

        // A press.
        let pressed = await clock.measure { await cursor.press() }
        let squeeze = cursor.arrow.animation(forKey: "squeeze") as? CAKeyframeAnimation
        let ripple = cursor.ring.animation(forKey: "press") as? CAAnimationGroup
        check(cursor.presses == 1 && squeeze?.values?.contains { ($0 as? Double ?? 1) < 0.9 } == true
              && ripple?.animations?.compactMap(\.self).map { ($0 as? CABasicAnimation)?.keyPath } == ["transform.scale", "opacity"]
              && ripple?.animations?.allSatisfy { $0.duration == ripple?.duration } == true && (ripple?.duration ?? 0) >= 0.4
              && cursor.ring.position == second && cursor.ring.opacity == 0,
              "A press squeezes the arrow and spreads a ring from the tip, which is gone afterwards")
        check(pressed >= .milliseconds(45) && pressed < .milliseconds(300),
              "A press returns at the deepest point of the squeeze, 50 ms in, when the click is sent")

        // Typing.
        cursor.linger = .milliseconds(300)
        cursor.typing()
        check(cursor.keying && cursor.keys.opacity == 1 && cursor.keys.sublayers?.allSatisfy { $0.animation(forKey: "wave") != nil } == true,
              "Typing shows three dots by the name, in a wave")
        let marked = cursorPixels(page)
        check(cursorDistance(marked(CGPoint(x: second.x + cursor.keys.position.x - 9, y: second.y + cursor.keys.position.y)), paint) < 0.04,
              "The typing mark is drawn beside the name")
        check(await until(.seconds(3)) { !cursor.keying } && cursor.keys.opacity == 0
              && cursor.keys.sublayers?.allSatisfy { $0.animationKeys() == nil } == true && cursor.showing,
              "The dots go a moment after the last keys, and their wave stops with them, while the pointer stays")

        // Idle, rest, and coming back.
        try await Task.sleep(for: .milliseconds(300))
        await cursor.glide(to: CGPoint(x: 320, y: 210))
        try await Task.sleep(for: .milliseconds(300))
        check(cursor.showing, "Each command keeps the pointer up a while longer")
        check(await until(.seconds(3)) { !cursor.showing } && cursor.pointer.opacity == 0
              && (cursor.pointer.animation(forKey: "fade") as? CABasicAnimation)?.toValue as? Float == 0,
              "Without commands the pointer fades out")
        check(cursorDistance(cursorPixels(page)(CGPoint(x: 323.2, y: 215.1)), white) < 0.03, "A pointer that faded is not drawn")
        let rested = CGPoint(x: 320, y: 210)
        await cursor.glide(to: CGPoint(x: 60, y: 40))
        var back = CGPoint.zero
        (cursor.pointer.animation(forKey: "glide") as? CAKeyframeAnimation)?.path?.applyWithBlock { element in
            if element.pointee.type == .moveToPoint { back = element.pointee.points[0] }
        }
        check(cursor.showing && back == rested && (cursor.pointer.animation(forKey: "fade") as? CABasicAnimation)?.toValue as? Float == 1,
              "The next command fades it in where it rested, and it glides on from there")
        cursor.idle = .seconds(30)
        cursor.typing()
        cursor.rest()
        check(!cursor.keying && cursor.showing, "Rest ends the typing mark at once and leaves the pointer up for a while")
        cursor.idle = .milliseconds(200)
        cursor.rest()
        check(await until(.seconds(2)) { !cursor.showing }, "And then it fades")

        // The name.
        cursor.label = "A harness with a name much longer than any that oMLX knows of today"
        check(cursor.badge.bounds.width == AgentCursorView.badgeWidest, "A long name is cut short, not the page covered")
        cursor.label = ""
        check(cursor.badge.isHidden, "Without a name there is no badge")
        cursor.label = "Claude Code"
        check(!cursor.badge.isHidden && cursor.badge.bounds.width > 50 && cursor.badge.bounds.width < 110, "A name sets the badge's width")

        // Near the edges the name goes to the side where it fits.
        cursor.idle = .seconds(30)
        await cursor.glide(to: CGPoint(x: 470, y: 120))
        check(cursor.badge.position.x < 0 && cursor.badge.position.y > 0, "By the right edge the name is to the left of the pointer")
        await cursor.glide(to: CGPoint(x: 120, y: 315))
        check(cursor.badge.position.x > 0 && cursor.badge.position.y < 0, "By the bottom edge it is above the pointer")
        await cursor.glide(to: CGPoint(x: 40, y: 40))
        check(cursor.badge.position == AgentCursorView.badgeOffset, "Elsewhere it is below and to the right")
        // A glide that comes while another is under way: the later one wins, and the earlier one's end changes nothing.
        let earlier = Task { await cursor.glide(to: CGPoint(x: 400, y: 250)) }
        try await Task.sleep(for: .milliseconds(40))
        await cursor.glide(to: CGPoint(x: 40, y: 40))
        await earlier.value
        check(cursor.spot == CGPoint(x: 40, y: 40) && cursor.pointer.position == CGPoint(x: 40, y: 40) && cursor.showing,
              "When glides overlap the pointer ends where the last one goes")
        window.setContentSize(CGSize(width: 200, height: 320))
        check(cursor.frame.width == 200 && cursor.spot == CGPoint(x: 40, y: 40), "The overlay follows the page's size and keeps its place")

        // On a dark page.
        let black = NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1)
        let (night, nightPage, dark) = cursorStage(black, appearance: NSAppearance(named: .darkAqua))
        defer { night.close() }
        dark.reduceMotion = { true }
        await dark.glide(to: first)
        let onBlack = cursorContrast(cursorPixels(nightPage), tip: first, page: black)
        check(onBlack.lighter > 0.6, "On a dark page the pointer has a light rim that stands out")

        // Ink on the accent colours macOS offers.
        let dark10 = CGColor(gray: 0.1, alpha: 1)
        check(AgentCursorView.ink(on: .systemBlue) == .white && AgentCursorView.ink(on: .systemPurple) == .white
              && AgentCursorView.ink(on: .systemRed) == .white && AgentCursorView.ink(on: .systemGray) == .white
              && AgentCursorView.ink(on: NSColor(srgbRed: 1, green: 0.8, blue: 0, alpha: 1)) == dark10,
              "The name is white on the accent colours, and dark on yellow, where white would not read")
    }

    private static func cursorReducedMotion() async throws {
        let (window, _, cursor) = cursorStage(.white)
        defer { window.close() }
        cursor.reduceMotion = { true }
        cursor.idle = .seconds(30)
        let clock = ContinuousClock()
        let jump = await clock.measure { await cursor.glide(to: CGPoint(x: 400, y: 260)) }
        check(cursor.spot == CGPoint(x: 400, y: 260) && cursor.pointer.animation(forKey: "glide") == nil && jump < .milliseconds(60)
              && (cursor.pointer.animation(forKey: "fade") as? CABasicAnimation)?.fromValue as? Float == 0,
              "With Reduce Motion the pointer does not travel: it shows at the target with a fade")
        await cursor.glide(to: CGPoint(x: 40, y: 30))
        check(cursor.pointer.position == CGPoint(x: 40, y: 30) && cursor.pointer.animation(forKey: "glide") == nil
              && (cursor.pointer.animation(forKey: "fade") as? CABasicAnimation)?.fromValue as? Float == 0.2,
              "And a jump while it is up is a fade, not a movement")
        let pressed = await clock.measure { await cursor.press() }
        let ring = cursor.ring.animation(forKey: "press") as? CAKeyframeAnimation
        check(cursor.arrow.animation(forKey: "squeeze") == nil && ring?.keyPath == "opacity" && cursor.ring.transform.m11 == 1
              && pressed < .milliseconds(200),
              "A press is a ring that fades, at its full size, without a squeeze")
        cursor.typing()
        check(cursor.keying && cursor.keys.sublayers?.allSatisfy { $0.animationKeys() == nil && $0.opacity == 1 } == true
              && (cursor.keys.animation(forKey: "fade") as? CABasicAnimation)?.keyPath == "opacity",
              "Typing shows the dots still, with a fade")
    }

    // MARK: The bar

    /// The bar drawn off screen in a window of a width, over white or dark grey, with the width it ended up with
    /// and the height it asks for.
    private static func cursorStrip(_ strip: BrowserControlStrip, width: CGFloat, dark: Bool = false) async throws -> (NSBitmapImageRep, CGSize) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 30), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        defer { window.close() }
        // The tint is the system's accent colour in the app. Here it is fixed, so that the pixels do not depend on
        // the accent colour chosen on this Mac.
        let host = NSHostingView(rootView: strip.tint(Color(.sRGB, red: 0, green: 0.48, blue: 1)).background(dark ? Color(white: 0.12) : .white))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // The bar's task runs, and a dot that comes fades in.
        try await Task.sleep(for: .milliseconds(350))
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        window.effectiveAppearance.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        return (rep, CGSize(width: host.bounds.width, height: host.fittingSize.height))
    }

    private static func cursorBar(_ temp: URL) async throws {
        check(BrowserControlStrip.words(.agent, "Codex") == ("Codex is using the browser", "Take Over",
                                                             "Use the page yourself. Codex can still read it, but acts in it only after you hand it back.")
              && BrowserControlStrip.words(.user, "Codex") == ("You have the browser. Codex waits.", "Hand Back", "Let Codex use the browser again"),
              "The bar says who has the browser and offers the other one's turn")
        let now = Date()
        check(BrowserControlStrip.live(since: now.addingTimeInterval(-1), now: now) && !BrowserControlStrip.live(since: now.addingTimeInterval(-2.5), now: now)
              && !BrowserControlStrip.live(since: nil, now: now),
              "The live dot is for a step in the last two seconds")

        let folder = temp.appendingPathComponent("cursor-project")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let chat = OpenChat.still(folder: folder.path, model: "m", tool: "codex", phase: .running)
        let state = PickerState(store: Store(temp.appendingPathComponent("cursor-config")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in fatalError("Unexpected request to oMLX") }, services: inert)
        let hub = BrowserHub(persistent: false)
        let strip = BrowserControlStrip(hub: hub, chat: chat.id, harness: chat.harness.name)
        check(NSHostingView(rootView: BrowserControlBar(state: state, chat: chat)).fittingSize.height == 0
              && NSHostingView(rootView: strip).fittingSize.height == 0 && state.browsers.tabs.isEmpty,
              "A chat without a tab has no bar")

        _ = hub.tab(for: chat)
        defer { hub.close(chat.id) }
        func colour(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> NSColor { rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) ?? .clear }
        func vivid(_ colour: NSColor) -> CGFloat {
            max(colour.redComponent, colour.greenComponent, colour.blueComponent) - min(colour.redComponent, colour.greenComponent, colour.blueComponent)
        }
        /// The most colourful pixel in a band of points from the left, the full height of the bar.
        func vividest(_ rep: NSBitmapImageRep, _ from: CGFloat, _ to: CGFloat) -> CGFloat {
            let scale = CGFloat(rep.pixelsWide) / rep.size.width
            var most: CGFloat = 0
            for x in Int(from * scale) ..< Int(to * scale) { for y in 0 ..< rep.pixelsHigh { most = max(most, vivid(colour(rep, x, y))) } }
            return most
        }
        let (agent, agentSize) = try await cursorStrip(strip, width: 420)
        hub.takeOver(chat.id)
        let (person, personSize) = try await cursorStrip(strip, width: 420)
        hub.handBack(chat.id)
        let corner = colour(agent, 2, 2), plain = colour(person, 2, 2)
        check((28 ... 36).contains(agentSize.height) && (28 ... 36).contains(personSize.height),
              "The bar is one short row whoever has the browser")
        check(corner.blueComponent > corner.redComponent + 0.02 && cursorDistance(plain, .white) < 0.01,
              "While the agent has the browser the bar is tinted with the accent colour, and plain while the person has it")
        check(vividest(agent, 6, 26) > 0.5 && vividest(person, 6, 26) < 0.15,
              "It leads with the agent's arrowhead in the accent colour, or with the person's hand in grey")
        let (narrow, narrowSize) = try await cursorStrip(BrowserControlStrip(hub: hub, chat: chat.id, harness: "A harness with a long name"), width: 320)
        /// How many pixels in a band of points from the left are not the white under the bar.
        func inked(_ rep: NSBitmapImageRep, _ from: CGFloat, _ to: CGFloat) -> Int {
            let scale = CGFloat(rep.pixelsWide) / rep.size.width
            var count = 0
            for x in Int(from * scale) ..< Int(to * scale) { for y in 0 ..< rep.pixelsHigh where cursorDistance(colour(rep, x, y), .white) > 0.2 { count += 1 } }
            return count
        }
        check(narrowSize.width == 320 && vividest(narrow, 6, 26) > 0.5 && inked(narrow, 246, 318) > inked(agent, 346, 418) / 2
              && inked(agent, 346, 418) > 50,
              "At the narrowest pane the bar keeps to its width: the words give way, and the mark and the button stay whole")

        // The live dot, between the words and the button.
        let (busy, _) = try await cursorStrip(BrowserControlStrip(hub: hub, chat: chat.id, harness: chat.harness.name, stepped: Date()), width: 420)
        let (quiet, _) = try await cursorStrip(BrowserControlStrip(hub: hub, chat: chat.id, harness: chat.harness.name, stepped: Date().addingTimeInterval(-5)), width: 420)
        check(vividest(busy, 150, 330) > 0.4 && vividest(quiet, 150, 330) < 0.15,
              "A live dot in the accent colour shows after a step, and not long after it")

        BrowserControlStrip.act(.agent, hub, chat.id)
        check(hub.owner(of: chat.id) == .user, "Take Over gives the browser to the person")
        BrowserControlStrip.act(.agent, hub, chat.id)
        check(hub.owner(of: chat.id) == .user, "A second Take Over, drawn before the bar changed, does not hand it back")
        BrowserControlStrip.act(.user, hub, chat.id)
        check(hub.owner(of: chat.id) == .agent, "Hand Back gives it to the agent again")
    }

    // MARK: Pictures, for looking at the design

    /// The pointer over a light and a dark page, and the bar in both appearances, at twice their size.
    private static func cursorPictures(_ folder: URL, _ temp: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func write(_ view: NSView, _ name: String) throws {
            view.layoutSubtreeIfNeeded()
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.effectiveAppearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
            try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        }
        for (name, colour) in [("Light", NSColor.white), ("Dark", NSColor(srgbRed: 0.1, green: 0.1, blue: 0.11, alpha: 1)),
                               ("Blue", NSColor(srgbRed: 0.1, green: 0.4, blue: 0.95, alpha: 1))] {
            let (window, page, cursor) = cursorStage(colour, size: CGSize(width: 360, height: 220))
            defer { window.close() }
            cursor.idle = .seconds(30)
            cursor.reduceMotion = { true }
            await cursor.glide(to: CGPoint(x: 60, y: 50))
            cursor.typing()
            try write(page, "Cursor-" + name)
            cursor.ring.opacity = 1
            cursor.ring.position = CGPoint(x: 60, y: 50)
            try write(page, "Cursor-Press-" + name)
            cursor.ring.opacity = 0
            await cursor.glide(to: CGPoint(x: 350, y: 210))
            try write(page, "Cursor-Corner-" + name)
        }
        let folderPath = temp.appendingPathComponent("cursor-picture-project")
        try FileManager.default.createDirectory(at: folderPath, withIntermediateDirectories: true)
        let chat = OpenChat.still(folder: folderPath.path, model: "m", tool: "claude", phase: .running)
        let hub = BrowserHub(persistent: false)
        _ = hub.tab(for: chat)
        defer { hub.close(chat.id) }
        for (name, dark) in [("Light", false), ("Dark", true)] {
            for owner in [BrowserOwner.agent, .user] {
                if owner == .user { hub.takeOver(chat.id) } else { hub.handBack(chat.id) }
                let (bar, _) = try await cursorStrip(BrowserControlStrip(hub: hub, chat: chat.id, harness: chat.harness.name, stepped: Date()),
                                                     width: 460, dark: dark)
                try bar.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("Bar-\(owner.rawValue)-\(name).png"))
            }
        }
        let (narrow, _) = try await cursorStrip(BrowserControlStrip(hub: hub, chat: chat.id, harness: "A harness with a long name"), width: 320)
        try narrow.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("Bar-Narrow.png"))
    }
}
