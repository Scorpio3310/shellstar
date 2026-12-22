import SwiftUI
import AppKit

// The pane beside a chat's terminal holds the browser or the chat's connections, one at a time, with both as words on its
// top (SidePane.swift). With the browser off in Settings the pane holds the connections alone.

// MARK: Which one shows

enum NetworkTab {
    /// Whether the pane beside the chat's terminal is open at all: for the browser, or for the Network tab.
    @MainActor static func open(_ chat: UUID, network: NetworkHub, browsers: BrowserHub) -> Bool {
        browsers.policy.enabled && browsers.shown.contains(chat) || network.tabs.contains(chat)
    }
    /// Whether the pane shows the Network tab.
    @MainActor static func shown(_ chat: UUID, network: NetworkHub, browsers: BrowserHub) -> Bool { network.tabs.contains(chat) }
    /// Shows the Network tab in the pane, opening the pane if it is closed; or closes the pane. The browser, while it is
    /// on, keeps its place behind the tab, and comes back to the front with one press.
    @MainActor static func show(_ chat: UUID, _ on: Bool, network: NetworkHub, browsers: BrowserHub) {
        if on {
            network.last.insert(chat)
            network.tabs.insert(chat)
            if browsers.policy.enabled { browsers.shown.insert(chat) }
        } else {
            network.tabs.remove(chat)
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
            SidePaneTabs(state: state, chat: chat)
            if network.tabs.contains(chat.id) {
                NetworkPage(state: state, chat: chat)
            } else {
                BrowserPane(state: state, chat: chat)
            }
        }
        .background(BrowserSurface.colour)
        .onChange(of: browsers.approvals[chat.id] != nil) { _, asking in
            if asking { network.tabs.remove(chat.id) }
        }
    }
}

extension PickerState {
    /// Whether the chat that is shown has its connections beside its terminal.
    var networkShown: Bool { terminals.shown.map { network.tabs.contains($0.id) } ?? false }
    var networkTitle: String { networkShown ? "Hide Network" : "Show Network" }
    /// The menu's answer, by the rules of the window's other commands.
    var networkEnabled: Bool { closeRequest == nil && screen == .projects && terminals.shown != nil }
    /// Shows the shown chat's connections beside its terminal, in the browser's place, or hides the pane.
    func toggleNetwork() {
        guard let chat = terminals.shown else { return }
        NetworkTab.show(chat.id, !network.tabs.contains(chat.id), network: network, browsers: browsers)
    }
}
