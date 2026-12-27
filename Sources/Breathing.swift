import SwiftUI
import AppKit

extension View {
    /// Fades out and in while something works, as the system's own pulse of a symbol does, and stays as it is with Reduce
    /// Motion. For a mark that shows for as long as a model is at work: `symbolEffect(.pulse)` lays out the whole window
    /// again, and draws it with the GPU the model needs, at every frame. Here the fade is given to Core Animation once.
    /// `still` is for the checks: Reduce Motion as the system has it when it is nil.
    func breathing(still: Bool? = nil) -> some View { modifier(Breathing(asked: still)) }
}

private struct Breathing: ViewModifier {
    let asked: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduced

    func body(content: Content) -> some View {
        if asked ?? reduced {
            content
        } else {
            // The mark itself keeps its place and says nothing; the one that breathes is drawn over it.
            content.hidden().overlay { BreathingLayer(mark: content).allowsHitTesting(false).accessibilityHidden(true) }
        }
    }
}

private struct BreathingLayer<Mark: View>: NSViewRepresentable {
    let mark: Mark

    func makeNSView(context: Context) -> BreathingView { BreathingView(rootView: drawn(context)) }
    func updateNSView(_ view: BreathingView, context: Context) { view.rootView = drawn(context) }
    /// With the font and the colours of where it stands.
    private func drawn(_ context: Context) -> AnyView { AnyView(mark.environment(\.self, context.environment)) }
}

/// The mark, in a layer of its own that Core Animation fades.
final class BreathingView: NSHostingView<AnyView> {
    /// The animation's name on the layer.
    static let name = "breathing"
    /// A breath, out and in, as long as the system's pulse; and in how many steps. A fade without steps is drawn at every frame the
    /// display has, with all that lies under the mark: in the glass of the sidebar this little dot was the dearest thing in the window.
    static let breath = 2.0, steps = 20
    private lazy var watch = MotionWatch(self) { [weak self] moves in self?.breathe(moves) }

    required init(rootView: AnyView) {
        super.init(rootView: rootView)
        sizingOptions = []
        wantsLayer = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }

    private func breathe(_ moves: Bool) {
        guard moves, let layer else { layer?.removeAnimation(forKey: Self.name); return }
        // To under a third and back.
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = (0 ..< Self.steps).map { 0.65 + 0.35 * cos(2 * .pi * Double($0) / Double(Self.steps)) }
        fade.keyTimes = (0 ... Self.steps).map { NSNumber(value: Double($0) / Double(Self.steps)) }
        fade.calculationMode = .discrete
        fade.duration = Self.breath
        fade.repeatCount = .infinity
        fade.isRemovedOnCompletion = false
        // Marks beside each other breathe as one, so that the window is drawn once for all of them.
        let now = layer.convertTime(CACurrentMediaTime(), from: nil)
        fade.beginTime = now - now.truncatingRemainder(dividingBy: Self.breath)
        layer.add(fade, forKey: Self.name)
    }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); watch.moved() }
    override func viewDidHide() { super.viewDidHide(); watch.look() }
    override func viewDidUnhide() { super.viewDidUnhide(); watch.look() }
    override func layout() { super.layout(); watch.look() }
    // Clicks and the pointer go to what it stands on.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Tells a view when something in it may move: only while it can be seen, so not in a window that is covered, closed or in the
/// Dock, nor behind a hidden sidebar, and not with Reduce Motion or in Low Power Mode. The view asks for a look where it learns of
/// a change itself: as it is laid out, hidden or shown.
@MainActor final class MotionWatch {
    /// Whether the Mac wants things still, and whether anything of a window can be seen. The checks set both.
    static var still: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled }
    static var seen: (NSWindow) -> Bool = { $0.occlusionState.contains(.visible) }

    private weak var view: NSView?
    private let bars: () -> Bool
    private let tell: (Bool) -> Void
    private var watchers: [(NotificationCenter, NSObjectProtocol)] = []
    private(set) var moves = false

    /// `bars`: what else keeps this one still. `tell` hears of each change.
    init(_ view: NSView, bars: @escaping () -> Bool = { false }, _ tell: @escaping (Bool) -> Void) {
        (self.view, self.bars, self.tell) = (view, bars, tell)
    }

    /// The view came into a window or left one. A layer that does drops its animations.
    func moved() {
        for (center, watcher) in watchers { center.removeObserver(watcher) }
        watchers = []
        if let window = view?.window {
            for (center, name, object) in [(NotificationCenter.default, NSWindow.didChangeOcclusionStateNotification, window as Any?), (.default, .NSProcessInfoPowerStateDidChange, nil),
                                           (NSWorkspace.shared.notificationCenter, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, nil)] {
                watchers.append((center, center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }))
            }
        }
        set(false)
        look()
    }
    func look() {
        guard let view, let window = view.window else { return set(false) }
        set(view.superview?.isHiddenOrHasHiddenAncestor == false && !Self.still() && !bars() && Self.seen(window))
    }
    private func set(_ now: Bool) {
        guard now != moves else { return }
        moves = now
        tell(now)
    }
}
