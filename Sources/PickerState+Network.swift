import Foundation

/// Block Internet or Quiet as the person switched them for a chat, until the chat starts again with them. The launch
/// that starts it takes this, so that a launch that never comes leaves nothing behind.
struct NetworkRestart: Equatable {
    var switches: NetSwitches
    /// What the window says once the chat has started again: that it is a new conversation.
    var note: String?
}

/// Block Internet, switched on for a chat while a reply is being written: what the question says. Whoever blocks may want it
/// now, and may want the reply too.
struct BlockRequest: Equatable {
    let chat: OpenChat.ID
    let switches: NetSwitches
    let harness: String
    /// The app knows that a reply is being written, and will know when it has ended.
    let known: Bool
    /// It waits for an answer of the person's.
    let asks: Bool
    /// The ports of the servers that end with its programs.
    var servers: [Int] = []

    var title: String { known ? "Block the internet when the reply ends?" : "Block the internet for this chat now?" }
    var words: String { reply + EndedServers.ends(servers) }
    private var reply: String {
        known ? "\(harness) is " + (asks ? "waiting for your answer" : "still replying") + ". Blocking now stops the reply, and what it has written so far may be lost. If you wait, the chat stays open until the reply has ended."
            : "\(harness) does not say when it is replying. If it is, blocking stops the reply, and what it has written so far may be lost."
    }
}

/// Whether to stop a harness's gateway that runs with the internet, for a chat that is to be kept off it.
struct GatewayRequest: Equatable {
    /// Nil for a chat that is only to begin.
    let chat: OpenChat.ID?
    let tool: String
    /// macOS starts it as a service the person set up. Else a chat of the harness did, and the next one does it again: the
    /// harness's `gateway start` would only set up a service that nobody asked for.
    var service = false
    private var name: String { Harness.named(tool).name }
    var title: String { "Stop \(name)’s gateway?" }
    var words: String {
        "\(name) runs this chat’s tools in a gateway, and the one that runs now has the internet. Once it is stopped, the chat starts blocked, with a gateway of its own. "
            + (service ? "It is a service on this Mac: whatever else goes through it, such as messages and scheduled jobs, stops until you sign in again or start it with “\(tool) gateway start”."
                : "Your next chat of \(name) with the internet starts it again by itself.")
    }
}

/// The question whether Block Internet was on in a chat that an older version left. That version kept no word of it.
struct OlderRequest: Equatable {
    enum Subject: Equatable {
        case row(UUID)
        /// A conversation from a list, by its harness and its id, and its folder.
        case session(String, String, String)
    }
    let subject: Subject
    let harness: String
    var words: String {
        "An earlier version of \(appName) ran this \(harness) chat, and did not keep whether Block Internet was on. "
            + "If you are not sure, choose Block: you can turn it off in the chat at any time."
    }
}

// Block Internet and Quiet in the window: either changes how a chat's programs are started, so switching one ends the
// chat's program and starts it again in the same row, with the same conversation where its harness can go on with it.
extension PickerState {
    /// The person switched Block Internet or Quiet for a chat (see `NetworkHub.change`). A chat whose program runs
    /// starts again: with its own conversation, by its id where that is known; else with the folder's newest of its
    /// harness, as Resume under an ended chat goes on; else as a new chat in the same project, which the window says.
    /// A chat that runs nothing takes the switches at its next start. The hub shows what a chat's programs run with:
    /// the new switches once they do.
    ///
    /// What is switched on counts at once, whatever is asked, cancelled or not known after that (`shut`): the program ends
    /// before anything else. Only what is switched off leaves the chat running as it was when it can't start again.
    ///
    /// A reply that is being written is never cut off without a word: the switches wait for its end, and come before the
    /// next message (`switchLater`), and Block Internet switched on asks first whether to stop the reply (`blockRequest`).
    /// Asked for what runs, what waited is taken back.
    func switchNetwork(_ id: UUID, blocked: Bool, quiet: Bool) {
        switchNetwork(id, network.wanted(id).turned(blocked: blocked, quiet: quiet))
    }
    func switchNetwork(_ id: UUID, _ switches: NetSwitches) {
        guard let chat = terminals.chats.first(where: { $0.id == id }) else { return }
        if switches.blocked, !network.switches(of: id).blocked, let why = NetworkBlock.unheld[chat.tool] {
            notice = why + (chat.over ? "" : " The chat goes on as it was.")
            return
        }
        // Whoever opens it is there.
        if !switches.blocked, network.wanted(id).blocked { chat.away?.back() }
        if network.waiting[id] != nil, switches == network.switches(of: id), network.holds(id) {
            network.unwait(id)
            switchWatches.removeValue(forKey: id)?.cancel()
            keepSwitches()
            return
        }
        guard !chat.over else {
            let closes = switches.blocked && !network.switches(of: id).blocked || switches.enclosed && !network.enclosed.contains(id)
            network.choose(id, switches)
            network.set(id, switches)
            networkRestarts[id] = NetworkRestart(switches: switches)
            if closes { Task { await OpenChats.sweep(id) } }
            return
        }
        let replies = chat.replying || chat.mayReply
        if replies, switches.blocked, !network.switches(of: id).blocked, network.waiting[id]?.switches.blocked != true {
            blockRequest = BlockRequest(chat: id, switches: switches, harness: chat.harness.name, known: chat.replying, asks: SidebarMood.of(chat) == .waiting,
                                        servers: EndedServers.ports(of: chat))
            return
        }
        if replies || switchStarts[id] != nil { return switchLater(chat, switches) }
        if let what = turnedOn(switches, for: id) { return shut(chat, switches, what) }
        // In Chat mode the program starts again in the Chat view, on the same conversation, made with the new switches.
        if chat.conversation != nil {
            Task { await switchInChat(chat, switches) }
            return
        }
        startAgain(chat, with: switches)
    }
    /// A site was blocked or unblocked for a chat, or its local network switched. Its proxy goes by that at once. The first
    /// such rule of a chat that runs outside the sandbox starts it again, as Block Internet does, so that it holds for the
    /// programs that ask no proxy too.
    func rulesChanged(_ id: UUID) {
        keepSwitches()
        guard network.waiting[id] != nil || !network.holds(id) else { return }
        switchNetwork(id, network.wanted(id))
    }
    /// A chat that can have no rules of its own: its harness's tools run apart from the chat (`NetworkGateway`), its
    /// harness has a sandbox of its own that can't run in another (Codex), or its model is reached around the proxy.
    func unruled(_ id: UUID) -> Bool {
        guard let chat = terminals.chats.first(where: { $0.id == id }) else { return true }
        return Self.ruleless(chat.tool) || NetEngine.outside(chat.engine ?? engine) != nil
    }
    nonisolated static func ruleless(_ tool: String) -> Bool { NetworkGateway.harnesses.contains(tool) || tool == "codex" }

    /// Something that closes was switched on for a chat whose program runs (`what`): the program ends now, and only then is
    /// it looked at how the chat goes on. It begins again with the switch, in its own conversation; anew when nothing was
    /// said in it yet; and where its conversation is not known, or nothing can start, it stays stopped and the window says
    /// so. Whatever starts it later has the switch: the hub does already, and each start asks it at its last moment.
    /// `switches`: what it has from now on, when they are what was switched. `keepsQueue`: no reply is cut off for it, and
    /// what is queued goes on.
    func shut(_ chat: OpenChat, _ switches: NetSwitches? = nil, _ what: String, keepsQueue: Bool = false) {
        if let switches {
            network.choose(chat.id, switches)
            network.set(chat.id, switches)
            keepSwitches()
        }
        networkRestarts[chat.id] = nil
        switchWatches.removeValue(forKey: chat.id)?.cancel()
        let servers = EndedServers.ports(of: chat)
        shutting[chat.id]?.cancel()
        shutting[chat.id] = Task { [weak self, weak chat] in
            guard let self, let chat else { return }
            // What a move starts takes the switch too, but for a program that began in the moment before.
            while chat.moving != nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(30)) }
            // The Chat view ends its program first by itself, and says on its card why another can't start.
            if let conversation = chat.conversation {
                if !servers.isEmpty {
                    conversation.endedServers = (servers, what)
                    conversation.note(EndedServers.ended(servers) + "\(chat.harness.name) is told with your next message.")
                }
                // What left it for the background has the internet for as long as it runs, so that goes as well: what had left it
                // before, and what its program leaves as it ends.
                let id = chat.id, now = Int64(Date().timeIntervalSince1970 * 1_000_000)
                async let swept: Void = OpenChats.sweep(id)
                await chat.restartChat(keepsQueue: keepsQueue)
                await swept
                return await OpenChats.sweep(id, before: now)
            }
            await self.terminals.halt(chat)
            guard !Task.isCancelled, self.terminals.chats.contains(where: { $0 === chat }) else { return }
            await self.goOn(chat, what, servers)
        }
    }
    /// What these switch on for a chat whose programs run without. Nil for nothing. A blocked site is known to the chat's
    /// proxy already, and holds for all of its programs once they run in the sandbox.
    private func turnedOn(_ switches: NetSwitches, for id: UUID) -> String? {
        let runs = network.switches(of: id)
        return switches.blocked && !runs.blocked ? "Block Internet" : switches.enclosed && !network.enclosed.contains(id) ? "A block for single sites"
            : switches.quiet && !runs.quiet ? NetworkWords.skip : nil
    }
    private func goOn(_ chat: OpenChat, _ what: String, _ servers: [Int]) async {
        let name = harness(chat.tool).name, stopped = "\(what) is on, so \(name) was stopped here. " + EndedServers.ended(servers)
        guard chatPlace == .window else {
            notice = stopped + "New chats open in Terminal: choose This Window for chats in Settings › Chats to go on with it."
            return
        }
        let known = switch await whose(chat) {
        case .nobody, .own: true
        case .several: false
        case .untold: chat.session != nil || !goesOn(chat) || newestIsOwn(chat)
        }
        guard known else {
            notice = stopped + "The app does not know which conversation ran in it, as there is more than one \(name) chat here. Start a new one, or choose it with Resume."
            return
        }
        // Another chat that starts at this moment comes first: a launch is not asked for twice.
        _ = await finished(within: .seconds(20))
        guard !launchPending, !Task.isCancelled, chat.over, terminals.chats.contains(where: { $0 === chat }) else {
            if chat.over { notice = stopped + "Another chat is starting. Go on with this one after that." }
            return
        }
        // The person stays where they are when the chat is not the one that is shown.
        let place = path, run = chat.began
        chat.aside = terminals.shownID != chat.id
        defer { chat.aside = false }
        notice = ""
        if goesOn(chat) {
            if adopt(chat) { networkRestarts[chat.id] = again(chat); resume(in: chat) }
        } else if adopt(chat) {
            networkRestarts[chat.id] = again(chat, note: "\(name) can't go on with the same conversation, so this is a new chat in the same project.")
            launch("new", tool: chat.tool, replacing: chat)
        }
        // Only then: what starts is the shown project's.
        while launchPending, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
        if chat.over, chat.began == run, screen == .projects {
            networkRestarts[chat.id] = nil
            notice = stopped + notice
        } else if !servers.isEmpty, notice.isEmpty {
            // In its terminal the app can't tell the agent itself.
            notice = "\(what) is on. " + EndedServers.ended(servers) + "Ask \(name) to start \(servers.count == 1 ? "it" : "them") again if you need \(servers.count == 1 ? "it" : "them")."
        }
        if chat.aside { goBack(to: place) }
    }
    private func again(_ chat: OpenChat, note: String? = nil) -> NetworkRestart { NetworkRestart(switches: network.next(chat.id), note: note) }

    /// The answer names its request, because the question may have been taken down a moment before it arrives. Either way the
    /// chat is to be blocked from now on: should the app go, or the program end by itself, it comes back so.
    func confirmBlock(_ request: BlockRequest, now: Bool) {
        blockRequest = nil
        guard let chat = terminals.chats.first(where: { $0.id == request.chat }), !network.blocked.contains(request.chat) else { return }
        switchLater(chat, request.switches)
        if now { switchNow(request.chat) }
    }
    func cancelBlock() { blockRequest = nil }
    /// Has the switches wait for the end of the chat's reply. A harness that says nothing of its turns in its terminal is
    /// not watched: the person says when (`switchNow`).
    private func switchLater(_ chat: OpenChat, _ switches: NetSwitches) {
        let id = chat.id, ends = !chat.mayReply
        network.wait(id, switches, ends: ends)
        // What was asked for before a start that never came counts no more.
        networkRestarts[id] = nil
        keepSwitches()
        switchWatches.removeValue(forKey: id)?.cancel()
        guard ends else { return }
        switchWatches[id] = Task { [weak self, weak chat] in
            while !Task.isCancelled {
                // A chat that moves to its terminal or back starts there, and takes what waits with it.
                for await held in Observations({ [weak chat] in chat.map { $0.replying || $0.moving != nil } ?? false }) where !held { break }
                guard !Task.isCancelled, let self, let chat, self.terminals.chats.contains(where: { $0 === chat }) else { return }
                if await self.switchWaiting(chat) { return }
                try? await Task.sleep(for: self.terminals.settling)
            }
        }
    }
    /// The conversation's own record has what was switched on at once, and the row at the next look: the app may be gone
    /// before the reply has ended.
    private func keepSwitches() {
        noteSwitches()
        Task { await remember() }
    }
    /// Starts the chat's programs again with the switches that wait, once no reply is under way: from the watch over the
    /// reply, and before the next message in the Chat view, whichever is first. Whether nothing waits any more.
    func switchWaiting(_ chat: OpenChat) async -> Bool {
        let id = chat.id
        if let under = switchStarts[id] {
            await under.value
            return network.waiting[id] == nil
        }
        guard network.waiting[id] != nil else { return true }
        let start = Task { [weak self, weak chat] in
            guard let self, let chat else { return }
            // A harness may write its reply down after it says that it ended.
            if !chat.over { try? await Task.sleep(for: self.terminals.settling) }
            await self.switchNow(chat, cutting: false)
        }
        switchStarts[id] = start
        await start.value
        switchStarts[id] = nil
        return network.waiting[id] == nil
    }
    /// Restart Now: what waits counts at once, and a reply that is being written ends.
    func switchNow(_ id: UUID) {
        guard let chat = terminals.chats.first(where: { $0.id == id }), network.waiting[id] != nil else { return }
        Task { await switchNow(chat, cutting: true) }
    }
    private func switchNow(_ chat: OpenChat, cutting: Bool) async {
        let id = chat.id
        // A message on its way to the program is not a reply yet: it goes to the next one (`ChatSessionController.ready`).
        func replies() -> Bool { chat.moving != nil || !cutting && (chat.conversation?.busy ?? chat.replying) }
        guard let wait = network.waiting[id], terminals.chats.contains(where: { $0 === chat }) else { return }
        // Something is switched on: it holds from here, also when the chat can't go on.
        if !chat.over, cutting || !replies(), let what = turnedOn(wait.switches, for: id) {
            shut(chat, wait.switches, what, keepsQueue: !cutting)
            await shutting[id]?.value
            return
        }
        guard !replies() else { return }
        if chat.over {
            // It ended by itself: its next start takes them.
            network.choose(id, wait.switches)
            network.set(id, wait.switches)
        } else if chat.conversation != nil {
            await switchInChat(chat, wait.switches, keepsQueue: !cutting) { self.network.waiting[id] == wait && !replies() }
        } else {
            // Another chat that starts at this moment comes first: a launch is not asked for twice.
            _ = await finished(within: .seconds(5))
            guard network.waiting[id] == wait, !replies() else { return }
            let place = path, aside = terminals.shownID != id
            chat.aside = aside
            defer { chat.aside = false }
            startAgain(chat, with: wait.switches)
            // Only then back: what starts is the shown project's.
            while launchPending { try? await Task.sleep(for: .milliseconds(20)) }
            if aside { goBack(to: place) }
            _ = await finished(within: .seconds(5))
        }
        // It did not start again, and the window says why: it goes on as it runs.
        if network.waiting[id] == wait, !replies() { network.unwait(id) }
        keepSwitches()
    }
    /// Starts a chat in its terminal again with other switches, or with Keep to This Folder switched: with its own
    /// conversation where that can go on. False when nothing starts, and the window says why.
    @discardableResult func startAgain(_ chat: OpenChat, with switches: NetSwitches) -> Bool {
        let id = chat.id
        guard chatPlace == .window else {
            notice = "New chats open in Terminal, so this chat can't start again here with the new setting. Choose This Window for chats first."
            return false
        }
        guard !launchPending else { notice = "A chat is starting. Switch it off again once it runs."; return false }
        let harness = harness(chat.tool)
        if goesOn(chat) {
            networkRestarts[id] = NetworkRestart(switches: switches)
            resume(in: chat)
        } else {
            networkRestarts[id] = NetworkRestart(switches: switches,
                                                 note: "\(harness.name) can't go on with the same conversation, so this is a new chat in the same project.")
            if adopt(chat) { launch("new", tool: chat.tool, replacing: chat) }
        }
        // Nothing is to start, and the window says why: the chat goes on as it ran.
        if !launchPending { unswitch(id); return false }
        return true
    }
    /// Block Internet or Quiet for a chat whose program runs in Chat mode: its engines start the harness through the
    /// launcher with the chat's switches, so the program is ended and started again with the new ones, and the chat
    /// stays in the Chat view. A chat that is to be kept off the internet starts again only once the sandbox is known
    /// to hold here.
    /// `keepsQueue`: no reply is cut off for it, and what is queued goes on. `still`: whether it is wanted once the sandbox is known to hold.
    private func switchInChat(_ chat: OpenChat, _ switches: NetSwitches, keepsQueue: Bool = false, still: () -> Bool = { true }) async {
        if let problem = await startProblem(chat.tool, switches, chat.engine ?? engine, modelNames(chat), for: chat) { notice = problem; return }
        guard chat.conversation != nil, terminals.chats.contains(where: { $0 === chat }), still() else { return }
        network.choose(chat.id, switches)
        network.set(chat.id, switches)
        networkRestarts[chat.id] = nil
        await chat.restartChat(keepsQueue: keepsQueue)
    }
    /// What Go On Without Me had switched on is taken off again, once no reply is under way: one start for both.
    func putBack(_ chat: OpenChat, _ switches: NetSwitches) async {
        await switchInChat(chat, switches, keepsQueue: true)
        keepSwitches()
    }
    /// Why a chat can't run with Block Internet, in a sentence, and is not started: its model is not on this Mac, or the
    /// sandbox does not hold here. Nil when it can. `names`: the chat's model, as `modelNames` has it.
    func blockProblem(_ engine: any Engine, _ names: [String] = []) async -> String? {
        if let outside = NetEngine.outside(engine) ?? modelHost(names, on: engine).map({ NetEngine.outside(host: $0) }) { return outside }
        return await NetworkBlock.ready()
    }
    /// Why a chat of a harness can't start with these switches, in a sentence: Block Internet can't hold for it, or its
    /// harness's gateway runs the other way (see `NetworkGateway`). Nil when it can. `chat`: the one it is, when it is
    /// listed already. A gateway that a chat with Block Internet left behind is ended for one that is to have the internet.
    /// `going`: the conversation it goes on with.
    func startProblem(_ tool: String, _ switches: NetSwitches, _ engine: any Engine, _ names: [String] = [], for chat: OpenChat? = nil, going: String? = nil) async -> String? {
        #if TESTING
        // One that was closed as it started is forgotten already.
        if let chat, !chat.over || terminals.chats.contains(where: { $0 === chat }) { network.mustKnow(chat) }
        #endif
        if switches.blocked, let why = NetworkBlock.unheld[tool] {
            return why + (chat == nil ? " New chats begin with Block Internet here, as Settings › Chats or the project says, so this one was not started." : " Turn Block Internet off for this chat to start it.")
        }
        if switches.blocked, let problem = await blockProblem(engine, names) { return problem }
        // Single sites and the local network: the sandbox again, with the chat's proxy as the only way out.
        if switches.enclosed, !switches.blocked {
            if Self.ruleless(tool) || NetEngine.outside(engine) != nil || !network.policy.watch { return Self.unruledStart(tool) }
            if let problem = await NetworkBlock.ready() { return problem }
        }
        // What a held chat has shut from its start: the ports that the other chats' harnesses listen at now.
        let others = terminals.chats.filter { $0 !== chat && !$0.over }.compactMap { chat in chat.process.map { ($0, chat.tool) } }
        let ports = others.isEmpty ? [] : await HarnessPort.listening(others)
        HarnessPort.others.withLock { $0 = ports }
        // And those of the person's own name servers.
        // And those of the engines, which its own door leads past.
        await Task.detached { LocalServices.lookForNameServers(); EngineDoor.look() }.value
        guard NetworkGateway.harnesses.contains(tool) else { return nil }
        if tool == HermesBrowser.tool, let going, let why = await Task.detached(operation: { EngineDoor.crosses(HermesStore.engine(of: going), blocked: switches.blocked) }).value { return why }
        let state = await services.gateway(tool)
        if case .fenced(let left) = state, !switches.blocked || !left.allSatisfy(EngineDoor.knows) {
            let used = terminals.chats.contains { $0 !== chat && $0.tool == tool && !$0.over && network.blocked.contains($0.id) }
            if !used, await services.retireGateway(left) { return nil }
        }
        // With no other chat of the harness here, the gateway may be this very chat's from before the switch: the app can stop
        // it, if the person says so.
        if state == .open, switches.blocked, !terminals.chats.contains(where: { $0 !== chat && $0.tool == tool && !$0.over }) {
            gatewayRequest = GatewayRequest(chat: chat?.id, tool: tool, service: services.keptGateway(tool))
        }
        return NetworkGateway.problem(tool, blocked: switches.blocked, state)
    }
    static let unruledStart = "This chat has sites blocked, or its local network off, and that holds only with a model on this Mac and with "
        + "Watch Network Traffic on, so the chat was not started. Watching is in Settings › Chats, and the sites are on the chat’s Network page."

    /// Stop Gateway: the harness's own command for it, then the chat that asked starts.
    func stopGateway(_ request: GatewayRequest) {
        gatewayRequest = nil
        let name = harness(request.tool).name
        Task {
            guard await services.stopGateway(request.tool, setup) else {
                notice = "\(name)’s gateway still runs. Stop it with “\(request.tool) gateway stop” in a terminal, then start the chat again."
                return
            }
            notice = ""
            guard let chat = terminals.chats.first(where: { $0.id == request.chat }) else {
                notice = "\(name)’s gateway was stopped. You can start the chat now."
                return
            }
            if let conversation = chat.conversation { conversation.begin() } else if chat.over { resume(in: chat) }
        }
    }
    /// Ends a chat with Block Internet whose harness's gateway is no longer in the sandbox: one that the person or another
    /// chat started since has taken over, and would run this chat's tools with the internet.
    func watchGateways() async {
        let kept = terminals.chats.filter { NetworkGateway.harnesses.contains($0.tool) && !$0.over && network.blocked.contains($0.id) }
        for tool in Set(kept.map(\.tool)) where await services.gateway(tool) == .open {
            for chat in kept where chat.tool == tool && !chat.over {
                guard let leader = chat.process else { continue }
                notice = NetworkGateway.ended(tool)
                if let conversation = chat.conversation {
                    // Its engine ends it: a program that goes without its word is lost, and leaves its log in the conversation.
                    await conversation.end()
                    conversation.note(NetworkGateway.ended(tool))
                } else {
                    await ProcessTree.end(ProcessTree.targets(for: leader))
                }
            }
        }
    }
    /// Ends the chats whose way to their model is gone. They have no other, and would only say that they can't connect.
    func fell(_ door: EngineDoor) async {
        for chat in terminals.chats where chat.door === door && !chat.over {
            guard let leader = chat.process else { continue }
            notice = EngineDoor.fallen
            if let conversation = chat.conversation {
                await conversation.end()
                conversation.note(EngineDoor.fallen)
            } else { await ProcessTree.end(ProcessTree.targets(for: leader)) }
        }
    }
    /// What a chat's model may be called, the surest first: as its conversation or its newest reply says, then as the chat
    /// was started. A harness can be told to go on with another model.
    func modelNames(_ chat: OpenChat) -> [String] {
        [chat.conversation?.model, chatFacts[chat.id]?.model, chat.model].compactMap { $0 }.filter { !$0.isEmpty }
    }
    /// The host a model runs at when the engine only passes requests on to it, by the first of its names that says so.
    /// Nil for one that runs on the engine itself. Ollama takes a name without its tag for the latest, and runs a cloud
    /// model that its list does not have yet, by the tag they all carry.
    func modelHost(_ names: [String], on engine: any Engine) -> String? {
        let known = modelHosts[engine.identity] ?? [:]
        for name in names {
            if let host = known[name] ?? known[name + ":latest"] { return host.isEmpty ? nil : host }
            if engine.kind == .ollama, name.wholeMatch(of: /[A-Za-z0-9][\w.\/-]*:([\w.]+-)*cloud/) != nil { return "ollama.com" }
        }
        return nil
    }
    /// The same for a chat, with the engine's name (see `NetworkHub.modelPlace`).
    func modelPlace(_ id: UUID) -> (host: String, engine: String)? {
        guard let chat = terminals.chats.first(where: { $0.id == id }) else { return nil }
        let engine = chat.engine ?? self.engine
        return modelHost(modelNames(chat), on: engine).map { ($0, engine.name) }
    }
    /// Where the chat's model runs when that is not on this Mac: on another computer, or in the cloud.
    func modelElsewhere(_ chat: OpenChat) -> String? {
        if let place = modelPlace(chat.id) { return place.host }
        let runs = chat.engine ?? engine
        guard runs.kind != .omlx, let place = NetEngine.of(runs), !ChatNetwork.here(place.host) else { return nil }
        return place.host
    }
    /// The switches asked for a running chat no longer wait for its next start.
    func unswitch(_ id: UUID?) {
        guard let id, let chat = terminals.chats.first(where: { $0.id == id }), !chat.over else { return }
        networkRestarts[id] = nil
    }

    /// What a chat starts with when nothing was switched for it. One that takes the place of an ended chat in the window,
    /// also of a row kept from the app's last run, or of one that stopped to go on with another model, runs as that one did.
    /// One that goes on with an earlier conversation (`session`) runs as that one did, as the app's record says. A new
    /// chat, and a conversation the app knows nothing of, take the settings for new chats.
    func switches(replacing: OpenChat?, in folder: String, tool: String, session: String? = nil) -> NetSwitches {
        let row = replacing.flatMap { chat in
            (chat.over || chat.trouble != nil) && terminals.chats.contains { $0 === chat } ? chat : nil
        }
        guard let session, session != row?.conversationID else { return row.map { network.next($0.id) } ?? newSwitches(in: folder) }
        // Another conversation than the row had: its own word counts, and the row's Block Internet stays on all the same.
        // One that the record says something of keeps its own sites, whatever its project has got since.
        let own = ownSwitches(tool, session)
        guard row != nil || !own.isEmpty else { return newSwitches(in: folder) }
        var switches = own.filled(row.map { network.next($0.id) } ?? usualSwitches(in: folder))
        if let row, network.next(row.id).blocked { switches.blocked = true }
        return switches
    }

    // MARK: The record of what each conversation has of its own

    /// What a conversation had of its own when it last ran here.
    func ownSwitches(_ tool: String, _ session: String) -> OwnSwitches { Self.held(filedSwitches(tool, session), networks.word(tool, session)) }
    /// What the file says of it. A record that could not be read says of one it does not have that it is to be kept off the
    /// internet: it may have been.
    func filedSwitches(_ tool: String, _ session: String) -> OwnSwitches {
        let record = switchRecord()
        return record.of[ChatSwitches.key(tool, session)]?.own ?? OwnSwitches(blocked: record.whole ? nil : true)
    }
    /// What counts of it. Any program of a chat can write in the app's files, a blocked one's too. So what closes counts from
    /// there and from the Keychain, and what opens from the Keychain alone. Where that has nothing, as of a chat of an older
    /// version, the file is believed, and what it closes is in the Keychain from then on. Where nobody can say, it is blocked.
    nonisolated static func held(_ filed: OwnSwitches, _ word: NetworkBook.ChatWord) -> OwnSwitches {
        var own = filed
        if own.lan == true { own.lan = nil }
        switch word {
        case .nothing: break
        case .said(let mine):
            if mine.blocked == true { own.blocked = true }
            let off = Set(own.sites ?? []).union(mine.off)
            own.sites = off.isEmpty ? nil : off.sorted()
            if mine.lan == true, own.blocked == true, own.lan == nil { own.lan = true }
        case .unknown: own.blocked = true
        }
        return own
    }
    /// The Keychain has answered. The chats it was waited for have what they had; one that has started meanwhile runs on, blocked,
    /// and its page says so. What the files close is in the Keychain from now on.
    func keychainAnswered() {
        takeUpNewChats()
        guard networks.reading == .read else { return }
        for chat in terminals.chats {
            guard let was = network.untold[chat.id], network.revived.contains(chat.id) else { continue }
            network.untold[chat.id] = nil
            takeUp(chat, was.own, session: chat.conversationID, older: was.older)
        }
        networks.hold(switchRecord().of.values.compactMap { entry in
            guard case .nothing = networks.word(entry.harness, entry.session), entry.own.vouched.closing.isEmpty == false else { return nil }
            return (entry.harness, entry.session, HeldChat(folder: entry.folder, network: entry.own.vouched.closing))
        })
        mendRecord()
        noteSwitches()
        // The rows that waited for this have another word now than their file.
        Task { await remember() }
    }
    /// Puts the file right where it says less of a conversation than the Keychain: it was another program's hand, and whoever reads
    /// the file goes by it.
    private func mendRecord() {
        var record = switchRecord(), changed = false
        for one in networks.conversations {
            let key = ChatSwitches.key(one.tool, one.session), there = record.of[key], own = Self.held(there?.own ?? OwnSwitches(), .said(one.held.network))
            guard there?.own != own, there != nil || record.of.count < Store.mostChatSwitches else { continue }
            // Of one that the file has lost nobody knows when it was: it counts as the oldest.
            let entry = ChatSwitches(harness: one.tool, session: one.session, folder: one.held.folder, own: own, time: there?.time ?? Date(timeIntervalSince1970: 0))
            guard entry.sound else { continue }
            record.of[key] = entry
            changed = true
        }
        guard changed else { return }
        switchesRead = record
        let list = Array(record.of.values)
        enqueue { [self] in do { try await save { try $0.record(chatSwitches: list) } } catch { switchesRead = nil } }
    }
    /// What of a chat's list holds nothing: the sites that are on, and those that its project has. A file that was thrown away took
    /// the second with it, and then what the project has blocked too is the project's.
    /// What is let through beside Block Internet is the Keychain's word alone (`word`), and only where no file closes it.
    func listed(_ own: OwnSwitches, in folder: String, _ word: NetworkBook.ChatWord) -> ChatSites? {
        var own = own
        if own.given == nil {
            let both = Set(own.sites ?? []).intersection(networks.of(folder).network.off)
            if !both.isEmpty { own.given = both.sorted() }
        }
        var made = own.listed ?? ChatSites()
        if case .said(let mine) = word { for (name, pass) in mine.passes where own.sites?.contains(name) != true { made.allow(name, pass, given: made.given.contains(name)) } }
        return made.on.isEmpty && made.given.isEmpty ? nil : made
    }
    /// How new chats begin (Block Internet in New Chats). The settings folder's file is no proof that they begin open: any program
    /// of a chat can write there. On in the file or in the Keychain is on, and off only where the Keychain can be asked.
    func takeUpNewChats() {
        switch networks.newChats {
        case true?:
            network.newChatsUntold = false
            // The file said otherwise by another program's hand.
            if !network.policy.blockNewChats {
                network.policy.blockNewChats = true
                try? network.policy.save(to: store)
            }
        case false?:
            network.newChatsUntold = false
            if network.policy.blockNewChats { networks.holdNewChats(true) }
        case nil: network.newChatsUntold = !network.policy.blockNewChats
        }
    }
    /// Gives a chat that is listed again what counts of what the files say of it (`filed`).
    func takeUp(_ chat: OpenChat, _ filed: OwnSwitches, session: String?, older: Bool) {
        let word = session.map { networks.word(chat.tool, $0) } ?? .nothing, own = Self.held(filed, word)
        network.heldAs[chat.id] = session
        network.revive(chat.id, own, usual: usualSwitches(in: chat.folder))
        if word == .unknown || own.blocked == nil && newChatsUntold(in: chat.folder) {
            network.untold[chat.id] = .init(own: filed, older: older, new: word != .unknown)
        } else if own.blocked == nil, older { network.older.insert(chat.id) }
        network.listed[chat.id] = listed(own, in: chat.folder, word)
    }
    /// What of a chat's switches the Keychain is to have. What the person has just switched stands as it is now. Else what the
    /// chat runs with is added, and nothing taken off: the harness may have gone on with another conversation by itself.
    private func holdSwitches(_ chat: OpenChat, _ session: String) {
        guard network.untold[chat.id] == nil else { return }
        var now = (network.own[chat.id] ?? OwnSwitches()).vouched
        for (name, pass) in network.list(chat.id).passes { now.allow(name, pass) }
        // What was switched in a chat that has gone on with an earlier conversation since was not said of that one.
        let known = network.heldAs.updateValue(session, forKey: chat.id) == session || networks.word(chat.tool, session) == .nothing
        if network.said.remove(chat.id) != nil, known { return networks.hold([(chat.tool, session, HeldChat(folder: chat.folder, network: now))]) }
        guard !now.closing.isEmpty else { return }
        var made = now.closing
        if case .said(let before) = networks.word(chat.tool, session) {
            made.blocked = made.blocked ?? before.blocked
            made.lan = before.lan
            made.sites = Set((made.sites ?? []) + before.list).sorted { $0.name < $1.name }
        } else {
            // A conversation that begins has what the person let the chat reach, by the project's word or by the chat's.
            for (name, pass) in now.passes { made.allow(name, pass) }
        }
        networks.hold([(chat.tool, session, HeldChat(folder: chat.folder, network: made))])
    }
    /// Whether a conversation of a harness in a folder is to be kept off the internet, as the app's record says, or may be.
    func keepsOffline(_ tool: String, in folder: String) -> Bool {
        let record = switchRecord()
        return !record.whole || networks.blocks(tool, in: folder) || record.of.values.contains { $0.harness == tool && $0.folder == folder && $0.own.blocked == true }
    }
    /// What a chat in the window has of its own now, for its row and for the record.
    func own(of chat: OpenChat) -> OwnSwitches {
        // Of one that is blocked because nobody knows, what was known stays written.
        var own = network.untold[chat.id]?.own ?? network.own[chat.id] ?? OwnSwitches()
        own.kept = chat.fenceChoice?.on == true ? true : nil
        let list = network.list(chat.id)
        own.on = list.on.isEmpty ? nil : list.on.sorted()
        own.given = list.given.isEmpty ? nil : list.given.sorted()
        return own
    }
    /// Keep to This Folder for a chat that had it of its own, with the folders its project has beside it.
    func keep(_ chat: OpenChat, _ own: OwnSwitches) {
        if own.kept == true, chat.fenceChoice == nil { chat.fenceChoice = Fence.Setting(on: true, also: fence(for: chat.folder).also) }
    }
    func switchRecord() -> (of: [String: ChatSwitches], whole: Bool) {
        if let switchesRead { return switchesRead }
        let read = store.chatSwitches()
        let made = (Dictionary(read.list.map { ($0.key, $0) }) { first, _ in first }, read.whole)
        switchesRead = made
        return made
    }
    /// Notes what the chats in the window have of their own under their conversations, once those are known. Written only
    /// when something changed.
    func noteSwitches() {
        var record = switchRecord(), changed = false
        for chat in terminals.chats {
            guard let session = chat.conversationID, KeptChat.named(session), chat.mode != .update else { continue }
            holdSwitches(chat, session)
            let key = ChatSwitches.key(chat.tool, session), own = own(of: chat)
            guard !own.isEmpty else {
                // All that was noted of it was that it is kept to its folder, or its rules, and the person took that off.
                let ran = network.told.contains(chat.id) && !network.revived.contains(chat.id)
                if let had = record.of[key]?.own, !had.isEmpty, chat.fenceChoice?.on == false || ran && (had.sites != nil || had.lan != nil || had.on != nil) {
                    record.of[key] = nil
                    changed = true
                }
                // It ran with this version, so it is none of the older one's that the person is asked about.
                if olderSince != nil, record.of[key] == nil, ran {
                    record.of[key] = ChatSwitches(harness: chat.tool, session: session, folder: chat.folder, own: own,
                                                  time: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
                    changed = true
                }
                continue
            }
            guard record.of[key]?.own != own else { continue }
            record.of[key] = ChatSwitches(harness: chat.tool, session: session, folder: chat.folder, own: own,
                                          time: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
            changed = true
        }
        guard changed else { return }
        switchesRead = record
        let list = Array(record.of.values)
        enqueue { [self] in
            // Not there yet. The next look finds the difference again.
            do { try await save { try $0.record(chatSwitches: list) } } catch { switchesRead = nil }
        }
    }
    /// Lists chats again, from the app's last run or a conversation from a list, each with the switches it had: its row's,
    /// else its conversation's. `ran`: the harnesses and folders whose newest chat ran with Block Internet, for rows that an
    /// earlier version kept, which say nothing of it.
    /// `older`: they are from such a version, and the person had used Block Internet: those of which nothing tells are asked
    /// about before their programs start.
    func revive(_ kept: [KeptChat], ran: Set<String> = [], older: Bool = false) {
        let whole = switchRecord().whole
        var guessed = false
        defer { for chat in terminals.chats where chat.dormant { awayRevive(chat) } }
        // One that went on on another engine than its project's is on that one still.
        terminals.restore(kept, engine: { self.restsOn($0) }) { chat, item in
            var own = OwnSwitches(blocked: item.blocked, quiet: item.quiet, kept: item.kept, sites: item.sites, lan: item.lan)
            if let session = item.session {
                let said = filedSwitches(item.harness, session)
                if own.blocked == nil { own.blocked = said.blocked; guessed = guessed || !whole && said.blocked == true && switchRecord().of[ChatSwitches.key(item.harness, session)] == nil }
                if own.quiet == nil { own.quiet = said.quiet }
                if own.kept == nil { own.kept = said.kept }
                if own.sites == nil { own.sites = said.sites }
                if own.lan == nil { own.lan = said.lan }
                (own.on, own.given) = (said.on, said.given)
            }
            if own.blocked == nil, ran.contains(ChatSwitches.key(item.harness, item.folder)) { own.blocked = true }
            takeUp(chat, own, session: item.session, older: own.blocked == nil && (older || item.older == true || item.session.map { olderChat(item.harness, $0) } == true))
            keep(chat, own)
        }
        if guessed { notice = Self.unreadSwitches }
    }
    static let unreadSwitches = "The record of which chats have Block Internet could not be read, so earlier chats start with it on. "
        + "Turn it off on a chat’s Network page."
    static let unsaidSwitches = "Chats from the version before don’t say whether they had Block Internet. "
        + "If one had it, turn it on again on its Network page before you go on with it."
    /// What the network history knows of rows that an earlier version kept: the harnesses and folders, by
    /// `ChatSwitches.key`, whose chats all had Block Internet, as many of the newest as have rows; whether the person ever used
    /// it (`always`: it is on for new chats); and whether nothing tells either, as no history was kept.
    nonisolated static func ran(_ kept: [KeptChat], _ history: NetworkHistory?, always: Bool = false) -> (blocked: Set<String>, used: Bool, untold: Bool) {
        let unsaid = kept.filter { $0.blocked == nil }, used = always || history?.everBlocked() == true
        guard let history else { return ([], used, !used && !unsaid.isEmpty) }
        guard used else { return ([], false, false) }
        var blocked = Set<String>()
        for rows in Dictionary(grouping: unsaid, by: { ChatSwitches.key($0.harness, $0.folder) }) {
            guard let row = rows.value.first else { continue }
            let newest = history.blocked(harness: row.harness, project: row.folder, newest: rows.value.count)
            if newest.count == rows.value.count, newest.allSatisfy({ $0 }) { blocked.insert(rows.key) }
        }
        return (blocked, true, false)
    }

    // MARK: Chats that an older version left

    /// Whether the person is asked about a conversation before it goes on: an older version ran it last, they had used Block
    /// Internet with that one, and the record says nothing of it. One that can't be found in the lists may be such a one.
    func olderChat(_ tool: String, _ session: String) -> Bool {
        guard let olderSince, switchRecord().of[ChatSwitches.key(tool, session)] == nil else { return false }
        let time = chats.first { $0.harness == tool && $0.id == session }?.time ?? viewChatRecord().first { $0.harness == tool && $0.session == session }?.time
        return time.map { $0 < olderSince } ?? true
    }
    /// Whose Block Internet a start needs to know of the person first. Nil when it is known, or the chat is this run's own.
    func olderSubject(_ mode: String, _ session: String?, _ tool: String, replacing: OpenChat?) -> OlderRequest.Subject? {
        if let replacing, session == nil || session == replacing.conversationID { return network.older.contains(replacing.id) ? .row(replacing.id) : nil }
        guard mode != ChatMode.new.rawValue, olderSince != nil else { return nil }
        if let session { return olderChat(tool, session) ? .session(tool, session, path) : nil }
        // The harness's own way to continue takes the folder's newest.
        guard mode == ChatMode.continue.rawValue, let newest = chats.filter({ $0.harness == tool }).max(by: { $0.time < $1.time }) else { return nil }
        return olderChat(tool, newest.id) ? .session(tool, newest.id, path) : nil
    }
    func askOlder(_ subject: OlderRequest.Subject, harness: String, then: @escaping @MainActor () -> Void) {
        // One question at a time. The one that is open keeps its answer.
        guard olderRequest == nil else { return }
        if screen != .projects { show(.projects) }
        olderRequest = OlderRequest(subject: subject, harness: harness)
        olderAnswer = { answered in if answered { then() } }
    }
    /// The answer is the chat's own from now on, on or off, and is never asked for again. The question may have been taken down
    /// a moment before it arrives.
    func confirmOlder(_ request: OlderRequest, blocked: Bool) {
        guard olderRequest == nil || olderRequest == request, let go = olderAnswer else { return }
        (olderRequest, olderAnswer) = (nil, nil)
        switch request.subject {
        case .row(let id):
            var own = network.own[id] ?? OwnSwitches()
            own.blocked = blocked
            network.older.remove(id)
            network.revive(id, own)
            noteSwitches()
            Task { await remember() }
        case .session(let tool, let session, let folder):
            var record = switchRecord()
            let entry = ChatSwitches(harness: tool, session: session, folder: folder, own: OwnSwitches(blocked: blocked),
                                     time: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
            record.of[entry.key] = entry
            switchesRead = record
            if blocked { networks.hold([(tool, session, HeldChat(folder: folder, network: ProjectNetwork(blocked: true)))]) }
            let list = Array(record.of.values)
            enqueue { [self] in do { try await save { try $0.record(chatSwitches: list) } } catch { notice = "The answer could not be saved, so \(appName) will ask again. " + error.localizedDescription } }
        }
        go(true)
    }
    func cancelOlder() {
        let go = olderAnswer
        (olderRequest, olderAnswer) = (nil, nil)
        go?(false)
    }
    /// Asks about a chat in the Chat view before its next message, and returns once the person has said it. Cancelled, the
    /// message goes nowhere until it is sent again: a chat that starts all the same is blocked (`NetworkHub.next`).
    func settleOlder(_ chat: OpenChat) async {
        guard network.older.contains(chat.id), terminals.chats.contains(where: { $0 === chat }) else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            guard olderRequest == nil else { return done.resume() }
            askOlder(.row(chat.id), harness: chat.harness.name) {}
            olderAnswer = { _ in done.resume() }
        }
    }
}
