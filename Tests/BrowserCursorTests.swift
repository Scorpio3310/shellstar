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
        // Pictures of the pointer and the address, for looking at the design, only when asked for.
        if let folder = ProcessInfo.processInfo.environment["SHELLSTAR_CURSOR_PICTURES"] {
            try await cursorPictures(URL(fileURLWithPath: folder), temp)
        }
        cursorColour()
        try await cursorPointer()
        cursorMarkBalance()
        try await cursorReducedMotion()
        try await cursorTurn(temp)
        try await cursorGlow(temp)
    }

    /// The agent's colour is violet, whatever the harness, and coral only for a person whose accent is purple.
    private static func cursorColour() {
        /// A system colour's hue and saturation as an appearance draws it.
        func drawn(_ colour: NSColor, dark: Bool) -> NSColor {
            var rgb = colour
            NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance { rgb = colour.usingColorSpace(.sRGB) ?? colour }
            return rgb
        }
        func hues(_ colour: NSColor) -> String {
            [false, true].map { String(format: "%.3f", drawn(colour, dark: $0).hueComponent) }.joined(separator: " and ")
        }
        print("Hues, light and dark: purple \(hues(.systemPurple)), pink \(hues(.systemPink)), blue \(hues(.systemBlue)), indigo \(hues(.systemIndigo)); the accent here \(hues(.controlAccentColor))")
        for dark in [false, true] {
            check(AgentTint.clashes(with: drawn(.systemPurple, dark: dark)),
                  "A purple accent would meet the agent's violet, so the agent takes coral beside it" + (dark ? " in the dark" : ""))
            for (name, colour) in [("Blue", NSColor.systemBlue), ("Pink", .systemPink), ("Graphite", .systemGray), ("Red", .systemRed),
                                   ("Orange", .systemOrange), ("Yellow", .systemYellow), ("Green", .systemGreen)] {
                check(!AgentTint.clashes(with: drawn(colour, dark: dark)),
                      "\(name) as the accent leaves the agent its violet" + (dark ? " in the dark" : "") + ": hue \(drawn(colour, dark: dark).hueComponent)")
            }
        }
        // macOS's own accents as Settings shows them: Purple, and Blue, Pink and Graphite.
        let purple = NSColor(srgbRed: 0.584, green: 0.239, blue: 0.588, alpha: 1), blue = NSColor(srgbRed: 0, green: 0.478, blue: 1, alpha: 1)
        let pink = NSColor(srgbRed: 0.969, green: 0.310, blue: 0.620, alpha: 1), graphite = NSColor(srgbRed: 0.549, green: 0.549, blue: 0.549, alpha: 1)
        check(AgentTint.clashes(with: purple) && !AgentTint.clashes(with: blue) && !AgentTint.clashes(with: pink) && !AgentTint.clashes(with: graphite),
              "Only the Purple accent turns the agent coral")
        /// How white text stands out on a colour, as WCAG counts it.
        func contrast(_ colour: NSColor) -> CGFloat {
            let linear = [colour.redComponent, colour.greenComponent, colour.blueComponent].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 1.05 / (0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2] + 0.05)
        }
        for dark in [false, true] {
            let deep = drawn(AgentTint.deepNS, dark: dark)
            check(contrast(deep) >= 4.5, "Hand Back's white words stand out on the agent's deeper colour" + (dark ? " in the dark" : "") + ": \(contrast(deep)) to 1")
        }
        if !AgentTint.clashes(with: .controlAccentColor) {
            for dark in [false, true] {
                let tint = drawn(AgentTint.ns, dark: dark)
                check(tint.blueComponent > tint.redComponent && tint.redComponent > tint.greenComponent && tint.saturationComponent > 0.4,
                      "With this Mac's accent the agent's colour is violet" + (dark ? " in the dark" : "") + ": \(tint)")
            }
        }
    }

    /// The dart in the round marks sits by its weight, not by its box, so that it does not look pushed to the left.
    private static func cursorMarkBalance() {
        let box = AgentMark.dart().boundingBoxOfPath, weight = AgentMark.weight
        check(weight.x < box.midX - 0.8 && abs(weight.y - box.midY) < 0.5, "The dart's weight is left of its box's middle: \(weight) in \(box)")
        let rect = CGRect(x: 0, y: 0, width: 50, height: 56)
        let drawn = AgentMarkShape().path(in: rect).boundingRect
        check(drawn.midX > rect.midX + 3.5 && drawn.midX < rect.midX + 5.5 && abs(drawn.midY - rect.midY) < 0.6,
              "So its box sits a little right of the circle's middle: \(drawn) in \(rect)")
        check(drawn.height > 55.5 && drawn.height < 56.5, "It still fills the height it is given: \(drawn.height)")
        // The pause sign is drawn, not set as text, so that it sits in the very middle of a small round mark.
        let bars = PauseMarkShape().path(in: CGRect(x: 0, y: 0, width: 31, height: 40.5)).boundingRect
        check(abs(bars.midX - 15.5) < 0.01 && abs(bars.midY - 20.25) < 0.01 && abs(bars.height - 40.5) < 0.01 && abs(bars.width - 40.5 * PauseMarkShape.aspect) < 0.01,
              "The pause sign is centred in the box it is given, as tall as it: \(bars)")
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

    /// Swatches of colours in a page's corner, drawn as the pointer is: an off-screen picture is in the colour space of
    /// no particular display, so a colour drawn is compared with a swatch of it rather than with its components.
    private static func cursorSwatches(_ page: NSView, _ colours: [CGColor]) -> [NSColor] {
        for (index, colour) in colours.enumerated() {
            let swatch = CALayer()
            swatch.frame = CGRect(x: 4 + CGFloat(index) * 14, y: 4, width: 10, height: 10)
            swatch.backgroundColor = colour
            page.layer?.addSublayer(swatch)
        }
        let drawn = cursorPixels(page), height = page.bounds.height
        return colours.indices.map { drawn(CGPoint(x: 9 + CGFloat($0) * 14, y: height - 9)) }
    }

    /// The agent's colour as a view's appearance has it.
    private static func cursorTint(_ view: NSView) -> NSColor {
        var tint = NSColor.systemOrange
        view.effectiveAppearance.performAsCurrentDrawingAppearance { tint = AgentTint.ns.usingColorSpace(.sRGB) ?? .systemOrange }
        return tint
    }

    /// Whether the work is over before a sleep of `limit` that begins with it. On a busy Mac a clock counts the others' work
    /// too. Both sleeps wait for that alike, and which of them ends first stays what it is.
    private static func within(_ limit: Duration, _ work: @MainActor () async -> Void) async -> Bool {
        var late = false
        let sleep = Task { if (try? await Task.sleep(for: limit)) != nil { late = true } }
        defer { sleep.cancel() }
        await work()
        return !late
    }
    /// Whether the work returns without waiting for anything: nothing else had its turn on the main thread meanwhile.
    private static func atOnce(_ work: @MainActor () async -> Void) async -> Bool {
        var others = false
        let turn = Task { others = true }
        await work()
        let first = !others
        await turn.value
        return first
    }

    private static func cursorPointer() async throws {
        let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let (window, page, cursor) = cursorStage(white)
        defer { window.close() }
        cursor.idle = .milliseconds(500)
        let tint = cursorTint(cursor)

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
        var took = Duration.zero
        let soon = await within(.seconds(1)) { took = await clock.measure { await cursor.glide(to: first) } }
        let glide = cursor.glided
        let fade = cursor.pointer.animation(forKey: "fade") as? CABasicAnimation
        check(cursor.spot == first && cursor.pointer.position == first && cursor.showing && cursor.pointer.opacity == 1,
              "A glide ends at the target, in the page's points from the top left")
        check(glide != nil && fade?.toValue as? Float == 1 && fade?.fromValue as? Float == 0 && (glide?.duration ?? 0) >= 0.08
              && took >= .seconds(glide?.duration ?? 1) * 0.9 && soon,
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

        // Where it is drawn, and that it reads on a white page. The agent's colour is compared with a swatch of it
        // drawn the same way, since an off-screen picture is in the colour space of no particular display.
        let swatch = CALayer()
        swatch.frame = CGRect(x: 440, y: 10, width: 20, height: 20)
        swatch.backgroundColor = tint.cgColor
        page.layer?.addSublayer(swatch)
        let drawn = cursorPixels(page), paint = drawn(CGPoint(x: 450, y: 300))
        check(cursorDistance(paint, tint) < 0.3 && cursorDistance(drawn(CGPoint(x: first.x + 3.2, y: first.y + 5.1)), paint) < 0.04,
              "The arrow is drawn in the agent's colour just below and to the right of the tip, so the overlay's origin is its top left")
        check(cursorDistance(drawn(CGPoint(x: first.x - 6, y: first.y - 6)), white) < 0.03
              && cursorDistance(drawn(CGPoint(x: first.x + 3, y: first.y - 8)), white) < 0.03
              && cursorDistance(drawn(CGPoint(x: first.x - 8, y: first.y + 10)), white) < 0.03,
              "Nothing is drawn above the tip or to its left, where the arrow does not reach")
        let onWhite = cursorContrast(drawn, tip: first, page: white)
        check(onWhite.darker > 0.45, "On a white page the pointer has a dark outline that stands out")
        // The top of the mark's circle, above its dart.
        let badge = CGPoint(x: first.x + AgentCursorView.badgeOffset.x + AgentCursorView.emblemInset + AgentCursorView.emblemSize / 2,
                            y: first.y + AgentCursorView.badgeOffset.y + 5.5)
        check(cursorDistance(drawn(badge), paint) < 0.04 && cursor.badge.bounds.width > 40 && !cursor.badge.isHidden,
              "The harness's name is beside the pointer, below and to its right, after the agent's mark in its colour")

        // A glide while it is up, and the durations.
        let second = CGPoint(x: 300, y: 200)
        let expected = AgentCursorView.duration(for: hypot(second.x - first.x, second.y - first.y))
        // A glide starts where the pointer is seen, and returns by the clock: on a busy Mac its picture can be a hair short
        // of the target then. So the next is asked once the pointer is seen there.
        check(await until(.seconds(3)) { (cursor.pointer.presentation() ?? cursor.pointer).position == first }, "The pointer is seen at the target")
        var again = Duration.zero
        let prompt = await within(.seconds(expected + 0.4)) { again = await clock.measure { await cursor.glide(to: second) } }
        let next = cursor.glided
        var start = CGPoint.zero
        next?.path?.applyWithBlock { element in if element.pointee.type == .moveToPoint { start = element.pointee.points[0] } }
        check(cursor.spot == second && start == first && abs((next?.duration ?? 0) - expected) < 0.001
              && again >= .seconds(expected) * 0.9 && prompt,
              "The next glide starts where the pointer is and takes as long as its distance asks: from \(start) to \(cursor.spot ?? .zero) in \(next?.duration ?? 0), back after \(again) of \(expected) seconds, in time \(prompt)")
        check(AgentCursorView.duration(for: 0) == 0.08 && AgentCursorView.duration(for: 5) < 0.1
              && AgentCursorView.duration(for: 300) > AgentCursorView.duration(for: 100)
              && abs(AgentCursorView.duration(for: 900) - 0.25) < 1e-9 && abs(AgentCursorView.duration(for: 5000) - 0.25) < 1e-9,
              "A glide takes 80 ms for a hop and 250 ms across a page at most, longer the further it goes")
        // Between the fields of a form it takes half of that, and where nobody can see it no time at all.
        _ = await until(.seconds(3)) { (cursor.pointer.presentation() ?? cursor.pointer).position == second }
        await cursor.glide(to: first, brisk: true)
        check(abs((cursor.glided?.duration ?? 0) - expected / 2) < 0.001 && AgentCursorView.duration(for: 900, brisk: true) == AgentCursorView.duration(for: 900) / 2,
              "A brisk glide takes half the time: \(cursor.glided?.duration ?? 0) of \(expected)")
        cursor.inSight = { _ in false }
        let unseen = await atOnce { await cursor.glide(to: second) }
        check(unseen && cursor.spot == second && cursor.pointer.position == second && cursor.pointer.animation(forKey: "glide") == nil && cursor.showing,
              "Where nobody can see the page the pointer is there at once, for whoever looks next")
        check(!AgentCursorView.shows(nil) && !AgentCursorView.shows(window), "A window that is not on the screen is one nobody sees")
        cursor.inSight = { _ in true }
        let still = await atOnce { await cursor.glide(to: second) }
        check(cursor.pointer.animation(forKey: "glide") == nil && still, "A glide to where it already is returns at once")

        // A press.
        var pressed = Duration.zero
        let quick = await within(.milliseconds(300)) { pressed = await clock.measure { await cursor.press() } }
        let squeeze = cursor.arrow.animation(forKey: "squeeze") as? CAKeyframeAnimation
        let ripple = cursor.ring.animation(forKey: "press") as? CAAnimationGroup
        check(cursor.presses == 1 && squeeze?.values?.contains { ($0 as? Double ?? 1) < 0.9 } == true
              && ripple?.animations?.compactMap(\.self).map { ($0 as? CABasicAnimation)?.keyPath } == ["transform.scale", "opacity"]
              && ripple?.animations?.allSatisfy { $0.duration == ripple?.duration } == true && (ripple?.duration ?? 0) >= 0.4
              && cursor.ring.position == second && cursor.ring.opacity == 0,
              "A press squeezes the arrow and spreads a ring from the tip, which is gone afterwards")
        check(pressed >= .milliseconds(45) && quick,
              "A press returns at the deepest point of the squeeze, 50 ms in, when the click is sent")

        // Typing.
        cursor.linger = .milliseconds(300)
        cursor.typing()
        check(cursor.keying && cursor.keys.opacity == 1 && cursor.keys.sublayers?.allSatisfy { $0.animation(forKey: "wave") != nil } == true,
              "Typing shows three dots by the name, in a wave")
        let marked = cursorPixels(page), capsule = cursorSwatches(page, [AgentCursorView.capsuleFill])[0], dots = cursorTint(cursor)
        check(cursorDistance(marked(CGPoint(x: second.x + cursor.keys.position.x - 9, y: second.y + cursor.keys.position.y)), capsule) < 0.04
              && cursor.keys.sublayers?.allSatisfy { $0.backgroundColor.flatMap(NSColor.init(cgColor:)).map { cursorDistance($0, dots) < 0.01 } ?? false } == true,
              "The typing mark is drawn beside the name: a dark capsule with dots in the agent's colour")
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
        cursor.glided?.path?.applyWithBlock { element in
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
        // A long action in the middle of the view fits on neither side: it is moved along to end inside the view.
        cursor.say("Typing “a much longer line than the pane has room for”")
        await cursor.glide(to: CGPoint(x: cursor.bounds.width / 2 - 20, y: 40))
        let tip = cursor.bounds.width / 2 - 20, span = cursor.badge.bounds.width
        check(span > cursor.bounds.width / 2 && tip + cursor.badge.position.x + span <= cursor.bounds.width - 1
              && tip + cursor.badge.position.x >= 1,
              "A badge wider than the room on either side ends inside the view, not cut off by the page's edge")
        cursor.say(nil)
        await cursor.glide(to: CGPoint(x: 40, y: 40))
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

        try await cursorWords()
        try await cursorOutline()
    }

    /// What the agent does, after its name in the badge.
    private static func cursorWords() async throws {
        let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let (window, page, cursor) = cursorStage(white)
        defer { window.close() }
        cursor.idle = .seconds(30)
        cursor.afterwords = .milliseconds(150)
        cursor.label = "Codex"
        let named = cursor.badge.bounds.width
        await cursor.glide(to: CGPoint(x: 60, y: 50))
        cursor.say("Clicking “Place Order”")
        let grow = cursor.badge.animation(forKey: "grow") as? CABasicAnimation
        check(cursor.caption == "Clicking “Place Order”" && cursor.badge.bounds.width > named + 80
              && cursor.badge.bounds.height == AgentCursorView.badgeHeight && (grow?.duration ?? 0) > 0.1,
              "What the agent does goes after its name, and the badge grows to it")
        let swatches = cursorSwatches(page, [cursorTint(cursor).cgColor, AgentCursorView.capsuleFill])
        let drawn = cursorPixels(page)
        let corner = CGPoint(x: 60 + AgentCursorView.badgeOffset.x, y: 50 + AgentCursorView.badgeOffset.y)
        // Above the words, where only the capsule is: by the name, and past the thin line by the action.
        let action = drawn(CGPoint(x: corner.x + named + 3, y: corner.y + 3))
        let name = drawn(CGPoint(x: corner.x + AgentCursorView.nameInset.0 - 2, y: corner.y + 3))
        let emblem = drawn(CGPoint(x: corner.x + AgentCursorView.emblemInset + AgentCursorView.emblemSize / 2, y: corner.y + 5.5))
        check(cursorDistance(action, swatches[1]) < 0.05 && cursorDistance(name, swatches[1]) < 0.05 && cursorDistance(emblem, swatches[0]) < 0.05
              && cursor.badge.borderWidth == 0.5 && (cursor.badge.borderColor?.alpha ?? 1) < 0.3,
              "The name and the action are in one dark capsule with a hairline, after the agent's mark in its colour")
        let quoted = AgentCursorView.styled("Clicking “Place Order”"), plain = AgentCursorView.styled("Reading the page")
        func font(_ text: NSAttributedString, _ at: Int) -> NSFont? { text.attribute(.font, at: at, effectiveRange: nil) as? NSFont }
        func alpha(_ text: NSAttributedString, _ at: Int) -> CGFloat {
            (text.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor)?.alphaComponent ?? 0
        }
        check(quoted.string == "Clicking Place Order" && font(quoted, 0) == AgentCursorView.quietFont && alpha(quoted, 0) < 0.7
              && font(quoted, 9) == AgentCursorView.font && alpha(quoted, 9) == 1
              && plain.string == "Reading the page" && font(plain, 0) == AgentCursorView.quietFont && alpha(plain, 0) == 1,
              "The badge shows the verb quieter and the element in bold without its quotes, and words with nothing quoted whole")
        let two = AgentCursorView.styled("Choosing “Blue” in “Colour”"), lone = AgentCursorView.styled("Typing “x")
        check(two.string == "Choosing Blue in Colour" && font(two, 9) == AgentCursorView.font && font(two, 14) == AgentCursorView.quietFont
              && alpha(two, 14) < 0.7 && font(two, 17) == AgentCursorView.font && alpha(two, 17) == 1
              && lone.string == "Typing “x" && font(lone, 0) == AgentCursorView.quietFont && alpha(lone, 0) == 1,
              "Each quoted part is bold and the words between them quiet; a quote that is never closed is shown as it is")
        let wide = cursor.badge.bounds.width
        cursor.say("Clicking “Place Order”")
        check(cursor.badge.bounds.width == wide && cursor.caption == "Clicking “Place Order”", "The same words again change nothing")
        cursor.say("A sentence much longer than any badge should ever carry across the page the agent works in")
        check(cursor.badge.bounds.width <= named + AgentCursorView.captionWidest + 0.5, "Long words are cut short, not the page covered")
        cursor.say(nil)
        check(!cursor.caption.isEmpty, "When a command ends its words stay a moment, for the next command's to take their place")
        check(await until(.seconds(2)) { cursor.caption.isEmpty } && abs(cursor.badge.bounds.width - named) < 0.5,
              "Then the badge is the name alone again")
        cursor.say("Typing “hello”")
        cursor.typing()
        check(cursor.keying && cursor.keys.opacity == 0, "A badge that says what is typed shows no typing dots")
        cursor.say(nil)
        cursor.rest()
        let (other, _, still) = cursorStage(white)
        defer { other.close() }
        still.reduceMotion = { true }
        await still.glide(to: CGPoint(x: 60, y: 50))
        still.say("Reading the page")
        check(still.badge.animation(forKey: "grow") == nil && still.badge.bounds.width > named + 40,
              "With Reduce Motion the badge takes its width at once")
    }

    /// The outline round the element the agent acts on.
    private static func cursorOutline() async throws {
        let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let (window, page, cursor) = cursorStage(white)
        defer { window.close() }
        cursor.idle = .seconds(30)
        let box = CGRect(x: 100, y: 80, width: 120, height: 32)
        cursor.mark(box, corner: 8)
        await cursor.glide(to: CGPoint(x: box.midX, y: box.midY))
        let path = cursor.outline.path?.boundingBoxOfPath ?? .zero
        check(cursor.marked == box && cursor.outline.opacity == 1 && cursor.outline.lineWidth == AgentCursorView.outlineWidth
              && path == box.insetBy(dx: -AgentCursorView.outlineGap, dy: -AgentCursorView.outlineGap),
              "The element the agent acts on is outlined 4 points outside its box, in a 2-point line")
        let tint = cursorSwatches(page, [cursorTint(cursor).cgColor])[0]
        let drawn = cursorPixels(page)
        check(cursorDistance(drawn(CGPoint(x: box.midX + 30, y: box.minY - 4)), tint) < 0.15
              && cursorDistance(drawn(CGPoint(x: box.midX + 30, y: box.minY + 12)), white) < 0.02,
              "The outline is in the agent's colour, apart from the element, which it leaves as it is")
        let corner = drawn(CGPoint(x: box.minX - 3.5, y: box.minY - 3.5))
        check(cursorDistance(corner, tint) > 0.2, "It is rounded as the element is, plus its gap")
        await cursor.glide(to: CGPoint(x: box.maxX - 4, y: box.minY + 2))
        check(cursor.marked == box, "Moving within the element keeps the outline")
        // A click that puts a message above the element moves it down: the outline goes with it, the pointer stays.
        let tip = cursor.pointer.position, lower = box.offsetBy(dx: 0, dy: 40)
        cursor.follow(lower)
        check(cursor.marked == lower && cursor.outline.opacity == 1 && cursor.pointer.position == tip
              && cursor.outline.path?.boundingBoxOfPath == lower.insetBy(dx: -AgentCursorView.outlineGap, dy: -AgentCursorView.outlineGap)
              && cursor.outline.animation(forKey: "follow") != nil,
              "When the element moves the outline glides to its new box, and the pointer stays where it pressed")
        cursor.follow(lower.offsetBy(dx: 0.2, dy: 0))
        check(cursor.marked == lower, "Less than half a point is no move")
        cursor.follow(nil)
        check(cursor.marked == nil && cursor.outline.opacity == 0, "When the element is gone the outline goes")
        cursor.follow(box)
        check(cursor.marked == nil, "With no outline there is nothing to follow")
        cursor.mark(box, corner: 8)
        await cursor.glide(to: CGPoint(x: 400, y: 280))
        check(cursor.marked == nil && cursor.outline.opacity == 0, "Gliding away from the element takes it away")
        cursor.mark(box, corner: nil)
        cursor.magnify = 2
        check(cursor.outline.lineWidth == 4 && cursor.outline.path?.boundingBoxOfPath == box.insetBy(dx: -8, dy: -8),
              "On a page shown at half its size the outline keeps its line and gap on screen")
        cursor.magnify = 1
        cursor.mark(nil, corner: nil)
        check(cursor.marked == nil && cursor.outline.opacity == 0, "Nil takes the outline away")
        cursor.mark(box, corner: 4)
        cursor.say("Typing in “Address”")
        await cursor.glide(to: CGPoint(x: box.midX, y: box.midY))
        cursor.hide()
        let fade = cursor.pointer.animation(forKey: "fade") as? CABasicAnimation
        check(!cursor.showing && cursor.pointer.opacity == 0 && cursor.marked == nil && cursor.outline.opacity == 0
              && (fade?.duration ?? 1) <= 0.15 && fade?.toValue as? Float == 0,
              "Hide takes the pointer and its outline away at once, as when the person takes over")
    }

    private static func cursorReducedMotion() async throws {
        let (window, _, cursor) = cursorStage(.white)
        defer { window.close() }
        cursor.reduceMotion = { true }
        cursor.idle = .seconds(30)
        let jump = await atOnce { await cursor.glide(to: CGPoint(x: 400, y: 260)) }
        check(cursor.spot == CGPoint(x: 400, y: 260) && cursor.pointer.animation(forKey: "glide") == nil && jump
              && (cursor.pointer.animation(forKey: "fade") as? CABasicAnimation)?.fromValue as? Float == 0,
              "With Reduce Motion the pointer does not travel: it shows at the target with a fade")
        await cursor.glide(to: CGPoint(x: 40, y: 30))
        check(cursor.pointer.position == CGPoint(x: 40, y: 30) && cursor.pointer.animation(forKey: "glide") == nil
              && (cursor.pointer.animation(forKey: "fade") as? CABasicAnimation)?.fromValue as? Float == 0.2,
              "And a jump while it is up is a fade, not a movement")
        let pressed = await within(.milliseconds(200)) { await cursor.press() }
        let ring = cursor.ring.animation(forKey: "press") as? CAKeyframeAnimation
        check(cursor.arrow.animation(forKey: "squeeze") == nil && ring?.keyPath == "opacity" && cursor.ring.transform.m11 == 1
              && pressed,
              "A press is a ring that fades, at its full size, without a squeeze")
        cursor.typing()
        check(cursor.keying && cursor.keys.sublayers?.allSatisfy { $0.animationKeys() == nil && $0.opacity == 1 } == true
              && (cursor.keys.animation(forKey: "fade") as? CABasicAnimation)?.keyPath == "opacity",
              "Typing shows the dots still, with a fade")
    }

    // MARK: Who has the browser, in the address

    /// The address capsule drawn off screen in a window of a width, over white or dark grey, its glass painted as the
    /// pictures paint it. The tint is a fixed blue there, so that what is drawn in the agent's colour cannot be the accent.
    private static func cursorAddress(_ hub: BrowserHub, _ chat: OpenChat, width: CGFloat = 420, dark: Bool = false, stepped: Date? = nil,
                                      still: Bool = false) async throws -> NSBitmapImageRep {
        let latest = stepped ?? hub.steps[chat.id]?.last?.time
        let turn = BrowserTurnShown.of(hub, chat, live: BrowserTurn.live(since: latest))
        let box = Group {
            if still, let turn {
                // The mark as Reduce Motion draws it, where the address has it.
                HStack(spacing: 0) {
                    BrowserTurnOrb(mode: turn.mode, size: BrowserTurnMark.orb, turning: false).frame(width: BrowserTurnMark.side, height: BrowserTurnMark.side)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, BrowserAddressBox.inset).frame(height: BrowserToolbar.button.height)
            } else {
                BrowserAddressBox(page: BrowserPageWatch(), chat: chat.id, turn: turn, compact: false, hub: hub, go: { _ in }, submit: { _ in })
            }
        }
            .padding(4)
            .environment(\.browserPaintsGlass, true)
            .tint(Color(.sRGB, red: 0, green: 0.48, blue: 1))
            .background(dark ? Color(white: 0.12) : .white)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 38), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        defer { window.close() }
        let host = NSHostingView(rootView: box)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // A ring that comes fades in.
        try await Task.sleep(for: .milliseconds(350))
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        window.effectiveAppearance.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        return rep
    }

    private static func cursorTurn(_ temp: URL) async throws {
        let takeOver = "Use the page yourself. Codex can still read it, but acts in it only after you hand it back."
        check(BrowserTurn.words(.driving, "Codex") == ("Codex is driving this tab", "", "Take Over", takeOver)
              && BrowserTurn.words(.waiting, "Codex") == ("Codex has the browser", "waiting for its next step", "Take Over", takeOver)
              && BrowserTurn.words(.person, "Codex") == ("You have the browser", "Codex waits", "Hand Back", "Let Codex use the browser again"),
              "The words say who has the browser and offer the other one's turn")
        let away = BrowserTurn.Mode.away(verb: "typing", title: "Checkout", tab: "t2")
        check(BrowserTurn.words(away, "Codex").text == "Codex is typing in Checkout"
              && BrowserTurn.words(.away(verb: nil, title: "Checkout", tab: "t2"), "Codex").text == "Codex is working in Checkout"
              && BrowserTurn.spoken(away, "Codex") == "Codex is typing in Checkout, tab t2",
              "While another tab shows, the words say what the agent does in its tab, by the tab's title; VoiceOver names the tab too")
        let idle = BrowserTurn.words(.away(verb: nil, title: "Checkout", tab: "t2", working: false), "Codex")
        check(idle.text == "Codex has the browser" && idle.aside == "waiting in Checkout",
              "While another tab shows and the agent does nothing in its own, the words say it waits there, not that it works")
        check(BrowserTurn.words(.paused, "Codex") == ("Codex paused", "until you choose", "Take Over", takeOver)
              && BrowserTurn.spoken(.paused, "Codex") == "Codex paused, until you choose",
              "While the person chooses, the words say that the agent paused")
        check(BrowserTurn.announcement(.user, "Codex") == "You have the browser"
              && BrowserTurn.announcement(.agent, "Codex") == "Codex has the browser",
              "VoiceOver hears who has the browser when it changes hands")
        check(BrowserTurn.heading(.waiting, "Codex") == ("Codex has the browser", "Waiting for its next step")
              && BrowserTurn.heading(.driving, "Codex") == ("Codex is driving this tab", "")
              && BrowserTurn.heading(away, "Codex") == ("Codex is typing in Checkout", "")
              && BrowserTurn.heading(.person, "Codex") == ("You have the browser", "Codex waits")
              && BrowserTurn.heading(.paused, "Codex") == ("Codex paused", "Until you choose")
              && BrowserTurn.heading(.wroteBack, "Codex") == ("Codex has the browser again", "You wrote in the chat"),
              "The popover says the same in a heading and a line under it, which starts with a capital")
        check(BrowserTurn.Mode.driving.busy && away.busy && !BrowserTurn.Mode.away(verb: nil, title: "Checkout", tab: "t2", working: false).busy
              && !BrowserTurn.Mode.waiting.busy && !BrowserTurn.Mode.paused.busy && !BrowserTurn.Mode.person.busy && !BrowserTurn.Mode.wroteBack.busy,
              "A ring turns round the mark while the agent drives, or works in its tab behind another; not while it waits, pauses, or the person has the browser")
        check(BrowserTurn.symbol(.agent) == "hand.raised" && BrowserTurn.symbol(.user) == "arrow.uturn.left",
              "Take Over has a raised hand, Hand Back a turn back")
        let now = Date()
        check(BrowserTurn.live(since: now.addingTimeInterval(-1), now: now) && !BrowserTurn.live(since: now.addingTimeInterval(-2.5), now: now)
              && !BrowserTurn.live(since: nil, now: now),
              "The agent is at work for two seconds after a step")

        let folder = temp.appendingPathComponent("cursor-project")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let chat = OpenChat.still(folder: folder.path, model: "m", tool: "codex", phase: .running)
        let hub = BrowserHub(persistent: false)
        check(BrowserTurnShown.of(hub, chat, live: true) == nil, "A chat without a tab is no one's yet: the address shows no mark")
        _ = hub.tab(for: chat)
        defer { hub.close(chat.id) }
        check(BrowserTurn.mode(hub, chat.id, live: false) == .waiting && BrowserTurn.mode(hub, chat.id, live: true) == .driving
              && BrowserTurnShown.of(hub, chat, live: false) == BrowserTurnShown(mode: .waiting, harness: "Codex"),
              "With the agent's tab in front it drives it after a step, and has the browser between steps")
        hub.paused.insert(chat.id)
        check(BrowserTurn.mode(hub, chat.id, live: true) == .paused, "While the person chooses, the agent is paused")
        hub.paused.remove(chat.id)

        func colour(_ rep: NSBitmapImageRep, _ point: CGPoint) -> NSColor {
            let scale = CGFloat(rep.pixelsWide) / rep.size.width
            return rep.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))?.usingColorSpace(.sRGB) ?? .clear
        }
        func vivid(_ colour: NSColor) -> CGFloat {
            max(colour.redComponent, colour.greenComponent, colour.blueComponent) - min(colour.redComponent, colour.greenComponent, colour.blueComponent)
        }
        // The capsule is 4 points in; its round end's middle, which is the mark's, 4 + 3 + 12 points from the left.
        let middle = CGPoint(x: 4 + BrowserAddressBox.inset + BrowserTurnMark.side / 2, y: 4 + BrowserToolbar.button.height / 2)
        /// The most colourful pixel at a distance from the mark's middle.
        func band(_ rep: NSBitmapImageRep, _ near: CGFloat, _ far: CGFloat) -> CGFloat {
            let scale = CGFloat(rep.pixelsWide) / rep.size.width
            var most: CGFloat = 0
            for x in Int((middle.x - far) * scale) ... Int((middle.x + far) * scale) {
                for y in Int((middle.y - far) * scale) ... Int((middle.y + far) * scale) {
                    let distance = hypot(CGFloat(x) / scale - middle.x, CGFloat(y) / scale - middle.y)
                    if distance >= near, distance <= far, let pixel = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) { most = max(most, vivid(pixel)) }
                }
            }
            return most
        }
        let working = try await cursorAddress(hub, chat, stepped: Date())
        let waiting = try await cursorAddress(hub, chat, stepped: Date().addingTimeInterval(-10))
        let still = try await cursorAddress(hub, chat, stepped: Date(), still: true)
        hub.paused.insert(chat.id)
        let paused = try await cursorAddress(hub, chat, stepped: Date())
        hub.paused.remove(chat.id)
        hub.takeOver(chat.id)
        let person = try await cursorAddress(hub, chat)
        let personDark = try await cursorAddress(hub, chat, dark: true)
        hub.handBack(chat.id)
        let tint = AgentTint.ns.usingColorSpace(.sRGB)!
        /// Whether a colour leans to the agent's: its strongest channel is the agent's strongest, its weakest the agent's weakest.
        func leans(_ colour: NSColor) -> Bool {
            let mine = [colour.redComponent, colour.greenComponent, colour.blueComponent], its = [tint.redComponent, tint.greenComponent, tint.blueComponent]
            return mine.firstIndex(of: mine.max()!) == its.firstIndex(of: its.max()!) && mine.firstIndex(of: mine.min()!) == its.firstIndex(of: its.min()!)
        }
        check(band(working, 0, 8) > 0.35 && band(waiting, 0, 8) > 0.3 && band(paused, 0, 8) > 0.35 && band(person, 0, 8.5) < 0.15
              && band(personDark, 0, 8.5) < 0.15,
              "The address starts with the agent's orb in its colour, or with the person's hand in grey")
        // The ring is just outside the orb, inside the capsule's end and its outline.
        check(band(working, 10.6, 12.4) > 0.3 && band(waiting, 10.6, 12.4) < 0.15 && band(paused, 10.6, 12.4) < 0.15,
              "A ring in the agent's colour turns round the mark while the agent works, and not while it waits or is paused: \(band(working, 10.6, 12.4)), \(band(waiting, 10.6, 12.4))")
        check(band(still, 10.6, 12.4) > 0.3, "With Reduce Motion the ring is there all the same, still")
        let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        // The dart covers the orb's middle; the pause sign has its gap there.
        check(cursorDistance(colour(working, CGPoint(x: middle.x + 0.6, y: middle.y)), white) < 0.2 && leans(colour(paused, middle)) && vivid(colour(paused, middle)) > 0.3,
              "The orb shows the agent's dart, or a pause while it waits for the person's choice")
        // The capsule's top edge, half-way along, inside the outline.
        let edge = CGPoint(x: 210, y: 4.7)
        check(leans(colour(waiting, edge)) && vivid(colour(waiting, edge)) > 0.3 && leans(colour(paused, edge)) && vivid(colour(person, edge)) < 0.06,
              "The capsule is outlined in the agent's colour while the agent has the browser, and plain while the person has it: \(colour(waiting, edge)) \(colour(person, edge))")

        BrowserTurn.act(.agent, hub, chat.id)
        check(hub.owner(of: chat.id) == .user, "Take Over gives the browser to the person")
        BrowserTurn.act(.agent, hub, chat.id)
        check(hub.owner(of: chat.id) == .user, "A second Take Over, drawn before the address changed, does not hand it back")
        BrowserTurn.act(.user, hub, chat.id)
        check(hub.owner(of: chat.id) == .agent, "Hand Back gives it to the agent again")
        BrowserTurn.act(.user, hub, chat.id)
        check(hub.owner(of: chat.id) == .agent, "And a Hand Back drawn before does not take it over")

        // The button at the address's end, as VoiceOver and a click find it.
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        func address() -> some View {
            BrowserAddressBox(page: BrowserPageWatch(), chat: chat.id, turn: BrowserTurnShown.of(hub, chat, live: false), compact: false, hub: hub,
                              go: { _ in }, submit: { _ in })
        }
        let host = NSHostingView(rootView: AnyView(address()))
        window.contentView = host
        try await settle(window)
        var found = elements(window)
        let mark = found.first { $0.role == "AXButton" && $0.text == "Codex has the browser, waiting for its next step" }
        check(mark != nil && mark?.help == "Codex has the browser, waiting for its next step"
              && found.contains { $0.role == "AXButton" && $0.text == "Take Over" } && !found.contains { $0.text == "Hand Back" },
              "The mark says who has the browser, to VoiceOver and as help, and Take Over is at the address's end: \(found.map(\.text).filter { !$0.isEmpty })")
        let drawnForAgent = found.first { $0.role == "AXButton" && $0.text == "Take Over" }
        check(drawnForAgent?.press() == true && hub.owner(of: chat.id) == .user, "One click on Take Over gives the person the browser")
        // A second click before the address is drawn again, as when the person's click in the page took the browser
        // over just before.
        _ = drawnForAgent?.press()
        check(hub.owner(of: chat.id) == .user, "A click on the Take Over drawn for the agent does not hand the browser back")
        host.rootView = AnyView(address())
        try await settle(window)
        found = elements(window)
        check(found.contains { $0.role == "AXButton" && $0.text == "Hand Back" } && found.contains { $0.role == "AXButton" && $0.text == "You have the browser, Codex waits" },
              "Then the button is Hand Back, and the mark the person's")
        check(found.first { $0.role == "AXButton" && $0.text == "Hand Back" }?.press() == true && hub.owner(of: chat.id) == .agent,
              "Hand Back gives it to the agent again")
        host.rootView = AnyView(BrowserAddressBox(page: BrowserPageWatch(), chat: chat.id, turn: BrowserTurnShown.of(hub, chat, live: false), compact: true,
                                                  hub: hub, go: { _ in }, submit: { _ in }))
        try await settle(window)
        found = elements(window)
        check(found.first { $0.role == "AXButton" && $0.text == "Take Over" }?.help == "Take Over: " + takeOver,
              "Its symbol alone in a narrow pane, it says its words to VoiceOver and as help")

        // The popover the mark opens: who has the browser, the latest step, and the other one's turn.
        let step = BrowserStep(time: Date(), command: .click, summary: "Clicked \"Add to Cart\"", ok: true)
        @MainActor final class Closed { var count = 0 }
        let closed = Closed()
        func popover(_ mode: BrowserTurn.Mode) -> some View {
            BrowserTurnPopover(turn: BrowserTurnShown(mode: mode, harness: "Codex", step: step), hub: hub, chat: chat.id) { closed.count += 1 }
        }
        host.rootView = AnyView(popover(.waiting))
        window.setContentSize(NSSize(width: BrowserTurnPopover.width, height: 200))
        try await settle(window)
        found = elements(window)
        check(found.contains { $0.text == "Codex has the browser" } && found.contains { $0.text == "Waiting for its next step" }
              && found.contains { $0.text == "Latest step: Clicked \"Add to Cart\"" } && found.contains { $0.role == "AXButton" && $0.text == "Take Over" },
              "The popover says who has the browser and what the agent waits for, its latest step, and offers Take Over: \(found.map(\.text).filter { !$0.isEmpty })")
        check(found.first { $0.role == "AXButton" && $0.text == "Take Over" }?.press() == true && hub.owner(of: chat.id) == .user && closed.count == 1,
              "Take Over there gives the person the browser and closes the popover")
        host.rootView = AnyView(popover(.person))
        try await settle(window)
        found = elements(window)
        check(found.contains { $0.text == "You have the browser" } && found.contains { $0.text == "Codex waits" }
              && found.first { $0.role == "AXButton" && $0.text == "Hand Back" }?.press() == true && hub.owner(of: chat.id) == .agent && closed.count == 2,
              "While the person has it, it says so and offers Hand Back")
        host.rootView = AnyView(popover(away))
        try await settle(window)
        found = elements(window)
        check(found.contains { $0.text == "Codex is typing in Checkout" } && found.contains { $0.role == "AXButton" && $0.text == "Show Checkout" }
              && found.contains { $0.role == "AXButton" && $0.text == "Take Over" },
              "While the agent works in another tab it says where, and offers Show beside Take Over")
    }

    // MARK: The glow

    private static func cursorGlow(_ temp: URL) async throws {
        let now = Date()
        func level(_ owner: BrowserOwner = .agent, agents: Bool = true, paused: Bool = false, acting: Bool = false, here: TimeInterval? = nil,
                   latest: TimeInterval? = nil) -> BrowserGlowView.Level {
            BrowserGlowView.level(owner: owner, agents: agents, paused: paused, acting: acting, here: here.map { now.addingTimeInterval(-$0) },
                                  latest: latest.map { now.addingTimeInterval(-$0) }, now: now)
        }
        check(level(acting: true) == .working && level(here: 1, latest: 1) == .working && level(here: 3, latest: 3) == .resting
              && level(here: 40, latest: 20) == .resting && level(here: 40, latest: 31) == .off && level() == .off,
              "The glow is full while the agent acts in the page and two seconds after, dim for half a minute after its latest step, then off")
        check(level(.user, acting: true, here: 0, latest: 0) == .off && level(agents: false, acting: true, here: 0, latest: 0) == .off,
              "It is off while the person has the browser, and on a tab that is not the agent's")
        check(level(paused: true, acting: true, here: 0, latest: 0) == .resting && level(paused: true) == .resting,
              "While the agent waits for the person's choice it dims")
        check(BrowserGlowView.Level.working.opacity == 1 && BrowserGlowView.Level.resting.opacity == 0.35 && BrowserGlowView.Level.off.opacity == 0,
              "Full, about a third, or nothing")

        let glow = BrowserGlowView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        glow.reduceMotion = { false }
        check(glow.hitTest(NSPoint(x: 200, y: 150)) == nil && !glow.isAccessibilityElement() && glow.isHidden && glow.level == .off,
              "The glow takes no clicks, is nothing to VoiceOver, and is not there while off")
        glow.corner = BrowserPageContainer.corner
        glow.set(.working, over: 0.3)
        let fade = glow.layer?.animation(forKey: "fade") as? CABasicAnimation, turn = glow.colours.animation(forKey: "turn") as? CABasicAnimation
        check(!glow.isHidden && glow.layer?.opacity == 1 && fade?.duration == 0.3 && turn?.duration == BrowserGlowView.turn && turn?.repeatCount == .infinity
              && glow.colours.type == .conic && glow.colours.colors?.count == 5 && glow.layer?.mask?.contents != nil,
              "Working, it fades in and its colours turn once every six seconds in Core Animation")
        check(glow.colours.bounds.width >= hypot(400, 300) && glow.colours.position == CGPoint(x: 200, y: 150),
              "The turning colours cover the page's corners whatever their angle")
        glow.set(.resting, over: 0.6)
        check(glow.layer?.opacity == 0.35, "Resting, it dims")
        glow.set(.off, over: 0.05)
        check(await until(.seconds(2)) { glow.isHidden } && glow.colours.animation(forKey: "turn") == nil && glow.layer?.opacity == 0,
              "Off, it fades out, and then nothing of it turns or is drawn")
        let still = BrowserGlowView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        still.reduceMotion = { true }
        still.set(.working, over: 0)
        check(still.colours.animation(forKey: "turn") == nil && still.layer?.opacity == 1, "With Reduce Motion the colours stand still")

        // The edge's mask: a line along the edge, a glow inside that fades, and nothing in the middle.
        let mask = BrowserGlowView.mask(corner: 12, scale: 2, glow: 0.55)
        let rep = NSBitmapImageRep(cgImage: mask)
        let middle = mask.width / 2
        func alpha(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        check(alpha(middle, 1) > 0.9 && alpha(middle, 10) > alpha(middle, 20) && alpha(middle, 20) > 0.01 && alpha(middle, middle) < 0.01
              && alpha(0, 0) < 0.05,
              "The mask is the edge's line, a glow that fades inwards, nothing in the middle and nothing outside the rounded corner")

        // In the pane: over the stage, as large as it, and rounded as the page card is.
        let container = BrowserPageContainer(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        container.layoutSubtreeIfNeeded()
        let order = container.subviews
        check(order.firstIndex { $0 === container.glow }.map { at in order.firstIndex { $0 === container.stage }.map { at > $0 } ?? false } == true
              && container.glow.frame == container.stage.frame && container.glow.corner == BrowserPageContainer.corner,
              "The glow is over the page, of its frame, with the page card's corners")

        // Fed by the hub, as the strip is.
        let folder = temp.appendingPathComponent("glow-project")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let chat = OpenChat.still(folder: folder.path, model: "m", tool: "codex", phase: .running)
        let hub = BrowserHub(persistent: false)
        let tab = hub.tab(for: chat)
        defer { hub.close(chat.id) }
        let fed = BrowserGlowView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        fed.reduceMotion = { true }
        fed.follow(tab, chat: chat.id, hub: hub)
        check(fed.level == .off, "Before the agent steps there is no glow")
        hub.takeOver(chat.id)
        // The person's turn is seen before it ends, as it is between two clicks.
        try await Task.sleep(for: .milliseconds(100))
        hub.handBack(chat.id)
        check(await until(.seconds(2)) { fed.level == .resting }, "Handed back, the page the agent has glows again")
        hub.takeOver(chat.id)
        check(await until(.seconds(2)) { fed.level == .off }, "Taken over, it goes")
        hub.handBack(chat.id)
        hub.paused.insert(chat.id)
        check(await until(.seconds(2)) { fed.level == .resting }, "Paused, it rests")
        hub.paused.remove(chat.id)
        fed.follow(nil, chat: nil, hub: nil)
        check(fed.level == .off, "Let go, it is off")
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
        // The address in each of its turns, light and dark: the agent working, waiting and paused; the person.
        for (name, dark) in [("Light", false), ("Dark", true)] {
            for state in ["working", "waiting", "paused", "person"] {
                if state == "person" { hub.takeOver(chat.id) } else { hub.handBack(chat.id) }
                if state == "paused" { hub.paused.insert(chat.id) } else { hub.paused.remove(chat.id) }
                let stepped = state == "waiting" ? Date().addingTimeInterval(-10) : Date()
                let address = try await cursorAddress(hub, chat, width: 460, dark: dark, stepped: stepped)
                try address.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("Address-\(state)-\(name).png"))
            }
        }
        hub.handBack(chat.id)
        hub.paused.remove(chat.id)
        // The page's glow, working and resting.
        for (name, colour) in [("Light", NSColor.white), ("Dark", NSColor(srgbRed: 0.1, green: 0.1, blue: 0.11, alpha: 1))] {
            for level in [BrowserGlowView.Level.working, .resting] {
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 260), styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: name == "Dark" ? .darkAqua : .aqua)
                defer { window.close() }
                let page = CursorPage(frame: NSRect(x: 0, y: 0, width: 420, height: 260), colour: colour)
                let glow = BrowserGlowView(frame: page.bounds)
                glow.reduceMotion = { true }
                glow.corner = BrowserPageContainer.corner
                page.addSubview(glow)
                window.contentView = page
                glow.set(level, over: 0)
                try write(page, "Glow-\(level == .working ? "Working" : "Resting")-" + name)
            }
        }
        // The pointer saying what it does, with its outline round a field.
        for (name, colour) in [("Light", NSColor.white), ("Dark", NSColor(srgbRed: 0.1, green: 0.1, blue: 0.11, alpha: 1))] {
            let (window, page, cursor) = cursorStage(colour, size: CGSize(width: 420, height: 200),
                                                     appearance: NSAppearance(named: name == "Dark" ? .darkAqua : .aqua))
            defer { window.close() }
            cursor.idle = .seconds(30)
            cursor.reduceMotion = { true }
            cursor.label = "Claude Code"
            // A field 40 points from the top left: the page is not flipped, the pointer is.
            let field = CALayer()
            field.frame = CGRect(x: 40, y: 200 - 40 - 34, width: 220, height: 34)
            field.cornerRadius = 8
            field.borderWidth = 1
            field.borderColor = CGColor(gray: 0.5, alpha: 0.5)
            page.layer?.addSublayer(field)
            cursor.mark(CGRect(x: 40, y: 40, width: 220, height: 34), corner: 8)
            await cursor.glide(to: CGPoint(x: 150, y: 57))
            cursor.say("Typing “12 Market Street”")
            try write(page, "Cursor-Typing-" + name)
        }
    }
}
