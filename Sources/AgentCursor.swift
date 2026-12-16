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

    /// Glides from where the pointer is, along a slight curve, and returns once it is there. A pointer that is
    /// not up fades in on the way: from where it rested, or from a little way off the first time. A glide away from
    /// the outlined element takes the outline away.
    func glide(to point: CGPoint) async {
        fading?.cancel()
        let reduce = reduceMotion(), shown = showing
        let from = start(toward: point)
        let distance = hypot(point.x - from.x, point.y - from.y)
        let duration = reduce || distance < 1 ? 0 : Self.duration(for: distance)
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
    /// with the square root, as a hand's movement does.
    nonisolated static func duration(for distance: CGFloat) -> TimeInterval {
        0.08 + 0.17 * min(1, (max(0, distance) / 900).squareRoot())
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

    /// The dart in the mark's circle, as the strip's round mark has it: centred by its weight, about half the circle tall.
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

/// The agent's mark in SwiftUI, for the strip above the page: the same arrowhead as the pointer.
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

/// The strip above the page that says who has the browser and what the agent does in it: "Codex is driving this
/// tab · Take Over", "You have the browser · Hand Back", or for a few seconds after the person wrote in the chat,
/// "Codex has the browser again · you wrote in the chat · Take Over".
struct BrowserControlBar: View {
    let state: PickerState
    let chat: OpenChat
    /// The checks' and the pictures' hub, in place of the window's.
    @Environment(\.browserHub) private var standIn
    var body: some View {
        BrowserControlStrip(hub: standIn ?? state.browsers, chat: chat.id, harness: chat.harness.name)
    }
}

/// The bar with its hub handed in, so that the checks can draw it with a hub that keeps nothing on disk.
struct BrowserControlStrip: View {
    let hub: BrowserHub
    let chat: UUID
    let harness: String
    /// When the agent's latest step came. Nil reads the hub's steps; the pictures set it.
    var stepped: Date? = nil
    @State private var live = false
    @State private var narrow = false
    @Environment(\.accessibilityReduceMotion) private var still

    /// How long after a step the strip says the agent is at work.
    static let lively: TimeInterval = 2
    static let height: CGFloat = 36
    /// Under this width the Show button is its symbol alone, after the sentence has given what it can.
    nonisolated static let narrowest: CGFloat = 560

    /// What the strip says.
    enum Mode: Equatable {
        /// The agent acts in the tab the pane shows.
        case driving
        /// The agent has the browser and waits for its next step.
        case waiting
        /// The agent's tab is not the one the pane shows: what it does there in a word or two, and the tab by its
        /// title and its name. `working`: it acts now or did a moment ago; else it waits there.
        case away(verb: String?, title: String, tab: String, working: Bool = true)
        /// The person clicked in the page while the agent had it, and the agent waits for their choice.
        case paused
        /// The person took over.
        case person
        /// The person wrote in the chat while they had the browser, which handed it back a moment ago. Take Over
        /// keeps it theirs.
        case wroteBack

        var owner: BrowserOwner { self == .person ? .user : .agent }
    }

    /// What the strip is about now: whoever has the browser, and what the agent does.
    static func mode(_ hub: BrowserHub, _ chat: UUID, live: Bool) -> Mode {
        if hub.owner(of: chat) == .user { return .person }
        if hub.paused.contains(chat) { return .paused }
        let doing = hub.doing[chat]
        if let tab = elsewhere(hub, chat) {
            return .away(verb: doing.flatMap { $0.tab == tab ? $0.verb : nil }, title: hub.title(chat, tab), tab: tab,
                         working: doing != nil || live)
        }
        // For a few seconds after the person's words in the chat handed the browser back, and until the agent acts, the
        // strip says why the agent has it.
        if hub.wroteBack.contains(chat) { return .wroteBack }
        return doing != nil || live ? .driving : .waiting
    }

    /// What the strip says in a mode: its sentence, what follows it in grey, its button and the button's help.
    static func words(_ mode: Mode, _ harness: String) -> (text: String, aside: String, button: String, help: String) {
        let takeOver = "Use the page yourself. \(harness) can still read it, but acts in it only after you hand it back."
        switch mode {
        case .driving: return ("\(harness) is driving this tab", "", "Take Over", takeOver)
        case .waiting: return ("\(harness) has the browser", "waiting for its next step", "Take Over", takeOver)
        case .away(let verb, let title, _, let working):
            return working ? ("\(harness) is \(verb ?? "working") in \(title)", "", "Take Over", takeOver)
                : ("\(harness) has the browser", "waiting in \(title)", "Take Over", takeOver)
        case .paused: return ("\(harness) paused", "until you choose", "Take Over", takeOver)
        case .person: return ("You have the browser", "\(harness) waits", "Hand Back", "Let \(harness) use the browser again")
        case .wroteBack: return ("\(harness) has the browser again", "you wrote in the chat", "Take Over", takeOver)
        }
    }
    /// The sentence as VoiceOver reads it and its help shows it, with the agent's tab by its name too.
    static func spoken(_ mode: Mode, _ harness: String) -> String {
        let words = words(mode, harness)
        let sentence = words.aside.isEmpty ? words.text : "\(words.text), \(words.aside)"
        if case .away(_, _, let tab, _) = mode { return "\(sentence), tab \(tab)" }
        return sentence
    }
    /// What VoiceOver says when the browser changes hands.
    static func announcement(_ owner: BrowserOwner, _ harness: String) -> String {
        owner == .user ? "You have the browser" : "\(harness) has the browser"
    }
    /// What the button drawn for an owner does. It is the owner it was drawn for that counts, not the one at the
    /// time of the click: a Take Over that the person clicks just after clicking into the page must not hand back.
    static func act(_ owner: BrowserOwner, _ hub: BrowserHub, _ chat: UUID) {
        switch owner {
        case .agent: hub.takeOver(chat)
        case .user: hub.handBack(chat)
        }
    }
    /// Whether a step came in the last two seconds.
    static func live(since last: Date?, now: Date = .now) -> Bool {
        guard let last else { return false }
        return now.timeIntervalSince(last) < lively
    }

    /// The agent's tab while the pane shows another one, so that the bar can say where the agent is.
    static func elsewhere(_ hub: BrowserHub, _ chat: UUID) -> String? {
        guard let group = hub.groups[chat], group.order.count > 1, group.agentRecord != nil, group.agent != group.front else { return nil }
        return group.agent
    }

    var body: some View {
        // A title that changes in the agent's tab shows at once.
        let _ = hub.revision
        if hub.frontTab(chat) != nil {
            let latest = stepped ?? hub.steps[chat]?.last?.time
            // The step a command just made counts at once: `live` follows it only a moment later, and the strip would
            // flick to waiting between the command's end and then.
            let mode = Self.mode(hub, chat, live: live || Self.live(since: latest)), owner = mode.owner
            let words = Self.words(mode, harness)
            let busy = mode == .driving || { if case .away(_, _, _, true) = mode { true } else { false } }()
            HStack(spacing: 9) {
                Group {
                    if owner == .agent {
                        AgentOrb(working: busy, paused: mode == .paused, turning: !still)
                            .opacity(busy || mode == .paused ? 1 : 0.85)
                    } else {
                        PersonOrb()
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("At work")
                .accessibilityHidden(!busy)
                Text(Self.styled(mode, harness))
                    .lineLimit(1).truncationMode(.tail)
                    .help(Self.spoken(mode, harness))
                    .accessibilityLabel(Self.spoken(mode, harness))
                Spacer(minLength: 8)
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 6) {
                        if case .away(_, let title, let tab, _) = mode {
                            StripButton(title: "Show", symbol: "arrow.up.right.square", iconOnly: narrow) { hub.follow(chat) }
                                .help("Show \(title) (\(tab)), where \(harness) is, and follow it from tab to tab")
                        }
                        // While the person has the browser the agent waits, so giving it back is the thing to do next.
                        StripButton(title: words.button, symbol: owner == .agent ? "hand.raised" : "arrow.uturn.left", prominent: owner == .user) {
                            Self.act(owner, hub, chat)
                        }
                        .help(words.help)
                    }
                }
                .fixedSize()
            }
            .font(.system(size: 12))
            .padding(.leading, 10).padding(.trailing, 7)
            .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height)
            .background { Self.wash(mode) }
            .overlay(alignment: .bottom) {
                // The strip's own edge: the agent's colour while it has the browser, a hairline while the person has it.
                Rectangle().fill(owner == .agent ? AnyShapeStyle(AgentTint.color.opacity(0.35)) : AnyShapeStyle(.separator))
                    .frame(height: 0.5)
            }
            .onGeometryChange(for: Bool.self) { $0.size.width < Self.narrowest } action: { narrow = $0 }
            .animation(.easeOut(duration: 0.2), value: mode)
            .onChange(of: owner) { _, now in
                AccessibilityNotification.Announcement(mode == .wroteBack ? Self.spoken(mode, harness) : Self.announcement(now, harness)).post()
            }
            .task(id: latest) { await follow(latest) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Browser control")
        }
    }

    /// The agent's colour, strong at the start and almost gone at the end; fainter while it waits. Nothing while the
    /// person has the browser.
    @ViewBuilder static func wash(_ mode: Mode) -> some View {
        if mode != .person {
            let strong = [.waiting, .paused, .wroteBack].contains(mode) ? 0.10 : 0.17
            LinearGradient(colors: [AgentTint.color.opacity(strong), AgentTint.color.opacity(0.03)], startPoint: .leading, endPoint: .trailing)
        }
    }

    /// The sentence with the harness's name, the tab's title and the person's own part in semibold, and the aside
    /// after it in grey.
    static func styled(_ mode: Mode, _ harness: String) -> AttributedString {
        let words = words(mode, harness)
        var text = AttributedString(words.text)
        let strong: [String] = switch mode {
        case .person: [words.text]
        case .away(_, let title, _, _): [harness, title]
        default: [harness]
        }
        for part in strong where !part.isEmpty {
            if let range = text.range(of: part, options: part == harness ? [] : .backwards) { text[range].font = .system(size: 12, weight: .semibold) }
        }
        if !words.aside.isEmpty {
            var aside = AttributedString("  ·  " + words.aside)
            aside.foregroundColor = .secondary
            text += aside
        }
        return text
    }

    /// The ring comes with a step and goes two seconds after the last one: one wait per step, no timer that ticks.
    private func follow(_ latest: Date?) async {
        let left = latest.map { Self.lively - Date.now.timeIntervalSince($0) } ?? 0
        withAnimation(.easeOut(duration: 0.15)) { live = left > 0 }
        guard left > 0 else { return }
        try? await Task.sleep(for: .seconds(left))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.4)) { live = false }
    }
}

/// The agent's round mark at the start of the strip: its dart in white on its colour. While it works a ring turns
/// slowly round it, and while it waits for the person's choice it shows a pause sign.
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

    /// Three quarters of a ring, once round in three seconds.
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

/// The person's round mark at the start of the strip while they have the browser: a raised hand on grey.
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

/// A button of the strip: a symbol and a word on Liquid Glass. The prominent one is filled with the agent's deeper colour.
struct StripButton: View {
    let title: String
    let symbol: String
    var prominent = false
    /// The symbol alone, in a narrow pane. VoiceOver still says the word.
    var iconOnly = false
    let action: () -> Void

    var body: some View {
        let deep = AgentTint.deep
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                if !iconOnly { Text(title).font(.system(size: 12, weight: .medium)) }
            }
            .padding(.horizontal, iconOnly ? 7 : 11)
            .frame(height: 24)
            // The label's own colours: glass otherwise makes them vibrant, which it can only work out on screen.
            .foregroundStyle(prominent ? Color.white : Color(nsColor: .labelColor))
            .background {
                if prominent {
                    Capsule().fill(LinearGradient(colors: [deep.mix(with: .white, by: 0.12), deep], startPoint: .top, endPoint: .bottom))
                        .shadow(color: deep.opacity(0.35), radius: 3, y: 1)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // The prominent one's colour is its fill: a tinted glass draws nothing at all off screen, in the checks' pictures.
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel(title)
    }
}
