import AppKit
import QuartzCore

/// The light round the edge of the page the agent drives: a thin line in the agent's colour with a soft glow inside
/// it, warm and pink tints turning slowly round. It is bright while the agent acts in the page, dim while the agent
/// has the browser between steps, and gone when the person has it, the page is not the agent's, or the agent has
/// not stepped for a while.
///
/// Like the pointer it is all Core Animation: the edge and its glow are an image drawn once for a corner and a
/// scale, nine-sliced to any size, over which a conic gradient turns in the render server. Nothing is redrawn while
/// it turns, and nothing runs while it is off. It takes no clicks and is no element for VoiceOver.
final class BrowserGlowView: NSView {
    /// How strongly it shows.
    enum Level: Equatable {
        case off, resting, working

        var opacity: Float {
            switch self {
            case .off: 0
            case .resting: 0.35
            case .working: 1
            }
        }
    }

    /// How long after a step in the page it is at full strength, and how long after the agent's latest step it rests.
    nonisolated static let working: TimeInterval = 2, resting: TimeInterval = 30
    /// The edge's line, how deep its glow reaches into the page, and how long a turn of its colours takes.
    nonisolated static let edge: CGFloat = 1.75, depth: CGFloat = 15, turn: TimeInterval = 6

    /// The level for a page: `agents` whether it is the agent's tab, `acting` whether a command of the agent's runs in
    /// it, `here` the agent's latest step in it, `latest` the latest moment the agent had the browser to itself, by a
    /// step anywhere or the person handing it back.
    nonisolated static func level(owner: BrowserOwner, agents: Bool, paused: Bool, acting: Bool, here: Date?, latest: Date?,
                                  now: Date = .now) -> Level {
        guard owner == .agent, agents else { return .off }
        // The agent waits for the person's choice: the page stays the agent's, dimmed.
        if paused { return .resting }
        if acting || here.map({ now.timeIntervalSince($0) < working }) == true { return .working }
        if latest.map({ now.timeIntervalSince($0) < resting }) == true { return .resting }
        return .off
    }

    /// Whether to leave the turning out, as the system's Reduce Motion asks. The checks set it.
    var reduceMotion: @MainActor () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// The corners of the page it goes round.
    var corner: CGFloat = 0 { didSet { if corner != oldValue { remask() } } }
    /// How it shows now, or is on its way to.
    private(set) var level: Level = .off

    /// What turns: a conic gradient as large as the page's diagonal, seen through the edge's mask.
    let colours = CAGradientLayer()
    private let shape = CALayer()
    private weak var hub: BrowserHub?
    private weak var tab: BrowserTab?
    private var chat: UUID?
    /// When the person last handed the browser back, which counts as a step for the resting light.
    private var handedBack: Date?
    private var owner: BrowserOwner = .agent
    private var waking: Task<Void, Never>?
    /// Which reading of the hub is the latest: an earlier one's change, still on its way, reads nothing again.
    private var watching = 0
    /// The mask's image is for this corner, scale and appearance.
    private var drawn: (corner: CGFloat, scale: CGFloat, dark: Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        colours.type = .conic
        colours.startPoint = CGPoint(x: 0.5, y: 0.5)
        colours.endPoint = CGPoint(x: 0.5, y: 0)
        colours.locations = [0, 0.25, 0.5, 0.75, 1]
        layer?.addSublayer(colours)
        layer?.mask = shape
        layer?.opacity = 0
        isHidden = true
        recolour()
    }
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    /// Follows a chat's agent in a tab: the level comes from the hub, as the mark's ring does, and changes as it does.
    func follow(_ tab: BrowserTab?, chat: UUID?, hub: BrowserHub?) {
        guard tab !== self.tab || chat != self.chat || hub !== self.hub else { return }
        (self.tab, self.chat, self.hub) = (tab, chat, hub)
        owner = chat.flatMap { hub?.owner(of: $0) } ?? .agent
        update(animated: false)
    }

    /// Reads the hub again, and keeps reading it: Observation says when what the level depends on changes, and a
    /// wait wakes it when the time alone changes it.
    private func update(animated: Bool = true) {
        waking?.cancel()
        guard let hub, let chat, let tab else {
            watching += 1
            set(.off, over: 0)
            return
        }
        watching += 1
        let latest = watching
        let (next, wake) = withObservationTracking {
            reading(hub, chat, tab)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.watching == latest else { return }
                self.update()
            }
        }
        let fade: TimeInterval = switch (level, next) {
        case (_, .off): owner == .user ? 0.25 : 0.8
        case (.off, _): 0.3
        case (.working, .resting): 0.6
        default: 0.15
        }
        set(next, over: animated ? fade : 0)
        if let wake {
            waking = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0.05, wake.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                self?.update()
            }
        }
    }

    /// The level now, and when it would change if nothing else did.
    private func reading(_ hub: BrowserHub, _ chat: UUID, _ tab: BrowserTab) -> (Level, Date?) {
        let now = Date.now, owner = hub.owner(of: chat)
        if owner != self.owner {
            if owner == .agent { handedBack = now }
            self.owner = owner
        }
        let group = hub.groups[chat], name = group?.order.first { $0.tab === tab }?.name
        let steps = hub.steps[chat] ?? [], doing = hub.doing[chat]
        let here = steps.last { $0.tab == name }?.time
        // A command at work elsewhere is the agent at work: the page it waits in rests rather than goes.
        let latest = [steps.last?.time, handedBack, doing != nil ? now : nil].compactMap { $0 }.max()
        let level = Self.level(owner: owner, agents: name != nil && group?.agent == name, paused: hub.paused.contains(chat),
                               acting: name != nil && doing?.tab == name, here: here, latest: latest, now: now)
        let wake: Date? = switch level {
        case .working: here.map { $0.addingTimeInterval(Self.working) }
        case .resting: latest.map { $0.addingTimeInterval(Self.resting) }
        case .off: nil
        }
        return (level, wake.flatMap { $0 > now ? $0 : nil })
    }

    /// Shows the level, fading to it over a time.
    func set(_ next: Level, over duration: TimeInterval) {
        guard let layer else { return }
        let was = level
        level = next
        quietly {
            let now = layer.presentation()?.opacity ?? layer.opacity
            layer.opacity = next.opacity
            if duration > 0, abs(now - next.opacity) > 0.001 {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = now
                fade.toValue = next.opacity
                fade.duration = duration
                fade.timingFunction = CAMediaTimingFunction(name: next == .off ? .easeIn : .easeOut)
                layer.add(fade, forKey: "fade")
            } else {
                layer.removeAnimation(forKey: "fade")
            }
        }
        if next != .off {
            isHidden = false
            remask()
            spin()
        } else if was != .off || !isHidden {
            // Once it has faded, nothing of it is left to draw or turn.
            let wait = duration
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard let self, self.level == .off else { return }
                self.colours.removeAnimation(forKey: "turn")
                self.isHidden = true
            }
        }
    }

    /// The colours turn once every six seconds, unless Reduce Motion asks for stillness.
    private func spin() {
        if reduceMotion() {
            colours.removeAnimation(forKey: "turn")
            return
        }
        guard colours.animation(forKey: "turn") == nil else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = Self.turn
        turn.repeatCount = .infinity
        colours.add(turn, forKey: "turn")
    }

    // MARK: Drawing

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        place()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        remask()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolour()
        remask()
    }

    private func place() {
        quietly {
            let side = ceil(hypot(bounds.width, bounds.height))
            colours.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            colours.position = CGPoint(x: bounds.midX, y: bounds.midY)
            shape.frame = bounds
        }
    }

    /// The agent's colour with a lighter tint and a pink one between, round the circle: lavender and orchid for its
    /// violet, never towards the person's blue; warm and pink for coral.
    private func recolour() {
        var tint = NSColor(srgbRed: 0.52, green: 0.36, blue: 0.92, alpha: 1)
        effectiveAppearance.performAsCurrentDrawingAppearance { tint = AgentTint.ns.usingColorSpace(.sRGB) ?? AgentTint.ns }
        let coral = AgentTint.clashes(with: NSColor.controlAccentColor)
        let light = coral ? NSColor(srgbRed: 1, green: 0.75, blue: 0.35, alpha: 1) : NSColor(srgbRed: 0.8, green: 0.68, blue: 1, alpha: 1)
        let pink = coral ? NSColor(srgbRed: 0.95, green: 0.35, blue: 0.55, alpha: 1) : NSColor(srgbRed: 0.95, green: 0.38, blue: 0.78, alpha: 1)
        let mixed = { (other: NSColor, part: CGFloat) in (tint.blended(withFraction: part, of: other) ?? tint).cgColor }
        quietly { colours.colors = [tint.cgColor, mixed(light, 0.45), tint.cgColor, mixed(pink, 0.35), tint.cgColor] }
    }

    /// The mask: the edge and the glow inside it, for the corner, the screen's scale and the appearance, stretched
    /// to the view's size between its corners.
    private func remask() {
        guard level != .off || !isHidden else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if let drawn, drawn.corner == corner, drawn.scale == scale, drawn.dark == dark { return }
        drawn = (corner, scale, dark)
        let image = Self.mask(corner: corner, scale: scale, glow: dark ? 0.7 : 0.55)
        let side = CGFloat(image.width) / scale, inset = (side - 1) / 2
        quietly {
            shape.contents = image
            shape.contentsScale = scale
            shape.contentsCenter = CGRect(x: inset / side, y: inset / side, width: 1 / side, height: 1 / side)
            place()
        }
    }

    /// A square with the rounded edge and its inner glow at its corners and a point of nothing in the middle, which
    /// the layer stretches. `glow` is how strong the glow is at the edge.
    nonisolated static func mask(corner: CGFloat, scale: CGFloat, glow: CGFloat) -> CGImage {
        let reach = max(corner, 0) + depth + edge + 2, side = reach * 2 + 1
        let pixels = Int(ceil(side * scale))
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: scale, y: scale)
        let box = CGRect(x: 0, y: 0, width: side, height: side)
        let round = CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil)
        // The glow: the shadow of everything outside the edge, cast inwards, inside the edge only. Core Graphics
        // blurs shadows in pixels, not points.
        context.saveGState()
        context.addPath(round)
        context.clip()
        let outside = CGMutablePath()
        outside.addRect(box.insetBy(dx: -depth * 3, dy: -depth * 3))
        outside.addPath(round)
        context.setShadow(offset: .zero, blur: depth * scale, color: CGColor(gray: 0, alpha: min(1, glow * 1.6)))
        context.addPath(outside)
        context.fillPath(using: .evenOdd)
        context.restoreGState()
        // The line itself, inside the edge.
        let inset = edge / 2
        let line = CGPath(roundedRect: box.insetBy(dx: inset, dy: inset), cornerWidth: max(0, corner - inset), cornerHeight: max(0, corner - inset),
                          transform: nil)
        context.addPath(line)
        context.setLineWidth(edge)
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
        context.strokePath()
        return context.makeImage()!
    }

    private func quietly(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }
}
