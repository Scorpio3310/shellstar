import SwiftUI
import AppKit

/// The capsule in the middle of the window's toolbar, as Xcode's activity view is: what the shown chat runs on. Its
/// harness, its model and the engine, each apart from the next by a thin line. With no chat shown it is the engine
/// alone. When the engine is not ready the capsule says so, and offers Start or Reload at its end.
struct ChatHeader: View {
    let state: PickerState
    /// The most the capsule may take, as `ToolbarRoom` finds it. Nil until it is known.
    var room: CGFloat?

    /// What the capsule says, worked out apart from the view so that the checks can read it.
    struct Facts: Equatable {
        enum Engine: Equatable {
            /// It answers: a green dot and its name.
            case running
            /// It starts, or the window is asking it: a spinner and its name.
            case waiting
            /// It is stopped, not installed, not answering or cannot be used: an orange dot and what is wrong.
            case trouble
        }
        enum Action: Equatable { case start, reload }

        /// The shown chat's harness, by its full name. Nil with no chat shown.
        var harness: String?
        /// The shown chat's model. Nil with no chat shown, and for a chat without one.
        var model: String?
        var engine: Engine
        /// What the engine's part says beside its dot or spinner.
        var words: String
        /// The button at the end of the capsule: Start where the app can start the engine, else Reload.
        var action: Action?
        /// The engine's name.
        var name: String
        /// What the lone status item said, which the engine's part keeps for VoiceOver and its tooltip.
        var status: String
        var help: String

        init(harness: String?, model: String?, engine name: String, startable: Bool, catalog: Catalog, starting: Bool,
             unresponsive: Bool, absent: Bool, status: String) {
            self.harness = harness
            self.model = model.flatMap { $0.isEmpty ? nil : $0 }
            self.name = name
            self.status = status
            let waiting = starting || [.checking, .loading].contains(catalog.state)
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
                      status: state.status)
        }
    }

    /// The model's name keeps this much of the capsule in a narrow window before the harness's symbol goes.
    static let modelMinimum: CGFloat = 64
    /// The most the capsule takes until its room is known, which fits the narrowest window. Wider, the toolbar would move
    /// it into its menu, and the buttons with it, and an item in the menu does not come back by getting narrower.
    static let provisional: CGFloat = 150

    #if TESTING
    /// The pictures are drawn in a window that is never key, where a prominent button is grey. With this they show the
    /// button as a window in use has it.
    static var drawnActive = false
    #endif

    var body: some View {
        let facts = Facts(state)
        // The first that fits: the model's name gives way first, down to its least, then the harness's symbol, then
        // the model, and last the harness. The engine's part and its button stay.
        Capped(width: room ?? Self.provisional) {
            ViewThatFits(in: .horizontal) {
                row(facts, symbol: true, model: true)
                row(facts, symbol: false, model: true)
                row(facts, symbol: false, model: false)
                row(facts, symbol: false, model: false, harness: false)
            }
        }
        .background(HeaderMarker())
    }

    private func row(_ facts: Facts, symbol: Bool, model: Bool, harness: Bool = true) -> some View {
        HStack(spacing: 9) {
            if harness, let name = facts.harness {
                harnessPart(name, symbol: symbol)
                separator
            }
            if model, let name = facts.model {
                Shrinkable(minimum: Self.modelMinimum) {
                    Text(name).lineLimit(1).truncationMode(.middle)
                }
                .layoutPriority(-1)
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityLabel("Model")
                .accessibilityValue(name)
                .help("Model: \(name)")
                separator
            }
            enginePart(facts)
        }
        .font(.callout)
        // A button at the end sits as far in from the capsule's edge as from its top and bottom.
        .padding(.leading, 12).padding(.trailing, facts.action == nil ? 12 : 8)
    }

    private var separator: some View {
        Divider().frame(height: 14).accessibilityHidden(true)
    }

    private func harnessPart(_ name: String, symbol: Bool) -> some View {
        HStack(spacing: 5) {
            if symbol {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text(name).fontWeight(.semibold).lineLimit(1)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("Harness")
        .accessibilityValue(name)
        .help("Harness: \(name)")
    }

    private func enginePart(_ facts: Facts) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                if facts.engine == .waiting {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "circle.fill")
                        .font(.caption2).imageScale(.small)
                        .foregroundStyle(facts.engine == .running ? .green : .orange)
                }
                // In label colours, legible on the glass in either appearance: the dot says that something is wrong,
                // and the words, stronger than while it runs, say what.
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
                Button("Reload") { state.perform(.reload) }
                    .buttonStyle(CapsuleButtonStyle())
                    .help("Reload (⌘R)")
            case nil:
                EmptyView()
            }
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

/// Lets the model's name give way. Measured for what fits, it asks for no more than its least; given room, it takes up
/// to its whole name, shortened in its middle when there is less.
private struct Shrinkable: Layout {
    var minimum: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        let whole = text.sizeThatFits(.unspecified), least = min(minimum, whole.width)
        guard let width = proposal.width else { return CGSize(width: least, height: whole.height) }
        return text.sizeThatFits(ProposedViewSize(width: max(min(width, whole.width), least), height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Holds the capsule to the room it has, and asks the toolbar for no more. The toolbar gives an item the width it asks
/// for and does not shorten it: an item that does not fit goes, with the ones after it, into the menu at the end.
private struct Capped: Layout {
    var width: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let limit = min(proposal.width ?? .infinity, width ?? .infinity)
        let size = content.sizeThatFits(ProposedViewSize(width: limit, height: proposal.height))
        return CGSize(width: min(size.width, limit), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(bounds.size))
    }
}

// MARK: The room in the toolbar

/// Marks the capsule's item among the toolbar's, so that `ToolbarRoom` can tell the buttons after it.
private struct HeaderMarker: NSViewRepresentable {
    final class Mark: NSView {
        override func isAccessibilityElement() -> Bool { false }
    }
    func makeNSView(context: Context) -> Mark { Mark() }
    func updateNSView(_ view: Mark, context: Context) {}

    static func marks(_ view: NSView) -> Bool { view is Mark || view.subviews.contains(where: marks) }
}

/// Works out how wide the capsule may be: the room between the window's title and the toolbar's buttons. It sits in the
/// window's content, which is always on screen, as the capsule's own item is not once it has gone into the menu.
struct ToolbarRoom: NSViewRepresentable {
    @Binding var room: CGFloat?
    /// What changes the toolbar besides the window's size and the sidebar's: its title, and which buttons it has.
    var key: String

    /// What the toolbar keeps for the title from where the title starts, before it moves items into the menu, and the
    /// gap it keeps before the buttons, with a few points to spare. Measured on macOS 27.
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

    /// What a window's toolbar has around the capsule.
    struct Reading {
        /// Where the window's title starts.
        var title: CGFloat
        /// The buttons after the capsule, by their identifiers.
        var tools: String
        /// How far they reach in from the window's right edge, when they and the capsule are all in view.
        var span: CGFloat?
        /// The same, guessed from their sizes while some are in the menu: each as though it had a capsule of its own.
        var guess: CGFloat
    }

    /// Nil while the toolbar has no capsule or no title.
    @MainActor static func read(_ window: NSWindow) -> Reading? {
        guard let items = window.toolbar?.items, let own = items.firstIndex(where: { $0.view.map(HeaderMarker.marks) ?? false }),
              let title = titleStart(in: window) else { return nil }
        let tools = items[(own + 1)...].filter { $0.view != nil }, views = tools.compactMap(\.view)
        let shown = (views + [items[own].view!]).allSatisfy { $0.window === window }
        let left = views.map { $0.convert($0.bounds, to: nil).minX }.min()
        return Reading(title: title, tools: tools.map(\.itemIdentifier.rawValue).joined(separator: " "),
                       span: shown ? window.frame.width - (left ?? window.frame.width - margin) : nil,
                       guess: margin + views.reduce(0) { $0 + $1.fittingSize.width + gap })
    }

    /// The room in a window this wide, for buttons that reach this far in.
    static func room(width: CGFloat, title: CGFloat, span: CGFloat) -> CGFloat {
        max(0, (width - span - gap - title - titleReserve).rounded(.down))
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
        /// How far the buttons reach in from the window's right edge, by which buttons they are, as last seen in view.
        private var spans: [String: CGFloat] = [:]
        /// The window's width, where its title starts and which buttons follow the capsule.
        private struct Place: Equatable {
            var width: CGFloat, title: CGFloat, tools: String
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
            // The toolbar or its title is not there yet.
            guard var reading = ToolbarRoom.read(window) else { return later() }
            // The capsule in the menu keeps the width it had in view, and the toolbar goes by that width: after a window
            // made much narrower at once, it would stay there with the buttons. It is given the width it asks for now.
            if reading.span == nil, let capsule = window.toolbar?.items.compactMap(\.view).first(where: HeaderMarker.marks),
               capsule.window !== window, capsule.fittingSize.width < capsule.frame.width {
                capsule.setFrameSize(capsule.fittingSize)
                window.contentView?.superview?.layoutSubtreeIfNeeded()
                reading = ToolbarRoom.read(window) ?? reading
            }
            // A button that went into the menu is not always brought back once the capsule is narrower, until the toolbar
            // lays its items out again.
            if reading.span == nil, let shown = window.toolbar?.items.compactMap(\.view).first(where: { $0.window === window }) {
                for view in sequence(first: shown, next: \.superview) { view.needsLayout = true }
                window.contentView?.superview?.layoutSubtreeIfNeeded()
                reading = ToolbarRoom.read(window) ?? reading
            }
            let place = Place(width: window.frame.width, title: reading.title, tools: reading.tools)
            if let span = reading.span { spans[reading.tools] = span }
            var room = ToolbarRoom.room(width: place.width, title: place.title, span: reading.span ?? spans[reading.tools] ?? reading.guess)
            // Given here already, and something stays in the menu: the capsule asked for too much.
            crowded = reading.span == nil && given?.place == place ? crowded + 1 : 0
            if crowded >= 3, let given {
                let less = min(given.room, ceiling.map { $0.place == place ? $0.room : .infinity } ?? .infinity) - 16
                ceiling = (place, max(less, ChatHeader.provisional))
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

/// Chat | Terminal, left of the capsule: where the shown chat's conversation is (see `ChatSurface`). Choosing the other
/// ends the program that runs and goes on with the same conversation there. A chat that cannot move says why in the
/// line under it. Only the harnesses that have a Chat view offer it. Drawn as the capsule beside it is, on the toolbar's
/// glass, and read by VoiceOver as a segmented control.
struct ChatSurfacePicker: View {
    let state: PickerState
    let chat: OpenChat
    var compact = false

    /// How it is drawn in a toolbar with this much room for it and the capsule: in words, in symbols, or not at all, so
    /// that the capsule keeps about what it needs for the harness, the model and the engine. Not before the room is known.
    enum Fit { case words, symbols }
    /// What it takes of the toolbar beside the capsule, with the gap between them, drawn in words and in symbols.
    static let width: CGFloat = 140, compactWidth: CGFloat = 90
    /// What the capsule keeps at least before the picker goes to symbols, and then away.
    static let capsule: CGFloat = 200

    static func offered(_ chat: OpenChat) -> Bool { ChatSurface.offered(chat.tool) && chat.mode != .update }

    static func fit(_ chat: OpenChat?, room: CGFloat?) -> Fit? {
        guard let chat, offered(chat), let room else { return nil }
        if room >= width + capsule { return .words }
        return room >= compactWidth + capsule ? .symbols : nil
    }

    /// The room left for the capsule beside it.
    static func rest(_ room: CGFloat, _ fit: Fit?) -> CGFloat {
        switch fit {
        case .words: max(0, room - width)
        case .symbols: max(0, room - compactWidth)
        case nil: room
        }
    }

    private var choice: Binding<ChatSurface> {
        Binding(get: { chat.surface }, set: { next in
            guard next != chat.surface else { return }
            Task { await state.move(chat, to: next) }
        })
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
        }
    }

    private func segment(_ title: String, _ surface: ChatSurface) -> some View {
        let chosen = chat.surface == surface
        return Button { choice.wrappedValue = surface } label: {
            Group {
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
        .help((surface == .chat ? "Chat: go on with this conversation in the Chat view"
               : "Terminal: go on with this conversation in \(chat.harness.name)'s terminal") + (chosen ? "" : " (⌘J)"))
    }
}
