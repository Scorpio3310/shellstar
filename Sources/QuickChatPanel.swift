import AppKit
import Carbon.HIToolbox
import SwiftUI

// A new chat from any app: a shortcut the person records in Settings, and the small window it opens, whose words begin a
// chat without a project (LooseChats.swift).
//
// The shortcut is a hot key of macOS (`RegisterEventHotKey`), which needs no permission and tells the app of these keys
// and no others. It is a key's place on the keyboard with its modifiers, as macOS takes it: another keyboard layout
// changes what the key is called, not which one it is. None is taken until the person records one.

// MARK: - The shortcut

/// A key and the modifiers held with it.
struct QuickShortcut: Equatable, Hashable, Sendable {
    /// The key by its place, as every keyboard event names it (`kVK_…`).
    var code: UInt16
    /// Of ⌃, ⌥, ⇧ and ⌘, the ones held.
    var modifiers: NSEvent.ModifierFlags

    static let known: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    /// The keys that are modifiers themselves, and the globe key.
    private static let bare: ClosedRange<UInt16> = 54 ... 63

    init(code: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.code = code
        self.modifiers = modifiers.intersection(Self.known)
    }

    func hash(into hasher: inout Hasher) { hasher.combine(code); hasher.combine(modifiers.rawValue) }

    /// Whether it can be a shortcut at all: with ⌃, ⌥ or ⌘. Without one of them it would take a letter from every app.
    var sound: Bool { code < 128 && !Self.bare.contains(code) && !modifiers.isDisjoint(with: [.control, .option, .command]) }

    // MARK: Kept

    private static let names: [(String, NSEvent.ModifierFlags)] = [("control", .control), ("option", .option), ("shift", .shift), ("command", .command)]
    /// As the settings folder keeps it: "49 control option".
    var written: String { ([String(code)] + Self.names.filter { modifiers.contains($0.1) }.map(\.0)).joined(separator: " ") }
    /// Nil for anything the app could not have written.
    init?(written: String) {
        let words = written.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first, let code = UInt16(first) else { return nil }
        var held: NSEvent.ModifierFlags = []
        for word in words.dropFirst() {
            guard let name = Self.names.first(where: { $0.0 == word }), !held.contains(name.1) else { return nil }
            held.insert(name.1)
        }
        self.init(code: code, modifiers: held)
        guard sound else { return nil }
    }

    // MARK: Macs' own words for it

    /// The modifiers as a hot key takes them.
    var carbon: UInt32 {
        let pairs: [(NSEvent.ModifierFlags, Int)] = [(.command, cmdKey), (.option, optionKey), (.control, controlKey), (.shift, shiftKey)]
        return pairs.reduce(0) { modifiers.contains($1.0) ? $0 | UInt32($1.1) : $0 }
    }
    init(code: UInt16, carbon: UInt32) {
        var held: NSEvent.ModifierFlags = []
        if carbon & UInt32(cmdKey) != 0 { held.insert(.command) }
        if carbon & UInt32(optionKey) != 0 { held.insert(.option) }
        if carbon & UInt32(controlKey) != 0 { held.insert(.control) }
        if carbon & UInt32(shiftKey) != 0 { held.insert(.shift) }
        self.init(code: code, modifiers: held)
    }

    /// "⌃⌥Space", with the letter that the key types in the keyboard layout now.
    @MainActor func label(_ layout: KeyboardLayout = .current) -> String {
        let marks: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return marks.filter { modifiers.contains($0.0) }.map(\.1).joined() + (Self.keys[code] ?? layout.name(code))
    }
    /// Keys that are called the same in every layout.
    private static let keys: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦", 53: "⎋", 76: "⌤", 123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 114: "Help", 71: "⌧",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    /// The sign that these keys type, which they no longer do as a shortcut: ⌥ with a letter, on many keyboards the only
    /// way to @ or [. Nil when they type none.
    @MainActor func types(_ layout: KeyboardLayout = .current) -> String? {
        guard modifiers == .option || modifiers == [.option, .shift] else { return nil }
        let sign = layout.character(code, held: optionKey | (modifiers.contains(.shift) ? shiftKey : 0))
        return sign.allSatisfy(\.isWhitespace) ? nil : sign
    }

    // MARK: Taken already

    /// Shortcuts that macOS keeps for itself and does not list among those of System Settings.
    static let kept: Set<QuickShortcut> = [
        QuickShortcut(code: 48, modifiers: .command), QuickShortcut(code: 48, modifiers: [.command, .shift]),
        QuickShortcut(code: 53, modifiers: [.command, .option]), QuickShortcut(code: 53, modifiers: [.command, .option, .shift]),
        QuickShortcut(code: 12, modifiers: [.command, .control]), QuickShortcut(code: 49, modifiers: [.command, .control]),
    ]

    /// The item of the app's own menus that this would take the key from.
    @MainActor func item(in menu: NSMenu?, _ layout: KeyboardLayout = .current) -> NSMenuItem? {
        guard let menu else { return nil }
        // What the key gives a menu: the letter alone, and the one it types with ⌘, which in a Cyrillic or Greek layout is
        // a Latin one; and with ⇧ also the sign ⇧ makes of it, as ⌘+ is on many keyboards.
        var pressed: [(key: String, held: NSEvent.ModifierFlags)] = [
            (Self.scalars[code] ?? layout.character(code), modifiers), (Self.scalars[code] ?? layout.character(code, held: cmdKey), modifiers)]
        if modifiers.contains(.shift) {
            for held in [shiftKey, shiftKey | cmdKey] {
                let sign = layout.character(code, held: held)
                // A capital letter is no other key: ⇧⌘N is not ⌘N.
                if !pressed.contains(where: { $0.key.lowercased() == sign.lowercased() }) { pressed.append((sign, modifiers.subtracting(.shift))) }
            }
        }
        func find(_ menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if let found = item.submenu.flatMap(find) { return found }
                guard !item.keyEquivalent.isEmpty else { continue }
                var key = item.keyEquivalent, held = item.keyEquivalentModifierMask.intersection(Self.known)
                // A capital letter in a menu stands for ⇧ with it.
                if key != key.lowercased() { key = key.lowercased(); held.insert(.shift) }
                if pressed.contains(where: { $0.key.lowercased() == key && $0.held == held }) { return item }
            }
            return nil
        }
        return find(menu)
    }
    /// What a menu calls the keys that type no letter.
    private static let scalars: [UInt16: String] = {
        let keys: [(UInt16, Int)] = [(123, NSLeftArrowFunctionKey), (124, NSRightArrowFunctionKey), (125, NSDownArrowFunctionKey), (126, NSUpArrowFunctionKey)]
        var all = Dictionary(uniqueKeysWithValues: keys.map { ($0.0, String(UnicodeScalar($0.1)!)) })
        all[49] = " "; all[36] = "\r"; all[48] = "\t"; all[51] = "\u{8}"; all[53] = "\u{1b}"
        return all
    }()
}

/// What the keys type in a keyboard layout.
@MainActor struct KeyboardLayout {
    /// The layout's own table (`uchr`). Nil for one without: its keys are called by their numbers.
    let table: Data?

    /// The layout chosen now. With an input method, as for Japanese, the layout under it.
    static var current: KeyboardLayout {
        KeyboardLayout(TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()).or(TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue())
    }
    /// A layout by its name ("com.apple.keylayout.Slovenian"), whether it is chosen or not.
    static func named(_ id: String) -> KeyboardLayout? {
        let wanted = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let found = TISCreateInputSourceList(wanted, true)?.takeRetainedValue() as? [TISInputSource], let first = found.first else { return nil }
        let layout = KeyboardLayout(first)
        return layout.table == nil ? nil : layout
    }

    init(_ source: TISInputSource?) {
        guard let source, let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { table = nil; return }
        table = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
    }
    private func or(_ source: TISInputSource?) -> KeyboardLayout { table == nil ? KeyboardLayout(source) : self }

    /// What the key types with these modifiers held (`shiftKey`, `cmdKey`). Empty when it types nothing.
    func character(_ code: UInt16, held: Int = 0) -> String {
        guard let table else { return "" }
        return table.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return "" }
            var dead: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 8)
            let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), UInt32(held >> 8), UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, characters.count, &length, &characters)
            guard status == noErr, length > 0 else { return "" }
            let text = String(utf16CodeUnits: characters, count: length)
            return printable(text) && text != " " ? text : ""
        }
    }
    /// What the key is called: its letter as it stands on the key.
    func name(_ code: UInt16) -> String {
        let text = character(code), large = text.uppercased()
        guard !text.isEmpty else { return "Key \(code)" }
        // ß has no capital of one letter.
        let shown = large.count == text.count ? large : text
        return (65 ... 92).contains(code) ? "Keypad " + shown : shown
    }
}

/// Why a shortcut is not taken.
enum ShortcutFault: Equatable {
    /// It has none of ⌃, ⌥ and ⌘.
    case bare
    /// macOS or another program has it, by its label.
    case taken(String)
    /// An item of the app's own menus has it.
    case own(String)
    /// macOS said no, and not why.
    case refused
    case unsaved

    var words: String {
        switch self {
        case .bare: "Use it with ⌃, ⌥ or ⌘."
        case .taken(let label): "Another program uses \(label). Choose another."
        case .own(let label): "\(appName) uses \(label) itself. Choose another."
        case .refused: "macOS did not give this shortcut to \(appName). Choose another."
        case .unsaved: "Could not save your preference."
        }
    }
}

// MARK: - Asking macOS

/// What the shortcut needs of macOS. The checks stand in for all of it: none of them takes a key on the Mac they run on.
@MainActor struct ShortcutPort {
    /// Asks for the keys. `alone`: only if no other program has them that way, and then no other gets them.
    var take: (_ shortcut: QuickShortcut, _ alone: Bool) -> OSStatus
    var release: () -> Void
    /// The shortcuts of System Settings › Keyboard that are on.
    var system: () -> Set<QuickShortcut>
    var menu: () -> NSMenu?
    var layout: () -> KeyboardLayout = { .current }
    /// Hears every key pressed in the app until the answer is called. `lost`: the keys go elsewhere now.
    var listen: (_ key: @escaping @MainActor (NSEvent) -> Bool, _ lost: @escaping @MainActor () -> Void) -> () -> Void

    #if TESTING
    /// The checks' own answer where one forgot to hand in a port.
    static var macOS: ShortcutPort {
        func stop(_ what: String) -> Never {
            fflush(stdout)
            fputs("FAILED: a check \(what) on this Mac\n", stderr)
            exit(1)
        }
        return ShortcutPort(take: { _, _ in stop("would take a shortcut") }, release: {}, system: { [] }, menu: { nil }, listen: { _, _ in stop("would listen to the keys") })
    }
    #else
    static var macOS: ShortcutPort {
        ShortcutPort(take: { HotKey.shared.take($0, alone: $1) }, release: { HotKey.shared.release() }, system: { HotKey.system() },
                     menu: { NSApp.mainMenu }, listen: HotKey.listen)
    }
    #endif
}

/// The app's one hot key. It hears it wherever the keyboard is: in another app, on another space, over a full screen.
@MainActor final class HotKey {
    static let shared = HotKey()
    /// The keys were pressed. Once for each press, however long they are held.
    var pressed: () -> Void = {}
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var down = false
    private static let signature: OSType = 0x5348_4C4C // "SHLL"

    func take(_ shortcut: QuickShortcut, alone: Bool) -> OSStatus {
        release()
        let status = hear()
        guard status == noErr else { return status }
        return RegisterEventHotKey(UInt32(shortcut.code), shortcut.carbon, EventHotKeyID(signature: Self.signature, id: 1),
                                   GetEventDispatcherTarget(), OptionBits(alone ? kEventHotKeyExclusive : kEventHotKeyNoOptions), &reference)
    }
    func release() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        down = false
    }

    private func hear() -> OSStatus {
        guard handler == nil else { return noErr }
        var kinds = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        return InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard id.signature == HotKey.signature else { return OSStatus(eventNotHandledErr) }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            // macOS sends these to the main run loop, as every event of the app.
            MainActor.assumeIsolated { HotKey.shared.heard(pressed) }
            return noErr
        }, kinds.count, &kinds, nil, &handler)
    }
    private func heard(_ pressed: Bool) {
        let again = down
        down = pressed
        if pressed, !again { self.pressed() }
    }

    static func system() -> Set<QuickShortcut> {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let found = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return read(system: found)
    }
    /// The shortcuts of macOS's list that are on.
    nonisolated static func read(system list: [[String: Any]]) -> Set<QuickShortcut> {
        Set(list.compactMap { entry in
            guard entry["kHISymbolicHotKeyEnabled"] as? Bool == true, let code = entry["kHISymbolicHotKeyCode"] as? Int, (0 ..< 128).contains(code),
                  let held = entry["kHISymbolicHotKeyModifiers"] as? Int else { return nil }
            return QuickShortcut(code: UInt16(code), carbon: UInt32(truncatingIfNeeded: held))
        })
    }

    /// The keys pressed in the app's own windows, before its menus have them.
    static func listen(_ key: @escaping @MainActor (NSEvent) -> Bool, lost: @escaping @MainActor () -> Void) -> () -> Void {
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in MainActor.assumeIsolated { key(event) } ? nil : event }
        let center = NotificationCenter.default
        let ends = [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification, NSApplication.didResignActiveNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { lost() } }
        }
        return {
            if let monitor { NSEvent.removeMonitor(monitor) }
            for end in ends { center.removeObserver(end) }
        }
    }
}

// MARK: - Keeping it, and recording another

/// The shortcut as the person set it, whether macOS gives it to the app, and the recording of another.
@MainActor @Observable final class ShortcutKeeper {
    /// What is kept. Nil is none, which it is until the person records one.
    private(set) var shortcut: QuickShortcut?
    /// The app has it now.
    private(set) var live = false
    private(set) var fault: ShortcutFault?
    private(set) var recording = false
    /// Grows as the keyboard layout changes, for the label.
    private var layouts = 0

    @ObservationIgnored private let store: Store
    @ObservationIgnored let port: ShortcutPort
    @ObservationIgnored private var stop: (() -> Void)?
    @ObservationIgnored private var watch: NSObjectProtocol?

    init(store: Store, port: ShortcutPort) {
        self.store = store
        self.port = port
        shortcut = store.shortcut
    }

    /// Takes the shortcut the person recorded, if there is one. From here on its label follows the keyboard layout.
    func begin() {
        retry()
        guard watch == nil else { return }
        watch = DistributedNotificationCenter.default().addObserver(forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
                                                                    object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutChanged() }
        }
    }
    func end() {
        cancel()
        port.release()
        live = false
        if let watch { DistributedNotificationCenter.default().removeObserver(watch) }
        watch = nil
    }
    /// The keys stay where they are; only what they are called changes.
    func layoutChanged() { layouts += 1 }

    /// Asks again for a shortcut the app does not have, as when the program that had it has quit.
    func retry() {
        guard let shortcut, !live, !recording else { return }
        fault = ask(shortcut)
    }

    /// "⌃⌥Space", or "None" while the app has none.
    var value: String {
        _ = layouts
        if recording { return "Press the keys" }
        return live ? shortcut?.label(port.layout()) ?? "None" : "None"
    }
    /// What the row says under its title.
    var detail: String {
        if let fault { return fault.words }
        if recording { return "Esc keeps it as it is. Delete sets it to None." }
        _ = layouts
        let layout = port.layout()
        if live, let shortcut, let sign = shortcut.types(layout) {
            return "\(shortcut.label(layout)) types \(sign) on this keyboard. As the shortcut it no longer does, in any app."
        }
        return ShortcutRow.text.detail
    }

    // MARK: Recording

    /// Record…: the next keys are the shortcut. The one there is gives way meanwhile, so that it can be pressed again.
    func record() {
        guard !recording else { return }
        port.release()
        live = false
        fault = nil
        recording = true
        stop = port.listen({ [weak self] in self?.type($0) ?? false }, { [weak self] in self?.cancel() })
    }
    /// Esc, a click on Cancel, or another window: the shortcut stays as it was.
    func cancel() {
        guard recording else { return }
        finish()
        fault = nil
        retry()
    }
    private func finish() {
        recording = false
        stop?()
        stop = nil
    }

    /// A key pressed while recording. It goes nowhere else, whatever it is.
    func type(_ event: NSEvent) -> Bool {
        guard recording else { return false }
        guard !event.isARepeat else { return true }
        let pressed = QuickShortcut(code: event.keyCode, modifiers: event.modifierFlags)
        if pressed.modifiers.isEmpty, pressed.code == 53 { cancel() }
        else if pressed.modifiers.isEmpty, [51, 117].contains(pressed.code) { clear() }
        else { set(pressed) }
        return true
    }

    /// Back to None: Delete while recording, and Reset to Defaults.
    func clear() {
        finish()
        port.release()
        live = false
        fault = nil
        do { try store.setShortcut(nil) } catch { return back(.unsaved) }
        shortcut = nil
    }

    /// Takes a new shortcut, when nobody has it. Another one than it was only once it is saved.
    func set(_ next: QuickShortcut) {
        guard next.sound else { fault = .bare; return }
        finish()
        let why = refusal(next) ?? ask(next)
        guard why == nil else { return back(why) }
        do { try store.setShortcut(next) } catch { return back(.unsaved) }
        shortcut = next
        fault = nil
    }
    /// The one there was, with why the other was not taken.
    private func back(_ why: ShortcutFault?) {
        port.release()
        live = false
        retry()
        // The words are about the new one, unless the old one is gone too.
        if fault == nil || shortcut == nil { fault = why }
    }

    /// Who has it already, as far as anybody says.
    private func refusal(_ next: QuickShortcut) -> ShortcutFault? {
        let layout = port.layout()
        if QuickShortcut.kept.contains(next) || port.system().contains(next) { return .taken(next.label(layout)) }
        if next.item(in: port.menu(), layout) != nil { return .own(next.label(layout)) }
        return nil
    }
    /// Asks macOS. First for the app alone, which macOS refuses while another program has the keys that way, then as
    /// every app has its own: a program that only hears them goes on hearing them.
    private func ask(_ next: QuickShortcut) -> ShortcutFault? {
        port.release()
        live = false
        var status = port.take(next, true)
        if status == noErr {
            port.release()
            status = port.take(next, false)
        }
        live = status == noErr
        if live { return nil }
        port.release()
        return status == OSStatus(eventHotKeyExistsErr) ? .taken(next.label(port.layout())) : .refused
    }
}

/// Settings › General › Shortcut for a New Chat.
struct ShortcutRow: View {
    nonisolated static let text = SettingText(id: "shortcut", pane: .general, section: "Shortcut for a New Chat", title: "Shortcut for a New Chat",
                                  detail: "Opens a small window for a new chat, from any app.",
                                  help: "Press Record…, then the keys, with ⌃, ⌥ or ⌘ among them. macOS needs no permission for it. The keys then open the small window wherever you are, so choose some that no app you use needs.",
                                  keywords: ["hotkey", "keyboard", "global", "quick", "window", "record"])
    let keeper: ShortcutKeeper

    var body: some View {
        SettingLine(text: said) {
            HStack(spacing: 8) {
                Text(keeper.value).foregroundStyle(.secondary).monospacedDigit()
                Button(keeper.recording ? "Cancel" : "Record…") { if keeper.recording { keeper.cancel() } else { keeper.record() } }
            }
        }
        .accessibilityElement(children: .contain)
        .onAppear { keeper.retry() }
        .onDisappear { keeper.cancel() }
    }
    private var said: SettingText {
        let text = Self.text
        return SettingText(id: text.id, pane: text.pane, section: text.section, title: text.title, detail: keeper.detail, help: text.help, keywords: text.keywords)
    }
}

// MARK: - The small window

/// What the small window holds: words and files for a new chat without a project. They are kept in memory until a chat
/// has them, also while the window is closed, and not across a quit.
@MainActor @Observable final class QuickChat {
    let state: PickerState
    /// The words and files, in a conversation that never begins: the composer's own way to take pictures and files.
    private(set) var composer: ChatSessionController
    /// What the chat would run on.
    private(set) var harness = ""
    private(set) var model = ""
    /// The words are on their way to a chat.
    private(set) var sending = false
    /// Brings the main window forward, and makes it when there is none. The app sets it.
    @ObservationIgnored var summon: () -> Void = {}
    /// Closes the small window.
    @ObservationIgnored var hide: () -> Void = {}
    /// Asks for files to add. The checks answer for the person.
    @ObservationIgnored var askFiles: (@escaping @MainActor ([URL]) -> Void) -> Void = { _ in }

    init(state: PickerState) {
        self.state = state
        composer = Self.blank("pi", "")
    }
    private static func blank(_ harness: String, _ model: String) -> ChatSessionController {
        ChatSessionController(harness: harness, folder: LooseChats.folder, model: model) { _ in throw ChatEngineError.notRunning }
    }

    var empty: Bool { composer.draft.allSatisfy(\.isWhitespace) && composer.attachments.isEmpty }

    /// The window opens: what a chat would run on may have changed since.
    func open() {
        let (tool, model) = state.loosePlan()
        harness = state.harness(tool).name
        self.model = model
        guard tool != composer.harness || model != composer.model else { return }
        let next = Self.blank(tool, model)
        next.draft = composer.draft
        next.attachments = composer.attachments
        composer = next
    }

    /// Return: the small window closes, and the main one comes forward with the new chat, which gets the words. Until it
    /// has them they stay here, so that nothing is lost when no chat could start.
    func send() {
        guard !sending, !empty else { return }
        sending = true
        Task {
            defer { sending = false }
            let composer = composer
            // A picture just pasted goes with it.
            if ChatAdding.busy(composer) { guard await ChatAdding.done(composer) else { return } }
            let words = LooseWords(text: composer.draft.trimmingCharacters(in: .whitespacesAndNewlines), attachments: composer.attachments)
            hide()
            summon()
            guard case .started(_, took: true) = await state.startLoose(words) else { return }
            // Opened again meanwhile, it may hold the next message: only what went is taken out.
            let now = self.composer, left = now.attachments.filter { file in !words.attachments.contains { $0.id == file.id } }
            if now.draft.trimmingCharacters(in: .whitespacesAndNewlines) == words.text, left.isEmpty {
                // A field of its own for the next message: one whose input method was put away with Esc keeps showing the
                // old words, whatever becomes of them.
                self.composer = Self.blank(now.harness, now.model)
            } else {
                now.attachments = left
            }
        }
    }

    /// The button with the plus.
    func add() {
        let composer = composer
        askFiles { urls in ChatAdding.add(to: composer) { await composer.attach(urls) } }
    }
}

extension PickerState {
    /// The harness and the model that a chat without a project would start with now, as far as the window knows without
    /// asking: the folder's own, else what its first chat would choose. An empty model is not known.
    func loosePlan() -> (tool: String, model: String) {
        let folder = LooseChats.folder, others = recentFolders.filter { !LooseChats.is($0.path) && $0.time > 0 }.map(\.path)
        let tool = uses[folder] ?? listed.flatMap {
            LooseChats.harness(of: $0, last: others.map { uses[$0] ?? fallbackTool } + [fallbackTool], limit: catalog.models.compactMap(\.limit).max())
        } ?? fallbackTool
        let kind = store.engine(for: folder)
        if let own = store.assignments(kind)[folder] { return (tool, own) }
        guard kind == engine.kind else { return (tool, "") }
        let models = catalog.adapted(to: tool)
        return (tool, (models.model(fallback).flatMap { $0.blocked ? nil : $0 } ?? LooseChats.model(in: models, last: others.compactMap { saved[$0] }))?.id ?? "")
    }
}

/// The small window's face: the words, and under them what the chat runs on and what the keys do.
struct QuickChatView: View {
    let chat: QuickChat
    @FocusState private var focused: Bool
    @State private var dropping = false
    @State private var paste = ChatPasteMonitor()
    /// When a Return was last taken. The field submits on the same key a moment later, which does nothing more.
    @State private var returned: ContinuousClock.Instant?
    @Environment(\.colorScheme) private var scheme

    static let width: CGFloat = 440, radius: CGFloat = 22

    var body: some View {
        @Bindable var composer = chat.composer
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous), ready = !chat.empty && !chat.sending
        VStack(alignment: .leading, spacing: 12) {
            ChatAttachmentTray(conversation: composer)
            HStack(alignment: .top, spacing: 8) {
                TextField("Ask anything…", text: $composer.draft, prompt: Text("Ask anything…").foregroundStyle(.tertiary), axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 17)).lineLimit(1 ... 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .focused($focused)
                    .id(ObjectIdentifier(composer))
                    .onKeyPress(.return, phases: .down) { press in
                        switch ChatComposerKeys.enter(press.modifiers, composing: ChatComposerKeys.composing()) {
                        case .send: chat.send()
                        case .newline: ChatComposerKeys.newline(in: $composer.draft)
                        case .pass: returned = nil; return .ignored
                        }
                        returned = .now
                        return .handled
                    }
                    // Esc closes the window, unless an input method has something open that it puts away.
                    .onKeyPress(.escape, phases: .down) { _ in
                        guard !ChatComposerKeys.composing() else { return .ignored }
                        chat.hide()
                        return .handled
                    }
                    .onSubmit {
                        defer { returned = nil }
                        if let returned, ContinuousClock.now - returned < .milliseconds(100) { return }
                        chat.send()
                    }
                    .accessibilityLabel("Message for a new chat")
                Button { chat.send() } label: {
                    Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold))
                        .foregroundStyle(ready ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                        .frame(width: 26, height: 26)
                        .background(ready ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(ChatColumn.well), in: Circle())
                }
                .buttonStyle(.plain).disabled(!ready)
                .help("Send (Return)").accessibilityLabel("Send")
            }
            HStack(spacing: 6) {
                Button("Add Files…", systemImage: "plus") { chat.add() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Add files or pictures to the message")
                Text(line).lineLimit(1).truncationMode(.middle).help(whole)
                Spacer(minLength: 8)
                Text("Return sends · Esc closes").fixedSize()
            }
            .font(.callout).foregroundStyle(ChatInk.secondary)
        }
        .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 12)
        .frame(width: Self.width)
        .background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.99), in: shape)
        .overlay { if dropping { shape.strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4])).allowsHitTesting(false) } }
        .overlay { shape.strokeBorder(ChatLift.edge, lineWidth: scheme == .dark ? 0.5 : 1).allowsHitTesting(false) }
        .overlay { ChatDropCatcher(conversation: composer, dropping: $dropping, paste: paste) }
        .fixedSize(horizontal: false, vertical: true)
        .defaultFocus($focused, true)
        .onAppear { focused = true; paste.start(composer) }
        .onDisappear { paste.stop() }
        .onChange(of: focused, initial: true) {
            paste.focused = focused
            // A field that gets the keyboard has all its words selected, and the next letter would take the place of what
            // was kept. The person goes on writing at the end instead.
            if focused { Task { Self.toEnd(in: paste.window) } }
        }
        .onChange(of: ObjectIdentifier(composer), initial: true) {
            paste.start(composer)
            focused = true
            composer.vision = ChatAttachments.vision(of: composer.model, in: chat.state.catalog.models)
        }
        // The window opens again: the keys go to the field.
        .onReceive(NotificationCenter.default.publisher(for: ChatAttachments.focusing)) { note in
            if (note.object as AnyObject?) === composer { focused = true }
        }
    }

    /// Puts the cursor at the end of the window's text when all of it is selected.
    static func toEnd(in window: NSWindow?) {
        guard let text = window?.firstResponder as? NSTextView, !text.hasMarkedText() else { return }
        let length = (text.string as NSString).length
        if length > 0, text.selectedRange() == NSRange(location: 0, length: length) { text.setSelectedRange(NSRange(location: length, length: 0)) }
    }

    private var place: String { Project(path: LooseChats.folder).name }
    /// "Pi · Qwen4-35B · Chats".
    private var line: String { [chat.harness, LooseChats.short(chat.model), place].filter { !$0.isEmpty }.joined(separator: " · ") }
    private var whole: String { [chat.harness, chat.model, shortened(LooseChats.folder)].filter { !$0.isEmpty }.joined(separator: " · ") }
}

/// The small window: over every app and on every space, with the keyboard but without the app. Making it the key window
/// does not bring the app forward, so what was in front stays there, and the main window where it is.
final class QuickPanel: NSPanel {
    var dismiss: () -> Void = {}

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: QuickChatView.width, height: 80), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        title = "New Chat"
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .floating
        // On the space the person is on, a full screen too, and not in the way of ⌘` or Mission Control.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        // A panel goes with its app otherwise, and this one is there while the app is behind, or hidden.
        hidesOnDeactivate = false
        canHide = false
        becomesKeyOnlyIfNeeded = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        animationBehavior = .utilityWindow
    }
    // A window without a title bar takes no keys otherwise.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) {
        // An input method puts away what it composes with Esc.
        if (firstResponder as? NSTextView)?.hasMarkedText() != true { dismiss() }
    }

    /// The app's menus are the main window's: ⌘W would close the chat shown there, and ⌘Q end them all, from a window that
    /// belongs to none of them. Of their keys only the Edit menu's are for this one, and ⌘W closes it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        switch Self.answer(event, menu: NSApp.mainMenu) {
        case .pass: return super.performKeyEquivalent(with: event)
        case .swallow: return true
        case .close: dismiss(); return true
        case .edit(let action):
            NSApp.sendAction(action, to: nil, from: self)
            return true
        }
    }
    enum Answer: Equatable { case pass, swallow, close, edit(Selector) }
    private static let edits: Set<String> = ["undo:", "redo:", "cut:", "copy:", "paste:", "selectAll:"]
    static func answer(_ event: NSEvent, menu: NSMenu?, _ layout: KeyboardLayout = .current) -> Answer {
        let pressed = QuickShortcut(code: event.keyCode, modifiers: event.modifierFlags)
        guard event.type == .keyDown, !pressed.modifiers.isEmpty, let item = pressed.item(in: menu, layout) else { return .pass }
        if let action = item.action, edits.contains(NSStringFromSelector(action)) { return .edit(action) }
        return item.keyEquivalent.lowercased() == "w" && pressed.modifiers == .command ? .close : .swallow
    }
}

/// Opens and closes the small window.
@MainActor final class QuickChatWindow {
    let chat: QuickChat
    private(set) var panel: QuickPanel?
    /// Puts the window up with the keyboard. The checks replace it, because they must never show one.
    var put: (QuickPanel) -> Void = { $0.makeKeyAndOrderFront(nil) }
    /// The part of the screen it goes on that is free: the one with the pointer, where the person is.
    var visible: () -> NSRect = {
        let pointer = NSEvent.mouseLocation
        return (NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }
    /// Whether a question of the app's holds everything else, as a folder being chosen does.
    var held: () -> Bool = { NSApp.modalWindow != nil }
    /// The window is up. Its own word, as the checks' window never shows.
    private(set) var shown = false

    init(state: PickerState) {
        chat = QuickChat(state: state)
        chat.hide = { [weak self] in self?.close() }
        chat.askFiles = { [weak self] add in self?.askFiles(add) }
    }

    /// The shortcut: opens the window, gives it the keyboard back when it lost it, and closes it when it has it.
    func toggle() {
        guard !held() else { return }
        if shown, panel?.isKeyWindow == true { close() } else { open() }
    }
    func open() {
        let panel = panel ?? make()
        self.panel = panel
        if !shown {
            chat.open()
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.setFrame(Self.frame(panel.contentView?.fittingSize ?? panel.frame.size, in: visible()), display: false)
        }
        shown = true
        put(panel)
        ChatAttachments.focus(chat.composer)
        // Also where the field had the keyboard all along, and its words were given to it anew.
        Task { QuickChatView.toEnd(in: panel) }
    }
    /// What was written stays for the next time.
    func close() {
        guard shown else { return }
        shown = false
        panel?.orderOut(nil)
    }

    private func make() -> QuickPanel {
        let panel = QuickPanel()
        panel.dismiss = { [weak self] in self?.close() }
        panel.contentView = NSHostingView(rootView: QuickChatView(chat: chat).onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] in self?.fit($0) })
        return panel
    }
    /// The window grows downwards with its words.
    private func fit(_ size: CGSize) {
        guard let panel, size.height > 0, abs(panel.frame.height - size.height) > 0.5 else { return }
        panel.setFrame(Self.grown(panel.frame, to: size.height), display: true)
        panel.invalidateShadow()
    }

    /// Where the window opens: in the middle, its centre halfway down the upper third.
    nonisolated static func frame(_ size: CGSize, in screen: NSRect) -> NSRect {
        let top = min(screen.maxY - screen.height / 6 + size.height / 2, screen.maxY)
        return NSRect(x: (screen.midX - size.width / 2).rounded(), y: (top - size.height).rounded(), width: size.width, height: size.height)
    }
    /// The same window with another height, its top where it is.
    nonisolated static func grown(_ frame: NSRect, to height: CGFloat) -> NSRect {
        NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
    }

    /// Files for the message. The window that asks is over the small one, and the app stays behind.
    private func askFiles(_ add: @escaping @MainActor ([URL]) -> Void) {
        guard let panel else { return }
        let ask = NSOpenPanel()
        ask.allowsMultipleSelection = true
        ask.canChooseDirectories = false
        ask.prompt = "Add"
        ask.level = .modalPanel
        ask.begin { [weak self, weak panel] answer in
            if answer == .OK { add(ask.urls) }
            if let self, let panel, self.shown { self.put(panel) }
        }
    }
}
