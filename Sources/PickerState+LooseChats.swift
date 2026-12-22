import AppKit
import ObjectiveC

// How a chat without a project starts, and how one goes on in a project. Both go the way of a project: its folder is
// selected, its engine says what it has, and the chat starts there.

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
    /// A chat is on its way. Another one asked for meanwhile waits for the person to ask again.
    @ObservationIgnored fileprivate(set) var starting = false
    /// How long the first chat waits for the engine to say which harnesses it finds. Without an answer it starts with the
    /// harness of new projects.
    @ObservationIgnored var patience = Duration.seconds(6)
    /// Asks for a folder that isn't in the list. The checks answer for the person.
    @ObservationIgnored var askFolder: @MainActor () -> String? = {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose Project"
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    fileprivate func went(_ chat: OpenChat.ID, to place: Went) { went[chat] = place }
}

extension PickerState {
    private nonisolated(unsafe) static var deskKey: UInt8 = 0
    /// The window's desk for the chats without a project.
    var loose: LooseDesk {
        if let desk = objc_getAssociatedObject(self, &Self.deskKey) as? LooseDesk { return desk }
        let desk = LooseDesk()
        objc_setAssociatedObject(self, &Self.deskKey, desk, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return desk
    }

    // MARK: Starting

    /// File › New Chat Without a Project, New Chat in the menu bar, and Just Chat.
    func chatWithoutProject() { Task { await startLoose() } }

    /// What came of asking for a chat without a project.
    enum LooseStart {
        /// It started. `took`: it has the words of the small window, in its composer or on their way to the harness.
        case started(OpenChat, took: Bool)
        /// Nothing started, and the window says why.
        case refused
    }

    /// Starts a chat without a project, as New Chat starts one in a project. The folder is made first. Its first chat
    /// chooses its harness and its model by itself (`LooseChats.harness`, `.model`), and keeps them for the folder; later
    /// chats go by its rows. `words`: what the small window holds, sent as the first message, in the Chat view.
    @discardableResult
    func startLoose(_ words: LooseWords? = nil) async -> LooseStart {
        let desk = loose
        // A sheet or a question in the window is answered first: what is written in one would go with it.
        guard !desk.starting, desk.going == nil, !launchPending, closeRequest == nil, screen == .projects else { return .refused }
        desk.starting = true
        defer { desk.starting = false }
        desk.refusal = nil
        if words != nil, chatPlace == .terminal {
            notice = "New chats open in Terminal, so this one can't start from the small window. Choose This Window for chats first."
            return .refused
        }
        // On a first start the welcome screen says what is missing, and stays until nothing is.
        if projects.isEmpty {
            guard await known(path, patience: desk.patience), LooseChats.ready(requirements) else { return .refused }
        }
        let folder: String
        do { folder = try LooseChats.prepare() } catch {
            desk.refusal = error
            return .refused
        }
        choose(folder)
        guard path == folder, await known(folder, patience: desk.patience) else { return .refused }
        if catalog.state == .ready { await settle(folder) }
        // The person went elsewhere while the choices were being saved.
        guard path == folder, terminals.shownID == nil else { return .refused }
        let before = Set(terminals.chats.map(\.id)), held = optionHeld
        // What was written in the small window needs the Chat view, wherever new chats begin.
        if words != nil { optionHeld = { [newChats] in newChats == .terminal } }
        launch("new")
        optionHeld = held
        guard let chat = await started(in: folder, besides: before) else { return .refused }
        guard let words else { return .started(chat, took: false) }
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

    /// The harness and the model of the folder's first chat, kept as its rows keep a choice. Nothing changes where there
    /// is a choice already.
    private func settle(_ folder: String) async {
        let others = recentFolders.filter { !LooseChats.is($0.path) && $0.time > 0 }.map(\.path)
        if uses[folder] == nil, let listed,
           let harness = LooseChats.harness(of: listed, last: others.map { uses[$0] ?? fallbackTool } + [fallbackTool],
                                            limit: catalog.models.compactMap(\.limit).max()) {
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
              let model = LooseChats.model(in: catalog, last: others.compactMap { saved[$0] }) else { return }
        pickModel(model.id)
        _ = await finished(within: .seconds(5))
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
        Task {
            do { try await conversation.enter() } catch { notice = chatWords(error) }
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

    /// Go On in a Project…: the sheet, with the project a chat was last started in and the files this chat changed.
    func askGoOn(_ chat: OpenChat) {
        guard LooseChats.is(chat.folder), loose.going == nil else { return }
        if let refusal = goOnRefusal(chat) { notice = refusal; return }
        guard let conversation = chat.conversation else { return }
        let projects = recentFolders.filter { !LooseChats.is($0.path) && available($0.path) }
        loose.going = GoOnEditor(chat: chat.id, title: SidebarWords.own(chat) ?? "", from: chat.folder,
                                 files: LooseChats.files(conversation.standing, in: chat.folder), projects: projects)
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
        var switches = network.newChat
        let own = network.switches(of: chat.id)
        switches.blocked = switches.blocked || own.blocked
        switches.quiet = switches.quiet || own.quiet
        if switches.blocked {
            if let refusal = model.offlineRefusal { return back(refusal) }
            if let problem = await NetworkBlock.ready() { return back(problem) }
        }
        let names = files.map(\.name), from = chat.folder
        let copied: LooseCopy.Outcome
        do { copied = try await Task.detached { try LooseCopy.copy(names, from: from, to: project) }.value }
        catch { return back("Nothing was copied. " + chatWords(error)) }
        let next = openInChat(in: project, model: model.id, tool: runs.id, engine: engine, switches: switches)
        next.limit = model.limit
        next.conversation?.draft = LooseChats.summary(turns: conversation.turns, plan: conversation.plan, title: SidebarWords.own(chat) ?? "",
                                                      harness: chat.harness.name, copied: copied.copied,
                                                      left: LooseChats.files(conversation.standing, in: from).map(\.name).filter { !copied.copied.contains($0) })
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
