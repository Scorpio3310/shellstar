import AppKit
import SwiftUI

// Who has the keyboard in the main window. What is on show is there to write in: a project's page has its field, and a chat
// in the Chat view its composer. SwiftUI gives a field the keyboard as it comes into view, and the sidebar's list takes it
// again with the click that brought it. What was written next went to the list then, which found a chat by its first letter
// and sent that chat the rest. So one place decides:
//
// - A field that comes on show, or is asked for, has the keyboard once the click that brought it is over (`ask`).
// - Before a key that writes is dealt with, it is seen to that the field has it, not the list or nobody (`takes`).
// - What is written before the field is there waits for it.
// - Nobody loses the keyboard who writes elsewhere: in the search, another field, a terminal or a web page. The list keeps
//   it while the person goes through it with keys (`ProjectDrafts.passing`), and finds nothing by letters (`SidebarKeys`).

/// Behind the composer's text field: finds it in the window.
struct WritingSpot: NSViewRepresentable {
    let state: PickerState
    let chat: OpenChat
    /// Its row in the sidebar.
    let row: String

    func makeNSView(context: Context) -> WritingField { WritingField(state, chat, row) }
    func updateNSView(_ field: WritingField, context: Context) { field.follow(chat, row) }
}

@MainActor final class WritingField: NSView {
    private weak var state: PickerState?
    private weak var chat: OpenChat?
    private var row: String
    private weak var found: NSView?
    private var sheets: (any NSObjectProtocol)?

    init(_ state: PickerState, _ chat: OpenChat, _ row: String) {
        (self.state, self.chat, self.row) = (state, chat, row)
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let sheets { NotificationCenter.default.removeObserver(sheets) }
        sheets = nil
        Self.all.removeAll { $0.field == nil || $0.field === self }
        guard let window else { return }
        Self.all.append(Place(field: self))
        sheets = NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { Self.ask(in: self?.window) }
        }
        Self.ask(in: window)
    }
    /// Another project's page or another chat, in the same place.
    func follow(_ chat: OpenChat, _ row: String) {
        guard chat !== self.chat || row != self.row else { return }
        (self.chat, self.row) = (chat, row)
        Self.ask(in: window)
    }
    isolated deinit { if let sheets { NotificationCenter.default.removeObserver(sheets) } }

    // MARK: The text field

    /// The text field this stands behind.
    private var text: NSView? {
        if let found, found.window === window, !found.isHiddenOrHasHiddenAncestor, covers(found) > 0.5 { return found }
        guard let root = window?.contentView else { return nil }
        var best: (view: NSView, part: CGFloat)?
        func look(_ view: NSView) {
            guard !view.isHidden else { return }
            let writes = (view as? NSTextField)?.isEditable == true || (view as? NSTextView).map { $0.isEditable && !$0.isFieldEditor } == true
            if writes { let part = covers(view); if part > max(0.5, best?.part ?? 0) { best = (view, part) } }
            view.subviews.forEach(look)
        }
        look(root)
        found = best?.view
        return found
    }
    /// How much of the smaller of the two is where the other is.
    private func covers(_ view: NSView) -> CGFloat {
        let mine = convert(bounds, to: nil), its = view.convert(view.bounds, to: nil), both = mine.intersection(its)
        let least = min(mine.width * mine.height, its.width * its.height)
        return both.isNull || least <= 0 ? 0 : both.width * both.height / least
    }
    private var has: Bool {
        guard let text, let writer = window?.firstResponder as? NSView else { return false }
        return writer === text || writer.isDescendant(of: text) || (writer as? NSTextView)?.delegate === text
    }
    /// The keyboard, with the cursor at the end of what is written there: AppKit chooses all of it, and the next letter would
    /// take its place.
    @discardableResult private func take() -> Bool {
        guard let window, let text else { return false }
        if !has {
            guard window.makeFirstResponder(text) else { return false }
            // SwiftUI hears of it too: it puts the keyboard back where it believes it is.
            if let conversation = chat?.conversation { NotificationCenter.default.post(name: ChatAttachments.focusing, object: conversation) }
        }
        // Nobody types in the search any more, also where the list took the keyboard from it without a word.
        if let state, state.searching { state.searching = false }
        if let writer = window.firstResponder as? NSTextView, !writer.hasMarkedText() {
            let length = writer.string.utf16.count
            if length > 0, writer.selectedRange() == NSRange(location: 0, length: length) { writer.setSelectedRange(NSRange(location: length, length: 0)) }
        }
        return true
    }
    /// It holds what was written there. One that was another project's a moment ago may still have that one's words, and a letter
    /// would put them in the place of these.
    private var ready: Bool {
        guard let writer = window?.firstResponder as? NSTextView, let draft = chat?.conversation?.draft else { return true }
        return writer.hasMarkedText() || writer.string == draft
    }
    /// The app put words into the draft, as with Edit on a message that waits: the field that is being written in has them at once. SwiftUI
    /// doesn't always write a draft into such a field. It looks empty then and holds nothing, and the next letter would take the draft's
    /// place. What is written there itself is in it already, and a field without the keyboard is SwiftUI's to fill.
    static func show(_ conversation: ChatSessionController) {
        guard all.contains(where: { $0.field?.lacks(conversation) == true }) else { return }
        // Not within a key's own event, which may still be at the field.
        guard NSApp?.currentEvent?.type == .keyDown else { return fill(conversation) }
        Task { fill(conversation) }
    }
    private static func fill(_ conversation: ChatSessionController) {
        guard let field = all.last(where: { $0.field?.lacks(conversation) == true })?.field else { return }
        // SwiftUI first. It puts what is new in the draft into the text as it is by then: words that came before it would stand there twice.
        field.window?.contentView?.layoutSubtreeIfNeeded()
        guard field.lacks(conversation), let writer = field.window?.firstResponder as? NSTextView else { return }
        writer.insertText(conversation.draft, replacementRange: NSRange(location: 0, length: writer.string.utf16.count))
    }
    /// It is the conversation's, has the keyboard, and shows something else than its draft.
    private func lacks(_ conversation: ChatSessionController) -> Bool { chat?.conversation === conversation && has && !ready }
    /// It is to have the keyboard. Not while the arrow keys went to it in the list, and go on from there.
    private var wants: Bool { state.map { $0.screen == .projects && $0.drafts.passing != row } ?? false }
    /// It belongs to what the window shows. After a click the field of the chat that was there stands for a moment longer, with
    /// the keyboard: what is written then is for the one that comes.
    private var current: Bool { state?.fieldOnShow == row }

    // MARK: In a window

    private struct Place { weak var field: WritingField? }
    private static var all: [Place] = []
    private static var asking: Task<Void, Never>?
    /// Keys written before there was a field for them.
    private static var early: [NSEvent] = []
    private static var since = ContinuousClock.now
    static let patience = Duration.seconds(3)

    static func shown(in window: NSWindow?) -> WritingField? {
        guard let window else { return nil }
        return all.last { $0.field?.window === window && $0.field?.current == true && $0.field?.isHiddenOrHasHiddenAncestor == false && $0.field?.text != nil }?.field
    }
    /// The field that has the keyboard is of a page or a chat that is no longer on show.
    private static func leaves(_ window: NSWindow) -> Bool {
        all.contains { $0.field?.window === window && $0.field?.current == false && $0.field?.has == true }
    }
    /// The field on show has the keyboard.
    static func holds(_ window: NSWindow) -> Bool { shown(in: window)?.has ?? false }
    /// Nobody writes: the window itself has the keyboard, or a list.
    static func free(_ window: NSWindow) -> Bool {
        let responder = window.firstResponder
        return responder == nil || responder === window || responder is NSTableView
    }

    /// The field on show asks for the keyboard, and sees to it that it has it: the list takes it with the press of a click, and
    /// a view that goes gives it to the window. `firmly`: the person asked for it, also out of another field.
    static func ask(in window: NSWindow?, firmly: Bool = false) {
        guard let window else { return }
        asking?.cancel()
        asking = Task { [weak window] in
            var calm = 0, firmly = firmly
            let end = ContinuousClock.now + patience
            while ContinuousClock.now < end {
                guard !Task.isCancelled, let window else { return }
                if NSEvent.pressedMouseButtons == 0, window.attachedSheet == nil, let field = shown(in: window), field.state?.makesField != true {
                    guard field.wants else { break }
                    if field.has {
                        // Chosen as a whole again by what SwiftUI put there, it would go with the first letter.
                        field.take()
                        guard field.ready else { try? await Task.sleep(for: .milliseconds(10)); continue }
                        calm += 1
                        if calm == 1 { replay(in: window) }
                        if calm == 6 { return }
                    } else if firmly || free(window) || leaves(window) {
                        guard field.take() else { break }
                        (firmly, calm) = (false, 0)
                    } else { break }
                }
                try? await Task.sleep(for: .milliseconds(40))
            }
            // None came, as where the chat was refused: the words are left where one can see them, and nothing is sent.
            if let window, let field = shown(in: window), field.has, !Task.isCancelled { replay(in: window, sends: false) }
            early = []
        }
    }
    /// The composer of a conversation is asked for.
    static func ask(for conversation: ChatSessionController) {
        guard let field = all.last(where: { $0.field?.chat?.conversation === conversation })?.field else { return }
        ask(in: field.window, firmly: true)
    }
    private static func replay(in window: NSWindow, sends: Bool = true) {
        let keys = early.filter { sends || ![36, 76].contains($0.keyCode) }
        early = []
        keys.forEach(window.sendEvent)
    }

    /// Before a key that came to the main window is dealt with. True: it waits for the field.
    static func takes(_ event: NSEvent, in window: NSWindow, _ state: PickerState) -> Bool {
        guard state.screen == .projects, state.openPanels == nil, window.attachedSheet == nil else { return false }
        // A chat that is being made is what the person asked for: what is written now is for it, not for the page it leaves.
        let leaves = leaves(window), made = state.makesField
        guard leaves || free(window) || made && holds(window) else { return false }
        if !leaves, !made, early.isEmpty, let field = shown(in: window) {
            if field.wants, writes(event) { field.take() }
            return false
        }
        if !early.isEmpty, ContinuousClock.now - since > patience { early = [] }
        // What follows the first letter waits with it, Return too.
        let command = !event.modifierFlags.isDisjoint(with: [.command, .control])
        guard state.fieldComes, early.isEmpty && !leaves ? writes(event) : !command else { return false }
        if early.isEmpty { since = .now }
        early.append(event)
        ask(in: window)
        return true
    }
    /// Whether the key writes something: a letter, a sign, or what is pasted. Space, Return and the arrows are the list's too.
    static func writes(_ event: NSEvent) -> Bool {
        let held = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if held.contains(.command) { return held == .command && event.charactersIgnoringModifiers?.lowercased() == "v" }
        guard !held.contains(.control) else { return false }
        // A key that begins an accent has no letter yet.
        guard let first = event.charactersIgnoringModifiers?.unicodeScalars.first else { return true }
        return first.value > 0x20 && first.value != 0x7F && !(0xF700 ... 0xF8FF).contains(first.value)
    }

    /// A click in the sidebar's list, wherever in it: it goes to what is on show, or stays there.
    static func clicked(in window: NSWindow?) {
        guard let window else { return }
        if let state = shown(in: window)?.state { state.drafts.passing = nil }
        ask(in: window)
    }
}

extension PickerState {
    /// The row of the sidebar whose field the window shows: a chat's, or a project's page. Nil while a task that runs later is
    /// on show.
    var fieldOnShow: String? {
        if let shown = terminals.shownID { return SidebarRow.tag(shown) }
        return laterTask == nil ? path : nil
    }
    /// A chat in the Chat view is being made.
    var makesField: Bool { (loose.starting || launching) && !opensInTerminal }
    /// A field to write in is about to be on show: its chat is being made, or its page.
    var fieldComes: Bool {
        if makesField { return true }
        if let shown = terminals.shown { return shown.conversation != nil }
        return selected != nil && laterTask == nil && takesWords && available(path)
    }
}
