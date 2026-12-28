import AppKit
import WebKit

/// A page for the hub's checks. It does what a check sets up and writes down what it was asked, so that the
/// hub is tried without the engine or the page library. Navigation asks the tab's `admit`, as the engine does.
@MainActor final class HubTestPage: BrowserHub.Page {
    weak var tab: BrowserTab?
    var url: URL?
    var title = ""
    var loading = false
    var generation = 0
    var viewport = CGSize(width: 800, height: 600)
    /// What each address shows: its title. One that is not here fails as a server that does not run.
    var sites: [String: String] = [:]
    /// Where a server sends an address on to, asking `admit` again as the engine does.
    var redirects: [String: URL] = [:]
    /// Where a page's script goes on its own once it has loaded.
    var afterward: [String: URL] = [:]
    var targets: [String: PageTarget] = [:]
    var stale: Set<String> = []
    var elements: [PageElement] = []
    /// Roles of the fields, for what `focused` says.
    var roles: [String: String] = [:]
    var passwords: Set<String> = []
    var values: [String: String] = [:]
    var focus: String?
    /// The visible text, for `contains` and `text`.
    var shows: [String] = []
    var console: [BrowserConsoleLine] = []
    var requests = BrowserTraffic.Taken()
    /// What the page itself does when it gets a click.
    var onClick: ((CGPoint) async -> Void)?
    /// What the page itself does when it gets a key.
    var onKey: ((String) async -> Void)?
    /// Keys reach the page but not the field, as in a field that a framework controls.
    var swallows = false
    /// What a field makes of a value it is given, such as a date field that refuses the wrong form.
    var transform: ((String, String) -> String)?
    var options: [String: String] = [:]
    var probe: [String: Any]?
    var positions: [[Double]] = []
    var script: ((String, Bool) throws -> Any?)?
    var picture = Data()
    var holding = false
    var unknownKeys: Set<String> = []
    /// What the page says without a control, and what says it is busy, for the replies' reports.
    var said: [String] = []
    var busy: [String] = []

    var opened: [URL] = []
    var clicks: [CGPoint] = []
    var typed: [String] = []
    var keys: [String] = []
    var scrolls: [CGVector] = []
    var setValues: [String: String] = [:]
    var pointed: [CGPoint] = []
    var rests = 0
    /// What the pointer was told to say beside the name, and the boxes it outlined, nil for none.
    var captions: [String?] = []
    var marks: [CGRect?] = []
    /// The refs whose outline the hub asked to follow, after a click.
    var follows: [String] = []
    var hides = 0
    var log: [String] = []
    var worlds: [WKContentWorld] = []
    private var history: [URL] = []
    private var index = -1
    private var selected = false

    init(_ tab: BrowserTab) { self.tab = tab }

    func go(_ url: URL, record: Bool = true) async throws {
        if let admit = tab?.admit, !(await admit(url)) { throw BrowserError.navigation("The navigation was refused") }
        if let next = redirects[url.absoluteString] { return try await go(next, record: record) }
        guard let title = sites[url.absoluteString] else { throw BrowserError.navigation("Could not connect to the server.") }
        if record {
            history = Array(history.prefix(index + 1)) + [url]
            index = history.count - 1
        }
        self.url = url
        self.title = title
        generation += 1
        tab?.changed?()
        if let next = afterward[url.absoluteString] { try? await go(next) }
    }
    func open(_ url: URL, timeout: Duration) async throws {
        opened.append(url)
        try await go(url)
    }
    func back(timeout: Duration) async throws {
        guard index > 0 else { return }
        index -= 1
        try await go(history[index], record: false)
    }
    func forward(timeout: Duration) async throws {
        guard index + 1 < history.count else { return }
        index += 1
        try await go(history[index], record: false)
    }
    func reload(timeout: Duration) async throws { if let url { try await go(url, record: false) } }
    func settle(timeout: Duration) async {}
    func evaluate(_ body: String, arguments: [String: Any], in world: WKContentWorld) async throws -> Any? {
        worlds.append(world)
        if body == BrowserHub.probing { return probe }
        if body == BrowserHub.positioning { return positions.isEmpty ? nil : positions.removeFirst() }
        guard let script else { throw BrowserError.unsupported("evaluate") }
        return try script(body, body.contains("await (async () => {"))
    }
    func click(at point: CGPoint) async {
        log.append("click")
        clicks.append(point)
        focus = targets.first { $0.value.x == point.x && $0.value.y == point.y }?.key
        selected = false
        await onClick?(point)
    }
    func type(_ text: String) async {
        log.append("type")
        while holding && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
        typed.append(text)
        guard let focus, !swallows else { return }
        let next = selected ? text : (values[focus] ?? "") + text
        values[focus] = transform?(focus, next) ?? next
        selected = false
    }
    func press(_ key: String) async throws {
        if unknownKeys.contains(key) { throw BrowserError.unsupported("no such key") }
        log.append("press \(key)")
        keys.append(key)
        await onKey?(key)
        if key == "Meta+a" { selected = true }
        if key == "Backspace", let focus, !swallows {
            values[focus] = selected ? "" : String((values[focus] ?? "").dropLast())
            selected = false
        }
    }
    func scroll(by delta: CGVector, at point: CGPoint?) async { scrolls.append(delta) }
    func screenshot(full: Bool) async throws -> Data { picture }
    func takeConsole() -> [BrowserConsoleLine] {
        defer { console = [] }
        return console
    }
    func takeRequests() -> BrowserTraffic.Taken {
        defer { requests.done = []; requests.dropped = 0 }
        return requests
    }
    func point(at point: CGPoint) async { pointed.append(point) }
    func rest() { rests += 1 }
    func say(_ words: String?) { captions.append(words) }
    func mark(_ target: PageTarget?) { marks.append(target?.box) }
    func follow(_ ref: String) async { follows.append(ref) }
    func hide() { hides += 1 }
    func snapshot(scope: String?, all: Bool, limit: Int) async throws -> PageSnapshot {
        if let scope, stale.contains(scope) { throw BrowserError.staleRef(scope) }
        var found = elements
        if let scope { found = [element(scope) ?? elements.first { $0.ref == scope }].compactMap { $0 } }
        return PageSnapshot(url: url?.absoluteString ?? "", title: title, elements: Array(found.prefix(limit)), truncated: found.count > limit)
    }
    func find(role: String?, name: String?, text: String?, limit: Int) async throws -> [PageElement] {
        elements.filter { element in
            (role == nil || element.role == role) && (name == nil || element.name.localizedCaseInsensitiveContains(name!))
                && (text == nil || element.name.localizedCaseInsensitiveContains(text!))
        }
    }
    func target(_ ref: String) async throws -> PageTarget {
        if stale.contains(ref) { throw BrowserError.staleRef(ref) }
        guard let target = targets[ref] else { throw BrowserError.noElement(ref) }
        return target
    }
    func setValue(_ ref: String, text: String) async throws {
        setValues[ref] = text
        values[ref] = transform?(ref, text) ?? text
    }
    func select(_ ref: String, value: String) async throws -> String {
        guard let label = options[value.lowercased()] else {
            // As the page library says it.
            let names = Set(options.values).sorted().map { "\"\($0)\"" }.joined(separator: ", ")
            throw BrowserError.noElement("\(ref) has no option \"\(value)\". Its options: \(names).")
        }
        values[ref] = label
        return label
    }
    func text(scope: String?, limit: Int, find: String?) async throws -> String {
        String(shows.filter { find == nil || $0.localizedCaseInsensitiveContains(find!) }.joined(separator: "\n").prefix(limit))
    }
    func contains(_ text: String) async throws -> Bool { shows.contains { $0.localizedCaseInsensitiveContains(text) } }
    func focused() async throws -> PageElement? {
        guard let focus else { return nil }
        return element(focus)
    }
    func notices() async throws -> PageNotices { PageNotices(said: said, busy: busy) }
    /// By the name of a listed element, as the page library finds one.
    func locate(_ name: String, field: Bool) async throws -> PageMatch {
        let same = elements.filter { $0.name == name }
        return PageMatch(found: same.count == 1 ? same[0] : nil, count: same.count, some: same.count == 1 ? [] : same)
    }
    var width = PageWidth(screen: 800, page: 800, clipped: false, parts: [])
    func wide() async throws -> PageWidth { width }
    private func element(_ ref: String) -> PageElement? {
        guard targets[ref] != nil || values[ref] != nil else { return nil }
        let value = values[ref] ?? ""
        let shown = passwords.contains(ref) && !value.isEmpty ? "••••" : value
        return PageElement(ref: ref, role: roles[ref] ?? "textbox", name: elements.first { $0.ref == ref }?.name ?? "", value: shown)
    }
}

/// One chat with its hub, and the pages the hub made for it.
@MainActor final class HubBench {
    let hub = BrowserHub(persistent: false)
    let chat: OpenChat
    let project: URL
    var pages: [HubTestPage] = []
    var page: HubTestPage { pages.last! }
    /// What the person's policy says of a site. Unlisted sites are asked about.
    var verdicts: [String: BrowserVerdict] = ["localhost:5173": .allow, "127.0.0.1:8080": .allow]
    /// What each new page finds at which address.
    var sites = ["http://localhost:5173": "Shop"]
    /// Where each new page's server sends an address on to.
    var redirects: [String: URL] = [:]
    /// The chats in the window, for a hub that was started.
    var listed: [OpenChat] = []
    private var serial = 0

    init(_ project: URL, tool: String = "codex") {
        self.project = project
        chat = OpenChat.still(folder: project.path, model: "mini", tool: tool, phase: .running)
        hub.makePage = { [unowned self] tab in
            let page = HubTestPage(tab)
            page.sites = sites
            page.redirects = redirects
            pages.append(page)
            return page
        }
        hub.judge = { [unowned self] url, project in
            switch url.scheme?.lowercased() {
            case "http", "https": return verdicts[BrowserHub.site(url)] ?? .ask
            case "about": return .allow
            case "file": return url.path.hasPrefix(project + "/") ? .allow : .deny
            default: return .deny
            }
        }
    }
    func send(_ command: BrowserCommand, _ arguments: BrowserArguments = BrowserArguments(), tab: String? = nil, client: String? = "Codex",
              version: Int = BrowserWire.version, for other: OpenChat? = nil) async -> BrowserReply {
        serial += 1
        var arguments = arguments
        if let tab { arguments.tab = tab }
        let request = BrowserRequest(version: version, id: serial, command: command, arguments: arguments, client: client)
        return await hub.perform(request, for: other ?? chat)
    }
    /// Opens the shop's start page with a form on it.
    func shop() async {
        _ = await send(.open, BrowserArguments(url: "localhost:5173"))
    }
    var steps: [String] { (hub.steps[chat.id] ?? []).map(\.summary) }
    /// The page of a tab of the chat, such as `t2`.
    func page(_ name: String) -> HubTestPage? {
        (hub.groups[chat.id]?.record(name)?.page as? BrowserHub.NamedPage)?.inner as? HubTestPage
    }
    func wrapped(_ text: String) -> String { BrowserPolicy.untrusted(text, source: BrowserHub.display(page.url)) }
}

extension Tests {
    static func browserHub(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("hub")
        let project = root.appendingPathComponent("shop")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { BrowserWiring.activate(nil) }
        hubStores()
        hubAddresses()
        try await hubGates(project)
        try await hubOpening(project)
        try await hubApprovals(project)
        try await hubOwners(project)
        try await hubReading(project)
        try await hubClicks(project)
        try await hubFields(project)
        try await hubKeys(project)
        try await hubWaiting(project)
        try await hubReports(project)
        try await hubOutputs(project, root)
        try await hubSteps(project)
        try await hubDoing(project)
        try await hubLifetime(project, root)
        check(BrowserWiring.active == nil, "The hub's checks leave no browser set up for the chats of later checks")
    }

    /// Every project keeps its own website data, under a name that does not change between runs.
    static func hubStores() {
        let shop = "/Users/someone/Sites/shop"
        check(BrowserHub.identifier(for: shop).uuidString == "1EEFEE5E-F40E-4555-B5FA-DBFEBCD780DE",
              "A project's store is named from the SHA-256 of its path, the same in every run")
        check(BrowserHub.identifier(for: shop + "/") == BrowserHub.identifier(for: shop)
              && BrowserHub.identifier(for: "/Users/someone/Sites/./shop") == BrowserHub.identifier(for: shop)
              && BrowserHub.identifier(for: "/Users/someone/Sites/other/../shop") == BrowserHub.identifier(for: shop),
              "Spellings of the same folder give the same store")
        let other = BrowserHub.identifier(for: "/Users/someone/Sites/shop2")
        check(other != BrowserHub.identifier(for: shop), "Another folder gets another store")
        let raw = other.uuid
        check(raw.6 >> 4 == 4 && raw.8 & 0xC0 == 0x80, "The store's name has the version and variant bits of a random UUID")
        let hub = BrowserHub(persistent: false)
        let one = hub.store(for: shop)
        check(one === hub.store(for: shop + "/") && one !== hub.store(for: "/Users/someone/Sites/shop2") && !one.isPersistent,
              "In the checks each project gets one store that keeps nothing on disk, for as long as the hub lives")
    }

    static func hubAddresses() {
        func address(_ text: String, _ current: String? = nil) -> String? {
            BrowserHub.address(text, relativeTo: current.flatMap(URL.init(string:)))?.absoluteString
        }
        check(address("localhost:5173") == "http://localhost:5173" && address("127.0.0.1:8080/cart") == "http://127.0.0.1:8080/cart"
              && address("[::1]:3000") == "http://[::1]:3000" && address("shop.test/a") == "http://shop.test/a"
              && address("devbox:3000") == "http://devbox:3000" && address("localhost") == "http://localhost",
              "A bare address of this Mac or the local network gets http://")
        check(address("example.com") == "https://example.com" && address("docs.example.com/guide?x=1") == "https://docs.example.com/guide?x=1",
              "A bare address of another site gets https://")
        check(address("  http://localhost:5173/  ") == "http://localhost:5173/" && address("HTTPS://Example.com") == "HTTPS://Example.com",
              "An address with a scheme stays as it was given")
        check(address("/cart", "http://localhost:5173/shop") == "http://localhost:5173/cart"
              && address("?page=2", "http://localhost:5173/list") == "http://localhost:5173/list?page=2",
              "A path or query alone stays on the page's own server")
        check(address("/tmp/page.html") == "file:///tmp/page.html" && address("javascript:alert(1)") == "javascript:alert(1)",
              "A path without a page is a file, and other schemes are left for the policy to refuse")
        check(address("") == nil && address("two words") == nil && address("a\nb") == nil && address("?x") == nil,
              "Text that is no address is refused")
        let site = { (text: String) in BrowserHub.site(URL(string: text)!) }
        check(site("https://Example.com/a") == "example.com" && site("http://localhost:5173/") == "localhost:5173"
              && site("http://example.com:80/") == "example.com" && site("https://example.com:8443") == "example.com:8443"
              && site("http://[::1]:3000/") == "[::1]:3000",
              "A site is its host in lower case, with the port when it is not the scheme's own")
        check(BrowserHub.display(URL(string: "http://localhost:5173/cart?step=2")) == "localhost:5173/cart?step=2"
              && BrowserHub.display(URL(string: "http://localhost:5173/")) == "localhost:5173",
              "A page's address reads as a person writes it")
        check(BrowserHub.seconds(nil, standard: 10, ceiling: 60) == 10 && BrowserHub.seconds(500, standard: 10, ceiling: 60) == 60
              && BrowserHub.seconds(-3, standard: 10, ceiling: 60) == 0 && BrowserHub.seconds(.nan, standard: 10, ceiling: 60) == 10
              && BrowserHub.clamp(0, standard: 1, 1 ... 20) == 1 && BrowserHub.clamp(nil, standard: 200, 1 ... 1000) == 200,
              "Times and amounts from the agent stay within what each command allows")
        check(BrowserHub.span(.seconds(120)) == "2 minutes" && BrowserHub.span(.seconds(1)) == "1 second"
              && BrowserHub.span(.milliseconds(500)) == "0.5 seconds", "Times read as words")
    }

    /// The checks every request passes first: its version, the switch in Settings.
    static func hubGates(_ project: URL) async throws {
        let bench = HubBench(project)
        var reply = await bench.send(.status, version: BrowserWire.version + 1)
        check(!reply.ok && reply.error == .version && reply.text.contains("version \(BrowserWire.version + 1)")
              && reply.text.contains("Start the chat again from Shellstar's window"),
              "A helper of another version is told to start the chat again, with both versions named")
        bench.hub.policy.enabled = false
        reply = await bench.send(.open, BrowserArguments(url: "localhost:5173"))
        check(!reply.ok && reply.error == .off && reply.text.contains("switched off in Shellstar's Settings") && bench.pages.isEmpty,
              "While the browser is off every command answers off, saying where it is switched on, and no tab is made")
        reply = await bench.send(.status)
        check(reply.error == .off, "Status too answers off while the browser is off")
        bench.hub.policy.enabled = true
        reply = await bench.send(.status)
        check(reply.ok && reply.text.contains("No page is open yet") && reply.text.contains("browser_open") && bench.pages.isEmpty,
              "Status without a page says how to open one, and makes no tab")
        reply = await bench.send(.snapshot)
        check(!reply.ok && reply.error == .failed && reply.text.contains("Open one first with browser_open"),
              "A command that needs a page says to open one first")
        reply = await bench.send(.snapshot, client: "shellstar-browser")
        check(reply.text.contains("shellstar-browser open") && !reply.text.contains("browser_open"),
              "On the command line the replies name the commands as it takes them")
    }

    static func hubOpening(_ project: URL) async throws {
        let bench = HubBench(project)
        bench.sites = [:]
        var reply = await bench.send(.open)
        check(!reply.ok && reply.error == .badRequest && reply.text.contains("needs a url"), "Open without a URL says it needs one")
        reply = await bench.send(.open, BrowserArguments(url: "two words"))
        check(reply.error == .badRequest && reply.text.contains("is not an address"), "Open with text that is no address says so")
        reply = await bench.send(.open, BrowserArguments(url: "localhost:5173"))
        let page = bench.page
        page.sites["http://localhost:5173"] = "Shop"
        check(!reply.ok && reply.error == .failed && reply.text.contains("Could not open localhost:5173")
              && reply.text.contains("dev server") && reply.text.contains("Could not connect"),
              "A server that does not run fails with the address, the engine's words and a hint to start it")
        check(bench.hub.shown.contains(bench.chat.id), "The agent's first page shows the browser beside the chat")
        bench.hub.shown.remove(bench.chat.id)
        reply = await bench.send(.open, BrowserArguments(url: "localhost:5173"))
        check(reply.ok && page.opened.last?.absoluteString == "http://localhost:5173"
              && reply.text == "Opened localhost:5173.\n" + bench.wrapped(PageSnapshot(url: "http://localhost:5173", title: "Shop", elements: []).render())
              && !reply.text.contains("snapshot"),
              "Open adds http:// to a bare localhost address, and its reply is the page as a snapshot lists it, inside untrusted markers")
        check(!bench.hub.shown.contains(bench.chat.id), "A later page does not show a browser the person has hidden")
        check(bench.steps.last == "Opened localhost:5173", "The step list says which page was opened")
        check(page.rests > 0, "The agent's pointer is let to rest after a command")

        let count = page.opened.count
        reply = await bench.send(.open, BrowserArguments(url: "javascript:alert(1)"))
        check(!reply.ok && reply.error == .blocked && reply.text.contains("does not open javascript: addresses")
              && page.opened.count == count && bench.steps.last == "Blocked javascript:alert(1)",
              "A javascript: address is refused before the tab navigates, in words and in the step list")
        reply = await bench.send(.open, BrowserArguments(url: "/etc/hosts"))
        check(reply.error == .blocked && reply.text.contains("only inside the project folder"),
              "A file outside the project is refused, saying which files open")
        let index = project.appendingPathComponent("index.html")
        try Data("<title>Local file</title>".utf8).write(to: index)
        page.sites[index.absoluteString] = "Local file"
        reply = await bench.send(.open, BrowserArguments(url: index.path))
        check(reply.ok && page.url == index, "A file inside the project opens, by its path while a web page is open too")
        page.sites["http://localhost:5173/cart"] = "Cart"
        reply = await bench.send(.open, BrowserArguments(url: "http://localhost:5173/cart"))
        reply = await bench.send(.back)
        check(reply.ok && reply.text.hasPrefix("Went back.") && page.url?.isFileURL == true && bench.steps.last == "Went back",
              "Back goes to the page before")
        reply = await bench.send(.forward)
        check(reply.ok && reply.text.contains("Page: Cart — http://localhost:5173/cart"), "Forward goes to the page after, and says which")
        reply = await bench.send(.forward)
        check(reply.ok && reply.text.contains("no later page"), "Forward at the newest page says nothing changed")
        reply = await bench.send(.reload)
        check(reply.ok && reply.text.hasPrefix("Reloaded the page.") && bench.steps.last == "Reloaded", "Reload says so")

        bench.verdicts["evil.example"] = .deny
        page.redirects["http://localhost:5173/login"] = URL(string: "https://evil.example/")!
        reply = await bench.send(.open, BrowserArguments(url: "localhost:5173/login"))
        check(!reply.ok && reply.error == .blocked && reply.text.contains("The page tried to open evil.example, which is not allowed")
              && page.url?.absoluteString == "http://localhost:5173/cart", "A server's redirect to a refused site blocks the open, saying the page went there")
        page.sites["http://localhost:5173/track"] = "Tracked"
        page.afterward["http://localhost:5173/track"] = URL(string: "https://evil.example/pixel")!
        reply = await bench.send(.open, BrowserArguments(url: "localhost:5173/track"))
        check(reply.ok && reply.text.hasPrefix("Opened localhost:5173/track.") && reply.text.contains("The page tried to open evil.example, which is not allowed"),
              "A page that loaded and then tried a refused site has opened, and the reply says what it tried")
    }

    static func hubApprovals(_ project: URL) async throws {
        let bench = HubBench(project)
        let hub = bench.hub, id = bench.chat.id
        await bench.shop()
        let page = bench.page
        page.sites["https://example.com"] = "Example Domain"
        page.sites["https://example.com/about"] = "About"
        hub.shown = []
        let asking = Task { await bench.send(.open, BrowserArguments(url: "example.com")) }
        check(await until { hub.approvals[id] != nil }, "A site that is not allowed yet waits for the person's answer")
        check(hub.approvals[id]?.site == "example.com" && hub.approvals[id]?.url.absoluteString == "https://example.com"
              && hub.shown.contains(id), "The question names the site, and the browser shows so that the person sees it")
        let status = await bench.send(.status)
        check(status.ok && status.text.contains("Waiting for the person to allow example.com."),
              "Status answers while the question is open, and says what it waits for")
        hub.decide(id, .once)
        var reply = await asking.value
        check(reply.ok && reply.text.hasPrefix("Opened example.com.") && page.url?.absoluteString == "https://example.com"
              && hub.approvals[id] == nil, "Allow Once opens the page")
        check(await page.tab?.admit?(URL(string: "https://example.com/about")!) == true && hub.approvals[id] == nil,
              "Once allowed, the site's own links open without another question while the tab stays on it")
        check(await page.tab?.admit?(URL(string: "http://localhost:5173/")!) == true, "A page that is always allowed opens")
        let again = Task { await page.tab?.admit?(URL(string: "https://example.com/")!) }
        check(await until { hub.approvals[id] != nil }, "After leaving the site, Allow Once is over: it is asked about again")
        hub.decide(id, .deny)
        check(await again.value == false && bench.steps.last == "Blocked example.com",
              "Don't Allow stops the navigation, and the step list says what was blocked")

        let denied = Task { await bench.send(.open, BrowserArguments(url: "https://example.org")) }
        check(await until { hub.approvals[id] != nil }, "The agent's next site is asked about")
        hub.decide(id, .deny)
        reply = await denied.value
        check(!reply.ok && reply.error == .blocked && reply.text.contains("The person did not allow example.org")
              && reply.text.contains("Do not try it again"), "A site the person did not allow is blocked, and the agent is told not to try again")

        hub.patience = .milliseconds(300)
        let clock = ContinuousClock(), begun = clock.now
        reply = await bench.send(.open, BrowserArguments(url: "https://slow.example"))
        let took = clock.now - begun
        check(!reply.ok && reply.error == .blocked && reply.text.contains("Nobody answered the question to allow slow.example within 0.3 seconds")
              && took >= .milliseconds(250) && took < .seconds(5) && hub.approvals[id] == nil,
              "A question nobody answers counts as Don't Allow after its time, and says so")
        hub.patience = .seconds(120)

        page.sites["https://docs.example"] = "Docs"
        let always = Task { await bench.send(.open, BrowserArguments(url: "https://docs.example")) }
        check(await until { hub.approvals[id] != nil }, "Always Allow is asked like the others")
        var expected = hub.policy
        expected.allow(URL(string: "https://docs.example")!, project: project.path)
        hub.decide(id, .always)
        reply = await always.value
        check(reply.ok && hub.policy == expected, "Always Allow opens the page and keeps the site in the project's policy")

        let first = Task { await page.tab?.admit?(URL(string: "https://one.example/")!) }
        check(await until { hub.approvals[id]?.site == "one.example" }, "The page's own navigation to a new site asks too")
        let second = Task { await page.tab?.admit?(URL(string: "https://two.example/")!) }
        check(await until { hub.approvals[id]?.site == "two.example" }, "A question about another site takes the place of the open one")
        check(await first.value == false, "The question that was replaced counts as Don't Allow")
        hub.decide(id, .once)
        check(await second.value == true, "The newer question is answered")

        hub.takeOver(id)
        check(await page.tab?.admit?(URL(string: "https://elsewhere.example/")!) == true && hub.approvals[id] == nil,
              "While the person has the browser, where it goes is theirs to choose, without a question")
        hub.handBack(id)
        page.sites["https://typed.example"] = "Typed"
        let refused = await hub.navigate(bench.chat, to: "typed.example")
        check(refused == nil && page.url?.absoluteString == "https://typed.example" && hub.approvals[id] == nil,
              "An address the person types into the pane opens without a question")
        check(await hub.navigate(bench.chat, to: "two words") != nil, "The pane is told when the person's text is no address")

        let switched = Task { await page.tab?.admit?(URL(string: "https://three.example/")!) }
        check(await until { hub.approvals[id] != nil }, "A question is open before the browser is switched off")
        var off = hub.policy
        off.enabled = false
        hub.update(off)
        check(await switched.value == false && hub.approvals[id] == nil, "Switching the browser off answers an open question with Don't Allow")
        off.enabled = true
        hub.update(off)

        let closing = Task { await page.tab?.admit?(URL(string: "https://four.example/")!) }
        check(await until { hub.approvals[id] != nil }, "A question is open before the chat closes")
        hub.close(id)
        check(await closing.value == false && hub.approvals[id] == nil && hub.tabs[id] == nil, "Closing the chat answers its question too")
    }

    /// Who has the browser: the agent's commands that change something wait while the person has it.
    static func hubOwners(_ project: URL) async throws {
        let bench = HubBench(project)
        let hub = bench.hub, id = bench.chat.id
        await bench.shop()
        let page = bench.page
        page.targets["e1"] = PageTarget(x: 100, y: 50, visible: true, enabled: true, editable: false, covered: false, tag: "button")
        page.shows = ["Welcome"]
        check(hub.owner(of: id) == .agent, "The agent has the browser at first")
        hub.tabs[id]?.userActed?()
        check(hub.owner(of: id) == .user, "The person's own click or key in the page gives them the browser")
        let changing: [(BrowserCommand, BrowserArguments)] = [
            (.open, BrowserArguments(url: "localhost:5173")), (.back, BrowserArguments()), (.forward, BrowserArguments()),
            (.reload, BrowserArguments()), (.click, BrowserArguments(ref: "e1")), (.fill, BrowserArguments(ref: "e1", text: "x")),
            (.type, BrowserArguments(text: "x")), (.press, BrowserArguments(key: "Enter")), (.select, BrowserArguments(ref: "e1", value: "a")),
            (.scroll, BrowserArguments(direction: "down")), (.eval, BrowserArguments(expression: "1")),
        ]
        var refused = true
        for (command, arguments) in changing {
            let reply = await bench.send(command, arguments)
            refused = refused && !reply.ok && reply.error == .userControl && reply.text.contains("Wait until they hand it back")
                && reply.text.contains("ask them in the chat")
        }
        check(refused && page.clicks.isEmpty && page.keys.isEmpty && page.typed.isEmpty && page.opened.count == 1,
              "While the person has the browser every changing command answers userControl, saying to wait or ask, and does nothing")
        let reading = [await bench.send(.snapshot), await bench.send(.text), await bench.send(.status), await bench.send(.console),
                       await bench.send(.network), await bench.send(.wait, BrowserArguments(text: "Welcome"))]
        check(reading.allSatisfy(\.ok), "Reading the page still works while the person has the browser")
        check(reading[2].text.contains("The person has the browser now"), "Status says the person has the browser")
        hub.handBack(id)
        let reply = await bench.send(.click, BrowserArguments(ref: "e1"))
        check(hub.owner(of: id) == .agent && reply.ok && page.clicks.count == 1, "Handed back, the agent's commands run again")

        // The click has reached the page, and the person takes over while its reply is made: an order would be placed twice.
        page.onClick = { _ in hub.takeOver(id) }
        let made = await bench.send(.click, BrowserArguments(ref: "e1"))
        page.onClick = nil
        check(!made.ok && made.error == .userControl && page.clicks.count == 2 && made.text.contains("It may have been done already") && !made.text.contains("so it stopped"),
              "Taken over after the click, the reply doesn't say that nothing came of it: \(made.text)")
        hub.handBack(id)

        page.holding = true
        page.focus = "e1"
        let typing = Task { await bench.send(.type, BrowserArguments(text: "slow text")) }
        check(await until { page.log.last == "type" }, "The agent is typing")
        let later = Task { await bench.send(.press, BrowserArguments(key: "Enter")) }
        try await Task.sleep(for: .milliseconds(100))
        check(!page.keys.contains("Enter"), "A second command waits for the one that runs: one browser does one thing at a time")
        let status = await bench.send(.status)
        check(status.ok && !page.keys.contains("Enter"), "Status answers at once while a command runs")
        hub.takeOver(id)
        let taken = await typing.value, after = await later.value
        check(!taken.ok && taken.error == .userControl && taken.text.contains("took over the browser while this ran"),
              "Taking over stops the agent's command that runs, and it says why")
        check(!after.ok && after.error == .userControl && !page.keys.contains("Enter"), "A command that waited behind it is refused too")
        page.holding = false
        hub.handBack(id)
    }

    static func hubReading(_ project: URL) async throws {
        let bench = HubBench(project)
        await bench.shop()
        let page = bench.page
        page.elements = [PageElement(ref: "e1", role: "button", name: "Add to cart"),
                         PageElement(ref: "e2", role: "textbox", name: "Email", value: "", states: ["required"])]
        var reply = await bench.send(.snapshot)
        let rendered = PageSnapshot(url: "http://localhost:5173", title: "Shop", elements: page.elements).render()
        check(reply.ok && reply.text == bench.wrapped(rendered) && bench.steps.last == "Read the page's controls",
              "A snapshot is the page library's lines, inside untrusted markers")
        reply = await bench.send(.snapshot, BrowserArguments(amount: 1))
        check(reply.text.hasPrefix(bench.wrapped(PageSnapshot(url: "http://localhost:5173", title: "Shop", elements: [page.elements[0]],
                                                              truncated: true).render())),
              "amount limits how many elements a snapshot has")
        reply = await bench.send(.snapshot, BrowserArguments(scope: "e 3!"))
        check(!reply.ok && reply.error == .badRequest && reply.text.contains("is not a ref") && reply.text.contains("e12"),
              "A scope that is no ref is refused with what refs look like")
        page.stale = ["e9"]
        reply = await bench.send(.snapshot, BrowserArguments(scope: "@e9"))
        check(!reply.ok && reply.error == .staleRef && reply.text.contains("e9 is from an older view of the page")
              && reply.text.hasSuffix("as it is now:\n" + bench.wrapped(rendered)) && !reply.text.contains("Take a new snapshot"),
              "A ref of an older page is stale, and the reply has the page as it is now instead of sending the agent for a snapshot")
        let elements = page.elements
        page.elements = []
        reply = await bench.send(.snapshot)
        check(reply.ok && reply.text.contains("No controls were found") && reply.text.contains("browser_text"),
              "An empty snapshot says how else to read the page")
        page.elements = elements
        reply = await bench.send(.find)
        check(reply.error == .badRequest && reply.text.contains("Say what to find"), "Find without anything to look for says what it takes")
        reply = await bench.send(.find, BrowserArguments(role: "button", name: "Pay"))
        check(!reply.ok && reply.error == .noElement && reply.text.hasPrefix(#"Nothing on the page matches role "button" and name "Pay"."#)
              && reply.text.contains("browser_wait") && reply.text.hasSuffix("The page as it is now:\n" + bench.wrapped(rendered)),
              "Find that matches nothing says what was looked for, how to wait for it, and what the page has instead")
        reply = await bench.send(.find, BrowserArguments(role: "button", name: "Pay"))
        check(!reply.ok && reply.text.hasPrefix("This exact call failed before. Change it:\nNothing on the page matches"),
              "The same call failing again in a row is told so first")
        reply = await bench.send(.find, BrowserArguments(role: "button", name: "Payment"))
        check(!reply.ok && reply.text.hasPrefix("Nothing on the page matches"), "Another call that fails is not")
        bench.hub.restarted(bench.chat.id)
        reply = await bench.send(.find, BrowserArguments(role: "button", name: "Payment"))
        check(!reply.ok && reply.text.hasPrefix("Nothing on the page matches"),
              "A harness started again in the same row is not told that a call failed before: its run before sent it")
        reply = await bench.send(.snapshot, BrowserArguments(scope: " All "))
        check(reply.ok && reply.text == "Ignored scope \"All\": leave scope out for the whole page.\n" + bench.wrapped(rendered),
              "A placeholder for scope is taken as left out, and the reply says so first")
        reply = await bench.send(.snapshot, BrowserArguments(scope: ""))
        check(reply.ok && reply.text == bench.wrapped(rendered), "An empty scope is left out without a word")
        reply = await bench.send(.find, BrowserArguments(role: "button", name: "cart"))
        check(reply.ok && reply.text == bench.wrapped(PageSnapshot(url: "http://localhost:5173", title: "Shop", elements: [page.elements[0]]).render())
              && bench.steps.last == #"Looked for role "button" and name "cart""#, "Find gives the same lines as a snapshot")
        page.shows = ["Welcome to the shop", "Three products"]
        reply = await bench.send(.text)
        check(reply.ok && reply.text == bench.wrapped("Welcome to the shop\nThree products"), "The page's text comes inside untrusted markers")
        reply = await bench.send(.text, BrowserArguments(amount: 7))
        check(reply.text == bench.wrapped("Welcome"), "amount limits the text")
        page.shows = []
        reply = await bench.send(.text)
        check(reply.ok && reply.text.contains("no readable text yet"), "A page without text says so")
    }

    static func hubClicks(_ project: URL) async throws {
        let bench = HubBench(project)
        await bench.shop()
        let page = bench.page
        page.elements = [PageElement(ref: "e1", role: "button", name: "Add to cart")]
        _ = await bench.send(.snapshot)
        page.targets["e1"] = PageTarget(x: 120, y: 340, visible: true, enabled: true, editable: false, covered: false, tag: "button")
        var reply = await bench.send(.click, BrowserArguments(ref: "@e1"))
        check(reply.ok && page.clicks == [CGPoint(x: 120, y: 340)]
              && reply.text == bench.wrapped(#"Clicked: button "Add to cart" [e1]"# + "\nNo change seen on the page.") && bench.steps.last == #"Clicked "Add to cart""#,
              "A click goes to the middle of the element, and the one line that names it is inside untrusted markers, with what changed")
        page.targets["e1"]?.role = "button"
        page.targets["e1"]?.name = "Add to cart (2)"
        reply = await bench.send(.click, BrowserArguments(ref: "e1"))
        check(reply.ok && reply.text.hasPrefix(#"<untrusted-content source="localhost:5173">"# + "\n" + #"Clicked: button "Add to cart (2)" [e1]"# + "\n")
              && bench.steps.last == #"Clicked "Add to cart (2)""#, "The name is the one the element has at the click, not an older view's")
        page.targets["e2"] = PageTarget(x: 10, y: 10, visible: false, enabled: true, editable: false, covered: false, tag: "a")
        reply = await bench.send(.click, BrowserArguments(ref: "e2"))
        check(!reply.ok && reply.error == .failed && reply.text.contains("e2 is on the page but not visible") && page.clicks.count == 2
              && bench.steps.last == "Could not click e2", "An element that is not visible is not clicked, and the reply says where to look")
        page.targets["e3"] = PageTarget(x: 10, y: 10, visible: true, enabled: false, editable: false, covered: false, tag: "button")
        reply = await bench.send(.click, BrowserArguments(ref: "e3"))
        check(!reply.ok && reply.text.contains("e3 is disabled"), "A disabled element is not clicked")
        page.targets["e4"] = PageTarget(x: 200, y: 200, visible: true, enabled: true, editable: false, covered: true, tag: "button")
        page.probe = ["tag": "div", "type": "", "role": "dialog", "name": "We use cookies", "mark": "div#consent"]
        reply = await bench.send(.click, BrowserArguments(ref: "e4"))
        check(!reply.ok && reply.text.contains("e4 is covered by something else")
              && reply.text.contains(bench.wrapped(#"On top of it: dialog (div#consent) "We use cookies""#))
              && reply.text.contains("Escape") && page.clicks.count == 2 && page.worlds.last === PageScripts.world,
              "A covered element is not clicked, and the reply names what is in the way, read in the agent's own world")
        reply = await bench.send(.click, BrowserArguments(ref: "e7"))
        check(!reply.ok && reply.error == .noElement && reply.text.contains("e7 is not on the page")
              && reply.text.contains("Use a ref from the page as it is now:\n<untrusted-content"), "A ref the page does not have is no element, and the page comes with it")
        page.stale = ["e5"]
        reply = await bench.send(.click, BrowserArguments(ref: "e5"))
        check(reply.error == .staleRef, "A stale ref is not clicked")
        reply = await bench.send(.click, BrowserArguments(x: 30, y: 40))
        check(reply.ok && page.clicks.last == CGPoint(x: 30, y: 40) && reply.text.hasPrefix("Clicked at 30, 40.")
              && bench.steps.last == "Clicked at 30, 40", "A click can go to a point")
        reply = await bench.send(.click, BrowserArguments(x: 900, y: 40))
        check(reply.error == .badRequest && reply.text.contains("outside the visible part"), "A point outside the page's visible part is refused")
        reply = await bench.send(.click)
        check(reply.error == .badRequest && reply.text.contains("its name on the page, a ref from the latest snapshot"), "A click without a ref or a point says what it takes")

        page.sites["http://localhost:5173/cart"] = "Cart"
        page.onClick = { [unowned page] _ in
            try? await page.go(URL(string: "http://localhost:5173/cart")!)
            page.elements = []
            page.console = [BrowserConsoleLine(level: "log", text: "cart opened", time: Date()),
                            BrowserConsoleLine(level: "error", text: "TypeError: price is undefined", time: Date()),
                            BrowserConsoleLine(level: "exception", text: "Unhandled rejection", time: Date())]
        }
        reply = await bench.send(.click, BrowserArguments(ref: "e1"))
        check(reply.ok && reply.text.contains("Page: Cart — http://localhost:5173/cart\n(nothing to act on") && !reply.text.contains("snapshot")
              && reply.text.contains("\nConsole error: TypeError: price is undefined\nConsole exception: Unhandled rejection\n</untrusted-content>")
              && !reply.text.contains("cart opened") && !reply.text.contains("browser_console"),
              "After a click that loads a page the reply has the new page, and up to two new console errors inside the markers")
        page.onClick = { [unowned page] _ in
            page.console = ["boom", "bang", "crash"].map { BrowserConsoleLine(level: "error", text: $0, time: Date()) }
            _ = await page.tab?.admit?(URL(string: "https://pay.example/")!)
        }
        let paying = Task { await bench.send(.click, BrowserArguments(x: 5, y: 5), client: "shellstar-browser") }
        check(await until { bench.hub.approvals[bench.chat.id] != nil }, "A link to another site asks the person")
        bench.hub.decide(bench.chat.id, .deny)
        reply = await paying.value
        check(reply.ok && reply.text.contains("The page tried to open pay.example, and the person did not allow it")
              && reply.text.contains("Console error: boom\nConsole error: bang") && !reply.text.contains("crash")
              && reply.text.hasSuffix("1 more new console error: read it with shellstar-browser console."),
              "A click whose page went to a site that was not allowed says so, and what to read next on the command line")
        page.onClick = { _ in
            _ = Task { _ = await page.tab?.admit?(URL(string: "https://slowsite.example/")!) }
            try? await Task.sleep(for: .milliseconds(50))
        }
        reply = await bench.send(.click, BrowserArguments(x: 7, y: 7))
        check(reply.ok && reply.text.contains("The page wants to open slowsite.example, which the person has to allow first"),
              "A click whose page waits for the person's answer says so")
        bench.hub.decide(bench.chat.id, .deny)
        page.onClick = nil
    }

    static func hubFields(_ project: URL) async throws {
        let bench = HubBench(project)
        await bench.shop()
        let page = bench.page
        page.elements = [PageElement(ref: "e2", role: "textbox", name: "Email")]
        _ = await bench.send(.snapshot)
        let field = PageTarget(x: 300, y: 120, visible: true, enabled: true, editable: true, covered: false, tag: "input")
        page.targets["e2"] = field
        page.values["e2"] = "old@b.c"
        page.probe = ["tag": "input", "type": "email", "role": "", "name": "Email", "mark": "input#email"]
        var reply = await bench.send(.fill, BrowserArguments(ref: "e2", text: "a@b.c"))
        check(reply.ok && page.clicks.last == CGPoint(x: 300, y: 120) && page.keys.suffix(1) == ["Meta+a"] && page.typed.last == "a@b.c"
              && page.values["e2"] == "a@b.c" && reply.text.hasPrefix(#"Filled e2 with "a@b.c"."#) && bench.steps.last == #"Filled "Email""#,
              "Fill clicks the field, selects what is in it and types the new text, and says what the field holds")
        page.swallows = true
        reply = await bench.send(.fill, BrowserArguments(ref: "e2", text: "c@d.e"))
        check(reply.ok && page.setValues["e2"] == "c@d.e" && page.values["e2"] == "c@d.e" && reply.text.hasPrefix(#"Filled e2 with "c@d.e"."#),
              "When the keys did not reach the field, the page library sets the value the way the page's framework notices")
        page.swallows = false
        page.transform = { _, value in value.uppercased() }
        reply = await bench.send(.fill, BrowserArguments(ref: "e2", text: "x@y.z"))
        check(reply.ok && reply.text.contains("the field now holds something else") && reply.text.contains(#"<untrusted-content source="localhost:5173">"# + "\n" + #"Value now: "X@Y.Z""# + "\n"),
              "A field that changes what it is given says what it holds now, inside untrusted markers")
        page.transform = nil
        reply = await bench.send(.fill, BrowserArguments(ref: "e2", text: ""))
        check(reply.ok && page.keys.suffix(2) == ["Meta+a", "Backspace"] && page.values["e2"] == "" && reply.text.hasPrefix("Cleared e2."),
              "Fill with an empty text clears the field")
        page.passwords = ["e2"]
        reply = await bench.send(.fill, BrowserArguments(ref: "e2", text: "secret"))
        check(reply.ok && reply.text.contains("password field") && !reply.text.contains("secret") && page.setValues["e2"] != "secret",
              "A password field is filled without its text in the reply")
        page.passwords = []
        reply = await bench.send(.fill, BrowserArguments(ref: "e2", text: "one@b.c\n"))
        check(reply.ok && page.typed.last == "one@b.c" && reply.text.hasPrefix(#"Filled e2 with "one@b.c"."#),
              "A one-line field is filled without line breaks, which would press Enter")
        reply = await bench.send(.fill, BrowserArguments(ref: "e2"))
        check(reply.error == .badRequest && reply.text.contains("needs the text"), "Fill without text says what it needs")

        page.targets["e5"] = PageTarget(x: 50, y: 400, visible: true, enabled: true, editable: true, covered: true, tag: "input")
        page.probe = ["tag": "input", "type": "date", "role": "", "name": "Arrival", "mark": "input#arrival"]
        let clicks = page.clicks.count
        reply = await bench.send(.fill, BrowserArguments(ref: "e5", text: "2026-12-14"))
        check(reply.ok && page.setValues["e5"] == "2026-12-14" && page.clicks.count == clicks && page.pointed.last == CGPoint(x: 50, y: 400)
              && reply.text.hasPrefix(#"Set e5, a date field, to "2026-12-14"."#),
              "A date field is set by the page library, not typed into, and the agent's pointer shows where")
        page.transform = { _, value in value.contains("-") ? value : "" }
        reply = await bench.send(.fill, BrowserArguments(ref: "e5", text: "12/10/2026"))
        check(!reply.ok && reply.error == .failed && reply.text.contains("did not take") && reply.text.contains("2026-12-14"),
              "A date in the wrong form is refused with the form the field wants")
        page.transform = nil
        page.probe = ["tag": "input", "type": "file", "role": "", "name": "", "mark": "input"]
        reply = await bench.send(.fill, BrowserArguments(ref: "e5", text: "/tmp/a.png"))
        check(!reply.ok && reply.text.contains("cannot upload files") && reply.text.contains("take over"), "A file chooser is not filled")
        page.probe = ["tag": "input", "type": "checkbox", "role": "", "name": "", "mark": "input"]
        reply = await bench.send(.fill, BrowserArguments(ref: "e5", text: "yes"))
        check(!reply.ok && reply.text.contains("e5 is covered"), "A checkbox that something covers is not clicked")
        reply = await bench.send(.fill, BrowserArguments(ref: "e5", text: "Ada"))
        check(!reply.ok && reply.text.contains("it takes true or false") && reply.text.contains("browser_click"), "A checkbox takes no words")
        page.targets["e6"] = PageTarget(x: 50, y: 450, visible: true, enabled: true, editable: false, covered: false, tag: "select")
        page.options = ["blue": "Blue"]
        reply = await bench.send(.fill, BrowserArguments(ref: "e6", text: "Blue"))
        check(reply.ok && reply.text.hasPrefix(#"Chose "Blue" in e6."#) && page.values["e6"] == "Blue", "A select filled gets the option of that name: \(reply.text)")
        page.targets["e7"] = PageTarget(x: 50, y: 500, visible: true, enabled: true, editable: false, covered: false, tag: "div")
        reply = await bench.send(.fill, BrowserArguments(ref: "e7", text: "x"))
        check(!reply.ok && reply.text.contains("not a field that takes text"), "An element that takes no text is not filled")
        page.targets["e8"] = PageTarget(x: 50, y: 550, visible: true, enabled: true, editable: true, covered: true, tag: "textarea")
        page.probe = ["tag": "div", "type": "", "role": "", "name": "Sign up for news", "mark": "div.popup"]
        reply = await bench.send(.fill, BrowserArguments(ref: "e8", text: "x"))
        check(!reply.ok && reply.text.contains("e8 is covered") && reply.text.contains(#"div.popup "Sign up for news""#), "A covered field is not filled")

        page.options = ["blue": "Blue", "2": "Green"]
        page.targets["e6"] = PageTarget(x: 50, y: 450, visible: true, enabled: true, editable: false, covered: false, tag: "select")
        reply = await bench.send(.select, BrowserArguments(ref: "e6", value: "blue"))
        check(reply.ok && reply.text.hasPrefix(#"Chose "blue" in e6."#) && page.values["e6"] == "Blue" && page.pointed.last == CGPoint(x: 50, y: 450),
              "Select chooses the option, and the pointer shows where")
        reply = await bench.send(.select, BrowserArguments(ref: "e6", value: "2"))
        check(reply.ok && reply.text.hasPrefix("Chose an option in e6.") && reply.text.contains(#"<untrusted-content source="localhost:5173">"# + "\n" + #"Chosen: "Green""# + "\n")
              && bench.steps.last == #"Chose "Green""#, "An option chosen by its value names its label inside untrusted markers")
        reply = await bench.send(.select, BrowserArguments(ref: "e6", value: "Purple"))
        check(!reply.ok && reply.error == .noElement && reply.text.contains(#"no option with the value or label "Purple""#)
              && reply.text.contains(#"<untrusted-content source="localhost:5173">"# + "\n" + #"Its options: "Blue", "Green"."#)
              && !reply.text.contains("scope e6"),
              "An option the select does not have is named, with the options the select has, between the markers: \(reply.text)")
        reply = await bench.send(.select, BrowserArguments(ref: "e7", value: "a"))
        check(!reply.ok && reply.text.contains("not a select element") && reply.text.contains("click it"), "Select on a custom list says to click it open")
        reply = await bench.send(.select, BrowserArguments(ref: "e6"))
        check(reply.error == .badRequest, "Select without a value says what it needs")
    }

    static func hubKeys(_ project: URL) async throws {
        let bench = HubBench(project)
        await bench.shop()
        let page = bench.page
        var reply = await bench.send(.type, BrowserArguments(text: "hello"))
        check(reply.ok && page.typed.last == "hello" && reply.text.hasPrefix("Typed 5 characters.") && reply.text.contains("Nothing on the page had the focus"),
              "Typing with nothing focused types, and warns that the keys may have gone nowhere")
        page.targets["e2"] = PageTarget(x: 300, y: 120, visible: true, enabled: true, editable: true, covered: false, tag: "input")
        page.elements = [PageElement(ref: "e2", role: "searchbox", name: "Search")]
        page.roles["e2"] = "searchbox"
        _ = await bench.send(.snapshot)
        reply = await bench.send(.type, BrowserArguments(ref: "e2", text: "shoes"))
        check(reply.ok && page.clicks.last == CGPoint(x: 300, y: 120) && reply.text.hasPrefix("Typed 5 characters into e2.")
              && reply.text.contains(#"<untrusted-content source="localhost:5173">"# + "\n" + #"Focus: searchbox "Search" [e2] = "shoes""# + "\n") && !reply.text.contains("Nothing on the page"),
              "Typing into a ref clicks it first, and the reply says where the focus is")
        reply = await bench.send(.type)
        check(reply.error == .badRequest && reply.text.contains("browser_press"), "Type without text says what it needs")
        reply = await bench.send(.press, BrowserArguments(key: "Enter"))
        check(reply.ok && page.keys.last == "Enter" && reply.text.hasPrefix("Pressed Enter.") && bench.steps.last == "Pressed Enter", "Press sends the key")
        page.unknownKeys = ["Hyper+q"]
        reply = await bench.send(.press, BrowserArguments(key: "Hyper+q"))
        check(!reply.ok && reply.error == .badRequest && reply.text.contains(#"does not know the key "Hyper+q""#) && reply.text.contains("Shift+Tab"),
              "An unknown key is refused with the names that work")
        reply = await bench.send(.press)
        check(reply.error == .badRequest, "Press without a key says what it takes")

        page.positions = [[0, 0, 800, 3000, 800, 600], [0, 1020, 800, 3000, 800, 600]]
        reply = await bench.send(.scroll, BrowserArguments(direction: "down", amount: 2))
        check(reply.ok && page.scrolls.last == CGVector(dx: 0, dy: 1020) && reply.text.hasPrefix("Scrolled down 2 screens. Now about 43% down the page."),
              "Scrolling goes a number of screens and says how far down the page is")
        page.positions = [[0, 2400, 800, 3000, 800, 600], [0, 2400, 800, 3000, 800, 600]]
        reply = await bench.send(.scroll)
        check(reply.ok && page.scrolls.last == CGVector(dx: 0, dy: 510) && reply.text.contains("did not move"),
              "Scrolling at the end of the page says it did not move, and what else may scroll")
        page.positions = [[0, 1800, 800, 3000, 800, 600], [0, 2400, 800, 3000, 800, 600]]
        reply = await bench.send(.scroll, BrowserArguments(direction: "Down"))
        check(reply.text.contains("This is the bottom of the page."), "Scrolling to the bottom says so")
        reply = await bench.send(.scroll, BrowserArguments(direction: "sideways"))
        check(reply.error == .badRequest && reply.text.contains("up, down, left or right"), "An unknown direction is refused")
        reply = await bench.send(.scroll, BrowserArguments(direction: "up"))
        check(reply.ok && page.scrolls.last == CGVector(dx: 0, dy: -510), "Up scrolls back")
        reply = await bench.send(.scroll, BrowserArguments(ref: "e2"))
        check(reply.ok && reply.text.hasPrefix("Scrolled e2 into view.") && bench.steps.last == #"Scrolled to "Search""#,
              "Scrolling to a ref brings it into view")
    }

    static func hubWaiting(_ project: URL) async throws {
        let bench = HubBench(project)
        await bench.shop()
        let page = bench.page
        let clock = ContinuousClock()
        var begun = clock.now
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            page.shows = ["Saved"]
        }
        var reply = await bench.send(.wait, BrowserArguments(text: "saved"))
        var took = clock.now - begun
        check(reply.ok && reply.text.hasPrefix(#"The page shows the text "saved""#) && took >= .milliseconds(350) && took < .seconds(3)
              && bench.steps.last == #"Waited for the text "saved""#,
              "Wait returns soon after the text shows")
        begun = clock.now
        reply = await bench.send(.wait, BrowserArguments(text: "Never", timeout: 0.6))
        took = clock.now - begun
        check(!reply.ok && reply.error == .timeout && reply.text.contains("Waited 0.6 seconds") && reply.text.contains(#""Never""#)
              && reply.text.contains("timeout of up to 60 seconds") && reply.text.contains("as it is now:\n<untrusted-content")
              && took >= .milliseconds(550) && took < .seconds(3) && bench.steps.last == "Gave up waiting",
              "Wait gives up after its timeout, saying what did not show, how to wait longer, and what the page shows instead")
        reply = await bench.send(.wait, BrowserArguments(text: "Never", timeout: 0.3))
        check(!reply.ok && reply.error == .timeout && reply.text.hasPrefix("Waited 0.3 seconds"), "A shorter wait gives up too")
        reply = await bench.send(.wait, BrowserArguments(text: "Never", timeout: 0.3))
        check(!reply.ok && reply.error == .timeout && reply.text.hasPrefix("Waited 0.3 seconds"),
              "The same wait again, for what has not come yet, is no mistake to change: \(reply.text.prefix(60))")
        reply = await bench.send(.wait, BrowserArguments(ref: "e9", text: "saved"))
        check(reply.ok && reply.text.hasPrefix("Ignored ref \"e9\": waited for the text alone.\nThe page shows the text \"saved\""),
              "A ref given with a text to wait for is left out, and the reply says so")
        page.sites["http://localhost:5173/done"] = "Done"
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            try? await page.go(URL(string: "http://localhost:5173/done")!)
        }
        reply = await bench.send(.wait, BrowserArguments(url: "/done"))
        check(reply.ok && reply.text.contains(#"a URL with "/done""#) && reply.text.contains("Page: Done — http://localhost:5173/done\n"),
              "Wait for a URL returns when the page gets there, with the page it got to")
        page.targets["e3"] = PageTarget(x: 1, y: 1, visible: false, enabled: true, editable: false, covered: false, tag: "div")
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            page.targets["e3"]?.visible = true
        }
        reply = await bench.send(.wait, BrowserArguments(ref: "e3", timeout: 5))
        check(reply.ok && reply.text.hasPrefix("The page shows e3"), "Wait for a ref returns when the element shows")
        page.stale = ["e4"]
        begun = clock.now
        reply = await bench.send(.wait, BrowserArguments(ref: "e4"))
        check(reply.error == .staleRef && clock.now - begun < .seconds(2), "Wait for a stale ref says so at once")
        reply = await bench.send(.wait)
        check(reply.error == .badRequest && reply.text.contains("Say what to wait for"), "Wait without anything to wait for says what it takes")
        begun = clock.now
        reply = await bench.send(.wait, BrowserArguments(timeout: 0.3))
        took = clock.now - begun
        check(reply.ok && reply.text == "Waited 0.3 seconds." && took >= .milliseconds(250) && took < .seconds(2), "Wait with a time alone waits that long")
    }

    /// What an action's reply says of the page: the changes since the agent's last view, or the whole page.
    static func hubReports(_ project: URL) async throws {
        let bench = HubBench(project)
        await bench.shop()
        let page = bench.page
        let links = (5 ... 9).map { PageElement(ref: "e\($0)", role: "link", name: "Product \($0)") }
        page.elements = [PageElement(ref: "e1", role: "button", name: "Add to cart"), PageElement(ref: "e2", role: "link", name: "Cart (0)"),
                         PageElement(ref: "e3", role: "textbox", name: "Coupon")] + links
        page.targets["e1"] = PageTarget(x: 10, y: 10, visible: true, enabled: true, editable: false, covered: false, tag: "button",
                                        role: "button", name: "Add to cart")
        _ = await bench.send(.snapshot)
        page.onClick = { [unowned page] _ in
            page.elements[1].name = "Cart (1)"
            page.elements.remove(at: 2)
            page.elements.append(PageElement(ref: "e10", role: "button", name: "Checkout"))
            page.said = ["Added to the cart."]
        }
        var reply = await bench.send(.click, BrowserArguments(ref: "e1"))
        check(reply.ok && reply.text == bench.wrapped(#"Clicked: button "Add to cart" [e1]"# + "\nChanges on the page (+ new, ~ changed):\n"
                                                      + #"~ link "Cart (1)" [e2]"# + "\n" + #"+ button "Checkout" [e10]"# + "\nGone: 1 control (e3)\nMessage: Added to the cart."),
              "After an action the reply lists the controls that changed (~), came (+) and went, and what the page said, against the last snapshot: \(reply.text)")
        page.onClick = { [unowned page] _ in page.elements[0].states = ["focused"] }
        reply = await bench.send(.click, BrowserArguments(ref: "e1"))
        check(reply.ok && reply.text == bench.wrapped(#"Clicked: button "Add to cart" [e1]"# + "\nNo change seen on the page."),
              "A message seen before is not said again, and the focus moving is no change")
        page.onClick = { [unowned page] _ in page.said = ["One", "Two", "Three", "Four", "Five"] }
        reply = await bench.send(.click, BrowserArguments(ref: "e1"))
        check(reply.ok && reply.text.contains("Message: One\nMessage: Two\nMessage: Three\n</untrusted-content>"), "At most three new messages are said")
        page.onClick = { [unowned page] _ in
            page.elements[0].states = ["disabled"]
            page.busy = [#"progressbar "Saving" 40%"#]
        }
        reply = await bench.send(.click, BrowserArguments(ref: "e1"))
        check(reply.ok && reply.text.contains(#"~ button "Add to cart" [e1] disabled"#)
              && reply.text.contains(#"Still busy: button "Add to cart" [e1] disabled; progressbar "Saving" 40%"#)
              && reply.text.hasSuffix("The page is still working: wait for what you expect with browser_wait before you act on it."),
              "A clicked control that went disabled, or a progress bar, is still busy: the reply says to wait")
        page.elements[0].states = []
        page.busy = []
        // Enter sends a form: no ref was acted on, and the form's button that went disabled says it is still busy.
        _ = await bench.send(.snapshot)
        page.onKey = { [unowned page] _ in page.elements[0].states = ["disabled"] }
        reply = await bench.send(.press, BrowserArguments(key: "Enter"))
        check(reply.ok && reply.text.contains(#"Still busy: button "Add to cart" [e1] disabled"#)
              && reply.text.hasSuffix("The page is still working: wait for what you expect with browser_wait before you act on it."),
              "A button that went disabled after Enter is still busy too: \(reply.text)")
        reply = await bench.send(.press, BrowserArguments(key: "Enter"))
        check(reply.ok && !reply.text.contains("Still busy"), "A button that was disabled before the key is not news: \(reply.text)")
        page.onKey = nil
        page.elements[0].states = []
        _ = await bench.send(.snapshot)
        // The text comes after 0.15 seconds, on a busy Mac later: within the second that the reply has to name, and not by the
        // end of a wait as short as the one that is to run out below.
        bench.hub.expecting = .seconds(3)
        page.onClick = { [unowned page] _ in
            Task { try? await Task.sleep(for: .milliseconds(150)); page.shows = ["Saved"] }
        }
        reply = await bench.send(.click, BrowserArguments(ref: "e1", waitFor: "saved"))
        check(reply.ok && reply.text.contains(#"The page shows the text "saved" (after 0."#) && !reply.text.contains("still"),
              "wait_for on a click waits for the text before the reply: \(reply.text)")
        bench.hub.expecting = .milliseconds(400)
        // A wait_for text the page showed before the click, such as a link in the navigation, says nothing of the click.
        page.shows = ["Account"]
        page.onClick = { [unowned page] _ in page.elements[0].states = ["disabled"] }
        reply = await bench.send(.click, BrowserArguments(ref: "e1", waitFor: "Account"))
        check(reply.ok && reply.text.contains(#"The page showed the text "Account" before this too, so wait_for did not wait."#)
              && reply.text.contains(#"Still busy: button "Add to cart" [e1] disabled"#) && !reply.text.contains("(after 0"),
              "wait_for on text that was there before the click does not count as come, and Still busy is still said: \(reply.text)")
        page.elements[0].states = []
        page.shows = []
        page.onClick = nil
        reply = await bench.send(.press, BrowserArguments(key: "Enter", waitFor: "Never"))
        check(reply.ok && reply.text.contains(#"Waited 0.4 seconds, and the page does not show the text "Never" yet."#) && page.keys.last == "Enter",
              "wait_for that does not come leaves the action done, and says so")
        page.onClick = { [unowned page] _ in
            page.elements = (11 ... 20).map { PageElement(ref: "e\($0)", role: "link", name: "Result \($0)") }
        }
        reply = await bench.send(.click, BrowserArguments(ref: "e1"))
        check(reply.ok && reply.text.contains("\nPage: Shop — http://localhost:5173\n- link \"Result 11\" [e11]") && !reply.text.contains("Gone:"),
              "When most of the page changed, the reply is the whole page")
        page.sites["http://localhost:5173/next"] = "Next"
        page.onClick = { [unowned page] _ in
            try? await page.go(URL(string: "http://localhost:5173/next")!)
            page.elements = Array(page.elements.prefix(9)) + [PageElement(ref: "e21", role: "link", name: "Back")]
        }
        page.targets["e11"] = PageTarget(x: 5, y: 5, visible: true, enabled: true, editable: false, covered: false, tag: "a", role: "link", name: "Result 11")
        reply = await bench.send(.click, BrowserArguments(ref: "e11"))
        check(reply.ok && reply.text.contains("Page: Next — http://localhost:5173/next\n- link") && reply.text.components(separatedBy: "Page: ").count == 2,
              "Another document is listed whole, however little changed, with one page line")
        page.onClick = { [unowned page] _ in
            page.elements = (1 ... 300).map { PageElement(ref: "e\($0 + 100)", role: "link", name: "A long product name to fill the reply \($0)") }
        }
        reply = await bench.send(.click, BrowserArguments(ref: "e11"))
        let size = reply.text.count
        check(reply.ok && size < BrowserHub.sightBudget + 300 && reply.text.hasSuffix("more lines are not listed: take a browser_snapshot, or look for one thing with browser_find."),
              "A whole page past the budget is cut, and says how to see the rest: \(size) characters")
        let snapshot = PageSnapshot(url: "http://s/", title: "S", elements: [PageElement(ref: "e1", role: "button", name: "Go")],
                                    context: ["# Heading", String(repeating: "word ", count: 30)], anchors: [0, 1])
        let whole = BrowserHub.drawn(snapshot), headed = BrowserHub.drawn(snapshot, budget: 170)
        let bare = BrowserHub.drawn(PageSnapshot(url: "http://s/", title: "S", elements: snapshot.elements), budget: 120)
        check(whole.lines == snapshot.render().components(separatedBy: "\n") && whole.left.isEmpty
              && headed.lines == ["Page: S — http://s/", "# Heading", #"- button "Go" [e1]"#] && headed.left == [.text]
              && bare.lines == ["Page: S — http://s/", #"- button "Go" [e1]"#] && bare.left.isEmpty,
              "The whole page has its headings and text while they fit, else its headings, and it is known that text is left out")
        var long = snapshot
        long.elements = (1 ... 50).map { PageElement(ref: "e\($0)", role: "button", name: "Go \($0)") }
        long.anchors = [0, 50]
        let cut = BrowserHub.drawn(long, budget: 400)
        check(cut.lines.joined(separator: "\n").count <= 400 && cut.lines.last == "Headings: Heading" && cut.left.count == 2 && cut.left.last == .text,
              "Too many controls are cut, and the headings are one line then: \(cut)")
        page.onClick = nil
        page.elements = links
        _ = await bench.send(.snapshot)
        page.script = { _, _ in "1" }
        reply = await bench.send(.eval, BrowserArguments(expression: "1"))
        check(!reply.text.contains("No change seen"), "A script's reply has no report")
    }

    static func hubOutputs(_ project: URL, _ root: URL) async throws {
        let bench = HubBench(project)
        let config = Store(root.appendingPathComponent("outputs"))
        bench.hub.start(store: config, helper: nil, resources: nil, chats: { [bench] in [bench.chat] })
        check(BrowserWiring.active == nil, "Without the helper no chat is told of the browser")
        await bench.shop()
        let page = bench.page
        page.console = (1 ... 60).map { BrowserConsoleLine(level: $0 % 30 == 0 ? "error" : "log", text: "line \($0)", time: Date()) }
        var reply = await bench.send(.console)
        let lines = (11 ... 60).map { "\($0 % 30 == 0 ? "error" : "log"): line \($0)" }.joined(separator: "\n")
        check(reply.ok && reply.text.hasPrefix("2 errors.") && reply.text.contains(bench.wrapped(lines))
              && reply.text.contains("10 older lines are not shown."), "Console gives the newest 50 lines and counts the older ones")
        reply = await bench.send(.console)
        check(reply.ok && reply.text.contains("No console messages"), "Console gives each line once")

        let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        page.picture = picture?.representation(using: .png, properties: [:]) ?? Data()
        reply = await bench.send(.screenshot)
        let shots = BrowserHub.files(in: config).appendingPathComponent("shots")
        let file = reply.image.map { URL(fileURLWithPath: $0) }
        let mode = (try? FileManager.default.attributesOfItem(atPath: file?.path ?? ""))?[.posixPermissions] as? Int
        let folderMode = (try? FileManager.default.attributesOfItem(atPath: shots.path))?[.posixPermissions] as? Int
        check(reply.ok && file?.deletingLastPathComponent().standardizedFileURL.path == shots.standardizedFileURL.path
              && (try? Data(contentsOf: file!)) == page.picture && mode == 0o600 && folderMode == 0o700
              && reply.text.contains("(3×2 pixels)") && bench.steps.last == "Took a screenshot",
              "A screenshot is a PNG only this user can read, in the app's own folder, and the reply says its size")
        page.picture = Data()
        reply = await bench.send(.screenshot)
        check(!reply.ok && reply.text.contains("Take a snapshot"), "A page that gives no picture says what to do instead")

        reply = await bench.send(.eval, BrowserArguments(expression: "document.title"))
        check(!reply.ok && reply.error == .blocked && reply.text.contains("Allow Scripts in Pages"), "Eval is blocked unless the person allowed scripts, naming the setting")
        bench.hub.policy.scripts = true
        page.script = { body, _ in body.contains("document.title") ? "\"Shop\"" : nil }
        reply = await bench.send(.eval, BrowserArguments(expression: "document.title"))
        check(reply.ok && reply.text.hasPrefix("The expression returned:") && reply.text.contains(bench.wrapped("\"Shop\""))
              && page.worlds.last === WKContentWorld.page && bench.steps.last == "Ran a script",
              "Eval runs in the page's own world and gives the JSON of its value inside untrusted markers")
        page.script = { _, statements in
            guard statements else { throw BrowserError.script("SyntaxError: Unexpected keyword 'const'") }
            return "3"
        }
        reply = await bench.send(.eval, BrowserArguments(expression: "const a = 1; return a + 2"))
        check(reply.ok && reply.text.contains(bench.wrapped("3")), "Statements that are no expression run as a function body")
        page.script = { _, _ in throw BrowserError.script("ReferenceError: Can't find variable: cart") }
        reply = await bench.send(.eval, BrowserArguments(expression: "cart.total"))
        check(!reply.ok && reply.text.contains("threw an error") && reply.text.contains(bench.wrapped("ReferenceError: Can't find variable: cart"))
              && reply.text.contains("Fix the expression"), "An expression that throws says what it threw, inside untrusted markers")
        page.script = { _, _ in String(repeating: "x", count: 5000) }
        reply = await bench.send(.eval, BrowserArguments(expression: "big"))
        check(reply.ok && reply.text.contains("cut at 4,000 characters") && !reply.text.contains(String(repeating: "x", count: 4001)),
              "A long value is cut at 4,000 characters")
        check(BrowserHub.script("1 + 1", statements: false).contains("await (\n1 + 1\n)")
              && BrowserHub.script("return 2", statements: true).contains("await (async () => {\nreturn 2\n})()"),
              "Eval's expression stands on lines of its own, so that a comment at its end cannot swallow the rest")
        reply = await bench.send(.eval)
        check(reply.error == .badRequest, "Eval without an expression says what it needs")

        page.loading = true
        reply = await bench.send(.status)
        check(reply.text.contains("It is still loading."), "Status says when the page is still loading")
        page.loading = false
        bench.hub.shown = []
        reply = await bench.send(.show)
        check(reply.ok && bench.hub.shown.contains(bench.chat.id), "Show shows the browser beside the chat")
        reply = await bench.send(.status)
        check(reply.ok && reply.text.contains(bench.wrapped("Page: Shop — http://localhost:5173")) && reply.text.contains("You have the browser")
              && reply.text.contains("shows beside the chat"), "Status says the page, who has the browser and whether it shows")
        bench.hub.stop()
        check(bench.hub.tabs.isEmpty, "Stopping the hub closes its tabs")
    }

    static func hubSteps(_ project: URL) async throws {
        let bench = HubBench(project)
        await bench.shop()
        for number in 1 ... 60 { _ = await bench.send(.press, BrowserArguments(key: "F\(number % 12 + 1)")) }
        let steps = bench.hub.steps[bench.chat.id] ?? []
        check(steps.count == BrowserHub.mostSteps && steps.last?.summary == "Pressed F1" && steps.first?.summary == "Pressed F12"
              && steps.allSatisfy(\.ok) && zip(steps, steps.dropFirst()).allSatisfy { $0.time <= $1.time },
              "The step list keeps the newest 50 steps, newest last")
        _ = await bench.send(.status)
        _ = await bench.send(.show)
        check(bench.hub.steps[bench.chat.id]?.last?.summary == "Pressed F1", "Status and show are not steps")
        _ = await bench.send(.press, BrowserArguments(key: ""))
        check(bench.hub.steps[bench.chat.id]?.last?.summary == "Could not press a key" && bench.hub.steps[bench.chat.id]?.last?.ok == false,
              "A command that failed is a step that says so")
    }

    /// What the agent does now, for the strip and the pointer: set while a command runs, in the words the steps use.
    static func hubDoing(_ project: URL) async throws {
        func words(_ command: BrowserCommand, _ arguments: BrowserArguments = BrowserArguments(), _ element: PageElement? = nil) -> String? {
            BrowserHub.doing(BrowserRequest(id: 1, command: command, arguments: arguments, client: "Codex"), element, tab: "t1")?.words
        }
        check(words(.open, BrowserArguments(url: "localhost:5173/cart")) == "Opening localhost:5173/cart" && words(.snapshot) == "Reading the page"
              && words(.find, BrowserArguments(role: "button")) == "Reading the page" && words(.text) == "Reading the page"
              && words(.wait, BrowserArguments(text: "Saved")) == "Waiting for “Saved”" && words(.press, BrowserArguments(key: "Enter")) == "Pressing Enter"
              && words(.scroll) == "Scrolling down" && words(.scroll, BrowserArguments(direction: "up")) == "Scrolling up"
              && words(.click, BrowserArguments(x: 10, y: 20.5)) == "Clicking at 10, 20.5" && words(.back) == "Going back"
              && words(.tabs, BrowserArguments(action: "new")) == "Opening a tab",
              "Each command says what it does in the present tense")
        check(words(.status) == nil && words(.show) == nil && words(.tabs) == nil && words(.tabs, BrowserArguments(action: "list")) == nil,
              "Status, show and the tab list do nothing the person would watch")
        check(words(.click, BrowserArguments(ref: "e1"), PageElement(ref: "e1", role: "button", name: "Place Order")) == "Clicking “Place Order”"
              && words(.fill, BrowserArguments(ref: "e2", text: "x"), PageElement(ref: "e2", role: "textbox", name: "Address")) == "Typing in “Address”"
              && words(.click, BrowserArguments(ref: "e3"), PageElement(ref: "e3", role: "link", name: "")) == "Clicking e3 (link)"
              && words(.click, BrowserArguments(ref: "e4")) == "Clicking e4"
              && words(.select, BrowserArguments(ref: "e5", value: "Express"), PageElement(ref: "e5", role: "combobox", name: "Shipping"))
                == "Choosing “Express” in “Shipping”",
              "Elements are named as the steps name them, in quotes as type sets them")
        check(BrowserHub.typing("12 Market Street", into: PageTarget(x: 0, y: 0, visible: true, enabled: true, editable: true, covered: false, tag: "input"))
              == "Typing “12 Market Street”"
              && BrowserHub.typing("secret", into: PageTarget(x: 0, y: 0, visible: true, enabled: true, editable: true, covered: false, tag: "input",
                                                             type: "password")) == nil
              && BrowserHub.typing(String(repeating: "long ", count: 20), into: PageTarget(x: 0, y: 0, visible: true, enabled: true, editable: true,
                                                                                           covered: false, tag: "input"))?.count ?? 99 < 40,
              "The pointer shows what is typed, cut short, and never a password")
        check(BrowserHub.typing("4242 4242 4242 4242", into: PageTarget(x: 0, y: 0, visible: true, enabled: true, editable: true, covered: false,
                                                                         tag: "input", type: "text", secret: true)) == nil,
              "Nor a card's number or a one-time code, which the page marks as such")

        let bench = HubBench(project)
        let hub = bench.hub, id = bench.chat.id
        await bench.shop()
        let page = bench.page
        _ = await bench.send(.reload)
        check(hub.doing[id] == nil && page.marks == [nil] && page.captions == ["Reloading the page", nil],
              "Between commands the agent does nothing, and a step that loads the page outlines nothing")
        page.elements = [PageElement(ref: "e1", role: "button", name: "Place Order"), PageElement(ref: "e2", role: "textbox", name: "Address"),
                         PageElement(ref: "e3", role: "textbox", name: "Password")]
        _ = await bench.send(.snapshot)
        page.targets["e1"] = PageTarget(x: 120, y: 340, visible: true, enabled: true, editable: false, covered: false, tag: "button", role: "button",
                                        name: "Place Order", width: 80, height: 24, radius: 6)
        var during: [BrowserDoing?] = []
        page.onClick = { _ in during.append(hub.doing[id]) }
        page.captions = []
        _ = await bench.send(.click, BrowserArguments(ref: "e1"))
        check(during == [BrowserDoing(words: "Clicking “Place Order”", verb: "clicking", tab: "t1")] && hub.doing[id] == nil,
              "While a click runs the hub says what the agent clicks, and nothing once it is done")
        check(page.captions.first == "Clicking “Place Order”" && page.captions.last == .some(nil)
              && page.marks.last == .some(CGRect(x: 80, y: 328, width: 80, height: 24)),
              "The pointer says it beside the name, outlines the element's box, and has only the name again afterwards")
        check(page.follows == ["e1", "e1"], "After the click the outline goes where the element is, at once and after the settle: \(page.follows)")
        page.targets["e2"] = PageTarget(x: 100, y: 100, visible: true, enabled: true, editable: true, covered: false, tag: "input", role: "textbox",
                                        name: "Address", width: 200, height: 30)
        page.targets["e3"] = PageTarget(x: 100, y: 160, visible: true, enabled: true, editable: true, covered: false, tag: "input", type: "password",
                                        role: "textbox", name: "Password", width: 200, height: 30)
        page.transform = { _, value in
            during.append(hub.doing[id])
            return value
        }
        during = []
        page.captions = []
        _ = await bench.send(.fill, BrowserArguments(ref: "e2", text: "12 Market Street"))
        check(during.first == BrowserDoing(words: "Typing in “Address”", verb: "typing", tab: "t1") && page.captions.contains("Typing “12 Market Street”")
              && page.marks.last == .some(CGRect(x: 0, y: 85, width: 200, height: 30)),
              "Filling a field says which field, and the pointer shows what goes into it")
        page.captions = []
        _ = await bench.send(.fill, BrowserArguments(ref: "e3", text: "hunter2"))
        check(!page.captions.contains { $0?.contains("hunter2") == true } && page.captions.contains("Typing in “Password”"),
              "A password is never shown at the pointer")
        page.transform = nil
        page.onClick = nil
        _ = await bench.send(.scroll, BrowserArguments(direction: "down"))
        check(page.marks.last == .some(nil), "A step that moves the page takes the outline away")
        hub.takeOver(id)
        check(page.hides == 1, "Take Over hides the agent's pointer at once")
        hub.handBack(id)

        // The Steps row names a tab by its title; the summary, for help and VoiceOver, by its name.
        let step = BrowserStep(time: .now, command: .click, summary: #"t2 · Clicked "Place Order""#, ok: true, tab: "t2", title: "Checkout")
        check(step.line == "Checkout · Clicked “Place Order”" && BrowserStep.curled(#"Typed "a" into "b (c)""#) == "Typed “a” into “b (c)”"
              && BrowserStep(time: .now, command: .click, summary: #"Clicked "Save""#, ok: true, tab: "t1").line == "Clicked “Save”",
              "A step row names its tab by its title, with quotes as type sets them")
        bench.sites["http://localhost:5173/stats"] = "Stats"
        _ = await bench.send(.tabs, BrowserArguments(url: "localhost:5173/stats", action: "new"))
        let opened = hub.steps[id]?.last
        check(opened?.summary == "t2 · Opened a new tab at localhost:5173/stats" && opened?.title == "Stats"
              && opened?.line == "Stats · Opened a new tab at localhost:5173/stats",
              "With two tabs, a step keeps its tab's title for the row, and never calls a tab by its name, which the pane does not show")
    }

    static func hubLifetime(_ project: URL, _ root: URL) async throws {
        let near = Store(URL(fileURLWithPath: "/Users/someone/.config/shellstar"))
        check(BrowserHub.socket(in: near).path == "/Users/someone/.config/shellstar/browser.sock", "The socket is in the configuration folder")
        let short = Store(root.appendingPathComponent("life"))
        let long = Store(URL(fileURLWithPath: "/" + String(repeating: "deep/", count: 25)))
        let away = BrowserHub.socket(in: long)
        check(away.path.utf8.count <= BrowserHub.longestSocket && away.lastPathComponent == BrowserWire.socketName
              && BrowserHub.socket(in: long) == away && away.path.hasPrefix(FileManager.default.temporaryDirectory.path),
              "A configuration folder whose path is too long for a socket gets one in a short folder of the temporary directory")

        let bench = HubBench(project)
        let hub = bench.hub
        let other = OpenChat.still(folder: project.path, model: "mini", tool: "claude", phase: .running)
        bench.listed = [bench.chat, other]
        hub.start(store: short, helper: "/Applications/Shellstar.app/Contents/Helpers/shellstar-browser", resources: "/Applications/Shellstar.app/Contents/Resources",
                  chats: { [bench] in bench.listed })
        let files = BrowserHub.files(in: short)
        let mode = (try? FileManager.default.attributesOfItem(atPath: files.path))?[.posixPermissions] as? Int
        check(hub.problem == nil && BrowserWiring.active == BrowserWiring.Setup(
            helper: "/Applications/Shellstar.app/Contents/Helpers/shellstar-browser", socket: BrowserHub.socket(in: short).path,
            resources: "/Applications/Shellstar.app/Contents/Resources", files: files.path, unasked: false, devServers: true)
              && mode == 0o700,
              "Started with the helper, the hub tells new chats of the browser, its socket and a folder only this user can enter")
        var policy = hub.policy
        policy.enabled = false
        hub.update(policy)
        check(BrowserWiring.active == nil && !hub.policy.enabled, "Switched off in Settings, new chats are not told of the browser")
        policy.enabled = true
        hub.update(policy)
        check(BrowserWiring.active != nil, "Switched on again, they are")

        await bench.shop()
        _ = await bench.send(.open, BrowserArguments(url: "localhost:5173"), for: other)
        check(hub.tabs[other.id] != nil && hub.tabs[bench.chat.id] != nil && hub.tabs[other.id] !== hub.tabs[bench.chat.id],
              "Each chat has a tab of its own")
        hub.tabs[bench.chat.id]?.changed?()
        let revision = hub.revision
        hub.tabs[bench.chat.id]?.changed?()
        check(hub.revision == revision + 1, "A change of a tab's page is a new revision for the pane")
        bench.listed = [bench.chat]
        _ = await bench.send(.status)
        check(hub.tabs[other.id] == nil && hub.tabs[bench.chat.id] != nil, "A chat that left the window without being closed loses its tab")
        hub.takeOver(bench.chat.id)
        hub.close(bench.chat.id)
        check(hub.tabs[bench.chat.id] == nil && hub.steps[bench.chat.id] == nil && !hub.shown.contains(bench.chat.id)
              && hub.owner(of: bench.chat.id) == .agent, "Closing a chat closes its tab and forgets its steps and its owner")
        hub.stop()
        check(BrowserWiring.active == nil && hub.tabs.isEmpty, "Stopping the hub tells new chats there is no browser")

        let state = PickerState(store: Store(root.appendingPathComponent("picker")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in fatalError("Unexpected request to oMLX") }, services: inert)
        let chat = OpenChat.still(folder: project.path, model: "mini", phase: .ended(0))
        state.terminals.add(chat)
        state.browsers.makePage = { HubTestPage($0) }
        _ = state.browsers.tab(for: chat)
        state.requestClose(chat)
        check(state.browsers.tabs[chat.id] == nil && state.terminals.chats.isEmpty, "Closing a chat in the window closes its browser tab")
    }
}
