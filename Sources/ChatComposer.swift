import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The field under the conversation: the message, files to send with it, the model and the mode for the next message,
/// and Send, which is Stop while a turn runs.
struct ChatComposer: View {
    let state: PickerState
    let chat: OpenChat
    @Bindable var conversation: ChatSessionController
    /// A notice stands over the composer: the one about the model's context, on the composer itself, waits for it.
    var noticed = false
    /// On a project's page, where the harness and the engine are chosen in the foot too, and Return begins the chat. Nil
    /// in a chat.
    var page: ProjectField?
    /// It stands at the top, on a project's page and in a chat that has no message yet: an empty field is taller, and its
    /// lists hang down from it.
    var high = false
    /// Who stands on the edge of the dock's topmost card.
    var aster: AsterPlace?
    @Environment(\.chatFoot) private var foot
    /// Where the composer ends, in the window's content.
    @State private var bottom: CGFloat = 0
    /// Where it begins, in steps, and how much of the window is the toolbar's, under which the column goes.
    @State private var top: CGFloat = 0
    static let bar: CGFloat = 52
    /// For a list that hangs down from it, or stands over it, which in a low window ran up under the toolbar.
    private var room: CGFloat { high ? foot.map { $0 - bottom - 8 - 12 } ?? .infinity : top > 0 ? top - Self.bar - 8 - 4 : .infinity }
    @FocusState private var focused: Bool
    /// Escape came in the moment between the field having the keyboard and SwiftUI hearing of it (`WritingField.take`): the
    /// field lets go once it has heard, or what it hears would undo it.
    @State private var leaving: ContinuousClock.Instant?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.chatType) private var type
    /// Which composer this is, where a chat's takes the place of its project's page.
    @State private var mark = UUID()
    /// The `/` menu's row that the arrows move, by its place among the rows.
    @State private var choice = ChatMenuChoice()
    private var chosen: Int {
        get { choice.row(for: listed, first: menu.map { $0.first ?? -1 } ?? 0) }
        nonmutating set { choice.choose(newValue, for: listed, pointer: NSEvent.mouseLocation) }
    }
    /// What the list over the composer is for: the command or the file being typed.
    private var listed: String? { menu?.query ?? mentions?.query }
    /// Whether the person chose it, and not the list.
    private var choseIt: Bool { choice.row(for: listed, first: -2) >= 0 }
    private func point(at row: Int) { choice.point(at: row, for: listed, pointer: NSEvent.mouseLocation) }
    /// The draft the menu was closed at with Escape: it stays closed until the draft changes.
    @State private var closedAt: String?
    /// The panel a command opened over the composer.
    @State private var panel: ChatPanel?
    /// When the composer's own handling last took the Return key. The field's submit that follows the same key, a
    /// moment later, does nothing more.
    @State private var returned: ContinuousClock.Instant?
    /// The card that Escape refuses, until the harness has heard it.
    @State private var refusing: String?
    /// How wide the field is, once it was laid out.
    @State private var fieldWidth: CGFloat?

    private var hint: String {
        let size = type.words
        func fits(_ words: String) -> Bool {
            guard conversation.draft.isEmpty, let fieldWidth else { return true }
            return (words as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width + 4 <= fieldWidth
        }
        if page?.terminal == true { return ProjectField.terminalHint(chat.harness.name, fits) }
        return conversation.hint(chat.harness.name, fits: fits)
    }

    /// The `/` menu, while a command's name is being typed and it has not been closed.
    /// The project's files for the `@` list, once read, and whether they are being read.
    @State private var files: ChatFileIndex?
    @State private var reading = false

    /// The `@` list, while an `@` is being typed at the end of the text and no `/` menu or panel shows.
    private var mentions: ChatMentionMenu? {
        guard closedAt != conversation.draft, conversation.inserted != conversation.draft, panel == nil, ChatSlashMenu.query(conversation.draft) == nil,
              let (_, query) = ChatMentionMenu.query(conversation.draft) else { return nil }
        let index = files ?? ChatFileIndex.of(cached: chat.folder)
        let list = ChatMentionMenu(index: index ?? ChatFileIndex(), query: query)
        // Nothing in the project matches what follows the @: a handle or a word, not a file. The list stays away.
        if index != nil, !query.isEmpty, list.rows.isEmpty { return nil }
        return list
    }

    private var menu: ChatSlashMenu? {
        guard closedAt != conversation.draft, conversation.inserted != conversation.draft, panel == nil, let query = ChatSlashMenu.query(conversation.draft) else { return nil }
        let kept = state.kept.list(chat.folder).map(\.command)
        guard let page else { return ChatSlashMenu(commands: conversation.commands + kept, query: query) }
        // A page lists no panels of the app's, and for a chat that opens in a terminal nothing of the harness's. One that has
        // the name of a kept prompt stands before it here too.
        let own = page.terminal ? [] : conversation.commands
        let others = kept.isEmpty ? [] : conversation.everyCommand.filter { command in !own.contains { $0.id == command.id } && kept.contains { command.named($0.name) } }
        let menu = ChatSlashMenu(commands: own + others + kept, query: query)
        return page.terminal && (kept.isEmpty || menu.rows.isEmpty) ? nil : menu
    }

    /// The messages that wait, for the turn's end or for the engine, over the field.
    @ViewBuilder private var queue: some View {
        let queued = conversation.queued, held = conversation.held
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let held {
                    ChatHeldLine(held: held)
                } else if conversation.resting {
                    HStack(spacing: 8) {
                        Text(ChatQueuedRow.resting(queued.count, doubted: queued.count(where: \.doubted)))
                        Button("Send") { conversation.sendResting() }.buttonStyle(.bordered).controlSize(.small).fixedSize()
                            .foregroundStyle(Color.primary)
                            .help(queued.count == 1 ? "Sends the message below" : "Sends the messages below, in their order")
                    }
                } else if conversation.runningEngine == nil {
                    Text(ChatQueuedRow.starting(queued.count, harness: chat.harness.name))
                }
            }
            .font(.system(size: type.meta)).foregroundStyle(ChatInk.secondary)
            .frame(minHeight: 18)
            ForEach(Array(queued.enumerated()), id: \.element.id) { place, message in
                // All that waits for the engine goes with its first message, as it would by itself.
                let anyway: (() -> Void)? = held != nil && place == 0 ? { conversation.sendAnyway() } : nil
                ChatQueuedRow(message: message, place: place, count: queued.count,
                              edit: { Task { await conversation.takeToField(message.id); focused = true } },
                              command: conversation.command(in: message) != nil,
                              held: held != nil, anyway: anyway, rests: conversation.resting,
                              time: conversation.time(of: message, short: (fieldWidth ?? 600) < 460),
                              choose: { when in Task { await conversation.setWhen(message.id, when) } },
                              stopStep: { Task { await conversation.asked { try await conversation.stopStep(message.id) } } },
                              over: { conversation.choosing = $0 ? message.id : conversation.choosing == message.id ? nil : conversation.choosing },
                              sendNow: { sendNow(message.id) },
                              move: { place in Task { await conversation.place(message.id, at: place) } },
                              remove: { Task { await conversation.takeOut(message.id) } })
            }
        }
        Rectangle().fill(ChatColumn.line).frame(height: 1).padding(.top, -4).accessibilityHidden(true)
    }

    /// The row of the sidebar that is on show with it.
    private var row: String { page == nil ? SidebarRow.tag(chat.id) : chat.folder }
    /// Whether it asks for the keyboard as it comes: see `WritingField`.
    private var asks: Bool { page == nil ? state.drafts.passing != row : state.asksForKeyboard(row) }

    var body: some View {
        let menu = menu, mentions = mentions
        VStack(alignment: .leading, spacing: 10) {
            // What waits for the turn to end, oldest first: each can be taken back to change it, sent now, moved or
            // taken out.
            if !conversation.queued.isEmpty { queue }
            if !noticed, page == nil { ChatContextNote(state: state, chat: chat, conversation: conversation) }
            ChatAttachmentTray(conversation: conversation)
            TextField("Message", text: $conversation.draft, prompt: Text(hint).foregroundStyle(ChatInk.secondary), axis: .vertical)
                .textFieldStyle(.plain)
                // As large as the bubble it becomes.
                .font(.system(size: type.words))
                .lineLimit((high ? ProjectField.lines : 1) ... 10)
                // As wide as the column, whatever the hint says: the hint is chosen by this width.
                .frame(maxWidth: .infinity, alignment: .leading)
                // In steps, so that a column that is dragged wider does not make the composer again for each point.
                .background { GeometryReader { place in Color.clear.onChange(of: (place.size.width / 8).rounded(.down) * 8, initial: true) { fieldWidth = $1 } } }
                .focused($focused)
                .background { WritingSpot(state: state, chat: chat, row: row) }
                // Return sends, and queues while a turn runs; Shift-Return and Option-Return start a new line. Keys
                // that an input method takes to finish what it composes are its own.
                .onKeyPress(.return, phases: .down) { press in
                    switch ChatComposerKeys.enter(press.modifiers, composing: ChatComposerKeys.composing()) {
                    case .send:
                        returned = .now
                        returnKey()
                    case .newline: ChatComposerKeys.newline(in: $conversation.draft)
                    case .pass:
                        returned = nil
                        return .ignored
                    }
                    return .handled
                }
                // The arrows choose in the `/` menu. Up in an empty field brings back the last message, to change it.
                // While an input method composes, they and Tab are its own.
                // The keys read the lists as they are when pressed (`self.menu`), not as this body drew them.
                .onKeyPress(.upArrow, phases: [.down, .repeat]) { _ in
                    guard !ChatComposerKeys.composing() else { return .ignored }
                    if let count = self.menu?.rows.count ?? self.mentions?.rows.count {
                        chosen = ChatComposerKeys.moved(chosen, by: -1, count: count)
                        return .handled
                    }
                    guard conversation.draft.isEmpty, conversation.attachments.isEmpty else { return .ignored }
                    // Up in an empty field writes the last message again (Edit, where the harness can go back to
                    // before it); elsewhere it brings back its words, to send as a new message.
                    if let last = conversation.messages.last, conversation.editable(last.item.id) {
                        conversation.edit(last.item.id)
                        return .handled
                    }
                    return conversation.writeLastAgain() ? .handled : .ignored
                }
                .onKeyPress(.downArrow, phases: [.down, .repeat]) { _ in
                    guard !ChatComposerKeys.composing(), let count = self.menu?.rows.count ?? self.mentions?.rows.count else { return .ignored }
                    chosen = ChatComposerKeys.moved(chosen, by: 1, count: count)
                    return .handled
                }
                // Tab puts the chosen command's name in the field, for the words that follow it. With no list it goes to the next
                // place to fill in.
                .onKeyPress(.tab, phases: .down) { _ in
                    guard !ChatComposerKeys.composing() else { return .ignored }
                    if let file = self.mentions.flatMap({ row(chosen, of: $0) }) { mention(file); return .handled }
                    // With none chosen, the best match: its name is only written.
                    guard let row = self.menu.flatMap({ row(max(chosen, 0), of: $0) }) else { return ChatComposerKeys.toBlank() ? .handled : .ignored }
                    insert(row.command)
                    return .handled
                }
                // Escape closes a panel or the menu, and a card that asks has it for its Deny; else it stops the turn that runs,
                // as in the harness's own terminal and as ⌘. does here.
                .onKeyPress(.escape, phases: .down) { _ in
                    if panel != nil { panel = nil; return .handled }
                    if self.menu != nil || self.mentions != nil { closedAt = conversation.draft; return .handled }
                    // On a project's page it gives the keyboard back to the list of projects.
                    if page != nil {
                        guard !ChatComposerKeys.composing() else { return .ignored }
                        guard focused else {
                            leaving = .now
                            return .handled
                        }
                        state.drafts.passing = row
                        focused = false
                        return .handled
                    }
                    // A message written again is left as it was, as the banner's Cancel leaves it.
                    if conversation.editing != nil { conversation.cancelEdit(); return .handled }
                    guard !ChatComposerKeys.composing() else { return .ignored }
                    switch conversation.escape {
                    case .find: conversation.find.close()
                    case .refuse(let id, let approval):
                        // Pressed again before the harness has heard it, it is the same answer.
                        guard refusing != id else { break }
                        refusing = id
                        Task {
                            await conversation.asked { try await conversation.refuse(id, approval) }
                            refusing = nil
                        }
                    case .nothing: break
                    case .stop:
                        guard ChatComposerAction.of(conversation.status, draft: "") == .stop || conversation.held != nil else { return .ignored }
                        chat.interrupt()
                    }
                    return .handled
                }
                // A Return the key handler took submits the field too: what it did is all it does.
                // The field submits on Return too, now and then instead of the key handler: it does the same, once.
                .onSubmit {
                    defer { returned = nil }
                    if let returned, ContinuousClock.now - returned < .milliseconds(100) { return }
                    returnKey()
                }
                .accessibilityLabel("Message to \(chat.harness.name)")
            if let page {
                ChatComposerFoot(state: state, chat: chat, conversation: conversation, mode: conversation.capabilities.modes && !page.terminal ? conversation.permissionMode : nil,
                                 running: false, sending: inserts ? .insert : conversation.sending, page: page, later: !inserts && state.canRunLater(chat), attach: attach, send: press,
                                 runLater: { state.runLater(chat) })
                    .equatable()
            } else {
                // Over the mode, whose name gives way in a narrow column.
                if conversation.capabilities.modes, let asks = conversation.permissionMode.asks { ChatAsksLine(why: asks) }
                ChatComposerFoot(state: state, chat: chat, conversation: conversation,
                                 mode: conversation.capabilities.modes ? conversation.permissionMode : nil,
                                 running: ChatComposerAction.of(conversation.status, draft: "") == .stop,
                                 // The app's own do what they do at once, also while a turn runs, and the harness's wait for its end.
                                 sending: conversation.sending.map { does in inserts ? .insert : commanded.map { conversation.waits($0) ? .queue : .send } ?? does },
                                 later: !inserts && state.canRunLater(chat), attach: attach, send: press, runLater: { state.runLater(chat) })
                    .equatable()
            }
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 9)
        // Lifted off the conversation as the popovers over it are; its edge darker where the keys go.
        .chatLifted(radius: ChatRadius.composer,
                    edge: contrast == .increased || focused ? Color.primary.opacity(contrast == .increased ? (focused ? 0.75 : 0.5) : 0.2) : nil)
        // Over the composer's shadow, which would take its feet away, and under all that hangs over the composer.
        .overlay { aster?.covered(panel != nil || mentions != nil || menu != nil) }
        // The `/` menu and the panels hang over the composer, left-aligned with it; under one that stands at
        // the top.
        .overlay(alignment: high ? .bottomLeading : .topLeading) {
            Group {
                if let panel {
                    ChatPanelView(panel: panel, state: state, chat: chat, conversation: conversation,
                                  insert: { conversation.draft = $0; focused = true }, close: { self.panel = nil; focused = true })
                } else if let mentions {
                    ChatMentionMenuView(menu: mentions, chosen: chosen, loading: files == nil && ChatFileIndex.of(cached: chat.folder) == nil, room: room,
                                        hover: point) { mention($0) }
                } else if let menu {
                    ChatSlashMenuView(menu: menu, none: page == nil ? nil : "\(chat.harness.name) says its commands once it runs. Return sends this as it is.", selected: chosen, room: room, hover: point, choose: { index in
                        if let row = row(index, of: menu) { take(row.command) }
                    }, keeps: ChatKeptActions(edit: { state.change($0, of: conversation) }, editChosen: editChosen, show: { state.show(kept: $0) }, trash: { state.trash(kept: $0, of: conversation) }))
                }
            }
            // Off the composer's edge by 8 points. Only the guide that is asked for is another: each would move the other.
            .alignmentGuide(high ? .bottom : .top) { high ? -8 : $0.height + 8 }
        }
        .zIndex(high ? 1 : 0)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { bottom = $0 }
        .onGeometryChange(for: CGFloat.self) { ($0.frame(in: .global).minY / 8).rounded(.down) * 8 } action: { top = $0 }
        // Also as the window opens, which has nothing else to give the keyboard to. A page comes into view while one goes
        // through the projects with the arrow keys or types in the search too, and the keys stay there.
        .defaultFocus($focused, asks)
        .onAppear {
            if asks { focused = true }
            // A composer shown again with an @ being typed reads the files it lists.
            if mentions != nil { readFiles() }
            state.kept.read(chat.folder)
        }
        // A chat is asked for by name: from its row, the bell, the menu bar or a notification.
        .onChange(of: state.terminals.focusRequests, initial: true) {
            guard page == nil, state.terminals.takeFocusRequest(for: chat) else { return }
            if state.drafts.passing == row { state.drafts.passing = nil }
            Task { ChatAttachments.focus(conversation) }
        }
        .chatAttachments(state: state, conversation: conversation, focused: $focused)
        .onChange(of: menu?.query) { before, now in
            choice.begin(for: listed, pointer: NSEvent.mouseLocation)
            if before == nil, now != nil { conversation.refreshCommands(); state.kept.read(chat.folder) }
        }
        // Another project's page, in the same place; and a name that comes with its words at once, as from the clipboard, for
        // which no list opens.
        .onChange(of: chat.folder) { state.kept.read(chat.folder) }
        .onChange(of: conversation.draft.hasPrefix("/")) { _, now in if now { state.kept.read(chat.folder) } }
        // Run Later is asked for from the menu bar and by its keys, which know nothing of a list here.
        .onChange(of: ObjectIdentifier(conversation), initial: true) { state.openList = (mark, conversation, choosesForLater) }
        .onDisappear { if state.openList?.mark == mark { state.openList = nil } }
        // The project's files are read when the `@` list opens, and again when it opens later.
        .onChange(of: mentions?.query) { before, now in
            choice.begin(for: listed, pointer: NSEvent.mouseLocation)
            if before == nil, now != nil { readFiles() }
        }
        // A panel asked for from outside the composer, such as the model's from the small-context note, opens here.
        .onChange(of: conversation.requestedPanel, initial: true) { _, now in
            guard let now else { return }
            panel = now
            conversation.requestedPanel = nil
        }
        // Edit on a message of the person's puts it here: the field takes the keys.
        // A draft that is there already goes on at its end (see `ChatComposerKeys.toEnd`).
        .onChange(of: focused, initial: true) { _, now in
            guard now else { return }
            if let since = leaving {
                leaving = nil
                if ContinuousClock.now - since < .milliseconds(500) {
                    state.drafts.passing = row
                    focused = false
                    return
                }
            }
            // Whoever writes in it goes through the list no more.
            if state.drafts.passing == row { state.drafts.passing = nil }
            Task { ChatComposerKeys.toEnd() }
        }
        .onChange(of: conversation.editing?.message) { _, now in
            if now != nil { focused = true }
        }
        // The harness's and the model's panel give the keyboard back. A page does that for its field.
        .onChange(of: conversation.panels.open) { _, open in
            if page == nil, open == nil, state.screen == .projects, !state.searching { ChatAttachments.focus(conversation) }
        }
        .onChange(of: conversation.draft) { _, now in
            if closedAt != nil, closedAt != now { closedAt = nil }
            if panel != nil, !now.isEmpty { panel = nil }
        }
    }

    /// The command that Return runs: the menu's chosen one, or the one the composer holds.
    private var commanded: ChatCommand? {
        guard conversation.attachments.isEmpty else { return nil }
        if let row = menu.flatMap({ row(chosen, of: $0) }) { return row.command }
        return ChatSlashMenu.split(conversation.draft).flatMap { typed in conversation.commands.first { $0.named(typed.name) } }
    }

    /// Return: in the `@` list it puts the chosen file in the text. In the `/` menu it runs the chosen command; one
    /// that needs words is put in the field for them. Elsewhere it sends, or queues while a turn runs.
    private func returnKey() {
        if let file = mentions.flatMap({ row(chosen, of: $0) }) {
            mention(file)
        } else if let menu, let row = row(chosen, of: menu) {
            // The name may be one of a prompt that is only being read: the row was chosen by the list, for its beginning.
            if !choseIt, !menu.query.isEmpty, !menu.names(row.command), state.kept.waits(chat.folder) {
                let draft = conversation.draft
                Task {
                    await state.kept.settle(chat.folder)
                    if conversation.draft == draft { returnKey() }
                }
                return
            }
            take(row.command)
        } else {
            enter()
        }
    }
    /// What Run Later does first where a list is open: what is chosen there goes into the field, as with Tab, and nothing on the
    /// night's list. The letters of a name are no task. False where they are more: a command, or a file, that is typed in full.
    private func choosesForLater() -> Bool {
        guard KeptRule.later.holds else { return false }
        if let mentions {
            guard let file = row(chosen, of: mentions), file.path != mentions.query else { return false }
            mention(file)
            return true
        }
        guard let menu else { return false }
        if let row = row(chosen, of: menu) {
            if row.command.kind != .kept, menu.names(row.command) { return false }
            insert(row.command)
        } else {
            state.say("Nothing was put on the list. Choose a command first, or press Esc to take “\(conversation.draft)” as it is.", in: conversation)
        }
        return true
    }
    /// A command chosen in the menu: it is run, or put in the field for the words it needs. A kept prompt is written there.
    private func take(_ command: ChatCommand) {
        if command.kind == .kept || command.needsArguments { insert(command) } else { perform(command, arguments: "") }
    }
    /// Return, or the button, writes a kept prompt into the field: the one chosen in the list, or the one that is named.
    private var inserts: Bool {
        if let row = menu.flatMap({ row(chosen, of: $0) }) { return row.command.kind == .kept }
        return state.called(in: conversation) != nil
    }
    private func editChosen() {
        if let row = menu.flatMap({ row(chosen, of: $0) }), row.command.kind == .kept { state.change(row.command, of: conversation) }
    }
    /// The button at the end does what Return does with a kept prompt.
    private func press() {
        if let row = menu.flatMap({ row(chosen, of: $0) }), row.command.kind == .kept { insert(row.command) } else { enter() }
    }

    private func row(_ index: Int, of menu: ChatSlashMenu) -> ChatSlashMenu.Row? {
        let rows = menu.rows
        return rows.indices.contains(index) ? rows[index] : nil
    }
    private func row(_ index: Int, of menu: ChatMentionMenu) -> ChatMentionMenu.Row? {
        menu.rows.indices.contains(index) ? menu.rows[index] : nil
    }

    /// Puts the file in the text in place of the `@` being typed. A folder stays open for a file in it, and is
    /// mentioned itself when it is chosen again.
    private func mention(_ row: ChatMentionMenu.Row) {
        if row.folder, let (at, typed) = ChatMentionMenu.query(conversation.draft), typed != row.path {
            conversation.draft = String(conversation.draft[..<at]) + "@" + row.path
        } else {
            conversation.draft = ChatMention.insert(row.path, into: conversation.draft)
        }
        focused = true
    }

    private func readFiles() {
        guard !reading else { return }
        reading = true
        let folder = chat.folder
        Task {
            files = await ChatFileIndex.of(folder)
            reading = false
        }
    }

    /// The command's name in the field, for the words that follow it; of a kept prompt its words.
    private func insert(_ command: ChatCommand) {
        if command.kind == .kept {
            if let prompt = state.kept.list(chat.folder).first(where: { $0.file.path == command.path }) { state.insert(prompt, into: conversation) }
        } else { conversation.draft = "/" + command.name + " " }
        focused = true
    }

    /// Does what a command is for: the app's panel, the move to the terminal, or the harness's own (`ChatEngine.run`).
    private func perform(_ command: ChatCommand, arguments: String) {
        closedAt = nil
        // On a project's page the chat begins with it, and does it then.
        if let page {
            conversation.draft = command.line(arguments)
            return page.begin()
        }
        Self.perform(command, arguments: arguments, state: state, chat: chat, conversation: conversation) { panel = $0 }
    }
    private static func perform(_ command: ChatCommand, arguments: String, state: PickerState, chat: OpenChat,
                                conversation: ChatSessionController, open: (ChatPanel) -> Void) {
        let words = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        conversation.draft = ""
        func act(_ work: @escaping @MainActor () async throws -> Void) { Self.act(command, words, conversation, work) }
        switch command.kind {
        case .app(let opened):
            switch opened {
            case .model where !words.isEmpty:
                act { try await conversation.chooseModel(words) }
            case .effort where !words.isEmpty:
                act { try await conversation.chooseEffort(words) }
            case .rename where !words.isEmpty:
                act { try await state.rename(chat, to: words) }
            case .review where !words.isEmpty:
                act { try await conversation.review(ChatReviewPanel.target(.custom, words)) }
            default:
                open(opened)
            }
        case .terminal:
            Task { await Self.typeInTerminal(command.line(words), state: state, chat: chat) }
        case .engine where command.name == "usage":
            act { try await conversation.tellUsage(command, arguments: words) }
        case .engine, .prompt, .skill:
            act { try await conversation.give(command, arguments: words) }
        // Never run: it is written into the field (`insert`).
        case .kept: break
        }
    }

    /// Sends what the composer of a chat holds, as Return in it does: a chat begun on its project's page, whose own
    /// composer is not on screen yet. With nothing in it the chat waits for its first message.
    static func send(state: PickerState, chat: OpenChat) {
        guard let conversation = chat.conversation else { return }
        if conversation.attachments.isEmpty, let typed = ChatSlashMenu.split(conversation.draft),
           let command = conversation.commands.first(where: { $0.named(typed.name) }) {
            perform(command, arguments: typed.arguments, state: state, chat: chat, conversation: conversation) { conversation.requestedPanel = $0 }
            return
        }
        Task { await conversation.asked { try await conversation.enter() } }
    }

    /// Runs what a command does. What fails goes back into the field, before what is written there since, and the line
    /// under the chat says why.
    private static func act(_ command: ChatCommand, _ words: String, _ conversation: ChatSessionController,
                            _ work: @escaping @MainActor () async throws -> Void) {
        Task {
            if await !conversation.asked(work) {
                conversation.draft = [command.line(words), conversation.draft].filter { !$0.isEmpty }.joined(separator: "\n\n")
            }
        }
    }

    /// Moves the chat to its terminal and types a command there, for the person to send: one only the terminal has.
    /// The terminal's program takes a moment to start, and the line waits for it.
    static func typeInTerminal(_ line: String, state: PickerState, chat: OpenChat) async {
        // The move would stop the reply that is being written. The command waits in the field.
        if let conversation = chat.conversation, chat.replying || conversation.busy {
            conversation.draft = [line, conversation.draft].filter { !$0.isEmpty }.joined(separator: "\n\n")
            conversation.refuse("This command works only in \(chat.harness.name)'s terminal, and moving there would stop the reply. Send it once the reply has ended.")
            return
        }
        await state.move(chat, to: .terminal)
        let clock = ContinuousClock(), end = clock.now + .seconds(20)
        // The chat keeps its row as it moves. The line is for this one, whichever the person looks at by then.
        while clock.now < end, state.terminals.chats.contains(where: { $0 === chat }) {
            if chat.surface == .terminal, chat.running {
                try? await Task.sleep(for: .seconds(1.5))
                if chat.insert(line), state.terminals.shownID == chat.id { state.terminals.focus() }
                return
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Sends the message, or queues it while a turn runs. A message that is a command of the menu's does what the
    /// command does, with the words after it: `/rename Cart fix`.
    private func enter() {
        if state.insertsCalled(in: conversation, again: enter) { return }
        // A picture just pasted goes with it.
        if ChatAdding.busy(conversation) {
            Task { if await ChatAdding.done(conversation) { enter() } }
            return
        }
        if let page { return page.begin() }
        if conversation.attachments.isEmpty, let typed = ChatSlashMenu.split(conversation.draft),
           let command = conversation.commands.first(where: { $0.named(typed.name) }) {
            perform(command, arguments: typed.arguments)
            return
        }
        // At once: what is typed right behind Return is no part of the message.
        Task.immediate { await conversation.asked { try await conversation.enter() } }
    }

    private func sendNow(_ id: UUID) {
        // One that the engine has is taken back first: it would go twice.
        Task { if await conversation.recall(id) { await conversation.asked { try await conversation.sendNow(id) } } }
    }

    private func attach() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: chat.folder)
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        ChatAdding.add(to: conversation) { await conversation.attach(urls) }
    }
}

/// Files and pictures on their way into a composer. A picture takes a moment to be made ready, a screenshot of a large
/// screen a quarter of a second, and Return in that moment waits for it: the message went without the picture.
@MainActor enum ChatAdding {
    /// How many are on their way, by conversation. The work holds its conversation, so none takes another's place.
    private static var running: [ObjectIdentifier: Int] = [:]

    /// Begins to add to the conversation's composer.
    static func add(to conversation: ChatSessionController, _ work: @escaping @MainActor () async -> Void) {
        let id = ObjectIdentifier(conversation)
        running[id, default: 0] += 1
        Task {
            await work()
            running[id] = running[id].flatMap { $0 > 1 ? $0 - 1 : nil }
            withExtendedLifetime(conversation) {}
        }
    }
    static func busy(_ conversation: ChatSessionController) -> Bool { running[ObjectIdentifier(conversation)] != nil }

    /// Waits until everything on its way is there. Whether the message can go then: not when something could not be
    /// added, which the composer says, nor when the person went on writing.
    static func done(_ conversation: ChatSessionController) async -> Bool {
        let draft = conversation.draft
        while busy(conversation) { try? await Task.sleep(for: .milliseconds(20)) }
        return conversation.attachmentNote == nil && conversation.draft == draft
    }
}

/// The composer's foot, on a project's page and in every chat: Add Files, what the chat runs on (`ChatChoices`) and its mode on
/// the left; Stop and Send on the right. It is drawn again
/// only when what it shows changes, not with every key typed or word that comes in. Its text stays the size it is while
/// the conversation's grows: it is a row of controls.
struct ChatComposerFoot: View, @MainActor Equatable {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    /// Nil for a harness that has none.
    let mode: ChatPermissionMode?
    let running: Bool
    let sending: ChatComposerSend?
    /// On a project's page, where the harness and the engine are the project's own to choose.
    var page: ProjectField?
    /// It is a new chat's first message, which can go on the list Run Later instead.
    var later = false
    let attach: () -> Void
    let send: () -> Void
    var runLater: () -> Void = {}

    static func == (one: ChatComposerFoot, other: ChatComposerFoot) -> Bool {
        one.state === other.state && one.chat === other.chat && one.conversation === other.conversation
            && one.mode == other.mode && one.running == other.running && one.sending == other.sending && one.later == other.later
            && (one.page == nil) == (other.page == nil) && one.page?.terminal == other.page?.terminal
    }

    var body: some View {
        // A page has no word at its end but for a prompt that Return writes into the field.
        let parts = ChatChoices.parts(ChatChoicesSaid(state, chat: chat, conversation: conversation, page: page != nil), mode: mode, word: page == nil || sending == .insert)
        // How wide it is is read as the row is laid out, and it takes what it is offered, whatever is in it. A width that was
        // measured after the layout stayed what it had been for a moment while the smallest window was made.
        GeometryReader { place in
            row(ChatChoicesRoom.of(place.size.width.rounded(), parts)).frame(width: place.size.width, height: place.size.height)
        }
        .frame(height: ChatMenuLabel.height)
        .foregroundStyle(ChatInk.secondary)
        .font(.system(size: ChatMenuLabel.size))
        // The plus stands under the text's first letter, its ground around it.
        .padding(.leading, -7)
    }

    private func row(_ room: ChatChoicesRoom) -> some View {
        HStack(spacing: 2) {
            Button(action: attach) {
                Image(systemName: "plus").font(.system(size: 13)).frame(width: 26, height: ChatMenuLabel.height)
            }
            .buttonStyle(ChatActionStyle())
            .help("Add files or pictures to the message")
            .accessibilityLabel("Add Files…")
            ChatChoices(state: state, chat: chat, conversation: conversation, page: page, mode: mode, room: room)
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                // Words in the field take the place at the end: a click there by habit then sends them, and never stops
                // the turn they are for.
                if running { ChatStopButton(quiet: sending != nil, rests: conversation.stopRests, again: conversation.halted != nil) { chat.interrupt() } }
                if sending != nil || !running {
                    ChatSendButton(sending: sending, name: chat.harness.name, short: page != nil && sending != .insert || !room.word, later: later ? runLater : nil,
                                   queue: sending?.answers == true || sending == .add ? { conversation.queue() } : nil, action: send)
                }
            }
            .layoutPriority(1)
        }
    }
}

/// Stops the turn that runs. Beside words to send it is quiet: the button at the end is theirs.
struct ChatStopButton: View {
    let quiet: Bool
    /// It was pressed, and the turn is ending. `again`: that takes long, and it can be pressed once more.
    var rests = false
    var again = false
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold))
                .foregroundStyle(quiet ? Color.primary : ChatColumn.page)
                .frame(width: 26, height: 26)
                .background(quiet ? ChatColumn.well : Color.primary.opacity(over ? 0.8 : 1), in: Circle())
                .overlay { if quiet { Circle().strokeBorder(over ? ChatInk.secondary : ChatColumn.edge) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(rests)
        .opacity(rests ? 0.35 : 1)
        .onHover { over = $0 }
        .keyboardShortcut(".", modifiers: .command)
        .help(rests ? "Stopping" : again ? "Stop Again (⌘.)" : "Stop (⌘.)")
        .accessibilityLabel(rests ? "Stopping" : again ? "Stop Again" : "Stop")
    }
}

/// Sends what the composer holds. Where Return does something else with it, such as keep it for the turn's end, a word
/// beside the arrow says so.
struct ChatSendButton: View {
    /// Nil with nothing to send.
    let sending: ChatComposerSend?
    let name: String
    /// Without the word, in a narrow column.
    var short = false
    /// Puts the message on the list Run Later. Nil where that is not offered: in a chat that has begun.
    var later: (() -> Void)?
    /// Keeps the message for the turn's end, where a click would answer a card with it. Nil elsewhere.
    var queue: (() -> Void)?
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Group {
            if let queue, let word = sending?.word {
                // A click answers. Held, or with the other button, it can wait for the turn's end instead.
                Menu { Self.choices(word, answer: action, queue: queue) } label: { face } primaryAction: { action() }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .contextMenu { Self.choices(word, answer: action, queue: queue) }
            } else if let later, sending != nil {
                // A click sends. Held, or with the other button, it has the list too.
                Menu { Self.choices(send: action, later: later) } label: { face } primaryAction: { action() }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .contextMenu { Self.choices(send: action, later: later) }
            } else {
                Button(action: action) { face }.buttonStyle(.plain)
            }
        }
        .onHover { over = $0 }
        .disabled(sending == nil)
        .help((sending ?? .send).help(name) + (sending == .add ? ". Hold it to send it when \(name) finishes" : queue != nil ? ". Hold it to queue the message instead" : later == nil || sending == nil ? "" : ". Hold it for Run Later (⌥⌘Return)"))
        .accessibilityLabel(sending?.word ?? "Send")
        .accessibilityActions {
            if let queue { Button(sending == .add ? "Send When It Finishes" : "Queue", action: queue) } else if let later, sending != nil { Button("Run Later", action: later) }
        }
    }
    @ViewBuilder static func choices(_ word: String, answer: @escaping () -> Void, queue: @escaping () -> Void) -> some View {
        if word == ChatComposerSend.add.word {
            MenuButton(title: "Read After This Step", note: nil, action: answer)
            MenuButton(title: "Send When It Finishes", note: nil, action: queue)
        } else {
            Button(word, action: answer)
            MenuButton(title: "Queue", note: "Goes once the turn has ended", action: queue)
        }
    }
    @ViewBuilder static func choices(send: @escaping () -> Void, later: @escaping () -> Void) -> some View {
        Button("Send", action: send)
        MenuButton(title: "Run Later", note: "Runs tonight, or when you start the list", action: later)
    }
    private var face: some View {
        HStack(spacing: 7) {
            if !short, let word = sending?.word {
                Text(word).font(.system(size: ChatMenuLabel.size))
                    .foregroundStyle(over ? AnyShapeStyle(.primary) : AnyShapeStyle(ChatInk.secondary))
                    .lineLimit(1).fixedSize()
            }
            Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold))
                .foregroundStyle(sending != nil ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                .frame(width: 26, height: 26)
                .background(sending != nil ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(ChatColumn.well), in: Circle())
                .brightness(over && sending != nil ? -0.06 : 0)
        }
        .contentShape(Rectangle())
    }
}

/// For whom the messages under it wait, and how long already: "Waiting for design-system · 1:12". A long name gives way,
/// the time never does.
struct ChatHeldLine: View {
    let held: ChatHeld

    var body: some View {
        TimelineView(.periodic(from: held.since, by: 1)) { moment in
            HStack(spacing: 0) {
                Text(held.words).lineLimit(1).truncationMode(.middle)
                if let waited = held.waited(at: moment.date) { Text(" · " + waited).monospacedDigit().fixedSize() }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(held.words)
    }
}

/// A message that waits, over the composer: its words, when it is read, and Edit and Remove, quiet until the pointer is over one.
/// The words that say when are a menu of the other time. With more than one, a handle on the left drags it elsewhere.
struct ChatQueuedRow: View {
    let message: ChatQueuedMessage
    let place: Int
    let count: Int
    let edit: () -> Void
    /// It is a command, which the harness takes only once the turn has ended.
    var command = false
    /// It waits for the engine: it is the message that goes next, and stands out as the one to act on.
    var held = false
    /// Send Anyway, on the first message of those that wait for the engine.
    var anyway: (() -> Void)? = nil
    /// The line over the queue says what waits (`ChatSessionController.resting`). While a turn runs a row that is kept says so itself.
    var rests = true
    /// When it is read, and what can be chosen instead. Nil for one that no turn is under way for.
    var time: ChatQueuedTime? = nil
    var choose: (ChatWhen) -> Void = { _ in }
    var stopStep: () -> Void = {}
    /// The pointer is over it, or no more.
    var over: (Bool) -> Void = { _ in }
    let sendNow: () -> Void
    let move: (Int) -> Void
    let remove: () -> Void
    @State private var dragged: CGFloat = 0
    @State private var hovered = false
    @Environment(\.chatType) private var type

    static let height: CGFloat = 28
    /// A row's height with the text at its size.
    private var height: CGFloat { max(Self.height, type.step + 16) }

    /// The line over messages that were kept, which nothing sends by itself: "3 not sent yet".
    /// `doubted`: how many of them the harness had as the app went, where nothing says whether the model read them.
    static func resting(_ count: Int, doubted: Int = 0) -> String {
        let left = count - doubted, may = "may have been read"
        if left == 0 { return may.prefix(1).capitalized + may.dropFirst() + " already" }
        return (count == 1 ? "Not sent yet" : "\(left) not sent yet") + (doubted == 0 ? "" : ", \(doubted) \(may)")
    }
    /// The line over messages that wait for the harness to start. While a turn runs each says itself when it is read.
    static func starting(_ count: Int, harness: String) -> String { "\(count) queued · sent when \(harness) has started" }

    var body: some View {
        // Its menu says for how long the step it would stop has run: the row is made anew with each minute of that.
        TimelineView(.periodic(from: time?.stop?.began ?? Date(timeIntervalSinceReferenceDate: 0), by: 60)) { row(at: $0.date) }
            .offset(y: dragged)
            .zIndex(dragged == 0 ? 0 : 1)
    }
    private func row(at now: Date) -> some View {
        let ground: AnyShapeStyle = dragged != 0 || hovered ? AnyShapeStyle(ChatColumn.well) : AnyShapeStyle(.clear)
        let words: String = ChatComposerKeys.line(message)
        return HStack(spacing: 6) {
            if count > 1 { handle }
            Text(words).lineLimit(1).truncationMode(.tail).foregroundStyle(held ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.primary))
            Spacer(minLength: 4)
            if let time { timing(time, now) }
            if let why = message.why {
                Text(why).font(.system(size: type.meta)).lineLimit(1).truncationMode(.tail).layoutPriority(1).padding(.horizontal, 6)
                    .help(why + ". It was taken out of the chat, as nothing shows that the model has read it. Send gives it once more.")
            }
            if message.kept, message.why == nil, message.doubted ? count > 1 || !rests : !rests { Text(message.doubted ? "May have been read" : "Not sent yet").font(.system(size: type.meta)).lineLimit(1).fixedSize().padding(.horizontal, 6) }
            if time?.fixed != true { buttons }
        }
        .font(.system(size: type.step)).foregroundStyle(ChatInk.secondary)
        .frame(height: height)
        // The words stand over the field's; the row's ground reaches past them.
        .padding(.leading, 8).padding(.trailing, 2)
        .background(ground, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
        .padding(.horizontal, -8)
        .onHover { hovered = $0; over($0) }
        .contextMenu { if time?.fixed != true { menu(now) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Queued: " + words + (time.map { ". " + $0.words } ?? "") + (message.why.map { ". " + $0 } ?? ""))
        .accessibilityActions {
            if time?.fixed != true {
                Button("Edit", action: edit)
                if let anyway { Button("Send Anyway", action: anyway) } else if time == nil { Button("Send Now", action: sendNow) }
                Button("Remove", action: remove)
            }
        }
    }

    /// When it is read: a menu of the other time, and of what stops something for it. Words alone where there is no choice.
    @ViewBuilder private func timing(_ time: ChatQueuedTime, _ now: Date) -> some View {
        if time.choices {
            Menu { choices(time, now) } label: {
                HStack(spacing: 4) {
                    Text(time.words)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).accessibilityHidden(true)
                }
                .font(.system(size: type.meta)).lineLimit(1).fixedSize().padding(.horizontal, 6).frame(height: 22)
            }
            .menuStyle(.button).buttonStyle(ChatActionStyle()).menuIndicator(.hidden).fixedSize()
            .help(time.help)
        } else {
            Text(time.words).font(.system(size: type.meta)).lineLimit(1).fixedSize().padding(.horizontal, 6).help(time.help)
        }
    }
    @ViewBuilder private func choices(_ time: ChatQueuedTime, _ now: Date) -> some View {
        if let answers = time.answers { Button(answers, action: sendNow); Divider() }
        if time.steps {
            MenuSwitch(title: "After This Step", note: "\(time.name) reads it before its next step, and goes on", on: chosen(.step, time))
            MenuSwitch(title: "When It Finishes", note: "It is sent as the next message", on: chosen(.end, time))
        }
        if let stop = time.stop {
            if time.steps { Divider() }
            MenuButton(title: "Stop This Step and Send", note: stop.words(at: now), action: stopStep)
        }
    }
    private func chosen(_ when: ChatWhen, _ time: ChatQueuedTime) -> Binding<Bool> {
        Binding(get: { time.when == when }, set: { _ in if time.when != when { choose(when) } })
    }

    /// Drags the message elsewhere in the queue.
    private var handle: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11))
            .foregroundStyle(ChatInk.secondary)
            .frame(width: 14, height: height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { dragged = $0.translation.height }
                .onEnded { value in
                    dragged = 0
                    let steps = Int((value.translation.height / height).rounded())
                    if steps != 0 { move(place + steps) }
                })
            .help("Drag to send it earlier or later")
    }

    /// Edit and Remove, and Send Now where nothing runs, each as large as a reply's actions.
    private var buttons: some View {
        HStack(spacing: 0) {
            if let anyway {
                Button("Send Anyway", action: anyway).buttonStyle(.bordered).controlSize(.small).fixedSize()
                    .foregroundStyle(Color.primary).padding(.trailing, 4)
                    .help("Sends it now, beside the chat that is at work. Both are slower then.")
            }
            ChatIconButton(symbol: "pencil", label: "Edit: take it back into the field", action: edit)
            // While a turn runs, what can be done with it is in the words that say when it is read.
            if anyway == nil, time == nil { ChatIconButton(symbol: "arrow.up", label: "Send Now", action: sendNow) }
            ChatIconButton(symbol: "xmark", label: "Remove: don’t send it", action: remove)
        }
        .opacity(hovered || anyway != nil ? 1 : 0.75)
    }

    @ViewBuilder private func menu(_ now: Date) -> some View {
        Button("Edit", action: edit)
        if let anyway { Button("Send Anyway", action: anyway) } else if let time { if time.choices { choices(time, now) } } else { Button("Send Now", action: sendNow) }
        Divider()
        Button("Move Up") { move(place - 1) }.disabled(place == 0)
        Button("Move Down") { move(place + 1) }.disabled(place >= count - 1)
        Divider()
        Button("Remove", action: remove)
    }
}

/// What the composer's keys do.
enum ChatComposerKeys {
    enum Enter: Equatable { case send, newline, pass }

    /// Return and ⌘Return send; Shift-Return and Option-Return start a new line. While an input method composes, its
    /// Return finishes what it composes, and Control-Return is left to the system.
    static func enter(_ modifiers: EventModifiers, composing: Bool) -> Enter {
        if composing || modifiers.contains(.control) { return .pass }
        if modifiers.contains(.shift) || modifiers.contains(.option) { return .newline }
        return .send
    }

    /// The row the arrows move to in a list of `count`, round from the last to the first and back.
    static func moved(_ row: Int, by step: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        // From none, down to the first and up to the last.
        if row < 0 { return step > 0 ? 0 : count - 1 }
        return ((row + step) % count + count) % count
    }

    /// The text that has the keyboard. The checks, whose windows never have it, say which.
    @MainActor static var writing: () -> NSTextView? = { NSApp.keyWindow?.firstResponder as? NSTextView }
    /// Whether an input method composes in the field that has the keyboard.
    @MainActor static func composing() -> Bool { writing()?.hasMarkedText() ?? false }

    /// The cursor at the end of the field's text. AppKit chooses all of it as a field gets the keys, and the next letter
    /// would take the place of a draft that waited there.
    @MainActor static func toEnd() {
        // A window that is only about to have the keys, as at the app's start, has the field's text chosen already.
        guard let text = writing() ?? NSApp.mainWindow?.firstResponder as? NSTextView, text.isEditable else { return }
        let length = text.string.utf16.count
        guard length > 0, text.selectedRange() == NSRange(location: 0, length: length) else { return }
        text.setSelectedRange(NSRange(location: length, length: 0))
    }

    /// The draft was emptied, as Return does. SwiftUI writes a draft into the field where it isn't the one it drew last. Words
    /// that were typed and sent before it drew any of them, as on a Mac at work, had gone from the draft and stayed in the field:
    /// they looked unsent, the next Return found nothing to send, and what was typed next stood behind them. They are taken out
    /// of the field here, and what was typed after them stays.
    @MainActor static func emptied(of words: String) {
        guard let text = writing(), text.isEditable, text.string.hasPrefix(words) else { return }
        // Not within the key's own event, which may still be at the field.
        Task {
            guard text.window?.firstResponder === text, text.string.hasPrefix(words), !text.hasMarkedText() else { return }
            text.insertText("", replacementRange: NSRange(location: 0, length: words.utf16.count))
        }
    }
    /// Writes a kept prompt into the field in place of what is there, with its first place to fill in chosen, or the cursor at its
    /// end. As if it were typed, where the field has the keyboard: ⌘Z then brings back what stood there.
    @MainActor static func write(_ words: String, in conversation: ChatSessionController) {
        let chosen = PromptBlanks.ranges(in: words).first ?? NSRange(location: words.utf16.count, length: 0)
        conversation.inserted = words
        func choose(_ text: NSTextView) {
            text.setSelectedRange(chosen)
            text.scrollRangeToVisible(chosen)
        }
        if let text = writing(), text.isEditable, !text.hasMarkedText(), text.string == conversation.draft {
            text.insertText(words, replacementRange: NSRange(location: 0, length: text.string.utf16.count))
            if text.string == words {
                if conversation.draft != words { conversation.draft = words }
                return choose(text)
            }
        }
        conversation.draft = words
        // SwiftUI writes a draft into the field a moment later.
        Task {
            let clock = ContinuousClock(), end = clock.now + .seconds(1)
            while clock.now < end, conversation.draft == words {
                if let text = writing(), text.string == words { return choose(text) }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }
    /// Chooses the next place to fill in of the text that is being written. False where it has none.
    @MainActor static func toBlank() -> Bool {
        guard let text = writing(), text.isEditable, let next = PromptBlanks.next(in: text.string, after: text.selectedRange()) else { return false }
        text.setSelectedRange(next)
        text.scrollRangeToVisible(next)
        return true
    }
    /// A new line where the text is being written, or at its end when the field cannot say where that is.
    @MainActor static func newline(in draft: Binding<String>) {
        if let text = writing(), text.isEditable, text.string == draft.wrappedValue {
            text.insertNewlineIgnoringFieldEditor(nil)
        } else {
            draft.wrappedValue += "\n"
        }
    }

    /// A queued message in a line: its words, or the files it carries. Notes are words of the message's too.
    static func line(_ message: ChatQueuedMessage) -> String {
        let notes = message.attachments.count { $0.kind == .note }
        if !message.text.isEmpty { return (notes == 0 ? "" : notes == 1 ? "1 note · " : "\(notes) notes · ") + message.text.split(whereSeparator: \.isNewline).joined(separator: " ") }
        return message.attachments.map(\.title).joined(separator: ", ")
    }
}

/// What the model's button and its panel say of a chat's model (`ChatChoices`, `ModelPanel`), and the `/model` panel with them.
@MainActor enum ChatModelMenu {
    /// The button's value, read out: the model, what it can do, its window, and how hard it thinks.
    static func spoken(_ state: PickerState, _ chat: OpenChat?, _ conversation: ChatSessionController) -> String {
        let current = conversation.model, effort = conversation.capabilities.effort ? conversation.effortChoices.first(where: \.on) : nil
        let profile: ModelProfile? = current.isEmpty ? nil : chat.map { state.profile(of: $0, model: current) }
        let said: [String?] = [current, profile?.words, profile?.context.map(StatusItem.window), effort.map { "effort " + $0.title }, conversation.ultracode == true ? "Ultracode" : nil]
        return said.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The badges beside the name, only what tells: a model that can't see pictures. Its window too where the status bar
    /// does not say it, or where it is smaller than the harness needs or counts on. The menu says them all, in words.
    static func telling(_ badges: [ModelProfile.Badge], counted: Bool, small: Bool) -> [ModelProfile.Badge] {
        badges.filter { $0.kind == .blind || $0.kind == .window && (!counted || small) }
    }

    /// All that is known of a model, in words, for the line under its name, as a sign beside the name says nothing to most:
    /// "512K · loaded · sees pictures, thinks, calls tools". Nil where nothing is known.
    static func line(_ model: Model, _ conversation: ChatSessionController?, in catalog: Catalog) -> String? {
        let said = [note(model, conversation), ModelProfile.of(model.id, in: catalog).words].filter { !$0.isEmpty }.joined(separator: " · ")
        return said.isEmpty ? nil : said
    }

    /// What stands for the models where there are none to choose from: that the chat's engine is being asked for them, what
    /// is wrong with it, in the status bar's words, or that it lists none. Nil with models.
    static func unlisted(_ state: PickerState, _ chat: OpenChat, _ models: [Model]) -> String? {
        guard models.isEmpty else { return nil }
        let name = (chat.engine ?? state.engine).name, facts = ChatHeader.Facts(state, of: chat)
        if [.ready, .empty].contains(state.catalog(of: chat).state) { return "\(name) lists no models" }
        return facts.engine == .trouble ? facts.words : "Asking \(name) for its models…"
    }

    /// The models of the chat's engine that it can have, and never another engine's, also not while the chat's has not
    /// answered yet (`PickerState.catalog(of:)`). With Block Internet on, only this Mac's: the engine, which no block of the
    /// chat's holds back, would send a cloud model's prompts out, and a change here needs no new start that could refuse it.
    static func models(_ state: PickerState, _ chat: OpenChat) -> [Model] {
        models(state.catalog(of: chat), fenced: state.network.switches(of: chat.id).blocked)
    }
    static func models(_ catalog: Catalog, fenced: Bool) -> [Model] { catalog.models.filter { !$0.blocked && !($0.cloud && fenced) } }

    /// What the button says after the model's name: the effort where it isn't the harness's own, and that Ultracode is on. In
    /// the narrowest column one of them, and the menu and the tooltip say the other.
    static func after(_ conversation: ChatSessionController, least: Bool = false) -> String? {
        after(effort: conversation.effortNamed, ultracode: conversation.ultracode == true, least: least)
    }
    static func after(effort: String?, ultracode: Bool, least: Bool) -> String? {
        guard ultracode else { return effort }
        return least ? effort ?? "Ultra" : [effort, ChatEffort.ultracode].compactMap { $0 }.joined(separator: " · ")
    }

    /// "128K · loaded", or "128K · in the cloud", as the status bar says it, and the harness's own name for the model where
    /// it has one.
    static func note(_ model: Model, _ conversation: ChatSessionController? = nil) -> String {
        let theirs = conversation?.models.first { $0.engineModel == model.id && $0.name != model.id }?.name
        return [theirs, model.limit.map(Catalog.size), model.cloud ? Model.elsewhere : model.loading ? "loading" : model.loaded ? "loaded" : nil].compactMap { $0 }
            .joined(separator: " · ")
    }
}

extension ChatEffort {
    static let ultracode = "Ultracode"
    /// What it does and what it costs, always under it. `here`: the model runs on this Mac.
    static func splits(here: Bool) -> String { "Splits big tasks among agents" + (here ? ". Slow on this Mac" : "") }

    /// What another effort costs, in the model's menu. Models' templates put the effort at the head of the prompt, so
    /// that after a change nothing the engine kept of the prompt fits any more. On a model that runs on this Mac,
    /// reading a long conversation again takes minutes, and the menu says so before.
    static func again(turns: Int, local: Bool) -> String? {
        turns > 0 && local ? "Changing it makes the model read the chat again" : nil
    }
}

/// While a chat in Don't Ask in This Folder asks: that it does, and why. It goes by itself with the reason.
struct ChatAsksLine: View {
    let why: String
    @Environment(\.chatType) private var type
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "hand.raised").imageScale(.small).accessibilityHidden(true)
            Text(FenceWords.asks(why)).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: type.meta)).foregroundStyle(ChatInk.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// How far the harness may go without asking, in its own words, and whether the chat keeps to its folder. Not asking there
/// is a mode like the others, so that the composer always says the truth of it.
struct ChatModeMenu: View {
    let state: PickerState
    let conversation: ChatSessionController
    let current: ChatPermissionMode
    /// Its symbol alone, in a narrow column.
    var short = false

    var body: some View {
        let kept = conversation.keeping.on()
        Menu {
            ForEach(conversation.permissionModes) { mode in
                let needs = mode.permission == .inFolder && !kept
                MenuSwitch(title: mode.title, note: needs ? "Needs Keep to This Folder" : mode.permission == .inFolder ? current.asks.map(FenceWords.asks) ?? mode.note : mode.note,
                           on: Binding(get: { mode.permission == current.permission }, set: { if $0 { choose(mode.permission) } }), off: needs)
            }
            if let chat = state.terminals.chats.first(where: { $0.conversation === conversation }) {
                Divider()
                FenceToggle(state: state, chat: chat, on: kept)
            }
        } label: {
            ChatMenuLabel(title: short ? nil : current.title, symbol: current.symbol, mark: current.mark, ink: .primary)
        }
        .menuStyle(.button).buttonStyle(ChatActionStyle()).menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Mode")
        .accessibilityValue(current.title)
        .help(help)
    }

    private var help: String {
        if let asks = current.asks { return FenceWords.asks(asks) }
        let folder = URL(fileURLWithPath: conversation.folder).lastPathComponent, loose = conversation.keeping.loose()
        if conversation.keeping.held() { return "Kept to \(folder)" }
        return loose > 0 ? "No lock: \(FenceWords.loose(loose)) to \(folder)"
            : "How far \(state.harness(conversation.harness).name) may go without asking"
    }

    private func choose(_ permission: ChatPermission) {
        Task {
            // A mode that is chosen by hand ends a time away, and stays.
            await state.chat(of: conversation)?.away?.ends()
            await conversation.asked {
                // A harness with modes of its own is put in one by its id; the others take the app's permission.
                // The app's own mode is the app's to set.
                if conversation.modes.isEmpty || permission == .inFolder { try await conversation.setPermission(permission) } else { try await conversation.setMode(permission.rawValue) }
            }
        }
    }
}

/// A menu in the composer, quiet until it is used: its symbol, what is chosen and the up and down chevrons of a pop-up.
struct ChatMenuLabel: View {
    /// Nil leaves the symbol alone, in a narrow column.
    let title: String?
    /// The engine, after its model: "on oMLX".
    var engine: String? = nil
    /// What stands whole after a title that gives way: the effort.
    var after: String? = nil
    let symbol: String
    /// What the model can do, after its name (`ModelProfile.badges`).
    var badges: [ModelProfile.Badge] = []
    /// A symbol that stays when the title gives way: what the person must not lose sight of, such as a mode's lock.
    var mark: String?
    /// The ink of what is chosen, in the field. Nil: all of it is as quiet as what stands around it.
    var ink: Color?

    static let size: CGFloat = 12, height: CGFloat = 26

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).imageScale(.small)
            // A long name keeps its start and its end: models of one family differ there.
            if let title { inked(Text(title).lineLimit(1).truncationMode(.middle)) }
            if let engine { Text("on " + engine).lineLimit(1).fixedSize().padding(.leading, -1) }
            if let after { inked(Text("· " + after).lineLimit(1).fixedSize()).padding(.leading, -1) }
            if let mark { Image(systemName: mark).font(.system(size: 10, weight: .medium)) }
            if !badges.isEmpty { ChatModelBadges(badges: badges) }
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
        }
        .font(.system(size: Self.size))
        .padding(.horizontal, 6).frame(height: Self.height)
        .contentShape(Rectangle())
        // One element: VoiceOver would read a menu's name once for its symbol, once for its title and once for the arrows.
        .accessibilityElement(children: .combine)
    }
    @ViewBuilder private func inked(_ words: some View) -> some View { if let ink { words.foregroundStyle(ink) } else { words } }

    /// How wide the label is with its title whole, or without one. `opens`: it has the arrows of a pop-up.
    static func width(_ title: String?, mark: String? = nil, opens: Bool = true) -> CGFloat {
        // The padding, the symbol, the chevrons and the gap between them, and the mark with its gap.
        let around: CGFloat = 12 + 15 + (opens ? 5 + 9 : 0) + (mark == nil ? 0 : 15)
        guard let title else { return around }
        return around + 5 + wide(title)
    }
    /// What `after` adds to it, with its gap.
    static func width(after: String?) -> CGFloat { after.map { 4 + wide("· " + $0) } ?? 0 }
    static func width(engine: String) -> CGFloat { 4 + wide("on " + engine) }
    static func wide(_ words: String) -> CGFloat { ceil((words as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width) }
}

/// A model's badges (`ModelProfile.badges`): eye, eye with a slash, brain and hammer, then its window ("32K"), each
/// saying what it means when the pointer rests on it.
struct ChatModelBadges: View {
    let badges: [ModelProfile.Badge]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(badges) { badge in
                Group {
                    if let symbol = badge.symbol {
                        Image(systemName: symbol).font(.system(size: 10, weight: .medium))
                    } else {
                        Text(badge.text).font(.system(size: 10, weight: .medium)).monospacedDigit()
                            .padding(.horizontal, 3).frame(height: 14)
                            .background(ChatColumn.well, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
                    }
                }
                .help(badge.help)
                .accessibilityLabel(badge.text)
            }
        }
        .foregroundStyle(ChatInk.secondary)
        .fixedSize()
    }
}
