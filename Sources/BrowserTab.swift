import AppKit
import WebKit

/// What goes wrong in the browser, before the hub turns it into a `BrowserFailure` and words for the model.
enum BrowserError: Error, Equatable {
    case timeout(String)
    case navigation(String)
    case script(String)
    case noElement(String)
    case staleRef(String)
    case unsupported(String)
    /// The page shows a dialog, or opens one after another, and answers nothing meanwhile.
    case dialog(String)
}

/// The agent's pointer over the page. The engine moves it before every click and keystroke, so that the
/// person sees where the agent acts. `AgentCursorView` is the one in the window; the checks use a recorder.
@MainActor protocol BrowserPointer: AnyObject {
    /// Moves to a point in the web view, top-left origin, in the page's viewport CSS pixels.
    func glide(to point: CGPoint) async
    /// The same, shorter when `brisk`: from one field of a form to the next, which the agent fills in one step.
    func glide(to point: CGPoint, brisk: Bool) async
    /// Shows a press where the pointer is.
    func press() async
    /// Shows that keys are being typed.
    func typing()
    /// Lets the pointer fade after a while without commands.
    func rest()
    /// Says beside the harness's name what the agent does now, such as `Clicking “Place Order”`. Nil: only the name.
    func say(_ words: String?)
    /// Outlines the element the agent acts on: its box in the points `glide` takes, and its corner radius when the page
    /// says it. Nil takes the outline away.
    func mark(_ box: CGRect?, corner: CGFloat?)
    /// The outlined element's box, while there is one.
    var marked: CGRect? { get }
    /// The outlined element moved, or went when nil: the outline goes with it.
    func follow(_ box: CGRect?)
    /// Goes at once, words, outline and all: the person took the browser over.
    func hide()
}

extension BrowserPointer {
    func glide(to point: CGPoint, brisk: Bool) async { await glide(to: point) }
}

/// The pane's view that holds the tab's web view. The tab tells it when the page is to be laid out at another size.
@MainActor protocol BrowserPageHolder: AnyObject {
    func layoutChanged()
    /// The page it holds was closed while it had the keyboard.
    func closedWithKeys()
    /// The agent begins work in the page: where the pane's window is put away, the page goes to its tab's own.
    func lendIfPutAway()
}

/// A line of the page's console, or an uncaught error.
struct BrowserConsoleLine: Codable, Sendable, Equatable {
    /// `log`, `info`, `warn`, `error`, `exception` for an uncaught error or rejected promise, or `dialog` for
    /// what the page asked of the browser and what came of it: alerts, confirms, prompts, file choosers, downloads.
    var level: String
    var text: String
    var time: Date
    /// For the page's own word that an element could not use a resource: its URL. The line a failed request
    /// gives takes the place of such a line, since it says more.
    var resource: String? = nil
    /// The page it is of, by the tab's `generation`. Nil: the page that shows.
    var page: Int? = nil
    /// The app did not do what the page asked for: why, in the app's own words alone, for the reply to the step that asked.
    var refusal: String? = nil
}

/// The web view of a tab. It tells the person's own clicks and keys from the engine's, so that the person taking
/// the page into their own hands hands the browser to them, and the agent's events never do. A scroll is no step
/// in the page: it never does. While the agent works in the page, the person's scroll is kept from it, so that the
/// agent's next step finds the page where it left it; the agent's own scroll always goes.
final class BrowserWebView: WKWebView {
    /// The person clicked or typed in the page.
    var personActed: (() -> Void)?
    /// Asked first about the person's click or key: true keeps it from the page, with its drag and release, such as
    /// while the hub asks whether to take over. A ⌘-click or middle-click that may open a tab goes to the page first,
    /// and is asked about only once no tab came of it: true then pauses the agent instead of handing the browser over.
    var holdsBack: ((BrowserPress) -> Bool)?
    /// Asked as the person's scroll starts: true keeps it from the page, with its momentum.
    var holdsScroll: (() -> Bool)?
    /// Whether the person's scroll under way is kept from the page. Decided as it starts, so that a flick and its
    /// momentum go one way, whole.
    private var scrollKept = false
    /// Above zero while the engine hands the view an event of its own.
    fileprivate var sending = 0
    /// A key of the agent's is with the page: from when it is sent until the page has let it go.
    fileprivate var keyOut = false
    /// How many of the agent's keys came back from the page unused.
    fileprivate var unusedKeys = 0
    /// The tab's own window, which nobody sees: there the web view may have the focus whenever WebKit asks.
    fileprivate weak var home: NSWindow?
    /// The page is kept on this Mac (`BrowserWall`): WebKit's menu offers no download, which its rules do not reach.
    fileprivate var walled = false
    /// When the person last pressed a key or a button in the page: a window the page opens right after is theirs.
    fileprivate(set) var lastPersonEvent: ContinuousClock.Instant?
    /// A ⌘-click or a middle-click, held back for a moment: one that opens a tab does not take the browser over.
    private var held: Task<Void, Never>?
    /// The buttons and keys whose press was kept from the page. Their drags and releases are kept from it as well.
    private var heldButtons: Set<Int> = []
    private var heldKeys: Set<UInt16> = []
    /// How long a ⌘-click or a middle-click waits for the tab it may open.
    static let holdBack = Duration.milliseconds(500)

    /// The agent's right click is under way: a menu of the system's does not open. And whether one would have.
    fileprivate var keepsMenu = false
    fileprivate var menuKept = false

    /// The person's own press of a button or a key. False when it is kept from the page.
    private func noticed(_ event: NSEvent) -> Bool {
        guard sending == 0, !SyntheticInput.made(event) else { return true }
        let opening = event.type == .otherMouseDown
            || event.type == .leftMouseDown && event.modifierFlags.intersection([.command, .control, .option]) == .command
        if !opening, let press = BrowserPress(event), holdsBack?(press) == true {
            if event.type == .keyDown { heldKeys.insert(event.keyCode) } else { heldButtons.insert(event.buttonNumber) }
            return false
        }
        lastPersonEvent = .now
        guard opening else {
            personActed?()
            return true
        }
        held?.cancel()
        held = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.holdBack)
            guard !Task.isCancelled, let self else { return }
            self.held = nil
            // No tab came of it, so it was a click in the page. While the agent works there, that is asked about as
            // any click is, and does not hand the browser over unasked.
            if self.holdsBack?(.button) == true { return }
            self.personActed?()
        }
        return true
    }
    /// The release or drag of a press that was kept from the page, which goes the same way. The engine's own never is.
    private func released(_ event: NSEvent, up: Bool) -> Bool {
        guard sending == 0, heldButtons.contains(event.buttonNumber) else { return false }
        if up { heldButtons.remove(event.buttonNumber) }
        return true
    }
    /// The person's ⌘-click or middle-click is held back: a link that asks for a new tab now is theirs.
    fileprivate var holding: Bool { held != nil }
    /// The held click opened a tab: it was no step in this page.
    fileprivate func openedTab() {
        held?.cancel()
        held = nil
    }
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        if walled { menu.items.removeAll { $0.identifier?.rawValue.hasPrefix("WKMenuItemIdentifierDownload") == true } }
    }
    override func mouseDown(with event: NSEvent) { if noticed(event) { super.mouseDown(with: event) } }
    override func rightMouseDown(with event: NSEvent) { if noticed(event) { super.rightMouseDown(with: event) } }
    override func otherMouseDown(with event: NSEvent) { if noticed(event) { super.otherMouseDown(with: event) } }
    override func mouseDragged(with event: NSEvent) { if !released(event, up: false) { super.mouseDragged(with: event) } }
    override func rightMouseDragged(with event: NSEvent) { if !released(event, up: false) { super.rightMouseDragged(with: event) } }
    override func mouseUp(with event: NSEvent) { if !released(event, up: true) { super.mouseUp(with: event) } }
    override func rightMouseUp(with event: NSEvent) { if !released(event, up: true) { super.rightMouseUp(with: event) } }
    override func keyDown(with event: NSEvent) { if noticed(event) { super.keyDown(with: event) } }
    override func scrollWheel(with event: NSEvent) {
        guard sending == 0, !SyntheticInput.made(event) else { return super.scrollWheel(with: event) }
        if Self.startsScroll(event.phase, momentum: event.momentumPhase) { scrollKept = holdsScroll?() ?? false }
        if !scrollKept { super.scrollWheel(with: event) }
    }
    /// A trackpad's scroll starts with its fingers (may begin, began); a mouse wheel's notch has no phase at all.
    /// The rest of a gesture, and its momentum, follow the way its start went.
    static func startsScroll(_ phase: NSEvent.Phase, momentum: NSEvent.Phase) -> Bool {
        phase.contains(.mayBegin) || phase.contains(.began) || (phase.isEmpty && momentum.isEmpty)
    }
    override func keyUp(with event: NSEvent) { if sending > 0 || heldKeys.remove(event.keyCode) == nil { super.keyUp(with: event) } }
    /// Escape and ⌘. that the page has no use for come back from WebKit as this command, which goes up to the window. There
    /// AppKit makes a second Escape and offers it to all that the window holds: to the No of a card that asks the person, and to
    /// this view, which would take it for the person's. The agent's goes past the window, to WebKit's own listener at the end
    /// of the chain, so that the page hears as before that nobody had a use for it. The person's goes its way.
    override func cancelOperation(_ sender: Any?) {
        let command = #selector(NSResponder.cancelOperation(_:))
        guard keyOut else { nextResponder?.doCommand(by: command); return }
        var last: NSResponder? = window
        while let next = last?.nextResponder { last = next }
        if let last, last !== window, !(last is NSWindowController), !(last is NSApplication) { last.doCommand(by: command) }
    }
    /// The Escape AppKit makes of the agent's, should one come by another way: it has no window and no time, as a key of a
    /// hand has. Only while the agent's key is with the page: an assistive program's may have none either.
    private func echoes(_ event: NSEvent) -> Bool { keyOut && event.keyCode == 53 && event.windowNumber <= 0 && event.timestamp == 0 }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if sending == 0, echoes(event) { return true }
        // Point at Element's shortcut and the tabs' are the menu's, and none is a step in the page: the agent keeps the browser.
        // When the menu has no use for it, it is a key like any other. The agent's own keys are the page's alone, ⌘W too.
        if sending == 0, !SyntheticInput.made(event), event.type == .keyDown, BrowserMenus.first(event),
           NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        // The window offers every shortcut to every view. Only one typed into the page is the person's doing.
        guard event.type == .keyDown, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        // The app's own shortcuts, such as Settings, Hide Browser or Quit, and Copy or Select All, change nothing in
        // the page: they go to the page and then to the menu, as in any browser, and the agent keeps the browser.
        // Cut, paste, undo and redo change the page, and a shortcut no menu has is the page's own: those are the
        // person's doing. The agent's own keys are never asked about.
        if sending == 0, !SyntheticInput.made(event), !Self.edits(event), Self.inMenu(event, NSApp.mainMenu) {
            return super.performKeyEquivalent(with: event)
        }
        if !noticed(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
    /// Whether a menu, or one of its submenus, has an item for the key and its modifiers.
    static func inMenu(_ event: NSEvent, _ menu: NSMenu?) -> Bool {
        guard let menu, let key = event.charactersIgnoringModifiers?.lowercased(), !key.isEmpty else { return false }
        let relevant: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        let flags = event.modifierFlags.intersection(relevant)
        for item in menu.items {
            if let sub = item.submenu, inMenu(event, sub) { return true }
            guard !item.keyEquivalent.isEmpty else { continue }
            var wants = item.keyEquivalentModifierMask.intersection(relevant)
            // A capital letter is the shifted key.
            if item.keyEquivalent != item.keyEquivalent.lowercased() { wants.insert(.shift) }
            if item.keyEquivalent.lowercased() == key, wants == flags { return true }
        }
        return false
    }
    /// Cut, paste, undo, redo and ⌘⌫: shortcuts that change what is in the page.
    static func edits(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if flags == .command { return ["x", "v", "z"].contains(key) || event.keyCode == 51 }
        return flags == [.command, .shift] && key == "z"
    }
    // A Tab past the page's last field makes WebKit move the window's focus to the view after the web view.
    // While the web view does not have the focus that is the agent's Tab, and the person's focus stays put.
    override var nextValidKeyView: NSView? { window?.firstResponder === self ? super.nextValidKeyView : nil }
    override var previousValidKeyView: NSView? { window?.firstResponder === self ? super.previousValidKeyView : nil }

    /// Whether WebKit's own requests for the window's focus are turned away.
    private(set) var keepsFocusAway = false

    /// Whether WebKit slows the page down when other windows cover its window. Where WebKit has no such switch, it does.
    fileprivate func looksForCover(_ on: Bool) {
        let selector = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        guard responds(to: selector) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method(for: selector), to: Setter.self)(self, selector, on)
    }

    // A click in the page, the agent's too, makes WebKit ask the window to make the web view the first
    // responder. In the person's window that would take their keys from the terminal, so there only the
    // person's own click (which AppKit handles itself) or Tab gives the page the focus. The page still gets
    // every key the engine hands the view. In the tab's own window nobody types, and WebKit may have its way.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let away = window != nil && window !== home
        let selector = NSSelectorFromString("_setShouldSuppressFirstResponderChanges:")
        guard away != keepsFocusAway, responds(to: selector) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method(for: selector), to: Setter.self)(self, selector, away)
        keepsFocusAway = away
    }
}

/// The tab's own window, which never comes on the screen. WebKit takes a page there for one nobody sees: it gets no
/// animation frames, its transitions do not run and its timers are slowed. While the agent works in the page the window
/// says that it is in view, and WebKit lets the page run as it does beside the chat.
private final class BrowserHomeWindow: NSWindow {
    var attended = false
    override var isVisible: Bool { attended || super.isVisible }
    override var occlusionState: NSWindow.OcclusionState { attended ? super.occlusionState.union(.visible) : super.occlusionState }
}

/// The events the engine made. WebKit hands a key the page did not handle back to the application, which
/// would give it to whatever has the focus in the key window, such as the chat's terminal: those are stopped here.
@MainActor enum SyntheticInput {
    private struct Made {
        let event: NSEvent
        weak var view: BrowserWebView?
    }
    private static var recent: [Made] = []
    private static var monitor: Any?
    /// Keys that came back unhandled and went no further. For the checks.
    private(set) static var stopped = 0

    static func made(_ event: NSEvent) -> Bool { recent.contains { $0.event === event } }

    static func note(_ event: NSEvent, from view: BrowserWebView) {
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { event in
                MainActor.assumeIsolated { SyntheticInput.returned(event) } ? nil : event
            }
        }
        recent.append(Made(event: event, view: view))
        if recent.count > 256 { recent.removeFirst(recent.count - 256) }
    }

    private static func returned(_ event: NSEvent) -> Bool {
        guard let made = recent.first(where: { $0.event === event }) else { return false }
        stopped += 1
        if event.type == .keyDown { made.view?.unusedKeys += 1 }
        // In Safari the menu's Select All answers ⌘A the page left alone. Here the menu would select in the
        // terminal, so the page's own view does it. Copy, cut and paste stop here: the person's clipboard is theirs.
        if event.type == .keyDown, event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "a" {
            made.view?.selectAll(nil)
        }
        return true
    }
}

/// Text goes into the page as the agent gave it. macOS makes typographic quotes, dashes and dots of what is typed, and puts
/// the person's text replacements in: right for a letter of theirs, and wrong for the JSON, the code or the exact words an
/// agent types. So these rest while the agent types, and only then: the person's own typing keeps them.
@MainActor enum PlainTyping {
    static let substitutions = ["QuoteSubstitution", "DashSubstitution", "TextReplacement"]
    /// How the person has them, taken as the first page begins: WebKit keeps one setting for all pages of the app.
    private static var were: [String: Bool] = [:]
    private static var kept: [String: Bool] = [:]
    private static var holders = 0

    static func begin(_ view: WKWebView) {
        if holders == 0 {
            for name in substitutions {
                were[name] = isOn(name, view)
                kept[name] = own(name)
            }
        }
        holders += 1
        for name in substitutions where were[name] == true { set(name, false, view) }
    }
    static func end(_ view: WKWebView) {
        holders -= 1
        for name in substitutions where were[name] == true {
            set(name, true, view)
            // WebKit writes each change down as if the person had chosen it: one they never chose goes on following macOS.
            if holders == 0, kept[name] == nil { UserDefaults.standard.removeObject(forKey: key(name)) }
        }
    }
    private static func key(_ name: String) -> String { "WebAutomatic\(name)Enabled" }
    /// What the app's own settings say of it, macOS's aside.
    private static func own(_ name: String) -> Bool? {
        Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }?[key(name)] as? Bool
    }
    static func isOn(_ name: String, _ view: WKWebView) -> Bool? {
        let selector = NSSelectorFromString("isAutomatic\(name)Enabled")
        guard view.responds(to: selector), view.responds(to: NSSelectorFromString("setAutomatic\(name)Enabled:")) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(view.method(for: selector), to: Getter.self)(view, selector)
    }
    /// The page's own process is told only of a change, and another page may have made this one already.
    private static func set(_ name: String, _ on: Bool, _ view: WKWebView) {
        let selector = NSSelectorFromString("setAutomatic\(name)Enabled:")
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        let setter = unsafeBitCast(view.method(for: selector), to: Setter.self)
        if isOn(name, view) == on { setter(view, selector, !on) }
        setter(view, selector, on)
    }
}

/// Keys by the names the DOM gives them, as the agent writes them, and characters by where they are on a US keyboard.
private enum Keys {
    struct Stroke {
        var code: UInt16
        var characters: String
        var ignoring: String
        var flags: NSEvent.ModifierFlags = []
    }
    struct Modifier: Equatable {
        let flag: NSEvent.ModifierFlags.RawValue
        let code: UInt16
        var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: flag) }
    }
    struct Chord {
        var modifiers: [Modifier]
        var stroke: Stroke?
    }

    static let command = Modifier(flag: NSEvent.ModifierFlags.command.rawValue, code: 55)
    static let shift = Modifier(flag: NSEvent.ModifierFlags.shift.rawValue, code: 56)
    static let option = Modifier(flag: NSEvent.ModifierFlags.option.rawValue, code: 58)
    static let control = Modifier(flag: NSEvent.ModifierFlags.control.rawValue, code: 59)
    static let modifiers: [String: Modifier] = [
        "meta": command, "cmd": command, "command": command, "⌘": command, "controlormeta": command, "super": command,
        "shift": shift, "⇧": shift,
        "alt": option, "option": option, "opt": option, "⌥": option,
        "control": control, "ctrl": control, "⌃": control,
    ]

    /// Key code, the characters AppKit gives the key, and whether it is a function key.
    static let named: [String: (UInt16, String, Bool)] = {
        func function(_ value: Int) -> String { String(UnicodeScalar(UInt16(value)).map(Character.init) ?? " ") }
        var keys: [String: (UInt16, String, Bool)] = [
            "enter": (36, "\r", false), "return": (36, "\r", false), "tab": (48, "\t", false),
            "escape": (53, "\u{1b}", false), "esc": (53, "\u{1b}", false), "backspace": (51, "\u{7f}", false),
            "delete": (117, function(0xF728), true), "del": (117, function(0xF728), true),
            "space": (49, " ", false), "spacebar": (49, " ", false), "plus": (24, "+", false),
            "arrowup": (126, function(0xF700), true), "up": (126, function(0xF700), true),
            "arrowdown": (125, function(0xF701), true), "down": (125, function(0xF701), true),
            "arrowleft": (123, function(0xF702), true), "left": (123, function(0xF702), true),
            "arrowright": (124, function(0xF703), true), "right": (124, function(0xF703), true),
            "home": (115, function(0xF729), true), "end": (119, function(0xF72B), true),
            "pageup": (116, function(0xF72C), true), "pagedown": (121, function(0xF72D), true),
            "insert": (114, function(0xF727), true), "help": (114, function(0xF746), true),
        ]
        let codes: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
        for (index, code) in codes.enumerated() { keys["f\(index + 1)"] = (code, function(0xF704 + index), true) }
        return keys
    }()

    /// Where each character is on a US keyboard, and whether it takes Shift.
    static let layout: [Character: (UInt16, Bool)] = {
        let plain: [(Character, UInt16)] = [
            ("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7), ("c", 8), ("v", 9), ("b", 11),
            ("q", 12), ("w", 13), ("e", 14), ("r", 15), ("y", 16), ("t", 17), ("1", 18), ("2", 19), ("3", 20), ("4", 21),
            ("6", 22), ("5", 23), ("=", 24), ("9", 25), ("7", 26), ("-", 27), ("8", 28), ("0", 29), ("]", 30), ("o", 31),
            ("u", 32), ("[", 33), ("i", 34), ("p", 35), ("l", 37), ("j", 38), ("'", 39), ("k", 40), (";", 41), ("\\", 42),
            (",", 43), ("/", 44), ("n", 45), ("m", 46), (".", 47), ("`", 50), (" ", 49),
        ]
        var keys: [Character: (UInt16, Bool)] = [:]
        for (character, code) in plain {
            keys[character] = (code, false)
            if character.isLetter, let upper = character.uppercased().first { keys[upper] = (code, true) }
        }
        for (shifted, base) in zip("!@#$%^&*()_+{}|:\"<>?~", "1234567890-=[]\\;',./`") { keys[shifted] = (keys[base]!.0, true) }
        return keys
    }()
    static let shifted: [Character: Character] = Dictionary(uniqueKeysWithValues: zip("1234567890-=[]\\;',./`", "!@#$%^&*()_+{}|:\"<>?~"))

    /// A character of typed text as a keystroke, or nil when only inserting it as text can carry it.
    static func stroke(typing character: Character) -> Stroke? {
        if character == "\n" || character == "\r" || character == "\r\n" { return Stroke(code: 36, characters: "\r", ignoring: "\r") }
        if character == "\t" { return Stroke(code: 48, characters: "\t", ignoring: "\t") }
        let text = String(character)
        if let place = layout[character] {
            return Stroke(code: place.0, characters: text, ignoring: text, flags: place.1 ? .shift : [])
        }
        // Control characters and the private range AppKit keeps for function keys would be read as commands.
        if character.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F || (0xF700 ... 0xF8FF).contains($0.value) }) {
            return nil
        }
        return Stroke(code: 0, characters: text, ignoring: text)
    }

    static func chord(_ text: String) throws -> Chord {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        var words = trimmed.components(separatedBy: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        // A plus sign can be the key itself: "+", "Shift++".
        if trimmed == "+" { words = ["+"] } else if trimmed.hasSuffix("++") { words = Array(words.dropLast(2)) + ["+"] }
        guard let name = words.last, !name.isEmpty, !trimmed.isEmpty else { throw unknown(text) }
        var chord = Chord(modifiers: [], stroke: nil)
        for word in words.dropLast() {
            guard let modifier = modifiers[word.lowercased()] else { throw unknown(text) }
            if !chord.modifiers.contains(modifier) { chord.modifiers.append(modifier) }
        }
        if let modifier = modifiers[name.lowercased()] {
            if !chord.modifiers.contains(modifier) { chord.modifiers.append(modifier) }
            return chord
        }
        var flags = chord.modifiers.reduce(into: NSEvent.ModifierFlags()) { $0.insert($1.flags) }
        if name.count > 1, let key = named[name.lowercased()] {
            var characters = key.1, ignoring = key.1
            if key.0 == 48, flags.contains(.shift) { characters = "\u{19}"; ignoring = "\u{19}" }
            if key.2 { flags.insert(.function) }
            if (123 ... 126).contains(key.0) { flags.insert(.numericPad) }
            chord.stroke = Stroke(code: key.0, characters: characters, ignoring: ignoring, flags: flags)
            return chord
        }
        guard name.count == 1, let character = name.first else { throw unknown(text) }
        guard let place = layout[character] else {
            chord.stroke = Stroke(code: 0, characters: name, ignoring: name, flags: flags)
            return chord
        }
        let code = place.0
        if place.1, !chord.modifiers.contains(Keys.shift) {
            chord.modifiers.append(Keys.shift)
            flags.insert(.shift)
        }
        // What the key gives with Shift on a US keyboard: "Shift+a" is "A", "Shift+1" is "!".
        let base = character.lowercased().first ?? character
        var typed = base
        if flags.contains(.shift) { typed = base.isLetter ? (base.uppercased().first ?? base) : (shifted[base] ?? base) }
        var characters = String(typed)
        if flags.contains(.control), let ascii = typed.uppercased().unicodeScalars.first?.value, (64 ... 95).contains(ascii) {
            characters = String(UnicodeScalar(UInt8(ascii - 64)))
        }
        chord.stroke = Stroke(code: code, characters: characters, ignoring: String(typed), flags: flags)
        return chord
    }

    static func unknown(_ text: String) -> BrowserError {
        .unsupported("\"\(text)\" is not a key this browser knows. Name keys as the DOM does, such as Enter, Tab, Escape, Backspace, "
                     + "Delete, ArrowDown, PageUp, Home, F5, a or 1, with modifiers before them: Meta+a, Shift+Tab, Control+Enter.")
    }
}

/// Hands the page's messages to the tab without holding on to it: the content controller keeps its handlers.
@MainActor private final class Relay: NSObject, WKScriptMessageHandler {
    weak var tab: BrowserTab?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        tab?.received(message)
    }
}

/// One wait for a navigation the tab started: open, back, forward or reload.
@MainActor private final class Watch {
    var target: WKNavigation?
    var started = false
    var committed = false
    var finished = false
    /// The navigation was cancelled. Another one that starts next is followed in its place.
    var superseded = false
    var failure: BrowserError?
    /// Where the load that failed on the way went.
    var unreached: URL?
    /// Why a main-frame navigation was refused while this one waited.
    var refusal: String?
    var download: String?
    /// What it opened is saved as a file: the tab stays where it was, and nothing went wrong.
    var settled = false
    let begun = ContinuousClock.now
    init(_ target: WKNavigation?) { self.target = target }
}

/// A value from the page, which WebKit gives on the main actor and the tab reads there.
private struct Unchecked: @unchecked Sendable {
    let value: Any?
}

/// Whether a script came back, and whether it said that something moved.
@MainActor private final class Answered { var done = false, moving = false }

/// What a page answered to `whileHere`, once it has.
@MainActor private final class Reply { var result: Result<Bool, Error>? }

/// Someone who waits for the page to do something, or for a time to pass, whichever comes first.
@MainActor private final class Waiter {
    private var continuation: CheckedContinuation<Void, Never>?
    private var gone = false
    func wait(_ given: CheckedContinuation<Void, Never>) {
        if gone { given.resume() } else { continuation = given }
    }
    func go() {
        gone = true
        continuation?.resume()
        continuation = nil
    }
}

/// The answer of one script call, given once: by WebKit, or by the clock when the page does not answer.
@MainActor private final class Answer {
    var continuation: CheckedContinuation<Unchecked, Error>?
    var timer: Task<Void, Never>?
    func give(_ result: Result<Unchecked, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timer?.cancel()
        continuation.resume(with: result)
    }
}

/// One of a chat's tabs: a web view with its own history, in its project's website data store.
@MainActor final class BrowserTab: NSObject {
    let chat: UUID
    let project: String
    /// `t1`, `t2`, …: the name the person and the agent know the tab by.
    let name: String
    let webView: WKWebView
    weak var pointer: BrowserPointer?
    /// The agent fills in a form in one step: its pointer goes from field to field with shorter glides.
    var brisk = false
    /// Called after the URL, title, loading state or icon changes.
    var changed: (() -> Void)?
    /// Asked before every main-frame navigation, the page's own links too. False stops it.
    var admit: ((URL) async -> Bool)?
    /// The person clicked or typed in the page: the hub hands the browser to them.
    var userActed: (() -> Void)?
    /// Asked first about the person's click or key in the page: true keeps it from the page, such as while the hub
    /// asks whether to take over. A ⌘-click or middle-click that may open a tab is asked about only once no tab came
    /// of it.
    var userPressed: ((BrowserPress) -> Bool)?
    /// Asked as the person's scroll in the page starts: true keeps it from the page, while the agent works there.
    var userScrolled: (() -> Bool)?
    /// Asked before the engine's click and before each character it types: false stops the step there. The hub
    /// waits in it while the person is asked whether to take over, so that nothing reaches the page meanwhile.
    var proceeds: @MainActor () async -> Bool = { true }
    /// The page opens a window (a link to a new window, `window.open`): the web view of the tab made for it, made
    /// from WebKit's configuration, or nil when there is no room for another tab.
    var opening: ((WKWebViewConfiguration, WKNavigationAction) -> WKWebView?)?
    /// The person's ⌘-click (in front with Shift) or middle-click on a link: true when a tab opened for it.
    var newTab: ((URL, Bool) -> Bool)?
    /// A window the page's script opened asked to close.
    var closing: (() -> Void)?
    /// The page opened a dialog: whoever has the browser answers it, and the page waits until then. Nil: nobody is
    /// there, so an alert is closed and a question is answered Cancel.
    var asks: ((BrowserDialog) async -> BrowserDialog.Answer)?
    /// The page is about to be left: what it still asks is over.
    var leaves: (() -> Void)?
    /// The page's file field was clicked: whose page it is, and whether it takes several files, and folders. The files
    /// the person chose, or nil.
    var chooses: ((String, Bool, Bool) async -> [URL]?)?
    /// Whether a file the page offers may be saved for the person, and the download that came of it: false when nobody
    /// takes it. True with it: the person chose it in the page's menu.
    var offers: (() -> Bool)?
    var saves: ((WKDownload, Bool) -> Bool)?
    /// The site wants a user name and password: its name, whether they would go unencrypted, and whether the last ones
    /// were wrong.
    var signs: ((String, Bool, Bool) async -> BrowserDialog.Answer)?
    /// Whether the agent is at work in the tab.
    var agents: (() -> Bool)?
    /// What the person signed in with, by site, while the tab stays on it. Only in memory.
    private var passes: [String: URLCredential] = [:]
    /// The sites the person did not sign in to, until the next page.
    private var unsigned: Set<String> = []
    private var signing = false
    /// Whether the page that is about to load is the person's own step.
    var persons: (() -> Bool)?
    /// Whether the page that is about to load is waited for as the person's own is.
    var patient: (() -> Bool)?
    /// A page did not come, and why. `asked`: by `open` or the like, which throws it as well; else a link or a script of the
    /// page's was to open it.
    var failed: ((_ url: URL, _ why: String, _ asked: Bool) -> Void)?
    /// Block Internet kept a load of the page's back.
    var keptOut: ((URL) -> Void)?
    /// The page loaded something from there, or sent something to it.
    var went: ((URL) -> Void)?
    /// How often it has set out for another page. What a page's own document came from is known before the page is there (`generation`).
    private(set) var trips = 0
    /// A page is there, in place of the one before.
    var landed: ((URL) -> Void)?
    /// Whether macOS is what keeps the app from a device (`LocalNetworkAsk`).
    var held: ((URL) async -> Bool)?
    /// The tab a page opened this one from. Such a tab may close itself.
    private(set) var openedByPage = false
    /// The history and scroll position, kept by `close` for Reopen Closed Tab.
    private(set) var kept: Any?
    /// The person pressed a key or a button in the page a moment ago.
    var lastActed: ContinuousClock.Instant? { surface.lastPersonEvent }
    var personLately: Bool { surface.lastPersonEvent.map { ContinuousClock.now - $0 < .seconds(1) } ?? false }
    private(set) var url: URL?
    private(set) var title = ""
    private(set) var loading = false
    /// Raised by every main-frame commit. Refs from an older snapshot are stale.
    private(set) var generation = 0
    /// The highest ref the pages of this tab have given: the next page counts on from it (`PageScripts.evaluator`).
    var refs = 0
    /// Every error and exception the page has reported, so that a reply can say how many are new.
    private(set) var errorCount = 0
    /// Console lines let go since `takeConsole` because more than the limit came in.
    private(set) var droppedLines = 0
    /// WebKit reports the page's requests to the tab. False where it has no way to.
    private(set) var watchesRequests = false
    /// Set by `close`. Nothing is done afterwards.
    private(set) var closed = false
    /// The size the page is laid out at. The pane honours it, and so does the tab's own window.
    private(set) var layout = BrowserViewport.fit
    /// The pane's view while it holds the web view.
    weak var holder: (any BrowserPageHolder)?
    /// The size the page last had while it fitted the pane, which it gets back when it fits again away from the pane.
    private(set) var fitted: NSSize?
    /// The page's icon, small, for its tab in the strip. Nil: the page has none, or it is not known yet.
    private(set) var icon: NSImage?

    /// Lays the page out at another size: the pane that holds the web view places it again, and while no pane
    /// does, the tab's own window takes the size.
    func resize(_ layout: BrowserViewport) {
        guard !closed, layout != self.layout else { return }
        if self.layout.size == nil, let size = Self.usable(webView.frame.size) { fitted = size }
        self.layout = layout
        if webView.superview === parking {
            window.setContentSize(parkingSize)
            webView.frame = parking.bounds
        } else if webView.superview == nil {
            webView.setFrameSize(parkingSize)
        } else {
            holder?.layoutChanged()
        }
        // The page lays itself out again and may run its own code for it: settling waits for that.
        stepped()
        changed?()
    }

    /// The engine's own world: the page cannot see it, so it cannot fake what is posted from it.
    static let engineWorld = WKContentWorld.world(name: "Shellstar Engine")
    static let consoleLimit = 500
    static let lineLimit = 2000
    /// The page counts as settled once what a step set going has ended and nothing more has happened for this long.
    static let quiet = Duration.milliseconds(50)
    /// A request open longer than this, such as a long poll, no longer holds up settling. An answer awaited from a socket
    /// or a worker, which may never come, holds it up for `longAnswer`.
    static let longRequest = Duration.seconds(3), longAnswer = Duration.seconds(1)
    /// What the page begins this soon after a step is the step's doing; and so is what it begins this soon after
    /// something of the step's has ended, as a request does that needs the answer of the one before it.
    static let reach = Duration.milliseconds(600), sequel = Duration.milliseconds(200)
    /// So often a page may ask for one thing with no step before it, and again and again after one, before it counts as
    /// asking on its own.
    static let ownRequests = 2, sequelRequests = 3
    /// How long a page that has loaded may go on asking for its data before the reply is made all the same.
    static let afterLoad = Duration.seconds(5)
    /// A script that has not answered by then has gone wrong.
    static let scriptLimit = Duration.seconds(30)
    /// The viewport the agent gets while no pane holds the web view.
    static let standardSize = NSSize(width: 1280, height: 800)

    private let surface: BrowserWebView
    /// The tab's own window, never shown: events need one, and the agent goes on while the pane is closed.
    private let window: BrowserHomeWindow
    private let parking: NSView
    private var observations: [NSKeyValueObservation] = []
    private var lines: [BrowserConsoleLine] = []
    private var traffic = BrowserTraffic()
    private let loads = BrowserLoadWatch()
    /// When the latest main-frame navigation began: requests from before it that are still under way belong to the
    /// document it replaces.
    private var navigationBegun: ContinuousClock.Instant?
    /// The last URLs the page's Content Security Policy refused, so that an element's word about one is not said twice.
    private var refused: [String] = []
    private static let remembered = 50
    private var watches: [Watch] = []
    /// The main-frame navigation in progress.
    private var current: WKNavigation?
    /// Set while the chat has Block Internet: the tab's pages reach this Mac alone. See `BrowserWall`.
    private(set) var wall: BrowserWall?
    /// Whether the wall's rules are on the web view, and what they do not reach is off.
    private var ruled = false, sealed = false
    /// Which of the wall's rules those are (`BrowserWall.edition`).
    private var edition = 0
    /// Navigations waiting for `admit`: the person may be asked, and that is not loading time.
    private var deciding = 0
    private var lastActivity = ContinuousClock.now
    /// Something under way in the page that a step set going, and how long it may hold up settling.
    private struct Work {
        let begun: ContinuousClock.Instant
        let limit: Duration
    }
    /// The fetches and XHRs, short timers, and answers awaited from sockets and workers, by the page's own id; scripts,
    /// style sheets and frames by WebKit's.
    private var work: [String: Work] = [:]
    /// Until when what the page begins is the last step's doing, and until when it is what came of that.
    private var stepUntil = ContinuousClock.now, sequelUntil = ContinuousClock.now
    /// How often the page began each thing with no step before it, and how often in a row after the last step's own work:
    /// a page that asks its server on and on is not at work for it.
    private var own: [String: Int] = [:], sequels: [String: Int] = [:]
    /// The documents that have gone, the last ones, by the page's own id for them.
    private var gone: [String] = []
    /// Raised by everything that happens in the page. Whoever waits for quiet is woken by it.
    private var happened = 0
    private var waiters: [Waiter] = []
    /// A script asks the page whether it has run what it had waiting.
    private var asking = false
    /// The page still had something under way when settling ran out of time.
    private(set) var restless = false
    /// Nothing that a step set going is under way, however long it takes.
    var idle: Bool { !webView.isLoading && work.isEmpty }
    /// Trusted keyup, mousedown and mouseup events the page saw, counted in the engine's world.
    private var keyups = 0
    private var mousedowns = 0, mouseups = 0
    /// How often the page took text in one piece longer than a key's.
    private var inputs = 0
    /// The page had no use for the agent's latest key: neither it nor WebKit did anything with it.
    private(set) var unusedKey = false
    /// How many keyups there are once a key is let go that the page had not answered for in time.
    private var keysOut: Int?
    /// The document in which keyups did not come back, so that keys there do not wait for them again.
    private var keylessGeneration: Int?
    /// The document that has sent one back.
    private var keyedGeneration: Int?
    private var eventNumber = 0
    private var lastCrash: ContinuousClock.Instant?
    /// The tab is ending the page's process itself.
    private var ending = false
    private var acceptedCertificates: Set<String> = []
    /// The icons of the origins the tab has shown, as their pages gave them, the newest last.
    private var icons: [Icon] = []
    /// Which of the page's answers `icon` was made from.
    private var shownIcon: Int?
    private var iconRead: Task<Void, Never>?
    /// The main document came from a server, which can be asked for its icon. A page made from a string has none.
    private var served = false
    /// The icon's requests: by address until WebKit reports them, then by load. They are the app's, not the page's,
    /// and stay out of its requests and its console.
    private var iconAddresses: Set<String> = []
    private var iconLoads: Set<UInt64> = []
    private var dialogs = Dialogs()

    /// What the page that is there now did with dialogs. A page can open one after another without end, and does nothing
    /// else meanwhile, not even going to another page.
    private struct Dialogs {
        /// The page they are of, by `generation`.
        var page = -1
        var count = 0
        /// How many came one right after another, up to the last.
        var streak = 0
        /// Those on their way to an answer.
        var open = 0
        var last: ContinuousClock.Instant?
        /// The person wants no more of them, or the page is being left.
        var silent = false, leaving = false
    }
    /// From this many in a row on, the page's dialogs are answered slower, so that one that never ends does not hold up
    /// the app.
    static let freeDialogs = 10
    static let dialogPause = Duration.milliseconds(250)
    /// The page opens one dialog after another.
    var loopsDialogs: Bool {
        dialogs.page == generation && dialogs.streak > Self.freeDialogs && dialogs.last.map { ContinuousClock.now - $0 < .seconds(2) } == true
    }
    /// The page's further dialogs are not shown, until another page is there.
    func silence() { dialogs.silent = true }

    convenience init(chat: UUID, project: String, store: WKWebsiteDataStore, name: String = "t1") {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        self.init(chat: chat, project: project, name: name, configuration: configuration, page: false)
    }
    /// A tab for a window a page opens, from the configuration WebKit hands over: it keeps the opener's data store
    /// and the link to the opener that `window.opener` and `postMessage` need.
    /// What the tab adds to WebKit's user agent: Safari's version and name, in Safari's own words, then Shellstar.
    /// Without Safari's words, sites that look for a browser they know serve their plain pages of long ago: Google
    /// its search page with grey buttons and no search box of today.
    static let userAgentName = "Version/\(safariVersion) Safari/605.1.15 Shellstar"
    /// Safari's version on this Mac, as its user agent gives it: major and minor. Safari is the system's, so its
    /// version is the system's where its bundle cannot be read.
    static var safariVersion: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let bundled = Bundle(path: "/Applications/Safari.app")?.infoDictionary?["CFBundleShortVersionString"] as? String
        return version(bundled) ?? "\(os.majorVersion).\(os.minorVersion)"
    }
    /// The first two numbers of a version, such as 27.3 of 27.3.1. Nil: no version.
    static func version(_ text: String?) -> String? {
        let parts = (text ?? "").split(separator: ".").prefix(2)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) else { return nil }
        return parts.count == 1 ? "\(parts[0]).0" : parts.joined(separator: ".")
    }

    convenience init(chat: UUID, project: String, name: String, opened configuration: WKWebViewConfiguration) {
        self.init(chat: chat, project: project, name: name, configuration: configuration, page: true)
    }
    private init(chat: UUID, project: String, name: String, configuration: WKWebViewConfiguration, page: Bool) {
        self.chat = chat
        self.project = project
        self.name = name
        openedByPage = page
        configuration.applicationNameForUserAgent = Self.userAgentName
        // A page in a hidden pane must not start making sound. A trusted click still counts as the person's gesture.
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        // A tab out of sight, in the pane's background or parked while the pane is closed, keeps its page's timers
        // going, slower. WebKit's own choice for a web view in a window never shown is to suspend it: a page that
        // polls stops, and the agent reads what it showed minutes ago.
        configuration.preferences.inactiveSchedulingPolicy = .throttle
        // A controller of its own: the one WebKit hands over for a new window is the opener's, and closing this tab
        // would take the opener's scripts and handlers with it.
        let scripts = WKUserContentController()
        configuration.userContentController = scripts
        if !PageScripts.library.isEmpty {
            scripts.addUserScript(WKUserScript(source: PageScripts.library, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: PageScripts.world))
        }
        scripts.addUserScript(WKUserScript(source: Self.pageHooks.replacingOccurrences(of: "shellstar-copies", with: copySign), injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        scripts.addUserScript(WKUserScript(source: Self.engineHooks, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.engineWorld))
        let frame = NSRect(origin: .zero, size: Self.standardSize)
        surface = BrowserWebView(frame: frame, configuration: configuration)
        surface.isInspectable = true
        webView = surface
        window = BrowserHomeWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        surface.home = window
        parking = NSView(frame: frame)
        window.contentView = parking
        super.init()
        let relay = Relay()
        relay.tab = self
        scripts.add(relay, contentWorld: .page, name: "shellstarPage")
        scripts.add(relay, contentWorld: Self.engineWorld, name: "shellstarEngine")
        surface.navigationDelegate = self
        surface.uiDelegate = self
        loads.tab = self
        watchesRequests = BrowserLoadWatch.attach(loads, to: surface)
        surface.personActed = { [weak self] in
            self?.userActed?()
            Task { await self?.copies(false) }
        }
        surface.holdsBack = { [weak self] press in self?.userPressed?(press) ?? false }
        surface.holdsScroll = { [weak self] in self?.userScrolled?() ?? false }
        observations = [
            surface.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } },
            surface.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } },
            surface.observe(\.isLoading) { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } },
        ]
        park()
    }

    // MARK: Navigation

    /// Loads the URL and waits for the page to settle, at most `timeout`. Time spent waiting for `admit`, which
    /// may ask the person, does not count: the hub has a limit of its own for that.
    func open(_ url: URL, timeout: Duration = .seconds(20)) async throws {
        try usable()
        guard let scheme = url.scheme?.lowercased(), Self.mainSchemes.contains(scheme) else {
            throw BrowserError.navigation(Self.schemeWords(url))
        }
        await leave()
        let navigation: WKNavigation?
        if url.isFileURL {
            let folder = URL(fileURLWithPath: project, isDirectory: true).standardizedFileURL
            let inside = url.standardizedFileURL.path.hasPrefix(folder.path + "/")
            navigation = webView.loadFileURL(url, allowingReadAccessTo: inside ? folder : url.deletingLastPathComponent())
        } else {
            navigation = webView.load(URLRequest(url: url, timeoutInterval: Self.interval(waits ? Self.patience : .seconds(60))))
        }
        try await follow(navigation, timeout: timeout)
    }
    func back(timeout: Duration = .seconds(10)) async throws {
        try usable()
        guard webView.canGoBack else { throw BrowserError.navigation("There is no earlier page to go back to.") }
        await leave()
        try await follow(webView.goBack(), timeout: timeout)
    }
    func forward(timeout: Duration = .seconds(10)) async throws {
        try usable()
        guard webView.canGoForward else { throw BrowserError.navigation("There is no later page to go forward to.") }
        await leave()
        try await follow(webView.goForward(), timeout: timeout)
    }
    func reload(timeout: Duration = .seconds(20)) async throws {
        try usable()
        guard webView.url != nil else { throw BrowserError.navigation("There is no page to reload.") }
        await leave()
        try await follow(webView.reload(), timeout: timeout)
    }
    /// Brings back a tab's page with its history, as `kept` or `webView.interactionState` had it.
    func restore(_ state: Any, timeout: Duration = .seconds(20)) async throws {
        try usable()
        webView.interactionState = state
        try await follow(nil, timeout: timeout)
    }
    /// Before another page loads: what the page still asks is answered Cancel. One that asks on and on would never let
    /// the next page come, so its process ends. A page that shows no dialog is left alone, and this does not wait.
    private func leave() async {
        guard dialogs.page == generation, let last = dialogs.last, dialogs.open > 0 || ContinuousClock.now - last < .seconds(2) else { return }
        dialogs.leaving = true
        leaves?()
        guard await !answers(within: .milliseconds(600)), !closed else { return }
        endProcess()
        await until(.seconds(1)) { !self.ending }
        ending = false
    }
    /// Whether the page gets to run a script at all.
    private func answers(within limit: Duration) async -> Bool {
        let answered = Answered()
        webView.callAsyncJavaScript("return 1", arguments: [:], in: nil, in: Self.engineWorld) { _ in
            MainActor.assumeIsolated { answered.done = true }
        }
        await until(limit) { answered.done }
        return answered.done
    }
    /// Ends the page's web process, which WebKit starts again for the next page. False where WebKit has no such thing.
    @discardableResult
    private func endProcess() -> Bool {
        let selector = NSSelectorFromString("_killWebContentProcessAndResetState")
        guard webView.responds(to: selector) else { return false }
        ending = true
        webView.perform(selector)
        return true
    }

    // MARK: Block Internet

    /// Block Internet for the tab's pages: on with a wall, off with nil. It counts for the next page; for the one that
    /// is open, see `enclose`.
    func setWall(_ wall: BrowserWall?) {
        guard !closed, wall !== self.wall else { return }
        self.wall = wall
        wall?.refresh()
        sealed = BrowserWall.seal(webView.configuration.preferences, wall != nil)
        // Sites on the internet open here, and macOS warns of the harmful ones.
        if wall?.sites != nil { webView.configuration.preferences.isFraudulentWebsiteWarningEnabled = true }
        surface.walled = wall != nil
        // A hard press on a link shows its page in a view of the system's.
        surface.allowsLinkPreview = wall == nil
        let scripts = webView.configuration.userContentController
        ruled = false
        // The rules of the wall before stay on the page that is open until these are made.
        if wall == nil || wall?.list != nil { scripts.removeAllContentRuleLists() }
        if let list = wall?.list {
            scripts.add(list)
            ruled = true
        }
        edition = wall?.edition ?? 0
    }
    /// Puts the wall's rules on the page that is open, as soon as they are made.
    func raiseWall() async { if let wall { _ = await stands(wall) } }
    /// Whether the wall stands, once its rules have been made. Without it no page loads.
    private func stands(_ wall: BrowserWall) async -> Bool {
        // The person has given this Mac another name meanwhile, or taken one away.
        if wall.sites == nil, LocalNames.asks() {
            deciding += 1
            await LocalNames.look()
            deciding -= 1
            guard !closed, self.wall === wall else { return false }
        }
        wall.refresh()
        if edition != wall.edition { ruled = false }
        if !ruled {
            let made = wall.edition
            deciding += 1
            let list = await wall.rules()
            deciding -= 1
            guard let list, !closed, self.wall === wall else { return false }
            if !ruled {
                webView.configuration.userContentController.removeAllContentRuleLists()
                webView.configuration.userContentController.add(list)
            }
            ruled = true
            edition = made
        }
        return sealed
    }
    /// The page that was open as Block Internet was switched on ends, with all it had begun: one of this Mac opens
    /// again, one from elsewhere does not, and its address comes back. The way back stays, but not the earlier pages
    /// that WebKit keeps whole for it, which still have what is off now.
    func enclose() -> URL? {
        guard let wall, !closed, let there = webView.url ?? url else { return nil }
        let stays = wall.allows(there), state = webView.interactionState
        webView.stopLoading()
        let ended = endProcess()
        Task { [weak self] in
            await self?.until(.seconds(1)) { self?.ending != true }
            guard let self, !self.closed else { return }
            self.ending = false
            if !stays {
                // Without WebKit's way to end a page, an empty one takes its place.
                if !ended { try? await self.open(URL(string: "about:blank")!) }
            } else if !ended {
                try? await self.reload()
            } else if there.isFileURL {
                try? await self.open(there)
            } else {
                if let state { try? await self.restore(state) }
            }
            guard !self.closed else { return }
            await self.webView.configuration.websiteDataStore.removeData(ofTypes: [WKWebsiteDataTypeMemoryCache], modifiedSince: .distantPast)
        }
        return stays ? nil : there
    }
    /// WebKit kept a load of the page's back: the console says so, in place of the element's own word.
    private func withheld(_ address: URL) {
        guard !closed, let wall else { return }
        // A name of this Mac's that no page was opened by yet is let through the next time.
        Task { await LocalNames.look(at: address) }
        policyRefused(address.absoluteString, level: "error",
                      text: "Not loaded, as \(wall.sites == nil ? "Block Internet is on" : "its site is blocked") for this chat: \(BrowserNetwork.shown(address.absoluteString))")
        keptOut?(address)
    }

    /// Waits until what the last step set going has come to its end, at most `timeout`: the page has loaded and has run
    /// what it had waiting, nothing the step began is under way (a request, a script, a short timer, a transition), and
    /// nothing more has happened for a moment. There is no fixed time to wait: a page that does nothing is done at once,
    /// and one that takes long is waited for. `restless` says afterwards whether it still had something under way.
    func settle(timeout: Duration = .seconds(5)) async {
        let clock = ContinuousClock(), deadline = clock.now + timeout
        var turns = 0, blocked = false
        restless = false
        while !closed, !Task.isCancelled {
            // A page waiting for the person's answer is as settled as it gets for now.
            if deciding > 0 || dialogWords != nil { return }
            let now = clock.now
            guard now < deadline else {
                // Between two requests of one that asks on and on nothing is under way for a moment.
                restless = busy(at: now) || blocked || now - lastActivity < Self.quiet
                return
            }
            if busy(at: now) {
                await change(within: min(.milliseconds(250), deadline - now))
                continue
            }
            let before = happened
            let moving = await turned(by: deadline)
            blocked = moving == nil
            guard let moving, happened == before else { continue }
            // A transition that has ended may set off the next one. One after another without end is no work.
            turns += 1
            if moving, turns < 4 { continue }
            let left = Self.quiet - (clock.now - lastActivity)
            if left > .zero { await change(within: min(left, max(.zero, deadline - clock.now))) }
            if happened == before, !busy(at: clock.now) { return }
        }
    }
    /// Lets the page run what it has waiting: its queued messages and timers of no time, two frames, and transitions that
    /// end soon. Whether there were any of those. Nil when it did not get there: another page came, or the time ran out.
    private func turned(by deadline: ContinuousClock.Instant) async -> Bool? {
        let clock = ContinuousClock(), answer = Answered()
        asking = true
        defer { asking = false }
        // A page that gets no frames now is not waited on for them at each step.
        let patience = late ? 100 : 1000, page = generation
        webView.callAsyncJavaScript(Self.turnScript, arguments: ["patience": patience], in: nil, in: Self.engineWorld) { [weak self] result in
            MainActor.assumeIsolated {
                let told = (try? result.get()) as? [Any] ?? []
                answer.moving = (told.first as? NSNumber)?.intValue ?? 0 > 0
                answer.done = true
                if let self, self.generation == page, told.count == 2, let drew = told[1] as? Bool {
                    // Without its frames now, the page is asked once more, and tells when they come.
                    if !drew, self.drawing == .done { self.draw() }
                    self.drawing = drew ? .done : .late
                }
                self?.wake()
            }
        }
        while !closed, !Task.isCancelled, !answer.done, !webView.isLoading, dialogWords == nil, clock.now < deadline {
            await change(within: min(.milliseconds(100), deadline - clock.now))
        }
        return answer.done ? answer.moving : nil
    }
    static let turnScript = #"""
        const channel = new MessageChannel();
        await new Promise((done) => {
          let left = 3;
          channel.port1.onmessage = () => { if (--left) channel.port2.postMessage(0); else done() };
          channel.port2.postMessage(0);
        });
        channel.port1.close();
        if (document.visibilityState !== 'visible') return [0];
        const wait = (time) => new Promise((done) => setTimeout(done, time));
        const frames = new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(() => done(true))));
        const drew = await Promise.race([frames, wait(patience).then(() => false)]);
        const moving = document.getAnimations().filter((each) => {
          if (each.playState !== 'running' || !each.effect) return false;
          const left = each.effect.getComputedTiming().endTime - (each.currentTime || 0);
          return left > 0 && left <= 600;
        });
        if (moving.length) await Promise.race([Promise.allSettled(moving.map((each) => each.finished)), wait(700)]);
        return [moving.length, drew];
        """#

    /// Suspends until something happens in the page, or for `limit`.
    private func change(within limit: Duration) async {
        guard limit > .zero, !Task.isCancelled else { return }
        let waiter = Waiter()
        waiters.append(waiter)
        let timer = Task {
            try? await Task.sleep(for: limit)
            waiter.go()
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { waiter.wait($0) }
        } onCancel: {
            Task { @MainActor in waiter.go() }
        }
        timer.cancel()
        waiters.removeAll { $0 === waiter }
    }
    private func wake() {
        for waiter in waiters { waiter.go() }
    }

    // MARK: In view for the agent

    /// How long a page still counts as in view after the agent's last command there: as long as the light round it says
    /// that the agent was just there. Its next command comes once the model has thought.
    static let attention = Duration.seconds(BrowserGlowView.resting)
    private var attending = 0
    private var parting: Task<Void, Never>?
    /// WebKit is to take the page for one in view, wherever it is.
    private(set) var attended = false

    /// The agent begins something in the page, which runs until `unattend` as it would beside the chat: also with
    /// the pane closed, the app hidden or in the Dock, or its window behind another one. Without this WebKit gives such a page no animation
    /// frames, and what it draws by them, or shows once a transition ends, never comes. A page that stood still until
    /// now draws itself once before this returns: on a Mac that a model keeps busy that can take a while. False when it
    /// has not in `drawingLimit`: what waits for a frame may be missing then.
    @discardableResult
    func attend() async -> Bool {
        attending += 1
        parting?.cancel()
        parting = nil
        guard !closed else { return true }
        if !attended {
            holder?.lendIfPutAway()
            let seen = webView.window.map { $0.isVisible && $0.occlusionState.contains(.visible) } == true
            attended = true
            attentionChanged()
            if !seen, url != nil, !loading { draw() }
        }
        let clock = ContinuousClock(), deadline = clock.now + drawingLimit
        while drawing == .asked, !closed, !Task.isCancelled, clock.now < deadline { await change(within: min(.milliseconds(100), deadline - clock.now)) }
        // Nobody waits so long for it again until it has come: with the display asleep no page gets a frame.
        if drawing == .asked { drawing = .late }
        return drawing == .done
    }
    /// How long a page that comes into view may take to draw itself. The checks make it shorter.
    var drawingLimit = Duration.seconds(2)
    /// Whether the page has drawn itself since it came into view, or since a step in it: asked for, done, or not come in time.
    private enum Drawing { case done, asked, late }
    private var drawing = Drawing.done
    /// The page has not drawn itself, though it was given its time.
    var late: Bool { drawing == .late }
    private func draw() {
        drawing = .asked
        let page = generation
        webView.callAsyncJavaScript(Self.frameScript, arguments: [:], in: nil, in: Self.engineWorld) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.generation == page else { return }
                self.drawing = .done
                self.wake()
            }
        }
    }
    /// The agent is done with what it began. After a while without another command the page is slowed down again where
    /// nobody sees it, so that a page nobody uses costs nothing.
    func unattend(after rest: Duration = BrowserTab.attention) {
        attending = max(0, attending - 1)
        guard attending == 0, attended, !closed else { return }
        parting?.cancel()
        parting = Task { [weak self] in
            try? await Task.sleep(for: rest)
            guard !Task.isCancelled, let self, self.attending == 0 else { return }
            self.attended = false
            self.attentionChanged()
        }
    }
    private func attentionChanged() {
        window.attended = attended
        surface.looksForCover(!attended)
        // WebKit asks the view and its window again.
        surface.viewDidUnhide()
    }
    /// Two frames: what the page has waiting for its next one has run by the second. They come once the page has heard
    /// that it is in view, which may be after this has begun.
    static let frameScript = "await new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)));"

    // MARK: Scripts

    /// Runs a function body (`callAsyncJavaScript`) with arguments in the given world, main frame.
    /// A thrown exception becomes `script` with the page's own words, such as "Error: staleRef e5".
    func evaluate(_ body: String, arguments: [String: Any] = [:], in world: WKContentWorld) async throws -> Any? {
        guard !closed else { throw BrowserError.script("The browser tab is closed.") }
        let answer = Answer()
        let result = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Unchecked, Error>) in
            answer.continuation = continuation
            webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: world) { result in
                MainActor.assumeIsolated {
                    switch result {
                    case .success(let value): answer.give(.success(Unchecked(value: Self.plain(value))))
                    case .failure(let error): answer.give(.failure(BrowserError.script(Self.words(of: error))))
                    }
                }
            }
            answer.timer = Task { @MainActor [weak self] in
                let clock = ContinuousClock(), begun = clock.now
                while clock.now - begun < Self.scriptLimit {
                    // Often at first: most scripts have answered by then, and this is over.
                    try? await Task.sleep(for: .milliseconds(clock.now - begun < .seconds(1) ? 100 : 500))
                    guard !Task.isCancelled else { return }
                    guard let self, let words = self.dialogWords else { continue }
                    return answer.give(.failure(BrowserError.dialog(words)))
                }
                answer.give(.failure(BrowserError.timeout("The page's script did not answer within \(Self.span(Self.scriptLimit)).")))
            }
        }
        return result.value
    }

    /// Asks the page something it takes its time to answer, and lets go of it once another page is there, the tab closes or
    /// the caller is called off: a script of a page that has gone may never answer.
    func whileHere(_ ask: @escaping @MainActor () async throws -> Bool) async throws -> Bool {
        let generation = generation, answer = Reply()
        Task {
            do { answer.result = .success(try await ask()) } catch { answer.result = .failure(error) }
            wake()
        }
        while answer.result == nil, !closed, self.generation == generation, !Task.isCancelled { await change(within: .milliseconds(200)) }
        try Task.checkCancellation()
        guard let result = answer.result else { throw BrowserError.script("Another page has come.") }
        return try result.get()
    }

    /// Why the page answers no script now, when a dialog of its is the reason.
    private var dialogWords: String? {
        if loopsDialogs { return "The page opens one dialog after another and does nothing else meanwhile. Open another page, or ask the person." }
        // One of the page before it holds up nothing here.
        guard dialogs.page == generation, dialogs.open > 0, dialogs.last.map({ ContinuousClock.now - $0 > .milliseconds(100) }) == true else { return nil }
        return "The page shows the person a dialog and answers nothing until they have answered it. Wait a moment, then try again."
    }

    // MARK: Input

    /// The name of the event that tells the page's hooks of the agent's steps. The page's own scripts never learn it.
    private let copySign = "shellstar-" + UUID().uuidString.lowercased()
    /// What the page put on the clipboard at the agent's latest step, which the person's clipboard did not get.
    private var copied: String?
    /// Whether the agent's right click met no menu of the page's own.
    func takeMenu() -> Bool {
        defer { surface.menuKept = false; surface.keepsMenu = false }
        return surface.menuKept
    }
    func takeCopied() -> String? {
        defer { copied = nil }
        return copied
    }
    /// From now on, for a few seconds, what the page copies is the agent's; or, when the person acts, no longer.
    private func copies(_ agents: Bool) async {
        _ = try? await evaluate("""
            const tell = (page) => {
              try { page.dispatchEvent(new page.CustomEvent(sign)) } catch (_) {}
              for (let i = 0; i < page.length; i++) { try { if (page[i].document) tell(page[i]) } catch (_) {} }
            };
            tell(window);
            """, arguments: ["sign": copySign + (agents ? "" : "-over")], in: Self.engineWorld)
    }

    /// A trusted click: the pointer glides there, then mouse events go to the web view.
    func click(at point: CGPoint) async { await click(at: point, .plain) }
    /// Of another kind too: twice, with the right button, or the pointer alone.
    /// `struck` says of the element the click is for where it is by now, and once the button is down what the press has met: the
    /// click goes after it. Gives what it met if not that.
    @discardableResult func click(at point: CGPoint, _ how: BrowserClick, struck: (@MainActor (CGPoint, Bool, String?) async -> PagePress?)? = nil) async -> PagePress? {
        guard !closed else { return nil }
        ensureWindow()
        let page = generation
        if let pointer { await pointer.glide(to: point, brisk: brisk) }
        var point = point
        /// Another page may be there by now, as once a click has opened its link. The element is none of that one's, and what it
        /// says of the click counts for nothing.
        var left: Bool { struck != nil && generation != page }
        /// Whether there is something to click. The element may have moved while the pointer was on its way.
        func look(_ pressed: Bool = false, sign: String? = nil) async -> PagePress? {
            guard !closed, let struck else { return nil }
            let place = point, met = await soon { await struck(place, pressed, sign) }
            guard !left else { return nil }
            if let place = met?.place { point = place }
            return met
        }
        let first = await look(sign: copySign)
        if first == nil { await copies(true) }
        // The press shows only for a click that is made: the person may have taken over during the glide.
        guard !closed, !left, first?.gone != true, await proceeds(), !closed, !left else {
            pointer?.rest()
            return closed ? nil : left ? PagePress(under: false) : first?.gone == true ? first : nil
        }
        func location() -> NSPoint { webView.convert(viewPoint(point), to: nil) }
        stepped()
        deliver(mouse(.mouseMoved, at: location()))
        let right = how == .right
        if how == .hover || right && struck != nil {
            // In a window that is not in front WebKit passes over a pointer that only moves, unless a button is down with it.
            if webView.window?.isKeyWindow != true { deliver(mouse(.leftMouseDragged, at: location())) }
            // The page hears of the pointer a moment later, as of any event.
            await until(.milliseconds(60)) { false }
            stepped()
            // The menu's event comes with the press: where the element is by now is asked before it.
            let met = how == .hover ? nil : await look()
            guard how != .hover, !closed, !left, met?.gone != true, await proceeds(), !closed, !left else {
                pointer?.rest()
                return closed || how == .hover ? nil : left ? PagePress(under: false) : met?.gone == true ? met : nil
            }
        }
        // The press shows while the button is down, as it does under a hand.
        let shown = Answered()
        Task {
            shown.done = true
            await pointer?.press()
        }
        /// Whether the page has seen it.
        func down(_ clicks: Int = 1) async -> Bool {
            let before = mousedowns
            deliver(mouse(right ? .rightMouseDown : .leftMouseDown, at: location(), clicks: clicks))
            // The button comes up once the page has seen it go down: what the page does at that comes before the click.
            await until(.milliseconds(300)) { shown.done && self.mousedowns > before }
            guard struck != nil, mousedowns == before else { return mousedowns > before }
            // A page at work meets the press only once it is through, and what is there may be something else by then. Let go now, that would
            // be clicked: the button stays down until the page has seen it. One that answers, and has not, tells of no press at all.
            let through = Answered()
            Task {
                _ = await answers()
                through.done = true
            }
            await until(Self.pressLimit) { through.done || self.mousedowns > before || left }
            await until(.milliseconds(300)) { self.mousedowns > before || left }
            return mousedowns > before
        }
        func up(_ clicks: Int = 1) async {
            let before = mouseups
            deliver(mouse(right ? .rightMouseUp : .leftMouseUp, at: location(), clicks: clicks))
            stepped()
            // WebKit queues events for the page and sends scripts at once: a snapshot right after must see the click.
            await until(.milliseconds(right ? 300 : 600)) { self.mouseups > before }
        }
        surface.keepsMenu = right
        // A page may move as the pointer leaves what it stood on, a row that is taller under it: the button comes up where the
        // element is now, or beside what the press met in its place. A page that has not even seen the press is not asked yet.
        let met = await down() && !right ? await look(true) : nil
        await up()
        // The page's own events say whether it has come: it may have drawn itself anew at the last moment. One that it takes away
        // at the press, as an option of a list, has had what it wants and gets no click.
        var missed: PagePress?
        if let now = await look(true), right || met != nil || now.press != nil {
            let astray = if right { (now.menu ?? now.press).map { $0 != .it } ?? false }
                else if now.press != .it { now.press != nil || !now.under }
                else { now.click != .it && (now.anew || now.click != nil && !now.gone) }
            if astray { missed = now }
        } else if struck != nil, !right, met == nil, !closed, !left {
            missed = PagePress(pressed: true, unheard: true)
        }
        if how == .double, missed == nil, !closed, await look()?.gone != true, await proceeds(), !closed, !left {
            _ = await down(2)
            await up(2)
        }
        stepped()
        pointer?.rest()
        return missed
    }
    /// How long the button stays down for a page that is at work and has not seen the press.
    private static let pressLimit = Duration.seconds(3)
    /// What is asked of the page beside a click, if it answers soon: one that works on at the press does not hold the click up.
    private func soon(_ ask: @escaping @MainActor () async -> PagePress?) async -> PagePress? {
        await withCheckedContinuation { continuation in
            let once = Once(continuation)
            Task { once.give(await ask()) }
            Task {
                try? await Task.sleep(for: .seconds(1))
                once.give(nil)
            }
        }
    }
    @MainActor private final class Once {
        private var continuation: CheckedContinuation<PagePress?, Never>?
        init(_ continuation: CheckedContinuation<PagePress?, Never>) { self.continuation = continuation }
        func give(_ answer: PagePress?) {
            continuation?.resume(returning: answer)
            continuation = nil
        }
    }

    /// Trusted key events for every character, into what has the focus. A character no key can carry is
    /// inserted as text, the way the character palette does. Of a long text only the first characters and the last go by
    /// key, and its lines are inserted whole between them, as dictation does: key by key the page works for each one,
    /// which takes seconds. Where the page takes no text that way, the keys carry it all.
    func type(_ text: String) async {
        guard !closed, !text.isEmpty else { return }
        ensureWindow()
        pointer?.typing()
        stepped()
        PlainTyping.begin(webView)
        defer { PlainTyping.end(webView) }
        let seen = keyups
        var sent = 0
        parts: for part in Self.typed(text) {
            switch part {
            case .keys(let some):
                guard await strike(some, seen: seen, sent: &sent) else { break parts }
            case .whole(let some):
                guard await proceeds(), !closed else { break parts }
                if await insert(some, after: seen + sent) { continue }
                guard await strike(some, seen: seen, sent: &sent) else { break parts }
            }
        }
        guard !closed else { return }
        await caughtUp(seen + sent)
        NSCursor.setHiddenUntilMouseMoves(false)
        stepped()
        pointer?.rest()
    }

    /// A piece of a text to type: by key, or inserted whole.
    enum Typed: Equatable {
        case keys(String)
        case whole(String)
    }
    /// Up to this many characters all go by key. Of a longer text the first `byKey` do, which a field that suggests as
    /// one types gets as from a hand, and the last, after which it has heard of the whole.
    nonisolated static let longText = 60, byKey = 12
    /// The most characters inserted at once: between two pieces the person may take the browser over.
    nonisolated static let pieceLength = 500
    /// How a text is typed. Line breaks and tabs always go by key: an editor makes a new paragraph of the one, and leaves
    /// a field at the other.
    nonisolated static func typed(_ text: String) -> [Typed] {
        guard text.count > longText else { return [.keys(text)] }
        var parts = [Typed.keys(String(text.prefix(byKey)))], piece = ""
        func close() {
            if !piece.isEmpty { parts.append(.whole(piece)) }
            piece = ""
        }
        for character in text.dropFirst(byKey).dropLast() {
            if character.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
                close()
                parts.append(.keys(String(character)))
            } else {
                piece.append(character)
                if piece.count == pieceLength { close() }
            }
        }
        close()
        parts.append(.keys(String(text.suffix(1))))
        return parts
    }
    /// Keys for every character. False when the person took over in between, or the tab closed.
    private func strike(_ text: String, seen: Int, sent: inout Int) async -> Bool {
        for character in text {
            guard !closed else { return false }
            guard await proceeds(), !closed else { return false }
            if let stroke = Keys.stroke(typing: character),
               let down = key(.keyDown, stroke, flags: stroke.flags), let up = key(.keyUp, stroke, flags: stroke.flags) {
                deliver(down)
                deliver(up)
                sent += 1
                // Now and then, wait for the page to catch up, so that long text does not hold the main thread.
                if sent % 24 == 0 { await caughtUp(seen + sent) }
            } else {
                // Inserted text goes to the page at once, ahead of keys that still wait in WebKit's queue.
                await caughtUp(seen + sent)
                surface.insertText(String(character))
            }
            stepped()
        }
        return true
    }
    /// Inserts text at once where the keys go. The page gets `beforeinput` and `input` for it, as for any other entry.
    /// False when it took none of it: only a page that has answered since can say so. One that is busy still has it before it,
    /// and would have the text twice, as would an editor that puts it in by itself, of which no `input` tells.
    private func insert(_ text: String, after keys: Int) async -> Bool {
        await caughtUp(keys)
        // The keys before may still tell of theirs.
        let held = await focusedLength(), told = inputs
        guard !closed else { return true }
        surface.insertText(text)
        stepped()
        await until(.milliseconds(500)) { self.inputs > told }
        if inputs > told { return true }
        guard let now = await focusedLength() else { return true }
        return inputs > told || held.map { $0 >= 0 && now - $0 >= text.utf16.count } == true
    }
    /// How much text the field with the focus has: -1 for none. Nil when the page's scripts do not answer, as while a dialog is open.
    private func focusedLength() async -> Int? { (try? await evaluate(Self.focusedLengthScript, in: Self.engineWorld)) as? Int }
    private static let focusedLengthScript = """
        let at = document.activeElement;
        while (at) {
          let inner = at.shadowRoot && at.shadowRoot.activeElement;
          try { inner = inner || at.contentDocument && at.contentDocument.activeElement } catch (_) {}
          if (!inner) break;
          at = inner;
        }
        if (!at) return -1;
        if (at.isContentEditable) return at.textContent.length;
        return typeof at.value === 'string' ? at.value.length : -1;
        """
    /// Whether the page's scripts run: it has then done all that was inserted before this was asked, but not the keys, which wait
    /// in WebKit's queue for one another. False when none answers, as while a dialog is open.
    private func answers() async -> Bool { (try? await evaluate("return true", in: Self.engineWorld)) as? Bool == true }

    /// One key or combination such as `Enter`, `Shift+Tab`, `Meta+a`.
    func press(_ key: String) async throws {
        try usable()
        let chord = try Keys.chord(key)
        ensureWindow()
        await copies(true)
        try usable()
        // The person may have taken over meanwhile.
        guard await proceeds(), !closed else { return }
        pointer?.typing()
        stepped()
        let seen = keyups, page = generation, unused = surface.unusedKeys
        surface.keyOut = true
        defer { unusedKey = surface.unusedKeys > unused }
        var flags = NSEvent.ModifierFlags()
        for modifier in chord.modifiers {
            flags.insert(modifier.flags)
            if let event = modifierEvent(modifier, flags: flags) { deliver(event) }
        }
        if let stroke = chord.stroke, let down = self.key(.keyDown, stroke, flags: stroke.flags.union(flags)),
           let up = self.key(.keyUp, stroke, flags: stroke.flags.union(flags)) {
            deliver(down)
            deliver(up)
        }
        for modifier in chord.modifiers.reversed() {
            flags.remove(modifier.flags)
            if let event = modifierEvent(modifier, flags: flags) { deliver(event) }
        }
        // Every key let go, modifiers too, comes back as a keyup.
        let count = seen + (chord.stroke == nil ? 0 : 1) + chord.modifiers.count
        await caughtUp(count)
        // A document that sends no keyups has done with the key once it answers.
        if keyups < count, keylessGeneration == page { _ = await answers() }
        // Of a page that stands still the key is out until it goes on (`received`) or another page comes.
        if keyups >= count || keylessGeneration == page || generation != page { surface.keyOut = false } else { keysOut = count }
        NSCursor.setHiddenUntilMouseMoves(false)
        stepped()
        pointer?.rest()
    }

    /// Scrolls by points, at a point of the viewport or its middle. Positive values scroll toward the end of
    /// the page, as `window.scrollBy` does. A page that keeps the wheel to itself is scrolled by script.
    func scroll(by delta: CGVector, at point: CGPoint? = nil) async {
        guard !closed else { return }
        ensureWindow()
        let size = viewport
        let at = point ?? CGPoint(x: size.width / 2, y: size.height / 2)
        let place: [String: Any] = ["x": at.x, "y": at.y, "dx": delta.dx, "dy": delta.dy]
        let before = await scrollState(at: at)
        let room = (try? await evaluate(Self.roomScript, arguments: place, in: Self.engineWorld)) as? Bool
        if let event = wheel(delta, at: at) { deliver(event) }
        stepped()
        // Without a reading from before, there is no telling whether the wheel moved anything. Where nothing can move
        // that way there is nothing to wait for: only a page that uses the wheel for something else, a map, has it now.
        guard let before, room != false else { return }
        let clock = ContinuousClock(), deadline = clock.now + .milliseconds(400)
        var moved = false
        while !closed, !moved, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(30))
            if let now = await scrollState(at: at) { moved = now != before }
        }
        if !moved, !closed {
            _ = try? await evaluate(Self.scrollByScript, arguments: place, in: Self.engineWorld)
        }
        stepped()
    }

    // MARK: Pictures and console

    /// PNG of the viewport, or of the whole page, one pixel for each CSS pixel.
    func screenshot(full: Bool) async throws -> Data {
        guard !closed else { throw BrowserError.unsupported("The browser tab is closed.") }
        ensureWindow()
        if full { return try await pagePicture() }
        let size = viewport
        let width = max(1, Int(size.width.rounded())), height = max(1, Int(size.height.rounded()))
        let configuration = WKSnapshotConfiguration()
        configuration.afterScreenUpdates = true
        configuration.snapshotWidth = NSNumber(value: width)
        let image: NSImage
        do { image = try await Self.pictured { try await self.webView.takeSnapshot(configuration: configuration) } } catch {
            throw BrowserError.unsupported("The page could not be pictured: \(Self.words(of: error))")
        }
        let data = Self.png(width: width, height: height) {
            image.draw(in: NSRect(x: 0, y: 0, width: width, height: height), from: .zero, operation: .copy, fraction: 1)
        }
        guard let data else { throw BrowserError.unsupported("The picture of the page could not be made into a PNG.") }
        return data
    }

    /// WebKit now and then gives no picture, on a busy Mac above all, and does the next time: it is asked three times
    /// before anyone hears that there is none.
    static func pictured<Picture>(_ take: @MainActor () async throws -> Picture) async throws -> Picture {
        for pause in [Duration.milliseconds(150), .milliseconds(400)] {
            if let picture = try? await take() { return picture }
            try await Task.sleep(for: pause)
        }
        return try await take()
    }

    /// The tallest picture of a whole page, in pixels: about 3,300 tokens for a model that sees, at a laptop's width. A
    /// table of 500 rows whole would be six times that.
    static let tallest = 2000

    /// The whole page. A snapshot paints only what is in view, so WebKit draws the page as one PDF page,
    /// at the viewport's size for `vh` and with the scroll left alone, and that is made into pixels.
    /// A page beyond 4,096 by `tallest` CSS pixels is pictured from its top left as far as that.
    private func pagePicture() async throws -> Data {
        let document: Data
        do { document = try await Self.pictured { try await self.webView.pdf(configuration: WKPDFConfiguration()) } } catch {
            throw BrowserError.unsupported("The page could not be pictured: \(Self.words(of: error))")
        }
        guard let page = NSPDFImageRep(data: document), page.bounds.width >= 1, page.bounds.height >= 1 else {
            throw BrowserError.unsupported("The page could not be pictured: WebKit drew nothing.")
        }
        let zoom = self.zoom
        let whole = CGSize(width: page.bounds.width / zoom, height: page.bounds.height / zoom)
        let width = max(1, Int(min(whole.width.rounded(), 4096))), height = max(1, Int(min(whole.height.rounded(), CGFloat(Self.tallest))))
        let data = Self.png(width: width, height: height) {
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: width, height: height).fill()
            // The picture's origin is its bottom left: the page's top goes to the picture's top.
            page.draw(in: NSRect(x: 0, y: CGFloat(height) - whole.height, width: whole.width, height: whole.height))
        }
        guard let data else { throw BrowserError.unsupported("The picture of the page could not be made into a PNG.") }
        return data
    }

    /// The console lines and page errors since the last call.
    func takeConsole() -> [BrowserConsoleLine] {
        defer { lines = []; droppedLines = 0 }
        return lines
    }

    /// The requests that are done since the last call, given once, and those still under way, given each time.
    func takeRequests() -> BrowserTraffic.Taken {
        var taken = traffic.take()
        taken.watching = watchesRequests
        return taken
    }

    /// The page's requests that began at this time or after it, as they are now. They stay for `takeRequests`.
    func requests(since time: ContinuousClock.Instant) -> [BrowserRequestLine] { traffic.entries.filter { $0.begun >= time } }

    // MARK: The page's icon

    /// The side of the icon a tab shows, in pixels: the strip draws it at 14 points.
    nonisolated static let iconPixels = 32
    /// The most an icon may weigh, as the page gives it.
    nonisolated static let iconBytes = 256 * 1024
    /// The origins whose icons the tab remembers, so that a page of the same origin, or one gone back to, shows its
    /// icon at once.
    static let iconOrigins = 8

    private struct Icon {
        let origin: String
        /// Which answer it was made from. Nil: the origin has no icon.
        let key: Int?
        let image: NSImage?
    }

    /// Asks a page that came from a server for its icon: a `link rel=icon` of its own origin, else `/favicon.ico`.
    /// The engine's world asks, where the page cannot see it, only the page's own origin, which the page may ask
    /// anyway, and follows no redirect: nothing loads that the page could not load itself, and the site policy is
    /// asked to allow nothing new. Its requests stay out of the page's own list and console. What comes is drawn
    /// small by `BrowserIconPainter`, in WebKit, from a few kinds of picture only: the app decodes none itself.
    private func readIcon() {
        iconRead?.cancel()
        let generation = generation, page = webView.url
        iconRead = Task { [weak self] in
            guard let self else { return }
            let found = try? await evaluate(Self.iconLinksScript, arguments: ["size": Self.iconPixels], in: Self.engineWorld)
            let links = (found as? [Any])?.compactMap { $0 as? String } ?? []
            guard !Task.isCancelled, self.generation == generation, !links.isEmpty else { return }
            let asked = Set(links.filter { !$0.hasPrefix("data:") })
            iconAddresses.formUnion(asked)
            let answer = (try? await evaluate(Self.iconScript, arguments: ["links": links, "limit": Self.iconBytes], in: Self.engineWorld)) as? String
            guard !Task.isCancelled, self.generation == generation else { return }
            var image: NSImage?
            if let answer { image = await BrowserIconPainter.shared.paint(answer) }
            guard !Task.isCancelled, self.generation == generation else { return }
            keepIcon(image, of: page, from: answer)
            // WebKit's network side may report a request a moment after the page has its answer. An address it never
            // reports, one the script did not get to, is the page's own again after that.
            try? await Task.sleep(for: .seconds(1))
            iconAddresses.subtract(asked)
        }
    }

    /// Keeps a page's icon as its origin's, and shows it while the tab is on that origin. Nil: the page gave none, or
    /// what it gave was no picture. `answer` is what it was drawn from, which tells the same icon again.
    func keepIcon(_ image: NSImage?, of page: URL?, from answer: String? = nil) {
        guard let origin = Self.origin(page) else { return }
        icons.removeAll { $0.origin == origin }
        icons.append(Icon(origin: origin, key: image.map { answer?.hashValue ?? ObjectIdentifier($0).hashValue }, image: image))
        if icons.count > Self.iconOrigins { icons.removeFirst(icons.count - Self.iconOrigins) }
        if Self.origin(webView.url) == origin { showIcon(icons.last) }
    }

    /// The icon the tab keeps for a page's origin, if it has shown that origin and the page gave one.
    func knownIcon(of page: URL) -> NSImage? {
        guard let origin = Self.origin(page) else { return nil }
        return icons.last { $0.origin == origin }?.image
    }

    private func showIcon(_ known: Icon?) {
        guard known?.key != shownIcon else { return }
        shownIcon = known?.key
        icon = known?.image
        changed?()
    }

    /// `http://localhost:5173`: the scheme, host and port of a web page. Nil for any other page.
    nonisolated static func origin(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return nil }
        return scheme + "://" + (host.contains(":") ? "[\(host)]" : host) + (url.port.map { ":\($0)" } ?? "")
    }

    // MARK: Requests, as WebKit reports them

    func requestSent(_ load: BrowserLoadWatch.Load) {
        guard !closed else { return }
        if iconAddresses.remove(load.url) != nil {
            iconLoads.insert(load.id)
            return
        }
        traffic.sent(load.id, method: load.method, url: load.url, kind: load.kind, at: .now)
        // One that goes on, as a stream does, or that waits long for its answer, is said to have gone out before it is done.
        Task { [weak self] in
            try? await Task.sleep(for: Self.outAfter)
            guard let self, !self.closed, let entry = self.traffic.entries.last(where: { $0.id == load.id }), !entry.done else { return }
            URL(string: entry.moved ?? entry.url).map { self.went?($0) }
        }
        // The page's own hooks see its fetches; what it loads by an element, only WebKit does.
        if Self.parts.contains(load.kind) { begins("load:\(load.id)", String(load.url.prefix { $0 != "?" && $0 != "#" }.prefix(300)), limit: Self.longRequest) }
    }
    /// So long a request is under way before it counts as one that reached its site, whatever comes of it.
    private static let outAfter = Duration.seconds(1)
    /// What a page loads to show or do something with, once it is there.
    private static let parts: Set<String> = ["script", "stylesheet", "frame"]
    func requestMoved(_ load: BrowserLoadWatch.Load, to url: String) {
        guard !closed, !iconLoads.contains(load.id) else { return }
        // The one that said so has been reached. The other one is, once it has answered.
        URL(string: load.url).map { went?($0) }
        traffic.redirected(load.id, to: url)
    }
    /// A request that is done. One that failed writes the line a browser's console shows for it.
    func requestCompleted(_ load: BrowserLoadWatch.Load, status: Int?, mime: String?, error: NSError?) {
        guard !closed, iconLoads.remove(load.id) == nil else { return }
        defer { ends("load:\(load.id)") }
        let entry = traffic.completed(load.id, method: load.method, url: load.url, kind: load.kind, status: status, mime: mime,
                                      cached: load.cached, error: error, at: .now)
        if BrowserNetwork.reached(status, error, cached: load.cached) { URL(string: entry.moved ?? entry.url).map { went?($0) } }
        // The page may have said already that an element could not use it, and its line is still unread.
        let said = lines.lastIndex { $0.resource == entry.url }
        if let text = BrowserNetwork.console(entry) {
            // This line says why, so it takes that one's place.
            if let said {
                lines[said].text = Self.clipped(text)
                lines[said].resource = nil
            } else {
                record("error", text)
            }
        } else if let said, !entry.cancelled, let status = entry.status {
            // Answered, and still not used: what came is the likely reason.
            lines[said].text = Self.clipped(lines[said].text + Self.answered(status, entry.mime))
            lines[said].resource = nil
        }
    }
    /// The page's word that an element could not use a resource. A failed request or the page's security policy has
    /// said so already, and better. One that was answered is named with its answer, since the page did not take what came.
    private func elementFailed(_ url: String, element: String, frame: String) {
        if refused.contains(url) { return }
        let answer = traffic.answer(for: url)
        if answer?.failed == true { return }
        var text = frame + "Failed to load \(element): \(BrowserNetwork.shown(url))"
        if let answer, let status = answer.status { text += Self.answered(status, answer.mime) }
        // Until the request is done its own line may yet take this one's place.
        record("error", text, resource: answer == nil ? url : nil)
    }
    /// What the page's security policy refused: its line, in place of the element's own if that came first.
    private func policyRefused(_ url: String, level: String, text: String) {
        refused.append(url)
        if refused.count > Self.remembered { refused.removeFirst(refused.count - Self.remembered) }
        if let said = lines.lastIndex(where: { $0.resource == url }) {
            lines[said] = BrowserConsoleLine(level: level, text: Self.clipped(text), time: lines[said].time, page: lines[said].page)
            if level != "error" && level != "exception" { errorCount -= 1 }
        } else {
            record(level, text)
        }
    }
    private static func answered(_ status: Int, _ mime: String?) -> String {
        " (the server answered \(status)" + (mime.map { " with \($0)" } ?? "") + ")"
    }

    // MARK: The web view's place

    /// Takes the web view back into the tab's own window, which is never shown, when the pane lets it go.
    /// Events need a window, so the agent can go on while the pane is closed.
    func park() {
        guard !closed, webView.superview !== parking else { return }
        // A page that fits the pane keeps the size the person last saw, so that it does not lay itself out again.
        // One laid out at a size of its own keeps that.
        if layout.size == nil { fitted = Self.usable(webView.frame.size) ?? fitted }
        window.setContentSize(parkingSize)
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = true
        webView.frame = parking.bounds
        webView.autoresizingMask = [.width, .height]
        parking.addSubview(webView)
    }

    /// Stops loading and lets the web view go. The tab is not used afterwards.
    func close() {
        guard !closed else { return }
        closed = true
        kept = webView.interactionState
        webView.stopLoading()
        // A page that asks on and on would go on doing so with nobody there.
        if loopsDialogs { endProcess() }
        iconRead?.cancel()
        parting?.cancel()
        window.attended = false
        observations.removeAll()
        surface.navigationDelegate = nil
        surface.uiDelegate = nil
        if watchesRequests { BrowserLoadWatch.attach(nil, to: surface) }
        loads.tab = nil
        traffic.clear()
        refused.removeAll()
        surface.personActed = nil
        surface.holdsBack = nil
        surface.holdsScroll = nil
        userPressed = nil
        userScrolled = nil
        opening = nil
        newTab = nil
        closing = nil
        asks = nil
        leaves = nil
        keptOut = nil
        landed = nil
        held = nil
        persons = nil
        patient = nil
        failed = nil
        chooses = nil
        offers = nil
        saves = nil
        signs = nil
        agents = nil
        passes.removeAll()
        let scripts = webView.configuration.userContentController
        scripts.removeAllScriptMessageHandlers()
        scripts.removeAllUserScripts()
        // ⌘W in the page closes it: the page that comes in its place gets the keyboard, as it would on a switch.
        if let responder = webView.window?.firstResponder as? NSView, responder === webView || responder.isDescendant(of: webView) {
            holder?.closedWithKeys()
        }
        webView.removeFromSuperview()
        window.contentView = nil
        window.close()
        // WebKit on macOS 26 reaches into what is gone when a page is freed that still moves from a wheel, such as one that snaps to
        // its section, and takes the app with it. It gets the time to come to rest.
        let page = webView
        Task {
            try? await Task.sleep(for: .seconds(2))
            withExtendedLifetime(page) {}
        }
        for watch in watches where watch.failure == nil { watch.failure = .navigation("The browser tab was closed.") }
        forgetWork()
        wake()
        pointer = nil
        holder = nil
    }

    // MARK: Inner workings

    /// What `open` takes, and what the person is asked about.
    private static let mainSchemes: Set<String> = ["http", "https", "file", "about"]
    /// A page's own links may also run its script.
    private static let pageSchemes = mainSchemes.union(["javascript"])
    /// Frames inside a page also load what the page makes itself.
    private static let frameSchemes = pageSchemes.union(["data", "blob"])

    private func usable() throws {
        if closed { throw BrowserError.navigation("The browser tab is closed.") }
    }
    /// The size of the tab's own window: the layout's, or else the one the page last had while it fitted the pane.
    private var parkingSize: NSSize { layout.size ?? fitted ?? Self.standardSize }
    /// A size a page can be read at. A web view squeezed smaller than that, or not laid out yet, is not one.
    private static func usable(_ size: NSSize) -> NSSize? {
        size.width >= 200 && size.height >= 150 ? size : nil
    }
    private func ensureWindow() {
        if webView.window == nil { park() }
    }
    private func activity() {
        lastActivity = ContinuousClock.now
        happened += 1
        wake()
    }
    /// A step in the page, or a page that has just loaded: what the page begins now is its doing.
    func stepped() {
        stepUntil = .now + Self.reach
        sequels.removeAll()
        activity()
    }

    private func busy(at now: ContinuousClock.Instant) -> Bool {
        webView.isLoading || work.values.contains { now - $0.begun < $0.limit }
    }
    /// The page begins something. It counts as the last step's doing soon after the step, and soon after something else
    /// of the step's has ended, unless the page begins the same again and again on its own.
    private func begins(_ id: String, _ name: String, limit: Duration) {
        let now = ContinuousClock.now
        if now >= stepUntil, !webView.isLoading {
            guard now < sequelUntil || asking else {
                own[name, default: 0] += 1
                return
            }
            sequels[name, default: 0] += 1
            guard own[name] ?? 0 <= Self.ownRequests, sequels[name] ?? 0 <= Self.sequelRequests else { return }
        }
        work[id] = Work(begun: now, limit: limit)
        activity()
    }
    private func ends(_ id: String) {
        guard work.removeValue(forKey: id) != nil else { return }
        sequelUntil = .now + Self.sequel
        activity()
    }
    /// The page's document has gone, and all it had under way.
    private func forgetWork() {
        work.removeAll()
        own.removeAll()
        sequels.removeAll()
    }

    private func refresh() {
        guard !closed else { return }
        let address = webView.url, name = webView.title ?? "", busy = webView.isLoading
        guard address != url || name != title || busy != loading else { return }
        url = address
        title = name
        // What a page asks for once it has loaded is part of its coming.
        if loading, !busy { stepped() } else { activity() }
        loading = busy
        changed?()
    }

    /// How long the person's own page may take to answer, such as the first page of a dev server that compiles while a
    /// model has the Mac busy. The toolbar shows that it loads, and has Stop.
    static let patience = Duration.seconds(300)
    private static func interval(_ duration: Duration) -> TimeInterval { duration / .seconds(1) }

    private var waits: Bool { persons?() == true || patient?() == true }

    private func follow(_ navigation: WKNavigation?, timeout: Duration) async throws {
        // The person waits as long as they like: the page is not stopped at the limit an agent's command has. Once it
        // has come, that limit is how long what it does still counts as theirs.
        let limit = waits ? max(timeout, Self.patience) : timeout
        var came = false
        let watch = Watch(navigation)
        watches.append(watch)
        defer { watches.removeAll { $0 === watch } }
        let clock = ContinuousClock()
        var deadline = clock.now + limit, last = clock.now
        while true {
            let now = clock.now
            if watch.committed, !came {
                came = true
                deadline = min(deadline, now + timeout)
            }
            if deciding > 0 { deadline += now - last }
            last = now
            if watch.finished { break }
            if let failure = watch.failure {
                guard let url = watch.unreached else { throw failure }
                let told = await why(url, Self.words(of: failure))
                failed?(url, told, true)
                throw BrowserError.navigation(told)
            }
            // Nothing in progress any more: a refusal before the load began, or a move within the same document.
            let idle = current == nil && deciding == 0 && now - watch.begun > .milliseconds(100)
            if idle, let words = watch.download ?? watch.refusal { throw BrowserError.navigation(words) }
            if idle, !webView.isLoading, !(watch.started && watch.target != nil) {
                if watch.superseded, !watch.committed { throw BrowserError.navigation("Loading stopped before the page opened.") }
                break
            }
            if now >= deadline {
                if watch.committed { break }
                let words = "The page did not open within \(BrowserHub.span(limit)).", there = webView.url
                webView.stopLoading()
                if let there { failed?(there, words, true) }
                throw BrowserError.timeout(words)
            }
            await change(within: .milliseconds(20))
        }
        let left = min(deadline - clock.now, timeout, Self.afterLoad)
        if left > .zero { await settle(timeout: left) }
    }

    /// Why a page did not come. Of a device that macOS keeps the app from, WebKit says only that it is not there, or that nobody
    /// has its name.
    private func why(_ url: URL, _ words: String) async -> String {
        guard BrowserWall.device(url), await held?(url) == true else { return words }
        return LocalNetworkAsk.words
    }

    private func until(_ limit: Duration, _ done: () -> Bool) async {
        let clock = ContinuousClock(), deadline = clock.now + limit
        while !closed, !done(), clock.now < deadline { try? await Task.sleep(for: .milliseconds(4)) }
    }

    /// Waits until the page has seen the keys sent so far. A page that is busy, or on a busy Mac, has the time it takes: a script
    /// passes the keys that wait, so whoever read the page now would miss the end of the text. A document that answers
    /// and sends no keyups back, such as a picture shown on its own, is not waited on again.
    private func caughtUp(_ count: Int) async {
        guard keyups < count, keylessGeneration != generation else { return }
        let page = generation, clock = ContinuousClock(), deadline = clock.now + Self.keysLimit
        var asked = false
        while !closed, !Task.isCancelled, clock.now < deadline {
            let before = keyups
            await until(.seconds(1)) { self.keyups >= count || self.generation != page }
            guard keyups < count, generation == page else { return }
            // Some have come, so the others are on their way.
            if keyups > before { asked = false; continue }
            if asked {
                if keyedGeneration != page { keylessGeneration = page }
                return
            }
            guard dialogWords == nil, await answers() else { return }
            asked = true
        }
    }
    /// The longest wait for them, of a page that stands still for seconds at each.
    static let keysLimit = Duration.seconds(30)

    private var zoom: CGFloat { max(0.05, webView.pageZoom * webView.magnification) }
    /// The viewport in CSS pixels.
    private var viewport: CGSize { CGSize(width: webView.bounds.width / zoom, height: webView.bounds.height / zoom) }
    private func viewPoint(_ point: CGPoint) -> NSPoint {
        let x = point.x * zoom, y = point.y * zoom
        return NSPoint(x: x, y: webView.isFlipped ? y : webView.bounds.height - y)
    }

    private func nextEventNumber() -> Int {
        eventNumber += 1
        return eventNumber
    }
    private func mouse(_ type: NSEvent.EventType, at location: NSPoint, clicks: Int = 1) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: webView.window?.windowNumber ?? 0, context: nil, eventNumber: nextEventNumber(),
                           clickCount: type == .mouseMoved ? 0 : clicks, pressure: type == .leftMouseDown || type == .rightMouseDown ? 1 : 0)
    }
    private func key(_ type: NSEvent.EventType, _ stroke: Keys.Stroke, flags: NSEvent.ModifierFlags) -> NSEvent? {
        NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: webView.window?.windowNumber ?? 0, context: nil, characters: stroke.characters,
                         charactersIgnoringModifiers: stroke.ignoring, isARepeat: false, keyCode: stroke.code)
    }
    private func modifierEvent(_ modifier: Keys.Modifier, flags: NSEvent.ModifierFlags) -> NSEvent? {
        NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: webView.window?.windowNumber ?? 0, context: nil, characters: "",
                         charactersIgnoringModifiers: "", isARepeat: false, keyCode: modifier.code)
    }
    /// A scroll-wheel event over a point of the viewport. AppKit has no constructor for one, Core Graphics does.
    private func wheel(_ delta: CGVector, at point: CGPoint) -> NSEvent? {
        guard let window = webView.window else { return nil }
        let up = Int32(clamping: Int((-delta.dy * zoom).rounded())), left = Int32(clamping: Int((-delta.dx * zoom).rounded()))
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: up, wheel2: left, wheel3: 0) else { return nil }
        let onScreen = window.convertPoint(toScreen: webView.convert(viewPoint(point), to: nil))
        // Core Graphics counts from the top of the main display, AppKit from its bottom.
        event.location = CGPoint(x: onScreen.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - onScreen.y)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
        return NSEvent(cgEvent: event)
    }

    private func deliver(_ event: NSEvent?) {
        guard let event, !closed else { return }
        SyntheticInput.note(event, from: surface)
        surface.sending += 1
        defer { surface.sending -= 1 }
        switch event.type {
        case .keyDown:
            // As AppKit does: a combination with Command is offered as a shortcut first.
            if event.modifierFlags.contains(.command), surface.performKeyEquivalent(with: event) { return }
            surface.keyDown(with: event)
        case .keyUp: surface.keyUp(with: event)
        case .flagsChanged: surface.flagsChanged(with: event)
        case .mouseMoved: surface.mouseMoved(with: event)
        case .leftMouseDown: surface.mouseDown(with: event)
        case .leftMouseUp: surface.mouseUp(with: event)
        case .leftMouseDragged: surface.mouseDragged(with: event)
        case .rightMouseDown: surface.rightMouseDown(with: event)
        case .rightMouseUp: surface.rightMouseUp(with: event)
        case .scrollWheel: surface.scrollWheel(with: event)
        default: break
        }
    }

    private func scrollState(at point: CGPoint) async -> String? {
        try? await evaluate(Self.scrollStateScript, arguments: ["x": point.x, "y": point.y], in: Self.engineWorld) as? String
    }

    fileprivate func received(_ message: WKScriptMessage) {
        guard !closed else { return }
        if message.name == "shellstarEngine" {
            switch message.body as? String {
            case "keyup":
                keyups += 1
                if let out = keysOut, keyups >= out { (keysOut, surface.keyOut) = (nil, false) }
                // It does send them, even if one is lost later.
                (keyedGeneration, keylessGeneration) = (generation, nil)
            case "input": inputs += 1
            case "mousedown": mousedowns += 1
            case "mouseup": mouseups += 1
            default: break
            }
            return
        }
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        switch kind {
        case "console":
            var level = body["level"] as? String ?? "log"
            if !["log", "info", "warn", "error", "exception"].contains(level) { level = "log" }
            var frame = ""
            if !message.frameInfo.isMainFrame {
                let origin = message.frameInfo.securityOrigin
                frame = "[frame \(origin.host.isEmpty ? origin.protocol : origin.host)] "
            }
            if let resource = body["resource"] as? String, !resource.isEmpty {
                let element = String((body["element"] as? String ?? "").lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(20))
                elementFailed(resource, element: element.isEmpty ? "resource" : element, frame: frame)
                return
            }
            let text = frame + (body["text"] as? String ?? "")
            if let blocked = body["blocked"] as? String, !blocked.isEmpty {
                policyRefused(blocked, level: level, text: text)
                return
            }
            record(level, text)
        case "net":
            guard let id = body["id"] as? String else { return }
            guard body["busy"] as? Bool == true else { return ends(id) }
            // What a page still begins as it goes, such as a request again for each one that is called off, ends nowhere.
            guard !gone.contains(where: { id.hasPrefix($0 + ":") }) else { return }
            let name = body["name"] as? String ?? "", answer = body["answer"] as? Bool == true
            begins(id, String(name.prefix(300)), limit: answer ? Self.longAnswer : Self.longRequest)
        case "copy":
            guard let text = body["text"] as? String, !text.isEmpty else { return }
            copied = text
            record("dialog", "The page copied a text at the agent's step. The clipboard was left as it is.")
        case "gone":
            guard let document = body["document"] as? String else { return }
            work = work.filter { !$0.key.hasPrefix(document + ":") }
            gone.append(document)
            if gone.count > Self.remembered { gone.removeFirst(gone.count - Self.remembered) }
            wake()
        default: break
        }
    }

    private static func clipped(_ text: String) -> String {
        text.count > lineLimit ? String(text.prefix(lineLimit - 1)) + "…" : text
    }
    /// A link that was clicked leads to a port no browser opens. On macOS 27 WebKit asks about it as about any; on macOS 26 it
    /// passes over it without a word, so the click says it too. Once is enough.
    func refuseLink(_ url: URL) {
        guard let words = Self.shutPort(url) else { return }
        let refusal = "The link was not opened: " + words.prefix(1).lowercased() + words.dropFirst()
        if let last = lines.last(where: { $0.refusal == refusal }), Date().timeIntervalSince(last.time) < 2 { return }
        record("warn", "Refused to open \(Self.short(url)): \(words)", refusal: refusal)
    }
    private func record(_ level: String, _ text: String, resource: String? = nil, refusal: String? = nil) {
        lines.append(BrowserConsoleLine(level: level, text: Self.clipped(text), time: Date(), resource: resource, page: generation, refusal: refusal))
        if lines.count > Self.consoleLimit {
            droppedLines += lines.count - Self.consoleLimit
            lines.removeFirst(lines.count - Self.consoleLimit)
        }
        if level == "error" || level == "exception" { errorCount += 1 }
    }

    static func words(of error: Error) -> String {
        if let error = error as? BrowserError {
            switch error {
            case .timeout(let words), .navigation(let words), .script(let words), .noElement(let words), .staleRef(let words), .unsupported(let words),
                 .dialog(let words):
                return words
            }
        }
        let error = error as NSError
        // macOS's own words for a name that nobody has are "DNS lookup error." and longer ones that say as little.
        if error.domain == NSURLErrorDomain, [NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed].contains(error.code) {
            return (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL).map(BrowserWall.device) == true ? "No device on your network has that name." : "That name was not found."
        }
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorAppTransportSecurityRequiresSecureConnection {
            return insecure(error.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
        }
        // A site of the person's own has its certificate from a tool of theirs. macOS says of all of them that the server may pretend.
        if error.domain == NSURLErrorDomain, let host = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.host(percentEncoded: false), LocalNames.leads(host) || host.lowercased().hasSuffix(".test") {
            let tool = "with the tool that made it, such as “mkcert -install”, “valet secure” or “herd secure”, and load the page again."
            switch error.code {
            case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot: return "This Mac doesn’t trust its certificate, or it is for another name. Make it trusted " + tool
            case NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateNotYetValid: return "Its certificate is out of date. Make a new one " + tool
            // As with `.dev` and `.app`, which every browser asks for over https alone, whatever was typed.
            case NSURLErrorSecureConnectionFailed: return "No secure connection was made. Names such as .dev and .app open only over https://, so the server needs a certificate for it. One that ends in .test opens over http:// too."
            default: break
            }
        }
        return error.userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
    }
    /// Why a page does not open over plain http. macOS lets an app open sites by their names only over a secure connection, unless the
    /// app says otherwise: this one says so for `test` and `localhost` and what is under them (NSExceptionDomains in Info.plist).
    static func insecure(_ url: URL?) -> String {
        let host = url?.host(percentEncoded: false)?.lowercased() ?? "", start: String
        if host.hasSuffix(".test") { start = "This Mac doesn’t answer for that name itself, so it opens" }
        else if LocalNames.leads(host) { start = "macOS lets http:// through only for names that end in .test or .localhost, so it opens" }
        else { start = BrowserHub.nearby(host) ? "It opens" : "Sites on the internet open" }
        return start + " only over a secure connection here." + (url.flatMap(secured).map { " Try \($0) instead." } ?? "")
    }
    /// A `.test` name that leads elsewhere, asked for over plain http. macOS's exception is for all of these names, and it is meant
    /// for those of this Mac: any other is a site like others, whose pages anybody on the way could read and change.
    nonisolated static func astray(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "http", var host = url.host(percentEncoded: false)?.lowercased() else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        return host.hasSuffix(".test") && !LocalNames.leads(host)
    }
    /// The ports no browser opens a page at, as they belong to other services: the list of the Fetch standard.
    nonisolated static let shutPorts: Set<Int> = [1, 7, 9, 11, 13, 15, 17, 19, 20, 21, 22, 23, 25, 37, 42, 43, 53, 69, 77, 79, 87, 95, 101, 102, 103, 104, 109, 110, 111, 113, 115,
        117, 119, 123, 135, 137, 139, 143, 161, 179, 389, 427, 465, 512, 513, 514, 515, 526, 530, 531, 532, 540, 548, 554, 556, 563, 587, 601, 636, 989, 990, 993, 995, 1719, 1720,
        1723, 2049, 3659, 4045, 4190, 5060, 5061, 6000, 6566, 6665, 6666, 6667, 6668, 6669, 6679, 6697, 10080]
    nonisolated static func shutPort(_ url: URL) -> String? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let port = url.port, shutPorts.contains(port) else { return nil }
        return "No browser opens a page at port \(port), which belongs to another kind of service. Have the server use another one, such as 3000."
    }
    /// The same address over a secure connection, to be typed: without a name and a password in it, and only the site where the
    /// whole would be long. Nil with a port of its own, at which a server speaks one of the two.
    nonisolated static func secured(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "http", url.port == nil || url.port == 80, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.host?.isEmpty == false else { return nil }
        (parts.scheme, parts.port, parts.user, parts.password) = ("https", nil, nil, nil)
        if (parts.string?.count ?? 0) > 80 { (parts.path, parts.query, parts.fragment) = ("/", nil, nil) }
        return parts.string
    }
    private static func cancelled(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled
    }
    /// "1 second", "20 seconds", "0.8 seconds".
    private static func span(_ duration: Duration) -> String {
        let value = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        let number = value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
        return number + (number == "1" ? " second" : " seconds")
    }
    private static func short(_ url: URL?) -> String {
        guard let url else { return "the page" }
        let text = url.absoluteString
        return text.count > 200 ? String(text.prefix(199)) + "…" : text
    }
    private static func schemeWords(_ url: URL) -> String {
        "This browser opens http, https and file pages only, not \(url.scheme.map { $0 + ":" } ?? "addresses without a scheme") (\(short(url)))."
    }
    /// Whether a host is this Mac: by itself, or by a name that this Mac answers for and that leads to it (`LocalNames.leads`). WebKit
    /// looks the name up on its own and can't be held to the address, so where it leads is asked before each page.
    nonisolated static func here(_ host: String) -> Bool { loopback(host) || LocalNames.leads(host) }
    /// Whether a host is this Mac by its loopback address or a name for it that no file has to say.
    nonisolated static func loopback(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".localhost") || host == "::1" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == "127" && parts.allSatisfy { UInt8($0) != nil }
    }
    /// A script's value as the hub expects it: `undefined` and `null` are nil, whichever way WebKit wraps them.
    private static func plain(_ value: Any) -> Any? {
        if value is NSNull { return nil }
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .optional else { return value }
        guard let inner = mirror.children.first?.value else { return nil }
        return plain(inner)
    }

    private static func png(width: Int, height: Int, draw: () -> Void) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        draw()
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - WebKit's questions

extension BrowserTab: WKNavigationDelegate, WKUIDelegate {
    /// WebKit's word that a rule kept a load back. Private, so where WebKit no longer says it, the console does not.
    @objc(_webView:contentRuleListWithIdentifier:performedAction:forURL:)
    func webView(_ webView: WKWebView, ruledBy identifier: String, _ action: NSObject, _ url: URL) {
        guard identifier == wall?.identifier, action.responds(to: NSSelectorFromString("blockedLoad")),
              action.value(forKey: "blockedLoad") as? Bool == true else { return }
        withheld(url)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        // Before anything is judged by its name.
        await LocalNames.look(at: url)
        guard !closed else { return .cancel }
        if let wall, url.scheme?.lowercased() != "about", await !stands(wall) {
            for watch in watches { watch.refusal = wall.sites == nil ? "Block Internet is on for this chat, and WebKit does not take the rules that keep its browser on this Mac."
                : "Sites are blocked for this chat, and WebKit does not take the rules that keep its browser off them." }
            return .cancel
        }
        if action.shouldPerformDownload {
            let main = action.targetFrame?.isMainFrame ?? true
            if wall?.allows(url) == false {
                withheld(url)
                return .cancel
            }
            if ["http", "https", "blob", "data"].contains(url.scheme?.lowercased() ?? ""), takesDownload(main: main) { return .download }
            refuseDownload(url.lastPathComponent, main: main)
            return .cancel
        }
        // The person's ⌘-click or middle-click on a link opens it in a new tab, which asks about the page itself. A
        // page's script and the agent's keys can send the same modifiers: theirs go the way of any other step, since
        // the person's tab opens without a question.
        if let newTab, surface.holding || personLately,
           let front = Self.opensTab(action.navigationType, action.modifierFlags, button: action.buttonNumber, url) {
            if newTab(url, front) { surface.openedTab() }
            return .cancel
        }
        // A link that opens a new window comes here without a frame, then to `createWebViewWith`.
        let main = action.targetFrame?.isMainFrame ?? true
        let scheme = url.scheme?.lowercased() ?? ""
        guard (main ? Self.pageSchemes : Self.frameSchemes).contains(scheme) else {
            record("warn", "Refused to open \(Self.short(url)): this browser opens http, https and file pages only.",
                   refusal: ["mailto", "tel", "sms"].contains(scheme) ? "The link is for an app such as Mail or Phone, and was not opened: this browser opens http, https and file pages only."
                       : "The link was not opened: this browser opens http, https and file pages only.")
            if main { for watch in watches { watch.refusal = Self.schemeWords(url) } }
            return .cancel
        }
        if Self.astray(url) {
            let words = Self.insecure(url)
            record("warn", "Refused to open \(Self.short(url)): \(words)")
            if main {
                for watch in watches { watch.refusal = words }
                failed?(url, words, !watches.isEmpty)
            }
            return .cancel
        }
        // WebKit opens nothing at such a port and leaves an empty page, as if that were what was asked for.
        if main, let words = Self.shutPort(url) {
            if watches.isEmpty { refuseLink(url) } else { record("warn", "Refused to open \(Self.short(url)): \(words)") }
            for watch in watches { watch.refusal = words }
            failed?(url, words, !watches.isEmpty)
            return .cancel
        }
        guard action.targetFrame?.isMainFrame == true, scheme != "javascript" else { return .allow }
        let outside = wall?.allows(url) == false
        guard let admit else { return outside ? .cancel : .allow }
        deciding += 1
        let allowed = await admit(url) && !outside
        deciding -= 1
        guard !closed else { return .cancel }
        if !allowed { for watch in watches { watch.refusal = outside ? wall?.crowded(url) == true ? BrowserWall.crowd : wall?.sites == nil ? wall?.near == false && BrowserWall.device(url) ? BrowserWall.unreached : BrowserWall.reason(near: wall?.near == true, some: wall?.allowed.isEmpty == false) : "\(Self.short(url)) is blocked for this chat." : "Not allowed to open \(Self.short(url))." } }
        return allowed ? .allow : .cancel
    }

    /// Whether a navigation is the person's ⌘-click (⇧⌘ to bring the tab to the front) or middle-click on a link to a
    /// page: nil if not, else whether the new tab comes to the front. WebKit gives the middle button as 4, since its
    /// number is a mask. The agent's clicks carry no modifiers.
    nonisolated static func opensTab(_ type: WKNavigationType, _ modifiers: NSEvent.ModifierFlags, button: Int, _ url: URL) -> Bool? {
        let flags = modifiers.intersection([.command, .shift, .option, .control])
        guard type == .linkActivated, flags == .command || flags == [.command, .shift] || button == 4 && flags.subtracting(.shift).isEmpty,
              ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return flags.contains(.shift)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.isForMainFrame { served = response.response is HTTPURLResponse }
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        guard !response.canShowMIMEType || disposition.lowercased().hasPrefix("attachment") else { return .allow }
        if takesDownload(main: response.isForMainFrame) { return .download }
        refuseDownload(response.response.suggestedFilename ?? response.response.url?.lastPathComponent ?? "a file", main: response.isForMainFrame)
        return .cancel
    }

    /// Whether a file that comes in place of a page is the person's to save.
    private func takesDownload(main: Bool) -> Bool {
        guard offers?() == true else { return false }
        if main { for watch in watches { watch.settled = true } }
        return true
    }
    private func refuseDownload(_ name: String, main: Bool) {
        let name = BrowserDownload.name(name)
        record("dialog", "Download of \(name) cancelled: only the person can download a file here, with a click in the page.",
               refusal: "It is a download, and only the person can download files here. Ask them to click it if you need it.")
        if main { for watch in watches { watch.download = "\(name) is a download, and only the person can download files here. Ask them to click it if you need it." } }
    }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { take(download) }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { take(download) }
    /// The menu WebKit is about to open. The agent's right click is for a menu of the page's own: the system's would stand on the
    /// person's screen and hold the app until they close it, so none opens. Private: without it, it would open.
    @objc(_webView:getContextMenuFromProposedMenu:forElement:userInfo:completionHandler:)
    func webView(_ webView: WKWebView, proposed menu: NSMenu, element: AnyObject, userInfo: AnyObject?, completionHandler: @escaping (NSMenu?) -> Void) {
        guard surface.keepsMenu else { return completionHandler(menu) }
        surface.keepsMenu = false
        surface.menuKept = true
        completionHandler(nil)
    }
    /// Download Linked File and Download Image in the page's menu. Private: without it they do nothing.
    @objc(_webView:contextMenuDidCreateDownload:)
    func webView(_ webView: WKWebView, menuCreated download: WKDownload) { take(download, chosen: true) }
    private func take(_ download: WKDownload, chosen: Bool = false) {
        if closed || saves?(download, chosen) != true { download.cancel { _ in } }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        current = navigation
        trips += 1
        navigationBegun = .now
        served = false
        unsigned.removeAll()
        for watch in watches where watch.target == nil || (watch.superseded && watch.target !== navigation) {
            watch.target = navigation
            watch.superseded = false
        }
        for watch in watches where watch.target === navigation { watch.started = true }
        activity()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        generation += 1
        (keysOut, surface.keyOut) = (nil, false)
        // The documents that had requests in flight are gone.
        forgetWork()
        drawing = .done
        if let navigationBegun { traffic.leftBehind(before: navigationBegun, at: .now) }
        for watch in watches where watch.target === navigation { watch.committed = true }
        if let there = webView.url, there.scheme != "about" { landed?(there) }
        // Signed in to one site at a time.
        if !passes.isEmpty { passes = passes.filter { $0.key.hasPrefix(Self.place(webView.url) + " ") } }
        activity()
        // The icon is the new page's origin's, as far as the tab knows it, until the page has loaded and says.
        iconRead?.cancel()
        iconAddresses.removeAll()
        showIcon(Self.origin(webView.url).flatMap { origin in icons.last { $0.origin == origin } })
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if current === navigation { current = nil }
        for watch in watches where watch.target === navigation { watch.finished = true }
        activity()
        refresh()
        if served { readIcon() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if current === navigation { current = nil }
        // The page was there already: it shows what it got, and the console says what went wrong.
        for watch in watches where watch.target === navigation { watch.finished = true }
        if !Self.cancelled(error) { record("error", "The page did not finish loading: \(Self.words(of: error))") }
        activity()
        refresh()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // WebKit leaves the request of a document refused or stopped on its way under way: it ends here. One that
        // WebKit itself interrupted, for a refusal or a download, was called off rather than failed.
        let calledOff = Self.cancelled(error) || (error as NSError).domain == "WebKitErrorDomain"
        traffic.navigationFailed(calledOff ? nil : Self.words(of: error), keepNewest: current != nil && current !== navigation, at: .now)
        if current === navigation {
            current = nil
            // Stopped while the site still asks who the person is.
            if signing { leaves?() }
        }
        var followed = false
        for watch in watches where watch.target === navigation {
            followed = true
            if watch.settled {
                watch.finished = true
            } else if let words = watch.download ?? watch.refusal {
                watch.failure = .navigation(words)
            } else if Self.cancelled(error) {
                // Another navigation took its place, or loading was stopped.
                watch.superseded = true
                watch.target = current
                watch.started = current != nil
            } else {
                watch.failure = .navigation(Self.words(of: error))
                watch.unreached = (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL
            }
        }
        let failing = (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL
        // One that was asked for says it itself, once it is known what kept it (`follow`).
        if !followed, !calledOff {
            let words = Self.words(of: error)
            func say(_ why: String) {
                record("error", "Could not open \(Self.short(failing)): \(why)")
                if let failing { failed?(failing, why, false) }
            }
            // A device is asked about first; of any other the words are known.
            if let failing, BrowserWall.device(failing) {
                Task { [weak self] in
                    guard let told = await self?.why(failing, words), self?.closed == false else { return }
                    say(told)
                }
            } else { say(words) }
        }
        activity()
        refresh()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        generation += 1
        current = nil
        forgetWork()
        wake()
        traffic.abandon(at: .now)
        if ending {
            ending = false
            refresh()
            return
        }
        for watch in watches where watch.failure == nil { watch.failure = .navigation("The page stopped working (its web process ended). Reload it to try again.") }
        // One reload brings a page back from a crash; a page that keeps crashing is left for the person to see.
        let now = ContinuousClock.now
        if lastCrash.map({ now - $0 > .seconds(30) }) ?? true, webView.url != nil {
            lastCrash = now
            record("error", "The page's web process ended. It was reloaded.")
            webView.reload()
        } else {
            record("error", "The page's web process ended again. Reload it to try again.")
        }
        refresh()
    }

    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        // A dev server on this Mac often has a certificate of its own making. Its traffic never leaves the Mac. A name such as
        // `shop.test` is macOS's to judge, by the keychain: the tools that serve it make their certificates trusted there.
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust, Self.loopback(space.host), let trust = space.serverTrust {
            let site = space.port == 443 ? space.host : "\(space.host):\(space.port)"
            if acceptedCertificates.insert(site).inserted {
                record("warn", "Accepted the certificate of \(site), a server on this Mac, without checking it.")
            }
            return (.useCredential, URLCredential(trust: trust))
        }
        if [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM].contains(space.authenticationMethod) {
            return await signIn(challenge)
        }
        return (.performDefaultHandling, nil)
    }
    /// A site's question for a user name and password: the person's to answer, for the page they open and what it loads
    /// from its own site. The agent's loads get no answer, not even one the person gave before. Without an answer the
    /// site shows what it has for that, as in any browser.
    private func signIn(_ challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace, site = space.port == 443 || space.port == 80 ? space.host : "\(space.host):\(space.port)"
        let place = Self.place(space.protocol, space.host, space.port), key = "\(place) \(space.realm ?? "")"
        // The page's own site: another one, asked for a picture, would have the person type a password for it here.
        let own = !space.isProxy() && place == Self.place(webView.url)
        func refused() -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            record("dialog", "\(site) asked for a user name and password: cancelled.",
                   refusal: "The site asked for a user name and password in a dialog, which only the person can give. Ask them if you need it.")
            return (.cancelAuthenticationChallenge, nil)
        }
        guard own, let signs else { return refused() }
        let again = challenge.previousFailureCount > 0
        if again { passes[key] = nil }
        // One question for all that the page loads at once.
        deciding += 1
        defer { deciding -= 1 }
        while signing { try? await Task.sleep(for: .milliseconds(30)) }
        guard !closed, !unsigned.contains(key) else { return refused() }
        if let pass = passes[key], agents?() == false { return (.useCredential, pass) }
        signing = true
        let answer = await signs(site, space.protocol?.lowercased() != "https" && !Self.here(space.host), again)
        signing = false
        guard !closed, case .signIn(let user, let password) = answer else {
            unsigned.insert(key)
            return refused()
        }
        let pass = URLCredential(user: user, password: password, persistence: .none)
        passes[key] = pass
        return (.useCredential, pass)
    }
    /// A server: `https://example.com:443`.
    private static func place(_ scheme: String?, _ host: String, _ port: Int) -> String { "\(scheme?.lowercased() ?? "")://\(host.lowercased()):\(port)" }
    private static func place(_ url: URL?) -> String {
        guard let url, let host = url.host(percentEncoded: false) else { return "" }
        return place(url.scheme, host, url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80))
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard !closed else { return nil }
        // No tab for a page that will not open in it.
        if let wall, let url = action.request.url, !url.absoluteString.isEmpty, !wall.allows(url) {
            Task { _ = await admit?(url) }
            return nil
        }
        // A new tab, which keeps its opener. At the most tabs the window opens here instead.
        if let made = opening?(configuration, action) { return made }
        if let url = action.request.url, url.absoluteString != "about:blank", !url.absoluteString.isEmpty {
            let full = "A new tab was not opened: the chat has \(BrowserHub.mostTabs) tabs. The page opened here instead."
            if opening != nil { record("dialog", full, refusal: full) }
            webView.load(action.request)
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = await ask(.alert, message, "", frame)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await ask(.confirm, message, "", frame) != .cancel
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        switch await ask(.prompt, prompt, defaultText ?? "", frame) {
        case .text(let text): text
        case .ok: defaultText ?? ""
        case .cancel, .signIn: nil
        }
    }

    /// The answer to a dialog of the page's: from whoever has the browser (`asks`). A page that is being left, or whose
    /// dialogs the person wants no more of, gets Cancel.
    private func ask(_ kind: BrowserDialog.Kind, _ message: String, _ standard: String, _ frame: WKFrameInfo) async -> BrowserDialog.Answer {
        guard !closed else { return .cancel }
        if dialogs.page != generation { dialogs = Dialogs(page: generation) }
        dialogs.count += 1
        // A person or an agent takes longer to make the page ask again than a page that asks in a loop.
        dialogs.streak = dialogs.last.map { ContinuousClock.now - $0 < .milliseconds(100) } == true ? dialogs.streak + 1 : 1
        let row = dialogs.streak, unseen = dialogs.silent || dialogs.leaving
        let dialog = BrowserDialog(kind: kind, site: site(of: frame), message: String(message.prefix(BrowserDialog.longest)),
                                   standard: String(standard.prefix(BrowserDialog.longest)), again: dialogs.count > 1)
        dialogs.open += 1
        dialogs.last = .now
        activity()
        let person = asks != nil
        var answer = BrowserDialog.Answer.cancel
        if !unseen, let asks { answer = await asks(dialog) }
        let quick = dialogs.last.map { ContinuousClock.now - $0 < Self.dialogPause } == true
        if quick, unseen || row > Self.freeDialogs { try? await Task.sleep(for: Self.dialogPause) }
        // Another page may be there by now, with dialogs of its own.
        if dialogs.page == generation { dialogs.open = max(0, dialogs.open - 1) }
        dialogs.last = .now
        activity()
        guard !closed else { return .cancel }
        if row <= Self.freeDialogs {
            let said = switch (kind, answer) {
            case (.alert, _): person && !unseen ? "closed" : "not shown"
            case (_, .cancel): unseen ? "not shown, answered Cancel" : "answered Cancel"
            // What the person wrote in a prompt is theirs: it is not written down.
            default: "answered OK"
            }
            record("dialog", dialog.line + " " + said)
        } else if row == Self.freeDialogs + 1 {
            record("dialog", "More dialogs of this page are not listed here.")
        }
        return answer
    }
    /// Who a dialog is from, for its title: the site of the part of the page that opened it, or a file's name.
    private func site(of frame: WKFrameInfo) -> String {
        let origin = frame.securityOrigin
        if !origin.host.isEmpty {
            let host = origin.host.contains(":") && !origin.host.hasPrefix("[") ? "[\(origin.host)]" : origin.host
            return origin.port > 0 ? "\(host):\(origin.port)" : host
        }
        if let page = webView.url, page.isFileURL { return page.lastPathComponent }
        return "This page"
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        if let files = await chooses?(site(of: frame), parameters.allowsMultipleSelection, parameters.allowsDirectories), !closed { return files }
        let mine = agents?() != false
        record("dialog", mine ? "File chooser cancelled: only the person can choose a file. Ask them to click it if you need one." : "File chooser closed: no file was chosen.",
               refusal: mine ? "It asks for a file, and only the person can choose one. Ask them to click it if you need it." : nil)
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        // A window a script opened may close itself, as in any browser. Another one stays.
        if openedByPage, let closing {
            closing()
            return
        }
        record("dialog", "The page asked to close its window: it stays open.", refusal: "The page asked to close its window: it stays open.")
    }

    private static func quoted(_ text: String) -> String {
        let text = text.count > 300 ? String(text.prefix(299)) + "…" : text
        return "\"" + text + "\""
    }
}

// MARK: - Scripts of the engine

extension BrowserTab {
    /// In the page's own world: its console, its uncaught errors, and what settling waits for: its fetch and XHR requests,
    /// its short timers, and the answers it awaits from sockets and workers. Timers and answers are told only soon after a
    /// step in the page, or after a request of its has ended: a page left alone says nothing of them.
    static let pageHooks = #"""
    (() => {
      const handlers = window.webkit && window.webkit.messageHandlers;
      const channel = handlers && handlers.shellstarPage;
      if (!channel) return;
      const post = channel.postMessage.bind(channel);
      const report = (message) => { try { post(message) } catch (_) {} };
      const P = Promise, then = P.prototype.then, stringify = JSON.stringify, limit = 2000;
      const node = (value) => typeof Node !== 'undefined' && value instanceof Node;
      const describe = (value) => {
        try {
          if (typeof value === 'string') return value;
          if (value instanceof Error) return (value.name || 'Error') + ': ' + value.message;
          if (typeof value === 'function') return 'function ' + (value.name || '(anonymous)');
          if (value === undefined) return 'undefined';
          if (value === null || typeof value !== 'object') return String(value);
          if (node(value)) return '<' + String(value.nodeName).toLowerCase() + (value.id ? '#' + value.id : '') + '>';
          const seen = new WeakSet();
          const text = stringify(value, (key, item) => {
            if (typeof item === 'bigint') return String(item);
            if (typeof item === 'function') return 'function ' + (item.name || '(anonymous)');
            if (item instanceof Error) return (item.name || 'Error') + ': ' + item.message;
            if (node(item)) return '<' + String(item.nodeName).toLowerCase() + '>';
            if (item && typeof item === 'object') { if (seen.has(item)) return '[Circular]'; seen.add(item) }
            return item;
          });
          return text === undefined ? String(value) : text;
        } catch (_) {
          try { return String(value) } catch (_) { return '[object]' }
        }
      };
      const format = (items) => {
        let parts = Array.prototype.slice.call(items), text = '';
        if (typeof parts[0] === 'string' && /%[sdifoOc]/.test(parts[0])) {
          const rest = parts.slice(1);
          const head = parts[0].replace(/%([sdifoOc%])/g, (all, kind) => {
            if (kind === '%') return '%';
            if (!rest.length) return all;
            const item = rest.shift();
            if (kind === 'c') return '';
            if (kind === 'd' || kind === 'i') return String(parseInt(item, 10));
            if (kind === 'f') return String(parseFloat(item));
            return describe(item);
          });
          parts = rest;
          text = head;
        }
        for (const part of parts) {
          text += (text ? ' ' : '') + describe(part);
          if (text.length > limit) break;
        }
        return text.length > limit ? text.slice(0, limit - 1) + '…' : text;
      };
      for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
        const original = console[level];
        if (typeof original !== 'function') continue;
        console[level] = function () {
          report({ kind: 'console', level: level === 'debug' ? 'log' : level, text: format(arguments) });
          return original.apply(this, arguments);
        };
      }
      addEventListener('error', (event) => {
        if (event instanceof ErrorEvent) {
          const where = event.filename ? ' (' + event.filename + ':' + event.lineno + ':' + event.colno + ')' : '';
          report({ kind: 'console', level: 'exception', text: String(event.message || 'Error').slice(0, limit) + where });
          return;
        }
        const target = event.target;
        const source = target && target !== window && (target.currentSrc || target.src || target.href);
        // The app writes the line: with what the server answered, or in place of the failed request's own.
        if (source) report({ kind: 'console', level: 'error', resource: String(source).slice(0, limit), element: String(target.nodeName) });
      }, true);
      // What the page's Content Security Policy refused, in WebKit's own words for it.
      addEventListener('securitypolicyviolation', (event) => {
        const directive = String(event.effectiveDirective || event.violatedDirective || 'default-src');
        const blocked = String(event.blockedURI || '');
        const appears = ' does not appear in the ' + directive + ' directive of the Content Security Policy.';
        let text;
        if (blocked === 'inline') {
          text = (directive.indexOf('style') === 0 ? 'Refused to apply a stylesheet' : 'Refused to execute a script')
            + " because its hash, its nonce, or 'unsafe-inline'" + appears;
        } else if (blocked === 'eval') text = "Refused to evaluate a string as JavaScript because 'unsafe-eval'" + appears;
        else if (blocked === 'wasm-eval') text = "Refused to compile WebAssembly because 'wasm-unsafe-eval'" + appears;
        else text = 'Refused to load ' + (blocked || 'a resource') + ' because it' + appears;
        if (event.disposition === 'report') text = '[Report Only] ' + text;
        if (event.sourceFile) text += ' (' + event.sourceFile + ':' + event.lineNumber + ':' + event.columnNumber + ')';
        const line = { kind: 'console', level: event.disposition === 'report' ? 'warn' : 'error', text: text.slice(0, limit) };
        // A refused URL, which the element that wanted it may report as well.
        if (event.disposition !== 'report' && /^[a-z][a-z0-9+.-]*:/i.test(blocked)) line.blocked = blocked.slice(0, limit);
        report(line);
      }, true);
      addEventListener('unhandledrejection', (event) => {
        report({ kind: 'console', level: 'exception', text: 'Unhandled promise rejection: ' + describe(event.reason).slice(0, limit) });
      });
      const documentID = Math.random().toString(36).slice(2) + Date.now().toString(36);
      let serial = 0;
      const now = performance.now.bind(performance), later = window.setTimeout, never = window.clearTimeout;
      // Until the page has loaded, all it does is part of its coming.
      let until = Infinity;
      const step = (time) => { if (until !== Infinity) until = Math.max(until, now() + time) };
      for (const kind of ['mousedown', 'mouseup', 'click', 'keydown', 'keyup', 'input', 'change', 'submit', 'popstate', 'hashchange']) {
        addEventListener(kind, () => step(600), true);
      }
      addEventListener('load', () => { until = now() + 600 });
      // What the page copies at a step of the agent's is the agent's to read: the clipboard is the person's, who may have
      // something on it. The app says when with an event whose name the page does not know. At any other time the page copies as ever.
      let copies = 0;
      addEventListener('shellstar-copies', () => { copies = now() + 5000 }, true);
      addEventListener('shellstar-copies-over', () => { copies = 0 }, true);
      const copied = (text) => { if (text) report({ kind: 'copy', text: String(text).slice(0, 4000) }) };
      const clipboard = navigator.clipboard && Object.getPrototypeOf(navigator.clipboard);
      if (clipboard && typeof clipboard.writeText === 'function') {
        const writeText = clipboard.writeText, write = clipboard.write;
        clipboard.writeText = { writeText(text) {
          if (now() >= copies) return writeText.apply(this, arguments);
          copied(text);
          return P.resolve();
        } }.writeText;
        if (typeof write === 'function') clipboard.write = { write(items) {
          if (now() >= copies) return write.apply(this, arguments);
          const texts = Array.from(items || []).filter((item) => item && item.types && item.types.includes('text/plain')).map((item) => item.getType('text/plain').then((part) => part.text()));
          return P.all(texts).then((all) => { copied(all.join('\n') || '(no text: a picture or another kind of data)') });
        } }.write;
      }
      const command = window.Document && Document.prototype.execCommand;
      if (typeof command === 'function') Document.prototype.execCommand = { execCommand(name) {
        const kind = String(name).toLowerCase();
        if (kind !== 'copy' && kind !== 'cut' || now() >= copies) return command.apply(this, arguments);
        // As the browser does it: the page is told, and may give a text of its own, else what is selected goes.
        let given = null;
        const at = this.activeElement;
        try {
          const data = new DataTransfer(), event = new ClipboardEvent(kind, { clipboardData: data, bubbles: true, cancelable: true });
          (at || this).dispatchEvent(event);
          if (event.defaultPrevented) given = data.getData('text/plain');
        } catch (_) {}
        const field = at && typeof at.value === 'string' && typeof at.selectionStart === 'number';
        const text = given !== null ? given : field ? at.value.slice(at.selectionStart, at.selectionEnd) : String(this.getSelection() || '');
        if (kind === 'cut' && given === null) command.call(this, 'delete');
        copied(text);
        return !!text;
      } }.execCommand;
      const begin = (name, answer) => {
        const id = documentID + ':' + (++serial);
        report({ kind: 'net', id: id, busy: true, name: name, answer: answer === true });
        return id;
      };
      const end = (id) => { step(200); report({ kind: 'net', id: id, busy: false }) };
      const place = (url) => { try { return String(url && url.url || url).split(/[?#]/)[0].slice(0, 300) } catch (_) { return '' } };
      // Timers of up to half a second, told of as one: while any runs, and at most three set one by the other.
      const timers = new Set();
      let depth = 0, timed = null;
      const told = () => {
        if (timers.size && !timed) timed = begin('timers');
        else if (!timers.size && timed) { const id = timed; timed = null; report({ kind: 'net', id: id, busy: false }) }
      };
      if (typeof later === 'function') {
        window.setTimeout = function setTimeout(work) {
          const wait = Math.max(0, +arguments[1] || 0);
          if (typeof work !== 'function' || wait > 500 || depth > 2 || now() > until) return later.apply(this, arguments);
          const level = depth + 1, given = Array.prototype.slice.call(arguments);
          let id = 0;
          given[0] = function () {
            timers.delete(id);
            const before = depth;
            depth = level;
            try { return work.apply(this, arguments) } finally { depth = before; told() }
          };
          id = later.apply(this, given);
          timers.add(id);
          told();
          return id;
        };
        window.clearTimeout = function clearTimeout(id) {
          if (timers.delete(id)) told();
          return never.apply(this, arguments);
        };
      }
      // What is sent to a socket or a worker is answered by its next message, as a rule.
      for (const [kind, name] of [[window.WebSocket, 'send'], [window.Worker, 'postMessage']]) {
        const original = kind && kind.prototype && kind.prototype[name];
        if (typeof original !== 'function') continue;
        kind.prototype[name] = function () {
          if (now() <= until) {
            const id = begin(name, true);
            this.addEventListener('message', () => end(id), { once: true });
          }
          return original.apply(this, arguments);
        };
      }
      const fetchOriginal = window.fetch;
      if (typeof fetchOriginal === 'function') {
        window.fetch = function fetch() {
          const id = begin(place(arguments[0]));
          let promise;
          try { promise = fetchOriginal.apply(this, arguments) } catch (error) { end(id); throw error }
          // A new promise, so that the page's own unhandled rejections stay unhandled.
          return new P((resolve, reject) => {
            then.call(promise, (value) => { end(id); resolve(value) }, (error) => { end(id); reject(error) });
          });
        };
      }
      const request = window.XMLHttpRequest && window.XMLHttpRequest.prototype;
      if (request && typeof request.send === 'function') {
        const sendOriginal = request.send, openOriginal = request.open, places = new WeakMap();
        request.open = function open(method, url) {
          places.set(this, place(url));
          return openOriginal.apply(this, arguments);
        };
        request.send = function send() {
          const id = begin(places.get(this) || '');
          this.addEventListener('loadend', () => end(id), { once: true });
          try { return sendOriginal.apply(this, arguments) } catch (error) { end(id); throw error }
        };
      }
      addEventListener('pagehide', () => report({ kind: 'gone', document: documentID }));
    })();
    """#

    /// In the engine's world: the trusted keyups, mousedowns and mouseups, and the text inserted whole, that the page saw, so that input is known to have arrived.
    static let engineHooks = #"""
    (() => {
      const handlers = window.webkit && window.webkit.messageHandlers;
      const channel = handlers && handlers.shellstarEngine;
      if (!channel) return;
      const post = channel.postMessage.bind(channel);
      addEventListener('keyup', (event) => { if (event.isTrusted) post('keyup') }, true);
      // Text inserted whole, which is longer than what a key gives.
      addEventListener('input', (event) => { if (event.isTrusted && event.data && event.data.length > 2) post('input') }, true);
      addEventListener('mousedown', (event) => { if (event.isTrusted) post('mousedown') }, true);
      addEventListener('mouseup', (event) => { if (event.isTrusted) post('mouseup') }, true);
    })();
    """#

    /// The addresses to ask for the page's icon, best first: its `link rel=icon` of its own origin or inline, an SVG or
    /// the size nearest `size` first and one for the other colour scheme left out, then its `/favicon.ico`. Three at most.
    static let iconLinksScript = #"""
    if (location.protocol !== 'http:' && location.protocol !== 'https:') return [];
    const score = (link) => {
      const sizes = String(link.getAttribute('sizes') || '').toLowerCase();
      if (sizes === 'any' || /svg/i.test(link.type || '')) return 0;
      const sides = sizes.split(/\s+/).map((each) => parseInt(each, 10)).filter((side) => side > 0);
      return sides.length ? Math.min(...sides.map((side) => side < size ? (size - side) * 2 : side - size)) : size;
    };
    const links = Array.from(document.querySelectorAll('link[rel~="icon" i][href]'))
      .filter((link) => !link.media || matchMedia(link.media).matches)
      .sort((a, b) => score(a) - score(b));
    const found = [];
    for (const link of links) {
      let url;
      try { url = new URL(link.href) } catch (_) { continue }
      if (url.protocol === 'data:' ? url.href.length <= 100000 : url.origin === location.origin) found.push(url.href);
    }
    found.push(location.origin + '/favicon.ico');
    return Array.from(new Set(found)).slice(0, 3);
    """#

    /// The first of `links` that is a picture, as a `data:` URL of its bytes, or null. A link is fetched from the
    /// page's origin without following a redirect, in 4 seconds, or read from its own `data:` URL; at most `limit` bytes.
    static let iconScript = #"""
    const bytesOf = async (href) => {
      if (href.startsWith('data:')) {
        const comma = href.indexOf(','), head = href.slice(5, comma), body = href.slice(comma + 1);
        if (/;base64$/i.test(head)) return Uint8Array.from(atob(body), (each) => each.charCodeAt(0));
        return new TextEncoder().encode(decodeURIComponent(body));
      }
      const control = new AbortController(), timer = setTimeout(() => control.abort(), 4000);
      try {
        const response = await fetch(href, { redirect: 'error', credentials: 'same-origin', cache: 'force-cache', signal: control.signal });
        if (!response.ok || /^text\/html/i.test(response.headers.get('content-type') || '')) return null;
        return new Uint8Array(await response.arrayBuffer());
      } finally { clearTimeout(timer) }
    };
    // PNG, GIF, JPEG, ICO, BMP, WebP, or SVG's text.
    const picture = (bytes) => {
      const starts = (...head) => head.every((each, index) => bytes[index] === each);
      if (starts(0x89, 0x50, 0x4e, 0x47) || starts(0x47, 0x49, 0x46) || starts(0xff, 0xd8, 0xff) || starts(0, 0, 1, 0) || starts(0x42, 0x4d)
          || (starts(0x52, 0x49, 0x46, 0x46) && bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50)) return true;
      const text = new TextDecoder().decode(bytes.subarray(0, 1024)).trim().toLowerCase();
      return text.startsWith('<svg') || text.startsWith('<?xml');
    };
    for (const href of links) {
      try {
        const bytes = await bytesOf(href);
        if (!bytes || !bytes.length || bytes.length > limit || !picture(bytes)) continue;
        let text = '';
        for (let start = 0; start < bytes.length; start += 0x8000) text += String.fromCharCode.apply(null, bytes.subarray(start, start + 0x8000));
        return 'data:;base64,' + btoa(text);
      } catch (_) {}
    }
    return null;
    """#

    /// Where the window and the boxes under a point are scrolled to, to tell whether a wheel moved anything.
    static let scrollStateScript = #"""
    const parts = [scrollX, scrollY];
    for (let element = document.elementFromPoint(x, y); element; element = element.parentElement) parts.push(element.scrollLeft, element.scrollTop);
    return parts.join(',');
    """#

    /// Whether an element has room to scroll the way that is asked for. The page itself scrolls whatever its style says.
    private static let canScroll = #"""
    const root = document.scrollingElement || document.documentElement;
    const can = (element) => {
      const style = getComputedStyle(element), open = (value) => element === root || /(auto|scroll|overlay)/.test(value);
      const down = dy > 0 ? element.scrollTop + element.clientHeight < element.scrollHeight - 1 : element.scrollTop > 0;
      const right = dx > 0 ? element.scrollLeft + element.clientWidth < element.scrollWidth - 1 : element.scrollLeft > 0;
      return (dy !== 0 && open(style.overflowY) && down) || (dx !== 0 && open(style.overflowX) && right);
    };

    """#
    /// Whether anything under the point can move that way. A frame's page is its own: it may.
    static let roomScript = canScroll + #"""
    const reach = (x, y, from) => {
      for (let element = from.elementFromPoint(x, y); element; element = element.parentElement) {
        if (element.localName === 'iframe' || element.localName === 'frame' || can(element)) return true;
        if (element.shadowRoot && element.shadowRoot !== from && reach(x, y, element.shadowRoot)) return true;
      }
      return false;
    };
    return can(root) || reach(x, y, document);
    """#
    /// Scrolls the innermost box under the point that can move that way, else the page.
    static let scrollByScript = canScroll + #"""
    for (let element = document.elementFromPoint(x, y); element && element !== root && element !== document.body; element = element.parentElement) {
      if (can(element)) { element.scrollBy({ left: dx, top: dy, behavior: 'instant' }); return 'element' }
    }
    window.scrollBy({ left: dx, top: dy, behavior: 'instant' });
    return 'page';
    """#
}
