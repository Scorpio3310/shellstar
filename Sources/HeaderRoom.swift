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

extension View {
    /// An item of the bar takes the click that finds its window behind another one, as macOS's own beside it do. In full screen
    /// the bar is in a window of its own, and on macOS 26 every first click there after one into the chat was lost.
    func firstClick() -> some View { allowsWindowActivationEvents(HeaderRoom.wide ? true : nil) }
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
    /// Where the detail area is, as the bar was reckoned with.
    @Binding var detail: CGRect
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
        let found = $found, detail = $detail
        probe.report = { if found.wrappedValue != $0 { found.wrappedValue = $0 } }
        probe.correct = { detail.wrappedValue = $0 }
        probe.known = self.detail
        if probe.key != key {
            probe.key = key
            probe.changed(anew: true)
        }
    }

    final class Probe: NSView {
        var report: (Found) -> Void = { _ in }
        /// Where the detail area is, as SwiftUI told it last, and how to say where it really is.
        var known = CGRect.zero, correct: (CGRect) -> Void = { _ in }
        var key = ""
        private var watching: [NSObjectProtocol] = []
        /// The toolbar whose items are watched. A window gets its toolbar after its content.
        private weak var watched: NSToolbar?
        private var pending = false, closed = false
        private var found = Found(), width: CGFloat = 0
        /// How many times in a row an item was in the menu, and the bar was laid out for another width.
        private var crowded = 0, behind = 0
        /// How many times the bar was laid out again from here since the window or what the bar has changed. What this many haven't
        /// brought right they won't, and without an end it would go on for ever: items made again are a change too.
        private var rounds = 0
        static let most = 14
        /// One more look, when all has come to rest.
        private var last: Timer?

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
                watch(NSSplitView.didResizeSubviewsNotification, split) { $0.changed(anew: true) }
            }
            changed(anew: true)
        }
        private func watch(_ name: Notification.Name, _ object: AnyObject, _ act: @escaping @MainActor @Sendable (Probe) -> Void) {
            watching.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { act(self) } }
            })
        }

        /// Looks after the toolbar has taken the change in: SwiftUI updates its items in the same turn. Once for all the
        /// changes of one turn, of which a resize brings many. `anew`: the bar has something else to lay out, or other room for it.
        /// Without it, items came or went, which may be those made again from here.
        func changed(anew: Bool = false) {
            if anew { rounds = 0 }
            if let window, window.frame.width != width { (width, found.less, crowded, rounds) = (window.frame.width, 0, 0, 0) }
            guard !pending, !closed else { return }
            pending = true
            soon(after: 0) {
                $0.pending = false
                $0.look(tries: 10)
            }
        }
        /// On the run loop rather than the main queue, so that it happens during a live resize too, and while the window
        /// is drawn for a picture.
        @discardableResult private func soon(after delay: TimeInterval, _ work: @escaping @MainActor @Sendable (Probe) -> Void) -> Timer {
            let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in MainActor.assumeIsolated { if let self { work(self) } } }
            RunLoop.main.add(timer, forMode: .common)
            return timer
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
            if let place = Self.place(title, in: window) {
                // What stands before the name goes into the menu first when the name is too wide: the bell, New Chat and macOS's own
                // button for the sidebar. It starts too far left then, and would never leave them their room again.
                found.start = (place.minX + Self.gone(window)).rounded(.up)
            }
            crowded = hidden.isEmpty ? 0 : crowded + 1
            // While the sidebar slides or the window grows, macOS can leave the bar as it was before: laid out for a detail area that is
            // another by now, or with items that lie over each other or over the sidebar.
            let area = convert(bounds, to: nil), off = Self.apart(area, known)
            behind = off || Self.odd(window, area) ? behind + 1 : 0
            let free = rounds < Self.most
            // By the second look every item has been told its width for this window. New ones that don't fit either need more room.
            if crowded == 2 || behind == 3, free { (found.again, rounds) = (found.again + 1, rounds + 1) }
            if behind == 3, off { correct(CGRect(x: area.minX, y: known.minY, width: area.width, height: known.height)) }
            if crowded >= 6 { (found.less, crowded) = (min(found.less + 40, 240), 0) }
            if behind >= 6 { behind = 0 }
            report(found)
            last?.invalidate()
            // Another start or less room is another bar, and has its own time to come right.
            if found.start != before.start || found.less != before.less {
                if free { rounds += 1; soon(after: 0.1) { $0.look(tries: 10) } }
            } else if !hidden.isEmpty || behind > 0 {
                if free { later() }
            } else if tries > 0 {
                last = soon(after: 0.4) { $0.look(tries: 0) }
            }
            if tries == 0, behind > 0, free { soon(after: 0.1) { $0.look(tries: 5) } }
        }
        /// Where one of the bar's items is in the window. In full screen the toolbar is in a window of its own, over this one.
        static func place(_ view: NSView, in window: NSWindow) -> CGRect? {
            let place = view.convert(view.bounds, to: nil)
            return view.window.map { $0 === window ? place : window.convertFromScreen($0.convertToScreen(place)) }
        }
        /// The toolbar has the item in its menu: its view is in no window then. One in another window is in full screen's bar. Taken for
        /// hidden, it had the bar laid out again without end, and that took a whole core for as long as the window was in full screen.
        static func away(_ item: NSToolbarItem) -> Bool { item.view.map { $0.window == nil } ?? false }
        /// What an item takes. One of macOS's own wants its words too, which are only in the menu.
        static func width(_ view: NSView) -> CGFloat { view.frame.width > 0 ? min(view.frame.width, view.fittingSize.width) : view.fittingSize.width }
        /// What they would take that stand before the name and are in the menu.
        static func gone(_ window: NSWindow) -> CGFloat { before(window).filter(away).compactMap(\.view).reduce(0) { $0 + width($1) + HeaderPlan.between } }
        /// Whether two places of the detail area are not the same.
        static func apart(_ one: CGRect, _ other: CGRect) -> Bool { abs(one.minX - other.minX) > 1 || abs(one.width - other.width) > 1 }
        /// Whether the bar isn't laid out as it should be: an item has another width than it wants, lies over the next one, or the name
        /// over the sidebar, which ends where the detail area begins.
        static func odd(_ window: NSWindow, _ area: CGRect) -> Bool {
            let views = bar(window).compactMap(\.view).filter { $0.window != nil }, places = views.compactMap { place($0, in: window) }
            if views.contains(where: { abs($0.frame.width - $0.fittingSize.width) > 1 }) { return true }
            if zip(places, places.dropFirst()).contains(where: { $1.minX < $0.maxX - 1 }) { return true }
            return area.minX > SidebarRoom.sidebar.least / 2 && (places.first?.minX ?? area.minX) < area.minX - 1
        }
        /// All that stands before the name.
        static func before(_ window: NSWindow) -> [NSToolbarItem] {
            guard let toolbar = window.toolbar, let name = ToolbarMarker.item(window, .title), let end = toolbar.items.firstIndex(of: name) else { return [] }
            return Array(toolbar.items[..<end])
        }
        /// The bar's own items, from the name on.
        static func bar(_ window: NSWindow) -> [NSToolbarItem] {
            guard let toolbar = window.toolbar, let name = ToolbarMarker.item(window, .title), let first = toolbar.items.firstIndex(of: name) else { return [] }
            return Array(toolbar.items[first...])
        }
        /// The sidebar's bell and New Chat where they stand before the name (`SidebarCorner`), not over the sidebar.
        static func corner(_ window: NSWindow) -> [NSToolbarItem] {
            before(window).reversed().prefix { $0.view.map { ToolbarMarker.marks($0, .sidebar) } ?? false }
        }
        /// The bar's own items, from the name on, that the toolbar has put into its menu.
        static func hidden(_ window: NSWindow) -> [NSToolbarItem] { bar(window).filter(away) }
    }
}
