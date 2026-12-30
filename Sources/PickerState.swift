import SwiftUI
import AppKit
import SwiftTerm

/// What the window shows over the list: nothing, or one sheet.
enum Screen { case projects, models, chats, options, worktree, instructions, check, later }

/// Where the keyboard is when a key arrives. The window's bare keys apply only when nothing else wants them.
enum KeyFocus {
    /// The window or a list.
    case window
    /// A search field: the sidebar's or a sheet's. Return and the arrow keys act on the list it searches.
    case text
    /// Any other text field, such as the message under a chat in the Chat view or a card's own words. Its keys are its own.
    case field
    /// A text field whose input method is still composing.
    case composing
    /// A button, pop-up or other control that acts on Return and the arrow keys itself.
    case control
    /// The built-in terminal, or its find bar. Every key belongs to the program in it.
    /// The browser's page and its address field too: their keys are the page's and the field's.
    case terminal

    @MainActor init(_ responder: NSResponder?) {
        if BrowserPane.keepsKeys(responder) { self = .terminal }
        else if let view = responder as? NSView, sequence(first: view, next: \.superview).contains(where: { $0 is TerminalView }) {
            self = .terminal
        } else if let text = responder as? NSTextView { self = text.hasMarkedText() ? .composing : Self.searches(text) ? .text : .field }
        else if responder is NSControl && !(responder is NSTableView) { self = .control }
        else { self = .window }
    }

    /// Whether the text is a search field's: the field's editor, or a view inside it.
    @MainActor private static func searches(_ text: NSTextView) -> Bool {
        text.delegate is NSSearchField || sequence(first: text as NSView, next: \.superview).contains { $0 is NSSearchField }
    }
}

/// What the window asks of the engine, git and the editor beyond the model list. It is handed in, so that
/// the checks and the renders use stand-ins and cannot reach a real server, repository or app. What goes
/// to the engine names the engine: the selected project's.
struct Services: Sendable {
    var load: @Sendable (any Engine, String) async -> Outcome = { await $0.change(.load, $1) }
    var unload: @Sendable (any Engine, String) async -> Outcome = { await $0.change(.unload, $1) }
    /// Requests the engine is answering or holding. Nil when it does not say.
    var activity: @Sendable (any Engine) async -> Int? = { await $0.activity() }
    var repository: @Sendable (String) -> Repository? = { Git.repository($0) }
    /// Makes a branch and its worktree. Nil when it worked, else what went wrong.
    var worktree: @Sendable (WorktreePlan) async -> String? = { await Git.addWorktree($0) }
    /// Where a new branch's worktree would go, read from the repository on disk before anything is made.
    var plan: @Sendable (_ path: String, _ branch: String) throws -> WorktreePlan = { try Git.plan(for: $0, branch: $1) }
    /// The earlier conversations of a harness other than Claude Code in a folder, from that harness's own records.
    var history: @Sendable (_ tool: String, _ path: String) -> [Chat] = { Histories.list($0, for: $1) }
    var changes: @Sendable (String) async -> Int? = { await Git.changes($0) }
    /// The other worktrees of a folder's repository.
    var trees: @Sendable (String) async -> [ProjectTree] = { await Git.trees($0) }
    /// The branches that a folder could change to, and the change. Nil when it worked, else what went wrong.
    var branches: @Sendable (String) async -> [String] = { await Git.branches($0) }
    var change: @Sendable (_ folder: String, _ branch: String, _ fence: GitWork.Fence?) async -> String? = { await Git.change($0, to: $1, fence: $2) }
    /// The editor to use, given `EDITOR_APP` from the config.
    var editor: @Sendable (String?) -> String? = { Editor.choose($0) }
    var open: @Sendable (_ path: String, _ editor: String) async -> Bool = { await Editor.open($0, with: $1) }
    var speeds: @Sendable (any Engine) -> [String: Speed] = { $0.speeds() }
    /// Each model's speed in the hours that just passed.
    var recent: @Sendable (any Engine) -> [String: Speed] = { $0.recent() }
    /// How fast each model works at this moment, from the engine itself. Nil when it does not say.
    var pace: @Sendable (any Engine) async -> [String: Pace]? = { await $0.pace() }
    /// What Claude Code's records say about the chat whose shell this is. Nil when it does not run there.
    var session: @Sendable (ProcessEntry) -> ChatFacts? = { LiveSession.facts(of: $0) }
    /// Which conversation runs under a chat's shell, by the name its harness gives it. Nil when the
    /// harness keeps no records to read, or has not said yet.
    /// `folder` is the chat's folder when no other chat of the same harness runs there, and nil otherwise:
    /// a harness that does not say which process has which conversation can only be told by its folder.
    var identify: @Sendable (_ leader: ProcessEntry, _ tool: String, _ folder: String?) -> String? = { leader, tool, folder in
        switch tool {
        case "claude": LiveSession.id(of: leader)
        case "codex": CodexStore.session(of: leader)
        case "opencode": folder.flatMap { OpenCodeStore.session(in: $0, since: leader.started) }
        case "pi": folder.flatMap { PiStore.pi.session(in: $0, since: leader.started) }
        case "qwen": folder.flatMap { QwenStore.session(of: leader, in: $0) }
        default: nil
        }
    }
    /// What the newest reply of one conversation says, for a harness other than Claude Code.
    var figures: @Sendable (_ tool: String, _ session: String) -> ChatFacts? = { tool, session in
        switch tool {
        case "codex": CodexStore.facts(of: session)
        case "opencode": OpenCodeStore.facts(of: session)
        default: nil
        }
    }
    /// What fills the context of the conversation under a chat's shell, for Claude Code and Codex (see `ContextReport`).
    /// `session` is the conversation Codex writes; `window` is the context window the chat keeps for its model.
    var context: @Sendable (_ tool: String, _ leader: ProcessEntry, _ session: String?, _ window: Int?) -> ContextReport? = { tool, leader, session, window in
        switch tool {
        case "claude": LiveSession.context(of: leader, window: window)
        case "codex": session.flatMap { CodexStore.context(of: $0, window: window) }
        default: nil
        }
    }
    /// What fills the context of a Codex conversation in the Chat view, from its rollout.
    var rollout: @Sendable (_ session: String, _ window: Int?) -> ContextReport? = { CodexStore.context(of: $0, window: $1) }
    /// What a conversation in the terminal of another harness is made of, from its records.
    var weight: @Sendable (_ tool: String, _ folder: String, _ session: String) -> ContextWeight? = { weigh($0, $1, $2) }
    static func weigh(_ tool: String, _ folder: String, _ session: String) -> ContextWeight? {
        guard let turns = ChatHistory.read(harness: tool, folder: folder, session: session, pictures: nil)?.turns else { return nil }
        var weight = ContextWeight.of(turns, harness: tool)
        // Of the thinking only the newest turn's may still be in the context.
        let newest = ContextWeight.newest(turns, harness: tool)
        weight.thinking = newest.reply.thinking + newest.turn
        return weight
    }
    /// Whether the engine's own program is where it is looked for.
    var present: @Sendable (any Engine) -> Bool = { $0.present() }
    /// Which version a harness's own program says it is. The command line is whole, shell included.
    var version: @Sendable (_ command: [String], _ environment: [String: String]) async -> String? = {
        await Harness.version($0, environment: $1)
    }
    /// The newest version of a package, as the registry says. Nil when it does not say.
    var newest: @Sendable (_ package: String) async -> String? = { await HarnessRegistry.newest(of: $0) }
    /// The harnesses the engine lists and whether it finds each, asked with this command line. Nil when it cannot say.
    var harnesses: @Sendable (_ command: [String], _ environment: [String: String]) async -> [Harness]? = {
        await Harness.list($0, environment: $1)
    }
    /// One reading of the Mac's processors, graphics processor and memory, for the status bar.
    var sample: @Sendable () -> LoadSample = { LoadReader.sample() }
    /// What the server of an engine takes of this Mac's memory, given what its loaded models weigh. Nil where it can't be told.
    var server: @Sendable (any Engine, Int) async -> Int? = { engine, weights in
        // Splash says it itself: its server is a program of Python's, and the one beside it that has the model takes graphics memory.
        if let splash = engine as? SplashEngine { return await splash.status()?.held }
        if let endpoint = engine as? EndpointEngine, endpoint.settings.preset == .splash { return await endpoint.splash()?.held }
        guard let place = engine.listens else { return nil }
        return await ServerMeter.shared.memory(port: place.port, host: place.host, weights: weights)
    }
    /// How Claude Code's newest turn in a chat ended, from its transcript. See `OpenChats.turnEnd`.
    var turnEnd: @Sendable (_ leader: ProcessEntry?, _ folder: String, _ session: String?) -> TurnEnd = {
        TurnError.end(of: $0, folder: $1, session: $2)
    }
    /// Claude Code's settings files that send a chat in this folder elsewhere than oMLX. Names of variables only.
    var claudeSettings: @Sendable (_ project: String?) -> [ClaudeOverride] = { ClaudeSettings.scan(project: $0) }
    /// Whether the engine answers at all, for the watch over running chats. See `ChatWatch`.
    var health: @Sendable (any Engine) async -> Catalog.State = { await $0.health() }
    /// How hard macOS is pressed for memory right now.
    var pressure: @Sendable () -> MemoryPressure = { LoadReader.pressure() }
    /// Whether the watch listens for macOS's word about memory. The checks hand in their own words instead.
    var listens = true
    /// Whether Ollama is there to choose: its program on this Mac, or a server answering where it listens.
    var ollama: @Sendable (any Engine) async -> Bool = { engine in
        if engine.present() { return true }
        return [.ready, .empty, .loading].contains(await engine.health())
    }
    /// The replies each model is writing, by the model, for Notice Stuck Chats. Only oMLX says. Nil when it does not.
    var writing: @Sendable (any Engine) async -> [String: [EngineReply]]? = { engine in
        engine.kind == .omlx ? await Catalog.writing() : nil
    }
    /// The gateway that a chat of a harness would run its tools in now, and the end of one that was left behind.
    var gateway: @Sendable (String) async -> NetworkGateway.State = { await NetworkGateway.state($0) }
    /// Whether npm's registry can be reached, asked before a terminal of OpenCode 1's that still has its library to fetch.
    var registry: @Sendable () async -> Bool = {
        #if TESTING
        true
        #else
        await OpenCodePackage.answers()
        #endif
    }
    var retireGateway: @Sendable ([ProcessEntry]) async -> Bool = { await NetworkGateway.retire($0) }
    /// Whether macOS keeps a gateway of the harness as a service of the person's.
    var keptGateway: @Sendable (String) -> Bool = { NetworkGateway.kept($0) }
    /// Stops the gateway of a harness by the harness's own command, and says whether it went.
    var stopGateway: @Sendable (String, ChatSetup) async -> Bool = { await NetworkGateway.stop($0, setup: $1) }
    /// The MCP servers a harness is set up with in a folder, which name its connections to them.
    var toolServers: @Sendable (String, String) -> [NetToolServer] = { NetToolServer.read($0, folder: $1) }
    /// Whether a harness has written a conversation down, so that it can go on with it: harness, folder and id.
    var recorded: @Sendable (String, String, String) -> Bool = { ChatSurface.recorded(harness: $0, folder: $1, session: $2) }
    /// Where the app looks when Claude Code deletes a chat, and the clock. See `ClaudeKeeper`.
    var keeping = ClaudeKeeping.Source()
}

/// A change to a model that this window asked for and has not seen the end of.
enum Transition {
    /// Finding out whether an unload would stop a reply.
    case checking
    case loading, unloading
}

/// Unload Other Models over a chat that stopped for want of memory, waiting for a yes or a no.
struct UnloadOthers: Equatable {
    let chat: OpenChat.ID
    /// The loaded models the chat does not run on, in oMLX's order. These go.
    let models: [String]
    /// The chat's own models that are loaded. These stay.
    let kept: [String]
    /// Of those that go, the ones another running chat uses.
    let shared: [String]
    /// The engine's name.
    var engine = EngineKind.standard.name
    var title: String { models.count == 1 ? "Unload \(models[0])?" : "Unload \(models.count) other models?" }
    var message: String {
        let one = models.count == 1
        var text = "\(Phrase.list(models)) \(one ? "leaves" : "leave") \(engine)'s memory, and a reply \(one ? "it is" : "one of them is") giving stops."
        if !kept.isEmpty { text += " \(Phrase.list(kept)) \(kept.count == 1 ? "stays" : "stay") loaded for this chat." }
        if !shared.isEmpty { text += " Another open chat uses \(Phrase.list(shared))." }
        return text
    }
}

/// An unload that would stop something, waiting for a yes or a no.
struct UnloadRequest: Equatable {
    let id: String
    /// Requests the engine is answering or holding, for whichever model. Nil when it did not say.
    let active: Int?
    /// Another model is loaded as well, so a request may be that one's and not be stopped at all.
    var shared = false
    /// The engine's name.
    var engine = EngineKind.standard.name
    /// Whether the engine can say what it is answering at all. Ollama never does.
    var tells = true
    /// The harnesses of the running chats that use the model, once per chat.
    var chats: [String] = []
    /// The engine it is on, by its identity, where that isn't the window's.
    var elsewhere: String? = nil
    /// The model that Splash is to have in the place of this one.
    var next: String? = nil
    /// The window it was asked in, which asks back.
    var asker = Asker.now
    var title: String { next.map { $0 == id ? "Start \(id) again?" : "Switch \(engine) to \($0)?" } ?? "Unload \(id)?" }
    var act: String { next == nil ? "Unload" : next == id ? "Start Again" : "Switch" }
    var message: String {
        if next != nil, chats.isEmpty {
            let about = active == nil ? "doesn’t say whether it is answering a request with \(id)" : "is answering a request with \(id)"
            return next == id ? "A model gets its context window as it starts. \(engine) \(about), and starting it again stops \(active == nil ? "any" : "that") reply."
                : "\(engine) has one model at a time, and it \(about). Switching stops \(active == nil ? "any" : "that") reply."
        }
        if next == id { return "A model gets its context window as it starts. \(Phrase.list(chats)) \(chats.count == 1 ? "is" : "are") at work with it now, and starting it again stops that reply." }
        if next != nil {
            return "\(engine) has one model at a time, and \(Phrase.list(chats)) \(chats.count == 1 ? "is" : "are") at work with \(id). Switching stops that reply."
        }
        let busy = switch active {
        case nil: "\(engine) \(tells ? "did" : "does") not say whether it is answering a request."
        case 1: "\(engine) is answering a request right now."
        case let count?: "\(engine) is answering \(count) requests right now."
        }
        let effect = !shared ? "Unloading the model stops any reply in progress"
            : "If \(active == 1 ? "it" : active == nil ? "one" : "any") is for this model, unloading stops that reply"
        var names: [String] = []
        for name in chats where !names.contains(name) { names.append(name) }
        let whose = names.isEmpty ? "a reply another app is waiting for"
            : "a reply in your " + Phrase.list(names) + (chats.count == 1 ? " chat" : " chats")
        return busy + " " + effect + ", which can cut off " + whose + "."
    }
}

@MainActor @Observable
final class PickerState {
    let store: Store
    private let handoff: @MainActor ([String]) async throws -> Void
    private let chatSource: @Sendable (String) -> [Chat]
    let fetch: @Sendable (any Engine, String) async -> Catalog
    let services: Services
    /// The engine of each kind, as the settings folder describes it. The checks hand in engines of their own.
    let engines: @Sendable (EngineKind, Store) -> any Engine
    /// The engine the selected project's chats run on, and whose models the window shows.
    private(set) var engine: any Engine
    /// The chats that run in this window.
    let terminals = OpenChats()
    /// Commit…, Merge Back… and Remove Worktree…: their sheets, and what the menus say of them. See GitHost.swift.
    @ObservationIgnored var git = GitDesk()
    /// The chats' browsers. See `BrowserHub`.
    let browsers = BrowserHub()
    /// A model for a Mac that has none. See `FirstModel`.
    let firstModels = FirstModelDesk()
    /// The steps that somebody new goes through first (see FirstSteps.swift).
    let firstSteps = FirstStepsDesk()
    /// What the chats send and get over the network. See `NetworkHub`.
    let network = NetworkHub()
    /// Which agent each chat's page of agents shows.
    let agentDesk = AgentDesk()
    /// The branch and the changes of the folders the chats work in, for the bar over the chat that is shown.
    let places = ChatPlaces()
    /// Search Inside Chats: what the sidebar's search finds in what was said. See ChatSearchWindow.swift. The checks give
    /// one with folders of their own.
    @ObservationIgnored var inside = ChatSearch.standard()
    /// Block Internet or Quiet switched for a running chat, until the chat has started again with them. See
    /// PickerState+Network.swift.
    @ObservationIgnored var networkRestarts: [UUID: NetworkRestart] = [:]
    /// Switches that wait for a chat's reply to end (`NetworkHub.waiting`): who watches for its end, and the start under way.
    @ObservationIgnored var switchWatches: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var switchStarts: [UUID: Task<Void, Never>] = [:]
    /// Keep to This Folder of the projects the window has shown, as last read (see PickerState+Fence.swift).
    var fences: [String: Fence.Setting] = [:]
    /// What the kept chats in the Chat view were refused.
    @ObservationIgnored var fenceLog = FenceLog()
    /// Where each engine's models run, by the engine's identity and the model's name, as its latest list said. Empty: on
    /// the engine itself. See `modelHost`.
    @ObservationIgnored var modelHosts: [String: [String: String]] = [:]
    /// The chats without a project: the sheet and the banner of theirs that are up. See PickerState+LooseChats.swift.
    let loose = LooseDesk()
    /// The shortcut for a new chat. The app takes it, once it has the window (`ShortcutKeeper.begin`).
    @ObservationIgnored private(set) lazy var shortcut = ShortcutKeeper(store: store, port: .macOS)
    /// The app's own updates. See `SoftwareUpdate`.
    let updates: SoftwareUpdate
    /// How a chat in the window is started. The checks hand in a stand-in script, shell and environment.
    let setup: ChatSetup
    /// What each project gives its new chats of the network. See `NetworkBook`.
    let networks: NetworkBook
    /// When Claude Code deletes which chat, and the person's answer to that.
    let keeper: ClaudeKeeper
    init(store: Store = Store(), handoff: @escaping @MainActor ([String]) async throws -> Void = { try await TerminalApp.open($0) },
         chats: @escaping @Sendable (String) -> [Chat] = { Sessions.list(for: $0) },
         fetch: @escaping @Sendable (any Engine, String) async -> Catalog = { await $0.catalog(for: $1) }, services: Services = Services(),
         setup: ChatSetup = ChatSetup(), engines: @escaping @Sendable (EngineKind, Store) -> any Engine = Engines.make) {
        self.store = store
        self.handoff = handoff
        chatSource = chats
        self.fetch = fetch
        self.services = services
        keeper = ClaudeKeeper(services.keeping, letGo: store.letsClaudeChatsGo)
        self.engines = engines
        let first = engines(store.engine, store)
        engine = first
        catalog = Catalog(state: .checking, engine: first.name)
        self.setup = setup
        network.policy = NetworkPolicy.load(from: store)
        networks = NetworkBook(store)
        updates = SoftwareUpdate(store: store)
        load = LoadMonitor(sample: services.sample)
        // The watch asks each engine that a running chat is on, whichever project is selected.
        watch = ChatWatch(ask: { [health = services.health] in await health($0) }, level: services.pressure, listens: services.listens)
        watch.engines = { [weak self] in self?.watchedEngines ?? [] }
        watch.changed = { [weak self] in self?.enginesFound = $0 }
        watch.tell = { [weak self] in await self?.tell($0) ?? false }
        watch.untell = { [weak self] in self?.terminals.effects.withdraw($0.id) }
        terminals.unanswered = { [weak self] in self?.unanswered($0) }
        // A page on this Mac that a chat's program prints or links to goes to the chat's browser.
        terminals.devServer = { [weak self] chat, url, source in self?.devServer(chat, url, source) ?? false }
        // A file named in a chat's terminal opens as one in the Chat view does, at its line. SwiftTerm refuses what could
        // run code. `ChatFiles.open` never runs any: it shows it as text, or in Finder.
        terminals.opensFile = { [weak self] _, url, line in
            guard let self else { return false }
            self.opensFile(url, line, self.editor)
            return true
        }
        terminals.over = { [weak self] in self?.learn($0) }
        // Writing to the agent in the chat gives it back the browser it waits for.
        terminals.submitted = { [browsers] chat in browsers.wrote(in: chat.id) }
        terminals.turnEnd = services.turnEnd
        // A request's count from a chat's hooks says that what fills its context changed.
        terminals.counted = { [weak self] in self?.measureContext($0) }
        // A turn that ended in the project on show may have changed its files and saved its conversation. Any chat's
        // context is read again then, and once more a moment later: a harness may write the turn down after it says so.
        terminals.turned = { [weak self] chat in
            self?.turnSaid(in: chat)
            // After a turn, in either mode, the count carried across a move is out of date (see `terminalCount`).
            if self?.carriedContext[chat.id] != nil { self?.carriedContext[chat.id] = nil }
            self?.measureContext(chat)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                self?.measureContext(chat)
            }
            self?.lookAtGit([chat])
            self?.folderWorkedIn(chat)
            guard let self, chat.folder == self.path else { return }
            self.loadChats()
            self.inspect()
        }
        let servers = NetToolServers(read: services.toolServers)
        network.labeller = { [weak self] flow in
            guard let self, flow.cause == .unknown, let chat = self.terminals.chats.first(where: { $0.id == flow.chat }) else { return flow }
            return servers.label(flow, tool: chat.tool, folder: chat.folder, hub: self.network)
        }
        network.refuses = { [weak self] host in host == "ollama.com" || self?.modelHosts.values.contains { $0.values.contains(host) } ?? false }
        // Switching Block Internet or Quiet starts the chat again with them.
        network.restart = { [weak self] in self?.switchNetwork($0, $1) }
        network.ruled = { [weak self] in self?.rulesChanged($0) }
        network.unruled = { [weak self] in self?.unruled($0) ?? true }
        network.allowsNone = { [weak self] id in self?.terminals.chats.first { $0.id == id }.flatMap { self?.allowRefused($0) } }
        network.usual = { [weak self] id in
            guard let self, let chat = self.terminals.chats.first(where: { $0.id == id }) else { return nil }
            return self.usualSwitches(in: chat.folder)
        }
        networks.trouble = { [weak self] in self?.notice = $0 }
        networks.answered = { [weak self] in self?.keychainAnswered() }
        takeUpNewChats()
        // The browser beside a chat with Block Internet opens only this Mac, too.
        network.blocks = { [browsers] in browsers.offline = $0 }
        // And beside one with sites blocked, none of those.
        network.walls = { [browsers] in
            browsers.shut = $0.compactMapValues { $0.sites.isEmpty ? nil : $0.sites }
            // With Local Network on it reaches the devices there, as the chat's commands do.
            browsers.near = Set($0.filter { $0.value.lan == true }.keys)
        }
        // What its pages reach stands on the chat's Network page.
        browsers.went = { [weak network] in network?.visited($0, $1) }
        // What the person lets through beside Block Internet opens there as well.
        network.doors = { [browsers] in browsers.passes = $0 }
        // Claude Code asks the model's server to search the web. These two do, outside the chat.
        network.searches = { [weak self] id in
            guard let self, let chat = self.terminals.chats.first(where: { $0.id == id }), chat.tool == "claude" else { return nil }
            return switch (chat.engine ?? self.engine).kind {
            case .omlx: ("oMLX", LocalSettings.searches())
            case .ollama: ("Ollama", "ollama.com")
            // Splash runs no search, and its chats have no tool for one.
            case .splash, .endpoint: nil
            }
        }
        network.modelPlace = { [weak self] in self?.modelPlace($0) }
        let fell: @Sendable (EngineDoor) -> Void = { [weak self] door in Task { @MainActor in await self?.fell(door) } }
        EngineDoor.fell.withLock { $0 = fell }
        network.modelNow = { [weak self] id in
            guard let self, let chat = self.terminals.chats.first(where: { $0.id == id }) else { return nil }
            return self.modelElsewhere(chat).map { .elsewhere($0) } ?? .here
        }
        network.serves = { [weak self] chat, run, began in
            guard let self else { return }
            // Only for a chat that is held: macOS's log is read by one program while there is one.
            let kept = self.terminals.chats.first { $0.id == chat }?.fence?.on == true
            guard began, LocalServices.Why(self.network.switches(of: chat), kept: kept) != nil else { return self.fenceLog.leave(services: run.uuidString) }
            self.fenceLog.listen(services: run.uuidString) { [weak self] in self?.refusedService(chat, run: run, $0, program: $1) }
        }
        terminals.chatMode = countingContext(chatModeHost())
        // The chats on one engine take turns (see ChatTurns.swift): on whichever engine a chat runs, but not with a model
        // that the engine only passes on to another computer.
        terminals.engine = { [weak self] chat in
            guard let self, chat.mode != .update else { return nil }
            let engine = chat.engine ?? self.engine
            return self.modelHost(self.modelNames(chat), on: engine) == nil ? engine : nil
        }
        // Splash can't answer two chats at once that run on two models, whatever is set.
        terminals.turns.on = { [weak self] engine in
            guard let self else { return true }
            return takesTurns(engine.kind) || engine.kind == .splash && splashModels.count > 1
        }
        terminals.turns.ask = { [activity = services.activity] in await ChatTurns.Said(active: activity($0), places: $0.places()) }
    }
    var projects: [Project] = [] {
        // A first start asks GitHub nothing, and npm neither (`checkVersion`), before the first chat has begun or a folder is open.
        didSet { if projects.isEmpty != updates.held { updates.held = projects.isEmpty } }
    }
    /// The sidebar's order of the projects, by path, newest first: where a chat was started last. It starts as the history
    /// has it, and changes only when a chat starts or a new folder is opened. The history itself is written when a run
    /// ends, which must move nothing. A path stays in it after its project has gone, so that Undo puts it back in its
    /// place. See Sidebar.swift.
    var placed: [String] = []
    /// Whether `placed` has been taken from the history yet.
    @ObservationIgnored var arranged = false
    /// The projects whose chats were closed in this window. They keep their place in the sidebar until the app quits,
    /// however many other projects there are without chats.
    private(set) var stays: Set<String> = []
    /// The projects whose chats the person folded away in the sidebar, by path. Kept in the settings folder.
    var folded: Set<String> = []
    /// The first and the last row of the sidebar in view. Nil until the list has said. See `SidebarWatch`.
    var sidebarSpan: SidebarSpan?
    /// Tells the sidebar's list that a key moves its selection (see `SidebarKeys`).
    @ObservationIgnored var sidebarKeys: () -> Void = {}
    var saved: [String:String] = [:]
    var catalog = Catalog(state: .checking)
    /// The harness per folder, as saved. A project without one uses the config's.
    var uses: [String: String] = [:]
    /// The projects' checks after each turn, and the sheet while it is open (see PickerState+Check.swift).
    var checks: [String: ProjectCheck] = [:]
    var checkEditor: CheckEditor?
    @ObservationIgnored var checkOwners: [String: String] = [:]
    /// The turn that is being kept as a benchmark task, and the benchmark's side of it (see KeepTurn.swift).
    var keeping: KeepTaskEditor?
    @ObservationIgnored var ownDesk = OwnDesk()
    /// The prompts the person kept (KeptPrompts.swift), and the sheet that keeps or changes one.
    @ObservationIgnored private(set) lazy var kept = KeptPrompts(store)
    var prompting: KeepPromptEditor?
    /// The extra words per harness and folder, as they were typed. See `LaunchOptions`.
    private(set) var extras: [String: String] = [:]
    /// What the sheet's field holds while the options are being changed.
    var optionsDraft = ""
    /// The models that Splash fetches and deletes for the person (SplashModels.swift).
    @ObservationIgnored private(set) lazy var splashDesk: SplashDesk = {
        let desk = SplashDesk(store.dir)
        desk.given = (engines(.splash, store) as? SplashEngine)?.given
        desk.changed = { [weak self] in self?.splashChanged() }
        desk.arrived = { [weak self] id in if let self { start(id, on: engine(.splash), for: tool, asks: true) } }
        return desk
    }()
    /// What is being written on the projects' pages (see ProjectDraft.swift).
    let drafts = ProjectDrafts()
    /// The Instructions sheet's drafts, and what the project page says of each project's instructions.
    let instructions = InstructionsEditor()
    /// The name of the new branch in the sheet that names it. What it leads to is worked out as it is typed.
    var worktreeDraft = "" {
        didSet { if worktreeDraft != oldValue { planWorktree() } }
    }
    /// Where the worktree would go. Nil when the name cannot be used, and then `worktreeProblem` says why.
    private(set) var worktreePlan: WorktreePlan?
    private(set) var worktreeProblem = ""
    /// Why the worktree could not be made, in git's words where it said: under the field, until the next try.
    var worktreeFault = ""
    /// git is at work on a worktree for the words on the page.
    var worktreeBusy = false
    var path = "" {
        didSet {
            if path != oldValue { adoptEngine(); fit(); loadChats(); readClaudeSettings(); inspect(); versionSoon() }
        }
    }
    /// The earlier chats in the selected project's folder, of every harness whose records can be read, newest first, with the
    /// person's own names and without what they hid. `chatsListed` has them as the records do (see ChatLabels.swift).
    var chats: [Chat] = []
    @ObservationIgnored var chatsListed: [Chat] = [] { didSet { relabel() } }
    @ObservationIgnored private(set) lazy var labels = ChatLabels(store: store)
    /// The chat whose name the sheet asks for, and the one that was hidden last, which Undo shows again (see ChatRowMenu.swift).
    var naming: NotedChat?
    var hid: HiddenChat?
    /// Every project's earlier chats, for Go To… and Show All (ChatRoll.swift), what Show All shows of them (ChatBrowser.swift), and
    /// where the person was in this run (GoTo.swift). The checks give a list with folders of their own.
    @ObservationIgnored var roll = ChatRoll.standard()
    @ObservationIgnored let shelf = ChatShelf()
    @ObservationIgnored var trail: [GoToPlace] = []
    @ObservationIgnored var earlierLast: (basis: GoToModel.Basis, asked: GoToQuestion, count: Int)?
    /// Opens ⌘K's panel, with these words in it. The app sets it.
    @ObservationIgnored var openGoTo: (String) -> Void = { _ in }
    /// The chat the sheet has highlighted, by its `Chat.key`.
    var highlightedChat = ""
    /// Run Later. Read from its file the first time it is asked for, and nothing in it starts by itself.
    /// The tasks whose files are being copied, and that are not on the list yet.
    @ObservationIgnored var laterAdding: Set<UUID> = []
    @ObservationIgnored private(set) lazy var later = RunLater.open(store.file(LaterFile.name), port: laterPort())
    /// Keeps the Mac awake for the list. The checks hand in their own.
    @ObservationIgnored var laterHold: @MainActor (Bool) -> Void = {
        let awake = KeepAwake(reason: RunLater.reason)
        return { awake.hold($0) }
    }()
    /// Where a task's worktree is made, and what the list looks at of this Mac. The checks hand in their own.
    @ObservationIgnored var laterGround = LaterGround()
    @ObservationIgnored var laterMac: @MainActor ([String]) -> LaterMac = { LaterMac.now($0) }
    @ObservationIgnored var laterMoment: @MainActor () -> LaterMoment = { LaterMoment.now() }
    /// The time away of each chat, as it is written down. Read the first time it is asked for, and nothing in it goes on by itself.
    @ObservationIgnored private(set) lazy var aways = AwayBook(store.file(AwayFile.name))
    /// The chat whose sheet Go On Without Me is open.
    var leavingAlone: OpenChat.ID?
    /// It comes back once the project's check, asked for in it, is set.
    @ObservationIgnored var awayWaits: OpenChat.ID?
    /// What is being put back after one, once the reply under way has ended.
    @ObservationIgnored var awayPutting: [OpenChat.ID: Task<Void, Never>] = [:]
    /// Whether an engine answers, where the checks say it themselves.
    @ObservationIgnored var awayEngine: (@MainActor (any Engine) async -> Bool)?
    @ObservationIgnored var awayPause: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    /// Whether macOS keeps a chat's program off the internet, where no fence says it. The checks hand in their own.
    @ObservationIgnored var awayShut: @MainActor (OpenChat) -> Bool = { AwayWindowChat.shut($0) }
    /// The task whose card is shown in the project's place, until something else is.
    var laterShown: LaterTask.ID?
    /// The list Run Later comes back once the sheet that it opened has closed.
    @ObservationIgnored var laterWaits = false
    /// The open chat whose changes the Review sheet over the window shows: asked for in the window's bar, or on the list Run Later.
    var reviewed: OpenChat.ID?
    /// The sheet Keep to This Folder over the window, for the project that is selected.
    var fencing = false
    /// Opens a file that was clicked in a chat's terminal. The checks hand in their own, and open none.
    @ObservationIgnored var opensFile: @MainActor (URL, Int?, String?) -> Void = { ChatFiles.open($0, line: $1, editor: $2) }
    var chatSearch = "" {
        didSet { if chatSearch != oldValue && screen == .chats { filterChanged() } }
    }
    var chatSearching = false
    var highlightedModel = ""
    var screen = Screen.projects
    var columns = NavigationSplitViewVisibility.all
    /// The share of the pane beside the chat while its divider is dragged. The bar over the pane follows it.
    var paneDrag: Double?
    var terminal = false
    private(set) var chatPlace = ChatPlace.window
    /// Settings › Chats › Open New Chats In: where a new chat of a harness with a Chat view begins.
    private(set) var newChats = ChatSurface.chat
    /// Whether ⌥ is held as a new chat is asked for, which begins it in the other place. The checks stand in for it.
    @ObservationIgnored var optionHeld: @MainActor () -> Bool = { NSEvent.modifierFlags.contains(.option) }
    /// Whether a chat that waits for an answer shows a macOS notification.
    private(set) var notifications = true
    /// Settings › Chats › Notice Stuck Chats.
    private(set) var noticesStuck = true
    /// The section Aster of Settings › Appearance: whether it stands in the Chat view, whether small ones stand there for the agents, and whether it moves.
    private(set) var aster = true
    private(set) var asterAgents = true
    private(set) var asterMoves = true
    /// How large it is in the room there is. Here and not with a chat, so that the next one opens as this one stands; at first as it
    /// is in a window of the app's own size.
    var asterSize = AsterSize.large
    private var asterSaves = 0
    /// Settings › Appearance › Reading: how the model's words are set in the Chat view.
    private(set) var reading = ChatReading.plain
    private var readingSaves = 0
    /// The four colours of Your Own that have rows there, and the themes that may say more (PickerState+Themes.swift).
    var readingInks = ChatInks.standard
    private(set) var inkSaves = 0
    @ObservationIgnored private var inkRest: Task<Void, Never>?
    /// The colours that wait to be written.
    @ObservationIgnored private var inksWaiting: ChatInks?
    let themes = ThemeKeeper()
    @ObservationIgnored var themeSaves = 0
    /// Opens a theme's file in the person's editor, and takes one to the Trash. The checks have their own.
    @ObservationIgnored var showTheme: @MainActor (URL, String?) -> Void = { ChatFiles.open($0, editor: $1) }
    @ObservationIgnored var trashTheme: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    /// The sizes and the style that a chat is drawn with.
    var chatType: ChatType { .beside(terminal: terminals.fontSize, theme: theme) }
    /// The engines whose chats don't take turns: Settings › Engine › Chats Take Turns, switched off.
    private(set) var turnless: Set<EngineKind> = []
    func takesTurns(_ engine: EngineKind) -> Bool { !turnless.contains(engine) }
    /// Whether the switch is there for the engine that new projects run on: chats on another computer never wait.
    var offersTurns: Bool { defaultEngine != .endpoint || endpoint?.loopback != false }
    /// Settings › Chats › Keep Copies for Undo, and what the copies take on this Mac, once it is known.
    private(set) var undoKept = true
    private(set) var undoSize: Int64?
    /// The app's own keeper, once it has started. A window of the checks has none.
    @ObservationIgnored var undoKeeper: UndoKeeper? { didSet { undoKeeper?.keeps = undoKept } }
    /// What macOS lets the app do with notifications, as the app last read it. Unknown where there are none to
    /// give, as in the checks.
    enum NotificationLeave: Equatable { case unknown, notAsked, allowed, denied }
    var notificationLeave = NotificationLeave.unknown
    /// Asks macOS for leave to notify, as the first chat would. The app sets it.
    var askNotifications: () -> Void = {}
    /// Opens System Settings at the app's notifications, where leave that was refused is given. The app sets it.
    var openNotificationSettings: () -> Void = {}
    /// Whether a running chat shows a line of facts under its terminal.
    private(set) var statusBar = true
    /// Which facts that line shows, in its order.
    private(set) var statusItems = StatusItem.Kind.standard
    private var itemSaves = 0
    /// The Mac's load, read for the status bar while it shows some of it. See `loadWanted`.
    let load: LoadMonitor
    /// The installed fonts a terminal can use, as the Settings window lists them.
    private(set) var fontFamilies: [String] = []
    /// Text sizes and fonts that are on their way to the settings file. Until they are there, the file is behind.
    private var fontSaves = 0
    private var barSaves = 0
    /// Whether the app keeps an item in the menu bar, and stays there when its window is closed.
    private(set) var menuBar = true
    private var menuSaves = 0
    /// Whether the window is on screen. While it is not, nothing in it is kept up to date.
    var attended = true
    /// Whether any of the window can be seen: it is not in the Dock, behind other windows, on another
    /// space or on a display that sleeps. What only changes the look of the status bar waits for this.
    var onScreen = true
    /// The chat that "End this chat?" is asking about.
    private(set) var closeRequest: OpenChat.ID?
    /// The question before a chat moves away from a reply that is being written (see `requestMove`).
    var moveRequest: MoveRequest?
    /// Block Internet switched on while the chat replies: whether to stop the reply. See `BlockRequest`.
    var blockRequest: BlockRequest?
    /// Something of the person's is to go to a computer other than this Mac. See `OutsideRequest`.
    var outsideRequest: OutsideRequest? {
        didSet {
            guard outsideRequest == nil else { return }
            let no = outsideNo
            (outsideNext, outsideNo) = (nil, nil)
            no?()
        }
    }
    /// What goes on with a yes to a conversation's question, and what a no undoes (`askGoesOn`).
    @ObservationIgnored var outsideNext: (@MainActor () -> Void)?
    @ObservationIgnored var outsideNo: (@MainActor () -> Void)?
    /// Where each conversation ran last, by its harness and its name. Nil until it was read. See `ChatHome`.
    @ObservationIgnored var chatHomes: [String: ChatHome]?
    /// The servers it asked about by itself in this run. A no isn't asked again, but in Settings.
    @ObservationIgnored private var outsideAsked: Set<String> = []
    @ObservationIgnored private var yesAwaited = false
    @ObservationIgnored private var outsideHeld = false
    /// The question whether Block Internet was on in a chat that an older version left, and what goes on with the answer.
    var olderRequest: OlderRequest?
    /// The question whether a harness's gateway is to be stopped.
    var gatewayRequest: GatewayRequest?
    @ObservationIgnored var olderAnswer: (@MainActor (Bool) -> Void)?
    /// `Store.olderChats`, read once.
    @ObservationIgnored lazy var olderSince: Date? = store.olderChats()
    /// Closes the window. Set by whoever owns it.
    var closeWindow: () -> Void = {}
    private(set) var appearance = Appearance.current
    var onAppearanceChange: ((Appearance) -> Void)?
    /// Opens the Settings window, or brings it forward. The app delegate provides it.
    var openSettings: () -> Void = {}
    /// Show Again… in Settings › General › First Steps: they come in their own window, and Settings stays. The app sets it.
    @ObservationIgnored var showFirstStepsAgain: () -> Void = {}
    /// Opens the Harness Benchmark window. The app sets it.
    var openBenchmark: () -> Void = {}
    /// Opens the Harness Benchmark window set up for a question asked from a project's rows. The app sets it.
    var openBenchmarkPreset: (BenchPreset) -> Void = { _ in }
    /// Opens the Network History window, for one chat or for every chat. The app sets it.
    var openNetworkHistory: (NetworkHistoryChat?) -> Void = { _ in }
    /// Opens Check Setup for a project and harness, or for the selected project, and for a chat that runs on another engine
    /// than its project's with that one. The app sets it.
    var openCheckSetup: (_ path: String?, _ tool: String?, _ chat: CheckedChat?) -> Void = { _, _, _ in }
    /// The last finished benchmark in one line, for Settings. Empty before the first.
    private(set) var benchmarkVerdict = ""
    /// What the benchmark's run folders take on the disk, once measured.
    private(set) var benchmarkFolders: Int?
    /// How long run folders stay.
    private(set) var benchmarkKeeping = BenchSandbox.Keeping.week
    private var keepSaves = 0
    /// Which pane the Settings window shows, and its search.
    let settingsNavigation = SettingsNavigation()
    /// Leaves the launcher once a launch has gone to Terminal. The app delegate provides it, and decides whether the app
    /// ends or only its window goes.
    var quit: () -> Void = {}
    var notice = ""
    /// What the composer that is shown does with a list open over it before its message is taken elsewhere: true when that is all for
    /// now (`ChatComposer.choosesForLater`). `mark`: which composer, as a chat's takes the place of its project's page.
    @ObservationIgnored var openList: (mark: UUID, conversation: ChatSessionController, chooses: @MainActor () -> Bool)?
    /// Shown in the Settings window, which has no part in what the main window reports.
    private(set) var settingsNotice = ""
    func settingsSay(_ words: String) { settingsNotice = words }
    var search = "" {
        didSet {
            guard search != oldValue else { return }
            if oldValue.isEmpty { roll.look() }
            inside.type(search)
            if screen == .projects { filterChanged() }
        }
    }
    var searching = false
    var modelSearch = "" {
        didSet { if modelSearch != oldValue && screen == .models { filterChanged() } }
    }
    var modelSearching = false
    /// The harness of a project that has none of its own: `TOOL` in the config.
    var fallbackTool = Harness.standard
    /// The engine of projects that have none of their own, as Settings › Engine shows it.
    private(set) var defaultEngine = EngineKind.standard { didSet { keepEngines(oldValue, engineChoices) } }
    /// The engines that projects chose for themselves, by folder.
    private(set) var engineChoices: [String: EngineKind] = [:] { didSet { keepEngines(defaultEngine, oldValue) } }
    /// A chat from last time goes on on its project's engine, as that was when the app listed it: one that the project takes now is not
    /// the chat's.
    private func keepEngines(_ standard: EngineKind, _ choices: [String: EngineKind]) {
        for chat in terminals.chats where chat.engine == nil && chat.mode != .update {
            let was = choices[chat.folder] ?? standard
            if was != engineChoices[chat.folder] ?? defaultEngine { chat.renew(engine: engines(was, store)) }
        }
    }
    /// The custom endpoint as it is saved. Nil until an address is.
    private(set) var endpoint: EndpointSettings?
    /// What the Keychain says of a key for the endpoint's address. The key itself never comes into the window.
    enum EndpointKeyed: Equatable { case none, asking, saved, refused }
    private(set) var endpointKey = EndpointKeyed.none
    var endpointKeyed: Bool { endpointKey == .saved }
    /// The address whose key is waited for. That can take as long as a dialog of macOS's stays open.
    @ObservationIgnored private var keyAsked: String?
    /// The server was looked at without the key that is waited for, and wanted one.
    @ObservationIgnored private var keyWanted = false
    /// What the last look at the endpoint found, for Settings. Empty until there has been one.
    var endpointFinding = ""
    /// The harnesses that can start on the endpoint, by name, as last found.
    private(set) var endpointHarnesses: [String] = []
    private(set) var examining = false
    /// An address on another computer, until the person agrees that chats may go there, or not. A no forgets the key
    /// typed with it.
    var endpointQuestion: EndpointSettings? {
        didSet { if endpointQuestion == nil { pendingKey = "" } }
    }
    /// Whether Ollama was found, by its program or its answer. Once found, it stays for the window's life.
    private(set) var ollamaThere = false
    private var lookingForOllama: Task<Void, Never>?
    /// What the Engine menus call an engine. The Engine row is always there, the first of a project's and of Get
    /// Started, so an engine that cannot run yet says why in its name: Ollama that was looked for and not found, and a
    /// custom endpoint without an address. Choosing one is allowed, and the rows below then say what to do.
    func engineTitle(_ kind: EngineKind) -> String {
        switch kind {
        case .ollama where !ollamaThere && lookingForOllama == nil: "Ollama (Not Installed)"
        case .splash where !splashThere: "Splash (Not Installed)"
        case .endpoint where endpoint == nil: "Custom Endpoint (No Address)"
        default: kind.name
        }
    }
    /// What the engine lists, and whether it finds each. Nil until it has been asked, and when it cannot say.
    private(set) var listed: [Harness]?
    private var surveying = false
    private var surveyAgain = false
    /// A harness that was asked for and is not installed. The window says how it is installed.
    private(set) var installRequest: Harness? { didSet { if installRequest != nil { installAsker = asker } } }
    /// The window it was asked for in, which says it.
    private(set) var installAsker = Asker.main
    /// The engine's own program is not where it is looked for, so the engine is most likely not installed.
    private(set) var absent = false
    /// Whether the registry is asked which version of a harness is the newest.
    private(set) var updateChecks = true
    private var checkSaves = 0
    /// The switch for the app's own daily check, on its way to the settings folder.
    private var appUpdateSaves = 0
    private var channelSaves = 0
    /// The version each harness's own program says it is, read when a project that uses it is shown.
    private(set) var installedVersions: [String: String] = [:]
    /// The newest version of each, as the registry last said.
    private(set) var newestVersions: [String: String] = [:]
    /// The harnesses that the Chat view could not follow: their new chats begin in the terminal.
    @ObservationIgnored private(set) lazy var unreadHarnesses = HarnessUnread(store: store)
    /// When each was last read and asked, so that neither happens more often than it is worth.
    @ObservationIgnored private var versionRead: [String: Date] = [:]
    @ObservationIgnored private var newestAsked: [String: Int] = [:]
    @ObservationIgnored private var checking: Set<String> = []
    /// The harness that an update was asked for, until the person has said yes or no.
    private(set) var updateRequest: Harness?
    /// Update runs that have ended and whose result has been looked at.
    @ObservationIgnored private var settledUpdates: Set<OpenChat.ID> = []
    /// The window is in use: only then does it ask anything of a harness or a registry by itself.
    private var began = false
    /// Whether the chats that are open when the app quits are listed again at its next start.
    private(set) var restoresChats = true
    private var restoreSaves = 0
    /// What the settings file holds of the open chats. Nil until the chats of the last run have been
    /// listed again, so that nothing is written over them before.
    @ObservationIgnored private var keptChats: [KeptChat]?
    /// Of them those whose folder wasn't there at the start, as with a disk that is away. No row shows them, and they stay written down
    /// with all that their composers held until their conversation is opened again (`relist`) or a later start finds the folder.
    @ObservationIgnored private var folderless: [KeptChat] = []
    /// The record of the conversations' own switches, once it was read (`switchRecord`).
    @ObservationIgnored var switchesRead: (of: [String: ChatSwitches], whole: Bool)?
    /// Whether the chats of the last run have been listed again, or found to be none.
    var chatsRestored: Bool { keptChats != nil }
    /// The app is on its way out. The chats end with it, and the file keeps them as they were.
    @ObservationIgnored private var frozen = false
    @ObservationIgnored private var remembered = 0
    var fallback = ""
    var starting = false
    /// Health checks in a row that timed out while the last known state was kept.
    private(set) var misses = 0
    /// Folders that were gone at the last look. A disconnected volume can take seconds to answer,
    /// so the views read this instead of asking the file system while they draw.
    private(set) var missing: Set<String> = []
    let undoManager = UndoManager()
    private var requestedMode: String?
    private var requestedChat: String?
    /// The harness of the chat a pending launch goes on with, when that is not the project's own.
    private var requestedTool: String?
    /// The pending launch is Return in the page's field: the chat begins with what is written there.
    private var requestedWritten = false
    private var chatsPath = ""
    /// The folder whose earlier chats the list holds, once they have been read. A list read again for the same folder
    /// keeps it meanwhile.
    private var chatsRead = ""
    /// Whether the selected folder's earlier chats are still being read: until then an empty list says nothing about it.
    var readingChats: Bool { !path.isEmpty && chatsRead != path }
    private var loading: Task<Void, Never>?
    /// Continue's look for the newest chat of a folder, for a harness whose own way to continue is not run.
    private var seeking: Task<Void, Never>?
    /// The app's record of the Chat view's conversations, read once (see `ViewChat`), and what was last noted of each
    /// chat in the window this run: its newest turn and its name.
    @ObservationIgnored private var viewRecord: [ViewChat]?
    @ObservationIgnored private var viewNoted: [String: String] = [:]
    /// Whether the harness still has the conversation of a record. It runs away from the main actor.
    @ObservationIgnored var stillThere: @Sendable (ViewChat) -> ViewChatPresence = PickerState.presence
    private var looking = false
    private var work: Task<Void, Never>?
    private var pending = 0
    private(set) var launching = false
    /// A chat is about to start, or the conversation to go on with is being looked for.
    var launchPending: Bool { launching || seeking != nil }
    /// The chats whose program ends for a switch that was turned on, until they have gone on (see `shut`).
    @ObservationIgnored var shutting: [UUID: Task<Void, Never>] = [:]
    /// Counts what the person does to the selection and the sheets. A save can land seconds after it was
    /// asked for, and it moves the selection or closes a sheet only if this still reads the same.
    var touched = 0
    private var seen: [Date?] = []
    private var warned = false
    var pendingLaunch: Bool { requestedMode != nil }
    private var pendingPath: String? {
        // A folder dropped on the app meanwhile waits in its place, and starts a chat of its own.
        didSet { if pendingDraft?.folder != pendingPath { pendingDraft = nil } }
    }
    /// The chat of the project's page that begins as soon as the engine answers.
    private var pendingDraft: OpenChat?
    /// The request for the model list that is on its way, and the engine it was sent to.
    private var retrieval: (engine: String, task: Task<Void, Never>)?
    /// How many were sent, so that each knows whether another has been since.
    @ObservationIgnored private var retrievals = 0
    private var staged: [Project] = []
    private var removed: (Project, Int)?
    private static let removedNotice = "Removed from history."
    /// Whether the notice shown is about a removal, or a chat that was hidden, that can still be taken back.
    var offersUndo: Bool { removed != nil && notice == Self.removedNotice || hid.map { $0.notice == notice } == true }
    private(set) var transitions: [String: Transition] = [:]
    private(set) var unloadRequest: UnloadRequest?
    /// Unload Other Models, until the person has said yes or no.
    private(set) var unloadOthersRequest: UnloadOthers?
    /// The engines the two questions were asked about. An answer that comes once the window shows another does nothing.
    @ObservationIgnored private var unloadAsked = ""
    @ObservationIgnored private var othersAsked = ""
    /// The chat that the model sheet's launch takes the place of: Resume with Another Model under a chat that stopped.
    private var requestedReplacing: OpenChat.ID?
    /// Keeps an eye on the chats' engines and on memory while chats run. See `ChatWatch`.
    let watch: ChatWatch
    /// When each load in progress began or was first seen, for the estimate of what is left.
    private var loadStarts: [String: Date] = [:]
    private var changes: [String: Task<Void, Never>] = [:]
    /// Claude Code's settings files that send a chat elsewhere than oMLX: for the selected project, or for any while
    /// none is selected. Empty when its harness is another. See `readClaudeSettings`.
    private(set) var claudeOverrides: [ClaudeOverride] = []
    private var settingsReading: Task<Void, Never>?
    /// Chats in the window that started while such a file was there. A bar over the terminal says which, until the
    /// person puts it away or closes the chat. The chat starts either way: the person decides.
    var startWarnings: [OpenChat.ID: [ClaudeOverride]] = [:]
    /// The branch and changes of the selected project. Nil when it is not in a repository.
    private(set) var repository: Repository?
    private var repositories: [String: Repository] = [:]
    private var inspecting: Task<Void, Never>?
    /// The app that "Open in …" uses. Nil when none is set or installed.
    private(set) var editor: String?
    var speeds: [String: Speed] = [:]
    private var measuring: Task<Void, Never>?
    /// The speeds of the last hours, for the line under a chat. Read only while that line shows.
    var recent: [String: Speed] = [:]
    /// What Claude Code's records say about each open chat that was looked at.
    var chatFacts: [OpenChat.ID: ChatFacts] = [:]
    /// What fills the context of each running Claude Code and Codex chat, since its last request or turn's end.
    var chatContext: [OpenChat.ID: ContextReport] = [:]
    /// The count a chat's hooks last said in its terminal, for a harness whose records the app does not read, as it moved
    /// to the Chat view: the status bar says it until the engine counts (see `terminalCount`).
    var carriedContext: [OpenChat.ID: ContextReport] = [:]
    /// Opens a file in the app that opens its kind, for the context popover's buttons. The checks hand in their own.
    @ObservationIgnored var openFile: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    /// Asks a chat's engine in the Chat view what fills the context, by Claude Code's own count: nil for an engine that
    /// cannot say. The checks hand in their own.
    @ObservationIgnored var askContext: @Sendable (any ChatEngine) async throws -> ClaudeStreamContextUsage? = { engine in
        guard let claude = engine as? ClaudeStreamEngine else { return nil }
        return try await claude.contextUsage()
    }
    /// The tools and MCP servers a chat's engine said it has, as one number: another one, other tools. Nil: it has not said.
    @ObservationIgnored var contextSetup: @Sendable (any ChatEngine) -> Int? = { ($0 as? ClaudeStreamEngine)?.toolset }
    /// What fills the context of the Codex chats in the Chat view, as their rollouts said it last.
    var rolloutContext: [OpenChat.ID: ContextReport] = [:]
    /// The chat whose context popover is open, and what its conversation in the terminal is made of (see `openedContext`).
    @ObservationIgnored var contextOpen: OpenChat.ID?
    var contextWeights: [OpenChat.ID: ContextWeight] = [:]
    /// When those records were last read, how long until they may be again, and the read that waits for that.
    @ObservationIgnored var contextReadAt: ContinuousClock.Instant?
    @ObservationIgnored var contextPause: Duration = .seconds(5)
    @ObservationIgnored var contextLater: Task<Void, Never>?
    /// The engines of the Claude Code chats in the Chat view, which are asked for that count (see `countingContext`).
    @ObservationIgnored var contextCounters: [OpenChat.ID: ContextCounter] = [:]
    /// Where Claude Code begins compacting by itself, by the window, as its own count in the Chat view last said it: 0
    /// where it said that it does not. The estimates of its chats in their terminal take it (see `compacted`).
    @ObservationIgnored var compactPoints: [Int: Int] = [:]
    /// The chats whose context is being read, and those of them that had news while it was.
    @ObservationIgnored private var measuringContext: Set<OpenChat.ID> = []
    @ObservationIgnored private var contextAgain: Set<OpenChat.ID> = []
    /// How fast each model works at this moment. Empty while none does, and while nobody looks.
    private(set) var pace: [String: Pace] = [:]
    /// What the server of the shown chat's engine takes of this Mac's memory, while the bar shows it (see `weigh`).
    var server: ServerWeight?
    private var following = false
    /// Answers in a row in which oMLX did not say.
    private var silent = 0
    /// When the engine was last asked for its speed, and for how many looks in a row the shown chat's model wrote and the
    /// engine didn't say how fast.
    @ObservationIgnored private var pacedAt: Date?
    private var unsaid = 0
    private var observing = false
    private var observed = 0

    /// Also the page of the chats without a project before Chats is in the list.
    var selected: Project? { projects.first { $0.path == path } ?? (unmade ? Project(path: path) : nil) }
    /// The selected project's harness, by oMLX's name for it.
    var tool: String { uses[path] ?? fallbackTool }
    var harness: Harness { harness(tool) }
    /// What is known about a harness: what the launcher knows of it, and whether oMLX found it.
    func harness(_ id: String) -> Harness { listed?.first { $0.id == id } ?? Harness.named(id) }
    /// The engine a project's chats run on: the window's own when it is that kind, else one as the settings describe it.
    func engine(for path: String) -> any Engine {
        let kind = path.isEmpty ? store.engine : store.engine(for: path)
        return kind == engine.kind ? engine : engines(kind, store)
    }
    func harness(in folder: String) -> Harness { harness(uses[folder] ?? fallbackTool) }
    /// The harnesses to choose from. The project's own is among them even when oMLX does not list it.
    var harnesses: [Harness] { page.harnesses }
    /// The selected project's extra words for its harness. Empty when it has none.
    var optionsText: String { extras[Store.optionsKey(path, tool)] ?? "" }
    /// Why the line in the sheet cannot be taken. Nil when it can.
    var optionsFault: String? {
        do { _ = try LaunchOptions.read(LaunchOptions.tidy(optionsDraft), for: tool); return nil }
        catch { return (error as? LaunchOptions.Fault)?.text ?? "These options cannot be read." }
    }
    /// The command line a new chat would start with, given the line in the sheet. Nil when that cannot be read.
    var optionsPreview: String? {
        guard let options = try? LaunchOptions.read(LaunchOptions.tidy(optionsDraft), for: tool) else { return nil }
        let model = chosen?.id ?? (modelID.isEmpty ? "<model>" : modelID)
        // Ollama's own command has oMLX's words. On an endpoint the app sets the harness up and starts it itself.
        let line = engine.kind == .endpoint ? [tool] + options.harness : [engine.kind.rawValue] + options.command(tool: tool, model: model)
        return line.map(LaunchOptions.quoted).joined(separator: " ")
    }
    /// What the line in the sheet changes beyond its words. Nil when there is nothing to say.
    var optionsAdvice: String? { (try? LaunchOptions.read(LaunchOptions.tidy(optionsDraft), for: tool))?.advice }
    var modelID: String { saved[path] ?? fallback }
    var chosen: Model? { catalog.model(modelID) }
    var filter: String { search.trimmingCharacters(in: .whitespaces) }
    var matches: [Project] {
        projects.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter)
            || shortened($0.path).localizedCaseInsensitiveContains(filter) }
    }
    var options: [Model] {
        ModelBrowser.found(modelSearch, in: catalog)
    }
    /// What Show All lists, top to bottom (see `ChatShelf`).
    var chatOptions: [Chat] { shelf.made(self).rows.map(\.chat) }
    /// Why an earlier chat cannot go on from here. Nil when it can: its harness can run on this project's engine, and
    /// can open one chat by its id. One that is not installed can be chosen, and the window says how it is installed.
    func blocker(_ chat: Chat) -> String? {
        let harness = harness(chat.harness)
        if !harness.unavailable.isEmpty { return harness.unavailable }
        if harness.arguments(.resume, session: chat.id) == nil { return "\(harness.name) cannot open one earlier chat" }
        return nil
    }
    /// What Continue goes on with: the newest chat of the project's harness in this folder, by its id, when the
    /// harness's own way to continue could take another folder's chat or it has none. Nil when the harness's own
    /// way is as good, and while the list has not been read for this project. Continue reads the folder again as it starts.
    var lastChat: Chat? {
        let harness = harness
        guard chatsRead == path, harness.continuesByID else { return nil }
        return chats.first { $0.harness == harness.id && harness.arguments(.resume, session: $0.id) != nil }
    }
    /// Whether Continue can start a chat in a folder: with the harness's own way, or with the folder's newest chat by its
    /// id. That one is known once the list is read for the selected project; before that, Continue looks for it.
    func continues(in folder: String) -> Bool {
        let harness = harness(in: folder)
        // Not where the person hid every chat it could go on with.
        if harness.continuesItself {
            return folder != path || chatsRead != path || !labels.hides(harness.id, in: folder) || chats.contains { $0.harness == harness.id } || knownLast(in: folder, harness: harness) != nil
        }
        guard harness.continuesByID else { return false }
        return folder != path || chatsRead != path || lastChat != nil
    }
    /// The newest chat of the project's harness in this folder, as far as the list knows. Continue's help names it.
    var newestOwnChat: Chat? { chatsPath == path ? chats.first { $0.harness == tool } : nil }
    /// A chat that has outgrown the selected model has to be compacted before it can continue.
    func oversized(_ chat: Chat) -> Bool {
        guard let limit = chosen?.limit else { return false }
        return chat.tokens > limit
    }
    /// The folder of the chats without a project always is: the app makes it again when it is gone.
    func available(_ path: String) -> Bool { !missing.contains(path) || LooseChats.is(path) }
    /// A server that is busy with a long prompt answers late. It is reported only after several misses.
    var unresponsive: Bool { misses >= 3 || doubted && misses > 0 }
    var status: String {
        starting ? "Starting…" : unresponsive ? "Not responding" : catalog.state == .offline ? "Not running"
            : doubted && catalog.state == .ready ? "Asking \(engine.name) again…" : catalog.message
    }
    /// The engine did not answer a chat, and has not answered the window since. What the window last heard, that it runs,
    /// is from before that.
    var doubted: Bool { doubt?.engine == engine.identity }
    private var doubt: (engine: String, asked: Int)?
    /// How each engine that a running chat is on answered last, by its identity: what the watch over them found.
    private(set) var enginesFound: [String: Catalog.State] = [:]
    /// The engine a chat runs on, where that is another one than the window's. Nil for a chat on the window's, and for one
    /// from last time, which goes on on the window's.
    func otherEngine(of chat: OpenChat) -> (any Engine)? { chat.engine.flatMap { $0.identity == engine.identity ? nil : $0 } }
    /// Whether an engine's own program is on this Mac.
    func present(_ target: any Engine) -> Bool { services.present(target) }
    /// Whether the engine a chat runs on is being started.
    func starting(for chat: OpenChat) -> Bool { otherEngine(of: chat).map { startingElsewhere.contains($0.identity) } ?? starting }
    /// Asks an engine other than the window's how it is, now rather than with the watch's next round.
    private func ask(_ target: any Engine) async -> Catalog.State {
        let state = await services.health(target)
        watch.find(state, of: target.identity)
        return state
    }
    /// What engines other than the window's last answered when they were asked for their models, for the chats that run on
    /// them, by the engine's identity.
    private(set) var lists: [String: Catalog] = [:]
    /// The models of the engine a chat runs on, as the chat's harness sees them. The window's list is its own engine's and
    /// says nothing of another's: until that one has answered, this lists nothing and is still `.checking`.
    func catalog(of chat: OpenChat) -> Catalog {
        guard let other = otherEngine(of: chat) else { return catalog }
        return lists[other.identity]?.adapted(to: chat.tool) ?? Catalog(state: .checking, engine: other.name)
    }
    /// Asks the engine of a chat on another one than the window's for its models.
    func list(for chat: OpenChat) async {
        guard let other = otherEngine(of: chat) else { return }
        await list(other, for: chat.tool)
    }
    /// The requests for a list that are on their way, by the engine they went to.
    @ObservationIgnored private var listings: [String: (tool: String, task: Task<Void, Never>)] = [:]
    /// The same of any engine but the window's, as the model's panel asks them all. One request at a time to each: who asks
    /// meanwhile waits for that answer, and asks again only for another harness.
    func list(_ other: any Engine, for tool: String) async {
        while let under = listings[other.identity] {
            await under.task.value
            if under.tool == tool || Task.isCancelled { return }
        }
        let task = Task {
            await takeList(other, for: tool)
            listings[other.identity] = nil
        }
        listings[other.identity] = (tool, task)
        await task.value
    }
    private func takeList(_ other: any Engine, for tool: String) async {
        let id = other.identity, answer = await fetch(other, tool)
        let found = enginesFound[id], says = answer.state == .empty ? .ready : answer.state
        // A server busy with a long prompt answers late: what it listed before still stands, as in the window.
        if answer.state != .timeout || lists[id]?.models.isEmpty ?? true { lists[id] = answer }
        noteHosts(answer, of: id)
        // How the engine is, the watch says between two answers: a list says it where that is not known, or has changed.
        if found == nil || says == .offline || Catalog.answered(says) && !Catalog.answered(found ?? says) { watch.find(says, of: id) }
    }
    /// What the list of a chat's engine is asked again for: another engine, and one that answers again, or no more. Nil for
    /// a chat on the window's, whose list the window keeps.
    func listing(_ chat: OpenChat) -> String? {
        otherEngine(of: chat).map { $0.identity + " " + (enginesFound[$0.identity].map { Catalog.answered($0) ? "answers" : "silent" } ?? "") }
    }
    /// Keeps the list of a chat's engine while its composer shows, as often as the watch asks after the engine.
    func keepList(for chat: OpenChat) async {
        while !Task.isCancelled, otherEngine(of: chat) != nil {
            if attended { await list(for: chat) }
            try? await Task.sleep(for: .seconds(ChatWatch.every))
        }
    }
    /// Reload under a chat: the engine the chat runs on.
    func reload(of chat: OpenChat) {
        if otherEngine(of: chat) == nil { perform(.reload) } else { Task { await list(for: chat) } }
    }
    /// Check Setup under a chat: its project and harness, with the engine and the model the chat runs on where its project
    /// is set to another engine.
    func checkSetup(of chat: OpenChat) { openCheckSetup(chat.folder, chat.tool, checked(chat)) }
    func checked(_ chat: OpenChat) -> CheckedChat? {
        guard let runs = chat.engine, runs.identity != engine(for: chat.folder).identity else { return nil }
        let model = chat.conversation?.model ?? ""
        return CheckedChat(engine: runs, model: model.isEmpty ? chat.model : model)
    }
    /// A chat's turn stopped because its engine did not answer: the engine is asked at once, and not only with the next
    /// round. One that has stopped is offered for starting in the chat's own notification, which has said it already.
    private func unanswered(_ chat: OpenChat) {
        guard let engine = chat.engine else { return }
        let shown = engine.identity == self.engine.identity
        // Neither is called running before it has answered again.
        if shown { doubt = (engine.identity, retrievals) } else { watch.find(nil, of: engine.identity) }
        Task {
            let found: Catalog.State
            if shown { await renew(); found = catalog.state } else { found = await ask(engine) }
            guard found == .offline, startable(engine), let start = NoticeAction.start(engine.kind), terminals.notifies,
                  chat.attention, let call = chat.call, call.unanswered else { return }
            terminals.effects.notify(ChatNotice(id: chat.id, project: chat.name, call: call, sound: false, action: start))
        }
    }

    func begin() {
        began = true
        // Before anything is read: what the window finds it writes down itself, and nobody would be new any more.
        beginFirstSteps()
        // A server of Splash's that a crash left. Nothing is asked where there is none.
        if let splash = engines(.splash, store) as? SplashEngine {
            Task.detached(priority: .utility) { await SplashServer.sweep(splash.site) }
            // Nor a download that it left, or one that was over only once it had gone.
            splashDesk.look()
        }
        reload()
        restoreDrafts()
        restoreChats()
        beginSearch()
        Task {
            await survey()
            await checkVersion()
        }
        // A window that stays open for days still learns of a newer harness.
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
                if attended { await checkVersion() }
            }
        }
        Task {
            while !Task.isCancelled {
                // A window that is closed while the app waits in the menu bar asks oMLX nothing.
                if attended {
                    await refresh()
                    await sync()
                }
                // A turn that begins meanwhile, on a model that has to be loaded for it, is noticed soon.
                for _ in 0 ..< 4 {
                    try? await Task.sleep(for: .seconds(1.5))
                    if watching || Task.isCancelled { break }
                }
            }
        }
        // The line under a chat follows the conversation more closely than the list follows oMLX.
        Task {
            while !Task.isCancelled {
                await observe()
                await remember()
                await watchGateways()
                await noticeStrays()
                await settleUpdates()
                await noticeInstall()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        // Its speeds are of this moment while a model works, so oMLX is asked for them every second then.
        // A fifth of the wait either way lets macOS wake the app together with others.
        Task {
            while !Task.isCancelled {
                await follow()
                let wait = followEvery
                try? await Task.sleep(for: wait, tolerance: wait / 5)
            }
        }
        // At the pace at which the bar reads the Mac's own load.
        Task {
            while !Task.isCancelled {
                await weigh()
                try? await Task.sleep(for: .seconds(weighed == nil ? 2 : LoadMonitor.interval), tolerance: .seconds(LoadMonitor.tolerance))
            }
        }
        // A chat whose model writes one reply for minutes may be going in circles. oMLX says how long each reply runs.
        Task {
            while !Task.isCancelled {
                await watchReplies()
                try? await Task.sleep(for: .seconds(20), tolerance: .seconds(4))
            }
        }
        watchLoad()
        watchChats()
    }
    /// Tells each chat at work on oMLX of the replies its model writes (see `StuckWatch.sample`). Asks nothing while none
    /// is at work, or with Notice Stuck Chats off. Two chats at work on one model cannot be told apart, and neither is told.
    func watchReplies(at time: Date? = nil) async {
        let working = { [terminals] in terminals.chats.filter { $0.running && $0.activity == .working && $0.engine?.kind == .omlx } }
        guard noticesStuck, let engine = working().first?.engine, let found = await services.writing(engine) else { return }
        let now = time ?? Date(), chats = working()
        for chat in chats {
            let alone = chats.filter { $0.model == chat.model }.count == 1
            chat.heard(replies: alone ? found[chat.model] : nil, at: now)
        }
    }
    /// Starts and stops the readings of the Mac's load as `loadWanted` changes.
    func watchLoad() {
        let wanted = withObservationTracking { loadWanted } onChange: { [weak self] in
            Task { @MainActor in self?.watchLoad() }
        }
        load.run(wanted)
    }
    /// The Mac's load is read while the window is on screen and shows a running chat whose status bar
    /// has some of it. One reading serves every chat, and nothing else asks for it.
    var loadWanted: Bool {
        guard statusBar, attended, onScreen, statusItems.contains(where: \.load), let chat = terminals.shown else { return false }
        return statusBar(under: chat)
    }
    /// Starts and stops the watch over running chats as `watchWanted` changes, and tells it which engines they are on.
    func watchChats() {
        let (wanted, engines) = withObservationTracking { (watchWanted, Set(watchedEngines.map(\.identity))) } onChange: { [weak self] in
            Task { @MainActor in self?.watchChats() }
        }
        watch.run(wanted)
        watch.follow(engines)
    }
    /// A chat that runs a conversation needs its engine and memory. An update run needs neither.
    var watchWanted: Bool { terminals.chats.contains { !$0.over && $0.mode != .update } }
    /// The engines that running chats are on, one each, in the order of the chats. Each chat's is the one it started on.
    var watchedEngines: [any Engine] {
        var seen: Set<String> = []
        return watched.compactMap(\.engine).filter { seen.insert($0.identity).inserted }
    }
    /// What the watch over running chats has to say, as a notification beside those about chats. Nothing while the
    /// person looks at the window in the app in front, where the toolbar and the status bar say it already, and
    /// nothing with notifications switched off.
    func tell(_ trouble: ChatWatch.Trouble) async -> Bool {
        guard terminals.notifies, !terminals.effects.active() else { return false }
        // Nobody waits for the tasks of Run Later: their list says in the morning what went wrong.
        // Nor for a chat that is on its own, which waits for its engine and says afterwards how that went.
        guard watched.contains(where: { !$0.unattended && $0.away == nil }) else { return false }
        switch trouble {
        case .server(let id):
            guard let asked = watchedEngines.first(where: { $0.identity == id }) else { return false }
            // Every chat on it has said that it did not answer. Nothing is said twice.
            if watched.filter({ $0.engine?.identity == id }).allSatisfy({ $0.trouble?.unanswered == true }) { return false }
            // Starting it is offered as the window offers it: when nothing answers, for an engine the app can start whose
            // own program is there.
            let start = startable(asked) && watch.found[id] == .offline ? NoticeAction.start(asked.kind) : nil
            terminals.effects.notify(ChatNotice(id: trouble.id, project: "\(asked.name) stopped responding",
                                                call: ChatCall(headline: serverWords(id), stopped: true), sound: true, action: start))
        case .memory:
            // The models in memory are named as the engine lists them now. The list of a window that was closed is old.
            if (watch.heard[engine.identity].map { Date().timeIntervalSince($0.at) >= ChatWatch.every }) ?? true { await refresh() }
            guard watch.running, terminals.notifies else { return false }
            terminals.effects.notify(ChatNotice(id: trouble.id, project: "Memory is critical", call: ChatCall(headline: memoryWords(), stopped: true),
                                                sound: true))
        }
        return true
    }
    /// The chats that need an engine, as the watch sees them.
    private var watched: [OpenChat] { terminals.chats.filter { !$0.over && $0.mode != .update } }
    /// What the notice that an engine stopped says: which of the chats on that engine, by its identity, get no reply.
    func serverWords(_ engine: String) -> String {
        let chats = watched.filter { $0.engine?.identity == engine }
        return chats.count == 1 ? "The chat in \(chats[0].name) gets no reply until it answers again."
            : "\(chats.count) chats get no reply until it answers again."
    }
    /// Whether the app can start this engine now: one it knows how to start, whose program is there and that it is not
    /// starting already.
    private func startable(_ target: any Engine) -> Bool {
        guard target.has(.start), services.present(target), !startingElsewhere.contains(target.identity) else { return false }
        return target.identity != engine.identity || !absent && !starting
    }
    func memoryWords() -> String {
        let chats = watched
        var used: [String] = []
        for chat in chats { for id in own(chat) where catalog.model(id)?.loaded != false && !used.contains(id) { used.append(id) } }
        let others = catalog.models.filter { $0.loaded && !$0.served && !used.contains($0.id) }.map(\.id)
        let models = chats.map { catalog.model($0.model)?.id ?? $0.model }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        var text = chats.count == 1 ? "\(models.first ?? "") is loaded for your chat in \(chats[0].name)."
            : "\(Phrase.list(models)) \(models.count == 1 ? "is" : "are") loaded for your \(chats.count) chats."
        text += others.isEmpty ? " No other model is loaded: quitting apps you do not need frees memory."
            : " Unloading \(Phrase.list(others)) frees memory."
        return text
    }
    /// While oMLX starts or a model loads or unloads, the window follows closely. A message to a model that isn't in memory has the engine
    /// load it without a word to anybody: then too, or its button says for a while that it isn't loaded while it answers already.
    var watching: Bool {
        catalog.state == .loading || starting || !transitions.isEmpty || catalog.models.contains(where: \.loading) || terminals.chats.contains { chat in
            chat.activity == .working && (chat.engine?.identity ?? engine.identity) == engine.identity
                && catalog.model(chat.model).map { !$0.loaded && !$0.cloud && !$0.served } == true
        }
    }
    /// The Terminal menu writes the same files. Read them again when one has changed.
    func sync() async {
        let store = store
        if await Task.detached(operation: { store.signature }).value != seen { reload() } else { look() }
    }
    func reload() {
        // The window stood there for want of a project, and nothing is written there.
        let idle = starts && draft?.conversation.map { $0.draft.isEmpty && $0.attachments.isEmpty } != false
        seen = store.signature
        // What the app took for the chats without a project before there are any is written nowhere (`settleStart`).
        let taken = unmade ? (path: path, harness: uses[path], model: saved[path], engine: engine.identity) : nil
        do {
            projects = try store.projects()
            // What was opened last comes first until it has a chat, although the history has it at its end.
            let ahead = staged.filter { item in !projects.contains { $0.path == item.path && ($0.pinned || $0.time > 0) } }
            projects = ahead + projects.filter { item in !ahead.contains { $0.path == item.path } }
        } catch { notice = "Could not read project history." }
        arrange()
        adoptEngine(refreshing: false)
        let models = store.savedModels(engine.kind)
        saved = models ?? [:]
        if let taken, saved[taken.path] == nil, engine.identity == taken.engine { saved[taken.path] = taken.model }
        if models == nil && !warned {
            warned = true
            notice = Store.unreadable
        }
        let config = store.config
        terminal = store.terminal
        chatPlace = store.chatPlace
        newChats = store.newChats
        notifications = store.notifications
        terminals.setNotifies(notifications)
        turnless = store.turnless
        noticesStuck = store.noticesStuck
        noticeStuck(noticesStuck)
        undoKept = store.undoKept
        undoKeeper?.keeps = undoKept
        if fontSaves == 0 {
            if terminals.fontSize != store.fontSize { terminals.setFontSize(store.fontSize) }
            if terminals.fontFamily != store.fontFamily { terminals.setFontFamily(store.fontFamily) }
        }
        if barSaves == 0 { statusBar = store.statusBar }
        if asterSaves == 0 {
            if aster != store.aster { aster = store.aster }
            if asterAgents != store.asterAgents { asterAgents = store.asterAgents }
            if asterMoves != store.asterMoves { asterMoves = store.asterMoves }
        }
        if readingSaves == 0, reading != store.reading { reading = store.reading }
        lookAtThemes()
        if itemSaves == 0 {
            let items = store.statusItems
            if items != statusItems { statusItems = items }
        }
        if menuSaves == 0 { menuBar = store.menuBar }
        uses = store.harnesses()
        if let taken, uses[taken.path] == nil { uses[taken.path] = taken.harness }
        if firstSteps.open { readSteps() }
        checks = store.checks()
        extras = store.launchOptions()
        fallbackTool = store.tool
        readEngines()
        fit()
        if checkSaves == 0 { updateChecks = store.harnessUpdates }
        if keepSaves == 0 { benchmarkKeeping = store.benchmarkKeeping }
        if appUpdateSaves == 0 {
            let on = store.appUpdates
            if updates.automatic != on { updates.automatic = on }
        }
        if channelSaves == 0 {
            let channel = store.updateChannel
            if updates.channel != channel { updates.channel = channel }
        }
        updates.reload()
        if restoreSaves == 0 { restoresChats = store.restoresChats }
        // What the registry said before the app was last quit still holds for the rest of its day.
        for (id, seen) in store.newestVersions() where (newestAsked[id] ?? 0) < seen.asked {
            newestVersions[id] = seen.version
            newestAsked[id] = seen.asked
        }
        // The config's model is the Terminal menu's from before there were other engines: an oMLX model.
        fallback = engine.kind == .omlx ? config["MODEL"] ?? "" : ""
        editor = services.editor(config["EDITOR_APP"])
        if idle, !projects.isEmpty {
            if drafts.focus == path { drafts.focus = nil }
            path = opening(matches)
        }
        if selected == nil {
            // A sheet was opened for a project. If that project is gone, it must not act on the next one.
            if screen != .projects && !path.isEmpty { show(.projects) }
            path = opening(matches)
        }
        look()
        loadChats()
        readClaudeSettings()
        inspect()
        // Files may have changed, or a folder gone, while the person was in another app.
        if let chat = terminals.shown { lookAtGit([chat]) }
        places.again()
        measure()
    }
    func look() {
        guard !looking else { return }
        looking = true
        let paths = projects.map(\.path)
        Task {
            let gone = await Task.detached { Set(paths.filter { !folder($0) }) }.value
            looking = false
            if missing != gone { missing = gone }
        }
    }
    /// Where a harness's earlier conversations in a folder are read from. Each chat is marked as that harness's.
    private func chatSource(for tool: String) -> @Sendable (String) -> [Chat] {
        let read: @Sendable (String) -> [Chat]
        if tool == Harness.standard { read = chatSource } else {
            let history = services.history
            read = { path in history(tool, path) }
        }
        return { path in read(path).map { var chat = $0; chat.harness = tool; return chat } }
    }
    /// How many earlier chats the project's list holds at most, of all harnesses together.
    nonisolated static let chatLimit = 200
    /// Reads the earlier chats of every harness whose records can be read, whichever one the project uses now: a
    /// folder may have been worked in with several. Transcripts can be large, so they are read away from the main
    /// thread, one harness's after another's (see `Histories.reading`). A list asked for again stops the one before
    /// between two harnesses.
    func loadChats() {
        loading?.cancel()
        let target = path, sources = Histories.readable.sorted().map { ($0, chatSource(for: $0)) }
        if chatsPath != target { chatsListed = []; chats = []; chatsPath = target; chatsRead = "" }
        guard !target.isEmpty else { chatsListed = []; return }
        // The Chat view's, which Claude Code's and Codex's own lists leave out (see `ViewChat`).
        let records = viewChatRecord().filter { $0.folder == target }, there = stillThere
        loading = Task { [weak self] in
            // The record's conversations are looked for first, and the list on show drops one whose harness no longer has
            // it at once: the harnesses' lists take a while to read, and a page shown meanwhile, or a reading stopped by
            // the next, showed it once more (QA round 5, R9).
            guard let looked = await Histories.reading({ records.map { ($0, there($0)) } }) else { return }
            if let self, !Task.isCancelled, self.path == target { self.hideGone(looked) }
            var all: [Chat] = []
            for (_, source) in sources {
                guard !Task.isCancelled, let part = await Histories.reading({ source(target) }) else { return }
                all += part
            }
            // A record that a harness lists is there all the same (see `settle`).
            let listed = all
            guard let kept = self?.settle(looked.map { record, presence in
                (record, presence == .gone && listed.contains { $0.harness == record.harness && $0.id == record.session } ? .there : presence)
            }) else { return }
            let gathered = PickerState.merged(all, kept)
            guard let found = await Histories.reading({ PickerState.past(PickerState.newestFirst(gathered), now: Date()) }) else { return }
            guard let self, !Task.isCancelled, self.path == target else { return }
            if self.chatsListed != found { self.chatsListed = found }
            self.labels.begin()
            if self.labels.unsaid { self.labels.unsaid = false; self.notice = Self.labelsUnread }
            if self.chatsRead != target { self.chatsRead = target }
            if self.screen == .chats && !self.chatOptions.contains(where: { $0.key == self.highlightedChat }) {
                self.highlightedChat = self.offered
            }
            await self.nameRows(found, in: target)
            let left = self.unlisted(target, besides: listed), asks = left.map { ViewChat(folder: $0.folder, harness: $0.harness, session: $0.session, title: "", time: $0.time) }
            guard !left.isEmpty, let there = await Histories.reading({ asks.map(there) }) else { return }
            self.forgetLabels(Array(zip(left, there)))
        }
    }
    /// Gives the rows that only say "New chat" or "Resumed chat" the title their conversation has in the project's list:
    /// some harnesses never name their terminal, and others late.
    private func nameRows(_ listed: [Chat], in folder: String) async {
        for chat in terminals.chats where chat.folder == folder && chat.conversation == nil && SidebarWords.given(chat) == nil {
            await identify(chat)
            guard SidebarWords.given(chat) == nil, let session = chat.session,
                  let known = listed.first(where: { $0.harness == chat.tool && $0.id == session }) else { continue }
            chat.name(topic: known.title)
        }
    }
    /// Which conversation a chat was, from what its harness says as it quits. The words of a terminal prove nothing, so
    /// only one that the harness has among the folder's own is taken.
    private func learn(_ chat: OpenChat) {
        guard chat.conversation == nil, chat.session == nil, chat.mode != .update, ChatFarewell.harnesses.contains(chat.tool),
              let id = ChatFarewell.session(String(decoding: chat.view.getBufferAsData(), as: UTF8.self), harness: chat.tool) else { return }
        let folder = chat.folder, read = chatSource(for: chat.tool)
        Task { [weak chat] in
            guard await Histories.reading({ read(folder) })?.contains(where: { $0.id == id }) == true else { return }
            chat?.learned(session: id)
        }
    }
    /// The open chat that runs an earlier conversation at this moment, which can't be opened a second time.
    func runs(_ chat: Chat) -> OpenChat? { terminals.runs(chat.id, tool: chat.harness) }
    /// The chat in the sidebar that is on this conversation, whether anything of it runs or not.
    func opened(_ chat: Chat) -> OpenChat? {
        runs(chat) ?? terminals.chats.first { $0.mode != .update && $0.tool == chat.harness && $0.conversationID?.lowercased() == chat.id.lowercased() }
    }
    /// The chat the list has chosen as it opens: the newest one that does not run already.
    private var offered: String { (chatOptions.first { runs($0) == nil } ?? chatOptions.first)?.key ?? "" }
    /// A list's times as a row can say them: none later than a second before now. Copilot CLI and Oh My Pi write their
    /// files as a chat ends, just before the list is read again, and a time a moment ahead of the clock a row is drawn
    /// by read "in 0s" (QA round 5, R10). Applied to a sorted list, it keeps its order.
    nonisolated static func past(_ chats: [Chat], now: Date) -> [Chat] {
        let latest = Date(timeIntervalSince1970: (now.timeIntervalSince1970 - 1).rounded(.down))
        return chats.map { chat in
            guard chat.time > latest else { return chat }
            var shown = chat
            shown.time = latest
            return shown
        }
    }
    /// Several harnesses' chats in one list: the newest first, the same order each time for chats of the same moment.
    nonisolated static func newestFirst(_ chats: [Chat]) -> [Chat] {
        Array(chats.sorted { $0.time != $1.time ? $0.time > $1.time : $0.key < $1.key }.prefix(chatLimit))
    }
    /// Reads which of Claude Code's settings files send a chat elsewhere than oMLX, for the selected project or, with
    /// none, for any. Only names of variables come back. The files are read again only when they have changed, and
    /// this is asked when the app starts or comes to the front, when another project or harness is chosen, and before
    /// a Claude Code chat starts: never in a loop. A project that uses another harness has nothing to read.
    func readClaudeSettings() {
        if firstSteps.open { readStepsSettings() }
        settingsReading?.cancel()
        let target = path, scan = services.claudeSettings
        guard tool == Harness.standard else {
            if !claudeOverrides.isEmpty { claudeOverrides = [] }
            return
        }
        settingsReading = Task { [weak self] in
            let found = await Task.detached(priority: .utility) { scan(target.isEmpty ? nil : target) }.value
            guard let self, !Task.isCancelled, self.path == target, self.tool == Harness.standard else { return }
            if self.claudeOverrides != found { self.claudeOverrides = found }
        }
    }
    /// Shows one of Claude Code's settings files in the Finder, from a warning about it.
    func revealClaudeSettings(_ item: ClaudeOverride) {
        let url = URL(fileURLWithPath: item.file)
        guard fm.fileExists(atPath: url.path) else { say("That settings file is not there any more."); readClaudeSettings(); return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    /// Opens one of Claude Code's settings files in the app that opens JSON files, for the person to change.
    func openClaudeSettings(_ item: ClaudeOverride) {
        let url = URL(fileURLWithPath: item.file)
        guard fm.fileExists(atPath: url.path) else { say("That settings file is not there any more."); readClaudeSettings(); return }
        if !NSWorkspace.shared.open(url) { say("Could not open \(shortened(item.file)).") }
    }
    /// The bar over a chat that warned about Claude Code's settings is put away. It does not come back for that chat.
    func dismissStartWarning(_ id: OpenChat.ID) { startWarnings[id] = nil }
    /// The branch comes from two small files and shows at once. The count needs git and follows when it is ready.
    func inspect() {
        inspecting?.cancel()
        let target = path, services = services
        repository = repositories[target]
        guard !target.isEmpty else { return }
        inspecting = Task { [weak self] in
            var found = await Task.detached(priority: .userInitiated) { services.repository(target) }.value
            guard let self, !Task.isCancelled, self.path == target else { return }
            // The last count stands while git looks again, unless the branch is another one now.
            if found?.branch == self.repository?.branch { found?.changes = self.repository?.changes }
            self.keep(found, for: target)
            guard found != nil else { return }
            let count = await services.changes(target)
            guard !Task.isCancelled, self.path == target else { return }
            found?.changes = count
            self.keep(found, for: target)
        }
    }
    /// The app itself has changed files or a repository: Commit, Merge Back, Undo, Redo, or a file taken back in Review. No
    /// count from before is true any more. The folder of the chat that shows and the chosen project's are read again at once,
    /// the others as they are shown.
    func filesMoved() {
        places.forget()
        for folder in repositories.keys where repositories[folder]?.changes != nil { repositories[folder]?.changes = nil }
        places.again()
        inspect()
        if let chat = terminals.shown { lookAtGit([chat]) }
    }
    /// A turn has ended, of any chat, and may have changed its folder. The chat that shows reads its own again by itself
    /// (`placeKey`), but not when it was another one's turn.
    private func folderWorkedIn(_ chat: OpenChat) {
        guard let shown = terminals.shown, shown !== chat else { return }
        if shown.folder == chat.folder { places.again() } else { places.forget(chat.folder) }
    }
    private func keep(_ found: Repository?, for target: String) {
        repositories[target] = found
        if repository != found { repository = found }
    }
    /// oMLX writes to its usage history every few seconds, so it is read away from the main thread.
    private func measure() {
        guard measuring == nil else { return }
        let source = services.speeds, engine = engine
        measuring = Task {
            let found = await Task.detached { source(engine) }.value
            measuring = nil
            if speeds != found { speeds = found }
        }
    }
    func speed(_ model: Model) -> Speed? {
        speeds[model.id] ?? (model.alias.isEmpty ? nil : speeds[model.alias])
    }
    /// Looks up what the shown chat's newest reply says, and how fast oMLX has been in the last hours.
    /// Nothing is read while no running chat shows the line. The reading happens away from the main thread.
    func observe() async {
        // In the Chat view the engine says the facts: its program on pipes keeps no records of its own to read here.
        guard statusBar, attended, statusItems.contains(where: { !$0.load }), !observing, let chat = terminals.shown,
              !chat.over, chat.mode != .update, chat.conversation == nil, let leader = chat.process else { return }
        observing = true
        defer { observing = false }
        let services = services, id = chat.id, tool = chat.tool, place = sole(chat), opened = chat.session, engine = engine
        // Claude Code lists its running sessions with their transcripts. Of the others that keep
        // records, the conversation is found first and then looked up: the one the harness writes
        // now, and until it has written, the one the chat was opened with. The rest show what oMLX measures.
        let found: ChatFacts? = !chat.harness.reportsSession ? nil : await Task.detached {
            if tool == Harness.standard { return services.session(leader) }
            return (services.identify(leader, tool, place) ?? opened).map { services.figures(tool, $0) ?? ChatFacts() }
        }.value
        // The chat may have been closed or started again while the files were read.
        guard terminals.chats.contains(where: { $0.id == id }), chat.process == leader else { return }
        let changed = chatFacts[id] != found
        if changed { chatFacts[id] = found }
        // The row says so as well when the context is almost full. See `StatusItem.almostFull`. The model's window is
        // kept with the chat, for its hooks' counts while it is not shown; the window's list is of the chat's engine.
        if (chat.engine ?? engine).identity == engine.identity,
           let window = StatusItem.model(launched: chat.model, facts: found, catalog: catalog)?.limit { chat.limit = window }
        // A new reply, which a harness whose hooks are not trusted says nothing of.
        if changed { measureContext(chat) }
        let crowded = StatusItem.crowded(tokens: StatusItem.tokens(facts: found, usage: chat.usage), limit: chat.limit)
        if chat.crowded != crowded { chat.crowded = crowded }
        // A reply just ended, so oMLX has new numbers. Otherwise they are read now and then.
        observed += 1
        guard changed || observed % 5 == 1 else { return }
        let speeds = await Task.detached { services.recent(engine) }.value
        if recent != speeds { recent = speeds }
    }
    /// Reads again what fills a chat's context, after news that may have changed it: a request's count from its hooks
    /// or Claude Code's status line, a turn's end, a new reply. Only what the harness wrote since the last read is read,
    /// away from the main thread, and news that comes while it is read has it read once more after.
    func measureContext(_ chat: OpenChat) {
        guard !chat.over, chat.mode != .update else { return }
        guard measures(chat) else {
            // Another harness's records are read only while somebody looks at what fills the context.
            guard contextOpen == chat.id, chat.conversation == nil, let session = chat.session else { return }
            // They are read whole each time, so not again for every count while the chat works. What was read stands for the
            // shares meanwhile, and the total is always the newest.
            let since = contextReadAt.map { $0.duration(to: .now) } ?? contextPause
            guard since >= contextPause else {
                if contextLater == nil {
                    contextLater = Task { [weak self] in
                        try? await Task.sleep(for: (self?.contextPause ?? .zero) - since)
                        guard !Task.isCancelled, let self else { return }
                        contextLater = nil
                        measureContext(chat)
                    }
                }
                return
            }
            contextReadAt = .now
            let services = services, tool = chat.tool, folder = chat.folder
            return readContext(chat) { services.weight(tool, folder, session) } then: { state, found in
                if state.contextOpen == chat.id, state.contextWeights[chat.id] != found { state.contextWeights[chat.id] = found }
            }
        }
        // In the Chat view the harness's engine says the total and the window itself. Claude Code says what fills them
        // as well when it is asked, between turns; Codex's rollout has it, as for its terminal.
        if chat.conversation != nil {
            if countsContext(chat) { return }
            let found = chatModeTotal(chat)
            if chatContext[chat.id]?.total != found?.total || chatContext[chat.id]?.window != found?.window { chatContext[chat.id] = found }
            markCrowded(chat)
            if chat.tool == "codex", let session = chat.conversation?.session {
                let services = services, window = listedWindow(chat) ?? chat.limit
                readContext(chat) { services.rollout(session, window) } then: { state, found in
                    if state.rolloutContext[chat.id] != found { state.rolloutContext[chat.id] = found }
                }
            }
            return
        }
        guard let leader = chat.process else { return }
        let id = chat.id
        guard measuringContext.insert(id).inserted else { contextAgain.insert(id); return }
        // The window is the status bar's: a chat back from the Chat view keeps the one its harness said until it is looked at.
        let services = services, tool = chat.tool, place = sole(chat), opened = chat.session, window = listedWindow(chat) ?? chat.limit
        Task {
            // Codex's conversation is the one it writes now, and until it has written, the one the chat was opened with.
            let found = await Histories.reading {
                services.context(tool, leader, tool == Harness.standard ? nil : services.identify(leader, tool, place) ?? opened, window)
            }
            measuringContext.remove(id)
            let again = contextAgain.remove(id) != nil
            // The chat may have been closed or started again while the files were read.
            guard terminals.chats.contains(where: { $0.id == id }), chat.process == leader else { return }
            // Claude Code's room for compacting, which its files do not say.
            if let found, case let report = found.map({ tool == "claude" ? compacted($0) : $0 }), chatContext[id] != report {
                chatContext[id] = report
            }
            if again { measureContext(chat) }
        }
    }
    /// Reads something of a chat's context away from the main thread, one read of a chat at a time: news that comes while it
    /// is read has it read once more after.
    private func readContext<Found: Sendable>(_ chat: OpenChat, _ read: @escaping @Sendable () -> Found?,
                                              then keep: @escaping @MainActor (PickerState, Found?) -> Void) {
        let id = chat.id
        guard measuringContext.insert(id).inserted else { contextAgain.insert(id); return }
        Task {
            let found = await Histories.reading(read) ?? nil
            measuringContext.remove(id)
            let again = contextAgain.remove(id) != nil
            // The chat may have been closed while it was read.
            guard terminals.chats.contains(where: { $0.id == id }) else { return }
            keep(self, found)
            if again { measureContext(chat) }
        }
    }
    /// Asks oMLX how fast its models are right now, for the line under the shown chat. Nothing is
    /// asked while no running chat shows the line with a speed on it where it can be seen, and what was
    /// known then is dropped: it is old at once.
    func follow(at now: Date = Date()) async {
        let seen = statusBar && attended && onScreen
        // In the Chat view the app counts too, from what comes: for an engine that doesn't say how fast a model writes.
        if seen, statusItems.contains(.speed), let meter = terminals.shown?.conversation?.meter {
            meter.look(at: now)
            let unsaid = meter.counted?.now == true && paced(terminals.shown) == nil ? min(4, unsaid + 1) : 0
            if self.unsaid != unsaid { self.unsaid = unsaid }
        }
        guard seen, statusItems.contains(.speed) || statusItems.contains(.prefill),
              catalog.state == .ready, let chat = terminals.shown, !chat.over, chat.mode != .update else {
            if !pace.isEmpty { pace = [:] }
            return
        }
        guard !following else { return }
        // One that keeps saying nothing is asked rarely, however often the app looks at its own count.
        if silent >= 5, chat.conversation != nil, let pacedAt, 0 ..< 10 ~= now.timeIntervalSince(pacedAt) { return }
        pacedAt = now
        following = true
        defer { following = false }
        let asked = engine
        let found = await services.pace(asked)
        guard asked.identity == engine.identity else { return }
        silent = found == nil ? silent + 1 : 0
        // oMLX's figures change a little with every answer. One that reads the same as before is not
        // handed on, or the line would be drawn again each second for nothing.
        if Pace.shown(pace) != Pace.shown(found ?? [:]) { pace = found ?? [:] }
    }
    /// The wait before oMLX is asked again: a second while a model works, since its speed changes
    /// that fast, and as soon as the shown chat says it is at work, so that the speed of a reply that
    /// has just begun shows soon. An oMLX that keeps saying nothing, as one from before it had this
    /// answer, is asked less often. Asking more often than every second would gain nothing: oMLX
    /// averages its speed over three seconds and counts a prompt in chunks of 2,048 tokens.
    var followEvery: Duration {
        let conversation = terminals.shown?.conversation
        if !pace.isEmpty || conversation?.turnBegan != nil { return .seconds(1) }
        // In the Chat view the app looks at its own count as well, which asks nobody (see `follow`).
        if silent >= 5, conversation == nil { return .seconds(10) }
        return terminals.shown?.activity == .working ? .seconds(1) : .seconds(2)
    }
    /// How fast the engine says that the chat's model writes now. Nil while it doesn't say.
    private func paced(_ chat: OpenChat?) -> Double? {
        guard let chat, (chat.engine ?? engine).identity == engine.identity else { return nil }
        return StatusItem.pace(launched: chat.model, facts: chat.conversation?.facts ?? chatFacts[chat.id], catalog: catalog, live: pace)
            .flatMap { $0.generation > 0 ? $0.generation : nil }
    }
    /// How fast the shown chat's model writes by the app's own count, where its engine doesn't say it: at once for one that
    /// never does, and for one that does only once it has been silent for longer than it takes to begin.
    private func counted(_ chat: OpenChat) -> ChatTurnMeter.Counted? {
        guard let found = chat.conversation?.meter.counted else { return nil }
        return (chat.engine ?? engine).has(.livePace) && unsaid < 4 ? nil : found
    }
    /// Whether the chat has the bar under it. In the Chat view it stays once the program stopped: the next message starts
    /// it again, and the composer would otherwise move down, and up again with that message. An update run is no
    /// conversation, and no model answers in it.
    func statusBar(under chat: OpenChat) -> Bool {
        statusBar && chat.mode != .update && (!chat.over || chat.conversation != nil)
    }
    /// Whether the bar under the chat says this. What it says, the composer and the live line leave out.
    func statusBar(under chat: OpenChat, says kind: StatusItem.Kind) -> Bool { statusBar(under: chat) && statusItems.contains(kind) }
    /// The facts under a chat, as many and in the order chosen. Empty when the bar is turned off or not under the chat.
    func status(of chat: OpenChat) -> [StatusItem] {
        guard statusBar(under: chat) else { return [] }
        let kinds = statusItems
        // The model list and the speeds are the selected project's engine's: they say nothing of a chat on another one,
        // which keeps the window it had.
        let here = (chat.engine ?? engine).identity == engine.identity
        // In the Chat view the context is the one count and window that the context's popover and the strip over the
        // composer say as well (see `shownContext`). In the terminal the window is the engine's for the model, as ever.
        var window: Int?, usage = chat.usage, uncounted: StatusItem.Uncounted?
        if let conversation = chat.conversation {
            let shown = shownContext(chat)
            window = shown?.window
            if shown == nil { uncounted = openWindow(chat).map { StatusItem.Uncounted(window: $0, new: conversation.fresh) } }
            var counted = usage ?? HookUsage()
            counted.context = shown?.total ?? 0
            usage = counted
        } else if let told = chat.told { window = told } else if !here { window = chat.limit }
        var items = !kinds.contains(where: { !$0.load }) ? [] : StatusItem.line(
            launched: chat.model, facts: chat.conversation?.facts ?? chatFacts[chat.id],
            catalog: here ? catalog : Catalog(state: .checking, engine: chat.engine?.name ?? ""), live: here ? pace : [:],
            recent: here ? recent : [:], typical: here ? speeds : [:], usage: usage, window: window,
            newest: chat.conversation?.meter.newest, counted: counted(chat), uncounted: uncounted,
            server: server.flatMap { $0.engine == (chat.engine ?? engine).identity ? $0.bytes : nil })
        if kinds.contains(where: \.load) { items += StatusItem.load(load.load) }
        return StatusItem.arranged(items, as: kinds)
    }
    /// One request at a time. A second caller waits for the answer that is already on its way.
    func refresh() async {
        // Another engine's answer is not waited for: that one may be slow, or gone.
        let asked = engine
        if let retrieval, retrieval.engine == asked.identity { return await retrieval.task.value }
        retrievals &+= 1
        let turn = retrievals
        // The task clears its own slot, so that whoever waited for it and asks again gets a new answer.
        let task = Task {
            let answer = await fetch(asked, tool)
            // An answer from the engine of a project that is no longer selected says nothing of this one's.
            guard turn == retrievals else { return }
            retrieval = nil
            if asked.identity == engine.identity { apply(answer) }
            // Asked after the chat's request went unanswered, it says how the engine is now.
            if let doubt, doubt.engine == asked.identity, turn > doubt.asked, answer.state != .timeout { self.doubt = nil }
        }
        retrieval = (asked.identity, task)
        await task.value
    }
    /// An answer that was asked for after this call. One already on its way may predate the change it should show.
    private func renew() async {
        await retrieval?.task.value
        await refresh()
    }
    /// Which of an engine's models run elsewhere, and where, for the network's rules.
    private func noteHosts(_ list: Catalog, of engine: String) {
        if list.state == .ready { modelHosts[engine] = Dictionary(list.models.map { ($0.id, $0.remote ?? "") }) { first, _ in first } }
    }
    func apply(_ result: Catalog) {
        // A timeout says the server is there and busy, so what it last reported still stands.
        if result.state == .timeout && [.ready, .loading].contains(catalog.state) {
            misses += 1
            // Until the window calls it not responding, the watch over running chats takes it as an answer.
            watch.hear(unresponsive ? .timeout : catalog.state, from: engine.identity)
            return
        }
        watch.hear(result.state, from: engine.identity)
        misses = 0
        if result.state == .ready {
            starting = false
            if notice == catalog.message { notice = "" }
        }
        // A server that was down when its address was saved is known by that address alone until it is looked at.
        if [.ready, .empty].contains(result.state) { examineEndpointIfNeeded() }
        // The answer may be for the harness of a project that was selected when it was asked for.
        catalog = result.adapted(to: tool)
        weighFirstModel()
        noteHosts(result, of: engine.identity)
        for model in result.models where model.loading {
            loadStarts[model.id] = model.since ?? loadStarts[model.id] ?? Date()
        }
        loadStarts = loadStarts.filter { transitions[$0.key] == .loading || result.model($0.key)?.loading == true }
        if let dropped = pendingPath, dropped == path, result.state == .ready {
            let draft = pendingDraft
            pendingPath = nil
            pendingDraft = nil
            if draft == nil { launch("new") } else {
                // The page's chat may have been made again for the model that is known now, and has the words then.
                settleDraft()
                if let draft = self.draft { begin(draft) }
            }
        }
        if screen == .models && !options.contains(where: { $0.id == highlightedModel && !$0.blocked }) {
            highlightedModel = options.first(where: { !$0.blocked })?.id ?? ""
        }
    }
    func show(_ next: Screen) {
        if next != .projects, next != .later, selected == nil { chooseFolder(); return }
        touched &+= 1
        notice = ""
        searching = false
        modelSearching = false
        modelSearch = ""
        chatSearching = false
        chatSearch = ""
        requestedMode = nil
        requestedChat = nil
        requestedTool = nil
        requestedReplacing = nil
        requestedWritten = false
        pendingPath = nil
        // What the First Steps ask is theirs.
        if unloadRequest?.asker != .steps { cancelUnload() }
        screen = next
        if next == .options { optionsDraft = optionsText }
        if next == .worktree {
            worktreeDraft = branchToCome ?? Git.suggestion()
            planWorktree()
        }
        if next == .chats { shelf.open(self); highlightedChat = offered }
        if next == .later { laterOpened() }
        if next == .models {
            if let chosen, !chosen.blocked { highlightedModel = chosen.id }
            else { highlightedModel = options.first(where: { !$0.blocked })?.id ?? "" }
        }
    }
    func select(_ project: Project) {
        if screen != .projects { show(.projects) }
        terminals.show(nil)
        laterShown = nil
        touched &+= 1
        let again = path == project.path
        path = project.path
        // The project that is already selected: nothing calls on `path` to look again, and a chat may have changed
        // its files or saved a conversation since.
        if again { loadChats(); inspect() }
        notice = ""
        pendingPath = nil
        searching = false
    }
    func choose(_ path: String, launch: Bool = false) {
        guard folder(path) else { notice = LauncherError.missing.rawValue; return }
        guard printable(path) else { notice = LauncherError.unlistable.rawValue; return }
        stage([path], launch: launch)
    }
    /// Items dropped on the window or the app icon. Every folder is listed and the first is selected.
    /// `aside`: nobody at this window asked for it, so a running chat that is shown stays where it is.
    @discardableResult
    func open(_ urls: [URL], launch: Bool = false, aside: Bool = false) -> Bool {
        var paths: [String] = []
        for path in urls.compactMap(projectFolder) where !paths.contains(path) { paths.append(path) }
        if paths.isEmpty {
            // A link from a browser is not a project. A file that is gone deserves a word,
            // and so does a folder that is there and has a name the lists cannot hold.
            if urls.contains(where: { itemFolder($0) != nil }) { notice = LauncherError.unlistable.rawValue }
            else if urls.contains(where: \.isFileURL) { notice = LauncherError.missing.rawValue }
            return false
        }
        // Several folders at once are a list to choose from, not a request to start them all.
        stage(paths, launch: launch && paths.count == 1, aside: aside)
        return true
    }
    private func stage(_ paths: [String], launch: Bool, aside: Bool = false) {
        if !aside || terminals.shown?.running != true {
            show(.projects)
            terminals.show(nil)
            laterShown = nil
        }
        search = ""
        // A folder that is new to the list goes to the top of the sidebar's projects. One that is there already stays.
        let fresh = paths.filter { item in !projects.contains { $0.path == item } }
        staged = paths.map { Project(path: $0) }
        reload()
        bringForward(fresh)
        // One without a chat was forgotten with the next folder, or as the app was quit.
        if !fresh.isEmpty { enqueue { [self] in try? await save { try $0.list(fresh) } } }
        path = paths[0]
        giveFirstModel(to: path)
        folderCameFromFirstSteps()
        if launch {
            // To start a chat is to say something: the page is there for that. A harness that takes no words begins at once.
            if takesWords { drafts.focus = path }
            else if catalog.state == .ready { self.launch("new") }
            else if [.loading,.checking].contains(catalog.state) { pendingPath = path }
        }
    }
    /// The first chat without a project begins: Chats is one from now on, as an opened folder is.
    private func beginChats() {
        let folder = path, harness = uses[folder], model = saved[folder], kind = engine.kind
        staged = [Project(path: folder)]
        reload()
        bringForward([folder])
        // What the app took for them by itself is kept from now on, as a choice on a page is.
        enqueue { [self] in
            do {
                try await save { store in
                    if let harness { try store.assign(folder, harness: harness) }
                    if let model { try store.assign(folder, model: model, engine: kind) }
                }
            } catch { notice = explain(error, "Could not save the harness and the model of these chats.") }
        }
        versionSoon()
    }
    /// The harness the app takes for the chats without a project before there is one. Nothing is written down.
    func take(first harness: String, for folder: String) {
        let other = harness != tool
        uses[folder] = harness
        guard other else { return }
        fit()
        loadChats()
        readClaudeSettings()
        versionSoon()
    }
    /// The page's chat waits for the engine, and begins with its first answer. Choosing another project, or opening a
    /// sheet, takes that back.
    func beginWhenReady(_ chat: OpenChat) {
        pendingPath = path
        pendingDraft = chat
    }
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose Project"
        panel.directoryURL = homeURL.appendingPathComponent("Sites")
        if panel.runModal() == .OK, let url = panel.url { choose(url.path) }
    }
    func setMode(_ next: Bool) {
        terminal = next
        enqueue { [self] in
            // Set again, because a reload may have read the old file while this was waiting.
            do { try await save { try $0.setTerminal(next) }; terminal = next; settingsNotice = "" }
            // Back to what the file says. What was shown before may be an earlier change that fails as well.
            catch { terminal = store.terminal; settingsNotice = explain(error, "Could not save your preference.") }
        }
    }
    func setChatPlace(_ next: ChatPlace) {
        let previous = chatPlace
        chatPlace = next
        enqueue { [self] in
            do { try await save { try $0.setChatPlace(next) }; chatPlace = next; settingsNotice = "" }
            catch { chatPlace = previous; settingsNotice = explain(error, "Could not save your preference.") }
        }
    }
    /// Settings › Chats › Open New Chats In.
    func setNewChats(_ next: ChatSurface) {
        let previous = newChats
        newChats = next
        enqueue { [self] in
            do { try await save { try $0.setNewChats(next) }; newChats = next; settingsNotice = "" }
            catch { newChats = previous; settingsNotice = explain(error, "Could not save your preference.") }
        }
    }
    /// The switches of the section Aster in Settings › Appearance, and Hide Aster in its own menu. At once, for every chat.
    func setAster(_ on: Bool) { setAster(\.aster, AsterSettings.shows, on) }
    func setAsterAgents(_ on: Bool) { setAster(\.asterAgents, AsterSettings.agents, on) }
    func setAsterMoves(_ on: Bool) { setAster(\.asterMoves, AsterSettings.moves, on) }
    private func setAster(_ choice: ReferenceWritableKeyPath<PickerState, Bool>, _ file: String, _ on: Bool) {
        let previous = self[keyPath: choice]
        guard on != previous else { return }
        self[keyPath: choice] = on
        asterSaves += 1
        enqueue { [self] in
            defer { asterSaves -= 1 }
            do { try await save { try $0.setAster(on, file) }; settingsNotice = "" }
            catch { self[keyPath: choice] = previous; settingsNotice = explain(error, "Could not save your preference.") }
        }
    }
    /// The tiles of Settings › Appearance › Reading. At once, for every chat.
    func setReading(_ next: ChatReading) {
        let previous = reading
        guard next != previous else { return }
        reading = next
        readingSaves += 1
        enqueue { [self] in
            defer { readingSaves -= 1 }
            do { try await save { try $0.setReading(next) }; settingsNotice = "" }
            catch { reading = previous; settingsNotice = explain(error, "Could not save your preference.") }
        }
    }
    /// The colours of Your Own. Drawn at once, and kept once no other has come for a moment, as the Mac's picker sends many a second. Quitting
    /// waits for it as for every save.
    func setReadingInks(_ next: ChatInks) {
        guard next != readingInks else { return }
        readingInks = next
        inksWaiting = next
        inkRest?.cancel()
        inkSaves += 1
        pending += 1
        inkRest = Task { [self] in
            defer { pending -= 1; inkSaves -= 1 }
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            keepWaitingInks()
        }
    }
    /// Now, and not in a moment: before another theme is chosen, so that a colour goes into the one it was chosen for.
    func keepWaitingInks() {
        guard let inks = inksWaiting else { return }
        inksWaiting = nil
        inkRest?.cancel()
        keepInks(inks)
    }
    private func keepInks(_ inks: ChatInks) {
        inkSaves += 1
        enqueue { [self] in
            let was = themes.inks
            do {
                try await save { try $0.keep(inks, where: was) }
                if was != nil { themes.inks = inks }
                settingsNotice = ""
            } catch {
                // Unless another has been chosen since, what is kept shows again.
                if readingInks == inks { readingInks = was ?? store.readingInks }
                settingsNotice = (error as? ThemeRefusal)?.words ?? explain(error, "Could not save your preference.")
            }
            inkSaves -= 1
            lookAtThemes()
        }
    }
    /// The four colours of a theme's file, for the versions that know no themes.
    func keepBeside(_ inks: ChatInks) {
        inkSaves += 1
        enqueue { [self] in
            defer { inkSaves -= 1 }
            try? await save { try $0.setReadingInks(inks) }
        }
    }
    /// Settings › Chats › Notice Stuck Chats. New chats with hooks get a key for the fingerprints of their tool calls
    /// only while it is on.
    func setNoticesStuck(_ next: Bool) {
        let previous = noticesStuck
        noticesStuck = next
        noticeStuck(next)
        enqueue { [self] in
            do { try await save { try $0.setNoticesStuck(next) }; noticesStuck = next; settingsNotice = "" }
            catch {
                noticesStuck = previous
                noticeStuck(previous)
                settingsNotice = explain(error, "Could not save your preference.")
            }
        }
    }
    /// Settings › Engine › Chats Take Turns, for one engine. Off, what waits goes at once.
    func setTakesTurns(_ engine: EngineKind, _ on: Bool) {
        let previous = turnless
        if on { turnless.remove(engine) } else { turnless.insert(engine) }
        guard turnless != previous else { return }
        terminals.turns.look()
        let next = turnless
        enqueue { [self] in
            do { try await save { try $0.setTurnless(next) }; turnless = next; settingsNotice = "" }
            catch { turnless = previous; settingsNotice = explain(error, "Could not save your preference.") }
        }
    }
    /// Settings › Chats › Keep Copies for Undo. Off, no more are made; the ones there are stay until they are too old, or
    /// Delete Copies….
    func setUndoKept(_ next: Bool) {
        let previous = undoKept
        undoKept = next
        undoKeeper?.keeps = next
        enqueue { [self] in
            do { try await save { try $0.setUndoKept(next) }; undoKept = next; settingsNotice = "" }
            catch {
                undoKept = previous
                undoKeeper?.keeps = previous
                settingsNotice = explain(error, "Could not save your preference.")
            }
        }
    }
    func measureUndo() async { undoSize = await undoKeeper?.size() }
    /// Delete Copies…, once confirmed.
    func deleteUndoCopies() {
        Task { await undoKeeper?.deleteAll(); await measureUndo() }
    }
    private func noticeStuck(_ on: Bool) {
        terminals.setNoticesStuck(on)
        HookWiring.setSteps(on)
    }
    func setNotifications(_ next: Bool) {
        let previous = notifications
        notifications = next
        terminals.setNotifies(next)
        enqueue { [self] in
            do { try await save { try $0.setNotifications(next) }; notifications = next; settingsNotice = "" }
            catch {
                notifications = previous
                terminals.setNotifies(previous)
                settingsNotice = explain(error, "Could not save your preference.")
            }
        }
    }
    /// Shows the chat that a notification was about. Nothing happens when it has been closed since.
    func showChat(_ id: OpenChat.ID) {
        if let chat = terminals.chats.first(where: { $0.id == id }) { show(chat, focus: true) }
    }
    /// Opens Settings at a pane, such as Status Bar from the bar's own menu.
    func openSettings(pane: SettingsPane, section: String? = nil) {
        settingsNavigation.show(pane, section: section)
        openSettings()
    }
    func dismissSettingsNotice() { settingsNotice = "" }
    func noteInSettings(_ words: String) { settingsNotice = words }
    /// Settings › About › Settings Folder › Show in Finder. The folder is made if nothing has been saved in it yet.
    func revealSettingsFolder() {
        let dir = store.dir
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !NSWorkspace.shared.open(dir) { settingsNotice = "Could not open the settings folder in Finder." }
    }
    /// Settings › About › Reset to Defaults: every choice of the Settings window back to how it is at first. Each
    /// goes through its own setter, as a click does, so that the window, the chats, the menu bar and the files
    /// follow. Projects, pins, recent chats, models, each project's engine, harness and launch options, allowed sites
    /// and open chats are not chosen in Settings, and stay as they are. So does the custom endpoint: an address and
    /// a key are not preferences, and typing them again would be the only way back.
    func resetSettings() {
        setMode(false)
        setAppearance(.system)
        setMenuBar(true)
        shortcut.clear()
        setChatPlace(.window)
        setNewChats(.chat)
        setAster(true)
        setAsterAgents(true)
        setAsterMoves(true)
        setReading(.plain)
        resetTheme()
        // Set again when it is on already, it would write over the record of the open chats.
        if !restoresChats { setRestoresChats(true) }
        setNotifications(true)
        setNoticesStuck(true)
        // The question may come again. What Keep Chats wrote is Claude Code's, and stays.
        letClaudeChatsGo(false)
        setUndoKept(true)
        setFontFamily(TerminalFont.system)
        setFontSize(TerminalFont.standard)
        forgetDefaultHarness()
        setDefaultEngine(.standard)
        for engine in EngineKind.allCases { setTakesTurns(engine, true) }
        // As at the first start: a Mac with Ollama alone is back on Ollama.
        Task { await settled(); await goByWhatIsThere() }
        setUpdateChecks(true)
        // The app's own updates go back to Stable. Whether GitHub is asked at all stays as chosen: a reset starts no request.
        setUpdateChannel(.stable)
        setBenchmarkKeeping(.week)
        setStatusBar(true)
        setStatusItems(StatusItem.Kind.standard)
        // The sites that were allowed are not a choice of the pane's switches. They stay.
        let standard = BrowserPolicy()
        var policy = browsers.policy
        policy.enabled = standard.enabled
        policy.scripts = standard.scripts
        policy.unasked = standard.unasked
        policy.devServers = standard.devServers
        policy.askBeforeTakeOver = standard.askBeforeTakeOver
        policy.anySite = standard.anySite
        if policy != browsers.policy { browsers.update(policy) }
        setNetworkPolicy(NetworkPolicy(), saysNewChats: true)
        endSearch()
    }
    /// Settings › Chats, its Network section: what is watched and kept, and how new chats start.
    /// `saysNewChats`: Block Internet in New Chats is what was switched. While nobody can say how it was, it shows as on, and
    /// off is a word on it although the file has it off already.
    func setNetworkPolicy(_ next: NetworkPolicy, saysNewChats: Bool = false) {
        let previous = network.policy, said = saysNewChats || next.blockNewChats != previous.blockNewChats
        guard next != previous || said && network.newChatsUntold else { return }
        network.policy = next
        do { try next.save(to: store); settingsNotice = "" }
        catch { network.policy = previous; settingsNotice = explain(error, "Could not save your preference."); return }
        guard said else { return }
        network.newChatsUntold = false
        networks.holdNewChats(next.blockNewChats)
    }
    /// Clear… beside Settings › Chats › Keep Network History, once confirmed: every chat's connections on disk go.
    func clearNetworkHistory() {
        if let history = network.history { history.clear() } else { NetworkHistory.remove() }
        settingsNotice = ""
    }
    func setAppearance(_ style: Appearance) {
        appearance = style
        UserDefaults.standard.set(style.rawValue, forKey: Appearance.key)
        onAppearanceChange?(style)
    }
    /// `trashed`: its folder went to the Trash, so there is nothing that putting it back in the list would bring back.
    func edit(_ project: Project, remove: Bool, trashed: Bool = false) {
        let index = projects.filter(\.pinned).firstIndex(of: project) ?? -1, asked = touched
        enqueue { [self] in
            do {
                try await save { try $0.edit(project.path, operation: remove ? "remove" : "toggle") }
                if remove {
                    staged.removeAll { $0.path == project.path }
                    if trashed { notice = "The folder of \(project.name) is in the Trash." } else {
                        (removed, hid) = ((project,index), nil)
                        notice = Self.removedNotice
                        offerUndo()
                    }
                } else if touched == asked { path = project.path; notice = "" }
                reload()
            } catch { notice = explain(error, "Could not update project history.") }
        }
    }
    private func offerUndo() {
        undoManager.removeAllActions(withTarget: self)
        undoManager.registerUndo(withTarget: self) { $0.undo() }
        undoManager.setActionName("Remove from History")
    }
    /// A chat was hidden: that is what Undo takes back now.
    func noteHidden(_ chat: HiddenChat) {
        (removed, hid) = (nil, chat)
        offerUndo()
        undoManager.setActionName("Hide Chat")
    }
    /// U, the Undo link and Edit > Undo all end here.
    func undo() {
        if let hid { return showAgain(hid.chat) }
        let asked = touched
        enqueue { [self] in
            // Read in its turn, not when it was asked for: the removal to undo may only just have landed.
            guard let (project,index) = removed else { return }
            do {
                try await save { try $0.edit(project.path, operation: "restore", restore: (project.time,index)) }
                removed = nil
                undoManager.removeAllActions(withTarget: self)
                notice = ""
                // The Undo link is also shown in a sheet, and a sheet belongs to the project it was opened for.
                if screen == .projects && touched == asked { path = project.path }
                reload()
            } catch {
                // Edit > Undo has used up its entry, and the project is still gone.
                offerUndo()
                notice = explain(error, "Could not restore project.")
            }
        }
    }
    /// The model list says which models the selected project's harness takes. Another project, or
    /// another harness for this one, reads the same answer from oMLX again.
    private func fit() {
        guard catalog.tool != tool else { return }
        catalog = catalog.adapted(to: tool)
    }
    /// Takes the engine of the selected project, or of new projects while none is. Another engine's models,
    /// harnesses and figures say nothing of this one's, so they go, and the new engine is asked at once.
    private func adoptEngine(refreshing: Bool = true) {
        defer { askAboutEndpoint() }
        let next = engines(store.engine(for: path), store)
        guard next.identity != engine.identity else { return }
        leaveChanges(on: engine)
        // The First Steps may be on that one still, and what was heard of it holds for them.
        if firstSteps.open {
            if catalog.state != .checking { lists[engine.identity] = catalog }
            if listed != nil || absent { firstSteps.looked[engine.identity] = FirstStepsDesk.Looked(listed: listed, absent: absent) }
            readSteps()
        }
        engine = next
        catalog = Catalog(state: .checking, engine: next.name)
        // What the window counted against the engine before says nothing of this one.
        misses = 0
        saved = store.savedModels(next.kind) ?? [:]
        fallback = next.kind == .omlx ? store.config["MODEL"] ?? "" : ""
        listed = nil
        absent = false
        pace = [:]
        speeds = [:]
        recent = [:]
        transitions = [:]
        guard refreshing, began else { return }
        Task {
            await refresh()
            await survey()
        }
    }
    /// The engine may be installed while the window is open, as the first start suggests. Once its tool is
    /// there it is asked what it finds, without a reload.
    func noticeInstall() async {
        guard absent, attended else { return }
        if services.present(engine) { return await survey() }
        // Ollama may be the one that was installed instead.
        guard engine.kind == .omlx, !ollamaThere, lookingForOllama == nil, services.present(engines(.ollama, store)) else { return }
        ollamaThere = true
        await goByWhatIsThere()
    }
    /// Asks the engine which harnesses it finds. What is installed depends on the `PATH`, and a chat gets
    /// its `PATH` from the account's shell, so that shell is what asks.
    func survey() async {
        // Asked again meanwhile, for another engine or after an install: the one that runs goes round once more.
        guard !surveying else { surveyAgain = true; return }
        surveying = true
        defer { surveying = false }
        repeat {
            surveyAgain = false
            await surveyOnce()
        } while surveyAgain
    }
    private func surveyOnce() async {
        let asked = engine, (found, gone) = await harnesses(of: asked)
        guard asked.identity == engine.identity else { return }
        if listed != found { listed = found }
        if absent != gone { absent = gone }
        // The window knows it by itself again.
        firstSteps.looked[asked.identity] = nil
        goByWhatIsInstalled()
        if let asked = installRequest, installAsker != .steps, harness(asked.id).installed { installRequest = nil }
    }
    /// The harnesses an engine finds, and whether it is not on this Mac at all.
    func harnesses(of asked: any Engine) async -> (listed: [Harness]?, absent: Bool) {
        let command = [setup.shell.path] + setup.shell.arguments(asked.runner + ["launch", "list"])
        var values = ChatEnvironment.make(setup.environment, version: setup.release)
        values["SHELLSTAR_EMBEDDED"] = nil
        // omlx-cli ends in python -m, which would take modules from the folder it is asked in: the home folder here.
        if asked.kind == .omlx { values["PYTHONSAFEPATH"] = "1" }
        var found = await services.harnesses(command, values)
        // On oMLX the app's helper lists the harnesses that oMLX has no integration for, which it starts itself. Only
        // once oMLX has answered: a list says that oMLX is there.
        if asked.kind == .omlx, let first = found,
           let more = await services.harnesses([setup.shell.path] + setup.shell.arguments([Engines.helper, "--run", "omlx", "launch", "list"]), values) {
            found = first + more.filter { item in !first.contains { $0.id == item.id } }
        }
        // oMLX's tool lists the harnesses, so a list says it is there. The helper lists them for any other engine.
        return (found, !services.present(asked) && (found == nil || asked.kind != .omlx))
    }
    /// Makes a harness a project's, as choosing it on the project's page does: the Harness Benchmark's "Use <harness> for <project>".
    func useHarness(_ id: String, for folder: String) {
        if folder == path { pickHarness(id); return }
        guard projects.contains(where: { $0.path == folder }), Harness.valid(id), harness(in: folder).id != id else { return }
        let choice = harness(id)
        guard choice.unavailable.isEmpty, choice.installed else { return }
        enqueue { [self] in
            do {
                try await save { try $0.assign(folder, harness: id) }
                uses[folder] = id
            } catch { notice = explain(error, "Could not save this harness.") }
        }
    }

    func pickHarness(_ id: String) { page.pickHarness(id) }
    func pickHarness(_ id: String, for place: ChoicePlace) {
        let target = place.folder
        guard Harness.valid(id), id != place.tool || unmade(target) && uses[target] == nil else { return }
        let choice = place.harness(id)
        guard choice.unavailable.isEmpty else { say(choice.unavailable); return }
        guard choice.installed else { installRequest = choice; return }
        if place.asker == .steps { firstSteps.chose.harness = id }
        enqueue { [self] in
            do {
                try await save { try $0.assign(target, harness: id) }
                uses[target] = id
                if place.asker == .steps { say("") }
                guard path == target else { return readStepsSettings() }
                fit()
                loadChats()
                readClaudeSettings()
                versionSoon()
                if notice.hasSuffix(Self.unfit) { notice = "" }
            } catch { say(explain(error, "Could not save this harness.")) }
        }
    }
    // MARK: Engines

    /// The engine choices and the custom endpoint, as the settings folder and the Keychain have them.
    func readEngines() {
        defaultEngine = store.engine
        engineChoices = store.engines()
        let endpoint = EndpointSettings.read(store)
        if endpoint != self.endpoint { self.endpoint = endpoint }
        askAboutEndpoint()
        readEndpointKey()
        if !ollamaThere && lookingForOllama == nil {
            let ollama = engines(.ollama, store), find = services.ollama
            lookingForOllama = Task { [weak self] in
                let there = await find(ollama)
                guard let self else { return }
                if there { ollamaThere = true }
                lookingForOllama = nil
                if there { await goByWhatIsThere() }
            }
        }
    }
    /// The project on show runs on an endpoint outside this Mac that the person hasn't agreed to, as far as the app itself knows: its
    /// address was written into the settings, or an earlier version kept the yes there. Nothing is asked of it before they do.
    private func askAboutEndpoint() { askAboutEndpoint(of: engine) }
    func askAboutEndpoint(of target: any Engine) {
        guard let endpoint, endpoint.address != nil, !endpoint.allowed, target.kind == .endpoint else { return }
        // Nobody can say yet, as with a locked Keychain: it is no yes and no question.
        if EndpointYes.waiting {
            guard !yesAwaited else { return }
            yesAwaited = true
            Task { [weak self] in
                await EndpointYes.answered()
                guard let self else { return }
                yesAwaited = false
                readEngines()
                adoptEngine()
                if firstSteps.open { steps.asks { askAboutEndpoint(of: steps.engine) } }
            }
            return
        }
        guard outsideRequest == nil, endpointQuestion == nil, outsideAsked.insert(endpoint.origin).inserted else { return }
        outsideRequest = OutsideRequest(what: .endpoint(endpoint), host: endpoint.host, asker: asker)
    }
    /// The endpoint in the settings is outside this Mac, and the person hasn't agreed to it: nothing is sent there.
    var endpointUnsaid: Bool { endpoint.map { $0.address != nil && !$0.allowed } ?? false }
    /// The same of the one a chat runs on.
    func endpointUnsaid(of chat: OpenChat) -> Bool {
        guard endpointUnsaid, let own = (chat.engine ?? engine) as? EndpointEngine else { return false }
        return own.settings.origin == endpoint?.origin
    }
    /// Allow…: asks, also after a no.
    func askEndpoint(settings: Bool = false) {
        guard endpointUnsaid, let endpoint, outsideRequest == nil else { return }
        outsideRequest = OutsideRequest(what: .endpoint(endpoint), host: endpoint.host, asker: settings ? .settings : asker)
    }
    /// The question is on screen.
    var asksOutside: Bool { outsideRequest.map { $0.asker != .main || screen == .projects } ?? false }
    /// Escape and Command-period are the question's Cancel, whichever window has the keyboard. What the key repeats while it is held is
    /// for nobody else: Escape would stop a reply behind it.
    func cancelsOutside(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53 || event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "." else { outsideHeld = false; return false }
        if event.isARepeat { return outsideHeld }
        outsideHeld = asksOutside
        if outsideHeld { outsideRequest = nil }
        return outsideHeld
    }
    func confirmOutside(_ request: OutsideRequest) {
        let next = outsideNext
        outsideNo = nil
        outsideRequest = nil
        switch request.what {
        case .endpoint(var settings):
            settings.confirmed = settings.origin
            EndpointYes.say(settings.origin)
            // Saved as it was asked about, whatever the file says by now.
            examine(settings)
        case .goesOn: next?()
        case .move(let id, let model, let kind):
            guard let chat = terminals.chats.first(where: { $0.id == id }) else { return }
            let target = engine(kind, under: chat), same = outsideHost(of: target, model: model) == request.host
            Task { if let problem = await move(chat, to: model, on: target, agreed: same) { chat.conversation?.refuse(problem) } }
        }
    }
    /// Where a model on an engine runs, when that is not this Mac: the engine's own computer, or the cloud behind it.
    func outsideHost(of engine: any Engine, model: String) -> String? {
        if NetEngine.outside(engine) != nil { return NetEngine.of(engine)?.host }
        return modelHost([model], on: engine)
    }
    /// What is known of the endpoint's key, at once. When the Keychain is only now asked, its answer comes in later: until
    /// then the engine asks its server without one, as a server that needs none answers all the same.
    private func readEndpointKey() {
        let account = endpoint?.account ?? "", word = EndpointKeys.word(account)
        heard(word)
        guard word == .asking, keyAsked != account else { return }
        keyAsked = account
        Task { [weak self] in
            _ = await EndpointKeys.answer(account)
            guard let self, keyAsked == account else { return }
            keyAsked = nil
            // The person may have typed one since.
            let word = EndpointKeys.word(account)
            guard (endpoint?.account ?? "") == account, word != .asking else { return }
            heard(word)
            adoptEngine()
            if keyWanted, case .has = word { checkEndpoint() }
            keyWanted = false
        }
    }
    private func heard(_ word: EndpointKeyWord) {
        let said: EndpointKeyed = switch word {
        case .asking: .asking
        case .has: .saved
        case .none: .none
        case .refused: .refused
        }
        if endpointKey != said { endpointKey = said }
    }
    /// The person has the Keychain asked once more. By itself the app asks once in a run.
    func askForEndpointKey() {
        guard let endpoint else { return }
        EndpointKeys.again(endpoint.account)
        readEndpointKey()
    }
    /// A Mac that has Ollama and no oMLX runs its projects on Ollama, without being told to. Only while nobody has said
    /// otherwise: no engine is chosen, no model on oMLX, and no oMLX answers. It is kept as the Engine row keeps a choice,
    /// so the Terminal menu has it too.
    private func goByWhatIsThere() async {
        guard ollamaThere, defaultEngine == .omlx, store.choosesNoEngine else { return }
        let omlx = engines(.omlx, store)
        // Something else may listen at oMLX's port: an answer that is not oMLX's own says nothing of it.
        guard !services.present(omlx), [.offline, .invalid].contains(await services.health(omlx)),
              defaultEngine == .omlx, store.choosesNoEngine else { return }
        setDefaultEngine(.ollama)
    }
    /// The same for the harness new projects start with: Claude Code until one is chosen, or the first that is
    /// installed where Claude Code is not.
    private func goByWhatIsInstalled() {
        guard let listed, store.choosesNoHarness, !harness(fallbackTool).usable, let first = listed.first(where: \.usable) else { return }
        setDefaultHarness(first.id)
    }

    /// The engine the shown project runs on, chosen for it or that of new projects.
    var projectEngine: EngineKind { engineChoices[path] ?? defaultEngine }
    /// Settings › Engine › Default Engine: what projects run on until one is chosen for them. oMLX is written as no file.
    func setDefaultEngine(_ kind: EngineKind) {
        guard kind != defaultEngine else { return }
        let previous = defaultEngine
        defaultEngine = kind
        enqueue { [self] in
            do {
                try await save { try $0.setEngine(kind) }
                settingsNotice = ""
                // The shown project may be one that follows it.
                adoptEngine()
            } catch {
                defaultEngine = previous
                settingsNotice = explain(error, "Could not save the engine.")
            }
        }
    }
    /// The engine of the shown project alone. The models chosen on each engine stay that engine's, so a project
    /// that goes back finds its model again.
    func pickEngine(_ kind: EngineKind) { if selected != nil { pickEngine(kind, for: page) } }
    func pickEngine(_ kind: EngineKind, for place: ChoicePlace) {
        let target = place.folder
        guard kind != place.kind || engineChoices[target] == nil else { return }
        if place.asker == .steps { firstSteps.chose.engine = kind }
        enqueue { [self] in
            do {
                try await save { try $0.assign(target, engine: kind) }
                engineChoices[target] = kind
                guard path == target else { return }
                say("")
                adoptEngine()
            } catch { say(explain(error, "Could not save this engine.")) }
        }
    }
    /// Another engine for the shown project together with a model of it, in one step: the page is never left without a model in
    /// between. `id` is nil for an engine that lists none to choose.
    func take(_ kind: EngineKind, model id: String?) { page.take(kind, model: id) }
    func take(_ kind: EngineKind, model id: String?, for place: ChoicePlace) {
        // Before there is a project the choice is that of new projects too.
        if place.starts { setDefaultEngine(kind) }
        if place.asker == .steps { firstSteps.chose.engine = kind }
        let target = place.folder
        enqueue { [self] in
            do {
                try await save {
                    if let id { try $0.assign(target, model: id, engine: kind) }
                    try $0.assign(target, engine: kind)
                }
                engineChoices[target] = kind
                if place.asker == .steps, let id { firstSteps.saved[kind] = id }
                guard path == target else { return }
                say("")
                adoptEngine()
                if let id { start(id, on: engine, for: tool, asks: true) }
                // What it listed while it was looked at stands until it is asked again.
                if let known = lists[engine.identity], known.state == .ready { catalog = known.adapted(to: tool) }
            } catch { say(explain(error, "Could not save this engine.")) }
        }
    }
    /// The model a project had last on an engine, whichever it is on now.
    func last(on kind: EngineKind, in folder: String) -> String? {
        let id = store.savedModels(kind)?[folder] ?? (kind == .omlx ? store.config["MODEL"] : nil)
        return id?.isEmpty == false ? id : nil
    }
    /// The endpoint's address and key as typed in Settings. An empty address forgets the endpoint, but not its key,
    /// which stays with its address in the Keychain; an empty key keeps the one there is. An address on another
    /// computer is asked about first, and its key waits for the answer. False while the address waits for one, or
    /// when it is not an address.
    @discardableResult
    func setEndpoint(address text: String, key: String) -> Bool {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines), key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty {
            if endpoint?.loopback == false { EndpointYes.say(nil) }
            enqueue { [self] in
                do {
                    try await save { try $0.saveEndpoint(nil) }
                    endpoint = nil
                    readEndpointKey()
                    endpointFinding = ""
                    endpointHarnesses = []
                    settingsNotice = ""
                    adoptEngine()
                } catch { settingsNotice = explain(error, "Could not save the address.") }
            }
            return true
        }
        guard EndpointSettings.address(typed) != nil else {
            settingsNotice = "Type an address such as http://127.0.0.1:8080, with http or https, a host and a port."
            return false
        }
        guard key.isEmpty || printable(key) && !key.contains(" ") else {
            settingsNotice = "A key is one word of printable characters."
            return false
        }
        var next = EndpointSettings(url: typed)
        // Agreeing once is enough for a server, while it stays the endpoint's: the same scheme, host and port.
        if let endpoint, endpoint.origin == next.origin { next.confirmed = endpoint.confirmed }
        guard next.allowed else {
            endpointQuestion = next
            pendingKey = key
            return false
        }
        // The yes was for the one before.
        if next.loopback, endpoint?.loopback == false { EndpointYes.say(nil) }
        keep(key, for: next) { [weak self, next] in self?.examine(next) }
        return true
    }
    /// The yes to sending chats to another computer, over plain http too when the question said so. The key typed
    /// with the address is kept only now.
    func confirmEndpoint() {
        guard var next = endpointQuestion else { return }
        let key = pendingKey
        endpointQuestion = nil
        next.confirmed = next.origin
        EndpointYes.say(next.origin)
        keep(key, for: next) { [weak self, next] in self?.examine(next) }
    }
    /// A key typed for an address goes into the Keychain under it, and then it goes on. Nothing typed keeps what is there.
    private func keep(_ key: String, for settings: EndpointSettings, then next: @escaping @MainActor () -> Void) {
        guard !key.isEmpty else { return next() }
        hand(key, for: settings.account, then: next)
    }
    /// Has the Keychain take a key, or lose it when it is empty. macOS may ask the person first.
    private func hand(_ key: String, for account: String, then next: @escaping @MainActor () -> Void) {
        endpointKey = .asking
        settingsNotice = ""
        pending += 1
        Task { [weak self] in
            let kept = await EndpointKeys.keep(key, for: account)
            guard let self else { return }
            pending -= 1
            readEndpointKey()
            // Without it too: an address that was typed isn't lost with the key.
            next()
            if !kept { settingsNotice = "The Keychain did not \(key.isEmpty ? "remove" : "take") the key." }
        }
    }
    /// Looks at the endpoint again: which ways of asking it answers, and what kind of server it is.
    func checkEndpoint() {
        guard let endpoint else { return }
        var again = endpoint
        again.wires = []
        examine(again)
    }
    /// The endpoint in use, looked at now if it has not been: its address alone, typed into its file by hand or saved
    /// while the server did not answer. Until it is, the harnesses it would start are all refused, in the benchmark
    /// window too, which starts no chat to look at it. A server that still does not answer is left as it is.
    func examineEndpointIfNeeded() {
        guard let current = engine as? EndpointEngine, current.settings.wires.isEmpty, current.settings.allowed, !examining,
              current.settings != wayless else { return }
        examine(current.settings)
    }
    /// The endpoint whose server lists models and answers none of the ways. Only Check asks it again.
    @ObservationIgnored private var wayless: EndpointSettings?
    /// The endpoint's key, into the Keychain under the endpoint's address. Empty removes it.
    func setEndpointKey(_ key: String) {
        guard let endpoint else { return }
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard printable(key), !key.contains(" ") else { settingsNotice = "A key is one word of printable characters."; return }
        hand(key, for: endpoint.account) { [weak self] in self?.checkEndpoint() }
    }
    /// A key typed with an address that waits for the person's yes. It goes nowhere before that.
    @ObservationIgnored private var pendingKey = ""
    /// Asks the server what it is, then saves the address with what was found. An address that does not answer
    /// now is saved all the same, and looked at again when a chat starts.
    private func examine(_ next: EndpointSettings) {
        examining = true
        settingsNotice = ""
        enqueue { [self] in
            // A Keychain that is open answers at once. One that asks the person is not waited for: the server may need no key.
            let word = await EndpointKeys.answer(next.account, within: .seconds(1))
            var found = await EndpointEngine.examine(next, key: word.key)
            if found.state == .auth { found.trouble = word.trouble ?? "" }
            keyWanted = found.state == .auth && word == .asking
            var kept = next
            if found.state == .ready || found.state == .empty {
                kept.preset = found.preset
                kept.wires = found.wires.names
            }
            let saved = kept
            wayless = [.ready, .empty].contains(found.state) && saved.wires.isEmpty ? saved : nil
            do {
                try await save { try $0.saveEndpoint(saved) }
                endpoint = saved
                readEndpointKey()
                endpointFinding = EndpointEngine.finding(found)
                endpointHarnesses = EndpointEngine.harnesses(found)
            } catch { settingsNotice = explain(error, "Could not save the address.") }
            examining = false
            adoptEngine()
            // The chats that couldn't start there go on with it as it is now.
            guard saved.allowed, !saved.loopback else { return }
            for chat in terminals.chats {
                guard let own = chat.engine as? EndpointEngine, !own.settings.allowed, own.settings.origin == saved.origin else { continue }
                chat.renew(engine: engine.kind == .endpoint ? engine : engines(.endpoint, store))
            }
        }
    }

    /// The harness for every project that has none of its own. One that is not installed is not
    /// taken: the window says how it is installed instead.
    func setDefaultHarness(_ id: String) { setDefaultHarness(id, for: page) }
    func setDefaultHarness(_ id: String, for place: ChoicePlace) {
        guard Harness.valid(id), id != fallbackTool else { return }
        let choice = place.harness(id)
        guard choice.unavailable.isEmpty else { say(choice.unavailable); return }
        guard choice.installed else { installRequest = choice; return }
        let previous = fallbackTool
        fallbackTool = id
        enqueue { [self] in
            do {
                try await save { try $0.setTool(id) }
                settingsNotice = ""
                // The shown project may be one that follows it.
                fit()
                loadChats()
                readClaudeSettings()
                if notice.hasSuffix(Self.unfit) { notice = "" }
            } catch {
                fallbackTool = previous
                settingsNotice = explain(error, "Could not save this harness.")
                say(settingsNotice)
            }
        }
    }
    /// Without a choice of its own the default harness is `TOOL` from the config, or Claude Code. The file goes.
    private func forgetDefaultHarness() {
        enqueue { [self] in
            do {
                try await save { try $0.forgetTool() }
                settingsNotice = ""
                let next = store.tool
                guard next != fallbackTool else { return }
                fallbackTool = next
                // The shown project may be one that follows it.
                fit()
                loadChats()
                readClaudeSettings()
                if notice.hasSuffix(Self.unfit) { notice = "" }
            } catch {
                settingsNotice = explain(error, "Could not save your preference.")
            }
        }
    }
    // MARK: A chat in a worktree of its own

    private func planWorktree() {
        guard screen == .worktree, !path.isEmpty else { worktreePlan = nil; worktreeProblem = ""; return }
        do {
            worktreePlan = try services.plan(path, worktreeDraft)
            worktreeProblem = ""
        } catch {
            worktreePlan = nil
            worktreeProblem = (error as? WorktreePlan.Fault)?.text ?? "This worktree cannot be made."
        }
    }
    /// The name in the sheet is the branch's from now on: the worktree is made with the message.
    func nameWorktree() {
        guard screen == .worktree, selected != nil else { return }
        planWorktree()
        guard let plan = worktreePlan else { return }
        place = .new(name: plan.branch, spare: Git.suggestion())
        worktreeFault = ""
        show(.projects)
        drafts.focus = path
    }
    /// Makes the branch and its worktree, hands the new folder what this project has chosen, and begins the chat there. The
    /// folder is a project of its own from then on.
    func makeWorktree(_ plan: WorktreePlan) {
        let services = services, origin = path
        worktreeBusy = true
        Task {
            let said = await services.worktree(plan)
            if let said {
                worktreeBusy = false
                if path == origin { worktreeFault = said } else { notice = said }
                return
            }
            await handOver(origin, to: plan.project)
            worktreeBusy = false
            goThere(plan.project, from: origin)
        }
    }
    /// What the project starts with is what its worktree starts with. A choice that cannot be saved costs nothing but the
    /// choice: the worktree is there and uses what any new folder does.
    func handOver(_ origin: String, to folder: String) async {
        // The model is the engine's that the project runs on, and the worktree runs on the same engine.
        let model = saved[origin], tool = uses[origin], kind = engine.kind, own = engineChoices[origin]
        let marks = Harness.known.map(\.id).compactMap { id in extras[Store.optionsKey(origin, id)].map { (id, $0) } }
        try? await save { store in
            if let own { try store.assign(folder, engine: own) }
            if let model { try store.assign(folder, model: model, engine: kind) }
            if let tool { try store.assign(folder, harness: tool) }
            for (id, text) in marks { try store.assign(folder, options: text, harness: id) }
        }
    }
    /// The worktree is there, and nobody waits for it on the page any more.
    func worktreeReady(_ folder: String) {
        staged = [Project(path: folder)]
        reload()
        notice = "The worktree \(Project(path: folder).name) is ready."
    }

    // MARK: Chats from the last run

    /// Lists the chats that were open when the app last quit. Each is a row with nothing running in
    /// it: no model is loaded and no harness started until someone asks for one to go on.
    func restoreChats() {
        guard keptChats == nil else { return }
        let store = store, history = network.history, always = network.policy.blockNewChats, restores = restoresChats
        if !restores { keptChats = [] }
        Task {
            // A folder on a volume that is gone has no chat to go on with. What the person left in one stays kept.
            let (kept, gone, ran) = await Task.detached {
                let all = store.openChats().map { (chat: $0, there: folder($0.folder)) }
                let kept = all.filter { $0.there }.map { $0.chat }, gone = all.filter { !$0.there }.map { $0.chat }
                // Rows of a version that kept no switches: before the first record is written, which is now.
                let first = !fm.fileExists(atPath: store.file(Store.chatSwitches).path) && store.chatSwitches().whole
                if first { try? store.record(chatSwitches: []) }
                let ran = first ? PickerState.ran(kept, history, always: always) : nil
                if ran?.used == true { try? store.note(olderChats: .now) }
                return (kept, gone, ran)
            }.value
            if ran?.used == true { olderSince = store.olderChats() }
            guard restores, keptChats == nil else { return }
            folderless = gone.map { chat in
                var chat = chat
                // Whether an older version had it off the internet isn't known of it either.
                if ran?.used == true, chat.blocked == nil { chat.older = true }
                return chat
            }
            revive(kept, ran: ran?.blocked ?? [], older: ran?.used == true)
            if ran?.untold == true { notice = Self.unsaidSwitches }
            keptChats = keepable()
            mendRows(kept)
            // What each conversation is called, where its harness keeps records the launcher reads.
            for chat in terminals.chats where chat.dormant {
                guard let session = chat.session, chat.harness.keepsTranscripts else { continue }
                let place = chat.folder, source = chatSource(for: chat.tool)
                let title = await Task.detached { source(place).first { $0.id == session }?.title }.value
                if let title { chat.retitle(title) }
            }
        }
    }
    /// The chats the next start would offer: the ones that run, and the ones from last time that
    /// nobody has continued or closed yet. An update run is no conversation, and an ended chat was left, but for one in
    /// Chat mode: its program ending is no end of the chat, which goes on with the next message, and for one between its two modes. One the launcher could
    /// not have written is left out: it would stop every save of the list (`Store.keep(chats:)`). Before them stand those from last time
    /// whose folder was away (`folderless`).
    func keepable() -> [KeptChat] {
        let open = terminals.chats.filter { $0.mode != .update && (!$0.over || $0.dormant || $0.conversation != nil || $0.moving != nil) && !Self.untouched($0) && !Self.unstarted($0) }
        let rows = folderless.map { (chat: $0, worth: $0.composer != nil ? 2 : 0) } + open.map {
            (chat: row(of: $0), worth: ($0.surface == .chat ? KeptComposer($0.conversation) : $0.heldComposer) != nil ? 2 : $0.dormant ? 0 : 1)
        }
        return Self.mostKept(rows, worth: { $0.worth }).map { $0.chat }.filter(\.sound)
    }
    /// Whether a chat comes back in the Chat view: its conversation has a name, or a message waits for the harness to begin it.
    private static func staysInChat(_ chat: OpenChat) -> Bool {
        chat.surface == .chat && (chat.session != nil || chat.conversation?.queued.contains { !$0.own } == true)
    }
    private func row(of chat: OpenChat) -> KeptChat {
        // A Chat view's new conversation is kept there once its harness has named it, with what its composer held.
        KeptChat(folder: chat.folder, harness: chat.tool, model: chat.model, session: chat.session, engine: elsewhere(chat),
                 surface: Self.staysInChat(chat) ? .chat : nil,
                 composer: chat.surface == .chat ? Self.staysInChat(chat) ? KeptComposer(chat.conversation) : nil : chat.heldComposer,
                 title: SidebarWords.given(chat).map { TerminalText.plain($0, limit: 300) },
                 mode: keptMode(chat)?.rawValue,
                 ultracode: chat.conversation.map(\.ultracodeChosen) ?? chat.leftChatView?.ultracode,
                 turns: Self.lasting(chat),
                 blocked: own(of: chat).blocked, quiet: own(of: chat).quiet, kept: own(of: chat).kept, sites: own(of: chat).sites, lan: own(of: chat).lan,
                 older: network.older.contains(chat.id) ? true : nil).mended
    }
    /// A conversation is opened again that the last run left open and no row shows, as its folder wasn't there at the start: its rows are
    /// listed now as at any other start, with all that their composers held, and what opened it goes on in the one it is given. Nil: there
    /// is none. While the folder is still away that is refused where a file of the composer's would be lost by it, as only those that are
    /// there come back. `title`: what the list calls it that it was opened from. `inChat`: it is opened in the Chat view, wherever it was last.
    func relist(_ harness: String, _ session: String, title: String = "", inChat: Bool = false) throws -> OpenChat? {
        let mine = folderless.filter { $0.harness == harness && $0.session == session }
        guard !mine.isEmpty else { return nil }
        guard mine.allSatisfy({ folder($0.folder) || $0.composer?.whole ?? true }) else { throw LauncherError.missing }
        let before = terminals.chats.count
        revive(mine.map { chat in
            var chat = chat
            if inChat, ChatSurface.offered(harness) { chat.surface = .chat }
            return chat
        })
        folderless.removeAll { $0.harness == harness && $0.session == session }
        let rows = terminals.chats.dropFirst(before), name = title.isEmpty ? chats.first { $0.harness == harness && $0.id == session }?.title ?? "" : title
        for row in rows { row.retitle(name) }
        return rows.last { $0.holdsUnsent } ?? rows.last
    }
    /// The engine of a chat, where it isn't its project's.
    private func elsewhere(_ chat: OpenChat) -> String? {
        guard let kind = chat.engine?.kind, kind != engineChoices[chat.folder] ?? defaultEngine else { return nil }
        return kind.rawValue
    }
    /// Which of the open chats are kept where there are more than the list takes, in their order, the oldest first. Those worth least are
    /// left out, and of them the oldest: first a chat from last time that nobody went on with, then one worked in since, and one that
    /// holds words not sent only where nothing else is left. All of them stand on their project's page.
    static func mostKept<Chat>(_ chats: [Chat], most: Int = Store.mostChats, worth: (Chat) -> Int) -> [Chat] {
        guard chats.count > most else { return chats }
        let worths = chats.map(worth)
        let order = chats.indices.sorted { worths[$0] == worths[$1] ? $0 < $1 : worths[$0] < worths[$1] }
        let out = Set(order.prefix(chats.count - most))
        return chats.indices.filter { !out.contains($0) }.map { chats[$0] }
    }
    /// What a quit keeps of a chat's turns in the Chat view (`KeptTurn`): from its conversation, else from what it was
    /// left with, as a chat from last time that has not been opened, or one in its terminal now, which has them again
    /// back in the Chat view while it is still on that conversation. Nil for none.
    static func lasting(_ chat: OpenChat) -> [KeptTurn]? {
        guard let session = chat.session else { return nil }
        let left = chat.leftChatView.flatMap { $0.session == session ? $0 : nil }
        let kept = chat.conversation?.lasting ?? left.map { left in
            KeptTurn.of(left.turns.isEmpty ? left.marks : left.turns, seen: left.seen, took: left.took)
        } ?? []
        return kept.isEmpty ? nil : kept
    }
    /// A chat begun in the Chat view in this run that has had no message and holds none: there is no conversation to
    /// go on with, and it would come back as an empty chat from last time. A chat in its terminal is kept all the same:
    /// whether its program had a message is not known.
    static func untouched(_ chat: OpenChat) -> Bool {
        guard chat.mode == .new, chat.surface == .chat, let conversation = chat.conversation else { return false }
        return conversation.turns.isEmpty && conversation.queued.isEmpty && conversation.attachments.isEmpty
            && conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    /// A chat in the Chat view whose program never started, and whose conversation its harness never wrote down, with
    /// nothing to bring back: without the conversation's id nothing of it is kept, what its field has neither, and with one
    /// only what is typed would be. It came back as an empty row (QA round 6, S7).
    static func unstarted(_ chat: OpenChat) -> Bool {
        guard chat.surface == .chat, let conversation = chat.conversation, !conversation.everStarted, !conversation.recorded else { return false }
        // Without the conversation's id a message that waited for the harness is, which stands in the conversation or over the field.
        guard chat.session != nil else { return conversation.queued.allSatisfy(\.own) }
        return conversation.queued.isEmpty && conversation.attachments.isEmpty
            && conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    /// Which conversation each running chat is. A harness can begin another one in the same process,
    /// so this is asked again now and then.
    private func identify() async {
        for chat in terminals.chats { await identify(chat) }
    }
    /// Which conversation runs in the chat's terminal now, as its harness says it, noted with the chat.
    /// In the Chat view the engine says it. Pi's is its folder's newest conversation since the chat began, and Qwen Code
    /// says its own, for Resume and a move to the Chat view; the status bar has no figures of theirs, so they are not
    /// among the harnesses that report one.
    func identify(_ chat: OpenChat) async {
        guard !chat.over, chat.mode != .update, chat.conversation == nil, Histories.found.contains(chat.tool), let leader = chat.process else { return }
        let services = services, tool = chat.tool, place = sole(chat)
        let found = await Task.detached { services.identify(leader, tool, place) }.value
        if let found, chat.process == leader { chat.note(session: found) }
    }
    /// The chat's folder, when it is the only running chat of its harness there. Nil when another one is.
    /// Nil too when another one was, at any time of this run: the conversation that changed last may be that one's. Qwen
    /// Code says itself which process has which conversation, and is only looked up in the folder.
    private func sole(_ chat: OpenChat) -> String? {
        Histories.exact.contains(chat.tool) || !chat.mixed && !terminals.beside(chat).contains { !$0.over } ? chat.folder : nil
    }
    /// Keeps the list of open chats in the settings folder up to date, for a start after a quit, a
    /// crash or a power cut alike. It is written only when it has changed.
    func remember() async {
        if !frozen { noteEarlyNames(); noteViewChats(); noteSwitches(); noteHomes(); keepDrafts() }
        guard !frozen, keptChats != nil else { return }
        remembered += 1
        if remembered % 5 == 1 { await identify() }
        guard restoresChats, !frozen else { return }
        write(keepable())
    }
    /// Writes the rows anew where their file says something else of a chat's switches than what counts, as after another program
    /// has written in it.
    private func mendRows(_ filed: [KeptChat]) {
        guard restoresChats, !frozen, let now = keptChats else { return }
        let lies = filed.contains { row in
            guard let session = row.session, let own = now.first(where: { $0.harness == row.harness && $0.session == session }) else { return false }
            return own.blocked != row.blocked || own.sites != row.sites || own.lan != row.lan
        }
        guard lies else { return }
        keptChats = filed
        write(now)
    }
    private func write(_ list: [KeptChat]) {
        guard list != keptChats else { return }
        let before = keptChats
        keptChats = list
        enqueue { [self] in
            do { try await save { try $0.keep(chats: list) } }
            // Not there yet. The next look finds the difference again.
            catch { if keptChats == list { keptChats = before } }
        }
    }
    /// The app is about to end its chats and go. What is open now is what the next start offers, so
    /// it is written once more, with what is known of each conversation at this moment, and then
    /// left alone: the chats that close on the way out are not chats that someone closed.
    func freeze() {
        guard !frozen else { return }
        keepDrafts()
        frozen = true
        // What is written down as waiting stays so.
        for chat in terminals.chats { chat.conversation?.leaving = true }
        // Before the chats end: their ends are then no ends of tasks.
        later.quit()
        closeAways()
        terminals.leaving = true
        defer { noteSwitches() }
        noteHomes()
        guard restoresChats, keptChats != nil else { return }
        for chat in terminals.chats where !chat.over && chat.mode != .update && chat.conversation == nil && Histories.found.contains(chat.tool) {
            if let leader = chat.process, let found = services.identify(leader, chat.tool, sole(chat)) { chat.note(session: found) }
        }
        write(keepable())
    }
    /// The app stays after all. The chats it ended on its way out are listed again, as after a start.
    func thaw() {
        guard frozen else { return }
        frozen = false
        for chat in terminals.chats { chat.conversation?.leaving = false }
        terminals.leaving = false
        later.stay()
        guard restoresChats, let kept = keptChats, terminals.chats.isEmpty else { return }
        revive(kept.filter { !folderless.contains($0) })
    }
    func setRestoresChats(_ on: Bool) {
        let previous = restoresChats
        restoresChats = on
        restoreSaves += 1
        enqueue { [self] in
            defer { restoreSaves -= 1 }
            do {
                try await save { try $0.setRestoresChats(on) }
                settingsNotice = ""
                // Turned off, the file is gone. Turned on, the next look writes what is open now.
                if keptChats != nil { keptChats = [] }
                if !on { folderless = [] }
                drafts.gone()
            } catch {
                restoresChats = previous
                settingsNotice = explain(error, "Could not save your preference.")
            }
        }
    }
    /// Whether Resume under this chat goes on with the very conversation that ran in it, in its own harness. Otherwise
    /// it goes on with the newest one in the folder.
    func resumes(_ chat: OpenChat) -> Bool {
        guard let session = chat.session else { return false }
        return harness(chat.tool).arguments(.resume, session: session) != nil
    }

    // MARK: Versions and updates

    /// What the shown project's harness could be updated to. Nil while it is the newest, or while
    /// either version is not known.
    var upgrade: Upgrade? {
        let harness = harness
        guard updateChecks, selected != nil, harness.installed, !harness.update.isEmpty,
              let installed = installedVersions[harness.id], let newest = newestVersions[harness.id],
              HarnessVersion.newer(newest, than: installed) else { return nil }
        return Upgrade(harness: harness, installed: installed, newest: newest)
    }
    private func versionSoon() {
        if began { Task { await checkVersion() } }
    }
    /// Reads which version a harness is and asks the registry which is the newest: the first at most
    /// every six hours, the second once a day. Without `asked` it is the shown project's harness.
    /// `fresh` reads the version again now, as after an update.
    /// `registry`: false where only the version that is here is wanted.
    func checkVersion(of asked: Harness? = nil, fresh: Bool = false, registry: Bool = true, now: Date = Date()) async {
        guard asked != nil || selected != nil else { return }
        let harness = asked ?? harness, id = harness.id
        guard harness.installed, let program = harness.update.first, !checking.contains(id) else { return }
        checking.insert(id)
        defer { checking.remove(id) }
        if fresh || versionRead[id].map({ now.timeIntervalSince($0) >= 6 * 3600 }) ?? true {
            versionRead[id] = now
            let command = [setup.shell.path] + setup.shell.arguments([program, "--version"])
            var values = ChatEnvironment.make(setup.environment, version: setup.release)
            values["SHELLSTAR_EMBEDDED"] = nil
            let found = await services.version(command, values)
            if installedVersions[id] != found { installedVersions[id] = found }
            if id == "opencode" { OpenCodePackage.note(found) }
        }
        guard registry else { return }
        let stamp = Int(now.timeIntervalSince1970)
        guard updateChecks, asked != nil || !updates.held, !harness.package.isEmpty, installedVersions[id] != nil,
              stamp - (newestAsked[id] ?? 0) >= 24 * 3600 else { return }
        newestAsked[id] = stamp
        guard let newest = await services.newest(harness.package(for: installedVersions[id])) else {
            // No answer, as without a network. Ask again in half an hour, not in a day.
            newestAsked[id] = stamp - 24 * 3600 + 1800
            return
        }
        if newestVersions[id] != newest { newestVersions[id] = newest }
        try? await save { try $0.note(newest: newest, of: id, at: stamp) }
    }
    func setUpdateChecks(_ on: Bool) {
        let previous = updateChecks
        guard on != previous else { return }
        updateChecks = on
        checkSaves += 1
        enqueue { [self] in
            defer { checkSaves -= 1 }
            do { try await save { try $0.setHarnessUpdates(on) }; settingsNotice = "" }
            catch {
                updateChecks = previous
                settingsNotice = explain(error, "Could not save your preference.")
            }
        }
        if on { versionSoon() }
    }
    func setBenchmarkKeeping(_ keeping: BenchSandbox.Keeping) {
        let previous = benchmarkKeeping
        guard keeping != previous else { return }
        benchmarkKeeping = keeping
        keepSaves += 1
        enqueue { [self] in
            defer { keepSaves -= 1 }
            do { try await save { try $0.setBenchmarkKeeping(keeping) }; settingsNotice = "" }
            catch {
                benchmarkKeeping = previous
                settingsNotice = explain(error, "Could not save your preference.")
            }
        }
    }
    /// Which version a harness says it is, asked as the chats ask, for a benchmark's result.
    func benchmarkVersion(of id: String) async -> String? {
        guard let program = harness(id).update.first else { return nil }
        let command = [setup.shell.path] + setup.shell.arguments([program, "--version"])
        var values = ChatEnvironment.make(setup.environment, version: setup.release)
        values["SHELLSTAR_EMBEDDED"] = nil
        return await services.version(command, values)
    }
    /// The benchmark's history changed: Settings says the newest finished result in a line.
    func noteBenchmark(_ history: [BenchResult]) {
        let verdict = history.first { $0.state == .finished && !$0.counted.isEmpty && !$0.suite.own }.map(BenchAdvisor.verdict) ?? ""
        if verdict != benchmarkVerdict { benchmarkVerdict = verdict }
    }
    /// Reads the benchmark's history, for the verdict in Settings.
    func readBenchmark(archive: BenchArchive? = nil) {
        noteBenchmark((archive ?? BenchArchive(store)).all())
    }
    /// Measures the run folders, for the benchmark's window, away from the main thread.
    func measureBenchmark(root: URL = BenchSandbox.root) {
        Task { [self] in
            let size = await BenchSandbox.size(root: root)
            if size != benchmarkFolders { benchmarkFolders = size }
        }
    }
    /// Deletes every run folder but those of a run under way.
    func deleteBenchmarkFolders(keep: Set<String>, root: URL = BenchSandbox.root) {
        Task { [self] in
            await BenchSandbox.prune(everything: true, root: root, keep: keep)
            benchmarkFolders = await BenchSandbox.size(root: root)
        }
    }
    /// The run under way, whose folders stay. The app sets it.
    var benchmarkRunning: () -> Set<String> = { [] }
    /// Check for Updates Automatically, for the app itself. Turned on, a check that is due comes soon.
    func setAutomaticUpdates(_ on: Bool) {
        let previous = updates.automatic
        guard on != previous else { return }
        updates.automatic = on
        appUpdateSaves += 1
        enqueue { [self] in
            defer { appUpdateSaves -= 1 }
            do {
                try await save { try $0.setAppUpdates(on) }
                settingsNotice = ""
                updates.automaticChanged()
            } catch {
                updates.automatic = previous
                settingsNotice = explain(error, "Could not save your preference.")
            }
        }
    }
    /// Update Channel, for the app itself. It counts from the next check, and Check Now asks with it at once.
    func setUpdateChannel(_ channel: UpdateChannel) {
        let previous = updates.channel
        guard channel != previous else { return }
        updates.channel = channel
        channelSaves += 1
        enqueue { [self] in
            defer { channelSaves -= 1 }
            do { try await save { try $0.setUpdateChannel(channel) }; settingsNotice = "" }
            catch {
                updates.channel = previous
                settingsNotice = explain(error, "Could not save your preference.")
            }
        }
    }
    /// Asks whether the shown project's harness, or `asked`, is to be updated. Nothing runs before the answer.
    func requestUpdate(_ asked: Harness? = nil) {
        let harness = asked ?? harness
        guard selected != nil, terminals.shown == nil, updatable(harness), !launching else { return }
        updateRequest = harness
    }
    /// Whether a harness is offered its own update: it has an update command, and its program said which version it is.
    /// Until the engine has said what is installed every harness counts as installed, so only the version shows that the
    /// program is there to be updated: one that is not there is offered nothing, as the engine's other missing ones are.
    func updatable(_ harness: Harness) -> Bool {
        harness.installed && !harness.update.isEmpty && installedVersions[harness.id] != nil
    }
    func cancelUpdate() { updateRequest = nil }
    /// Runs the harness's own update command in the window, listed under the shown project.
    func confirmUpdate() {
        guard let harness = updateRequest else { return }
        updateRequest = nil
        guard let project = selected, available(project.path) else { notice = LauncherError.missing.rawValue; return }
        do {
            let launch = try ChatLaunch.update(harness, path: project.path, setup: setup)
            notice = ""
            terminals.open(launch, mode: .update, model: "", tool: harness.id)
        } catch { notice = error.localizedDescription }
    }
    /// An update run that has ended may have changed what is installed and which version it is, so
    /// both are asked again.
    func settleUpdates() async {
        let ended = terminals.chats.filter { $0.mode == .update && $0.over && !settledUpdates.contains($0.id) }
        settledUpdates.formIntersection(Set(terminals.chats.map(\.id)))
        guard !ended.isEmpty else { return }
        for chat in ended { settledUpdates.insert(chat.id) }
        await survey()
        for id in Set(ended.map(\.harness.id)) { await checkVersion(of: harness(id), fresh: true) }
    }
    /// Says how a harness is installed.
    func showInstall(_ harness: Harness) {
        guard !harness.installed else { return }
        installRequest = harness
    }
    /// What a chat needs before a folder is chosen: the engine, a harness, a model.
    var requirements: [Requirement] { page.requirements }
    /// The end of what a notice says when the harness has no such way to start.
    private static let unfit = "from the launcher."
    /// The install sheet is put away. Whoever read it may have installed the harness meanwhile.
    func dismissInstall() {
        installRequest = nil
        Task { [installAsker] in if installAsker == .steps { await lookAgain() } else { await survey() } }
    }
    /// Keeps the line in the sheet as this project's options for its harness. A line that cannot be
    /// read is not kept: the sheet says what is wrong with it and stays.
    func saveOptions() {
        guard screen == .options, selected != nil, optionsFault == nil else { return }
        let text = LaunchOptions.tidy(optionsDraft), target = path, harness = tool, asked = touched
        enqueue { [self] in
            do {
                try await save { try $0.assign(target, options: text.isEmpty ? nil : text, harness: harness) }
                extras[Store.optionsKey(target, harness)] = text.isEmpty ? nil : text
                // The sheet closes only if it is still the one that was saved from.
                if touched == asked { show(.projects) }
            } catch { notice = explain(error, "Could not save these options.") }
        }
    }
    /// Keeps a line of options for one project's harness from outside the sheet: Check Setup's fix of Codex's window.
    func keepOptions(_ text: String, path target: String, harness: String) {
        enqueue { [self] in
            do {
                try await save { try $0.assign(target, options: text.isEmpty ? nil : text, harness: harness) }
                extras[Store.optionsKey(target, harness)] = text.isEmpty ? nil : text
            } catch { notice = explain(error, "Could not save these options.") }
        }
    }
    /// A model chosen in a menu. One that cannot run with the harness says why, as the item itself does.
    func pickModel(_ id: String) {
        guard let model = catalog.models.first(where: { $0.id == id }) else { return }
        guard !model.blocked else { notice = model.reason; return }
        assign(model)
    }
    private func assign(_ model: Model) {
        guard !model.blocked, selected != nil else { notice = model.reason; return }
        // Taken now, so that a second Return while the first is being saved cannot launch twice.
        let target = path, mode = requestedMode, chat = requestedChat, tool = requestedTool, replacing = requestedReplacing, asked = touched
        let written = requestedWritten
        // The model is of the engine whose list it was chosen from, which is the one it is saved for.
        let kind = engine.kind
        requestedMode = nil
        requestedChat = nil
        requestedTool = nil
        requestedReplacing = nil
        requestedWritten = false
        enqueue { [self] in
            do {
                try await save { try $0.assign(target, model: model.id, engine: kind) }
                if engine.kind == kind { saved[target] = model.id; start(model.id, on: engine, for: self.tool, asks: true) }
                // The model is saved either way. The sheet it was chosen in closes and the launch goes on
                // only if that sheet is still the one on screen, not another opened since.
                guard touched == asked else { return }
                show(.projects)
                guard let mode, path == target else { return }
                let replaced = terminals.chats.first { $0.id == replacing }
                // Resume with Another Model in the Chat view goes on there, with the same conversation.
                if let replaced, replaced.conversation != nil, mode == "resume", let chat, chat == replaced.conversationID {
                    let runs = engine
                    if let host = outsideHost(of: runs, model: model.id), !went(to: host, session: chat, harness: replaced.tool, row: replaced) {
                        return askGoesOn(chat, at: host) { [weak self] in self?.resumeInChat(replaced, on: model, runs) }
                    }
                    resumeInChat(replaced, on: model, runs)
                    return
                }
                // The page's chat is made again for the model, and has the words then.
                if written {
                    settleDraft()
                    if let draft { return begin(draft) }
                }
                launch(mode, chat: chat, tool: tool, replacing: replaced, on: .project)
            } catch {
                if touched == asked && screen == .models {
                    requestedMode = mode; requestedChat = chat; requestedTool = tool; requestedReplacing = replacing; requestedWritten = written
                }
                notice = explain(error, "Could not save this model.")
            }
        }
    }
    /// Goes on with an earlier chat, in the harness it ran in, whichever one the project uses now.
    func resume(_ chat: Chat) {
        // Show All has chats of other folders too, and hidden ones.
        if screen == .chats, let row = shelf.row(chat.key), row.folder != path || !chats.contains(chat) { return resume(row) }
        // The list may still belong to the project that was selected a moment ago.
        guard chatsPath == path, chats.contains(chat) else { return }
        goOn(with: chat)
    }
    func goOn(with chat: Chat) {
        // The ended chat whose Resume opened the list (see `pick`) gives it its place.
        let row = terminals.chats.first { $0.id == requestedReplacing && $0.over }
        if screen != .projects { show(.projects) }
        if chat.inView { return reopen(chat) }
        launch("resume", chat: chat.id, tool: chat.harness, topic: chat.title, replacing: row)
    }
    /// Continue: the newest chat of the project's harness in this folder. One the window has, open, ended or from last
    /// time, is shown, or goes on in its row by its id. Else the folder's chats are read, with the Chat view's that the
    /// app's record has, which the harness's own way to go on does not find (QA round 4, N9): the newest of the Chat
    /// view's opens there again; another goes on by its id where the harness's own way could take another folder's
    /// chat, or by that way, under its name. With none, Continue says so and starts nothing: Claude Code's own
    /// `--continue` stopped at once and left its row. A harness whose own way needs nothing read goes on with it.
    func continueLast() {
        guard !launching, seeking == nil else { return }
        let harness = harness, folder = path
        // One from last time whose folder was away at the start is among them.
        if knownLast(in: folder, harness: harness) == nil,
           let last = folderless.last(where: { $0.folder == folder && $0.harness == harness.id && $0.session != nil })?.session { _ = try? relist(harness.id, last) }
        if let known = knownLast(in: folder, harness: harness) {
            if known.over && known.surface == .terminal { resume(in: known) } else { show(known, focus: true) }
            return
        }
        // One that runs here may be the newest, and its harness does not say so: a second program would open the same.
        // One of a harness that does, and has not yet, has no conversation so far.
        if !Histories.exact.contains(harness.id),
           terminals.chats.contains(where: { $0.folder == folder && $0.tool == harness.id && $0.mode != .update && !$0.over && $0.conversationID == nil }) {
            show(.chats)
            notice = "A \(harness.name) chat runs in this folder, and the app does not know which conversation it is on. Choose the one to go on with, not that one."
            return
        }
        let records = viewChatRecord().filter { $0.folder == folder && $0.harness == harness.id }
        // The harness's own way to go on knows nothing of a chat that was hidden here: the newest that isn't is looked for.
        guard !folder.isEmpty, !records.isEmpty || labels.hides(harness.id, in: folder) || harness.id == Harness.standard && harness.continuesItself else {
            launch("continue", topic: harness.continuesItself ? newestOwnChat?.title ?? "" : "")
            return
        }
        let read = Histories.readable.contains(harness.id) ? chatSource(for: harness.id) : nil
        let there = stillThere, asked = touched
        seeking = Task { [weak self] in
            let found = await Histories.reading { (read?(folder), records.map { ($0, there($0)) }) }
            guard let self else { return }
            self.seeking = nil
            guard self.touched == asked, self.path == folder, let found else { return }
            let (listed, looked) = found
            let kept = self.settle(looked.map { record, presence in
                (record, presence == .gone && listed?.contains { $0.harness == record.harness && $0.id == record.session } == true ? .there : presence)
            })
            let all = PickerState.newestFirst(PickerState.merged(listed ?? [], kept)).filter { $0.harness == harness.id }, hidden = self.labels.hidden
            guard let newest = all.first(where: { !hidden.contains($0.key) }) else {
                self.notice = "There is no earlier \(harness.name) chat in this folder to continue."
                return
            }
            if newest.inView {
                self.reopen(newest)
            } else if harness.continuesByID || newest.key != all.first?.key, harness.arguments(.resume, session: newest.id) != nil {
                self.launch("resume", chat: newest.id, tool: harness.id, topic: newest.title)
            } else {
                self.launch("continue", topic: newest.title)
            }
        }
    }
    /// The newest chat of a harness in a folder that the window has, whose conversation it can go on with by its id.
    func knownLast(in folder: String, harness: Harness) -> OpenChat? {
        terminals.chats.last { $0.folder == folder && $0.tool == harness.id && $0.mode != .update && resumes($0) }
    }
    /// Opens a conversation of the Chat view's from the project's list in the Chat view again: its turns read from the
    /// harness's records, and nothing runs until a message is sent, as for a chat from last time. One the window has
    /// open already is shown.
    func reopen(_ chat: Chat, agreed: Bool = false) {
        if screen != .projects { show(.projects) }
        do {
            if let row = try relist(chat.harness, chat.id, title: chat.title, inChat: true) { return show(row, focus: true) }
        } catch { notice = LauncherError.missing.rawValue; return }
        if let open = terminals.chats.last(where: { $0.tool == chat.harness && $0.conversationID == chat.id && $0.surface == .chat }) {
            return show(open, focus: true)
        }
        // On the model it last ran on here, as the record says; else on the one chosen now.
        let last = homes()[ChatSwitches.key(chat.harness, chat.id)], other = otherKind(of: last, in: path)
        let recorded = last?.model ?? viewChatRecord().first { $0.harness == chat.harness && $0.session == chat.id }?.model
        let item = KeptChat(folder: path, harness: chat.harness, model: recorded.flatMap { $0.isEmpty ? nil : $0 } ?? chosen?.id ?? modelID,
                            session: chat.id, engine: other, surface: .chat, title: TerminalText.plain(chat.title, limit: 300))
        guard item.sound, ChatSurface.offered(chat.harness) else { notice = LauncherError.invalid.rawValue; return }
        // Its own engine is the person's own choice of before. The project's may be elsewhere.
        if other == nil, !agreed, let host = outsideHost(of: engine, model: item.model),
           !went(to: host, session: chat.id, harness: chat.harness, row: nil) {
            return askGoesOn(chat.id, at: host) { [self] in
                note(home: home(of: engine, model: item.model, harness: chat.harness, session: chat.id))
                reopen(chat, agreed: true)
            }
        }
        notice = ""
        revive([item])
        if let opened = terminals.chats.last, opened.conversationID == chat.id { show(opened, focus: true) }
    }

    // MARK: The Chat view's record

    /// The app's record of the Chat view's conversations, newest first, read from the settings folder the first time.
    func viewChatRecord() -> [ViewChat] {
        if let viewRecord { return viewRecord }
        let read = store.viewChats()
        viewRecord = read
        return read
    }
    /// Notes in the record each Chat-view chat in the window that has had a message, once its harness has named its
    /// conversation: what it is called and when it was last at work. Written only when that changed.
    func noteViewChats() {
        var list = viewChatRecord(), changed = false
        for chat in terminals.chats where chat.surface == .chat {
            guard let conversation = chat.conversation, let session = conversation.session ?? chat.session,
                  let last = conversation.turns.last else { continue }
            // A title as a row shows it: one with a joiner, a tab or a direction mark in it was no title, and its entry
            // was passed over for good (code review 2).
            let named = TerminalText.plain(SidebarWords.given(chat) ?? Self.prompt(conversation.turns) ?? "", limit: 300)
            let title = named.isEmpty ? "Untitled chat" : named
            // Counted in this chat, now or before: not what another one's says of it.
            let system = conversation.contextBase.flatMap { $0.sure ? $0.fixed : nil }
                ?? list.first { $0.harness == chat.tool && $0.session == session && $0.model == chat.model }?.system
            let key = chat.tool + "\u{0}" + session, now = last.id + "\u{0}" + title + (system.map { "\u{0}\($0)" } ?? "")
            guard viewNoted[key] != now else { continue }
            let first = viewNoted[key] == nil
            let index = list.firstIndex { $0.harness == chat.tool && $0.session == session }
            // The first look this run at one the record has: only a new name changes it, not when it was at work.
            if first, let index, list[index].title == title, list[index].folder == chat.folder {
                viewNoted[key] = now
                continue
            }
            // To the second, as the file says it.
            let moment = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
            let entry = ViewChat(folder: chat.folder, harness: chat.tool, session: session, title: title,
                                 time: first ? index.map { list[$0].time } ?? moment : moment, model: chat.model,
                                 system: system)
            guard entry.sound else { continue }
            viewNoted[key] = now
            if let index { list.remove(at: index) }
            list.append(entry)
            changed = true
        }
        guard changed else { return }
        write(viewChats: list)
    }
    /// What the looks at the record's conversations found: the ones that are there or could not be told stay, and so
    /// does one whose chat is open in the window. Only one its harness's records say is not there any more is
    /// forgotten: a file that could not be read, a database being written or a harness's new format is no end of a
    /// conversation, and a conversation the record lost could not be found again (code review 2).
    func settle(_ looked: [(ViewChat, ViewChatPresence)]) -> [ViewChat] {
        let gone = looked.compactMap { record, presence in presence == .gone && !inWindow(record) ? record : nil }
        forget(gone)
        return looked.map(\.0).filter { record in !gone.contains { $0.same(record) } }
    }
    /// Takes the record's conversations that their harness no longer has out of the list on show, before the
    /// harnesses' lists are read again. One open in the window stays, as it does in the record.
    func hideGone(_ looked: [(ViewChat, ViewChatPresence)]) {
        let gone = looked.compactMap { record, presence in presence == .gone && !inWindow(record) ? record : nil }
        guard !gone.isEmpty else { return }
        let shown = chatsListed.filter { chat in !gone.contains { $0.harness == chat.harness && $0.session == chat.id } }
        if shown != chatsListed { chatsListed = shown }
    }
    /// Whether a conversation of the record is open in the window, in either mode.
    private func inWindow(_ record: ViewChat) -> Bool {
        terminals.chats.contains { $0.tool == record.harness && $0.conversationID == record.session }
    }
    /// Takes conversations out of the record: their harness no longer has them.
    func forget(_ gone: [ViewChat]) {
        guard !gone.isEmpty else { return }
        // A chat that comes back to work is noted again.
        for record in gone { viewNoted[record.harness + "\u{0}" + record.session] = nil }
        write(viewChats: viewChatRecord().filter { record in !gone.contains { $0.same(record) } })
        // And with them the copies of the files that went with their messages.
        let copies = copies
        enqueue { await Task.detached { for record in gone { copies.forget(record.harness, record.session) } }.value }
    }
    /// The copies of files from elsewhere for the chats that are kept to their project.
    var copies: ChatCopies { ChatCopies(store) }
    /// At the start and once a day: the copies that belong to no conversation and no task any more.
    func sweepCopies() async {
        let known = Set(viewChatRecord().map { ChatCopies.key($0.harness, $0.session) }
                        + terminals.chats.compactMap { chat in chat.conversationID.map { ChatCopies.key(chat.tool, $0) } })
        let tasks = Set(later.list.tasks.map(\.id)), copies = copies
        await Task.detached(priority: .background) { copies.sweep(known: known, tasks: tasks) }.value
    }
    private func write(viewChats list: [ViewChat]) {
        let sorted = Array(list.sorted { $0.time > $1.time }.prefix(Store.mostViewChats))
        guard sorted != viewRecord else { return }
        viewRecord = sorted
        enqueue { [self] in try? await save { try $0.record(viewChats: sorted) } }
    }
    /// The first thing the person asked in a conversation, in one line.
    static func prompt(_ turns: [ChatTurn]) -> String? {
        for turn in turns {
            for item in turn.items {
                if case .user(let message) = item.content, let line = OpenChat.firstLine(message.text) {
                    let plain = TerminalText.plain(line, limit: 300)
                    if !plain.isEmpty { return plain }
                }
            }
        }
        return nil
    }
    /// A list of a folder's chats with the Chat view's in it: one its harness lists too is that one, marked as the Chat
    /// view's, which it goes on in; one it leaves out is added from the record.
    nonisolated static func merged(_ listed: [Chat], _ records: [ViewChat]) -> [Chat] {
        var chats = listed
        for record in records {
            if let index = chats.firstIndex(where: { $0.harness == record.harness && $0.id == record.session }) {
                chats[index].inView = true
            } else {
                var chat = Chat(id: record.session, title: record.title, time: record.time)
                chat.harness = record.harness
                chat.model = record.model ?? ""
                chat.inView = true
                chats.append(chat)
            }
        }
        return chats
    }
    /// Whether the harness still has a conversation's records, as far as they say it: there, not there, or not to be
    /// told, as for a database being written while it was read or a harness whose records are somewhere else now.
    nonisolated static func presence(_ record: ViewChat) -> ViewChatPresence {
        ViewChatPresence.of(record)
    }
    /// `chat` resumes that session. Without it, "resume" opens the harness's own list.
    /// `tool` is the harness to start, when it is not the project's own: an earlier chat goes on in the harness it
    /// ran in. `topic` is what that chat is called, for its row until the harness names its terminal.
    /// `replacing` names an ended chat in the window that the new one takes the place of. `words` go to the harness
    /// after the launcher's own, for a chat in the window (see `ChatLaunch.moveWordsVariable`).
    /// `draft`: the chat written on the project's page, which begins with what its composer holds (see ProjectDraft.swift).
    /// `sure`: what this start needs to know was asked before it: whether a chat that began a new conversation nobody knows
    /// said something in it (see `goOn`), and whether an older one had Block Internet.
    func launch(_ mode: String, chat: String? = nil, tool: String? = nil, topic: String = "", words: [String] = [],
                replacing: OpenChat? = nil, draft: OpenChat? = nil, sure: Bool = false, on choice: LaunchOn = .its, agreed: Bool = false) {
        guard !launching else { return }
        guard let project = selected else { chooseFolder(); return }
        if LooseChats.is(project.path) {
            // Without a project a chat begins with what is said: until then there is the page to say it on.
            if mode == "new", replacing == nil, words.isEmpty, takesWords, !loose.starting, draft?.conversation?.firstMessage == nil {
                if draft == nil { chatWithoutProject() }
                return
            }
            // Before the first one nothing is made for a chat that can't begin yet: what it lacks is said below.
            if !unmade || startsNow {
                do { try LooseChats.prepare() } catch { loose.refusal = error; return }
                if unmade { beginChats() }
            }
        }
        guard available(project.path) else { notice = LauncherError.missing.rawValue; look(); return }
        let harness = tool.map { harness($0) } ?? harness
        guard harness.unavailable.isEmpty else { notice = harness.unavailable; return }
        guard harness.installed else { installRequest = harness; return }
        // A chat from last time whose folder was away at the start goes on in its row, or is shown there in the Chat view.
        if mode == ChatMode.resume.rawValue, let chat, replacing?.conversationID != chat, let row = try? relist(harness.id, chat, title: topic) {
            guard row.surface == .terminal else { return show(row, focus: true) }
            return launch(mode, chat: chat, tool: tool, topic: topic, words: words, replacing: row, draft: draft, sure: sure, on: choice, agreed: agreed)
        }
        // An older version left the conversation, and only the person knows whether it had Block Internet.
        if !sure, let subject = olderSubject(mode, chat, harness.id, replacing: replacing) {
            return askOlder(subject, harness: harness.name) { [self] in
                launch(mode, chat: chat, tool: tool, topic: topic, words: words, replacing: replacing, draft: draft, sure: sure, on: choice, agreed: agreed)
            }
        }
        if mode == "continue", chat == nil, !sure, let replacing, replacing.unknown {
            goOn(replacing, on: choice) { [self] in launch(mode, tool: tool, topic: topic, words: words, replacing: replacing, sure: true, on: choice) }
            return
        }
        // The harness's own way to continue could take another folder's chat, or it has none: the folder's newest is
        // read now and opened by its id. The list may be out of date or not read yet, and its own way never runs.
        if mode == "continue", chat == nil, harness.continuesByID {
            seek(harness, in: project.path, replacing: replacing?.id, on: choice)
            return
        }
        guard let kind = ChatMode(rawValue: mode), harness.arguments(kind, session: chat) != nil else {
            notice = "\(harness.name) cannot \(mode) a chat \(Self.unfit)"
            return
        }
        // An earlier conversation goes on on its own engine, whichever its project has by now. A new one is the project's, but for one
        // that a chat of its own begins in its place, as after a move before the first message.
        let goesOn = kind != .new || tool != nil && replacing != nil
        let told = chat ?? (kind == .continue && replacing == nil ? newestOwnChat?.id : nil)
        let last = goesOn ? lastHome(told, harness.id, replacing: replacing) : nil
        var gone: String?
        if case .its = choice, let last, let own = last.kind, !last.same(as: home(of: engine, model: "", harness: harness.id, session: last.session)) {
            let target = engines(own, store)
            if last.same(as: home(of: target, model: "", harness: harness.id, session: last.session)) {
                return start(on: target, as: last, harness, replacing: replacing) { [self] model in
                    launch(mode, chat: chat, tool: tool, topic: topic, words: words, replacing: replacing, draft: draft, sure: sure, on: .given(target, model), agreed: agreed)
                }
            }
            gone = "This chat ran on \(target.name)\(last.server.map { " at " + $0 } ?? ""), which isn’t set in Settings any more. It goes on on \(engine.name)."
        }
        var given: (engine: any Engine, model: Model)?
        if case .given(let runs, let model) = choice { given = (runs, model) }
        guard given != nil || catalog.state == .ready else { notice = catalog.message; Task { await refresh() }; return }
        guard let model = given?.model ?? chosen, !model.blocked else {
            let gone = !modelID.isEmpty
            show(.models)
            requestedMode = mode
            requestedChat = chat
            requestedTool = tool
            requestedReplacing = replacing?.id
            requestedWritten = draft != nil
            // When a tier model blocks them all, the model list explains it and there is nothing to choose.
            notice = !catalog.issue.isEmpty ? ""
                : gone ? "Saved model unavailable. Choose another to launch." : "Choose a model to launch this project."
            return
        }
        // The models were checked against the project's harness. Another one may need a larger context window.
        if given == nil, harness.id != self.tool, let floor = harness.minimum, let limit = model.limit, limit < floor {
            notice = "\(harness.name) needs a model with a context window of at least \(Catalog.size(floor)), and \(model.id) has \(Catalog.size(limit))."
            return
        }
        guard chat.map({ harness.names(session: $0) }) ?? true else { notice = LauncherError.invalid.rawValue; return }
        // A conversation that another chat here runs, or a program outside the app has open, is not opened again: two
        // programs writing it lose each other's messages.
        if let chat, let writer = terminals.writing(chat, tool: harness.id, harness: harness.name, for: nil, besides: replacing) {
            notice = writer
            return
        }
        // A new chat begins where `place(of:)` says. One that takes another's place, or goes back to the terminal from the
        // Chat view, begins in its terminal.
        let surface = kind == .new && replacing == nil && words.isEmpty ? place(of: harness.id, option: optionHeld()) : .terminal
        let args = ["--native", mode, project.path, model.id, harness.id] + (chat.map { [$0] } ?? [])
        // What is written on the page goes along to a terminal as a word of the start.
        let first = surface == .terminal || chatPlace == .terminal ? draft?.conversation?.firstMessage : nil
        if first != nil, let why = unsendable { notice = why; return }
        let scan = harness.id == Harness.standard ? services.claudeSettings : nil
        // The conversation's own engine, or the project's as it is now. The script gets it with the chat. The selection may move while this waits.
        let runs = given?.engine ?? engine, projects = engine
        // A conversation that hasn't been to that computer goes there only with the person's yes.
        if kind != .new, !agreed, let host = outsideHost(of: runs, model: model.id),
           !went(to: host, session: told, harness: harness.id, row: replacing) {
            return askGoesOn(told ?? replacing?.session, at: host) { [self] in
                launch(mode, chat: chat, tool: tool, topic: topic, words: words, replacing: replacing, draft: draft, sure: sure, on: .given(runs, model), agreed: true)
            } no: { [weak self] in self?.unswitch(replacing?.id) }
        }
        launching = true
        enqueue { [self] in
            defer {
                launching = false
                // Whether it started or not: what was asked for this start is of no other.
                if let replacing { networkRestarts[replacing.id] = nil }
            }
            guard await Task.detached(operation: { folder(project.path) }).value else {
                missing.insert(project.path)
                notice = LauncherError.missing.rawValue
                return
            }
            // Claude Code's settings may send this chat elsewhere than oMLX. The chat starts anyway, and says so.
            let found = if let scan { await Task.detached { scan(project.path) }.value } else { [ClaudeOverride]() }
            if path == project.path, scan != nil, claudeOverrides != found { claudeOverrides = found }
            do {
                if chatPlace == .window {
                    // Block Internet or Quiet switched for the chat this one takes the place of, which it now starts with.
                    await networks.ready()
                    @MainActor func asked() -> (switched: NetworkRestart?, switches: NetSwitches) {
                        let switched = replacing.flatMap { networkRestarts[$0.id] }
                        var switches = switched?.switches ?? self.switches(replacing: replacing, in: project.path, tool: harness.id, session: chat)
                        // The harness's own list: which conversation is chosen there nobody hears. With one among them that is
                        // to be kept off the internet, all of them are.
                        if kind == .resume, chat == nil, keepsOffline(harness.id, in: project.path) { switches.blocked = true }
                        return (switched, switches)
                    }
                    var (switched, switches) = asked()
                    let heir = replacing.map(blocked) ?? false
                    if surface != .chat, harness.id == "opencode" {
                        await OpenCodePackage.look(folder: project.path, base: ChatEnvironment.make(setup.environment, version: setup.release), answers: services.registry)
                    }
                    while true {
                        // A chat that is to be kept off the internet starts only once the sandbox is known to hold here.
                        // Nor does one start whose model it could then not reach.
                        var problem = switches.blocked ? model.offlineRefusal : nil
                        if problem == nil { problem = await startProblem(harness.id, switches, runs, for: replacing, going: chat) }
                        if let problem { notice = problem; return }
                        // Switched meanwhile: it starts with what the person says now, never with what they said before.
                        let now = asked()
                        if now.switches == switches { break }
                        (switched, switches) = now
                    }
                    var first = first
                    if first != nil, let draft {
                        // A file from outside the project is out of reach for a chat that is kept to it: its copy's path goes.
                        first = try await draft.conversation?.givenFirstMessage() ?? first
                        guard first.map({ ChatLaunch.first($0, for: harness.id) != nil }) ?? true else { notice = Self.tooLong(harness.name); return }
                    }
                    // It runs again by now, as after a switch in the moment its engine was asked: a second program on one conversation
                    // would lose the other's messages.
                    let named = chat ?? words.firstIndex(of: Self.naming).flatMap { words.dropFirst($0 + 1).first }
                    if let replacing, !replacing.over, replacing.trouble == nil, switched == nil, terminals.chats.contains(where: { $0 === replacing }),
                       kind == .continue || named != nil && named == replacing.conversationID { return }
                    let started = surface == .chat
                        ? openInChat(in: project.path, model: model.id, tool: harness.id, engine: runs, switches: switches, draft: draft)
                        : try open(kind, in: project.path, model: model.id, tool: harness.id, session: chat, engine: runs,
                                   words: words, first: first, replacing: replacing, switches: switches, switched: switched)
                    if let first, let draft { wentToTerminal(first, from: draft, as: started) }
                    // Its harness waits in the terminal until Splash has its model. In the Chat view the message does.
                    if started.conversation == nil { bringForTerminal(started) }
                    // The project goes to the top of the sidebar. Not for a chat that started again for Block Internet or Quiet.
                    if switched == nil { self.started(in: project.path) }
                    if let chat { network.heldAs[started.id] = chat }
                    // What the person had switched for the conversation stays its own, off as well as on.
                    if let own = chat.map({ ownSwitches(harness.id, $0) }), !own.isEmpty, started !== replacing {
                        network.own[started.id] = own
                        network.listed[started.id] = listed(own, in: project.path, chat.map { networks.word(harness.id, $0) } ?? .nothing)
                        if let chat, networks.word(harness.id, chat) == .unknown { network.untold[started.id] = .init(own: filedSwitches(harness.id, chat)) }
                        keep(started, own)
                    } else if switched == nil, started !== replacing { beginsNew(started, in: project.path, heir: heir) }
                    noteSwitches()
                    started.limit = model.limit
                    if !topic.isEmpty { started.name(topic: topic) }
                    startWarnings[started.id] = found.isEmpty ? nil : found
                    // What was written on the page goes, once the chat is in the window.
                    if draft != nil, surface == .chat { ChatComposer.send(state: self, chat: started) }
                    if let chat { note(home: home(of: runs, model: model.id, harness: harness.id, session: chat)) }
                    if let gone { notice = gone }
                } else {
                    // Block Internet is a sandbox the window's chats start in. One that is to be kept off the internet
                    // does not start without it. Quiet protects nothing: the launcher says there that it is left out.
                    await networks.ready()
                    let asked = self.switches(replacing: replacing, in: project.path, tool: harness.id, session: chat)
                    guard !asked.enclosed else { notice = asked.blocked ? Self.unblocked : Self.unruledTerminal; return }
                    // So is Keep to This Folder.
                    guard !store.fence(for: project.path).on else { notice = Self.unkept; return }
                    // The menu's script goes by the project's engine.
                    if runs.identity != projects.identity {
                        notice = "This chat runs on \(runs.name), and in the Terminal app, where new chats open, it would go to \(projects.name). Choose This Window for chats in Settings › Chats."
                        return
                    }
                    // It asks about another computer too, and is not to ask again.
                    if let chat {
                        note(home: home(of: runs, model: model.id, harness: harness.id, session: chat))
                        let all = Array(homes().values)
                        try? await save { try $0.record(chatHomes: all) }
                    }
                    let said = first.flatMap { ChatLaunch.first($0, for: harness.id) }
                    try await handoff((said.map { [TerminalApp.firstMark, $0] } ?? []) + args)
                    if let first, let draft { wentToTerminal(first, from: draft) }
                    started(in: project.path)
                    if let first = found.first { notice = first.line + ". " + first.effect(runs.name) }
                    leave()
                }
            } catch { notice = error.localizedDescription }
        }
    }
    /// Starts a conversation on its own engine, which isn't the project's, with the model it had there. That engine is asked for its models
    /// first; what is in the way is said, and nothing starts elsewhere instead.
    private func start(on target: any Engine, as last: ChatHome, _ harness: Harness, replacing: OpenChat?, _ go: @escaping @MainActor (Model) -> Void) {
        guard seeking == nil else { return unswitch(replacing?.id) }
        let asked = touched, folder = path
        seeking = Task { [weak self] in
            await self?.list(target, for: harness.id)
            // Another start that began meanwhile comes first: this one is not lost for it.
            while self?.launching == true { try? await Task.sleep(for: .milliseconds(20)) }
            guard let self else { return }
            seeking = nil
            // Another chat or project is on show by now. A row starts in its own place all the same, and the person stays where they are.
            let place = path
            if place != folder {
                guard let replacing, terminals.chats.contains(where: { $0 === replacing }), adopt(replacing) else { return unswitch(replacing?.id) }
            } else if touched != asked, replacing == nil { return }
            defer { if place != folder { goBack(to: place) } }
            let listed = catalog(of: target, for: harness.id)
            guard listed.state == .ready else {
                notice = "This chat runs on \(target.name), not on the project’s \(engine.name). \(listed.message)."
                return unswitch(replacing?.id)
            }
            let known = [last.model, store.assignments(target.kind)[folder]].compactMap { $0 }.compactMap(listed.model)
            guard let model = known.first(where: { !$0.blocked }) else {
                notice = known.first?.reason.isEmpty == false ? known[0].reason
                    : "This chat runs on \(target.name), and \(last.model ?? "its model") is not there any more. Choose \(target.name) and a model for the project, then resume it."
                return unswitch(replacing?.id)
            }
            go(model)
        }
    }
    /// Why a chat that is to start with Block Internet is not handed to Terminal.
    static let unruledTerminal = "This chat has sites blocked, or its local network off, and that can’t hold for a chat in the Terminal app, where new chats open. "
        + "Choose This Window for chats in Settings › Chats."
    static let unblocked = "This chat is to start with Block Internet, and it can’t hold for a chat in the Terminal app, where new chats open. "
        + "Choose This Window for chats in Settings › Chats, or turn Block Internet off there or for the chat."
    /// Why a chat that is to be kept to its folder is not handed to Terminal.
    static let unkept = "Keep to This Folder is on for this project, and it can’t hold for a chat in the Terminal app, where new chats open. "
        + "Choose This Window for chats in Settings › Chats, or turn it off for the project."
    /// Reads the newest chat of a harness in a folder, then goes on with it by its id. With none there, nothing starts:
    /// Continue says so, as its button is not offered in a folder whose list has none.
    private func seek(_ harness: Harness, in folder: String, replacing: UUID?, on choice: LaunchOn) {
        guard seeking == nil else { return }
        let read = chatSource(for: harness.id), asked = touched
        seeking = Task { [weak self] in
            let found = await Histories.reading { read(folder) }
            guard let self else { return }
            self.seeking = nil
            // Another project or sheet was chosen meanwhile: what was asked for is no longer what is shown.
            guard self.touched == asked, self.path == folder, let found else { self.unswitch(replacing); return }
            let hidden = replacing == nil ? self.labels.hidden : []
            guard let newest = PickerState.newestFirst(found).first(where: { harness.arguments(.resume, session: $0.id) != nil && !hidden.contains($0.key) }) else {
                self.notice = "There is no earlier \(harness.name) chat in this folder to continue."
                self.unswitch(replacing)
                return
            }
            // Of a row the person was asked as it was to go on: its conversation is not another question.
            let row = self.terminals.chats.first { $0.id == replacing }
            self.launch("resume", chat: newest.id, tool: harness.id, topic: newest.title, replacing: row, sure: row != nil, on: choice)
        }
    }
    func openTerminal() {
        guard !launching else { return }
        launching = true
        enqueue { [self] in
            defer { launching = false }
            do { try await handoff([]); leave() } catch { notice = error.localizedDescription }
        }
    }
    /// The app has handed its work to Terminal and quits, unless chats are open in the window.
    private func leave() { if terminals.chats.isEmpty { quit() } }
    func reveal(_ project: Project) {
        // Finder is asked only for a folder that is there. One that has gone since the last look
        // is marked, as a launch marks it.
        if !folder(project.path) || !NSWorkspace.shared.open(URL(fileURLWithPath: project.path)) {
            missing.insert(project.path)
            notice = LauncherError.missing.rawValue
        }
    }
    func openInEditor(_ project: Project) {
        guard let editor, available(project.path) else { return }
        let open = services.open
        enqueue { [self] in
            if await !open(project.path, editor) {
                notice = "Could not open \(Editor.name(editor)). Check EDITOR_APP in the launcher config."
            }
        }
    }
    /// Start in the window: the engine of the selected project.
    func startServer() { startServer(engine) }
    /// Start on the notice that an engine stopped responding: the engine of that kind that chats run on.
    func startServer(_ kind: EngineKind) {
        startServer(watchedEngines.first { $0.kind == kind } ?? (engine.kind == kind ? engine : engines(kind, store)))
    }
    /// Start under a chat: the engine the chat runs on.
    func startServer(of chat: OpenChat) { startServer(chat.engine ?? engine, asked: true) }
    /// Start in the First Steps, of the engine that they are on.
    func startServer(of place: ChoicePlace) { startServer(place.engine, asked: true) }
    /// Start in the model's panel, of an engine that the chat could go on on.
    func start(_ target: any Engine) { startServer(target, asked: true) }
    /// Engines other than the window's that are being started, from a notice or under a chat that runs on one.
    private(set) var startingElsewhere: Set<String> = []
    /// `asked`: from the window, which then says when it did not work, also of another engine than its own.
    private func startServer(_ target: any Engine, asked: Bool = false) {
        guard target.has(.start) else { return }
        let own = target.identity == engine.identity, id = target.identity, asker = Asker.now
        if own {
            guard !starting else { return }
            starting = true
        } else {
            guard startingElsewhere.insert(id).inserted else { return }
        }
        let process = Process(), name = target.name
        // oMLX's own tool starts it as it always has. The app's helper finds another engine's program on
        // the PATH, which is the account's shell's, so that shell runs it, as it runs the harnesses.
        let command = target.kind == .omlx ? target.runner + ["start"]
            : [setup.shell.path] + setup.shell.arguments(target.runner + ["start"])
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())
        // Not in the folder the app was started from, which can be a project: omlx-cli ends in python -m, which takes
        // modules from there.
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        if target.kind != .omlx {
            var values = ChatEnvironment.make(setup.environment, version: setup.release)
            values["SHELLSTAR_EMBEDDED"] = nil
            process.environment = values
        }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] task in
            let failed = task.terminationStatus != 0
            Task { @MainActor in
                guard let self else { return }
                // Another engine is asked by itself. From a notice it is not the window's to tell about.
                guard own else {
                    let state = await self.ask(target)
                    // A panel that shows its models would say Stopped until it asks again, which is half a minute.
                    if state != .offline, self.lists[id] != nil { await self.list(target, for: self.tool) }
                    self.startingElsewhere.remove(id)
                    if asked, failed, state == .offline { self.say("Start \(name) in Applications, then retry.", to: asker) }
                    return
                }
                self.starting = false
                await self.refresh()
                if failed && self.catalog.state == .offline {
                    self.pendingPath = nil
                    self.say("Start \(name) in Applications, then retry.", to: asker)
                }
            }
        }
        do { try process.run() }
        catch {
            if own { starting = false; pendingPath = nil } else { startingElsewhere.remove(id) }
            if own || asked { say("Open \(name) in Applications.") }
        }
    }

    // MARK: Saving and launching

    /// A save waits for a lock that the Terminal menu can hold, and a launch waits for Terminal.
    /// Both leave the main thread and run one after the other, in the order they were asked for.
    func enqueue(_ step: @escaping @MainActor () async -> Void) {
        let previous = work
        pending += 1
        work = Task {
            await previous?.value
            await step()
            pending -= 1
        }
    }
    /// Whether a save or a launch is still on its way.
    var busy: Bool { pending > 0 }
    /// Waits for the saves and launches asked for so far, but only so long: a lock that never comes free
    /// must not keep the app from quitting. False when it gave up.
    func finished(within limit: Duration) async -> Bool {
        let deadline = ContinuousClock.now + limit
        // Also while a start looks for the conversation, or at its own engine's models.
        while busy || seeking != nil {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }
    func save(_ change: @escaping @Sendable (Store) throws -> Void) async throws {
        let store = store
        try await Task.detached(priority: .userInitiated) { try change(store) }.value
    }
    func explain(_ error: Error, _ fallback: String) -> String {
        error as? LauncherError == .locked ? LauncherError.locked.rawValue : fallback
    }
    /// Returns once everything asked for so far has finished: saves and launches, then what was
    /// asked of oMLX, git and the usage history.
    func settled() async {
        // Not for a person whom macOS asks about the Keychain.
        let end = ContinuousClock.now + .seconds(3)
        while endpointKey == .asking, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
        // Continue reads the folder's chats before it starts one.
        if let seeking { await seeking.value }
        await inkRest?.value
        while let last = work {
            await last.value
            if last == work { break }
        }
        for task in Array(changes.values) + [inspecting, measuring, lookingForOllama].compactMap({ $0 }) { await task.value }
    }

    // MARK: Model memory

    /// The changes asked for on engines that aren't the window's, or weren't when they began, and when each load did: by the engine's
    /// identity and the model (`place`).
    private(set) var changesElsewhere: [String: Transition] = [:]
    @ObservationIgnored private var startsElsewhere: [String: Date] = [:]
    /// Where the question before an unload elsewhere goes on, once it is answered.
    @ObservationIgnored private var unloadElsewhere: (engine: any Engine, tool: String)?
    private static func place(_ id: String, _ target: any Engine) -> String { target.identity + "\n" + id }
    /// What this window asked of a model and has not seen the end of, on any engine.
    func change(of id: String, on target: any Engine) -> Transition? {
        changesElsewhere[Self.place(id, target)] ?? (target.identity == engine.identity ? transitions[id] : nil)
    }
    func loading(_ model: Model) -> Bool { loading(model, on: engine) }
    func unloading(_ model: Model) -> Bool { unloading(model, on: engine) }
    func loading(_ model: Model, on target: any Engine) -> Bool { model.loading || change(of: model.id, on: target) == .loading }
    func unloading(_ model: Model, on target: any Engine) -> Bool { change(of: model.id, on: target) == .unloading }
    /// oMLX does one of these at a time. An unload asked for during a load waits behind it, longer than
    /// this app waits for the answer, and would be reported as failed while oMLX still means to do it.
    private var loadingAny: Bool { loadingAny(on: engine, catalog) }
    private func loadingAny(on target: any Engine, _ list: Catalog) -> Bool {
        list.models.contains(where: \.loading) || target.identity == engine.identity && transitions.values.contains(.loading)
            || changesElsewhere.contains { $0.value == .loading && $0.key.hasPrefix(target.identity + "\n") }
    }
    /// Whether Load or Unload can be asked for a model right now. One that is too small for Claude Code
    /// is not worth loading, but it can still be taken out of memory. Unload waits until no model is loading.
    /// Whether the engine loads and unloads models on request. One that does not, as a server of one model, has
    /// no Load or Unload buttons at all: the model it serves is the one it has loaded.
    var loadable: Bool { engine.capabilities.contains(.loadUnload) }
    /// The same for one model: a model that is served as long as its server runs has neither button.
    func loadable(_ model: Model, on target: (any Engine)? = nil) -> Bool { (target ?? engine).has(.loadUnload) && !model.served }
    func canChange(_ model: Model) -> Bool { canChange(model, on: engine, in: catalog) }
    func canChange(_ model: Model, on target: any Engine, in list: Catalog) -> Bool {
        target.has(.loadUnload) && !model.served && list.state == .ready && change(of: model.id, on: target) == nil && !model.loading
            && (model.loaded ? !loadingAny(on: target, list) : !model.blocked && !model.cloud)
    }
    /// The tooltip of the Load or Unload button: what it does, or what it is waiting for.
    func hint(_ model: Model) -> String { hint(model, on: engine, in: catalog) }
    func hint(_ model: Model, on target: any Engine, in list: Catalog) -> String {
        guard model.loaded else { return "Load the model now" + (Self.usual(model, in: list).map { ". It takes " + $0 } ?? "") }
        return change(of: model.id, on: target) == nil && loadingAny(on: target, list) ? "\(target.name) is loading a model. Unload this one when that has finished."
            : "Free the memory this model uses"
    }
    /// Why an unload that was asked for is not sent after all. The model stays loaded and can be asked again.
    private func hold(_ id: String, _ reason: String) {
        transitions[id] = nil
        say("\(id) is still loaded: " + reason)
    }
    private var loadFirst: String { Self.loadFirst(engine) }
    private static func loadFirst(_ target: any Engine) -> String { "\(target.name) began to load a model. Unload when that has finished." }
    /// The state of a model, then its memory, then its speed. A narrow window shows as many as fit.
    func facts(_ model: Model) -> [String] {
        let state = model.blocked ? "Unavailable" : !model.loaded && !catalog.fits(model) ? "Too large" : model.availability
        return [state, model.cloud && !model.blocked ? model.reason : catalog.memory(model), model.slowness, speed(model)?.text ?? ""].filter { !$0.isEmpty }
    }
    func explanation(_ model: Model) -> String { explanation(model, on: engine, in: catalog) }
    /// Of a model of any engine, by its list. How fast it is only the window's own engine has said.
    func explanation(_ model: Model, on target: any Engine, in catalog: Catalog) -> String {
        if model.blocked { return model.reason }
        if let remote = model.remote { return "Runs at \(remote), not on this Mac: every prompt, file and reply of a chat goes there" }
        var parts: [String] = []
        if let bytes = model.memory {
            parts.append(catalog.weighs(model) ? "Its weights \(model.loaded ? "take" : "need") \(Catalog.bytes(bytes)) of memory, and its context more"
                         : model.loaded ? "Uses \(Catalog.bytes(bytes)) of memory" : "Needs about \(Catalog.bytes(bytes)) of memory")
        }
        if let ceiling = catalog.ceiling {
            parts.append("\(target.name) allows its models \(Catalog.bytes(ceiling)) and has \(Catalog.bytes(catalog.used)) in use")
            if !model.loaded, let size = model.size, size <= ceiling, size > ceiling - catalog.used {
                parts.append("Loading it makes \(target.name) unload another model")
            }
        }
        if let outside = model.outside { parts.append("\(outside)% of it is on the processor, not in graphics memory, which is slower") }
        if let total = catalog.together { parts.append("All models \(target.name) has loaded take \(Catalog.bytes(total))") }
        if target.identity == engine.identity, let speed = speed(model) {
            parts.append("Typically generates \(Speed.rounded(speed.generation)) tokens a second"
                + (speed.prompt.map { " and reads \(Speed.rounded($0))" } ?? "") + " (last 7 days)")
        }
        return parts.isEmpty ? model.availability : parts.joined(separator: " · ")
    }
    /// What to say while a model loads. A time is named only when oMLX has measured earlier loads,
    /// and never as a percentage: the estimate is not that good.
    nonisolated static func progress(elapsed: TimeInterval, usual: TimeInterval?) -> String {
        left(elapsed: elapsed, usual: usual).map { "Loading… " + $0 } ?? "Loading…"
    }
    /// "about 15 s left". Nil where nothing is known of it.
    nonisolated static func left(elapsed: TimeInterval, usual: TimeInterval?) -> String? {
        guard let usual, usual >= 1 else { return nil }
        let left = usual - elapsed
        guard left >= 1 else { return "longer than usual" }
        return about(left) + " left"
    }
    /// "about 20 s", in steps of five seconds, and from there on in minutes.
    nonisolated static func about(_ time: TimeInterval) -> String {
        "about " + (time < 55 ? "\(max(1, Int((time / 5).rounded(.up))) * 5) s" : "\(Int((time / 60).rounded())) min")
    }
    /// How long a model that isn't loaded takes to load, before one asks for it. Nil until its engine has timed a load.
    static func usual(_ model: Model, in list: Catalog) -> String? { list.loadTime(model).flatMap { $0 < 1 ? nil : about($0) } }
    func progress(_ model: Model, at date: Date = Date()) -> String {
        PickerState.progress(elapsed: loadStarts[model.id].map { date.timeIntervalSince($0) } ?? 0, usual: catalog.loadTime(model))
    }
    /// How long a load has gone on, as far as the window or the engine knows, and how long it usually takes.
    func loadTimes(_ model: Model, on target: any Engine, in list: Catalog) -> ModelWord.Loads {
        let own = target.identity == engine.identity ? loadStarts[model.id] : nil
        return .init(since: model.since ?? startsElsewhere[Self.place(model.id, target)] ?? own, usual: list.loadTime(model))
    }
    /// Loads a model that is on disk and unloads one that is in memory.
    func toggleLoaded(_ id: String) {
        guard let model = catalog.models.first(where: { $0.id == id }), canChange(model) else { return }
        say("")
        guard model.loaded else {
            // Another chat may be at work on the model that Splash has now.
            if engine.kind == .splash { start(id, on: engine, for: tool, asks: true, wakes: true) } else { start(.load, id) }
            return
        }
        // Unloading stops whatever oMLX is answering, so find out first whether anything is.
        transitions[id] = .checking
        let activity = services.activity, asked = touched, engine = engine
        // The chats on this engine that run on the model, as they are when Unload is chosen.
        let using = terminals.chats.filter { $0.running && $0.mode != .update && ($0.engine?.identity ?? engine.identity) == engine.identity
                                             && own($0).contains(id) }.map(\.harness.name)
        changes[id] = Task {
            let active = await activity(engine)
            // oMLX can take seconds to say, and the window is not held meanwhile.
            if loadingAny { hold(id, loadFirst) }
            else if active == 0 { await carryOut(.unload, id, on: engine) }
            // One question at a time. A second unload that needs one is dropped, not left hanging.
            else if unloadRequest != nil { transitions[id] = nil }
            else if stands(asked) {
                let loaded = catalog.models.filter(\.loaded).count + catalog.unlisted
                unloadAsked = engine.identity
                unloadRequest = UnloadRequest(id: id, active: active, shared: loaded > 1, engine: engine.name,
                                              tells: engine.capabilities.contains(.busy), chats: using)
            } else {
                // The question belongs over the screen and the project it was asked from. Those have gone:
                // another sheet has no place for it, and would lose its keys to a question nobody sees.
                hold(id, "\(engine.name) may be answering a request. Choose Unload again to decide.")
            }
        }
    }
    /// Whether a question that took a moment still belongs over what it was asked from: over the main window's screen and project as they
    /// were, or over the First Steps while they are open.
    private func stands(_ asked: Int) -> Bool { Asker.now == .steps ? firstSteps.open : touched == asked }
    /// The answer names its request, because the question may have been taken down a moment before it arrives.
    func confirmUnload(_ answered: UnloadRequest? = nil) {
        guard let request = answered ?? unloadRequest else { return }
        unloadRequest = nil
        if let there = request.elsewhere {
            guard let (target, tool) = unloadElsewhere, target.identity == there else { return }
            unloadElsewhere = nil
            if let next = request.next {
                // The same model again has another context window.
                if next == request.id, let splash = target as? SplashEngine { let asker = asker; Task { await restart(next, on: splash, for: tool, asker: asker) } } else { start(next, on: target, for: tool, wakes: true) }
                return
            }
            if loadingAny(on: target, catalog(of: target, for: tool)) { holdElsewhere(request.id, target) } else { startElsewhere(.unload, request.id, on: target, for: tool) }
            return
        }
        // An answer that comes twice, or after the model was given other work, starts nothing. Nor does one that
        // comes after the window went over to another engine: its models are not the ones asked about.
        guard [nil, .checking].contains(transitions[request.id]), unloadAsked == engine.identity else { return }
        if loadingAny { hold(request.id, loadFirst) } else { start(.unload, request.id) }
    }
    func cancelUnload() {
        guard let request = unloadRequest else { return }
        unloadRequest = nil
        guard request.elsewhere == nil else {
            // Which engine it was about is kept: the question may close a moment before its answer comes.
            if request.next == nil, let target = unloadElsewhere?.engine { changesElsewhere[Self.place(request.id, target)] = nil }
            if let next = request.next { declineSplash(next) }
            return
        }
        transitions[request.id] = nil
    }
    private func start(_ change: Catalog.Change, _ id: String) {
        // Set now, so that a second click before the task runs finds the model taken.
        transitions[id] = change == .load ? .loading : .unloading
        let engine = engine
        changes[id] = Task { await carryOut(change, id, on: engine) }
    }
    /// A load can take minutes, so it does not queue with the saves and launches.
    /// Asks `engine`, the one the change was chosen on: the window may go over to another while it waits.
    private func carryOut(_ change: Catalog.Change, _ id: String, on engine: any Engine) async {
        guard engine.identity == self.engine.identity else { changesElsewhere[Self.place(id, engine)] = nil; return }
        transitions[id] = change == .load ? .loading : .unloading
        if change == .load { loadStarts[id] = Date() }
        let outcome = await (change == .load ? services.load : services.unload)(engine, id)
        // The window shows another engine now: its list, its notice and its buttons are not this change's.
        guard engine.identity == self.engine.identity else { return await overElsewhere(change, id, outcome, on: engine, for: tool) }
        // It went to another and came back meanwhile.
        changesElsewhere[Self.place(id, engine)] = nil
        switch outcome {
        case .done: catalog.mark(id, loaded: change == .load)
        case .failed(let message): say(Self.named(message, id))
        case .pending: break
        }
        await renew()
        // oMLX said it is still stopping replies. Wait for the model to go, but not for ever.
        for _ in 0 ..< 30 where outcome == .pending && catalog.model(id)?.loaded == true {
            try? await Task.sleep(for: .milliseconds(700))
            await renew()
        }
        // The window may have gone to another engine while the list was asked for, and taken the change along as one of this one's.
        (transitions[id], changesElsewhere[Self.place(id, engine)], startsElsewhere[Self.place(id, engine)]) = (nil, nil, nil)
    }

    /// Any model can be loaded, not only the chosen one: a sentence about "this model" says which.
    private static func named(_ message: String, _ id: String) -> String { message.replacingOccurrences(of: "this model", with: id) }

    // MARK: Model memory on another engine

    /// Loads or unloads a model of any engine, as far as that one does it, for the model's panel. On the window's own it is
    /// `toggleLoaded`; elsewhere it asks the same before a reply would stop.
    func toggleLoaded(_ id: String, on target: any Engine, for tool: String) {
        guard target.identity != engine.identity else { return toggleLoaded(id) }
        let list = catalog(of: target, for: tool), place = Self.place(id, target)
        guard let model = list.models.first(where: { $0.id == id }), canChange(model, on: target, in: list) else { return }
        say("")
        guard model.loaded else {
            return target.kind == .splash ? start(id, on: target, for: tool, asks: true, wakes: true) : startElsewhere(.load, id, on: target, for: tool)
        }
        changesElsewhere[place] = .checking
        let activity = services.activity, asked = touched
        let using = terminals.chats.filter { $0.running && $0.mode != .update && $0.engine?.identity == target.identity && ($0.conversation?.model ?? $0.model) == id }.map(\.harness.name)
        changes[place] = Task {
            let active = await activity(target), now = catalog(of: target, for: tool)
            if loadingAny(on: target, now) { holdElsewhere(id, target) }
            else if active == 0 { await carryOutElsewhere(.unload, id, on: target, for: tool) }
            else if unloadRequest != nil { changesElsewhere[place] = nil }
            else if stands(asked) {
                unloadElsewhere = (target, tool)
                unloadRequest = UnloadRequest(id: id, active: active, shared: now.models.filter(\.loaded).count + now.unlisted > 1, engine: target.name,
                                              tells: target.has(.busy), chats: using, elsewhere: target.identity)
            } else {
                changesElsewhere[place] = nil
                say("\(id) is still loaded: \(target.name) may be answering a request. Choose Unload again to decide.")
            }
        }
    }
    private func holdElsewhere(_ id: String, _ target: any Engine) {
        changesElsewhere[Self.place(id, target)] = nil
        say("\(id) is still loaded: " + Self.loadFirst(target))
    }
    private func startElsewhere(_ change: Catalog.Change, _ id: String, on target: any Engine, for tool: String) {
        // Set now, so that a second click before the task runs finds the model taken.
        changesElsewhere[Self.place(id, target)] = change == .load ? .loading : .unloading
        changes[Self.place(id, target)] = Task { await carryOutElsewhere(change, id, on: target, for: tool) }
    }
    private func carryOutElsewhere(_ change: Catalog.Change, _ id: String, on target: any Engine, for tool: String) async {
        changesElsewhere[Self.place(id, target)] = change == .load ? .loading : .unloading
        if change == .load { startsElsewhere[Self.place(id, target)] = Date() }
        let outcome = await (change == .load ? services.load : services.unload)(target, id)
        if case .failed(let message) = outcome { say(Self.named(message, id)) }
        await overElsewhere(change, id, outcome, on: target, for: tool)
    }
    /// Starts Splash with a model for a chat, or for the person who has just chosen it. The panel, the field and the chats say that it loads.
    /// What came of it is the caller's to say. `wakes`: a model that has gone to rest is loaded again, which a message does by itself.
    /// `again`: Splash starts anew with the model that it has.
    func bring(_ id: String, on target: any Engine, for tool: String, wakes: Bool = false, again: Bool = false) async -> Outcome {
        let place = Self.place(id, target)
        if changesElsewhere[place] == nil { (changesElsewhere[place], startsElsewhere[place]) = (.loading, Date()) }
        let outcome = if again, let splash = target as? SplashEngine { await splash.again(id) } else { await wakes ? target.change(.load, id) : target.prepare(id) }
        if outcome == .done, splashDesk.chosen?.model == id { splashDesk.chosen = nil }
        await overElsewhere(.load, id, outcome, on: target, for: tool)
        return outcome
    }
    /// Asks before Splash goes over from a model that a chat is at work on to another. Without a chat it is somebody whom the window doesn't know,
    /// and `active` is what Splash says of that.
    func askSwitch(from id: String, to next: String, on target: any Engine, for tool: String, chats: [String], active: Int? = nil) {
        guard unloadRequest == nil else { return }
        unloadElsewhere = (target, tool)
        unloadRequest = UnloadRequest(id: id, active: active, engine: target.name, chats: chats, elsewhere: target.identity, next: next)
    }
    /// The end of a change on an engine that isn't the window's, or wasn't when it began.
    private func overElsewhere(_ change: Catalog.Change, _ id: String, _ outcome: Outcome, on target: any Engine, for tool: String) async {
        let place = Self.place(id, target)
        if outcome == .done {
            lists[target.identity]?.mark(id, loaded: change == .load)
            if target.identity == engine.identity { catalog.mark(id, loaded: change == .load) }
        }
        func again() async {
            if target.identity == engine.identity { return await renew() }
            // An answer that is on its way may be from before the change.
            await listings[target.identity]?.task.value
            if lists[target.identity] != nil { await list(target, for: tool) }
        }
        await again()
        // It said that it is still stopping replies. Wait for the model to go, but not for ever.
        for _ in 0 ..< 30 where outcome == .pending && catalog(of: target, for: tool).model(id)?.loaded == true {
            try? await Task.sleep(for: .milliseconds(700))
            await again()
        }
        (changesElsewhere[place], startsElsewhere[place]) = (nil, nil)
    }
    /// The window goes over to another engine. What it asked of this one goes on there, and the panel still says so.
    private func leaveChanges(on last: any Engine) {
        for (id, change) in transitions where change != .checking {
            changesElsewhere[Self.place(id, last)] = change
            startsElsewhere[Self.place(id, last)] = loadStarts[id]
        }
    }

    // MARK: Open chats

    /// Starts a chat in the window, in the place of `replacing` when that chat is still open and has ended, or has
    /// stopped and is to go on with another model, or had Block Internet or Quiet switched (`switched`). A program that
    /// still runs there is ended first. `switches`: Block Internet and Quiet for the chat.
    @discardableResult
    private func open(_ mode: ChatMode, in path: String, model: String, tool: String, session: String?, engine: any Engine,
                      words: [String] = [], first: String? = nil, replacing: OpenChat?, switches: NetSwitches = NetSwitches(),
                      switched: NetworkRestart? = nil) throws -> OpenChat {
        let kept = try fenceRun(in: path, tool: tool, session: session, chat: replacing, switches: switches)
        let launch = try ChatLaunch.make(mode: mode, path: path, model: model, tool: tool, session: session, engine: engine,
                                         switches: switches, words: words, first: first, fence: kept.map { .kept($0.ask()) } ?? .off, terminal: true, setup: setup)
        notice = ""
        if let replacing, replacing.over || replacing.trouble != nil || switched != nil,
           terminals.chats.contains(where: { $0 === replacing }) {
            leaveCounts(of: replacing, goesOn: mode == .resume && session != nil && session == replacing.conversationID && model == replacing.model)
            // Another conversation in the row is another chat: a site let through for the one before stays behind.
            if mode != .resume || session == nil || session != replacing.conversationID { takePasses(replacing.id, tool, session) }
            terminals.restart(replacing, launch, mode: mode, model: model, tool: tool, session: session, engine: engine)
            // The tabs stay, and the new run's agent starts on the one the pane shows.
            browsers.restarted(replacing.id)
            network.set(replacing.id, switches)
            fenced(replacing, by: kept)
            if launch.network == nil { network.unwatched.insert(replacing.id) } else { network.unwatched.remove(replacing.id) }
            if let note = switched?.note, mode == .new { notice = note }
            return replacing
        } else {
            let chat = terminals.open(launch, mode: mode, model: model, tool: tool, session: session, engine: engine)
            network.set(chat.id, switches)
            fenced(chat, by: kept)
            if launch.network == nil { network.unwatched.insert(chat.id) } else { network.unwatched.remove(chat.id) }
            return chat
        }
    }
    /// Shows an open chat in the detail area. Its project becomes the selected one, as far as it is still listed.
    func show(_ chat: OpenChat, focus: Bool = false) {
        guard terminals.chats.contains(where: { $0 === chat }) else { return }
        if screen != .projects { show(.projects) }
        drafts.passing = nil
        laterShown = nil
        // The one that is shown already: to what it asks. Another one opens there.
        if focus, terminals.shownID == chat.id { chat.conversation?.lead() }
        terminals.show(chat, focus: focus)
        // The line under the chat is about this one now.
        if chatFacts[chat.id] == nil { Task { await observe() } }
        lookAtGit([chat])
        touched &+= 1
        if projects.contains(where: { $0.path == chat.folder }) { path = chat.folder }
        notice = ""
        pendingPath = nil
        searching = false
    }
    /// Makes a chat's project the selected one, and lists it again when it was removed meanwhile.
    func adopt(_ chat: OpenChat) -> Bool {
        guard selected?.path != chat.folder else { return true }
        guard folder(chat.folder) else { notice = LauncherError.missing.rawValue; return false }
        if !projects.contains(where: { $0.path == chat.folder }) {
            staged = [Project(path: chat.folder)]
            reload()
        }
        touched &+= 1
        path = chat.folder
        return selected != nil
    }
    /// A chat that started again while the person was elsewhere had its project chosen for it: theirs is chosen again, one
    /// that nothing was started in yet too.
    func goBack(to place: String) {
        guard path != place else { return }
        if let shown = terminals.shown, shown.folder == place { _ = adopt(shown); return }
        if !projects.contains(where: { $0.path == place }) {
            guard folder(place) else { return }
            staged = [Project(path: place)]
            reload()
        }
        touched &+= 1
        path = place
    }
    /// The buttons under an ended chat. What they start takes that chat's place.
    /// Resume goes on with the conversation that ran in the row, when that is known, and otherwise with the folder's
    /// newest, or where that may be another chat's, with the one the person chooses from the list. Always in the harness
    /// the row ran in, whichever one the project uses now: a chat opened from the list may be of another. Two chats in
    /// one folder each get their own back that way.
    /// A chat that moved from the Chat view starts again in the mode and at the effort the move gave it.
    func resume(in chat: OpenChat) {
        guard settled(chat) else { return }
        let own = resumes(chat) ? chat.session : nil, tool = chat.tool, words = Self.unnamed(chat.moveWords)
        guard adopt(chat) else { return }
        if own == nil, !newestIsOwn(chat) { return chat.unknown ? goOn(chat) { [self] in pick(for: chat) } : pick(for: chat) }
        // It keeps its name until the harness gives its terminal one.
        let topic = SidebarWords.given(chat) ?? ""
        // Claude Code says a conversation's id as it starts, and writes it down with the first message. Before that there is
        // nothing to go on with, and it would end with "No conversation found": it begins the conversation again, by its id.
        if let own, ChatSurface.named.contains(tool), !services.recorded(tool, chat.folder, own) {
            launch("new", tool: tool, topic: topic, words: words + [Self.naming, own], replacing: chat)
            return
        }
        if let own { launch("resume", chat: own, tool: tool, topic: topic, words: words, replacing: chat) } else { launch("continue", tool: tool, topic: topic, replacing: chat) }
    }
    /// Claude Code's word for the id of a new conversation, and a run's words without it, for the next start.
    static let naming = "--session-id"
    static func unnamed(_ words: [String]) -> [String] {
        guard let index = words.firstIndex(of: naming) else { return words }
        return Array(words[..<index] + words[(index + 1)...].dropFirst())
    }
    /// The harness's own list of its chats, in the chat that the list was opened for where that has ended, else in a new one.
    func resumeInPicker() {
        let row = terminals.chats.first { $0.id == requestedReplacing && $0.over }
        show(.projects)
        launch("resume", replacing: row?.tool == tool ? row : nil)
    }
    /// Goes on with a chat that began a new conversation nobody knows (`OpenChat.unknown`). Nothing was said in it: it
    /// begins anew, as the folder's newest conversation is an older one, and the person's next words would go there. The
    /// one conversation that came since is its own; of several the person chooses. Where nothing tells, as `otherwise` says.
    private func goOn(_ chat: OpenChat, on choice: LaunchOn = .its, otherwise: @escaping @MainActor () -> Void) {
        guard silent(chat) else { return otherwise() }
        guard seeking == nil else { return unswitch(chat.id) }
        let asked = touched, folder = path, run = chat.began
        seeking = Task { [weak self] in
            guard let whose = await self?.whose(chat), let self else { return }
            self.seeking = nil
            // Another project or sheet was chosen meanwhile, or the chat was closed, moved or started again: what was
            // asked for is no longer what is shown.
            guard self.touched == asked, self.path == folder, chat.moving == nil, chat.began == run,
                  self.terminals.chats.contains(where: { $0 === chat }) else { return self.unswitch(chat.id) }
            // The mode and the effort that a move gave it stay.
            let words = Self.unnamed(chat.moveWords)
            switch whose {
            case .nobody: self.launch("new", tool: chat.tool, words: words, replacing: chat, on: choice)
            case .own(let own): self.launch("resume", chat: own.id, tool: chat.tool, topic: own.title, words: words, replacing: chat, on: choice)
            case .several: self.pick(for: chat)
            case .untold: otherwise()
            }
            if !self.launchPending { self.unswitch(chat.id) }
        }
    }
    /// Whether nothing the app heard of a chat shows that something was said in it. Called by what was said, or at work on
    /// a turn, it was, whether a record says so or not: Copilot CLI and Oh My Pi write one as they end.
    private func silent(_ chat: OpenChat) -> Bool { SidebarWords.given(chat) == nil && !chat.worked }
    /// What the harness's records say of the conversation of a chat that nobody knows it of.
    enum Whose {
        /// Nothing was said yet.
        case nobody
        case own(Chat)
        /// One or more came since that may be another program's.
        case several
        /// They say nothing: the app can't read them, or the chat did not begin a new conversation in this run.
        case untold
    }
    /// By the conversations of its harness in the folder since its run began, but those of the other chats here.
    func whose(_ chat: OpenChat) async -> Whose {
        guard chat.unknown, silent(chat) else { return .untold }
        guard Histories.readable.contains(chat.tool) else { return chat.wrote ? .untold : .nobody }
        guard let began = chat.began else { return .untold }
        let read = chatSource(for: chat.tool), folder = chat.folder, others = Set(terminals.beside(chat).compactMap(\.conversationID))
        guard let found = await Histories.reading({ read(folder) }) else { return .untold }
        let since = found.filter { max($0.time, $0.written ?? $0.time) > began.addingTimeInterval(-1) && !others.contains($0.id) }
        guard let first = since.first else { return .nobody }
        let named = harness(chat.tool).arguments(.resume, session: first.id) != nil
        return since.count == 1 && chat.wrote && newestIsOwn(chat) && named ? .own(first) : .several
    }
    /// Whether the folder's newest conversation can be taken for the chat's own: no other chat of its harness is open
    /// there, or was since this one began.
    func newestIsOwn(_ chat: OpenChat) -> Bool { !chat.mixed && terminals.beside(chat).isEmpty }
    /// The project's earlier chats, for the person to choose the one that goes on in the chat's place.
    private func pick(for chat: OpenChat) {
        show(.chats)
        guard screen == .chats else { return }
        requestedReplacing = chat.id
        notice = "The app does not know which conversation ran in this chat, and there is more than one \(harness(chat.tool).name) chat here. Choose it from the list."
    }
    /// Whether Resume under an ended chat can start anything: its own conversation, or the folder's newest of its harness,
    /// with the harness's own way to continue or by its id.
    func goesOn(_ chat: OpenChat) -> Bool {
        let harness = harness(chat.tool)
        return chat.mode != .update && (resumes(chat) || harness.continuesItself || harness.continuesByID)
    }
    func restart(_ chat: OpenChat) { if settled(chat), adopt(chat) { launch("new", replacing: chat) } }
    /// Whether the chat can take another run. One that is being moved goes on by itself once what ran in it has gone,
    /// and a second start would open its conversation twice. The notice says so.
    private func settled(_ chat: OpenChat) -> Bool {
        guard chat.moving != nil else { return true }
        notice = OpenChat.stillMoving
        return false
    }

    // MARK: After a chat stopped

    /// Types the harness's command that compacts the conversation into the chat, and gives the chat the keyboard,
    /// for the person to send it with Return.
    func compact(_ chat: OpenChat) {
        guard chat.compact() else { return }
        // The command waits in the terminal for Return: an expanded browser gives the terminal back.
        browsers.expand(chat.id, false, keysInTerminal: false)
        if terminals.shown === chat { terminals.focus() }
    }
    /// Whether Resume with Another Model is offered: under a chat that ended by itself, or over one whose turn
    /// stopped or that may be going in circles while its program runs, when the project's harness can go on with a
    /// conversation.
    func resumesElsewhere(_ chat: OpenChat) -> Bool {
        guard !chat.dormant, goesOn(chat), resumes(chat) || newestIsOwn(chat) else { return false }
        return chat.running ? chat.trouble != nil || chat.stuck != nil : chat.stop != nil || chat.halted
    }
    /// Resume with Another Model: the model sheet, and with the model chosen there the chat's conversation goes on
    /// in its place, as Resume does. A program that still runs in it ends then, not before.
    func resumeElsewhere(_ chat: OpenChat) {
        guard resumesElsewhere(chat), settled(chat) else { return }
        let own = resumes(chat) ? chat.session : nil
        guard adopt(chat) else { return }
        show(.models)
        guard screen == .models else { return }
        requestedMode = own == nil ? "continue" : "resume"
        requestedChat = own
        requestedTool = chat.tool
        requestedReplacing = chat.id
    }
    /// Resume with Another Model for a chat in Chat mode: its program starts again in the Chat view on the same
    /// conversation, on the model chosen, once the one that runs has gone. One whose program does not run starts on it
    /// with the next message.
    private func resumeInChat(_ chat: OpenChat, on model: Model, _ runs: any Engine) {
        let harness = harness(chat.tool)
        // The models were checked against the project's harness. Another one may need a larger context window.
        if harness.id != tool, let floor = harness.minimum, let limit = model.limit, limit < floor {
            notice = "\(harness.name) needs a model with a context window of at least \(Catalog.size(floor)), and \(model.id) has \(Catalog.size(limit))."
            return
        }
        notice = ""
        chatFacts[chat.id] = nil
        chatContext[chat.id] = nil
        rolloutContext[chat.id] = nil
        carriedContext[chat.id] = nil
        chat.limit = model.limit
        // The person chose it. Its next look says the same.
        if let session = chat.conversationID { note(home: home(of: runs, model: model.id, harness: chat.tool, session: session)) }
        Task { await chat.restartChat(model: model.id, engine: runs) }
    }
    /// A chat in the Chat view goes on on another engine, with a model of that one: its program starts again on the same
    /// conversation, and one that doesn't run starts there with the next message. The project keeps its engine. What is in
    /// the way is said, and the chat stays as it is.
    /// To another computer it goes only once the person `agreed`: all that was said in it goes along.
    func move(_ chat: OpenChat, to id: String, on target: any Engine, agreed: Bool = false) async -> String? {
        guard settled(chat) else { return OpenChat.stillMoving }
        if let refusal = moveRefusal(chat, to: target) { return refusal }
        guard let model = catalog(of: target, for: chat.tool).model(id), !model.blocked else { return "\(id) is not on \(target.name) any more." }
        // A chat kept off the internet, or with its sites chosen, may not run there. Asked before anything ends.
        await networks.ready()
        if let problem = await startProblem(chat.tool, network.next(chat.id), target, [model.id], for: chat) { return problem }
        if let refusal = moveRefusal(chat, to: target) { return refusal }
        if !agreed, chat.conversation?.fresh == false, let host = outsideHost(of: target, model: id), !went(to: host, session: nil, harness: chat.tool, row: chat) {
            outsideRequest = OutsideRequest(what: .move(chat: chat.id, model: id, engine: target.kind), host: host)
            return nil
        }
        resumeInChat(chat, on: model, target)
        return nil
    }
    /// The models a chat runs on, by oMLX's names: the one it was started with, the one that gave its newest
    /// reply, and for Claude Code the tier models oMLX sets for it.
    func own(_ chat: OpenChat) -> [String] {
        var names = [catalog.model(chat.model)?.id ?? chat.model]
        if let reply = StatusItem.model(launched: chat.model, facts: chatFacts[chat.id], catalog: catalog) { names.append(reply.id) }
        if chat.tool == Harness.standard { names += (catalog.source?.roles ?? []).map { catalog.model($0.1)?.id ?? $0.1 } }
        return names.reduce(into: [String]()) { if !$1.isEmpty && !$0.contains($1) { $0.append($1) } }
    }
    /// The loaded models a chat does not run on, in oMLX's order: what Unload Other Models offers to unload.
    /// None for a chat on another engine: the window unloads its own engine's, which gives that one no memory back.
    func others(of chat: OpenChat) -> [String] {
        guard loadable, otherEngine(of: chat) == nil else { return [] }
        let own = Set(own(chat))
        return catalog.models.filter { $0.loaded && !$0.served && !own.contains($0.id) }.map(\.id)
    }
    /// Asks before the models a chat does not run on are unloaded, naming them.
    func requestUnloadOthers(_ chat: OpenChat) {
        let models = others(of: chat)
        guard catalog.state == .ready, !models.isEmpty, terminals.chats.contains(where: { $0 === chat }) else { return }
        let elsewhere = Set(terminals.chats.filter { $0 !== chat && !$0.over }.flatMap(own))
        othersAsked = engine.identity
        unloadOthersRequest = UnloadOthers(chat: chat.id, models: models,
                                           kept: own(chat).filter { catalog.model($0)?.loaded == true },
                                           shared: models.filter(elsewhere.contains), engine: engine.name)
    }
    /// The answer names its request, because the question may have been taken down a moment before it arrives.
    func confirmUnloadOthers(_ answered: UnloadOthers? = nil) {
        guard let request = answered ?? unloadOthersRequest else { return }
        unloadOthersRequest = nil
        // A model that has gone since, or that has other work now, is left alone. So is every one, once the window
        // has gone over to another engine.
        let models = request.models.filter { transitions[$0] == nil && catalog.model($0)?.loaded == true }
        guard !models.isEmpty, othersAsked == engine.identity else { return }
        if loadingAny { notice = loadFirst; return }
        // oMLX takes one change at a time. All are marked at once, so that their buttons wait meanwhile.
        for id in models { transitions[id] = .unloading }
        let engine = engine
        let task = Task { for id in models { await carryOut(.unload, id, on: engine) } }
        for id in models { changes[id] = task }
    }
    func cancelUnloadOthers() { unloadOthersRequest = nil }
    /// A running chat is asked about first, and so is one whose composer holds something that wasn't sent: that goes with it. Any other
    /// that has ended just goes.
    func requestClose(_ chat: OpenChat) {
        if chat.over, !chat.holdsUnsent { close(chat) } else { closeRequest = chat.id }
    }
    func confirmClose(_ answered: OpenChat.ID? = nil) {
        let id = answered ?? closeRequest
        closeRequest = nil
        if let chat = terminals.chats.first(where: { $0.id == id }) { close(chat) }
    }
    func cancelClose() { closeRequest = nil }
    private func close(_ chat: OpenChat) {
        let place = sidebarPlace(of: chat.folder), shown = terminals.shownID == chat.id
        chat.away?.back()
        aways.forget(chat)
        if leavingAlone == chat.id { leavingAlone = nil }
        terminals.close(chat)
        // Its project keeps its place in the sidebar. A chat in a worktree was listed under its repository, whose page
        // is shown then: the worktree's own folder is not in the list.
        stays.insert(place)
        if shown, place != chat.folder, projects.contains(where: { $0.path == place }) { touched &+= 1; path = place }
        browsers.close(chat.id)
        network.forget(chat.id)
        let id = chat.id
        Task.detached(priority: .utility) { ProcessKin.shared.forget(id) }
        networkRestarts[chat.id] = nil
        switchWatches.removeValue(forKey: chat.id)?.cancel()
        // Its project's details show what it left: the changed files and the conversation to resume.
        if chat.folder == path { loadChats(); inspect() }
        chatFacts[chat.id] = nil
        chatContext[chat.id] = nil
        rolloutContext[chat.id] = nil
        carriedContext[chat.id] = nil
        contextCounters[chat.id] = nil
        startWarnings[chat.id] = nil
        if closeRequest == chat.id { closeRequest = nil }
    }
    func setFontSize(_ size: Int) {
        let next = TerminalFont.clamped(size)
        guard next != terminals.fontSize else { return }
        terminals.setFontSize(next)
        fontSaves += 1
        enqueue { [self] in
            defer { fontSaves -= 1 }
            do { try await save { try $0.setFontSize(next) } }
            catch {
                // The menu and the Settings window both change it. Each says so where it is seen.
                notice = explain(error, "Could not save the text size.")
                settingsNotice = notice
            }
        }
    }
    /// Asks macOS which fonts there are. The Settings window does, each time it opens.
    func listFonts() {
        Task {
            // The first look at every installed font takes a moment, so it happens away from the main thread.
            let found = await Task.detached { TerminalFont.families() }.value
            if fontFamilies != found { fontFamilies = found }
        }
    }
    /// The font of every chat's terminal. `TerminalFont.system` is the one macOS brings.
    func setFontFamily(_ family: String) {
        let previous = terminals.fontFamily
        guard family != previous else { return }
        terminals.setFontFamily(family)
        fontSaves += 1
        enqueue { [self] in
            defer { fontSaves -= 1 }
            do { try await save { try $0.setFontFamily(family) }; settingsNotice = "" }
            catch {
                terminals.setFontFamily(previous)
                settingsNotice = explain(error, "Could not save your preference.")
            }
        }
    }
    func setStatusBar(_ on: Bool) {
        let previous = statusBar
        guard on != previous else { return }
        statusBar = on
        barSaves += 1
        enqueue { [self] in
            defer { barSaves -= 1 }
            do { try await save { try $0.setStatusBar(on) }; settingsNotice = "" }
            catch {
                statusBar = previous
                settingsNotice = explain(error, "Could not save your preference.")
            }
        }
        if on { Task { await observe() } }
    }
    /// Turns one fact of the status bar on or off. Settings and the bar's own menu both do.
    func setStatusItem(_ kind: StatusItem.Kind, _ on: Bool) {
        setStatusItems(StatusItem.Kind.toggled(statusItems, kind, on: on))
    }
    /// What the status bar shows, in its order.
    func setStatusItems(_ next: [StatusItem.Kind]) {
        let previous = statusItems
        guard next != previous else { return }
        statusItems = next
        itemSaves += 1
        enqueue { [self] in
            defer { itemSaves -= 1 }
            do { try await save { try $0.setStatusItems(next) }; settingsNotice = "" }
            catch {
                // A choice made since stands. This one is undone only while it is still the last.
                if statusItems == next { statusItems = previous }
                settingsNotice = explain(error, "Could not save your preference.")
            }
        }
        // The chat's own facts are read now and then. Asked for again, they show at once.
        if next.contains(where: { !$0.load && !previous.contains($0) }) { Task { await observe() } }
    }
    func setMenuBar(_ on: Bool) {
        let previous = menuBar
        guard on != previous else { return }
        menuBar = on
        menuSaves += 1
        enqueue { [self] in
            defer { menuSaves -= 1 }
            do { try await save { try $0.setMenuBar(on) }; settingsNotice = "" }
            catch {
                menuBar = previous
                settingsNotice = explain(error, "Could not save your preference.")
            }
        }
    }

    // MARK: Commands

    /// Whether the selected project and oMLX allow a command right now. While a chat is shown,
    /// the commands that start a chat or open the folder mean that chat's project, and the ones
    /// that change a project's model or its place in the list wait until the project is shown.
    func can(_ command: Command) -> Bool {
        if let answer = browserCan(command) { return answer }
        let chat = terminals.shown
        let target = chat?.folder ?? path, present = chat != nil || selected != nil
        let usable = present && available(target) && catalog.state == .ready && !launching
        switch command {
        // The page is there to write on, whatever the engine does.
        case .newChat: return present && available(target)
        case .commit, .mergeBack, .removeWorktree: return gitCan(command)
        case .sendLater: return laterChat.map(canRunLater) == true
        // What the project's harness can be asked for. A chat's project is the one that would start.
        case .continueChat: return usable && (chat != nil || !unmade) && continues(in: target)
        // The list of earlier chats, or the harness's own when the launcher cannot read its chats.
        case .resume: return usable && (chat != nil || !unmade) && (harness(in: target).lists || (chat == nil && !chats.isEmpty))
        case .changeRuns: return screen == .projects && (chat.map { $0.conversation != nil } ?? (selected != nil && available(path)))
        case .changeHarness: return selected != nil && chat == nil && screen == .projects && available(path)
        case .changeEffort: return effortAtHand.map { $0.none == nil && $0.waits == nil } == true
        case .changeModel, .launchOptions: return selected != nil && chat == nil
        // The chats without a project have their place, always and first in the list.
        case .remove: return selected != nil && chat == nil && !LooseChats.is(path)
        case .pin: return selected != nil && chat == nil && !LooseChats.is(path)
        // The page is there to write on, also before a first project, whatever is missing.
        case .looseChat: return !launching
        case .goOn: return chat.map { LooseChats.is($0.folder) && goOnRefusal($0) == nil } == true
        // The branch of a project that is shown is known. A chat's project is looked at when it is asked for.
        case .worktreeChat: return present && available(target) && !LooseChats.is(target) && !launching && !worktreeBusy && (chat != nil || repository != nil) && git.pending(in: target) == nil
        case .updateHarness: return selected != nil && chat == nil && updatable(harness) && !launching
        case .load: return selected != nil && chat == nil && chosen.map(canChange) == true
        // Not the folder of the chats without a project before it is made.
        case .showInFinder: return present && available(target) && (chat != nil || !unmade)
        case .editor: return present && available(target) && (chat != nil || !unmade) && editor != nil
        case .openFolder, .terminal, .find, .sidebar, .statusBar, .reload, .settings, .close, .defaultText, .runLater, .goTo: return true
        // From match to match in the chat shown: in its terminal always, where the last words looked for anywhere stand,
        // as in other Mac apps, and in the Chat view while its find bar is open.
        case .findNext, .findPrevious: return chat.map { $0.conversation?.find.shown ?? true } == true
        case .biggerText: return terminals.fontSize < TerminalFont.sizes.upperBound
        case .smallerText: return terminals.fontSize > TerminalFont.sizes.lowerBound
        case .nextChat, .previousChat: return terminals.chats.count > (chat == nil ? 0 : 1)
        case .nextNeeding: return nextNeeding != nil
        // On the folder as it is now, in the line of the chat's newest turn.
        case .runCheck: return chat.map(canCheck) == true
        case .keepTask: return keepsNewest == .ready
        case .keepPrompt: return promptToKeep != nil
        case .goOnAlone: return chat.map { $0.away != nil || awayRefusal($0) == nil } == true
        // An ended chat has nothing running to stay awake for.
        case .keepAwake: return chat.map { !$0.over } == true
        // The browser beside the chat shown.
        case .newTab: return canToggleBrowser && chat.map { browsers.roomForTab($0.id) } == true
        case .reopenTab: return canToggleBrowser && chat.map { browsers.canReopen($0.id) } == true
        case .previousTab, .nextTab: return canToggleBrowser && chat.map { browsers.records($0.id).count > 1 } == true
        // The chat shown, to the other mode, where it can move now: Chat | Terminal's rule (`ChatSurface.refusal`).
        case .chatView: return chat.map { $0.refusal(to: $0.surface.other) == nil } == true
        }
    }
    /// Whether the menu shows a checkmark beside a command.
    func checked(_ command: Command) -> Bool {
        command == .keepAwake && terminals.shown?.wakeful == true
    }
    /// The menu bar's answer. A sheet takes over the window, so only what works with one stays enabled.
    func enabled(_ command: Command) -> Bool {
        // A question about ending a chat is answered before anything else is started. What the First Steps ask is over their own window.
        closeRequest == nil && moveRequest == nil && blockRequest == nil && leavingAlone == nil && !asked(outsideRequest?.asker) && olderRequest == nil && gatewayRequest == nil && (screen == .projects && !git.open && keeping == nil && naming == nil || [.find, .reload, .settings].contains(command)) && can(command)
    }
    /// Whether a question is this window's, or that of another which holds it back: any but the First Steps'.
    private func asked(_ asker: Asker?) -> Bool { asker.map { $0 != .steps } ?? false }
    /// Takes down what a window asked, as it goes.
    func dropQuestions(of asker: Asker) {
        if unloadRequest?.asker == asker { cancelUnload() }
        if let request = outsideRequest, request.asker == asker {
            // Nobody has answered it: the main window asks once it is on that endpoint.
            if case .endpoint(let settings) = request.what { outsideAsked.remove(settings.origin) }
            outsideRequest = nil
        }
        if installAsker == asker { installRequest = nil }
        if firstModels.asker == asker { firstModels.asked = nil }
    }
    func title(_ command: Command) -> String {
        if let title = browserTitle(command) { return title }
        return switch command {
        case .pin where selected?.pinned == true: "Unpin"
        case .load where chosen?.loaded == true: "Unload Model"
        case .editor: editor.map { "Open in " + Editor.name($0) } ?? command.title
        case .sidebar where columns == .detailOnly: "Show Sidebar"
        case .statusBar where !statusBar: "Show Status Bar"
        case .close where closesTab: "Close Tab"
        case .close where terminals.shown != nil: "Close Chat"
        case .goOnAlone where terminals.shown?.away != nil: AwayItem.back
        case .chatView where terminals.shown?.movesLater == true: terminals.shown?.surface == .chat ? "Stay in Chat View" : "Stay in Terminal"
        case .chatView where terminals.shown?.surface == .chat: "Show in Terminal"
        case .updateHarness where selected != nil: "Update \(harness.name)…"
        case .keepPrompt: promptToKeep?.prompt.title ?? command.title
        default: command.title
        }
    }
    func perform(_ command: Command) {
        guard enabled(command), !browserPerforms(command) else { return }
        let chat = terminals.shown
        // A chat's project may be another one than the list has selected, or may have left the list.
        if let chat, [.newChat, .continueChat, .resume, .showInFinder, .editor, .worktreeChat].contains(command), !adopt(chat) { return }
        switch command {
        case .newChat: if let selected { newChat(in: selected) }
        case .looseChat: chatWithoutProject()
        case .goOn: if let chat { askGoOn(chat) }
        case .continueChat: continueLast()
        // The chats the launcher can read are listed here. A harness whose chats it cannot read shows its own list, in a chat.
        case .resume: if harness.keepsTranscripts || !chats.isEmpty { show(.chats) } else { launch("resume") }
        case .openFolder: chooseFolder()
        case .terminal: openTerminal()
        case .runLater: show(.later)
        case .goTo: openGoTo("")
        case .sendLater: if let chat = laterChat { runLater(chat) }
        case .changeModel: show(.models)
        case .changeRuns: if let chat { chat.conversation?.panels.open = .model } else { drafts.panel = .model }
        case .changeHarness: drafts.panel = .harness
        case .changeEffort: if let chat { chat.conversation?.panels.open = .effort } else { drafts.panel = .effort }
        case .launchOptions: show(.options)
        case .worktreeChat:
            // A chat's project may not have been looked at yet, so the repository's own files are asked here.
            if services.repository(path) == nil { notice = "This folder is not in a git repository." }
            else if let selected {
                // A chat in a worktree begins the next one from the project's own folder.
                visit(projects.first { $0.path == sidebarPlace(of: selected.path) } ?? selected, click: true)
                placeInNewWorktree()
            }
        case .updateHarness: requestUpdate()
        case .load: if let chosen { toggleLoaded(chosen.id) }
        case .pin: if let selected { edit(selected, remove: false) }
        case .showInFinder: if let selected { reveal(selected) }
        case .editor: if let selected { openInEditor(selected) }
        case .remove: if let selected { edit(selected, remove: true) }
        case .find: if chat != nil { terminals.find() } else { find() }
        case .findNext: terminals.find(.next)
        case .findPrevious: terminals.find(.previous)
        case .sidebar: withAnimation { columns = columns == .detailOnly ? .all : .detailOnly }
        case .statusBar: setStatusBar(!statusBar)
        case .reload: reload(); Task { await refresh() }; Task { await survey() }
        case .settings: openSettings()
        case .close where closesTab: if let chat, let front = browsers.groups[chat.id]?.front { browsers.closeTab(chat.id, front) }
        case .close: if let chat { requestClose(chat) } else { closeWindow() }
        case .biggerText: setFontSize(terminals.fontSize + 1)
        case .smallerText: setFontSize(terminals.fontSize - 1)
        case .defaultText: setFontSize(TerminalFont.standard)
        case .nextChat: stepChat(1)
        case .previousChat: stepChat(-1)
        case .nextNeeding: if let next = nextNeeding { show(next, focus: true) }
        case .runCheck: if let chat { runCheck(chat) }
        case .keepTask: keepNewest()
        case .keepPrompt: if let kept = promptToKeep { keep(kept.prompt, of: kept.conversation) }
        case .keepAwake: if let chat { terminals.keepAwake(chat, !chat.keepsAwake) }
        case .goOnAlone: if let chat { awayAct(chat) }
        case .newTab: if let chat { browsers.newTab(chat) }
        case .reopenTab: if let chat { browsers.reopenClosedTab(chat) }
        case .previousTab: if let chat { switchTab(chat, by: -1) }
        case .nextTab: if let chat { switchTab(chat, by: 1) }
        case .chatView: if let chat { requestMove(chat, to: chat.surface.other) }
        case .commit: if let chat { git.commit(gitChat(chat)) }
        case .mergeBack: if let chat { git.merge(gitChat(chat)) }
        case .removeWorktree: if let chat { git.remove(gitChat(chat)) }
        }
    }
    /// ⌘W closes the browser's front tab while the keyboard is in the browser and the chat has two tabs or more;
    /// otherwise it closes the chat, as ever.
    var closesTab: Bool {
        guard let chat = terminals.shown, browserShown, browsers.records(chat.id).count > 1 else { return false }
        return BrowserPane.keepsKeys(NSApp?.keyWindow?.firstResponder)
    }
    /// Another tab comes to the front. The keyboard goes with it only if it was in the browser.
    private func switchTab(_ chat: OpenChat, by offset: Int) {
        network.uncover(chat.id)
        browsers.shown.insert(chat.id)
        browsers.stepTab(chat.id, by: offset)
    }
    /// The open chats from the top of the sidebar to its bottom, also those of a folded project: the order of Show Next
    /// Chat. While a search is on, the ones it shows.
    var chatsInOrder: [OpenChat] { sidebar.flatMap { filter.isEmpty ? $0.chats : $0.shown } }
    private func stepChat(_ offset: Int) {
        let chats = chatsInOrder
        guard !chats.isEmpty else { return }
        let index = chats.firstIndex { $0.id == terminals.shownID }
        show(chats[index.map { ($0 + offset + chats.count) % chats.count } ?? (offset > 0 ? 0 : chats.count - 1)], focus: true)
    }
    func find() {
        switch screen {
        case .models: modelSearching = true
        case .chats: chatSearching = true
        case .projects: columns = .all; searching = true
        // These sheets have nothing to search.
        case .options, .worktree, .instructions, .check, .later: break
        }
    }

    private func filterChanged() {
        if screen == .models { highlightedModel = options.first(where: { !$0.blocked })?.id ?? "" }
        else if screen == .chats { highlightedChat = offered }
        else if screen == .projects {
            // The chat that is shown stays while the search finds it. One that the search leaves out gives way to the
            // projects it finds.
            if let shown = terminals.shownID {
                guard !filter.isEmpty, !sidebarRows.contains(where: { $0.id == SidebarRow.tag(shown) }) else { return }
                // The person goes on typing in the search: the page that comes leaves the keyboard there.
                (drafts.passing, drafts.focus) = (path, nil)
                terminals.show(nil)
            }
            // A search finds projects by their chats too. The first project in the list is selected when it is not there.
            let listed = sidebar.filter { !$0.unlisted }.map(\.project.path)
            if !listed.contains(path) {
                touched &+= 1
                // Not the chats without a project, whose row stands there also before there are any.
                let found = listed.first { path in projects.contains { $0.path == path } } ?? listed.first ?? matches.first?.path ?? ""
                (drafts.passing, drafts.focus) = (found, nil)
                path = found
            }
        }
    }
    func move(_ step: Int) {
        let ids: [String], current: String
        switch screen {
        case .models: ids = options.filter { !$0.blocked }.map(\.id); current = highlightedModel
        case .chats: ids = chatOptions.map(\.key); current = highlightedChat
        // The rows of the sidebar as it shows them: the projects, each with its chats under it. As in a list, the
        // arrows stop at its ends.
        case .projects:
            if stepInside(step, above: { go(to: $0.id) }) { return }
            ids = sidebarRows.filter(\.selectable).map(\.id)
            current = sidebarSelection ?? ""
        case .options, .worktree, .instructions, .check, .later: return
        }
        guard !ids.isEmpty else { return }
        let i = screen == .projects
            ? ids.firstIndex(of: current).map { min(max($0 + step, 0), ids.count - 1) } ?? (step > 0 ? 0 : ids.count - 1)
            : ((ids.firstIndex(of: current) ?? 0) + step + ids.count) % ids.count
        switch screen {
        case .models: highlightedModel = ids[i]
        case .chats: highlightedChat = ids[i]
        case .projects: go(to: ids[i])
        case .options, .worktree, .instructions, .check, .later: break
        }
    }
    /// Shows the chat or the project of a row of the sidebar.
    private func go(to row: String) {
        // The keyboard stays in the list, or in the search.
        if let chat = terminals.chats.first(where: { SidebarRow.tag($0.id) == row }) { show(chat); drafts.passing = row }
        else if let task = later.list.waiting.first(where: { SidebarRow.tag(later: $0.id) == row }) { show(task) }
        else { laterShown = nil; (drafts.passing, drafts.focus) = (row, nil); terminals.show(nil); path = row; pendingPath = nil; touched &+= 1 }
    }
    /// The window's own keys. A project's page is there to write on, so a letter is never a command of the window's: each
    /// command is in the menu bar. The menu bar handles everything with Command, and returns false here.
    func key(_ event: NSEvent, focus: KeyFocus = .window, voiceOver: Bool = false) -> Bool {
        // A panel is open over its field, which may still have the keyboard.
        if openPanels != nil, focus != .composing, event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           runsKey(event.keyCode) { return true }
        // Until an input method commits its text, Return, Escape and the arrows belong to it.
        // The question before an unload answers to Return and Escape itself.
        // In the terminal every key belongs to the program that runs there.
        guard focus != .composing, focus != .terminal, !asked(unloadRequest?.asker), closeRequest == nil, moveRequest == nil, blockRequest == nil, !asked(outsideRequest?.asker), olderRequest == nil, gatewayRequest == nil else { return false }
        // A field in the window that is no search, such as the message under a chat in the Chat view, keeps every key:
        // Return sends from it, the arrows move in it, Escape is its own. While the sidebar's search has the keyboard it is
        // that search, whatever kind of field the system made for it. In a sheet a field is as its search is.
        if focus == .field, screen == .projects, !searching { return false }
        let key = event.charactersIgnoringModifiers?.lowercased()
        let inSearch = (screen == .models ? modelSearching : screen == .chats ? chatSearching : searching) || focus == .text || focus == .field
        // A held key repeats. Where its first press was a command here, the repeats are taken and do nothing:
        // no second chat, no second step of Escape. Any other key repeats as usual, so a held Page Down still scrolls.
        let held = event.isARepeat
        // The arrows, Page Up, Page Down, Home and End move through the sidebar's list.
        if screen == .projects, focus == .window, !inSearch, [115, 116, 119, 121, 123, 124, 125, 126].contains(event.keyCode),
           event.modifierFlags.intersection([.command, .control]).isEmpty { sidebarKeys() }
        if event.modifierFlags.contains(.command) {
            // Close Window cannot close a sheet, so that one shortcut stays here.
            guard key == "w", screen != .projects else { return false }
            show(.projects)
            return true
        }
        // The questions over the shown chat's page answer Return and Escape while the window has the keyboard. In the
        // page they are answered there; in the terminal or a field they stay that program's and that field's keys.
        // A site's question shows over the other one, and is answered first.
        if focus == .window, screen == .projects, let chat = terminals.shown, browsers.approvals[chat.id] != nil, browsers.shown.contains(chat.id),
           let allowing = BrowserPress.allows(event.keyCode) {
            if !held { browsers.answerSite(chat.id, allowing: allowing) }
            return true
        }
        if focus == .window, screen == .projects, let chat = terminals.shown, browsers.paused.contains(chat.id), browsers.shown.contains(chat.id),
           event.keyCode == BrowserPress.continueKey || BrowserPress.takeOverKeys.contains(event.keyCode) {
            if !held { browsers.answer(chat.id, takingOver: event.keyCode != BrowserPress.continueKey) }
            return true
        }
        // A page's own dialog, over the front tab, shows when neither question does.
        if focus == .window, screen == .projects, let chat = terminals.shown, browsers.shown.contains(chat.id),
           let dialog = BrowserDialogOverlay.shown(browsers, chat.id), BrowserPress.allows(event.keyCode) != nil {
            if !held { browsers.pressDialog(chat.id, dialog, event.keyCode) }
            return true
        }
        if event.keyCode == 53 {
            if held { return true }
            // In a sheet, an empty search field has nothing to give up: Escape closes the sheet.
            if screen == .models && !modelSearch.isEmpty {
                modelSearching = false; modelSearch = ""
            } else if screen == .chats && !chatSearch.isEmpty {
                chatSearching = false; chatSearch = ""
            } else if screen == .projects && (inSearch || !search.isEmpty) {
                searching = false; search = ""
            } else if screen != .projects { show(.projects) }
            // Nothing is open, and the window stays: ⌘W closes it. Over a chat a card or a reply may have a use for the key.
            else { return terminals.shown == nil }
            return true
        }
        // A sheet with a field and buttons of its own takes every other key itself.
        if [.options, .worktree, .instructions, .check, .later].contains(screen) { return false }
        // While a chat is shown, the sidebar keeps the arrow keys and Return, and the letters do nothing:
        // a stray key next to a running chat must not start, pin or remove anything.
        if screen == .projects && terminals.shown != nil && !inSearch {
            guard focus == .window else { return false }
            switch event.keyCode {
            case 125: move(1)
            case 126: move(-1)
            // Left selects the chat's project; with Option, it folds every project, and right opens them again.
            case 123, 124: return step(left: event.keyCode == 123, every: event.modifierFlags.contains(.option))
            case 36, 76: terminals.focus()
            default: return false
            }
            return true
        }
        // A focused button or pop-up acts on Return and the arrows itself.
        guard focus != .control else { return false }
        switch event.keyCode {
        case 125: move(1); return true
        case 126: move(-1); return true
        // In the sidebar, left folds the selected project and right opens it, with Option every project. In the search
        // field they move the insertion point, and where there is nothing to fold they go on to the list.
        case 123 where !inSearch && screen == .projects, 124 where !inSearch && screen == .projects:
            return step(left: event.keyCode == 123, every: event.modifierFlags.contains(.option))
        case 36,76:
            if held { return true }
            if screen == .models {
                if let item = options.first(where: { $0.id == highlightedModel }) { assign(item) }
            } else if screen == .chats {
                if let chat = chatOptions.first(where: { $0.key == highlightedChat }) { resume(chat) }
            } else if let hit = inside.hit { open(found: hit) }
            else if laterTask != nil { show(.later) }
            else if !matches.isEmpty || search.isEmpty {
                // The list only chooses. A chat begins in the page's field, which gets the keyboard, or where there is none
                // to write in, with the page's own button.
                if takesWords, selected != nil { drafts.focus = path } else { launch("new") }
            }
            return true
        default: break
        }
        // With VoiceOver on, a digit is someone typing to find a row, not a command.
        guard !inSearch, !voiceOver, event.modifierFlags.intersection([.option, .control]).isEmpty else { return false }
        if key == "/" {
            if !held { find() }
            return true
        }
        // Rows show no numbers, so a digit only moves the selection. Return starts or picks.
        // Chats have no number shortcuts at all: a stray digit must not go near an old conversation.
        if screen != .chats, let key, let n = Int(key), (1...9).contains(n) {
            // The projects as the sidebar lists them, top to bottom, without the chats that have none before there are any.
            let listed = screen == .projects ? sidebar.map(\.project).filter { item in projects.contains { $0.path == item.path } } : []
            if !held && screen == .projects && n <= listed.count { select(listed[n-1]) }
            if !held && screen == .models && n <= options.count && !options[n-1].blocked { highlightedModel = options[n-1].id }
            return true
        }
        if screen == .models && key == "l" {
            if !held { toggleLoaded(highlightedModel) }
            return true
        }
        return false
    }
}
