import SwiftUI
import AppKit

/// How the Chat view moves, as the system's Reduce Motion asks: folds open and chips come and go at once while it is
/// on, and with a short spring while it is off.
enum ChatMotion {
    /// Nothing moves, for the checks: AppKit scrolls with an animation only while a display is on.
    @MainActor static var still = false
    /// The spring of a fold or a chip, or none.
    @MainActor static var snappy: Animation? {
        still || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .snappy(duration: 0.2)
    }

    /// How a chip comes and goes: growing into its place, or only fading while Reduce Motion is on.
    static func chip(reduced: Bool) -> AnyTransition {
        reduced ? .opacity : .scale(scale: 0.85).combined(with: .opacity)
    }
}
