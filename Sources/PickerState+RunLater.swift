import Foundation

// Run Later in the window: what the list asks of the app (`RunLater.Port`), a task's chat as the list sees it, and what the
// sheet's buttons do.

extension PickerState {
    /// The list's notification has a name that never changes, so that a click on it can be told from one on a chat's.
    static let laterNotice = UUID(uuidString: "5E11E57A-0000-4000-8000-000000000003")!
    /// What the sheet can put right here and now.
    static let laterFixes: Set<LaterReadiness.Fix> = [.fence, .check]

    func laterPort() -> RunLater.Port {
        RunLater.Port(
            facts: { [weak self] task in await self?.laterFacts(task) ?? LaterFacts(there: false) },
            ground: { [laterGround] task throws(LaterFault) in try await laterGround.make(task) },
            open: { [weak self] task, work, blocked throws(LaterFault) in
                guard let self else { throw .start(Harness.named(task.harness).name, nil) }
                return try await self.laterChat(task, work, blocked: blocked)
            },
            changed: { [laterGround] in await laterGround.changed($0) },
            answers: { [weak self] task in
                guard let self, let engine = await self.laterEngine(task) else { return false }
                return [.ready, .empty, .loading].contains(await self.services.health(engine))
            },
            mac: laterMac,
            awake: laterHold,
            save: { [store, weak self] list in
                try LaterFile.write(list, to: store.file(LaterFile.name))
                // The files of a task go with it. Its chat has copies of its own.
                ChatCopies(store).keepOnly(Set(list.tasks.map(\.id)).union(self?.laterAdding ?? []))
            },
            tell: { [weak self] title, text in
                guard let self, self.terminals.notifies else { return }
                self.terminals.effects.notify(ChatNotice(id: Self.laterNotice, project: title, call: ChatCall(headline: text), sound: true))
            },
            moment: laterMoment)
    }

    /// The engine a task runs on, as it is set up now. Nil when it is not any more: an endpoint with another address.
    private func laterEngine(_ task: LaterTask) async -> (any Engine)? {
        // An endpoint is known by its key too, which the Keychain may not have said yet after a start.
        if task.engine.hasPrefix(EngineKind.endpoint.rawValue + " ") { _ = await laterKey() }
        return ([engine] + EngineKind.allCases.map { engines($0, store) }).first { $0.identity == task.engine }
    }
    private func laterKey() async -> EndpointKeyWord {
        await EndpointKeys.answer(EndpointSettings.read(store)?.account ?? "", within: .seconds(2))
    }
    /// The switches a task starts with: those of a new chat in its project, and Block Internet as the list says.
    private func laterSwitches(_ task: LaterTask, _ blocked: Bool) async -> NetSwitches {
        await networks.ready()
        var switches = newSwitches(in: task.folder)
        if blocked { switches.blocked = true }
        return switches
    }

    private func laterFacts(_ task: LaterTask) async -> LaterFacts {
        // Asked only where the chats ask: the checks' chats have no gate.
        let asks = terminals.chatMode.trust != nil
        let place = (try? Git.plan(for: task.folder, branch: task.branches[0]))?.project
        let engine = await laterEngine(task)
        var facts = await LaterFacts.look(task, keeping: store.fence(for: task.folder), check: store.check(for: task.folder),
                                          distrust: asks ? LaterTrust.project(task.harness, task.folder) : nil,
                                          covered: !asks || place.map { LaterTrust.covers(task.harness, $0) } ?? true,
                                          host: engine.flatMap { $0.local ? nil : Self.host(of: $0) })
        guard let engine else {
            let keyless = task.engine.hasPrefix(EngineKind.endpoint.rawValue + " ") ? await laterKey().trouble : nil
            facts.problem = keyless.map { $0 + "." } ?? "\(task.engineName) is not set up as it was when you added this."
            return facts
        }
        // What would keep the chat from starting in the night, as Block Internet with a model elsewhere.
        if facts.there { facts.problem = await startProblem(task.harness, await laterSwitches(task, later.list.settings.blocked), engine, [task.model]) }
        return facts
    }
    private static func host(of engine: any Engine) -> String {
        (engine as? EndpointEngine).flatMap { URL(string: $0.settings.url)?.host() } ?? engine.name
    }

    /// Opens a task's chat in its worktree, kept to it and in Don't Ask in This Folder, without showing it.
    private func laterChat(_ task: LaterTask, _ work: LaterTask.Work, blocked: Bool) async throws(LaterFault) -> any LaterChat {
        let name = Harness.named(task.harness).name, switches = await laterSwitches(task, blocked)
        guard let engine = await laterEngine(task) else { throw .engine(task.engineName) }
        if let problem = await startProblem(task.harness, switches, engine, [task.model]) { throw .start(name, problem) }
        // As the project says now, read from the file: the person may have changed it since the list began.
        let setting = store.fence(for: task.folder)
        guard setting.choice == .keepUnasked else { throw .fence }
        let gate = terminals.chatMode.trust.map { Self.laterGate(task, its: $0) }
        if terminals.chatMode.trust != nil, let refusal = LaterTrust.refusal(task.harness, project: task.folder, worktree: work.folder) {
            throw .trust(refusal.words(harness: task.harness, project: task.project))
        }
        let chat = openInChat(in: work.folder, model: task.model, tool: task.harness, engine: engine, switches: switches, fence: setting,
                              quietly: true, trust: gate)
        beginsNew(chat, in: task.folder)
        chat.name(topic: task.name)
        if engine.identity == self.engine.identity, let model = catalog.models.first(where: { $0.id == task.model }) { chat.limit = model.limit }
        return LaterWindowChat(self, chat)
    }
    /// The question whether a folder is trusted, for a chat in a task's worktree: the yes for the project counts there while
    /// what can run something is the same (`LaterTrust`). Asked at each start, also when the person goes on with it.
    private static func laterGate(_ task: LaterTask, its gate: ChatFolderGate) -> ChatFolderGate {
        ChatFolderGate(ask: { harness, folder in
            LaterTrust.refusal(harness, project: task.folder, worktree: folder) == nil ? nil : gate.ask(harness, folder)
        }, keep: gate.keep)
    }

    // MARK: What the person does

    /// The chat whose first message Chat › Run Later takes: the one shown, or what is written on the project's page.
    var laterChat: OpenChat? { terminals.shown ?? (laterTask == nil ? draft : nil) }
    /// Run Later is offered for a new chat's first message, in a project.
    func canRunLater(_ chat: OpenChat) -> Bool {
        guard let conversation = chat.conversation, conversation.fresh, !conversation.model.isEmpty, !conversation.busy, conversation.queued.isEmpty, conversation.editing == nil, conversation.notes.isEmpty,
              !LooseChats.is(chat.folder), chat.mode != .update else { return false }
        return !conversation.draft.allSatisfy(\.isWhitespace)
    }
    /// Puts what the composer holds on the list and empties it. The words stay when they could not be written down.
    func runLater(_ chat: OpenChat) {
        guard canRunLater(chat), let conversation = chat.conversation else { return }
        if let openList, openList.conversation === conversation, openList.chooses() { return }
        // The night's list takes the words of a kept prompt, not its name.
        if insertsCalled(in: conversation, again: { [weak self] in self?.runLater(chat) }) { return }
        // A picture just pasted goes with it.
        if ChatAdding.busy(conversation) {
            Task { if await ChatAdding.done(conversation) { runLater(chat) } }
            return
        }
        let runs = chat.engine ?? engine, draft = conversation.draft, attachments = conversation.attachments
        let message = KeptComposer.Message(conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines), conversation.attachments)
        let task = LaterTask(folder: chat.folder, message: message.text, files: message.files, harness: chat.tool, model: conversation.model,
                             engine: runs.identity, engineName: runs.name)
        guard task.files.contains(where: { !$0.path.isEmpty }) else { _ = add(task, from: conversation); return }
        // Its files are copied first: they must be there in the night (ChatCopies.swift).
        laterAdding.insert(task.id)
        ChatAdding.add(to: conversation) { [weak self, copies] in
            defer { self?.laterAdding.remove(task.id) }
            do throws(LooseFiles.Refusal) {
                let whole = try await copies.keep(task)
                // The person went on writing meanwhile: the words stay, and nothing was put on the list.
                guard let self, conversation.draft == draft, conversation.attachments == attachments, add(whole, from: conversation) else { return copies.forget(task.id) }
            } catch { conversation.refuse(error.words) }
        }
    }
    /// Puts a task on the list, and empties the composer it was written in. False: it could not be written down.
    private func add(_ task: LaterTask, from conversation: ChatSessionController) -> Bool {
        let first = later.list.tasks.isEmpty
        guard later.add(task) else {
            conversation.refuse("The task could not be put on the list. Look at the space on your disk.")
            return false
        }
        conversation.draft = ""
        conversation.attachments = []
        // The list shows itself once, so that the person sees where the task went.
        if first { show(.later) } else { notice = "Added to Run Later, \(LaterClock.ordinal(later.list.place(task.id) ?? 1)) in the list." }
        return true
    }

    /// The task whose card is shown: while it waits, and nothing else was chosen since.
    var laterTask: LaterTask? {
        guard terminals.shownID == nil, let id = laterShown else { return nil }
        return later.list.waiting.first { $0.id == id }
    }
    /// A click on a task's row: its card, with its project selected behind it.
    func show(_ task: LaterTask) {
        if screen != .projects { show(.projects) }
        terminals.show(nil)
        if path != task.folder, projects.contains(where: { $0.path == task.folder }) { path = task.folder }
        touched &+= 1
        notice = ""
        laterShown = task.id
    }

    func laterActions() -> LaterActions {
        LaterActions(offers: { [weak self] in self?.laterOffers($0, $1) ?? false }, fix: { [weak self] in self?.laterFix($0, $1) }, act: { [weak self] in self?.laterAct($0, $1) },
                     show: { [weak self] in self?.laterShow($0) }, list: { [weak self] in self?.show(.later) },
                     close: { [weak self] in self?.show(.projects) })
    }
    /// Turn On…: the project's own sheet, where the person chooses. The list comes back once it has closed.
    private func laterFix(_ task: LaterTask, _ fix: LaterReadiness.Fix) {
        choose(task.folder)
        Task {
            // The list's sheet closes first: a window has one sheet at a time.
            try? await Task.sleep(for: .milliseconds(50))
            if fix == .fence { fencing = true } else {
                laterWaits = true
                showCheck(task.folder)
            }
        }
    }
    /// Commit… only while something is left to commit, as the button on the chat's own card.
    private func laterOffers(_ task: LaterTask, _ action: LaterResult.Action) -> Bool {
        guard action == .commit, let chat = task.work.flatMap(laterChat(of:)) else { return true }
        return git.offer(gitChat(chat))?.commit == nil
    }
    /// The list is on screen: how it ended has been seen, and git is asked what is left to commit.
    func laterOpened() {
        later.seen()
        lookAtGit(later.list.finished.compactMap { $0.work.flatMap(laterChat(of:)) })
    }
    /// What came of the open chats that were tasks, for their rows in the sidebar. Not of one the person has written in
    /// since: that is their chat now.
    var laterResults: [OpenChat.ID: LaterResult] {
        later.list.finished.reduce(into: [:]) { all, task in
            guard let work = task.work, let result = task.result, let chat = laterChat(of: work) else { return }
            if let conversation = chat.conversation, conversation.sends > conversation.passes { return }
            all[chat.id] = result
        }
    }
    /// Where the window opens: at the project the person used last. After a night the tasks' worktrees were used last, and
    /// nobody has been there.
    func opening(_ projects: [Project]) -> String {
        func ofTask(_ project: Project) -> Bool {
            guard let branch = SidebarWorktree.of(project.path)?.branch else { return false }
            return branch.hasPrefix("later/") || branch.hasPrefix("later-")
        }
        return projects.first { !ofTask($0) }?.path ?? projects.first.map { sidebarPlace(of: $0.path) } ?? ""
    }
    /// The project's check was asked for by a task that has none: the list comes back once its sheet has closed.
    func laterBack() {
        guard laterWaits else { return }
        laterWaits = false
        show(.later)
    }
    /// Review and Commit… of a result: its chat, with the sheet its turn's card has. Nothing is committed without that sheet.
    private func laterAct(_ task: LaterTask, _ action: LaterResult.Action) {
        guard let chat = laterShow(task), action == .review || action == .commit else { return }
        Task {
            // The list's sheet closes first: a window has one sheet at a time.
            try? await Task.sleep(for: .milliseconds(50))
            guard terminals.shown === chat else { return }
            if action == .commit { git.commit(gitChat(chat)) } else if chat.conversation != nil { reviewed = chat.id }
        }
    }
    /// Shows a task's chat, and returns it. One that was closed since is among its worktree's earlier chats.
    @discardableResult
    private func laterShow(_ task: LaterTask) -> OpenChat? {
        guard let work = task.work else { return nil }
        if let chat = laterChat(of: work) {
            show(chat, focus: true)
            return chat
        }
        if screen != .projects { show(.projects) }
        choose(work.folder)
        return nil
    }
    func laterChat(of work: LaterTask.Work) -> OpenChat? {
        terminals.chats.last { chat in
            chat.folder == work.folder && (work.session == nil || chat.conversationID == nil || chat.conversationID == work.session)
        }
    }

    // MARK: Quitting

    /// What to ask before the app quits. Nil when nothing would be cut off.
    var quitQuestion: String? {
        guard prompting?.unsaved == true else { return quits }
        return (quits.map { $0 + " " } ?? "Quit? ") + "What you changed in the prompt isn’t saved."
    }
    private var quits: String? {
        if later.running { return "Quit and stop Run Later? " + (later.list.waiting.isEmpty ? "The task at work ends." : "Its other tasks will not start by themselves.") }
        if let words = awayQuit() { return words }
        if let date = later.armed { return "Quit? Run Later starts at \(LaterClock().time(date)) only while \(appName) is open." }
        return terminals.quitQuestion
    }
}

/// A task's chat in the window, as the list sees it: judged each time from how it is, never from a count kept beside it.
@MainActor final class LaterWindowChat: LaterChat {
    private weak var state: PickerState?
    private weak var chat: OpenChat?
    /// How many turns there were as the last message went, and as the task's own did.
    private var before = 0, first = 0

    init(_ state: PickerState, _ chat: OpenChat) {
        self.state = state
        self.chat = chat
    }

    var session: String? { chat?.conversationID }

    func sight() -> LaterSight {
        var sight = Self.sight(state, chat, after: before)
        if let conversation = chat?.conversation { sight.look(conversation, from: first) }
        return sight
    }
    /// A chat as Run Later and Go On Without Me see one. `after`: how many turns there were as its message went.
    static func sight(_ state: PickerState?, _ chat: OpenChat?, after before: Int) -> LaterSight {
        guard let state, let chat, state.terminals.chats.contains(where: { $0 === chat }) else { return LaterSight(doing: .gone, proof: .nothing) }
        // Moved to its terminal: whoever did that goes on with it.
        guard let conversation = chat.conversation else { return LaterSight(doing: .working, proof: proof(chat), blocked: blocked(chat), person: true) }
        return LaterSight(doing: doing(chat, conversation, after: before), asks: asks(conversation), because: because(state, chat, conversation), proof: proof(chat), blocked: blocked(chat), stuck: chat.circles, person: conversation.sends > conversation.passes)
    }
    static func proof(_ chat: OpenChat) -> LaterProof {
        guard let fence = chat.fence, !fence.over else { return .nothing }
        // A run that is not to be kept is none of the list's.
        guard let run = fence.run else { return .fails }
        if fence.proves() { return .holds }
        // Its shell's own files come first, and the trial after them: until then nothing of the harness runs.
        return run.asked.flatMap { Fence.tried($0) } == nil ? .nothing : .fails
    }
    /// Whether macOS keeps the harness's own process off the internet, asked of the one the proof above is of. Where there
    /// is none nothing could reach it.
    static func blocked(_ chat: OpenChat) -> Bool {
        guard let ask = chat.fence?.run?.asked, let leader = chat.process?.pid, let harness = Fence.kept(ask, leader: leader) else { return true }
        return NetworkBlock.fenced(harness)
    }
    /// The card's own words, for the list: the chat has the card only as long as the program that asks.
    private static func asks(_ conversation: ChatSessionController) -> String? {
        if let approval = conversation.pendingApproval?.approval { return approval.summary }
        for item in conversation.turns.last?.items.reversed() ?? [] {
            guard case .question(let question) = item.content, question.pending else { continue }
            return question.parts.map { part in
                part.text + (part.choices.isEmpty ? "" : " (" + part.choices.map(\.label).joined(separator: ", ") + ")")
            }.joined(separator: "\n")
        }
        return nil
    }
    /// Why a card is there that Don't Ask in This Folder would have answered: something of the chat is not kept, as a
    /// program that the person's shell files start.
    private static func because(_ state: PickerState, _ chat: OpenChat, _ conversation: ChatSessionController) -> String? {
        guard conversation.permission == .inFolder, conversation.pendingApproval != nil, let why = state.whyLoose(chat) else { return nil }
        let loose = state.unkept(chat)
        guard !loose.isEmpty else { return "It had to ask: " + why + "." }
        return (loose.count == 1 ? "\(ChatMarks.shown(loose[0].name)) runs" : "\(loose.count) programs run") + " outside its folder, so it had to ask."
    }
    private static func doing(_ chat: OpenChat, _ conversation: ChatSessionController, after before: Int) -> LaterSight.Doing {
        if conversation.folderTrust != nil { return .asking }
        switch conversation.status {
        case .waitingApproval, .waitingQuestion: return .asking
        case .starting, .working, .retrying: return .working
        case .idle, .ended: break
        }
        if let held = conversation.held { return .waiting(String(held.line.dropFirst("Waiting for ".count))) }
        if conversation.opening || !conversation.holdsBack && conversation.queued.contains(where: { !$0.kept }) { return .working }
        // The project's check follows the turn, and a failure goes back to the model: the task isn't over before both are.
        if let checker = conversation.checker, !checker.resting { return checker.running ? .checking : .working }
        return .resting(rest(chat, conversation, after: before))
    }
    /// How the turn that followed the message ended. One the program did not live to end is no turn the person stopped.
    private static func rest(_ chat: OpenChat, _ conversation: ChatSessionController, after before: Int) -> LaterSight.Rest {
        let turns = conversation.turns
        guard turns.count > before, let turn = turns.last else {
            guard case .ended(let error) = conversation.phase else { return LaterSight.Rest() }
            return LaterSight.Rest(turn: "none", stop: .error(conversation.setup?.words ?? error ?? "it ended before its turn began"))
        }
        var stop = turn.stop ?? .cancelled
        if case .ended(let error) = conversation.phase, stop == .cancelled { stop = .error(error ?? "\(chat.harness.name) ended by itself") }
        let unrun = stop == .endTurn && ChatCheck.unrun(turn)
        guard let checker = conversation.checker else { return LaterSight.Rest(turn: turn.id, stop: stop, unrun: unrun) }
        // Only a run that saw the last change says anything of it.
        let run = checker.seen, loop = checker.loop
        return LaterSight.Rest(turn: turn.id, stop: stop, check: run, unchecked: run == nil && checker.last != nil ? "its check did not see the last change" : nil,
                               tries: loop.sent - (loop.end == .unsent ? 1 : 0), same: loop.end == .same, unrun: unrun)
    }

    func send(_ message: String, _ files: [KeptComposer.File]) async -> Bool {
        guard let conversation = chat?.conversation else { return false }
        before = conversation.turns.count
        first = before
        do {
            try await conversation.send(message, attachments: KeptComposer.Message(text: message, files: files).attachments)
            return true
        } catch { return false }
    }
    func tell(_ line: String) async -> Bool {
        // A message starts a program that has gone, and that one has proved nothing.
        guard let chat, let conversation = chat.conversation, conversation.running else { return false }
        if !conversation.busy { before = conversation.turns.count }
        chat.startsAfresh()
        return await conversation.tellAlone(line)
    }
    func end() async -> Bool {
        guard let chat else { return true }
        let program = chat.process
        await chat.conversation?.end()
        var ended = if let program { await ProcessTree.end(ProcessTree.targets(for: program), grace: .zero).isEmpty } else { true }
        if await !Self.sweep(chat.id) { ended = false }
        // The check is a program of its own. One at work ends with the task, and so does one that would begin only now,
        // once the files of the last turn are known. The list waits for this for so long and then stops.
        while let checker = chat.conversation?.checker, !checker.resting {
            checker.stopRun()
            try? await Task.sleep(for: .milliseconds(50))
        }
        // The chat stays in the sidebar, and calls the person as any other from here on.
        chat.unattended = false
        return ended
    }
    /// Ends what the task left running that has gone from its tree, as a server behind `nohup`: it would run on beside the
    /// next one. Only what began inside the task's fence. A program that the person's own shell files start is outside it, and
    /// may serve their other shells; what may hold somebody's work (`ProcessStray.Kind.person`) stays too.
    @concurrent nonisolated static func sweep(_ chat: UUID, kin: ProcessKin = .shared) async -> Bool {
        let own = kin.strays(of: chat).filter { $0.kind == .own && NetworkBlock.sandboxed($0.entry.pid) }
        guard !own.isEmpty else { return true }
        let left = await ProcessKin.end(own, patience: .seconds(3))
        return left.isEmpty ? true : await ProcessTree.end(ProcessTree.Targets(leftovers: left.map(\.entry)), grace: .zero).isEmpty
    }
    func handOver() {
        chat?.unattended = false
        chat?.conversation?.untell()
    }
}
