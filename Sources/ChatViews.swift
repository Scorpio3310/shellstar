import SwiftUI
import AppKit

/// An open chat in the sidebar: how it is doing, whose project it is, and what its harness calls it.
struct OpenChatRow: View {
    let chat: OpenChat
    let close: () -> Void
    @State private var hovering = false

    /// What the sidebar's selection calls this row. A project is called by its path, which starts with a slash.
    static func tag(_ id: OpenChat.ID) -> String { "chat:" + id.uuidString }

    var body: some View {
        HStack(spacing: 6) {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    // The project, and on the right the harness it runs in, as Mail puts the date beside the sender:
                    // several chats of one project tell apart by it.
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(chat.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(chat.harness.short).font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    }
                    Text(chat.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            } icon: {
                mark
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(chat.name), \(chat.harness.name), \(chat.subtitle)")
            .accessibilityValue(chat.wakeful ? chat.status + ", keeps the Mac awake" : chat.status)
            // The row's text takes the width the marks after it leave, so that the harness's name lines up with the
            // times of the recent projects below.
            .frame(maxWidth: .infinity, alignment: .leading)
            if chat.wakeful {
                Image(systemName: KeepAwakeToggle.symbol(on: true)).font(.caption).foregroundStyle(.secondary)
                    .help("Keeps the Mac awake while it runs").accessibilityHidden(true)
            }
            if hovering {
                Button("Close Chat", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help("Close Chat")
            }
        }
        .onHover { hovering = $0 }
        .accessibilityAction(named: "Close Chat", close)
        // What a chat waits for or why it stopped can be longer than the row. The tooltip has all of it.
        .help(([shortened(chat.folder), chat.harness.name] + (chat.model.isEmpty ? [] : [chat.model]) + [chat.status]).joined(separator: " · ")
              + (chat.attention || chat.stopped ? " · " + chat.subtitle : ""))
    }

    // Plain colours, not the system's green and orange: in a sidebar those are drawn with vibrancy,
    // which a picture made off screen leaves out, and the previews would show no marks.
    private static let running = Color(red: 0.2, green: 0.78, blue: 0.35), waiting = Color(red: 1, green: 0.58, blue: 0)

    /// Each state has a shape of its own, so that the colour is not the only thing that tells them apart.
    @ViewBuilder private var mark: some View {
        if chat.attention {
            // A chat that stopped by itself is told apart from one that waits for an answer.
            Image(systemName: chat.stopped ? "exclamationmark.circle.fill" : "bell.badge.fill").foregroundStyle(Self.waiting)
        } else if chat.running && chat.stopped {
            // Seen, and its program runs on after a turn that stopped: hollow, until it is at work again.
            Image(systemName: "exclamationmark.circle").foregroundStyle(Self.waiting)
        } else if chat.dormant {
            Image(systemName: "clock.arrow.circlepath")
        } else if case .ended(let code) = chat.phase {
            Image(systemName: code == 0 ? "checkmark.circle" : "exclamationmark.circle")
        } else if chat.running {
            Image(systemName: "circle.fill").font(.caption2).foregroundStyle(Self.running)
                .symbolEffect(.pulse, isActive: chat.activity == .working)
        } else {
            Image(systemName: "circle.dotted")
        }
    }
}

/// Turns keeping the Mac awake on and off for one chat. The toolbar and the chat's menu both show it.
struct KeepAwakeToggle: View {
    let state: PickerState
    let chat: OpenChat

    static func symbol(on: Bool) -> String { on ? "cup.and.heat.waves.fill" : "cup.and.heat.waves" }
    static let help = "Keep the Mac from going to sleep while this chat runs. The display may still turn off."

    var body: some View {
        Toggle(Command.keepAwake.title, systemImage: Self.symbol(on: chat.wakeful), isOn: Binding(
            get: { chat.wakeful }, set: { state.terminals.keepAwake(chat, $0) }))
            .disabled(chat.over)
    }
}

/// The bar under a chat whose program has ended. The terminal above it keeps what was printed.
struct ChatEndBar: View {
    let state: PickerState
    let chat: OpenChat

    var body: some View {
        HStack(spacing: 8) {
            Label(chat.outcome, systemImage: chat.dormant ? "clock.arrow.circlepath"
                  : chat.phase == .ended(0) ? "checkmark.circle" : "exclamationmark.triangle")
                .foregroundStyle(.secondary).lineLimit(1)
                .accessibilityLabel(chat.outcome)
            Spacer(minLength: 12)
            Button("Close") { state.requestClose(chat) }
                .help(chat.mode == .update ? "Close this update" : "Close this chat. It stays saved and can be resumed later.")
            if chat.mode == .update {
                // After an update the next thing is a chat with what was updated.
                Button(state.title(.newChat)) { state.restart(chat) }
                    .buttonStyle(.borderedProminent)
                    .help("Start a new chat in \(chat.name), here")
            } else {
                Button(state.title(.newChat)) { state.restart(chat) }
                    .help("Start a new chat in \(chat.name), here")
            }
            // A chat that stopped by itself may have stopped for its model: too large for memory, or failing.
            if state.resumesElsewhere(chat) {
                Button("Resume with Another Model…") { state.resumeElsewhere(chat) }
                    .help("Choose a model, then go on with this conversation, here")
            }
            // What starts is the harness the chat ran in, which may be another than the project's own by now.
            if state.goesOn(chat) {
                let harness = state.harness(chat.tool).name
                Button(chat.dormant ? "Continue" : "Resume") { state.resume(in: chat) }
                    .buttonStyle(.borderedProminent)
                    .help(state.resumes(chat) ? "Go on with this conversation in \(harness), here" : "Continue the last \(harness) chat of \(chat.name), here")
            }
        }
        .controlSize(.large)
    }
}

extension EnvironmentValues {
    /// What to draw in the terminal's place. The pictures of the window that the checks draw set this:
    /// a terminal that is not on a screen draws nothing, and a blank area would look like a fault.
    @Entry var terminalStandIn: AnyView? = nil
}

/// The detail area while an open chat is shown: its terminal, and under it whatever there is to say.
/// Beside it, when it is open, the chat's browser or its connections.
struct ChatDetail: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.terminalStandIn) private var standIn
    @Environment(\.browserHub) private var browsers
    @Environment(\.networkHub) private var network

    var body: some View {
        let hub = browsers ?? state.browsers, connections = network ?? state.network
        // The Network tab is beside the terminal, never over it: Expand Browser is the browser's.
        BrowserSplitView(open: NetworkTab.open(chat.id, network: connections, browsers: hub),
                         full: hub.expanded.contains(chat.id) && !connections.tabs.contains(chat.id)) {
            terminal
        } pane: {
            // A pane of its own for each chat: what one chat's page said is not shown beside another.
            ChatSidePane(state: state, chat: chat).id(chat.id)
        }
        // A bar under the terminal that asks for the person, a chat that ended or stopped or a launch's warning,
        // brings the terminal back beside an expanded browser: under it, the bar could be neither seen nor used.
        .onChange(of: Self.asks(state, chat), initial: true) { _, asks in
            if asks { hub.expanded.remove(chat.id) }
        }
    }
    /// Set aside under an expanded browser, the terminal is not where the keyboard goes: the page is. Nil: the terminal.
    private var elsewhere: (@MainActor () -> Void)? {
        let hub = browsers ?? state.browsers, id = chat.id
        guard hub.policy.enabled, hub.shown.contains(id), hub.expanded.contains(id), !(network ?? state.network).tabs.contains(id) else { return nil }
        return { hub.focusPage(id) }
    }
    /// Whether the terminal side shows a bar for the person under the terminal.
    static func asks(_ state: PickerState, _ chat: OpenChat) -> Bool {
        state.startWarnings[chat.id]?.isEmpty == false || (chat.running && chat.trouble != nil) || chat.over || !state.notice.isEmpty
    }

    /// The terminal and the bars under it. The browser's pane does not reach under them.
    private var terminal: some View {
        let terminals = state.terminals
        return VStack(spacing: 0) {
            if let found = state.startWarnings[chat.id], let first = found.first {
                ClaudeOverrideBar(state: state, chat: chat, item: first, more: found.count - 1)
                Divider()
            }
            if chat.running, let trouble = chat.trouble {
                ChatStopBar(state: state, chat: chat, trouble: trouble)
                Divider()
            }
            if let standIn { standIn } else {
                TerminalHost(terminals: terminals, chat: chat, view: chat.view, theme: terminals.theme,
                             focusRequests: terminals.focusRequests, elsewhere: elsewhere)
            }
            if chat.over || !state.notice.isEmpty {
                Divider()
                VStack(spacing: 10) {
                    Feedback(state: state)
                    if chat.over { ChatEndBar(state: state, chat: chat) }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
            ChatStatusLine(state: state, chat: chat)
        }
    }
}

/// Over a Claude Code chat that started while one of Claude Code's settings files sends it elsewhere than its engine.
/// The chat runs either way. The bar says which file and what it sets, offers the file, and goes when put away.
struct ClaudeOverrideBar: View {
    let state: PickerState
    let chat: OpenChat
    let item: ClaudeOverride
    /// Other files that do the same, which the project's details list.
    let more: Int
    /// The engine the chat was started on.
    private var engine: String { (chat.engine ?? state.engine).name }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.line + (more > 0 ? more == 1 ? " (and 1 more file)" : " (and \(more) more files)" : ""))
                    .lineLimit(2).truncationMode(.middle)
                Text(item.effect(engine)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .help(ClaudeOverride.why(engine))
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            ClaudeOverrideActions(state: state, item: item)
            Button("Dismiss", systemImage: "xmark") { state.dismissStartWarning(chat.id) }
                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                .help("Hide this for this chat")
        }
        .font(.callout)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }
}

/// Over a chat whose turn stopped in an error while its program goes on: why, and what can help. Compacting makes the
/// conversation smaller, other models' memory can be freed, and the conversation can go on with another model. The bar
/// goes when the program is at work again, when one of these is taken up, or when it is put away.
struct ChatStopBar: View {
    let state: PickerState
    let chat: OpenChat
    let trouble: ChatCall

    var body: some View {
        let cause = TurnError.cause(of: trouble.text)
        let others = cause == .memory && state.catalog.state == .ready ? state.others(of: chat) : []
        // One row where the reason and the buttons fit beside each other, else the buttons go under the reason.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                mark
                words(cause, freeing: !others.isEmpty)
                Spacer(minLength: 8)
                actions(cause, others: others)
                dismiss
            }
            VStack(alignment: .trailing, spacing: 6) {
                HStack(alignment: .top, spacing: 10) {
                    mark
                    words(cause, freeing: !others.isEmpty)
                    Spacer(minLength: 8)
                    dismiss
                }
                actions(cause, others: others)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private var mark: some View {
        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).accessibilityHidden(true)
    }
    private func words(_ cause: TurnError.Cause, freeing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(trouble.line).lineLimit(2)
            Text(Self.advice(cause, engine: (chat.engine ?? state.engine).name, compacting: chat.compacts, freeing: freeing))
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(trouble.headline + ": " + trouble.line)
    }
    private func actions(_ cause: TurnError.Cause, others: [String]) -> some View {
        // A lost connection is the server's, not the conversation's or the model's: only the engine coming back helps.
        let helps = cause != .connection
        return HStack(spacing: 8) {
            if helps && chat.compacts {
                Button("Compact") { state.compact(chat) }
                    .help("Types \(chat.harness.compact) into the chat, which has \(chat.harness.name) summarize the conversation so far. Press Return to send it.")
            }
            if !others.isEmpty {
                Button("Unload Other Models…") { state.requestUnloadOthers(chat) }
                    .help("Unloads \(Phrase.list(others)) to free memory. This chat's model stays loaded.")
            }
            if helps && state.resumesElsewhere(chat) {
                Button("Resume with Another Model…") { state.resumeElsewhere(chat) }
                    .help("Choose a model, then go on with this conversation, here. \(chat.harness.name) stops and starts again.")
            }
        }
        .fixedSize()
    }
    private var dismiss: some View {
        Button("Dismiss", systemImage: "xmark") { chat.dismissTrouble() }
            .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
            .help("Hide this for this chat")
    }

    /// What can help, in a line under the reason: what the buttons beside it do.
    static func advice(_ cause: TurnError.Cause, engine: String = EngineKind.standard.name, compacting: Bool, freeing: Bool) -> String {
        let compact = compacting ? "compact the conversation, " : ""
        switch cause {
        case .memory:
            return freeing ? "Unload other models to free memory, \(compact)or go on with a smaller model."
                : (compact.isEmpty ? "Go on" : "Compact the conversation, or go on") + " with a model that needs less memory."
        case .connection: return "\(engine) did not answer. Send the prompt again once it runs."
        case .server: return "Send the prompt again, \(compact)or go on with another model."
        }
    }
}

/// Asks before Unload Other Models unloads anything, naming what goes and what stays.
struct UnloadOthersConfirmation: ViewModifier {
    let state: PickerState

    func body(content: Content) -> some View {
        content.alert(state.unloadOthersRequest?.title ?? "Unload other models?", isPresented: Binding(
            get: { state.unloadOthersRequest != nil && state.screen == .projects },
            set: { if !$0 { state.cancelUnloadOthers() } }), presenting: state.unloadOthersRequest) { request in
            // The button hands back the request it was shown for, as the question before one unload does.
            Button("Unload", role: .destructive) { state.confirmUnloadOthers(request) }
            Button("Cancel", role: .cancel) { state.cancelUnloadOthers() }
        } message: { request in
            Text(request.message)
        }
    }
}

/// The status bar and the line above it, in a view of their own. What the bar says changes every
/// second or so, and only this view is drawn again for it, not the terminal above.
struct ChatStatusLine: View {
    let state: PickerState
    let chat: OpenChat

    var body: some View {
        let items = state.status(of: chat)
        if !items.isEmpty {
            VStack(spacing: 0) {
                Divider()
                ChatStatusBar(items: items, chosen: state.statusItems, choose: state.setStatusItem,
                              hide: { state.setStatusBar(false) }, settings: { state.openSettings(pane: .statusBar) })
            }
        }
    }
}

/// One line under a running chat: the model that answers, its effort, the context in use, speed and
/// memory, and the Mac's processors, graphics processor and memory, as many as are chosen. A window
/// too narrow for all of it leaves out the least telling first (see `StatusItem.Kind.rank`), and at the
/// last shortens what is left in its middle. Its own menu chooses what it shows.
struct ChatStatusBar: View {
    let items: [StatusItem]
    /// What is chosen, for the checkmarks in the menu.
    var chosen = StatusItem.Kind.standard
    var choose: (StatusItem.Kind, Bool) -> Void = { _, _ in }
    var hide: () -> Void = {}
    var settings: () -> Void = {}

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach((1 ... max(1, items.count)).reversed(), id: \.self) { count in
                HStack(spacing: 14) {
                    ForEach(StatusItem.fitting(items, count: count)) { item in
                        Label(item.text, systemImage: item.symbol)
                            .labelStyle(StatusLabel(shortens: count == 1))
                            .foregroundStyle(Self.style(item))
                            .help(item.help)
                            .accessibilityLabel(item.help + ": " + item.text)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
        .padding(.horizontal, 12).frame(height: 26)
        // The whole width answers a right click, also where no fact is.
        .contentShape(Rectangle())
        .contextMenu { StatusBarMenu(chosen: chosen, choose: choose, hide: hide, settings: settings) }
        .accessibilityElement(children: .contain).accessibilityLabel("Chat status")
    }

    /// A number of this moment stands out from those that are looked up now and then, and memory that
    /// macOS runs short of stands out more.
    static func style(_ item: StatusItem) -> AnyShapeStyle {
        switch item.pressure {
        case .warning: AnyShapeStyle(Color.orange)
        case .critical: AnyShapeStyle(Color.red)
        case .normal: item.live ? AnyShapeStyle(HierarchicalShapeStyle.primary) : AnyShapeStyle(HierarchicalShapeStyle.secondary)
        }
    }
}

/// Which facts the status bar shows, each with a checkmark: the bar's own menu.
struct StatusBarMenu: View {
    let chosen: [StatusItem.Kind]
    let choose: (StatusItem.Kind, Bool) -> Void
    /// Hides the bar. Settings has its own switch for that.
    var hide: (() -> Void)?
    /// Opens Settings at the Status Bar pane, where each fact is explained.
    var settings: (() -> Void)?

    var body: some View {
        let kinds = StatusItem.Kind.allCases
        Section("This Chat") {
            ForEach(kinds.filter { !$0.load }, id: \.self, content: toggle)
        }
        Section("This Mac") {
            ForEach(kinds.filter(\.load), id: \.self, content: toggle)
        }
        if hide != nil || settings != nil { Divider() }
        if let hide { Button("Hide Status Bar", action: hide) }
        if let settings { Button("Status Bar Settings…", action: settings) }
    }

    private func toggle(_ kind: StatusItem.Kind) -> some View {
        Toggle(kind.title, isOn: Binding(get: { chosen.contains(kind) }, set: { choose(kind, $0) }))
    }
}

/// A small symbol close to its text, and text that never wraps or shrinks out of the row. The last
/// thing the bar can do in a narrow window is to shorten the one fact left, in its middle.
private struct StatusLabel: LabelStyle {
    var shortens = false

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small).accessibilityHidden(true)
            if shortens {
                configuration.title.truncationMode(.middle)
            } else {
                configuration.title.fixedSize()
            }
        }
    }
}

/// Asks before a running chat is closed.
struct CloseConfirmation: ViewModifier {
    let state: PickerState

    func body(content: Content) -> some View {
        // An update that is still running is asked about in its own words.
        let updating = state.closeRequest.flatMap { id in state.terminals.chats.first { $0.id == id } }?.mode == .update
        return content.alert(updating ? "Stop this update?" : "End this chat?", isPresented: Binding(
            get: { state.closeRequest != nil && state.screen == .projects },
            set: { if !$0 { state.cancelClose() } }), presenting: state.closeRequest) { id in
            // The button names the chat it was shown for, as the question before an unload does.
            Button(updating ? "Stop Update" : "End Chat", role: .destructive) { state.confirmClose(id) }
            Button("Cancel", role: .cancel) { state.cancelClose() }
        } message: { id in
            let harness = state.terminals.chats.first { $0.id == id }?.harness ?? Harness.named(Harness.standard)
            Text(updating ? "\(harness.name)'s update stops now. What it has changed so far stays as it is."
                 : harness.keepsTranscripts
                 ? "\(harness.name) stops now. The conversation is saved, and you can resume it later from the project's recent chats."
                 : "\(harness.name) stops now. What it has saved of the conversation stays with it.")
        }
    }
}

/// Asks before a harness's own update command is run. The command is shown as it will be typed.
struct UpdateConfirmation: ViewModifier {
    let state: PickerState

    func body(content: Content) -> some View {
        content.alert(state.updateRequest.map { "Update \($0.name)?" } ?? "Update?", isPresented: Binding(
            get: { state.updateRequest != nil && state.screen == .projects },
            set: { if !$0 { state.cancelUpdate() } }), presenting: state.updateRequest) { _ in
            Button("Update") { state.confirmUpdate() }.keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) { state.cancelUpdate() }
        } message: { harness in
            let command = harness.update.joined(separator: " ")
            let versions = state.upgrade.flatMap { $0.harness.id == harness.id ? "You have \($0.installed), and \($0.newest) is the newest. " : nil } ?? ""
            Text(versions + "This runs “\(command)” in this window, where you can follow it. "
                 + "It updates \(harness.name) for your whole account, and chats that are running keep the version they started with.")
        }
    }
}

/// Says how a harness that is not installed is installed. The command is oMLX's own hint, shown to
/// be read and copied: the launcher runs none of it.
struct InstallNote: ViewModifier {
    let state: PickerState

    func body(content: Content) -> some View {
        content.alert(state.installRequest.map { "\($0.name) is not installed" } ?? "Not installed", isPresented: Binding(
            get: { state.installRequest != nil && state.screen == .projects },
            set: { if !$0 { state.dismissInstall() } }), presenting: state.installRequest) { harness in
            if !harness.install.isEmpty {
                Button("Copy Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(harness.install, forType: .string)
                    state.dismissInstall()
                }
            }
            Button("OK", role: .cancel) { state.dismissInstall() }
        } message: { harness in
            Text(harness.install.isEmpty
                 ? "\(state.engine.name) does not find it. Install it, then choose it here again."
                 : "\(state.engine.name) does not find it. To install it, run this in Terminal, then choose it here again:\n\n\(harness.install)")
        }
    }
}
