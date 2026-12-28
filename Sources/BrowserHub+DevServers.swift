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
    /// Addresses on their way into a tab from here, by chat and tab, until they have opened or failed: what is printed
    /// meanwhile is compared with them, not with the page that is still there.
    private static var arriving: [String: URL] = [:]
    /// How long a program waits for its page before it is told that it did not open, and goes on to the
    /// person's own browser. The helper waits about 30 seconds.
    static let programPatience: Duration = .seconds(25)
    /// How long a page that a server printed or an offer opens may still load once it has come. Until then it is waited for
    /// as the person's own is (`BrowserTab.patience`): the first page of a dev server takes as long as its first compile.
    static var pageLimit: Duration = .seconds(30)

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
            guard answers != nil else {
                take(chat, url, source)
                return true
            }
            // Words that tell of a server do not start one: the pane opens, or offers, only what is there.
            let key = id.uuidString + DevServerWatch.key(url)
            guard serving(id, url) == nil, trying.insert(key).inserted else { return true }
            Task {
                let there = await answered(url, within: source == .printed ? Self.starting : Self.standing)
                trying.remove(key)
                guard there else {
                    // Printed again once the server runs, it counts.
                    chat.servers.forget(url)
                    return
                }
                guard policy.enabled, policy.devServers, !chat.over else { return }
                take(chat, url, source)
            }
        case .program:
            if let there = programTab(chat, url) {
                if there.page.url == nil || DevServerWatch.key(present(there) ?? url) != DevServerWatch.key(url) { bring(chat, url, into: there) }
            } else {
                offers[id] = url
                reveal(id)
            }
        }
        return true
    }

    /// How long a server that says where it listens may take until it does, and one named in other text.
    static let starting: Duration = .seconds(15), standing: Duration = .seconds(2)
    private func answered(_ url: URL, within limit: Duration) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while let answers {
            if await answers(url) { return true }
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return true
    }
    /// A server's page that was printed or named: it opens in an empty tab of the agent's, or is offered.
    private func take(_ chat: OpenChat, _ url: URL, _ source: DevServerSource) {
        let id = chat.id
        if serving(id, url) != nil {
            // Its server's page is open already in a tab, or on its way.
        } else if source == .printed, owner(of: id) == .agent, let empty = emptyAgentTab(chat), !busy(empty) {
            let opening = bring(chat, url, into: empty)
            Task { if let error = await opening.value { unopened(empty, url, Self.reason(error)) } }
        } else {
            // Not over a page that is open, or one the person uses, nor an address in any other text: they choose.
            offers[id] = url
        }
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
        let given = URL(string: raw)
        if let given { await LocalNames.look(at: given) }
        guard let given, let url = DevServerWatch.page(given) else {
            throw Stop(.blocked, "\(Self.quoted(raw, 120)) is not a page on this Mac, so it does not open beside the chat. It goes to the person's own browser.", logged: true)
        }
        let id = chat.id, page = Self.display(url)
        // While the person is asked whether to take over, the page under the question stays as it is: theirs to choose, too.
        let persons = owner(of: id) == .user || paused.contains(id)
        withdraw(id)
        // Its page is open, or its server's and the program asks for no page of its own: a dev server that opens
        // itself again on each restart does not take a tab back to its first page.
        if let there = opened(id, url) {
            // The same address comes to the front; the server's first page asked for again changes nothing.
            if !persons, let shown = present(there), DevServerWatch.key(shown) == DevServerWatch.key(url) { bringForward(there) }
            if !persons || groups[id]?.front == there.name { reveal(id) }
            return Outcome("\(page) is open beside the chat already.")
        }
        // The person has the browser: the page does not go over theirs, and they choose whether to open it.
        if persons {
            offers[id] = url
            reveal(id)
            return Outcome("The person has the browser, so \(page) is offered beside the chat for them to open.")
        }
        let left = Self.programPatience - (ContinuousClock.now - since)
        guard left > .seconds(2) else {
            throw Stop(.timeout, "\(page) did not open beside the chat: the browser was busy for \(Self.span(Self.programPatience)).", logged: true)
        }
        let had = records(id).count
        guard let record = programTab(chat, url) else {
            offers[id] = url
            reveal(id)
            return Outcome("The browser beside the chat has \(Self.mostTabs) tabs, so \(page) is offered there for the person to open.")
        }
        let made = records(id).count > had
        let hidden = !shown.contains(id)
        // The helper gives up when its own patience ends, and the page then must not open here as well.
        let opening = bring(chat, url, into: record, timeout: left)
        let failed = await withTaskCancellationHandler { await opening.value } onCancel: { opening.cancel() }
        guard let error = failed else {
            if made && had > 0 { tell(id, "A program in the chat opened \(page) in \(record.name).") }
            return Outcome("Opened \(page) beside the chat.")
        }
        // Nothing came: the pane goes back to how it was, and the person's own browser gets the page.
        if record.page.url == nil {
            if made && had > 0 { closeTab(record, by: .program) }
            if hidden { shown.remove(id) }
        }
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

    /// The page offered in the chat's pane, unless its server's page is open in a tab by now.
    func offered(_ chat: UUID) -> URL? {
        guard let offer = offers[chat] else { return nil }
        if serving(chat, offer) != nil { return nil }
        return offer
    }
    /// What the offer's button says: a new tab while the front tab has a page and there is room for one.
    func offerOpensTab(_ chat: UUID) -> Bool {
        groups[chat]?.frontRecord?.page.url != nil && roomForTab(chat)
    }
    /// The offer's Open: the page opens in a new front tab, or in the front tab when that is empty or there is no
    /// room, and the offer goes. A program chose the address, so where its page goes on to is asked about, as when
    /// it opens by itself.
    func openOffer(_ chat: OpenChat) {
        guard let url = offered(chat.id) else { return }
        offers[chat.id] = nil
        let record = offerOpensTab(chat.id) ? make(chat.id, project: chat.folder, by: .person) : front(chat)
        let opening = bring(chat, url, into: record)
        Task { if let error = await opening.value { unopened(record, url, Self.reason(error)) } }
    }
    /// The offer's close button.
    func dismissOffer(_ chat: UUID) { offers[chat] = nil }
    /// An offer goes once its server's page is open in a tab anyway.
    func withdraw(_ chat: UUID) {
        if offers[chat] != nil, offered(chat) == nil { offers[chat] = nil }
    }

    // MARK: Opening

    private static func key(_ record: Record) -> String { record.chat.uuidString + "/" + record.name }
    /// What a tab shows, or the address on its way into it from here.
    private func present(_ record: Record) -> URL? { Self.arriving[Self.key(record)] ?? record.page.url }
    /// The tab that shows the page's server, or will.
    private func serving(_ chat: UUID, _ url: URL) -> Record? {
        records(chat).first { record in present(record).map { DevServerWatch.server($0) == DevServerWatch.server(url) } ?? false }
    }
    /// The tab with the page open already: that address, or its server's when the program asks for no page of its own.
    private func opened(_ chat: UUID, _ url: URL) -> Record? {
        let root = ["", "/"].contains(url.path(percentEncoded: true)) && url.query == nil
        return records(chat).first { record in
            guard let there = present(record) else { return false }
            return DevServerWatch.key(there) == DevServerWatch.key(url) || root && DevServerWatch.server(there) == DevServerWatch.server(url)
        }
    }
    /// The agent's tab while it has no page, or a first tab for a chat that has none.
    private func emptyAgentTab(_ chat: OpenChat) -> Record? {
        guard let group = groups[chat.id], !group.order.isEmpty else { return agentTab(chat) }
        return group.agentRecord.flatMap { present($0) == nil ? $0 : nil }
    }
    /// Where a program's page opens: the tab that has it already, else an empty agent's tab, else a new tab, which
    /// is the agent's only when the chat had none. Nil at the most tabs.
    private func programTab(_ chat: OpenChat, _ url: URL) -> Record? {
        if let there = opened(chat.id, url) { return there }
        if let empty = emptyAgentTab(chat) { return empty }
        guard roomForTab(chat.id) else { return nil }
        return make(chat.id, project: chat.folder, by: .program, background: owner(of: chat.id) == .user)
    }
    /// A tab gets somewhere of its own: a page loads, or the person is asked about a site.
    private func busy(_ record: Record) -> Bool { record.page.loading || question(record) != nil }
    private func reveal(_ chat: UUID) { shown.insert(chat) }

    /// Opens what the person chose, as their own step, beside the chat: in the tab that has it, else in an empty
    /// front tab, else in a new front tab. At the most tabs it says so: the page in front may be the one the agent works in.
    private func choose(_ chat: OpenChat, _ url: URL) {
        let id = chat.id
        reveal(id)
        if let there = records(id).first(where: { present($0).map { DevServerWatch.key($0) == DevServerWatch.key(url) } ?? false }) {
            bringForward(there)
            return
        }
        let front = front(chat)
        guard present(front) == nil || roomForTab(id) else {
            tabProblems[id] = "\(Self.display(url)) did not open in a new tab: " + Self.limitWords
            return
        }
        let record = present(front) == nil ? front : make(id, project: chat.folder, by: .person)
        Self.arriving[Self.key(record)] = url
        Task {
            await go(record, url)
            if Self.arriving[Self.key(record)] == url { Self.arriving[Self.key(record)] = nil }
            withdraw(id)
        }
    }
    /// Opens what a program started, beside the chat, without taking the keyboard from the terminal. The task's
    /// value is the error that stopped it, or nil once the page has opened. `timeout`: for a program that waits for it.
    @discardableResult
    private func bring(_ chat: OpenChat, _ url: URL, into record: Record, timeout: Duration? = nil) -> Task<Error?, Never> {
        let id = chat.id
        let keys = KeyboardPlace(chat)
        reveal(id)
        let key = Self.key(record)
        Self.arriving[key] = url
        // The pane comes in over the next moments: if a view of it takes the keyboard on its way in, it goes back.
        // Later, the person may have clicked into the page, and the keyboard stays there.
        Task {
            keys.giveBack(unless: owner(of: id) == .user)
            try? await Task.sleep(for: .milliseconds(150))
            keys.giveBack(unless: owner(of: id) == .user)
        }
        return Task {
            var failure: Error?
            record.awaited += timeout == nil ? 1 : 0
            defer { record.awaited -= timeout == nil ? 1 : 0 }
            if isOpen(record) {
                do { try await record.page.open(url, timeout: timeout ?? Self.pageLimit) } catch { failure = error }
            } else {
                failure = BrowserError.navigation("The chat's browser closed.")
            }
            if Self.arriving[key] == url { Self.arriving[key] = nil }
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

extension PickerState {
    /// A link in the conversation to a page of a server on this Mac: beside the chat, as one in its terminal opens.
    func opensLink(_ url: URL, in chat: OpenChat) -> Bool {
        terminals.shown?.id == chat.id && devServer(chat, url, .link)
    }
    /// A page on this Mac that a chat's program prints or links to goes to the chat's browser. What the person clicked
    /// brings the browser in front of the Network page.
    func devServer(_ chat: OpenChat, _ url: URL, _ source: DevServerSource) -> Bool {
        guard browsers.devServer(chat, url: url, source: source) else { return false }
        if source == .link { network.uncover(chat.id) }
        return true
    }
}
