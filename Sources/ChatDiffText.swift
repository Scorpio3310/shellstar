import SwiftUI
import AppKit

// A diff's lines, in one view however many they are. With a view for each line, all of a file's were made at once as it came
// into a scrolled sheet, and SwiftUI laid them out again at each step. Here AppKit draws the strip that comes into view.

/// The lines of a diff on their grounds, their numbers and signs at the left, where they stay while longer lines scroll
/// sideways beside them. As wide as it is told to be.
struct ChatDiffText: NSViewRepresentable {
    struct Content: Equatable {
        var lines: [ChatDiffLine]
        var path: String
        /// Whether the numbers are the file's.
        var numbered: Bool
        var size: CGFloat = ChatType.standard.code
    }
    let content: Content

    func makeNSView(context: Context) -> ChatDiffBox { ChatDiffBox() }
    func updateNSView(_ box: ChatDiffBox, context: Context) { box.show(content) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView box: ChatDiffBox, context: Context) -> CGSize? { box.fitting(proposal.width) }
}

final class ChatDiffBox: NSView {
    /// The room over the first line and under the last.
    static let pad: CGFloat = 5
    /// The room after the longest line.
    static let end: CGFloat = 10

    /// What a line takes at a size of the code: every line the same, whatever letters are in it.
    struct Measures {
        let font: NSFont, line: CGFloat, baseline: CGFloat, letter: CGFloat

        init(_ size: CGFloat) {
            font = .monospacedSystemFont(ofSize: size - 0.5, weight: .regular)
            let natural = ceil(font.ascender - font.descender + font.leading)
            line = natural + 3
            baseline = (1.5 + natural + font.descender).rounded()
            letter = ("0" as NSString).size(withAttributes: [.font: font]).width
        }
        func height(_ lines: Int) -> CGFloat { CGFloat(lines) * line + 2 * ChatDiffBox.pad }
    }

    private(set) var content = ChatDiffText.Content(lines: [], path: "", numbered: true)
    private(set) var measures = Measures(ChatType.standard.code)
    let text: ChatDiffTextView
    let side: ChatSideways
    private let grounds = ChatDiffGrounds(), numbers = ChatDiffNumbers()
    /// How wide the longest line is.
    private var widest: CGFloat = 0
    /// Where the code begins, after the numbers and the signs.
    private(set) var gutter: CGFloat = 0
    private var rows: [NSAccessibilityElement]?
    #if TESTING
    /// How many lines' numbers were drawn.
    var drawn: Int { numbers.drawn }
    #endif

    init() {
        text = ChatDiffTextView.make()
        side = ChatSideways(text)
        super.init(frame: .zero)
        for part in [grounds, numbers, side] as [NSView] { addSubview(part) }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }
    override var isFlipped: Bool { true }

    func show(_ new: ChatDiffText.Content) {
        guard content != new else { return }
        if new.size != content.size { measures = Measures(new.size) }
        content = new
        text.show(new, measures)
        widest = text.widest
        // As wide as the longest number, and as before for a short one.
        let digits = new.lines.reduce(0) { max($0, $1.number ?? 0) }
        let right = new.numbered ? max(34 + max(0, (new.size - 12) * 2.5), CGFloat(String(digits).count) * measures.letter + 6).rounded(.up) : 0
        gutter = (new.numbered ? right + 8 : 12) + ChatDiffNumbers.sign
        numbers.show(new, measures, right: right)
        grounds.show(new.lines, line: measures.line)
        rows = nil
        needsLayout = true
    }

    func fitting(_ width: CGFloat?) -> CGSize {
        let own = gutter + widest + Self.end
        return CGSize(width: width.map { $0.isFinite ? $0 : own } ?? own, height: measures.height(content.lines.count))
    }

    override func layout() {
        super.layout()
        let height = CGFloat(content.lines.count) * measures.line
        grounds.frame = NSRect(x: 0, y: Self.pad, width: bounds.width, height: height)
        numbers.frame = NSRect(x: 0, y: Self.pad, width: gutter, height: height)
        side.frame = NSRect(x: gutter, y: Self.pad, width: max(0, bounds.width - gutter), height: height)
        side.show(CGSize(width: widest + Self.end, height: height))
    }

    // MARK: VoiceOver

    // Each line is one element, which says what became of it, its number and its code. They are made when somebody asks.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Changed lines" }
    override func accessibilityChildren() -> [Any]? {
        if let rows { return rows }
        let line = measures.line, made = content.lines.enumerated().map { index, shown in
            let row = ChatDiffRowElement()
            row.setAccessibilityRole(.staticText)
            row.setAccessibilityParent(self)
            row.setAccessibilityValue(Self.said(shown))
            row.box = self
            row.place = NSRect(x: 0, y: Self.pad + CGFloat(index) * line, width: 0, height: line)
            return row as NSAccessibilityElement
        }
        rows = made
        return made
    }
    /// "Added line 42: const total = 0;"
    static func said(_ line: ChatDiffLine) -> String {
        guard let code = line.line else { return "More of the file between" }
        let what = code.kind == .added ? "Added line" : code.kind == .removed ? "Removed line" : "Line"
        return what + (line.number.map { " \($0)" } ?? "") + ": " + (code.text.isEmpty ? "empty" : ChatMarks.shown(code.text))
    }
}

/// The grounds of added and removed lines, from edge to edge whatever the code does: a layer for the lines of one kind that
/// follow each other, which nothing draws. Filled by hand, the strip that comes into view cost more than the text in it.
private final class ChatDiffGrounds: NSView {
    private var runs: [(kind: DiffModel.Line.Kind, top: CGFloat, height: CGFloat, layer: CALayer)] = []

    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ lines: [ChatDiffLine], line: CGFloat) {
        for run in runs { run.layer.removeFromSuperlayer() }
        runs = []
        var row = 0
        while row < lines.count {
            let kind = lines[row].line?.kind
            var next = row + 1
            while next < lines.count, lines[next].line?.kind == kind { next += 1 }
            if let kind, kind != .context {
                let layer = CALayer()
                self.layer?.addSublayer(layer)
                runs.append((kind, CGFloat(row) * line, CGFloat(next - row) * line, layer))
            }
            row = next
        }
        place()
        colour()
    }
    private func place() { still { for run in runs { run.layer.frame = CGRect(x: 0, y: run.top, width: bounds.width, height: run.height) } } }
    private func colour() {
        still {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                for run in runs { run.layer.backgroundColor = (run.kind == .added ? ChatColumn.addedGroundColor : ChatColumn.removedGroundColor).cgColor }
            }
        }
    }
    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
    override func layout() { super.layout(); place() }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); place() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); colour() }
}

/// The lines' numbers and signs.
private final class ChatDiffNumbers: NSView {
    /// The room of a sign, at the right.
    static let sign: CGFloat = 14
    private var content = ChatDiffText.Content(lines: [], path: "", numbered: true), measures = ChatDiffBox.Measures(ChatType.standard.code)
    /// Where the numbers end.
    private var right: CGFloat = 0
    #if TESTING
    private(set) var drawn = 0
    #endif

    init() { super.init(frame: .zero) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }
    override var isFlipped: Bool { true }

    func show(_ new: ChatDiffText.Content, _ measures: ChatDiffBox.Measures, right: CGFloat) {
        (content, self.measures, self.right) = (new, measures, right)
        needsDisplay = true
    }
    override func draw(_ dirty: NSRect) {
        let dirty = dirty.intersection(bounds), line = measures.line
        guard !dirty.isEmpty else { return }
        let first = max(0, Int(dirty.minY / line)), last = min(content.lines.count - 1, Int(dirty.maxY / line))
        guard first <= last else { return }
        #if TESTING
        drawn += last - first + 1
        #endif
        func put(_ words: String, _ colour: NSColor, row: Int, left: CGFloat) {
            (words as NSString).draw(with: NSRect(x: left, y: CGFloat(row) * line + measures.baseline, width: 1_000, height: 0),
                                     options: [], attributes: [.font: measures.font, .foregroundColor: colour], context: nil)
        }
        for row in first ... last {
            let shown = content.lines[row]
            guard let code = shown.line else { put("⋯", ChatInk.numberColor, row: row, left: content.numbered ? 30 : 12); continue }
            if content.numbered, let number = shown.number {
                put("\(number)", ChatInk.numberColor, row: row, left: right - CGFloat(String(number).count) * measures.letter)
            }
            switch code.kind {
            case .added: put("+", ChatColumn.addedColor, row: row, left: bounds.width - Self.sign)
            case .removed: put("−", ChatColumn.removedColor, row: row, left: bounds.width - Self.sign)
            case .context: break
            }
        }
    }
}

/// A line's place on the screen, worked out when it is asked for: the box may have been scrolled since.
private final class ChatDiffRowElement: NSAccessibilityElement {
    weak var box: ChatDiffBox?
    var place = NSRect.zero
    override func accessibilityFrame() -> NSRect {
        guard let box, let window = box.window else { return .zero }
        return window.convertToScreen(box.convert(NSRect(x: 0, y: place.minY, width: box.bounds.width, height: place.height), to: nil))
    }
}

/// The code of a diff's lines, selected and copied as plain text over as many of them as one likes.
final class ChatDiffTextView: NSTextView, @preconcurrency NSLayoutManagerDelegate {
    private var shown = ChatShownText()
    private var measures = ChatDiffBox.Measures(ChatType.standard.code)
    /// How wide the longest line is.
    private(set) var widest: CGFloat = 0
    #if TESTING
    private(set) var drawn: CGFloat = 0
    override func draw(_ dirty: NSRect) { drawn += dirty.intersection(bounds).height; super.draw(dirty) }
    #endif

    static func make() -> ChatDiffTextView {
        let view = NSTextView.chatCode { ChatDiffTextView(frame: $0, textContainer: $1) }
        view.layoutManager?.delegate = view
        return view
    }

    func show(_ content: ChatDiffText.Content, _ measures: ChatDiffBox.Measures) {
        self.measures = measures
        let style = NSMutableParagraphStyle()
        style.alignment = .left
        style.baseWritingDirection = .leftToRight
        style.lineBreakMode = .byClipping
        style.tabStops = []
        style.defaultTabInterval = 4 * measures.letter
        let looks: [NSAttributedString.Key: Any] = [.font: measures.font, .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
        let all = NSMutableAttributedString(), language = ChatSyntax.language(path: content.path)
        widest = 0
        for (index, line) in content.lines.enumerated() {
            // Every line here is one in the text, or the ones after it would stand beside other numbers.
            let code = ChatMarks.shown(line.line?.text ?? "").replacingOccurrences(of: "\n", with: "‹U+000A›")
            let words = NSMutableAttributedString(string: code + (index + 1 < content.lines.count ? "\n" : ""), attributes: looks)
            ChatSyntax.ink(words, code, language: language)
            widest = max(widest, Self.width(code, looks, letter: measures.letter))
            all.append(words)
        }
        shown.show(all, in: self)
    }
    /// All letters of the font are as wide, but not those another font lends it.
    private static func width(_ code: String, _ looks: [NSAttributedString.Key: Any], letter: CGFloat) -> CGFloat {
        var columns = 0
        for byte in code.utf8 {
            guard byte < 0x80 else { return ceil((code as NSString).size(withAttributes: looks).width) }
            columns = byte == 0x09 ? (columns / 4 + 1) * 4 : columns + 1
        }
        return ceil(CGFloat(columns) * letter)
    }

    // Every line is as tall as the others and stands on the same height in it, also one with letters of another font.
    func layoutManager(_ manager: NSLayoutManager, shouldSetLineFragmentRect rect: UnsafeMutablePointer<NSRect>, lineFragmentUsedRect used: UnsafeMutablePointer<NSRect>,
                       baselineOffset: UnsafeMutablePointer<CGFloat>, in container: NSTextContainer, forGlyphRange range: NSRange) -> Bool {
        rect.pointee.size.height = measures.line
        used.pointee.size.height = measures.line
        baselineOffset.pointee = measures.baseline
        return true
    }

    // Tab goes on to the sheet's buttons, and a click still takes the keys here. Return is for the button that Return presses.
    override var canBecomeKeyView: Bool { false }
    override func keyDown(with event: NSEvent) {
        if [36, 76].contains(event.keyCode) { nextResponder?.keyDown(with: event) } else { super.keyDown(with: event) }
    }
    // What it stands in scrolls, not the text.
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    // A selection that is drawn past the edge scrolls the box, and what the box stands in.
    override func autoscroll(with event: NSEvent) -> Bool {
        let own = super.autoscroll(with: event)
        return enclosingScrollView?.superview?.autoscroll(with: event) == true || own
    }
}

extension NSTextView {
    /// A view of code that is read: selected and copied as plain text, its lines as long as they are.
    static func chatCode<View: NSTextView>(_ make: (NSRect, NSTextContainer) -> View) -> View {
        let storage = NSTextStorage(), layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        // The lines are as long as they are: the block scrolls sideways.
        let endless = CGFloat.greatestFiniteMagnitude
        let container = NSTextContainer(size: NSSize(width: endless, height: endless))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layout.addTextContainer(container)
        let view = make(.zero, container)
        view.isEditable = false
        view.isSelectable = true
        // What is copied is the code, without the colours it has here.
        view.isRichText = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.usesFindBar = false
        // Selected code keeps its colours, as in an editor.
        view.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        return view
    }
}

// MARK: Sideways

/// Scrolls what is wider than its box sideways, and leaves every other gesture to what the box stands in.
final class ChatSideways: NSScrollView {
    private(set) var shade: ChatShade!
    /// Whether the gesture at hand is this box's.
    private var own = false

    init(_ content: NSView) {
        super.init(frame: .zero)
        drawsBackground = false
        contentView.drawsBackground = false
        borderType = .noBorder
        hasHorizontalScroller = false
        hasVerticalScroller = false
        automaticallyAdjustsContentInsets = false
        horizontalScrollElasticity = .automatic
        verticalScrollElasticity = .none
        documentView = content
        shade = ChatShade(self)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }

    /// The content's own size, at least as wide as the box.
    func show(_ size: CGSize) {
        let new = NSRect(x: 0, y: 0, width: max(bounds.width, size.width), height: size.height)
        if documentView?.frame != new { documentView?.frame = new }
        shade.look()
    }

    override func scrollWheel(with event: NSEvent) {
        // Decided as the gesture begins, for all of it with its momentum. A wheel's notches each are one.
        if event.phase == .began || event.phase == .mayBegin || event.phase.isEmpty && event.momentumPhase.isEmpty {
            own = shade.hidden.left + shade.hidden.right > 0 && abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        }
        if own { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
    }
}

/// Fades what scrolls sideways at each side where it goes on, so that a line cut there does not look ended. The ground behind
/// it does not fade, and neither do the scroll bars.
@MainActor final class ChatShade {
    /// How wide the fade is.
    static let width: CGFloat = 28
    private weak var scroll: NSScrollView?
    private let layer = CAGradientLayer()
    private var watchers: [NSObjectProtocol] = []
    /// How far each side has faded at its very edge, from 0 to 1.
    private(set) var faded: (left: CGFloat, right: CGFloat) = (0, 0)

    init(_ scroll: NSScrollView) {
        self.scroll = scroll
        layer.startPoint = CGPoint(x: 0, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 0.5)
        let clip = scroll.contentView
        clip.wantsLayer = true
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        scroll.documentView?.postsFrameChangedNotifications = true
        for (name, view) in [(NSView.boundsDidChangeNotification, clip), (NSView.frameDidChangeNotification, clip), (NSView.frameDidChangeNotification, scroll.documentView)] as [(Notification.Name, NSView?)] {
            guard let view else { continue }
            watchers.append(NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } })
        }
        look()
    }
    isolated deinit { leave() }
    func leave() {
        for watcher in watchers { NotificationCenter.default.removeObserver(watcher) }
        watchers = []
        if scroll?.contentView.layer?.mask === layer { scroll?.contentView.layer?.mask = nil }
    }

    /// How much of the content is hidden at the left and at the right.
    var hidden: (left: CGFloat, right: CGFloat) {
        guard let scroll, let content = scroll.documentView else { return (0, 0) }
        let shown = scroll.contentView.bounds
        return (max(0, shown.minX - content.frame.minX), max(0, content.frame.maxX - shown.maxX))
    }
    func look() {
        guard let clip = scroll?.contentView else { return }
        let hidden = hidden, shown = clip.bounds
        // It comes with the scroll, over its own width, and does not jump in.
        faded = shown.width > 2 * Self.width ? (min(1, hidden.left / Self.width), min(1, hidden.right / Self.width)) : (0, 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // What has a mask is put together apart from the rest at every frame: only where there is something to fade.
        guard faded.left > 0.01 || faded.right > 0.01 else {
            if clip.layer?.mask === layer { clip.layer?.mask = nil }
            return
        }
        layer.frame = shown
        layer.colors = [1 - faded.left, 1, 1, 1 - faded.right].map { CGColor(gray: 0, alpha: $0) }
        layer.locations = [0, NSNumber(value: Double(Self.width / shown.width)), NSNumber(value: Double(1 - Self.width / shown.width)), 1]
        if clip.layer?.mask !== layer { clip.layer?.mask = layer }
    }
}

extension View {
    /// Fades the scroll view that this is the content of, where the content goes on sideways (`ChatShade`).
    func shadedSideways() -> some View { background { ChatShaded() } }
}
private struct ChatShaded: NSViewRepresentable {
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) {}

    final class Finder: NSView {
        private var shade: ChatShade?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            shade?.leave()
            shade = window == nil ? nil : enclosingScrollView.map(ChatShade.init)
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
