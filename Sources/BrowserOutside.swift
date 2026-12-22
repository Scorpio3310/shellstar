import AppKit
import SwiftUI

// The way out of the pane: the page it shows, opened in the person's own browser. An agent asked for "Safari" mostly
// opens the page in the pane all the same (small models do so nearly always), so the person has it in one click.

/// Opens a page in the person's default browser.
enum BrowserOutside {
    static let title = "Open in Default Browser"
    /// An app that another app's button opens something in, as macOS draws it. Not a compass, which is Safari's.
    static let symbol = "arrow.up.forward.app"

    /// The page of the chat's front tab, when another browser can open it: a web page, or a file.
    @MainActor static func page(_ hub: BrowserHub, _ chat: UUID) -> URL? {
        guard let url = hub.pages[chat]?.url, let scheme = url.scheme?.lowercased() else { return nil }
        return ["http", "https", "file"].contains(scheme) ? url : nil
    }
    /// The app that opens web pages.
    @MainActor static func app() -> URL? { URL(string: "https://example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) } }
    @MainActor static func help(_ app: URL?) -> String {
        guard let app else { return "Open this page in your default browser" }
        return "Open this page in \(FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")), your default browser"
    }
    /// A file goes to the browser too, not to whatever app edits its kind.
    @MainActor static func open(_ url: URL) -> Bool {
        #if TESTING
        // Nothing opens on the Mac that runs the checks: they hand in a closure that notes the page.
        return false
        #else
        guard let app = app() else { return NSWorkspace.shared.open(url) }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        return true
        #endif
    }
}

extension BrowserHub {
    /// The front tab's page in the person's own browser. It is their step beside the pane: the page here stays as it is,
    /// and so does who has the browser.
    func openOutside(_ chat: UUID) {
        guard let url = BrowserOutside.page(self, chat) else { return }
        tabProblems[chat] = outside(url) ? nil : "Could not open \(Self.display(url)) in your default browser."
    }
}

/// The toolbar's button for it, beside New Tab, where Safari has Share.
struct BrowserOutsideButton: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.browserHub) private var standIn
    var width = BrowserToolbar.button.height
    @State private var help = BrowserOutside.help(nil)

    var body: some View {
        let hub = standIn ?? state.browsers
        // A page that opens or goes changes whether there is one to open.
        let _ = hub.revision
        Button { hub.openOutside(chat.id) } label: {
            Label(BrowserOutside.title, systemImage: BrowserOutside.symbol).labelStyle(.iconOnly)
                .font(.system(size: 13, weight: .medium))
                .frame(width: width, height: BrowserToolbar.button.height)
        }
        .buttonStyle(BrowserChromeButtonStyle())
        .disabled(BrowserOutside.page(hub, chat.id) == nil)
        .help(help)
        // The default browser may be another one by the time the pointer comes.
        .onHover { if $0 { help = BrowserOutside.help(BrowserOutside.app()) } }
    }
}

/// View › Open in Default Browser, for the chat that is shown.
@MainActor final class BrowserOutsideMenu: NSObject, NSMenuItemValidation {
    private let state: @MainActor () -> PickerState?
    init(state: @escaping @MainActor () -> PickerState?) { self.state = state }

    @objc func openOutside(_ sender: NSMenuItem) {
        guard let state = state(), state.closeRequest == nil, let chat = state.terminals.shown else { return }
        state.browsers.openOutside(chat.id)
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let state = state(), state.closeRequest == nil, state.screen == .projects, let chat = state.terminals.shown, state.browsers.policy.enabled else { return false }
        return BrowserOutside.page(state.browsers, chat.id) != nil
    }
}
