import AppKit
import SwiftUI
import SwiftTerm

/// The place in the window where a chat's terminal is shown. The terminal views belong to the chats
/// and outlive this view: it takes one in, gives it the room, and lets it go again. It never makes one.
final class TerminalContainer: NSView {
    /// The gap between the edges and the text, in the terminal's background colour.
    static let margin = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
    private(set) var chat: OpenChat?
    private weak var hosted: NSView?
    private var wantsFocus = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // SwiftTerm's view takes no drops itself.
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { nil }

    func show(_ chat: OpenChat, view: NSView, theme: TerminalTheme) {
        self.chat = chat
        layer?.backgroundColor = TerminalTheme.color(theme.background).cgColor
        if hosted !== view {
            // Taken out, the other chat's terminal keeps its process and its text, and stops drawing.
            hosted?.removeFromSuperview()
            // Only `place` sizes it. Left to resize itself with this view, a terminal that comes back
            // would grow with it from nothing, and its program would be told of two sizes it never has.
            view.autoresizingMask = []
            addSubview(view)
            hosted = view
        }
        place()
    }
    /// Gives the terminal back to its chat.
    func release() {
        hosted?.removeFromSuperview()
        hosted = nil
        chat = nil
    }
    func focus() {
        wantsFocus = true
        takeFocus()
    }
    private func takeFocus() {
        guard wantsFocus, let hosted, let window, hosted.window === window else { return }
        wantsFocus = false
        window.makeFirstResponder(hosted)
    }
    /// The program starts only when the terminal has the size it will be shown at, so that the first
    /// thing it draws fits.
    private func place() {
        guard let hosted, window != nil else { return }
        let margin = Self.margin
        let area = NSRect(x: margin.left, y: margin.bottom, width: bounds.width - margin.left - margin.right,
                          height: bounds.height - margin.top - margin.bottom)
        guard area.width >= 80, area.height >= 40 else { return }
        if hosted.frame != area { hosted.frame = area }
        chat?.begin()
        takeFocus()
    }
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        place()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        place()
    }

    // MARK: Files and folders dropped on the terminal are typed as paths.

    private func files(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        chat?.running == true && !files(sender).isEmpty ? .copy : []
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let chat, chat.drop(files(sender)) else { return false }
        focus()
        return true
    }
}

/// Shows one chat's terminal. SwiftUI may build this view again at any time, which costs nothing:
/// the terminal comes from the chat and goes back to it.
struct TerminalHost: NSViewRepresentable {
    let terminals: OpenChats
    let chat: OpenChat
    /// Read by the caller, so that a new run of the chat or another appearance draws this again.
    let view: NSView
    let theme: TerminalTheme
    let focusRequests: Int
    /// Where the keyboard goes instead while the terminal is set aside, under an expanded browser. Nil: the terminal.
    var elsewhere: (@MainActor () -> Void)? = nil

    func makeNSView(context: Context) -> TerminalContainer { TerminalContainer() }
    func updateNSView(_ container: TerminalContainer, context: Context) {
        container.show(chat, view: view, theme: theme)
        // Set aside, the view keeps its size, so the program is told of no change, but neither the keyboard nor
        // VoiceOver reaches it: a hidden view gives up the keyboard to the window.
        if container.isHidden != (elsewhere != nil) { container.isHidden = elsewhere != nil }
        guard terminals.takeFocusRequest(for: chat) else { return }
        if let elsewhere {
            // After this update: it changes what the pane draws.
            Task { @MainActor in elsewhere() }
        } else {
            container.focus()
        }
    }
    static func dismantleNSView(_ container: TerminalContainer, coordinator: ()) { container.release() }
}
