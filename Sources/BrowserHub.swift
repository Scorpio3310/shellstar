import AppKit
import WebKit
import CryptoKit

/// Who uses a chat's browser right now.
enum BrowserOwner: String, Sendable {
    /// The agent's commands run. The person can take over at any time.
    case agent
    /// The person took over. The agent's commands answer `userControl` until it is handed back.
    case user
}

/// One command the agent ran, for the pane's step list.
struct BrowserStep: Identifiable, Sendable, Equatable {
    let id = UUID()
    let time: Date
    let command: BrowserCommand
    /// `Clicked "Save"`, `Opened localhost:5173/cart`, `Blocked example.com`. With two tabs or more it starts with
    /// its tab: `t2 · Clicked "Save"`.
    let summary: String
    let ok: Bool
    /// The tab it was about, or empty.
    var tab = ""
    /// With two tabs or more, the tab's page title when the step was taken, for the Steps row. Empty: the tab's name.
    var title = ""

    /// The step as the Steps row shows it: its tab by title, `Checkout · Clicked “Place Order”`, with quotes as type sets
    /// them. `summary`, with the tab's name, is for help and VoiceOver.
    var line: String {
        var text = summary
        if !tab.isEmpty, !title.isEmpty, text.hasPrefix(tab + " · ") { text = title + " · " + text.dropFirst(tab.count + 3) }
        return Self.curled(text)
    }
    /// Straight double quotes as opening and closing ones: opening at the start and after a space or a bracket.
    nonisolated static func curled(_ text: String) -> String {
        var result = "", previous: Character = " "
        for character in text {
            result.append(character == "\"" ? (" ([".contains(previous) ? "“" : "”") : character)
            previous = character
        }
        return result
    }
}

/// What a chat's agent does in the browser right now, in the present tense, for the mark in the address and the pointer.
/// Set when a command starts and cleared when it ends.
struct BrowserDoing: Sendable, Equatable {
    /// `Clicking “Place Order”`, `Typing in “Address”`, `Opening localhost:5173/cart`, `Reading the page`.
    var words: String
    /// The same in a word or two, for a sentence about a tab the pane does not show: `typing`, `clicking`.
    var verb: String
    /// The tab it is in, or empty before the chat has one.
    var tab: String
}

/// The browsers of the window's chats: up to eight tabs per chat, the first made the first time the agent or the
/// person asks for one, all of them in their project's website data store, and gone when the chat is closed.
@MainActor @Observable final class BrowserHub {
    /// Each chat's tabs, and which of them the pane shows and the agent uses.
    var groups: [UUID: BrowserTabGroup] = [:]
    /// The chats whose browser pane shows. A question over a pane that is hidden goes, and the agent goes on.
    var shown: Set<UUID> = [] {
        didSet {
            for chat in paused.subtracting(shown) { unpause(chat) }
            // A pane shown again is beside the terminal, as it first was, whoever hid it.
            if !expanded.isSubset(of: shown) { expanded.formIntersection(shown) }
        }
    }
    private(set) var owners: [UUID: BrowserOwner] = [:]
    /// The chats whose mark says, for a few seconds, that the person's words in the chat handed the browser back.
    private(set) var wroteBack: Set<UUID> = []
    /// How long it says so.
    @ObservationIgnored var notice: Duration = .seconds(6)
    @ObservationIgnored private var noticeEnds: [UUID: Task<Void, Never>] = [:]
    /// The chats whose page says, for a moment, that the person's scroll was kept from it while the agent works there.
    var scrollHeld: Set<UUID> = []
    /// How long it says so after the person's latest scroll.
    @ObservationIgnored var scrollNotice: Duration = .seconds(3)
    @ObservationIgnored private var scrollNoticeEnds: [UUID: Task<Void, Never>] = [:]
    /// The chats whose agent is paused while the person answers whether to take over: they clicked or typed in
    /// the page while the agent had the browser. The agent's changing commands wait; reading goes on.
    var paused: Set<UUID> = []
    /// The chats whose question has Don't Ask Again ticked: answered either way, it turns Ask Before Taking Over off.
    var stopsAsking: Set<UUID> = []
    /// The tab each chat's question came from. The question goes with that tab.
    @ObservationIgnored var askedFrom: [UUID: ObjectIdentifier] = [:]
    /// The latest steps per chat, newest last, a few dozen at most.
    private(set) var steps: [UUID: [BrowserStep]] = [:]
    /// What each chat's agent does now, while one of its commands runs.
    private(set) var doing: [UUID: BrowserDoing] = [:]
    /// The sites the agent or a page wants to open that the person has to allow first, per chat: at most one per
    /// tab, the oldest first.
    private(set) var questions: [UUID: [BrowserApproval]] = [:]
    /// The pages' dialogs that wait for the person, per chat, the oldest first. See `BrowserDialog`.
    var dialogs: [UUID: [BrowserDialog]] = [:]
    /// The scope chosen in each open question, by the question's id, until it is answered: Allow and Return allow with
    /// it. A question with none chosen allows only this time.
    var scopes: [UUID: BrowserApproval.Answer] = [:]
    /// The chats whose person chose "Any site, until this chat closes": a web site the policy would ask about opens
    /// without a question there. What the policy refuses stays refused. Kept in memory only, and gone with the chat.
    private(set) var anySite: Set<UUID> = []
    /// The chats with Block Internet: their browser opens and loads only this Mac. Set by the window, which knows what
    /// each chat runs with. See `BrowserWall`.
    var offline: Set<UUID> = [] {
        didSet {
            for chat in offline.subtracting(oldValue) { enclose(chat) }
            for chat in oldValue.subtracting(offline) { release(chat) }
        }
    }
    /// Those of them that reach the devices on the local network all the same, as their commands do. Set by the window.
    var near: Set<UUID> = [] {
        didSet { for chat in near.symmetricDifference(oldValue) where offline.contains(chat) { nearChanged(chat) } }
    }
    /// Told of each address that a page beside a chat loaded something from, or was kept from. Set by the window, for the chat's Network page.
    @ObservationIgnored var went: (@MainActor (UUID, BrowserVisit) -> Void)?
    /// `stopped`: Block Internet or a blocked site kept it out.
    func visited(_ record: Record, _ url: URL, stopped: Bool) {
        guard let went else { return }
        let why: NetStop? = !stopped ? nil : barring(record.chat, url) == .site ? .site : BrowserWall.device(url) ? .lan : .internet
        went(record.chat, BrowserVisit(url: url, page: "\(record.name) \(record.tab.trips)", stopped: why))
    }
    /// Whether macOS keeps the app from a device on the local network, asked where one did not open. The app sets
    /// `LocalNetworkAsk.holds`; a check never makes macOS ask the person.
    @ObservationIgnored var held: @Sendable (String, Int) -> Bool = { _, _ in false }
    /// The sites blocked for each chat while the rest is open. Set by the window, as `offline` is.
    var shut: [UUID: Set<String>] = [:] {
        didSet {
            for chat in Set(shut.keys).union(oldValue.keys) where shut[chat] != oldValue[chat] { shutChanged(chat, oldValue[chat] ?? []) }
        }
    }
    /// What holds the pages of those chats.
    @ObservationIgnored var fences: [UUID: BrowserWall] = [:]
    /// The sites that the person let through beside Block Internet, for each chat. They rest while that is off. Set by the window.
    var passes: [UUID: Set<String>] = [:] {
        didSet {
            for chat in Set(passes.keys).union(oldValue.keys) where passes[chat] != oldValue[chat] && offline.contains(chat) { reachChanged(chat) }
        }
    }
    /// What holds the pages of the chats with such sites, while Block Internet is on (`wall(of:)`).
    @ObservationIgnored var doors: [UUID: BrowserWall] = [:]
    /// The rules that hold those pages, the same for every chat.
    @ObservationIgnored lazy var wall = BrowserWall(folder: filesFolder?.appendingPathComponent("rules", isDirectory: true)
        ?? fm.temporaryDirectory.appendingPathComponent("shellstar-rules-\(getpid())", isDirectory: true))
    /// What Block Internet kept from the page of each tab, by chat and tab. See `BrowserMissing`.
    var missing: [UUID: [String: BrowserMissing]] = [:]
    /// The sites of those that the person sent away in a chat: the line doesn't name them again.
    var quieted: [UUID: Set<String>] = [:]
    /// What the pane says about tabs it could not open, per chat, such as at the most tabs. The pane clears it.
    var tabProblems: [UUID: String] = [:]
    /// Of those, what the next page takes away: that one did not open, or what it was missing.
    @ObservationIgnored var unopenedLines: [UUID: String] = [:]
    /// Raised when the person opens a tab, so that the pane puts the keyboard into the address field.
    var addressFocus: [UUID: Int] = [:]
    /// Raised when the keyboard is to go into the chat's page from outside the pane, as when the terminal it was in
    /// is set aside. Unlike the pane's own requests, it takes the keyboard from whichever view has it.
    var pageFocus: [UUID: Int] = [:]
    /// The chats whose browser has the chat's whole area (View › Expand Browser). Their terminal is set aside
    /// under it, at its size, so that the program in it is told of no change.
    var expanded: Set<UUID> = []
    /// What may be opened, and whether the browser is on at all. Loaded by `start`.
    var policy = BrowserPolicy()
    /// The chat that currently gets a URL, title or loading change: the pane reads `tabs` through this.
    var revision = 0
    /// Why the control socket could not start, when it could not. New chats are then not told of the browser.
    private(set) var problem: String?
    /// A page on this Mac that a chat's program started, offered in the pane because another page is open there.
    var offers: [UUID: URL] = [:]
    /// The chats whose pane waits for the person to point at an element, to tell the agent about it.
    var picking: Set<UUID> = []
    /// The agent's wish to clear the data of a site beyond this Mac, waiting for the person's answer, by chat.
    var clearQuestions: [UUID: BrowserClearQuestion] = [:]
    /// The chats whose pane opens Clear Website Data, asked for from the View menu.
    var clearAsked: Set<UUID> = []
    /// Whether Hermes Agent has the app's browser skill in its own folder, which
    /// Settings › Browser for Agents › Browser Skill for Hermes Agent adds and removes. Read again as the hub starts
    /// and as that pane shows, since the person can change the folder too.
    private(set) var hermesSkill = HermesBrowser.Skill.absent
    /// Hermes's home. The checks hand in a folder of their own.
    @ObservationIgnored var hermesHome: () -> String = {
        HermesBrowser.home(environment: ProcessInfo.processInfo.environment, user: NSHomeDirectory())
    }
    /// The port of the model server on this Mac that the harnesses talk to. Their own banners show its address
    /// (Claude Code's "API Base URL"), and it is no page to open beside the chat. Nil when it is not known.
    @ObservationIgnored var modelPort: () -> Int? = { nil }
    /// The system's panels for files, and the person's downloads on their way.
    @ObservationIgnored var panels = BrowserPanels()
    @ObservationIgnored var downloads: [ObjectIdentifier: BrowserDownload] = [:]
    /// The open find bars, by chat, and the chat whose bar has the keyboard.
    var finds: [UUID: BrowserFind] = [:]
    @ObservationIgnored var findKeys: UUID?
    /// What was saved, by chat, for the pane to say for a moment.
    var savedNotes: [UUID: String] = [:]
    /// Whether something answers at a page's address on this Mac. `start` sets it; the checks' stand-in pages answer
    /// without it.
    @ObservationIgnored var answers: (@Sendable (URL) async -> Bool)?
    /// The addresses that are being tried, by chat.
    @ObservationIgnored var trying: Set<String> = []
    /// Opens a page in the person's own browser, and says whether it could. The checks hand in one that only notes it.
    @ObservationIgnored var outside: @MainActor (URL) -> Bool = BrowserOutside.open

    /// False in the checks: every project then gets a store that keeps nothing on disk.
    let persistent: Bool
    #if TESTING
    /// The checks leave nothing in the person's Library, those of the whole window neither.
    static let keeps = false
    #else
    static let keeps = true
    #endif
    init(persistent: Bool = BrowserHub.keeps) {
        self.persistent = persistent
        backing = persistent ? WebKitStores() : MemoryStores()
    }

    /// What the hub works through for each tab: the engine and the page library. The checks hand in stand-ins.
    @ObservationIgnored var makePage: @MainActor (BrowserTab) -> any Page = { TabPage($0) }
    /// Decides in the checks what may be opened, in place of the policy's own rules.
    @ObservationIgnored var judge: (@MainActor (URL, String) -> BrowserVerdict)?
    /// How long a question about a site waits for the person. Then it counts as Don't Allow.
    @ObservationIgnored var patience: Duration = .seconds(120)
    /// Whether a chat's model takes pictures, as its engine's list of models says. Nil when that is not known.
    @ObservationIgnored var sees: @MainActor (OpenChat) -> Bool? = { _ in nil }
    /// How long an action's `wait_for` waits for its text, as `wait` does by default.
    @ObservationIgnored var expecting: Duration = .seconds(10)

    @ObservationIgnored private var config: Store?
    @ObservationIgnored private var helper: String?
    @ObservationIgnored private var resources: String?
    @ObservationIgnored private var chats: (@MainActor () -> [OpenChat])?
    @ObservationIgnored private var control: BrowserControl?
    @ObservationIgnored private var socket: URL?
    /// A folder of the temporary directory made for the socket, when the configuration folder's path is too long for one.
    @ObservationIgnored private var madeFolder: URL?
    @ObservationIgnored private var started = false
    @ObservationIgnored var stores: [String: WKWebsiteDataStore] = [:]
    /// Where the projects' stores come from: WebKit's on disk, or the checks' in memory.
    @ObservationIgnored var backing: any BrowserStores
    /// `browser/stores.json`, once read.
    @ObservationIgnored var storeMap: BrowserStoreMap?
    /// Each project's clear under way, which the next one waits for.
    @ObservationIgnored var clearing: [String: Task<Void, Never>] = [:]
    /// Lines for each chat's agent at the end of its next reply, such as a clear made in another chat. Three at most.
    @ObservationIgnored var notes: [UUID: [String]] = [:]
    @ObservationIgnored var clearExpiry: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var clearWaiters: [UUID: [CheckedContinuation<Bool, Never>]] = [:]
    /// The commands of each chat, the running one first. Each waits for the one before: one browser does one thing at a time.
    @ObservationIgnored private var lanes: [UUID: [Lane]] = [:]
    @ObservationIgnored var refusals: [UUID: [Refusal]] = [:]
    @ObservationIgnored var serial = 0
    /// Each chat's last command and whether it failed, so that the same failed call sent again is told so: the last that changes
    /// something, and the last that only looks.
    @ObservationIgnored private var calls: [UUID: [Bool: Call]] = [:]
    /// The harness started again in the chat's row: it never sent the calls before, so none of them failed for it.
    func forgetCalls(_ chat: UUID) {
        calls[chat] = nil
        still[chat] = nil
    }
    /// The click or key of each chat's agent of which nothing was seen, with how often it was made in a row.
    @ObservationIgnored private(set) var still: [UUID: [Still]] = [:]

    /// Commands that change the page or what is in it. They wait while the person has the browser.
    static let changing: Set<BrowserCommand> = [.open, .back, .forward, .reload, .click, .fill, .type, .press, .select, .scroll, .eval, .clearData, .resize]
    /// Whether a request changes something: a changing command, or opening or closing a tab. Selecting one does not.
    static func changes(_ request: BrowserRequest) -> Bool {
        if request.command == .tabs { return ["new", "close"].contains(tabAction(request.arguments.action) ?? "") }
        return changing.contains(request.command)
    }
    static let mostSteps = 50
    static let mostConsole = 500
    nonisolated static let mostRequests = 500
    /// A socket's path has to fit `sockaddr_un.sun_path` with its terminating zero.
    nonisolated static let longestSocket = 103
    /// Fields whose value keys cannot type, and the form the page library sets instead.
    nonisolated static let keyless: [String: String] = [
        "date": "a date such as 2026-12-14", "time": "a time such as 14:30", "datetime-local": "a date and time such as 2026-12-14T14:30",
        "month": "a month such as 2026-12", "week": "a week such as 2026-W51", "color": "a colour such as #ff8800",
        "range": "a number within the slider's range",
    ]

    // MARK: Starting and stopping

    /// Loads the policy, starts the control socket in `store`'s folder and tells new chats where it is.
    /// The chats are read again for every request. `helper` is the `shellstar-browser` binary in the app.
    func start(store: Store, helper: String?, resources: String?, chats: @escaping @MainActor () -> [OpenChat]) {
        if started { stop() }
        started = true
        config = store
        self.helper = helper
        self.resources = resources
        self.chats = chats
        policy = BrowserPolicy.load(from: store)
        problem = nil
        answers = { await DevServerWatch.answers($0) }
        Task { await LocalNames.look() }
        // A skill the app wrote is kept the same as the app's own, which may have changed with an update.
        let hermes = hermesHome()
        if let resources, HermesBrowser.state(home: hermes) == .ours { HermesBrowser.install(home: hermes, resources: resources) }
        readHermesSkill()
        do {
            try Self.guarded(store.dir)
            try Self.guarded(Self.files(in: store))
            let path = try socketPath(for: store)
            // The socket runs while the browser is off too, so that a chat started before gets a clear answer.
            let control = BrowserControl(socket: path, chats: chats) { [weak self] request, chat in
                guard let self else { return .failure(request.id, .off, "Shellstar's browser has stopped. Go on without it.") }
                return await self.perform(request, for: chat)
            }
            try control.start()
            self.control = control
            socket = path
        } catch {
            problem = "The browser for agents could not start: \(error.localizedDescription)"
        }
        wire()
    }
    /// The person has read why the browser could not start.
    func dismissProblem() { problem = nil }
    /// Stops the socket, closes every tab and tells new chats there is no browser.
    func stop() {
        control?.stop()
        control = nil
        if started { BrowserWiring.activate(nil) }
        for id in Set(groups.keys).union(questions.keys) { close(id) }
        for lane in lanes.values.joined() { lane.task.cancel() }
        lanes = [:]
        if let madeFolder { try? fm.removeItem(at: madeFolder) }
        madeFolder = nil
        socket = nil
        chats = nil
        started = false
    }
    /// The socket's path: in the configuration folder, or in a short folder of the temporary directory
    /// when that path is too long for a socket.
    private func socketPath(for store: Store) throws -> URL {
        let path = Self.socket(in: store)
        if Self.standard(path.deletingLastPathComponent().path) != Self.standard(store.dir.path) {
            let folder = path.deletingLastPathComponent()
            try Self.guarded(folder)
            madeFolder = folder
        }
        return path
    }
    nonisolated static func socket(in store: Store) -> URL {
        let standard = store.file(BrowserWire.socketName)
        if standard.path.utf8.count <= longestSocket { return standard }
        let digest = SHA256.hash(data: Data(store.dir.standardizedFileURL.path.utf8))
        let tag = digest.prefix(6).map { String(format: "%02x", $0) }.joined()
        let short = FileManager.default.temporaryDirectory.appendingPathComponent("shellstar-\(tag)", isDirectory: true)
            .appendingPathComponent(BrowserWire.socketName)
        if short.path.utf8.count <= longestSocket { return short }
        return URL(fileURLWithPath: "/tmp/shellstar-\(getuid())-\(tag)", isDirectory: true).appendingPathComponent(BrowserWire.socketName)
    }
    /// Where the harnesses' configuration files and the screenshots go.
    nonisolated static func files(in store: Store) -> URL { store.file("browser") }
    /// That folder for this hub, once it has started.
    var filesFolder: URL? { config.map(Self.files(in:)) }
    /// Makes a folder that only this user can enter, or makes an existing one so. One that belongs to someone else is refused.
    nonisolated static func guarded(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_mode & 0o170000 == 0o040000, info.st_uid == getuid() else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: folder.path])
        }
        if info.st_mode & 0o777 != 0o700 { chmod(folder.path, 0o700) }
    }
    /// New chats are told of the browser while it is on and its socket listens.
    private func wire() {
        guard started else { return }
        guard policy.enabled, let config, let helper, control != nil, let socket else {
            BrowserWiring.activate(nil)
            return
        }
        BrowserWiring.activate(BrowserWiring.Setup(helper: helper, socket: socket.path, resources: resources ?? "",
                                                   files: Self.files(in: config).path, unasked: policy.unasked,
                                                   devServers: policy.devServers))
    }

    // MARK: Tabs

    /// The chat's front tab, made as its first if it has none.
    func tab(for chat: OpenChat) -> BrowserTab { front(chat).tab }
    /// The tabs the panes show, one per chat that has one.
    var tabs: [UUID: BrowserTab] { groups.compactMapValues { $0.frontRecord?.tab } }
    /// What the hub works through for each chat's front tab. The feature files beside this one use it too.
    var pages: [UUID: any Page] { groups.compactMapValues { $0.frontRecord?.page } }
    /// The oldest open question of each chat, which the pane asks.
    var approvals: [UUID: BrowserApproval] { questions.compactMapValues(\.first) }

    /// Closes the chat's tabs, if it has any, and forgets its steps.
    func close(_ chat: UUID) {
        for lane in lanes.removeValue(forKey: chat) ?? [] { lane.task.cancel() }
        let records = groups[chat]?.order ?? []
        for record in records { conclude(record, .deny, .closed) }
        for record in records { dismissDialogs(record) }
        for record in records { record.end() }
        groups[chat] = nil
        questions[chat] = nil
        anySite.remove(chat)
        steps[chat] = nil
        doing[chat] = nil
        owners[chat] = nil
        handedBack[chat] = nil
        endNotice(chat)
        endScrollNotice(chat)
        unpause(chat)
        shown.remove(chat)
        expanded.remove(chat)
        pageFocus[chat] = nil
        offers[chat] = nil
        picking.remove(chat)
        refusals[chat] = nil
        calls[chat] = nil
        still[chat] = nil
        tabProblems[chat] = nil
        savedNotes[chat] = nil
        finds[chat] = nil
        missing[chat] = nil
        quieted[chat] = nil
        addressFocus[chat] = nil
        notes[chat] = nil
        concludeClear(chat, false)
        clearAsked.remove(chat)
    }
    /// Tabs of chats that left the window without `close`, such as all of them when the window went.
    func prune() {
        guard let chats else { return }
        let alive = Set(chats().map(\.id))
        for id in groups.keys where !alive.contains(id) { close(id) }
    }
    func owner(of chat: UUID) -> BrowserOwner { owners[chat] ?? .agent }
    func takeOver(_ chat: UUID) {
        guard owner(of: chat) == .agent else { return }
        owners[chat] = .user
        // Taken again after the person wrote in the chat: the agent does not have it back after all.
        endNotice(chat)
        endScrollNotice(chat)
        if let lines = notes[chat]?.filter({ $0 != Self.wroteLine }) { notes[chat] = lines.isEmpty ? nil : lines }
        // The agent's pointer goes at once: the page is the person's to look at.
        for record in records(chat) { record.page.hide() }
        // What the agent was changing stops: its keys must not mix with the person's. Reading goes on.
        for lane in lanes[chat] ?? [] where lane.changing { lane.task.cancel() }
        // Take Over in the address while the question shows is the question's Take Over.
        answered(chat)
    }
    /// The agent gets the browser back, and the pane follows its tab again.
    func handBack(_ chat: UUID) {
        owners[chat] = nil
        handedBack[chat] = .now
        endNotice(chat)
        follow(chat)
    }
    /// The person pressed Return in the chat's terminal while the browser was theirs: they wrote to the agent, which
    /// waits for the browser, so it gets it back as with Hand Back. The mark says why for a few seconds, with Take
    /// Over to keep the browser, and the agent reads so at the end of its next reply. A pane that is hidden shows
    /// nothing new. While the person is only being asked whether to take over, nothing changes: the agent has the
    /// browser still, and what it was doing waits for their answer over the page, not for words in the chat.
    func wrote(in chat: UUID) {
        // They may ask for the same once more.
        still[chat] = nil
        guard owner(of: chat) == .user else { return }
        handBack(chat)
        note(chat, Self.wroteLine)
        guard shown.contains(chat) else { return }
        wroteBack.insert(chat)
        noticeEnds[chat] = Task { @MainActor [weak self, length = notice] in
            try? await Task.sleep(for: length)
            guard !Task.isCancelled else { return }
            self?.endNotice(chat)
        }
    }
    /// What the agent reads after the person wrote in the chat and so handed the browser back.
    static let wroteLine = "Meanwhile the person handed the browser back to you by writing in the chat. The page may have changed while they had it."
    /// The mark says no more that the person's words in the chat handed the browser back.
    private func endNotice(_ chat: UUID) {
        noticeEnds.removeValue(forKey: chat)?.cancel()
        wroteBack.remove(chat)
    }
    /// The person scrolled in one of the chat's pages. True keeps it from the page: while the agent is at work in the
    /// browser, or waits for the person's answer, its next step must find the page where it left it. A scroll takes
    /// nothing over; a click, a key or Take Over does, and then the page scrolls as ever. While the question shows, it
    /// says enough; otherwise the page says for a moment why it did not move.
    func holdsScroll(_ chat: UUID) -> Bool {
        guard policy.enabled, owner(of: chat) == .agent, paused.contains(chat) || atWork(chat) else { return false }
        if !paused.contains(chat), shown.contains(chat) {
            scrollHeld.insert(chat)
            scrollNoticeEnds[chat]?.cancel()
            scrollNoticeEnds[chat] = Task { @MainActor [weak self, length = scrollNotice] in
                try? await Task.sleep(for: length)
                guard !Task.isCancelled else { return }
                self?.endScrollNotice(chat)
            }
        }
        return true
    }
    /// The page says no more that the person's scroll was kept from it.
    private func endScrollNotice(_ chat: UUID) {
        scrollNoticeEnds.removeValue(forKey: chat)?.cancel()
        scrollHeld.remove(chat)
    }
    /// When the person last handed each chat's browser back.
    @ObservationIgnored private var handedBack: [UUID: Date] = [:]
    /// Whether the agent is at work in the browser: a command of its runs, or its latest step, or the person handing
    /// the browser back, came in the time the page's light rests after a step. Only then does a click in its page ask.
    func atWork(_ chat: UUID, now: Date = .now) -> Bool {
        if lanes[chat]?.isEmpty == false || doing[chat] != nil { return true }
        let latest = [steps[chat]?.last?.time, handedBack[chat]].compactMap { $0 }.max()
        return latest.map { now.timeIntervalSince($0) < BrowserGlowView.resting } == true
    }

    /// The person typed an address into the pane. It opens in the front tab without a question: the person chose it.
    /// Returns why it did not open, in a sentence for the pane, or nil.
    @discardableResult
    func navigate(_ chat: OpenChat, to address: String) async -> String? {
        prune()
        return await navigate(front(chat), to: address)
    }
    /// The same in a given tab.
    func navigate(_ record: Record, to address: String) async -> String? {
        let page = record.page
        guard let url = Self.address(address, relativeTo: page.url) else { return "Type an address such as localhost:5173 or example.com." }
        guard Self.openable(url) else { return "Only web pages and files can be opened here." }
        tabProblems[record.chat] = nil
        record.personal += 1
        defer { record.personal = max(0, record.personal - 1) }
        do {
            try await page.open(url, timeout: .seconds(30))
            return nil
        } catch {
            return Self.reason(error)
        }
    }

    /// The person's page in a tab whose address nobody typed, such as a link's. The pane says why when it does not open.
    func go(_ record: Record, _ url: URL) async {
        guard let why = await navigate(record, to: url.absoluteString) else { return }
        unopened(record, url, why)
    }
    /// A line in the pane about a page that did not open.
    func unopened(_ record: Record, _ url: URL, _ why: String) {
        guard isOpen(record) else { return }
        say(unopened: barred(record.chat, url) ? barredWords(record.chat, url) : "\(Self.display(url)) did not open. " + (why.hasSuffix(".") ? why : why + "."), record.chat)
    }
    /// Reload in a tab's menu: the person's own step, in that tab.
    func reload(_ chat: UUID, _ name: String) {
        guard let record = groups[chat]?.record(name), let url = record.page.url else { return }
        tabProblems[chat] = nil
        record.personal += 1
        Task {
            defer { record.personal = max(0, record.personal - 1) }
            do { try await record.page.reload(timeout: .seconds(20)) } catch { unopened(record, url, Self.reason(error)) }
        }
    }

    /// The person's own step from the pane: an address they typed, Back, Forward or Reload, in the front tab. Like
    /// `navigate`, it opens without a question, and so does wherever the page sends them on the way, such as a sign-in.
    func steer(_ chat: OpenChat, _ step: @MainActor (BrowserTab) async throws -> Void) async throws {
        prune()
        let record = front(chat)
        tabProblems[chat.id] = nil
        record.personal += 1
        defer { record.personal = max(0, record.personal - 1) }
        try await step(record.tab)
    }

    /// Reads again whether Hermes has the app's skill.
    func readHermesSkill() {
        let found = HermesBrowser.state(home: hermesHome())
        if found != hermesSkill { hermesSkill = found }
    }
    /// Adds the app's skill to Hermes's folder, or removes it: the person's choice in Settings. A skill of the same
    /// name that the app did not write stays as it is.
    func setHermesSkill(_ on: Bool) {
        let home = hermesHome()
        if on {
            HermesBrowser.install(home: home, resources: resources ?? Bundle.main.resourcePath ?? "")
        } else {
            HermesBrowser.remove(home: home)
        }
        readHermesSkill()
    }

    /// Saves a changed policy (Settings) and tells new chats whether there is a browser.
    func update(_ policy: BrowserPolicy) {
        let before = self.policy
        self.policy = policy
        if let config {
            do { try policy.save(to: config) } catch { problem = "The browser's settings could not be saved: \(error.localizedDescription)" }
        }
        if !policy.enabled {
            for (chat, open) in questions {
                for approval in open { if let record = groups[chat]?.record(approval.tab) { conclude(record, .deny, .off) } }
            }
            for chat in clearQuestions.keys { concludeClear(chat, false) }
            for record in groups.values.flatMap(\.order) { dismissDialogs(record) }
            for chat in paused { unpause(chat) }
            expanded.removeAll()
            // Switched on again, every chat asks again.
            anySite.removeAll()
        } else if policy.anySite && !before.anySite {
            // Open Any Site Without Asking, turned on: the questions open now would not be asked any more.
            for (chat, open) in questions {
                for approval in open { if let record = groups[chat]?.record(approval.tab) { conclude(record, .once, .person) } }
            }
        }
        wire()
    }

    // MARK: Approvals

    /// The person's answer to the question the pane shows: the chat's oldest.
    func decide(_ chat: UUID, _ answer: BrowserApproval.Answer) {
        guard let tab = approvals[chat]?.tab else { return }
        decide(chat, tab, answer)
    }
    /// Allow, with the scope chosen in the question, or Don't Allow: the dialog's buttons, Return and Escape.
    func answerSite(_ chat: UUID, allowing: Bool) {
        guard let approval = approvals[chat] else { return }
        decide(chat, approval.tab, allowing ? scope(of: approval) : .deny)
    }
    /// The scope the question allows with: Only this time until the person chooses another.
    func scope(of approval: BrowserApproval) -> BrowserApproval.Answer { scopes[approval.id] ?? .once }
    /// Any site, until the chat closes: the chat's agent opens any web site without a question from now on, and the
    /// chat's other open questions are answered so too. Its next reply says so, once.
    func allowAnySite(_ chat: UUID) {
        guard anySite.insert(chat).inserted else { return }
        note(chat, "The person allowed any site for this chat: sites beyond this Mac open without asking until the chat closes. "
             + "Addresses that are refused stay refused.")
        for approval in questions[chat] ?? [] {
            if let record = groups[chat]?.record(approval.tab) { conclude(record, .anySite, .person) }
        }
    }
    /// Ask Again, in the site button's popover: sites beyond this Mac ask the person first again in this chat.
    func stopAnySite(_ chat: UUID) {
        guard anySite.remove(chat) != nil else { return }
        note(chat, "The person stopped allowing any site for this chat: sites beyond this Mac ask them first again.")
    }
    /// The person's answer to a tab's question.
    func decide(_ chat: UUID, _ tab: String, _ answer: BrowserApproval.Answer) {
        guard let record = groups[chat]?.record(tab) else { return }
        conclude(record, answer, .person)
    }
    /// The icon of a page's site, if one of the chat's tabs has shown that site and kept its icon.
    func icon(_ chat: UUID, of page: URL) -> NSImage? {
        records(chat).lazy.compactMap { $0.tab.knownIcon(of: page) }.first
    }
    /// The tab's open question, if it has one.
    func question(_ record: Record) -> BrowserApproval? {
        questions[record.chat]?.first { $0.tab == record.name }
    }

    /// What may be opened in a chat: the policy's verdict, with what it asks about allowed where the person chose
    /// any site for the chat. A refusal is never turned round.
    func verdict(_ url: URL, _ project: String, in chat: UUID) -> BrowserVerdict {
        let verdict = judge?(url, project) ?? policy.verdict(for: url, project: project)
        return verdict == .ask && anySite.contains(chat) ? .allow : verdict
    }
    /// Asked by a tab before every main-frame navigation, the page's own ones too.
    func admit(_ url: URL, _ record: Record) async -> Bool {
        let project = record.tab.project
        // Block Internet comes before the person's own choice as well: it was theirs too.
        if barred(record.chat, url) {
            refuse(record, url, barring(record.chat, url))
            return false
        }
        // The person drives: what they open is their choice.
        if owner(of: record.chat) == .user || record.isPersonal { return true }
        let site = Self.site(url)
        if Self.web(url), record.visit == site { return true }
        switch verdict(url, project, in: record.chat) {
        case .allow:
            if Self.web(url) { record.visit = nil }
            return true
        case .deny:
            refuse(record, url, .policy)
            return false
        case .ask:
            let (answer, reason) = await ask(record, url)
            switch answer {
            case .once: record.visit = site; return true
            case .always, .anySite: return true
            case .deny: refuse(record, url, reason); return false
            }
        }
    }
    /// Shows the question in the chat's pane and waits for the answer. A question about another site in the same tab
    /// takes the place of one that is still open, which then counts as Don't Allow. Other tabs keep theirs.
    private func ask(_ record: Record, _ url: URL) async -> (BrowserApproval.Answer, Refusal.Reason) {
        let site = Self.site(url), chat = record.chat
        if let open = question(record), open.site != site { conclude(record, .deny, .superseded) }
        if question(record) == nil {
            let approval = BrowserApproval(url: url, site: site, tab: record.name, deadline: Date.now.addingTimeInterval(Self.interval(patience)))
            questions[chat, default: []].append(approval)
            shown.insert(chat)
            let patience = patience
            record.expiry = Task { [weak self, weak record] in
                try? await Task.sleep(for: patience)
                guard !Task.isCancelled, let self, let record, self.question(record)?.id == approval.id else { return }
                self.conclude(record, .deny, .unanswered)
            }
        }
        return await withCheckedContinuation { record.waiters.append($0) }
    }
    func conclude(_ record: Record, _ answer: BrowserApproval.Answer, _ reason: Refusal.Reason) {
        record.expiry?.cancel()
        record.expiry = nil
        let chat = record.chat
        guard let index = questions[chat]?.firstIndex(where: { $0.tab == record.name }) else { return }
        let approval = questions[chat]!.remove(at: index)
        if questions[chat]?.isEmpty == true { questions[chat] = nil }
        scopes[approval.id] = nil
        if answer == .always {
            var next = policy
            next.allow(approval.url, project: record.tab.project)
            update(next)
        }
        let waiters = record.waiters
        record.waiters = []
        for waiter in waiters { waiter.resume(returning: (answer, reason)) }
        // After this tab's own answer, so that the others are answered after it.
        if answer == .anySite { allowAnySite(chat) }
    }
    /// The agent's own `open`: a site that has to be asked about is asked about before the tab navigates,
    /// so that the person's time to answer does not count against the page's time to load.
    private func clear(_ url: URL, _ record: Record, _ say: Speech) async throws {
        let site = Self.site(url)
        await LocalNames.look(at: url)
        if barred(record.chat, url) { throw Stop(.blocked, refuse(record, url, barring(record.chat, url)).words(say, own: true), logged: true) }
        if Self.web(url), record.visit == site { return }
        switch verdict(url, record.tab.project, in: record.chat) {
        case .allow: return
        case .deny:
            throw Stop(.blocked, refuse(record, url, .policy).words(say, own: true), logged: true)
        case .ask:
            let (answer, reason) = await ask(record, url)
            switch answer {
            // Always too: what the tab asks next is answered here, whatever the policy makes of the site meanwhile.
            case .once, .always, .anySite: record.visit = site
            case .deny: throw Stop(.blocked, refuse(record, url, reason).words(say, own: true), logged: true, again: reason.passes)
            }
        }
    }
    @discardableResult
    func refuse(_ record: Record, _ url: URL, _ reason: Refusal.Reason) -> Refusal {
        serial += 1
        let chat = record.chat
        var refusal = Refusal(serial: serial, url: url, site: Self.web(url) ? Self.site(url) : Self.display(url), reason: reason,
                              project: record.tab.project, patience: patience, tab: record.name)
        if reason == .site, case .site(let shut) = bar(chat, url) ?? blockedHere(chat, url) { refusal.shut = shut }
        (refusal.near, refusal.device) = (near.contains(chat), BrowserWall.device(url))
        let allowed = hosts(chat)
        (refusal.some, refusal.unsecured) = (!allowed.isEmpty, url.host(percentEncoded: false).map { allowed.contains($0.lowercased()) } == true)
        // A closed chat keeps nothing.
        guard reason != .closed else { return refusal }
        var list = refusals[chat] ?? []
        list.append(refusal)
        refusals[chat] = Array(list.suffix(10))
        if reason == .internet || reason == .site { visited(record, url, stopped: true) }
        if reason == .internet || reason == .site { say(unopened: barredWords(chat, url), chat) }
        if ![.closed, .off].contains(reason) { step(chat, .open, "Blocked \(Self.clip(refusal.site, 60))", ok: false, tab: record.name) }
        return refusal
    }

    // MARK: Commands

    /// Runs one command for a chat, and says in words what happened. Never throws: every failure is a reply.
    func perform(_ request: BrowserRequest, for chat: OpenChat) async -> BrowserReply {
        guard request.version == BrowserWire.version else {
            return .failure(request.id, .version,
                            "This shellstar-browser speaks version \(request.version) of the browser protocol and Shellstar speaks version "
                            + "\(BrowserWire.version). Start the chat again from Shellstar's window, so that it uses the helper that comes with this Shellstar.")
        }
        if request.command == .status, request.client == BrowserWire.listingClient {
            var reply = BrowserReply.success(request.id, "")
            // A picture is no use to a model that takes none, and some engines refuse the whole request for it.
            reply.without = (sees(chat) == false ? [BrowserCommand.screenshot.rawValue] : []) + (policy.scripts ? [] : [BrowserCommand.eval.rawValue])
            return reply
        }
        prune()
        // Questions about the browser itself never wait for a command that runs, such as a site the person is asked about.
        if [.status, .show].contains(request.command) || request.command == .tabs && Self.tabAction(request.arguments.action) == "list" {
            return await run(request, chat)
        }
        // While the person is asked whether to take over, a command that would change something waits outside the
        // lane, so that reading goes on meanwhile.
        let opener = request.command == .open && request.client == BrowserWire.openerClient
        if Self.changes(request), !opener, paused.contains(chat.id), let refused = await waited(request, chat) { return refused }
        // A read that comes meanwhile does not wait in the lane behind a command paused there: it runs beside it, as the
        // paused one does nothing to the page until the person answers.
        if !Self.changes(request), paused.contains(chat.id) { return await run(request, chat) }
        let previous = lanes[chat.id]?.last?.task, arrived = ContinuousClock.now
        let work = Task { @MainActor [weak self] () -> BrowserReply in
            _ = await previous?.value
            guard let self else { return .failure(request.id, .off, "Shellstar's browser has stopped. Go on without it.") }
            return await self.run(request, chat, since: arrived)
        }
        lanes[chat.id, default: []].append(Lane(task: work, changing: Self.changes(request)))
        let reply = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        lanes[chat.id]?.removeAll { $0.task == work }
        if lanes[chat.id]?.isEmpty == true { lanes[chat.id] = nil }
        return reply
    }
    /// `since`: when the request came, before it waited in the chat's lane.
    private func run(_ given: BrowserRequest, _ chat: OpenChat, since: ContinuousClock.Instant = .now) async -> BrowserReply {
        let (forgiven, ignored) = Self.forgiving(given)
        let say = Speech(forgiven.client)
        guard policy.enabled else { return .failure(forgiven.id, .off, say.off) }
        // A program opening its page while the person has the browser is not the agent: the dev-server part decides.
        // Only `open`: any other command is the agent's, whatever client it says it comes from.
        let opener = forgiven.command == .open && forgiven.client == BrowserWire.openerClient
        let changing = Self.changes(forgiven)
        // One that came into the lane before the person clicked waits here.
        if changing, !opener, paused.contains(chat.id), let refused = await waited(forgiven, chat, ignored: ignored) { return refused }
        if changing, owner(of: chat.id) == .user, !opener {
            return .failure(forgiven.id, .userControl, reply(chat.id, nil, ignored + [say.userControl]))
        }
        if Task.isCancelled { return .failure(forgiven.id, .failed, "The command was stopped before it began. Try it again.") }
        // The tab it is about: the one it names, else its ref's, else the agent's.
        let request: BrowserRequest, record: Record?
        do {
            (request, record) = try route(forgiven, chat, say)
        } catch {
            let (failure, text) = explain(error, forgiven, say)
            return .failure(forgiven.id, failure, reply(chat.id, nil, ignored + [text]))
        }
        // Anything else it does to the page makes the same click another try. A look at the page does not.
        if changing, !opener, ![.click, .press].contains(request.command) { still[chat.id] = nil }
        // Acting in a tab makes it the agent's, as it makes a tab a person's own.
        if changing, let record, !opener, request.command != .tabs { claim(record) }
        if let record, !opener { expectDialogs(record, request) }
        record?.acting += changing ? 1 : 0
        defer { record?.acting -= changing ? 1 : 0 }
        // The page runs as one in view while the agent reads it or works in it, wherever its window is.
        let attends = !opener && Self.attends(request.command) ? record : nil
        let drawn = await attends?.tab.attend() ?? true
        defer { attends?.tab.unattend() }
        // What it does now, for the mark and the pointer. A program's own `open` is not the agent's doing.
        let now = opener ? nil : Self.doing(request, request.arguments.element.flatMap { ref in record.flatMap { recalled($0, ref) } },
                                            tab: record?.name ?? "")
        if let now { begin(now, chat.id, record, request.command) }
        defer { if now != nil { end(chat.id, record) } }
        // Each of its steps waits while the person is asked whether to take over.
        let turn = changing && !opener ? Turn(hub: self, chat: chat.id, say: say) : nil
        do {
            let outcome = try await Turn.$current.withValue(turn) { try await execute(request, chat, record, say, since: since) }
            if changing, !opener { chat.stands(still[chat.id]?.max { $0.times < $1.times }) }
            if let stop = turn?.stop { throw stop }
            let ran = outcome.record ?? record
            // The person took over while it ran: it may not have done all it was asked, or it has, and only looked at what came of it.
            if Task.isCancelled, changing, owner(of: chat.id) == .user {
                return .failure(request.id, .userControl, reply(chat.id, ran, ignored + [say.takenDuring(partway: turn?.stepped == true)]), tab: ran?.name)
            }
            if let record, let words = closedUnder(record, request) {
                return .failure(request.id, .failed, reply(chat.id, record, ignored + [words]), tab: record.name)
            }
            if let summary = outcome.step, let ran, isOpen(ran) || request.command == .tabs {
                step(chat.id, request.command, summary, ok: true, tab: ran.name)
            }
            if ![.status, .tabs].contains(request.command) { calls[chat.id, default: [:]][changing] = Call(signature: Self.signature(request), failed: false) }
            // What a scroll has read is with the agent now.
            if request.command == .scroll, !Task.isCancelled { ran?.owed = nil }
            // A program's own `open` is answered to the program: the agent's news waits for the agent.
            if opener { return .success(request.id, (ignored + [outcome.text]).joined(separator: "\n")) }
            let undrawn = Self.attends(request.command) ? ran.flatMap { self.undrawn($0, late: !drawn, picture: outcome.image != nil) } : nil
            return .success(request.id, reply(chat.id, ran, ignored + [outcome.text] + (undrawn.map { [$0] } ?? []), status: request.command == .status), image: outcome.image,
                            tab: ran?.name ?? groups[chat.id]?.agentRecord?.name)
        } catch {
            if owner(of: chat.id) == .user, error is CancellationError || Task.isCancelled {
                return .failure(request.id, .userControl, reply(chat.id, record, ignored + [say.takenDuring(partway: turn?.stepped == true)]), tab: record?.name)
            }
            if let record, let words = closedUnder(record, request) {
                return .failure(request.id, .failed, reply(chat.id, record, ignored + [words]), tab: record.name)
            }
            // A ref the page no longer has, or a page that took too long: the reply shows the page as it is now,
            // so that the next call can use it without a snapshot first.
            var sight: String?
            if let lost = error as? BrowserError, Self.showing(lost), let record, isOpen(record) {
                sight = await self.sight(record, say)
            }
            var (failure, text) = explain(error, request, say, sight: sight)
            // A program's own `open` that did not happen is not the agent's step: the helper hands it on.
            if opener { return .failure(request.id, failure, (ignored + [text]).joined(separator: "\n")) }
            let logged = (error as? Stop)?.logged ?? false
            // One that the person has stopped, or that nobody waits for any more, has not failed.
            let stopped = error is CancellationError || Task.isCancelled
            if !logged, let record, isOpen(record), let summary = stopped ? "Stopped" : attempt(request, record) {
                step(chat.id, request.command, summary, ok: stopped, tab: record.name)
            }
            // The same call that failed just before fails again: a small model otherwise sends it over and over. Not
            // a wait or a page that took too long: waiting again for what has not come yet is no mistake.
            // Nor a site that the person has yet to answer for. A look at the page between the two is no other call.
            let signature = Self.signature(request), late = failure == .timeout || (error as? Stop)?.again == true
            if ![.userControl, .off, .version].contains(failure) {
                if !late, calls[chat.id]?[changing] == Call(signature: signature, failed: true) { text = "This exact call failed before. Change it:\n" + text }
                calls[chat.id, default: [:]][changing] = Call(signature: signature, failed: !late)
            }
            return .failure(request.id, failure, reply(chat.id, record, ignored + [text]), tab: record?.name)
        }
    }
    /// What the agent hears when the page had not drawn itself by the time it was read: once, until it has, and with every
    /// picture. `late`: it had not as the command began.
    private func undrawn(_ record: Record, late: Bool, picture: Bool) -> String? {
        guard late || record.tab.late else {
            record.undrawn = false
            return nil
        }
        defer { record.undrawn = true }
        return record.undrawn && !picture ? nil : Self.undrawnWords
    }
    nonisolated static let undrawnWords = "The page had not drawn itself yet, as this Mac is busy or its display is off: a chart, a picture or what comes in with a movement may be missing. If you miss something, look again in a moment."
    /// Whether a command reads the page or works in it. The others are answered from what the app keeps.
    nonisolated static func attends(_ command: BrowserCommand) -> Bool {
        ![.status, .show, .tabs, .console, .network, .clearData].contains(command)
    }
    /// Waits for the person's answer to the question over the page, for a command that would change something.
    /// Nil when it may go on, or when the person took over, which the caller answers as it does any command then.
    private func waited(_ request: BrowserRequest, _ chat: OpenChat, ignored: [String] = []) async -> BrowserReply? {
        let say = Speech(request.client)
        switch await awaitAnswer(chat.id) {
        case .goOn, .takenOver: return nil
        case .late: return .failure(request.id, .timeout, reply(chat.id, nil, ignored + [say.unanswered(patience)]))
        case .stopped: return .failure(request.id, .failed, "The command was stopped before it began. Try it again.")
        }
    }
    /// The reply's text: with two tabs or more, the tab it is about first, then what the agent has not heard yet of
    /// the tabs, then the lines.
    private func reply(_ chat: UUID, _ record: Record?, _ lines: [String], status: Bool = false) -> String {
        var head: [String] = []
        if !status, let record, (groups[chat]?.order.count ?? 0) >= 2 { head.append("Tab \(record.name).") }
        head += news(chat)
        // What happened meanwhile elsewhere, such as a clear in another chat, comes last.
        let lacks = status ? [] : record.map(missingWords) ?? []
        return (head + lines + lacks + dialogNews(chat) + (notes.removeValue(forKey: chat) ?? [])).joined(separator: "\n")
    }
    /// What a call is, to tell the same one sent again.
    nonisolated static func signature(_ request: BrowserRequest) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let arguments = (try? encoder.encode(request.arguments)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return request.command.rawValue + " " + arguments
    }
    /// Words a model puts in a parameter it was not asked to fill: `scope: "all"` means the whole page.
    nonisolated static let placeholders: Set<String> = ["all", "page", "body", "document", "root", "none", "null"]
    /// The request with placeholder values taken as left out, and a line for each that says so. Nothing that changes
    /// what an action does is guessed.
    nonisolated static func forgiving(_ request: BrowserRequest) -> (BrowserRequest, [String]) {
        var request = request, said: [String] = []
        // No command waits longer than a minute, so a thousand and more is meant as other tools take it.
        if let given = request.arguments.timeout, given.isFinite, given >= 1000 {
            request.arguments.timeout = given / 1000
            said.append("Read timeout \(number(given)) as milliseconds: timeout is in seconds.")
        }
        if [.snapshot, .text].contains(request.command), let scope = request.arguments.scope {
            let word = scope.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if word.isEmpty {
                request.arguments.scope = nil
            } else if placeholders.contains(word) {
                request.arguments.scope = nil
                said.append("Ignored scope \(quoted(scope, 20)): leave scope out for the whole page.")
            } else if word.hasPrefix("t"), !word.contains(":"), let name = tabName(word),
                      (Self.word(request.arguments.tab).flatMap { Self.tabName($0) } ?? name) == name {
                // `scope: "t2"` is a tab, not a part of the page: refs are e12 or t2:e12, never t2 alone.
                request.arguments.scope = nil
                request.arguments.tab = name
                said.append("Read scope \(quoted(scope, 20)) as tab \(name): scope takes a ref, tab a tab.")
            }
        }
        meant(&request, &said)
        if request.command == .wait, let ref = word(request.arguments.ref), !isRef(ref),
           word(request.arguments.text) == nil, word(request.arguments.url) == nil {
            (request.arguments.ref, request.arguments.text) = (nil, ref)
            said.append("Took ref \(quoted(ref, 40)) as text: waited for it to show.")
        }
        if request.command == .wait, let ref = word(request.arguments.ref),
           word(request.arguments.text) != nil || word(request.arguments.url) != nil {
            request.arguments.ref = nil
            let alone = word(request.arguments.text) == nil ? "the URL" : word(request.arguments.url) == nil ? "the text" : "the text and the URL"
            said.append("Ignored ref \(quoted(ref, 20)): waited for \(alone) alone.")
        }
        return (request, said)
    }
    /// Values other tools and people have for the same thing, where they mean nothing else: a phone by its maker's name, a
    /// tab to switch to. Each is said.
    private nonisolated static func meant(_ request: inout BrowserRequest, _ said: inout [String]) {
        func take(_ name: String, _ given: String, _ meaning: String) { said.append("Took \(name) \(quoted(given, 30)) as \(meaning).") }
        switch request.command {
        case .resize:
            if let given = word(request.arguments.device), BrowserViewport.named(given) == nil {
                if let size = BrowserViewport.measures(given) {
                    request.arguments.device = nil
                    (request.arguments.width, request.arguments.height) = size
                    take("device", given, "a width and height")
                } else if let device = BrowserViewport.near(given) {
                    request.arguments.device = device
                    take("device", given, device)
                }
            }
        case .tabs:
            guard let given = word(request.arguments.action) else {
                // An address alone is a tab to open: the list takes none.
                if word(request.arguments.url) != nil {
                    request.arguments.action = "new"
                    said.append("Took a url without an action as new.")
                }
                return
            }
            let action: String? = switch given.lowercased() {
            case "open", "create", "add": "new"
            case "switch", "activate", "focus": "select"
            case "remove", "delete": "close"
            default: nil
            }
            if let action {
                request.arguments.action = action
                take("action", given, action)
            }
        case .scroll:
            guard let given = word(request.arguments.direction)?.lowercased() else { return }
            if ["bottom", "end"].contains(given) { (request.arguments.direction, request.arguments.to) = ("down", request.arguments.to ?? "end") }
            if ["top", "start"].contains(given) { (request.arguments.direction, request.arguments.amount) = ("up", 20) }
        default: break
        }
    }
    /// Failures after which the page as it is now helps more than words.
    nonisolated static func showing(_ error: BrowserError) -> Bool {
        switch error {
        case .staleRef, .noElement, .timeout: true
        default: false
        }
    }
    /// Whether the tab is still one of its chat's.
    func isOpen(_ record: Record) -> Bool {
        groups[record.chat]?.order.contains { $0 === record } == true
    }
    private func execute(_ request: BrowserRequest, _ chat: OpenChat, _ record: Record?, _ say: Speech,
                         since: ContinuousClock.Instant) async throws -> Outcome {
        let arguments = request.arguments
        switch request.command {
        case .status: return status(chat, say)
        case .tabs: return try await tabCommand(arguments, chat, say)
        case .show:
            // A tab named comes to the front. Without one, the pane shows what it showed.
            let showing = Self.word(arguments.tab) != nil ? record : nil
            let shownRecord = showing ?? front(chat)
            if let showing { bringForward(showing) }
            shown.insert(chat.id)
            let words = (groups[chat.id]?.order.count ?? 0) >= 2 ? "The browser shows \(shownRecord.name) beside the chat now." : "The browser shows beside the chat now."
            return Outcome(words + " The person can watch, and take it over.", record: shownRecord)
        // A program in the chat opening its page, as it would open a web browser: not the agent's step.
        case .open where request.client == BrowserWire.openerClient: return try await openForProgram(arguments, chat, say, since: since)
        case .open: return try await openPage(arguments, chat, record, say)
        // Before a page too: the agent may choose the size first.
        case .resize: return try await resize(arguments, chat, record, say)
        // Without a page too, for a site named or every site.
        case .clearData: return try await clearDataCommand(arguments, chat, record, say)
        case .wait where arguments.text == nil && arguments.element == nil && arguments.url == nil:
            return try await pause(arguments)
        default: break
        }
        guard let tab = record, tab.page.url != nil else { throw Stop(.failed, say.noPage) }
        // A page that shows a dialog answers nothing. What the app itself keeps can still be read.
        if ![.console, .network].contains(request.command) { try meetDialog(tab, say) }
        switch request.command {
        case .back, .forward, .reload: return try await history(request.command, arguments, chat, tab, say)
        case .snapshot: return try await snapshot(arguments, chat, tab, say)
        case .find: return try await look(arguments, chat, tab, say)
        case .click: return try await click(arguments, chat, tab, say)
        case .fill: return try await fill(arguments, chat, tab, say)
        case .type: return try await typeText(arguments, chat, tab, say)
        case .press: return try await press(arguments, chat, tab, say)
        case .select: return try await choose(arguments, chat, tab, say)
        case .scroll: return try await scroll(arguments, chat, tab, say)
        case .wait: return try await waitFor(arguments, chat, tab, say)
        case .text: return try await readText(arguments, tab.page, say)
        case .console: return readConsole(tab, say)
        case .network: return readNetwork(arguments, tab, say)
        case .screenshot: return try await screenshot(arguments, tab.page)
        case .eval: return try await runScript(arguments, chat, tab, say)
        case .status, .show, .open, .resize, .tabs, .clearData: throw Stop(.failed, "That command was handled already.")
        }
    }

    private func status(_ chat: OpenChat, _ say: Speech) -> Outcome {
        var lines: [String] = []
        let group = groups[chat.id], agent = group?.agentRecord
        if let group, group.order.count >= 2 {
            lines.append(tabList(group, say))
        } else if let page = agent?.page, let url = page.url {
            lines.append(BrowserPolicy.untrusted(Self.pageLine(title: page.title, url: url), source: Self.display(url)))
            if page.loading { lines.append("It is still loading.") }
        } else {
            lines.append("No page is open yet. Open one with \(say.tool(.open)), for example the project's dev server.")
        }
        lines.append(owner(of: chat.id) == .user
                     ? "The person has the browser now: wait until they hand it back, or ask them in the chat. When they write to you there, the browser is yours again."
                     : paused.contains(chat.id)
                     ? "The person clicked in the page and is being asked whether to take over. Your actions wait for their answer; reading works."
                     : "You have the browser. The person can watch, and take it over.")
        if let agent, let line = viewportLine(agent) { lines.append(line) }
        lines.append(shown.contains(chat.id) ? "The browser shows beside the chat." : "The browser is hidden: \(say.tool(.show)) shows it to the person.")
        let several = (group?.order.count ?? 0) >= 2
        for dialog in dialogs[chat.id] ?? [] {
            lines.append("The page\(several ? " in \(dialog.tab)" : "") shows the person a dialog and answers nothing until they have answered it:")
            lines.append(BrowserPolicy.untrusted(dialog.line, source: dialog.site))
        }
        for approval in questions[chat.id] ?? [] {
            lines.append("Waiting for the person to allow \(approval.site)" + (several ? " in \(approval.tab)." : "."))
        }
        if !offline.contains(chat.id), let sites = shut[chat.id], !sites.isEmpty { lines.append(BrowserWall.agent(sites)) }
        if offline.contains(chat.id) {
            lines.append(offlineWords(chat.id))
        } else if anySite.contains(chat.id) {
            lines.append("The person allowed any site for this chat: sites beyond this Mac open without asking until the chat closes.")
        } else if policy.anySite {
            lines.append("The person's settings let sites beyond this Mac open without asking.")
        }
        return Outcome(lines.joined(separator: "\n"))
    }

    private func openPage(_ arguments: BrowserArguments, _ chat: OpenChat, _ record: Record?, _ say: Speech) async throws -> Outcome {
        guard let raw = arguments.url?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            throw Stop(.badRequest, "\(say.tool(.open)) needs a url, for example http://localhost:5173.")
        }
        // A page's name alone is a page of the project, never a site.
        let named = try await projectPage(raw, chat, on: record?.page.url)
        guard let url = named ?? Self.address(raw, relativeTo: record?.page.url) else {
            throw Stop(.badRequest, "\"\(Self.clip(Self.line(raw), 80))\" is not an address the browser can open. Give one like http://localhost:5173 or https://example.com.")
        }
        // One word is a page of the project before it is a computer on the network.
        if let current = record?.page.url, let path = Self.path(raw, on: current) {
            let text = try await load(path, in: record ?? agentTab(chat), arguments, say)
            return Outcome("Took \(Self.quoted(raw, 40)) as \(Self.display(path)).\n" + text, step: "Opened \(Self.clip(Self.display((record?.page.url) ?? path), 80))", record: record)
        }
        let fresh = groups[chat.id]?.order.isEmpty ?? true
        let tab = record ?? agentTab(chat)
        // The person sees the agent's browser from its first page on.
        if fresh { shown.insert(chat.id) }
        let text = try await load(url, in: tab, arguments, say)
        return Outcome((named == nil ? "" : "Took \(Self.quoted(raw, 60)) as \(Self.display(url)).\n") + text,
                       step: "Opened \(Self.clip(Self.display(tab.page.url ?? url), 80))", record: tab)
    }
    /// The agent's page in a tab, asked about first where the policy says so. The reply lists the page.
    func load(_ url: URL, in tab: Record, _ arguments: BrowserArguments, _ say: Speech, done: String? = nil) async throws -> String {
        let page = tab.page
        try await clear(url, tab, say)
        // A tab made for this page was not there yet when the command began.
        await tab.tab.attend()
        defer { tab.tab.unattend() }
        let mark = mark(tab)
        let limit = Self.seconds(arguments.timeout, standard: 20, ceiling: 60)
        do {
            try await page.open(url, timeout: .seconds(limit))
        } catch {
            if let refusal = refused(tab, since: mark) { throw blocked(refusal, asked: url, say) }
            let late = (error as? BrowserError).map { if case .timeout = $0 { true } else { false } } ?? false
            throw Self.opening(error, url, seconds: limit, say, sight: late && page.url != nil ? await sight(tab, say) : nil)
        }
        // Once a page has come, a site it went on to that was refused is the page's doing, and `finish` says so.
        if page.generation == mark.generation, let refusal = refused(tab, since: mark) { throw blocked(refusal, asked: url, say) }
        return await finish(tab, mark, settle: nil, done: done ?? "Opened \(Self.display(url)).", whole: true, say: say)
    }
    private func history(_ command: BrowserCommand, _ arguments: BrowserArguments, _ chat: OpenChat, _ tab: Record,
                         _ say: Speech) async throws -> Outcome {
        let page = tab.page
        let mark = mark(tab)
        let limit = Self.seconds(arguments.timeout, standard: command == .reload ? 20 : 10, ceiling: 60)
        do {
            switch command {
            case .back: try await page.back(timeout: .seconds(limit))
            case .forward: try await page.forward(timeout: .seconds(limit))
            default: try await page.reload(timeout: .seconds(limit))
            }
        } catch {
            if let refusal = refused(tab, since: mark) { throw blocked(refusal, asked: nil, say) }
            throw error
        }
        if page.generation == mark.generation, let refusal = refused(tab, since: mark) { throw blocked(refusal, asked: nil, say) }
        let moved = page.generation != mark.generation || page.url != mark.url
        let (done, summary): (String, String) = switch command {
        case .back: (moved ? "Went back." : "Nothing changed: there is no earlier page to go back to.", "Went back")
        case .forward: (moved ? "Went forward." : "Nothing changed: there is no later page to go forward to.", "Went forward")
        default: ("Reloaded the page.", "Reloaded")
        }
        let text = await finish(tab, mark, settle: nil, done: done, whole: moved || command == .reload, say: say)
        return Outcome(text, step: summary)
    }

    private func snapshot(_ arguments: BrowserArguments, _ chat: OpenChat, _ tab: Record, _ say: Speech) async throws -> Outcome {
        let page = tab.page
        let scope = try Self.ref(arguments.scope, say)
        let limit = Self.clamp(arguments.amount, standard: 200, 1 ... 1000)
        var snapshot = try await page.snapshot(scope: scope, all: arguments.all ?? false || scope == nil, limit: limit)
        remember(tab, snapshot.elements)
        // The whole list is what the agent now knows of the page: the next action's changes are against it, its text's too.
        if scope == nil { tab.view = View(snapshot, generation: page.generation, said: tab.view?.words ?? []) }
        // Without the text, a long page looks like one that has nothing but its links.
        let wordy = arguments.all != true && scope == nil && (snapshot.left || snapshot.context.reduce(0) { $0 + $1.count } > 400)
        if arguments.all != true { (snapshot.context, snapshot.anchors) = ([], []) }
        var text = BrowserPolicy.untrusted(snapshot.render(), source: Self.display(page.url))
        if !snapshot.folds.isEmpty { text += "\n" + Left.rows(snapshot.folds.reduce(0) { $0 + $1.rows }).words(say) }
        if snapshot.boxes.contains(where: \.partly) { text += "\n" + Left.part.words(say) }
        if wordy, !snapshot.elements.isEmpty { text += "\n" + Left.text.words(say) }
        if snapshot.elements.isEmpty {
            text += "\nNo controls were found\(scope == nil ? "" : " in \(scope!)"). Read the page with \(say.tool(.text)), or wait for it to load with \(say.tool(.wait))."
        }
        return Outcome(text, step: scope.map { "Read the controls in \($0)" } ?? "Read the page's controls")
    }
    private func look(_ arguments: BrowserArguments, _ chat: OpenChat, _ tab: Record, _ say: Speech) async throws -> Outcome {
        let page = tab.page
        let role = Self.word(arguments.role), name = Self.word(arguments.name), text = Self.word(arguments.text)
        guard role != nil || name != nil || text != nil else {
            throw Stop(.badRequest, "Say what to find: a role (button, link, textbox…), a name, or a text, for example role button and name Save.")
        }
        let limit = Self.clamp(arguments.amount, standard: 20, 1 ... 200)
        var found = try await page.find(role: role, name: name, text: text, limit: limit)
        // The name of a button with a word of its row, `Delete #1042`, as `ref` takes it: no element has those words, or
        // only the text of a whole table, where they stand next to each other by chance.
        if found.allSatisfy({ $0.plain == true }), let words = text ?? name, words.contains(where: \.isWhitespace),
           let one = (try? await page.locate(words, field: false))?.found {
            found = [one]
        }
        let what = Self.sought(role: role, name: name, text: text)
        guard !found.isEmpty else {
            if let sight = await sight(tab, say) {
                throw Stop(.noElement, "Nothing on the page matches \(what). If it comes later, wait for it with \(say.tool(.wait)). The page as it is now:\n" + sight)
            }
            throw Stop(.noElement, "Nothing on the page matches \(what). Take a snapshot to see what is there, or wait for it with \(say.tool(.wait)).")
        }
        learn(tab, found)
        let head = PageSnapshot(url: page.url?.absoluteString ?? "", title: page.title, elements: []).render().components(separatedBy: "\n")[0]
        let lines = ([head] + found.flatMap { [$0.placedLine] + ($0.row?.line(of: $0).map { [$0] } ?? []) }).joined(separator: "\n")
        return Outcome(BrowserPolicy.untrusted(lines, source: Self.display(page.url)), step: "Looked for \(Self.clip(what, 60))")
    }

    private func click(_ arguments: BrowserArguments, _ chat: OpenChat, _ tab: Record, _ say: Speech) async throws -> Outcome {
        let page = tab.page
        let mark = await ready(tab)
        let given = Self.word(arguments.how)?.lowercased()
        guard let how = given == nil || given == "click" ? .plain : given.flatMap(BrowserClick.init) else {
            throw Stop(.badRequest, "how is double, right or hover. Leave it out for a click.")
        }
        if let ref = try await place(arguments.ref, tab, say) {
            let target = try await aim(ref, tab)
            // The pointer goes to a control that is disabled too: what it shows there may say why it is.
            if how != .hover || !target.visible || target.covered { try await obstacle(target, ref, tab, say, acting: "clicked") }
            // Its list is the system's menu, which no reply shows: a click said that nothing changed, and the form went on
            // with the option it had. One that shows its options in the page opens none, and is clicked like the rest.
            if target.tag.lowercased() == "select", !target.listed, how != .hover {
                throw Stop(.failed, "\(ref) is a select, so it was not clicked. Choose in it with \(say.tool(.fill)): give the option you want as text.")
            }
            // The name as the page has it at the click, not as an older view said it: `Cart (3)`, not `Cart (0)`.
            let name = target.name.isEmpty ? recalled(tab, ref)?.name ?? "" : target.name
            let role = target.role.isEmpty ? recalled(tab, ref)?.role ?? "" : target.role
            // Of several with its name, which one it was: read now, as the click may take it away.
            let beside = Self.word(recalled(tab, ref)?.near)
            if !name.isEmpty { refine(how.doing + " " + Self.curly(name, 40), tab) }
            page.mark(target)
            let awaiting = await expectable(arguments.waitFor, page)
            let doubt = try await press(CGPoint(x: target.x, y: target.y), how, on: ref, tab, since: mark, say)
            if how == .plain || how == .double, let link = target.link.flatMap(URL.init(string:)) { tab.tab.refuseLink(link) }
            // The click may move what it clicked, with a message put above it: the outline goes with it, at once and
            // again once the page settles.
            await page.follow(ref)
            // One line says what was done: with the element's name, it goes between the markers, which the name needs.
            let named = !name.isEmpty && !role.isEmpty
            let text = await finish(tab, mark, settle: Self.long, done: named ? nil : "\(how.done) \(ref).", effect: true,
                                    facts: (named ? ["\(how.done): \(Self.clip(Self.line(role), 30)) \(Self.quoted(name, 80)) [\(ref)]"] : [])
                                        + (beside.map { ["It stands beside: " + Self.quoted($0, 80)] } ?? []) + (doubt.map { [$0] } ?? []),
                                    awaiting: awaiting.text, shownBefore: awaiting.shown, acted: how == .hover ? nil : ref, follow: true,
                                    step: Step(at: "\(how) \(ref)", name: name, role: role, counted: how != .hover), say: say)
            return Outcome(text, step: how.done + " " + (name.isEmpty ? Self.called(recalled(tab, ref), ref) : Self.quoted(Self.clip(Self.line(name), 40))))
        }
        guard let x = arguments.x, let y = arguments.y else {
            throw Stop(.badRequest, "Say what to click: its name on the page, a ref from the latest snapshot (like e3), or x and y.")
        }
        guard x.isFinite, y.isFinite, x >= 0, y >= 0, x < 100_000, y < 100_000 else {
            throw Stop(.badRequest, "x and y are a point in the page's visible part, in CSS pixels from its top left, such as 120 and 340.")
        }
        let size = page.viewport
        if size.width > 0, size.height > 0, x > size.width || y > size.height {
            throw Stop(.badRequest, "\(Self.number(x)), \(Self.number(y)) is outside the visible part of the page, which is \(Self.number(size.width))×\(Self.number(size.height)). Scroll first, or click by ref.")
        }
        // As by its ref: its list is the system's menu, which opens over all windows and holds the app until somebody closes it.
        if how != .hover, let there = await probe(page, at: CGPoint(x: x, y: y)), ["select", "option"].contains(there.tag.lowercased()), !there.listed {
            throw Stop(.failed, "At \(Self.number(x)), \(Self.number(y)) is a select, so it was not clicked. Choose in it with \(say.tool(.fill)): give its name, and the option you want as text.")
        }
        page.mark(nil)
        let awaiting = await expectable(arguments.waitFor, page)
        await page.watch()
        await page.click(at: CGPoint(x: x, y: y), how)
        let point = "\(Self.number(x)), \(Self.number(y))"
        let text = await finish(tab, mark, settle: Self.long, done: "\(how == .hover ? "Pointed" : how.done) at \(point).", effect: true, awaiting: awaiting.text, shownBefore: awaiting.shown,
                                step: Step(at: "\(how) \(point)", counted: how != .hover), say: say)
        return Outcome(text, step: "\(how == .hover ? "Pointed" : how.done) at \(point)")
    }
    /// A click on an element. The page may move as the pointer comes, so that the press meets something else: it is let go beside
    /// that, so that nothing is clicked. It is not made again: what the page has done meanwhile nobody knows, and an order
    /// placed twice is worse than a click that the agent hears it has to make. Only a `field` to type into, which takes nothing
    /// but the focus, is gone after, as a list that opens above it may push it down.
    /// Gives what is not certain of one that was made.
    @discardableResult private func press(_ point: CGPoint, _ how: BrowserClick = .plain, on ref: String, field: Bool = false, _ tab: Record, since mark: Mark? = nil, _ say: Speech) async throws -> String? {
        let page = tab.page, mark = mark ?? self.mark(tab)
        guard var met = await page.click(at: point, how, on: ref) else { return nil }
        // Pressed once, a field may have opened a list, which a second press would close: whether it has the focus says the rest.
        if field, met.press == .it || met.unheard == true, (try? await page.focused())?.ref == ref { return nil }
        if met.unheard == true, !field {
            return "The page was at work at the click and has not said what it met, so it may not have reached \(ref), or not yet. See whether it did before another."
        }
        // Whether the page has acted on the press alone nobody knows.
        if how != .right, met.press == .it, !field {
            return (met.anew ? "The page drew it anew between the press and the release" : "It moved between the press and the release") + ", so the click may not have reached it. See whether it did before another."
        }
        for _ in 0 ..< 2 where field && met.press != .it && met.click != .other {
            await page.settle(timeout: .milliseconds(300))
            guard let there = try? await aim(ref, tab), there.visible, !there.covered else { break }
            guard let again = await page.click(at: CGPoint(x: there.x, y: there.y), how, on: ref) else { return nil }
            met = again
        }
        let verb = switch how { case .plain: "clicked"; case .double: "double-clicked"; case .right: "right-clicked"; case .hover: "pointed at" }
        let done = "\(ref) was not \(verb): " + (!met.pressed ? "it is gone from where it was as the pointer came to it. Nothing was clicked. Look for it again, by its name or with \(say.tool(.snapshot))."
            : met.unheard == true ? "the page is at work and has not said what the click met." : "the page moved as the pointer came to it. " + (met.click == .other ? "Something else was clicked." : how == .right ? "The menu of something else may have been asked for." : "What the pointer met in its place was not clicked.")
                + " If \(ref) is still what you want, click it again.")
        // What it brought is told here, and not with the next step.
        _ = tab.tab.takeMenu()
        let text = await finish(tab, mark, settle: Self.long, done: done, effect: true, facts: met.other.map { ["The pointer met: " + Self.clip(Self.line($0), 120)] } ?? [],
                                step: Step(at: "\(how) \(ref)", counted: false), say: say)
        throw Stop(.failed, text, again: true)
    }
    /// The ref of what the agent named: a ref as it is, or the one element that has the name on the page, as a snapshot
    /// writes it. Where several have it, or none, the reply says which there are, and nothing is done: the agent is
    /// never given another element than the one it named.
    private func place(_ given: String?, _ tab: Record, _ say: Speech, field: Bool = false) async throws -> String? {
        guard let name = Self.word(given) else { return nil }
        if Self.isRef(name) { return try Self.ref(name, say) }
        let match = try await tab.page.locate(name, field: field)
        if let found = match.found {
            // A list of the page has the radio buttons and not their group: known as one of its controls, it would seem gone.
            if found.role == "radiogroup" { remember(tab, [found]) } else { learn(tab, [found]) }
            return found.ref
        }
        remember(tab, match.some)
        let what = Self.quoted(name, 60), list = match.some.map(\.placedLine).joined(separator: "\n")
        if match.count > 1 {
            // An example with words of the second one's: they are the page's, so they go with the list.
            let beside = match.some.dropFirst().first?.near.flatMap { near in near.split(separator: " ").first { $0.contains(where: \.isNumber) } ?? near.split(separator: " ").first }
            let example = beside.map { "\nSuch as: " + Self.quoted("\(match.some[1].name) \($0)", 60) } ?? ""
            let more = match.count > match.some.count ? "\n… \(match.count - match.some.count) more" : ""
            throw Stop(.noElement, "\(match.count) \(field ? "fields" : "elements") fit \(what), so nothing was done. Use the ref of the one you mean, or its name with words that stand beside it:\n"
                       + BrowserPolicy.untrusted(list + more + example, source: Self.display(tab.page.url)))
        }
        let selector = name.range(of: #"^[#.\[]|[>=]|^//"#, options: .regularExpression) != nil
        let start = "Nothing on the page is called \(what)" + (selector ? ". CSS selectors are not taken: give a name as the page shows it, or a ref." : ".")
        // What the list of the page shows under that name is not denied: it says what it is, and what to do with it.
        if field, let other = (try? await tab.page.locate(name, field: false))?.found {
            learn(tab, [other])
            throw Stop(.noElement, "\(what) is no field that can be filled. Click it with \(say.tool(.click)):\n" + BrowserPolicy.untrusted(other.placedLine, source: Self.display(tab.page.url)))
        }
        if !field, let texts = try? await tab.page.find(role: nil, name: nil, text: name, limit: 3).filter({ $0.plain == true && $0.name.lowercased() == name.lowercased() }), texts.count == 1 {
            remember(tab, texts)
            throw Stop(.noElement, "\(what) is text on the page, not a control, so nothing was done. To act there all the same, use its ref:\n" + BrowserPolicy.untrusted(texts[0].placedLine, source: Self.display(tab.page.url)))
        }
        if !match.some.isEmpty {
            throw Stop(.noElement, start + " These come near:\n" + BrowserPolicy.untrusted(list, source: Self.display(tab.page.url)))
        }
        guard let sight = await sight(tab, say) else { throw Stop(.noElement, start + " Take a snapshot to see what is there.") }
        throw Stop(.noElement, start + " The page as it is now:\n" + sight)
    }
    /// Where an element is, scrolled into view, right before something is done to it. One in a row of a long table that no
    /// list has shown yet brings the row along, so that only what the step changes in it is told.
    private func aim(_ ref: String, _ tab: Record) async throws -> PageTarget {
        let target = try await tab.page.target(ref)
        if let row = target.row { learn(tab, [PageElement(ref: ref, role: target.role, name: target.name, row: row)], itself: false) }
        return target
    }
    /// Why an element cannot be acted on as a person would, or nothing.
    private func obstacle(_ target: PageTarget, _ ref: String, _ tab: Record, _ say: Speech, acting: String,
                          covering: Bool = true) async throws {
        let page = tab.page
        guard target.visible else {
            throw Stop(.failed, "\(ref) is on the page but not visible, so it cannot be \(acting). It may be in a closed menu, tab or dialog: open that first, then take a new snapshot.")
        }
        guard target.enabled else {
            throw Stop(.failed, "\(ref) is disabled. The page may want something else first, such as a required field: take a new snapshot to see.", passing: true)
        }
        guard covering, target.covered else { return }
        var text = "\(ref) is covered by something else, so a click would land on that instead."
        if let top = await probe(page, at: CGPoint(x: target.x, y: target.y)) {
            text += "\n" + BrowserPolicy.untrusted("On top of it: " + top.description, source: Self.display(page.url))
        }
        text += "\nClose what is in the way first (a dialog often closes with Escape or its close button), then take a new snapshot."
        throw Stop(.failed, text)
    }

    private func fill(_ arguments: BrowserArguments, _ chat: OpenChat, _ tab: Record, _ say: Speech) async throws -> Outcome {
        if var fields = arguments.fields, !fields.isEmpty {
            if let ref = Self.word(arguments.ref), let text = arguments.text { fields.append(BrowserField(name: ref, value: text)) }
            return try await form(fields, chat, tab, say)
        }
        guard let ref = try await place(arguments.ref, tab, say, field: true) else {
            throw Stop(.badRequest, "\(say.tool(.fill)) needs a field, by its name or ref (like e4), and the text to put in it, or fields for a whole form.")
        }
        guard let text = arguments.text else {
            throw Stop(.badRequest, "\(say.tool(.fill)) needs the text to put in \(ref). Give an empty text to clear the field.")
        }
        let mark = mark(tab), known = Set(tab.view?.order ?? []), before = recalled(tab, ref)
        let around = (try? await tab.page.around([ref], texts: [text]))?.first ?? PageSurroundings()
        let put = try await put(text, into: ref, tab, say)
        let given = Given(ref: ref, called: Self.called(recalled(tab, ref), ref), around: around, before: before?.value ?? "", after: put.now, typed: put.typed, on: put.on)
        let kept = tab.page.generation == mark.generation ? try await keep([given], besides: known, left: .now, alone: true, tab, say) : Kept()
        guard kept.lost.isEmpty else {
            step(chat.id, .fill, "Could not fill \(given.called)", ok: false, tab: tab.name)
            throw Stop(.failed, await finish(tab, mark, settle: Self.short, done: "The page did not keep what was typed into \(ref).", facts: kept.facts, say: say), logged: true)
        }
        // The first of a form's fields filled alone: what else the form has is named, once a page. A model that was asked for
        // more than the text sends the form without it otherwise, with the option that was chosen before.
        let listed = (tab.view?.order ?? []).compactMap { tab.known?.elements[$0] }
        let left = tab.told == tab.page.generation ? [] : Self.unfilled(listed, besides: [ref])
        if !left.isEmpty { tab.told = tab.page.generation }
        let chosen = put.chosen || kept.chosen
        var reply = await finish(tab, mark, settle: chosen ? Self.long : Self.short, done: put.done, effect: chosen,
                                 facts: put.facts + kept.facts + (left.isEmpty ? [] : ["Not filled yet: " + left.joined(separator: ", ")]), say: say)
        if left.count > 1 {
            reply += "\n\(say.tool(.fill)) fills several in one call, boxes too, with fields: {\"name of a field\": \"its text\", \"name of a box\": true}."
        }
        return Outcome(reply, step: put.step)
    }
    /// A whole form: each field as `fill` alone does it, seen by the person one by one, in the order they stand on the page.
    /// Then one reply. Nothing is sent. The first field that does not take its value ends it, and the reply says what
    /// was filled before.
    private func form(_ fields: [BrowserField], _ chat: OpenChat, _ tab: Record, _ say: Speech) async throws -> Outcome {
        let page = tab.page, mark = mark(tab)
        guard fields.count <= Self.mostFields else { throw Stop(.badRequest, "That is more than \(Self.mostFields) fields. Fill the form in parts.") }
        func name(_ field: BrowserField) -> String { Self.clip(Self.line(field.name), 40) }
        func go() throws {
            if let stop = Turn.current?.stop { throw stop }
            try Task.checkCancellation()
        }
        // Where each is. One that is not there yet may come with another's value, as a state does with its country.
        var ready: [(field: BrowserField, ref: String)] = [], later: [BrowserField] = [], missing: [String: Error] = [:]
        for field in fields {
            do {
                guard let ref = try await place(field.name, tab, say, field: true) else { throw Stop(.badRequest, "A field has no name.") }
                if let twice = ready.first(where: { $0.ref == ref }) {
                    throw Stop(.badRequest, "\(name(twice.field)) and \(name(field)) are the same field, \(ref), so nothing was filled.")
                }
                ready.append((field, ref))
            } catch let stop as Stop where stop.failure == .noElement {
                later.append(field)
                missing[field.name] = stop
            }
        }
        if ready.isEmpty, let first = later.first, let why = missing[first.name] { throw why }
        let start = await sight(page), listed = start?.elements ?? [], order = listed.map(\.ref)
        let around = Dictionary(zip(ready.map(\.ref), (try? await page.around(ready.map(\.ref), texts: ready.map(\.field.value))) ?? []), uniquingKeysWith: { first, _ in first })
        let places = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        ready.sort { places[$0.ref] ?? .max < places[$1.ref] ?? .max }
        var filled: [String] = [], facts: [String] = [], chosen = false
        // For the look at the end: what each held before and right after, and since when the one before the last is left.
        var given: [Given] = [], left = ContinuousClock.now
        // A field that hangs on one before it, as a region does on its country, is disabled for a moment, or has no options yet,
        // while the page fetches them.
        func putting(_ field: BrowserField, _ ref: String) async throws -> Put {
            let clock = ContinuousClock(), end = clock.now + Self.dependent
            while true {
                do { return try await put(field.value, into: ref, tab, say) } catch let stop as Stop where stop.passing && !filled.isEmpty && clock.now < end {
                    try await Task.sleep(for: .milliseconds(100))
                    try go()
                }
            }
        }
        func fill(_ field: BrowserField, _ ref: String) async throws {
            try go()
            left = .now
            do {
                let put = try await putting(field, ref)
                try go()
                filled.append(name(field))
                given.append(Given(ref: ref, called: Self.called(recalled(tab, ref), ref), around: around[ref] ?? PageSurroundings(), before: listed.first { $0.ref == ref }?.value ?? "",
                                   after: put.typed == nil && put.on == nil && put.chosen ? await value(of: ref, page) : put.now, typed: put.typed, on: put.on))
                facts += put.odd
                chosen = chosen || put.chosen
                step(chat.id, .fill, put.step, ok: true, tab: tab.name)
            } catch let error where !(error is CancellationError) && Turn.current?.stop == nil {
                throw partly(error, name(field))
            }
        }
        /// What was filled, then why it stopped.
        func partly(_ error: Error, _ name: String) -> Stop {
            let (failure, text) = explain(error, BrowserRequest(id: 0, command: .fill, arguments: BrowserArguments(ref: name)), say)
            let rest = fields.map { Self.clip(Self.line($0.name), 40) }.filter { !filled.contains($0) && $0 != name }
            step(chat.id, .fill, "Could not fill \(Self.quoted(name, 40))", ok: false, tab: tab.name)
            return Stop(failure, (filled.isEmpty ? "Nothing was filled." : "Filled: \(filled.joined(separator: ", ")).")
                        + (rest.isEmpty ? "" : " Not tried: \(rest.joined(separator: ", ")).") + "\nStopped at \(name): " + text, logged: true)
        }
        // The person sees each field: the outline, the words and the pointer, which has the shorter way after the first.
        defer { tab.tab.brisk = false }
        for (field, ref) in ready {
            try await fill(field, ref)
            tab.tab.brisk = true
        }
        for field in later {
            try go()
            do {
                guard let ref = try await place(field.name, tab, say, field: true) else { continue }
                try await fill(field, ref)
            } catch let stop as Stop where stop.failure == .noElement && !stop.logged {
                throw partly(stop, name(field))
            }
        }
        let kept = page.generation == mark.generation ? try await keep(given, besides: Set(order), left: left, tab, say) : Kept()
        facts += kept.facts
        for name in kept.lost { step(chat.id, .fill, "Could not fill \(name)", ok: false, tab: tab.name) }
        let open = Self.unfilled(listed, besides: Set(ready.map(\.ref)))
        if !open.isEmpty { facts.append("Not filled: " + open.joined(separator: ", ")) }
        let count = (kept.lost.isEmpty ? "" : "\(filled.count - kept.lost.count) of ") + (filled.count == 1 ? "1 field" : "\(filled.count) fields")
        let next = !kept.lost.isEmpty ? "see first to what it did not keep." : open.isEmpty ? "click its button to send it." : "see whether what is not filled is wanted, then click its button to send it."
        // A page may send a form, or a part of it, as a field changes or is left. What it sent is in the reply.
        let settle = chosen || kept.chosen ? Self.long : Self.short
        await page.settle(timeout: settle)
        let word = page.generation != mark.generation || page.url != mark.url ? "The page went to another address meanwhile, so the form may have been sent: look before you send it."
            : !asked(tab, mark, all: false).isEmpty ? "The page has sent something meanwhile, which may have been the form: look before you send it." : "The form is not sent: " + next
        let reply = await finish(tab, mark, settle: settle, done: "Filled \(count). " + word,
                                 effect: chosen || kept.chosen, facts: facts, say: say)
        // One that did not stay filled is no form that is filled: what was to come after it, such as its button, waits.
        guard kept.lost.isEmpty else { throw Stop(.failed, reply, logged: true) }
        return Outcome(reply)
    }
    private func sight(_ page: any Page) async -> PageSnapshot? { try? await page.snapshot(scope: nil, all: false, limit: 1000) }
    /// A field that a form has filled.
    private struct Given {
        let ref: String, called: String, around: PageSurroundings
        /// What it held before, and right after it was filled.
        let before: String, after: String?
        /// The text that was typed into it and that it held then.
        let typed: String?
        /// A box: on or off.
        let on: Bool?
    }
    /// What a form's fields hold once all are filled.
    private struct Kept {
        /// Those that did not keep what they were given.
        var lost: [String] = [], facts: [String] = [], chosen = false
    }
    /// The look at a form's fields once all are filled. A page may empty one again when it is left: one with suggestions often
    /// takes only what was chosen from them. That one is typed into once more, and the suggestion with the same text is
    /// clicked if there is exactly one. Which of others is meant is the agent's to say.
    /// `known`: what was on the page before. `alone`: one field was filled by itself, which may be a search that doesn't say so. In
    /// it a suggestion may lead away, so one is clicked only when the page has emptied the field.
    private func keep(_ given: [Given], besides known: Set<String>, left: ContinuousClock.Instant, alone: Bool = false, _ tab: Record, _ say: Speech) async throws -> Kept {
        let page = tab.page, clock = ContinuousClock()
        var kept = Kept(), taken: [String: String] = [:], elsewhere: Set<String> = [], wanted: [String: [String]] = [:], missed: [String: String] = [:], showing: [PageElement] = [], looked = false
        func go() throws {
            if let stop = Turn.current?.stop { throw stop }
            try Task.checkCancellation()
        }
        func take(_ option: PageElement, for field: Given) async throws -> Bool {
            try go()
            remember(tab, [option])
            guard let there = try? await aim(option.ref, tab), there.visible, there.enabled, !there.covered else { return false }
            page.mark(there)
            if let met = await page.click(at: CGPoint(x: there.x, y: there.y), .plain, on: option.ref), met.unheard != true {
                missed[field.ref] = "The click on \(Self.quoted(option.name, 60)) in the suggestions of \(field.called) did not reach it, as the page moved."
                return false
            }
            await page.settle(timeout: Self.short)
            taken[field.ref] = option.name
            return true
        }
        // What was there before the typing. A list that was open for an earlier text may give a suggestion of that one again.
        func old(_ text: String) -> Set<String> {
            let words = Self.line(text).lowercased()
            return known.filter { ref in tab.known?.elements[ref].map { $0.role != "option" || !Self.line($0.name).lowercased().contains(words) } ?? true }
        }
        // A field with the focus seems to hold its text: what it keeps shows when it is left.
        func leave() async throws {
            // Whatever has the focus by now may be the person's.
            try await Turn.gate()
            _ = try? await page.evaluate(Self.leave, arguments: [:], in: PageScripts.world)
            try await Task.sleep(for: Self.leaving)
        }
        // The last one still has the focus, and would be emptied only by the click on the form's button. So it is left here, if the
        // page suggests something for it or says that it does.
        if let last = given.last, !last.around.free, let text = last.typed, !text.isEmpty {
            let offers = last.around.offers
            if !offers { await page.settle(timeout: Self.short) }
            let some = try await suggestions(text, besides: old(text), within: offers ? .seconds(1) : .zero, options: offers, page)
            if !alone, offers, let one = Self.same(text, some), try await take(one, for: last) {} else if offers || !some.isEmpty {
                (showing, looked) = (some, some.isEmpty)
                try await leave()
            }
        }
        if alone, showing.isEmpty, !looked { return kept }
        // Pages leave the list open for a moment when its field is left, so that a click in it still counts.
        if given.dropLast().contains(where: { $0.typed?.isEmpty == false }) {
            let rest = (given.dropLast().contains { $0.around.offers } ? Self.leaving : Self.glance) - (clock.now - left)
            if rest > .zero { try await Task.sleep(for: rest) }
        }
        var now = await sight(page)
        for field in given where taken[field.ref] == nil {
            guard let text = field.typed, !text.isEmpty, let seen = now, let fate = await fate(of: field, in: seen, page), fate.lost else { continue }
            try go()
            if looked, field.ref == given.last?.ref { continue }
            // Its list may show still.
            if let one = Self.same(text, seen.elements.filter { $0.role == "option" && !old(text).contains($0.ref) }), try await take(one, for: field) {
                now = await sight(page)
                continue
            }
            // A field for tags empties itself once it has made one of the text. Typed again, it would have it twice.
            if let now = (try? await page.around([field.ref], texts: [text]))?.first, now.named > field.around.named {
                elsewhere.insert(field.ref)
                continue
            }
            _ = try? await put(text, into: field.ref, tab, say)
            try go()
            let some = try await suggestions(text, besides: Set(seen.elements.map(\.ref)), within: Self.dependent, options: false, page)
            if let one = Self.same(text, some), try await take(one, for: field) {} else if !some.isEmpty { wanted[field.ref] = some.map(\.name) } else { try await leave() }
            now = await sight(page)
        }
        kept.chosen = !taken.isEmpty
        guard let seen = now else { return kept }
        for field in given {
            let fate = await fate(of: field, in: seen, page)
            if taken[field.ref] == nil, let words = missed[field.ref] { kept.facts.append(words) }
            if let name = taken[field.ref] {
                var words = "Chose \(Self.quoted(name)) from the suggestions of \(field.called)."
                switch fate {
                case .empty: words += " The field itself is empty now."
                case .back(let value), .other(let value): words += " Value now: " + Self.quoted(value, 200)
                default: break
                }
                kept.facts.append(words)
            } else if elsewhere.contains(field.ref) {
                kept.facts.append("\(field.called) is empty again, and \(Self.quoted(field.typed ?? "", 60)) stands beside it now.")
            } else if let names = wanted[field.ref] {
                kept.lost.append(field.called)
                kept.facts.append("\(field.called) did not keep \(Self.quoted(field.typed ?? "", 60)): the page wants one of its suggestions: "
                                  + names.prefix(8).map { Self.quoted($0, 60) }.joined(separator: ", ") + (names.count > 8 ? ", …" : ""))
            } else if let fate {
                switch fate {
                case .kept:
                    guard field.ref == given.last?.ref, looked || !showing.isEmpty else { continue }
                    // It takes any text: the focus goes back, for the Return that may come next. A list that closed when the field was
                    // left opens again only for typing.
                    if showing.contains(where: { one in !seen.elements.contains { $0.ref == one.ref } }), let text = field.typed {
                        _ = try? await put(text, into: field.ref, tab, say)
                    } else {
                        try await Turn.gate()
                        _ = try? await page.evaluate(Self.comeBack, arguments: [:], in: PageScripts.world)
                    }
                    if showing.contains(where: { $0.role == "option" }) { kept.facts.append("\(field.called) shows suggestions, and the page may want one of them.") }
                case .empty: kept.facts.append("\(field.called) is empty again.")
                case .back(let value): kept.facts.append("\(field.called) is back at \(Self.quoted(value, 200)).")
                case .turned: kept.facts.append("\(field.called) is \(field.on == true ? "off" : "on") again.")
                case .other(let value): kept.facts.append("\(field.called) holds something else than was given. Value now: \(Self.quoted(value, 200))")
                }
                if fate.lost { kept.lost.append(field.called) }
            }
        }
        return kept
    }
    /// Takes the focus out of the field that has it, and gives it back.
    private static let deepest = """
        let at = document.activeElement;
        while (at) {
          let inner = at.shadowRoot && at.shadowRoot.activeElement;
          try { inner = inner || at.contentDocument && at.contentDocument.activeElement } catch (_) {}
          if (!inner) break;
          at = inner;
        }

        """
    private static let leave = deepest + """
        globalThis.leftField = at;
        if (at && at.blur) at.blur();
        """
    /// Not from another field that has it by now.
    private static let comeBack = deepest + """
        const left = globalThis.leftField, free = !at || at === at.ownerDocument.body || at === at.ownerDocument.documentElement;
        globalThis.leftField = null;
        if (free && left && left.isConnected) left.focus({ preventScroll: true });
        """
    /// How long a page may take to look at a field that is left: one with suggestions, and any other.
    static let leaving: Duration = .milliseconds(250), glance: Duration = .milliseconds(120)
    /// What became of a field after it was filled.
    private enum Fate {
        case kept, empty, back(String), turned, other(String)
        var lost: Bool { switch self { case .kept, .other: false; case .empty, .back, .turned: true } }
    }
    /// Nil for one that is not on the page any more.
    private func fate(of field: Given, in seen: PageSnapshot, _ page: any Page) async -> Fate? {
        guard let element = seen.elements.first(where: { $0.ref == field.ref }) else { return nil }
        let now = element.value ?? ""
        if let on = field.on { return element.states.contains("checked") == on ? .kept : .turned }
        if let text = field.typed {
            if now == field.after || Self.line(now).lowercased() == Self.line(text).lowercased() { return .kept }
            if (try? await page.holds(field.ref, text: text)) == true { return .kept }
            return now.isEmpty ? .empty : now == field.before ? .back(now) : .other(now)
        }
        // Of what was chosen only this is certain: it had changed, and is as before.
        guard let after = field.after, after != field.before, now == field.before || now.isEmpty else { return .kept }
        return now.isEmpty ? .empty : .back(now)
    }
    /// What a page shows for what was typed into a field: the options that came, or else (`options` false) what came with the
    /// text in its name and can be clicked. Waited for until it stays the same and the page fetches nothing more.
    private func suggestions(_ text: String, besides refs: Set<String>, within limit: Duration, options: Bool, _ page: any Page) async throws -> [PageElement] {
        let clock = ContinuousClock(), end = clock.now + limit, words = Self.line(text).lowercased()
        var found: [PageElement] = [], since = clock.now
        while true {
            let new = (await sight(page)?.elements ?? []).filter { !refs.contains($0.ref) && !$0.name.isEmpty && !$0.states.contains("disabled") }
            let some = new.filter { $0.role == "option" }
            let now = some.isEmpty && !options ? new.filter { ["button", "link", "menuitem", "listitem", "generic", "row"].contains($0.role) && Self.line($0.name).lowercased().contains(words) } : some
            if now.map(\.ref) != found.map(\.ref) { (found, since) = (now, clock.now) }
            if !found.isEmpty, page.idle, clock.now - since >= (Self.same(text, found) == nil ? .milliseconds(300) : .milliseconds(120)) { return found }
            guard clock.now < end else { return found }
            try await Task.sleep(for: .milliseconds(60))
        }
    }
    /// The one with this text. Nil when there is none, and when there are several.
    nonisolated static func same(_ text: String, _ elements: [PageElement]) -> PageElement? {
        let text = line(text).lowercased(), some = elements.filter { line($0.name).lowercased() == text }
        return some.count == 1 ? some[0] : nil
    }
    static let mostFields = 60
    /// How long a form's field may take to be ready once another was filled.
    static let dependent: Duration = .milliseconds(1500)
    /// The empty fields, the boxes that are off and the options nobody chose, among those that were filled and up to the form's button. A model that
    /// fills a form in one call leaves out what is no text, such as the terms, and sees it only when the page refuses.
    /// They are named, never ticked: whether one is wanted is the agent's to say.
    nonisolated static func unfilled(_ elements: [PageElement], besides refs: Set<String>) -> [String] {
        guard let first = elements.firstIndex(where: { refs.contains($0.ref) }), let last = elements.lastIndex(where: { refs.contains($0.ref) }) else { return [] }
        let end = elements[last...].firstIndex { $0.role == "button" } ?? elements.endIndex
        let open = elements[first ..< end].filter { element in
            guard !refs.contains(element.ref), !element.states.contains("disabled") else { return false }
            if ["checkbox", "switch"].contains(element.role) { return !element.states.contains("checked") }
            if element.role == "combobox" { return true }
            return ["textbox", "searchbox", "spinbutton"].contains(element.role) && (element.value ?? "").isEmpty
        }
        return open.prefix(6).map { clip(line($0.role), 20) + ($0.name.isEmpty ? "" : " " + quoted($0.name, 40)) + ($0.value.map { $0.isEmpty ? "" : " = " + quoted($0, 40) } ?? "") + " [\($0.ref)]" } + (open.count > 6 ? ["\(open.count - 6) more"] : [])
    }

    /// What putting a value into a field came to, before the page is looked at.
    private struct Put {
        var done: String
        /// What the page made of it, for between the markers.
        var facts: [String] = []
        var step: String
        /// An option or a box, which a page may act on at once.
        var chosen = false
        /// For a form's reply: only what is not as it was given.
        var odd: [String] = []
        /// What the field held afterwards, and the text when it was typed and is there as given. A box: on or off.
        var now: String?, typed: String?, on: Bool?
    }
    /// Puts a value into one field as a person would: text by keys, an option by its label, a box by a click.
    private func put(_ text: String, into ref: String, _ tab: Record, _ say: Speech) async throws -> Put {
        let page = tab.page
        let target = try await aim(ref, tab)
        try await obstacle(target, ref, tab, say, acting: "filled", covering: false)
        page.mark(target)
        let point = CGPoint(x: target.x, y: target.y)
        let element = recalled(tab, ref)
        var kind = ""
        // A field the page has hidden behind a label of its own is not what is under the point.
        if target.tag.lowercased() == "input" { kind = target.type.isEmpty ? await probe(page, at: point)?.type ?? "" : target.type }
        switch kind {
        case "file":
            throw Stop(.failed, "\(ref) chooses a file, and the browser cannot upload files. Ask the person to choose it: they can take over the browser.")
        case "checkbox", "radio":
            guard let on = Self.flag(text) else {
                throw Stop(.failed, "\(ref) is a \(kind), not a text field: it takes true or false. Or click it with \(say.tool(.click)) to change it.")
            }
            return try await turn(on, ref, target, kind: kind, tab, say)
        case "submit", "button", "reset", "image":
            throw Stop(.failed, "\(ref) is a button, not a text field. Click it with \(say.tool(.click)), or fill a textbox from the snapshot.")
        case _ where Self.keyless[kind] != nil:
            return try await setting(kind, ref, text, point, tab, element)
        default: break
        }
        if target.tag.lowercased() == "select" { return try await pick(text, in: ref, target, tab) }
        if target.role == "radiogroup" || target.opens != nil { return try await choose(text, from: ref, target, tab, say) }
        // A switch or a box a page draws itself says what it is by its role.
        if ["checkbox", "switch", "radio"].contains(target.role), let on = Self.flag(text) {
            return try await turn(on, ref, target, kind: target.role, tab, say)
        }
        guard target.editable else {
            if element?.states.contains("readonly") == true { throw Stop(.failed, "\(ref) is read-only: the page does not let it be changed.") }
            throw Stop(.failed, "\(ref) is not a field that takes text. Pick a textbox or another field from the snapshot.")
        }
        try await obstacle(target, ref, tab, say, acting: "filled")
        refine(target.name.isEmpty ? nil : "Typing in " + Self.curly(target.name, 40), caption: Self.typing(text, into: target), tab)
        let tag = target.tag.lowercased()
        // A one-line field keeps no line breaks, and typing one would press Enter, which may send the form.
        let wanted = tag == "input" ? text.filter { !$0.isNewline } : text
        try await press(point, on: ref, field: true, tab, say)
        try await page.press("Meta+a")
        if wanted.isEmpty { try await page.press("Backspace") } else { await page.type(wanted) }
        // Only a text field has a value to compare. An editable element of another kind holds markup.
        var now: String?, same = false
        if ["input", "textarea"].contains(tag) {
            same = (try? await page.holds(ref, text: wanted)) ?? false
            if !same {
                // Keys did not get there, or not all of them: the page library sets it the way the page's framework notices.
                try? await page.setValue(ref, text: wanted)
                same = (try? await page.holds(ref, text: wanted)) ?? false
            }
            // What the reply shows of it, shortened.
            now = await value(of: ref, page)
        }
        let done: String
        var facts: [String] = []
        switch now {
        case let current? where Self.masked(current) && same && !wanted.isEmpty: done = "Filled \(ref). It is a password field, so its text is not shown."
        case _? where same: done = wanted.isEmpty ? "Cleared \(ref)." : "Filled \(ref) with \(Self.quoted(wanted))."
        case let current?:
            done = "Filled \(ref), but the field now holds something else. The page may change or limit what it takes: check that it is what you want."
            facts.append("Value now: " + Self.quoted(current, 200))
        case nil: done = wanted.isEmpty ? "Cleared \(ref)." : "Filled \(ref)."
        }
        return Put(done: done, facts: facts, step: (wanted.isEmpty ? "Cleared " : "Filled ") + Self.called(element, ref),
                   odd: facts.map { Self.called(element, ref) + " holds something else than was given. " + $0 }, now: now, typed: same ? wanted : nil)
    }
    /// `true` for a box that is to be on, `false` for off, nil for words that are neither.
    nonisolated static func flag(_ text: String) -> Bool? {
        switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "yes", "on", "checked", "1": true
        case "false", "no", "off", "unchecked", "0": false
        default: nil
        }
    }
    /// A box or a switch, on or off: clicked only when it is not so already.
    private func turn(_ on: Bool, _ ref: String, _ target: PageTarget, kind: String, _ tab: Record, _ say: Speech) async throws -> Put {
        let page = tab.page
        func isOn() async -> Bool? {
            guard let part = try? await page.snapshot(scope: ref, all: false, limit: 5), let element = part.elements.first(where: { $0.ref == ref }) else { return nil }
            return element.states.contains("checked")
        }
        let element = recalled(tab, ref), state = on ? "on" : "off"
        if await isOn() == on { return Put(done: "\(ref) is \(state) already.", step: "Left \(Self.called(element, ref)) \(state)", chosen: true, on: on) }
        if kind == "radio", !on { throw Stop(.failed, "\(ref) is a radio button: it goes off when another of its group is chosen.") }
        try await obstacle(target, ref, tab, say, acting: "clicked")
        page.mark(target)
        try await press(CGPoint(x: target.x, y: target.y), on: ref, tab, say)
        await page.follow(ref)
        // A page's framework may turn it a moment after the click.
        if await isOn() == !on { await page.settle(timeout: Self.short) }
        if await isOn() == !on { throw Stop(.failed, "\(ref) was clicked and is not \(state). The page may want something else first: see what it says.") }
        return Put(done: "Turned \(ref) \(state).", step: "Clicked " + Self.called(element, ref), chosen: true, on: on)
    }
    /// A field keys cannot fill, such as a date: the page library sets its value instead.
    private func setting(_ kind: String, _ ref: String, _ given: String, _ point: CGPoint, _ tab: Record, _ element: PageElement?) async throws -> Put {
        let page = tab.page, text = Self.fitted(kind, given) ?? given
        await page.point(at: point)
        let form = Self.keyless[kind] ?? "the form the field wants"
        let refusal = Stop(.failed, "\(ref) is a \(kind) field and did not take \(Self.quoted(given)). Give it as \(form).")
        do { try await page.setValue(ref, text: text) } catch BrowserError.unsupported(let words) where words.contains("did not take") { throw refusal }
        let now = await value(of: ref, page)
        if let now, now.isEmpty, !text.isEmpty { throw refusal }
        var facts: [String] = []
        let done: String
        if let now, now.lowercased() != text.lowercased() {
            done = "Set \(ref), a \(kind) field. It now holds something else than was given."
            facts.append("Value now: " + Self.quoted(now, 200))
        } else {
            done = text.isEmpty ? "Cleared \(ref), a \(kind) field." : (text == given ? "" : "Took \(Self.quoted(given)) as \(text). ") + "Set \(ref), a \(kind) field, to \(Self.quoted(text))."
        }
        return Put(done: done, facts: facts, step: "Filled " + Self.called(element, ref),
                   odd: facts.map { Self.called(element, ref) + " holds something else than was given. " + $0 }, now: now)
    }
    /// A date or a time as people write it, `15.1.2027`, `01/15/2027`, `Jan 15, 2027`, `2:30 PM`, in the form the field takes. Nil for one that
    /// has that form, and for one that could mean two days, such as 01/02/2027: the field then refuses it.
    nonisolated static func fitted(_ kind: String, _ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        /// `Jan`, `Sept.` or `January`: its number.
        func month(_ name: some StringProtocol) -> Int? {
            let names = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
            return name.count < 3 ? nil : names.firstIndex { $0.hasPrefix(name.lowercased()) }.map { $0 + 1 }
        }
        func day(_ text: String) -> String? {
            // With the month's name it can be one day only, whichever comes first. A weekday before it says nothing more.
            let plain = text.replacing(/^(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*\.?,?\s+/.ignoresCase(), with: "")
            if let match = plain.wholeMatch(of: /([A-Za-z]+)\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})/), let month = month(match.1), let day = Int(match.2) { return String(format: "%@-%02d-%02d", String(match.3), month, day) }
            if let match = plain.wholeMatch(of: /(\d{1,2})(?:st|nd|rd|th|\.)?\s+(?:of\s+)?([A-Za-z]+)\.?,?\s+(\d{4})/), let month = month(match.2), let day = Int(match.1) { return String(format: "%@-%02d-%02d", String(match.3), month, day) }
            if let iso = text.wholeMatch(of: /(\d{4})[.\/-](\d{1,2})[.\/-](\d{1,2})/), let month = Int(iso.2), let day = Int(iso.3) { return String(format: "%@-%02d-%02d", String(iso.1), month, day) }
            guard let match = text.wholeMatch(of: /(\d{1,2})([.\/-])\s?(\d{1,2})[.\/-]\s?(\d{4})/), let first = Int(match.1), let second = Int(match.3) else { return nil }
            // With dots the day comes first wherever dates are written so. With other marks it depends on who writes, and only a
            // number past twelve tells.
            let dayFirst = match.2 == "." || first > 12 || first == second
            guard dayFirst || second > 12 else { return nil }
            return String(format: "%@-%02d-%02d", String(match.4), dayFirst ? second : first, dayFirst ? first : second)
        }
        func hour(_ text: String) -> String? {
            guard let match = text.lowercased().wholeMatch(of: /(\d{1,2})(?:[:.](\d{2}))?(?::\d{2})?\s?(am|pm|a\.m\.|p\.m\.)?/), var hour = Int(match.1), match.2 != nil || match.3 != nil else { return nil }
            if let half = match.3 {
                guard (1 ... 12).contains(hour) else { return nil }
                hour = hour % 12 + (half.hasPrefix("p") ? 12 : 0)
            }
            return hour < 24 ? String(format: "%02d:%@", hour, match.2.map(String.init) ?? "00") : nil
        }
        let fit: String?
        switch kind {
        case "date": fit = day(text) ?? day(String(text.prefix { $0 != "T" }))
        case "time": fit = hour(text)
        case "datetime-local":
            // Where the date ends: "Jan 15, 2027 at 2:30 PM" has spaces in both.
            fit = text.indices.lazy.filter { text[$0] == "T" || text[$0] == " " }.compactMap { at in
                let head = text[..<at].replacing(/,?(?:\s+at)?$/, with: "")
                return day(String(head)).flatMap { date in hour(String(text[text.index(after: at)...])).map { date + "T" + $0 } }
            }.first
        case "month":
            fit = text.wholeMatch(of: /(\d{1,2})[.\/-]\s?(\d{4})/).flatMap { match in Int(match.1).map { String(format: "%@-%02d", String(match.2), $0) } }
                ?? text.wholeMatch(of: /([A-Za-z]+)\.?,?\s+(\d{4})/).flatMap { match in month(match.1).map { String(format: "%@-%02d", String(match.2), $0) } }
        default: fit = nil
        }
        return fit == text ? nil : fit
    }
    /// The value a field holds now: the focused element's, else what a snapshot of it says.
    private func value(of ref: String, _ page: any Page) async -> String? {
        if let focused = try? await page.focused(), focused.ref == ref { return focused.value ?? "" }
        if let part = try? await page.snapshot(scope: ref, all: false, limit: 5), let element = part.elements.first(where: { $0.ref == ref }) {
            return element.value ?? ""
        }
        return nil
    }

    private func typeText(_ arguments: BrowserArguments, _ chat: OpenChat, _ tab: Record, _ say: Speech) async throws -> Outcome {
        let page = tab.page
        guard let text = arguments.text, !text.isEmpty else {
            throw Stop(.badRequest, "\(say.tool(.type)) needs the text to type. To press a single key such as Enter, use \(say.tool(.press)).")
        }
        let mark = mark(tab)
        var into = ""
        var element: PageElement?
        if let ref = try await place(arguments.ref, tab, say, field: true) {
            let target = try await aim(ref, tab)
            try await obstacle(target, ref, tab, say, acting: "typed into")
            element = recalled(tab, ref)
            page.mark(target)
            refine(target.name.isEmpty ? nil : "Typing in " + Self.curly(target.name, 40), caption: Self.typing(text, into: target), tab)
            try await press(CGPoint(x: target.x, y: target.y), on: ref, field: target.editable, tab, say)
            // The click puts the caret in the middle of the text that is there. Whoever types into a field goes on at its end.
            if (try? await page.toEnd(ref)) == false { try await page.press("Meta+ArrowRight") }
            into = " into \(ref)"
        }
        var before: PageElement?
        if into.isEmpty { before = try? await page.focused() }
        await page.type(text)
        var facts: [String] = []
        var warning: String?
        if let focused = try? await page.focused() {
            facts.append("Focus: " + Self.describe(focused))
        } else if into.isEmpty, before == nil {
            warning = "Nothing on the page had the focus, so the keys may have gone nowhere. Click a field first, or use \(say.tool(.fill))."
        }
        let count = text.count == 1 ? "1 character" : "\(text.count) characters"
        var reply = await finish(tab, mark, settle: Self.short, done: "Typed \(count)\(into).", facts: facts, say: say)
        if let warning { reply += "\n" + warning }
        return Outcome(reply, step: "Typed \(count)" + (element.map { " into " + Self.called($0, $0.ref) } ?? ""))
    }
    private func press(_ arguments: BrowserArguments, _ chat: OpenChat, _ tab: Record, _ say: Speech) async throws -> Outcome {
        let page = tab.page
        guard let key = Self.word(arguments.key), key.count <= 40, printable(key) else {
            throw Stop(.badRequest, "\(say.tool(.press)) needs a key such as Enter, Tab, Escape or ArrowDown, or a combination such as Meta+a or Shift+Tab.")
        }
        if Self.unfolds(key), (try? await page.evaluate(Self.onSelect, arguments: [:], in: PageScripts.world)) as? Bool == true {
            throw Stop(.failed, "The focus is on a select, where \(key) opens a menu of the system's, so it was not pressed. Choose in it with \(say.tool(.fill)): give its name, and the option you want as text.")
        }
        let mark = await ready(tab)
        let awaiting = await expectable(arguments.waitFor, page)
        await page.watch()
        do {
            try await page.press(key)
        } catch BrowserError.unsupported {
            throw Stop(.badRequest, "The browser does not know the key \(Self.quoted(key)). Use names such as Enter, Tab, Escape, Backspace, ArrowDown, PageDown or F5, and combinations such as Meta+a or Shift+Tab.")
        }
        // A key that is of no use to the page is no try of something in it: what it is told is the way to what it wanted.
        let way = page.unusedKey ? Self.outside(key, say) : nil
        var text = await finish(tab, mark, settle: Self.long, done: "Pressed \(key).", effect: !Self.moves(key), awaiting: awaiting.text, shownBefore: awaiting.shown, watched: true,
                                step: Step(at: "key", key: Self.clip(key, 30), counted: !Self.moves(key) && way == nil), say: say)
        if let way { text += "\nThe page has no use for \(key), and your keys do nothing outside it" + (way.isEmpty ? "." : ": \(way).") }
        return Outcome(text, step: "Pressed \(key)")
    }
    private func choose(_ arguments: BrowserArguments, _ chat: OpenChat, _ tab: Record, _ say: Speech) async throws -> Outcome {
        guard let ref = try await place(arguments.ref, tab, say, field: true), let value = arguments.value, !value.isEmpty else {
            throw Stop(.badRequest, "\(say.tool(.select)) needs a select, by its name or ref, and the value or label of the option to choose.")
        }
        let mark = mark(tab)
        let target = try await aim(ref, tab)
        let put = target.role == "radiogroup" || target.opens != nil ? try await choose(value, from: ref, target, tab, say) : try await pick(value, in: ref, target, tab)
        let text = await finish(tab, mark, settle: Self.long, done: put.done, effect: true, facts: put.facts, say: say)
        return Outcome(text, step: put.step)
    }
    /// Chooses an option of a select by its value or label.
    private func pick(_ value: String, in ref: String, _ target: PageTarget, _ tab: Record) async throws -> Put {
        let page = tab.page
        guard target.enabled else {
            throw Stop(.failed, "\(ref) is disabled. The page may want something else first: take a new snapshot to see.", passing: true)
        }
        guard target.tag.lowercased() == "select" else {
            throw Stop(.failed, "\(ref) is not a select element. If it is a list that opens, click it, take a snapshot, then click the option you want.")
        }
        page.mark(target)
        await page.point(at: CGPoint(x: target.x, y: target.y))
        let label: String
        do {
            label = try await page.select(ref, value: value)
        } catch BrowserError.noElement(let words) {
            // The page library names the options, which no other command shows: the text of a page never has a
            // select's options. They are the page's words, so they go between the markers.
            let named = words.range(of: "Its options: ").map { "Its options: " + words[$0.upperBound...] }
            let options = named.map { "\n" + BrowserPolicy.untrusted(Self.clip($0, 1200), source: Self.display(page.url)) }
            throw Stop(.noElement, "\(ref) has no option with the value or label \(Self.quoted(value))."
                       + (options ?? " Choose one by its label or value as a snapshot shows the select, or click it and take a snapshot."), passing: true)
        }
        let element = recalled(tab, ref)
        let value = value.split(separator: "\n").joined(separator: ", "), same = label.lowercased() == value.lowercased()
        return Put(done: same ? "Chose \(Self.quoted(value)) in \(ref)." : "Chose an option in \(ref).", facts: same ? [] : ["Chosen: " + Self.quoted(label, 120)],
                   step: "Chose \(Self.quoted(Self.clip(label, 40)))" + (element.map { " in " + Self.called($0, $0.ref) } ?? ""), chosen: true)
    }
    /// One of a group of radio buttons, or an option of a list that the page draws itself, which is opened first with a
    /// click, as a person does it.
    private func choose(_ value: String, from ref: String, _ target: PageTarget, _ tab: Record, _ say: Speech) async throws -> Put {
        let page = tab.page, element = recalled(tab, ref), group = target.role == "radiogroup"
        try await obstacle(target, ref, tab, say, acting: group ? "chosen from" : "opened", covering: !group)
        if target.opens == "closed" {
            page.mark(target)
            try await press(CGPoint(x: target.x, y: target.y), on: ref, tab, say)
            await page.settle(timeout: Self.short)
        }
        let option: PageElement
        do { option = try await page.option(ref, value: value) } catch BrowserError.noElement(let words) {
            let options = words.range(of: "Its options: ").map { "\n" + BrowserPolicy.untrusted(Self.clip("Its options: " + words[$0.upperBound...], 1200), source: Self.display(page.url)) }
            throw Stop(.noElement, options.map { "\(ref) has no option called \(Self.quoted(value))\(group ? "" : ", and its list is open now")." + $0 }
                       ?? "\(ref) was clicked and opened no list of options that could be read. See what the page shows now with \(say.tool(.snapshot)).")
        }
        remember(tab, [option])
        let there = try await aim(option.ref, tab)
        var put: Put
        if group {
            put = try await turn(true, option.ref, there, kind: "radio", tab, say)
        } else {
            try await obstacle(there, option.ref, tab, say, acting: "chosen")
            page.mark(there)
            try await press(CGPoint(x: there.x, y: there.y), on: option.ref, tab, say)
            await page.settle(timeout: Self.short)
            put = Put(done: "", step: "", chosen: true)
        }
        let same = option.name.lowercased() == value.trimmingCharacters(in: .whitespaces).lowercased()
        put.done = same ? "Chose \(Self.quoted(value)) in \(ref)." : "Chose an option in \(ref)."
        put.facts = same ? [] : ["Chosen: " + Self.quoted(option.name, 120)]
        put.step = "Chose \(Self.quoted(Self.clip(option.name, 40))) in " + Self.called(element, ref)
        return put
    }
    private func scroll(_ arguments: BrowserArguments, _ chat: OpenChat, _ tab: Record, _ say: Speech) async throws -> Outcome {
        let page = tab.page
        let mark = mark(tab)
        let ref = try await place(arguments.ref, tab, say), given = Self.word(arguments.direction)?.lowercased()
        let goal = Self.word(arguments.to)
        let direction = given ?? (goal.map { ["top", "start"].contains($0.lowercased()) } == true ? "up" : "down")
        guard ["up", "down", "left", "right"].contains(direction) else {
            throw Stop(.badRequest, "direction is up, down, left or right. To bring an element into view, give its ref instead.")
        }
        let vertical = direction == "up" || direction == "down", back = direction == "up" || direction == "left"
        let way = CGVector(dx: vertical ? 0 : back ? -1 : 1, dy: vertical ? back ? -1 : 1 : 0)
        // With a direction, the part of the page that holds the element. One that is out of view is brought into view first, but not
        // when the scroll before was for the same: that one moved it out of view, and the part goes on from where it is.
        var scroller: PageScroller?
        if let ref, given != nil || goal != nil, let part = tab.part, part == (page.generation, ref), let same = try? await page.scrolled(), same.own { scroller = same }
        if scroller == nil, ref == nil || given != nil || goal != nil { scroller = try? await page.scroller(ref, way: way) }
        // To the end of a part that is out of view: into view with it, and on, in one call.
        if scroller == nil, let ref, goal != nil, try await aim(ref, tab).visible {
            await page.settle(timeout: Self.short)
            scroller = try? await page.scroller(ref, way: way)
        }
        tab.part = ref.flatMap { ref in scroller?.own == true ? (page.generation, ref) : nil }
        if let ref, scroller == nil {
            let target = try await aim(ref, tab)
            guard target.visible else {
                throw Stop(.failed, "\(ref) is on the page but not visible, so it cannot be scrolled to. It may be in a closed menu, tab or dialog.")
            }
            let element = recalled(tab, ref)
            // Nothing is pressed there: the pointer goes on its way while the page comes to rest.
            Task { await page.point(at: CGPoint(x: target.x, y: target.y)) }
            let text = await finish(tab, mark, settle: Self.short, done: "Scrolled \(ref) into view.", say: say)
            return Outcome(text, step: "Scrolled to " + Self.called(element, ref))
        }
        // On the way to a goal it goes screen by screen, whatever the amount.
        let asked = goal == nil ? arguments.amount : nil, screens = Self.clamp(asked, standard: 1, 1 ... 20)
        let part = scroller.flatMap { $0.own ? $0 : nil }
        let size = part.map { CGSize(width: $0.width, height: $0.height) } ?? page.viewport
        // A hundred screens and more is no number of screens: other tools scroll by pixels.
        let pixels = asked.flatMap { $0 >= 100 ? min($0, 100_000) : nil }
        // A screen of a part is what is in view of that part: by the page's height a short list would jump over rows.
        let along = pixels.map(Double.init) ?? (vertical ? size.height : size.width) * 0.85 * Double(screens)
        let delta = CGVector(dx: way.dx * along, dy: way.dy * along)
        let amount = pixels.map { "\($0) pixels (amount is in screens)" } ?? (screens == 1 ? "1 screen" : "\(screens) screens")
        var done: String, read: [String] = [], settled = false
        if let before = scroller {
            // Of what is in view before the first scroll the agent has what the page's list has whole. After that only what it was given.
            let told = tab.scrolled == page.generation || tab.listed?.generation != page.generation ? [] : tab.listed?.lines ?? []
            tab.scrolled = page.generation
            settled = true
            let owed = tab.owed.flatMap { $0.generation == page.generation ? $0 : nil } ?? Record.Owed(generation: page.generation)
            tab.owed = owed
            if let goal {
                let went = try await goOn(to: goal, from: before, way: way, by: delta, known: told, owed: owed.lines, tab)
                (done, read) = (went.words(goal, before, way, direction, ref, say), went.lines)
            } else {
                let first = try await self.read(tab, PageLook(limit: Self.room(owed.lines), empty: owed.lines.isEmpty, across: !vertical, known: told))
                if first.more {
                    (done, read) = ("There is more in view than one reply takes, so it did not scroll yet: scroll again to go on.", owed.lines + first.lines)
                } else {
                    if !before.wheel { await page.point(at: CGPoint(x: before.x, y: before.y)) }
                    let after = try await shift(before, by: delta, page)
                    // What the end loads belongs to it: how far down it is is asked once that has come.
                    await page.settle(timeout: Self.short)
                    // Of several screens in one go, or of pixels, what lay between is passed by, as was asked for.
                    let one = screens == 1 && pixels == nil, had = owed.lines + first.lines
                    let next = PageLook(limit: Self.room(had), empty: had.isEmpty, from: first.at, across: !vertical, passing: !one)
                    let came = one ? try await look(tab, next) : try await self.read(tab, next)
                    let there = (try? await page.scrolled()) ?? after
                    done = Self.scrolled(before, there, way, direction, amount, ref)
                    if !there.more(way), page.loading || page.restless { done += " It is still loading more: scroll again in a moment." }
                    // Small models scroll once or twice and give up. Said once a page, when there is more: one that loads as it is
                    // scrolled is short at first.
                    if there.more(way), vertical, tab.hinted != page.generation {
                        tab.hinted = page.generation
                        done += " To go on in one call, scroll with to: end, or with to: and a word you look for."
                    }
                    if came.far == true { done += one ? Self.passed(say) : Self.between(back) }
                    if came.more { done += " There is more in view than one reply takes: scroll again to go on." }
                    read = had + came.lines
                }
            }
            if !owed.lines.isEmpty { done += " What the scroll before had read, which you did not get, comes first." }
            if let all = tab.owed { done += Self.apart(all.boxes) + (all.hid ? Self.unseen(say) : "") + (all.front.map(Self.behind) ?? "") }
        } else {
            let before = await position(page)
            await page.scroll(by: delta, at: nil)
            let after = await position(page)
            if let before, let after, vertical ? abs(after.y - before.y) < 1 : abs(after.x - before.x) < 1 {
                done = "The page itself did not move. It may be at its end already, or what scrolls is a part of the page: scroll with a direction and the ref of something inside that part."
            } else {
                done = "Scrolled \(direction) \(amount)." + (vertical ? after.map { " " + $0.place } ?? "" : "")
            }
        }
        let text = await finish(tab, mark, settle: settled ? nil : Self.short, done: done, facts: read.isEmpty ? [] : ["Came into view:"] + read,
                                read: !read.isEmpty || goal != nil, brief: goal != nil, say: say)
        return Outcome(text, step: "Scrolled " + (goal.map { Self.reached($0, done, named: Self.quoted($0, 40)) } ?? direction))
    }
    /// How far a scroll with a goal got, for the person, by what its reply says: `to the end`, or `down, on the way to the end` where one
    /// reply was full before. `named`: the goal in the quotes of where it stands.
    nonisolated static func reached(_ goal: String, _ reply: String, named: String) -> String {
        // The page's own words come after.
        let said = reply.split(separator: "\n").prefix { $0 != "Came into view:" && !$0.hasPrefix("<untrusted-content") }.prefix(4).joined(separator: " ")
        let way = said.firstMatch(of: /Scrolled (?:a part of the page |the part of the page that holds \S+ )?(up|down|left|right)\b/).map { String($0.1) } ?? (edge(goal) == "top" ? "up" : "down")
        let there = edge(goal).map { "the " + $0 } ?? named
        // The goal itself may have such words, so what was found and what wasn't is asked first.
        if edge(goal) == nil, said.contains("is in view") { return "to " + there }
        if edge(goal) == nil, said.contains("did not show on the way") { return way + ", " + there + " did not show" }
        return said.contains("to go on") || said.contains("though it has more") ? way + ", on the way to " + there : "to " + there
    }
    /// The most characters of text a scroll's reply has, about 1,500 tokens. What is beyond comes with the next one. Counted as the page
    /// counts them: a letter with a thousand accents is one for Swift.
    nonisolated static let readBudget = 6000
    nonisolated static func room(_ lines: [String]) -> Int { max(1, readBudget - lines.reduce(0) { $0 + $1.utf16.count + 1 }) }
    /// How long a scroll goes on at most, and how long each of its screens stays, so that the person can follow it.
    static let goesOn: Duration = .seconds(30), eachScreen: Duration = .milliseconds(150)
    nonisolated static func ends(_ goal: String) -> Bool { edge(goal) != nil }
    /// The end of the page that a scroll's goal names, `end` or `top`. Nil: it is a text.
    nonisolated static func edge(_ goal: String) -> String? {
        ["end": "end", "bottom": "end", "top": "top", "start": "top"][goal.lowercased()]
    }

    /// Moves what scrolls, as `scroller` chose it. Where it is then.
    private func shift(_ scroller: PageScroller, by delta: CGVector, _ page: any Page) async throws -> PageScroller {
        guard scroller.wheel else { return try await page.shift(by: delta) ?? scroller }
        await page.scroll(by: delta, at: nil)
        return (try? await page.scrolled()) ?? scroller
    }
    /// Where a scroll with a goal came to.
    struct Went {
        enum Halt { case end, loading, found, full, late, stuck }
        var halt: Halt
        var place: PageScroller
        var screens: Int
        var lines: [String]
        /// The page would not stay where it was read last, and some of it was not read.
        var passed = false
        func words(_ goal: String, _ before: PageScroller, _ way: CGVector, _ direction: String, _ ref: String?, _ say: Speech) -> String {
            told(goal, before, way, direction, ref, say) + (passed ? BrowserHub.passed(say) : "")
        }
        private func told(_ goal: String, _ before: PageScroller, _ way: CGVector, _ direction: String, _ ref: String?, _ say: Speech) -> String {
            let amount = screens == 1 ? "1 screen" : "\(screens) screens", start = BrowserHub.scrolled(before, place, way, direction, amount, ref)
            let named = BrowserHub.quoted(goal, 60), on = "scroll again with to: \(BrowserHub.edge(goal) ?? named) to go on"
            switch halt {
            case .end: return BrowserHub.ends(goal) ? start : start + " The text \(named) did not show on the way."
            case .loading: return start + " It is still loading more: \(on)."
            case .found: return screens == 0 ? "The text \(named) is in view already." : "Scrolled \(direction) \(amount), and the text \(named) is in view."
            case .full: return (screens == 0 ? "There is more in view than one reply takes, so it did not scroll yet" : start + " This is as much as one reply takes") + ": \(on)."
            case .late: return start + " \(on.prefix(1).uppercased() + on.dropFirst())."
            case .stuck: return start
            }
        }
    }
    /// What came into view, read from where the last screen ended: a page that went further goes back first, and shows itself.
    private func look(_ tab: Record, _ look: PageLook) async throws -> PageViewed {
        let page = tab.page
        // One that snaps to its sections goes on again from most of a screen: from less, it goes to the one between.
        for back in [0.85, 0.6, 0.35, 0.15] {
            var look = look
            look.back = back
            let came = try await read(tab, look)
            if came.far != true { return came }
            await page.settle(timeout: Self.short)
        }
        // One that will not stay where it is put is read where it is, and the reply says so.
        var anywhere = look
        anywhere.from = nil
        var came = try await read(tab, anywhere)
        came.far = true
        return came
    }
    /// Reads what is in view. It counts as given then, and is owed until a reply has gone out with it.
    private func read(_ tab: Record, _ look: PageLook) async throws -> PageViewed {
        do {
            let came = try await tab.page.viewed(look)
            if !look.peek {
                tab.owed?.lines += came.lines
                tab.owed?.boxes += came.boxes ?? []
                if came.hid == true { tab.owed?.hid = true }
                if let front = came.front { tab.owed?.front = front }
            }
            return came
        } catch {
            // The page may have counted something as given that never came here: all of it is new again.
            if !look.peek { _ = try? await tab.page.viewed(PageLook(forget: true)) }
            throw error
        }
    }
    /// What scrolls by itself on the page, with the way to the rest of it: the end of the page is not the end of that.
    nonisolated static func apart(_ boxes: [PageViewed.Box]?) -> String {
        (boxes ?? []).map { box in
            let more = box.below ? box.above ? "above and below" : "below" : "above"
            return " \(box.frame ? "A frame" : "A part") of the page, \(box.ref), scrolls by itself and has more \(more): scroll with ref: \(box.ref) and to: \(box.below ? "end" : "top") for that."
        }.joined()
    }
    nonisolated static func unseen(_ say: Speech) -> String { " Text that can't be seen on the page is left out here: \(say.tool(.text)) has it, marked as not visible." }
    /// What a scroll by several screens or by pixels went by. `back`: it went up or to the left.
    nonisolated static func between(_ back: Bool) -> String { " It went past text that is not here: scroll \(back ? "down" : "up") for it, by 1 screen at a time." }
    nonisolated static func behind(_ dialog: String) -> String { " A dialog, \(dialog), is open in front of the page, and what the page says behind it was not read: close it first." }
    nonisolated static func passed(_ say: Speech) -> String {
        " The page moved on by itself: some of its text was passed by and is not here. Read it with \(say.tool(.text)) and find."
    }
    /// On by screens until the end, or until a text is in view: each one waits for what it loads, is seen by the person, and ends
    /// when they take over. Of a scroll to a text the reply has the last screen, and only that counts as given; else all that came
    /// into view.
    private func goOn(to goal: String, from before: PageScroller, way: CGVector, by delta: CGVector, known: [String], owed: [String], _ tab: Record) async throws -> Went {
        let page = tab.page, clock = ContinuousClock(), deadline = clock.now + Self.goesOn, across = way.dx != 0
        let wanted = Self.ends(goal) ? nil : Self.line(goal).lowercased()
        func has(_ lines: [String]) -> Bool { wanted.map { text in lines.contains { $0.lowercased().contains(text) } } ?? false }
        /// All in view, to find the text in it, also what was given before.
        let search = PageLook(limit: 1_000_000, across: across, peek: true)
        let first = try await read(tab, wanted == nil ? PageLook(limit: Self.room(owed), empty: owed.isEmpty, across: across, known: known) : search)
        var went = Went(halt: .end, place: before, screens: 0, lines: owed + (wanted == nil ? first.lines : [])), at = first.at
        func over(_ halt: Went.Halt) async throws -> Went {
            went.halt = halt
            if wanted != nil { went.lines += try await read(tab, PageLook(limit: max(1500, Self.room(owed)), across: across, known: known, glimpse: true)).lines }
            return went
        }
        if has(first.lines) { return try await over(.found) }
        if wanted == nil, first.more { return try await over(.full) }
        if !before.wheel { await page.point(at: CGPoint(x: before.x, y: before.y)) }
        var stood = false
        /// Reads what is in view now, after a move from `was`. Gives the end of the scroll if this is it.
        func see(_ was: PageScroller) async throws -> Went? {
            var next = wanted == nil ? PageLook(limit: Self.room(went.lines), empty: went.lines.isEmpty, across: across) : search
            next.from = at
            let came = try await look(tab, next)
            at = came.at ?? at
            if came.far == true { went.passed = true }
            went.place = (try? await page.scrolled()) ?? went.place
            if abs(went.place.top - was.top) >= 1 || abs(went.place.left - was.left) >= 1 { went.screens += 1 }
            if wanted == nil { went.lines += came.lines }
            if has(came.lines) { return try await over(.found) }
            if wanted == nil, came.more || Self.room(went.lines) <= 1 { return try await over(.full) }
            return nil
        }
        while true {
            // Before each screen, as before a click: the person may have clicked in the page, or taken it over.
            guard await Turn.pass() else { throw Turn.current?.stop ?? CancellationError() }
            try Task.checkCancellation()
            guard isOpen(tab) else { throw Stop(.failed, "The chat's browser closed while it scrolled.") }
            let begun = clock.now
            // A page that snaps to its sections goes on a little after it was read: that is read too, before it goes further.
            if went.screens > 0, let last = at, let now = try? await page.scrolled(), abs((across ? now.left : now.top) - last) > 2 {
                went.place = now
                if let end = try await see(now) { return end }
            }
            let was = went.place, screens = went.screens
            went.place = try await shift(was, by: delta, page)
            await page.settle(timeout: Self.long)
            if let end = try await see(was) { return end }
            // What the end began to load may still make it longer.
            if !went.place.more(way) { return try await over(page.loading || page.restless ? .loading : .end) }
            // It may have grown just then, with nothing to scroll a moment before, or keep the wheel to itself: once more, by script.
            let moved = went.screens > screens
            if !moved, stood { return try await over(.stuck) }
            stood = !moved
            if clock.now >= deadline { return try await over(.late) }
            let left = Self.eachScreen - (clock.now - begun)
            if left > .zero { try await Task.sleep(for: left) }
        }
    }
    /// What a scroll came to, in words: what moved, how far, and whether there is more that way. `ref`: the element whose
    /// part of the page was to move.
    nonisolated static func scrolled(_ before: PageScroller, _ after: PageScroller, _ way: CGVector, _ direction: String, _ amount: String, _ ref: String?) -> String {
        let moved = abs(after.top - before.top) >= 1 || abs(after.left - before.left) >= 1, more = after.more(way), vertical = way.dy != 0
        let part = ref.map { "the part of the page that holds \($0)" } ?? "a part of the page"
        guard moved else {
            if more { return "The page did not move, though it has more \(direction == "up" ? "above" : direction == "down" ? "below" : "to the \(direction)"): it may keep the wheel to itself." }
            if before.own { return "\(part.prefix(1).uppercased() + part.dropFirst()) is at its \(direction == "up" || direction == "left" ? "beginning" : "end") already: there is nothing further \(direction)." }
            return "The page is at its \(direction == "up" || direction == "left" ? "beginning" : "end") already: nothing on it scrolls further \(direction)."
        }
        guard after.own else {
            return "Scrolled \(direction) \(amount)." + (vertical ? " " + Position(x: after.left, y: after.top, width: after.across, height: after.full, viewWidth: after.width, viewHeight: after.height).place : "")
        }
        let start = "Scrolled \(part) \(direction) \(amount)\(ref == nil ? ", not the page itself" : ""). "
        guard more else { return start + "That is its \(direction == "up" || direction == "left" ? "beginning" : "end")." }
        let share = vertical ? after.top / max(1, after.full - after.height) : after.left / max(1, after.across - after.width)
        return start + "Now about \(Int((min(max(share, 0), 1) * 100).rounded()))% of the way, and there is more \(direction == "up" ? "above" : direction == "down" ? "below" : "to the \(direction)")."
    }

    private func pause(_ arguments: BrowserArguments) async throws -> Outcome {
        guard arguments.timeout != nil else {
            throw Stop(.badRequest, "Say what to wait for: text, ref or url. Or give timeout alone to wait that many seconds.")
        }
        let limit = Self.seconds(arguments.timeout, standard: 1, ceiling: 60)
        let clock = ContinuousClock(), deadline = clock.now + .seconds(limit)
        while clock.now < deadline {
            try Task.checkCancellation()
            try await Task.sleep(for: min(.milliseconds(200), deadline - clock.now))
        }
        let words = "Waited \(Self.span(.seconds(limit)))"
        return Outcome(words + ".", step: words)
    }
    private func waitFor(_ arguments: BrowserArguments, _ chat: OpenChat, _ tab: Record, _ say: Speech) async throws -> Outcome {
        let page = tab.page
        let text = arguments.text.flatMap { $0.isEmpty ? nil : $0 }
        let ref = try Self.ref(arguments.ref, say)
        let part = Self.word(arguments.url)
        guard text != nil || ref != nil || part != nil else {
            throw Stop(.badRequest, "Say what to wait for: text, ref or url. Or give timeout alone to wait that many seconds.")
        }
        let limit = Self.seconds(arguments.timeout, standard: 10, ceiling: 60)
        let what = [text.map { "the text \(Self.quoted($0, 60))" }, ref, part.map { "a URL with \(Self.quoted($0, 60))" }]
            .compactMap { $0 }.joined(separator: " and ")
        let mark = mark(tab)
        let clock = ContinuousClock(), begun = clock.now, deadline = begun + .seconds(limit)
        var rest = text == nil ? nil : tab.view.map { Rest($0) }
        while true {
            try Task.checkCancellation()
            guard isOpen(tab) else { throw Stop(.failed, "The chat's browser closed while waiting.") }
            // The page itself says when the text or the element comes. It is asked again every so often: another page may
            // have taken its place, and the person or the client may have called the wait off.
            let turn = max(.zero, min(Self.waitTurn, deadline - clock.now))
            var met = true
            if text != nil || ref != nil {
                do { met = try await page.comes(text: text, ref: ref, within: turn) } catch BrowserError.staleRef { throw BrowserError.staleRef(ref ?? "") } catch {
                    // No answer while one page goes and the next comes.
                    met = false
                    try await Task.sleep(for: min(.milliseconds(50), turn))
                }
            }
            if met, let part, !Self.matches(page.url, part) {
                met = false
                try await Task.sleep(for: min(.milliseconds(50), turn))
            }
            if met { break }
            let now = clock.now
            // The text was guessed, and the page has done what it was at and says something else.
            if now < deadline, await rested(tab, &rest) {
                let done = "The page does not show \(what), but it has finished what it was doing and nothing more changes, so it was not waited for any longer."
                let reply = await finish(tab, mark, settle: nil, done: done, say: say)
                throw Stop(.timeout, reply + "\nIf it should still come, wait for it again.")
            }
            guard now < deadline else {
                let waited = "Waited \(Self.span(.seconds(limit))), and the page does not show \(what) yet."
                if let sight = await sight(tab, say) {
                    throw Stop(.timeout, waited + " Wait longer with a timeout of up to 60 seconds, or go on from the page as it is now:\n" + sight)
                }
                throw Stop(.timeout, waited + " Take a snapshot to see what it shows, or wait longer with a timeout of up to 60 seconds.")
            }
        }
        let took = (clock.now - begun) / .milliseconds(100)
        let done = "The page shows \(what) (after \(Self.number((took).rounded() / 10)) s)."
        let reply = await finish(tab, mark, settle: nil, done: done, say: say)
        return Outcome(reply, step: "Waited for \(Self.clip(what, 60))")
    }
    private func readText(_ arguments: BrowserArguments, _ page: any Page, _ say: Speech) async throws -> Outcome {
        let scope = try Self.ref(arguments.scope, say)
        let limit = Self.clamp(arguments.amount, standard: 6000, 1 ... 100_000)
        let find = Self.word(arguments.find)
        let text = try await page.text(scope: scope, limit: limit, find: find)
        if let find, text.isEmpty {
            throw Stop(.noElement, "The \(scope == nil ? "page's" : "part's") text does not have \(Self.quoted(find, 60)). Try one word of it, or read the text without find.")
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return Outcome("The \(scope == nil ? "page" : "part \(scope!)") has no readable text yet. Wait for it with \(say.tool(.wait)), or take a snapshot.",
                           step: "Read the text")
        }
        return Outcome(BrowserPolicy.untrusted(text, source: Self.display(page.url)), step: "Read the text")
    }
    private func readConsole(_ tab: Record, _ say: Speech) -> Outcome {
        let page = tab.page
        absorb(tab)
        var box = tab.console
        tab.console = Console()
        // What an earlier page of the tab said is no clue to this one: it is told apart, its errors alone.
        let earlier = box.lines.filter { $0.page.map { $0 != page.generation } ?? false }
        box.lines.removeAll { $0.page.map { $0 != page.generation } ?? false }
        let before = Self.earlier(earlier, source: Self.display(page.url))
        guard !box.lines.isEmpty else {
            let text = box.dropped > 0 ? "\(box.dropped) console lines came in, too many to keep. Reload to see new ones from the start."
                : earlier.isEmpty ? "No console messages or page errors since the last time." : "No console messages or errors of this page since the last time."
            return Outcome(text + before + (unread(besides: tab, say).map { "\n" + $0 } ?? ""), step: "Read the console")
        }
        let shown = box.lines.suffix(50)
        let older = box.lines.count - shown.count + box.dropped
        let errors = box.lines.filter(\.fault).count
        var lines = shown.map { "\($0.level): " + Self.clip(Self.line($0.text), 400) }
        // Fifty long lines are still more than a small model wants at once.
        while lines.count > 1 && lines.reduce(0, { $0 + $1.count }) > 12_000 { lines.removeFirst() }
        let hidden = older + shown.count - lines.count
        var text = errors == 0 ? "No errors." : errors == 1 ? "1 error." : "\(errors) errors."
        text += "\n" + BrowserPolicy.untrusted(lines.joined(separator: "\n"), source: Self.display(page.url))
        if hidden > 0 { text += "\n\(hidden) older line\(hidden == 1 ? " is" : "s are") not shown." }
        text += before
        if let elsewhere = unread(besides: tab, say) { text += "\n" + elsewhere }
        return Outcome(text, step: "Read the console")
    }
    /// What earlier pages of the tab wrote to the console, in a line of its own, with up to five of their errors.
    nonisolated static func earlier(_ lines: [BrowserConsoleLine], source: String) -> String {
        guard !lines.isEmpty else { return "" }
        let faults = lines.filter(\.fault)
        let text = "\nEarlier pages: \(lines.count) line\(lines.count == 1 ? "" : "s"), "
            + (faults.isEmpty ? "no errors." : faults.count == 1 ? "1 error:" : "\(faults.count) errors" + (faults.count > 5 ? ", the last 5:" : ":"))
        guard !faults.isEmpty else { return text }
        return text + "\n" + BrowserPolicy.untrusted(faults.suffix(5).map { "\($0.level): " + clip(line($0.text), 200) }.joined(separator: "\n"), source: source)
    }
    /// The requests of the page since the last call, or every one kept. Those still under way are shown each time, until done.
    private func readNetwork(_ arguments: BrowserArguments, _ tab: Record, _ say: Speech) -> Outcome {
        let page = tab.page
        let step = "Read the requests"
        let taken = page.takeRequests()
        guard taken.watching else {
            return Outcome("This Mac's WebKit does not tell Shellstar about a page's requests, so there are none to list. Failed loads that the page itself notices are in \(say.tool(.console)).",
                           step: step)
        }
        var box = tab.network
        box.add(taken.done, dropped: taken.dropped)
        let every = arguments.all == true
        let dropped = box.dropped
        var list = (every ? box.lines : Array(box.lines[box.seen...])) + taken.pending
        box.seen = box.lines.count
        box.dropped = 0
        tab.network = box
        list.sort { $0.begun < $1.begun }
        // Requests from before the page that shows are another page's: counted, not listed, unless all are asked for.
        var past: [BrowserRequestLine] = []
        if !every, let shown = (box.lines + taken.pending).last(where: { $0.opened }) {
            past = list.filter { $0.begun < shown.begun }
            list.removeAll { $0.begun < shown.begun }
        }
        let part = arguments.url.map { Self.line($0).lowercased() }.flatMap { $0.isEmpty ? nil : $0 }
        if let part { list = list.filter { $0.url.lowercased().contains(part) || $0.moved?.lowercased().contains(part) == true } }
        let onlyFailed = arguments.failed == true
        if onlyFailed { list = list.filter(\.failed) }
        let since = every ? "kept" : "since the last time"
        let noun = onlyFailed ? "failed request" : "request"
        let whose = part.map { " whose URL contains \"\(Self.clip($0, 60))\"" } ?? ""
        let missed = past.filter(\.failed).count
        let lost = (past.isEmpty ? "" : "\n\(past.count) request\(past.count == 1 ? "" : "s") of earlier pages \(past.count == 1 ? "is" : "are") not listed"
                    + (missed > 0 ? " (\(missed) failed)" : "") + ": give all to see \(past.count == 1 ? "it" : "them").")
            + (dropped > 0 && !every ? "\n\(dropped) more came in, too many to keep." : "")
        guard !list.isEmpty else { return Outcome("No \(noun)s\(whose) \(since).\(lost)", step: step) }
        let now = ContinuousClock.now
        let failed = list.filter(\.failed).count, pending = list.filter { !$0.done }.count, total = list.count
        // What a page is made of and what came as it should is one line, unless it was asked for.
        var folded = ""
        if !every, part == nil, !onlyFailed {
            let plain = list.filter(\.plain)
            if plain.count > 3 {
                list.removeAll(where: \.plain)
                let kinds = [("script", "script"), ("stylesheet", "style sheet"), ("image", "picture"), ("font", "font")].compactMap { kind, word -> String? in
                    let count = plain.filter { $0.kind == kind }.count
                    return count == 0 ? nil : "\(count) \(word)\(count == 1 ? "" : "s")"
                }
                folded = "\nAlso loaded, without a failure: \(kinds.joined(separator: ", ")). all lists them, url those with a word in their URL."
            }
        }
        let shown = list.suffix(50)
        var lines = shown.map { Self.clip(Self.line(BrowserNetwork.line($0, now: now)), 500) }
        // Fifty long lines are still more than a small model wants at once.
        while lines.count > 1 && lines.reduce(0, { $0 + $1.count }) > 12_000 { lines.removeFirst() }
        let hidden = list.count - lines.count
        var counts: [String] = []
        if !onlyFailed { counts.append(failed == 0 ? "none failed" : "\(failed) failed") }
        if pending > 0 { counts.append("\(pending) still under way") }
        var text = "\(total) \(noun)\(total == 1 ? "" : "s")\(whose) \(since)"
            + (counts.isEmpty ? "." : ": " + counts.joined(separator: ", ") + ".")
        if !lines.isEmpty { text += "\n" + BrowserPolicy.untrusted(lines.joined(separator: "\n"), source: Self.display(page.url)) }
        if hidden > 0 { text += "\n\(hidden) older request\(hidden == 1 ? " is" : "s are") not shown." }
        return Outcome(text + folded + lost, step: step)
    }
    private func screenshot(_ arguments: BrowserArguments, _ page: any Page) async throws -> Outcome {
        guard let config else { throw Stop(.failed, "The browser has not started. Start the chat again from Shellstar's window.") }
        let whole = arguments.all ?? false
        let data = try await page.screenshot(full: whole)
        guard !data.isEmpty else { throw Stop(.failed, "The page gave no picture. Take a snapshot to read it instead.") }
        let folder = Self.files(in: config).appendingPathComponent("shots", isDirectory: true)
        try Self.guarded(folder)
        Self.sweep(folder)
        let file = folder.appendingPathComponent(UUID().uuidString + ".png")
        guard fm.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw Stop(.failed, "The picture could not be saved. Take a snapshot to read the page instead.")
        }
        let pixels = Self.pixels(data)
        let size = pixels.map { " (\($0.width)×\($0.height) pixels)" } ?? ""
        var words = "A picture of \(whole ? "the whole page" : "the visible part of the page")\(size)."
        if whole, let pixels, pixels.height >= BrowserTab.tallest, let at = await position(page), at.height > Double(pixels.height) + 1 {
            words = "A picture of the top of the page, \(pixels.width)×\(pixels.height) of its \(Self.number(at.height.rounded())) pixels in height. For what is further down, scroll there and take one without all."
        }
        return Outcome(words, image: file.path, step: "Took a screenshot")
    }
    private func runScript(_ arguments: BrowserArguments, _ chat: OpenChat, _ tab: Record, _ say: Speech) async throws -> Outcome {
        let page = tab.page
        guard policy.scripts else {
            throw Stop(.blocked, "Running JavaScript in pages is switched off. The person can allow it in Shellstar's Settings › Browser for Agents › Allow Scripts in Pages; until then use snapshot, click, fill and text.")
        }
        guard let expression = arguments.expression, !expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Stop(.badRequest, "\(say.tool(.eval)) needs a JavaScript expression, such as document.title.")
        }
        let mark = mark(tab)
        let result: Any?
        do {
            do {
                result = try await page.evaluate(Self.script(expression, statements: false), arguments: [:], in: .page)
            } catch let error where Self.unparsed(error) {
                // Statements rather than an expression: they run as a function body, where `return` gives the value.
                result = try await page.evaluate(Self.script(expression, statements: true), arguments: [:], in: .page)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Stop(.failed, "The expression threw an error:\n"
                       + BrowserPolicy.untrusted(Self.clip(Self.message(error), 1000), source: Self.display(page.url))
                       + "\nFix the expression and try again.")
        }
        var json = (result as? String) ?? (result == nil ? "undefined" : String(describing: result!))
        if json.count > 4000 { json = String(json.prefix(4000)) + " … (cut at 4,000 characters)" }
        let text = await finish(tab, mark, settle: Self.short, done: "The expression returned:", facts: [json], report: false, say: say)
        return Outcome(text, step: "Ran a script")
    }

    // MARK: Replies

    /// How long a command waits for what it set off: a click or a key may load something, typing seldom does.
    static let long: Duration = .seconds(3)
    static let short: Duration = .milliseconds(1500)
    /// How long a page is left to say that something has come, before it is asked again.
    static let waitTurn: Duration = .milliseconds(250)

    func mark(_ tab: Record) -> Mark {
        Mark(generation: tab.page.generation, url: tab.page.url, title: tab.page.title, time: Date(), serial: serial)
    }
    /// The same for a click or a key, with the page as it is at this moment, where it is not as the agent last saw it. What changed
    /// by itself, as a clock does, or came late from the step before, is none of this step's doing.
    private func ready(_ tab: Record) async -> Mark {
        var mark = mark(tab)
        let page = tab.page
        guard let old = tab.view, old.generation == page.generation, let words = await page.before(),
              let snapshot = try? await page.snapshot(scope: nil, all: true, limit: 200), page.generation == old.generation else { return mark }
        remember(tab, snapshot.elements)
        let view = View(snapshot, generation: old.generation, said: words.said)
        mark.before = Before(view: view, news: Self.news(snapshot, view, since: old))
        return mark
    }
    /// The one short reply after a changing command: what was done, then between the markers what the page shows
    /// now. That is the controls that changed since the agent's last view of it, or the whole page when another one
    /// loaded (`whole`), with what the page says and its new console errors, so that the agent need not take a
    /// snapshot to see what its action did. `awaiting`: text to wait for first. `acted`: the ref that was clicked,
    /// to tell when it is still busy. Without `report`, it only says that the page changed. `measure`: say whether the
    /// page is wider than its screen, as a page that loads at a fixed size always does.
    /// `effect`: the step ought to change something on the page, so a page that shows nothing of it yet is looked at again.
    /// `step`: the click or the key, to count it while nothing comes of it.
    /// `watched`: the page was told that the step begins, so that what no list shows can be told of it. As `effect`, unless said.
    func finish(_ tab: Record, _ mark: Mark, settle: Duration?, done: String?, effect: Bool = false, facts: [String] = [],
                whole: Bool = false, report: Bool = true, awaiting: String? = nil, shownBefore: Bool = false, acted: String? = nil,
                follow: Bool = false, measure: Bool = false, watched: Bool? = nil, step: Step? = nil, read: Bool = false, brief: Bool = false, say: Speech) async -> String {
        let page = tab.page, begun = ContinuousClock.now
        if let settle { await page.settle(timeout: settle) }
        var after: [String] = []
        var came = false
        if let awaiting, shownBefore {
            // The text was there before the action, as a link in the site's navigation often is: it cannot tell
            // when the action is done, so the reply is made as without it, busy or not.
            after.append("The page showed the text \(Self.quoted(awaiting, 60)) before this too, so wait_for did not wait. "
                         + "Wait for text the action brings, such as a message, with \(say.tool(.wait)).")
        } else if let awaiting {
            let waited = await expect(awaiting, tab)
            came = waited.came
            after.append(waited.rested
                         ? "The page does not show the text \(Self.quoted(awaiting, 60)), but it has finished what it was doing and nothing more changes. If it should still come, wait for it with \(say.tool(.wait))."
                         : waited.came
                         ? "The page shows the text \(Self.quoted(awaiting, 60)) (after \(Self.number((waited.took * 10).rounded() / 10)) s)."
                         : "Waited \(Self.span(expecting)), and the page does not show the text \(Self.quoted(awaiting, 60)) yet. Wait longer with \(say.tool(.wait)), or go on from what the page shows.")
        }
        if follow, let acted { await page.follow(acted) }
        page.rest()
        var facts = facts
        let earlier = tab.view
        var seen = report ? await survey(tab, whole: whole, before: mark.before) : nil
        if effect, !came, let first = seen, page.generation == mark.generation {
            seen = await again(tab, first, since: begun, against: earlier, before: mark.before, acted: acted, settle: settle ?? Self.long)
        }
        let went = page.url.map { $0 != mark.url || page.title != mark.title } ?? false
        if let url = page.url, seen?.whole != true, went {
            facts.append(Self.pageLine(title: page.title, url: url))
        }
        let written = absorb(tab)
        var nothing = false, refusal: String? = nil
        // What the page asked for and the app does not do for the agent, in the app's own words.
        var kept: [String] = []
        for refusal in written.lazy.filter({ $0.time >= mark.time }).compactMap(\.refusal) where !kept.contains(refusal) && kept.count < 2 { kept.append(refusal) }
        // What a click or a key brought besides a change of the page: what the page copied, and the page of a tab it opened.
        let copied = step == nil ? nil : tab.tab.takeCopied(), made = step == nil ? nil : await opened(by: tab, since: mark, say)
        if let seen {
            // Also where so much changed that the page is listed anew, as when each field of a short form is marked.
            if watched ?? effect, page.generation == mark.generation, !seen.notices.refused.isEmpty {
                facts.append("The form was not sent: " + seen.notices.refused.map { Self.clip(Self.line($0), 180) }.joined(separator: "; "))
                // It got no further by that, also where the first try marked the fields, unless something else came of it.
                if !went, copied == nil, made == nil, kept.isEmpty, asked(tab, mark, all: false).isEmpty { refusal = seen.notices.refused.joined(separator: "; ") }
            }
            // A scroll that read says what came into view: that is what was seen of it.
            if !seen.whole, !read {
                let sent = asked(tab, mark, all: seen.quiet)
                var seldom = watched ?? effect ? seen.notices : PageNotices()
                if seen.quiet, sent.isEmpty, seldom.looks.isEmpty, seldom.texts.isEmpty, seldom.canvases > 0 {
                    let pictures = await page.pictures()
                    seldom.looks = pictures.other
                    if pictures.other.isEmpty, pictures.unread { after.append("What a canvas on the page shows is not seen here: take a \(say.tool(.screenshot)) if it matters and you can read images.") }
                }
                if let words = Self.unlisted(seldom, sent: sent, quiet: seen.quiet, elsewhere: went || copied != nil || made != nil || !kept.isEmpty || !seldom.refused.isEmpty) {
                    facts.append(words)
                    nothing = words == Self.nothingSeen
                }
                if nothing, !seen.notices.movers.isEmpty { facts.append("The page changes by itself: " + seen.notices.movers.prefix(2).map { Self.clip(Self.line($0.now), 60) }.joined(separator: "; ")) }
            }
            // Of the page it went through the agent has the text here: a new list of all of it would be as long again. After one
            // screen it gets that list, for the controls.
            let stays = read && brief && page.generation == mark.generation
            facts += read ? Self.beside(seen, brief: brief, stays: stays) : seen.lines
            if !seen.earlier.isEmpty { facts += ["Changed before this step, by itself or late from the one before:"] + seen.earlier }
            if !(stays && seen.whole) { after += seen.left.map { $0.words(say) } }
        }
        after += kept
        if step != nil, tab.tab.takeMenu() { after.append("The page has no menu of its own there.") }
        if let copied {
            after.append("The page copied this. The person's clipboard was left as it is:\n" + BrowserPolicy.untrusted(Self.clip(copied, 2000), source: Self.display(page.url)))
        }
        if let made { after.append(made) }
        tab.answered = .now
        let fixed = tab.tab.layout.size != nil
        if measure || fixed && seen?.whole == true, let width = try? await page.wide() {
            facts += width.parts.map { "Too wide: \($0.what)" + ($0.name.isEmpty ? "" : " " + Self.quoted($0.name, 40)) + ", \($0.width) px" }
            if !width.fits {
                after.append("The page is \(width.page) px wide on a screen of \(width.screen) px: "
                             + (width.clipped ? "what is past the edge is cut off." : "it scrolls sideways."))
            } else if fixed {
                after.append("Nothing on the page is wider than the screen (\(width.screen) px).")
            }
        }
        let faults = written.filter { $0.fault && $0.time >= mark.time }
        for fault in faults.prefix(2) { facts.append("Console \(fault.level): " + Self.clip(Self.line(fault.text), 200)) }
        let busy = !came && page.generation == mark.generation ? seen?.working(on: acted) ?? [] : []
        if !busy.isEmpty { facts.append("Still busy: " + busy.prefix(2).joined(separator: "; ")) }
        var lines = done.map { [$0] } ?? []
        if !facts.isEmpty { lines.append(BrowserPolicy.untrusted(facts.joined(separator: "\n"), source: Self.display(page.url ?? mark.url))) }
        lines += after
        for refusal in refusals[tab.chat] ?? [] where refusal.serial > mark.serial && refusal.tab == tab.name {
            lines.append(refusal.words(say, own: false))
        }
        if let approval = question(tab) {
            lines.append("The page wants to open \(approval.site), which the person has to allow first. Wait a moment, then take a snapshot.")
        } else if seen == nil, page.generation != mark.generation {
            lines.append("The page changed: take a new snapshot.")
        }
        // A page still at work has not said its last word.
        let working = !busy.isEmpty || (!came && (page.loading || page.restless))
        let idle = nothing || refusal != nil
        if let step, step.counted, !working || !idle, let words = count(step, tab, nothing: idle, refusal: refusal, movers: seen?.notices.movers ?? [], say: say) { lines.append(words) }
        if working {
            lines.append("The page is still \(busy.isEmpty && page.loading ? "loading" : "working"): wait for what you expect with \(say.tool(.wait)) before you act on it.")
        }
        let more = faults.count - 2
        if more == 1 { lines.append("1 more new console error: read it with \(say.tool(.console)).") }
        if more > 1 { lines.append("\(more) more new console errors: read them with \(say.tool(.console)).") }
        return lines.joined(separator: "\n")
    }
    nonisolated static let nothingSeen = "No change seen on the page."
    /// A click or a key of the agent's, as it is counted while nothing comes of it.
    struct Step: Equatable, Sendable {
        /// What was clicked, by its ref or its place, or the key.
        let at: String
        /// Its name as the page has it, for the person: `Place Order`. Empty for a place or an element without one.
        var name = ""
        /// `button`, `link`. Empty for a place.
        var role = ""
        var key: String? = nil
        /// It is to bring something each time. Not the pointer alone, or a key that only moves.
        var counted = true
    }
    /// The same step again and again, with nothing seen of it, on a page that stays as it is.
    struct Still: Equatable, Sendable {
        let step: Step
        let tab: String
        /// The page as the lists had it after the last one: when it is another by now, something came of it after all.
        var view: View? = nil
        /// The chat's turn: in the next one the person may have asked for the same.
        var turn = 0
        var times = 1
        /// Others of which nothing came were done in between.
        var apart = false
        /// Why the form was not sent, each time the same.
        var refusal: String? = nil
    }
    /// From how many times on the agent is told. Its answer is the same each time, so a small model goes on: after six, a 4B model
    /// clicked once more in 5 of 16 tries, and in none with these words, which name the next step.
    nonisolated static let stillTold = 3
    /// Counts the step where nothing was seen of it, or forgets those of its page. What the agent is told, from the third time on.
    /// `movers`: what changes on the page by itself, which makes it no other page. `refusal`: a form was not sent, and why: for another
    /// reason than the last time it is another try.
    private func count(_ step: Step, _ tab: Record, nothing: Bool, refusal: String?, movers: [PageMover], say: Speech) -> String? {
        let turn = chats?().first { $0.id == tab.chat }?.turnsOver ?? 0, all = (still[tab.chat] ?? []).filter { $0.turn == turn }
        let others = all.filter { $0.tab != tab.name }
        guard nothing, let view = tab.view else {
            still[tab.chat] = others.isEmpty ? nil : others
            return nil
        }
        var next = Still(step: step, tab: tab.name, view: view, turn: turn, refusal: refusal)
        var mine = all.filter { $0.tab == tab.name && $0.view.map { view.same(as: $0, but: movers) } == true }
        if let at = mine.firstIndex(where: { ($0.step.at, $0.step.key) == (step.at, step.key) }) {
            if mine[at].refusal == refusal { (next.times, next.apart) = (mine[at].times + 1, mine[at].apart || all.last != mine[at]) }
            mine.remove(at: at)
        }
        // The newest is the last.
        still[tab.chat] = others + mine + [next]
        return next.times >= Self.stillTold ? Self.standing(next, local: tab.page.url.map(Self.local) ?? false, console: say.tool(.console), wait: say.tool(.wait)) : nil
    }
    nonisolated static func standing(_ still: Still, local: Bool, console: String, wait: String) -> String {
        let kind = ["button", "link", "checkbox", "radio", "switch", "tab", "menuitem", "option", "slider"].contains(still.step.role) ? still.step.role : "element"
        let times = "\(still.times) times" + (still.apart ? "" : " in a row")
        if still.refusal != nil {
            return (still.step.key.map { "Pressing \($0) was refused \(times), for the same reason. Do not press it again." } ?? "This same click was refused \(times), for the same reason. Do not click it again.")
                + " Put right what the form says first."
        }
        let same = still.step.key.map { "Pressing \($0) changed nothing \(times). Do not press it again." } ?? "This same click changed nothing \(times). Do not click it again."
        return same + " Find out why: read the errors with \(console), " + (local ? "read the code of this \(still.step.key == nil ? kind : "page")" : "try another way") + ", or wait for it with \(wait)."
    }
    /// What a step did besides what the lists show: what the page sent, how it looks now, what has the focus, how far it scrolled. With
    /// changes in the lists (`quiet` is false) only what it sent. Nil when there is nothing to say of it: the lists or something
    /// `elsewhere` say what came of the step. That nothing was seen is said only when nothing was.
    nonisolated static func unlisted(_ notices: PageNotices, sent: [String], quiet: Bool, elsewhere: Bool = false) -> String? {
        let request = sent.isEmpty ? [] : ["The page sent " + sent.joined(separator: "; ") + "."]
        guard quiet else { return request.first }
        // A text is told as any other is.
        if !notices.texts.isEmpty { return (request + notices.texts.prefix(4).map { "New text: " + clip(line($0), 160) }).joined(separator: "\n") }
        var said = request
        let looks = notices.looks.map { clip(line($0), 160) }
        if !looks.isEmpty { said.append("The page looks different now: " + looks.joined(separator: "; ") + ".") }
        if let focus = notices.focus { said.append("The focus is in " + clip(line(focus), 80) + " now.") }
        if abs(notices.scrolled) > 4 { said.append("The page scrolled \(notices.scrolled > 0 ? "down" : "up") by \(abs(notices.scrolled)) px.") }
        if said.isEmpty { return elsewhere ? nil : nothingSeen }
        return (said + [looks.isEmpty ? "No text or control changed." : "Its text and controls are the same."]).joined(separator: " ")
    }
    /// What the page asked its own server for in a step, `POST /api/basket: 200`: what may have changed something there, and with
    /// `all` what it only read too. Not what it also asks for when nobody does anything, as a page that looks for news does.
    private func asked(_ tab: Record, _ mark: Mark, all: Bool) -> [String] {
        guard let page = tab.page.url else { return [] }
        func place(_ request: BrowserRequestLine) -> String { request.method + " " + request.url.prefix { $0 != "?" && $0 != "#" } }
        let every = tab.page.requests(since: min(tab.answered ?? mark.began, mark.began))
        // Twice for what writes: one alone may be the late work of the step before, as a page saves a moment after one typed.
        let before = Dictionary(every.filter { $0.begun < mark.began }.map { (place($0), 1) }, uniquingKeysWith: +)
        let sent = every.filter { request in
            let writes = !["GET", "HEAD", "OPTIONS"].contains(request.method.uppercased())
            guard request.begun >= mark.began, !request.cancelled, before[place(request), default: 0] < (writes ? 2 : 1), let url = URL(string: request.url) else { return false }
            guard writes || all, ["fetch", "xhr", "beacon"].contains(request.kind) || writes else { return false }
            return url.host == page.host || Self.local(url)
        }
        let words = sent.map { request in
            let url = URL(string: request.url), own = url?.host == page.host && url?.port == page.port
            let path = own ? url?.path(percentEncoded: true) ?? "/" : BrowserNetwork.shown(String(request.url.prefix { $0 != "?" && $0 != "#" }), most: 100)
            return Self.clip(request.method.uppercased() + " " + (path.isEmpty ? "/" : path), 100) + ": "
                + (request.failure.map { Self.clip(Self.line($0), 80) } ?? request.status.map(String.init) ?? "no answer yet")
        }
        return words.count > 3 ? Array(words.prefix(3)) + ["\(words.count - 3) more"] : words
    }
    /// A page of this Mac: the project's own, most likely.
    nonisolated static func local(_ url: URL) -> Bool {
        if url.isFileURL { return true }
        if case .web(let host, _) = BrowserPolicy.Address(url) { return host.loopback }
        return false
    }
    /// What a reply that has the text in view says of the page beside it: not that nothing changed, nor the new text again. `brief`:
    /// after many screens, how many controls came instead of each.
    nonisolated static func beside(_ seen: Survey, brief: Bool, stays: Bool) -> [String] {
        if seen.quiet { return [] }
        if seen.whole { return stays ? ["The page has other controls now, \(seen.elements.count) in all, not listed: act on one by its name."] : seen.lines }
        var lines = seen.lines.filter { !$0.hasPrefix("New text: ") && !$0.hasPrefix("Text gone: ") }
        let fresh = lines.filter { $0.hasPrefix("+ ") }.count
        if brief, fresh > 12 {
            lines.removeAll { $0.hasPrefix("+ ") }
            lines.append("+ \(fresh) controls, not listed: act on one by its name.")
        }
        if let head = lines.firstIndex(where: { $0.hasPrefix("Changes on the page") }), !lines.contains(where: { $0.hasPrefix("+ ") || $0.hasPrefix("~ ") }) { lines.remove(at: head) }
        return lines
    }
    /// How long a step that changed nothing gets before the reply says so, and one the page is still at work on: a control
    /// that went disabled, which it may stay, and a page that says itself that it is busy.
    static let secondLook: Duration = .milliseconds(300), disabledLook: Duration = .milliseconds(600), busyLook: Duration = .milliseconds(1500)
    /// Looks at the page again where the first look came too early for a sign the app does not see, such as a message a
    /// server pushes. Always against the agent's view from before the step.
    private func again(_ tab: Record, _ first: Survey, since begun: ContinuousClock.Instant, against earlier: View?, before: Before?, acted: String?,
                       settle: Duration) async -> Survey? {
        let page = tab.page, clock = ContinuousClock(), generation = page.generation
        // What said that it was busy before the step, such as a bar that shows a figure, has nothing to do with it.
        let standing = earlier?.busy ?? []
        func fresh(_ look: Survey) -> [String] { look.busy.filter { !standing.contains(Self.unnumbered($0)) } }
        func limit(_ look: Survey) -> Duration? {
            if look.quiet { return Self.secondLook }
            if !fresh(look).isEmpty { return Self.busyLook }
            return look.working(on: acted).count > look.busy.count ? Self.disabledLook : nil
        }
        var last = first
        while let limit = limit(last), clock.now - begun < limit, !Task.isCancelled, isOpen(tab) {
            try? await Task.sleep(for: min(last.quiet ? limit : .milliseconds(100), limit - (clock.now - begun)))
            await page.settle(timeout: settle)
            // Another page came of it after all: that one is listed whole.
            if page.generation == generation { tab.view = earlier }
            guard let next = await survey(tab, whole: false, before: before) else { return last }
            last = next
            if page.generation != generation { break }
        }
        return last
    }
    /// A line without its figures: `progressbar "Upload" 40%` and 45% are the same bar.
    nonisolated static func unnumbered(_ line: String) -> String { line.filter { !$0.isNumber && $0 != "%" } }
    /// What a shortcut does in a browser's own window, by the tool that does it here. Empty for one that no tool does, nil for one that is the page's.
    nonisolated static func outside(_ key: String, _ say: Speech) -> String? {
        var parts = key.lowercased().split(separator: "+").map(String.init)
        guard let last = parts.popLast() else { return nil }
        let meta = parts.contains { ["meta", "cmd", "command"].contains($0) }
        if last == "f5", parts.isEmpty { return "load the page again with \(say.tool(.reload))" }
        guard meta else { return nil }
        switch last {
        case "w": return "close a tab with \(say.tool(.tabs)) and close"
        case "t": return "open a tab with \(say.tool(.tabs)) and new"
        case "arrowleft", "arrowright", "left", "right": return parts.count > 1 ? "switch tabs with \(say.tool(.tabs)) and select" : nil
        case "l": return "open an address with \(say.tool(.open))"
        case "r": return "load the page again with \(say.tool(.reload))"
        case "[": return "go back with \(say.tool(.back))"
        case "]": return "go forward with \(say.tool(.forward))"
        case "f": return "look for something with \(say.tool(.find))"
        case "q", "n", "h", "m", ",": return ""
        default: return nil
        }
    }
    /// The keys that open a select's list, with Option too.
    nonisolated static func unfolds(_ key: String) -> Bool {
        ["space", "arrowup", "arrowdown", "up", "down"].contains(key == " " ? "space" : key.split(separator: "+").last.map { $0.lowercased() } ?? "")
    }
    /// Whether the focus is on a select whose list is a menu.
    nonisolated static let onSelect = """
        let at = document.activeElement;
        while (at) {
          let inner = at.shadowRoot && at.shadowRoot.activeElement;
          try { inner = inner || at.contentDocument && at.contentDocument.activeElement } catch (_) {}
          if (!inner) break;
          at = inner;
        }
        return !!at && at.localName === 'select' && !at.multiple && at.size < 2;
        """
    /// Keys that move the focus or the page, after which nothing on the page has to change.
    nonisolated static func moves(_ key: String) -> Bool {
        let last = key.split(separator: "+").last.map { $0.lowercased() } ?? ""
        return ["tab", "arrowup", "arrowdown", "arrowleft", "arrowright", "up", "down", "left", "right", "home", "end", "pageup", "pagedown", "shift",
                "meta", "control", "alt", "a", "c"].contains(last) && !(key.count == 1)
    }
    /// An action's `wait_for`, and whether the page shows that text already, before the action: then its coming
    /// says nothing about the action.
    private func expectable(_ given: String?, _ page: any Page) async -> (text: String?, shown: Bool) {
        guard let text = Self.word(given) else { return (nil, false) }
        return (text, (try? await page.contains(text)) == true)
    }
    /// Whether a page that was at work has done it, as `Rest` tells. It looks now and then, and leaves the agent's view of
    /// the page as it was: the agent has not heard of what is new.
    private func rested(_ tab: Record, _ rest: inout Rest?) async -> Bool {
        guard rest?.due(.now) == true, !tab.page.loading else { return false }
        let view = tab.view, idle = tab.page.idle
        defer { tab.view = view }
        guard await survey(tab, whole: false) != nil, let now = tab.view else { return false }
        return rest?.done(now, idle: idle, at: .now) == true
    }
    /// Waits for text after an action, as `wait` does, up to `awaiting`.
    private func expect(_ text: String, _ tab: Record) async -> (came: Bool, took: Double, rested: Bool) {
        let page = tab.page, clock = ContinuousClock(), begun = clock.now, deadline = begun + expecting
        var rest = tab.view.map { Rest($0) }
        while !Task.isCancelled {
            let turn = max(.zero, min(Self.waitTurn, deadline - clock.now))
            do {
                if try await page.comes(text: text, ref: nil, within: turn) { return (true, (clock.now - begun) / .seconds(1), false) }
            } catch {
                try? await Task.sleep(for: min(.milliseconds(50), turn))
            }
            guard clock.now < deadline else { break }
            if await rested(tab, &rest) { return (false, (clock.now - begun) / .seconds(1), true) }
        }
        return (false, (clock.now - begun) / .seconds(1), false)
    }

    /// The most characters the whole page takes in a reply, about 1,500 tokens: past it, the headings and text
    /// go first, then the controls are cut, and a snapshot has the rest.
    nonisolated static let sightBudget = 4000
    /// What the page shows now against the agent's last view of it: the new (+) and changed (~) controls and those
    /// that went, or the whole page when another document loaded, there was no view yet, `whole` asks for it, or
    /// most of it changed. Then what the page says that the last view did not: live regions, a field's error, a
    /// dialog. It becomes the agent's view. Nil when the page cannot be read.
    /// `before`: the page just before the step, where it had changed since the agent's last view.
    func survey(_ tab: Record, whole forced: Bool, before: Before? = nil) async -> Survey? {
        let page = tab.page
        guard page.url != nil, let snapshot = try? await page.snapshot(scope: nil, all: true, limit: 200) else { return nil }
        var notices = (try? await page.notices()) ?? PageNotices()
        remember(tab, snapshot.elements)
        let old = tab.view.flatMap { $0.generation == page.generation ? $0 : nil }, before = before.flatMap { $0.view.generation == page.generation ? $0 : nil }
        var now = View(snapshot, generation: page.generation, said: notices.said)
        now.busy = notices.busy.map(Self.unnumbered)
        tab.view = now
        var unseen = notices.said.filter { !(old?.said.contains($0) ?? false) }
        var elements: [String: PageElement] = [:]
        for element in snapshot.elements { elements[element.ref] = element }
        var lines: [String] = [], earlier: [String] = []
        var drawn = true, quiet = false
        if let old, !forced {
            let news = Self.news(snapshot, now, since: before?.view ?? old)
            // Nothing but figures that may be a clock's: a moment tells.
            if !notices.doubt.isEmpty, news.but(notices.movers + notices.doubt).isEmpty, let proof = await page.proof() { (notices.texts, notices.movers) = (proof.texts, proof.movers) }
            let own = news.but(notices.movers), prior = before?.news.but(notices.movers) ?? News()
            let size = now.lines.values.reduce(0) { $0 + $1.count + 1 }
            if (own.controls + prior.controls).reduce(0, { $0 + $1.line.count + 3 }) <= size * 6 / 10 {
                drawn = false
                (lines, unseen, quiet) = (own.lines, own.said, own.isEmpty)
                if let before { earlier = Self.standing(prior, now, since: before.view) }
            }
        }
        var left: [Left] = []
        if drawn {
            (lines, left) = Self.drawn(snapshot)
            // What a scroll needs not give again: the text of the list, line by line, as the agent has it.
            tab.listed = (page.generation, lines.filter { !$0.hasPrefix("- ") }.map { line in
                let text = line.hasPrefix("\\") ? String(line.dropFirst()) : line
                return text.hasPrefix("#") ? String(text.drop { $0 == "#" }.dropFirst()) : text
            })
        }
        lines += unseen.prefix(3).map { "Message: " + Self.clip($0, 200) }
        // Buttons that were there and went disabled since the last view: a form sent with Enter that is saving.
        let stopped = snapshot.elements.filter { element in
            guard let old, old.lines[element.ref] != nil, !old.disabled.contains(element.ref) else { return false }
            return element.role == "button" && element.states.contains("disabled")
        }.map(\.ref)
        return Survey(lines: lines, whole: drawn, busy: notices.busy, elements: elements, stopped: stopped, left: left, quiet: quiet, notices: notices, earlier: earlier)
    }
    /// What differs in `now`, which `snapshot` shows, from an earlier look at the same page.
    nonisolated static func news(_ snapshot: PageSnapshot, _ now: View, since old: View) -> News {
        var news = News()
        for element in snapshot.elements {
            guard let line = now.lines[element.ref] else { continue }
            if let was = old.lines[element.ref] {
                if was != line { news.controls.append(.init(ref: element.ref, line: String(line.dropFirst(2)), was: String(was.dropFirst(2)))) }
            } else if element.old != true {
                // One that the list had no room for before is no news when it moves up.
                news.controls.append(.init(ref: element.ref, line: String(steady(element).placedLine.dropFirst(2)), was: nil))
            }
        }
        let beyond = Set(snapshot.beyond)
        news.gone = old.order.filter { now.lines[$0] == nil && !beyond.contains($0) }.sorted { order($0, $1) }
        (news.texts, news.left) = fresh(now.texts, before: old.texts, aged: Set(snapshot.aged), left: snapshot.left, said: now.words)
        news.said = now.words.filter { !old.said.contains($0) }
        news.silent = old.words.filter { !now.said.contains($0) }
        return news
    }
    /// Of what had changed before a step, what still stands after it: the agent has yet to hear of it, and of the refs in it.
    nonisolated static func standing(_ news: News, _ now: View, since before: View) -> [String] {
        var news = news
        news.controls.removeAll { now.lines[$0.ref] != before.lines[$0.ref] }
        news.gone.removeAll { now.lines[$0] != nil }
        let texts = Set(now.texts)
        news.texts.removeAll { !texts.contains($0) }
        news.left = news.texts.isEmpty ? news.left.filter { !texts.contains($0) } : []
        return news.lines + news.said.filter { now.said.contains($0) }.prefix(3).map { "Message: " + clip($0, 200) }
    }
    /// The lines of text that are new, and those that went, between two looks at a page. What a live region says comes
    /// as a message, not twice. `aged`: places in `now` of lines that were there before, past what was read then. `left`:
    /// more text than is read, so that a line that is missing may only have moved down.
    /// A line of the list without the marks for what can't be seen.
    nonisolated static func unmarked(_ line: String) -> String {
        guard line.contains("[not visible") else { return line }
        return line.replacingOccurrences(of: "[not visible] ", with: "").replacing(/\[not visible: (.*?)\]/) { String($0.1) }
    }
    nonisolated static func fresh(_ now: [String], before: [String], aged: Set<Int> = [], left: Bool = false, said: [String] = []) -> (new: [String], gone: [String]) {
        func missing(_ lines: [String], from other: [String]) -> [String] {
            let known = Set(other)
            var met = Set<String>()
            return lines.filter { !known.contains($0) && met.insert($0).inserted }
        }
        func told(_ line: String) -> Bool {
            var words = line.drop { $0 == "\\" || $0 == "#" }.drop { $0 == " " }
            if words.hasSuffix("…") { words.removeLast() }
            return said.contains { $0.contains(words) }
        }
        // What nobody sees is no news, neither when it comes nor when it goes. When it can be seen it is new.
        func hidden(_ line: String) -> Bool { line.drop { $0 == "\\" || $0 == "#" || $0 == " " }.hasPrefix("[not visible]") }
        let seen = now.enumerated().filter { !aged.contains($0.offset) && !hidden($0.element) }.map(\.element)
        return (missing(seen, from: before).filter { !told($0) }, left ? [] : missing(before.filter { !hidden($0) }, from: now))
    }
    /// The whole page within `sightBudget`: as `snapshot --all` lists it, else with its headings alone, else the
    /// controls, cut, with the headings in one line. What is left out is said, with the way to it.
    nonisolated static func drawn(_ snapshot: PageSnapshot, budget: Int = sightBudget) -> (lines: [String], left: [Left]) {
        func size(_ lines: [String]) -> Int { lines.reduce(0) { $0 + $1.count + 1 } }
        let rows: [Left] = (snapshot.folds.isEmpty ? [] : [.rows(snapshot.folds.reduce(0) { $0 + $1.rows })]) + (snapshot.boxes.contains(where: \.partly) ? [.part] : [])
        let full = snapshot.render().components(separatedBy: "\n")
        if size(full) <= budget { return (full, rows + (snapshot.left ? [.text] : [])) }
        var headed = snapshot
        // Lines a hand-made snapshot has no places for go first, as `render` has them.
        let places = snapshot.anchors.count == snapshot.context.count ? snapshot.anchors : Array(repeating: 0, count: snapshot.context.count)
        let heads = zip(snapshot.context, places).filter { $0.0.hasPrefix("#") }
        headed.context = heads.map(\.0)
        headed.anchors = heads.map(\.1)
        headed.folds = snapshot.folds.map { fold in
            PageFold(at: fold.at, text: snapshot.context.prefix(fold.text).count { $0.hasPrefix("#") }, rows: fold.rows, acts: fold.acts)
        }
        for index in snapshot.boxes.indices { headed.boxes[index].text = snapshot.context.prefix(snapshot.boxes[index].text).count { $0.hasPrefix("#") } }
        let outline = headed.render().components(separatedBy: "\n")
        if !heads.isEmpty, size(outline) <= budget { return (outline, rows + [.text]) }
        var bare = snapshot
        bare.context = []
        bare.anchors = []
        let titles = heads.isEmpty ? [] : [clip("Headings: " + heads.map { String($0.0.drop { $0 == "#" }.dropFirst()) }.joined(separator: " · "), 400)]
        let lines = bare.render().components(separatedBy: "\n")
        let room = budget - 60 - size(titles)
        var used = 0, kept: [String] = []
        for line in lines {
            used += line.count + 1
            if used > room { break }
            kept.append(line)
        }
        let cut = lines.count - kept.count
        if cut > 0 { kept.append("… \(cut) more lines") }
        return (kept + titles, (cut > 0 ? [.controls(cut)] : rows) + (snapshot.context.isEmpty ? [] : [.text]))
    }
    /// What a list of the page leaves out. The way to it is the app's word and stands after the page's: a model that keeps
    /// to the rule takes nothing between the markers for advice.
    enum Left: Equatable, Sendable {
        case rows(Int), text, controls(Int), part
        func words(_ say: Speech) -> String {
            switch self {
            case .rows: "The table is long: its rows are listed as text, and not all of them. To act in a row, listed or not, use \(say.tool(.click)) with the button's name and a word of the row as ref, for example Delete #17."
            case .text: "The page has more text than is listed. Read the part you need with \(say.tool(.text)) and find, a word or a heading of it."
            case .part: "A part of the page draws only what is in view of it. For more, use \(say.tool(.scroll)) with a direction and the ref of something in that part."
            case .controls(let count): "\(count) more lines are not listed: take a \(say.tool(.snapshot)), or look for one thing with \(say.tool(.find))."
            }
        }
    }
    /// e2 before e10.
    nonisolated static func order(_ a: String, _ b: String) -> Bool {
        let x = Int(a.drop { !$0.isNumber }) ?? 0, y = Int(b.drop { !$0.isNumber }) ?? 0
        return x == y ? a < b : x < y
    }
    /// The whole page as it is now, between the markers, for a failure that would otherwise send the agent to take
    /// a snapshot. It becomes the agent's view.
    func sight(_ tab: Record, _ say: Speech) async -> String? {
        guard let seen = await survey(tab, whole: true), !seen.lines.isEmpty else { return nil }
        return ([BrowserPolicy.untrusted(seen.lines.joined(separator: "\n"), source: Self.display(tab.page.url))] + seen.left.map { $0.words(say) }).joined(separator: "\n")
    }
    /// Moves the page's new console lines into the tab's own list, which `console` reads, and returns them.
    @discardableResult
    func absorb(_ tab: Record) -> [BrowserConsoleLine] {
        let fresh = tab.page.takeConsole()
        guard !fresh.isEmpty else { return [] }
        var box = tab.console
        box.lines += fresh
        if box.lines.count > Self.mostConsole {
            box.dropped += box.lines.count - Self.mostConsole
            box.lines.removeFirst(box.lines.count - Self.mostConsole)
        }
        tab.console = box
        return fresh
    }
    private func refused(_ tab: Record, since mark: Mark) -> Refusal? {
        refusals[tab.chat]?.last { $0.serial > mark.serial && $0.tab == tab.name }
    }
    /// A navigation the agent asked for that did not happen: its own site, or one the page went on to.
    private func blocked(_ refusal: Refusal, asked url: URL?, _ say: Speech) -> Stop {
        let own = url.map { Self.site($0) == Self.site(refusal.url) } ?? true
        return Stop(.blocked, refusal.words(say, own: own), logged: true, again: refusal.reason.passes)
    }
    /// A step in the pane's list. With two tabs or more it says its tab first.
    func step(_ chat: UUID, _ command: BrowserCommand, _ summary: String, ok: Bool, tab: String = "") {
        var list = steps[chat] ?? []
        let several = (groups[chat]?.order.count ?? 0) >= 2 && !tab.isEmpty
        list.append(BrowserStep(time: Date(), command: command, summary: several ? "\(tab) · " + summary : summary, ok: ok, tab: tab,
                                title: several ? title(chat, tab) : ""))
        if list.count > Self.mostSteps { list.removeFirst(list.count - Self.mostSteps) }
        steps[chat] = list
    }
    /// A tab as the person knows it, as its tab shows it: its page's title, else its host, else New Tab. A tab that is
    /// gone by its name.
    func title(_ chat: UUID, _ tab: String) -> String {
        guard let page = groups[chat]?.record(tab)?.page else { return tab }
        let host = page.url.flatMap { $0.isFileURL ? $0.lastPathComponent : $0.host(percentEncoded: false) } ?? ""
        let title = Self.clip(Self.line(page.title), 30)
        return title.isEmpty ? (host.isEmpty ? "New Tab" : Self.clip(host, 30)) : title
    }

    // MARK: What the agent does now

    /// What a command is about to do, in the present tense, with elements named as the steps name them. Nil for what
    /// the person has nothing to watch of: `status`, `show` and the tab list.
    nonisolated static func doing(_ request: BrowserRequest, _ element: PageElement?, tab: String) -> BrowserDoing? {
        let arguments = request.arguments
        let name = arguments.element.map { isRef($0) ? named(element, clip(line($0), 20)) : curly($0, 40) }
        func be(_ words: String, _ verb: String) -> BrowserDoing { BrowserDoing(words: words, verb: verb, tab: tab) }
        switch request.command {
        case .status, .show: return nil
        case .tabs:
            switch tabAction(arguments.action) {
            case "new": return be("Opening a tab", "opening a tab")
            case "close": return be("Closing a tab", "closing a tab")
            case "select": return be("Switching tabs", "switching tabs")
            default: return nil
            }
        case .open:
            let raw = line(arguments.url ?? "")
            return be("Opening " + clip(address(raw).map { display($0) } ?? (raw.isEmpty ? "a page" : raw), 60), "opening a page")
        case .back: return be("Going back", "going back")
        case .forward: return be("Going forward", "going forward")
        case .reload: return be("Reloading the page", "reloading")
        case .snapshot, .find, .text: return be("Reading the page", "reading the page")
        case .click:
            let how = word(arguments.how).flatMap { BrowserClick(rawValue: $0.lowercased()) } ?? .plain, verb = how == .hover ? "pointing" : how.doing.lowercased()
            if let name { return be(how.doing + " " + name, verb) }
            guard let x = arguments.x, let y = arguments.y else { return be(how == .hover ? "Pointing" : how.doing, verb) }
            return be("\(how == .hover ? "Pointing" : how.doing) at \(number(x)), \(number(y))", verb)
        case .fill, .type: return be(name.map { "Typing in " + $0 } ?? "Typing", "typing")
        case .press: return be("Pressing " + clip(line(word(arguments.key) ?? "a key"), 30), "pressing keys")
        case .select:
            let value = word(arguments.value).map { " " + curly($0, 30) } ?? ""
            return be("Choosing" + value + (name.map { " in " + $0 } ?? ""), "choosing")
        case .scroll: return be(name.map { "Scrolling to " + $0 } ?? word(arguments.to).map { edge($0).map { "Scrolling to the " + $0 } ?? "Scrolling to " + curly($0, 40) } ?? "Scrolling " + (word(arguments.direction)?.lowercased() ?? "down"), "scrolling")
        case .wait:
            let what = word(arguments.text).map { curly($0, 40) } ?? name ?? word(arguments.url).map { clip(line($0), 40) }
            return be(what.map { "Waiting for " + $0 } ?? "Waiting", "waiting")
        case .console: return be("Reading the console", "reading the console")
        case .network: return be("Reading the requests", "reading the requests")
        case .screenshot: return be("Taking a screenshot", "taking a screenshot")
        case .eval: return be("Running a script", "running a script")
        case .resize: return be("Changing the page's size", "resizing the page")
        case .clearData: return be("Clearing website data", "clearing website data")
        }
    }
    /// An element for the live words: its name in quotes as type sets them, else its ref and role.
    nonisolated static func named(_ element: PageElement?, _ ref: String) -> String {
        guard let element else { return ref }
        let name = clip(line(element.name), 40)
        return name.isEmpty ? "\(ref) (\(clip(line(element.role), 20)))" : curly(name, 40)
    }
    nonisolated static func curly(_ text: String, _ most: Int) -> String { "“" + clip(line(text), most) + "”" }
    /// What the pointer says while keys go into a field: the text itself, cut short. Not a password's.
    nonisolated static func typing(_ text: String, into target: PageTarget) -> String? {
        guard target.type.lowercased() != "password", !target.secret, !line(text).isEmpty else { return nil }
        return "Typing " + curly(text, 24)
    }
    private func begin(_ now: BrowserDoing, _ chat: UUID, _ record: Record?, _ command: BrowserCommand) {
        doing[chat] = now
        // The agent is at work again: the mark says what it does, no longer why it has the browser.
        endNotice(chat)
        guard let record else { return }
        // The outline is the element of the action at hand: a step that moves or changes the page otherwise takes it away.
        if Self.changing.contains(command), ![.click, .fill, .type, .press, .select].contains(command) { record.page.mark(nil) }
        record.page.say(now.words)
    }
    /// The live words again, once the command knows more, such as the element's name as the page has it at the click.
    /// `caption` is what the pointer says instead, such as the text being typed.
    private func refine(_ words: String?, caption: String? = nil, _ record: Record) {
        if let words, doing[record.chat] != nil { doing[record.chat]?.words = words }
        if let said = caption ?? words { record.page.say(said) }
    }
    private func end(_ chat: UUID, _ record: Record?) {
        doing[chat] = nil
        record?.page.say(nil)
    }

    /// The step for a command that failed: what it tried.
    private func attempt(_ request: BrowserRequest, _ tab: Record) -> String? {
        let arguments = request.arguments
        let ref = arguments.element.map { Self.isRef($0) ? Self.clip(Self.line($0), 20) : Self.quoted($0, 40) }
        let name = ref.flatMap { ref in recalled(tab, ref).map { Self.called($0, ref) } } ?? ref
        switch request.command {
        case .status, .show: return nil
        case .tabs: return "Could not \(Self.tabAction(arguments.action) ?? "use") a tab"
        case .open: return "Could not open " + Self.clip(Self.line(arguments.url ?? "a page"), 60)
        case .back: return "Could not go back"
        case .forward: return "Could not go forward"
        case .reload: return "Could not reload"
        case .snapshot: return "Could not read the page's controls"
        case .find: return "Found nothing"
        case .click: return "Could not click " + (name ?? "the point")
        case .fill: return "Could not fill " + (name ?? "a field")
        case .type: return "Could not type"
        case .press: return "Could not press " + Self.clip(Self.line(Self.word(arguments.key) ?? "a key"), 30)
        case .select: return "Could not choose in " + (name ?? "a select")
        case .scroll: return "Could not scroll"
        case .wait: return "Gave up waiting"
        case .text: return "Could not read the text"
        case .console: return "Could not read the console"
        case .network: return "Could not read the requests"
        case .screenshot: return "Could not take a screenshot"
        case .eval: return "Script failed"
        case .resize: return "Could not change the page's size"
        case .clearData: return "Could not clear website data"
        }
    }
    /// A failure in words a small model can act on.
    /// `sight`: the page as it is now, for a ref it no longer has or a page that took too long.
    private func explain(_ error: Error, _ request: BrowserRequest, _ say: Speech, sight: String? = nil) -> (BrowserFailure, String) {
        let scope = request.arguments.scope.map { $0.hasPrefix("@") ? String($0.dropFirst()) : $0 }
        let subject = (request.arguments.element ?? scope).map { Self.clip(Self.line($0), 20) }
        if let stop = error as? Stop { return (stop.failure, stop.text) }
        if error is CancellationError {
            return (.failed, "The command was stopped before it finished. Take a new snapshot to see where the page is.")
        }
        guard let error = error as? BrowserError else {
            return (.failed, "Something went wrong (\(Self.clip(Self.line(error.localizedDescription), 200))). Take a new snapshot and try again.")
        }
        switch error {
        case .staleRef:
            if let sight { return (.staleRef, "\(subject ?? "That ref") is from an older view of the page, and the page has changed since. Use a ref from the page as it is now:\n" + sight) }
            return (.staleRef, "\(subject ?? "That ref") is from an older snapshot, and the page has changed since. Take a new snapshot with \(say.tool(.snapshot)) and use a ref from it.")
        case .noElement:
            if let sight { return (.noElement, "\(subject ?? "That element") is not on the page. Use a ref from the page as it is now:\n" + sight) }
            return (.noElement, "\(subject ?? "That element") is not on the page. Take a new snapshot with \(say.tool(.snapshot)) and use a ref from it.")
        case .timeout(let words):
            if let sight { return (.timeout, "The page did not finish in time\(Self.aside(words)). It may still be loading: wait for what you expect with \(say.tool(.wait)), or go on from the page as it is now:\n" + sight) }
            return (.timeout, "The page did not finish in time\(Self.aside(words)). It may still be loading: wait for what you expect with \(say.tool(.wait)), or take a snapshot to see where it is.")
        case .navigation(let words):
            return (.failed, "The page could not be loaded\(Self.aside(words)). Check the address; a dev server has to be running first.")
        case .dialog(let words): return (.failed, words)
        case .script(let words):
            return (.failed, "The page did not answer as expected\(Self.aside(words)). It may be changing: take a new snapshot and try again.")
        case .unsupported(let words):
            return (.failed, "The browser cannot do that here\(Self.aside(words)). Try another way, such as \(say.tool(.click)) or \(say.tool(.fill)).")
        }
    }
    /// Why `open` did not get there, with the address.
    private static func opening(_ error: Error, _ url: URL, seconds: Double, _ say: Speech, sight: String? = nil) -> Error {
        switch error as? BrowserError {
        // Not the server's doing.
        case .navigation(let words)? where words.contains("only the person can") || words.contains("over a secure connection here") || words.contains("with the tool that made it") || words.hasPrefix("No browser opens") || words == LocalNetworkAsk.words:
            return Stop(.failed, "Could not open \(display(url))\(aside(words)).")
        case .navigation(let words)?:
            return Stop(.failed, "Could not open \(display(url))\(aside(words)). If it is the project's dev server, check that it runs (start it in the terminal) and that the port is right.")
        case .timeout? where sight != nil:
            return Stop(.timeout, "\(display(url)) did not finish loading within \(number(seconds)) seconds. It may still be usable: wait for something on it with \(say.tool(.wait)), or go on from what it shows now:\n" + sight!)
        case .timeout?:
            return Stop(.timeout, "\(display(url)) did not finish loading within \(number(seconds)) seconds. It may still be usable: take a snapshot to see it, or wait for something on it with \(say.tool(.wait)).")
        default: return error
        }
    }
    /// For the pane: why the person's address did not open.
    static func reason(_ error: Error) -> String {
        switch error as? BrowserError {
        case .navigation(let words)?, .timeout(let words)?, .script(let words)?, .unsupported(let words)?,
             .noElement(let words)?, .staleRef(let words)?, .dialog(let words)?:
            return words.isEmpty ? "The page could not be opened." : clip(line(words), 200)
        case nil: return clip(line(error.localizedDescription), 200)
        }
    }

    // MARK: Page helpers

    func remember(_ tab: Record, _ elements: [PageElement]) {
        let generation = tab.page.generation
        var list = tab.known.flatMap { $0.generation == generation ? $0 : nil } ?? Known(generation: generation)
        for element in elements { list.elements[element.ref] = element }
        tab.known = list
    }
    /// What was looked for becomes part of the agent's view, with the row it stands in, which a snapshot of a long table
    /// leaves out: what an action does there is then told as a change, and the row itself is no news.
    /// `itself`: the elements too, not only their rows.
    func learn(_ tab: Record, _ found: [PageElement], itself: Bool = true) {
        let near = found.flatMap { $0.row?.controls ?? [] }, all = (itself ? found : []) + near
        remember(tab, all)
        guard tab.view?.generation == tab.page.generation else { return }
        for element in all where element.plain != true && tab.view?.lines[element.ref] == nil {
            tab.view?.lines[element.ref] = Self.steady(element).line
            tab.view?.order.append(element.ref)
        }
        // Its line in the list of the table goes with that: the row is listed with what is in it from now on.
        for row in found.compactMap(\.row) {
            if let line = row.listed { tab.view?.texts.removeAll { $0 == line } }
            tab.view?.texts += row.lines
        }
    }
    /// What the latest snapshot or find said of a ref, while the page is still the one it came from.
    func recalled(_ tab: Record, _ ref: String) -> PageElement? {
        guard let list = tab.known, list.generation == tab.page.generation else { return nil }
        return list.elements[ref]
    }
    /// What a ref or a tab of the chat's is called, for the conversation beside the browser: the element's name as the agent's
    /// last look at the page has it, or the tab's title. Nil for one without a name, and for one nobody has seen yet.
    func name(_ given: String, in chat: UUID) -> String? {
        let part = Self.split(given)
        guard Self.isRef(given) else { return Self.tabName(given).flatMap { groups[chat]?.record($0) }.flatMap { ChatMCPTool.name($0.page.title, beside: nil) } }
        // The first tab's refs carry no tab, whether one was given with them or not.
        guard let group = groups[chat], let record = part.tab.map({ group.record($0) }) ?? group.agentRecord,
              let element = recalled(record, record.name == "t1" ? part.ref : record.name + ":" + part.ref) else { return nil }
        return ChatMCPTool.name(element.name, beside: Self.word(element.near))
    }
    /// What is at a point of the page, through shadow roots and same-origin frames.
    private func probe(_ page: any Page, at point: CGPoint) async -> Probe? {
        guard let found = try? await page.evaluate(Self.probing, arguments: ["x": Double(point.x), "y": Double(point.y)],
                                                   in: PageScripts.world) as? [String: Any] else { return nil }
        func text(_ key: String) -> String { (found[key] as? String).map { Self.clip(Self.line($0), 80) } ?? "" }
        return Probe(tag: text("tag"), type: text("type"), role: text("role"), name: text("name"), mark: text("mark"), listed: (found["listed"] as? NSNumber)?.boolValue == true)
    }
    private func position(_ page: any Page) async -> Position? {
        guard let numbers = try? await page.evaluate(Self.positioning, arguments: [:], in: PageScripts.world) as? [Any] else { return nil }
        let values = numbers.compactMap { ($0 as? NSNumber)?.doubleValue }
        guard values.count == 6 else { return nil }
        return Position(x: values[0], y: values[1], width: values[2], height: values[3], viewWidth: values[4], viewHeight: values[5])
    }

    // MARK: Website data

    /// The persistent website data store of a project: its sign-ins stay, apart from other projects and from
    /// the person's own browsers. The same folder always gets the same store.
    func store(for project: String) -> WKWebsiteDataStore {
        let key = Self.standard(project)
        if let store = stores[key] { return store }
        let store = backing.store(Self.identifier(for: key))
        stores[key] = store
        remember(store: key)
        return store
    }
    /// The project's store's name: a UUID made from the SHA-256 of its standardized path.
    nonisolated static func identifier(for project: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(standard(project).utf8)).prefix(16))
        // The form of a random UUID, which every reader of UUIDs takes.
        bytes[6] = bytes[6] & 0x0F | 0x40
        bytes[8] = bytes[8] & 0x3F | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
    nonisolated static func standard(_ path: String) -> String {
        var standard = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path
        while standard.count > 1 && standard.hasSuffix("/") { standard.removeLast() }
        return standard
    }
}

// MARK: - The page the hub works through

extension BrowserHub {
    /// What the hub does with a chat's tab: the engine's calls and the page library's, in one place, so that
    /// the checks can stand in for a page. The app's is `TabPage`.
    @MainActor protocol Page: AnyObject {
        var url: URL? { get }
        var title: String { get }
        var loading: Bool { get }
        var generation: Int { get }
        /// The visible part of the page, in CSS pixels: how far a screen of scrolling goes.
        var viewport: CGSize { get }
        func open(_ url: URL, timeout: Duration) async throws
        func back(timeout: Duration) async throws
        func forward(timeout: Duration) async throws
        func reload(timeout: Duration) async throws
        func settle(timeout: Duration) async
        /// The page still had something under way as the last settling ran out of time.
        var restless: Bool { get }
        /// Nothing that a step set going is on its way to the page.
        var idle: Bool { get }
        func evaluate(_ body: String, arguments: [String: Any], in world: WKContentWorld) async throws -> Any?
        func click(at point: CGPoint) async
        /// A click of another kind, or the pointer alone.
        func click(at point: CGPoint, _ how: BrowserClick) async
        /// The same on an element, which it goes after when the page moves under it. What it met if not that.
        func click(at point: CGPoint, _ how: BrowserClick, on ref: String) async -> PagePress?
        func type(_ text: String) async
        func press(_ key: String) async throws
        /// Whether the page had no use for the latest key.
        var unusedKey: Bool { get }
        func scroll(by delta: CGVector, at point: CGPoint?) async
        func screenshot(full: Bool) async throws -> Data
        func takeConsole() -> [BrowserConsoleLine]
        func takeRequests() -> BrowserTraffic.Taken
        /// The page's requests from a time on, which stay for `takeRequests`.
        func requests(since time: ContinuousClock.Instant) -> [BrowserRequestLine]
        /// A step begins that has no element of its own: `notices` tells what is seen since. `target` begins one too.
        func watch() async
        /// What the page's canvases show since the step.
        func pictures() async -> PagePictures
        /// The agent's pointer goes to where the page library acts, without a click, so that the person sees where.
        func point(at point: CGPoint) async
        func rest()
        /// What the agent does now, beside the name at its pointer. Nil: the name alone.
        func say(_ words: String?)
        /// The element the agent acts on, outlined round its box. Nil takes the outline away.
        func mark(_ target: PageTarget?)
        /// The outline goes to where its element is now, or away when it is gone: a click may move what it clicked.
        func follow(_ ref: String) async
        /// The pointer goes at once: the person took over.
        func hide()
        func snapshot(scope: String?, all: Bool, limit: Int) async throws -> PageSnapshot
        func find(role: String?, name: String?, text: String?, limit: Int) async throws -> [PageElement]
        func target(_ ref: String) async throws -> PageTarget
        func setValue(_ ref: String, text: String) async throws
        /// Whether a field holds exactly this text. An element's `value` does not tell: it is tidied, shortened, and masked
        /// where it is a secret.
        func holds(_ ref: String, text: String) async throws -> Bool
        func select(_ ref: String, value: String) async throws -> String
        func text(scope: String?, limit: Int, find: String?) async throws -> String
        func contains(_ text: String) async throws -> Bool
        /// Whether the page shows a text, an element or both, as soon as it does or after `limit` without.
        func comes(text: String?, ref: String?, within limit: Duration) async throws -> Bool
        func focused() async throws -> PageElement?
        func notices() async throws -> PageNotices
        /// What the page says just before a step, where something in it changed since the last look. Nil where nothing did.
        func before() async -> PageWords?
        /// What was in doubt after a step, once it was watched for a moment.
        func proof() async -> PageProof?
        func wide() async throws -> PageWidth
        /// The text that came into view and was in no reply yet.
        func viewed(_ look: PageLook) async throws -> PageViewed
        func locate(_ name: String, field: Bool) async throws -> PageMatch
        /// What stands around each of these fields, with the text it is given.
        func around(_ refs: [String], texts: [String]) async throws -> [PageSurroundings]
        /// Puts the caret at the end of a field's text. False where only a key can.
        func toEnd(_ ref: String) async throws -> Bool
        /// An option of a group of radio buttons, or of the list a control of the page has opened.
        func option(_ ref: String, value: String) async throws -> PageElement
        /// What a scroll that way moves, with an element the part of the page around it. Nil when that is not in view.
        func scroller(_ ref: String?, way: CGVector) async throws -> PageScroller?
        /// Where it is scrolled to now.
        func scrolled() async throws -> PageScroller?
        /// Scrolls it, where a wheel over the page's middle does not.
        func shift(by delta: CGVector) async throws -> PageScroller?
    }

    /// A tab as the engine and the page library make it.
    @MainActor final class TabPage: Page {
        let tab: BrowserTab
        init(_ tab: BrowserTab) { self.tab = tab }
        var url: URL? { tab.url }
        var title: String { tab.title }
        var loading: Bool { tab.loading }
        var generation: Int { tab.generation }
        var viewport: CGSize { tab.webView.bounds.size }
        func open(_ url: URL, timeout: Duration) async throws { try await tab.open(url, timeout: timeout) }
        func back(timeout: Duration) async throws { try await tab.back(timeout: timeout) }
        func forward(timeout: Duration) async throws { try await tab.forward(timeout: timeout) }
        func reload(timeout: Duration) async throws { try await tab.reload(timeout: timeout) }
        func settle(timeout: Duration) async { await tab.settle(timeout: timeout) }
        var restless: Bool { tab.restless }
        var idle: Bool { tab.idle }
        func evaluate(_ body: String, arguments: [String: Any], in world: WKContentWorld) async throws -> Any? {
            // The agent's own script is a step like any other.
            defer { if world == .page { tab.stepped() } }
            if world == .page { tab.stepped() }
            return try await tab.evaluate(body, arguments: arguments, in: world)
        }
        func click(at point: CGPoint) async { await tab.click(at: point) }
        func click(at point: CGPoint, _ how: BrowserClick) async { await tab.click(at: point, how) }
        func click(at point: CGPoint, _ how: BrowserClick, on ref: String) async -> PagePress? {
            await tab.click(at: point, how) { [tab] point, pressed, sign in try? await PageScripts.struck(tab, ref: ref, at: point, pressed: pressed, sign: sign) }
        }
        func type(_ text: String) async { await tab.type(text) }
        func press(_ key: String) async throws { try await tab.press(key) }
        var unusedKey: Bool { tab.unusedKey }
        func scroll(by delta: CGVector, at point: CGPoint?) async { await tab.scroll(by: delta, at: point) }
        func screenshot(full: Bool) async throws -> Data { try await tab.screenshot(full: full) }
        func takeConsole() -> [BrowserConsoleLine] { tab.takeConsole() }
        func takeRequests() -> BrowserTraffic.Taken { tab.takeRequests() }
        func requests(since time: ContinuousClock.Instant) -> [BrowserRequestLine] { tab.requests(since: time) }
        func watch() async { try? await PageScripts.watch(tab) }
        func pictures() async -> PagePictures { (try? await PageScripts.pictures(tab)) ?? PagePictures() }
        func point(at point: CGPoint) async { await tab.pointer?.glide(to: point, brisk: tab.brisk) }
        func rest() { tab.pointer?.rest() }
        func say(_ words: String?) { tab.pointer?.say(words) }
        func mark(_ target: PageTarget?) { tab.pointer?.mark(target?.box, corner: target?.radius.map { CGFloat($0) }) }
        func follow(_ ref: String) async {
            guard tab.pointer?.marked != nil else { return }
            let now = try? await PageScripts.placed(tab, ref: ref)
            tab.pointer?.follow(now?.box)
        }
        func hide() { tab.pointer?.hide() }
        func snapshot(scope: String?, all: Bool, limit: Int) async throws -> PageSnapshot {
            try await PageScripts.snapshot(tab, scope: scope, all: all, limit: limit)
        }
        func find(role: String?, name: String?, text: String?, limit: Int) async throws -> [PageElement] {
            try await PageScripts.find(tab, role: role, name: name, text: text, limit: limit)
        }
        func target(_ ref: String) async throws -> PageTarget { try await PageScripts.target(tab, ref: ref) }
        func setValue(_ ref: String, text: String) async throws {
            tab.stepped()
            try await PageScripts.setValue(tab, ref: ref, text: text)
            tab.stepped()
        }
        func holds(_ ref: String, text: String) async throws -> Bool { try await PageScripts.holds(tab, ref: ref, text: text) }
        func select(_ ref: String, value: String) async throws -> String {
            tab.stepped()
            defer { tab.stepped() }
            return try await PageScripts.select(tab, ref: ref, value: value)
        }
        func text(scope: String?, limit: Int, find: String?) async throws -> String { try await PageScripts.text(tab, scope: scope, limit: limit, find: find) }
        func contains(_ text: String) async throws -> Bool { try await PageScripts.contains(tab, text: text) }
        func comes(text: String?, ref: String?, within limit: Duration) async throws -> Bool {
            try await tab.whileHere { [tab] in try await PageScripts.comes(tab, text: text, ref: ref, within: limit) }
        }
        func focused() async throws -> PageElement? { try await PageScripts.focused(tab) }
        func notices() async throws -> PageNotices { try await PageScripts.notices(tab) }
        func before() async -> PageWords? { (try? await PageScripts.before(tab)) ?? nil }
        func proof() async -> PageProof? { try? await PageScripts.proof(tab) }
        func wide() async throws -> PageWidth { try await PageScripts.wide(tab) }
        func viewed(_ look: PageLook) async throws -> PageViewed { try await PageScripts.viewed(tab, look) }
        func locate(_ name: String, field: Bool) async throws -> PageMatch { try await PageScripts.locate(tab, name: name, field: field) }
        func around(_ refs: [String], texts: [String]) async throws -> [PageSurroundings] { try await PageScripts.around(tab, refs: refs, texts: texts) }
        func toEnd(_ ref: String) async throws -> Bool { try await PageScripts.toEnd(tab, ref: ref) }
        func option(_ ref: String, value: String) async throws -> PageElement { try await PageScripts.option(tab, ref: ref, value: value) }
        func scroller(_ ref: String?, way: CGVector) async throws -> PageScroller? { try await PageScripts.scroller(tab, ref: ref, way: way) }
        func scrolled() async throws -> PageScroller? { try await PageScripts.scrolled(tab) }
        func shift(by delta: CGVector) async throws -> PageScroller? {
            tab.stepped()
            defer { tab.stepped() }
            return try await PageScripts.shift(tab, by: delta)
        }
    }
}

/// What a page need not say: the checks' stand-ins have no work of their own, and are asked again after a while.
extension BrowserHub.Page {
    var restless: Bool { false }
    var idle: Bool { true }
    var unusedKey: Bool { false }
    func viewed(_ look: PageLook) async throws -> PageViewed { PageViewed() }
    func click(at point: CGPoint, _ how: BrowserClick) async { await click(at: point) }
    func click(at point: CGPoint, _ how: BrowserClick, on ref: String) async -> PagePress? {
        await click(at: point, how)
        return nil
    }
    func around(_ refs: [String], texts: [String]) async throws -> [PageSurroundings] { [] }
    func toEnd(_ ref: String) async throws -> Bool { true }
    func option(_ ref: String, value: String) async throws -> PageElement { throw BrowserError.noElement(ref) }
    func scroller(_ ref: String?, way: CGVector) async throws -> PageScroller? { nil }
    func scrolled() async throws -> PageScroller? { nil }
    func shift(by delta: CGVector) async throws -> PageScroller? { nil }
    func requests(since time: ContinuousClock.Instant) -> [BrowserRequestLine] { [] }
    func watch() async {}
    func pictures() async -> PagePictures { PagePictures() }
    func before() async -> PageWords? { nil }
    func proof() async -> PageProof? { nil }
    func holds(_ ref: String, text: String) async throws -> Bool {
        var element = try await focused()
        if element?.ref != ref { element = try await snapshot(scope: ref, all: false, limit: 5).elements.first { $0.ref == ref } }
        let now = element?.value ?? ""
        return now == text || BrowserHub.masked(now)
    }
    func comes(text: String?, ref: String?, within limit: Duration) async throws -> Bool {
        var met = true
        if let text { met = try await contains(text) }
        if met, let ref { met = try await target(ref).visible }
        if !met { try await Task.sleep(for: limit) }
        return met
    }
}

// MARK: - What the hub keeps and says

extension BrowserHub {
    /// A failure with its words, thrown from inside a command.
    struct Stop: Error {
        let failure: BrowserFailure
        let text: String
        /// The step list has it already, such as a blocked site.
        var logged = false
        /// It may be otherwise in a moment, such as a field that waits for what was chosen before it.
        var passing = false
        /// The same call is the right one to send again, as once the person has answered a question about a site.
        var again = false
        init(_ failure: BrowserFailure, _ text: String, logged: Bool = false, passing: Bool = false, again: Bool = false) {
            self.failure = failure
            self.text = text
            self.logged = logged
            self.passing = passing
            self.again = again
        }
    }
    /// A command waiting for its chat's browser, or running in it.
    struct Lane {
        let task: Task<BrowserReply, Never>
        /// It changes something, and stops when the person takes over.
        let changing: Bool
    }
    struct Outcome {
        var text: String
        var image: String?
        var step: String?
        /// The tab it ran in, when that was made or chosen while it ran.
        var record: Record?
        init(_ text: String, image: String? = nil, step: String? = nil, record: Record? = nil) {
            self.text = text
            self.image = image
            self.step = step
            self.record = record
        }
    }
    /// The page before a command, to tell what the command changed.
    struct Mark {
        let generation: Int
        let url: URL?
        let title: String
        let time: Date
        let began = ContinuousClock.now
        /// The newest refusal before the command.
        let serial: Int
        /// The page just before a click or a key, where it had changed since the agent's last view of it.
        var before: Before? = nil
    }
    /// The page just before a step, and what had changed by then: by itself, or late from the step before.
    struct Before {
        let view: View
        let news: News
    }
    /// What differs between two looks at a page.
    struct News {
        struct Line { let ref: String, line: String, was: String? }
        /// The controls that are new or changed, in page order.
        var controls: [Line] = []
        var gone: [String] = []
        /// The text that is new, and that went.
        var texts: [String] = [], left: [String] = []
        /// What the page says to the person now, and said before.
        var said: [String] = [], silent: [String] = []

        /// Without what changes by itself: a line that is the one before but for what such a text says now.
        func but(_ movers: [PageMover]) -> News {
            guard !movers.isEmpty else { return self }
            var news = self
            func same(_ line: String, _ other: String, _ mover: PageMover) -> Bool {
                guard let at = mover.place(in: line) else { return false }
                let before = line[..<at.lowerBound], after = line[at.upperBound...]
                return other.count >= before.count + after.count && other.hasPrefix(before) && other.hasSuffix(after)
            }
            func rid(_ lines: inout [String], _ old: inout [String]) {
                lines.removeAll { line in
                    // The first time a clock says anything there was nothing before it.
                    guard let at = old.firstIndex(where: { other in movers.contains { same(line, other, $0) } })
                    else { return movers.contains { $0.place(in: line) == line.startIndex ..< line.endIndex } }
                    old.remove(at: at)
                    return true
                }
            }
            rid(&news.texts, &news.left)
            rid(&news.said, &news.silent)
            news.controls.removeAll { control in control.was.map { was in movers.contains { $0.ref == control.ref && same(control.line, was, $0) } } ?? false }
            return news
        }
        var isEmpty: Bool { controls.isEmpty && gone.isEmpty && texts.isEmpty && left.isEmpty && said.isEmpty }
        /// As a reply lists them.
        var lines: [String] {
            var lines = controls.isEmpty ? [] : ["Changes on the page (+ new, ~ changed):"] + controls.map { ($0.was == nil ? "+ " : "~ ") + $0.line }
            if !gone.isEmpty { lines.append("Gone: \(gone.count) control\(gone.count == 1 ? "" : "s") (" + gone.prefix(6).joined(separator: ", ") + (gone.count > 6 ? ", …" : "") + ")") }
            lines += texts.prefix(4).map { "New text: " + $0 }
            if texts.count > 4 { lines.append("New text: … \(texts.count - 4) more lines") }
            if texts.isEmpty { lines += left.prefix(2).map { "Text gone: " + $0 } }
            return lines
        }
    }
    /// A navigation that was not let through.
    struct Refusal {
        enum Reason: Sendable {
            case policy, person, unanswered, superseded, off, closed, internet, site
            /// The person has yet to answer: the same may be asked for again.
            var passes: Bool { self == .unanswered || self == .superseded }
        }
        let serial: Int
        let url: URL
        /// The site, or for a file its path.
        let site: String
        let reason: Reason
        let project: String
        let patience: Duration
        /// The tab it happened in.
        var tab = ""
        /// The site that the person blocked, which this one is or is under. Nil of `site`: it goes by a number.
        var shut: String? = nil
        /// Whether Local Network was on beside Block Internet, and whether this is a device there.
        var near = false, device = false
        /// Whether sites are let through beside it, and whether this is one of them, asked for without a secure connection or at another port.
        var some = false, unsecured = false

        /// For the agent: `own` when it asked for the page itself, else the page went there on its own.
        func words(_ say: Speech, own: Bool) -> String {
            let scheme = url.scheme?.lowercased() ?? ""
            switch reason {
            case .policy where scheme == "file":
                return (own ? "The browser opens files only inside the project folder." : "The page tried to open a file outside the project folder, and stayed where it was.")
                    + " Open the project's dev server, or a file inside the project."
            case .policy where !["http", "https", "about"].contains(scheme):
                let name = scheme.isEmpty ? "that kind of" : "\(BrowserHub.clip(scheme, 20)):"
                return own ? "The browser does not open \(name) addresses. Open an http or https page, such as the project's dev server."
                           : "The page tried to open a \(name) address, which is not allowed, and stayed where it was."
            case .policy:
                return own ? "The browser's settings do not allow \(site). Ask the person in the chat if you need it."
                           : "The page tried to open \(site), which is not allowed, and stayed where it was."
            case .person:
                return own ? "The person did not allow \(site). Do not try it again; if you need it, ask the person in the chat."
                           : "The page tried to open \(site), and the person did not allow it. It stayed where it was."
            case .superseded:
                return own ? "Another page took the place of \(site) before the person had answered the question about it, so it was not opened. If you still need it, open it again."
                           : "The page tried to open \(site), and then another page, so nobody was asked about it any more. It stayed where it was."
            case .unanswered:
                return own ? "Nobody answered the question to allow \(site) within \(BrowserHub.span(patience)), so it was not opened. Ask the person in the chat to allow it, then try again."
                           : "The page tried to open \(site), but nobody allowed it in time. It stayed where it was."
            case .internet:
                if device, !near {
                    return own ? "\(site) is a device on the local network, and Local Network is off for this chat. It was not opened, and the person was not asked. Go on without it, or say in the chat that you need it: they can switch Local Network on, on the chat's Network page."
                               : "The page tried to open \(site), a device on the local network, and Local Network is off for this chat. It stayed where it was."
                }
                if unsecured {
                    return own ? "\(site) is allowed for this chat beside Block Internet, but only over https:// and at port 443. It was not opened."
                               : "The page tried to open \(site), which is allowed for this chat only over https:// and at port 443. It stayed where it was."
                }
                if some {
                    return own ? "Block Internet is on for this chat, so its browser opens only this Mac (localhost, 127.0.0.1)\(near ? ", the local network" : "") and the sites the person allowed. \(site) was not opened, and the person was not asked. Go on without it, or say in the chat that you need it."
                               : "The page tried to open \(site), and Block Internet is on for this chat. It stayed where it was."
                }
                let reach = BrowserWall.reason(near: near)
                return own ? "\(reach.dropLast())\(near ? "" : " (localhost, 127.0.0.1)"). \(site) was not opened, and the person was not asked. Go on without it, or say in the chat that you need it."
                           : "The page tried to open \(site). \(reach) It stayed where it was."
            case .site:
                guard let shut else {
                    return own ? "\(site) did not open: while sites are blocked for this chat, its browser opens the others by name, not by number."
                               : "The page tried to open \(site), which goes by a number, while sites are blocked for this chat. It stayed where it was."
                }
                return own ? "The person blocked \(shut) for this chat, on its Network page in \(appName), so \(site) was not opened, and they were not asked again. Don't try another way. Go on without it, or say in the chat that you need it."
                           : "The page tried to open \(site), and the person blocked \(shut) for this chat, on its Network page in \(appName). It stayed where it was."
            case .off: return "The browser was switched off in Shellstar's Settings before \(site) could open. Go on without the browser."
            case .closed: return "The chat's browser closed before \(site) could open."
            }
        }
    }
    struct Console {
        var lines: [BrowserConsoleLine] = []
        /// Lines that came in while too many were waiting to be read.
        var dropped = 0
    }
    /// A chat's requests that are done: the last ones, for `all`, and how many of them were shown already.
    struct Network {
        var lines: [BrowserRequestLine] = []
        var seen = 0
        /// Requests let go before they were shown, because too many came in.
        var dropped = 0
        mutating func add(_ fresh: [BrowserRequestLine], dropped more: Int) {
            lines += fresh
            dropped += more
            let over = lines.count - BrowserHub.mostRequests
            guard over > 0 else { return }
            lines.removeFirst(over)
            let unseen = over - min(seen, over)
            dropped += unseen
            seen = max(0, seen - over)
        }
    }
    /// The agent's last view of a page: each control's line by ref, as the replies compare them, and what the page
    /// said then.
    struct View: Equatable, Sendable {
        let generation: Int
        var lines: [String: String] = [:]
        /// The refs in page order.
        var order: [String] = []
        /// The text between the controls, headings too, in page order.
        var texts: [String] = []
        /// What the page says to the person: its live regions, in page order.
        var words: [String] = []
        var said: Set<String> = []
        /// The controls that were disabled.
        var disabled: Set<String> = []
        /// What said that the page is busy, without its figures.
        var busy: [String] = []
        /// Whether the page is as it was, but for what changes on it by itself.
        func same(as old: View, but movers: [PageMover]) -> Bool {
            guard generation == old.generation, order == old.order else { return false }
            // Slides that fade in and out by themselves are the same page, whichever is seen just now.
            let texts = texts.map(BrowserHub.unmarked), before = old.texts.map(BrowserHub.unmarked), known = Set(before), now = Set(texts)
            return News(controls: order.compactMap { lines[$0] == old.lines[$0] ? nil : News.Line(ref: $0, line: lines[$0] ?? "", was: old.lines[$0] ?? "") },
                        texts: texts.filter { !known.contains($0) }, left: before.filter { !now.contains($0) },
                        said: words.filter { !old.said.contains($0) }, silent: old.words.filter { !said.contains($0) }).but(movers).isEmpty
        }
        init(_ snapshot: PageSnapshot, generation: Int, said words: [String]) {
            self.generation = generation
            self.words = words
            said = Set(words)
            order = snapshot.elements.map(\.ref)
            texts = snapshot.context
            for element in snapshot.elements {
                lines[element.ref] = BrowserHub.steady(element).line
                if element.states.contains("disabled") { disabled.insert(element.ref) }
            }
        }
    }
    /// Tells during a wait when a page that was at work has done it: a sign of the work has gone (a control that was
    /// disabled, a word that the page is busy, a request under way), the page says something the agent has not heard, and
    /// then nothing changes for a while. A page that was never seen at work tells nothing, and is waited on to the end.
    struct Rest {
        /// How long nothing may change, and how often to look.
        static let stillness: Duration = .seconds(1), pause: Duration = .milliseconds(400)
        private let before: View
        private var signs: Set<String>
        private var last: View?, since = ContinuousClock.now, looked: ContinuousClock.Instant?

        init(_ before: View) {
            self.before = before
            signs = before.disabled.union(before.busy)
        }
        /// Whether it is time for another look.
        func due(_ now: ContinuousClock.Instant) -> Bool { looked.map { now - $0 >= Self.pause } ?? true }
        /// `idle`: no request of the page's is under way.
        mutating func done(_ now: View, idle: Bool, at time: ContinuousClock.Instant) -> Bool {
            looked = time
            let here = now.disabled.union(now.busy).union(idle ? [] : ["a request"])
            let ended = !signs.subtracting(here).isEmpty
            signs.formUnion(here)
            let told = !Set(now.texts).subtracting(before.texts).isEmpty || !now.said.subtracting(before.said).isEmpty
            // Another page is another matter, and one that is busy with something else is not done.
            guard ended, told, idle, now.busy.isEmpty, now.generation == before.generation else {
                last = nil
                return false
            }
            if let last, last.lines == now.lines, last.texts == now.texts, last.said == now.said { return time - since >= Self.stillness }
            last = now
            since = time
            return false
        }
    }
    /// What `survey` found: the lines for the reply, whether they are the whole page, what says the page is busy,
    /// and the controls by ref.
    struct Survey {
        let lines: [String]
        let whole: Bool
        let busy: [String]
        let elements: [String: PageElement]
        /// Buttons that went disabled since the view before.
        var stopped: [String] = []
        /// What the list of the whole page leaves out.
        var left: [Left] = []
        /// Nothing changed in what the lists show since the view before: no control, no text, no message.
        var quiet = false
        /// What else was seen of the step, which no list shows.
        var notices = PageNotices()
        /// What had changed before the step, and still stands.
        var earlier: [String] = []
        /// What says that the page is still at work: the control that was acted on went disabled, or the page says
        /// it is busy. Empty when it is done.
        func working(on acted: String?) -> [String] {
            var words: [String] = []
            if let acted, let element = elements[acted], element.states.contains("disabled") { words.append(BrowserHub.describe(element)) }
            // A key such as Enter acts on no ref: the form's button that went disabled with it says the same.
            if acted == nil, let ref = stopped.first, let element = elements[ref] { words.append(BrowserHub.describe(element)) }
            return words + busy
        }
    }
    /// A chat's last command, as `signature` gives it, and whether it failed.
    struct Call: Equatable {
        let signature: String
        let failed: Bool
    }
    /// The elements the latest snapshots and finds named, for the step list and the replies.
    struct Known {
        let generation: Int
        var elements: [String: PageElement] = [:]
    }
    /// What is at a point of the page.
    struct Probe {
        let tag: String
        /// An input's type, such as `date` or `file`.
        let type: String
        let role: String
        let name: String
        /// `div#overlay` or `div.modal.open`.
        let mark: String
        /// A select that shows its options in the page, several at once.
        var listed = false
        var description: String {
            let kind = role.isEmpty ? (mark.isEmpty ? tag : mark) : "\(role) (\(mark.isEmpty ? tag : mark))"
            return name.isEmpty ? kind : "\(kind) \(BrowserHub.quoted(name, 60))"
        }
    }
    struct Position {
        let x, y, width, height, viewWidth, viewHeight: Double
        /// How far down the page is, in words.
        var place: String {
            if height <= viewHeight + 1 { return "The whole page fits on the screen." }
            if y + viewHeight >= height - 2 { return "This is the bottom of the page." }
            if y <= 1 { return "This is the top of the page." }
            let share = (y / (height - viewHeight) * 100).rounded()
            return "Now about \(share.isFinite ? Int(min(max(share, 0), 100)) : 0)% down the page."
        }
    }
    /// How the replies name the tools: as MCP tools, or as the command line's words.
    struct Speech {
        let cli: Bool
        init(_ client: String?) { cli = client.map { $0 == "shellstar-browser" || $0.hasPrefix("shellstar-browser ") } ?? true }
        func tool(_ command: BrowserCommand) -> String { cli ? "shellstar-browser \(command.rawValue)" : command.toolName }
        var off: String {
            "The browser is switched off in Shellstar's Settings › Browser for Agents › Let Agents Use a Browser. Go on without it, or ask the person to switch it on."
        }
        var userControl: String {
            "The person is using the browser now, so nothing was done. Wait until they hand it back (\(tool(.status)) says when), or ask them in the chat what to do: when they write to you there, the browser is yours again. Reading the page with \(tool(.snapshot)) or \(tool(.text)) still works."
        }
        /// `partway`: some of the command's steps had reached the page, all of them perhaps. An order is not to be placed twice.
        func takenDuring(partway: Bool) -> String {
            "The person took over the browser while this ran" + (partway ? ". It may have been done already, all of it or a part: look at the page with \(tool(.snapshot)) before you do any of it again." : ", so it stopped.")
                + " Wait until they hand it back, or ask them in the chat what to do: when they write to you there, the browser is yours again."
        }
        /// The person was asked whether to take over and has not answered: what waited for them did nothing.
        /// `partway`: some of the command's steps had reached the page before it waited.
        func unanswered(_ patience: Duration, partway: Bool = false) -> String {
            let done = partway ? "so the command stopped partway: some of it was done. Check the page with \(tool(.snapshot)) before you go on"
                : "so nothing was done. Try again in a while, or ask them in the chat"
            return "The person clicked in the page and is being asked whether to take over the browser. They did not answer within \(BrowserHub.span(patience)), \(done); reading the page with \(tool(.snapshot)) or \(tool(.text)) still works."
        }
        var noPage: String {
            "No page is open yet. Open one first with \(tool(.open)), for example the project's dev server (http://localhost:5173, or the port it prints)."
        }
    }
}

// MARK: - Words and addresses

extension BrowserHub {
    /// What the agent typed as an address, as a URL: `localhost:5173` gets `http://`, `example.com` gets `https://`,
    /// and a path starting with `/` stays on the page's own server.
    nonisolated static func address(_ text: String, relativeTo current: URL? = nil) -> URL? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.count <= 8192, raw.rangeOfCharacter(from: .newlines) == nil else { return nil }
        let lower = raw.lowercased()
        if lower.range(of: #"^[a-z][a-z0-9+.\-]*://"#, options: .regularExpression) != nil {
            guard let url = URL(string: raw), url.scheme != nil else { return nil }
            return url
        }
        // Schemes without a host, so that the policy can say no to them in words.
        if lower.range(of: #"^(about|javascript|data|blob|file|mailto|tel|view-source|vbscript):"#, options: .regularExpression) != nil {
            return URL(string: raw)
        }
        if raw == "~" || raw.hasPrefix("~/") { return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath) }
        // A file that is there is a file, whatever page is open. Any other path is one on the page's own server.
        if raw.hasPrefix("/"), raw.count > 1, FileManager.default.fileExists(atPath: raw) { return URL(fileURLWithPath: raw) }
        if raw.hasPrefix("/") || raw.hasPrefix("?") || raw.hasPrefix("#") {
            if let current, web(current) { return URL(string: raw, relativeTo: current)?.absoluteURL }
            return raw.hasPrefix("/") ? URL(fileURLWithPath: raw) : nil
        }
        var host = String(raw.prefix { !"/?#".contains($0) })
        if host.hasPrefix("[") {
            guard let end = host.firstIndex(of: "]") else { return nil }
            host = String(host[...end])
        } else if let colon = host.firstIndex(of: ":") {
            host = String(host[..<colon])
        }
        guard !host.isEmpty, host.rangeOfCharacter(from: .whitespaces) == nil else { return nil }
        guard let url = URL(string: (nearby(host) ? "http://" : "https://") + raw), url.host() != nil else { return nil }
        return url
    }
    /// A word alone, `settings`, as a page of the server on this Mac whose page is open. Nil for anything that has a dot,
    /// a port or a path, for this Mac's own names, and while the page is another site's.
    nonisolated static func path(_ text: String, on current: URL) -> URL? {
        guard web(current), let host = current.host()?.lowercased(), BrowserTab.here(host),
              text.range(of: #"^[A-Za-z][A-Za-z0-9_-]*$"#, options: .regularExpression) != nil, text.lowercased() != "localhost" else { return nil }
        return URL(string: "/" + text, relativeTo: current)?.absoluteURL
    }
    /// What a page of the project's is when the agent gives only its name, or its way from the project's folder:
    /// `index.html`, `./docs/a.html#top`.
    struct ProjectPage: Equatable {
        /// The page on the server of this Mac whose page is open.
        var server: URL?
        /// The file, when it is there.
        var file: URL?
    }
    /// The endings only a page has: no site's name ends so.
    nonisolated static let pageEndings: Set<String> = ["html", "htm", "xhtml"]
    /// Other files the browser shows. `README.md` could be a site's name as well: only one that is there is a file.
    nonisolated static let fileEndings: Set<String> = ["svg", "pdf", "txt", "md", "json", "xml", "png", "jpg", "jpeg", "gif", "webp"]
    /// Nil for text that is an address: one with a scheme or a port, one that starts with a host's name
    /// (`example.com/index.html`, `localhost/a.html`), and `docs/a.html` where the project has no such file and no server of
    /// this Mac is open, since `docs` may be a computer on the network.
    nonisolated static func projectPage(_ text: String, project: String, on current: URL?) -> ProjectPage? {
        let way = String(text.prefix { $0 != "?" && $0 != "#" }), rest = String(text.dropFirst(way.count))
        guard !way.isEmpty, !way.contains(where: { ":\\\0".contains($0) || $0.isNewline }), let first = way.first, !"/~".contains(first) else { return nil }
        let ending = (way as NSString).pathExtension.lowercased(), page = pageEndings.contains(ending)
        guard page || fileEndings.contains(ending) else { return nil }
        let parts = way.split(separator: "/").map(String.init), relative = [".", ".."].contains(parts[0])
        guard relative || parts.count == 1 || !(parts[0].contains(".") || parts[0].lowercased() == "localhost") else { return nil }
        var steps: [String] = []
        for part in parts where part != "." {
            if part != ".." { steps.append(part) } else if steps.popLast() == nil { return ProjectPage() }
        }
        func file(in folder: String) -> URL? {
            guard folder.hasPrefix("/") else { return nil }
            let path = (folder as NSString).appendingPathComponent(steps.joined(separator: "/"))
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &directory), !directory.boolValue else { return nil }
            return URL(string: URL(fileURLWithPath: path).absoluteString + rest) ?? URL(fileURLWithPath: path)
        }
        var found = ProjectPage(file: file(in: project))
        // On a page that is a file, a name may also be meant from where that page is.
        if found.file == nil, let current, current.isFileURL { found.file = file(in: current.deletingLastPathComponent().path) }
        if page, let current, web(current), let host = current.host()?.lowercased(), host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".localhost"),
           let escaped = steps.joined(separator: "/").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            found.server = URL(string: "/" + escaped + rest, relativeTo: current)?.absoluteURL
        }
        // A name that only a page has is never handed on as a site's, found or not.
        return found != ProjectPage() || page && (relative || parts.count == 1) ? found : nil
    }
    /// The page the agent means by its name alone, or nil when what it gave is an address. The server whose page is open
    /// comes first; where it has no such page, the file of the project does.
    func projectPage(_ text: String, _ chat: OpenChat, on current: URL?) async throws -> URL? {
        guard let page = Self.projectPage(text, project: chat.folder, on: current) else { return nil }
        if let server = page.server {
            guard let file = page.file, await Self.missing(server) else { return server }
            return file
        }
        if let file = page.file { return file }
        throw Stop(.badRequest, "There is no file \(Self.quoted(text, 80)) in the project's folder, and no page of a server on this Mac is open. Give the page's address, such as http://localhost:5173/index.html, or the file's full path.")
    }
    /// Whether a server on this Mac says it has no such page. One that is slow or says anything else may have it.
    nonisolated static func missing(_ url: URL) async -> Bool {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        guard let (_, response) = try? await session.bytes(for: request) else { return false }
        return [404, 410].contains((response as? HTTPURLResponse)?.statusCode ?? 0)
    }
    /// A host that is likely a server on this Mac or the local network, which seldom has TLS.
    nonisolated static func nearby(_ host: String) -> Bool {
        let host = host.lowercased()
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".test") || host.hasSuffix(".local") { return true }
        if host.hasPrefix("[") || !host.contains(".") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isNumber) }
    }
    nonisolated static func web(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased() ?? "") }
    nonisolated static func openable(_ url: URL) -> Bool { ["http", "https", "file", "about"].contains(url.scheme?.lowercased() ?? "") }
    /// `example.com`, `localhost:5173`: the host in lower case, and the port when it is not the scheme's own.
    nonisolated static func site(_ url: URL) -> String {
        guard var host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return display(url) }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.contains(":") { host = "[\(host)]" }
        let scheme = url.scheme?.lowercased()
        if let port = url.port, !(scheme == "http" && port == 80), !(scheme == "https" && port == 443) { host += ":\(port)" }
        return host
    }
    /// A URL as a person reads it: `localhost:5173/cart`, a file's path, or the URL itself.
    nonisolated static func display(_ url: URL?) -> String {
        guard let url else { return "the page" }
        if web(url) {
            var text = site(url)
            let path = url.path(percentEncoded: false)
            if !path.isEmpty, path != "/" { text += path }
            if let query = url.query(percentEncoded: false), !query.isEmpty { text += "?" + query }
            return clip(line(text), 120)
        }
        if url.isFileURL { return clip(line(url.path), 160) }
        return clip(line(url.absoluteString), 120)
    }
    nonisolated static func pageLine(title: String, url: URL) -> String {
        let title = clip(line(title), 100), address = clip(line(url.absoluteString), 200)
        return title.isEmpty ? "Page: \(address)" : "Page: \(title) — \(address)"
    }
    nonisolated static func matches(_ url: URL?, _ part: String) -> Bool {
        guard let url else { return false }
        let text = url.absoluteString
        return text.contains(part) || (text.removingPercentEncoding ?? text).contains(part)
    }
    /// A ref as the agent gave it, checked: `e12`, with a leading `@` dropped.
    nonisolated static func ref(_ given: String?, _ say: Speech) throws -> String? {
        guard var ref = given?.trimmingCharacters(in: .whitespacesAndNewlines), !ref.isEmpty else { return nil }
        if ref.hasPrefix("@") { ref.removeFirst() }
        if ref.hasPrefix("[") && ref.hasSuffix("]") { ref = String(ref.dropFirst().dropLast()) }
        guard !ref.isEmpty, ref.count <= 32, ref.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_:.".contains($0)) }) else {
            throw Stop(.badRequest, "\(quoted(clip(line(given ?? ""), 32))) is not a ref. Refs look like e12: take one from the latest snapshot (\(say.tool(.snapshot))).")
        }
        return ref
    }
    nonisolated static func word(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
    nonisolated static func sought(role: String?, name: String?, text: String?) -> String {
        var parts: [String] = []
        if let role { parts.append("role \(quoted(role, 30))") }
        if let name { parts.append("name \(quoted(name, 60))") }
        if let text { parts.append("text \(quoted(text, 60))") }
        return parts.joined(separator: " and ")
    }
    nonisolated static func describe(_ element: PageElement) -> String {
        var text = "\(clip(line(element.role), 30)) \(quoted(element.name, 80)) [\(element.ref)]"
        if let value = element.value, !value.isEmpty { text += " = " + quoted(value, 80) }
        if !element.states.isEmpty { text += " " + element.states.prefix(6).map { clip(line($0), 20) }.joined(separator: " ") }
        return text
    }
    /// An element as the replies compare it: without `focused`, which moves with every field filled.
    nonisolated static func steady(_ element: PageElement) -> PageElement {
        var element = element
        element.states.removeAll { $0 == "focused" }
        return element
    }
    /// An element for the step list: its name, or its ref and role.
    nonisolated static func called(_ element: PageElement?, _ ref: String) -> String {
        guard let element else { return ref }
        let name = clip(line(element.name), 40)
        return name.isEmpty ? "\(ref) (\(clip(line(element.role), 20)))" : quoted(name)
    }
    nonisolated static func quoted(_ text: String, _ most: Int = 80) -> String { "\"" + clip(line(text), most) + "\"" }
    /// One line without control characters.
    nonisolated static func line(_ text: String) -> String {
        String(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || $0 == "\u{2028}" || $0 == "\u{2029}" ? " " : Character($0) })
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }
    nonisolated static func clip(_ text: String, _ most: Int) -> String { text.count <= most ? text : String(text.prefix(max(1, most - 1))) + "…" }
    nonisolated static func aside(_ words: String) -> String {
        var words = clip(line(words), 200)
        // The sentence around it has a full stop of its own.
        if words.hasSuffix(".") { words.removeLast() }
        return words.isEmpty ? "" : ": \(words)"
    }
    /// `2 minutes`, `1 second`, `0.5 seconds`.
    nonisolated static func span(_ duration: Duration) -> String {
        let seconds = interval(duration)
        if seconds >= 60 {
            let minutes = Int((seconds / 60).rounded())
            return minutes == 1 ? "1 minute" : "\(minutes) minutes"
        }
        let text = number(seconds)
        return text == "1" ? "1 second" : "\(text) seconds"
    }
    /// A duration in seconds.
    nonisolated static func interval(_ duration: Duration) -> TimeInterval {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
    nonisolated static func number(_ value: Double) -> String {
        value.rounded() == value && abs(value) < 1e9 ? String(Int(value)) : String(format: "%.1f", value)
    }
    /// Seconds from the agent, within what a command allows.
    nonisolated static func seconds(_ given: Double?, standard: Double, ceiling: Double) -> Double {
        guard let given, given.isFinite else { return standard }
        return min(max(given, 0), ceiling)
    }
    nonisolated static func clamp(_ given: Int?, standard: Int, _ range: ClosedRange<Int>) -> Int {
        guard let given else { return standard }
        return min(max(given, range.lowerBound), range.upperBound)
    }
    /// A password field's value as the page library gives it: dots, never the text.
    nonisolated static func masked(_ value: String) -> Bool { !value.isEmpty && value.allSatisfy { $0 == "•" } }
    /// The width and height a PNG says it has.
    nonisolated static func pixels(_ png: Data) -> (width: Int, height: Int)? {
        let bytes = [UInt8](png.prefix(24))
        guard bytes.count == 24, bytes[0 ..< 8] == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] else { return nil }
        func number(_ at: Int) -> Int { bytes[at ..< at + 4].reduce(0) { $0 << 8 | Int($1) } }
        return (number(16), number(20))
    }
    /// Screenshots the command line left are gone after an hour.
    nonisolated static func sweep(_ folder: URL) {
        let old = Date().addingTimeInterval(-3600)
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for item in items where item.pathExtension == "png" {
            if let date = try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date < old {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }
    /// What an error from the page says.
    nonisolated static func message(_ error: Error) -> String {
        if case .script(let words)? = error as? BrowserError { return words }
        let error = error as NSError
        return error.userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
    }
    /// The expression could not be read as one, as opposed to an error it threw while it ran.
    nonisolated static func unparsed(_ error: Error) -> Bool {
        let words = message(error)
        return words.contains("SyntaxError") && !words.contains("JSON")
    }

    /// `eval`'s function body: the expression's value, awaited, as JSON that DOM nodes, cycles and functions cannot break.
    nonisolated static func script(_ expression: String, statements: Bool) -> String {
        let run = statements ? "const __shellstarResult = await (async () => {\n\(expression)\n})();"
                             : "const __shellstarResult = await (\n\(expression)\n);"
        return run + "\n" + #"""
        if (__shellstarResult === undefined) return "undefined";
        const __shellstarSeen = new WeakSet();
        const __shellstarJSON = JSON.stringify(__shellstarResult, function (key, value) {
          if (typeof value === "bigint") return value.toString();
          if (typeof value === "function") return "[function " + (value.name || "anonymous") + "]";
          if (typeof value === "symbol") return String(value);
          if (typeof Node !== "undefined" && value instanceof Node) {
            const name = value.nodeName.toLowerCase();
            return "<" + name + (value.id ? "#" + value.id : "") + ">";
          }
          if (typeof Window !== "undefined" && value instanceof Window) return "[window]";
          if (value instanceof Error) return value.name + ": " + value.message;
          if (value instanceof Map) return Object.fromEntries(value);
          if (value instanceof Set) return Array.from(value);
          if (typeof NodeList !== "undefined" && (value instanceof NodeList || value instanceof HTMLCollection)) return Array.from(value);
          if (value !== null && typeof value === "object") {
            if (__shellstarSeen.has(value)) return "[circular]";
            __shellstarSeen.add(value);
          }
          return value;
        });
        return __shellstarJSON === undefined ? String(__shellstarResult) : __shellstarJSON;
        """#
    }
    /// What is at the point (`x`, `y`), through open shadow roots and same-origin frames.
    nonisolated static let probing = #"""
    let px = x, py = y, el = document.elementFromPoint(px, py);
    for (let depth = 0; el && depth < 16; depth++) {
      if (el.shadowRoot) {
        const inner = el.shadowRoot.elementFromPoint(px, py);
        if (inner && inner !== el) { el = inner; continue; }
      }
      if (el.tagName === "IFRAME" || el.tagName === "FRAME") {
        let inner = null;
        try {
          const box = el.getBoundingClientRect(), doc = el.contentDocument;
          if (doc) { px -= box.left + el.clientLeft; py -= box.top + el.clientTop; inner = doc.elementFromPoint(px, py); }
        } catch (e) {}
        if (inner) { el = inner; continue; }
      }
      break;
    }
    if (!el) return null;
    const words = (s) => String(s || "").replace(/\s+/g, " ").trim().slice(0, 80);
    const tag = el.tagName.toLowerCase();
    let mark = tag;
    if (el.id) mark += "#" + el.id;
    else if (typeof el.className === "string" && el.className.trim()) mark += "." + el.className.trim().split(/\s+/).slice(0, 2).join(".");
    return {
      tag: tag,
      type: tag === "input" ? String(el.type || "text").toLowerCase() : "",
      role: words(el.getAttribute("role")),
      name: words(el.getAttribute("aria-label") || el.getAttribute("title") || el.getAttribute("placeholder") || el.getAttribute("alt") || el.innerText || el.textContent),
      mark: mark.slice(0, 80),
      listed: (tag === "select" ? el : tag === "option" ? el.closest("select") : null)?.matches("[multiple], [size]:not([size='1']):not([size='0'])") || false
    };
    """#
    /// Where the page is scrolled, and how big it is.
    nonisolated static let positioning = #"""
    const root = document.scrollingElement || document.documentElement;
    return [window.scrollX, window.scrollY, root ? root.scrollWidth : 0, root ? root.scrollHeight : 0, window.innerWidth, window.innerHeight];
    """#
}

extension BrowserConsoleLine {
    /// Counts as an error: `error` lines and uncaught exceptions.
    var fault: Bool { level == "error" || level == "exception" }
}

// MARK: Expand Browser

extension BrowserHub {
    /// Gives a chat's browser the chat's whole area, or shares the area with its terminal again. When the browser
    /// takes it and the keyboard was in the terminal, which is set aside, the keyboard goes to the page, or to the
    /// address where there is no page yet.
    func expand(_ id: UUID, _ on: Bool, keysInTerminal: Bool) {
        guard on != expanded.contains(id) else { return }
        guard on else { expanded.remove(id); return }
        expanded.insert(id)
        if keysInTerminal { focusPage(id) }
    }
    /// Puts the keyboard into the chat's page, or into its address where it has no page yet.
    func focusPage(_ id: UUID) {
        if frontTab(id)?.webView.url == nil { addressFocus[id, default: 0] += 1 } else { pageFocus[id, default: 0] += 1 }
    }
}
