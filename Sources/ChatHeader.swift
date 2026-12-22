import SwiftUI
import AppKit

/// What the window says about the engine and the model of the shown chat, worked out in one place for the places that
/// say it: the status bar's first item (`EngineStatusMenu`), which says it always, and the capsule in the toolbar
/// (`EngineCapsule`), which shows only while the engine is not ready and offers Start or Reload. The chat's harness is in
/// the window's subtitle (`subtitle`).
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
        /// The capsule's button: Start where the app can start the engine, else Reload.
        var action: Action?
        /// The engine's name.
        var name: String
        /// What the lone status item said, which the engine's part keeps for VoiceOver and its tooltip.
        var status: String
        var help: String
        /// The window's engine, where these are the facts of another one, which the window can start and not reload.
        var window: String?

        init(harness: String?, model: String?, engine name: String, startable: Bool, catalog: Catalog, starting: Bool,
             unresponsive: Bool, absent: Bool, status: String, doubted: Bool = false) {
            self.harness = harness
            self.model = model.flatMap { $0.isEmpty ? nil : $0 }
            self.name = name
            self.status = status
            // One that did not answer a chat is asked again: it is not called running until it has answered.
            let waiting = starting || [.checking, .loading].contains(catalog.state) || doubted && catalog.state == .ready && !unresponsive
            if waiting {
                (engine, words) = (.waiting, name)
            } else if catalog.state == .ready && !unresponsive {
                (engine, words) = (.running, name)
            } else if unresponsive || catalog.state == .timeout {
                (engine, words) = (.trouble, "\(name) not answering")
            } else if catalog.state == .offline {
                // "Stopped" is for what the app can start again. A server it does not start is only offline.
                (engine, words) = (.trouble, absent ? "\(name) not installed" : startable ? "\(name) stopped" : "\(name) offline")
            } else {
                // A key, an address or the models: the words of the status, which say what to look at.
                (engine, words) = (.trouble, status)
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
            window = state.engine.name
            if action == .reload { action = nil }
            if found == nil, !starting {
                (engine, status) = (.unknown, "Not asked yet")
                help = "\(name) has not been asked yet whether it answers"
            }
        }
    }

    /// The window's subtitle under the chat's name: its harness and its folder's path, "Claude Code · ~/Sites/shop". The
    /// status bar says the model and the engine. While the bar is hidden the model joins the subtitle, between them.
    @MainActor static func subtitle(_ state: PickerState) -> String {
        guard let chat = state.terminals.shown else { return "" }
        let model = state.statusBar || chat.mode == .update ? "" : state.model(of: chat)
        // The folder of the chats without a project is deep in the Library, and says nothing here.
        return [chat.harness.name, model, LooseChats.is(chat.folder) ? "" : shortened(chat.folder)].filter { !$0.isEmpty }.joined(separator: " · ")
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
        return StatusItem.model(launched: chat.model, facts: facts, catalog: catalog)?.id ?? (said.isEmpty ? chat.model : said)
    }
}

/// In the middle of the toolbar while the engine is not ready, as Xcode's activity view says a build failed: an orange dot,
/// what is wrong, and Start or Reload at its end. A spinner while the engine starts after Start. While the engine runs the
/// toolbar has no capsule: the status bar's first item says what the chat runs on.
struct EngineCapsule: View {
    let state: PickerState
    /// Reload was pressed and the engine is being asked again: a spinner for the dot, and the button says so until the
    /// answer is in, and a moment longer, so that an answer that comes at once is seen to have been asked for.
    @State private var checking = false
    /// How long "Checking…" stays after the answer.
    static let linger = Duration.milliseconds(600)

    /// Whether the toolbar has the capsule: while the engine is in trouble, and while it starts once asked to.
    static func shown(_ facts: ChatHeader.Facts, starting: Bool) -> Bool {
        facts.engine == .trouble || (facts.engine == .waiting && starting)
    }

    var body: some View {
        let facts = ChatHeader.Facts(state)
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                EngineDot(engine: checking ? .waiting : facts.engine)
                // In label colours, legible on the glass in either appearance: the dot says that something is wrong,
                // and the words say what.
                Text(facts.words).lineLimit(1)
                    .foregroundStyle(facts.engine == .trouble ? .primary : .secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel("\(facts.name) status")
            .accessibilityValue(facts.status)
            .help(facts.help)
            switch facts.action {
            case .start:
                Button("Start") { state.startServer() }
                    .buttonStyle(CapsuleButtonStyle())
                    .accessibilityLabel("Start \(facts.name)")
                    .help("Start \(facts.name)")
            case .reload:
                Button(checking ? "Checking…" : "Reload") {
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
                .help(checking ? "Asking \(facts.name) again…" : "Reload (⌘R)")
            case nil:
                EmptyView()
            }
        }
        .font(.callout)
        // A button at the end sits as far in from the capsule's edge as from its top and bottom.
        .padding(.leading, 12).padding(.trailing, facts.action == nil ? 12 : 8)
        .fixedSize()
        .background(ToolbarMarker(kind: .engine))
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
/// offers that, Check Setup and the engine's settings. The engine is the chat's: for a chat on another one than the
/// window's it says so, and that Reload and Check Setup, which are for the window's, can do nothing for it. The model for
/// the next message is the composer's, and a project's own model is changed on its page (Project › Change Model…).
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
                if let window = facts.window {
                    Text(Self.elsewhere(facts.name, window: window))
                } else {
                    Button("Reload") { state.perform(.reload) }
                }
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
            if facts.window == nil { Button(CheckSetupWindow.menuTitle) { state.openCheckSetup(chat.folder, chat.tool) } }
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

    /// The first line of the menu: how the engine is.
    static func state(_ facts: ChatHeader.Facts) -> String {
        switch facts.engine {
        case .running: "Running"
        case .waiting: facts.status.isEmpty ? "Starting…" : facts.status
        case .trouble: facts.words
        case .unknown: facts.status
        }
    }
    /// Why the menu of a chat on another engine than the window's has no Reload and no Check Setup.
    static func elsewhere(_ name: String, window: String) -> String {
        "This window is set to \(window). It can't reload or check \(name)."
    }
}

/// Keep Mac Awake in the toolbar, first of the chat's tools: the cup, filled and in the accent colour while the chat holds
/// the Mac awake. Not the blue circle of Network and the globe, which says that a pane beside the chat is open: this opens
/// nothing. Read by VoiceOver as a switch. File › Keep Mac Awake and the chat's menu in the list do the same.
struct KeepAwakeButton: View {
    let state: PickerState
    let chat: OpenChat

    var body: some View {
        let on = chat.wakeful
        Button { state.terminals.keepAwake(chat, !on) } label: {
            Label {
                Text(Command.keepAwake.title)
            } icon: {
                if on {
                    Image(systemName: KeepAwakeToggle.symbol(on: true)).foregroundStyle(Color.accentColor)
                } else {
                    Image(systemName: KeepAwakeToggle.symbol(on: false))
                }
            }
        }
        .disabled(chat.over)
        .help(on ? "The Mac stays awake while this chat runs. Click to let it sleep again." : KeepAwakeToggle.help)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(on ? "1" : "0")
        .background(ToolbarMarker(kind: .tools))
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

// MARK: The room in the toolbar

/// Marks a toolbar item among the toolbar's, so that `ToolbarRoom` can tell which is which: the first of the chat's tools
/// (Keep Mac Awake), after which come the others, and the engine's capsule.
struct ToolbarMarker: NSViewRepresentable {
    enum Kind { case tools, engine }
    let kind: Kind

    final class Mark: NSView {
        var kind = Kind.tools
        override func isAccessibilityElement() -> Bool { false }
    }
    func makeNSView(context: Context) -> Mark {
        let mark = Mark()
        mark.kind = kind
        return mark
    }
    func updateNSView(_ view: Mark, context: Context) { view.kind = kind }

    static func marks(_ view: NSView, _ kind: Kind) -> Bool {
        (view as? Mark)?.kind == kind || view.subviews.contains { marks($0, kind) }
    }
}

/// Works out the room left between the window's title and the chat's tools at the end of the toolbar, for Chat | Terminal
/// and, while it shows, the engine's capsule. It sits in the window's content, which is always on screen, as a toolbar's
/// item is not once it has gone into the toolbar's menu.
struct ToolbarRoom: NSViewRepresentable {
    @Binding var room: CGFloat?
    /// What changes the toolbar besides the window's size and the sidebar's: its title, and which items it has.
    var key: String

    /// What the toolbar keeps for the title from where the title starts, before it moves items into the menu, and the
    /// gap it keeps between items, with a few points to spare. Measured on macOS 27.
    static let titleReserve: CGFloat = 156, gap: CGFloat = 14, margin: CGFloat = 8

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ probe: Probe, context: Context) {
        let binding = $room
        probe.report = { if binding.wrappedValue != $0 { binding.wrappedValue = $0 } }
        if probe.key != key {
            probe.key = key
            probe.measureSoon()
        }
    }

    /// What a window's toolbar has around the room.
    struct Reading {
        /// Where the window's title starts.
        var title: CGFloat
        /// The chat's tools, by their identifiers.
        var tools: String
        /// How far they reach in from the window's right edge, when they are all in view.
        var span: CGFloat?
        /// The same, guessed from their sizes while some are in the menu: each as though it had a capsule of its own.
        var guess: CGFloat
        /// How wide the engine's capsule is, with its gap. 0 while the toolbar has none.
        var engine: CGFloat
    }

    /// Nil while the toolbar has no tools for a chat, or no title.
    @MainActor static func read(_ window: NSWindow) -> Reading? {
        guard let items = window.toolbar?.items, let own = items.firstIndex(where: { $0.view.map { ToolbarMarker.marks($0, .tools) } ?? false }),
              let title = titleStart(in: window) else { return nil }
        let tools = items[own...].filter { $0.view != nil }, views = tools.compactMap(\.view)
        let shown = views.allSatisfy { $0.window === window }
        let left = views.map { $0.convert($0.bounds, to: nil).minX }.min()
        let engine = items.compactMap(\.view).first { ToolbarMarker.marks($0, .engine) }
            .map { max($0.window === window ? $0.frame.width : 0, $0.fittingSize.width) + gap } ?? 0
        return Reading(title: title, tools: tools.map(\.itemIdentifier.rawValue).joined(separator: " "),
                       span: shown ? window.frame.width - (left ?? window.frame.width - margin) : nil,
                       guess: margin + views.reduce(0) { $0 + $1.fittingSize.width + gap }, engine: engine)
    }

    /// The room in a window this wide, for tools that reach this far in and an engine's capsule this wide.
    static func room(width: CGFloat, title: CGFloat, span: CGFloat, engine: CGFloat = 0) -> CGFloat {
        max(0, (width - span - gap - title - titleReserve - engine).rounded(.down))
    }

    /// Where the window's title starts: after the sidebar, or after the window's buttons when the sidebar is hidden.
    @MainActor private static func titleStart(in window: NSWindow) -> CGFloat? {
        guard !window.title.isEmpty, let frame = window.contentView?.superview else { return nil }
        var views = frame.subviews.filter { $0 !== window.contentView }
        while let view = views.popLast() {
            if let field = view as? NSTextField, field.stringValue == window.title { return field.convert(field.bounds, to: nil).minX }
            views += view.subviews
        }
        return nil
    }

    final class Probe: NSView {
        var report: (CGFloat?) -> Void = { _ in }
        var key = "" {
            didSet { (given, ceiling, crowded) = (nil, nil, 0) }
        }
        private var watching: [NSObjectProtocol] = []
        /// The toolbar whose items are watched. A window gets its toolbar after its content.
        private weak var watched: NSToolbar?
        /// How far the tools reach in from the window's right edge, by which tools they are, as last seen in view.
        private var spans: [String: CGFloat] = [:]
        /// The window's width, where its title starts, which tools it has and how wide the engine's capsule is.
        private struct Place: Equatable {
            var width: CGFloat, title: CGFloat, tools: String, engine: CGFloat
        }
        /// The room last given, and where.
        private var given: (place: Place, room: CGFloat)?
        /// Less than what was given at a place where something stayed in the toolbar's menu.
        private var ceiling: (place: Place, room: CGFloat)?
        /// How many times in a row something was in the menu at the place last given. The toolbar takes a few turns to
        /// bring an item back out of it.
        private var crowded = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for token in watching { NotificationCenter.default.removeObserver(token) }
            watching = []
            watched = nil
            guard let window else { return }
            let center = NotificationCenter.default
            let again: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.measureSoon() } }
            watching.append(center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main, using: again))
            // A closed window is not measured. The app's window can be shown again, and is measured then.
            closed = false
            watching.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.closed = true }
            })
            let shown: @Sendable (Notification) -> Void = { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.closed, self.window?.isVisible == true else { return }
                    self.closed = false
                    self.measureSoon()
                }
            }
            watching.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main, using: shown))
            watching.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main, using: shown))
            // The sidebar shown, hidden or made wider moves the title: the split view around the content, not one inside a chat.
            if let split = sequence(first: self as NSView, next: \.superview).first(where: { $0 is NSSplitView }) {
                watching.append(center.addObserver(forName: NSSplitView.didResizeSubviewsNotification, object: split, queue: .main, using: again))
            }
            measureSoon()
        }

        override func isAccessibilityElement() -> Bool { false }

        /// After the toolbar has taken the change in: SwiftUI updates its items in the same turn. Once for all the changes
        /// of one turn, of which a resize brings many.
        func measureSoon() {
            guard !pending, !closed else { return }
            pending = true
            soon(after: 0) {
                $0.pending = false
                $0.measure(tries: 10)
            }
        }
        private var pending = false
        private var closed = false

        /// On the run loop rather than the main queue, so that it happens during a live resize too, and while the window
        /// is drawn for a picture.
        private func soon(after delay: TimeInterval, _ work: @escaping @MainActor @Sendable (Probe) -> Void) {
            let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { if let self { work(self) } }
            }
            RunLoop.main.add(timer, forMode: .common)
        }

        private func measure(tries: Int) {
            guard let window, !closed else { return }
            if let toolbar = window.toolbar, toolbar !== watched {
                watched = toolbar
                let center = NotificationCenter.default
                let again: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.measureSoon() } }
                watching.append(center.addObserver(forName: NSToolbar.willAddItemNotification, object: toolbar, queue: .main, using: again))
                watching.append(center.addObserver(forName: NSToolbar.didRemoveItemNotification, object: toolbar, queue: .main, using: again))
            }
            // The toolbar is laid out with the window's frame, outside the content, and may not have been yet.
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            let later = { if tries > 0 { self.soon(after: 0.1) { $0.measure(tries: tries - 1) } } }
            // The toolbar, its tools or its title are not there yet.
            guard var reading = ToolbarRoom.read(window) else { return later() }
            // A tool that went into the menu is not always brought back once there is room, until the toolbar lays its
            // items out again.
            if reading.span == nil, let shown = window.toolbar?.items.compactMap(\.view).first(where: { $0.window === window }) {
                for view in sequence(first: shown, next: \.superview) { view.needsLayout = true }
                window.contentView?.superview?.layoutSubtreeIfNeeded()
                reading = ToolbarRoom.read(window) ?? reading
            }
            let place = Place(width: window.frame.width, title: reading.title, tools: reading.tools, engine: reading.engine)
            if let span = reading.span { spans[reading.tools] = span }
            var room = ToolbarRoom.room(width: place.width, title: place.title, span: reading.span ?? spans[reading.tools] ?? reading.guess,
                                        engine: place.engine)
            // Given here already, and something stays in the menu: Chat | Terminal asked for too much.
            crowded = reading.span == nil && given?.place == place ? crowded + 1 : 0
            if crowded >= 3, let given {
                let less = min(given.room, ceiling.map { $0.place == place ? $0.room : .infinity } ?? .infinity) - 40
                ceiling = (place, max(less, 0))
                crowded = 0
            }
            if let ceiling, ceiling.place == place { room = min(room, ceiling.room) }
            let changed = given.map { $0.place != place || $0.room != room } ?? true
            given = (place, room)
            report(room)
            // Once the toolbar has taken the room in, what was in the menu can be measured, and what still is shows that
            // the room was too much.
            if reading.span == nil || changed { later() }
        }
    }
}

/// Chat | Terminal, at the end of the toolbar before the chat's tools: where the shown chat's conversation is (see
/// `ChatSurface`). Choosing the other ends the program that runs and goes on with the same conversation there. A chat that
/// cannot move says why in the line under it. Only the harnesses that have a Chat view offer it. Drawn on the toolbar's
/// glass in a capsule of its own, and read by VoiceOver as a segmented control.
struct ChatSurfacePicker: View {
    let state: PickerState
    let chat: OpenChat
    var compact = false

    /// How it is drawn in a toolbar with this much room left of the tools: in words, in symbols, or not at all, where View ›
    /// Show in Chat View and Show in Terminal (⌘J) still move the chat. Not before the room is known.
    enum Fit { case words, symbols }
    /// What it takes of the toolbar, with the gap after it, drawn in words and in symbols.
    static let width: CGFloat = 150, compactWidth: CGFloat = 96

    static func offered(_ chat: OpenChat) -> Bool { ChatSurface.offered(chat.tool) && chat.mode != .update }

    static func fit(_ chat: OpenChat?, room: CGFloat?) -> Fit? {
        guard let chat, offered(chat), let room else { return nil }
        if room >= width { return .words }
        return room >= compactWidth ? .symbols : nil
    }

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
            Picker("Show the conversation as", selection: choice) {
                Text("Chat").tag(ChatSurface.chat)
                Text("Terminal").tag(ChatSurface.terminal)
            }
            .pickerStyle(.segmented)
            .accessibilityHint(chat.movesLater ? "The chat moves when the reply ends" : "")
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
                .font(.callout.weight(chosen ? .semibold : .regular))
                .foregroundStyle(chosen ? .primary : .secondary)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, compact ? 8 : 10).frame(height: 24)
                .background { if chosen { Capsule().fill(.quaternary) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // View › Show in Chat View and Show in Terminal move it too, with the key said for the mode it is not in.
        .help(chat.movesLater ? "The chat moves when the reply ends. Press again to stay (⌘J)"
              : (surface == .chat ? "Chat: go on with this conversation in the Chat view"
               : "Terminal: go on with this conversation in \(chat.harness.name)'s terminal") + (chosen ? "" : " (⌘J)"))
    }
}
