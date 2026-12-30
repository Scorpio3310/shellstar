import Foundation

// What is being written on a project's page. The page's field is the Chat view's composer, over a chat that has not
// begun: it has a conversation with a composer, files, a mode and its project's harness, model and engine, and it is in
// no list and runs nothing. Return puts that same chat into the window and sends what its composer holds, so nothing is
// written twice. Each project keeps its own, also across a quit, as a chat's composer is kept.

/// The chats that have not begun, by their projects' folders.
@MainActor @Observable final class ProjectDrafts {
    fileprivate(set) var chats: [String: OpenChat] = [:]
    /// The project whose field is to have the keyboard now: its folder, until its page has given it.
    var focus: String?
    /// The row that the arrow keys or the search went to in the sidebar: a project's folder, or a chat's tag. They go on
    /// from there, and its field leaves them the keyboard. Every other way to a page or a chat is to write there.
    @ObservationIgnored var passing: String?
    /// The panels of the page's field.
    let panels = ChoicePanels()
    var panel: ChoicePanels.Panel? { get { panels.open } set { panels.open = newValue } }
    /// One of them is open, the harness's or the model's. To open one is to open the model's.
    var choosing: Bool { get { panels.open != nil } set { if newValue != choosing { panels.open = newValue ? .model : nil } } }
    /// Where each project's next chat works, by the project's folder. None: in that folder.
    var places: [String: ProjectPlace] = [:]
    /// The other worktrees of each project's repository, as they were at the last look.
    var trees: [String: [ProjectTree]] = [:]
    /// And the branches it could change to.
    var branches: [String: [String]] = [:]
    /// What the composers held when the app quit, until their projects' pages show.
    @ObservationIgnored fileprivate var before: [String: KeptComposer] = [:]
    /// What the settings folder has.
    @ObservationIgnored fileprivate var kept: [KeptDraft]?
    /// The settings folder has none any more. What is being written now is written there again at the next look.
    func gone() { if kept != nil { kept = [] } }
}

/// What a project's field held when the app quit.
struct KeptDraft: Codable, Equatable, Sendable {
    var folder: String
    var composer: KeptComposer

    static let most = 50
    /// Without what the app could not have written: the rest of what was written there stays.
    var mended: KeptDraft { composer.sound ? self : KeptDraft(folder: folder, composer: composer.mended) }
    /// Whether everything in it is something the app could have written.
    var sound: Bool { folder.hasPrefix("/") && printable(folder) && composer.queued.isEmpty && composer.sound }
}

extension PickerState {
    /// The selected project's chat that has not begun. Nil while no project is selected, and for a harness without a Chat
    /// view: its page has no field.
    var draft: OpenChat? { drafts.chats[path] }

    /// Has the selected project's page a chat to write in, on the harness, model and engine the project uses now. After a
    /// change of one of them it is made again, and what was written goes with it.
    func settleDraft() {
        guard selected != nil, ChatSurface.offered(tool) else { return }
        if waitsForFolder { return look() }
        let folder = path, before = drafts.chats[folder]
        let model = chosen?.id ?? modelID, engine = engine
        if let before, before.tool == tool, before.model == model, before.engine?.identity == engine.identity { return }
        let chat = OpenChat.conversing(folder: folder, model: model, tool: tool, engine: engine, font: terminals.font, theme: terminals.theme)
        terminals.host(chat)
        chat.draftInChat { [weak self, weak chat] in
            guard let self, let chat else { return }
            self.begin(chat)
        }
        guard let conversation = chat.conversation else { return }
        drafts.chats[folder] = chat
        if let left = before?.conversation { carry(from: left, to: conversation) }
        drafts.before.removeValue(forKey: folder)?.restore(into: conversation)
        #if !TESTING
        triesBlockEarly()
        #endif
    }
    /// The sandbox of Block Internet is tried before the first chat of the app's run that begins with it, which takes two or three seconds.
    /// That is done while the person writes: with nothing to see for it, the first message seemed to have gone nowhere.
    private func triesBlockEarly() {
        let switches = newSwitches(in: path)
        guard switches.blocked || switches.enclosed else { return }
        Task(priority: .utility) { _ = await NetworkBlock.ready() }
    }
    /// Files were added to what was written there before the last quit, and the project's folder is away: put back now, the ones in it would
    /// be lost.
    private var waitsForFolder: Bool { drafts.before[path].map { !$0.whole } == true && !folder(path) }
    /// Moves what one composer holds to another, and the mode, where both are of one harness: another one's words do not
    /// name one of its modes. A picture that is still being made ready comes a moment later.
    private func carry(from left: ChatSessionController, to next: ChatSessionController) {
        if left.harness == next.harness { next.take(mode: left.permission); next.take(effort: left.effort, ultracode: left.ultracodeChosen) }
        let inserted = left.inserted
        next.draft = [left.handOver(), next.draft].filter { !$0.isEmpty }.joined(separator: "\n\n")
        next.inserted = inserted
        next.attachments = left.attachments + next.attachments
        left.attachments = []
        guard ChatAdding.busy(left) else { return }
        ChatAdding.add(to: next) {
            _ = await ChatAdding.done(left)
            next.add(left.attachments)
            left.attachments = []
        }
    }

    /// Where a new chat of the harness begins: where Settings says, or with ⌥ in the other place. One whose version the
    /// Chat view could not follow begins in its terminal; ⌥ goes by the person.
    func place(of harness: String, option: Bool = false) -> ChatSurface {
        guard ChatSurface.begins(harness), option || !unreadHarnesses.holds(harness, installed: installedVersions[harness]) else { return .terminal }
        return option ? newChats.other : newChats
    }
    /// Whether a new chat of the selected project opens in a terminal, the window's or Terminal's.
    var opensInTerminal: Bool { chatPlace == .terminal || place(of: tool) == .terminal }

    /// Whether the page's field can be written in: in the Chat view always, and for a chat that opens in a terminal where
    /// the harness takes its first message as it starts.
    var takesWords: Bool { ChatSurface.offered(tool) && (!opensInTerminal || !harness.first.isEmpty && !endsOptions) }
    /// The project's launch options have a "--" of their own: what follows it may be a message already, and one more behind
    /// it would be a second.
    private var endsOptions: Bool { (try? LaunchOptions.words(optionsText))?.contains("--") == true }
    /// Why what is written can't go along to a terminal. The words stay in the field.
    var unsendable: String? {
        guard let first = draft?.conversation?.firstMessage else { return nil }
        if !takesWords { return "\(harness.name) takes no first message as it starts. What you wrote is still in the field." }
        return ChatLaunch.first(first, for: tool) == nil ? Self.tooLong(harness.name) : nil
    }
    static func tooLong(_ harness: String) -> String { "This message is too long to start \(harness) in its terminal with. Begin the chat and paste it there." }
    /// What was written went along with the start of a chat in a terminal: the page's field is empty again, and the chat
    /// has its name from it, as something was said there from the first moment.
    func wentToTerminal(_ first: String, from draft: OpenChat, as started: OpenChat? = nil) {
        draft.conversation?.draft = ""
        draft.conversation?.attachments = []
        if let started, let line = OpenChat.firstLine(first) { started.name(topic: line) }
    }

    /// Return on the page: the chat begins with what its composer holds, where it is to work (`ProjectPlace`). With nothing
    /// written there is nothing to begin with, but a terminal opens empty: the first message is as well written there. What
    /// stands in the way is said, and the words stay in the field. `settled`: the first harness and model of the chats without a
    /// project have been chosen for it (`beginSettled`).
    func begin(_ chat: OpenChat, settled: Bool = false) {
        guard drafts.chats[chat.folder] === chat, chat.folder == path, !launchPending, !worktreeBusy, let conversation = chat.conversation else { return }
        // Nothing begins with the name of a kept prompt: its words come into the field first.
        if insertsCalled(in: conversation, again: { [weak self] in self?.begin(chat) }) { return }
        let inChat = place(of: chat.tool, option: optionHeld()) == .chat && chatPlace == .window
        if inChat || LooseChats.is(chat.folder), !drafted(chat.folder) { return }
        // A picture just pasted goes with it.
        if ChatAdding.busy(conversation) {
            Task { if await ChatAdding.done(conversation) { begin(chat) } }
            return
        }
        // Asked here, under the field: in the chat it would stand between the words and their answer.
        if inChat, place == .here, conversation.asksTrust() { return }
        // The words wait for the engine. One that is stopped is started for them.
        let stopped = catalog.state == .offline && !absent && engine.has(.start)
        if stopped || starting || [.checking, .loading].contains(catalog.state) {
            beginWhenReady(chat)
            if stopped, !starting { startServer() }
            return
        }
        // They come with the engine's answer, for which the words may have waited.
        if looseUnsettled, !settled { return beginSettled(chat) }
        // Without a model that can be used, the models show first (`launch`), and this is asked again.
        if place != .here, catalog.state == .ready, chosen?.blocked == false { return beginElsewhere() }
        launch("new", draft: chat)
    }
    /// Open in Terminal, on the page of a harness that takes no words as it starts.
    func beginInTerminal() { if place == .here { launch("new") } else { beginElsewhere() } }
    /// New Chat, wherever it is asked for: the project's page, with the cursor in its field. A chat has its row in the sidebar
    /// from its first message on. From a chat in a worktree it is the project's page too, and the chat works in that worktree.
    func newChat(in project: Project) {
        let home = sidebarPlace(of: project.path)
        guard home != project.path, let origin = projects.first(where: { $0.path == home }) else { return visit(project, click: true) }
        visit(origin, click: true)
        if place == .here { place = .tree(project.path) }
    }
    /// A click on a project's row, or its choice by a key: its page. A click is to write there, also on the row that is
    /// chosen already; keys go on through the list.
    func visit(_ project: Project, click: Bool) {
        drafts.passing = click ? nil : project.path
        select(project)
        if click { drafts.focus = project.path }
    }
    /// Whether something is written on a project's page.
    func drafted(_ folder: String) -> Bool {
        guard let conversation = drafts.chats[folder]?.conversation else { return false }
        return !conversation.attachments.isEmpty || !conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    /// What was written on a project's page goes along to the worktree that was made for it, which is selected now, and
    /// its chat begins there.
    func beginInWorktree(of origin: String) {
        settleDraft()
        guard let left = drafts.chats[origin]?.conversation, let draft, let next = draft.conversation, left !== next else { return }
        carry(from: left, to: next)
        begin(draft)
    }
    /// The project keeps to its folder in another way now, or no longer: a chat that was to ask nothing in its folder, or
    /// begins as one now, goes with it.
    func followFence() {
        guard let conversation = draft?.conversation else { return }
        let setting = fence(for: path)
        if setting.on, setting.unasked { conversation.take(mode: .inFolder) }
        else if conversation.permission == .inFolder { conversation.take(mode: ChatSessionController.standard(tool)) }
    }
    /// The page's chat is in the window: the project's next one starts with an empty field.
    func leaveDraft(_ chat: OpenChat) {
        if drafts.chats[chat.folder] === chat { drafts.chats[chat.folder] = nil }
    }

    // MARK: Across a quit

    /// Reads what the fields held when the app quit. Nothing while the chats from last time are not brought back.
    func restoreDrafts() {
        guard drafts.kept == nil else { return }
        let found = store.drafts()
        drafts.kept = found
        for item in found where drafts.chats[item.folder] == nil { drafts.before[item.folder] = item.composer }
    }
    /// Writes what the fields hold, when it is not what was written last.
    func keepDrafts() {
        guard restoresChats, let before = drafts.kept else { return }
        var held = drafts.before
        for (folder, chat) in drafts.chats { held[folder] = KeptComposer(chat.conversation)?.words }
        let next = held.map { KeptDraft(folder: $0.key, composer: $0.value).mended }.filter(\.sound).sorted { $0.folder < $1.folder }
        guard next != before else { return }
        drafts.kept = next
        enqueue { [self] in
            do { try await save { try $0.keep(drafts: next) } }
            // Not there yet. The next look finds the difference again.
            catch { if drafts.kept == next { drafts.kept = before } }
        }
    }
}

extension ChatSessionController {
    /// What the composer holds, as the first message of a chat in a terminal: a word of a command holds no picture and no
    /// file, so they go as their paths, as a model that can't see gets them. Nil with nothing written.
    var firstMessage: String? { firstMessage(with: attachments) }
    /// The same as a chat that is kept to its folder can go by: with the paths of copies of what it could not read there
    /// (LooseFiles.swift).
    func givenFirstMessage() async throws -> String? { firstMessage(with: try await brought(attachments, opened: true)) }
    private func firstMessage(with attachments: [ChatAttachment]) -> String? {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty || !attachments.isEmpty else { return nil }
        var said = "", files: [String] = []
        for part in ChatUserMessage(text: words, attachments: Self.seen(attachments, by: .blind)).parts {
            switch part {
            case .text(let text): said = text
            case .image(let path), .file(let path): files.append(path)
            }
        }
        return ClaudeStreamEngine.prompt(said, mentioning: files)
    }
}
