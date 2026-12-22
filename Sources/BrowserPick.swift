import SwiftUI
import AppKit
import ImageIO
import WebKit

// Point at an element in the pane to tell the agent about it: the person chooses Point at Element, moves over the
// page (the element under the pointer is outlined), clicks one, and a line about it is typed into the chat's input.
// A chat in the Chat view gets it as a chip on its composer instead, with a picture of the element, which goes as the
// same line and, to a model that sees, the picture.

// MARK: Starting and stopping

extension BrowserHub {
    /// Whether the chat's tab has a page to point at.
    func pointable(_ chat: UUID) -> Bool { policy.enabled && pages[chat]?.url != nil }
    /// Starts pointing at an element in the chat's pane, which shows if it was hidden, or stops it.
    func point(_ chat: OpenChat, _ on: Bool) {
        guard on else { picking.remove(chat.id); return }
        guard pointable(chat.id) else { return }
        // A page on its way would end the pointing as it comes: its elements are others.
        guard pages[chat.id]?.loading != true else { NSSound.beep(); return }
        shown.insert(chat.id)
        picking.insert(chat.id)
    }
}

extension PickerState {
    /// Point at Element, for the chat shown: while its tab has a page, by the rules of the window's other commands.
    var pointEnabled: Bool {
        guard closeRequest == nil, screen == .projects, canToggleBrowser, let chat = terminals.shown else { return false }
        return browsers.picking.contains(chat.id) || browsers.pointable(chat.id)
    }
    var pointing: Bool { terminals.shown.map { browsers.picking.contains($0.id) } ?? false }
    func togglePointing() {
        guard pointEnabled, let chat = terminals.shown else { return }
        // The page comes to the front, from behind the chat's connections.
        if !pointing { network.tabs.remove(chat.id) }
        browsers.point(chat, !pointing)
    }
}

/// The View menu's Point at Element, for the chat that is shown. Like Show Browser, it asks the window's state itself.
@MainActor final class BrowserPickMenu: NSObject, NSMenuItemValidation {
    static let title = "Point at Element"
    /// As Start Element Selection in Safari's Web Inspector, and the element pickers of other browsers.
    static let shortcut = (key: "c", modifiers: NSEvent.ModifierFlags([.command, .shift]))
    /// Whether a key is the shortcut, Caps Lock or not.
    static func matches(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .shift, .option, .control]) == shortcut.modifiers
            && event.charactersIgnoringModifiers?.lowercased() == shortcut.key
    }
    private let state: @MainActor () -> PickerState?
    init(state: @escaping @MainActor () -> PickerState?) { self.state = state }

    @objc func point(_ sender: NSMenuItem) { state()?.togglePointing() }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let state = state()
        item.state = state?.pointing == true ? .on : .off
        return state?.pointEnabled == true
    }
}

/// The toolbar's button that starts and stops pointing, for the chat shown.
struct BrowserPickButton: View {
    let state: PickerState
    let chat: OpenChat
    var width = BrowserToolbar.button.width
    @Environment(\.browserHub) private var standIn

    var body: some View {
        let hub = standIn ?? state.browsers
        // A page that opens or goes changes whether there is anything to point at.
        let _ = hub.revision
        let on = hub.picking.contains(chat.id)
        Button { hub.point(chat, !on) } label: {
            Label(BrowserPickMenu.title, systemImage: "scope").labelStyle(.iconOnly)
                .frame(width: width, height: BrowserToolbar.button.height)
        }
        // In the accent colour while on, as a toolbar's chosen tool is; else as the toolbar's other buttons.
        .buttonStyle(BrowserChromeButtonStyle(on: on))
        .disabled(!on && !hub.pointable(chat.id))
        .accessibilityAddTraits(on ? .isSelected : [])
        .help(Self.help(chat.harness))
    }

    static func help(_ harness: Harness) -> String { "Point at something in the page to tell \(harness.name) about it. Esc stops." }
}

// MARK: The layer over the page

/// Over the page, of its size, above the agent's pointer. It takes the mouse only while the person points, so that
/// the page never sees those moves and clicks (and the person does not take the browser over by pointing).
/// Its points go to the page through the web view, whatever holds the two: a stage that shows the page smaller
/// than its size included.
final class BrowserPickLayer: NSView {
    private(set) weak var tab: BrowserTab?
    private(set) weak var chat: OpenChat?
    private(set) weak var hub: BrowserHub?
    /// Types the line into the chat's input. The checks stand in for the terminal.
    var insert: @MainActor (OpenChat, String) -> Bool = { $0.insert($1) }
    /// Whether the chat is in the Chat view, whose composer takes the element as a chip, and puts it there.
    var inChat: @MainActor (OpenChat) -> Bool = { $0.conversation != nil }
    var attach: @MainActor (OpenChat, ChatAttachment) -> Bool = { $0.attach($1) }
    /// The outline drawn now, in this view's points, and the words beside it.
    private(set) var outline: NSRect?
    private(set) var caption = ""
    /// The element under the pointer, as the page library last said.
    private(set) var hovered: PagePick?

    /// How often the element under a moving pointer is asked for. The newest point wins.
    static let throttle = Duration.milliseconds(50)
    /// How far around the element its picture reaches, in CSS pixels.
    nonisolated static let margin = 8.0
    /// The layers on screen, so that a pane built again does not end the pointing.
    private static let layers = NSHashTable<BrowserPickLayer>.weakObjects()

    /// Whether the pointing this layer shows is under way: the chat is picking, and the layer is in a window.
    private(set) var active = false
    private var monitor: Any?
    private var watches: [NSKeyValueObservation] = []
    private var tracked = false
    /// The page the pointing began on. Another one has other elements.
    private var generation = 0
    private var wanted: NSPoint?
    private var outside = false
    private var looking = false
    private var lastLook = ContinuousClock.now - .seconds(1)
    private var choosing = false
    /// The rest of the click that pointed, such as the second click of a double click, is the pointing's too.
    private var quietUntil: ContinuousClock.Instant?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
        Self.layers.add(self)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    func attach(tab: BrowserTab, chat: OpenChat, hub: BrowserHub) {
        let moved = self.tab !== tab
        (self.tab, self.chat, self.hub) = (tab, chat, hub)
        if moved { follow(tab) }
        if !tracked { track() }
        sync()
    }

    var picking: Bool {
        guard let chat, let hub else { return false }
        return hub.picking.contains(chat.id)
    }
    private var quiet: Bool { quietUntil.map { ContinuousClock.now < $0 } ?? false }
    override func hitTest(_ point: NSPoint) -> NSView? { active || quiet ? super.hitTest(point) : nil }

    // MARK: Following the hub and the page

    /// The hub says when pointing starts and stops: the button, the menu, closing the tab.
    private func track() {
        guard let hub else { return }
        tracked = true
        withObservationTracking { _ = hub.picking } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.tracked = false
                self?.track()
                self?.sync()
            }
        }
    }
    /// A new page in the tab ends the pointing: its elements are others, and so are its refs.
    private func follow(_ tab: BrowserTab) {
        watches = [
            tab.webView.observe(\.isLoading, options: [.new]) { [weak self] _, change in
                let loading = change.newValue == true
                MainActor.assumeIsolated { self?.navigated(loading: loading) }
            },
            tab.webView.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.navigated(loading: false) } },
        ]
    }
    private func navigated(loading: Bool) {
        guard active else { return }
        // The person did not end it: a beep says so.
        if loading || page?.generation != generation { stop(); NSSound.beep() }
    }
    private var page: (any BrowserHub.Page)? { chat.flatMap { hub?.pages[$0.id] } }

    private func sync() {
        let now = picking && window != nil && page != nil
        guard now != active else { return }
        active = now
        if now { begin() } else { end() }
    }
    private func begin() {
        generation = page?.generation ?? 0
        quietUntil = nil
        // The moves over the page are the pointing's, not the page's: a local monitor takes them before the window
        // hands them to the web view's own tracking areas. Escape stops, wherever the keyboard is in the window.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .cursorUpdate, .mouseEntered, .mouseExited, .keyDown]) { [weak self] event in
            let taken = MainActor.assumeIsolated { self?.swallows(event) ?? false }
            return taken ? nil : event
        }
        window?.invalidateCursorRects(for: self)
        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if over(point) {
                NSCursor.crosshair.set()
                look(at: point)
            }
        }
    }
    private func end() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        wanted = nil
        show(nil)
        window?.invalidateCursorRects(for: self)
    }
    /// Ends the pointing for the chat.
    func stop() {
        if let chat { hub?.picking.remove(chat.id) }
        sync()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sync()
        guard window == nil, picking, let chat, let hub else { return }
        // The pane went, or was built again: the pointing ends, unless a layer of the chat is back on screen.
        let id = chat.id
        Task { @MainActor [weak hub] in
            guard let hub, hub.picking.contains(id), !Self.layers.allObjects.contains(where: { $0.chat?.id == id && $0.window != nil }) else { return }
            hub.picking.remove(id)
        }
    }

    // MARK: The person's events

    /// What the window's local monitor asks: true takes the event from the window, so that the page never sees it.
    func swallows(_ event: NSEvent) -> Bool {
        guard active, let window, event.windowNumber == window.windowNumber else { return false }
        switch event.type {
        case .keyDown:
            guard event.keyCode == 53 else { return false }
            stop()
            return true
        case .mouseMoved, .cursorUpdate, .mouseEntered, .mouseExited:
            let point = convert(event.locationInWindow, from: nil)
            guard over(point) else {
                if event.type == .mouseMoved { look(at: nil) }
                return false
            }
            NSCursor.crosshair.set()
            if event.type == .mouseMoved { look(at: point) }
            return true
        default:
            return false
        }
    }
    override func mouseMoved(with event: NSEvent) {
        // Where no monitor took the move first.
        if !active || !swallows(event) { super.mouseMoved(with: event) }
    }
    override func cursorUpdate(with event: NSEvent) {
        if active { NSCursor.crosshair.set() } else { super.cursorUpdate(with: event) }
    }
    override func resetCursorRects() {
        if active { addCursorRect(bounds, cursor: .crosshair) }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { active }
    override func mouseDown(with event: NSEvent) {
        guard active else {
            if !quiet { super.mouseDown(with: event) }
            return
        }
        // Control-click is the right button's click.
        if event.modifierFlags.contains(.control) { stop(); return }
        let point = convert(event.locationInWindow, from: nil), picture = event.modifierFlags.contains(.option)
        Task { await choose(at: point, picture: picture) }
    }
    override func mouseUp(with event: NSEvent) { if !active && !quiet { super.mouseUp(with: event) } }
    override func mouseDragged(with event: NSEvent) { if !active && !quiet { super.mouseDragged(with: event) } }
    override func rightMouseDown(with event: NSEvent) { if active { stop() } else if !quiet { super.rightMouseDown(with: event) } }
    override func otherMouseDown(with event: NSEvent) { if !active && !quiet { super.otherMouseDown(with: event) } }
    override func menu(for event: NSEvent) -> NSMenu? { active ? nil : super.menu(for: event) }
    override func keyDown(with event: NSEvent) { if active && event.keyCode == 53 { stop() } else { super.keyDown(with: event) } }
    override func cancelOperation(_ sender: Any?) { if active { stop() } else { super.cancelOperation(sender) } }

    /// Scrolling while pointing scrolls the page. A scroll never hands the browser to the person, here or anywhere.
    /// What is under the pointer is asked again afterwards.
    override func scrollWheel(with event: NSEvent) {
        guard active || quiet, let webView = tab?.webView else { return super.scrollWheel(with: event) }
        webView.scrollWheel(with: event)
        if active { look(at: convert(event.locationInWindow, from: nil)) }
    }

    // MARK: What is under the pointer

    /// Asks for the element under the pointer at most every `throttle`, the newest point first. Nil: no outline.
    private func look(at point: NSPoint?) {
        // An answer still on its way when the pointer leaves the page outlines nothing.
        guard let point else { wanted = nil; outside = true; show(nil); return }
        wanted = point
        outside = false
        guard !looking else { return }
        looking = true
        Task { @MainActor in
            defer { looking = false }
            while active, wanted != nil {
                let wait = lastLook + Self.throttle - ContinuousClock.now
                if wait > .zero { try? await Task.sleep(for: wait) }
                guard active, let point = wanted else { break }
                wanted = nil
                lastLook = .now
                let pick = await inspect(at: point, keep: false)
                guard active, !choosing else { break }
                show(outside ? nil : pick)
            }
        }
    }
    private func inspect(at point: NSPoint, keep: Bool) async -> PagePick? {
        guard let page, let css = pagePoint(point) else { return nil }
        return try? await PageScripts.inspect(Self.evaluator(page), at: css, keep: keep)
    }
    static func evaluator(_ page: any BrowserHub.Page) -> PageScripts.Evaluate {
        { body, arguments in try await page.evaluate(body, arguments: arguments, in: PageScripts.world) }
    }

    /// The click: the element as the agent will know it, one line about it in the chat's input, and the keyboard
    /// back in the terminal; in the Chat view a chip on the composer, with the element's picture, and the keyboard back
    /// in the composer. Nothing under the point: the pointing goes on. Returns the line, for the checks.
    @discardableResult
    func choose(at point: NSPoint, picture: Bool) async -> String? {
        guard active, !choosing, let chat, let hub, let page else { return nil }
        choosing = true
        defer { choosing = false }
        guard var pick = await inspect(at: point, keep: true), active, page.generation == generation else { return nil }
        // The ref as the agent writes it: `t2:e7` in tab t2.
        if let named = page as? BrowserHub.NamedPage { pick.element = named.named(pick.element) }
        show(pick)
        if !pick.element.ref.isEmpty, let record = hub.groups[chat.id]?.frontRecord, record.page === page { hub.remember(record, [pick.element]) }
        let viewport = tab.map { CGSize(width: $0.webView.bounds.width / zoom, height: $0.webView.bounds.height / zoom) } ?? page.viewport
        let chip = inChat(chat)
        let file = chip ? await Self.picture(of: pick.element, page: page, viewport: viewport)
            : picture ? await Self.picture(of: pick.element, page: page, viewport: viewport, in: hub.filesFolder) : nil
        // Esc, or another page, while the picture was taken: nothing goes into the chat.
        guard active, page.generation == generation else { return nil }
        quietUntil = .now + .seconds(NSEvent.doubleClickInterval)
        stop()
        if chip {
            let attachment = Self.attachment(pick, picture: file?.path)
            if !attach(chat, attachment) { NSSound.beep() }
            return attachment.element?.line
        }
        let line = Self.line(pick, picture: file?.path)
        if insert(chat, line) {
            if let window = chat.view.window { window.makeFirstResponder(chat.view) }
        } else {
            NSSound.beep()
        }
        return line
    }

    // MARK: Points and boxes

    /// Whether a point of this view is over the page.
    private func over(_ point: NSPoint) -> Bool { bounds.contains(point) && pagePoint(point) != nil }
    private var zoom: CGFloat { max(0.05, (tab?.webView.pageZoom ?? 1) * (tab?.webView.magnification ?? 1)) }
    /// A point of this view in the page's viewport, CSS pixels from its top left. Nil outside the page.
    private func pagePoint(_ point: NSPoint) -> CGPoint? {
        guard let webView = tab?.webView else { return nil }
        let inView = webView.convert(point, from: self)
        guard webView.bounds.contains(inView) else { return nil }
        let y = webView.isFlipped ? inView.y : webView.bounds.height - inView.y
        return CGPoint(x: inView.x / zoom, y: y / zoom)
    }
    /// An element's box, in this view's points.
    private func box(of element: PageElement) -> NSRect? {
        guard let webView = tab?.webView, element.width >= 1, element.height >= 1 else { return nil }
        var rect = NSRect(x: element.x * zoom, y: element.y * zoom, width: element.width * zoom, height: element.height * zoom)
        if !webView.isFlipped { rect.origin.y = webView.bounds.height - rect.maxY }
        let page = convert(webView.bounds, from: webView)
        let shown = convert(rect, from: webView).intersection(page)
        return shown.isNull || shown.width < 1 || shown.height < 1 ? nil : shown
    }

    // MARK: Drawing

    private func show(_ pick: PagePick?) {
        hovered = pick
        let rect = pick.flatMap { box(of: $0.element) }, words = pick.map(Self.caption) ?? ""
        guard rect != outline || words != caption else { return }
        outline = rect
        caption = words
        needsDisplay = true
    }
    /// Screen points to one unit of this view. A page shown smaller than its size scales this view with it, and the
    /// outline and its words keep their size on screen.
    private var unit: CGFloat {
        let size = convert(NSSize(width: 1, height: 1), to: nil).width
        return size.isFinite && size > 0.01 ? 1 / size : 1
    }
    override func draw(_ dirtyRect: NSRect) {
        guard active, let outline else { return }
        let accent = NSColor.controlAccentColor, u = unit
        let frame = outline.intersection(bounds.insetBy(dx: u, dy: u))
        guard !frame.isNull, frame.width > 0, frame.height > 0 else { return }
        let path = NSBezierPath(roundedRect: frame, xRadius: 3 * u, yRadius: 3 * u)
        accent.withAlphaComponent(0.14).setFill()
        path.fill()
        accent.setStroke()
        path.lineWidth = 2 * u
        path.stroke()
        guard !caption.isEmpty else { return }
        let text = NSAttributedString(string: caption, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize * u, weight: .semibold), .foregroundColor: NSColor.white,
        ])
        let size = text.size()
        let width = min(ceil(size.width) + 12 * u, max(24 * u, bounds.width - 8 * u)), height = ceil(size.height) + 4 * u
        // Above the element when there is room, else under it, else inside its top.
        var y = frame.minY - height - 4 * u
        if y < 2 * u { y = frame.maxY + 4 * u <= bounds.height - height - 2 * u ? frame.maxY + 4 * u : frame.minY + 4 * u }
        let x = min(max(frame.minX, 4 * u), max(4 * u, bounds.width - width - 4 * u))
        let pill = NSRect(x: x, y: y, width: width, height: height)
        accent.setFill()
        NSBezierPath(roundedRect: pill, xRadius: 4 * u, yRadius: 4 * u).fill()
        text.draw(with: pill.insetBy(dx: 6 * u, dy: 2 * u), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    // MARK: The line and the picture

    /// What is typed into the chat's input: one line, ending in a space so that the person goes on typing.
    /// `[Browser: button "Sign In" [e7] · #signin · localhost:5173/login] `: the element as a snapshot names it, its
    /// ref for the browser's tools (`t2:e7` in tab t2), a selector for the code, the page as the address field shows it.
    static func line(_ pick: PagePick, picture: String? = nil) -> String {
        let element = pick.element, name = plain(element.name), text = plain(pick.text ?? "")
        var head = role(element)
        let shown = name.isEmpty ? text : name
        if !shown.isEmpty { head += " " + quoted(shown, 60) }
        let ref = plain(element.ref)
        if ref.range(of: #"^(t\d+:)?e\d+$"#, options: .regularExpression) != nil { head += " [\(ref)]" }
        // The library's states are single lowercase words. Pointing moves the focus, so that one says nothing.
        let states = element.states.filter { $0 != "focused" && !$0.isEmpty && $0.count <= 20 && $0.allSatisfy { ("a" ... "z").contains($0) } }
        if !states.isEmpty { head += " " + states.prefix(4).joined(separator: " ") }
        if !name.isEmpty, !text.isEmpty { head += " showing " + quoted(text, 40) }
        var parts = [head]
        if let selector = pick.selector.map(plain), !selector.isEmpty, selector.count <= 120 { parts.append(selector) }
        let page = plain(BrowserPane.display(URL(string: pick.url)))
        if !page.isEmpty { parts.append(PageElement.shorten(page, to: 80)) }
        if let picture { parts.append("picture " + (picture.contains(" ") ? "\"\(picture)\"" : picture)) }
        return "[Browser: " + unmentioned(plain(parts.joined(separator: " · "))) + "] "
    }
    /// A word that begins with @ is a file to Claude Code's input, which would look for one: from the page it is
    /// only a word, so its @ becomes the full-width ＠. An @ inside a word, as in an e-mail address, stays.
    nonisolated static func unmentioned(_ text: String) -> String {
        text.replacingOccurrences(of: #"(^|[\s"'(\[{])@"#, with: "$1＠", options: .regularExpression)
    }
    /// The words beside the outline: `button "Sign In"`.
    static func caption(_ pick: PagePick) -> String {
        let name = plain(pick.element.name.isEmpty ? pick.text ?? "" : pick.element.name)
        return name.isEmpty ? role(pick.element) : role(pick.element) + " " + quoted(name, 40)
    }
    /// The role as the snapshots name it, `button` or `menuitemcheckbox`. A page's own role attribute could be any
    /// text: what is no role's word is an element.
    private static func role(_ element: PageElement) -> String {
        let role = plain(element.role)
        guard role != "generic", role.range(of: #"^[a-z][a-z0-9-]{0,23}$"#, options: .regularExpression) != nil else { return "element" }
        return role
    }
    private static func quoted(_ text: String, _ most: Int) -> String {
        "\"" + PageElement.quoted(PageElement.shorten(text, to: most)) + "\""
    }
    /// Words from the page as plain text on one line: no control or format characters that a terminal or a model
    /// could take for more than text, no line breaks, nothing private. Joiners stay, for the scripts that need them.
    nonisolated static func plain(_ text: String) -> String {
        let kept = text.unicodeScalars.map { scalar -> Character in
            if scalar == "\u{200C}" || scalar == "\u{200D}" { return Character(scalar) }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: return " "
            default: return Character(scalar)
            }
        }
        return String(kept).split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    /// A picture of the element with a little margin, for Option-click: in `<files>/points/`, which only this user can
    /// enter. `viewport` is in CSS pixels, as the element's box is.
    static func picture(of element: PageElement, page: any BrowserHub.Page, viewport: CGSize, in files: URL?) async -> URL? {
        guard let files, let png = try? await page.screenshot(full: false) else { return nil }
        return try? save(png, around: element, viewport: viewport, in: files.appendingPathComponent("points", isDirectory: true))
    }
    /// The picture of an element for its chip in the Chat view: with the chat's other pictures, which are kept as long
    /// as its conversation shows them.
    static func picture(of element: PageElement, page: any BrowserHub.Page, viewport: CGSize) async -> URL? {
        guard let png = try? await page.screenshot(full: false), let cut = try? cut(png, around: element, viewport: viewport) else { return nil }
        return try? ChatAttachments.write(cut, extension: "png", in: ChatAttachments.folder)
    }
    /// The element as a chip of the Chat view's composer: the line a terminal gets, and what the chip shows.
    static func attachment(_ pick: PagePick, picture: String?) -> ChatAttachment {
        let url = URL(string: pick.url), ref = plain(pick.element.ref)
        let host = url.map { $0.isFileURL ? $0.lastPathComponent : ($0.host(percentEncoded: false) ?? "") + ($0.port.map { ":\($0)" } ?? "") } ?? ""
        let element = ChatElement(line: String(line(pick).dropLast()), label: caption(pick), host: plain(host.isEmpty ? BrowserPane.display(url) : host),
                                  ref: ref.range(of: #"^(t\d+:)?e\d+$"#, options: .regularExpression) != nil ? ref : nil,
                                  selector: pick.selector.map(plain).flatMap { $0.isEmpty ? nil : PageElement.shorten($0, to: 120) },
                                  page: PageElement.shorten(plain(BrowserPane.display(url)), to: 80))
        return ChatAttachment(path: picture ?? "", kind: .element, element: element)
    }
    /// Cuts the element out of a picture of the viewport and saves it, readable by this user only. Pictures older
    /// than an hour go, as screenshots do. The picture may have more pixels than the viewport has CSS pixels.
    nonisolated static func save(_ png: Data, around element: PageElement, viewport: CGSize, in folder: URL) throws -> URL {
        let data = try cut(png, around: element, viewport: viewport)
        try BrowserHub.guarded(folder)
        BrowserHub.sweep(folder)
        let file = folder.appendingPathComponent(UUID().uuidString + ".png")
        guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: file.path])
        }
        return file
    }
    /// The element cut out of a picture of the viewport, with `margin` around it, as a PNG.
    nonisolated static func cut(_ png: Data, around element: PageElement, viewport: CGSize) throws -> Data {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let scale = viewport.width >= 1 ? CGFloat(image.width) / viewport.width : 1
        let around = CGRect(x: element.x - margin, y: element.y - margin, width: element.width + 2 * margin, height: element.height + 2 * margin)
        let rect = CGRect(x: around.minX * scale, y: around.minY * scale, width: around.width * scale, height: around.height * scale).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = NSMutableData()
        guard !rect.isNull, rect.width >= 1, rect.height >= 1, let cut = image.cropping(to: rect),
              let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, cut, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
