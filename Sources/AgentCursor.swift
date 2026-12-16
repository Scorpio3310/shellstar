import SwiftUI
import AppKit
import QuartzCore

/// The shape of the agent's pointer: a symmetric arrowhead with a notched back and no stem, aimed up and to the
/// left, so that it reads as a pointer at once and cannot pass for the system's arrow, which is the person's own.
enum AgentMark {
    /// The arrowhead with its tip at the origin and its body towards +x and +y (down and right when y grows downwards).
    nonisolated static func dart() -> CGPath {
        func at(_ degrees: CGFloat, _ length: CGFloat) -> CGPoint {
            CGPoint(x: cos(degrees * .pi / 180) * length, y: sin(degrees * .pi / 180) * length)
        }
        // Tip, left wing, notch, right wing, around an axis 58° below the horizontal. An asymmetric one, like the
        // system arrow without its stem, reads as a triangle that points to the right.
        let corners = [CGPoint.zero, at(81.5, 21), at(58, 12.8), at(34.5, 21)]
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
}

/// The agent's pointer, drawn over the web view: it glides to where the agent clicks, shows the press,
/// and carries the harness's name. It never takes a click or a key; the person's own pointer is untouched.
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
    /// Whether to leave movement out, as the system's Reduce Motion asks. The checks set it.
    var reduceMotion: @MainActor () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Where the pointer's tip is, or is on its way to, in the view's points from its top left. Nil before the first glide.
    private(set) var spot: CGPoint?
    /// Whether the pointer is up, or on its way up.
    private(set) var showing = false
    /// Whether the typing mark is up.
    private(set) var keying = false
    /// How many presses were shown.
    private(set) var presses = 0

    /// What moves with the tip: the arrow, the name and the typing mark.
    let pointer = CALayer()
    /// The arrow alone, which a press squeezes towards its tip.
    let arrow = CALayer()
    /// The name, in the accent colour.
    let badge = CALayer()
    /// Three dots by the name while keys are typed.
    let keys = CALayer()
    /// The ring a press leaves where it happened, in the accent colour with a white halo. It stays there when
    /// the pointer moves on.
    let ring = CALayer()
    private let edge = CAShapeLayer(), rim = CAShapeLayer(), core = CAShapeLayer(), splash = CAShapeLayer()
    private let line = CAShapeLayer(), halo = CAShapeLayer()
    private let words = CATextLayer()
    private let dots = (0 ..< 3).map { _ in CALayer() }
    private var fading: Task<Void, Never>?, quieting: Task<Void, Never>?

    /// How much larger than the view's own points the pointer is drawn: a page shown smaller than its size scales
    /// this view with it, and the pointer, its name and its ring keep their size on screen.
    var magnify: CGFloat = 1 {
        didSet {
            if !magnify.isFinite || magnify <= 0 { magnify = 1 }
            if magnify != oldValue { remagnify() }
        }
    }

    static let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
    /// Where the name starts, from the tip: below the arrow and to its right.
    static let badgeOffset = CGPoint(x: 10, y: 16)
    static let badgeHeight: CGFloat = 18, badgePadding: CGFloat = 7, badgeWidest: CGFloat = 180
    static let keysSize = CGSize(width: 26, height: 14)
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
    /// not up fades in on the way: from where it rested, or from a little way off the first time.
    func glide(to point: CGPoint) async {
        fading?.cancel()
        let reduce = reduceMotion(), shown = showing
        let from = start(toward: point)
        let distance = hypot(point.x - from.x, point.y - from.y)
        let duration = reduce || distance < 1 ? 0 : Self.duration(for: distance)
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

    /// Three dots by the name while keys are typed. Each call keeps them a little longer.
    func typing() {
        // Before any click there is no place where keys would go to show them at.
        guard spot != nil else { return }
        fading?.cancel()
        let reduce = reduceMotion()
        quietly {
            if !showing { appear(over: 0.15) }
            if !keying {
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

    /// Fades the pointer out now, as the idle time does.
    func hide() {
        fading?.cancel()
        stopTyping()
        guard showing else { return }
        showing = false
        quietly {
            let now = pointer.presentation()?.opacity ?? pointer.opacity
            pointer.opacity = 0
            let fade = Self.basic("opacity", from: now, to: 0, duration: 0.45)
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            pointer.add(fade, forKey: "fade")
        }
    }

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

    private func stopTyping() {
        quieting?.cancel()
        guard keying else { return }
        keying = false
        quietly {
            let now = keys.presentation()?.opacity ?? keys.opacity
            keys.opacity = 0
            keys.add(Self.basic("opacity", from: now, to: 0, duration: 0.25), forKey: "fade")
            // The dots' endless wave stops with the mark, so that nothing runs while it is not seen.
            for dot in dots { dot.removeAllAnimations() }
        }
    }

    private func countdown() {
        fading?.cancel()
        let delay = idle
        fading = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    /// Puts the name and the typing mark beside the tip, on the side where they fit in the view.
    private func place(for tip: CGPoint, over duration: TimeInterval) {
        let named = !badge.isHidden, width = named ? badge.bounds.width : 0, gap: CGFloat = 3
        let room = width + (named ? gap : 0) + Self.keysSize.width
        // The layers are in the pointer's own units, `magnify` of the view's each.
        let m = magnify
        let right = tip.x + (Self.badgeOffset.x + room) * m <= bounds.width - 2 || tip.x < bounds.width / 2
        let below = tip.y + (Self.badgeOffset.y + Self.badgeHeight) * m <= bounds.height - 2 || tip.y < bounds.height / 2
        let top = below ? Self.badgeOffset.y : -(Self.badgeHeight + 5)
        let name = CGPoint(x: right ? Self.badgeOffset.x : -(width + 4), y: top)
        let markX = right ? (named ? name.x + width + gap : name.x) : (named ? name.x - gap - Self.keysSize.width : -(Self.keysSize.width + 4))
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
            // A dark hairline outside a white rim around the accent colour: one of the three stands out on any page.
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
            badge.borderColor = CGColor(gray: 1, alpha: 0.95)
            badge.borderWidth = 1.25
            words.font = Self.font
            words.fontSize = Self.font.pointSize
            words.alignmentMode = .center
            words.truncationMode = .end
            words.isWrapped = false
            badge.addSublayer(words)

            keys.bounds = CGRect(origin: .zero, size: Self.keysSize)
            keys.cornerRadius = Self.keysSize.height / 2
            keys.borderColor = CGColor(gray: 1, alpha: 0.95)
            keys.borderWidth = 1.25
            keys.opacity = 0
            Self.shade(keys, CGPath(roundedRect: keys.bounds, cornerWidth: keys.cornerRadius, cornerHeight: keys.cornerRadius, transform: nil))
            for (index, dot) in dots.enumerated() {
                dot.bounds = CGRect(x: 0, y: 0, width: 3.2, height: 3.2)
                dot.cornerRadius = 1.6
                dot.position = CGPoint(x: Self.keysSize.width / 2 + CGFloat(index - 1) * 5.5, y: Self.keysSize.height / 2)
                keys.addSublayer(dot)
            }

            let circle = CGPath(ellipseIn: CGRect(x: -16, y: -16, width: 32, height: 32), transform: nil)
            // The halo is what shows the ring on a page in the accent colour.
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

            pointer.addSublayer(arrow)
            pointer.addSublayer(badge)
            pointer.addSublayer(keys)
            pointer.opacity = 0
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
            if let spot { place(for: spot, over: 0) }
        }
    }

    private func relabel() {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let measured = (text as NSString).size(withAttributes: [.font: Self.font]).width
        let width = text.isEmpty ? 0 : min(Self.badgeWidest, ceil(measured) + Self.badgePadding * 2)
        let height = Self.badgeHeight, line = ceil(Self.font.ascender - Self.font.descender + Self.font.leading)
        quietly {
            words.string = text
            badge.isHidden = text.isEmpty
            badge.bounds = CGRect(x: 0, y: 0, width: width, height: height)
            words.frame = CGRect(x: Self.badgePadding, y: (height - line) / 2, width: max(0, width - Self.badgePadding * 2), height: line)
            Self.shade(badge, CGPath(roundedRect: badge.bounds, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil))
            place(for: spot ?? .zero, over: 0)
        }
    }

    /// The accent colour of the system, and ink for the name that reads on it.
    private func recolour() {
        var accent = NSColor.systemBlue
        effectiveAppearance.performAsCurrentDrawingAppearance {
            accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        }
        let paint = accent.cgColor, ink = Self.ink(on: accent)
        quietly {
            core.fillColor = paint
            badge.backgroundColor = paint
            keys.backgroundColor = paint
            line.strokeColor = paint
            splash.fillColor = paint.copy(alpha: 0.5)
            words.foregroundColor = ink
            for dot in dots { dot.backgroundColor = ink }
        }
    }

    /// White on most accent colours, and nearly black on the light ones (yellow), whichever reads better.
    nonisolated static func ink(on colour: NSColor) -> CGColor {
        let rgb = colour.usingColorSpace(.sRGB) ?? colour
        func linear(_ value: CGFloat) -> CGFloat { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        return luminance > 0.45 ? CGColor(gray: 0.1, alpha: 1) : .white
    }

    private func rescale() {
        // Magnified as much as the page is made smaller, a layer's point is still one of the screen's.
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        quietly {
            for layer in [pointer, arrow, edge, rim, core, badge, words, keys, ring, line, halo, splash] + dots { layer.contentsScale = scale }
        }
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
    func path(in rect: CGRect) -> Path {
        let dart = AgentMark.dart(), box = dart.boundingBoxOfPath
        let scale = min(rect.width / box.width, rect.height / box.height)
        let transform = CGAffineTransform(translationX: rect.midX - box.midX * scale, y: rect.midY - box.midY * scale).scaledBy(x: scale, y: scale)
        return Path(dart).applying(transform)
    }
}

/// The strip above the page that says who has the browser: "Codex is using the browser · Take Over",
/// or "You have the browser · Hand Back".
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
    @Environment(\.accessibilityReduceMotion) private var still

    /// How long after a step the dot says the agent is at work.
    static let lively: TimeInterval = 2

    /// What the bar says, and its button, for whoever has the browser.
    static func words(_ owner: BrowserOwner, _ harness: String) -> (text: String, button: String, help: String) {
        switch owner {
        case .agent: ("\(harness) is using the browser", "Take Over",
                      "Use the page yourself. \(harness) can still read it, but acts in it only after you hand it back.")
        case .user: ("You have the browser. \(harness) waits.", "Hand Back", "Let \(harness) use the browser again")
        }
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
        if hub.frontTab(chat) != nil {
            let owner = hub.owner(of: chat), away = owner == .agent ? Self.elsewhere(hub, chat) : nil
            let words = Self.words(owner, harness)
            let text = away.map { "\(harness) is using \($0)" } ?? words.text
            let latest = stepped ?? hub.steps[chat]?.last?.time
            HStack(spacing: 7) {
                Group {
                    if owner == .agent {
                        AgentMarkShape().fill(.tint).frame(width: 11, height: 13)
                    } else {
                        Image(systemName: "hand.point.up.left.fill").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 16).accessibilityHidden(true)
                Text(Self.emphasis(text, harness)).lineLimit(1).truncationMode(.tail)
                if owner == .agent {
                    Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(.tint)
                        .symbolEffect(.pulse, options: .repeat(.continuous), isActive: live && !still)
                        .opacity(live ? 1 : 0)
                        .help("\(harness) is at work in the page")
                        .accessibilityLabel("At work")
                        .accessibilityHidden(!live)
                }
                Spacer(minLength: 8)
                if let away {
                    Button("Show") { hub.follow(chat) }.help("Show \(away), where \(harness) is, and follow it from tab to tab")
                }
                if owner == .agent {
                    Button(words.button) { Self.act(owner, hub, chat) }.help(words.help)
                } else {
                    // While the person has the browser the agent waits, so giving it back is the thing to do next.
                    Button(words.button) { Self.act(owner, hub, chat) }.buttonStyle(.borderedProminent).help(words.help)
                }
            }
            .controlSize(.small)
            .font(.callout)
            .padding(.leading, 8).padding(.trailing, 6)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(owner == .agent ? AnyShapeStyle(.tint.opacity(0.09)) : AnyShapeStyle(.clear))
            .animation(.easeOut(duration: 0.2), value: owner)
            .task(id: latest) { await follow(latest) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Browser control")
        }
    }

    /// The harness's name stands out in the sentence.
    private static func emphasis(_ text: String, _ harness: String) -> AttributedString {
        var styled = AttributedString(text)
        if !harness.isEmpty, let range = styled.range(of: harness) { styled[range].inlinePresentationIntent = .stronglyEmphasized }
        return styled
    }

    /// The dot comes with a step and goes two seconds after the last one: one wait per step, no timer that ticks.
    private func follow(_ latest: Date?) async {
        let left = latest.map { Self.lively - Date.now.timeIntervalSince($0) } ?? 0
        withAnimation(.easeOut(duration: 0.15)) { live = left > 0 }
        guard left > 0 else { return }
        try? await Task.sleep(for: .seconds(left))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.4)) { live = false }
    }
}
