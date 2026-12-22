import AppKit
import WebKit

// The person's own steps from the toolbar, and what the pane says when a page does not come: by an address they typed,
// Back, Forward or Reload, a link, or the agent's `open`. One line says it, until another page is there or it is closed.
// It is the hub's and not the pane's: WebKit takes the address of a page that failed back a moment later, and a pane that
// took each change of the address for a page that had come wiped its own words.
extension BrowserHub {
    /// What the person typed into the address field, sent with Return. It opens whatever the policy says: they asked for it.
    /// True once its page is there.
    func enter(_ typed: String, in chat: OpenChat) async -> Bool {
        prune()
        let record = front(chat)
        guard let group = groups[chat.id] else { return false }
        group.entered += 1
        let mine = group.entered
        group.unreached = nil
        guard let url = BrowserPane.address(typed) else {
            let line = "Type an address, such as localhost:3000 or example.com. The browser does not search the web."
            tabProblems[chat.id] = line
            group.unreached = .init(tab: record.name, typed: typed, line: line)
            return false
        }
        do {
            try await steer(chat) { try await $0.open(url) }
            return true
        } catch {
            // They went on to another address meanwhile: that one has the word now.
            if groups[chat.id]?.entered == mine { told(record, url, Self.reason(error), typed: typed) }
            return false
        }
    }
    /// Back, Forward, Reload or Stop, in the front tab.
    func take(_ step: BrowserToolbar.Step, in chat: OpenChat) async {
        guard let record = groups[chat.id]?.frontRecord else { return }
        let view = record.tab.webView, url: URL?
        switch step {
        case .stop: return view.stopLoading()
        case .back: url = view.backForwardList.backItem?.url
        case .forward: url = view.backForwardList.forwardItem?.url
        case .reload: url = view.url
        }
        groups[chat.id]?.entered += 1
        let mine = groups[chat.id]?.entered
        do {
            try await steer(chat) { tab in
                switch step {
                case .back: try await tab.back()
                case .forward: try await tab.forward()
                case .reload: try await tab.reload()
                case .stop: break
                }
            }
        } catch { if let url, groups[chat.id]?.entered == mine { told(record, url, Self.reason(error)) } }
    }

    /// Says that a page did not come, until another is there. `typed`: what stays in the address field meanwhile, to be
    /// corrected or sent again: what the person typed, or for a tab that never had a page the address it was to have. Over a
    /// page the field says where that page is, unless the person typed another address.
    func told(_ record: Record, _ url: URL, _ why: String, typed: String? = nil) {
        guard isOpen(record) else { return }
        unopened(record, url, why)
        guard let line = tabProblems[record.chat] else { return }
        record.failing = (record.tab.generation, line)
        let left = typed ?? (record.tab.generation == 0 && record.acting == 0 ? url.absoluteString : nil)
        groups[record.chat]?.unreached = left.map { .init(tab: record.name, typed: $0, line: line) }
    }
    /// The address that did not open and stays in the field, as long as the line about it is there.
    func unreached(_ chat: UUID) -> String? {
        guard let group = groups[chat], let there = group.unreached, there.tab == group.front, tabProblems[chat] == there.line else { return nil }
        return there.typed
    }
}
