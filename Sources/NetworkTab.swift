import SwiftUI
import AppKit

// The pane beside a chat's terminal holds the browser or the chat's connections, one at a time. A capsule in the bar over it
// chooses between them (SidePane.swift), and the pane itself has no row for it. With the browser off in Settings it holds the
// connections alone.

// MARK: Which one shows

enum NetworkTab {
    /// Whether the pane beside the chat's terminal is open at all: for the browser, or for the Network tab.
    @MainActor static func open(_ chat: UUID, network: NetworkHub, browsers: BrowserHub) -> Bool {
        browsers.policy.enabled && browsers.shown.contains(chat) || network.covers[chat] != nil
    }
    /// Whether the pane shows the Network tab.
    @MainActor static func shown(_ chat: UUID, network: NetworkHub, browsers: BrowserHub) -> Bool { network.tabs.contains(chat) }
    /// Shows the Network tab in the pane, or another page in the browser's place, opening the pane if it is closed; or closes the
    /// pane. The browser, while it is on, keeps its place behind it, and comes back to the front with one press.
    @MainActor static func show(_ chat: UUID, _ on: Bool, _ page: SidePane.Page = .network, network: NetworkHub, browsers: BrowserHub) {
        if on {
            network.covers[chat] = page
            if browsers.policy.enabled { browsers.shown.insert(chat) }
        } else {
            if open(chat, network: network, browsers: browsers) { network.lastPages[chat] = network.covers[chat] ?? .browser }
            network.covers[chat] = nil
            browsers.shown.remove(chat)
        }
    }
}

/// The pane beside a chat's terminal: the browser, or the chat's connections (`NetworkPage`). A question about a
/// site, which only the browser can show, brings the browser to the front.
struct ChatSidePane: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.browserHub) private var browserStandIn
    @Environment(\.networkHub) private var networkStandIn

    var body: some View {
        let browsers = browserStandIn ?? state.browsers, network = networkStandIn ?? state.network
        VStack(spacing: 0) {
            if network.covers[chat.id] == .agents, AgentDesk.has(chat) {
                AgentsPage(state: state, chat: chat)
            } else if network.tabs.contains(chat.id) {
                // The headline stands where the browser has its address, so that nothing jumps from one page to the other. A list
                // that touches the bar takes the bar's line away over the chat, so this one begins a point under it.
                NetworkPage(state: state, chat: chat).contentMargins(.top, 2, for: .scrollContent).padding(.top, 1)
            } else {
                BrowserPane(state: state, chat: chat)
            }
        }
        .background(BrowserSurface.colour)
        .onChange(of: browsers.approvals[chat.id] != nil) { _, asking in
            if asking { network.uncover(chat.id) }
        }
    }
}

extension PickerState {
    /// The pane beside the chat that is shown.
    var sidePane: SidePane? { terminals.shown.map { SidePane(chat: $0.id, network: network, browsers: browsers, agents: AgentDesk.has($0)) } }
    /// Whether the chat that is shown has its connections beside its terminal.
    var networkShown: Bool { terminals.shown.map { network.tabs.contains($0.id) } ?? false }
    var networkTitle: String { networkShown ? "Hide Network" : "Show Network" }
    /// Shows what the shown chat's agents do beside it, or hides the pane.
    var agentsTitle: String { sidePane?.page == .agents ? "Hide Agents" : "Show Agents" }
    var agentsEnabled: Bool { networkEnabled && sidePane?.agents == true }
    func toggleAgents() { sidePane?.press(.agents, self) }
    /// The View menu's item for the pane itself, which does what the button at the bar's end does.
    var sidePaneTitle: String { sidePane?.page != nil ? "Hide Side Pane" : "Show Side Pane" }
    func toggleSidePane() { sidePane?.toggle(self) }
    /// The menu's answer, by the rules of the window's other commands.
    var networkEnabled: Bool { closeRequest == nil && screen == .projects && terminals.shown != nil }
    /// Shows the shown chat's connections beside its terminal, in the browser's place, or hides the pane.
    func toggleNetwork() {
        sidePane?.press(.network, self)
    }
}
