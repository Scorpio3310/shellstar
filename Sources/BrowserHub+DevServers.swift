import AppKit

// Pages on this Mac that reach a chat's browser without the agent: printed by a dev server, clicked by the person
// in the terminal, or opened by a program through `BROWSER`.
//
// None of them is the agent's step: they are not in the step list, and the person-has-the-browser rule of the
// agent's commands is not theirs. A link the person clicked is the person's own step, like an address they type.
// What a program printed or opened is not: its address is on this Mac, so it opens without a question, but where
// that page goes on to is asked about as the agent's pages are, so that a page on this Mac is no way around the
// person's say over other sites; and while the person has the browser it never goes over their page, but is
// offered in the pane. The keyboard stays where it was.
extension BrowserHub {
    /// Addresses on their way into a chat's tab from here, until they have opened or failed: what is printed
    /// meanwhile is compared with them, not with the page that is still there.
    private static var arriving: [UUID: URL] = [:]
    /// How long a program waits for its page before it is told that it did not open, and goes on to the
    /// person's own browser. The helper waits about 30 seconds.
    static let programPatience: Duration = .seconds(25)

    /// A page on this Mac for the chat's browser. True when the browser took it (opened it, or offers it in the
    /// pane), so that the terminal does not also open it elsewhere.
    func devServer(_ chat: OpenChat, url: URL, source: DevServerSource) -> Bool {
        guard policy.enabled, policy.devServers, let url = DevServerWatch.page(url) else { return false }
        let id = chat.id
        withdraw(id)
        switch source {
        case .link:
            // The person chose it: it opens as an address they typed would.
            choose(chat, url)
        case .printed, .mentioned:
            // The model server's address in a harness's own banner, not a page a program started.
            if let port = modelPort(), DevServerWatch.port(of: url) == port { return false }
            if let there = present(id), DevServerWatch.server(there) == DevServerWatch.server(url) {
                // Its server's page is open already, or on its way.
            } else if source == .printed, present(id) == nil, !busy(id), owner(of: id) == .agent {
                bring(chat, url)
            } else {
                // Not over a page that is open, or one the person uses, nor an address in any other text: they choose.
                offers[id] = url
            }
        case .program:
            bring(chat, url)
        }
        return true
    }

    /// `open` from a program in the chat (client `BrowserWire.openerClient`), as it would open a web browser.
    /// A page on this Mac opens beside the chat; anything else fails with `blocked`, and the helper hands it to the
    /// person's own browser.
    /// `since`: when the program asked, so that it waits no longer than its helper does.
    func openForProgram(_ arguments: BrowserArguments, _ chat: OpenChat, _ say: Speech, since: ContinuousClock.Instant = .now) async throws -> Outcome {
        let raw = arguments.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else { throw Stop(.badRequest, "The program gave no address to open.", logged: true) }
        guard policy.devServers else {
            throw Stop(.blocked, "Pages on this Mac do not open beside the chat: that is off in Shellstar's Settings › Browser for Agents › Open Dev Servers Beside the Chat. It goes to the person's own browser.", logged: true)
        }
        guard let given = URL(string: raw), let url = DevServerWatch.page(given) else {
            throw Stop(.blocked, "\(Self.quoted(raw, 120)) is not a page on this Mac, so it does not open beside the chat. It goes to the person's own browser.", logged: true)
        }
        let id = chat.id, page = Self.display(url)
        withdraw(id)
        // Its page is open, or its server's and the program asks for no page of its own: a dev server that opens
        // itself again on each restart does not take the tab back to its first page.
        if let there = present(id), DevServerWatch.key(there) == DevServerWatch.key(url)
            || DevServerWatch.server(there) == DevServerWatch.server(url) && ["", "/"].contains(url.path(percentEncoded: true)) && url.query == nil {
            reveal(id)
            return Outcome("\(page) is open beside the chat already.")
        }
        // The person has the browser: the page does not go over theirs, and they choose whether to open it.
        if owner(of: id) == .user {
            offers[id] = url
            reveal(id)
            return Outcome("The person has the browser, so \(page) is offered beside the chat for them to open.")
        }
        let left = Self.programPatience - (ContinuousClock.now - since)
        guard left > .seconds(2) else {
            throw Stop(.timeout, "\(page) did not open beside the chat: the browser was busy for \(Self.span(Self.programPatience)).", logged: true)
        }
        let hidden = !shown.contains(id)
        // The helper gives up when its own patience ends, and the page then must not open here as well.
        let opening = bring(chat, url, timeout: left)
        let failed = await withTaskCancellationHandler { await opening.value } onCancel: { opening.cancel() }
        guard let error = failed else {
            return Outcome("Opened \(page) beside the chat.")
        }
        // Nothing came: the pane goes back to how it was, and the person's own browser gets the page.
        if hidden, pages[id]?.url == nil { shown.remove(id) }
        if error is CancellationError { throw error }
        switch error as? BrowserError {
        case .timeout?:
            throw Stop(.timeout, "\(page) did not open beside the chat within \(Self.span(Self.programPatience)).", logged: true)
        case .navigation(let words)?:
            throw Stop(.failed, "Could not open \(page) beside the chat\(Self.aside(words)).", logged: true)
        default:
            throw Stop(.failed, "Could not open \(page) beside the chat\(Self.aside(error.localizedDescription)).", logged: true)
        }
    }

    // MARK: Offers

    /// The page offered in the chat's pane, unless its server's page is open in the tab by now.
    func offered(_ chat: UUID) -> URL? {
        guard let offer = offers[chat] else { return nil }
        if let there = present(chat), DevServerWatch.server(there) == DevServerWatch.server(offer) { return nil }
        return offer
    }
    /// The offer's Open: the page opens in the tab, and the offer goes. A program chose the address, so where its
    /// page goes on to is asked about, as when it opens by itself.
    func openOffer(_ chat: OpenChat) {
        guard let url = offered(chat.id) else { return }
        offers[chat.id] = nil
        bring(chat, url)
    }
    /// The offer's close button.
    func dismissOffer(_ chat: UUID) { offers[chat] = nil }
    /// An offer goes once its server's page is open in the tab anyway, whoever opened it.
    func withdraw(_ chat: UUID) {
        if offers[chat] != nil, offered(chat) == nil { offers[chat] = nil }
    }

    // MARK: Opening

    /// What the tab shows, or the address on its way into it from here.
    private func present(_ chat: UUID) -> URL? { Self.arriving[chat] ?? pages[chat]?.url }
    /// The tab is getting somewhere of its own: a page loads, or the person is asked about a site.
    private func busy(_ chat: UUID) -> Bool { pages[chat]?.loading == true || approvals[chat] != nil }
    private func reveal(_ chat: UUID) { shown.insert(chat) }

    /// Opens what the person chose, as their own step, beside the chat.
    private func choose(_ chat: OpenChat, _ url: URL) {
        let id = chat.id
        _ = tab(for: chat)
        reveal(id)
        Self.arriving[id] = url
        Task {
            _ = await navigate(chat, to: url.absoluteString)
            if Self.arriving[id] == url { Self.arriving[id] = nil }
            withdraw(id)
        }
    }
    /// Opens what a program started, beside the chat, without taking the keyboard from the terminal. The task's
    /// value is the error that stopped it, or nil once the page has opened.
    @discardableResult
    private func bring(_ chat: OpenChat, _ url: URL, timeout: Duration = .seconds(30)) -> Task<Error?, Never> {
        let id = chat.id
        _ = tab(for: chat)
        let keys = KeyboardPlace(chat)
        reveal(id)
        Self.arriving[id] = url
        // The pane comes in over the next moments: if a view of it takes the keyboard on its way in, it goes back.
        // Later, the person may have clicked into the page, and the keyboard stays there.
        Task {
            keys.giveBack(unless: owner(of: id) == .user)
            try? await Task.sleep(for: .milliseconds(150))
            keys.giveBack(unless: owner(of: id) == .user)
        }
        return Task {
            var failure: Error?
            if let page = pages[id] {
                do { try await page.open(url, timeout: timeout) } catch { failure = error }
            } else {
                failure = BrowserError.navigation("The chat's browser closed.")
            }
            if Self.arriving[id] == url { Self.arriving[id] = nil }
            withdraw(id)
            return failure
        }
    }
}

/// Whether the chat's terminal had the keyboard, to give it back if the browser took it meanwhile. A person who
/// clicked into the page has taken it themselves, and keeps it.
@MainActor private struct KeyboardPlace {
    weak var terminal: NSView?
    let had: Bool

    init(_ chat: OpenChat) {
        terminal = chat.view
        let responder = chat.view.window?.firstResponder as? NSView
        had = responder.map { sequence(first: $0, next: \.superview).contains { $0 === chat.view } } ?? false
    }
    func giveBack(unless taken: Bool) {
        guard had, !taken, let terminal, let window = terminal.window, BrowserPane.keepsKeys(window.firstResponder) else { return }
        window.makeFirstResponder(terminal)
    }
}
