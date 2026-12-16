import SwiftUI

/// A line under the address row when a chat's program started a page on this Mac while another page is open:
/// it offers to open it. Its own divider is under it, and nothing shows without an offer.
struct BrowserDevServerBar: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.browserHub) private var standIn

    var body: some View {
        let hub = standIn ?? state.browsers
        if let url = hub.offered(chat.id) {
            VStack(spacing: 0) {
                BrowserDevServerOffer(url: url, newTab: hub.offerOpensTab(chat.id), open: { hub.openOffer(chat) }, dismiss: { hub.dismissOffer(chat.id) })
                Divider()
            }
            // The page the offer names may open in the tab some other way, such as the agent's own `open`.
            .onChange(of: hub.revision) { hub.withdraw(chat.id) }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// The offer itself: "localhost:5173 is ready." with Open and a close button.
struct BrowserDevServerOffer: View {
    let url: URL
    /// The page opens in a new tab: the front tab has one of its own.
    var newTab = false
    let open: () -> Void
    let dismiss: () -> Void

    /// The page as the address field shows it.
    var page: String { BrowserHub.display(url) }
    var line: String { "\(page) is ready." }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "server.rack")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(line)
                .lineLimit(1).truncationMode(.middle)
                .help("A program in the chat started \(url.absoluteString)")
            Spacer(minLength: 4)
            Button(newTab ? "Open in New Tab" : "Open", action: open)
                .help(newTab ? "Open \(page) beside the chat, in a new tab" : "Open \(page) beside the chat")
            Button(action: dismiss) {
                Image(systemName: "xmark").imageScale(.small)
            }
            .buttonStyle(.borderless)
            .help("Don't open \(page)")
            .accessibilityLabel("Close")
        }
        .font(.callout)
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Dev server")
    }
}
