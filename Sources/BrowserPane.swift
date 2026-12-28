import SwiftUI
import AppKit
import WebKit

extension EnvironmentValues {
    /// The browsers the pane shows. Nil: the window's own. The checks and the pictures set a hub of their own
    /// whose pages keep nothing on disk.
    @Entry var browserHub: BrowserHub? = nil
}

// MARK: Show Browser and Hide Browser

extension PickerState {
    /// Whether the chat that is shown has its browser beside it, in front: not behind the chat's connections.
    var browserShown: Bool {
        guard let chat = terminals.shown else { return false }
        return browsers.policy.enabled && browsers.shown.contains(chat.id) && network.covers[chat.id] == nil
    }
    /// The browser is for chats in the window, and only while it is on in Settings.
    var canToggleBrowser: Bool { terminals.shown != nil && browsers.policy.enabled }
    var browserTitle: String { browserShown ? "Hide Browser" : "Show Browser" }
    /// Whether the shown chat's browser has the chat's whole area, its terminal set aside.
    var browserExpanded: Bool {
        guard let chat = terminals.shown else { return false }
        return browserShown && browsers.expanded.contains(chat.id)
    }
    var expandTitle: String { browserExpanded ? "Show Chat Beside Browser" : "Expand Browser" }
    /// Expand Browser is there while the shown chat's browser is open, by the rules of Show Browser.
    var expandEnabled: Bool { browserEnabled && browserShown }
    func toggleExpanded() {
        guard let chat = terminals.shown, browserShown else { return }
        let keys = NSApp?.keyWindow?.firstResponder as? NSView
        browsers.expand(chat.id, !browsers.expanded.contains(chat.id),
                        keysInTerminal: keys.map { $0 === chat.view || $0.isDescendant(of: chat.view) } ?? false)
    }
    /// The menu's answer, by the rules of `enabled(_:)`: nothing while a sheet or a question about closing is up.
    var browserEnabled: Bool { closeRequest == nil && screen == .projects && canToggleBrowser }
    func toggleBrowser() {
        guard canToggleBrowser else { return }
        sidePane?.press(.browser, self)
    }
}

// MARK: The terminal and the pane side by side

/// How a chat's detail area is shared between its terminal and its browser.
enum BrowserSplit {
    static let terminal: CGFloat = 360, pane: CGFloat = 320
    /// The pane's share of the width until the divider is moved.
    static let standard = 0.45
    static let key = "browserPaneShare"
    static let line: CGFloat = 1
    static let space = "browserSplit"
    /// The narrowest detail area with room for both.
    static var least: CGFloat { terminal + line + pane }

    /// The terminal's width and the pane's, the divider between them aside.
    static func widths(_ total: CGFloat, share: Double) -> (terminal: CGFloat, pane: CGFloat) {
        let room = max(0, total - line)
        guard room >= terminal + pane else {
            // Too narrow for both: each gives up its part, until the window has grown (`BrowserRoom`).
            let pane = (room * Self.pane / (terminal + Self.pane)).rounded()
            return (room - pane, pane)
        }
        let share = share.isFinite ? share : standard
        let pane = min(max((room * share).rounded(), Self.pane), room - terminal)
        return (room - pane, pane)
    }
}

/// The terminal side, and the browser beside it when it is open, with a divider to drag. The terminal side
/// keeps its place in the view whether the pane is open or not, so that its terminal is never taken out.
struct BrowserSplitView<Terminal: View, Pane: View>: View {
    let open: Bool
    /// The pane has the whole area (Expand Browser). The terminal stays under it at the width it had, unseen and out
    /// of reach: the program in it is told of no narrower window, and its screen is as it was when it comes back.
    var full = false
    /// Hears of the pane's share while the divider is dragged, and that it is let go: the bar over the pane follows it.
    var dragged: @MainActor (Double?) -> Void = { _ in }
    @ViewBuilder var terminal: Terminal
    @ViewBuilder var pane: Pane
    @AppStorage(BrowserSplit.key) private var share = BrowserSplit.standard
    /// The pane's share while the divider is dragged. It is saved when the drag ends, not at every step.
    @State private var dragging: Double?

    var body: some View {
        GeometryReader { geometry in
            let total = geometry.size.width
            let widths = BrowserSplit.widths(total, share: dragging ?? share)
            let whole = open && full
            // The pane is one view whichever room it has, so that it and its page are not made again.
            ZStack(alignment: .topLeading) {
                terminal.frame(width: open ? widths.terminal : total)
                    .opacity(whole ? 0 : 1)
                    .allowsHitTesting(!whole)
                    .accessibilityHidden(whole)
                if open {
                    pane.frame(width: whole ? total : widths.pane)
                        .padding(.leading, whole ? 0 : widths.terminal + BrowserSplit.line)
                }
                // Last, over both sides: the pointer finds it as wide on the pane's side as on the terminal's.
                if open && !whole {
                    divider(geometry.size, bar: geometry.safeAreaInsets.top, pane: widths.pane).padding(.leading, widths.terminal)
                        // Closed while somebody holds it, the drag has no end of its own: it stays where it was, as if let go there.
                        .onDisappear {
                            if let dragging { share = dragging }
                            dragging = nil
                            dragged(nil)
                        }
                }
            }
            .frame(width: total, height: geometry.size.height, alignment: .topLeading)
            .coordinateSpace(.named(BrowserSplit.space))
            .background { if open { BrowserRoom(detail: total) } }
        }
    }

    /// `size`: of the area under the bar, and `bar`: how high the bar over it is.
    private func divider(_ size: CGSize, bar: CGFloat, pane: CGFloat) -> some View {
        let total = size.width
        let room = max(1, total - BrowserSplit.line)
        func clamped(_ share: Double) -> Double { Double(BrowserSplit.widths(total, share: share).pane / room) }
        return Color.clear.frame(width: BrowserSplit.line)
            // The line goes on up through the bar to the window's edge, as the sidebar's does, on the pane's ground all the way,
            // so that it has one colour. What the pointer drags is under the bar.
            .overlay(alignment: .bottom) {
                Rectangle().fill(.separator).background(BrowserSurface.colour, ignoresSafeAreaEdges: []).frame(width: BrowserSplit.line, height: size.height + bar)
            }
            .overlay {
                // Wider than the line, as a split view's divider is to the pointer.
                Color.clear.frame(width: 9).contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(BrowserSplit.space))
                        .onChanged {
                            dragging = clamped(Double((total - $0.location.x) / room))
                            dragged(dragging)
                        }
                        .onEnded { _ in
                            if let dragging { share = clamped(dragging) }
                            dragging = nil
                            dragged(nil)
                        })
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel("Browser Width")
            .accessibilityValue("\(Int((Double(pane / room) * 100).rounded())) percent")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: share = clamped(share + 0.05)
                case .decrement: share = clamped(share - 0.05)
                @unknown default: break
                }
            }
    }
}

extension LauncherLayout {
    /// What a chat with its browser is comfortable in: a terminal of about 80 columns and a page of 500 points
    /// beside the sidebar.
    static let browsing = CGSize(width: 1360, height: chat.height)

    /// The window's frame made at least `width` wide: grown to the right, never wider than the screen allows,
    /// and moved only as far as it takes to stay on it.
    static func widened(_ frame: CGRect, to width: CGFloat, within visible: CGRect) -> CGRect {
        guard frame.width < width else { return frame }
        let width = min(width, max(visible.width, frame.width))
        let x = min(max(frame.minX, visible.minX), visible.maxX - width)
        return CGRect(x: x, y: frame.minY, width: width, height: frame.height)
    }
}

/// Makes room in the window when the browser opens beside a chat: enough for the terminal and the page side
/// by side, and, the first time, as much as a chat with its browser is comfortable in. After that the size
/// is the owner's. A window that is not on screen, or is in full screen, is left as it is.
struct BrowserRoom: NSViewRepresentable {
    let detail: CGFloat

    final class Room: NSView {
        static let key = "madeRoomForBrowser"
        var detail: CGFloat = 0
        private var made = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            make()
        }
        func make() {
            guard !made, detail > 0, let window, window.isVisible, !window.styleMask.contains(.fullScreen) else { return }
            made = true
            // Not in the middle of SwiftUI's update of the view that asked.
            let detail = detail
            DispatchQueue.main.async { Self.grow(window, detail) }
        }
        /// Makes the room, and is done when the window has it.
        static func grow(_ window: NSWindow, _ detail: CGFloat) {
            guard detail > 0, window.isVisible, !window.styleMask.contains(.fullScreen), let screen = window.screen ?? NSScreen.main else { return }
            let first = !UserDefaults.standard.bool(forKey: Self.key)
            UserDefaults.standard.set(true, forKey: Self.key)
            var width = window.frame.width + max(0, BrowserSplit.least - detail)
            if first { width = max(width, LauncherLayout.browsing.width) }
            let frame = LauncherLayout.widened(window.frame, to: width, within: screen.visibleFrame)
            if frame != window.frame { window.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
        }
    }

    func makeNSView(context: Context) -> Room { Room() }
    func updateNSView(_ room: Room, context: Context) {
        room.detail = detail
        room.make()
    }
}

/// Keeps the chat beside an open pane, the browser or the Network tab, from being squeezed under the sidebar. The
/// detail area asks for the room of both (`detail`), so that the sidebar cannot be dragged into it; a window made
/// narrower than the sidebar and both have room for hides the sidebar, as Mail's and Notes' sidebars give way, and
/// brings it back once the window is wide enough again. A sidebar the person shows in a window too narrow for it
/// beside the pane has the window grow for it, as AppKit grows a window for a sidebar shown in it, and so does a pane
/// opened in such a window (`BrowserRoom`); where the screen has no room for that, the sidebar gives way.
struct SidebarRoom: NSViewRepresentable {
    /// Whether a pane is open beside the chat.
    let open: Bool
    /// Whether the sidebar is shown.
    let shown: Bool
    /// Whether the sidebar was hidden to make room, and so comes back by itself.
    let gaveWay: Bool
    /// Hides the sidebar, or brings it back.
    let act: (Step) -> Void

    enum Step: Equatable { case collapse, restore }
    /// The sidebar's widths, as `PickerView` gives them. At its narrowest the bell with a number of two digits still has its
    /// place over it (`SidebarTools`): anything that has none goes into the toolbar's menu at the window's other end.
    static let sidebar = (least: CGFloat(202), ideal: CGFloat(242), most: CGFloat(310))

    /// What the toolbar over a chat takes, with the engine's capsule and every tool in view: the detail area of the
    /// narrowest window beside the sidebar. In that window the sidebar gives way to it, dragged wider or with the margin
    /// that macOS 26 adds to it, and no tool goes into the toolbar's menu.
    static let toolbar = LauncherLayout.minimum.width - sidebar.ideal

    /// The least width of the detail area: the chat and the pane side by side while the pane is open, else the chat's toolbar.
    static func detail(_ open: Bool) -> CGFloat { open ? BrowserSplit.least : toolbar }

    /// What macOS 26 leaves beside the sidebar.
    static let margin: CGFloat = HeaderRoom.wide ? 8 : 0

    /// The window's frame for a sidebar that comes in: wider by the sidebar where the window is too narrow for both, and on its screen.
    /// AppKit would grow it too, but only once the sidebar is halfway in, to the right and past the screen's edge. By then the bar has
    /// no room, macOS has put the sidebar's own button into its menu, and with it the sidebar goes again.
    static func grown(_ frame: CGRect, open: Bool, within visible: CGRect, margin: CGFloat = SidebarRoom.margin) -> CGRect {
        guard frame.width < sidebar.least + margin + detail(open) else { return frame }
        return LauncherLayout.widened(frame, to: frame.width + sidebar.ideal + margin, within: visible)
    }

    /// What a window `width` points wide, its content, does with its sidebar. One that gave way comes back once the window
    /// has room for it at its widest beside the chat and a pane, so that it does not give way again at once; not when the
    /// pane closes in a narrow window, where AppKit would widen the window to bring it back.
    static func step(width: CGFloat, open: Bool, shown: Bool, gaveWay: Bool, margin: CGFloat = SidebarRoom.margin) -> Step? {
        let beside = margin + detail(true)
        if open && shown && width < sidebar.least + beside { return .collapse }
        if gaveWay && !shown && width >= sidebar.most + beside { return .restore }
        return nil
    }

    final class Probe: NSView {
        var room: SidebarRoom?
        private var shown: Bool?
        private var watch: NSObjectProtocol?
        /// The sidebar in AppKit's split view, which says that it comes in before it takes any room, and long before SwiftUI does.
        private weak var side: NSSplitViewItem?
        private var coming: NSKeyValueObservation?
        /// The pane was opened, and the window has not grown for it yet. How long that takes nobody knows: decided before it is
        /// done, the sidebar went and came back, and the bar stayed as it was laid out for the moment in between.
        private var making = false
        /// Makes the window's room for the pane. The checks hand in their own.
        var makeRoom: @MainActor (NSWindow, CGFloat) -> Void = BrowserRoom.Room.grow
        /// Until when a sidebar just shown is left for the window to grow for it.
        private var growing: ContinuousClock.Instant?
        static let grace = Duration.milliseconds(500)

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let watch { NotificationCenter.default.removeObserver(watch) }
            watch = nil
            guard let window else { return }
            watch = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
            check()
        }

        /// Watches the sidebar of the split view around the content.
        private func meet() {
            let split = sequence(first: self as NSView, next: \.superview).first { $0 is NSSplitView } as? NSSplitView
            guard let item = (split?.delegate as? NSSplitViewController)?.splitViewItems.first, item !== side else { return }
            side = item
            coming = item.observe(\.isCollapsed, options: [.old, .new]) { [weak self] _, change in
                guard change.oldValue == true, change.newValue == false else { return }
                MainActor.assumeIsolated { self?.grow() }
            }
        }
        private func grow() {
            guard let room, let window, window.isVisible, !window.styleMask.contains(.fullScreen), let screen = window.screen else { return }
            let frame = SidebarRoom.grown(window.frame, open: room.open, within: screen.visibleFrame)
            if frame != window.frame { window.setFrame(frame, display: true) }
        }

        func update(_ room: SidebarRoom) {
            meet()
            // The sidebar shown by the person, or the pane opened: the window grows for it, as AppKit grows it for a sidebar
            // and `BrowserRoom` for the pane, and is looked at again once it has had the time to.
            let showing = shown == false && room.shown, opening = self.room?.open == false && room.open
            shown = room.shown
            self.room = room
            if opening, let window {
                making = true
                DispatchQueue.main.async { [weak self, weak window] in
                    guard let self else { return }
                    if let window { makeRoom(window, bounds.width) }
                    (making, growing) = (false, nil)
                    check()
                }
            }
            if showing || opening {
                growing = .now + Self.grace
                Task { [weak self] in
                    try? await Task.sleep(for: Self.grace + .milliseconds(50))
                    self?.check()
                }
            }
            check()
        }

        private func check() {
            guard let room, let window else { return }
            let width = window.contentRect(forFrameRect: window.frame).width
            guard let step = SidebarRoom.step(width: width, open: room.open, shown: room.shown, gaveWay: room.gaveWay) else { return }
            if step == .collapse, making || growing.map({ $0 > .now }) ?? false { return }
            // Not in the middle of SwiftUI's update of the view that asked.
            DispatchQueue.main.async { room.act(step) }
        }

        isolated deinit {
            if let watch { NotificationCenter.default.removeObserver(watch) }
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ probe: Probe, context: Context) { probe.update(self) }
}

// MARK: The pane

/// The browser beside a chat's terminal: the toolbar with the address and whoever has the browser, the tabs, the page
/// with the agent's pointer over it as a rounded card and any question over it, and the agent's latest steps.
struct BrowserPane: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.browserHub) private var standIn
    @Environment(\.colorScheme) private var scheme
    /// Folded at first: the newest step in one line leaves the page its room.
    @AppStorage("browserStepsShown") private var stepsShown = false
    @State private var page = BrowserPageWatch()
    /// What the person's last clear removed, for a few seconds.
    @State private var notice: String?
    /// Counts the requests to put the keyboard into the page.
    @State private var pageFocus = 0

    init(state: PickerState, chat: OpenChat) {
        self.state = state
        self.chat = chat
    }

    /// What the pane shows, from top to bottom.
    struct Parts: Equatable {
        /// Who has the browser, in the address: there is something to have once the chat has a tab.
        var bar: Bool
        /// `BrowserTabStrip`, from the second tab on.
        var strip = false
        /// The page, or else the line about how pages are opened.
        var page: Bool
        /// The question about a site, over the page (`BrowserSiteQuestion`).
        var approval: Bool
        /// The steps in the list, the newest last. None: no list.
        var steps: [BrowserStep]
    }
    /// The step list's length. The agent's whole history is in its own transcript.
    static let latest = 5
    /// The room round the page's card, on the pane's surface.
    static let cardMargin: CGFloat = 8

    static func parts(tab: BrowserTab?, started: Bool, approval: BrowserApproval?, steps: [BrowserStep], tabs: Int = 1) -> Parts {
        Parts(bar: tab != nil, strip: tabs > 1, page: tab != nil && started, approval: approval != nil, steps: Array(steps.suffix(latest)))
    }

    var body: some View {
        let hub = standIn ?? state.browsers
        let tab = hub.frontTab(chat.id)
        let parts = Self.parts(tab: tab, started: page.started, approval: hub.approvals[chat.id], steps: hub.steps[chat.id] ?? [],
                               tabs: hub.records(chat.id).count)
        VStack(spacing: 0) {
            // One surface without lines: the toolbar, the tabs, the page as a card on it, and the rows under the page.
            VStack(spacing: 0) {
                BrowserToolbar(state: state, chat: chat, page: page, focus: hub.addressFocus[chat.id] ?? 0,
                               site: AnyView(BrowserSiteButton(hub: hub, chat: chat, page: page.url,
                                                               settings: { state.openSettings(pane: .browser) }) { notice = $0 }),
                               go: { step in Task { await hub.take(step, in: chat) } }, submit: { open($0, hub: hub) })
                    .padding(.horizontal, BrowserTabStrip.inset).padding(.vertical, 8)
                    // In front of the tabs and the page, for the callout under the agent's mark.
                    .zIndex(1)
                if parts.strip {
                    // The strip's room for shadows and glows reaches into the margins round it.
                    BrowserTabStrip(hub: hub, chat: chat)
                        .padding(.top, -BrowserTabStrip.bleed).padding(.bottom, 8 - BrowserTabStrip.bleed)
                }
                BrowserDevServerBar(state: state, chat: chat)
                if let problem = hub.tabProblems[chat.id] ?? hub.problem {
                    BrowserProblem(text: problem) {
                        if hub.tabProblems[chat.id] == nil { hub.dismissProblem() }
                        hub.tabProblems[chat.id] = nil
                    }
                    .modifier(BrowserBannerPlace())
                } else if let notice = notice ?? hub.savedNotes[chat.id] {
                    BrowserNotice(text: notice) {
                        self.notice = nil
                        hub.savedNotes[chat.id] = nil
                    }
                        .modifier(BrowserBannerPlace())
                } else {
                    BrowserMissingBar(state: state, chat: chat)
                }
                Group {
                    if parts.page, let tab {
                        BrowserPage(tab: tab, chat: chat, hub: hub, label: chat.harness.name, focus: pageFocus, take: hub.pageFocus[chat.id] ?? 0)
                    } else {
                        // A tab the person opened beside others waits for their address.
                        BrowserEmpty(line: parts.strip ? "Type an address above." : Self.emptyLine(chat.harness, hermesSkill: hub.hermesSkill == .ours, chatView: chat.conversation != nil))
                            .background(Color(nsColor: .textBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: BrowserPageContainer.corner, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: BrowserPageContainer.corner, style: .continuous)
                                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
                            }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // While the agent is paused at the person's click, the question whether to take over shows over the page,
                // and so does the question about a site the agent wants to open. The site's shows alone: it is answered first.
                .overlay {
                    ZStack {
                        BrowserFindBar(hub: hub, chat: chat.id)
                        BrowserTakeOverQuestion(hub: hub, chat: chat)
                            .opacity(parts.approval ? 0 : 1)
                            .allowsHitTesting(!parts.approval)
                            .accessibilityHidden(parts.approval)
                        BrowserSiteQuestion(hub: hub, chat: chat)
                        BrowserDialogOverlay(hub: hub, chat: chat)
                        BrowserScrollHint(hub: hub, chat: chat)
                            .opacity(parts.approval ? 0 : 1)
                            .allowsHitTesting(!parts.approval)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: BrowserPageContainer.corner, style: .continuous))
                }
                .background {
                    // The card's shadow: the page rounds and edges itself.
                    RoundedRectangle(cornerRadius: BrowserPageContainer.corner, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                        .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.09), radius: 2.5, y: 1)
                }
                .padding(.horizontal, BrowserPane.cardMargin).padding(.bottom, BrowserPane.cardMargin)
                if hub.clearQuestions[chat.id] != nil {
                    BrowserClearBar(state: state, chat: chat)
                }
                if !parts.steps.isEmpty {
                    BrowserSteps(steps: parts.steps, expanded: $stepsShown)
                }
            }
            .background(BrowserSurface.colour)
        }
        .onChange(of: tab.map(ObjectIdentifier.init), initial: true) {
            page.follow(tab?.webView)
            // What was looked for in one tab is not about the next.
            hub.closeFind(chat.id)
        }
        // The person went to another chat, or away from the chats: a question over this pane can no longer be seen
        // or answered, so it goes and the agent goes on, as when the pane is hidden.
        .onDisappear { if standIn == nil { hub.unpause(chat.id) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Browser")
    }

    private func open(_ typed: String, hub: BrowserHub) {
        guard !typed.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        // The keyboard goes to the page that opened, unless the person has put it somewhere else meanwhile.
        Task { if await hub.enter(typed, in: chat) { pageFocus += 1 } }
    }

    /// What the pane says before any page, in words for the harness at hand. `hermesSkill`: whether Hermes Agent has
    /// the app's skill, without which it does not know of the browser.
    static func emptyLine(_ harness: Harness, hermesSkill: Bool = false, chatView: Bool = false) -> String {
        switch harness.id {
        // Its agent runs in a gateway of its own, outside every chat, and reads its servers from its own settings alone.
        case "openclaw": "\(harness.name) cannot use the browser yet. You can still open pages here: type an address above."
        // In the Chat view Hermes Agent gets the tools with its session.
        case HermesBrowser.tool where chatView: "\(harness.name) opens pages here. You can also type an address above."
        case HermesBrowser.tool where !hermesSkill:
            "\(harness.name) uses the browser once Settings › Browser for Agents › Browser Skill for Hermes Agent is on. You can still open pages here: type an address above."
        // In its terminal Hermes Agent has the command line, through the skill, and no tools.
        case HermesBrowser.tool: "\(harness.name) opens pages here, with the shellstar-browser command. You can also type an address above."
        default: "\(harness.name) opens pages here. You can also type an address above."
        }
    }
    /// What the person typed, as an address: a URL with its scheme, a path on this Mac, or a host with a port
    /// and a path perhaps. Hosts on this Mac, development names and explicit ports are plain http, others https.
    /// Words that are no address give nil: the browser does not send them to a search engine.
    static func address(_ typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("/") || text == "~" || text.hasPrefix("~/") {
            return URL(fileURLWithPath: text.hasPrefix("~") ? home + text.dropFirst() : text)
        }
        if text.lowercased() == "about:blank" { return URL(string: "about:blank") }
        if let mark = text.range(of: "://") {
            guard ["http", "https", "file"].contains(text[..<mark.lowerBound].lowercased()),
                  let url = URL(string: text), url.isFileURL || url.host(percentEncoded: false)?.isEmpty == false else { return nil }
            return url
        }
        guard !text.contains(where: \.isWhitespace) else { return nil }
        let authority = text.prefix { !"/?#".contains($0) }
        var host = Substring(authority), port: Substring?
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return nil }
            host = authority[authority.index(after: authority.startIndex) ..< close]
            let rest = authority[authority.index(after: close)...]
            if !rest.isEmpty {
                guard rest.hasPrefix(":") else { return nil }
                port = rest.dropFirst()
            }
        } else if let colon = authority.firstIndex(of: ":") {
            host = authority[..<colon]
            port = authority[authority.index(after: colon)...]
        }
        if let port { guard let number = Int(port), (1 ... 65535).contains(number) else { return nil } }
        let name = host.lowercased()
        guard !name.isEmpty else { return nil }
        let numbers = name.split(separator: ".", omittingEmptySubsequences: false)
        let ip = authority.hasPrefix("[") || numbers.count == 4 && numbers.allSatisfy { UInt8($0) != nil }
        // A word alone is an address where this Mac answers for it, as with `127.0.0.1 shop` in /etc/hosts.
        let local = name == "localhost" || name.hasSuffix(".localhost") || name.hasSuffix(".test") || ip || !name.contains(".") && LocalNames.here(name)
        guard local || port != nil || name.contains(".") else { return nil }
        return URL(string: (local || port != nil ? "http://" : "https://") + text)
    }
    /// The address as the field shows it while it is not being edited: no scheme for the web, no lone slash.
    static func display(_ url: URL?) -> String {
        guard let url else { return "" }
        if url.isFileURL { return url.path(percentEncoded: false) }
        var text = url.absoluteString
        let lower = text.lowercased()
        guard let scheme = ["https://", "http://"].first(where: lower.hasPrefix) else { return text }
        text.removeFirst(scheme.count)
        if url.path(percentEncoded: true) == "/" && url.query == nil && url.fragment == nil && text.hasSuffix("/") { text.removeLast() }
        return text.removingPercentEncoding ?? text
    }

    /// Whether the keys go to the browser's page or its address field, as they go to a terminal: the window's
    /// own keys (Return, the arrows) leave them alone.
    static func keepsKeys(_ responder: NSResponder?) -> Bool {
        guard let view = responder as? NSView else { return false }
        return sequence(first: view, next: \.superview).contains { $0 is BrowserPageContainer || $0 is BrowserAddressField }
    }
}

// MARK: The address field

/// The address field. An AppKit field of its own, so that the window can tell its keys are the field's. It has no
/// bezel: the capsule round it is its frame. Not being edited, it shows the address in the middle, its host in the
/// label's colour and the rest dimmer, shortened in the middle when it is long. Being edited, it has the whole
/// address from the start, as Safari does.
final class BrowserAddressField: NSTextField {
    /// The address while the field is not being edited.
    var shown = "" {
        didSet { if currentEditor() == nil, shown != oldValue || stringValue != shown { present() } }
    }
    /// The whole address, to edit.
    var full = ""
    /// Told when editing starts and when it ends.
    var editing: ((Bool) -> Void)?
    /// The field took the keyboard in this turn of the run loop. The window makes a field the first responder before
    /// it hands it the click, so a first click finds the field already being edited.
    private var justFocused = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBezeled = false
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        font = .systemFont(ofSize: NSFont.systemFontSize)
        present()
    }
    required init?(coder: NSCoder) { nil }

    /// The host and the rest: `localhost:5173` and `/cart?id=3`. A path on this Mac, or `about:blank`, is all host.
    static func parts(_ shown: String) -> (host: Substring, rest: Substring) {
        guard !shown.hasPrefix("/"), !shown.lowercased().hasPrefix("about:"), let end = shown.firstIndex(where: { "/?#".contains($0) })
        else { return (shown[...], "") }
        return (shown[..<end], shown[end...])
    }

    /// The address as it shows while it is not being edited.
    private func present() {
        let parts = Self.parts(shown)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingMiddle
        let font = font ?? .systemFont(ofSize: NSFont.systemFontSize)
        let styled = NSMutableAttributedString(string: String(parts.host),
                                               attributes: [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
        styled.append(NSAttributedString(string: String(parts.rest),
                                         attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph]))
        alignment = .center
        // An address is cut in its middle, where it says least; the words that ask for one, at their end.
        lineBreakMode = shown.isEmpty ? .byTruncatingTail : .byTruncatingMiddle
        cell?.isScrollable = false
        attributedStringValue = styled
    }

    override func becomeFirstResponder() -> Bool {
        // Edited, the address starts at the left, in one colour, and scrolls as it is typed.
        alignment = .left
        lineBreakMode = .byTruncatingTail
        cell?.isScrollable = true
        stringValue = shown
        guard super.becomeFirstResponder() else {
            present()
            return false
        }
        if let editor = currentEditor() {
            editor.string = full
            editor.selectAll(nil)
        }
        justFocused = true
        Task { @MainActor [weak self] in self?.justFocused = false }
        editing?(true)
        return true
    }
    override func mouseDown(with event: NSEvent) {
        let fresh = currentEditor() == nil || justFocused
        justFocused = false
        super.mouseDown(with: event)
        // As in Safari: the first click takes the whole address, ready to be typed over. A drag keeps what it chose.
        if fresh, let editor = currentEditor(), editor.selectedRange.length == 0 { editor.selectAll(nil) }
    }
    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        present()
        editing?(false)
    }
}

struct BrowserAddress: NSViewRepresentable {
    let shown: String
    let full: String
    var focus = 0
    var chat: UUID?
    /// Told when editing starts and when it ends.
    var editing: (Bool) -> Void = { _ in }
    let submit: (String) -> Void
    /// The requests for the keyboard already met, per chat: a pane built again does not take it again.
    @MainActor static var handled: [UUID: Int] = [:]

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var submit: (String) -> Void = { _ in }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard let field = control as? BrowserAddressField else { return false }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                let typed = textView.string
                field.window?.makeFirstResponder(nil)
                submit(typed)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                // Escape gives up what was typed and leaves the field.
                textView.string = field.full
                field.window?.makeFirstResponder(nil)
                return true
            default:
                return false
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> BrowserAddressField {
        let field = BrowserAddressField()
        field.delegate = context.coordinator
        field.placeholderString = "Type an address, such as localhost:3000"
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("Address")
        return field
    }
    func updateNSView(_ field: BrowserAddressField, context: Context) {
        context.coordinator.submit = submit
        field.editing = editing
        field.full = full
        field.shown = shown
        if let chat, focus > 0, Self.handled[chat] != focus {
            Self.handled[chat] = focus
            // Once the field is in the window: a pane that just came in is not there yet.
            Task { @MainActor [weak field] in field?.window?.makeFirstResponder(field) }
        }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: BrowserAddressField, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 240, height: field.intrinsicContentSize.height)
    }
}

/// What the toolbar shows of the web view: its page, whether it loads and how far, and whether there is
/// a page before or after. The web view says each with key-value observing.
@MainActor @Observable final class BrowserPageWatch {
    private(set) var url: URL?
    private(set) var title = ""
    private(set) var loading = false
    private(set) var progress = 0.0
    private(set) var back = false
    private(set) var forward = false
    @ObservationIgnored private weak var webView: WKWebView?
    @ObservationIgnored private var watches: [NSKeyValueObservation] = []

    /// Whether the web view has had a page, or is getting its first.
    var started: Bool { url != nil || loading }

    func follow(_ webView: WKWebView?) {
        defer { read() }
        guard webView !== self.webView || watches.isEmpty != (webView == nil) else { return }
        self.webView = webView
        watches = []
        guard let webView else { return }
        func watch<Value>(_ path: KeyPath<WKWebView, Value>) -> NSKeyValueObservation {
            webView.observe(path) { [weak self] _, _ in Task { @MainActor in self?.read() } }
        }
        watches = [watch(\.url), watch(\.title), watch(\.isLoading), watch(\.estimatedProgress),
                   watch(\.canGoBack), watch(\.canGoForward)]
    }
    private func read() {
        let view = webView
        if url != view?.url { url = view?.url }
        if title != view?.title ?? "" { title = view?.title ?? "" }
        if loading != view?.isLoading ?? false { loading = view?.isLoading ?? false }
        if progress != view?.estimatedProgress ?? 0 { progress = view?.estimatedProgress ?? 0 }
        if back != view?.canGoBack ?? false { back = view?.canGoBack ?? false }
        if forward != view?.canGoForward ?? false { forward = view?.canGoForward ?? false }
    }
}

// MARK: The page

/// The place in the pane where a chat's page is shown. The web view belongs to the tab and outlives this
/// view: it is taken in with the agent's pointer over it, and given back to the tab's own window, which is
/// never shown, when the pane lets it go.
///
/// The page, the pointer and the pick layer are on a stage whose bounds are the page's CSS pixels. When the page
/// fits the pane the stage fills it. At a size of its own (a phone's) the stage is that size, centred on a plain
/// backdrop with a caption under it, and made smaller as a whole when the pane is smaller, never larger: AppKit
/// scales the stage's bounds, so every point converted between the window and the page, the person's clicks and
/// the engine's, comes out right at any scale.
final class BrowserPageContainer: NSView, BrowserPageHolder {
    private(set) weak var tab: BrowserTab?
    private(set) var cursor: AgentCursorView?
    /// Over the pointer: takes the mouse while the person points at an element.
    private(set) var pickLayer: BrowserPickLayer?
    /// What the page is shown on. Its bounds are the page's CSS pixels.
    let stage = BrowserStage(frame: .zero)
    /// The soft edge behind a page shown at a size of its own.
    private let edge = BrowserStageEdge(frame: .zero)
    /// The agent's light round the page while it drives it.
    let glow = BrowserGlowView(frame: .zero)
    /// What the page is laid out at and how much smaller it shows, under it: `Phone · 390 × 844 · 74 %`.
    let caption = NSTextField(labelWithString: "")
    /// How much smaller than its CSS pixels the page shows: 1 when it fits the pane, or when the pane has room.
    private(set) var scale: CGFloat = 1
    /// The caption's height.
    private var line: CGFloat = 16
    private weak var hosted: WKWebView?
    /// How the web view resized itself before it came here. It gets that back.
    private var mask: NSView.AutoresizingMask = []
    private var focusHandled = 0
    private var takeHandled = 0
    /// The page shown last was closed with the keyboard in it: the next page shown here gets it.
    private var keysLeft = false

    /// Room around a page of a size of its own, and between it and its caption.
    static let margin: CGFloat = 16, gap: CGFloat = 6
    /// The page's corners: it is a card set into the pane, and the agent's glow follows this edge.
    static let corner: CGFloat = 12

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // A large page made smaller must not spill over the toolbar while the pane is being laid out.
        clipsToBounds = true
        // A card with round corners, as Safari's page: the layer clips the page to them, and its border, drawn
        // over what it holds, is the card's hairline edge.
        layer?.cornerRadius = Self.corner
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        stage.autoresizesSubviews = false
        edge.isHidden = true
        caption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        caption.textColor = .secondaryLabelColor
        caption.alignment = .center
        caption.lineBreakMode = .byTruncatingMiddle
        caption.isHidden = true
        caption.stringValue = "Phone · 390 × 844"
        line = ceil(caption.fittingSize.height)
        caption.stringValue = ""
        for part in [edge, stage, glow, caption] as [NSView] { addSubview(part) }
        arrange()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(putAway), name: NSApplication.didHideNotification, object: nil)
        center.addObserver(self, selector: #selector(brought), name: NSApplication.willUnhideNotification, object: nil)
        center.addObserver(self, selector: #selector(windowPutAway), name: NSWindow.didMiniaturizeNotification, object: nil)
        center.addObserver(self, selector: #selector(windowBrought), name: NSWindow.didDeminiaturizeNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        paint()
    }
    /// The backdrop shows only around a page of a size of its own. Fitting the pane, the page is all there is.
    /// The edge is one pixel of the separator's colour.
    private func paint() {
        var colour: CGColor?, edgeColour: CGColor?
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if tab?.layout.size != nil { colour = NSColor.underPageBackgroundColor.cgColor }
            edgeColour = NSColor.separatorColor.cgColor
        }
        if layer?.backgroundColor != colour { layer?.backgroundColor = colour }
        if layer?.borderColor != edgeColour { layer?.borderColor = edgeColour }
        let hairline = 1 / max(1, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
        if layer?.borderWidth != hairline { layer?.borderWidth = hairline }
    }

    /// `chat` and `hub` give the page its layer for pointing at elements. The checks of the container alone leave them out.
    func show(_ tab: BrowserTab, chat: OpenChat? = nil, hub: BrowserHub? = nil, label: String) {
        if self.tab !== tab || hosted == nil || !lent && hosted?.superview !== stage {
            // Another tab comes to the front: the keyboard goes with it only if it was in the page.
            let typing = keysLeft || hosted.map { old in (window?.firstResponder as? NSView).map { $0 === old || $0.isDescendant(of: old) } ?? false } ?? false
            keysLeft = false
            release()
            let webView = tab.webView, cursor = AgentCursorView(frame: stage.bounds)
            mask = webView.autoresizingMask
            // The stage places what is on it itself. The mask is the one `park` gives the page too.
            webView.autoresizingMask = [.width, .height]
            // At its layout's size from the start: a page of a size of its own never sees the pane's for a moment.
            webView.frame = CGRect(origin: .zero, size: tab.layout.size ?? stage.bounds.size)
            stage.addSubview(webView)
            // Over the page and of its size: the pointer's points are the page's.
            stage.addSubview(cursor, positioned: .above, relativeTo: webView)
            tab.pointer = cursor
            tab.holder = self
            (self.tab, hosted, self.cursor) = (tab, webView, cursor)
            if typing { window?.makeFirstResponder(webView) }
        }
        cursor?.label = label
        if let chat, let hub {
            if pickLayer == nil, let cursor {
                let pick = BrowserPickLayer(frame: stage.bounds)
                stage.addSubview(pick, positioned: .above, relativeTo: cursor)
                pickLayer = pick
            }
            pickLayer?.attach(tab: tab, chat: chat, hub: hub)
            glow.follow(tab, chat: chat.id, hub: hub)
        }
        arrange()
    }
    /// Gives the web view back to its tab.
    func release() {
        if let tab, let cursor, tab.pointer === cursor { tab.pointer = nil }
        if let tab, tab.holder === self { tab.holder = nil }
        cursor?.removeFromSuperview()
        cursor = nil
        pickLayer?.removeFromSuperview()
        pickLayer = nil
        glow.follow(nil, chat: nil, hub: nil)
        if let hosted, hosted.superview === stage {
            hosted.removeFromSuperview()
            hosted.autoresizingMask = mask
            // Events need a window: the agent goes on in the tab's own while no pane shows the page.
            tab?.park()
        }
        (tab, hosted) = (nil, nil)
        lent = false
        arrange()
    }

    // MARK: Put away

    /// The page is in its tab's own window, as with the pane closed, while the app is hidden or its window in the Dock and
    /// the agent works in it. WebKit draws nothing in a window put away: a click there would come to nothing the page
    /// shows by a frame or a transition, and people put the app away just while the agent works.
    private(set) var lent = false
    private var keysLent = false
    /// Whether the window is put away. The checks, which hide nothing, say it themselves.
    var isAway: (NSWindow?) -> Bool = { NSApp?.isHidden == true || $0?.isMiniaturized == true }

    func lendIfPutAway() {
        guard !lent, let tab, let hosted, hosted.superview === stage, isAway(window) else { return }
        keysLent = (window?.firstResponder as? NSView).map { $0 === hosted || $0.isDescendant(of: hosted) } ?? false
        lent = true
        if tab.pointer === cursor { tab.pointer = nil }
        hosted.removeFromSuperview()
        tab.park()
    }
    /// The page comes back under the agent's pointer, at the size it had, with the keyboard if it had it.
    private func takeBack() {
        guard lent else { return }
        lent = false
        guard let tab, tab.holder === self, let hosted, let cursor else { return }
        hosted.autoresizingMask = [.width, .height]
        hosted.frame = CGRect(origin: .zero, size: tab.layout.size ?? stage.bounds.size)
        stage.addSubview(hosted, positioned: .below, relativeTo: cursor)
        tab.pointer = cursor
        if keysLent { window?.makeFirstResponder(hosted) }
        arrange()
    }
    @objc private func putAway() { if tab?.attended == true { lendIfPutAway() } }
    @objc private func brought() { takeBack() }
    @objc private func windowPutAway(_ note: Notification) { if let of = note.object as? NSWindow, of === window { putAway() } }
    @objc private func windowBrought(_ note: Notification) { if let of = note.object as? NSWindow, of === window { takeBack() } }

    // MARK: The page's place and size

    func layoutChanged() { arrange() }
    func closedWithKeys() { keysLeft = true }
    override func resizeSubviews(withOldSize oldSize: NSSize) { arrange() }
    override func layout() {
        super.layout()
        arrange()
    }

    /// Where the stage goes in a container of a size, and at what scale, for a page laid out at `layout`.
    /// The caption's line is under the stage when the layout is a size of its own.
    static func placement(of layout: BrowserViewport, in room: CGSize, caption: CGFloat) -> (stage: CGRect, scale: CGFloat) {
        guard let size = layout.size, size.width > 0, size.height > 0 else { return (CGRect(origin: .zero, size: room), 1) }
        let width = room.width - margin * 2, height = room.height - margin * 2 - gap - caption
        // Never larger than its CSS pixels; and some scale even in a pane that has no room yet.
        let scale = max(0.05, min(1, width / size.width, height / size.height))
        let shown = CGSize(width: size.width * scale, height: size.height * scale)
        // The page and its caption together in the middle. Whole points, so that the page's edge is sharp.
        let top = ((room.height - shown.height - gap - caption) / 2).rounded(.down)
        let origin = CGPoint(x: ((room.width - shown.width) / 2).rounded(.down), y: max(top, 0))
        return (CGRect(origin: origin, size: shown), scale)
    }

    /// Places the stage and what is on it for the tab's layout and the container's size. Cheap, and done again
    /// whenever either changes.
    private func arrange() {
        let layout = tab?.layout ?? .fit
        let fixed = layout.size != nil
        let (place, scale) = Self.placement(of: layout, in: bounds.size, caption: line)
        self.scale = scale
        // The container is not flipped: its origin is at the bottom, the placement's at the top.
        let frame = CGRect(x: place.minX, y: bounds.height - place.maxY, width: place.width, height: place.height)
        if stage.frame != frame { stage.frame = frame }
        if glow.frame != frame { glow.frame = frame }
        glow.corner = fixed ? 2 : Self.corner
        let page = CGRect(origin: .zero, size: CGSize(width: layout.size?.width ?? frame.width, height: layout.size?.height ?? frame.height))
        // AppKit keeps the bounds as a scale of the frame, which can read back a hair off: that is the same bounds.
        let now = stage.bounds
        if abs(now.minX) > 0.001 || abs(now.minY) > 0.001 || abs(now.width - page.width) > 0.001 || abs(now.height - page.height) > 0.001 {
            stage.setBoundsOrigin(.zero)
            stage.setBoundsSize(page.size)
        }
        // The page itself is exactly its CSS pixels.
        for part in [hosted, cursor, pickLayer] as [NSView?] {
            if let part, part.superview === stage, part.frame != page { part.frame = page }
        }
        // The agent's pointer keeps its size on screen, as the pick layer's outline does.
        cursor?.magnify = 1 / scale
        edge.isHidden = !fixed
        caption.isHidden = !fixed
        if fixed {
            // Just outside the page, so that the page does not cover its hairline.
            let round = frame.insetBy(dx: -edge.hairline, dy: -edge.hairline)
            if edge.frame != round { edge.frame = round }
            let text = layout.caption(scale: scale)
            if caption.stringValue != text { caption.stringValue = text }
            let under = CGRect(x: Self.margin, y: frame.minY - Self.gap - line, width: max(0, bounds.width - Self.margin * 2), height: line)
            if caption.frame != under { caption.frame = under }
        }
        paint()
    }

    /// Puts the keyboard into the page, once for each request, if no view has it: the address field gave it up on
    /// Return, and a view that took it since was the person's choice.
    func focus(_ request: Int) {
        guard request != focusHandled, let hosted, let window, hosted.window === window else { return }
        focusHandled = request
        if window.firstResponder === window { window.makeFirstResponder(hosted) }
    }
    /// Puts the keyboard into the page, once for each request, from whichever view has it: the terminal it was in was
    /// set aside under the expanded browser. After this update, once the page is in the window.
    func take(_ request: Int) {
        guard request > 0, request != takeHandled else { return }
        takeHandled = request
        Task { @MainActor [weak self] in
            guard let self, let hosted = self.hosted, let window = self.window, hosted.window === window else { return }
            window.makeFirstResponder(hosted)
        }
    }
}

/// The page, the agent's pointer and the pick layer, all of one size: the page's CSS pixels, from its top left.
final class BrowserStage: NSView {
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { nil }
}

/// The soft edge of a page shown at a size of its own: a shadow and a hairline round it, behind the stage, at
/// the size it shows so that the shadow does not shrink with the page.
final class BrowserStageEdge: NSView {
    /// One pixel of the screen it is on.
    var hairline: CGFloat { 1 / max(1, window?.backingScaleFactor ?? 2) }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        paint()
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        paint()
    }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        layer?.shadowPath = CGPath(rect: bounds, transform: nil)
    }
    private func paint() {
        guard let layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = NSColor.textBackgroundColor.cgColor
            layer.borderColor = NSColor.separatorColor.cgColor
        }
        layer.borderWidth = hairline
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.5 : 0.18
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: -2)
        layer.shadowPath = CGPath(rect: bounds, transform: nil)
    }
}

/// Shows a chat's page. SwiftUI may build this again at any time, which costs nothing: the web view comes
/// from the tab and goes back to it.
struct BrowserPage: NSViewRepresentable {
    let tab: BrowserTab
    let chat: OpenChat
    let hub: BrowserHub
    /// The harness's name, beside the agent's pointer.
    let label: String
    let focus: Int
    /// Requests from outside the pane, which take the keyboard from whichever view has it.
    var take = 0

    func makeNSView(context: Context) -> BrowserPageContainer { BrowserPageContainer() }
    func updateNSView(_ container: BrowserPageContainer, context: Context) {
        container.show(tab, chat: chat, hub: hub, label: label)
        container.focus(focus)
        container.take(take)
    }
    static func dismantleNSView(_ container: BrowserPageContainer, coordinator: ()) { container.release() }
}

// MARK: The steps

/// The agent's latest steps under the page, the newest last. Folded, it says only the newest.
struct BrowserSteps: View {
    let steps: [BrowserStep]
    @Binding var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 12)
                    Text("Steps").fontWeight(.medium)
                    if !expanded, let last = steps.last {
                        // Folded, a step that failed still says so.
                        if !last.ok {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityLabel("Failed")
                        }
                        Text(last.line).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                            .accessibilityLabel(last.summary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "Hide Steps" : "Show Steps")
            if expanded {
                ForEach(steps) { step in BrowserStepRow(step: step) }
            }
        }
        .font(.callout)
        // The card's own margin is above it: little more, so that the steps belong to the page.
        .padding(.horizontal, 12).padding(.top, 1).padding(.bottom, 7)
        .accessibilityElement(children: .contain).accessibilityLabel("Steps")
    }
}

struct BrowserStepRow: View {
    let step: BrowserStep

    /// A symbol for each command, so that a column of steps can be read at a glance.
    static func symbol(_ command: BrowserCommand) -> String {
        switch command {
        case .status: "info.circle"
        case .open: "globe"
        case .back: "chevron.backward"
        case .forward: "chevron.forward"
        case .reload: "arrow.clockwise"
        case .snapshot: "list.bullet.rectangle"
        case .find: "magnifyingglass"
        case .click: "cursorarrow.click"
        case .fill: "character.cursor.ibeam"
        case .type: "keyboard"
        case .press: "command"
        case .select: "filemenu.and.selection"
        case .scroll: "arrow.up.and.down"
        case .wait: "hourglass"
        case .text: "doc.plaintext"
        case .console: "terminal"
        case .network: "network"
        case .screenshot: "camera"
        case .eval: "curlybraces"
        case .resize: "aspectratio"
        case .show: "macwindow"
        case .tabs: "square.on.square"
        case .clearData: "eraser"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            // A step that did not work has a shape of its own, so that the colour is not the only thing that says so.
            Image(systemName: step.ok ? Self.symbol(step.command) : "exclamationmark.triangle")
                .foregroundStyle(step.ok ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                .frame(width: 18)
                .accessibilityHidden(true)
            // The tab by its title, as its tab shows it. Help and VoiceOver name it as the agent does, `t2`.
            Text(step.line).lineLimit(1).truncationMode(.middle)
                .accessibilityLabel(step.summary)
            Spacer(minLength: 8)
            Text(step.time, format: .dateTime.hour().minute().second())
                .monospacedDigit().foregroundStyle(.tertiary).lineLimit(1).fixedSize()
        }
        .help(step.summary)
        .accessibilityElement(children: .combine)
        .accessibilityValue(step.ok ? "" : "Did not work")
    }
}

// MARK: The page's size

/// The toolbar's menu of sizes to lay the page out at: Fit to Pane, the devices, a size of the person's own,
/// and Rotate while a size is set. The choice is the chat's tab's, the same one the agent changes with `resize`.
struct BrowserViewportMenu: View {
    let state: PickerState
    let chat: OpenChat
    var width = BrowserToolbar.button.width
    @Environment(\.browserHub) private var standIn
    @State private var choosing = false

    /// One line of the menu.
    struct Item: Equatable, Identifiable {
        enum Action: Equatable {
            case size(BrowserViewport)
            /// Asks for a width and a height first.
            case custom
            /// The same size on its side.
            case rotate
        }
        let id: String
        let title: String
        let symbol: String
        /// The current choice has a check mark.
        let checked: Bool
        let action: Action
        /// A line goes before it.
        let divided: Bool
    }

    /// The menu for a page laid out at `layout`, from top to bottom.
    static func items(_ layout: BrowserViewport) -> [Item] {
        var items = [Item(id: "fit", title: "Fit to Pane", symbol: "arrow.up.left.and.arrow.down.right", checked: layout.size == nil,
                          action: .size(.fit), divided: false)]
        for (index, device) in BrowserViewport.devices.enumerated() {
            let size = BrowserViewport(size: device.size, device: device.id)
            items.append(Item(id: device.id, title: size.label, symbol: device.symbol, checked: layout.size != nil && layout.device == device.id,
                              action: .size(size), divided: index == 0))
        }
        items.append(Item(id: "custom", title: "Custom Size…", symbol: "square.resize", checked: layout.size != nil && layout.known == nil,
                          action: .custom, divided: true))
        if layout.size != nil {
            items.append(Item(id: "rotate", title: "Rotate", symbol: "rotate.right", checked: false, action: .rotate, divided: false))
        }
        return items
    }

    /// Does what an item says to the chat's tab, made if the chat has none yet: the size can be chosen before the
    /// first page. True when the person is to be asked for a size first.
    @discardableResult
    static func choose(_ action: Item.Action, hub: BrowserHub, chat: OpenChat) -> Bool {
        let tab = hub.tab(for: chat)
        switch action {
        case .size(let layout): tab.resize(layout)
        case .rotate: tab.resize(tab.layout.rotated)
        case .custom: return true
        }
        return false
    }

    var body: some View {
        let hub = standIn ?? state.browsers
        // The tab says nothing when its layout changes, the hub does: the agent's `resize` changes it too.
        let _ = hub.revision
        let tab = hub.tabs[chat.id]
        let layout = tab?.layout ?? .fit
        Menu {
            ForEach(Self.items(layout)) { item in
                if item.divided { Divider() }
                Toggle(isOn: Binding(get: { item.checked }, set: { _ in
                    if Self.choose(item.action, hub: hub, chat: chat) { choosing = true }
                })) {
                    Label(item.title, systemImage: item.symbol)
                }
            }
        } label: {
            Label("Page Size", systemImage: layout.size == nil ? "aspectratio" : "aspectratio.fill").labelStyle(.iconOnly)
                .frame(width: width, height: BrowserToolbar.button.height).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(BrowserChromeButtonStyle()).menuIndicator(.hidden).fixedSize()
        .help(layout.size == nil ? "Lay the page out at the size of a phone, a tablet or a computer"
                                 : "The page is laid out at \(layout.label). Choose another size, or Fit to Pane")
        .accessibilityLabel("Page Size")
        .accessibilityValue(layout.label)
        .panel(isPresented: $choosing, arrowEdge: .bottom) {
            BrowserCustomSize(start: BrowserCustomSize.start(layout, tab: tab)) { size in
                choosing = false
                if let size { Self.choose(.size(size), hub: hub, chat: chat) }
            }
        }
    }
}

/// A width and a height of the person's own, in CSS pixels, for Custom Size….
struct BrowserCustomSize: View {
    let start: CGSize
    /// The size chosen, or nil for Cancel.
    let done: (BrowserViewport?) -> Void
    @State private var width: Int
    @State private var height: Int

    init(start: CGSize, done: @escaping (BrowserViewport?) -> Void) {
        self.start = start
        self.done = done
        _width = State(initialValue: Int(start.width))
        _height = State(initialValue: Int(start.height))
    }

    /// What the fields hold at first: the size the page has now, within the limits.
    static func start(_ layout: BrowserViewport, tab: BrowserTab?) -> CGSize {
        let now = layout.size ?? tab?.webView.bounds.size ?? BrowserViewport.devices[1].size
        func within(_ value: CGFloat) -> CGFloat { min(max(value.rounded(), BrowserViewport.smallest), BrowserViewport.largest) }
        return CGSize(width: within(now.width), height: within(now.height))
    }
    /// The size the fields say, if the page can be laid out at it.
    static func size(width: Int, height: Int) -> BrowserViewport? { BrowserViewport.sized(width: width, height: height) }

    var body: some View {
        let size = Self.size(width: width, height: height)
        VStack(alignment: .leading, spacing: 10) {
            Text("Custom Size").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Width")
                    TextField("Width", value: $width, format: .number.grouping(.never)).labelsHidden().frame(width: 72)
                }
                GridRow {
                    Text("Height")
                    TextField("Height", value: $height, format: .number.grouping(.never)).labelsHidden().frame(width: 72)
                }
            }
            Text("CSS pixels, each from \(Int(BrowserViewport.smallest)) to \(Int(BrowserViewport.largest)).")
                .font(.callout).foregroundStyle(size == nil ? AnyShapeStyle(ChatInk.warning) : AnyShapeStyle(.secondary))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { done(nil) }.keyboardShortcut(.cancelAction)
                // What is in the fields at the press: its key may have the action of an earlier drawing.
                Button("Set Size", action: set).keyboardShortcut(.defaultAction).disabled(size == nil)
            }
        }
        .padding(14)
        .frame(width: 240)
        // A field of numbers keeps Return to itself, and says here that it was pressed.
        .onSubmit(set)
    }
    private func set() { if let size = Self.size(width: width, height: height) { done(size) } }
}
