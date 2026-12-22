import AppKit

/// How the open chats are doing, in the numbers the menu bar shows.
struct ChatTally: Equatable, Sendable {
    /// Chats whose program runs or is about to.
    var running = 0
    /// Of those, the ones whose program says it is at work.
    var working = 0
    /// Chats that want the person. The Dock icon shows the same number.
    var waiting = 0

    /// For the tooltip and VoiceOver.
    var summary: String {
        guard running > 0 || waiting > 0 else { return "No chat is running" }
        var parts = [running == 1 ? "1 chat running" : "\(running) chats running"]
        if working > 0 { parts.append("\(working) working") }
        if waiting > 0 { parts.append("\(waiting) waiting for you") }
        return parts.joined(separator: ", ")
    }
}

extension ChatTally {
    @MainActor init(_ chats: [OpenChat]) {
        self.init(running: chats.count { !$0.over },
                  working: chats.count { $0.running && !$0.attention && $0.activity == .working },
                  waiting: chats.count(where: \.attention))
    }
}

/// Draws the item in the menu bar: the app's mark, a prompt's chevron and an asterisk, and the number
/// of chats that wait in a badge. While a chat works the asterisk turns. One colour with holes in it,
/// so macOS tints it as it tints every other item, light or dark.
enum MenuBarMark {
    static let height: CGFloat = 16
    /// The chevron is as tall as the old mark's, so that its stroke is as heavy: about two points.
    private static let tall = 11.5
    private static let middle = 8.0
    /// The asterisk stands a little further from the chevron than in the icon: when it turns, an arm
    /// that points at the chevron still clears its point by this much.
    private static let clearance = 0.95
    /// The mark leaves room on the right for the asterisk's arms when they turn sideways.
    private static let mark = CGSize(width: (star.x + ShellstarMark.asteriskRadius(height: tall)).rounded(.up), height: 16)
    /// The asterisk turns this far in a step, and comes back to how it started after `frames` steps:
    /// with six arms it looks the same every sixth of a turn.
    static let frames = 10
    static let pace: TimeInterval = 0.1
    /// Whole points, so that the badge's edges fall on pixels on a display of any scale.
    private static let gap: CGFloat = 4
    private static let badge: CGFloat = 13
    private static var digits: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 9.5, weight: .bold), .foregroundColor: NSColor.black]
    }

    /// What the badge says. More than nine chats that wait are "9+": the menu bar is no place for long numbers.
    static func label(_ waiting: Int) -> String { waiting <= 0 ? "" : waiting > 9 ? "9+" : "\(waiting)" }
    private static func badgeWidth(_ text: String) -> CGFloat {
        let width = NSAttributedString(string: text, attributes: digits).size().width
        return max(badge, (width + 7).rounded(.up))
    }
    static func size(_ tally: ChatTally) -> CGSize {
        var width = mark.width
        if tally.waiting > 0 { width += gap + badgeWidth(label(tally.waiting)) }
        return CGSize(width: width, height: height)
    }
    /// The asterisk's centre in the item.
    static var star: CGPoint {
        CGPoint(x: ShellstarMark.chevronWidth(height: tall) + clearance + ShellstarMark.asteriskRadius(height: tall), y: middle)
    }

    /// `frame` counts the steps of the animation while a chat works: the asterisk is turned by
    /// `frame` tenths of a sixth of a turn. `still` is for whoever has asked macOS for less motion:
    /// the asterisk stays upright with a hole in its middle, which says the same without moving.
    /// The hole is part of the path, filled even-odd: it lies inside the asterisk, and the chevron and
    /// the asterisk never overlap, so nothing else changes.
    static func image(_ tally: ChatTally, frame: Int = 0, still: Bool = false) -> NSImage {
        let working = tally.working > 0, text = label(tally.waiting)
        let turn = working && !still ? Double(frame % frames) / Double(frames) * 2 * .pi / Double(ShellstarMark.arms) : 0
        let image = NSImage(size: size(tally), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            NSColor.black.setFill()
            let shapes = [ShellstarMark.chevron(height: tall, left: 0, middle: middle),
                          ShellstarMark.asterisk(height: tall, center: star, turn: turn)]
            context.addPath(ShellstarMark.path(shapes, radius: ShellstarMark.corner * tall))
            if working && still {
                let hole = ShellstarMark.arm * tall * 0.55
                context.addEllipse(in: CGRect(x: star.x - hole, y: star.y - hole, width: hole * 2, height: hole * 2))
            }
            context.fillPath(using: .evenOdd)
            if !text.isEmpty {
                let pill = NSRect(x: mark.width + gap, y: (height - badge) / 2, width: badgeWidth(text), height: badge)
                NSColor.black.setFill()
                NSBezierPath(roundedRect: pill, xRadius: badge / 2, yRadius: badge / 2).fill()
                // The number is a hole too, so it shows in whatever is behind the menu bar.
                let number = NSAttributedString(string: text, attributes: digits), size = number.size()
                context.setBlendMode(.destinationOut)
                number.draw(at: NSPoint(x: pill.midX - size.width / 2, y: pill.midY - size.height / 2))
                context.setBlendMode(.normal)
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// The app's item in the menu bar: how the open chats are doing at a glance, and a menu that brings the
/// window back. With it the app stays when its window is closed, and the chats go on running.
@MainActor
final class MenuBarItem: NSObject, NSMenuDelegate {
    /// What the menu asks of the app.
    struct Actions {
        /// Brings the window forward, and shows a chat in it when one is named.
        var show: (OpenChat.ID?) -> Void = { _ in }
        var newChat: () -> Void = {}
        var openFolder: () -> Void = {}
        var settings: () -> Void = {}
        var quit: () -> Void = {}
        /// The setting was turned on or off.
        var changed: (Bool) -> Void = { _ in }
    }
    var actions = Actions()
    private let state: PickerState
    private let place: @MainActor () -> NSStatusItem?
    private var item: NSStatusItem?
    private var timer: Timer?
    private var frame = 0
    /// What makes the item draw itself again besides the chats: the setting for less motion, and
    /// whether the menu bar can be seen at all.
    private var watchers: [(NotificationCenter, NSObjectProtocol)] = []
    private(set) var tally = ChatTally()
    /// Whether the setting is on. The item itself is there only where there is a menu bar to put it in.
    private(set) var shown = false

    /// A place in the Mac's menu bar, for the app itself. The checks run outside an app bundle and
    /// get none: they must leave the menu bar of the Mac they run on as it is.
    static func system() -> NSStatusItem? {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "ShellstarMenuBarItem"
        return item
    }
    init(state: PickerState, place: @escaping @MainActor () -> NSStatusItem? = { MenuBarItem.system() }) {
        self.state = state
        self.place = place
        super.init()
    }

    /// Shows the item and keeps it true to the setting and to the chats from here on.
    func begin() { follow() }
    private func follow() {
        let (wanted, next) = withObservationTracking {
            (state.menuBar, ChatTally(state.terminals.chats))
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        tally = next
        if wanted != shown {
            shown = wanted
            if wanted { install() } else { remove() }
            actions.changed(wanted)
        }
        draw()
    }
    private func install() {
        guard item == nil, let item = place() else { return }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        item.button?.imagePosition = .imageOnly
        self.item = item
        let workspace = NSWorkspace.shared.notificationCenter, windows = NotificationCenter.default
        watchers = [
            (workspace, workspace.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                              object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.draw() }
            }),
            // A full-screen app hides the menu bar, and a display that sleeps shows nothing: the
            // asterisk waits for someone to see it.
            (windows, windows.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] note in
                let window = (note.object as? NSWindow).map(ObjectIdentifier.init)
                MainActor.assumeIsolated {
                    guard let self, let window, window == self.item?.button?.window.map(ObjectIdentifier.init) else { return }
                    self.draw()
                }
            }),
        ]
    }
    private func remove() {
        timer?.invalidate()
        timer = nil
        for (center, watcher) in watchers { center.removeObserver(watcher) }
        watchers = []
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }
    private func draw() {
        guard let button = item?.button else { return }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let moving = tally.working > 0 && !still
        let seen = button.window.map { $0.occlusionState.contains(.visible) } ?? true
        if !moving { frame = 0 }
        button.image = MenuBarMark.image(tally, frame: frame, still: still)
        let summary = appName + ": " + tally.summary
        if button.toolTip != summary {
            button.toolTip = summary
            button.setAccessibilityLabel(appName)
            button.setAccessibilityValue(tally.summary)
        }
        if moving && seen, timer == nil {
            // Ten small steps a second: a calm sixth of a turn each second, and only while a chat works.
            let timer = Timer(timeInterval: MenuBarMark.pace, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.step() }
            }
            timer.tolerance = MenuBarMark.pace / 5
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !(moving && seen), let timer {
            timer.invalidate()
            self.timer = nil
        }
    }
    /// One step of the turn: only the picture changes, not what the item says.
    private func step() {
        frame = (frame + 1) % MenuBarMark.frames
        item?.button?.image = MenuBarMark.image(tally, frame: frame)
    }

    // MARK: The menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for item in entries() { menu.addItem(item) }
    }
    /// The open chats as the sidebar lists them, then what brings the window back, and Quit.
    func entries() -> [NSMenuItem] {
        func command(_ title: String, _ action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            return item
        }
        var items: [NSMenuItem] = []
        let chats = state.terminals.chats
        if chats.isEmpty {
            let none = NSMenuItem(title: "No Open Chats", action: nil, keyEquivalent: "")
            none.isEnabled = false
            items.append(none)
        } else {
            items.append(.sectionHeader(title: "Open Chats"))
            for chat in chats {
                let item = command(chat.name, #selector(showChat(_:)))
                item.attributedTitle = Self.title(chat)
                item.subtitle = Self.detail(chat)
                item.representedObject = chat.id
                item.toolTip = "\(shortened(chat.folder)) · \(chat.about)"
                items.append(item)
            }
        }
        items.append(.separator())
        items.append(command("Show \(appName)", #selector(showWindow(_:))))
        items.append(command(Command.newChat.title, #selector(newChat(_:))))
        items.append(command(Command.openFolder.title, #selector(openFolder(_:))))
        items.append(.separator())
        items.append(command(Command.settings.title, #selector(openSettings(_:))))
        items.append(command("Quit \(appName)", #selector(quit(_:))))
        return items
    }
    /// What a chat is doing, in words: its state, then its title or what it waits for. Claude Code
    /// leads its title with a mark that turns while it works, which the state has said already.
    static func detail(_ chat: OpenChat) -> String {
        let text = chat.subtitle.drop(while: SidebarWords.mark)
        return text.isEmpty ? chat.status : chat.status + " · " + text
    }
    /// A chat's name behind the mark its row has in the sidebar. The mark is part of the title,
    /// because macOS leaves a menu item's own image out of most menus. A tab stop keeps the names in
    /// one line whatever the width of the mark.
    static func title(_ chat: OpenChat) -> NSAttributedString {
        let troubled = chat.attention || chat.running && (chat.stopped || chat.stuck != nil)
        let font = NSFont.menuFont(ofSize: 0), small = chat.running && !troubled
        let colour: NSColor = troubled ? .systemOrange : chat.running ? .systemGreen : .secondaryLabelColor
        let look = NSImage.SymbolConfiguration(pointSize: font.pointSize * (small ? 0.62 : 0.92), weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [colour]))
        let title = NSMutableAttributedString()
        if let image = NSImage(systemSymbolName: symbol(chat), accessibilityDescription: chat.status)?.withSymbolConfiguration(look) {
            let mark = NSTextAttachment()
            mark.image = image
            title.append(NSAttributedString(attachment: mark))
        }
        title.append(NSAttributedString(string: "\t" + chat.name))
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .left, location: 21)]
        paragraph.lineBreakMode = .byTruncatingMiddle
        title.addAttributes([.font: font, .paragraphStyle: paragraph], range: NSRange(location: 0, length: title.length))
        return title
    }
    /// The marks of the sidebar's rows.
    static func symbol(_ chat: OpenChat) -> String {
        if chat.attention { return chat.stopped ? "exclamationmark.circle.fill" : chat.call?.stuck == true ? StuckWords.symbol : "bell.badge.fill" }
        if chat.running && chat.stopped { return "exclamationmark.circle" }
        if chat.running && chat.stuck != nil { return StuckWords.symbol }
        if chat.dormant { return "clock.arrow.circlepath" }
        if case .ended(let code) = chat.phase { return code == 0 ? "checkmark.circle" : "exclamationmark.circle" }
        return chat.running ? "circle.fill" : "circle.dotted"
    }
    @objc private func showChat(_ sender: NSMenuItem) { actions.show(sender.representedObject as? OpenChat.ID) }
    @objc private func showWindow(_ sender: NSMenuItem) { actions.show(nil) }
    /// One without a project: from the menu bar no project is the one meant.
    @objc private func newChat(_ sender: NSMenuItem) { actions.newChat() }
    @objc private func openFolder(_ sender: NSMenuItem) { actions.openFolder() }
    @objc private func openSettings(_ sender: NSMenuItem) { actions.settings() }
    @objc private func quit(_ sender: NSMenuItem) { actions.quit() }
}
