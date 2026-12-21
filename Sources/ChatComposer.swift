import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The field under the conversation: the message, files to send with it, the model and the mode for the next message,
/// and Send, which is Stop while a turn runs.
struct ChatComposer: View {
    let state: PickerState
    let chat: OpenChat
    @Bindable var conversation: ChatSessionController
    @FocusState private var focused: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    /// The `/` menu's row that the arrows move, by its place among the rows.
    @State private var chosen = 0
    /// The draft the menu was closed at with Escape: it stays closed until the draft changes.
    @State private var closedAt: String?
    /// The panel a command opened over the composer.
    @State private var panel: ChatPanel?
    /// When the composer's own handling last took the Return key. The field's submit that follows the same key, a
    /// moment later, does nothing more.
    @State private var returned: ContinuousClock.Instant?

    /// The `/` menu, while a command's name is being typed and it has not been closed.
    /// The project's files for the `@` list, once read, and whether they are being read.
    @State private var files: ChatFileIndex?
    @State private var reading = false

    /// The `@` list, while an `@` is being typed at the end of the text and no `/` menu or panel shows.
    private var mentions: ChatMentionMenu? {
        guard closedAt != conversation.draft, panel == nil, ChatSlashMenu.query(conversation.draft) == nil,
              let (_, query) = ChatMentionMenu.query(conversation.draft) else { return nil }
        let index = files ?? ChatFileIndex.of(cached: chat.folder)
        let list = ChatMentionMenu(index: index ?? ChatFileIndex(), query: query)
        // Nothing in the project matches what follows the @: a handle or a word, not a file. The list stays away.
        if index != nil, !query.isEmpty, list.rows.isEmpty { return nil }
        return list
    }

    private var menu: ChatSlashMenu? {
        guard closedAt != conversation.draft, panel == nil, let query = ChatSlashMenu.query(conversation.draft) else { return nil }
        return ChatSlashMenu(commands: conversation.commands, query: query)
    }

    var body: some View {
        let action = ChatComposerAction.of(conversation.status, draft: conversation.draft, attachments: conversation.attachments.count)
        let menu = menu, mentions = mentions
        VStack(alignment: .leading, spacing: 10) {
            // What waits for the turn to end, oldest first: each can be taken back to change it, sent now, moved or
            // taken out.
            if !conversation.queued.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text(ChatQueuedRow.header(conversation.queued.count, harness: chat.harness.name, starting: conversation.runningEngine == nil))
                        .font(.system(size: 11)).foregroundStyle(ChatInk.secondary)
                        .frame(height: 18)
                    ForEach(Array(conversation.queued.enumerated()), id: \.element.id) { place, message in
                        ChatQueuedRow(message: message, place: place, count: conversation.queued.count,
                                      edit: { conversation.editQueued(message.id); focused = true },
                                      sendNow: { sendNow(message.id) },
                                      move: { conversation.moveQueued(message.id, to: $0) },
                                      remove: { conversation.unqueue(message.id) })
                    }
                }
            }
            ChatContextNote(state: state, chat: chat, conversation: conversation)
            ChatAttachmentTray(conversation: conversation)
            TextField(conversation.hint(chat.harness.name), text: $conversation.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1 ... 10)
                .focused($focused)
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
                    guard let last = conversation.lastMessage else { return .ignored }
                    conversation.draft = last
                    return .handled
                }
                .onKeyPress(.downArrow, phases: [.down, .repeat]) { _ in
                    guard !ChatComposerKeys.composing(), let count = self.menu?.rows.count ?? self.mentions?.rows.count else { return .ignored }
                    chosen = ChatComposerKeys.moved(chosen, by: 1, count: count)
                    return .handled
                }
                // Tab puts the chosen command's name in the field, for the words that follow it.
                .onKeyPress(.tab, phases: .down) { _ in
                    guard !ChatComposerKeys.composing() else { return .ignored }
                    if let file = self.mentions.flatMap({ row(chosen, of: $0) }) { mention(file); return .handled }
                    guard let row = self.menu.flatMap({ row(chosen, of: $0) }) else { return .ignored }
                    insert(row.command)
                    return .handled
                }
                // Escape closes a panel or the menu; else it stops the turn that runs, as in the harness's own terminal
                // and as ⌘. does here.
                .onKeyPress(.escape, phases: .down) { _ in
                    if panel != nil { panel = nil; return .handled }
                    if self.menu != nil || self.mentions != nil { closedAt = conversation.draft; return .handled }
                    // A message written again is left as it was, as the banner's Cancel leaves it.
                    if conversation.editing != nil { conversation.cancelEdit(); return .handled }
                    guard ChatComposerAction.of(conversation.status, draft: "") == .stop, !ChatComposerKeys.composing() else { return .ignored }
                    chat.interrupt()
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
            HStack(spacing: 6) {
                Button("Add Files…", systemImage: "plus") { attach() }
                    .labelStyle(.iconOnly)
                    .help("Add files or pictures to the message")
                ChatModelMenu(state: state, chat: chat, conversation: conversation)
                if conversation.capabilities.modes { ChatModeMenu(state: state, conversation: conversation) }
                Spacer(minLength: 4)
                if action == .stop {
                    Button { chat.interrupt() } label: {
                        Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(ChatColumn.page)
                            .frame(width: 26, height: 26)
                            .background(Color.primary, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(".", modifiers: .command)
                    .help("Stop (⌘.)")
                    .accessibilityLabel("Stop")
                } else {
                    Button { enter() } label: {
                        Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(action == .send ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                            .frame(width: 26, height: 26)
                            .background(action == .send ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(ChatColumn.well), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(action != .send)
                    .help("Send (Return)")
                    .accessibilityLabel("Send")
                }
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .font(.callout)
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 9)
        // Lifted off the conversation as the popovers over it are; its edge darker where the keys go.
        .chatLifted(radius: ChatRadius.composer,
                    edge: contrast == .increased || focused ? Color.primary.opacity(contrast == .increased ? (focused ? 0.75 : 0.5) : 0.2) : nil)
        // The `/` menu and the panels hang over the composer, left-aligned with it.
        .overlay(alignment: .topLeading) {
            Group {
                if let panel {
                    ChatPanelView(panel: panel, state: state, chat: chat, conversation: conversation,
                                  insert: { conversation.draft = $0; focused = true }, close: { self.panel = nil; focused = true })
                } else if let mentions {
                    ChatMentionMenuView(menu: mentions, chosen: chosen, loading: files == nil && ChatFileIndex.of(cached: chat.folder) == nil,
                                        hover: { chosen = $0 }) { mention($0) }
                } else if let menu {
                    ChatSlashMenuView(menu: menu, selected: chosen, hover: { chosen = $0 }, choose: { index in
                        guard let row = row(index, of: menu) else { return }
                        if row.command.needsArguments { insert(row.command) } else { perform(row.command, arguments: "") }
                    })
                }
            }
            .alignmentGuide(.top) { $0[.bottom] + 8 }
        }
        .defaultFocus($focused, true)
        .onAppear {
            focused = true
            // A composer shown again with an @ being typed reads the files it lists.
            if mentions != nil { readFiles() }
        }
        .chatAttachments(state: state, conversation: conversation, focused: $focused)
        .onChange(of: menu?.query) { before, now in
            chosen = 0
            if before == nil, now != nil { conversation.refreshCommands() }
        }
        // The project's files are read when the `@` list opens, and again when it opens later.
        .onChange(of: mentions?.query) { before, now in
            chosen = 0
            if before == nil, now != nil { readFiles() }
        }
        // A panel asked for from outside the composer, such as the model's from the small-context note, opens here.
        .onChange(of: conversation.requestedPanel, initial: true) { _, now in
            guard let now else { return }
            panel = now
            conversation.requestedPanel = nil
        }
        // Edit on a message of the person's puts it here: the field takes the keys.
        .onChange(of: conversation.editing?.message) { _, now in
            if now != nil { focused = true }
        }
        .onChange(of: conversation.draft) { _, now in
            if closedAt != nil, closedAt != now { closedAt = nil }
            if panel != nil, !now.isEmpty { panel = nil }
        }
    }

    /// Return: in the `@` list it puts the chosen file in the text. In the `/` menu it runs the chosen command; one
    /// that needs words is put in the field for them. Elsewhere it sends, or queues while a turn runs.
    private func returnKey() {
        if let file = mentions.flatMap({ row(chosen, of: $0) }) {
            mention(file)
        } else if let row = menu.flatMap({ row(chosen, of: $0) }) {
            if row.command.needsArguments { insert(row.command) } else { perform(row.command, arguments: "") }
        } else {
            enter()
        }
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

    /// The command's name in the field, for the words that follow it.
    private func insert(_ command: ChatCommand) {
        conversation.draft = "/" + command.name + " "
        focused = true
    }

    /// Does what a command is for: the app's panel, the move to the terminal, or the harness's own (`ChatEngine.run`).
    private func perform(_ command: ChatCommand, arguments: String) {
        let words = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        conversation.draft = ""
        closedAt = nil
        switch command.kind {
        case .app(let opened):
            switch opened {
            case .model where !words.isEmpty:
                act(command, words) { try await conversation.setModel(words) }
            case .rename where !words.isEmpty:
                act(command, words) { try await conversation.rename(words) }
            case .review where !words.isEmpty:
                act(command, words) { try await conversation.review(ChatReviewPanel.target(.custom, words)) }
            default:
                panel = opened
            }
        case .terminal:
            Task { await Self.typeInTerminal(command.line(words), state: state, chat: chat) }
        // Compact with nothing after it goes the way the context's popover compacts (`ChatSessionController.compact`).
        case .engine where command.name == "compact" && words.isEmpty && conversation.compacts:
            act(command, words) { try await conversation.compact() }
        case .engine, .prompt, .skill:
            act(command, words) { try await conversation.run(command, arguments: words) }
        }
    }

    /// Runs what a command does. What fails goes back into the field, before what is written there since, and the notice
    /// line says why.
    private func act(_ command: ChatCommand, _ words: String, _ work: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await work() } catch {
                conversation.draft = [command.line(words), conversation.draft].filter { !$0.isEmpty }.joined(separator: "\n\n")
                state.notice = chatWords(error)
            }
        }
    }

    /// Moves the chat to its terminal and types a command there, for the person to send: one only the terminal has.
    /// The terminal's program takes a moment to start, and the line waits for it.
    static func typeInTerminal(_ line: String, state: PickerState, chat: OpenChat) async {
        // The move would stop the reply that is being written. The command waits in the field.
        if chat.replying, let conversation = chat.conversation {
            conversation.draft = [line, conversation.draft].filter { !$0.isEmpty }.joined(separator: "\n\n")
            state.notice = "This command works only in \(chat.harness.name)'s terminal, and moving there would stop the reply. Send it once the reply has ended."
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
        // A picture just pasted goes with it.
        if ChatAdding.busy(conversation) {
            Task { if await ChatAdding.done(conversation) { enter() } }
            return
        }
        if conversation.attachments.isEmpty, let typed = ChatSlashMenu.split(conversation.draft),
           let command = conversation.commands.first(where: { $0.named(typed.name) }) {
            perform(command, arguments: typed.arguments)
            return
        }
        Task {
            do { try await conversation.enter() } catch {
                state.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func sendNow(_ id: UUID) {
        Task {
            do { try await conversation.sendNow(id) } catch { state.notice = chatWords(error) }
        }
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

/// A message that waits for the turn to end, over the composer: its words, and on hover Edit, Send Now and Remove,
/// all in one quiet outline style. With more than one, a handle on the left drags it elsewhere in the queue.
struct ChatQueuedRow: View {
    let message: ChatQueuedMessage
    let place: Int
    let count: Int
    let edit: () -> Void
    let sendNow: () -> Void
    let move: (Int) -> Void
    let remove: () -> Void
    @State private var dragged: CGFloat = 0
    @State private var hovered = false

    static let height: CGFloat = 28

    /// The line over the queue: "2 queued · sent when Claude Code finishes".
    static func header(_ count: Int, harness: String, starting: Bool = false) -> String {
        "\(count) queued · sent when \(harness) " + (starting ? "has started" : "finishes")
    }

    var body: some View {
        let ground: AnyShapeStyle = dragged != 0 || hovered ? AnyShapeStyle(ChatColumn.well) : AnyShapeStyle(.clear)
        let words: String = ChatComposerKeys.line(message)
        HStack(spacing: 6) {
            if count > 1 { handle }
            Text(words).lineLimit(1).truncationMode(.tail).foregroundStyle(.primary)
            Spacer(minLength: 4)
            buttons
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless)
        .font(.callout).foregroundStyle(ChatInk.secondary)
        .frame(height: Self.height)
        .padding(.horizontal, 4)
        .background(ground, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
        .onHover { hovered = $0 }
        .offset(y: dragged)
        .zIndex(dragged == 0 ? 0 : 1)
        .contextMenu { menu }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Queued: " + words)
        .accessibilityAction(named: "Edit", edit)
        .accessibilityAction(named: "Send Now", sendNow)
        .accessibilityAction(named: "Remove", remove)
    }

    /// Drags the message elsewhere in the queue.
    private var handle: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11))
            .foregroundStyle(ChatInk.secondary)
            .frame(width: 14, height: Self.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { dragged = $0.translation.height }
                .onEnded { value in
                    dragged = 0
                    let steps = Int((value.translation.height / Self.height).rounded())
                    if steps != 0 { move(place + steps) }
                })
            .help("Drag to send it earlier or later")
    }

    /// Edit, Send Now and Remove: shown while the pointer is over the row.
    private var buttons: some View {
        HStack(spacing: 2) {
            Button("Edit", systemImage: "pencil", action: edit).help("Take it back into the field to change it")
            Button("Send Now", systemImage: "arrow.up", action: sendNow).help("Send Now")
            Button("Remove", systemImage: "xmark", action: remove).help("Don't send this message")
        }
        .font(.system(size: 12))
        .opacity(hovered ? 1 : 0)
        .accessibilityHidden(!hovered)
    }

    @ViewBuilder private var menu: some View {
        Button("Edit", action: edit)
        Button("Send Now", action: sendNow)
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
        return ((row + step) % count + count) % count
    }

    /// The text that has the keyboard. The checks, whose windows never have it, say which.
    @MainActor static var writing: () -> NSTextView? = { NSApp.keyWindow?.firstResponder as? NSTextView }
    /// Whether an input method composes in the field that has the keyboard.
    @MainActor static func composing() -> Bool { writing()?.hasMarkedText() ?? false }

    /// A new line where the text is being written, or at its end when the field cannot say where that is.
    @MainActor static func newline(in draft: Binding<String>) {
        if let text = writing(), text.isEditable, text.string == draft.wrappedValue {
            text.insertNewlineIgnoringFieldEditor(nil)
        } else {
            draft.wrappedValue += "\n"
        }
    }

    /// A queued message in a line: its words, or the files it carries.
    static func line(_ message: ChatQueuedMessage) -> String {
        if !message.text.isEmpty { return message.text.split(whereSeparator: \.isNewline).joined(separator: " ") }
        return message.attachments.map(\.title).joined(separator: ", ")
    }
}

/// The model for the next message: the engine's models, each with its context and whether it is loaded. A harness
/// that names its own models (an ACP agent's `ChatEngine.models`) has those of them that run on the engine.
struct ChatModelMenu: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController

    var body: some View {
        let current = conversation.model, models = Self.models(state, chat, conversation)
        let badges: [ModelProfile.Badge] = current.isEmpty ? [] : state.profile(of: chat, model: current).badges
        let said: String = ([current] + badges.map(\.text)).joined(separator: ", ")
        // Beside the name only what tells: a model that can't see pictures, one that reasons, and its window. The menu
        // has them all.
        let telling: [ModelProfile.Badge] = badges.filter { [.blind, .thinking, .window].contains($0.kind) }
        // A harness that cannot change its model while it runs changes it with its next start.
        let fixed = !conversation.capabilities.modelSwitch && conversation.runningEngine != nil
        Menu {
            Section(state.engine.name) {
                ForEach(models) { model in
                    item(model, chosen: model.id == current)
                }
            }
            if models.isEmpty { Text("\(state.engine.name) lists no models").foregroundStyle(.secondary) }
            // As far as the harness takes one here: the engine says which. In the menu itself, not a submenu of it, so
            // that one click chooses.
            if conversation.capabilities.effort, !conversation.efforts.isEmpty { efforts }
        } label: {
            ChatMenuLabel(title: current.isEmpty ? "Model" : current, symbol: "cube", badges: telling)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .disabled(fixed)
        .help(fixed ? "\(state.harness(conversation.harness).name) changes its model when it starts again" : "The model for the next message")
        .accessibilityLabel("Model")
        .accessibilityValue(said)
    }

    private var efforts: some View {
        Section(ChatEffort.heading(turns: conversation.turns.count, local: (chat.engine ?? state.engine).local)) {
            ForEach(conversation.efforts, id: \.self) { effort in
                Toggle(ChatEffort.title(effort), isOn: Binding(get: { conversation.effort == effort }, set: { if $0 { choose(effort: effort) } }))
            }
        }
    }

    /// A model in the menu. A menu item draws symbols in its title, not under it: the badges go after the name, the
    /// window with the rest of what is said of the model.
    private func item(_ model: Model, chosen: Bool) -> some View {
        let badges: [ModelProfile.Badge] = ModelProfile.of(model.id, in: state.catalog).badges
        let title: Text = ChatModelBadges.title(model.id, badges)
        let note: String = Self.note(model, conversation)
        return Toggle(isOn: Binding(get: { chosen }, set: { if $0 { choose(model.id) } })) {
            title
            Text(note)
        }
    }

    /// The engine's models the chat can have: all of them, or those the harness offers when it names its own. With Block
    /// Internet on, only this Mac's: the engine, which no block of the chat's holds back, would send a cloud model's
    /// prompts out, and a change here needs no new start that could refuse it.
    static func models(_ state: PickerState, _ chat: OpenChat, _ conversation: ChatSessionController) -> [Model] {
        let offered = ChatModelOption.local(conversation.models), fenced = state.network.switches(of: chat.id).blocked
        return state.catalog.models.filter { model in
            !model.blocked && !(model.cloud && fenced) && (offered.isEmpty || offered.contains { $0.engineModel == model.id })
        }
    }

    /// "128K · loaded", and the harness's own name for the model where it has one.
    static func note(_ model: Model, _ conversation: ChatSessionController? = nil) -> String {
        let theirs = conversation?.models.first { $0.engineModel == model.id && $0.name != model.id }?.name
        return [theirs, model.limit.map(Catalog.size), model.loading ? "loading" : model.loaded ? "loaded" : nil].compactMap { $0 }
            .joined(separator: " · ")
    }

    private func choose(effort: String) {
        Task {
            do { try await conversation.setEffort(effort) } catch {
                state.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func choose(_ model: String) {
        Task {
            do { try await conversation.setModel(model) } catch {
                state.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

extension ChatEffort {
    /// What the efforts stand under in the model's menu. Models' templates put the effort at the head of the prompt, so
    /// that after a change nothing the engine kept of the prompt fits any more. On a model that runs on this Mac,
    /// reading a long conversation again takes minutes, and the menu says so before.
    static func heading(turns: Int, local: Bool) -> String {
        turns > 0 && local ? "Effort · a change makes the model read the conversation again" : "Effort"
    }
}

/// How far the harness may go without asking, in its own words.
struct ChatModeMenu: View {
    let state: PickerState
    let conversation: ChatSessionController

    var body: some View {
        let current = conversation.permissionMode
        Menu {
            ForEach(conversation.permissionModes) { mode in
                Toggle(isOn: Binding(get: { mode.permission == current.permission }, set: { if $0 { choose(mode.permission) } })) {
                    Text(mode.title)
                    if let note = mode.note { Text(note) }
                }
            }
        } label: {
            ChatMenuLabel(title: current.title, symbol: current.symbol)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Mode")
        .accessibilityValue(current.title)
        .help("How far \(state.harness(conversation.harness).name) may go without asking")
    }

    private func choose(_ permission: ChatPermission) {
        Task {
            do {
                // A harness with modes of its own is put in one by its id; the others take the app's permission.
                if conversation.modes.isEmpty { try await conversation.setPermission(permission) } else { try await conversation.setMode(permission.rawValue) }
            } catch {
                state.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

/// A menu in the composer, quiet until it is used: its symbol, what is chosen and the up and down chevrons of a pop-up.
struct ChatMenuLabel: View {
    let title: String
    let symbol: String
    /// What the model can do, after its name (`ModelProfile.badges`).
    var badges: [ModelProfile.Badge] = []

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).imageScale(.small)
            Text(title).lineLimit(1)
            if !badges.isEmpty { ChatModelBadges(badges: badges) }
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
        }
        .font(.callout).foregroundStyle(ChatInk.secondary)
        .padding(.horizontal, 6).frame(height: 24)
        .contentShape(Rectangle())
    }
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

    /// A menu item's title: the name, then the badges' symbols, which a menu draws in the title's own colour. With
    /// `window`, the window too, for a menu that says nothing else of the model.
    static func title(_ name: String, _ badges: [ModelProfile.Badge], window: Bool = false) -> Text {
        var marks: Text?
        for badge in badges {
            let mark: Text
            if let symbol = badge.symbol { mark = Text(Image(systemName: symbol)) } else if window { mark = Text(verbatim: badge.text) } else { continue }
            marks = marks.map { Text("\($0) \(mark)") } ?? mark
        }
        guard let marks else { return Text(verbatim: name) }
        return Text("\(Text(verbatim: name))  \(marks)")
    }
}

/// Under a turn at work: what it does, the model's speed, and how long the turn has run.
struct ChatProgressLine: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let speed = state.status(of: chat).first { $0.kind == .speed }?.text
            let elapsed = conversation.turnBegan.map { context.date.timeIntervalSince($0) }
            HStack(spacing: 6) {
                Image(systemName: "sparkle").symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion).foregroundStyle(.tint)
                Text(ChatProgress.line(ChatProgress.doing(conversation.transcript.openTurn), speed: speed, elapsed: elapsed))
                    .monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
