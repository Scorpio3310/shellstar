import AppKit
import SwiftUI

/// The live check of the bar over a chat, on the screen (`Tests/live/bar.sh`): what macOS animates by itself, no window that nobody
/// sees can tell. The other checks bring none to the screen (`ScreenGuard`); this one is a run of its own, only in a virtual machine.
@MainActor enum BarLive {
    /// The folder of a run, where one was asked for.
    static var folder: String? { ProcessInfo.processInfo.environment["SHELLSTAR_LIVE_BAR"].flatMap { $0.isEmpty ? nil : $0 } }
    static let traced = ProcessInfo.processInfo.environment["TRACE"] == "1"
    static var laid = 0, wrong = 0
    private static var virtual: Bool {
        var present: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.hv_vmm_present", &present, &size, nil, 0) == 0 && present == 1
    }

    /// Never comes back.
    static func start(_ folder: String) -> Never {
        guard virtual else { print("The bar's live check runs only in a virtual machine"); exit(2) }
        EndpointKeys.current = MemoryKeys()
        setvbuf(stdout, nil, _IOLBF, 0)
        Task { @MainActor in
            do { try await run(URL(fileURLWithPath: folder)) } catch { print("WRONG \(error)"); wrong += 1 }
            print(wrong == 0 ? "GREEN: the bar is whole after every step" : "RED: \(wrong) steps left the bar wrong")
            exit(wrong == 0 ? 0 : 1)
        }
        NSApplication.shared.run()
        exit(1)
    }
    static func run(_ temp: URL) async throws {
        let folder = temp.path + "/bar", state = PickerState(store: Store(temp.appendingPathComponent("store")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .ready) }, services: Tests.inert)
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        state.catalog = Catalog(state: .ready)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: Tests.large, tool: "claude", phase: .running, title: "Move the prices to cents everywhere and round once at the very end of the checkout")
        state.terminals.add(chat)
        state.show(chat)
        let kept = [BrowserSplit.key, BrowserRoom.Room.key], had = kept.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (key, value) in zip(kept, had) { UserDefaults.standard.set(value, forKey: key) } }
        UserDefaults.standard.set(0.45, forKey: BrowserSplit.key)
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(Color.gray.opacity(0.1))), size: LauncherLayout.standard)
        window.title = "Live check of the bar"
        let screen = NSScreen.main?.visibleFrame ?? .zero
        window.setFrameOrigin(NSPoint(x: screen.minX + 200, y: screen.midY - 200))
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        let pane = SidePane(chat: chat.id, network: state.network, browsers: state.browsers)
        func close() { NetworkTab.show(chat.id, false, network: state.network, browsers: state.browsers) }
        func split(_ view: NSView?) -> NSSplitView? { view.flatMap { view in view as? NSSplitView ?? view.subviews.lazy.compactMap { split($0) }.first } }
        func place(_ view: NSView) -> CGRect { view.window.map { window.convertFromScreen($0.convertToScreen(view.convert(view.bounds, to: nil))) } ?? .zero }
        func columns() -> [NSSplitViewItem] { (split(window.contentView?.superview)?.delegate as? NSSplitViewController)?.splitViewItems ?? [] }
        func kind(_ view: NSView) -> String {
            let kinds: [ToolbarMarker.Kind] = [.title, .engine, .surface, .pages, .tools, .sidebar]
            for kind in kinds where ToolbarMarker.marks(view, kind) { return "\(kind)" }
            return "_"
        }
        /// How far the sidebar reaches, while it is shown.
        func halves() -> [CGFloat] { columns().first?.isCollapsed == false ? (split(window.contentView?.superview)?.arrangedSubviews ?? []).prefix(1).map { place($0).maxX } : [] }
        /// Where all of it stands, on one line.
        func trace(_ wants: Bool = false) -> String {
            let halves: [NSView] = split(window.contentView?.superview)?.arrangedSubviews ?? []
            let sides: String = halves.map { (view: NSView) -> String in "\(Int(place(view).minX))+\(Int(view.frame.width))" }.joined(separator: " ")
            var bar: [String] = []
            for item in window.toolbar?.items ?? [] {
                guard let view = item.view else { continue }
                var words = kind(view) + " "
                if view.window == nil { words += "IN THE MENU" } else { words += "\(Int(place(view).minX))+\(Int(view.frame.width))" }
                let want = view.fittingSize.width
                if wants, abs(want - view.frame.width) > 1 { words += " wants \(Int(want))" }
                bar.append(words)
            }
            let away: String = columns().map { (item: NSSplitViewItem) -> String in item.isCollapsed ? "yes" : "no" }.joined(separator: " ")
            var line = "none"
            if let place = Tests.divider(window) { line = "\(Int(place.midX))" }
            let side = state.columns == .detailOnly ? "alone" : "all"
            return "window \(Int(window.frame.minX))+\(Int(window.frame.width)) columns \(sides) collapsed \(away) least \(columns().map { (item: NSSplitViewItem) -> String in "\(Int(item.minimumThickness))" }.joined(separator: " ")) state \(side) line \(line) bar " + bar.joined(separator: " | ")
        }
        /// At rest is a second in which nothing was laid out and nothing moved. On a Mac with a lot to do it takes longer until there is one.
        /// How many seconds it took.
        func quiet() async throws -> Int {
            let since = ContinuousClock.now
            var before = ""
            repeat {
                laid = 0
                before = trace()
                try await Task.sleep(for: .seconds(1))
            } while (laid > 0 || trace() != before) && ContinuousClock.now - since < .seconds(10)
            return Int((ContinuousClock.now - since) / .seconds(1))
        }
        /// Every change of it, with its time.
        func watch(_ name: String, _ seconds: Double, sidebar: Bool? = nil, open: Bool? = nil) async throws {
            var before = ""
            let from = ContinuousClock.now
            while ContinuousClock.now - from < .seconds(seconds) {
                let now = trace()
                if now != before { if traced { print("TRACE \(name) \(Int((ContinuousClock.now - from) / .milliseconds(1))) ms \(now)") }; before = now }
                try await Task.sleep(for: .milliseconds(12))
            }
            let took = try await quiet()
            func edge(_ kind: ToolbarMarker.Kind) -> CGRect? { ToolbarMarker.item(window, kind)?.view.flatMap { $0.window == nil ? nil : place($0) } }
            var gap = "", wrong: [String] = []
            if let pair = edge(.surface), let pages = edge(.pages) {
                gap = " gap \(Int(pages.minX - pair.maxX))"
                if pages.minX - pair.maxX < 4 { wrong.append("OVERLAP") }
                if let line = Tests.divider(window), pair.maxX <= pages.minX, pair.maxX > line.midX + 1, pages.minX - pair.maxX > 12 { wrong.append("OVER THE LINE") }
            }
            if state.columns == .all, let title = edge(.title), let side = halves().first, title.minX < side { wrong.append("TITLE OVER THE SIDEBAR") }
            if columns().first?.isCollapsed != (state.columns == .detailOnly) { wrong.append("SIDEBAR AND STATE DISAGREE") }
            if (window.toolbar?.items ?? []).contains(where: { $0.view.map { $0.window == nil } ?? false }) { wrong.append("IN THE MENU") }
            let all = (window.toolbar?.items ?? []).compactMap(\.view).filter { $0.window != nil }.map(place)
            if zip(all, all.dropFirst()).contains(where: { $1.minX < $0.maxX - 1 }) { wrong.append("OVER EACH OTHER") }
            if laid > 0 { wrong.append("\(laid) LAYOUTS") }
            // The content fills the window.
            let halves: [CGRect] = (split(window.contentView?.superview)?.arrangedSubviews ?? []).map(place)
            if let end = halves.map(\.maxX).max(), columns().first?.isCollapsed == false, abs(end - window.frame.width) > 1 || abs(halves[0].minX) > 1 { wrong.append("THE CONTENT ISN'T AS WIDE AS THE WINDOW") }
            // And what the step was for has happened.
            if let sidebar, columns().first?.isCollapsed != !sidebar { wrong.append(sidebar ? "NO SIDEBAR" : "THE SIDEBAR IS STILL THERE") }
            if let open, (pane.page != nil) != open { wrong.append(open ? "NO PANE" : "THE PANE IS STILL THERE") }
            if !wrong.isEmpty { Self.wrong += 1 }
            print("after \(took) s \(wrong.isEmpty ? "ok   " : "WRONG " + wrong.joined(separator: ", ")) \(name):\(gap) \(trace(true))")
        }
        func size(_ width: CGFloat, right: CGFloat? = nil) {
            let x = right.map { screen.maxX - $0 - width } ?? screen.minX + 200
            window.setFrame(CGRect(x: x, y: screen.midY - 250, width: width, height: 600), display: true)
        }
        /// The sidebar's own button, as a click works it.
        func press() { (split(window.contentView?.superview)?.delegate as? NSSplitViewController)?.toggleSidebar(nil) }
        try await Task.sleep(for: .seconds(1))
        count(window)
        func shown(_ open: Bool, _ width: CGFloat, right: CGFloat? = nil, _ sidebar: Bool = true) async throws {
            if open { pane.show(.network) } else { close() }
            state.columns = sidebar ? .all : .detailOnly
            _ = try await quiet()
            size(width, right: right)
            _ = try await quiet()
        }
        // A window as at the first start, which grows for a pane that an agent opens.
        for round in 1 ... 2 {
            UserDefaults.standard.removeObject(forKey: BrowserRoom.Room.key)
            try await shown(false, LauncherLayout.standard.width)
            _ = state.browsers.tab(for: chat)
            state.browsers.shown.insert(chat.id)
            state.browsers.step(chat.id, .open, "Opened", ok: true)
            try await watch("an agent opens the pane, \(round)", 1.2, sidebar: true, open: true)
            pane.toggle(state)
            try await watch("the pane closed again, \(round)", 1, sidebar: true, open: false)
        }
        // The sidebar's button, and the keyboard, in the narrowest window with the pane open, in the middle and near the screen's edge.
        for (name, by, right) in [("the sidebar's button in the narrowest window", true, CGFloat?.none), ("the sidebar by the keyboard, near the screen's edge", false, 80), ("the sidebar's button near the screen's edge", true, 80)] {
            try await shown(true, LauncherLayout.minimum.width, right: right, false)
            if by { press() } else { withAnimation { state.columns = .all } }
            try await watch(name, 1.6, sidebar: true, open: true)
            let off = window.frame.maxX > screen.maxX + 1 || window.frame.minX < screen.minX - 1
            if off { wrong += 1 }
            print("\(off ? "WRONG, past the screen" : "ok, on the screen") \(name): window \(window.frame.minX) to \(window.frame.maxX), screen \(screen.minX) to \(screen.maxX)")
        }
        // With room for it the window stays as it is.
        try await shown(true, 1100, false)
        press()
        try await watch("the sidebar's button where there is room", 1.2, sidebar: true, open: true)
        // The sidebar hidden by its button beside an open pane.
        for (round, width) in [CGFloat(1025), 1200, 1025].enumerated() {
            try await shown(true, width)
            press()
            try await watch("the sidebar hidden by its button, \(Int(width)) wide, \(round + 1)", 1.2, sidebar: false, open: true)
        }
        // The browser over the chat, and back.
        for round in 1 ... 2 {
            pane.show(.browser)
            state.columns = .all
            size(1360)
            try await Task.sleep(for: .seconds(0.8))
            state.browsers.expanded.insert(chat.id)
            try await watch("the browser over the chat, \(round)", 0.8)
            state.browsers.expanded.remove(chat.id)
            try await watch("the browser beside the chat again, \(round)", 0.8)
        }
        // Full screen.
        try await shown(false, 1200)
        for open in [false, true] {
            if open { pane.show(.network) }
            window.toggleFullScreen(nil)
            try await Task.sleep(for: .seconds(2.2))
            let own = ToolbarMarker.item(window, .title)?.view?.window
            print("FULL own window \(own !== window) \(own.map { NSStringFromClass(type(of: $0)) } ?? "none")")
            try await watch("full screen, the pane \(open ? "open" : "closed")", 0.8)
            window.toggleFullScreen(nil)
            try await Task.sleep(for: .seconds(1.8))
            // AppKit gives the window the size it had before it grew. The app puts it back (`LauncherLayout.returned`), and so does this.
            size(1200)
            try await watch("back from full screen", 0.4)
        }
        window.close()
    }
    /// Counts how often a toolbar is laid out.
    private static func count(_ window: NSWindow) {
        guard let bar = Tests.barView(window), let kind: AnyClass = object_getClass(bar), let method = class_getInstanceMethod(kind, #selector(NSView.layout)) else { return print("NO TOOLBAR") }
        typealias Layout = @convention(c) (NSView, Selector) -> Void
        let was = unsafeBitCast(method_getImplementation(method), to: Layout.self)
        let made = imp_implementationWithBlock({ view in MainActor.assumeIsolated { laid += 1 }; was(view, #selector(NSView.layout)) } as @convention(block) (NSView) -> Void)
        if !class_addMethod(kind, #selector(NSView.layout), made, method_getTypeEncoding(method)) { method_setImplementation(method, made) }
    }
}
