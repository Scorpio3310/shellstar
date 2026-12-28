import AppKit
import SwiftUI

// The panel of ⌘K: one field over the window with what was found under it. It is a window of its own that hangs on the main one,
// so that the main window keeps whoever had the keyboard in it, a composer with its words and its selection, a terminal or a web
// page: once the panel has gone they have it again by themselves. What it finds is GoTo.swift.

/// The window. Without a title bar it takes no keys otherwise.
final class GoToWindow: NSPanel {
    /// A key that came to it, before anything in it sees it. True: it was the panel's.
    var key: (NSEvent) -> Bool = { _ in false }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: GoToView.width, height: 60), styleMask: [.borderless], backing: .buffered, defer: true)
        title = "Go To"
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        // With its window onto a space of its own, and in no list of windows.
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle, .transient]
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        setAccessibilityRole(.window)
        setAccessibilitySubrole(.dialog)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, key(event) { return }
        super.sendEvent(event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, key(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// Opens and closes the panel.
@MainActor final class GoToPanel {
    let model: GoToModel
    private let state: PickerState
    private(set) var window: GoToWindow?
    /// It is up. Its own word, as the checks' windows never show.
    private(set) var shown = false
    private weak var over: NSWindow?
    /// The app's other window that ⌘K was pressed in, as Settings.
    private weak var from: NSWindow?
    private var watches: [any NSObjectProtocol] = []
    /// Puts it over the window, with the keyboard, and takes it away. The checks replace both, because they must never show one.
    var put: (_ panel: NSWindow, _ window: NSWindow) -> Void = { panel, window in
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = still ? 1 : 0
        window.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        guard !still else { return }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.1; panel.animator().alphaValue = 1 }
    }
    var take: (_ panel: NSWindow, _ window: NSWindow?) -> Void = { panel, window in
        // Only where the panel had the keyboard: a click in another window gave it to that one.
        let had = panel.isKeyWindow
        window?.removeChildWindow(panel)
        panel.orderOut(nil)
        if had { window?.makeKey() }
    }
    /// The other window in front again, with the keyboard: a sheet's with the window it hangs on. Not one that has gone meanwhile.
    var again: (_ window: NSWindow) -> Void = { window in
        guard window.isVisible else { return }
        (window.sheetParent ?? window).orderFront(nil)
        window.makeKey()
    }
    /// The menu whose items are the commands.
    var menu: () -> NSMenu? = { NSApp.mainMenu }

    init(state: PickerState) {
        self.state = state
        model = GoToModel(state)
        model.close = { [weak self] in self?.close() }
        model.say = { [weak self] words in
            guard let window = self?.window else { return }
            NSAccessibility.post(element: window, notification: .announcementRequested,
                                 userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    /// Makes the panel before it is asked for: the first drawing of a window takes longer than all that follow. Nothing is read for it.
    func prepare() {
        guard window == nil else { return }
        let made = make()
        made.contentView?.layoutSubtreeIfNeeded()
        window = made
    }
    func open(_ words: String = "", over main: NSWindow, from other: NSWindow? = nil) {
        guard !shown, main.attachedSheet == nil else { return }
        // The menus as they are while the window has the keyboard.
        model.open(words, commands: GoToCommand.all(in: menu()))
        // One panel at a time: the harness's or the model's gives way.
        state.openPanels?.open = nil
        let window = window ?? make()
        self.window = window
        (over, from, shown) = (main, other, true)
        window.contentView?.layoutSubtreeIfNeeded()
        window.setFrame(Self.frame(window.contentView?.fittingSize.height ?? 300, over: main.frame), display: false)
        put(window, main)
        window.makeFirstResponder(field(in: window.contentView))
        let center = NotificationCenter.default
        watches = [
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.close() } },
            center.addObserver(forName: NSWindow.didResizeNotification, object: main, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.place() } },
            center.addObserver(forName: NSWindow.willCloseNotification, object: main, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.close() } },
            center.addObserver(forName: NSWindow.willBeginSheetNotification, object: main, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.close() } },
        ]
    }
    /// `back`: the person went nowhere, by Esc or ⌘K once more. Whoever had the keyboard has it again, in another window too.
    func close(back: Bool = false) {
        guard shown else { return }
        shown = false
        model.left()
        let other = back ? from : nil
        watches.forEach(NotificationCenter.default.removeObserver)
        watches = []
        if let window { take(window, over) }
        (over, from) = (nil, nil)
        if let other { again(other) }
    }

    private func make() -> GoToWindow {
        let window = GoToWindow()
        window.key = { [weak self] in self?.key($0) ?? false }
        window.contentView = NSHostingView(rootView: GoToView(model: model).onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] in self?.fit($0.height) })
        return window
    }
    private func field(in view: NSView?) -> NSView? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { self.field(in: $0) }.first
    }
    private func place() { if let window, let over { window.setFrame(Self.frame(window.frame.height, over: over.frame), display: true) } }
    /// It grows downwards with its rows. Its top stays where it is.
    private func fit(_ height: CGFloat) {
        guard let window, let over, shown, height > 0, abs(window.frame.height - height) > 0.5 else { return }
        window.setFrame(Self.frame(height, over: over.frame), display: true)
        window.invalidateShadow()
    }
    /// In the middle of the window, its top 72 points under the window's.
    nonisolated static func frame(_ height: CGFloat, over window: NSRect) -> NSRect {
        let width = min(GoToView.width, max(320, window.width - 64))
        return NSRect(x: (window.midX - width / 2).rounded(), y: (window.maxY - 72 - height).rounded(), width: width, height: height)
    }

    // MARK: Keys

    /// The panel's own keys. While an input method composes, every key is its own.
    func key(_ event: NSEvent) -> Bool {
        if (window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        let held = event.modifierFlags.intersection([.command, .shift, .option, .control]), letter = event.charactersIgnoringModifiers?.lowercased()
        switch event.keyCode {
        case 125 where held.isEmpty: model.move(1)
        case 126 where held.isEmpty: model.move(-1)
        // A held Return acts once.
        case 36 where held.isEmpty, 76 where held.isEmpty: if !event.isARepeat { model.go() }
        case 36 where held == .command, 76 where held == .command: if !event.isARepeat { model.go(project: true) }
        case 53 where held.isEmpty: if !event.isARepeat { close(back: true) }
        default:
            guard held.contains(.command) else { return false }
            if held == .command, letter == "k" || letter == "w" || letter == "." { if !event.isARepeat { close(back: true) }; return true }
            // Another command's key: the panel goes, and the menu does what it always does. The field's are the Edit menu's.
            guard let item = QuickShortcut(code: event.keyCode, modifiers: event.modifierFlags).item(in: menu()) else { return false }
            if let action = item.action, Self.edits.contains(NSStringFromSelector(action)) { return false }
            close()
            return false
        }
        return true
    }
    private static let edits: Set<String> = ["undo:", "redo:", "cut:", "copy:", "paste:", "selectAll:"]
}

// MARK: - What it shows

struct GoToView: View {
    @Bindable var model: GoToModel
    static let width: CGFloat = 620, row: CGFloat = 34, inView = 8
    static let prompt = "Go to a project, a chat or a command"
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous), state = model.state
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Image(systemName: "magnifyingglass").font(.system(size: 16)).foregroundStyle(ChatInk.secondary).accessibilityHidden(true)
                GoToField(text: $model.typed)
            }
            .padding(.horizontal, 20).frame(height: 52)
            Divider()
            if let nothing = model.nothing {
                Text(verbatim: nothing).font(.system(size: 13)).foregroundStyle(ChatInk.secondary).lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).padding(.horizontal, 20).padding(.top, 6).padding(.bottom, model.rows.isEmpty ? 6 : 0)
            }
            if !model.rows.isEmpty { list }
            if foots { Divider(); foot }
        }
        .background(ChatLift.ground, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(ChatLift.edge, lineWidth: scheme == .dark ? 0.5 : 1).allowsHitTesting(false) }
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: GoToModel.Basis(state)) { model.more() }
        .onChange(of: state.roll.busy) { model.more() }
        // The keyboard stays in the field: what is chosen is said as it changes, and how many there are once nobody types any more.
        .onChange(of: model.chosen) { if let words = spoken { model.say(words) } }
        .task(id: model.typed) {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled, !model.typed.isEmpty { model.say("\(ChatCounts.words(model.of)) found") }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Go To")
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        GoToRowView(row: row, state: model.state, chosen: row.id == model.chosen)
                            .id(row.id)
                            // One that merely lies under a pointer that rests isn't chosen: only a pointer that moves chooses.
                            .onContinuousHover { phase in if case .active = phase, Self.moves() { model.point(row.id) } }
                            .onTapGesture { model.go(row.id, project: NSEvent.modifierFlags.contains(.command)) }
                            .accessibilityElement(children: .ignore).accessibilityAddTraits(row.id == model.chosen ? [.isButton, .isSelected] : .isButton)
                            .accessibilityLabel(Self.words(row, model.state))
                            .accessibilityAction { model.go(row.id) }
                            .accessibilityActions { if row.chat { Button("Go to Its Project") { model.go(row.id, project: true) } } }
                    }
                }
                .padding(.horizontal, 6).padding(.vertical, 6).id(Self.whole)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: CGFloat(min(model.rows.count, Self.inView)) * Self.row + 12)
            .onChange(of: model.chosen) { _, id in
                // To the first row and the last with the room that stands before and after them: to the row alone it would stick to the line.
                if id == model.rows.first?.id { proxy.scrollTo(Self.whole, anchor: .top) }
                else if id == model.rows.last?.id { proxy.scrollTo(Self.whole, anchor: .bottom) }
                else if let id { proxy.scrollTo(id) }
            }
            .onChange(of: model.typed) { proxy.scrollTo(Self.whole, anchor: .top) }
        }
    }
    private static let whole = "all rows"
    /// Whether the pointer moved for this: rows that come under one that rests say the same.
    static var moves: () -> Bool = { NSApp?.currentEvent?.type == .mouseMoved }

    private var foots: Bool { model.foot != nil || model.chosen != nil }
    private var foot: some View {
        let row = model.rows.first { $0.id == model.chosen }
        return HStack(spacing: 14) {
            if let words = model.foot { Text(verbatim: words).lineLimit(1).truncationMode(.tail).monospacedDigit() }
            Spacer(minLength: 0)
            if let row {
                Text(row.kind == 2 ? "↩ Choose" : "↩ Open").fixedSize()
                if row.chat { Text("⌘↩ Its Project").fixedSize() }
            }
        }
        .font(.system(size: 11)).foregroundStyle(ChatInk.secondary)
        .padding(.horizontal, 20).frame(height: 30)
        .accessibilityHidden(model.foot == nil)
    }

    private var spoken: String? {
        guard let at = model.rows.firstIndex(where: { $0.id == model.chosen }) else { return nil }
        return Self.words(model.rows[at], model.state) + ", \(at + 1) of \(model.rows.count)"
    }
    /// "Fix the login loop, chat in studio-site, waiting for you".
    @MainActor static func words(_ row: GoToRow, _ state: PickerState) -> String {
        switch row.what {
        case .project(let project): return "\(project.name), project" + (state.available(project.path) ? "" : ", folder unavailable")
        case .open(let chat):
            let mood = SidebarMood.of(chat)
            let doing = mood.calls ? SidebarWords.ask(chat) : GoToRowView.doing(chat).lowercased()
            return "\(SidebarWords.title(chat)), chat in \(Project(path: state.sidebarPlace(of: chat.folder)).name), \(doing)"
        case .command(let command): return "\(command.title), command in the \(command.menu) menu" + (command.key.isEmpty ? "" : ", \(command.key)")
        case .earlier(let chat, let name, let pinned): return "\(name), earlier chat in \(Project(path: chat.place).name), \(ProjectAge.spoken(chat.chat.time))" + (pinned ? ", pinned" : "")
        case .inside(let words): return "Look for “\(words)” inside chats"
        case .openFolder: return Command.openFolder.title
        }
    }
}

/// One line: its sign, its name, where it is, and at the right what it does or when it was. The name is cut last, at its end;
/// before it the grey words give way. What stands at the right is never cut, but for a question.
struct GoToRowView: View {
    let row: GoToRow
    let state: PickerState
    let chosen: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack { Color.clear; sign }.font(.system(size: 13)).frame(width: 18, height: 18)
            Text(verbatim: name).font(.system(size: 13)).foregroundStyle(chosen ? .white : .primary).lineLimit(1).truncationMode(.tail).layoutPriority(1)
            if !beside.isEmpty { Text(verbatim: beside).font(.system(size: 13)).foregroundStyle(quiet).lineLimit(1).truncationMode(.tail) }
            Spacer(minLength: 8)
            right.font(.system(size: 12)).foregroundStyle(quiet).lineLimit(1).layoutPriority(2)
        }
        .padding(.horizontal, 12).frame(height: GoToView.row)
        .background(chosen ? AnyShapeStyle(Color(nsColor: .selectedContentBackgroundColor)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(Rectangle())
        .environment(\.sidebarLit, chosen)
        .help(name)
    }
    private var quiet: Color { SidebarTone.quiet(chosen) }

    @ViewBuilder private var sign: some View {
        switch row.what {
        case .project(let project):
            let there = state.available(project.path)
            Image(systemName: LooseChats.is(project.path) ? LooseChats.symbol : there ? "folder" : "externaldrive.badge.exclamationmark").foregroundStyle(there || chosen ? quiet : ChatInk.warning)
        case .open(let chat):
            if [.running, .ended, .dormant].contains(SidebarMood.of(chat)) { bubble } else { SidebarMark(chat: chat) }
        case .earlier: bubble
        case .command: Image(systemName: "command").foregroundStyle(quiet)
        case .inside: Image(systemName: "magnifyingglass").foregroundStyle(quiet)
        case .openFolder: Image(systemName: "plus.circle").foregroundStyle(quiet)
        }
    }
    private var bubble: some View { Image(systemName: "bubble.left").foregroundStyle(quiet) }

    private var name: String {
        switch row.what {
        case .project(let project): project.name
        case .open(let chat): SidebarWords.title(chat)
        case .command(let command): command.title
        case .earlier(_, let name, _): name
        case .inside(let words): "Look for “\(words)” inside chats"
        case .openFolder: Command.openFolder.title
        }
    }
    private var beside: String {
        switch row.what {
        case .project(let project): shortened(project.path)
        case .open(let chat): place(state.sidebarPlace(of: chat.folder), SidebarWorktree.of(chat.folder)?.branch, chat.tool)
        case .earlier(let chat, _, _): place(chat.place, chat.branch, chat.chat.harness)
        case .command(let command): command.menu
        case .inside, .openFolder: ""
        }
    }
    /// The project, the worktree's branch, and the harness where it isn't the project's.
    private func place(_ project: String, _ branch: String?, _ tool: String) -> String {
        [Project(path: project).name, branch, tool == state.harness(in: project).id ? nil : state.harness(tool).name].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var right: some View {
        switch row.what {
        case .open(let chat): OpenChatWord(chat: chat, lit: chosen)
        case .earlier(let chat, _, let pinned):
            HStack(spacing: 6) { if pinned { ChatPin() }; Text(ProjectAge.words(chat.chat.time)).monospacedDigit() }.fixedSize()
        case .command(let command): Text(verbatim: command.key).fixedSize()
        case .project, .inside, .openFolder: EmptyView()
        }
    }
    /// What the sidebar says of it, else that it is open.
    @MainActor static func doing(_ chat: OpenChat) -> String {
        switch SidebarMood.of(chat) {
        case .working: "Working"
        case .held: SidebarWords.inLine
        case .done: "Done"
        case .starting: "Starting"
        default: "Open"
        }
    }
}

/// What an open chat does, in the lists that have the earlier ones too: the same word in Go To… and in Show All. One that needs the
/// person says what it asks, in its colour.
struct OpenChatWord: View {
    let chat: OpenChat
    /// It stands on the colour of a chosen row.
    var lit = false
    var body: some View {
        let mood = SidebarMood.of(chat)
        if mood.calls {
            Text(verbatim: SidebarWords.ask(chat)).foregroundStyle(lit ? .white : SidebarTone.text(mood)).lineLimit(1).truncationMode(.tail).modifier(GoToAtMost(width: 180))
        } else { Text(GoToRowView.doing(chat)).lineLimit(1).fixedSize() }
    }
}

/// As wide as it is, and cut where that is more than `width`.
private struct GoToAtMost: ViewModifier {
    let width: CGFloat
    func body(content: Content) -> some View { Narrow(width: width) { content } }
    private struct Narrow: Layout {
        let width: CGFloat
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let own = subviews.first?.sizeThatFits(.unspecified) ?? .zero
            return CGSize(width: min(own.width, width), height: own.height)
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// The field. AppKit's own, so that it has the keyboard the moment the panel is there.
struct GoToField: NSViewRepresentable {
    @Binding var text: String

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            text.wrappedValue = field.stringValue
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator($text) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 17)
        field.placeholderString = GoToView.prompt
        field.setAccessibilityLabel(GoToView.prompt)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.lineBreakMode = .byTruncatingTail
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        // Not under an input method that composes: what it has so far isn't in the text yet.
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true { field.stringValue = text }
    }
}
