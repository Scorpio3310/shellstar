import SwiftUI

/// The pane beside a chat: which of its pages it shows, and how it opens, closes and turns to another. The button at the bar's end
/// and the capsule over the pane, the View menu's items, a site's question and an agent's row all go by the same two: which panes are
/// open, and what covers the browser there.
@MainActor struct SidePane {
    enum Page: String, CaseIterable {
        case browser = "Browser", network = "Network", agents = "Agents"
        var symbol: String { switch self { case .browser: "globe"; case .network: NetworkStatus.symbol; case .agents: "person.2" } }
    }
    /// The pages that every chat's pane has. A chat with agents has theirs too.
    nonisolated static let always: [Page] = [.browser, .network]
    static let title = "Side Pane"
    /// The sidebar's sign, turned to the right.
    static let symbol = "sidebar.right"
    static let off = "The browser for agents is off. Settings › Browser for Agents turns it on."

    let chat: UUID
    let network: NetworkHub, browsers: BrowserHub
    /// The chat has agents, or had, and what they do can be shown (`AgentDesk.has`).
    var agents = false

    /// The page in view. Nil while the pane is closed.
    var page: Page? { !NetworkTab.open(chat, network: network, browsers: browsers) ? nil : network.covers[chat].flatMap { $0 != .agents || agents ? $0 : nil } ?? .browser }
    /// The page the button opens: the one last in view in this chat, and the browser before there was one. With the browser
    /// off in Settings, the network.
    var next: Page { let last = network.lastPages[chat] ?? .browser; return has(last) ? last : .network }
    /// The pages this chat's pane has, in their order. One that can't be shown now is among them, switched off (`has`).
    var pages: [Page] { agents ? Page.allCases : Self.always }
    /// Whether the pane can show a page: the browser can be off in Settings.
    func has(_ page: Page) -> Bool { switch page { case .browser: browsers.policy.enabled; case .network: true; case .agents: agents } }

    func show(_ page: Page) {
        switch page {
        case .network: NetworkTab.show(chat, true, network: network, browsers: browsers)
        case .agents:
            guard has(.agents) else { return }
            NetworkTab.show(chat, true, .agents, network: network, browsers: browsers)
        case .browser:
            guard has(.browser) else { return }
            network.uncover(chat)
            browsers.shown.insert(chat)
        }
    }

    /// What the button at the bar's end does: it opens the pane where it was left, and closes it.
    func toggle(_ state: PickerState, keyboard: NSResponder? = NSApp?.keyWindow?.firstResponder) { press(page ?? next, state, keyboard: keyboard) }
    /// What a press in the capsule does: it turns to the other page. On the one in view it does nothing.
    func turn(to page: Page, _ state: PickerState, keyboard: NSResponder? = NSApp?.keyWindow?.firstResponder) {
        if self.page != page { press(page, state, keyboard: keyboard) }
    }

    /// What the View menu's item for a page does: the pane opens at the page, turns to it, or closes when it is the one in
    /// view. `state`: the window. `keyboard`: what has its keys. In the browser's page, its address or its
    /// find bar, which go, they go back to the chat, not to nowhere.
    func press(_ page: Page, _ state: PickerState, keyboard: NSResponder? = NSApp?.keyWindow?.firstResponder) {
        let keys = self.page == .browser && (browsers.findKeys == chat || BrowserPane.keepsKeys(keyboard))
        if self.page != page {
            show(page)
        } else {
            NetworkTab.show(chat, false, network: network, browsers: browsers)
        }
        if keys, state.terminals.shownID == chat { state.terminals.focus() }
    }

    /// The tooltip of a page in the capsule, which VoiceOver reads too: what a press does, and then where the chat's browser is,
    /// or how the chat stands with the network.
    func help(_ page: Page, harness: String) -> String {
        let shown = self.page == page
        switch page {
        case .browser:
            guard has(.browser) else { return Self.off }
            let press = shown ? "The browser is in view (⌥⌘B hides it)." : "Show the browser (⌥⌘B)."
            guard browsers.frontTab(chat) != nil else { return press }
            return press + " \(harness)’s browser is at \(browsers.title(chat, browsers.groups[chat]?.front ?? ""))."
        case .network:
            return (shown ? "The chat’s connections are in view. " : "Show the chat’s connections. ") + NetworkStatus(network, chat: chat).help
        case .agents:
            return shown ? "What the chat’s agents do is in view." : "Show what the chat’s agents do."
        }
    }
    /// The button's. While the pane is closed it says how the chat stands with the network, which nothing else in the bar does.
    var help: String {
        page != nil ? "Hide the side pane (⌃⌘I)." : "Show the \(next == .browser ? "browser" : next == .agents ? "chat’s agents" : "chat’s connections") beside the chat (⌃⌘I). " + NetworkStatus(network, chat: chat).help
    }
}

/// How a choice in one of the bar's capsules is drawn: the chosen one on a ground of its own. Chat | Terminal and Browser |
/// Network are one family by it.
struct BarChoice: ViewModifier {
    let chosen: Bool
    /// A sign, not a word.
    var sign = false

    func body(content: Content) -> some View {
        content
            .font(.callout.weight(chosen ? .semibold : .regular))
            // The system's secondary is too pale on the bar's glass for a thin sign that can be pressed.
            .foregroundStyle(chosen ? AnyShapeStyle(.primary) : AnyShapeStyle(ChatInk.secondary))
            .lineLimit(1).fixedSize()
            .padding(.horizontal, sign ? 6 : 10).frame(height: 24)
            .background { if chosen { Capsule().fill(.quaternary) } }
            .contentShape(Capsule())
    }
}

/// The tooltip of one of several buttons in an item of the bar, drawn by AppKit. SwiftUI's shows the words that changed last
/// in the item, also when they belong to the button beside the pointer: after a press the wrong ones.
struct BarTip: NSViewRepresentable {
    let words: String

    final class Tip: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
    }
    func makeNSView(context: Context) -> Tip { Tip() }
    func updateNSView(_ view: Tip, context: Context) { if view.toolTip != words { view.toolTip = words } }
}
extension View {
    /// `help` for a button that shares its item of the bar with others. VoiceOver reads the words as it reads `help`.
    func barTip(_ words: String) -> some View { overlay { BarTip(words: words) }.accessibilityHint(words) }
}

/// The last thing in the bar over a chat: one round button that opens the pane beside it and closes it, as the one over the
/// sidebar does on the other side. A dot in the agent's colour on it while the agent works in the browser of a closed pane.
struct SidePaneButton: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.networkHub) private var networkStandIn
    @Environment(\.browserHub) private var browserStandIn

    /// What it takes of the bar (`HeaderPlan`).
    nonisolated static let width: CGFloat = 36

    var body: some View {
        let pane = SidePane(chat: chat.id, network: networkStandIn ?? state.network, browsers: browserStandIn ?? state.browsers, agents: AgentDesk.has(chat)), open = pane.page != nil
        Button { pane.toggle(state) } label: {
            // The bar reads the label's words, and nothing else that is said of the button.
            Label(open ? "Hide Side Pane" : "Show Side Pane", systemImage: SidePane.symbol).labelStyle(.iconOnly)
                .overlay(alignment: .topTrailing) { BrowserBusyDot(chat: chat, hub: pane.browsers, seen: open).offset(x: 1, y: -1) }
        }
        // On macOS 26 a tooltip in the toolbar doesn't always reach VoiceOver, so its value says it.
        .accessibilityValue(HeaderRoom.wide ? pane.help : "")
        .help(pane.help)
        .background(ToolbarMarker(kind: .tools)).firstClick()
    }
}

/// The pane's pages, over the pane: the globe for its browser, the network's arrows for the chat's connections and, in a chat that has
/// them, its agents, each with its name where there is room. The page in view is the chosen one. A dot in the agent's colour on the browser while the
/// agent works in it behind the connections.
struct SidePanePicker: View {
    let state: PickerState
    let chat: OpenChat
    /// Signs alone.
    var compact = false
    @Environment(\.networkHub) private var networkStandIn
    @Environment(\.browserHub) private var browserStandIn

    /// A sign's place, and the space between it and its name.
    nonisolated static let side: CGFloat = 17, step: CGFloat = 5
    /// What it takes of the bar with these pages, the same whichever of them is chosen.
    static func width(_ compact: Bool, _ pages: [SidePane.Page] = SidePane.always) -> CGFloat {
        let parts = pages.map { page in side + (compact ? 12 : 20 + step + HeaderText.width(page.rawValue, Self.name)) }
        return parts.reduce(8, +) + 2 * CGFloat(max(0, pages.count - 1))
    }
    private static let name = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .semibold)

    var body: some View {
        let pane = SidePane(chat: chat.id, network: networkStandIn ?? state.network, browsers: browserStandIn ?? state.browsers, agents: AgentDesk.has(chat))
        HStack(spacing: 2) {
            ForEach(pane.pages, id: \.self) { part($0, pane) }
        }
        .padding(.horizontal, 4)
        .frame(width: Self.width(compact, pane.pages))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SidePane.title)
        .background(ToolbarMarker(kind: .pages)).firstClick()
    }

    private func part(_ page: SidePane.Page, _ pane: SidePane) -> some View {
        let chosen = pane.page == page, on = pane.has(page), help = pane.help(page, harness: chat.harness.name)
        return Button { pane.turn(to: page, state) } label: {
            HStack(spacing: Self.step) {
                Image(systemName: page.symbol).imageScale(compact ? .large : .medium).frame(width: Self.side)
                    .overlay(alignment: .topTrailing) {
                        if page == .browser { BrowserBusyDot(chat: chat, hub: pane.browsers, seen: chosen).offset(x: 3, y: -3) }
                    }
                // As wide as it is when it is chosen, so that nothing moves with a press.
                if !compact { Text(page.rawValue).fontWeight(.semibold).hidden().overlay { Text(page.rawValue) } }
            }
            .modifier(BarChoice(chosen: chosen, sign: compact))
        }
        .buttonStyle(.plain)
        .disabled(!on)
        // VoiceOver reads it as one of two. On macOS 26 the tooltip of one of several buttons in an item doesn't reach it, so its
        // value says it.
        .accessibilityLabel(page.rawValue)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityValue((!on ? "Off" : chosen ? "In view" : "Behind") + (HeaderRoom.wide ? ". " + help : ""))
        .barTip(help)
    }
}

/// How much of the bar is the side pane's own: none while it is closed; as much as the pane beside the chat is wide; or, with
/// the browser expanded over the chat, no part that could be told from the chat's.
enum SidePaneShare: Equatable {
    case closed, beside(CGFloat), over
}

/// Room in the bar that nothing is drawn in, as wide as it says. The window is moved by it, as by the bar itself.
struct BarSpace: View {
    let width: CGFloat
    var body: some View {
        Color.clear.frame(width: width, height: 28).contentShape(Rectangle()).gesture(WindowDragGesture()).accessibilityHidden(true)
    }
}
