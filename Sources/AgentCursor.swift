import SwiftUI
import AppKit
import QuartzCore

/// The shape of the agent's pointer: a symmetric arrowhead with a notched back and no stem, aimed up and to the
/// left, so that it reads as a pointer at once and cannot pass for the system's arrow, which is the person's own.
enum AgentMark {
    /// The arrowhead with its tip at the origin and its body towards +x and +y (down and right when y grows downwards).
    nonisolated static func dart() -> CGPath {
        // The tip is only a little rounded: with the outline around it, its outer edge is where the click lands.
        let radii: [CGFloat] = [1, 1.8, 1.4, 1.8]
        let path = CGMutablePath()
        path.move(to: CGPoint(x: (corners[3].x + corners[0].x) / 2, y: (corners[3].y + corners[0].y) / 2))
        for index in corners.indices {
            path.addArc(tangent1End: corners[index], tangent2End: corners[(index + 1) % corners.count], radius: radii[index])
        }
        path.closeSubpath()
        return path
    }
    /// Tip, left wing, notch, right wing, around an axis 58° below the horizontal. An asymmetric one, like the
    /// system arrow without its stem, reads as a triangle that points to the right.
    nonisolated static let corners: [CGPoint] = {
        func at(_ degrees: CGFloat, _ length: CGFloat) -> CGPoint {
            CGPoint(x: cos(degrees * .pi / 180) * length, y: sin(degrees * .pi / 180) * length)
        }
        return [CGPoint.zero, at(81.5, 21), at(58, 12.8), at(34.5, 21)]
    }()
    /// Where the dart's weight is: the centre of the area it covers, rounded corners and all, which is left of its
    /// box's centre.
    nonisolated static let weight: CGPoint = {
        var points: [CGPoint] = []
        dart().flattened(threshold: 0.01).applyWithBlock { element in
            let part = element.pointee
            if part.type == .moveToPoint || part.type == .addLineToPoint { points.append(part.points[0]) }
        }
        var area: CGFloat = 0, x: CGFloat = 0, y: CGFloat = 0
        for index in points.indices {
            let a = points[index], b = points[(index + 1) % points.count], cross = a.x * b.y - b.x * a.y
            area += cross
            x += (a.x + b.x) * cross
            y += (a.y + b.y) * cross
        }
        return CGPoint(x: x / (3 * area), y: y / (3 * area))
    }()
}

/// The agent's pointer, drawn over the web view: it glides to where the agent clicks, shows the press, outlines the
/// element it acts on, and carries the harness's name with what the agent does now. It never takes a click or a key;
/// the person's own pointer is untouched. All of it is in the agent's colour, `AgentTint`, apart from the person's blue.
///
/// Everything is Core Animation: the layers are made once and the render server moves them, so nothing is
/// redrawn while the pointer glides, and nothing runs at all while it rests.
final class AgentCursorView: NSView, BrowserPointer {
    /// `Claude Code`, `Codex`… shown beside the pointer.
    var label = "" { didSet { if label != oldValue { relabel() } } }
    /// How long the pointer stays after the agent's last command. The checks make it shorter.
    var idle: Duration = .seconds(3)
    /// How long the typing mark stays after the last keys.
    var linger: Duration = .milliseconds(1400)
    /// How long the words of a command that ended stay, so that the next command's take their place without the
    /// badge closing and opening again in between.
    var afterwords: Duration = .milliseconds(500)
    /// Whether to leave movement out, as the system's Reduce Motion asks. The checks set it.
    var reduceMotion: @MainActor () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Whether anybody can see it. Behind another window, on another desktop, in the Dock or behind a locked screen the agent
    /// does not wait for a glide. The checks' windows are never shown: there it counts as seen unless a check says otherwise.
    #if TESTING
    var inSight: @MainActor (NSWindow?) -> Bool = { _ in true }
    #else
    var inSight: @MainActor (NSWindow?) -> Bool = AgentCursorView.shows
    #endif
    static func shows(_ window: NSWindow?) -> Bool { window.map { $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) } ?? false }

    /// Where the pointer's tip is, or is on its way to, in the view's points from its top left. Nil before the first glide.
    private(set) var spot: CGPoint?
    /// Whether the pointer is up, or on its way up.
    private(set) var showing = false
    /// Whether keys are being typed.
    private(set) var keying = false
    /// How many presses were shown.
    private(set) var presses = 0
    /// What the badge says after the name: what the agent does now. Empty: the name alone.
    private(set) var caption = ""
    /// The element outlined, in the view's points, while it is.
    private(set) var marked: CGRect?

    /// What moves with the tip: the arrow, the badge and the typing mark.
    let pointer = CALayer()
    /// The arrow alone, which a press squeezes towards its tip.
    let arrow = CALayer()
    /// The name and what the agent does, in one dark capsule with a hairline: the agent's dart in a circle of its
    /// colour, the harness's name, and after a thin line the action. Its width follows the words.
    let badge = CALayer()
    /// Three dots by the name while keys are typed, when the badge does not say what is typed.
    let keys = CALayer()
    /// The ring a press leaves where it happened, in the agent's colour with a white halo. It stays there when
    /// the pointer moves on.
    let ring = CALayer()
    /// The outline set a little apart round the element the agent acts on, with a soft glow. It fades with the pointer.
    let outline = CAShapeLayer()
    private let edge = CAShapeLayer(), rim = CAShapeLayer(), core = CAShapeLayer(), splash = CAShapeLayer()
    private let line = CAShapeLayer(), halo = CAShapeLayer()
    /// The badge's parts inside its rounded clip: the agent's mark with its dart, and the line between the name and the action.
    private let clip = CALayer(), emblem = CAShapeLayer(), emblemDart = CAShapeLayer(), divider = CALayer()
    private let words = CATextLayer(), action = CATextLayer()
    private let dots = (0 ..< 3).map { _ in CALayer() }
    private var fading: Task<Void, Never>?, quieting: Task<Void, Never>?, closing: Task<Void, Never>?
    /// The name's part of the badge, and the element's own corner radius as the page said it.
    private var nameWidth: CGFloat = 0, corner: CGFloat?

    /// How much larger than the view's own points the pointer is drawn: a page shown smaller than its size scales
    /// this view with it, and the pointer, its name, its ring and the outline keep their size on screen.
    var magnify: CGFloat = 1 {
        didSet {
            if !magnify.isFinite || magnify <= 0 { magnify = 1 }
            if magnify != oldValue { remagnify() }
        }
    }

    static let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
    /// The verb of what the agent does, and words with nothing quoted: quieter than the element it acts on.
    static let quietFont = NSFont.systemFont(ofSize: 11, weight: .regular)
    /// Where the badge starts, from the tip: below the arrow and to its right.
    static let badgeOffset = CGPoint(x: 10, y: 17)
    static let badgeHeight: CGFloat = 22
    /// The agent's mark at the badge's start: a circle this wide, this far in from the badge's edge.
    static let emblemSize: CGFloat = 16, emblemInset: CGFloat = 3
    /// The name's room before and after it, the mark included, and the action's, the thin line before it included.
    static let nameInset: (CGFloat, CGFloat) = (24, 9), actionInset: (CGFloat, CGFloat) = (4, 10)
    /// The badge's and the typing mark's dark, on any page, and the hairline that keeps their edge on a dark one.
    static let capsuleFill = CGColor(gray: 0.11, alpha: 0.9), hairline = CGColor(gray: 1, alpha: 0.18)
    /// The widest the name's part and the action's part get. Longer words end in an ellipsis.
    static let badgeWidest: CGFloat = 180, captionWidest: CGFloat = 240
    static let keysSize = CGSize(width: 26, height: 14)
    /// The outline's line and its gap from the element, apart from the page's own focus ring, and the corner of an
    /// element whose rounding the page did not say.
    static let outlineWidth: CGFloat = 2, outlineGap: CGFloat = 4, outlineCorner: CGFloat = 6
    /// A pointer's pace: quick off the mark, gentle at the end.
    static let glideTiming = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Nothing is ever drawn into the view itself: only its sublayers show.
        layerContentsRedrawPolicy = .never
        // The name must not spill over the address row or the steps beside the page.
        clipsToBounds = true
        build()
        NotificationCenter.default.addObserver(self, selector: #selector(coloursChanged(_:)),
                                               name: NSColor.systemColorsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    // MARK: The pointer's commands

    #if TESTING
    /// The last glide, for the checks. The layer has it no longer once it is over, and on a busy Mac that is before anybody can look.
    private(set) var glided: CAKeyframeAnimation?
    #endif

    /// Glides from where the pointer is, along a slight curve, and returns once it is there. A pointer that is
    /// not up fades in on the way: from where it rested, or from a little way off the first time. A glide away from
    /// the outlined element takes the outline away.
    func glide(to point: CGPoint) async { await glide(to: point, brisk: false) }
    func glide(to point: CGPoint, brisk: Bool) async {
        fading?.cancel()
        let reduce = reduceMotion(), shown = showing
        let from = start(toward: point)
        let distance = hypot(point.x - from.x, point.y - from.y)
        let duration = reduce || distance < 1 || !inSight(window) ? 0 : Self.duration(for: distance, brisk: brisk)
        if let marked, !marked.insetBy(dx: -Self.outlineGap * magnify, dy: -Self.outlineGap * magnify).contains(point) { unmark(over: 0.2) }
        quietly {
            pointer.position = point
            if duration > 0 {
                let move = CAKeyframeAnimation(keyPath: "position")
                move.path = Self.arc(from: from, to: point)
                move.calculationMode = .paced
                move.timingFunction = Self.glideTiming
                move.duration = duration
                pointer.add(move, forKey: "glide")
                #if TESTING
                glided = move
                #endif
            } else {
                pointer.removeAnimation(forKey: "glide")
            }
            place(for: point, over: duration)
            if !shown {
                appear(over: duration > 0 ? min(0.2, duration) : 0.2)
            } else if reduce, distance >= 1 {
                // It jumps, and the fade says that it did.
                appear(over: 0.18, from: 0.2)
            }
        }
        spot = point
        showing = true
        if duration > 0 { try? await Task.sleep(for: .seconds(duration)) }
        countdown()
    }

    /// A press where the pointer is: the arrow gives a little and a ring spreads from the tip. Returns at the
    /// deepest point of the squeeze, when the click itself belongs; the ring goes on after that.
    func press() async {
        guard let spot else { return }
        fading?.cancel()
        let reduce = reduceMotion()
        presses += 1
        quietly {
            if !showing { appear(over: 0.12) }
            ring.position = spot
            splash.position = spot
            if reduce {
                // Only a fade: the ring shows at its full size and goes.
                ring.removeAllAnimations()
                splash.removeAllAnimations()
                ring.add(Self.keyframes("opacity", [0, 0.9, 0], times: [0, 0.25, 1], duration: 0.45), forKey: "press")
            } else {
                let m = magnify
                let spread = Self.group([Self.basic("transform.scale", from: 0.3 * m, to: m), Self.basic("opacity", from: 0.95, to: 0)],
                                        duration: 0.5)
                spread.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.7, 0.3, 1)
                ring.add(spread, forKey: "press")
                let flash = Self.group([Self.basic("transform.scale", from: 0.2 * m, to: 0.8 * m), Self.basic("opacity", from: 0.45, to: 0)],
                                       duration: 0.35)
                flash.timingFunction = CAMediaTimingFunction(name: .easeOut)
                splash.add(flash, forKey: "press")
                let squeeze = Self.keyframes("transform.scale", [1, 0.82, 1.04, 1], times: [0, 0.35, 0.75, 1], duration: 0.15)
                squeeze.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut),
                                           CAMediaTimingFunction(name: .easeOut)]
                arrow.add(squeeze, forKey: "squeeze")
            }
        }
        showing = true
        try? await Task.sleep(for: .milliseconds(reduce ? 60 : 50))
        countdown()
    }

    /// Keys are being typed. While the badge says nothing else, three dots by the name show it; each call keeps them
    /// a little longer. A badge that says what is typed says enough.
    func typing() {
        // Before any click there is no place where keys would go to show them at.
        guard spot != nil else { return }
        fading?.cancel()
        let reduce = reduceMotion()
        quietly {
            if !showing { appear(over: 0.15) }
            if !keying, caption.isEmpty {
                let now = keys.presentation()?.opacity ?? keys.opacity
                keys.opacity = 1
                if reduce {
                    keys.add(Self.basic("opacity", from: now, to: 1, duration: 0.15), forKey: "fade")
                } else {
                    let pop = Self.group([Self.basic("opacity", from: now, to: 1), Self.basic("transform.scale", from: 0.6, to: 1)], duration: 0.2)
                    pop.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 1.4, 0.5, 1)
                    keys.add(pop, forKey: "fade")
                }
                let begin = CACurrentMediaTime()
                for (index, dot) in dots.enumerated() {
                    dot.removeAllAnimations()
                    guard !reduce else { dot.opacity = 1; continue }
                    // A wave through the dots, as a chat shows someone typing. It ends when the mark goes.
                    dot.opacity = 0.35
                    let wave = Self.group([Self.keyframes("opacity", [0.35, 1, 0.35, 0.35], times: [0, 0.25, 0.5, 1], duration: 0.9),
                                           Self.keyframes("transform.scale", [1, 1.3, 1, 1], times: [0, 0.25, 0.5, 1], duration: 0.9)],
                                          duration: 0.9)
                    wave.repeatCount = .infinity
                    wave.beginTime = begin + Double(index) * 0.15
                    wave.fillMode = .backwards
                    dot.add(wave, forKey: "wave")
                }
            }
        }
        showing = true
        keying = true
        quieting?.cancel()
        let hold = linger
        quieting = Task { [weak self] in
            try? await Task.sleep(for: hold)
            guard !Task.isCancelled else { return }
            self?.stopTyping()
        }
        countdown()
    }

    /// The agent paused: the typing mark goes now, and the pointer after a while unless another command comes.
    func rest() {
        stopTyping()
        countdown()
    }

    /// What the agent does now goes beside the name, and the badge grows to it. Nil: the command ended, and after a
    /// moment the badge is the name alone again, unless the next command's words come first.
    func say(_ given: String?) {
        let text = given.map { $0.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces) } ?? ""
        closing?.cancel()
        guard !text.isEmpty else {
            guard !caption.isEmpty else { return }
            let wait = afterwords
            closing = Task { [weak self] in
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled, let self else { return }
                self.caption = ""
                self.resize(animated: self.showing && !self.reduceMotion())
            }
            return
        }
        guard text != caption else { return }
        caption = text
        // The words say what is typed: the dots would say it twice.
        if keying { quietly { fadeKeys() } }
        resize(animated: showing && !reduceMotion())
    }

    /// Outlines the element the agent acts on: a line in the agent's colour a little apart from its box, rounded as the
    /// element is, with a soft glow. It fades in at once, with the glide that follows, and goes with the pointer.
    func mark(_ box: CGRect?, corner: CGFloat?) {
        guard let box, box.width > 0, box.height > 0, box.minX.isFinite, box.minY.isFinite else {
            unmark(over: 0.2)
            return
        }
        let fresh = marked == nil
        marked = box
        self.corner = corner.map { max(0, $0) }
        quietly {
            reoutline()
            let now = outline.presentation()?.opacity ?? outline.opacity
            outline.opacity = 1
            // A new element after another one shows as new: the outline comes up again where it moved to.
            outline.add(Self.basic("opacity", from: fresh ? now : 0.25, to: 1, duration: 0.18), forKey: "fade")
        }
    }

    /// The outlined element moved, as one does when a click puts a message above it: the outline goes there too. Nil:
    /// the element is gone or hidden, and the outline goes. The pointer stays where it pressed, as a mouse would.
    func follow(_ box: CGRect?) {
        guard let marked else { return }
        guard let box, box.width > 0, box.height > 0, box.minX.isFinite, box.minY.isFinite else {
            unmark(over: 0.2)
            return
        }
        let moved = max(abs(box.minX - marked.minX), abs(box.minY - marked.minY), abs(box.width - marked.width), abs(box.height - marked.height))
        guard moved > 0.5 else { return }
        self.marked = box
        quietly {
            let path = outline.presentation()?.path ?? outline.path, shadow = outline.presentation()?.shadowPath ?? outline.shadowPath
            reoutline()
            guard !reduceMotion() else { return }
            let move = Self.basic("path", from: path, to: outline.path, duration: 0.22)
            move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            outline.add(move, forKey: "follow")
            let glow = Self.basic("shadowPath", from: shadow, to: outline.shadowPath, duration: 0.22)
            glow.timingFunction = move.timingFunction
            outline.add(glow, forKey: "followGlow")
        }
    }

    /// Goes at once, with its outline: the person took the browser over.
    func hide() { vanish(over: 0.15) }

    // MARK: How it moves

    /// How long a glide over a distance takes: a short hop is quick but still seen, and a long way across the
    /// page takes a quarter of a second, so that the person can follow it without the agent waiting on it. It grows
    /// with the square root, as a hand's movement does. Half of that between the fields of a form filled in one step.
    nonisolated static func duration(for distance: CGFloat, brisk: Bool = false) -> TimeInterval {
        (0.08 + 0.17 * min(1, (max(0, distance) / 900).squareRoot())) * (brisk ? 0.5 : 1)
    }

    /// A slight curve from one point to another, as a hand moves a mouse.
    nonisolated static func arc(from start: CGPoint, to end: CGPoint) -> CGPath {
        let dx = end.x - start.x, dy = end.y - start.y, length = max(hypot(dx, dy), 0.001)
        let bend = min(length * 0.08, 28)
        let control = CGPoint(x: (start.x + end.x) / 2 - dy / length * bend, y: (start.y + end.y) / 2 + dx / length * bend)
        let path = CGMutablePath()
        path.move(to: start)
        path.addQuadCurve(to: end, control: control)
        return path
    }

    /// Where a glide starts: where the pointer is seen now, where it rested, or, the first time, a little way
    /// towards the middle of the page, so that it arrives rather than pops up.
    private func start(toward target: CGPoint) -> CGPoint {
        if showing { return pointer.presentation()?.position ?? pointer.position }
        if let spot {
            return CGPoint(x: min(max(spot.x, 0), bounds.width), y: min(max(spot.y, 0), bounds.height))
        }
        var dx = bounds.midX - target.x, dy = bounds.midY - target.y
        let length = hypot(dx, dy)
        if length < 1 { (dx, dy) = (0.6, 0.8) } else { (dx, dy) = (dx / length, dy / length) }
        return CGPoint(x: target.x + dx * 56, y: target.y + dy * 56)
    }

    private func appear(over duration: TimeInterval, from start: Float? = nil) {
        let now = start ?? pointer.presentation()?.opacity ?? pointer.opacity
        pointer.opacity = 1
        pointer.add(Self.basic("opacity", from: now, to: 1, duration: duration), forKey: "fade")
        showing = true
    }

    /// Fades the pointer and its outline out, after a while without commands or at once.
    private func vanish(over duration: TimeInterval) {
        fading?.cancel()
        stopTyping()
        unmark(over: duration)
        guard showing else { return }
        showing = false
        quietly {
            let now = pointer.presentation()?.opacity ?? pointer.opacity
            pointer.opacity = 0
            let fade = Self.basic("opacity", from: now, to: 0, duration: duration)
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            pointer.add(fade, forKey: "fade")
        }
    }

    private func unmark(over duration: TimeInterval) {
        guard marked != nil else { return }
        marked = nil
        quietly {
            let now = outline.presentation()?.opacity ?? outline.opacity
            outline.opacity = 0
            outline.add(Self.basic("opacity", from: now, to: 0, duration: duration), forKey: "fade")
        }
    }

    private func stopTyping() {
        quieting?.cancel()
        guard keying else { return }
        keying = false
        quietly { fadeKeys() }
    }

    private func fadeKeys() {
        let now = keys.presentation()?.opacity ?? keys.opacity
        guard now > 0 || keys.opacity > 0 else { return }
        keys.opacity = 0
        keys.add(Self.basic("opacity", from: now, to: 0, duration: 0.25), forKey: "fade")
        // The dots' endless wave stops with the mark, so that nothing runs while it is not seen.
        for dot in dots { dot.removeAllAnimations() }
    }

    private func countdown() {
        fading?.cancel()
        let delay = idle
        fading = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.vanish(over: 0.45)
        }
    }

    /// Puts the badge and the typing mark beside the tip, on the side where they fit in the view. Where they fit on
    /// neither side, as a long action by a narrow page, they go on the roomier side and are moved along until they
    /// end inside the view: the page's rounded edge would cut them off.
    private func place(for tip: CGPoint, over duration: TimeInterval) {
        let named = !badge.isHidden, width = named ? badge.bounds.width : 0, gap: CGFloat = 3
        let room = width + (named ? gap : 0) + Self.keysSize.width
        // The layers are in the pointer's own units, `magnify` of the view's each.
        let m = magnify
        let fitsRight = tip.x + (Self.badgeOffset.x + room) * m <= bounds.width - 2
        let fitsLeft = tip.x - (room + 4) * m >= 2
        let right = fitsRight || (!fitsLeft && tip.x < bounds.width / 2)
        let below = tip.y + (Self.badgeOffset.y + Self.badgeHeight) * m <= bounds.height - 2 || tip.y < bounds.height / 2
        let top = below ? Self.badgeOffset.y : -(Self.badgeHeight + 5)
        // The start of the badge and the mark together, left to right: the badge first on the right, the mark first
        // on the left. Kept inside the view where the view is wide enough for them.
        var start = right ? Self.badgeOffset.x : -(room + 4)
        let lowest = (2 - tip.x) / m, highest = (bounds.width - 2 - tip.x) / m - room
        if lowest <= highest { start = min(max(start, lowest), highest) }
        let name = CGPoint(x: right || !named ? start : start + Self.keysSize.width + gap, y: top)
        let markX = right ? (named ? start + width + gap : start) : start
        let mark = CGPoint(x: markX + Self.keysSize.width / 2, y: top + Self.badgeHeight / 2)
        for (layer, place) in [(badge, name), (keys, mark)] where layer.position != place {
            let was = layer.presentation()?.position ?? layer.position
            layer.position = place
            if duration > 0 {
                let move = Self.basic("position", from: NSValue(point: was), to: NSValue(point: place), duration: duration)
                move.timingFunction = Self.glideTiming
                layer.add(move, forKey: "side")
            } else {
                layer.removeAnimation(forKey: "side")
            }
        }
    }

    // MARK: The layers

    private func build() {
        guard let root = layer else { return }
        quietly {
            let dart = AgentMark.dart()
            // A dark hairline outside a white rim around the agent's colour: one of the three stands out on any page.
            let outline = dart.copy(strokingWithWidth: 3.8, lineCap: .round, lineJoin: .round, miterLimit: 4).union(dart)
            for (shape, width) in [(edge, 3.8), (rim, 2.6), (core, 0.0)] {
                shape.path = dart
                shape.lineWidth = width
                shape.lineJoin = .round
                arrow.addSublayer(shape)
            }
            edge.fillColor = CGColor(gray: 0, alpha: 0.6)
            edge.strokeColor = CGColor(gray: 0, alpha: 0.6)
            rim.fillColor = .white
            rim.strokeColor = .white
            core.strokeColor = nil
            Self.shade(edge, outline)

            badge.anchorPoint = .zero
            badge.cornerRadius = Self.badgeHeight / 2
            badge.backgroundColor = Self.capsuleFill
            badge.borderColor = Self.hairline
            badge.borderWidth = 0.5
            clip.anchorPoint = .zero
            clip.cornerRadius = Self.badgeHeight / 2
            clip.masksToBounds = true
            let side = Self.emblemSize, round = CGRect(x: 0, y: 0, width: side, height: side)
            emblem.frame = CGRect(x: Self.emblemInset, y: (Self.badgeHeight - side) / 2, width: side, height: side)
            emblem.path = CGPath(ellipseIn: round, transform: nil)
            emblemDart.frame = round
            emblemDart.path = Self.emblemDart(in: round)
            emblemDart.fillColor = .white
            emblem.addSublayer(emblemDart)
            divider.backgroundColor = CGColor(gray: 1, alpha: 0.22)
            divider.opacity = 0
            for text in [words, action] {
                text.font = Self.font
                text.fontSize = Self.font.pointSize
                text.foregroundColor = .white
                text.truncationMode = .end
                text.isWrapped = false
            }
            words.alignmentMode = .left
            action.alignmentMode = .left
            for part in [emblem, words, divider, action] { clip.addSublayer(part) }
            badge.addSublayer(clip)

            keys.bounds = CGRect(origin: .zero, size: Self.keysSize)
            keys.cornerRadius = Self.keysSize.height / 2
            keys.backgroundColor = Self.capsuleFill
            keys.borderColor = Self.hairline
            keys.borderWidth = 0.5
            keys.opacity = 0
            Self.shade(keys, CGPath(roundedRect: keys.bounds, cornerWidth: keys.cornerRadius, cornerHeight: keys.cornerRadius, transform: nil))
            for (index, dot) in dots.enumerated() {
                dot.bounds = CGRect(x: 0, y: 0, width: 3.2, height: 3.2)
                dot.cornerRadius = 1.6
                dot.position = CGPoint(x: Self.keysSize.width / 2 + CGFloat(index - 1) * 5.5, y: Self.keysSize.height / 2)
                keys.addSublayer(dot)
            }

            let circle = CGPath(ellipseIn: CGRect(x: -16, y: -16, width: 32, height: 32), transform: nil)
            // The halo is what shows the ring on a page in the agent's colour.
            for (shape, width) in [(halo, 4.5), (line, 2.5)] {
                shape.path = circle
                shape.lineWidth = width
                shape.fillColor = nil
                ring.addSublayer(shape)
            }
            halo.strokeColor = CGColor(gray: 1, alpha: 0.85)
            ring.opacity = 0
            splash.path = circle
            splash.strokeColor = nil
            splash.opacity = 0

            self.outline.fillColor = nil
            self.outline.lineJoin = .round
            self.outline.shadowOpacity = 0.75
            self.outline.shadowOffset = .zero
            self.outline.opacity = 0

            pointer.addSublayer(arrow)
            pointer.addSublayer(badge)
            pointer.addSublayer(keys)
            pointer.opacity = 0
            root.addSublayer(self.outline)
            root.addSublayer(splash)
            root.addSublayer(ring)
            root.addSublayer(pointer)
        }
        relabel()
        recolour()
        rescale()
    }

    private func remagnify() {
        let scale = CATransform3DMakeScale(magnify, magnify, 1)
        quietly {
            pointer.transform = scale
            ring.transform = scale
            splash.transform = scale
            reoutline()
            if let spot { place(for: spot, over: 0) }
        }
    }

    /// The outline's path round the marked box: its gap, line and glow are points of the screen, whatever the scale.
    private func reoutline() {
        guard let marked else { return }
        let m = magnify, gap = Self.outlineGap * m
        let frame = marked.insetBy(dx: -gap, dy: -gap)
        let radius = min((corner ?? Self.outlineCorner) + gap, min(frame.width, frame.height) / 2)
        let path = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        outline.path = path
        outline.lineWidth = Self.outlineWidth * m
        outline.shadowRadius = 4 * m
        outline.shadowPath = path.copy(strokingWithWidth: outline.lineWidth * 2, lineCap: .round, lineJoin: .round, miterLimit: 4)
    }

    private func relabel() {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let inset = Self.nameInset.0 + Self.nameInset.1
        nameWidth = text.isEmpty ? 0 : min(Self.badgeWidest, ceil(Self.measure(text)) + inset)
        quietly {
            words.string = text
            badge.isHidden = text.isEmpty
        }
        resize(animated: false)
    }

    /// The badge's width for the name and the words after it. Growing, the action's part opens to the right over its
    /// words; closing, it shuts over the words it had, which go once it is shut.
    private func resize(animated: Bool) {
        let height = Self.badgeHeight, line = ceil(Self.font.ascender - Self.font.descender + Self.font.leading)
        let styled = Self.styled(caption)
        let extra = caption.isEmpty ? 0 : min(Self.captionWidest, ceil(styled.size().width) + Self.actionInset.0 + Self.actionInset.1)
        let width = nameWidth + extra, size = CGRect(x: 0, y: 0, width: width, height: height)
        let shown = badge.presentation()?.bounds ?? badge.bounds
        quietly {
            if !caption.isEmpty { action.string = styled }
            words.frame = CGRect(x: Self.nameInset.0, y: (height - line) / 2, width: max(0, nameWidth - Self.nameInset.0 - Self.nameInset.1), height: line)
            // The thin line between the name and the action, there while the badge says what the agent does.
            let lined: Float = caption.isEmpty ? 0 : 1, was = divider.presentation()?.opacity ?? divider.opacity
            divider.frame = CGRect(x: nameWidth - 3, y: (height - 11) / 2, width: 1, height: 11)
            divider.opacity = lined
            if animated, was != lined { divider.add(Self.basic("opacity", from: was, to: lined, duration: 0.15), forKey: "fade") }
            // The action's words are as wide as they can get; the clip shows as much of them as the badge is wide.
            action.frame = CGRect(x: nameWidth + Self.actionInset.0, y: (height - line) / 2,
                                  width: max(0, (extra > 0 ? extra : Self.captionWidest) - Self.actionInset.0 - Self.actionInset.1), height: line)
            let capsule = CGPath(roundedRect: size, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil)
            let before = badge.presentation()?.shadowPath ?? badge.shadowPath
            badge.bounds = size
            clip.bounds = size
            Self.lift(badge, capsule)
            if animated, abs(shown.width - width) >= 0.5 {
                let timing = CAMediaTimingFunction(controlPoints: 0.3, 0.8, 0.3, 1)
                for layer in [badge, clip] {
                    let grow = Self.basic("bounds", from: NSValue(rect: shown), to: NSValue(rect: size), duration: 0.24)
                    grow.timingFunction = timing
                    layer.add(grow, forKey: "grow")
                }
                let shade = Self.basic("shadowPath", from: before, to: capsule, duration: 0.24)
                shade.timingFunction = timing
                badge.add(shade, forKey: "shade")
            } else {
                for layer in [badge, clip] { layer.removeAnimation(forKey: "grow") }
                badge.removeAnimation(forKey: "shade")
            }
            place(for: spot ?? .zero, over: animated ? 0.24 : 0)
        }
    }

    private static func measure(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }

    /// What the agent does as the badge shows it: the verb quieter, and what it acts on, each part in curly quotes, in
    /// the name's weight without the quotes, as `Choosing “Blue” in “Colour”`. Words with nothing quoted, such as
    /// `Reading the page`, are shown whole and plain. `caption` keeps the words as the steps have them.
    static func styled(_ caption: String) -> NSAttributedString {
        func look(_ font: NSFont, _ alpha: CGFloat) -> [NSAttributedString.Key: Any] {
            // Core Text, which draws a text layer, reads its own colour key; AppKit, which measures, reads the other.
            [.font: font, .foregroundColor: NSColor(white: 1, alpha: alpha),
             NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: alpha)]
        }
        let styled = NSMutableAttributedString()
        var rest = caption[...]
        // Each opening quote with a closing one after it is a quoted part. What is left, a lone quote too, is quiet.
        while let open = rest.firstIndex(of: "“"), let close = rest[rest.index(after: open)...].firstIndex(of: "”") {
            if open > rest.startIndex { styled.append(NSAttributedString(string: String(rest[..<open]), attributes: look(quietFont, 0.62))) }
            styled.append(NSAttributedString(string: String(rest[rest.index(after: open) ..< close]), attributes: look(font, 1)))
            rest = rest[rest.index(after: close)...]
        }
        guard styled.length > 0 else { return NSAttributedString(string: caption, attributes: look(quietFont, 1)) }
        if !rest.isEmpty { styled.append(NSAttributedString(string: String(rest), attributes: look(quietFont, 0.62))) }
        return styled
    }

    /// The dart in the mark's circle, as the round mark in the address has it: centred by its weight, about half the circle tall.
    static func emblemDart(in rect: CGRect) -> CGPath {
        let dart = AgentMark.dart(), box = dart.boundingBoxOfPath, weight = AgentMark.weight
        let scale = min(rect.width * 0.42 / box.width, rect.height * 0.5 / box.height)
        var transform = CGAffineTransform(translationX: rect.midX - weight.x * scale, y: rect.midY - weight.y * scale).scaledBy(x: scale, y: scale)
        return dart.copy(using: &transform) ?? dart
    }

    /// The agent's colour as the appearance has it, for every part of the pointer that carries it. The words on it are white.
    private func recolour() {
        var tint = CGColor(srgbRed: 0.86, green: 0.39, blue: 0.24, alpha: 1)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            tint = (AgentTint.ns.usingColorSpace(.sRGB) ?? AgentTint.ns).cgColor
        }
        quietly {
            core.fillColor = tint
            emblem.fillColor = tint
            for dot in dots { dot.backgroundColor = tint }
            line.strokeColor = tint
            splash.fillColor = tint.copy(alpha: 0.5)
            outline.strokeColor = tint
            outline.shadowColor = tint
        }
    }

    private func rescale() {
        // Magnified as much as the page is made smaller, a layer's point is still one of the screen's.
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        quietly {
            for layer in [pointer, arrow, edge, rim, core, badge, clip, emblem, emblemDart, divider, words, action, keys, ring, line, halo, splash, outline]
                + dots { layer.contentsScale = scale }
        }
    }

    /// The badge's softer, wider shadow: it lifts the capsule off the page without a rim.
    private static func lift(_ layer: CALayer, _ outline: CGPath) {
        layer.shadowPath = outline
        layer.shadowColor = .black
        layer.shadowOpacity = 0.28
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 2)
    }

    private static func shade(_ layer: CALayer, _ outline: CGPath) {
        layer.shadowPath = outline
        layer.shadowColor = .black
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 2.5
        layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        rescale()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        rescale()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolour()
    }
    @objc private func coloursChanged(_ note: Notification) { recolour() }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        if let spot { quietly { place(for: spot, over: 0) } }
    }

    /// Changes that take effect at once, without the quarter-second animation Core Animation gives every change
    /// of its own accord. What moves is animated explicitly.
    private func quietly(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }

    private static func basic(_ path: String, from: Any?, to: Any?, duration: TimeInterval = 0) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: path)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        return animation
    }

    /// Animations that run together. Each keeps the group's length: one left at zero would get Core Animation's
    /// default of a quarter of a second, and end before the others.
    private static func group(_ animations: [CAAnimation], duration: TimeInterval) -> CAAnimationGroup {
        for animation in animations { animation.duration = duration }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = duration
        return group
    }

    private static func keyframes(_ path: String, _ values: [Double], times: [Double], duration: TimeInterval) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: path)
        animation.values = values
        animation.keyTimes = times.map { NSNumber(value: $0) }
        animation.duration = duration
        return animation
    }
}

/// The agent's mark in SwiftUI, for its round marks in the pane: the same arrowhead as the pointer.
struct AgentMarkShape: Shape {
    /// The dart is put with its weight in the middle, not its box: centred by its box, it looks pushed to the left in
    /// a circle. It is as large as the box it is given would hold it.
    func path(in rect: CGRect) -> Path {
        let dart = AgentMark.dart(), box = dart.boundingBoxOfPath
        let scale = min(rect.width / box.width, rect.height / box.height)
        let weight = AgentMark.weight
        let transform = CGAffineTransform(translationX: rect.midX - weight.x * scale, y: rect.midY - weight.y * scale).scaledBy(x: scale, y: scale)
        return Path(dart).applying(transform)
    }
}

/// A pause sign of two bars, as the system's `pause.fill` draws it. Drawn as a shape, it sits exactly in the middle
/// of a small round mark: the symbol, as text, lands on whole pixels and sits a little low and left there.
struct PauseMarkShape: Shape {
    /// The sign's width for its height.
    nonisolated static let aspect: CGFloat = 0.765

    func path(in rect: CGRect) -> Path {
        let height = min(rect.height, rect.width / Self.aspect), width = height * Self.aspect
        let bar = width * 0.41, corner = bar * 0.22
        let left = rect.midX - width / 2, top = rect.midY - height / 2
        var path = Path()
        for x in [left, left + width - bar] {
            path.addRoundedRect(in: CGRect(x: x, y: top, width: bar, height: height), cornerSize: CGSize(width: corner, height: corner), style: .continuous)
        }
        return path
    }
}

/// The agent's round mark, at the start of the address and in its popover: its dart in white on its colour. While it
/// works a ring turns slowly round it, and while it waits for the person's choice it shows a pause sign.
struct AgentOrb: View {
    var size: CGFloat = 20
    var working = false
    var paused = false
    /// Whether the ring turns, unless Reduce Motion asks for stillness.
    var turning = true

    var body: some View {
        let tint = AgentTint.color
        ZStack {
            Circle().fill(LinearGradient(colors: [tint.mix(with: .white, by: 0.18), tint], startPoint: .top, endPoint: .bottom))
            if paused {
                PauseMarkShape().fill(.white).frame(width: size * 0.283, height: size * 0.37)
            } else {
                AgentMarkShape().fill(.white).frame(width: size * 0.42, height: size * 0.5)
            }
        }
        .frame(width: size, height: size)
        .overlay {
            if working { TurningRing(width: max(1.25, size * 0.06), turning: turning).padding(-max(2.5, size * 0.12)) }
        }
        .shadow(color: tint.opacity(working ? 0.5 : 0), radius: 4)
    }

    /// Three quarters of a ring, once round in three seconds; still where Reduce Motion asks for it.
    private struct TurningRing: View {
        let width: CGFloat
        let turning: Bool
        @State private var turned = false
        var body: some View {
            Circle().trim(from: 0, to: 0.72)
                .stroke(AgentTint.color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(turned ? 270 : -90))
                .animation(turning ? .linear(duration: 3).repeatForever(autoreverses: false) : nil, value: turned)
                .onAppear { if turning { turned = true } }
                .onChange(of: turning) { _, now in turned = now }
        }
    }
}

/// The person's round mark, at the start of the address while they have the browser: a raised hand on grey.
struct PersonOrb: View {
    var size: CGFloat = 20
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            Circle().fill(Color(white: scheme == .dark ? 1 : 0, opacity: scheme == .dark ? 0.14 : 0.08))
            Image(systemName: "hand.raised.fill").font(.system(size: size * 0.48)).foregroundStyle(.primary.opacity(0.8))
        }
        .frame(width: size, height: size)
    }
}
