import AppKit
import SwiftUI

// The window of the First Steps: over the main one, always as wide and as high, and never in its way. It can be moved and closed, and
// nothing else. Closing it is Later. While it is open the main window is what it always is.

@MainActor enum FirstStepsWindow {
    static let title = "First Steps"

    static func make(state: PickerState, frame: CGRect, delegate: NSWindowDelegate?) -> NSWindow { make(root: FirstStepsView(state: state), frame: frame, delegate: delegate) }
    static func make(root: some View, frame: CGRect, delegate: NSWindowDelegate? = nil) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        // An empty bar, as high as the main window's: the red button stands in it beside the count of the steps. The words draw their own
        // ground and the right side its own line, so the bar has neither.
        let bar = NSToolbar(identifier: "ShellstarFirstSteps")
        (bar.allowsUserCustomization, bar.allowsDisplayModeCustomization) = (false, false)
        (window.toolbar, window.toolbarStyle) = (bar, .unified)
        (window.titleVisibility, window.titlebarAppearsTransparent, window.titlebarSeparatorStyle) = (.hidden, true, .none)
        // Never a full screen of its own, but over a main window that has one. And called, it comes to where one is, rather than taking one to
        // where it was, as out of the main window's full screen.
        window.collectionBehavior.formUnion([.fullScreenAuxiliary, .moveToActiveSpace])
        window.delegate = delegate
        let controller = NSHostingController(rootView: root)
        (controller.sizingOptions, controller.sceneBridgingOptions) = ([], [])
        window.contentViewController = controller
        window.setFrame(frame, display: false)
        return window
    }

    /// Closes it from without, as the main window goes or New Chat is chosen in the menu bar. A sheet that hangs on it then, and a question
    /// over that sheet, end first, the last one before the others: a window that closes under its sheet leaves the sheet behind.
    static func close(_ window: NSWindow) {
        endSheets(of: window)
        window.close()
    }
    private static func endSheets(of window: NSWindow) {
        guard let sheet = window.attachedSheet else { return }
        endSheets(of: sheet)
        window.endSheet(sheet)
        sheet.orderOut(nil)
    }
}

/// Closing the window is Later, however it is closed. A delegate of its own: the main window's ends the app.
@MainActor final class FirstStepsCloser: NSObject, NSWindowDelegate {
    private let front: () -> Void, covered: () -> Void, gone: () -> Void
    /// `front`: the window has the keyboard. `covered`: another one lies over it, or no longer.
    init(front: @escaping () -> Void, covered: @escaping () -> Void, gone: @escaping () -> Void) { (self.front, self.covered, self.gone) = (front, covered, gone) }
    func windowDidChangeOcclusionState(_ notification: Notification) { covered() }
    func windowDidBecomeKey(_ notification: Notification) { front() }
    func windowWillClose(_ notification: Notification) { gone() }
}
