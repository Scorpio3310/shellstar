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
    func switchNetwork(_ id: UUID, blocked: Bool, quiet: Bool) {
        guard let chat = terminals.chats.first(where: { $0.id == id }) else { return }
        let switches = NetSwitches(blocked: blocked, quiet: quiet)
        guard !chat.over else {
            network.set(id, switches)
            networkRestarts[id] = NetworkRestart(switches: switches)
            return
        }
        // It could not reach its model, so it goes on as it runs.
        if blocked, let outside = NetEngine.outside(chat.engine ?? engine, running: true)
            ?? modelPlace(id).map({ NetEngine.outside(host: $0.host, running: true) }) { notice = outside; return }
        // In Chat mode the program starts again in the Chat view, on the same conversation, made with the new switches.
        if chat.conversation != nil {
            Task { await switchInChat(chat, switches) }
            return
        }
        startAgain(chat, with: switches)
    }
    /// Starts a chat in its terminal again with other switches, or with Keep to This Folder switched: with its own
    /// conversation where that can go on. False when nothing starts, and the window says why.
    @discardableResult func startAgain(_ chat: OpenChat, with switches: NetSwitches) -> Bool {
        let id = chat.id
        guard chatPlace == .window else {
            notice = "New chats open in Terminal, so this chat can't start again here with the new setting. Choose This Window for chats first."
            return false
        }
        guard !launchPending else { notice = "A chat is starting. Switch again once it runs."; return false }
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
        if switches.blocked, let problem = await blockProblem(chat.engine ?? engine, modelNames(chat)) { notice = problem; return }
        guard chat.conversation != nil, terminals.chats.contains(where: { $0 === chat }) else { return }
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

    /// What a chat starts with when nothing was switched for it. One that takes the place of an ended chat in the
    /// window, or of one that stopped to go on with another model, runs as that one did; a new chat, and a row kept
    /// from the app's last run, take the settings for new chats.
    func switches(replacing: OpenChat?) -> NetSwitches {
        guard let replacing, !replacing.dormant, replacing.over || replacing.trouble != nil,
              terminals.chats.contains(where: { $0 === replacing }) else { return network.newChat }
        return network.switches(of: replacing.id)
    }
}
