import AppKit
import SwiftUI

/// The bar over a chat at rest: once it is laid out nothing lays it out again. A bar that does costs a whole core and makes its
/// buttons anew under the pointer.
extension Tests {
    /// How often the toolbars of this process were laid out.
    @MainActor private static var laid = 0
    /// Counts them from now on.
    @MainActor private static func countBars(_ window: NSWindow) -> Bool {
        guard let bar = barView(window) else { return false }
        let kind: AnyClass = object_getClass(bar) ?? NSView.self, name = #selector(NSView.layout)
        guard !barsCounted, let method = class_getInstanceMethod(kind, name) else { return barsCounted }
        typealias Layout = @convention(c) (NSView, Selector) -> Void
        let was = unsafeBitCast(method_getImplementation(method), to: Layout.self)
        let now: @convention(block) (NSView) -> Void = { view in
            MainActor.assumeIsolated { laid += 1 }
            was(view, name)
        }
        let made = imp_implementationWithBlock(now)
        // The class's own, never NSView's.
        if !class_addMethod(kind, name, made, method_getTypeEncoding(method)) { method_setImplementation(method, made) }
        barsCounted = true
        return true
    }
    @MainActor private static var barsCounted = false
    /// The toolbar's own view, in the window's frame.
    @MainActor static func barView(_ window: NSWindow) -> NSView? {
        func look(_ view: NSView) -> NSView? { NSStringFromClass(type(of: view)) == "NSToolbarView" ? view : view.subviews.lazy.compactMap(look).first }
        if let there = window.contentView?.superview.flatMap(look) { return there }
        return NSApp?.windows.lazy.compactMap { $0.contentView?.superview.flatMap(look) }.first
    }

    /// Where one of the bar's items is in the window, also from a window of the toolbar's own.
    private static func barPlace(_ view: NSView, in window: NSWindow) -> CGRect? {
        view.window.map { window.convertFromScreen($0.convertToScreen(view.convert(view.bounds, to: nil))) }
    }

    static func headerRest(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("header-rest"), folder = home + "/Sites/header-rest"
        let state = PickerState(store: Store(root), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .ready) }, services: inert)
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        state.catalog = Catalog(state: .ready)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", phase: .running, title: "Move the prices to cents everywhere and round once at the very end of the checkout")
        state.terminals.add(chat)
        state.show(chat)
        let saved = UserDefaults.standard.object(forKey: BrowserSplit.key)
        defer { UserDefaults.standard.set(saved, forKey: BrowserSplit.key); state.terminals.close(chat) }
        UserDefaults.standard.set(0.45, forKey: BrowserSplit.key)
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())), size: LauncherLayout.browsing)
        defer { window.contentViewController = nil; window.close() }
        let pane = SidePane(chat: chat.id, network: state.network, browsers: state.browsers)
        /// The name's place and where the chat begins, how much the name gives, and how often the items were made again.
        func says() -> String {
            let name = ToolbarMarker.item(window, .title)?.view, hidden = HeaderRoom.Probe.hidden(window).count
            return "\(hidden) hidden, name at \(Int(name.flatMap { barPlace($0, in: window) }?.minX ?? -1)) + \(Int(name?.frame.width ?? -1)), \(barSays(window))"
        }
        /// How often the bar is still laid out once it has had its time to come right.
        func rest(_ after: Double = 1.2) async throws -> Int {
            let end = ContinuousClock.now + .seconds(after)
            while ContinuousClock.now < end { try await settle(window); window.contentView?.superview?.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(40)) }
            // A quiet second has to come. On a Mac with a lot to do it takes longer until there is one.
            for _ in 0 ..< 8 {
                laid = 0
                try await Task.sleep(for: .seconds(1))
                if laid == 0 { break }
            }
            return laid
        }
        _ = try await rest(0.3)
        check(countBars(window), "The toolbar's layouts can be counted")
        window.setContentSize(CGSize(width: 1200, height: 760))
        for _ in 0 ..< 4 { try await settle(window); window.contentView?.superview?.layoutSubtreeIfNeeded() }
        check(laid > 0, "Another width lays it out: \(laid) times")
        var out: [String] = []
        for width in [CGFloat(1500), LauncherLayout.browsing.width, 1000, LauncherLayout.minimum.width] {
            for page in [nil, SidePane.Page.browser, .network] {
                for hidden in [false, true] {
                    window.setContentSize(CGSize(width: width, height: 760))
                    state.columns = hidden ? .detailOnly : .all
                    if let page { pane.show(page) } else { NetworkTab.show(chat.id, false, network: state.network, browsers: state.browsers) }
                    let times = try await rest()
                    let name = ToolbarMarker.item(window, .title)?.view.flatMap { barPlace($0, in: window) }
                    if times > 0 || name == nil { out.append("\(Int(width)) \(page?.rawValue ?? "closed")\(hidden ? " without the sidebar" : ""): \(times) times, \(says())") }
                }
            }
        }
        check(out.isEmpty, "Once it has come right nothing lays the bar out again: with the pane closed and open, the sidebar shown and hidden, wide and narrow" + out.map { " · " + $0 }.joined())
        state.columns = .all
        NetworkTab.show(chat.id, false, network: state.network, browsers: state.browsers)
        window.setContentSize(LauncherLayout.browsing)
        _ = try await rest()
        // What the bar's items do with a click while another window has the keys.
        pane.show(.network)
        _ = try await rest()
        let kinds: [ToolbarMarker.Kind] = [.surface, .pages, .tools, .sidebar], takes = kinds.map { kind -> Bool in
            guard let item = (window.toolbar?.items ?? []).compactMap(\.view).first(where: { ToolbarMarker.marks($0, kind) }), let up = item.superview,
                  let hit = item.hitTest(up.convert(NSPoint(x: item.bounds.midX + (kind == .surface || kind == .pages ? item.bounds.width / 4 : 0), y: item.bounds.midY), from: item)) else { return false }
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: item.convert(NSPoint(x: item.bounds.midX, y: item.bounds.midY), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: item.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            return hit.acceptsFirstMouse(for: event)
        }
        print("FIRST CLICK \(zip(kinds, takes).map { "\($0) \($1)" })")
        check(!HeaderRoom.wide || !takes.contains(false), "On macOS 26 the bar's items take the first click, as they are in a window without the keys in full screen: \(zip(kinds, takes).map { "\($0) \($1)" })")
        NetworkTab.show(chat.id, false, network: state.network, browsers: state.browsers)
        _ = try await rest()
        let wide = ToolbarMarker.item(window, .title)?.view?.frame.width ?? 0
        // An item of the bar in another window is in full screen's bar, and only one in no window is in the toolbar's menu.
        let item = NSToolbarItem(itemIdentifier: NSToolbarItem.Identifier("check")), sign = NSView(frame: CGRect(x: 0, y: 0, width: 30, height: 30))
        let full = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 60), styleMask: .borderless, backing: .buffered, defer: false)
        full.isReleasedWhenClosed = false
        item.view = sign
        let nowhere = HeaderRoom.Probe.away(item)
        full.contentView?.addSubview(sign)
        check(nowhere && !HeaderRoom.Probe.away(item), "An item in a window of the bar's own, as in full screen, isn't hidden, and one in no window is")
        full.close()
        // The whole bar in one. macOS 27 takes its toolbar back into the first window only with an exception.
        if HeaderRoom.wide {
            if let bar = barView(window), let holder = bar.superview {
                let other = NSWindow(contentRect: CGRect(x: window.frame.minX, y: window.frame.maxY - 60, width: window.frame.width, height: 60), styleMask: .borderless, backing: .buffered, defer: false)
                other.isReleasedWhenClosed = false
                let place = bar.frame
                other.contentView?.addSubview(bar)
                pane.show(.network)
                _ = try await rest(0.4)
                NetworkTab.show(chat.id, false, network: state.network, browsers: state.browsers)
                let times = try await rest(1.5)
                check(times == 0 && HeaderRoom.Probe.hidden(window).isEmpty && (ToolbarMarker.item(window, .title)?.view?.frame.width ?? 0) >= wide - 1, "With the toolbar in a window of its own its items are in view, the name keeps its room, and nothing is laid out for ever: \(times) times, \(wide) before, \(says())")
                holder.addSubview(bar)
                bar.frame = place
                other.close()
            } else { check(false, "The toolbar's view is found") }
            _ = try await rest()
        }
        func changed() { NotificationCenter.default.post(name: NSToolbar.didRemoveItemNotification, object: window.toolbar) }
        // What macOS leaves behind while the sidebar slides: an item with an old width, and a bar for a detail area that is another by now.
        pane.show(.network)
        _ = try await rest()
        func odd() -> Bool { HeaderRoom.Probe.odd(window, CGRect(x: SidebarRoom.sidebar.ideal + (HeaderRoom.wide ? 8 : 0), y: 0, width: 1000, height: 700)) }
        let items = HeaderRoom.Probe.bar(window).compactMap(\.view), widest = items.max { $0.frame.width < $1.frame.width }, whole = widest?.frame.size ?? .zero, fresh = odd()
        widest?.setFrameSize(NSSize(width: whole.width - 40, height: whole.height))
        check(!fresh && odd(), "An item that kept a width it no longer wants is seen, and at rest there is none: \(items.map { "\($0.frame.width) \($0.fittingSize.width)" })")
        widest?.setFrameSize(whole)
        /// An item of the bar, moved as macOS moves it.
        func moved(_ kind: ToolbarMarker.Kind, _ by: CGFloat) -> Bool {
            guard let view = ToolbarMarker.item(window, kind)?.view else { return false }
            var viewer = view
            while let up = viewer.superview, NSStringFromClass(type(of: up)) != "NSToolbarView", up !== window.contentView?.superview { viewer = up }
            let was = viewer.frame.origin
            viewer.setFrameOrigin(NSPoint(x: was.x + by, y: was.y))
            defer { viewer.setFrameOrigin(was) }
            return odd()
        }
        check(!odd() && moved(.pages, -30) && !odd(), "So is one that lies over the next")
        check(moved(.title, -23) && !odd(), "And a name over the sidebar")
        func probe(_ view: NSView?) -> HeaderRoom.Probe? { view.flatMap { view in view as? HeaderRoom.Probe ?? view.subviews.lazy.compactMap { probe($0) }.first } }
        for late in [false, true] {
            _ = try await rest()
            guard let probe = probe(window.contentView) else { check(false, "The bar's probe is in the window"); break }
            let right = probe.known
            var told: CGRect?
            if late { changed(); try await Task.sleep(for: .milliseconds(200)) }
            probe.correct = { told = $0 }
            probe.known.size.width -= 113
            if !late { changed() }
            for _ in 0 ..< 40 where told == nil { try await Task.sleep(for: .milliseconds(50)) }
            check(told.map { abs($0.width - right.width) < 1 && abs($0.minX - right.minX) < 1 } == true, "A bar reckoned with an old width of the chat's area\(late ? ", which nothing tells of," : "") is told the true one: \(told ?? .zero), \(right)")
        }
        _ = try await rest()
        // The browser over the chat, and back: the bar in one row, and parted again.
        pane.show(.browser)
        var lie: [String] = []
        for round in 0 ..< 3 {
            for over in [true, false] {
                if over { state.browsers.expanded.insert(chat.id) } else { state.browsers.expanded.remove(chat.id) }
                _ = try await rest(0.9)
                let pair = surfaceItem(window)?.view.flatMap { barPlace($0, in: window) }, pages = ToolbarMarker.item(window, .pages)?.view.flatMap { barPlace($0, in: window) }
                if (pages?.minX ?? 0) - (pair?.maxX ?? 0) < 6 { lie.append("\(round) \(over ? "over" : "beside"): \(says())") }
            }
        }
        check(lie.isEmpty, "With the browser over the chat and beside it again, Chat | Terminal and the pages never lie over each other" + lie.map { " · " + $0 }.joined())
        // From the browser over the chat to another page: that one is beside the chat, and so is its part of the bar.
        var across: [String] = []
        for page in [SidePane.Page.network, .agents] {
            pane.show(.browser)
            state.browsers.expanded.insert(chat.id)
            _ = try await rest(0.6)
            state.network.covers[chat.id] = page
            _ = try await rest(0.9)
            let detail = probe(window.contentView)?.known ?? .zero, edge = detail.maxX - BrowserSplit.widths(detail.width, share: 0.45).pane
            let pair = surfaceItem(window)?.view.flatMap { barPlace($0, in: window) } ?? .zero
            if pair.width < 1 || pair.maxX > edge { across.append("\(page.rawValue): it ends at \(Int(pair.maxX)), the chat at \(Int(edge))") }
            state.network.uncover(chat.id)
            state.browsers.expanded.remove(chat.id)
        }
        check(across.isEmpty, "From the browser over the chat to its connections or its agents the bar is parted at the pane's edge" + across.map { " · " + $0 }.joined())
        // The divider was held as the pane closed. The drag has no end then, and the bar would keep its share for the next pane.
        pane.show(.network)
        _ = try await rest(0.6)
        state.paneDrag = 0.6
        NetworkTab.show(chat.id, false, network: state.network, browsers: state.browsers)
        _ = try await rest(0.6)
        check(state.paneDrag == nil, "A pane that closes while its divider is held leaves the bar no share of its own: \(state.paneDrag ?? 0)")
        state.paneDrag = nil
        NetworkTab.show(chat.id, false, network: state.network, browsers: state.browsers)
        // macOS's own button for the sidebar, once it is in the menu, is reckoned with as the bell and New Chat are. Taken out of its
        // toolbar by a check, it has macOS 27 throw an exception at the next layout.
        if HeaderRoom.wide {
            state.columns = .detailOnly
            _ = try await rest()
            let none = HeaderRoom.Probe.gone(window), own = HeaderRoom.Probe.before(window).first { item in item.view.map { !ToolbarMarker.marks($0, .sidebar) } ?? false }
            own?.view?.removeFromSuperview()
            check(none == 0 && HeaderRoom.Probe.gone(window) > 30, "macOS's own button for the sidebar in the menu leaves its room free: \(none), \(HeaderRoom.Probe.gone(window))")
            state.columns = .all
            _ = try await rest()
        }
        try await sidebarRest()
        // No room for all of it, whatever gives way.
        let count = NotificationCenter.default
        var made = 0
        let token = count.addObserver(forName: NSToolbar.willAddItemNotification, object: window.toolbar, queue: .main) { _ in MainActor.assumeIsolated { made += 1 } }
        defer { count.removeObserver(token) }
        window.contentMinSize = .zero
        window.minSize = .zero
        pane.show(.network)
        window.setContentSize(CGSize(width: 430, height: 760))
        _ = try await rest(9)
        let before = made, late = try await rest(1.5)
        print("NARROW \(before) items made, then \(made - before), \(late) layouts, \(says())")
        check(made == before && late == 0, "In a window too narrow for all of it, it is tried a few times and then left: \(before) items made, then \(made - before)")
    }

    /// A window that grows: for the sidebar when it comes in, and with the sidebar left alone while it grows for a pane.
    private static func sidebarRest() async throws {
        let screen = CGRect(x: 0, y: 0, width: 1485, height: 900), narrow = CGRect(x: 200, y: 100, width: LauncherLayout.minimum.width, height: 600), margin: CGFloat = HeaderRoom.wide ? 8 : 0
        let grown = SidebarRoom.grown(narrow, open: true, within: screen), edge = SidebarRoom.grown(narrow.offsetBy(dx: 427, dy: 0), open: true, within: screen)
        check(grown == CGRect(x: 200, y: 100, width: narrow.width + SidebarRoom.sidebar.ideal + margin, height: 600) && edge.width == grown.width && edge.maxX == screen.maxX,
              "A window too narrow for the sidebar beside an open pane grows by the sidebar as it comes in, and stays on its screen: \(grown), \(edge)")
        check(SidebarRoom.grown(narrow, open: false, within: screen) == narrow && SidebarRoom.grown(CGRect(x: 0, y: 0, width: 1000, height: 600), open: true, within: screen).width == 1000
              && SidebarRoom.grown(narrow, open: true, within: CGRect(x: 0, y: 0, width: 800, height: 600)).width == 800, "It stays as it is where both have room, and is never wider than the screen")
        // What lets the sidebar stay and what makes room for it go by the same width, with macOS 26's margin beside it and without.
        var apart: [String] = []
        for margin in [CGFloat(0), 8] {
            for width in stride(from: CGFloat(860), through: 1010, by: 1) {
                let fits = SidebarRoom.grown(CGRect(x: 0, y: 0, width: width, height: 600), open: true, within: CGRect(x: 0, y: 0, width: 2000, height: 900), margin: margin).width == width
                if (SidebarRoom.step(width: width, open: true, shown: true, gaveWay: false, margin: margin) == nil) != fits { apart.append("\(Int(width)) stays with \(Int(margin))") }
                let widest = width >= SidebarRoom.sidebar.most + margin + BrowserSplit.least
                if (SidebarRoom.step(width: width, open: true, shown: false, gaveWay: true, margin: margin) == .restore) != widest { apart.append("\(Int(width)) comes back with \(Int(margin))") }
            }
        }
        check(apart.isEmpty, "A sidebar beside an open pane stays only where both have their room, and comes back where it has it at its widest: \(apart.count) widths \(apart.prefix(3))")
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 700, height: 300), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        let probe = SidebarRoom.Probe()
        window.contentView = probe
        var steps: [SidebarRoom.Step] = []
        probe.update(SidebarRoom(open: false, shown: true, gaveWay: false) { steps.append($0) })
        // A Mac with a lot to do: the window has its room only long after the pane was opened.
        probe.makeRoom = { window, _ in window.setContentSize(CGSize(width: 1300, height: 300)) }
        probe.update(SidebarRoom(open: true, shown: true, gaveWay: false) { steps.append($0) })
        usleep(700_000)
        NotificationCenter.default.post(name: NSWindow.didResizeNotification, object: window)
        try await Task.sleep(for: .milliseconds(300))
        check(steps.isEmpty && window.frame.width == 1300, "The window makes its room for the pane first, and only then is it seen whether the sidebar has any: \(steps)")
        // One that finds none.
        probe.makeRoom = { _, _ in }
        probe.update(SidebarRoom(open: false, shown: true, gaveWay: false) { steps.append($0) })
        window.setContentSize(CGSize(width: 700, height: 300))
        probe.update(SidebarRoom(open: true, shown: true, gaveWay: false) { steps.append($0) })
        for _ in 0 ..< 40 where steps.isEmpty { try await Task.sleep(for: .milliseconds(25)) }
        check(steps.first == .collapse, "Where there is no room to be had, the sidebar gives way: \(steps)")
    }
}
