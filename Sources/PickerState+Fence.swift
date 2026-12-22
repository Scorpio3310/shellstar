import Foundation

// Keep to This Folder in the window: what a chat's next run is started with, the switch in its mode menu, and what a chat
// that could not be kept offers.

extension Fence {
    /// Why a chat that is to be kept to its folder was not started.
    enum Stop: Equatable, Sendable {
        /// The harness has files of its own to set up, which it can't in the fence: what to do, in a sentence.
        case firstStart(String)
        /// The trial could write outside.
        case open
        /// The conversation was begun without the fence, and the harness keeps those of kept chats apart.
        case elsewhere
        /// The harness can't be kept, or the folder.
        case other(String)
    }

    /// The card's words for it (`FenceNotice`), and the run's.
    static func problem(_ stop: Stop, harness: String, folder: String) -> ChatSetupProblem {
        let name = Harness.named(harness).name, place = URL(fileURLWithPath: folder).lastPathComponent
        let words = switch stop {
        case .firstStart(let what): what
        case .open: "It could not be kept to \(place) on this Mac: a test file outside the folder could be written."
        case .elsewhere: "It was begun without Keep to This Folder, and \(name) can’t go on with it there. Go on without it, or begin a new chat."
        case .other(let why): why
        }
        var problem = ChatSetupProblem(title: "This chat was not started", words: words, advice: "")
        if case .firstStart = stop { problem.title = "\(name) was not started yet" }
        problem.fence = stop
        return problem
    }
}

extension PickerState {
    /// A project's setting, as the window shows it. Read once and kept, as the composer asks with every change of it. What
    /// a chat starts with is read again from the file (`fenceRun`).
    func fence(for path: String) -> Fence.Setting {
        if let known = fences[path] { return known }
        return store.fence(for: path)
    }
    /// Reads a project's setting again, and saves it when it is given.
    func setFence(_ path: String, _ setting: Fence.Setting? = nil) {
        if let setting {
            do { try store.setFence(path, setting) } catch { notice = error.localizedDescription }
        }
        fences[path] = store.fence(for: path)
    }
    /// What the chat runs with next: what was chosen for it alone in its mode menu, else its project's.
    func fence(of chat: OpenChat) -> Fence.Setting {
        var setting = chat.fenceChoice ?? fence(for: chat.folder)
        if Self.alwaysKept(chat.tool, network.switches(of: chat.id)) { setting.on = true }
        return setting
    }
    /// Codex with Block Internet: its own sandbox can't start in the one that blocks the internet, and every command
    /// failed. Without a sandbox its Auto would run commands that nothing holds, so such a chat is kept to its folder,
    /// whatever its project says.
    nonisolated static func alwaysKept(_ tool: String, _ switches: NetSwitches) -> Bool { tool == "codex" && switches.enclosed }
    nonisolated static let keptByBlock = "Codex’s own sandbox can’t run inside Block Internet’s, so this chat is also kept to its folder"
    func alwaysKept(_ chat: OpenChat) -> Bool { Self.alwaysKept(chat.tool, network.switches(of: chat.id)) }

    /// The fence of a run that is about to start, or nil for one that is not to be kept. Throws why nothing may start.
    /// `chat` is the one it is a run of, with what the person chose for it; `switches` are the ones it starts with.
    func fenceRun(in path: String, tool: String, session: String?, chat: OpenChat?, switches: NetSwitches) throws -> FenceRun? {
        let always = Self.alwaysKept(tool, switches)
        // Start Without It, on the card: this once.
        if let chat, chat.unfencedOnce {
            chat.unfencedOnce = false
            if !always { return nil }
        }
        fences[path] = store.fence(for: path)
        var setting = chat?.fenceChoice ?? fences[path] ?? .fallback
        // A conversation it was switched on for alone, opened again by its id.
        if chat?.fenceChoice == nil, let session, ownSwitches(tool, session).kept == true { setting.on = true }
        // A conversation of a harness that keeps those of kept chats apart goes on where it was begun, or not at all.
        if let session, let inside = Fence.began(session, harness: tool, in: path) {
            if inside {
                if !setting.on { notice = "This chat was begun with Keep to This Folder, and \(Harness.named(tool).name) goes on with it only there." }
                setting.on = true
            } else if setting.on { throw ChatEngineError.setup(Fence.problem(.elsewhere, harness: tool, folder: path)) }
        }
        guard setting.on || always else { return nil }
        switch Fence.availability(tool) {
        case .available: break
        case .firstStart(let what): throw ChatEngineError.setup(Fence.problem(.firstStart(what), harness: tool, folder: path))
        case .pending(let why), .gateway(let why): throw ChatEngineError.setup(Fence.problem(.other(why), harness: tool, folder: path))
        }
        return FenceRun(project: path, also: setting.also, harness: tool)
    }
    /// The chat has a new run, kept or not.
    func fenced(_ chat: OpenChat, by run: FenceRun?) {
        let fence = ChatFence(run) { [weak chat] in chat?.process?.pid }
        if let run, chat.conversation != nil {
            fenceLog.listen(for: run)
            fence.ended = { [fenceLog] in fenceLog.leave(run) }
        }
        chat.fence = fence
        // What was started before the fence stays outside it. The lock waits for the first look since this start.
        network.unkept[chat.id] = nil
        if run != nil { Task { await noticeStrays() } }
    }

    // MARK: What the lock may say

    /// The programs that a kept chat started before and that still run outside its fence, or that may be the chat's.
    func unkept(_ chat: OpenChat) -> [NetStray] { chat.fence?.on == true ? network.unkept[chat.id] ?? [] : [] }
    /// Whether the lock shows: macOS says that the harness is kept, and the app has looked and found nothing of the chat
    /// outside. Before the first look (nil) it would say more than is known.
    func locked(_ chat: OpenChat) -> Bool { chat.fence?.held == true && network.unkept[chat.id]?.isEmpty == true }
    /// The same, looked at now: before each answer that Don't Ask in This Folder gives by itself. What was so at the start of
    /// the chat, or two seconds ago, is not enough: a program from before does outside what a kept command tells it to.
    func holds(_ chat: OpenChat) -> Bool {
        guard chat.fence?.proves() == true else { return false }
        let found = NetStray.look([chat.id], fenced: { NetworkBlock.sandboxed($0) })
        let strays = known(found, network.unkept)[chat.id] ?? []
        if network.unkept[chat.id] != strays { network.unkept[chat.id] = strays }
        return strays.isEmpty
    }
    /// Why it does not hold, for the line at the mode.
    func whyLoose(_ chat: OpenChat) -> String? {
        let loose = unkept(chat).count
        if loose > 0 { return FenceWords.loose(loose) }
        guard let fence = chat.fence, !fence.over else { return nil }
        return fence.on ? fence.held ? nil : FenceWords.unproved : FenceWords.without
    }
    /// The programs a notice names now: not those that the person has put away. A new one brings it back.
    func unkeptNotice(_ chat: OpenChat) -> [NetStray] {
        let all = unkept(chat), away = chat.fence?.putAway ?? []
        return all.allSatisfy { away.contains($0.id) } ? [] : all
    }

    /// What a chat's conversation asks of its fence.
    func keeping(_ chat: OpenChat) -> ChatKeeping {
        ChatKeeping(on: { [weak self, weak chat] in
            guard let self, let chat else { return false }
            if let fence = chat.fence, !fence.over { return fence.on }
            return self.fence(of: chat).on
        }, held: { [weak self, weak chat] in chat.map { self?.locked($0) == true } ?? false },
           loose: { [weak self, weak chat] in chat.map { self?.unkept($0).count ?? 0 } ?? 0 },
           look: { [weak self, weak chat] in chat.map { self?.holds($0) == true } ?? false },
           why: { [weak self, weak chat] in chat.flatMap { self?.whyLoose($0) } },
           refused: { [weak self, weak chat] in
            guard let self, let run = chat?.fence?.run else { return [] }
            return self.fenceLog.refused(run)
        }, stopped: { [weak chat] in
            guard let chat, let ask = chat.fence?.run?.asked, chat.pipeStatus == OpenChat.unstarted else { return nil }
            return Self.stopped(ask)
        })
    }
    /// Why the launcher started nothing for a chat that was to be kept. Nil when its fence held: it was something else.
    static func stopped(_ ask: Fence.Ask) -> ChatSetupProblem? {
        switch Fence.tried(ask) {
        case true?: return nil
        case false?: return Fence.problem(.open, harness: ask.harness, folder: ask.project)
        case nil:
            // The helper made no profile, and says why only in the launcher's words. Asked again, it is the same.
            var why = "It could not be kept to \(URL(fileURLWithPath: ask.project).lastPathComponent) on this Mac: no fence could be made for it."
            do {
                _ = try Fence.profile(FencePlan(project: ask.project, extra: ask.also, cache: Fence.cacheFolder(for: ask.project, harness: ask.harness).path,
                                                tag: "check", harness: ask.harness))
            } catch let fault as Fence.Fault { why = fault.localizedDescription } catch {}
            return Fence.problem(.other(why), harness: ask.harness, folder: ask.project)
        }
    }

    // MARK: The mode menu

    /// Why Keep to This Folder can't be switched for the chat, for the item in its mode menu. Nil when it can.
    func unfenceable(_ chat: OpenChat) -> String? {
        if alwaysKept(chat) { return Self.keptByBlock }
        switch Fence.availability(chat.tool) {
        case .available: break
        case .firstStart(let why), .pending(let why), .gateway(let why): return why
        }
        if Fence.holdsHome(chat.folder) { return "This folder holds your home folder" }
        // A run of this window knows it without a look at the harness's records, which the menu would take each time.
        if Fence.harnesses[chat.tool]?.ownChats == true, let session = chat.conversationID, !(chat.conversation?.turns.isEmpty ?? false),
           let inside = chat.fence?.on ?? Fence.began(session, harness: chat.tool, in: chat.folder) {
            let name = chat.harness.name
            return inside ? "\(name) can go on with this chat only here" : "\(name) can’t go on with this chat there. Set it for the project, then begin a new one"
        }
        return nil
    }

    /// Keep to This Folder for this chat alone, switched in its mode menu. It counts from a start: a program that runs is
    /// ended and starts again with the conversation, as with Block Internet.
    func switchFence(_ chat: OpenChat, on: Bool) {
        guard terminals.chats.contains(where: { $0 === chat }) else { return }
        if on || alwaysKept(chat), let why = unfenceable(chat) { notice = why + "."; return }
        let before = chat.fenceChoice, project = fence(for: chat.folder)
        chat.fenceChoice = Fence.Setting(on: on, unasked: on && project.unasked, also: project.also)
        if !on { chat.conversation?.asksAgain() }
        // As with Block Internet: switched on, it counts whatever comes after, also for what the chat left running.
        guard !chat.over else {
            if on { Task { await OpenChats.sweep(chat.id) } }
            return
        }
        if on { return shut(chat, nil, "Keep to This Folder") }
        if chat.conversation != nil { Task { await chat.restartChat() }; return }
        if !startAgain(chat, with: network.next(chat.id)) { chat.fenceChoice = before }
    }
    /// Start Without It and Start Once Without It on a card of the fence: the chat starts this once as if it were off.
    func startUnfenced(_ chat: OpenChat) {
        chat.unfencedOnce = true
        chat.conversation?.begin()
    }

    /// The command and the variables that hold a program the app runs for a chat, such as its project's check, as the chat's
    /// own are held. Nil when the chat is not kept; throws when it is and no fence can be made: then nothing may run.
    func fenceForProgram(of chat: OpenChat) throws -> (command: [String], environment: [String: String])? {
        guard keeping(chat).on() else { return nil }
        let git = Fence.gitFencing(for: chat.folder)
        let start = try Fence.start(FencePlan(project: chat.folder, extra: fence(of: chat).also, cache: Fence.cacheFolder(for: chat.folder, harness: "").path, short: Fence.shortRoot.path,
                                              tag: "shellstar-check", harness: "", common: git.common, worktree: git.worktree,
                                              shut: LocalServices.shut(tool: "", home: Fence.home),
                                              offline: network.switches(of: chat.id).enclosed || Fence.harnesses[chat.tool]?.offline == true))
        return ([Fence.sandbox, "-p", start.profile], start.environment)
    }
    /// The same for a chat's check (Check After Each Turn). Nil when the chat is not kept.
    func checkFence(of chat: OpenChat) -> CheckFence? {
        do { return try fenceForProgram(of: chat).map { .inside($0.command, environment: $0.environment) } } catch { return .unproved(error.localizedDescription) }
    }
}
