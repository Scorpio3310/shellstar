import SwiftUI
import AppKit

/// Marks an item of the toolbar, so that it is known among the others: the chat's name, the engine's capsule, Chat | Terminal,
/// the side pane's pages, its button, which is the last, and what stands over the sidebar (`SidebarTools`).
struct ToolbarMarker: NSViewRepresentable {
    enum Kind { case title, engine, surface, pages, tools, sidebar }
    let kind: Kind

    final class Mark: NSView {
        var kind = Kind.tools
        override func isAccessibilityElement() -> Bool { false }
    }
    func makeNSView(context: Context) -> Mark {
        let mark = Mark()
        mark.kind = kind
        return mark
    }
    func updateNSView(_ view: Mark, context: Context) { view.kind = kind }

    static func marks(_ view: NSView, _ kind: Kind) -> Bool {
        (view as? Mark)?.kind == kind || view.subviews.contains { marks($0, kind) }
    }
    @MainActor static func item(_ window: NSWindow, _ kind: Kind) -> NSToolbarItem? {
        window.toolbar?.items.first { $0.view.map { marks($0, kind) } ?? false }
    }
}

/// Watches what the bar can't know by itself. Where the chat's name starts while the sidebar is hidden: after the window's
/// buttons and the sidebar's own items. And whether macOS has put an item into the toolbar's menu, as it does when the bar
/// is too narrow for a moment, before the name has given way. An item that keeps its width comes back as soon as the name is
/// narrower. The name itself and the facts do not: SwiftUI leaves an item as it was while it is in the menu, as wide as it
/// was with more room. So the items are made again.
/// The probe sits in the window's content, which is always on screen, as a toolbar's item is not.
struct HeaderRoom: NSViewRepresentable {
    struct Found: Equatable {
        /// The name's start, from the window's left edge, while the sidebar is hidden.
        var start = HeaderRoom.usual
        /// What the name is given less, because an item stayed in the menu all the same.
        var less: CGFloat = 0
        /// Goes up when the items have to be made again.
        var again = 0
    }
    @Binding var found: Found
    /// What changes the bar besides the window's size and the sidebar's.
    var key: String

    /// The start with New Chat and the bell before the name, until it has been measured.
    nonisolated static let usual: CGFloat = 240
    /// macOS 26 leaves more room around the bar's items than macOS 27. Measured in both.
    nonisolated static let wide: Bool = if #available(macOS 27, *) { false } else { true }
    /// From the detail area's edge to where the name's item starts, and from the last item's end to the window's edge.
    static let lead: CGFloat = wide ? 8 : 4, margin: CGFloat = wide ? 9 : 8

    /// From where the name starts to the last item's end. `detail`: where the detail area is in the window: at its left edge
    /// while the sidebar is hidden, or on its way there.
    static func room(detail: CGRect, _ found: Found) -> CGFloat {
        let start = detail.minX < SidebarRoom.sidebar.least / 2 ? max(found.start, detail.minX + lead) : detail.minX + lead
        return max(0, detail.maxX - start - margin - found.less)
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ probe: Probe, context: Context) {
        let found = $found
        probe.report = { if found.wrappedValue != $0 { found.wrappedValue = $0 } }
        if probe.key != key {
            probe.key = key
            probe.changed()
        }
    }

    final class Probe: NSView {
        var report: (Found) -> Void = { _ in }
        var key = ""
        private var watching: [NSObjectProtocol] = []
        /// The toolbar whose items are watched. A window gets its toolbar after its content.
        private weak var watched: NSToolbar?
        private var pending = false, closed = false
        private var found = Found(), width: CGFloat = 0
        /// How many times in a row an item was in the menu.
        private var crowded = 0

        override func isAccessibilityElement() -> Bool { false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for token in watching { NotificationCenter.default.removeObserver(token) }
            watching = []
            watched = nil
            guard let window else { return }
            closed = false
            watch(NSWindow.didResizeNotification, window) { $0.changed() }
            // A closed window is not measured. The app's window can be shown again, and is measured then.
            watch(NSWindow.willCloseNotification, window) { $0.closed = true }
            for shown in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification] {
                watch(shown, window) { if $0.closed, $0.window?.isVisible == true { $0.closed = false; $0.changed() } }
            }
            // The sidebar shown, hidden or made wider moves the name: the split view around the content, not one inside a chat.
            if let split = sequence(first: self as NSView, next: \.superview).first(where: { $0 is NSSplitView }) {
                watch(NSSplitView.didResizeSubviewsNotification, split) { $0.changed() }
            }
            changed()
        }
        private func watch(_ name: Notification.Name, _ object: AnyObject, _ act: @escaping @MainActor @Sendable (Probe) -> Void) {
            watching.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { act(self) } }
            })
        }

        /// Looks after the toolbar has taken the change in: SwiftUI updates its items in the same turn. Once for all the
        /// changes of one turn, of which a resize brings many.
        func changed() {
            if let window, window.frame.width != width { (width, found.less, crowded) = (window.frame.width, 0, 0) }
            guard !pending, !closed else { return }
            pending = true
            soon(after: 0) {
                $0.pending = false
                $0.look(tries: 10)
            }
        }
        /// On the run loop rather than the main queue, so that it happens during a live resize too, and while the window
        /// is drawn for a picture.
        private func soon(after delay: TimeInterval, _ work: @escaping @MainActor @Sendable (Probe) -> Void) {
            let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in MainActor.assumeIsolated { if let self { work(self) } } }
            RunLoop.main.add(timer, forMode: .common)
        }

        private func look(tries: Int) {
            guard let window, !closed else { return }
            if let toolbar = window.toolbar, toolbar !== watched {
                watched = toolbar
                watch(NSToolbar.willAddItemNotification, toolbar) { $0.changed() }
                watch(NSToolbar.didRemoveItemNotification, toolbar) { $0.changed() }
            }
            let later = { if tries > 0 { self.soon(after: 0.1) { $0.look(tries: tries - 1) } } }
            // The toolbar is laid out with the window's frame, outside the content, and may not have been yet.
            let frame = window.contentView?.superview
            frame?.layoutSubtreeIfNeeded()
            guard let title = ToolbarMarker.item(window, .title)?.view else { return later() }
            let hidden = Self.hidden(window), before = found
            // Rounded, as a start that wavers by a part of a point would lay the bar out again and again.
            if title.window === window {
                // The bell and New Chat go into the menu first when the name is too wide. It starts too far left then.
                let gone = Self.corner(window).compactMap(\.view).filter { $0.window !== window }
                found.start = (title.convert(title.bounds, to: nil).minX + gone.reduce(0) { $0 + $1.fittingSize.width + HeaderPlan.between }).rounded(.up)
            }
            crowded = hidden.isEmpty ? 0 : crowded + 1
            // By the second look every item has been told its width for this window. New ones that don't fit either need more room.
            if crowded == 2 { found.again += 1 }
            if crowded >= 6 { (found.less, crowded) = (min(found.less + 40, 240), 0) }
            report(found)
            // Another start or less room is another bar, and has its own time to come right.
            if found.start != before.start || found.less != before.less { return soon(after: 0.1) { $0.look(tries: 10) } }
            if !hidden.isEmpty { later() }
        }
        /// The sidebar's bell and New Chat where they stand before the name (`SidebarCorner`), not over the sidebar.
        static func corner(_ window: NSWindow) -> [NSToolbarItem] {
            guard let toolbar = window.toolbar, let name = ToolbarMarker.item(window, .title), let end = toolbar.items.firstIndex(of: name) else { return [] }
            return toolbar.items[..<end].reversed().prefix { $0.view.map { ToolbarMarker.marks($0, .sidebar) } ?? false }
        }
        /// The bar's own items, from the name on, that the toolbar has put into its menu.
        static func hidden(_ window: NSWindow) -> [NSToolbarItem] {
            guard let toolbar = window.toolbar, let name = ToolbarMarker.item(window, .title), let first = toolbar.items.firstIndex(of: name) else { return [] }
            return toolbar.items[first...].filter { item in item.view.map { $0.window !== window } ?? false }
        }
    }
}
