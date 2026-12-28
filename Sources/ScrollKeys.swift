import SwiftUI
import AppKit

/// Lets the arrows, Page Up and Down, Home and End scroll what this stands in, as in any document, whatever in the window has
/// the keys. A field that is written in keeps them.
struct ScrollKeys: NSViewRepresentable {
    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) {}

    final class Watcher: NSView {
        private var monitor: Any?
        /// Where a move that is still on its way goes.
        private var going: CGFloat?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window, event.window === window, window.attachedSheet == nil, !ChatNoteEarly.waits(window) else { return false }
                    return self.take(event.keyCode, event.modifierFlags, held: event.isARepeat)
                } ? nil : event
            }
        }
        /// Whether the key was one of these, and scrolled.
        func take(_ key: UInt16, _ flags: NSEvent.ModifierFlags = [], held: Bool = false) -> Bool {
            guard (window?.firstResponder as? NSTextView)?.isEditable != true, let scroll = enclosingScrollView, let content = scroll.documentView else { return false }
            // In lines that can be answered the arrows choose one, with the system's keyboard navigation on.
            if [125, 126].contains(key), flags.isDisjoint(with: [.command, .option, .control]), (window?.firstResponder as? ChatDiffTextView)?.steers == true { return false }
            let room = scroll.contentView.bounds.height, far = content.frame.height
            let step: CGFloat? = switch (key, flags.intersection([.command, .option, .control, .shift])) {
            case (125, []): 51
            case (126, []): -51
            case (121, []), (125, .option): room - 40
            case (116, []), (126, .option): 40 - room
            case (119, []), (125, .command): far
            case (115, []), (126, .command): -far
            default: nil
            }
            guard let step else { return false }
            // Keys that come faster than the move go on from where it was going.
            let place = min(max(0, (going ?? scroll.contentView.bounds.minY) + step), max(0, far - room))
            go(place, in: scroll, still: abs(step) < 60 || held || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            return true
        }
        private func go(_ place: CGFloat, in scroll: NSScrollView, still: Bool) {
            let clip = scroll.contentView, to = NSPoint(x: clip.bounds.minX, y: place)
            guard !still else {
                going = nil
                clip.scroll(to: to)
                return scroll.reflectScrolledClipView(clip)
            }
            going = place
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                clip.animator().setBoundsOrigin(to)
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated { if self?.going == place { self?.going = nil } }
            }
        }
    }
}
