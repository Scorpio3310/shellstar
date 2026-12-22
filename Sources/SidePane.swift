import SwiftUI

/// The pane beside a chat: which of its two pages it shows, and how it opens, closes and turns to the other. The browser's
/// own ways (Show Browser, a site's question) and the Network page's go on beside it, on the same two sets.
@MainActor struct SidePane {
    enum Page: String { case browser = "Browser", network = "Network" }
    static let title = "Side Pane"

    let chat: UUID
    let network: NetworkHub, browsers: BrowserHub

    /// The page in view. Nil while the pane is closed.
    var page: Page? { !NetworkTab.open(chat, network: network, browsers: browsers) ? nil : network.tabs.contains(chat) ? .network : .browser }
    /// The page it opens at: the one it last had, and the browser at first, unless that is off in Settings.
    var next: Page { network.last.contains(chat) || !browsers.policy.enabled ? .network : .browser }

    func show(_ page: Page) {
        switch page {
        case .network: NetworkTab.show(chat, true, network: network, browsers: browsers)
        case .browser:
            guard browsers.policy.enabled else { return }
            network.last.remove(chat)
            network.tabs.remove(chat)
            browsers.shown.insert(chat)
        }
    }
    /// `state`: the window, whose keyboard goes back to the terminal when it was in the page.
    func toggle(_ state: PickerState) {
        switch page {
        case nil: show(next)
        case .network: NetworkTab.show(chat, false, network: network, browsers: browsers)
        case .browser:
            if state.terminals.shownID == chat, state.browserShown { state.toggleBrowser() } else { browsers.shown.remove(chat) }
        }
    }

    /// The button's tooltip, which VoiceOver reads too: what a press does, and how the chat stands with the network and
    /// its browser.
    func help(harness: String) -> String {
        let status = NetworkStatus(network, chat: chat).help
        let page = browsers.policy.enabled && browsers.frontTab(chat) != nil
            ? "\(harness)’s browser is at \(browsers.title(chat, browsers.groups[chat]?.front ?? ""))." : nil
        let press = self.page != nil ? "Hide the side pane." : next == .browser ? "Show the browser (⌥⌘B)." : "Show the chat’s connections."
        return [press, page, status].compactMap { $0 }.joined(separator: " ")
    }
}

/// The pane's first row: its two pages in words, as Chat | Terminal is drawn, and for VoiceOver a segmented control.
struct SidePaneTabs: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.networkHub) private var networkStandIn
    @Environment(\.browserHub) private var browserStandIn
    static let height: CGFloat = 36

    var body: some View {
        let network = networkStandIn ?? state.network, browsers = browserStandIn ?? state.browsers
        let pane = SidePane(chat: chat.id, network: network, browsers: browsers), on = browsers.policy.enabled
        HStack(spacing: 2) {
            tab(.browser, pane, help: on ? "The page \(chat.harness.name) and you work in (⌥⌘B)" : "The browser for agents is off. Settings › Browser for Agents turns it on.")
                .disabled(!on)
                .overlay(alignment: .topTrailing) { BrowserBusyDot(chat: chat, hub: browsers, seen: pane.page == .browser).offset(x: -3, y: 3) }
            tab(.network, pane, help: NetworkStatus(network, chat: chat.id).help)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).frame(height: Self.height)
        .accessibilityRepresentation {
            Picker(SidePane.title, selection: Binding(get: { pane.page ?? .browser }, set: { pane.show($0) })) {
                Text(SidePane.Page.browser.rawValue).tag(SidePane.Page.browser).disabled(!on)
                Text(SidePane.Page.network.rawValue).tag(SidePane.Page.network)
            }
            .pickerStyle(.segmented)
            .accessibilityHint(NetworkStatus(network, chat: chat.id).help)
        }
    }

    private func tab(_ page: SidePane.Page, _ pane: SidePane, help: String) -> some View {
        let chosen = pane.page == page
        return Button { pane.show(page) } label: {
            Text(page.rawValue)
                .font(.callout.weight(chosen ? .semibold : .regular))
                .foregroundStyle(chosen ? AnyShapeStyle(.primary) : AnyShapeStyle(ChatInk.secondary))
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 10).frame(height: 24)
                .background { if chosen { Capsule().fill(.quaternary) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
