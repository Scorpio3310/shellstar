import AppKit

// How a chat without a project starts, and how one goes on in a project. Both go the way of a project: its folder is
// selected, its page asks what one wants to ask, and the chat begins there with what is written.

/// What was written in the small window, for the chat that starts.
struct LooseWords: Equatable, Sendable {
    var text = ""
    var attachments: [ChatAttachment] = []
}

/// What the window keeps of the chats without a project while it is open.
@MainActor @Observable final class LooseDesk {
    /// The folder could not be made: a banner says why, until it is closed or the next chat starts.
    var refusal: LooseChats.Refusal?
    /// The sheet Go On in a Project, while it is up.
    var going: GoOnEditor?
    /// Where chats went on, by the chat they went on from: a quiet line in that one says so.
    private(set) var went: [OpenChat.ID: Went] = [:]
    struct Went: Equatable {
        /// The project's folder, and the chat that goes on there.
        var folder: String
        var chat: OpenChat.ID
        var name: String { Project(path: folder).name }
    }
    /// The page, or a chat of the small window, is on its way. Another one asked for meanwhile waits for the person to ask
    /// again.
    @ObservationIgnored fileprivate(set) var starting = false
    /// The folder's first harness and model are being chosen on its page.
    @ObservationIgnored fileprivate var settling = false
    /// How long the first chat waits for the engine to say which harnesses it finds. Without an answer it starts with the
    /// harness of new projects.
    @ObservationIgnored var patience = Duration.seconds(6)
    /// Asks for a folder that isn't in the list, on the sheet that asks for it: a panel for the whole app did not come over
    /// that sheet on macOS 26. The checks answer for the person.
    @ObservationIgnored var askFolder: @MainActor () async -> String? = {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose Project"
        guard let sheet = NSApp.keyWindow else { return panel.runModal() == .OK ? panel.url?.path : nil }
        return await panel.beginSheetModal(for: sheet) == .OK ? panel.url?.path : nil
    }

    fileprivate func went(_ chat: OpenChat.ID, to place: Went) { went[chat] = place }
}

extension PickerState {
    // MARK: Starting

    /// File › New Chat Without a Project, and New Chat in the menu bar's item and among these chats.
    func chatWithoutProject() { Task { await openLoose() } }

    /// Shows the page of the chats without a project, with the keyboard in its field. The chat begins there with what is
    /// written, as on a project's page: before something is said there is none.
    func openLoose() async {
        let desk = loose
        guard !desk.starting, desk.going == nil, !launchPending, closeRequest == nil, screen == .projects else { return }
        desk.starting = true
        defer { desk.starting = false }
        // Nothing is made before the first chat there begins, only its page shown.
        if !projects.contains(where: { LooseChats.is($0.path) }) {
            desk.refusal = nil
            visit(Project(path: LooseChats.folder), click: true)
            desk.starting = false
            return await settleLoose()
        }
        guard let folder = await loosePlace() else { return }
        let asked = touched
        await foresee(folder)
        // The person went elsewhere while the choices were being saved.
        guard touched == asked else { return }
        choose(folder)
        guard path == folder else { return }
        visit(Project(path: folder), click: true)
        desk.starting = false
        await settleLoose()
    }
    /// The folder, made when it isn't there. Nil when it can't be, or something is missing on a first start: the window
    /// says it.
    private func loosePlace() async -> String? {
        loose.refusal = nil
        // On a first start the window's page says what is missing, and stays until nothing is.
        if projects.isEmpty {
            guard await known(path, patience: loose.patience), LooseChats.ready(requirements) else { return nil }
        }
        do { return try LooseChats.prepare() } catch {
            loose.refusal = error
            return nil
        }
    }

    /// What came of asking for a chat without a project.
    enum LooseStart {
        /// It started. `took`: it has the words of the small window, in its composer or on their way to the harness.
        case started(OpenChat, took: Bool)
        /// Nothing started, and the window says why. The small window keeps its words.
        case refused
    }

    /// Starts a chat without a project with what the small window holds, sent as the first message, in the Chat view. The
    /// folder is made first. Its first chat chooses its harness and its model by itself (`LooseChats.harness`, `.model`),
    /// and keeps them for the folder; later chats go by what its page says.
    @discardableResult
    func startLoose(_ words: LooseWords) async -> LooseStart {
        let desk = loose
        // A sheet or a question in the window is answered first: what is written in one would go with it.
        guard desk.going == nil, closeRequest == nil, screen == .projects else {
            notice = "Answer what the window asks first. What you wrote is still in the small window."
            return .refused
        }
        guard !desk.starting, !launchPending else { return .refused }
        desk.starting = true
        defer { desk.starting = false }
        desk.refusal = nil
        if chatPlace == .terminal {
            notice = "New chats open in the Terminal app, so this one can't start from the small window. Choose This Window for chats first."
            return .refused
        }
        guard let folder = await loosePlace() else { return .refused }
        choose(folder)
        guard path == folder, await known(folder, patience: desk.patience) else { return .refused }
        if catalog.state == .ready { await settle(folder) }
        // The person went elsewhere while the choices were being saved.
        guard path == folder, terminals.shownID == nil else { return .refused }
        let before = Set(terminals.chats.map(\.id)), held = optionHeld
        // What was written in the small window needs the Chat view, wherever new chats begin.
        optionHeld = { [newChats] in newChats == .terminal }
        launch("new")
        optionHeld = held
        guard let chat = await started(in: folder, besides: before) else { return .refused }
        guard hand(words, to: chat) else {
            notice = "\(chat.harness.name) has no Chat view. What you wrote is still in the small window."
            return .started(chat, took: false)
        }
        return .started(chat, took: true)
    }

    /// Waits until the engine of the selected folder has said which models it has and which harnesses it finds. False
    /// when the person went elsewhere meanwhile. An engine that does not run has said so.
    private func known(_ folder: String, patience: Duration) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + patience
        while path == folder, terminals.shownID == nil, screen == .projects {
            // A folder made again is marked as gone until the next look.
            let early = listed == nil && !absent && catalog.state == .ready || !available(folder)
            if ![.checking, .loading].contains(catalog.state), !early || clock.now >= end { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    /// The folders the person works in, the newest first: what their chats use is taken here too.
    var looseUsed: [String] { recentFolders.filter { !LooseChats.is($0.path) && $0.time > 0 }.map(\.path) }
    func looseHarness(of listed: [Harness]) -> String? {
        LooseChats.harness(of: listed, last: looseUsed.map { uses[$0] ?? fallbackTool } + [fallbackTool], limit: catalog.models.compactMap(\.limit).max())
    }

    /// The first harness and model of the folder, chosen before its page shows, so that the page names them from the
    /// start. Only where the engine on show is the folder's as well and has answered: else they are chosen on the page.
    private func foresee(_ folder: String) async {
        guard uses[folder] == nil, catalog.state == .ready, listed != nil, engine(for: folder).identity == engine.identity else { return }
        // As the small window names them. The model of new projects needs no keeping: a folder without its own has it.
        let (harness, model) = loosePlan(), kind = engine.kind
        let keeps = saved[folder] == nil && !model.isEmpty && model != fallback
        do {
            try await save { store in
                try store.assign(folder, harness: harness)
                if keeps { try store.assign(folder, model: model, engine: kind) }
            }
            uses[folder] = harness
            if keeps, engine.kind == kind { saved[folder] = model }
        } catch {}
    }

    /// Whether the page of these chats waits for its first harness or model, and the engine has said what there is. While the First Steps
    /// are open for somebody new they choose.
    var looseUnsettled: Bool {
        LooseChats.is(path) && terminals.shownID == nil && !firstStepsChoose && catalog.state == .ready && listed != nil
            && (uses[path] == nil || saved[path] == nil && chosen?.blocked != false)
    }
    /// Chooses them on the page, where it came before the engine's answer.
    func settleLoose() async {
        let folder = path
        guard LooseChats.is(folder), !loose.settling, !firstStepsChoose else { return }
        loose.settling = true
        defer { loose.settling = false }
        // The First Steps may have been opened meanwhile: there the person chooses.
        if await known(folder, patience: loose.patience), catalog.state == .ready, !firstStepsChoose { await settle(folder) }
    }

    /// Return came before the folder's first harness and model were chosen: they are now, and the chat begins with them.
    func beginSettled(_ chat: OpenChat) {
        let folder = chat.folder
        Task {
            // The window may be at it already.
            while loose.settling { try? await Task.sleep(for: .milliseconds(20)) }
            if looseUnsettled { await settleLoose() }
            guard path == folder, terminals.shownID == nil else { return }
            settleDraft()
            if let draft { begin(draft, settled: true) }
        }
    }

    /// The harness and the model of the folder's first chat, kept as its page keeps a choice. Nothing changes where there
    /// is a choice already.
    private func settle(_ folder: String) async {
        if unmade { return settleStart(folder) }
        if uses[folder] == nil, let listed, let harness = looseHarness(of: listed) {
            if harness == tool {
                // Also when it is the one of new projects: the folder keeps its own when that one changes.
                try? await save { try $0.assign(folder, harness: harness) }
                uses[folder] = harness
            } else {
                pickHarness(harness)
                _ = await finished(within: .seconds(5))
            }
        }
        guard path == folder, saved[folder] == nil, chosen?.blocked != false,
              let model = LooseChats.model(in: catalog, last: looseUsed.compactMap { saved[$0] }) else { return }
        pickModel(model.id)
        _ = await finished(within: .seconds(5))
    }

    /// The same before the first chat, when nothing is written down for it yet: the page names what a chat would run on, and
    /// `beginChats` keeps it. A look at the page weeks before is no choice.
    private func settleStart(_ folder: String) {
        if uses[folder] == nil, let listed, let harness = looseHarness(of: listed) { take(first: harness, for: folder) }
        if saved[folder] == nil, chosen?.blocked != false, let model = LooseChats.model(in: catalog, last: looseUsed.compactMap { saved[$0] }) { saved[folder] = model.id }
    }

    /// The chat that a launch opens in the folder. Nil when it opens none: the window says why, or the person put away
    /// the models it asked to choose from.
    private func started(in folder: String, besides before: Set<OpenChat.ID>) async -> OpenChat? {
        while true {
            if let chat = terminals.chats.last(where: { !before.contains($0.id) && $0.folder == folder }) { return chat }
            guard launchPending || busy || pendingLaunch && screen == .models, path == folder else { return nil }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Gives a new chat the words of the small window, and sends them. The composer takes them first: what can't be sent
    /// is back in it, and the window says why. False when the chat is in its terminal, where a harness may be asking
    /// something that words typed there would answer.
    private func hand(_ words: LooseWords, to chat: OpenChat) -> Bool {
        guard let conversation = chat.conversation else { return false }
        conversation.draft = [words.text, conversation.draft].filter { !$0.isEmpty }.joined(separator: "\n\n")
        // Known before the composer shows, so that a model that can't see pictures gets their paths.
        conversation.vision = ChatAttachments.vision(of: conversation.model, in: catalog.models)
        if !words.attachments.isEmpty { conversation.add(words.attachments) }
        Task.immediate {
            // A message that stays in the conversation has a card that says why.
            do { try await conversation.enter() } catch { if conversation.way?.failed == nil { notice = chatWords(error) } }
        }
        return true
    }

    /// Show in Finder on the page of the folder, which is made again when it is gone.
    func revealLoose() {
        do { reveal(Project(path: try LooseChats.prepare())) } catch { loose.refusal = error }
    }

    // MARK: Going on in a project

    /// The chat that goes with a conversation.
    func chat(of conversation: ChatSessionController) -> OpenChat? { terminals.chats.first { $0.conversation === conversation } }

    /// Why a chat can't go on in a project now, in words for the person. Nil when it can.
    func goOnRefusal(_ chat: OpenChat) -> String? {
        guard let conversation = chat.conversation else { return "Only a chat in the Chat view goes on from a summary." }
        guard conversation.turns.contains(where: { !$0.items.isEmpty }) else { return "This chat has nothing to sum up yet." }
        // Its files may be half written, and the summary would miss the answer.
        guard !conversation.busy else { return "Go On in a Project works when the chat is idle." }
        return nil
    }

    /// The files of a chat without a project that can go along: what it changed, and what the person gave it.
    func goOnFiles(_ conversation: ChatSessionController, in folder: String) -> [GoOnFile] {
        let changed = LooseChats.files(conversation.standing, in: folder)
        let given = LooseChats.given(conversation.turns, sent: Set(conversation.transcript.turns.map(\.id)), in: folder, kept: ChatAttachments.folder.path)
        return changed + given.filter { one in !changed.contains { $0.name == one.name } }
    }

    /// Go On in a Project…: the sheet, with the project a chat was last started in and the files of this chat.
    func askGoOn(_ chat: OpenChat) {
        guard LooseChats.is(chat.folder), loose.going == nil else { return }
        if let refusal = goOnRefusal(chat) { notice = refusal; return }
        guard let conversation = chat.conversation else { return }
        let projects = recentFolders.filter { !LooseChats.is($0.path) && available($0.path) }
        loose.going = GoOnEditor(chat: chat.id, title: SidebarWords.own(chat) ?? "", from: chat.folder,
                                 files: goOnFiles(conversation, in: chat.folder), projects: projects)
    }

    /// Go On There: a new chat in the project, on its engine and with its harness and model, begins in the Chat view with
    /// what this chat came to in its composer, to be read, changed and sent. The ticked files are copied first. This chat
    /// stays as it is. The answer says what kept it from going on, and then this chat shows again and nothing was copied.
    func goOn(_ chat: OpenChat, in project: String, files: [GoOnFile]) async -> String? {
        if let refusal = goOnRefusal(chat) { return refusal }
        guard let conversation = chat.conversation, !loose.starting else { return "Another chat is starting." }
        guard !LooseChats.is(project) else { return "This is the folder the chat is in. Choose another." }
        guard folder(project) else { return LauncherError.missing.rawValue }
        guard printable(project) else { return LauncherError.unlistable.rawValue }
        loose.starting = true
        defer { loose.starting = false }
        func back(_ reason: String) -> String { show(chat); return reason }
        // Which harnesses and models there are is said by the project's own engine, once it is the selected one.
        choose(project)
        guard path == project, await known(project, patience: loose.patience) else { return back("The project was left before the chat could start.") }
        guard catalog.state == .ready else { return back(catalog.message + ".") }
        // The project's harness, else the chat's where that one can't begin in the Chat view.
        guard let runs = [harness, harness(chat.tool)].first(where: { $0.usable && ChatSurface.begins($0.id) }) else {
            return back(harness.usable ? "\(harness.name) cannot begin a chat in the Chat view." : "\(harness.name) is not installed.")
        }
        // The project's model, else the chat's, on this chat alone: the project's own row is left as it is.
        let engine = engine, models = catalog.adapted(to: runs.id), sameEngine = (chat.engine?.identity ?? engine.identity) == engine.identity
        let usual = [modelID] + (sameEngine ? [conversation.model.isEmpty ? chat.model : conversation.model] : [])
        guard let model = usual.lazy.compactMap({ models.model($0) }).first(where: { !$0.blocked }) ?? LooseChats.model(in: models, last: []) else {
            return back("Choose a model for \(Project(path: project).name) first.")
        }
        // A chat kept off the internet goes on so, whatever new chats start with.
        await networks.ready()
        let switches = newSwitches(in: project).closed(with: network.next(chat.id))
        if switches.blocked, let refusal = model.offlineRefusal { return back(refusal) }
        if let problem = await startProblem(runs.id, switches, engine, [model.id]) { return back(problem) }
        let names = files.map(\.name), from = chat.folder, given = GoOnFile.sources(files)
        let copied: LooseCopy.Outcome
        do { copied = try await Task.detached { try LooseCopy.copy(names, from: from, to: project, given: given) }.value }
        catch { return back("Nothing was copied. " + chatWords(error)) }
        let next = openInChat(in: project, model: model.id, tool: runs.id, engine: engine, switches: switches)
        next.limit = model.limit
        beginsNew(next, in: project, heir: blocked(chat))
        next.conversation?.draft = LooseChats.summary(turns: conversation.turns, plan: conversation.plan, title: SidebarWords.own(chat) ?? "",
                                                      harness: chat.harness.name, copied: copied.copied,
                                                      left: goOnFiles(conversation, in: from).map(\.name).filter { !copied.copied.contains($0) })
        if runs.id == Harness.standard, !claudeOverrides.isEmpty { startWarnings[next.id] = claudeOverrides }
        started(in: project)
        loose.went(chat.id, to: LooseDesk.Went(folder: project, chat: next.id))
        // A name that was taken between the look and the copy.
        if let (name, why) = copied.left.min(by: { $0.key < $1.key }) { notice = "\(name): \(why.words(Project(path: project).name))." }
        return nil
    }

    /// Show beside "Went on in coffee-store": the chat there, or its project when that chat was closed.
    func showWent(_ place: LooseDesk.Went) {
        if let chat = terminals.chats.first(where: { $0.id == place.chat }) { show(chat, focus: true) } else { choose(place.folder) }
    }
}
