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
    /// Whether the chat that is shown has its browser beside it.
    var browserShown: Bool {
        guard let chat = terminals.shown else { return false }
        return browsers.policy.enabled && browsers.shown.contains(chat.id)
    }
    /// The browser is for chats in the window, and only while it is on in Settings.
    var canToggleBrowser: Bool { terminals.shown != nil && browsers.policy.enabled }
    var browserTitle: String { browserShown ? "Hide Browser" : "Show Browser" }
    /// The menu's answer, by the rules of `enabled(_:)`: nothing while a sheet or a question about closing is up.
    var browserEnabled: Bool { closeRequest == nil && screen == .projects && canToggleBrowser }
    func toggleBrowser() {
        guard let chat = terminals.shown, canToggleBrowser else { return }
        if browsers.shown.contains(chat.id) {
            // The keyboard was in the page or its address. It goes back to the terminal, not to nowhere.
            let focused = BrowserPane.keepsKeys(NSApp?.keyWindow?.firstResponder)
            browsers.shown.remove(chat.id)
            if focused { terminals.focus() }
        } else {
            browsers.shown.insert(chat.id)
        }
    }
}

/// The toolbar's Browser button, for the chat that is shown.
struct BrowserToggle: View {
    let state: PickerState

    var body: some View {
        Toggle("Browser", systemImage: "globe", isOn: Binding(get: { state.browserShown }, set: { _ in state.toggleBrowser() }))
            .disabled(!state.canToggleBrowser)
            .help(state.browsers.policy.enabled ? "\(state.browserTitle) (⌥⌘B)" : "The browser for agents is off. Settings › Browser for Agents turns it on.")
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
    @ViewBuilder var terminal: Terminal
    @ViewBuilder var pane: Pane
    @AppStorage(BrowserSplit.key) private var share = BrowserSplit.standard
    /// The pane's share while the divider is dragged. It is saved when the drag ends, not at every step.
    @State private var dragging: Double?

    var body: some View {
        GeometryReader { geometry in
            let total = geometry.size.width
            let widths = BrowserSplit.widths(total, share: dragging ?? share)
            HStack(spacing: 0) {
                terminal.frame(width: open ? widths.terminal : total)
                if open {
                    divider(total, pane: widths.pane)
                    pane.frame(width: widths.pane)
                }
            }
            .frame(width: total, height: geometry.size.height)
            .coordinateSpace(.named(BrowserSplit.space))
            .background { if open { BrowserRoom(detail: total) } }
        }
    }

    private func divider(_ total: CGFloat, pane: CGFloat) -> some View {
        let room = max(1, total - BrowserSplit.line)
        func clamped(_ share: Double) -> Double { Double(BrowserSplit.widths(total, share: share).pane / room) }
        return Rectangle().fill(.separator).frame(width: BrowserSplit.line)
            .overlay {
                // Wider than the line, as a split view's divider is to the pointer.
                Color.clear.frame(width: 9).contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(BrowserSplit.space))
                        .onChanged { dragging = clamped(Double((total - $0.location.x) / room)) }
                        .onEnded { _ in
                            if let dragging { share = clamped(dragging) }
                            dragging = nil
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
            guard !made, detail > 0, let window, window.isVisible, !window.styleMask.contains(.fullScreen),
                  let screen = window.screen ?? NSScreen.main else { return }
            made = true
            let first = !UserDefaults.standard.bool(forKey: Self.key)
            UserDefaults.standard.set(true, forKey: Self.key)
            var width = window.frame.width + max(0, BrowserSplit.least - detail)
            if first { width = max(width, LauncherLayout.browsing.width) }
            let frame = LauncherLayout.widened(window.frame, to: width, within: screen.visibleFrame)
            guard frame != window.frame else { return }
            // Not in the middle of SwiftUI's update of the view that asked.
            DispatchQueue.main.async {
                window.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            }
        }
    }

    func makeNSView(context: Context) -> Room { Room() }
    func updateNSView(_ room: Room, context: Context) {
        room.detail = detail
        room.make()
    }
}

// MARK: The pane

/// The browser beside a chat's terminal: its control strip, an address field, the page with the agent's
/// pointer over it, any approval, and the agent's latest steps.
struct BrowserPane: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.browserHub) private var standIn
    /// Folded at first: the newest step in one line leaves the page its room.
    @AppStorage("browserStepsShown") private var stepsShown = false
    @State private var page = BrowserPageWatch()
    /// Why what the person last asked for from the address row did not happen.
    @State private var problem: String?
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
        /// `BrowserControlBar`, which says who has the browser: there is something to have once the chat has a tab.
        var bar: Bool
        /// `BrowserTabStrip`, from the second tab on.
        var strip = false
        /// The page, or else the line about how pages are opened.
        var page: Bool
        var approval: Bool
        /// The steps in the list, the newest last. None: no list.
        var steps: [BrowserStep]
    }
    /// The step list's length. The agent's whole history is in its own transcript.
    static let latest = 5

    static func parts(tab: BrowserTab?, started: Bool, approval: BrowserApproval?, steps: [BrowserStep], tabs: Int = 1) -> Parts {
        Parts(bar: tab != nil, strip: tabs > 1, page: tab != nil && started, approval: approval != nil, steps: Array(steps.suffix(latest)))
    }

    var body: some View {
        let hub = standIn ?? state.browsers
        let tab = hub.frontTab(chat.id)
        let parts = Self.parts(tab: tab, started: page.started, approval: hub.approvals[chat.id], steps: hub.steps[chat.id] ?? [],
                               tabs: hub.records(chat.id).count)
        VStack(spacing: 0) {
            // The strip draws its own edge under it, in the agent's colour while the agent has the browser.
            BrowserControlBar(state: state, chat: chat)
            if parts.strip {
                BrowserTabStrip(hub: hub, chat: chat)
                Divider()
            }
            HStack(spacing: 0) {
                BrowserAddressRow(page: page, focus: hub.addressFocus[chat.id] ?? 0, chat: chat.id,
                                  site: AnyView(BrowserSiteButton(hub: hub, chat: chat, page: page.url) { notice = $0 }),
                                  go: { go($0, hub: hub) }, submit: { open($0, hub: hub) })
                BrowserNewTabButton(state: state, chat: chat)
                BrowserPickButton(state: state, chat: chat)
                BrowserViewportMenu(state: state, chat: chat)
            }
            // The loading bar runs the width of the whole row.
            .overlay(alignment: .bottom) { BrowserLoadingBar(page: page) }
            Divider()
            BrowserDevServerBar(state: state, chat: chat)
            if let problem = problem ?? hub.tabProblems[chat.id] {
                BrowserProblem(text: problem) {
                    self.problem = nil
                    hub.tabProblems[chat.id] = nil
                }
                Divider()
            } else if let notice {
                BrowserNotice(text: notice) { self.notice = nil }
                Divider()
            }
            Group {
                if parts.page, let tab {
                    BrowserPage(tab: tab, chat: chat, hub: hub, label: chat.harness.name, focus: pageFocus)
                } else {
                    ContentUnavailableView {
                        Label("No Page Open", systemImage: "globe")
                    } description: {
                        // A tab the person opened beside others waits for their address.
                        Text(parts.strip ? "Type an address above." : Self.emptyLine(chat.harness))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // While the agent is paused at the person's click, the question whether to take over shows over the page.
            .overlay { BrowserTakeOverQuestion(hub: hub, chat: chat) }
            if parts.approval {
                Divider()
                BrowserApprovalBar(state: state, chat: chat)
            }
            if hub.clearQuestions[chat.id] != nil {
                Divider()
                BrowserClearBar(state: state, chat: chat)
            }
            if !parts.steps.isEmpty {
                Divider()
                BrowserSteps(steps: parts.steps, expanded: $stepsShown)
            }
        }
        .onChange(of: tab.map(ObjectIdentifier.init), initial: true) {
            page.follow(tab?.webView)
            // What went wrong in one tab is not about the next.
            problem = nil
        }
        // A page that opened after all says more than a failure that came before it.
        .onChange(of: page.url) { problem = nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Browser")
    }

    /// The person's step from the address row. It is allowed whatever the policy says: the person asked for it.
    private func go(_ step: BrowserAddressRow.Step, hub: BrowserHub) {
        problem = nil
        if step == .stop {
            hub.frontTab(chat.id)?.webView.stopLoading()
            return
        }
        Task {
            do {
                try await hub.steer(chat) { tab in
                    switch step {
                    case .back: try await tab.back()
                    case .forward: try await tab.forward()
                    case .reload: try await tab.reload()
                    case .stop: break
                    }
                }
            } catch { problem = Self.words(error) }
        }
    }
    private func open(_ typed: String, hub: BrowserHub) {
        problem = nil
        guard !typed.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task {
            problem = await navigate(typed, hub: hub)
            // The keyboard goes to the page that opened, unless the person has put it somewhere else meanwhile.
            if problem == nil { pageFocus += 1 }
        }
    }
    /// The one place that opens what the person typed. It returns the words to show when that fails, nil when it worked.
    private func navigate(_ typed: String, hub: BrowserHub) async -> String? {
        guard let url = Self.address(typed) else {
            return "Type an address, such as localhost:3000 or example.com. The browser does not search the web."
        }
        do {
            try await hub.steer(chat) { try await $0.open(url) }
            return nil
        } catch {
            return Self.words(error).map { "Could not open \(Self.display(url)). " + $0 }
        }
    }

    /// What the pane says before any page, in words for the harness at hand.
    static func emptyLine(_ harness: Harness) -> String {
        switch harness.id {
        // These are not told of the browser in this version.
        case "hermes", "openclaw", "qwen", "omp", "goose": "\(harness.name) cannot use the browser yet. You can still open pages here: type an address above."
        // Pi has the command line, through its skill, and no MCP tools.
        case "pi": "\(harness.name) opens pages here with shellstar-browser open, or type an address above."
        default: "\(harness.name) opens pages here with \(BrowserCommand.open.toolName), or type an address above."
        }
    }
    /// What went wrong, for the person. A page that is slow to load goes on loading, and says so itself.
    static func words(_ error: Error) -> String? {
        guard let error = error as? BrowserError else { return nil }
        switch error {
        case .navigation(let words), .unsupported(let words), .script(let words):
            return words.isEmpty ? "Something went wrong." : words.hasSuffix(".") ? words : words + "."
        case .timeout, .noElement, .staleRef: return nil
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
        let local = name == "localhost" || name.hasSuffix(".localhost") || name.hasSuffix(".test") || ip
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

// MARK: The tabs

/// The chat's tabs above the address row, from the second tab on. Each shows its page's title, the agent's tab
/// has the agent's mark, and a tab that asks the person about a site has a dot.
struct BrowserTabStrip: View {
    let hub: BrowserHub
    let chat: OpenChat
    /// A tab is never narrower: past that, the strip scrolls.
    static let narrowest: CGFloat = 96

    struct Item: Equatable, Identifiable {
        let name: String
        /// The page's title, else its host, else "New Tab".
        let title: String
        let address: String
        let front: Bool
        /// The agent's tab.
        let agents: Bool
        /// It asks the person about a site.
        let asking: Bool
        /// The agent acted in it a moment ago.
        let live: Bool
        let loading: Bool
        var id: String { name }
        /// `t2 · Stats — localhost:5173/stats`
        var help: String { "\(name) · \(title)" + (address.isEmpty ? "" : " — " + address) }
    }

    /// What the strip shows, apart from drawing it.
    static func items(group: BrowserTabGroup, approvals: [BrowserApproval], steps: [BrowserStep], now: Date = .now) -> [Item] {
        group.order.map { record in
            let page = record.page
            let host = page.url.flatMap { $0.isFileURL ? $0.lastPathComponent : $0.host(percentEncoded: false) } ?? ""
            let title = page.title.isEmpty ? (host.isEmpty ? "New Tab" : host) : page.title
            let latest = steps.last { $0.tab == record.name }?.time
            return Item(name: record.name, title: title, address: BrowserPane.display(page.url), front: record.name == group.front,
                        agents: record.name == group.agent, asking: approvals.contains { $0.tab == record.name },
                        live: BrowserControlStrip.live(since: latest, now: now), loading: page.loading)
        }
    }

    var body: some View {
        // A title or an address that changes shows at once.
        let _ = hub.revision
        if let group = hub.groups[chat.id], group.order.count > 1 {
            let items = Self.items(group: group, approvals: hub.questions[chat.id] ?? [], steps: hub.steps[chat.id] ?? [])
            GeometryReader { geometry in
                let width = max(Self.narrowest, geometry.size.width / CGFloat(max(1, items.count)))
                ScrollViewReader { scroller in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                BrowserTabButton(item: item, place: index + 1, count: items.count,
                                                 select: { hub.select(chat.id, item.name) },
                                                 close: { hub.closeTab(chat.id, item.name) },
                                                 closeOthers: { for other in items where other.name != item.name { hub.closeTab(chat.id, other.name) } },
                                                 reload: { hub.groups[chat.id]?.record(item.name)?.tab.webView.reload() })
                                    .frame(width: width)
                                    .id(item.name)
                            }
                        }
                    }
                    .onChange(of: group.front, initial: true) { scroller.scrollTo(group.front) }
                }
            }
            .frame(height: 28)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Tabs")
        }
    }
}

/// One tab in the strip: a click shows it, its close button closes it.
struct BrowserTabButton: View {
    let item: BrowserTabStrip.Item
    let place: Int
    let count: Int
    let select: () -> Void
    let close: () -> Void
    let closeOthers: () -> Void
    let reload: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 5) {
            if item.agents {
                AgentMarkShape().fill(.tint).frame(width: 8, height: 10)
                    .opacity(item.live ? 1 : 0.6)
                    .help("The agent's tab")
            }
            Text(item.title)
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(item.loading ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity, alignment: .leading)
            if item.asking {
                Circle().fill(.orange).frame(width: 6, height: 6).help("Asks you about a site")
            }
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                    .frame(width: 16, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .opacity(item.front || hovered ? 1 : 0)
            .help("Close \(item.name)")
            .accessibilityLabel("Close \(item.name)")
        }
        .font(.callout)
        .padding(.leading, 8).padding(.trailing, 4)
        .frame(maxHeight: .infinity)
        // The tab beside the chat is as light as the page; the others are a shade darker, with a line between them.
        .background(item.front ? AnyShapeStyle(.background) : AnyShapeStyle(.primary.opacity(0.06)))
        .overlay(alignment: .trailing) {
            if !item.front { Rectangle().fill(.separator).frame(width: 1).padding(.vertical, 6) }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovered = $0 }
        .help(item.help)
        .contextMenu {
            Button("Close Tab", action: close)
            Button("Close Other Tabs", action: closeOthers).disabled(count < 2)
            Button("Reload", action: reload)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name), \(item.title), tab \(place) of \(count)" + (item.agents ? ", the agent's tab" : ""))
        .accessibilityAddTraits(item.front ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Close Tab", close)
    }
}

/// The address row's + : a new tab, at the front, for an address of the person's.
struct BrowserNewTabButton: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.browserHub) private var standIn

    var body: some View {
        let hub = standIn ?? state.browsers
        let room = hub.roomForTab(chat.id)
        Button { hub.newTab(chat) } label: {
            Label("New Tab", systemImage: "plus").labelStyle(.iconOnly)
                .frame(width: 28, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).imageScale(.large)
        .disabled(!room)
        .help(room ? "Open a new tab (⌘T)" : BrowserHub.limitWords)
    }
}

// MARK: The address row

/// Back, Forward, Reload or Stop, and the address, with a thin line under them while a page loads.
struct BrowserAddressRow: View {
    enum Step { case back, forward, reload, stop }
    let page: BrowserPageWatch
    /// Raised when the person opens a tab: the address field takes the keyboard.
    var focus = 0
    var chat: UUID?
    /// The site button at the start of the field: what the project's browser keeps, and Clear Website Data….
    var site: AnyView? = nil
    let go: (Step) -> Void
    let submit: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            button("Back", "chevron.backward", "Show the previous page", .back).disabled(!page.back)
            button("Forward", "chevron.forward", "Show the next page", .forward).disabled(!page.forward)
            // One place for both, so that the field does not move when a page starts or stops loading.
            if page.loading {
                button("Stop Loading", "xmark", "Stop loading this page", .stop)
            } else {
                button("Reload Page", "arrow.clockwise", "Reload this page", .reload).disabled(page.url == nil)
            }
            if let site { site.padding(.leading, 4) }
            BrowserAddress(shown: BrowserPane.display(page.url), full: page.url?.absoluteString ?? "", focus: focus, chat: chat, submit: submit)
                .padding(.leading, site == nil ? 6 : 2)
        }
        .buttonStyle(.borderless).imageScale(.large)
        .padding(.horizontal, 6).padding(.vertical, 6)
    }

    /// A button as wide as a toolbar's, which takes a click anywhere in it, not only on its symbol.
    private func button(_ title: String, _ symbol: String, _ help: String, _ step: Step) -> some View {
        Button { go(step) } label: {
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
                .frame(width: 28, height: 24).contentShape(Rectangle())
        }
        .help(help)
    }
}

/// The address field. An AppKit field of its own, so that the window can tell its keys are the field's.
final class BrowserAddressField: NSTextField {
    /// The address while the field is not being edited.
    var shown = "" {
        didSet { if currentEditor() == nil, stringValue != shown { stringValue = shown } }
    }
    /// The whole address, to edit.
    var full = ""
    /// The field took the keyboard in this turn of the run loop. The window makes a field the first responder before
    /// it hands it the click, so a first click finds the field already being edited.
    private var justFocused = false

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        if let editor = currentEditor() {
            editor.string = full
            editor.selectAll(nil)
        }
        justFocused = true
        Task { @MainActor [weak self] in self?.justFocused = false }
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
        stringValue = shown
    }
}

struct BrowserAddress: NSViewRepresentable {
    let shown: String
    let full: String
    var focus = 0
    var chat: UUID?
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
        field.bezelStyle = .roundedBezel
        field.placeholderString = "Type an address, such as localhost:3000"
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("Address")
        return field
    }
    func updateNSView(_ field: BrowserAddressField, context: Context) {
        context.coordinator.submit = submit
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

/// A line under the address row about what the person asked for that did not happen.
struct BrowserProblem: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
            Text(text).lineLimit(3).help(text)
            Spacer(minLength: 4)
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .font(.callout).foregroundStyle(.secondary)
        .padding(.horizontal, 12).padding(.vertical, 7)
    }
}

/// What the address row shows of the web view: its page, whether it loads and how far, and whether there is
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
    /// The page shown last was closed with the keyboard in it: the next page shown here gets it.
    private var keysLeft = false

    /// Room around a page of a size of its own, and between it and its caption.
    static let margin: CGFloat = 16, gap: CGFloat = 6
    /// The page's corners: it is a card set into the pane, and the agent's glow follows this edge.
    static let corner: CGFloat = 12

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // A large page made smaller must not spill over the address row while the pane is being laid out.
        clipsToBounds = true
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
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }
    /// The backdrop shows only around a page of a size of its own. Fitting the pane, the page is all there is.
    private func paint() {
        var colour: CGColor?
        if tab?.layout.size != nil { effectiveAppearance.performAsCurrentDrawingAppearance { colour = NSColor.underPageBackgroundColor.cgColor } }
        if layer?.backgroundColor != colour { layer?.backgroundColor = colour }
    }

    /// `chat` and `hub` give the page its layer for pointing at elements. The checks of the container alone leave them out.
    func show(_ tab: BrowserTab, chat: OpenChat? = nil, hub: BrowserHub? = nil, label: String) {
        if self.tab !== tab || hosted == nil || hosted?.superview !== stage {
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
        arrange()
    }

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
}

/// How far the page has come, under the address row while it loads.
struct BrowserLoadingBar: View {
    let page: BrowserPageWatch
    var body: some View {
        Group {
            if page.loading {
                GeometryReader { geometry in
                    Rectangle().fill(.tint)
                        .frame(width: geometry.size.width * max(0.08, min(1, page.progress)), height: 2)
                        .animation(.easeOut(duration: 0.25), value: page.progress)
                }
                .frame(height: 2)
                .transition(.opacity)
                .accessibilityHidden(true)
            }
        }
        .animation(.easeOut(duration: 0.2), value: page.loading)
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

    func makeNSView(context: Context) -> BrowserPageContainer { BrowserPageContainer() }
    func updateNSView(_ container: BrowserPageContainer, context: Context) {
        container.show(tab, chat: chat, hub: hub, label: label)
        container.focus(focus)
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
        .padding(.horizontal, 12).padding(.vertical, 7)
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

/// The address row's menu of sizes to lay the page out at: Fit to Pane, the devices, a size of the person's own,
/// and Rotate while a size is set. The choice is the chat's tab's, the same one the agent changes with `resize`.
struct BrowserViewportMenu: View {
    let state: PickerState
    let chat: OpenChat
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
                .frame(width: 28, height: 24).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize()
        .imageScale(.large)
        .padding(.trailing, 6)
        .help(layout.size == nil ? "Lay the page out at the size of a phone, a tablet or a computer"
                                 : "The page is laid out at \(layout.label). Choose another size, or Fit to Pane")
        .accessibilityLabel("Page Size")
        .accessibilityValue(layout.label)
        .popover(isPresented: $choosing, arrowEdge: .bottom) {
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
                .font(.callout).foregroundStyle(size == nil ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Set Size") { done(size) }.keyboardShortcut(.defaultAction).disabled(size == nil)
            }
        }
        .padding(14)
        .frame(width: 240)
    }
}
