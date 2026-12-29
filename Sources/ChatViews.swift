import SwiftUI
import AppKit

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

/// The bar under a chat whose program has ended. The terminal above it keeps what was printed. The Chat view has none:
/// its conversation says how the program ended, with what to do (see ChatProblems.swift).
struct ChatEndBar: View {
    /// Whether the chat shows the bar.
    static func shown(_ chat: OpenChat) -> Bool { chat.over && chat.conversation == nil && chat.moving == nil }

    let state: PickerState
    let chat: OpenChat

    var body: some View {
        HStack(spacing: 8) {
            Label(chat.outcome, systemImage: chat.dormant ? "clock.arrow.circlepath"
                  : chat.phase == .ended(0) ? "checkmark.circle" : "xmark.octagon.fill")
                .foregroundStyle(.secondary).lineLimit(1)
                .accessibilityLabel(chat.outcome)
            Spacer(minLength: 12)
            endActions
        }
        .controlSize(.large)
    }

    @ViewBuilder private var endActions: some View {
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
                .help(state.resumes(chat) ? "Go on with this conversation in \(harness), here"
                      : state.newestIsOwn(chat) ? "Continue the last \(harness) chat of \(chat.name), here"
                      : "Choose the conversation to go on with, here")
        }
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
                         full: hub.expanded.contains(chat.id) && connections.covers[chat.id] == nil, dragged: { state.paneDrag = $0 }) {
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
    /// A click on an agent's row in the chat's frame shows what the agent does, beside the chat. The row in view is marked.
    private var agentLinks: AgentLinks? {
        guard AgentRecords.harnesses.contains(chat.tool) else { return nil }
        let hub = browsers ?? state.browsers, connections = network ?? state.network, desk = state.agentDesk
        let shown = connections.covers[chat.id] == .agents ? desk.chosen[chat.id] : nil
        return AgentLinks(shown: shown) { [chat] agent in
            desk.chosen[chat.id] = agent.id
            SidePane(chat: chat.id, network: connections, browsers: hub, agents: true).show(.agents)
        }
    }
    /// Set aside under an expanded browser, the terminal is not where the keyboard goes: the page is. Nil: the terminal.
    private var elsewhere: (@MainActor () -> Void)? {
        let hub = browsers ?? state.browsers, id = chat.id
        guard hub.policy.enabled, hub.shown.contains(id), hub.expanded.contains(id), (network ?? state.network).covers[id] == nil else { return nil }
        return { hub.focusPage(id) }
    }
    /// Whether the terminal side shows a bar for the person under the terminal.
    static func asks(_ state: PickerState, _ chat: OpenChat) -> Bool {
        state.startWarnings[chat.id]?.isEmpty == false || (chat.running && chat.trouble != nil) || chat.stuck != nil
            || chat.conversation == nil && !state.unkeptNotice(chat).isEmpty || says(state, chat)
    }
    /// Whether there is a line or a way on right under the chat.
    private static func says(_ state: PickerState, _ chat: OpenChat) -> Bool {
        ChatEndBar.shown(chat) || !state.notice.isEmpty || chat.conversation?.refusal != nil
    }

    /// The terminal and the bars under it. The browser's pane does not reach under them.
    private var terminal: some View {
        let terminals = state.terminals
        return VStack(spacing: 0) {
            if let found = state.startWarnings[chat.id], let first = found.first {
                ClaudeOverrideBar(state: state, chat: chat, item: first, more: found.count - 1)
                Divider()
            }
            // In the Chat view the card at the end of the conversation says it, with the ways on (`ChatProblemCard`).
            if chat.running, chat.conversation == nil, let trouble = chat.trouble {
                ChatStopBar(state: state, chat: chat, trouble: trouble)
                Divider()
            } else if let stuck = StuckBar.finding(chat) {
                StuckBar(state: state, chat: chat, finding: stuck)
                Divider()
            }
            // Beside any of those: it says what is not so. In the Chat view it stands over the composer.
            if chat.conversation == nil, case let strays = state.unkeptNotice(chat), !strays.isEmpty {
                UnkeptNotice(state: state, chat: chat, strays: strays).environment(\.chatDocked, true)
                Divider()
            }
            if let conversation = chat.conversation {
                // In Chat mode the conversation takes the terminal's place. A chat from last time whose turns only its
                // program says begins it once shown (see `OpenChat.wakeInChat`).
                // A column of its own for each conversation: one shown in another's place does not begin scrolled to
                // where that one was, past its own end with nothing in view (QA round 3, M10).
                ChatConversationView(state: state, chat: chat, conversation: conversation)
                    .environment(\.agentLinks, agentLinks)
                    .id(ObjectIdentifier(conversation))
                    .task(id: conversation.asleep) { if conversation.asleep { chat.wakeInChat() } }
            } else if chat.moving == .terminal {
                ChatMovingView(theme: terminals.theme)
            } else if let standIn { standIn } else {
                TerminalHost(terminals: terminals, chat: chat, view: chat.view, theme: terminals.theme,
                             focusRequests: terminals.focusRequests, elsewhere: elsewhere)
            }
            if Self.says(state, chat) {
                Divider()
                VStack(spacing: 10) {
                    Feedback(state: state, refusal: chat.conversation?.refusal)
                    if ChatEndBar.shown(chat) { ChatEndBar(state: state, chat: chat) }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
            ChatStatusLine(state: state, chat: chat)
        }
    }
}

/// In the terminal's place while the chat goes there from the Chat view and its program is being ended. A move that
/// takes no time says nothing.
struct ChatMovingView: View {
    let theme: TerminalTheme
    @State private var late = false

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Moving to the terminal…").foregroundStyle(.secondary)
        }
        .opacity(late ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: TerminalTheme.color(theme.background)))
        .accessibilityElement(children: .combine)
        .task {
            try? await Task.sleep(for: .milliseconds(250))
            late = true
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
                // Beside an open pane the buttons can be wider than the chat: then in two rows.
                ViewThatFits(in: .horizontal) {
                    actions(cause, others: others)
                    actions(cause, others: others, stacked: true)
                }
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
                .font(.caption).foregroundStyle(ChatInk.secondary).lineLimit(2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(trouble.headline + ": " + trouble.line)
    }
    private func actions(_ cause: TurnError.Cause, others: [String], stacked: Bool = false) -> some View {
        // A lost connection is the server's, not the conversation's or the model's: only the engine coming back helps.
        let helps = cause != .connection
        return Group {
            if stacked {
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 8) { lighter(helps, others: others) }
                    HStack(spacing: 8) { onward(helps, cause) }
                }
            } else {
                HStack(spacing: 8) { lighter(helps, others: others); onward(helps, cause) }
            }
        }
        .fixedSize()
    }
    /// What makes room for the model: a shorter conversation, other models' memory.
    @ViewBuilder private func lighter(_ helps: Bool, others: [String]) -> some View {
        if helps && chat.compacts {
            Button("Compact") { state.compact(chat) }
                .help("Types \(chat.harness.compact) into the chat, which has \(chat.harness.name) summarize the conversation so far. Press Return to send it.")
        }
        if !others.isEmpty {
            Button("Unload Other Models…") { state.requestUnloadOthers(chat) }
                .help("Unloads \(Phrase.list(others)) to free memory. This chat's model stays loaded.")
        }
    }
    /// Another model, or a look into the engine.
    @ViewBuilder private func onward(_ helps: Bool, _ cause: TurnError.Cause) -> some View {
        if helps && state.resumesElsewhere(chat) {
            Button("Resume with Another Model…") { state.resumeElsewhere(chat) }
                .help("Choose a model, then go on with this conversation, here. \(chat.harness.name) stops and starts again.")
        }
        if Self.offersCheck(cause) {
            CheckSetupButton(state: state, chat: chat)
        }
    }
    /// Whether the stop is the engine's, which Check Setup looks into: its server, its connection or its memory.
    static func offersCheck(_ cause: TurnError.Cause) -> Bool {
        switch cause {
        case .memory, .connection, .server: true
        }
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
        case .connection: return "Send the prompt again once it runs."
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

    /// What the bar says after its lead, which has the model. In the Chat view the composer names the effort, on the button that
    /// chooses it (`EffortChoices.said`).
    static func said(_ items: [StatusItem], composer: Bool) -> [StatusItem] { items.filter { $0.kind != .model && !(composer && $0.kind == .effort) } }

    var body: some View {
        let items = state.status(of: chat)
        // The engine's item leads the bar even with nothing after it, as for a chat without a model before the Mac's load is known.
        if state.statusBar(under: chat) {
            // The engine and the model lead the bar, as one pop-up (`EngineStatusMenu`): the model is not said again after it.
            let model = items.first { $0.kind == .model }
            VStack(spacing: 0) {
                Divider()
                ChatStatusBar(items: Self.said(items, composer: chat.conversation != nil), lead: { AnyView(EngineStatusMenu(state: state, chat: chat, model: model, says: chat.conversation == nil, shortens: $0)) },
                              chosen: state.statusItems, choose: state.setStatusItem,
                              remark: { $0.remark(on: chat.engine ?? state.engine, terminal: chat.conversation == nil) },
                              hide: { state.setStatusBar(false) }, settings: { state.openSettings(pane: .statusBar) },
                              context: { state.contextPanel(chat) }, opened: { state.openedContext(chat, $0) },
                              actions: ContextActions(compact: { state.compactContext(chat) }, mcp: { state.openMCPSettings(chat) },
                                                      memory: { state.openMemoryFile(chat) }))
            }
        }
    }
}

/// One line under a running chat: the model that answers, its effort, the context in use, speed and
/// memory, and the Mac's processors, graphics processor and memory, as many as are chosen. A window
/// too narrow for all of it leaves out the least telling first (see `StatusItem.Kind.rank`), then shortens the model's
/// name in its middle, then says the context in its short form, "8K" for "8K of 128K", and at the last keeps only what
/// leads the bar. A number is never cut. Its own menu chooses what it shows. The context's figure has a small bar
/// after it, and opens what fills the context (`ContextPopover`) where the chat says.
struct ChatStatusBar: View {
    let items: [StatusItem]
    /// What comes first, before the facts, told whether the bar is at its narrowest. Under a chat: the engine and the model.
    var lead: ((_ shortens: Bool) -> AnyView)? = nil
    /// What is chosen, for the checkmarks in the menu.
    var chosen = StatusItem.Kind.standard
    var choose: (StatusItem.Kind, Bool) -> Void = { _, _ in }
    /// What the menu says of a fact that the chat's engine doesn't tell.
    var remark: (StatusItem.Kind) -> String? = { _ in nil }
    var hide: () -> Void = {}
    var settings: () -> Void = {}
    /// What the context popover shows, asked for while it is open. Nil: the context's figure opens nothing.
    var context: (() -> ContextPanel)?
    /// The popover opened, or closed: what fills the context of a chat in its terminal is read only while somebody looks.
    var opened: (Bool) -> Void = { _ in }
    var actions = ContextActions()
    @State private var contextOpen = false
    @Environment(\.contextStandIn) private var standIn

    /// One way the bar can be laid out. `layouts` lists them from the widest to the narrowest.
    struct Layout: Hashable {
        /// How many facts it keeps: the most telling (see `StatusItem.fitting`).
        var count: Int
        /// A name, the model's, is shortened in its middle, and a figure stands without its word. A number is never cut.
        var tight = false
        /// A fact with a short form says it: the context as "8K", without the window it counts against.
        var short = false
        /// A figure that has more words after it stands without them: the model's memory without how much is on the processor.
        var brief = false
    }
    /// Every fact, then one fewer at a time down to the most telling; then that one with the model's name shortened,
    /// then in its short form; and, where something leads the bar, that alone. `brief`: a figure has words after it, which go
    /// before a fact does.
    static func layouts(_ count: Int, lead: Bool, brief: Bool = false) -> [Layout] {
        var all = (1 ... max(1, count)).reversed().flatMap { brief ? [Layout(count: $0), Layout(count: $0, brief: true)] : [Layout(count: $0)] }
        all += [Layout(count: 1, tight: true), Layout(count: 1, tight: true, short: true)]
        if lead { all.append(Layout(count: 0, tight: true, short: true)) }
        return all
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Self.layouts(items.count, lead: lead != nil, brief: items.contains { $0.brief != nil }), id: \.self) { layout in
                let shown = StatusItem.fitting(items, count: layout.count)
                HStack(spacing: 16) {
                    if let lead { lead(layout.tight) }
                    ForEach(shown.filter { !$0.kind.load }) { fact($0, layout) }
                    // The Mac's own facts keep to the far end, the same under every chat, as the bar's menu parts them.
                    Spacer(minLength: 0)
                    ForEach(shown.filter(\.kind.load)) { fact($0, layout) }
                }
            }
        }
        .font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
        .padding(.horizontal, 12).frame(height: 26)
        // The popover hangs from the figure that is shown, whichever of the bar's widths fits.
        .overlayPreferenceValue(ContextAnchorKey.self) { anchor in
            if let anchor, let context {
                GeometryReader { proxy in
                    let rect = proxy[anchor]
                    Color.clear.frame(width: rect.width, height: rect.height)
                        .overlay(alignment: .bottom) {
                            if let standIn, standIn.card {
                                ContextPopoverCard(panel: context(), open: standIn.open).offset(y: -(rect.height + 3))
                            }
                        }
                        .panel(isPresented: $contextOpen, arrowEdge: .top) {
                            ContextPopover(panel: context(), actions: actions) { contextOpen = false }
                        }
                        .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .onChange(of: contextOpen) { _, open in opened(open) }
        .onDisappear { if contextOpen { opened(false) } }
        // The whole width answers a right click, also where no fact is.
        .contentShape(Rectangle())
        .contextMenu { StatusBarMenu(chosen: chosen, choose: choose, remark: remark, hide: hide, settings: settings) }
        .accessibilityElement(children: .contain).accessibilityLabel("Chat status")
    }

    @ViewBuilder private func fact(_ item: StatusItem, _ layout: Layout) -> some View {
        if item.kind == .context {
            contextItem(item, layout)
        } else {
            Label(item.said(tight: layout.tight, short: layout.short, brief: layout.brief), systemImage: item.symbol)
                .labelStyle(StatusLabel(marked: item.marked, shortens: layout.tight && item.kind == .model))
                .foregroundStyle(Self.style(item))
                .help(item.help)
                .accessibilityLabel(item.help + ": " + item.text)
        }
    }

    /// The context's figure: a button that opens the popover, once there is a count to show in it.
    @ViewBuilder private func contextItem(_ item: StatusItem, _ layout: Layout) -> some View {
        let presses = context != nil && item.counted
        let label = ContextStatusLabel(item: item, open: contextOpen || standIn != nil, presses: presses, tight: layout.tight, short: layout.short)
            .foregroundStyle(Self.style(item))
            .accessibilityLabel(item.help + ": " + item.text)
        if presses {
            Button { contextOpen.toggle() } label: { label }
                .buttonStyle(.plain)
                .help(item.help + ". Click to see what fills it")
                .accessibilityHint("Shows what fills the context")
                .anchorPreference(key: ContextAnchorKey.self, value: .bounds) { $0 }
        } else {
            label.help(item.help)
        }
    }

    /// A number of this moment stands out from those that are looked up now and then, and memory that
    /// macOS runs short of stands out more.
    static func style(_ item: StatusItem) -> AnyShapeStyle {
        switch item.pressure {
        case .warning: AnyShapeStyle(ChatInk.warning)
        case .critical: AnyShapeStyle(ChatInk.critical)
        case .normal: item.live ? AnyShapeStyle(HierarchicalShapeStyle.primary) : AnyShapeStyle(ChatInk.secondary)
        }
    }
}

/// Which facts the status bar shows, each with a checkmark: the bar's own menu.
struct StatusBarMenu: View {
    let chosen: [StatusItem.Kind]
    let choose: (StatusItem.Kind, Bool) -> Void
    /// A second line for a fact that the chat's engine doesn't tell. Its switch works all the same: another chat may have another engine.
    var remark: (StatusItem.Kind) -> String? = { _ in nil }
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
        MenuSwitch(title: kind.title, note: remark(kind), on: Binding(get: { chosen.contains(kind) }, set: { choose(kind, $0) }))
    }
}

/// A small symbol close to its text, and text that never wraps or shrinks out of the row. The last
/// thing the bar can do in a narrow window is to shorten the one fact left, in its middle.
private struct StatusLabel: LabelStyle {
    /// Whether the symbol is drawn (see `StatusItem.marked`).
    var marked = true
    /// A name may be shortened in its middle. A number is not: the bar leaves it out instead.
    var shortens = false

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            if marked { configuration.icon.imageScale(.small).accessibilityHidden(true) }
            if shortens {
                configuration.title.truncationMode(.middle)
            } else {
                configuration.title.fixedSize()
            }
        }
    }
}

/// Asks before a running chat is closed, and before one that holds something that wasn't sent.
struct CloseConfirmation: ViewModifier {
    let state: PickerState

    func body(content: Content) -> some View {
        // An update that is still running is asked about in its own words.
        let asked = state.closeRequest.flatMap { id in state.terminals.chats.first { $0.id == id } }, updating = asked?.mode == .update, over = asked?.over == true
        return content.alert(updating ? "Stop this update?" : over ? "Close this chat?" : "End this chat?", isPresented: Binding(
            get: { state.closeRequest != nil && state.screen == .projects },
            set: { if !$0 { state.cancelClose() } }), presenting: state.closeRequest) { id in
            // The button names the chat it was shown for, as the question before an unload does.
            Button(updating ? "Stop Update" : over ? "Close Chat" : "End Chat", role: .destructive) { state.confirmClose(id) }
            Button("Cancel", role: .cancel) { state.cancelClose() }
        } message: { id in
            let chat = state.terminals.chats.first { $0.id == id }, harness = chat?.harness ?? Harness.named(Harness.standard)
            Text(updating ? "\(harness.name)'s update stops now. What it has changed so far stays as it is."
                 : Self.words(harness, folder: chat?.folder ?? "", over: over, unsent: chat?.holdsUnsent == true))
        }
    }
    static let unsent = "What you wrote here and didn't send is discarded."
    static func words(_ harness: Harness, folder: String, over: Bool, unsent: Bool) -> String {
        over ? Self.unsent : words(harness, folder: folder) + (unsent ? " " + Self.unsent : "")
    }
    static func words(_ harness: Harness, folder: String) -> String {
        guard harness.keepsTranscripts else { return "\(harness.name) stops now. What it has saved of the conversation stays with it." }
        return "\(harness.name) stops now. The conversation is saved, and you can resume it later from "
            + (LooseChats.is(folder) ? "Chats in the sidebar." : "the project's recent chats.")
    }
}

/// Asks before a chat moves to its terminal, or back, while a reply is being written.
struct MoveConfirmation: ViewModifier {
    let state: PickerState

    func body(content: Content) -> some View {
        content.alert(state.moveRequest?.title ?? "Move this chat?", isPresented: Binding(
            get: { state.moveRequest != nil && state.screen == .projects },
            set: { if !$0 { state.cancelMove() } }), presenting: state.moveRequest) { request in
            if request.known {
                Button("Move When the Reply Ends") { state.confirmMove(request, now: false) }.keyboardShortcut(.defaultAction)
            }
            Button("Stop and Move", role: .destructive) { state.confirmMove(request, now: true) }
            Button("Cancel", role: .cancel) { state.cancelMove() }
        } message: { Text($0.words) }
    }
}

/// Asks before Block Internet, switched on while a chat replies, stops the reply.
struct BlockConfirmation: ViewModifier {
    let state: PickerState

    func body(content: Content) -> some View {
        content.alert(state.blockRequest?.title ?? "Block the internet?", isPresented: Binding(
            get: { state.blockRequest != nil && state.screen == .projects },
            set: { if !$0 { state.cancelBlock() } }), presenting: state.blockRequest) { request in
            if request.known {
                Button("Block When the Reply Ends") { state.confirmBlock(request, now: false) }.keyboardShortcut(.defaultAction)
            }
            Button("Stop and Block", role: .destructive) { state.confirmBlock(request, now: true) }
            Button("Cancel", role: .cancel) { state.cancelBlock() }
        } message: { Text($0.words) }
    }
}

/// Asks before a harness's gateway is stopped, so that a chat of it can start without the internet.
struct GatewayConfirmation: ViewModifier {
    let state: PickerState

    func body(content: Content) -> some View {
        content.alert(state.gatewayRequest?.title ?? "Stop the gateway?", isPresented: Binding(
            get: { state.gatewayRequest != nil && state.screen == .projects },
            set: { if !$0 { state.gatewayRequest = nil } }), presenting: state.gatewayRequest) { request in
            Button("Stop Gateway") { state.stopGateway(request) }.keyboardShortcut(.defaultAction)
            Button("Not Now", role: .cancel) { state.gatewayRequest = nil }
        } message: { Text($0.words) }
    }
}

/// Asks whether Block Internet was on in a chat that an older version left, before its program starts.
struct OlderConfirmation: ViewModifier {
    let state: PickerState

    func body(content: Content) -> some View {
        content.alert("Was Block Internet on in this chat?", isPresented: Binding(
            get: { state.olderRequest != nil && state.screen == .projects },
            set: { if !$0 { state.olderRequest = nil } }), presenting: state.olderRequest) { request in
            Button("Block") { state.confirmOlder(request, blocked: true) }.keyboardShortcut(.defaultAction)
            Button("Leave Open") { state.confirmOlder(request, blocked: false) }
            Button("Cancel", role: .cancel) { state.cancelOlder() }
        } message: { Text($0.words) }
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
            Text(HarnessChecked.question(harness, upgrade: state.upgrade))
        }
    }
}

/// Says how a harness that is not installed is installed. The command is oMLX's own hint, shown to
/// be read and copied: the launcher runs none of it.
struct InstallNote: ViewModifier {
    let state: PickerState
    /// The window it hangs on: the main one, or the First Steps.
    var asker = Asker.main
    private var asks: Bool { state.installRequest != nil && (asker == .steps ? state.installAsker == .steps : state.installAsker != .steps && state.screen == .projects) }

    func body(content: Content) -> some View {
        let engine = (asker == .steps ? state.steps.engine : state.engine).name
        content.alert(state.installRequest.map { "\($0.name) is not installed" } ?? "Not installed", isPresented: Binding(
            get: { asks },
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
                 ? "\(engine) does not find it. Install it, then choose it here again."
                 : "\(engine) does not find it. To install it, run this in the Terminal app, then choose it here again:\n\n\(harness.install)"
                   + (harness.install.hasPrefix("npm ") ? "\n\nnpm comes with Node.js, from nodejs.org."
                      : harness.install.hasPrefix("uv ") ? "\n\nuv is from docs.astral.sh/uv." : ""))
        }
    }
}
