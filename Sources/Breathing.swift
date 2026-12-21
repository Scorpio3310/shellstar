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

    required init(rootView: AnyView) {
        super.init(rootView: rootView)
        sizingOptions = []
        wantsLayer = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }

    // A layer that leaves its window drops its animations.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, let layer, layer.animation(forKey: Self.name) == nil else { return }
        // As the system's pulse: to under a third and back in two seconds.
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0.3
        fade.duration = 1
        fade.autoreverses = true
        fade.repeatCount = .infinity
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.37, 0, 0.63, 1)
        fade.isRemovedOnCompletion = false
        layer.add(fade, forKey: Self.name)
    }
    // Clicks and the pointer go to what it stands on.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
