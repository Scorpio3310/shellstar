import AppKit
import SwiftUI

extension AsterScene {
    /// What Aster does beside a new version in the Software Update window: the same each time the window opens for it, and never what
    /// it did for the version before. So a new number in front has things of its own: with 1.0.9 before it, 1.1.0 can't know which of
    /// the usual ones that was. Prereleases have theirs too, in turn within a stage.
    static func greeting(_ version: String) -> AsterScene {
        guard let version = AppVersion(version) else { return .hello }
        if let early = version.prerelease { return early.number.isMultiple(of: 2) ? .watches : .edits }
        if version.patch > 0 { return usual[(version.patch + 1) % usual.count] }
        return version.minor > 0 ? (version.minor.isMultiple(of: 2) ? .browses : .writes) : .done
    }
    /// It waves, reads, thinks, types and sleeps.
    private static let usual: [AsterScene] = [.hello, .reads, .thinks, .runs, .sleeps]
}

/// Aster in the head of the Software Update window, twice as large as over the composer and with two small ones beside it. It moves as
/// it does there: Core Animation is given all of it once, after twenty seconds it is calm, and nothing goes on where nobody sees it.
final class AsterGreeting: NSView {
    /// A cell in points, of the big star and of the small ones: whole pixels on any screen.
    static let cell: CGFloat = 3, small: CGFloat = 2
    static let crew = 2
    /// How much room the small ones have before the star.
    static let before = CGFloat(crew * AsterArt.apart) * small

    var wishes: @MainActor () -> AsterView.Wishes = { .now }
    /// Whether anything of its window can be seen.
    var seen: @MainActor (NSWindow) -> Bool = { $0.occlusionState.contains(.visible) }
    /// Settings › Appearance › Let Aster Move. Off, it is as with Reduce Motion.
    var moves = true { didSet { if moves != oldValue { play() } } }
    var scene: AsterScene {
        didSet {
            guard scene != oldValue else { return }
            run = nil
            arrange()
            play()
        }
    }

    /// The big star with its thing, and the small ones, each cut off at the line they stand on.
    let star = CALayer(), little = CALayer()
    private(set) var parts: [AsterPart.Name: AsterView.Part] = [:], others: [[AsterPart.Name: AsterView.Part]] = Array(repeating: [:], count: crew)
    /// What it does since the window was opened. Covered meanwhile, it goes on where it would be by then.
    private(set) var run: AsterRun?
    private var pictures: [AsterPicture: CGImage] = [:], ink = AsterInk(dark: false)
    private var watchers: [(NotificationCenter, NSObjectProtocol)] = []

    init(scene: AsterScene) {
        self.scene = scene
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        setAccessibilityElement(false)
        for one in [star, little] {
            one.masksToBounds = true
            one.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
            layer?.addSublayer(one)
        }
        arrange()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }

    /// It is as wide as what it has beside it needs, so that this ends where the window's words do.
    private func arrange() {
        let high = CGFloat(AsterArt.high)
        star.frame = CGRect(x: Self.before, y: 0, width: CGFloat(AsterArt.wide) * Self.cell, height: high * Self.cell)
        little.frame = CGRect(x: 0, y: 0, width: Self.before, height: high * Self.small)
        setFrameSize(intrinsicContentSize)
        invalidateIntrinsicContentSize()
    }
    override var intrinsicContentSize: NSSize { NSSize(width: Self.room(scene), height: CGFloat(AsterArt.high) * Self.cell) }
    /// How wide a scene is with the small ones before it.
    static func room(_ scene: AsterScene) -> CGFloat {
        if let wide = rooms[scene] { return wide }
        let wide = before + CGFloat(max(AsterFilm.outline(scene).reach, AsterArt.flat(sky(scene, 9)).reach)) * cell
        rooms[scene] = wide
        return wide
    }
    private static var rooms: [AsterScene: CGFloat] = [:]
    override func isAccessibilityElement() -> Bool { false }
    /// A click there is the head's.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: When it moves

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for (center, watcher) in watchers { center.removeObserver(watcher) }
        watchers = []
        guard let window else { return play() }
        let changed: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.play() } }
        for (center, name, object) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, nil),
                                       (NotificationCenter.default, .NSProcessInfoPowerStateDidChange, nil),
                                       (NotificationCenter.default, NSWindow.didChangeOcclusionStateNotification, window)] as [(NotificationCenter, Notification.Name, NSWindow?)] {
            watchers.append((center, center.addObserver(forName: name, object: object, queue: .main, using: changed)))
        }
        play()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        play()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        play()
    }

    /// Shows it as it is now, and gives Core Animation how it goes on.
    private func play() {
        let wish = wishes(), next = AsterInk.of(effectiveAppearance, strong: wish.strong)
        if next != ink { (ink, pictures) = (next, [:]) }
        let now = CACurrentMediaTime(), visible = window.map(seen) ?? false
        // The window was closed: the next time it begins anew.
        if window?.isVisible == false, !visible { run = nil }
        guard visible, !wish.still, moves else {
            let done: [(AsterTrack, Double)] = AsterFilm.tracks(from: 0, to: 0, pixels: pixels(Self.cell)) { [scene] _ in AsterMotion.still(scene) + Self.sky(scene, 9) }.map { ($0, 0) }
            parts = lay([], done, 0, on: parts, in: star, cell: Self.cell)
            for place in others.indices {
                var one = AsterMotion.still(place, .works)
                one.x -= 3
                others[place] = lay([], AsterFilm.tracks(from: 0, to: 0, pixels: pixels(Self.small)) { [one] _ in [one] }.map { ($0, 0) }, 0, on: others[place], in: little, cell: Self.small)
            }
            little.sublayers = others.flatMap { $0.values.map(\.outer) }
            return
        }
        let run = run ?? {
            var run = AsterRun(scene, begun: now)
            if scene == .done { run.sky = (AsterMotion.sign, now) }
            return run
        }()
        self.run = run
        let reel = AsterFilm.reel(run, from: now, pixels: pixels(Self.cell))
        parts = lay(reel.once, reel.after, reel.ends, on: parts, in: star, cell: Self.cell)
        for place in others.indices {
            // They come up once the big one is there.
            let came = run.begun + 0.6 + 0.16 * Double(place), one = AsterFilm.Small(place: place, state: .works, came: came, turned: came), ends = max(one.ends, now), pixels = pixels(Self.small)
            others[place] = lay(now < one.ends ? AsterFilm.tracks(from: now, to: ends, pixels: pixels, one.parts) : [],
                                AsterFilm.tracks(from: ends, to: ends + AsterFilm.Small.round, pixels: pixels, one.parts).map { ($0, AsterFilm.Small.round) }, ends, on: others[place], in: little, cell: Self.small)
        }
        little.sublayers = others.flatMap { $0.values.map(\.outer) }
    }
    private static func sky(_ scene: AsterScene, _ s: Double) -> [AsterPart] { scene == .done ? AsterMotion.sky(AsterMotion.sign, s) : [] }
    private var dense: CGFloat { window?.backingScaleFactor ?? 2 }
    private func pixels(_ cell: CGFloat) -> Int { max(1, Int((cell * dense).rounded())) }
    private func lay(_ once: [AsterTrack], _ after: [(AsterTrack, Double)], _ ends: Double, on parts: [AsterPart.Name: AsterView.Part], in host: CALayer, cell: CGFloat) -> [AsterPart.Name: AsterView.Part] {
        let left = host === little ? Self.before : 0
        let (next, order) = AsterView.lay(once, after.map { (track: $0.0, long: $0.1) }, ends, on: parts, cell: cell, dense: dense, from: { _ in left }) { picture in
            if pictures[picture] == nil { pictures[picture] = AsterArt.cells(picture).image(ink) }
            return pictures[picture]
        }
        if host === star { host.sublayers = order.compactMap { next[$0]?.outer } }
        return next
    }

    /// Every layer that may move, for the checks.
    var layers: [CALayer] { ([parts] + others).flatMap(\.values).flatMap { $0.outer === $0.inner ? [$0.inner] : [$0.outer, $0.inner] } }
}

/// Aster's greeting in SwiftUI.
struct AsterGreetingFigure: NSViewRepresentable {
    var scene: AsterScene
    var moves = true

    func makeNSView(context: Context) -> AsterGreeting { AsterGreeting(scene: scene) }
    func updateNSView(_ view: AsterGreeting, context: Context) { (view.scene, view.moves) = (scene, moves) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AsterGreeting, context: Context) -> CGSize? { nsView.intrinsicContentSize }
}
