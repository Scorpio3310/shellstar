import Foundation

// Check After Each Turn in the window: a project's check and its sheet, Run Check, and what a chat's checker needs of the
// app (see ProjectCheck.swift and ChatChecker.swift).

extension PickerState {
    /// A project's check as the window shows it. Off only where it was removed. What runs is read again from the file.
    func check(for path: String) -> ProjectCheck? {
        guard !checks.isEmpty, path.hasPrefix("/") else { return nil }
        if let own = checks[path] { return own }
        // A worktree has its repository's. Which that is stays the same, and each look for it reads the disk.
        let owner = checkOwners[path] ?? ProjectInstructions.owner(path)
        checkOwners[path] = owner
        return checks[owner]
    }
    /// The sheet, for a project's folder or a chat's; the project shown without one.
    func showCheck(_ folder: String? = nil) {
        let target = folder ?? path
        guard target.hasPrefix("/") else { return }
        checkEditor?.close()
        checkEditor = checkEditor(for: target)
        if selected == nil { touched &+= 1; screen = .check } else { show(.check) }
    }
    /// A folder's check as it is saved, to be tried there: in the sheet, and after a merge in the merge's own.
    func checkEditor(for target: String) -> CheckEditor {
        CheckEditor(path: target, saved: store.check(for: target), kept: fence(for: target).on,
                    port: .init(trusted: { [weak self] in self?.trusts(target) ?? false },
                                fence: { [weak self] in self?.checkFence(in: target) ?? .unproved("The project was closed.") }, runner: checkRunner,
                                question: { [weak self] in self.flatMap { $0.terminals.chatMode.trust?.ask($0.harness(in: target).id, target) } },
                                trust: { [weak self] in self?.terminals.chatMode.trust?.keep($0) }))
    }
    /// What the sheet says. Nil is Remove: the project's row says Off from then on, and nothing runs, Run Check neither.
    func saveCheck(_ check: ProjectCheck?) {
        guard let editor = checkEditor else { return }
        var next = check
        if next == nil, var last = editor.saved { last.on = false; next = last }
        do { try store.assign(editor.path, check: next) } catch {
            notice = "The check could not be saved. " + error.localizedDescription
            return
        }
        checks = store.checks()
        show(.projects)
    }
    /// The sheet has closed, whichever way: a run of Try Now ends with it.
    func closeCheck() {
        checkEditor?.close()
        checkEditor = nil
    }

    // MARK: A chat's

    /// Whether Run Check has something to run in the chat, and a turn whose line can say what came of it.
    func canCheck(_ chat: OpenChat) -> Bool {
        guard let conversation = chat.conversation, let checker = conversation.checker else { return false }
        return !conversation.turns.isEmpty && checker.ready
    }
    func runCheck(_ chat: OpenChat) {
        guard canCheck(chat), let conversation = chat.conversation, let turn = conversation.turns.last else { return }
        conversation.checker?.run(on: turn.id)
    }

    /// The checker of a conversation in the Chat view.
    func checker(for chat: OpenChat, _ conversation: ChatSessionController) -> ChatChecker {
        ChatChecker(port: checkPort(for: chat, conversation), runner: checkRunner)
    }
    /// What it needs of the app. The checks of Run Later put a runner and a fence of their own under it.
    func checkPort(for chat: OpenChat, _ conversation: ChatSessionController) -> ChatChecker.Port {
        let folder = chat.folder, tool = chat.tool
        return ChatChecker.Port(
            check: { [weak self, weak chat] in
                guard var check = self?.store.check(for: folder) else { return nil }
                // Nobody is there to send a task's failure back (Run Later). Once the chat is the person's, their choice counts.
                if chat?.unattended == true, check.tries == 0 { check.tries = RunLater.tries }
                return check
            },
            folder: { folder },
            // Without a gate there is no knowing, and nothing runs.
            trusted: { [weak chat] in chat?.chatMode.trust.map { $0.ask(tool, folder) == nil } ?? false },
            fence: { [weak self, weak chat] in
                guard let self, let chat else { return .unproved("The chat was closed.") }
                return self.fenceOfCheck(chat)
            },
            busy: { [weak conversation] in conversation?.busy ?? true },
            held: { [weak conversation, weak chat] in conversation?.holdsCheck(stuck: chat?.stuck != nil) },
            send: { [weak conversation] in await conversation?.sendCheck($0, asked: $1) ?? false },
            interrupt: { [weak conversation] in Task { await conversation?.stop() } },
            after: { [weak conversation] in _ = await conversation?.undo.extend($0) },
            settled: { [weak conversation] in conversation?.checkSettled($0) },
            passed: { [weak conversation] in conversation?.checkPassed() })
    }
    /// As a chat's programs start: the person's own shell, and the variables a chat gets.
    private var checkRunner: CheckRunner {
        CheckRunner(shell: setup.shell, environment: ChatEnvironment.make(setup.environment, version: setup.release))
    }

    // MARK: What holds a chat holds its check

    /// What the check of a chat runs inside: its fence, which has Block Internet in it where both are on, or Block
    /// Internet's own sandbox alone. Where one of them can't be made, or the chat's own does not hold, the check does not run.
    func fenceOfCheck(_ chat: OpenChat) -> CheckFence {
        // The program runs, was to be kept, and is not: nothing more runs beside it.
        if let fence = chat.fence, fence.on, !fence.over, !fence.proves() { return .unproved("This chat’s own fence does not hold.") }
        if let kept = checkFence(of: chat) { return kept }
        guard network.switches(of: chat.id).enclosed || network.wanted(chat.id).enclosed else { return .open }
        do {
            let held = try NetworkBlock.program(in: chat.folder)
            return .inside(held.command, environment: held.environment)
        } catch { return .unproved(error.localizedDescription) }
    }
    /// The same for Try Now, which has no chat: the project's own setting.
    private func checkFence(in folder: String) -> CheckFence {
        let setting = store.fence(for: folder)
        guard setting.on else { return .open }
        let git = Fence.gitFencing(for: folder)
        do {
            let start = try Fence.start(FencePlan(project: folder, extra: setting.also, cache: Fence.cacheFolder(for: folder, harness: "").path, short: Fence.shortRoot.path,
                                                  tag: "shellstar-check", harness: "", common: git.common, worktree: git.worktree))
            return .inside([Fence.sandbox, "-p", start.profile], environment: start.environment)
        } catch { return .unproved(error.localizedDescription) }
    }
    /// Whether the person trusts a folder, as its chats would ask.
    private func trusts(_ folder: String) -> Bool { terminals.chatMode.trust.map { $0.ask(harness(in: folder).id, folder) == nil } ?? false }
}

extension GitCheck {
    /// What the commit sheet says of a run. Nil of one that gave no answer, or one that does not agree with its own output:
    /// the line in the chat says that.
    init?(_ run: CheckRun, stale: Bool) {
        let result: Result
        switch run.state {
        case .passed where run.clean: result = .passed
        case .passed where !run.tests.isEmpty: result = .weakened
        case .failed: result = .failed
        default: return nil
        }
        self.init(command: run.check.command, result: stale ? .stale : result)
    }
}
