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

/// Draws the item in the menu bar: the app's mark, a prompt and its cursor, and the number of chats
/// that wait in a badge. While a chat works the cursor blinks, as it does in a terminal. One colour
/// with holes in it, so macOS tints it as it tints every other item, light or dark.
enum MenuBarMark {
    static let height: CGFloat = 16
    /// The mark is the app icon's, at the size where its cursor is three points by six and stands on
    /// whole points: every edge of it lands on a pixel.
    private static let mark = CGSize(width: 12, height: 12)
    private static let chevron = [CGPoint(x: 0.05, y: 3.345), CGPoint(x: 4.7, y: 8), CGPoint(x: 0.05, y: 12.655),
                                  CGPoint(x: 1.45, y: 14.06), CGPoint(x: 7.5, y: 8), CGPoint(x: 1.45, y: 1.94)]
    private static let cursor = NSRect(x: 9, y: 5, width: 3, height: 6)
    private static let gap: CGFloat = 3.5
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

    /// `frame` counts the steps of the animation while a chat works: the cursor is there on the even
    /// steps and gone on the odd ones. `still` is for whoever has asked macOS for less motion: the
    /// cursor stays where it is, hollow, which says the same without moving.
    static func image(_ tally: ChatTally, frame: Int = 0, still: Bool = false) -> NSImage {
        let working = tally.working > 0, text = label(tally.waiting)
        let image = NSImage(size: size(tally), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            NSColor.black.setFill()
            let prompt = NSBezierPath()
            prompt.move(to: chevron[0])
            chevron.dropFirst().forEach { prompt.line(to: $0) }
            prompt.close()
            prompt.fill()
            if !working || still || frame % 2 == 0 {
                cursor.fill()
                if working && still {
                    context.setBlendMode(.destinationOut)
                    cursor.insetBy(dx: 1, dy: 1).fill()
                    context.setBlendMode(.normal)
                }
            }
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
    private(set) var tally = ChatTally()
    /// Whether the setting is on. The item itself is there only where there is a menu bar to put it in.
    private(set) var shown = false

    /// A place in the Mac's menu bar, for the app itself. The checks run outside an app bundle and
    /// get none: they must leave the menu bar of the Mac they run on as it is.
    static func system() -> NSStatusItem? {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "oStarMenuBarItem"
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
    }
    private func remove() {
        timer?.invalidate()
        timer = nil
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }
    private func draw() {
        guard let button = item?.button else { return }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let moving = tally.working > 0 && !still
        if !moving { frame = 0 }
        button.image = MenuBarMark.image(tally, frame: frame, still: still)
        button.toolTip = appName + ": " + tally.summary
        button.setAccessibilityLabel(appName)
        button.setAccessibilityValue(tally.summary)
        if moving, timer == nil {
            // A cursor's pace: slow enough to cost nothing, and only while a chat works.
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.step() }
            }
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !moving, let timer {
            timer.invalidate()
            self.timer = nil
        }
    }
    private func step() {
        frame = (frame + 1) % 6
        draw()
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
        items.append(command(Command.openFolder.title, #selector(openFolder(_:))))
        items.append(.separator())
        items.append(command(Command.settings.title, #selector(openSettings(_:))))
        items.append(command("Quit \(appName)", #selector(quit(_:))))
        return items
    }
    /// What a chat is doing, in words: its state, then its title or what it waits for. Claude Code
    /// leads its title with a mark that turns while it works, which the state has said already.
    static func detail(_ chat: OpenChat) -> String {
        let text = chat.subtitle.drop { !($0.isLetter || $0.isNumber) }
        return text.isEmpty ? chat.status : chat.status + " · " + text
    }
    /// A chat's name behind the mark its row has in the sidebar. The mark is part of the title,
    /// because macOS leaves a menu item's own image out of most menus. A tab stop keeps the names in
    /// one line whatever the width of the mark.
    static func title(_ chat: OpenChat) -> NSAttributedString {
        let font = NSFont.menuFont(ofSize: 0), small = chat.running && !chat.attention
        let colour: NSColor = chat.attention ? .systemOrange : chat.running ? .systemGreen : .secondaryLabelColor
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
        if chat.attention { return "bell.badge.fill" }
        if chat.dormant { return "clock.arrow.circlepath" }
        if case .ended(let code) = chat.phase { return code == 0 ? "checkmark.circle" : "exclamationmark.circle" }
        return chat.running ? "circle.fill" : "circle.dotted"
    }
    @objc private func showChat(_ sender: NSMenuItem) { actions.show(sender.representedObject as? OpenChat.ID) }
    @objc private func showWindow(_ sender: NSMenuItem) { actions.show(nil) }
    @objc private func openFolder(_ sender: NSMenuItem) { actions.openFolder() }
    @objc private func openSettings(_ sender: NSMenuItem) { actions.settings() }
    @objc private func quit(_ sender: NSMenuItem) { actions.quit() }
}
