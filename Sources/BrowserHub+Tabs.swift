import AppKit
import WebKit

/// A chat's tabs: their order in the strip, the one the pane shows, the agent's, and what the agent has not been
/// told yet. Tab names (`t1`, `t2`, …) are never used twice in a chat.
@MainActor @Observable final class BrowserTabGroup {
    /// The tabs in the strip's order.
    fileprivate(set) var order: [BrowserHub.Record] = []
    /// The tab the pane shows, or the one it will show while it is hidden.
    fileprivate(set) var front = ""
    /// Where the agent's commands go without a tab or a ref from another tab.
    fileprivate(set) var agent = "" {
        didSet {
            guard agent != oldValue, record(oldValue) != nil else { return }
            trail.removeAll { $0 == oldValue || $0 == agent }
            trail.append(oldValue)
        }
    }
    /// The tabs the agent was in before, the latest last: where it goes back to when its tab closes, as a browser
    /// goes back to the tab one came from.
    @ObservationIgnored fileprivate var trail: [String] = []
    /// The pane shows the agent's tab whenever that changes, until the person picks another tab.
    fileprivate(set) var following = true
    @ObservationIgnored fileprivate var nextNumber = 1
    /// An address that did not open, for the field (`BrowserHub.unreached`).
    struct Unreached: Equatable {
        let tab: String, typed: String
        /// What the pane says of it. Once that has gone, the address has too.
        let line: String
    }
    var unreached: Unreached?
    /// Counts the person's own steps, so that an older one that failed has nothing more to say.
    @ObservationIgnored var entered = 0
    /// Closed tabs, the newest last, for Reopen Closed Tab.
    @ObservationIgnored fileprivate(set) var closed: [BrowserHub.ClosedTab] = []
    /// What happened to the tabs that the agent has not been told yet.
    @ObservationIgnored fileprivate var news: [String] = []

    func record(_ name: String) -> BrowserHub.Record? { order.first { $0.name == name } }
    var frontRecord: BrowserHub.Record? { record(front) }
    var agentRecord: BrowserHub.Record? { record(agent) }
    var names: [String] { order.map(\.name) }
    /// Whether a tab of that name was made in the chat and is gone.
    func wasClosed(_ name: String) -> Bool {
        guard let number = Int(name.dropFirst()) else { return false }
        return number < nextNumber && record(name) == nil
    }
}

extension BrowserHub {
    /// The most tabs a chat's browser has: each is a web process of its own, of 50 to 150 MB.
    nonisolated static let mostTabs = 8
    /// The closed tabs Reopen Closed Tab can bring back, per chat.
    nonisolated static let mostClosed = 10

    /// Who opened, chose or closed a tab: what the agent is told, and whether the pane follows.
    enum Actor: Sendable { case person, agent, page, program }

    /// One tab of a chat and what the hub keeps of it: its page, the agent's view of it, its console and requests,
    /// and its question about a site.
    @MainActor final class Record {
        let chat: UUID
        /// `t1`, `t2`, …
        let name: String
        let tab: BrowserTab
        /// The page the hub works through. Refs of every tab but t1 carry the tab's name: `t2:e5`.
        let page: any Page
        /// The tab a page opened this one from.
        var opener: String?
        let made = Date()
        /// Who closed it, once it is closed.
        var closedBy: Actor?
        /// The agent's changing commands running in it.
        var acting = 0
        /// The agent has heard that the page has not drawn itself.
        var undrawn = false
        var console = Console()
        var network = Network()
        var known: Known?
        /// The page, by its generation, whose agent has heard that a form can be filled in one call.
        var told: Int?
        /// The page, by its generation, that a scroll has read from: since then the agent knows what it was given, and no more.
        var scrolled: Int?
        /// The page, by its generation, whose agent has heard how a scroll goes on by itself.
        var hinted: Int?
        /// What scrolls have read for a reply that has not gone out: the person took over, or whoever asked is gone. The next one
        /// begins with it, as the page counts it as given.
        var owed: Owed?
        struct Owed {
            let generation: Int
            var lines: [String] = [], boxes: [PageViewed.Box] = [], hid = false, front: String?
        }
        /// The element, by its ref, whose part of the page the scroll before moved, and the page.
        var part: (generation: Int, ref: String)?
        /// The lines of the page's list as the agent got it, and the page it was of.
        var listed: (generation: Int, lines: [String])?
        /// The page, by its generation, whose agent has heard what Block Internet kept out of it.
        var lacks: Int?
        /// The agent's last view of the page: what the replies to actions tell the changes against.
        var view: View?
        /// When the last reply to a step in it was made: what the page asks for between then and the next step, it asks for by itself.
        var answered: ContinuousClock.Instant?
        /// A site allowed once: it stays allowed while the tab stays on it.
        var visit: String?
        /// Navigations the person started, still on their way.
        var personal = 0 { didSet { if personal > oldValue { stepped = .now } } }
        /// Pages on their way that a server printed or an offer opens, which are waited for as the person's own are.
        var awaited = 0
        /// When the person last went somewhere in the tab: with their clicks and keys in the page, what a file needs to be theirs.
        var stepped: ContinuousClock.Instant?
        /// When they last said no to a file, and whether they are being asked about one.
        var declinedFile: ContinuousClock.Instant?
        var savingFile = false
        /// Whether what loads now is the person's step: not while a command of the agent's runs in the tab.
        var isPersonal: Bool { personal > 0 && acting == 0 }
        /// The address a tab the person opened is on its way to, before its page has one: what Reopen Closed Tab
        /// brings back when it closes at once.
        var going: URL?
        var waiters: [CheckedContinuation<(BrowserApproval.Answer, Refusal.Reason), Never>] = []
        var expiry: Task<Void, Never>?
        /// The person's dialogs of the page, waiting for their answer.
        var dialogWaiters: [UUID: CheckedContinuation<BrowserDialog.Answer, Never>] = [:]
        /// The page's dialogs answered for the agent that it has not heard of yet, the first few, and how many there were.
        var heard: [Heard] = []
        var heardCount = 0
        /// The questions the agent has read, the newest last: only those can be answered OK.
        var read: [Read] = []
        /// What the agent's latest command that changes something wants a dialog answered with, and that command.
        var wish: Wish?
        var command: String?

        init(chat: UUID, name: String, tab: BrowserTab, page: any Page) {
            self.chat = chat
            self.name = name
            self.tab = tab
            self.page = page
        }
        /// How a ref of this tab is written: `e5` in t1, `t2:e5` in the others.
        func shown(_ ref: String) -> String { name == "t1" ? ref : name + ":" + ref }
        /// Closes the tab. The hub has let it go.
        func end() {
            expiry?.cancel()
            expiry = nil
            tab.close()
        }
    }

    /// What Reopen Closed Tab brings back.
    struct ClosedTab {
        let url: URL?
        let title: String
        let layout: BrowserViewport
        let opener: String?
        /// The web view's history and scroll position, from `WKWebView.interactionState`.
        let state: Any?
        /// Its place in the strip.
        let index: Int
    }

    /// A tab's page as the agent sees it: the refs of every tab but t1 carry the tab's name, and a ref given with it
    /// reaches the page without it. A step that changes the page waits first while the person is asked whether to
    /// take over, when it is part of the agent's command (`Turn`).
    @MainActor final class NamedPage: Page {
        let inner: any Page
        /// `t2:`, or nothing for t1.
        let prefix: String
        init(_ inner: any Page, name: String) {
            self.inner = inner
            prefix = name == "t1" ? "" : name + ":"
        }
        /// The ref as the page library knows it.
        func own(_ ref: String) -> String { BrowserHub.split(ref).ref }
        func named(_ element: PageElement) -> PageElement {
            var element = element
            if !element.ref.isEmpty { element.ref = prefix + element.ref }
            element.row = named(element.row)
            return element
        }
        func named(_ row: PageRow?) -> PageRow? { row.map { PageRow(text: $0.text, listed: $0.listed, lines: $0.lines, controls: $0.controls.map(named)) } }
        var url: URL? { inner.url }
        var title: String { inner.title }
        var loading: Bool { inner.loading }
        var generation: Int { inner.generation }
        var viewport: CGSize { inner.viewport }
        func open(_ url: URL, timeout: Duration) async throws {
            try await Turn.gate()
            try await inner.open(url, timeout: timeout)
        }
        func back(timeout: Duration) async throws {
            try await Turn.gate()
            try await inner.back(timeout: timeout)
        }
        func forward(timeout: Duration) async throws {
            try await Turn.gate()
            try await inner.forward(timeout: timeout)
        }
        func reload(timeout: Duration) async throws {
            try await Turn.gate()
            try await inner.reload(timeout: timeout)
        }
        func settle(timeout: Duration) async { await inner.settle(timeout: timeout) }
        var restless: Bool { inner.restless }
        var idle: Bool { inner.idle }
        var unusedKey: Bool { inner.unusedKey }
        func viewed(_ look: PageLook) async throws -> PageViewed {
            var viewed = try await inner.viewed(look)
            viewed.boxes = viewed.boxes?.map { box in
                var box = box
                box.ref = prefix + box.ref
                return box
            }
            viewed.front = viewed.front.map { prefix + $0 }
            return viewed
        }
        func evaluate(_ body: String, arguments: [String: Any], in world: WKContentWorld) async throws -> Any? {
            try await inner.evaluate(body, arguments: arguments, in: world)
        }
        func click(at point: CGPoint) async { if await Turn.pass() { await inner.click(at: point) } }
        func click(at point: CGPoint, _ how: BrowserClick) async { if await Turn.pass() { await inner.click(at: point, how) } }
        func click(at point: CGPoint, _ how: BrowserClick, on ref: String) async -> PagePress? {
            guard await Turn.pass(), var met = await inner.click(at: point, how, on: own(ref)) else { return nil }
            met.other = met.other?.replacing(/\[(e\d+)\]/) { "[\(prefix)\($0.1)]" }
            return met
        }
        func type(_ text: String) async { if await Turn.pass() { await inner.type(text) } }
        func press(_ key: String) async throws {
            try await Turn.gate()
            try await inner.press(key)
        }
        func scroll(by delta: CGVector, at point: CGPoint?) async { if await Turn.pass() { await inner.scroll(by: delta, at: point) } }
        func screenshot(full: Bool) async throws -> Data { try await inner.screenshot(full: full) }
        func takeConsole() -> [BrowserConsoleLine] { inner.takeConsole() }
        func takeRequests() -> BrowserTraffic.Taken { inner.takeRequests() }
        func requests(since time: ContinuousClock.Instant) -> [BrowserRequestLine] { inner.requests(since: time) }
        func watch() async { await inner.watch() }
        func pictures() async -> PagePictures { await inner.pictures() }
        func before() async -> PageWords? { await inner.before() }
        func proof() async -> PageProof? {
            guard var proof = await inner.proof() else { return nil }
            proof.movers = proof.movers.map(named)
            return proof
        }
        private func named(_ mover: PageMover) -> PageMover { PageMover(now: mover.now, ref: mover.ref.map { prefix + $0 }) }
        func point(at point: CGPoint) async { await inner.point(at: point) }
        func rest() { inner.rest() }
        func say(_ words: String?) { inner.say(words) }
        // An outline found after the person took over, or while they are asked, would stay on their page: none then.
        func mark(_ target: PageTarget?) { if target == nil || Turn.free { inner.mark(target) } }
        func follow(_ ref: String) async { if Turn.free { await inner.follow(ref) } }
        func hide() { inner.hide() }
        func snapshot(scope: String?, all: Bool, limit: Int) async throws -> PageSnapshot {
            var snapshot = try await inner.snapshot(scope: scope.map(own), all: all, limit: limit)
            snapshot.elements = snapshot.elements.map(named)
            snapshot.beyond = snapshot.beyond.map { prefix + $0 }
            return snapshot
        }
        func find(role: String?, name: String?, text: String?, limit: Int) async throws -> [PageElement] {
            try await inner.find(role: role, name: name, text: text, limit: limit).map(named)
        }
        func target(_ ref: String) async throws -> PageTarget {
            var target = try await inner.target(own(ref))
            target.row = named(target.row)
            return target
        }
        func setValue(_ ref: String, text: String) async throws {
            try await Turn.gate()
            try await inner.setValue(own(ref), text: text)
        }
        func holds(_ ref: String, text: String) async throws -> Bool { try await inner.holds(own(ref), text: text) }
        func select(_ ref: String, value: String) async throws -> String {
            try await Turn.gate()
            return try await inner.select(own(ref), value: value)
        }
        func text(scope: String?, limit: Int, find: String?) async throws -> String { try await inner.text(scope: scope.map(own), limit: limit, find: find) }
        func contains(_ text: String) async throws -> Bool { try await inner.contains(text) }
        func comes(text: String?, ref: String?, within limit: Duration) async throws -> Bool {
            try await inner.comes(text: text, ref: ref.map(own), within: limit)
        }
        func focused() async throws -> PageElement? { try await inner.focused().map(named) }
        func notices() async throws -> PageNotices {
            var notices = try await inner.notices()
            (notices.movers, notices.doubt) = (notices.movers.map(named), notices.doubt.map(named))
            return notices
        }
        func wide() async throws -> PageWidth { try await inner.wide() }
        func around(_ refs: [String], texts: [String]) async throws -> [PageSurroundings] { try await inner.around(refs.map(own), texts: texts) }
        func toEnd(_ ref: String) async throws -> Bool { try await inner.toEnd(own(ref)) }
        func option(_ ref: String, value: String) async throws -> PageElement { named(try await inner.option(own(ref), value: value)) }
        func scroller(_ ref: String?, way: CGVector) async throws -> PageScroller? { try await inner.scroller(ref.map(own), way: way) }
        func scrolled() async throws -> PageScroller? { try await inner.scrolled() }
        func shift(by delta: CGVector) async throws -> PageScroller? {
            try await Turn.gate()
            return try await inner.shift(by: delta)
        }
        func locate(_ name: String, field: Bool) async throws -> PageMatch {
            var match = try await inner.locate(name, field: field)
            match.found = match.found.map(named)
            match.some = match.some.map(named)
            return match
        }
    }

    // MARK: The chat's tabs

    /// The chat's tabs in the strip's order.
    func records(_ chat: UUID) -> [Record] { groups[chat]?.order ?? [] }
    /// The front tab's record, made as the chat's first tab if it has none.
    func front(_ chat: OpenChat) -> Record {
        if let record = groups[chat.id]?.frontRecord { return record }
        return make(chat.id, project: chat.folder, by: .agent)
    }
    func frontTab(_ chat: UUID) -> BrowserTab? { groups[chat]?.frontRecord?.tab }
    /// The agent's tab, made if the chat has none.
    func agentTab(_ chat: OpenChat) -> Record {
        if let record = groups[chat.id]?.agentRecord { return record }
        return make(chat.id, project: chat.folder, by: .agent)
    }

    /// A new tab: at the end, or right after its opener and the opener's earlier tabs. The agent's becomes the
    /// agent's tab; the person's comes to the front unless `background`. The chat's first tab is both.
    @discardableResult
    func make(_ chat: UUID, project: String, by actor: Actor, opener: Record? = nil, configuration: WKWebViewConfiguration? = nil,
              background: Bool = false) -> Record {
        let group = groups[chat] ?? BrowserTabGroup()
        groups[chat] = group
        let name = "t\(group.nextNumber)"
        group.nextNumber += 1
        let tab = configuration.map { BrowserTab(chat: chat, project: project, name: name, opened: $0) }
            ?? BrowserTab(chat: chat, project: project, store: store(for: project), name: name)
        let record = Record(chat: chat, name: name, tab: tab, page: NamedPage(makePage(tab), name: name))
        record.opener = opener?.name
        tab.admit = { [weak self, weak record] url in
            guard let self, let record else { return false }
            return await self.admit(url, record)
        }
        tab.userActed = { [weak self] in self?.takeOver(chat) }
        tab.userPressed = { [weak self, weak record] press in
            guard let self, let record else { return false }
            return self.holds(record, press)
        }
        tab.userScrolled = { [weak self] in self?.holdsScroll(chat) ?? false }
        tab.proceeds = { await Turn.pass() }
        // An offer goes once its server's page is open in a tab anyway.
        tab.changed = { [weak self] in
            self?.revision += 1
            self?.withdraw(chat)
        }
        tab.failed = { [weak self, weak record] url, why, asked in
            // Where a click of the agent's led is in its reply. A page it asked for itself the person reads of, too.
            guard let self, let record, asked || record.acting == 0 else { return }
            self.told(record, url, why)
        }
        tab.patient = { [weak record] in record.map { $0.awaited > 0 && $0.acting == 0 } ?? false }
        tab.opening = { [weak self, weak record] configuration, action in
            guard let self, let record else { return nil }
            return self.popup(record, configuration, action)
        }
        tab.newTab = { [weak self, weak record] url, front in
            guard let self, let record else { return false }
            return self.linked(record, url, front: front)
        }
        tab.closing = { [weak self, weak record] in
            guard let self, let record else { return }
            self.closeTab(record, by: .page)
        }
        tab.asks = { [weak self, weak record] dialog in
            guard let self, let record else { return .cancel }
            return await self.answer(record, dialog)
        }
        tab.chooses = { [weak self, weak record] site, several, folders in
            guard let self, let record else { return nil }
            return await self.chooseFiles(record, site, several: several, folders: folders)
        }
        tab.offers = { [weak self, weak record] in
            guard let self, let record else { return false }
            return self.offersFiles(record)
        }
        tab.saves = { [weak self, weak record] download, chosen in
            guard let self, let record else { return false }
            self.save(record, download, chosen: chosen)
            return true
        }
        tab.signs = { [weak self, weak record] site, plain, again in
            guard let self, let record else { return .cancel }
            return await self.signIn(record, site, plain: plain, again: again)
        }
        tab.agents = { [weak self, weak record] in
            guard let self, let record else { return true }
            return self.agents(record)
        }
        tab.keptOut = { [weak self, weak record] address in
            guard let self, let record else { return }
            self.keptOut(record, address)
        }
        tab.went = { [weak self, weak record] address in
            // What Block Internet or a blocked site keeps out went nowhere, whatever WebKit says of it.
            guard let self, let record, !self.barred(record.chat, address) else { return }
            self.visited(record, address, stopped: false)
        }
        tab.landed = { [weak self, weak record] there in
            guard let self, let record else { return }
            self.visited(record, there, stopped: false)
            // What the page before it was without.
            self.missing[record.chat]?[record.name] = nil
            guard self.groups[record.chat]?.frontRecord === record else { return }
            self.landed(record.chat)
        }
        tab.held = { [weak self] url in
            guard let host = url.host(percentEncoded: false), let ask = self?.held else { return false }
            let port = url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
            return await Task.detached { ask(host, port) }.value
        }
        tab.persons = { [weak record] in record?.isPersonal == true }
        if let wall = wall(of: chat) { tab.setWall(wall) }
        tab.leaves = { [weak self, weak record] in
            guard let self, let record else { return }
            self.dismissDialogs(record)
        }
        var index = group.order.endIndex
        if let opener, let at = group.order.firstIndex(where: { $0 === opener }) {
            index = at + 1
            while index < group.order.count, group.order[index].opener == opener.name { index += 1 }
        }
        let first = group.order.isEmpty
        group.order.insert(record, at: index)
        if first {
            group.front = name
            group.agent = name
            group.following = true
        } else if actor == .agent {
            group.agent = name
            if group.following && owner(of: chat) == .agent { setFront(group, chat, name) }
        } else if !background {
            setFront(group, chat, name)
            group.following = name == group.agent
        }
        return record
    }

    #if TESTING
    /// A tab made elsewhere, as the chat's next tab: for checks whose page stands in for a real one.
    @discardableResult
    func adopt(_ chat: UUID, _ tab: BrowserTab, page: any Page) -> Record {
        let group = groups[chat] ?? BrowserTabGroup()
        groups[chat] = group
        let record = Record(chat: chat, name: "t\(group.nextNumber)", tab: tab, page: NamedPage(page, name: "t\(group.nextNumber)"))
        group.nextNumber += 1
        group.order.append(record)
        if group.order.count == 1 { (group.front, group.agent) = (record.name, record.name) }
        return record
    }
    #endif

    /// The front tab changes: pointing at an element ends, as on a navigation.
    private func setFront(_ group: BrowserTabGroup, _ chat: UUID, _ name: String) {
        guard group.front != name else { return }
        group.front = name
        picking.remove(chat)
        tabProblems[chat] = nil
    }
    /// A tab the agent acts in becomes its tab, and the pane follows it there while it follows.
    func claim(_ record: Record) {
        guard let group = groups[record.chat], group.agent != record.name else { return }
        group.agent = record.name
        if group.following && owner(of: record.chat) == .agent { setFront(group, record.chat, record.name) }
    }
    /// The pane shows the tab. Following is on while it is the agent's.
    func bringForward(_ record: Record) {
        guard let group = groups[record.chat] else { return }
        setFront(group, record.chat, record.name)
        group.following = record.name == group.agent
    }
    /// The pane shows the agent's tab again and follows it: Show in the mark's popover, and Hand Back.
    func follow(_ chat: UUID) {
        guard let group = groups[chat] else { return }
        group.following = true
        if group.agentRecord != nil { setFront(group, chat, group.agent) }
    }
    /// The person picks a tab in the strip, or with ⌥⌘← and ⌥⌘→. It is no step in a page: the agent keeps the browser.
    func select(_ chat: UUID, _ name: String) {
        guard let group = groups[chat], let record = group.record(name), group.front != name else { return }
        bringForward(record)
        if !group.following { tell(chat, "The person shows \(name) beside the chat. Your tab is still \(group.agent).", replacing: "The person shows ") }
    }
    /// The tab before or after the front one, round the strip.
    func stepTab(_ chat: UUID, by offset: Int) {
        guard let group = groups[chat], group.order.count > 1, let at = group.order.firstIndex(where: { $0.name == group.front }) else { return }
        select(chat, group.order[(at + offset + group.order.count) % group.order.count].name)
    }
    /// The person's new tab: + or ⌘T. It comes to the front, empty, and the address field gets the keyboard.
    @discardableResult
    func newTab(_ chat: OpenChat) -> Record? {
        prune()
        guard records(chat.id).count < Self.mostTabs else {
            tabProblems[chat.id] = Self.limitWords
            return nil
        }
        let had = !records(chat.id).isEmpty
        let record = make(chat.id, project: chat.folder, by: .person)
        if had { tell(chat.id, "The person opened \(record.name), an empty tab.") }
        shown.insert(chat.id)
        addressFocus[chat.id, default: 0] += 1
        return record
    }
    nonisolated static let limitWords = "A chat's browser has at most \(mostTabs) tabs. Close one first."
    /// Whether the chat has room for another tab.
    func roomForTab(_ chat: UUID) -> Bool { records(chat).count < Self.mostTabs }

    /// The person's ⌘-click or middle-click on a link: a tab after the one it was in, in the background unless
    /// Shift was down. It opens as the person's step.
    private func linked(_ opener: Record, _ url: URL, front: Bool) -> Bool {
        guard !barred(opener.chat, url) else {
            refuse(opener, url, barring(opener.chat, url))
            return false
        }
        guard roomForTab(opener.chat) else {
            tabProblems[opener.chat] = "\(Self.display(url)) did not open in a new tab: " + Self.limitWords
            return false
        }
        let record = make(opener.chat, project: opener.tab.project, by: .person, opener: opener, background: !front)
        record.tab.resize(opener.tab.layout)
        tell(opener.chat, "The person opened \(record.name)" + (Self.whereabouts(url).map { " (\($0))" } ?? "") + ".")
        record.going = url
        Task { await go(record, url) }
        return true
    }

    /// A window the page opens: a tab of its own after its opener, with the opener's page size. During the agent's
    /// changing command in the opener it is the agent's new tab; after the person's click it comes to the front;
    /// opened by the page's script at another time it waits in the background. Nil at the most tabs.
    private func popup(_ opener: Record, _ configuration: WKWebViewConfiguration, _ action: WKNavigationAction) -> WKWebView? {
        let chat = opener.chat
        guard roomForTab(chat) else { return nil }
        let agents = opener.acting > 0 && owner(of: chat) == .agent
        let persons = !agents && opener.tab.personLately
        let record = make(chat, project: opener.tab.project, by: agents ? .agent : .page, opener: opener, configuration: configuration,
                          background: !persons)
        record.tab.resize(opener.tab.layout)
        let address = action.request.url.flatMap(Self.whereabouts).map { " (\($0))" } ?? ""
        if agents {
            tell(chat, "Your click opened \(record.name)\(address), which is your tab now. \(opener.name) stays open.")
        } else if persons {
            tell(chat, "The person opened \(record.name)\(address) from \(opener.name).")
        } else {
            tell(chat, "The page in \(opener.name) opened \(record.name)\(address).")
        }
        return record.tab.webView
    }

    /// The page of a tab that a step of the agent's in `tab` opened, as a snapshot has it: that tab is the agent's now, and its
    /// next step is there. Nil when none came.
    func opened(by tab: Record, since mark: Mark, _ say: Speech) async -> String? {
        guard let new = groups[tab.chat]?.agentRecord, new !== tab, new.opener == tab.name, new.made >= mark.time else { return nil }
        await new.tab.attend()
        defer { new.tab.unattend() }
        let clock = ContinuousClock(), end = clock.now + BrowserTab.afterLoad
        while clock.now < end, isOpen(new), !Task.isCancelled, question(new) == nil, new.page.url == nil || new.page.loading { try? await Task.sleep(for: .milliseconds(20)) }
        guard isOpen(new) else { return nil }
        if let asked = question(new) { return "\(new.name) wants to open \(asked.site), which the person has to allow first. Wait a moment, then take a snapshot." }
        await new.page.settle(timeout: Self.long)
        guard let sight = await sight(new, say) else { return "\(new.name) has not loaded yet: wait for what you expect with \(say.tool(.wait))." }
        return "\(new.name) shows:\n" + sight
    }

    /// Closes one tab. The agent goes back to the tab it was in before, else to its opener, else to the front tab if
    /// that has a page, else to a tab with one. The pane goes with it while it follows the agent; else it brings
    /// forward the tab it was opened from, else its neighbour.
    func closeTab(_ record: Record, by actor: Actor) {
        guard let group = groups[record.chat], let index = group.order.firstIndex(where: { $0 === record }) else { return }
        let chat = record.chat, name = record.name
        record.closedBy = actor
        conclude(record, .deny, .closed)
        dismissDialogs(record)
        unpause(closing: record)
        let tab = record.tab
        let wasFront = group.front == name, wasAgents = group.agent == name
        group.order.remove(at: index)
        group.trail.removeAll { $0 == name }
        let opener = record.opener.flatMap(group.record)
        let back = wasAgents ? group.trail.last { group.record($0)?.page.url != nil }.flatMap(group.record) : nil
        if wasFront {
            let next = (wasAgents && group.following ? back : nil) ?? opener ?? (index < group.order.count ? group.order[index] : group.order.last)
            if let next { setFront(group, chat, next.name) } else { group.front = "" }
        }
        if wasAgents, let back {
            group.agent = back.name
        } else if wasAgents {
            let front = group.frontRecord.flatMap { $0.page.url == nil ? nil : $0 }
            group.agent = (opener ?? front ?? group.order.last { $0.page.url != nil } ?? group.frontRecord)?.name ?? ""
        }
        if group.frontRecord == nil, let first = group.order.first { setFront(group, chat, first.name) }
        group.following = group.following || group.front == group.agent
        record.end()
        group.closed.append(ClosedTab(url: record.page.url ?? tab.url ?? record.going, title: record.page.title, layout: tab.layout, opener: record.opener,
                                      state: tab.kept, index: index))
        if group.closed.count > Self.mostClosed { group.closed.removeFirst(group.closed.count - Self.mostClosed) }
        let now = group.agent.isEmpty ? "The browser has no tab now." : "Your tab is \(group.agent) now."
        switch actor {
        case .person: tell(chat, "The person closed \(name)." + (wasAgents ? " " + now : ""))
        case .page: tell(chat, "\(name) closed itself." + (wasAgents ? " " + now : ""))
        case .agent, .program: break
        }
        revision += 1
    }
    /// The person's ⇧⌘T: the last closed tab's page comes back, with its history, under a new name.
    @discardableResult
    func reopenClosedTab(_ chat: OpenChat) -> Record? {
        guard let group = groups[chat.id], let last = group.closed.last else { return nil }
        guard roomForTab(chat.id) else {
            tabProblems[chat.id] = Self.limitWords
            return nil
        }
        group.closed.removeLast()
        let opener = last.opener.flatMap(group.record)
        let record = make(chat.id, project: chat.folder, by: .person, opener: opener)
        // Back at its old place in the strip.
        if let at = group.order.firstIndex(where: { $0 === record }) {
            group.order.remove(at: at)
            group.order.insert(record, at: min(last.index, group.order.count))
        }
        record.tab.resize(last.layout)
        shown.insert(chat.id)
        if group.order.count > 1 {
            tell(chat.id, "The person opened \(record.name)" + (last.url.flatMap(Self.whereabouts).map { " (\($0))" } ?? "") + ".")
        }
        if let state = last.state, (record.page as? NamedPage)?.inner is TabPage {
            record.personal += 1
            Task {
                defer { record.personal = max(0, record.personal - 1) }
                do { try await record.tab.restore(state) } catch {
                    if let url = last.url { unopened(record, url, Self.reason(error)) }
                }
            }
        } else if let url = last.url {
            record.going = url
            Task { await go(record, url) }
        }
        return record
    }
    /// Where a tab's page is, for the news, which come before the untrusted markers: the site alone, as in refusals and
    /// steps. Its path and query are the page's own words, and only the list of tabs, between the markers, shows them.
    nonisolated static func whereabouts(_ url: URL) -> String? {
        if web(url) { return site(url) }
        return url.isFileURL ? "a file" : nil
    }
    /// Whether Reopen Closed Tab has a tab to bring back.
    func canReopen(_ chat: UUID) -> Bool { !(groups[chat]?.closed.isEmpty ?? true) && roomForTab(chat) }
    /// The person's close button in the strip, or ⌘W in the browser.
    func closeTab(_ chat: UUID, _ name: String) {
        guard let record = groups[chat]?.record(name) else { return }
        closeTab(record, by: .person)
    }
    /// The harness started again in the same row: the tabs stay, the agent starts on the front tab, and what it was
    /// not told yet is forgotten, with the call that failed last: the new run did not send it.
    func restarted(_ chat: UUID) {
        forgetCalls(chat)
        guard let group = groups[chat] else { return }
        group.news = []
        group.agent = group.front
        group.following = true
    }

    // MARK: What the agent hears

    /// Something the agent is told once, in its next reply. `replacing`: an earlier line that starts so goes.
    func tell(_ chat: UUID, _ line: String, replacing start: String? = nil) {
        guard let group = groups[chat] else { return }
        if let start { group.news.removeAll { $0.hasPrefix(start) } }
        group.news.append(line)
    }
    /// The news for a reply, at most five lines, and then none until something else happens.
    func news(_ chat: UUID) -> [String] {
        guard let group = groups[chat], !group.news.isEmpty else { return [] }
        var lines = group.news
        group.news = []
        // Showing a tab the agent is on after all is no news.
        lines.removeAll { $0.hasPrefix("The person shows ") && group.front == group.agent }
        if lines.count > 5 { lines = Array(lines.prefix(5)) + ["…and \(lines.count - 5) more: see \(BrowserCommand.tabs.toolName)."] }
        return lines
    }
    /// The words when the person closed the tab a command ran in. Nil when it is open, or the agent closed it.
    func closedUnder(_ record: Record, _ request: BrowserRequest) -> String? {
        guard record.closedBy == .person || record.closedBy == .page, request.command != .tabs else { return nil }
        let group = groups[record.chat], agent = group?.agent ?? ""
        // Said here, so not again in the news.
        group?.news.removeAll { $0.hasPrefix("The person closed \(record.name).") || $0.hasPrefix("\(record.name) closed itself.") }
        let now = agent.isEmpty ? "The browser has no tab now." : "Your tab is \(agent) now."
        return record.closedBy == .person ? "The person closed \(record.name) while this ran. \(now)" : "\(record.name) closed itself while this ran. \(now)"
    }
    /// A line for `console` about the other tabs' errors that nobody has read.
    func unread(besides record: Record, _ say: Speech) -> String? {
        var lines: [String] = []
        for other in records(record.chat) where other !== record {
            absorb(other)
            let errors = other.console.lines.filter(\.fault).count
            if errors > 0 { lines.append("\(other.name) has \(errors) unread console error\(errors == 1 ? "" : "s"): \(say.tool(.console)) tab \(other.name).") }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    // MARK: Which tab a command is about

    /// The tab a command goes to: the one it names, else its ref's (`t2:e5` is t2's, `e5` t1's), else the agent's.
    /// Its refs come back as that tab writes them. Nil while the chat has no tab and none is named.
    func route(_ request: BrowserRequest, _ chat: OpenChat, _ say: Speech) throws -> (BrowserRequest, Record?) {
        var request = request
        guard ![.status, .tabs].contains(request.command) else { return (request, nil) }
        let group = groups[chat.id]
        let named = try Self.word(request.arguments.tab).flatMap { try self.named($0, chat.id, lenient: true) }
        var owner: Record?
        for path in [\BrowserArguments.ref, \.scope] {
            guard let given = Self.word(request.arguments[keyPath: path]), path == \.scope || Self.isRef(given) else { continue }
            let (tab, bare) = Self.split(given)
            let record: Record
            if let tab {
                if let named, named.name != tab {
                    throw Stop(.badRequest, "\(tab):\(bare) is in \(tab), not \(named.name). Leave out tab, or take a ref from \(named.name)'s snapshot.")
                }
                guard let found = group?.record(tab) else {
                    if group?.wasClosed(tab) == true {
                        throw Stop(.staleRef, "\(tab) is closed, so \(tab):\(bare) is gone. \(yourTab(chat.id)): take a new snapshot.")
                    }
                    throw Stop(.badRequest, "There is no tab \(tab). \(Self.listing(group?.names ?? []))")
                }
                record = found
            } else if let named {
                // A ref without its tab, with the tab given: the agent means that tab's.
                record = named
            } else if let first = group?.record("t1") {
                record = first
            } else if let group, group.wasClosed("t1") {
                throw Stop(.staleRef, "t1 is closed, so \(bare) is gone. \(yourTab(chat.id)): take a new snapshot.")
            } else {
                continue
            }
            request.arguments[keyPath: path] = record.shown(bare)
            owner = owner ?? record
        }
        return (request, named ?? owner ?? group?.agentRecord)
    }
    private func yourTab(_ chat: UUID) -> String {
        let agent = groups[chat]?.agent ?? ""
        return agent.isEmpty ? "The browser has no tab now" : "Your tab is \(agent)"
    }
    /// The tab the agent named, or a refusal that lists the tabs. Leniently, for a page command, with one tab or
    /// none there is nothing to choose, and a tab that is not there counts as none given: a small model fills in
    /// `tab` on every call, often with t1 before the first page, and would otherwise send the same refused call
    /// until it runs out of time. `tabs select` and `tabs close` name a tab on purpose, and are refused.
    private func named(_ given: String, _ chat: UUID, lenient: Bool = false) throws -> Record? {
        let names = groups[chat]?.names ?? []
        guard let name = Self.tabName(given), let record = groups[chat]?.record(name) else {
            if lenient, names.count < 2 { return nil }
            throw Stop(.badRequest, "There is no tab \(Self.quoted(given, 20)). \(Self.listing(names))")
        }
        return record
    }
    /// `t2`, `T2`, ` t2 ` and `2` are all `t2`.
    nonisolated static func tabName(_ given: String) -> String? {
        var text = given.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("t") { text.removeFirst() }
        guard let number = Int(text), number > 0, text.allSatisfy(\.isNumber) else { return nil }
        return "t\(number)"
    }
    /// A ref with its tab taken off: `t2:e5` is t2's `e5`. A plain ref has no tab.
    nonisolated static func split(_ given: String) -> (tab: String?, ref: String) {
        var text = given.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("@") { text.removeFirst() }
        if text.hasPrefix("[") && text.hasSuffix("]") { text = String(text.dropFirst().dropLast()) }
        guard let colon = text.firstIndex(of: ":"), let tab = tabName(String(text[..<colon])), text[..<colon].first?.lowercased() == "t" else {
            return (nil, text)
        }
        return (tab, String(text[text.index(after: colon)...]))
    }
    /// `e12`, `@e12`, `[e12]` or `t2:e12`. Anything else given for a ref is a name.
    nonisolated static func isRef(_ given: String) -> Bool { split(given).ref.wholeMatch(of: /[eE]\d+/) != nil }
    /// "The tabs are t1 and t2."
    nonisolated static func listing(_ names: [String]) -> String {
        switch names.count {
        case 0: "The browser has no tab yet."
        case 1: "The only tab is \(names[0])."
        default: "The tabs are \(names.dropLast().joined(separator: ", ")) and \(names.last!)."
        }
    }
    /// The action of `tabs`: list when none is given, nil for one it does not know.
    nonisolated static func tabAction(_ given: String?) -> String? {
        guard let word = word(given)?.lowercased() else { return "list" }
        return ["list", "new", "select", "close"].contains(word) ? word : nil
    }

    // MARK: browser_tabs

    /// `tabs`: list the tabs, or open, select or close one.
    func tabCommand(_ arguments: BrowserArguments, _ chat: OpenChat, _ say: Speech) async throws -> Outcome {
        guard let action = Self.tabAction(arguments.action) else {
            throw Stop(.badRequest, "action is list, new, select or close, not \(Self.quoted(arguments.action ?? "", 20)).")
        }
        let id = chat.id
        switch action {
        case "new":
            guard roomForTab(id) else {
                throw Stop(.failed, "The browser has \(Self.mostTabs) tabs, the most it can have. Close one first with \(say.tool(.tabs)) close.")
            }
            let fresh = records(id).isEmpty
            // A page's name alone is the project's, by the page that is open now, and one that is nowhere makes no tab.
            var named: URL?
            if let raw = Self.word(arguments.url) { named = try await projectPage(raw, chat, on: groups[id]?.agentRecord?.page.url) }
            let record = make(id, project: chat.folder, by: .agent)
            if fresh { shown.insert(id) }
            guard let raw = Self.word(arguments.url) else {
                return Outcome("Opened \(record.name), an empty tab. It is your tab now: open a page in it with \(say.tool(.open)).",
                               step: "Opened a new tab", record: record)
            }
            guard let url = named ?? Self.address(raw) else {
                throw Stop(.badRequest, "\(Self.quoted(raw)) is not an address the browser can open. \(record.name) is open, empty, and it is your tab now.")
            }
            let text = try await load(url, in: record, arguments, say,
                                      done: "Opened \(record.name) at \(Self.display(url)). It is your tab now.")
            return Outcome(text, step: "Opened a new tab at \(Self.clip(Self.display(record.page.url ?? url), 60))", record: record)
        case "select":
            guard let given = Self.word(arguments.tab) else {
                throw Stop(.badRequest, "Say which tab, such as t2. \(Self.listing(records(id).map(\.name)))")
            }
            guard let record = try named(given, id) else { throw Stop(.badRequest, "There is no tab \(Self.quoted(given, 20)).") }
            let group = groups[id]
            group?.agent = record.name
            if group?.following == true, owner(of: id) == .agent, let group { setFront(group, id, record.name) }
            var text = "Your tab is \(record.name) now."
            if let url = record.page.url {
                text += "\n" + BrowserPolicy.untrusted(Self.pageLine(title: record.page.title, url: url), source: Self.display(url))
            } else {
                text += " It has no page yet: open one with \(say.tool(.open))."
            }
            return Outcome(text, step: "Switched to this tab", record: record)
        case "close":
            let record = try Self.word(arguments.tab).flatMap { try named($0, id) } ?? groups[id]?.agentRecord
            guard let record else { throw Stop(.failed, "The browser has no tab to close.") }
            // The Steps row names it as its tab showed it: the person never sees t2.
            let shown = title(id, record.name)
            closeTab(record, by: .agent)
            let agent = groups[id]?.agent ?? ""
            let text = "Closed \(record.name). " + (agent.isEmpty ? "The browser has no tab now: open a page with \(say.tool(.open))." : "Your tab is \(agent) now.")
            return Outcome(text, step: "Closed \(Self.quoted(shown))", record: groups[id]?.agentRecord)
        default:
            guard let group = groups[id], !group.order.isEmpty else {
                return Outcome("The browser has no tab yet. Open a page with \(say.tool(.open)).")
            }
            return Outcome(tabList(group, say))
        }
    }
    /// The tabs, one per line, with their pages between the untrusted markers.
    func tabList(_ group: BrowserTabGroup, _ say: Speech) -> String {
        let count = group.order.count
        let lines = group.order.map { record -> String in
            let page = record.page
            var line = "- \(record.name) "
            if let url = page.url {
                line += Self.quoted(page.title.isEmpty ? "(untitled)" : page.title, 60) + " " + Self.clip(Self.display(url), 80)
            } else {
                line += "(no page)"
            }
            var marks: [String] = []
            if record.name == group.front && shown.contains(record.chat) { marks.append("beside the chat") }
            if record.name == group.agent { marks.append("yours") }
            if question(record) != nil { marks.append("asks the person about a site") }
            return line + (marks.isEmpty ? "" : " · " + marks.joined(separator: ", "))
        }
        return "\(count) tab\(count == 1 ? "" : "s"), at most \(Self.mostTabs):\n"
            + BrowserPolicy.untrusted(lines.joined(separator: "\n"), source: "tabs")
            + "\nCommands go to your tab unless you give tab, or a ref from another tab."
    }
}
