import SwiftUI

/// The pane beside a chat: which of its two pages it shows, and how it opens, closes and turns to the other. The two signs
/// at the bar's end, View › Show Browser and Show Network, and a site's question all go by the same two sets.
@MainActor struct SidePane {
    enum Page: String, CaseIterable {
        case browser = "Browser", network = "Network"
        var symbol: String { self == .browser ? "globe" : NetworkStatus.symbol }
    }
    static let title = "Side Pane"
    static let off = "The browser for agents is off. Settings › Browser for Agents turns it on."

    let chat: UUID
    let network: NetworkHub, browsers: BrowserHub

    /// The page in view. Nil while the pane is closed.
    var page: Page? { !NetworkTab.open(chat, network: network, browsers: browsers) ? nil : network.tabs.contains(chat) ? .network : .browser }
    /// Whether the pane can show a page: the browser can be off in Settings.
    func has(_ page: Page) -> Bool { page == .network || browsers.policy.enabled }

    func show(_ page: Page) {
        switch page {
        case .network: NetworkTab.show(chat, true, network: network, browsers: browsers)
        case .browser:
            guard has(.browser) else { return }
            network.tabs.remove(chat)
            browsers.shown.insert(chat)
        }
    }

    /// What a press on a page's sign does, and the View menu's item: the pane opens at the page, turns to it, or closes when
    /// it is the one in view. `state`: the window. `keyboard`: what has its keys. In the browser's page, its address or its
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

    /// A sign's tooltip, which VoiceOver reads too: what a press does, and then where the chat's browser is, or how the chat
    /// stands with the network.
    func help(_ page: Page, harness: String) -> String {
        let hides = self.page == page
        switch page {
        case .browser:
            guard has(.browser) else { return Self.off }
            let press = hides ? "Hide the browser (⌥⌘B)." : "Show the browser (⌥⌘B)."
            guard browsers.frontTab(chat) != nil else { return press }
            return press + " \(harness)’s browser is at \(browsers.title(chat, browsers.groups[chat]?.front ?? ""))."
        case .network:
            return (hides ? "Hide the chat’s connections. " : "Show the chat’s connections. ") + NetworkStatus(network, chat: chat).help
        }
    }
}

/// How a choice in one of the bar's capsules is drawn: the chosen one on a ground of its own. Chat | Terminal and the side
/// pane's two signs are one family by it.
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

/// The pane beside the chat at the bar's end, where the pane is: a globe for its browser and the network's arrows for the
/// chat's connections, in one capsule. The page in view is the chosen one, and with the pane closed neither is. A dot in the
/// agent's colour on the globe while the agent works in the browser and nobody sees it.
struct SidePanePicker: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.networkHub) private var networkStandIn
    @Environment(\.browserHub) private var browserStandIn

    /// What it takes of the bar (`HeaderPlan`), and the place of one sign, the same whether it is chosen or not.
    nonisolated static let width: CGFloat = 68, side: CGFloat = 17

    var body: some View {
        let pane = SidePane(chat: chat.id, network: networkStandIn ?? state.network, browsers: browserStandIn ?? state.browsers)
        HStack(spacing: 2) {
            ForEach(SidePane.Page.allCases, id: \.self) { sign($0, pane) }
        }
        .padding(.horizontal, 4)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SidePane.title)
        .background(ToolbarMarker(kind: .tools))
    }

    private func sign(_ page: SidePane.Page, _ pane: SidePane) -> some View {
        let chosen = pane.page == page, on = pane.has(page), help = pane.help(page, harness: chat.harness.name)
        return Button { pane.press(page, state) } label: {
            Image(systemName: page.symbol).imageScale(.large).frame(width: Self.side)
                .overlay(alignment: .topTrailing) {
                    if page == .browser { BrowserBusyDot(chat: chat, hub: pane.browsers, seen: chosen).offset(x: 3, y: -3) }
                }
                .modifier(BarChoice(chosen: chosen, sign: true))
        }
        .buttonStyle(.plain)
        .disabled(!on)
        // VoiceOver reads it as a switch. On macOS 26 the tooltip of one of several buttons in an item doesn't reach it, so its
        // value says it.
        .accessibilityLabel(page.rawValue)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue((!on ? "Off" : chosen ? "Open" : "Closed") + (HeaderRoom.wide ? ". " + help : ""))
        .barTip(help)
    }
}
