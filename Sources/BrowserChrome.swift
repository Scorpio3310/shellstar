import SwiftUI
import AppKit

// The browser pane's chrome, in the manner of Safari's toolbar on macOS 26: Back and Forward, the address with whoever
// has the browser in it, Point at Element and Page Size, and New Tab and Expand Browser in capsules of glass; the tabs
// under them, with their icons and the agent's mark; the banners about a dev server, a problem or a notice; and the
// pane before any page.

extension EnvironmentValues {
    /// The checks' pictures paint the chrome's glass: Liquid Glass draws nothing off screen.
    @Entry var browserPaintsGlass = false
}

/// Liquid Glass for a part of the chrome, in its shape, as Apple's guide has it: the glass is the part's own, so that
/// it draws behind what the part shows, lends it its vibrancy and answers the pointer. Glass put behind a part as a
/// view of its own is drawn over the part on screen, inside a `GlassEffectContainer`, and blurs it. `on` false leaves
/// the part bare. Off screen, glass draws nothing, and what is in it neither: the checks' pictures paint a stand-in
/// behind the part, a light fill, a bright rim and a soft shadow.
struct BrowserGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var on = true
    @Environment(\.browserPaintsGlass) private var painted
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if painted {
            content.background {
                if on {
                    let dark = scheme == .dark
                    shape.fill(LinearGradient(colors: dark ? [Color(white: 1, opacity: 0.15), Color(white: 1, opacity: 0.095)]
                                                           : [Color(white: 1, opacity: 0.98), Color(white: 1, opacity: 0.84)],
                                              startPoint: .top, endPoint: .bottom))
                        .overlay(shape.strokeBorder(LinearGradient(colors: dark ? [Color(white: 1, opacity: 0.26), Color(white: 1, opacity: 0.06)]
                                                                                  : [Color(white: 1, opacity: 1), Color(white: 0, opacity: 0.13)],
                                                                    startPoint: .top, endPoint: .bottom), lineWidth: 0.6))
                        .shadow(color: .black.opacity(dark ? 0.5 : 0.11), radius: 2.5, y: 1)
                }
            }
        } else {
            content.glassEffect(on ? .regular.interactive() : .identity, in: shape)
        }
    }
}

extension View {
    func browserGlass<S: InsettableShape>(_ shape: S, on: Bool = true) -> some View { modifier(BrowserGlass(shape: shape, on: on)) }
}

/// The surface of the pane: the toolbar, the tabs, the margin round the page and the rows under it, with no line
/// between them.
enum BrowserSurface {
    static var colour: Color { Color(nsColor: .windowBackgroundColor) }
}

/// A symbol button of the chrome, as Safari's: no bezel of its own, in the accent colour while it is on, dimmed while
/// it cannot be used. `small` is for the buttons inside the address.
struct BrowserChromeButtonStyle: ButtonStyle {
    var on = false
    var small = false

    func makeBody(configuration: Configuration) -> some View { Drawn(configuration: configuration, on: on, small: small) }

    private struct Drawn: View {
        let configuration: Configuration
        let on: Bool
        let small: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let tone: AnyShapeStyle = on ? AnyShapeStyle(.tint) : !enabled ? AnyShapeStyle(.quaternary)
                : small ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary.opacity(0.78))
            configuration.label
                .font(.system(size: small ? 12.5 : 14, weight: small ? .semibold : .medium))
                .foregroundStyle(tone)
                .opacity(configuration.isPressed ? 0.5 : 1)
                .contentShape(Rectangle())
        }
    }
}

// MARK: The toolbar

/// The row above the tabs: Back and Forward, the address with whoever has the browser in it, Point at Element and
/// Page Size, and Open in Default Browser with New Tab and Expand Browser, each group in a capsule of glass. In a
/// narrow pane Take Over or Hand Back is its symbol alone and the buttons close up a little; narrower still Point at
/// Element, the sizes and Open in Default Browser fold into one menu, ⋯; and at the narrowest New Tab and Expand
/// Browser join them there, so that the address keeps its room.
struct BrowserToolbar: View {
    enum Step { case back, forward, reload, stop }
    let state: PickerState
    let chat: OpenChat
    let page: BrowserPageWatch
    /// Raised when the person opens a tab: the address field takes the keyboard.
    var focus = 0
    /// The site button at the start of the address: what the project's browser keeps, and Clear Website Data….
    var site: AnyView? = nil
    /// When the agent's latest step came. Nil reads the hub's steps; the pictures set it.
    var stepped: Date? = nil
    let go: (Step) -> Void
    let submit: (String) -> Void
    @Environment(\.browserHub) private var standIn
    /// The ring on the agent's mark: a step came a moment ago.
    @State private var live = false
    /// The toolbar's own width, which is the pane's less its margins.
    @State private var width: CGFloat = 1000

    /// A button in the toolbar's capsules is as wide as Safari's, and as tall as the capsule.
    nonisolated static let button = CGSize(width: 34, height: 30)
    nonisolated static let spacing: CGFloat = 8

    /// How the toolbar fits its width.
    struct Fit: Equatable {
        /// Take Over or Hand Back as its symbol alone, and the buttons a little narrower, closer together.
        var compact = false
        /// Point at Element, Page Size and Open in Default Browser in one menu, ⋯.
        var folded = false
        /// New Tab and Expand Browser in ⋯ too.
        var least = false
        // The buttons close up with Take Over's words gone, so that the address keeps its room beside all of them.
        /// The width of Back and Forward, of Point at Element and Page Size, and of ⋯.
        var step: CGFloat { compact ? 30 : BrowserToolbar.button.width }
        /// The width of Open in Default Browser, New Tab and Expand Browser.
        var small: CGFloat { compact ? 28 : BrowserToolbar.button.height }
        /// The room between the capsules.
        var gap: CGFloat { compact ? 6 : BrowserToolbar.spacing }
    }
    /// Take Over and Hand Back say their words from this width of the toolbar on, a pane of 600 points.
    nonisolated static let wordsFrom: CGFloat = 580
    /// Point at Element, the sizes and Open in Default Browser fold into ⋯ under this width of the toolbar, a pane of 500 points.
    nonisolated static let foldUnder: CGFloat = 480
    /// New Tab and Expand Browser join them under this width, a pane of 400 points.
    nonisolated static let leastUnder: CGFloat = 380
    nonisolated static func fit(_ width: CGFloat) -> Fit {
        Fit(compact: width < wordsFrom, folded: width < foldUnder, least: width < leastUnder)
    }

    var body: some View {
        let hub = standIn ?? state.browsers
        // A title that changes in the agent's tab shows at once.
        let _ = hub.revision
        let latest = stepped ?? hub.steps[chat.id]?.last?.time
        // The step a command just made counts at once: `live` follows it only a moment later, and the mark would
        // flick to waiting between the command's end and then.
        let turn = BrowserTurnShown.of(hub, chat, live: live || BrowserTurn.live(since: latest))
        let fit = Self.fit(width)
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: fit.gap) {
                HStack(spacing: 0) {
                    button("Back", "chevron.backward", "Show the previous page", .back, width: fit.step).disabled(!page.back)
                    button("Forward", "chevron.forward", "Show the next page", .forward, width: fit.step).disabled(!page.forward)
                }
                .browserGlass(Capsule())
                BrowserAddressBox(page: page, focus: focus, chat: chat.id, site: site, turn: turn, compact: fit.compact, hub: hub,
                                  go: go, submit: submit)
                if fit.folded {
                    BrowserMoreMenu(state: state, chat: chat, all: fit.least, width: fit.step)
                        .browserGlass(Capsule())
                } else {
                    HStack(spacing: 0) {
                        BrowserPickButton(state: state, chat: chat, width: fit.step)
                        BrowserViewportMenu(state: state, chat: chat, width: fit.step)
                    }
                    .browserGlass(Capsule())
                }
                if !fit.least {
                    HStack(spacing: 0) {
                        if !fit.folded { BrowserOutsideButton(state: state, chat: chat, width: fit.small) }
                        BrowserNewTabButton(state: state, chat: chat, width: fit.small)
                        BrowserExpandButton(state: state, chat: chat, width: fit.small)
                    }
                    .browserGlass(Capsule())
                }
            }
        }
        .overlay(alignment: .topLeading) {
            // For a few seconds after the person's words in the chat handed the browser back: under the mark, over
            // the tabs and the page (the pane puts the toolbar in front of them), within the toolbar's width.
            if let turn, turn.mode == .wroteBack {
                let mark = fit.step * 2 + fit.gap + BrowserAddressBox.inset + BrowserTurnMark.side / 2
                BrowserTurnCallout(turn: turn, hub: hub, chat: chat.id, arrow: mark - 4)
                    .frame(maxWidth: width, alignment: .leading)
                    .fixedSize(horizontal: width >= 360, vertical: true)
                    .offset(x: -4, y: Self.button.height + 3)
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }
        }
        .animation(.easeOut(duration: 0.2), value: turn?.mode == .wroteBack)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: turn?.mode.owner) { was, now in
            // VoiceOver hears who has the browser when it changes hands, and why after the person's words in the chat.
            guard let was, let now, let turn, was != now else { return }
            AccessibilityNotification.Announcement(turn.mode == .wroteBack ? BrowserTurn.spoken(turn.mode, turn.harness)
                                                   : BrowserTurn.announcement(now, turn.harness)).post()
        }
        .task(id: latest) { await follow(latest) }
    }

    private func button(_ title: String, _ symbol: String, _ help: String, _ step: Step, width: CGFloat) -> some View {
        Button { go(step) } label: {
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
                .frame(width: width, height: Self.button.height)
        }
        .buttonStyle(BrowserChromeButtonStyle())
        .help(help)
    }

    /// The ring comes with a step and goes two seconds after the last one: one wait per step, no timer that ticks.
    private func follow(_ latest: Date?) async {
        let left = latest.map { BrowserTurn.lively - Date.now.timeIntervalSince($0) } ?? 0
        withAnimation(.easeOut(duration: 0.15)) { live = left > 0 }
        guard left > 0 else { return }
        try? await Task.sleep(for: .seconds(left))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.4)) { live = false }
    }
}

/// The address in its capsule: whoever has the browser and the site button at its start, Reload or Stop and Take Over
/// or Hand Back at its end, and the loading line along its lower edge. Outlined in the agent's colour while the agent
/// has the browser. Not being edited, it shows the page's host, and the rest of the address dimmer, in the middle, as
/// Safari does. Being edited, it shows the whole address from the start.
struct BrowserAddressBox: View {
    let page: BrowserPageWatch
    var focus = 0
    var chat: UUID?
    var site: AnyView? = nil
    /// Who has the browser. Nil before the chat has a tab: no one yet, and the capsule is as it always was.
    var turn: BrowserTurnShown? = nil
    /// Take Over or Hand Back as its symbol alone.
    var compact = false
    var hub: BrowserHub? = nil
    let go: (BrowserToolbar.Step) -> Void
    let submit: (String) -> Void
    @State private var editing = false

    /// The room at the capsule's ends. The mark's middle is the middle of the capsule's round end.
    static let inset: CGFloat = 3
    /// The agent's outline round the capsule.
    static let outline: CGFloat = 1.5

    var body: some View {
        let height = BrowserToolbar.button.height
        HStack(spacing: 0) {
            if let turn, let hub, let chat {
                BrowserTurnMark(turn: turn, hub: hub, chat: chat)
            }
            if let site { site }
            // One that did not open stays, to be corrected, while the pane says so.
            let left = chat.flatMap { hub?.unreached($0) }
            BrowserAddress(shown: left.map { typed in BrowserPane.address(typed).map(BrowserPane.display) ?? typed } ?? BrowserPane.display(page.url),
                           full: left ?? page.url?.absoluteString ?? "", focus: focus, chat: chat,
                           editing: { editing = $0 }, submit: submit)
            // One place for both, kept while the address is edited, so that the address does not move when a page
            // starts or stops loading, nor when the person starts typing.
            Group {
                if page.loading {
                    button("Stop Loading", "xmark", "Stop loading this page", .stop)
                } else {
                    button("Reload Page", "arrow.clockwise", "Reload this page", .reload).disabled(page.url == nil)
                }
            }
            .opacity(editing ? 0 : 1)
            .allowsHitTesting(!editing)
            .accessibilityHidden(editing)
            if let turn, let hub, let chat {
                BrowserTurnButton(turn: turn, compact: compact, hub: hub, chat: chat)
                    .fixedSize()
                    .padding(.leading, 1)
            }
        }
        .padding(.horizontal, Self.inset)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .browserGlass(Capsule())
        .overlay { BrowserLoadingBar(page: page) }
        .overlay {
            // The agent's colour round the address while the agent has the browser; nothing extra while the person has it.
            if turn?.mode.owner == .agent {
                // As round as a capsule: a capsule's own stroke has flat bits at its ends.
                RoundedRectangle(cornerRadius: height / 2, style: .circular)
                    .strokeBorder(AgentTint.color.opacity(0.8), lineWidth: Self.outline).allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .overlay {
            // The field has no focus ring of its own: the capsule has one round it while the address is edited. A
            // rounded rectangle as round as a capsule, which draws its stroke's ends evenly.
            if editing {
                RoundedRectangle(cornerRadius: height / 2 + 3, style: .circular)
                    .strokeBorder(.tint.opacity(0.5), lineWidth: 3).padding(-3).allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: turn?.mode.owner)
    }

    private func button(_ title: String, _ symbol: String, _ help: String, _ step: BrowserToolbar.Step) -> some View {
        Button { go(step) } label: {
            Label(title, systemImage: symbol).labelStyle(.iconOnly).frame(width: 28, height: 28)
        }
        .buttonStyle(BrowserChromeButtonStyle(small: true))
        .help(help)
    }
}

/// How far the page has come, along the address capsule's lower edge, inside it, while it loads.
struct BrowserLoadingBar: View {
    let page: BrowserPageWatch
    var body: some View {
        Group {
            if page.loading {
                GeometryReader { geometry in
                    Rectangle().fill(.tint)
                        .frame(width: geometry.size.width * max(0.08, min(1, page.progress)), height: 2.5)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .animation(.easeOut(duration: 0.25), value: page.progress)
                }
                .clipShape(Capsule())
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .animation(.easeOut(duration: 0.2), value: page.loading)
    }
}

/// The toolbar's + : a new tab, at the front, for an address of the person's.
struct BrowserNewTabButton: View {
    let state: PickerState
    let chat: OpenChat
    var width = BrowserToolbar.button.height
    @Environment(\.browserHub) private var standIn

    var body: some View {
        let hub = standIn ?? state.browsers
        let room = hub.roomForTab(chat.id)
        Button { hub.newTab(chat) } label: {
            Label("New Tab", systemImage: "plus").labelStyle(.iconOnly)
                .frame(width: width, height: BrowserToolbar.button.height)
        }
        .buttonStyle(BrowserChromeButtonStyle())
        .disabled(!room)
        .help(room ? "Open a new tab (⌘T)" : BrowserHub.limitWords)
    }
}

/// Expand Browser beside New Tab: the browser takes the chat's whole area, or gives the terminal its share back, as
/// View › Expand Browser does.
struct BrowserExpandButton: View {
    let state: PickerState
    let chat: OpenChat
    var width = BrowserToolbar.button.height
    @Environment(\.browserHub) private var standIn

    static func title(_ on: Bool) -> String { on ? "Show Chat Beside Browser" : "Expand Browser" }
    static func help(_ on: Bool) -> String { on ? "Show the chat beside the browser (⇧⌥⌘B)" : "Give the browser the chat's whole area (⇧⌥⌘B)" }
    static func symbol(_ on: Bool) -> String { on ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right" }

    /// Expands the chat's browser, or puts the terminal beside it again.
    static func toggle(_ hub: BrowserHub, _ chat: OpenChat) {
        // Set aside, the terminal cannot keep the keyboard: when it had it, the page gets it.
        let keys = chat.view.window?.firstResponder as? NSView
        hub.expand(chat.id, !hub.expanded.contains(chat.id), keysInTerminal: keys.map { $0 === chat.view || $0.isDescendant(of: chat.view) } ?? false)
    }

    var body: some View {
        let hub = standIn ?? state.browsers
        let on = hub.expanded.contains(chat.id)
        Button { Self.toggle(hub, chat) } label: {
            Label(Self.title(on), systemImage: Self.symbol(on))
                .labelStyle(.iconOnly)
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: width, height: BrowserToolbar.button.height)
        }
        .buttonStyle(BrowserChromeButtonStyle())
        .help(Self.help(on))
        .accessibilityLabel(Self.title(on))
    }
}

/// Point at Element, the sizes and Open in Default Browser in one menu, in a pane too narrow for their buttons: the address needs the room. At
/// the narrowest, New Tab and Expand Browser are there too.
struct BrowserMoreMenu: View {
    let state: PickerState
    let chat: OpenChat
    /// New Tab and Expand Browser as well.
    var all = false
    var width: CGFloat = BrowserToolbar.button.width
    @Environment(\.browserHub) private var standIn
    @State private var choosing = false

    static let title = "Point at Element, Page Size and Open in Default Browser"
    static let everything = "Point at Element, Page Size, Open in Default Browser, New Tab and Expand Browser"

    var body: some View {
        let hub = standIn ?? state.browsers
        // A page that opens or goes changes whether there is anything to point at; the agent's `resize` changes the size.
        let _ = hub.revision
        let on = hub.picking.contains(chat.id)
        let tab = hub.tabs[chat.id]
        let layout = tab?.layout ?? .fit
        Menu {
            Toggle(isOn: Binding(get: { on }, set: { hub.point(chat, $0) })) {
                Label(BrowserPickMenu.title, systemImage: "scope")
            }
            .disabled(!on && !hub.pointable(chat.id))
            Section("Page Size") {
                ForEach(BrowserViewportMenu.items(layout)) { item in
                    if item.divided { Divider() }
                    Toggle(isOn: Binding(get: { item.checked }, set: { _ in
                        if BrowserViewportMenu.choose(item.action, hub: hub, chat: chat) { choosing = true }
                    })) {
                        Label(item.title, systemImage: item.symbol)
                    }
                }
            }
            Divider()
            Button { hub.openOutside(chat.id) } label: { Label(BrowserOutside.title, systemImage: BrowserOutside.symbol) }
                .disabled(BrowserOutside.page(hub, chat.id) == nil)
            if all {
                Divider()
                Button { hub.newTab(chat) } label: { Label("New Tab", systemImage: "plus") }
                    .disabled(!hub.roomForTab(chat.id))
                let expanded = hub.expanded.contains(chat.id)
                Button { BrowserExpandButton.toggle(hub, chat) } label: {
                    Label(BrowserExpandButton.title(expanded), systemImage: BrowserExpandButton.symbol(expanded))
                }
            }
        } label: {
            Label(all ? Self.everything : Self.title, systemImage: "ellipsis").labelStyle(.iconOnly)
                .frame(width: width, height: BrowserToolbar.button.height).contentShape(Rectangle())
        }
        // In the accent colour while the person points, as Point at Element is.
        .menuStyle(.button).buttonStyle(BrowserChromeButtonStyle(on: on)).menuIndicator(.hidden).fixedSize()
        .help((all ? Self.everything : Self.title) + (layout.size.map { _ in ": the page is laid out at \(layout.label)" } ?? ""))
        .accessibilityLabel(all ? Self.everything : Self.title)
        .panel(isPresented: $choosing, arrowEdge: .bottom) {
            BrowserCustomSize(start: BrowserCustomSize.start(layout, tab: tab)) { size in
                choosing = false
                if let size { BrowserViewportMenu.choose(.size(size), hub: hub, chat: chat) }
            }
        }
    }
}

// MARK: The tabs

/// The chat's tabs under the toolbar, from the second tab on, as Safari's separate tab bar: rounded tabs with the
/// page's icon and title, the front one raised. The agent's tab has its mark on its icon, and a rim, a tint or a
/// pause; a tab that asks the person about a site, or whose page shows a dialog, has a question mark.
struct BrowserTabStrip: View {
    let hub: BrowserHub
    let chat: OpenChat
    /// Redraws the strip once the agent's latest step is no longer live.
    @State private var tick = 0

    /// A tab is never narrower: past that, the strip scrolls.
    static let narrowest: CGFloat = 96
    static let height: CGFloat = 28
    static let spacing: CGFloat = 5
    static let inset: CGFloat = 10
    /// Room above and below the tabs inside the strip, for the front tab's shadow and the agent's glow.
    static let bleed: CGFloat = 5

    struct Item: Equatable, Identifiable {
        let name: String
        /// The page's title, else its host, else "New Tab".
        let title: String
        let address: String
        /// The page's host with its port, or its file's name: what its tile is made from while it has no icon. Empty
        /// without a page.
        let site: String
        let front: Bool
        /// The agent's tab.
        let agents: Bool
        /// It asks the person about a site.
        let asking: Bool
        /// Its page shows a dialog that waits for the person.
        var speaking = false
        /// The agent acted in it a moment ago.
        let live: Bool
        /// The agent's tab while the person has the browser: the agent waits.
        let paused: Bool
        let loading: Bool
        /// The page's own icon, once it has given one.
        let icon: NSImage?
        var id: String { name }
        /// `t2 · Stats — localhost:5173/stats`
        var help: String { "\(name) · \(title)" + (address.isEmpty ? "" : " — " + address) }

        /// How the agent's tab stands out, beside the badge on its icon.
        enum Mark: Equatable {
            /// Not the agent's tab.
            case none
            /// In front: a rim in the agent's colour, which glows while the agent acts.
            case rim(glowing: Bool)
            /// Behind another tab: a well in the agent's colour, with a dot while the agent acts.
            case well(dot: Bool)
            /// The person has the browser: a grey pause on the icon, and nothing else.
            case paused
        }
        var mark: Mark {
            guard agents else { return .none }
            if paused { return .paused }
            return front ? .rim(glowing: live) : .well(dot: live)
        }

        /// The letter of the tile of a page without an icon: the first of its site's name, without `www.`. A page on
        /// this Mac (`localhost`, `127.0.0.1`) says more by its title, so its title's comes first there.
        var letter: String {
            var name = site.lowercased()
            if name.hasPrefix("www.") { name.removeFirst(4) }
            let local = name.hasPrefix("localhost") || name.contains(".localhost") || name.hasPrefix("[") || name.first?.isNumber == true
            for source in local ? [title, name] : [name, title] {
                if let first = source.first(where: \.isLetter) { return String(first).uppercased() }
            }
            // An address of numbers alone, such as 127.0.0.1 with no title yet: its first digit, not an empty tile.
            return name.first(where: \.isNumber).map(String.init) ?? ""
        }
        /// The tile's colour, the same for every page of a site: a hue made from its name.
        var hue: Double {
            var hash: UInt32 = 2_166_136_261
            for byte in site.lowercased().utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
            return Double(hash % 360) / 360
        }
    }

    /// What the strip shows, apart from drawing it. `owner` is who has the browser; `waiting`, that the agent is paused
    /// while the person answers whether to take over.
    static func items(group: BrowserTabGroup, approvals: [BrowserApproval], dialogs: [BrowserDialog] = [], steps: [BrowserStep],
                      owner: BrowserOwner = .agent, waiting: Bool = false, now: Date = .now) -> [Item] {
        group.order.map { record in
            let page = record.page
            let host = page.url.flatMap { $0.isFileURL ? $0.lastPathComponent : $0.host(percentEncoded: false) } ?? ""
            let site = page.url.flatMap { $0.isFileURL ? nil : $0.port }.map { host + ":\($0)" } ?? host
            let title = page.title.isEmpty ? (host.isEmpty ? "New Tab" : host) : page.title
            let latest = steps.last { $0.tab == record.name }?.time
            let agents = record.name == group.agent
            return Item(name: record.name, title: title, address: BrowserPane.display(page.url), site: site, front: record.name == group.front,
                        agents: agents, asking: approvals.contains { $0.tab == record.name }, speaking: dialogs.contains { $0.tab == record.name },
                        live: BrowserTurn.live(since: latest, now: now), paused: agents && (owner == .user || waiting),
                        loading: page.loading, icon: record.tab.icon)
        }
    }

    var body: some View {
        // A title, an address or an icon that changes shows at once.
        let _ = hub.revision
        let _ = tick
        if let group = hub.groups[chat.id], group.order.count > 1 {
            let steps = hub.steps[chat.id] ?? []
            let items = Self.items(group: group, approvals: hub.questions[chat.id] ?? [], dialogs: hub.dialogs[chat.id] ?? [], steps: steps,
                                   owner: hub.owner(of: chat.id), waiting: hub.paused.contains(chat.id))
            GeometryReader { geometry in
                let room = geometry.size.width - Self.inset * 2 - Self.spacing * CGFloat(items.count - 1)
                let width = max(Self.narrowest, (room / CGFloat(items.count)).rounded(.down))
                ScrollViewReader { scroller in
                    ScrollView(.horizontal, showsIndicators: false) {
                        GlassEffectContainer(spacing: 2) {
                            HStack(spacing: Self.spacing) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                    BrowserTabButton(item: item, place: index + 1, count: items.count,
                                                     select: { hub.select(chat.id, item.name) },
                                                     close: { hub.closeTab(chat.id, item.name) },
                                                     closeOthers: { for other in items where other.name != item.name { hub.closeTab(chat.id, other.name) } },
                                                     reload: { hub.reload(chat.id, item.name) })
                                        .frame(width: width)
                                        .id(item.name)
                                }
                            }
                            .padding(.horizontal, Self.inset).padding(.vertical, Self.bleed)
                        }
                    }
                    .onChange(of: group.front, initial: true) { scroller.scrollTo(group.front) }
                }
            }
            .frame(height: Self.height + Self.bleed * 2)
            .task(id: steps.last?.time) {
                // The agent's rim stops glowing, and its dot goes, once its latest step is no longer live.
                guard let latest = steps.last?.time else { return }
                let left = BrowserTurn.lively - Date.now.timeIntervalSince(latest)
                guard left > 0 else { return }
                try? await Task.sleep(for: .seconds(left + 0.05))
                if !Task.isCancelled { tick += 1 }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Tabs")
        }
    }
}

/// One tab in the strip: a click shows it, its close button closes it. The front tab is raised glass with its close
/// button showing; the others are flat wells that show theirs while the pointer is on them.
struct BrowserTabButton: View {
    let item: BrowserTabStrip.Item
    let place: Int
    let count: Int
    let select: () -> Void
    let close: () -> Void
    let closeOthers: () -> Void
    let reload: () -> Void
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let mark = item.mark
        ZStack {
            // In the middle, as Safari puts a tab's title.
            HStack(spacing: item.agents ? 8 : 6) {
                BrowserFavicon(item: item)
                Text(item.title)
                    .font(.system(size: 12, weight: item.front ? .semibold : .regular))
                    .foregroundStyle(item.front && !item.loading ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .lineLimit(1).truncationMode(.tail)
            }
            .padding(.horizontal, 21)
            HStack(spacing: 0) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(.primary.opacity(0.07)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .opacity(item.front || hovered ? 1 : 0)
                .help("Close \(item.name)")
                .accessibilityLabel("Close \(item.name)")
                Spacer(minLength: 0)
                if item.asking || item.speaking {
                    // A question mark keeps it apart from the agent's colour by its shape too.
                    Image(systemName: "questionmark").font(.system(size: 7.5, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 13, height: 13)
                        .background(Circle().fill(.orange))
                        .help("Asks you about a site")
                }
                if mark == .well(dot: true) {
                    Circle().fill(AgentTint.color).frame(width: 6, height: 6)
                        .shadow(color: AgentTint.color, radius: 3)
                        .padding(.horizontal, 3)
                        .help("The agent is at work in this tab")
                }
            }
            .padding(.horizontal, 5)
        }
        .frame(maxWidth: .infinity)
        .frame(height: BrowserTabStrip.height)
        // The front tab is raised in glass; the others lie flat on the strip.
        .browserGlass(shape, on: item.front)
        .background {
            if item.front {
                EmptyView()
            } else if case .well = mark {
                shape.fill(AgentTint.color.opacity(scheme == .dark ? 0.16 : 0.12))
            } else {
                shape.fill(.primary.opacity(hovered ? 0.08 : 0.05))
            }
        }
        .overlay {
            if case .rim(let glowing) = mark {
                ZStack {
                    if glowing { shape.stroke(AgentTint.color.opacity(0.55), lineWidth: 3).blur(radius: 3) }
                    shape.strokeBorder(AgentTint.color.opacity(0.85), lineWidth: 1)
                }
                .allowsHitTesting(false)
            }
        }
        .contentShape(shape)
        .onTapGesture(perform: select)
        .onHover { hovered = $0 }
        .help(item.help)
        .contextMenu {
            Button("Close Tab", action: close)
            Button("Close Other Tabs", action: closeOthers).disabled(count < 2)
            Button("Reload", action: reload)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name), \(item.title), tab \(place) of \(count)" + (item.agents ? ", the agent's tab" : "")
                            + (item.asking ? ", asks you about a site" : item.speaking ? ", shows a dialog" : ""))
        .accessibilityAddTraits(item.front ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Close Tab", close)
    }
}

/// A tab's icon: the page's own, else its site's letter on a colour of its site, else a globe for a tab without a
/// page. The agent's tab has its badge on it, cut out of the icon by a ring, so that it reads on any icon.
struct BrowserFavicon: View {
    let item: BrowserTabStrip.Item
    var size: CGFloat = 14

    var body: some View {
        let badge = size * 0.78, ring = badge + 2.4
        let offset = CGSize(width: size * 0.32, height: size * 0.3)
        picture
            .frame(width: size, height: size)
            .mask {
                Rectangle()
                    .overlay(alignment: .bottomTrailing) {
                        if item.agents { Circle().frame(width: ring, height: ring).offset(offset).blendMode(.destinationOut) }
                    }
                    .compositingGroup()
            }
            .overlay(alignment: .bottomTrailing) {
                if item.agents {
                    BrowserAgentBadge(paused: item.paused, size: badge)
                        .frame(width: ring, height: ring)
                        .offset(offset)
                }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var picture: some View {
        if let icon = item.icon {
            Image(nsImage: icon).resizable().interpolation(.high)
        } else if item.site.isEmpty {
            Image(systemName: "globe").font(.system(size: size * 0.86)).foregroundStyle(.tertiary)
        } else {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(Color(hue: item.hue, saturation: 0.5, brightness: 0.72))
                .overlay {
                    Text(item.letter).font(.system(size: size * 0.66, weight: .bold, design: .rounded)).foregroundStyle(.white)
                }
        }
    }
}

/// The agent's round mark on its tab's icon: the white dart on the agent's colour, or a grey pause while the person
/// has the browser.
struct BrowserAgentBadge: View {
    let paused: Bool
    let size: CGFloat

    var body: some View {
        Circle().fill(paused ? Color(nsColor: .systemGray) : AgentTint.color)
            .overlay {
                if paused {
                    PauseMarkShape().fill(.white).frame(width: size * 0.31, height: size * 0.405)
                } else {
                    AgentMarkShape().fill(.white).frame(width: size * 0.5, height: size * 0.56)
                }
            }
            .frame(width: size, height: size)
    }
}

// MARK: Banners

/// A small banner of glass under the toolbar: a coloured symbol in a tinted circle, a line, an action perhaps, and
/// a button that sends it away.
struct BrowserBanner<Line: View, Action: View>: View {
    let symbol: String
    let colour: Color
    /// What the button that sends it away says to the pointer.
    var dismissHelp = "Dismiss"
    var dismissLabel = "Dismiss"
    let dismiss: () -> Void
    @ViewBuilder let line: Line
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(colour)
                .frame(width: 24, height: 24)
                .background(Circle().fill(colour.opacity(0.14)))
                .accessibilityHidden(true)
            line.font(.system(size: 12.5))
            Spacer(minLength: 6)
            action
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(dismissHelp)
            .accessibilityLabel(dismissLabel)
        }
        .padding(.leading, 5).padding(.trailing, 7).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .browserGlass(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// A banner's main action: a capsule of the accent colour with white words, as a prominent glass button has.
struct BrowserProminentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(height: 24)
            .background(Capsule().fill(.tint))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

/// A banner's place under the toolbar: inset as the toolbar is, above the tabs or the page.
struct BrowserBannerPlace: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, BrowserTabStrip.inset).padding(.bottom, 8)
    }
}

/// A banner under the toolbar about what the person asked for that did not happen.
struct BrowserProblem: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        BrowserBanner(symbol: "exclamationmark.triangle.fill", colour: .orange, dismiss: dismiss) {
            Text(text).lineLimit(3).help(text)
        } action: {
            EmptyView()
        }
    }
}

// MARK: The pane before any page

/// The page's place before its tab has a page: a globe in a disc of glass over the title and a line about how
/// pages are opened.
struct BrowserEmpty: View {
    let line: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "globe").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
                .frame(width: 78, height: 78)
                .browserGlass(Circle())
                .accessibilityHidden(true)
            VStack(spacing: 5) {
                Text("No Page Open").font(.system(size: 17, weight: .semibold))
                Text(line).font(.system(size: 13)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 300)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 20)
        // A little above the middle, where the eye expects it.
        .offset(y: -24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
