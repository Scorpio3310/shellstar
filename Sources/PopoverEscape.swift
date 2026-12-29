import SwiftUI

// Escape closes the innermost thing that is open. A sheet has a button for it. A popover is no window that has the keyboard,
// unless it has a field to type in: its Escape comes to the window it hangs on, where it would stop a reply, clear the
// search or go to a page. So every popover is made with `panel`, and the app's one look at the keys asks here first
// (`AppDelegate.show`).

extension View {
    /// A popover that Escape closes, wherever the keyboard is.
    func panel<Content: View>(isPresented: Binding<Bool>, arrowEdge: Edge, @ViewBuilder content: @escaping () -> Content) -> some View {
        popover(isPresented: isPresented, arrowEdge: arrowEdge) { content().background(PopoverEscape { isPresented.wrappedValue = false }) }
    }
    /// The one button a sheet has left, such as Done: Return presses it, and Escape does.
    func closesSheet(_ close: @escaping () -> Void) -> some View { closesSheet(true, close) }
    /// Not where `on` is false: a field in the sheet has both keys then.
    func closesSheet(_ on: Bool, _ close: @escaping () -> Void) -> some View {
        keyboardShortcut(on ? .defaultAction : nil)
            .background { if on { Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false).accessibilityHidden(true) } }
    }
}

/// Gives a popover's window the keyboard, for its field: the window under it keeps it otherwise, and what is typed goes to the
/// composer there.
struct PanelKeys: NSViewRepresentable {
    func makeNSView(context: Context) -> Keys { Keys() }
    func updateNSView(_ view: Keys, context: Context) {}

    final class Keys: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            Task { [weak self] in self?.window?.makeKey() }
        }
    }
}

/// Stands in a popover's content and closes it with Escape.
struct PopoverEscape: NSViewRepresentable {
    let close: () -> Void
    func makeNSView(context: Context) -> Watcher { Watcher(close) }
    func updateNSView(_ view: Watcher, context: Context) { view.close = close }

    final class Watcher: NSView {
        var close: () -> Void
        init(_ close: @escaping () -> Void) {
            self.close = close
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            PopoverEscape.open.removeAll { $0.view == nil || $0.view === self }
            if window != nil { PopoverEscape.open.append(Place(view: self)) }
        }
    }
    private struct Place { weak var view: Watcher? }
    /// The popovers that are up, the innermost last.
    private static var open: [Place] = []
    /// The Escape that closed one is still held down: what it repeats is for nobody else.
    private static var held = false
    /// Whether a window can be seen, and the one it hangs on. The checks show none.
    static var look: (NSWindow) -> (seen: Bool, over: NSWindow?) = { ($0.isVisible, $0.parent) }
    /// The panels over a chat's composer stand in the window itself, a popover in one that hangs on it.

    /// Takes a key that came to a window: Escape, for the innermost popover over that window, or in it.
    static func takes(_ event: NSEvent, in source: NSWindow?) -> Bool {
        guard escape(event) else { held = false; return false }
        if event.isARepeat { return held }
        held = false
        // Until an input method commits its text, Escape is its own.
        if (source?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        guard let last = open.last(where: { place in
            guard let window = place.view?.window else { return false }
            let (seen, over) = look(window)
            return seen && (source === window || over != nil && source === over)
        })?.view else { return false }
        held = true
        last.close()
        return true
    }
    /// Escape alone: with a modifier it is someone else's.
    static func escape(_ event: NSEvent) -> Bool {
        event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
    }
}
