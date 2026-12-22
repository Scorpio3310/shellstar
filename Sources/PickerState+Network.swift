import Foundation

/// Block Internet or Quiet as the person switched them for a chat, until the chat starts again with them. The launch
/// that starts it takes this, so that a launch that never comes leaves nothing behind.
struct NetworkRestart: Equatable {
    var switches: NetSwitches
    /// What the window says once the chat has started again: that it is a new conversation.
    var note: String?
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
    func switchNetwork(_ id: UUID, blocked: Bool, quiet: Bool) {
        guard let chat = terminals.chats.first(where: { $0.id == id }) else { return }
        let switches = NetSwitches(blocked: blocked, quiet: quiet)
        guard !chat.over else {
            network.choose(id, switches)
            network.set(id, switches)
            networkRestarts[id] = NetworkRestart(switches: switches)
            return
        }
        let runs = network.switches(of: id)
        guard !(blocked && !runs.blocked || quiet && !runs.quiet) else {
            network.choose(id, switches)
            network.set(id, switches)
            noteSwitches()
            return shut(chat, blocked && !runs.blocked ? "Block Internet" : "Quiet")
        }
        // In Chat mode the program starts again in the Chat view, on the same conversation, made with the new switches.
        if chat.conversation != nil {
            Task { await switchInChat(chat, switches) }
            return
        }
        startAgain(chat, with: switches)
    }
    /// Something that closes was switched on for a chat whose program runs (`what`): the program ends now, and only then is
    /// it looked at how the chat goes on. It begins again with the switch, in its own conversation; anew when nothing was
    /// said in it yet; and where its conversation is not known, or nothing can start, it stays stopped and the window says
    /// so. Whatever starts it later has the switch: the hub does already, and each start asks it at its last moment.
    func shut(_ chat: OpenChat, _ what: String) {
        networkRestarts[chat.id] = nil
        shutting[chat.id]?.cancel()
        shutting[chat.id] = Task { [weak self, weak chat] in
            guard let self, let chat else { return }
            // What a move starts takes the switch too, but for a program that began in the moment before.
            while chat.moving != nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(30)) }
            // The Chat view ends its program first by itself, and says on its card why another can't start.
            if chat.conversation != nil { return await chat.restartChat() }
            let began = chat.process.map { Date(timeIntervalSince1970: Double($0.started) / 1_000_000) }
            await self.terminals.halt(chat)
            guard !Task.isCancelled, self.terminals.chats.contains(where: { $0 === chat }) else { return }
            await self.goOn(chat, since: began, what)
        }
    }
    private func goOn(_ chat: OpenChat, since began: Date?, _ what: String) async {
        let name = harness(chat.tool).name, stopped = "\(what) is on, so \(name) was stopped here. "
        guard chatPlace == .window else {
            notice = stopped + "New chats open in Terminal: choose This Window for chats in Settings › Chats to go on with it."
            return
        }
        let anew = await unsaid(inTerminal: chat, since: began)
        guard anew || chat.session != nil || !goesOn(chat) || newestIsOwn(chat) else {
            notice = stopped + "The app does not know which conversation ran in it, as there is more than one \(name) chat here. Start a new one, or choose it with Resume."
            return
        }
        // Another chat that starts at this moment comes first: a launch is not asked for twice.
        _ = await finished(within: .seconds(20))
        guard !launchPending, !Task.isCancelled, chat.over, terminals.chats.contains(where: { $0 === chat }) else {
            if chat.over { notice = stopped + "Another chat is starting. Go on with this one after that." }
            return
        }
        notice = ""
        if anew {
            // The mode and the effort that a move gave it stay.
            if adopt(chat) { networkRestarts[chat.id] = again(chat); launch("new", tool: chat.tool, words: Self.unnamed(chat.moveWords), replacing: chat) }
        } else if goesOn(chat) {
            if adopt(chat) { networkRestarts[chat.id] = again(chat); resume(in: chat) }
        } else if adopt(chat) {
            networkRestarts[chat.id] = again(chat, note: "\(name) can't go on with the same conversation, so this is a new chat in the same project.")
            launch("new", tool: chat.tool, replacing: chat)
        }
        if !launchPending {
            networkRestarts[chat.id] = nil
            notice = stopped + notice
        }
    }
    private func again(_ chat: OpenChat, note: String? = nil) -> NetworkRestart { NetworkRestart(switches: network.next(chat.id), note: note) }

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
    private func switchInChat(_ chat: OpenChat, _ switches: NetSwitches) async {
        if let problem = await startProblem(chat.tool, switches, chat.engine ?? engine, modelNames(chat), for: chat) { notice = problem; return }
        guard chat.conversation != nil, terminals.chats.contains(where: { $0 === chat }) else { return }
        network.choose(chat.id, switches)
        network.set(chat.id, switches)
        networkRestarts[chat.id] = nil
        await chat.restartChat()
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
    func startProblem(_ tool: String, _ switches: NetSwitches, _ engine: any Engine, _ names: [String] = [], for chat: OpenChat? = nil) async -> String? {
        if switches.blocked, let problem = await blockProblem(engine, names) { return problem }
        guard NetworkGateway.harnesses.contains(tool) else { return nil }
        let state = await services.gateway(tool)
        if case .fenced(let left) = state, !switches.blocked {
            let used = terminals.chats.contains { $0 !== chat && $0.tool == tool && !$0.over && network.blocked.contains($0.id) }
            if !used, await services.retireGateway(left) { return nil }
        }
        return NetworkGateway.problem(tool, blocked: switches.blocked, state)
    }
    /// Ends a chat with Block Internet whose harness's gateway is no longer in the sandbox: one that the person or another
    /// chat started since has taken over, and would run this chat's tools with the internet.
    func watchGateways() async {
        let kept = terminals.chats.filter { NetworkGateway.harnesses.contains($0.tool) && !$0.over && network.blocked.contains($0.id) }
        for tool in Set(kept.map(\.tool)) where await services.gateway(tool) == .open {
            for chat in kept where chat.tool == tool && !chat.over {
                guard let leader = chat.process else { continue }
                notice = NetworkGateway.ended(tool)
                chat.conversation?.note(NetworkGateway.ended(tool))
                await ProcessTree.end(ProcessTree.targets(for: leader))
            }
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
    /// The switches asked for a running chat no longer wait for its next start.
    func unswitch(_ id: UUID?) {
        guard let id, let chat = terminals.chats.first(where: { $0.id == id }), !chat.over else { return }
        networkRestarts[id] = nil
    }

    /// What a chat starts with when nothing was switched for it. One that takes the place of an ended chat in the window,
    /// also of a row kept from the app's last run, or of one that stopped to go on with another model, runs as that one did.
    /// One that goes on with an earlier conversation (`session`) runs as that one did, as the app's record says. A new
    /// chat, and a conversation the app knows nothing of, take the settings for new chats.
    func switches(replacing: OpenChat?, tool: String, session: String? = nil) -> NetSwitches {
        let row = replacing.flatMap { chat in
            (chat.over || chat.trouble != nil) && terminals.chats.contains { $0 === chat } ? chat : nil
        }
        guard let session, session != row?.conversationID else { return row.map { network.next($0.id) } ?? network.newChat }
        // Another conversation than the row had: its own word counts, and the row's Block Internet stays on all the same.
        var switches = ownSwitches(tool, session).filled(row.map { network.next($0.id) } ?? network.newChat)
        if let row, network.next(row.id).blocked { switches.blocked = true }
        return switches
    }

    // MARK: The record of what each conversation has of its own

    /// What a conversation had of its own when it last ran here. A record that could not be read says of one it does not
    /// have that it is to be kept off the internet: it may have been.
    func ownSwitches(_ tool: String, _ session: String) -> OwnSwitches {
        let record = switchRecord()
        return record.of[ChatSwitches.key(tool, session)]?.own ?? OwnSwitches(blocked: record.whole ? nil : true)
    }
    /// Whether a conversation of a harness in a folder is to be kept off the internet, as the app's record says, or may be.
    func keepsOffline(_ tool: String, in folder: String) -> Bool {
        let record = switchRecord()
        return !record.whole || record.of.values.contains { $0.harness == tool && $0.folder == folder && $0.own.blocked == true }
    }
    /// What a chat in the window has of its own now, for its row and for the record.
    func own(of chat: OpenChat) -> OwnSwitches {
        var own = network.own[chat.id] ?? OwnSwitches()
        own.kept = chat.fenceChoice?.on == true ? true : nil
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
            let key = ChatSwitches.key(chat.tool, session), own = own(of: chat)
            guard !own.isEmpty else {
                // All that was noted of it was that it is kept to its folder, and the person switched that off.
                if chat.fenceChoice?.on == false, record.of.removeValue(forKey: key) != nil { changed = true }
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
    func revive(_ kept: [KeptChat], ran: Set<String> = []) {
        let whole = switchRecord().whole
        var guessed = false
        terminals.restore(kept) { chat, item in
            var own = OwnSwitches(blocked: item.blocked, quiet: item.quiet, kept: item.kept)
            if let session = item.session {
                let said = ownSwitches(item.harness, session)
                if own.blocked == nil { own.blocked = said.blocked; guessed = guessed || !whole && said.blocked == true && switchRecord().of[ChatSwitches.key(item.harness, session)] == nil }
                if own.quiet == nil { own.quiet = said.quiet }
                if own.kept == nil { own.kept = said.kept }
            }
            if own.blocked == nil, ran.contains(ChatSwitches.key(item.harness, item.folder)) { own.blocked = true }
            network.revive(chat.id, own)
            keep(chat, own)
        }
        if guessed { notice = Self.unreadSwitches }
    }
    static let unreadSwitches = "The record of which chats have Block Internet could not be read, so earlier chats start with it on. "
        + "Turn it off in a chat’s network menu."
    static let unsaidSwitches = "Chats from the version before don’t say whether they had Block Internet. "
        + "If one had it, turn it on again in its network menu before you go on with it."
    /// What the network history knows of rows that an earlier version kept: the harnesses and folders, by
    /// `ChatSwitches.key`, whose newest run had Block Internet, and whether there is one it knows nothing of.
    nonisolated static func ran(_ kept: [KeptChat], _ history: NetworkHistory?) -> (blocked: Set<String>, unknown: Bool) {
        var blocked = Set<String>(), unknown = false
        for item in kept where item.blocked == nil {
            let newest = history?.chats(from: .distantPast, to: .distantFuture, harness: item.harness, project: item.folder).max { $0.started < $1.started }
            if newest?.blocked == true { blocked.insert(ChatSwitches.key(item.harness, item.folder)) }
            unknown = unknown || newest == nil
        }
        return (blocked, unknown)
    }
}
