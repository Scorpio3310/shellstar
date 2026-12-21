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
    /// The `/` menu's row that the arrows move, by its place among the rows.
    @State private var chosen = 0
    /// The draft the menu was closed at with Escape: it stays closed until the draft changes.
    @State private var closedAt: String?
    /// The panel a command opened over the composer.
    @State private var panel: ChatPanel?

    /// The `/` menu, while a command's name is being typed and it has not been closed.
    private var menu: ChatSlashMenu? {
        guard closedAt != conversation.draft, panel == nil, let query = ChatSlashMenu.query(conversation.draft) else { return nil }
        return ChatSlashMenu(commands: conversation.commands, query: query)
    }

    var body: some View {
        let action = ChatComposerAction.of(conversation.status, draft: conversation.draft, attachments: conversation.attachments.count)
        let menu = menu
        VStack(alignment: .leading, spacing: 10) {
            // What waits for the turn to end, oldest first, each to be taken back.
            if !conversation.queued.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(conversation.queued) { message in
                        HStack(spacing: 6) {
                            Image(systemName: "clock").foregroundStyle(.tertiary)
                            Text(ChatComposerKeys.line(message)).lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 4)
                            Text("Queued").foregroundStyle(.tertiary)
                            Button("Remove", systemImage: "xmark.circle.fill") { conversation.unqueue(message.id) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                                .help("Don't send this message")
                        }
                        .font(.callout).foregroundStyle(.secondary)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Queued: " + ChatComposerKeys.line(message))
                    }
                }
            }
            if !conversation.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(conversation.attachments, id: \.path) { file in
                            HStack(spacing: 4) {
                                Image(systemName: file.kind == .image ? "photo" : "doc").foregroundStyle(.secondary)
                                Text(URL(fileURLWithPath: file.path).lastPathComponent).lineLimit(1)
                                Button("Remove", systemImage: "xmark.circle.fill") { conversation.attachments.removeAll { $0.path == file.path } }
                                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                            }
                            .font(.caption)
                            .padding(.leading, 8).padding(.trailing, 4).padding(.vertical, 3)
                            .background(ChatColumn.well, in: Capsule())
                        }
                    }
                }
            }
            TextField("Reply to \(chat.harness.name)…", text: $conversation.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1 ... 10)
                .focused($focused)
                // Return sends, and queues while a turn runs; Shift-Return and Option-Return start a new line. Keys
                // that an input method takes to finish what it composes are its own.
                .onKeyPress(.return, phases: .down) { press in
                    switch ChatComposerKeys.enter(press.modifiers, composing: ChatComposerKeys.composing()) {
                    case .send:
                        // In the `/` menu Return runs the chosen command; one that needs words is put in the field for them.
                        if let row = menu.flatMap({ row(chosen, of: $0) }) {
                            if row.command.needsArguments { insert(row.command) } else { perform(row.command, arguments: "") }
                        } else {
                            enter()
                        }
                    case .newline: ChatComposerKeys.newline(in: $conversation.draft)
                    case .pass: return .ignored
                    }
                    return .handled
                }
                // The arrows choose in the `/` menu. Up in an empty field brings back the last message, to change it.
                .onKeyPress(.upArrow, phases: [.down, .repeat]) { _ in
                    if let menu {
                        chosen = ChatComposerKeys.moved(chosen, by: -1, count: menu.rows.count)
                        return .handled
                    }
                    guard conversation.draft.isEmpty, conversation.attachments.isEmpty, !ChatComposerKeys.composing(),
                          let last = conversation.lastMessage else { return .ignored }
                    conversation.draft = last
                    return .handled
                }
                .onKeyPress(.downArrow, phases: [.down, .repeat]) { _ in
                    guard let menu else { return .ignored }
                    chosen = ChatComposerKeys.moved(chosen, by: 1, count: menu.rows.count)
                    return .handled
                }
                // Tab puts the chosen command's name in the field, for the words that follow it.
                .onKeyPress(.tab, phases: .down) { _ in
                    guard let row = menu.flatMap({ row(chosen, of: $0) }) else { return .ignored }
                    insert(row.command)
                    return .handled
                }
                // Escape closes a panel or the menu; else it stops the turn that runs, as in the harness's own terminal
                // and as ⌘. does here.
                .onKeyPress(.escape, phases: .down) { _ in
                    if panel != nil { panel = nil; return .handled }
                    if menu != nil { closedAt = conversation.draft; return .handled }
                    guard ChatComposerAction.of(conversation.status, draft: "") == .stop, !ChatComposerKeys.composing() else { return .ignored }
                    chat.interrupt()
                    return .handled
                }
                .onSubmit { enter() }
                .accessibilityLabel("Message to \(chat.harness.name)")
            HStack(spacing: 6) {
                Button("Add Files…", systemImage: "plus") { attach() }
                    .labelStyle(.iconOnly)
                    .help("Add files or pictures to the message")
                ChatModelMenu(state: state, conversation: conversation)
                ChatModeMenu(state: state, conversation: conversation)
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
        .background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(focused ? 0.2 : 0.12)))
        .shadow(color: .black.opacity(0.07), radius: 10, y: 3)
        // The `/` menu and the panels hang over the composer, left-aligned with it.
        .overlay(alignment: .topLeading) {
            Group {
                if let panel {
                    ChatPanelView(panel: panel, state: state, chat: chat, conversation: conversation,
                                  insert: { conversation.draft = $0; focused = true }, close: { self.panel = nil; focused = true })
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
        .onAppear { focused = true }
        .onChange(of: menu?.query) { before, now in
            chosen = 0
            if before == nil, now != nil { conversation.refreshCommands() }
        }
        .onChange(of: conversation.draft) { _, now in
            if closedAt != nil, closedAt != now { closedAt = nil }
            if panel != nil, !now.isEmpty { panel = nil }
        }
    }

    private func row(_ index: Int, of menu: ChatSlashMenu) -> ChatSlashMenu.Row? {
        let rows = menu.rows
        return rows.indices.contains(index) ? rows[index] : nil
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
        case .engine, .prompt, .skill:
            act(command, words) { try await conversation.run(command, arguments: words) }
        }
    }

    /// Runs what a command does. What fails goes back into the field, and the notice line says why.
    private func act(_ command: ChatCommand, _ words: String, _ work: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await work() } catch {
                if conversation.draft.isEmpty { conversation.draft = command.line(words) }
                state.notice = chatWords(error)
            }
        }
    }

    /// Moves the chat to its terminal and types a command there, for the person to send: one only the terminal has.
    /// The terminal's program takes a moment to start, and the line waits for it.
    static func typeInTerminal(_ line: String, state: PickerState, chat: OpenChat) async {
        await state.move(chat, to: .terminal)
        let clock = ContinuousClock(), end = clock.now + .seconds(20)
        while clock.now < end {
            guard let shown = state.terminals.shown, shown.folder == chat.folder else { return }
            if shown.surface == .terminal, shown.running {
                try? await Task.sleep(for: .seconds(1.5))
                if shown.insert(line) { state.terminals.focus() }
                return
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Sends the message, or queues it while a turn runs. A message that is a command of the menu's does what the
    /// command does, with the words after it: `/rename Cart fix`.
    private func enter() {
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

    private func attach() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: chat.folder)
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !conversation.attachments.contains(where: { $0.path == url.path }) {
            let image = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
            conversation.attachments.append(ChatAttachment(path: url.path, kind: image ? .image : .file))
        }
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

    /// Whether an input method composes in the field that has the keyboard.
    @MainActor static func composing() -> Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() ?? false
    }

    /// A new line where the text is being written, or at its end when the field cannot say where that is.
    @MainActor static func newline(in draft: Binding<String>) {
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView, text.isEditable, text.string == draft.wrappedValue {
            text.insertNewlineIgnoringFieldEditor(nil)
        } else {
            draft.wrappedValue += "\n"
        }
    }

    /// A queued message in a line: its words, or the files it carries.
    static func line(_ message: ChatQueuedMessage) -> String {
        if !message.text.isEmpty { return message.text.split(whereSeparator: \.isNewline).joined(separator: " ") }
        return message.attachments.map { URL(fileURLWithPath: $0.path).lastPathComponent }.joined(separator: ", ")
    }
}

/// The model for the next message: the engine's models, each with its context and whether it is loaded.
struct ChatModelMenu: View {
    let state: PickerState
    let conversation: ChatSessionController

    var body: some View {
        let current = conversation.model, models = state.catalog.models.filter { !$0.blocked }
        Menu {
            Section(state.engine.name) {
                ForEach(models) { model in
                    Toggle(isOn: Binding(get: { model.id == current }, set: { if $0 { choose(model.id) } })) {
                        Text(model.id)
                        Text(Self.note(model))
                    }
                }
            }
            if models.isEmpty { Text("\(state.engine.name) lists no models").foregroundStyle(.secondary) }
            // As far as the harness takes one here: the engine says which. In the menu itself, not a submenu of it, so
            // that one click chooses.
            if !conversation.efforts.isEmpty {
                Section("Effort") {
                    ForEach(conversation.efforts, id: \.self) { effort in
                        Toggle(ChatEffort.title(effort), isOn: Binding(get: { conversation.effort == effort }, set: { if $0 { choose(effort: effort) } }))
                    }
                }
            }
        } label: {
            ChatMenuLabel(title: current.isEmpty ? "Model" : current, symbol: "cube")
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .help("The model for the next message")
        .accessibilityLabel("Model")
        .accessibilityValue(current)
    }

    /// "128K · loaded".
    static func note(_ model: Model) -> String {
        [model.limit.map(Catalog.size), model.loading ? "loading" : model.loaded ? "loaded" : nil].compactMap { $0 }.joined(separator: " · ")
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

/// How far the harness may go without asking, in its own words.
struct ChatModeMenu: View {
    let state: PickerState
    let conversation: ChatSessionController

    var body: some View {
        let current = ChatPermissionMode.named(conversation.permission, harness: conversation.harness)
        Menu {
            ForEach(ChatPermissionMode.modes(conversation.harness)) { mode in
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
            do { try await conversation.setPermission(permission) } catch {
                state.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

/// A menu in the composer, quiet until it is used: its symbol, what is chosen and the up and down chevrons of a pop-up.
struct ChatMenuLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).imageScale(.small)
            Text(title).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
        }
        .font(.callout).foregroundStyle(.secondary)
        .padding(.horizontal, 6).frame(height: 24)
        .contentShape(Rectangle())
    }
}

/// Under a turn at work: what it does, the model's speed, and how long the turn has run.
struct ChatProgressLine: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let speed = state.status(of: chat).first { $0.kind == .speed }?.text
            let elapsed = conversation.turnBegan.map { context.date.timeIntervalSince($0) }
            HStack(spacing: 6) {
                Image(systemName: "sparkle").symbolEffect(.pulse, options: .repeating).foregroundStyle(.tint)
                Text(ChatProgress.line(ChatProgress.doing(conversation.transcript.openTurn), speed: speed, elapsed: elapsed))
                    .monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
