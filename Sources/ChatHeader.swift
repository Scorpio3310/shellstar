import SwiftUI
import AppKit

/// What the window says about the engine and the model of the shown chat, worked out in one place for the places that
/// say it: the status bar's first item (`EngineStatusMenu`), which says it always, and the capsule in the toolbar
/// (`EngineCapsule`), which shows only while the engine is not ready and offers Start or Reload. What the bar says of the
/// chat itself is in HeaderBar.swift.
enum ChatHeader {
    /// What the engine's item and the capsule say, worked out apart from the views so that the checks can read it.
    struct Facts: Equatable {
        enum Engine: Equatable {
            /// It answers: a green dot and its name.
            case running
            /// It starts, or the window is asking it: a spinner and its name.
            case waiting
            /// It is stopped, not installed, not answering or cannot be used: an orange dot and what is wrong.
            case trouble
            /// Nothing has asked it: a grey dot and its name. Only for another engine than the window's (`init(_:of:)`).
            case unknown
        }
        enum Action: Equatable { case start, reload }

        /// The shown chat's harness, by its full name. Nil with no chat shown.
        var harness: String?
        /// The shown chat's model. Nil with no chat shown, and for a chat without one.
        var model: String?
        var engine: Engine
        /// What is said beside the engine's dot or spinner.
        var words: String
        /// What is wrong alone, without the engine's name, for a bar that has no room for `words`.
        var short: String
        /// The capsule's button: Start where the app can start the engine, else Reload.
        var action: Action?
        /// The engine's name.
        var name: String
        /// What the lone status item said, which the engine's part keeps for VoiceOver and its tooltip.
        var status: String
        var help: String

        init(harness: String?, model: String?, engine name: String, startable: Bool, catalog: Catalog, starting: Bool,
             unresponsive: Bool, absent: Bool, status: String, doubted: Bool = false) {
            self.harness = harness
            self.model = model.flatMap { $0.isEmpty ? nil : $0 }
            self.name = name
            self.status = status
            // One that did not answer a chat is asked again: it is not called running until it has answered.
            let waiting = starting || [.checking, .loading].contains(catalog.state) || doubted && catalog.state == .ready && !unresponsive
            if waiting {
                (engine, words, short) = (.waiting, name, starting ? "Starting…" : name)
            } else if catalog.state == .ready && !unresponsive {
                (engine, words, short) = (.running, name, name)
            } else if unresponsive || catalog.state == .timeout {
                (engine, words, short) = (.trouble, "\(name) not answering", "Not answering")
            } else if catalog.state == .offline {
                // "Stopped" is for what the app can start again. A server it does not start is only offline.
                (engine, words) = (.trouble, absent ? "\(name) not installed" : startable ? "\(name) stopped" : "\(name) offline")
                short = absent ? "Not installed" : startable ? "Stopped" : "Offline"
            } else {
                // A key, an address or the models: the words of the status, which say what to look at.
                (engine, words) = (.trouble, status)
                short = switch catalog.state {
                case .auth: "Check key"
                case .empty: "No chat model"
                case .localOnly: "Check address"
                default: "Check settings"
                }
            }
            // There is nothing to start while the engine is not installed, or not one the app starts. Reload looks again.
            if !waiting && catalog.state == .offline && !absent && startable {
                action = .start
            } else if !waiting && catalog.state != .ready {
                action = .reload
            }
            help = unresponsive ? "\(name) has not answered for a while. It may be busy with a long prompt." : catalog.message
        }

        @MainActor init(_ state: PickerState) {
            let chat = state.terminals.shown
            self.init(harness: chat?.harness.name, model: chat?.model, engine: state.engine.name, startable: state.engine.has(.start),
                      catalog: state.catalog, starting: state.starting, unresponsive: state.unresponsive, absent: state.absent,
                      status: state.status, doubted: state.doubted)
        }

        /// The same for the engine that `chat` runs on, which may be another one than the window's: a chat stays on its engine
        /// when its project takes another. How that one is, the watch over the engines of running chats says.
        @MainActor init(_ state: PickerState, of chat: OpenChat) {
            guard let other = state.otherEngine(of: chat) else { self.init(state); return }
            let found = state.enginesFound[other.identity], starting = state.startingElsewhere.contains(other.identity)
            let catalog = Catalog(state: found ?? .checking, engine: other.name)
            self.init(harness: chat.harness.name, model: chat.model, engine: other.name, startable: other.has(.start), catalog: catalog,
                      starting: starting, unresponsive: false, absent: found == .offline && !state.present(other),
                      status: starting ? "Starting…" : catalog.message)
            if found == nil, !starting {
                (engine, status) = (.unknown, "Not asked yet")
                help = "\(name) has not been asked yet whether it answers"
            }
        }
    }

    /// The window's subtitle: where the shown chat works, as the line under its name says it (`HeaderLine`). The bar draws
    /// that line itself, with its name, so the system's title and subtitle are not drawn over a chat; macOS and VoiceOver
    /// have them. Without a chat the system draws them, and the subtitle says of the selected project where its folder is,
    /// its branch and what is uncommitted there.
    @MainActor static func subtitle(_ state: PickerState) -> String {
        guard let chat = state.terminals.shown else {
            guard let project = state.selected else { return "" }
            if LooseChats.is(project.path) { return "Chats without a project" }
            guard state.available(project.path) else { return "The folder isn’t there" }
            // Its branch and its changes stand under the field, where the chat's place is chosen.
            return shortened(project.path)
        }
        return state.headerLine(chat).words
    }

    #if TESTING
    /// The pictures are drawn in a window that is never key, where a prominent button is grey. With this they show the
    /// button as a window in use has it.
    nonisolated(unsafe) static var drawnActive = false
    #endif
}

extension PickerState {
    /// The model a chat runs on as the status bar names it: the one that gave the newest reply, else the one it started with.
    func model(of chat: OpenChat) -> String {
        let facts = chat.conversation?.facts ?? chatFacts[chat.id], said = facts?.model ?? ""
        return StatusItem.model(launched: chat.model, facts: facts, catalog: catalog(of: chat))?.id ?? (said.isEmpty ? chat.model : said)
    }
}

/// In the middle of the toolbar while the engine is not ready, as Xcode's activity view says a build failed: an orange dot,
/// what is wrong, and Start or Reload at its end. A spinner while the engine starts after Start. While the engine runs the
/// toolbar has no capsule: the status bar's first item says what the chat runs on.
struct EngineCapsule: View {
    let state: PickerState
    /// The most it may take of the bar over a chat (`HeaderPlan`). With less than all of its words take, it says only what is
    /// wrong (`ChatHeader.Facts.short`), and never a part of a word; the tooltip and VoiceOver have the engine's name. Nil: as
    /// much as it takes.
    var most: CGFloat?
    /// Reload was pressed and the engine is being asked again: a spinner for the dot, and the button says so until the
    /// answer is in, and a moment longer, so that an answer that comes at once is seen to have been asked for.
    @State private var checking = false
    /// How long "Checking…" stays after the answer.
    static let linger = Duration.milliseconds(600)

    /// Whether the toolbar has the capsule: while the engine is in trouble, and while it starts once asked to.
    static func shown(_ facts: ChatHeader.Facts, starting: Bool) -> Bool {
        facts.engine == .trouble || (facts.engine == .waiting && starting)
    }
    /// What it takes of the bar, for `HeaderPlan`, and the least it can do with.
    static func width(_ facts: ChatHeader.Facts) -> CGFloat {
        around(facts) + HeaderText.width(facts.words, NSFont.preferredFont(forTextStyle: .callout))
    }
    static func least(_ facts: ChatHeader.Facts) -> CGFloat {
        min(width(facts), around(facts, cut: true) + HeaderText.width(facts.short, NSFont.preferredFont(forTextStyle: .callout)))
    }
    /// Its dot, its button at the widest that one gets, and the space between. `cut`: with the short words the button stays
    /// Reload while the engine is asked again, and the spinner alone says so.
    private static func around(_ facts: ChatHeader.Facts, cut: Bool = false) -> CGFloat {
        let font = NSFont.preferredFont(forTextStyle: .callout), bold = NSFont.systemFont(ofSize: font.pointSize, weight: .semibold)
        let button: CGFloat = switch facts.action {
        case .start: HeaderText.width("Start", bold) + 18 + 8
        case .reload: HeaderText.width(cut ? "Reload" : "Checking…", bold) + 18 + 8
        case nil: 0
        }
        return 12 + 16 + 5 + button + (facts.action == nil ? 12 : 8)
    }

    var body: some View {
        let facts = ChatHeader.Facts(state), cut = most.map { $0 < Self.width(facts) } ?? false
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                EngineDot(engine: checking ? .waiting : facts.engine)
                // In label colours, legible on the glass in either appearance: the dot says that something is wrong,
                // and the words say what.
                Text(cut ? facts.short : facts.words).lineLimit(1).fixedSize()
                    .foregroundStyle(facts.engine == .trouble ? .primary : .secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel("\(facts.name) status")
            .accessibilityValue(facts.status)
            .help(cut && facts.help != facts.words ? "\(facts.words). \(facts.help)" : facts.help)
            switch facts.action {
            case .start:
                Button("Start") { state.startServer() }
                    .buttonStyle(CapsuleButtonStyle())
                    .accessibilityLabel("Start \(facts.name)")
                    .help("Start \(facts.name)")
            case .reload:
                Button(checking && !cut ? "Checking…" : "Reload") {
                    checking = true
                    state.perform(.reload)
                    Task {
                        // Waits for the answer that Reload asked for, already on its way.
                        await state.refresh()
                        try? await Task.sleep(for: Self.linger)
                        checking = false
                    }
                }
                .buttonStyle(CapsuleButtonStyle())
                .disabled(checking)
                .accessibilityLabel(checking ? "Checking…" : "Reload")
                .help(checking ? "Asking \(facts.name) again…" : "Reload (⌘R)")
            case nil:
                EmptyView()
            }
        }
        .font(.callout)
        // A button at the end sits as far in from the capsule's edge as from its top and bottom.
        .padding(.leading, 12).padding(.trailing, facts.action == nil ? 12 : 8)
        .fixedSize()
        .background(ToolbarMarker(kind: .engine)).firstClick()
    }
}

/// The engine's dot: green while it runs, orange while something is wrong, grey while nothing is known of it, and a
/// spinner while it starts or is asked.
struct EngineDot: View {
    let engine: ChatHeader.Facts.Engine
    var small = false

    var body: some View {
        if engine == .waiting {
            ProgressView().controlSize(small ? .mini : .small)
        } else {
            Image(systemName: "circle.fill")
                .font(.caption2).imageScale(.small)
                .foregroundStyle(engine == .running ? AnyShapeStyle(.green) : engine == .unknown ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.orange))
                .accessibilityHidden(true)
        }
    }
}

/// The status bar's first item: the engine with its dot, and the chat's model, as one pop-up. Its menu says how the
/// engine is and offers what can be done about it here: Start, Reload, going on with another model where the chat
/// offers that, Check Setup and the engine's settings. The engine is the chat's, also where the window's is another one.
/// Another engine and the model for the next message are the composer's to choose, in a panel that opens from here as well.
/// A project's own are changed on its page.
struct EngineStatusMenu: View {
    let state: PickerState
    let chat: OpenChat
    /// The status bar's model, said after the engine. Nil: the bar is set not to show the model.
    let model: StatusItem?
    /// Whether the item says the model beside the engine, as under a terminal. In the Chat view the composer has it, two
    /// lines above, and the item says the engine alone.
    var says = true
    /// The last width the bar tries: the model's name is shortened in its middle.
    var shortens = false

    var body: some View {
        let facts = ChatHeader.Facts(state, of: chat)
        let model = facts.engine == .trouble ? nil : self.model
        Menu {
            Section(facts.name) {
                Text(Self.state(facts))
                if facts.action == .start { Button("Start \(facts.name)") { state.startServer(of: chat) } }
                Button("Reload") { state.reload(of: chat) }
            }
            if let model {
                Section("Model") {
                    Text(model.text)
                    if state.resumesElsewhere(chat) {
                        Button("Resume with Another Model…") { state.resumeElsewhere(chat) }
                    }
                }
            }
            Divider()
            if chat.conversation != nil {
                Button("Change Engine or Model…") { Self.change(state, chat) }
            }
            Button(CheckSetupWindow.menuTitle) { state.checkSetup(of: chat) }
            Button("Engine Settings…") { state.openSettings(pane: .engine) }
        } label: {
            HStack(spacing: 5) {
                EngineDot(engine: facts.engine, small: true)
                Text(facts.words).fontWeight(.medium)
                    .foregroundStyle(facts.engine == .trouble ? AnyShapeStyle(ChatInk.warning) : AnyShapeStyle(ChatInk.secondary))
                    .fixedSize()
                if says, let model {
                    Text("·").foregroundStyle(.tertiary)
                    // At the bar's narrowest the model's name keeps 120 points at most, shortened in its middle.
                    if shortens {
                        Text(model.text).truncationMode(.middle).frame(maxWidth: 120, alignment: .leading)
                    } else {
                        Text(model.text)
                    }
                }
                Image(systemName: "chevron.up.chevron.down").imageScale(.small).font(.caption2.weight(.semibold))
            }
            .foregroundStyle(ChatInk.secondary)
            .contentShape(Rectangle())
            // One element for VoiceOver, not one for each word.
            .accessibilityElement(children: .ignore)
            .accessibilityValue([facts.words, says ? model?.text : nil].compactMap { $0 }.joined(separator: ", "))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .help([.trouble, .unknown].contains(facts.engine) ? facts.help : model.map { "\(facts.name) runs \($0.text). \($0.help)" } ?? "\(facts.name) is running")
    }

    /// The engine is changed where the model is: in the panel of the chat's composer.
    static func change(_ state: PickerState, _ chat: OpenChat) {
        state.show(chat, focus: false)
        chat.conversation?.panels.open = .model
    }
    /// The first line of the menu: how the engine is.
    static func state(_ facts: ChatHeader.Facts) -> String {
        switch facts.engine {
        case .running: "Running"
        case .waiting: facts.status.isEmpty ? "Starting…" : facts.status
        case .trouble: facts.words
        case .unknown: facts.status
        }
    }
}

/// A small prominent button inside the capsule. The toolbar draws a button of the system's styles as one of its own, as
/// plain words, so this one draws itself as a prominent button does: the accent colour in a window in use, grey in one
/// that is not.
private struct CapsuleButtonStyle: ButtonStyle {
    @Environment(\.appearsActive) private var active
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let lit = isLit
        configuration.label
            .font(.callout.weight(.semibold))
            .lineLimit(1).fixedSize()
            .foregroundStyle(lit ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 9).frame(height: 20)
            .background {
                Capsule().fill(lit ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary))
                // Pressed, it darkens, as the system's own do.
                Capsule().fill(.black.opacity(configuration.isPressed ? (scheme == .dark ? 0.2 : 0.15) : 0))
            }
            .opacity(enabled ? 1 : 0.5)
            .contentShape(Capsule())
    }

    private var isLit: Bool {
        #if TESTING
        if ChatHeader.drawnActive { return true }
        #endif
        return active
    }
}

/// Chat | Terminal, before the side pane's signs: where the shown chat's conversation is (see
/// `ChatSurface`). Choosing the other ends the program that runs and goes on with the same conversation there. A chat that
/// cannot move says why in the line under it. Only the harnesses that have a Chat view offer it. Drawn on the toolbar's
/// glass in a capsule of its own, and read by VoiceOver as a segmented control.
struct ChatSurfacePicker: View {
    let state: PickerState
    let chat: OpenChat
    var compact = false

    /// What it takes of the bar at most, drawn in words and in symbols (`HeaderPlan`), and the clock of a move that waits.
    static let width: CGFloat = 134, compactWidth: CGFloat = 74, clock: CGFloat = 20

    static func offered(_ chat: OpenChat) -> Bool { ChatSurface.offered(chat.tool) && chat.mode != .update }

    private var choice: Binding<ChatSurface> {
        // While a move waits for the reply's end, either side takes it back.
        Binding(get: { chat.surface }, set: { state.requestMove(chat, to: $0) })
    }

    var body: some View {
        HStack(spacing: 2) {
            segment("Chat", .chat)
            segment("Terminal", .terminal)
        }
        .padding(.horizontal, 4)
        .fixedSize()
        .accessibilityRepresentation {
            // In its name, as a hint of a picker in the toolbar doesn't reach VoiceOver on macOS 26.
            Picker(chat.movesLater ? "Show the conversation as. It moves when the reply ends." : "Show the conversation as", selection: choice) {
                Text("Chat").tag(ChatSurface.chat)
                Text("Terminal").tag(ChatSurface.terminal)
            }
            .pickerStyle(.segmented)
        }
    }

    private func segment(_ title: String, _ surface: ChatSurface) -> some View {
        let chosen = chat.surface == surface, waits = chat.movesLater && !chosen
        return Button { choice.wrappedValue = surface } label: {
            HStack(spacing: 4) {
                if waits { Image(systemName: "clock").imageScale(.small).accessibilityHidden(true) }
                if compact {
                    Image(systemName: surface == .chat ? "bubble.left.and.text.bubble.right" : "apple.terminal")
                        .accessibilityLabel(title)
                } else {
                    Text(title)
                }
            }
            .modifier(BarChoice(chosen: chosen, sign: compact))
        }
        .buttonStyle(.plain)
        // View › Show in Chat View and Show in Terminal move it too, with the key said for the mode it is not in.
        .barTip(chat.movesLater ? "The chat moves when the reply ends. Press again to stay (⌘J)"
              : (surface == .chat ? "Chat: go on with this conversation in the Chat view"
               : "Terminal: go on with this conversation in \(chat.harness.name)'s terminal") + (chosen ? "" : " (⌘J)"))
    }
}
