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
        var table = ChatSyntax.Table.usual
    }
    let content: Content
    /// In Review the lines can be answered.
    var answers: ChatDiffAnswers? = nil

    func makeNSView(context: Context) -> ChatDiffBox { ChatDiffBox() }
    func updateNSView(_ box: ChatDiffBox, context: Context) { box.show(content, answers) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView box: ChatDiffBox, context: Context) -> CGSize? { box.fitting(proposal.width) }
}

/// Room under some of a diff's lines, for what is said of them (ChatLineNoteViews.swift). The lines stay one text around it: a selection
/// goes on across it, and all of them scroll sideways together.
struct ChatDiffRooms: Equatable {
    struct Room: Equatable { var row: Int, height: CGFloat }
    private(set) var all: [Room] = []

    init(_ heights: [Int: CGFloat] = [:]) { all = heights.filter { $0.value > 0 }.sorted { $0.key < $1.key }.map { Room(row: $0.key, height: $0.value) } }
    var total: CGFloat { all.reduce(0) { $0 + $1.height } }
    func under(_ row: Int) -> CGFloat { all.first { $0.row == row }?.height ?? 0 }
    /// Where a row begins, under those before it and their rooms.
    func top(_ row: Int, _ line: CGFloat) -> CGFloat { all.reduce(CGFloat(row) * line) { $1.row < row ? $0 + $1.height : $0 } }
    /// The row at a height. Nil in a room.
    func row(at height: CGFloat, _ line: CGFloat) -> Int? {
        let near = near(height, line)
        return height < top(near, line) + line ? near : nil
    }
    /// The row there, or the one whose room it is.
    func near(_ height: CGFloat, _ line: CGFloat) -> Int {
        var over: CGFloat = 0
        for room in all {
            guard height >= CGFloat(room.row + 1) * line + over else { break }
            over += room.height
            if height < CGFloat(room.row + 1) * line + over { return room.row }
        }
        return Int(((height - over) / line).rounded(.down))
    }
}

/// What Review adds to a diff: a way to say something of its lines, and the room for it.
struct ChatDiffAnswers {
    var rooms = ChatDiffRooms()
    /// What was said, by the row it stands under, for VoiceOver.
    var said: [Int: String] = [:]
    /// The harness, by its name.
    var name = ""
    /// The field is open, on these rows.
    var open: ClosedRange<Int>?
    var write: @MainActor (ClosedRange<Int>) -> Void = { _ in }
    /// A second click came, and a word was wanted: the field goes, if nothing is in it.
    var leave: @MainActor () -> Void = {}
    /// Return and Escape while the keyboard is in the lines: the field that is open takes them, in this part or another one. False
    /// where none is.
    var close: @MainActor (_ keeping: Bool) -> Bool = { _ in false }
    /// Whose notes they are.
    var conversation: ChatSessionController?

    func same(_ other: ChatDiffAnswers?) -> Bool { other.map { rooms == $0.rooms && said == $0.said && name == $0.name && open == $0.open } ?? false }
    func help(_ rows: Int) -> String { "Write \(name) a note on " + (rows == 1 ? "this line" : "these \(rows) lines") }
}

final class ChatDiffBox: NSView {
    /// The room over the first line and under the last.
    static let pad: CGFloat = 5
    /// The room after the longest line.
    static let end: CGFloat = 10

    /// What a line takes at a size of the code: every line the same, whatever letters are in it.
    struct Measures {
        let font: NSFont, line: CGFloat, baseline: CGFloat, letter: CGFloat
        /// Whether all letters are as wide. A theme may have others for code.
        let even: Bool

        init(_ size: CGFloat, _ face: ChatFace = .mono) {
            font = face.font(size - 0.5)
            even = face == .mono || font.isFixedPitch
            let natural = ceil(font.ascender - font.descender + font.leading)
            line = natural + 3
            baseline = (1.5 + natural + font.descender).rounded()
            letter = ("0" as NSString).size(withAttributes: [.font: font]).width
        }
        func height(_ lines: Int) -> CGFloat { CGFloat(lines) * line + 2 * ChatDiffBox.pad }
    }

    private(set) var content = ChatDiffText.Content(lines: [], path: "", numbered: true)
    private(set) var measures = Measures(ChatType.standard.code)
    private(set) var answers: ChatDiffAnswers?
    var rooms: ChatDiffRooms { answers?.rooms ?? ChatDiffRooms() }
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
    /// The row with the bubble.
    var pointed: Int? { numbers.pointed }
    #endif

    init() {
        text = ChatDiffTextView.make()
        side = ChatSideways(text)
        super.init(frame: .zero)
        for part in [grounds, numbers, side] as [NSView] { addSubview(part) }
        text.box = self
        numbers.box = self
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }
    override var isFlipped: Bool { true }

    func show(_ new: ChatDiffText.Content, _ answers: ChatDiffAnswers? = nil) {
        let was = self.answers, still = answers?.same(was) ?? (was == nil)
        self.answers = answers
        if content != new { fill(new) } else if still { return } else {
            text.make(rooms)
            grounds.show(new.lines, line: measures.line, rooms)
            numbers.needsDisplay = true
        }
        rows = nil
        needsLayout = true
        updateTrackingAreas()
        // The field was opened with the keys, and they go on in the lines once it has gone.
        if was?.open != nil, answers?.open == nil, keyed { keyed = false; window?.makeFirstResponder(text) }
    }
    private func fill(_ new: ChatDiffText.Content) {
        if new.size != content.size || new.table.face != content.table.face { measures = Measures(new.size, new.table.face) }
        content = new
        text.show(new, measures, rooms)
        widest = text.widest
        // As wide as the longest number, and as before for a short one.
        let right = Self.right(new, measures)
        gutter = Self.gutter(new, measures)
        numbers.show(new, measures, right: right)
        grounds.show(new.lines, line: measures.line, rooms)
    }
    /// Where the numbers end, and where the code begins.
    private static func right(_ content: ChatDiffText.Content, _ measures: Measures) -> CGFloat {
        let digits = content.lines.reduce(0) { max($0, $1.number ?? 0) }
        return content.numbered ? max(34 + max(0, (content.size - 12) * 2.5), CGFloat(String(digits).count) * measures.letter + 6).rounded(.up) : 0
    }
    static func gutter(_ content: ChatDiffText.Content, _ measures: Measures) -> CGFloat { (content.numbered ? right(content, measures) + 8 : 12) + ChatDiffNumbers.sign }

    // MARK: The pointer

    /// The keys opened the field.
    fileprivate var keyed = false
    private var area: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if answers != nil, area == nil {
            let new = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
            addTrackingArea(new)
            area = new
        } else if answers == nil, let old = area { removeTrackingArea(old); area = nil; numbers.pointed = nil }
    }
    override func mouseMoved(with event: NSEvent) { numbers.pointed = row(at: event) }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { numbers.pointed = nil }
    /// The row under the pointer that can be answered. Nil in the room under one, and on the gap between two parts.
    func row(at event: NSEvent) -> Int? { row(at: convert(event.locationInWindow, from: nil)) }
    func row(at point: NSPoint) -> Int? {
        guard answers != nil, bounds.contains(point), point.y >= Self.pad, let row = rooms.row(at: point.y - Self.pad, measures.line), content.lines.indices.contains(row), content.lines[row].line != nil else { return nil }
        return row
    }
    /// The rows that a note at this one is on: all that are selected, where it is among them.
    func rows(_ row: Int) -> ClosedRange<Int> { text.chosen.flatMap { $0.contains(row) ? $0 : nil } ?? row ... row }
    /// `clicked`: what the box had at the click that this comes of. A turn may have changed the list since, and another line stand in the row.
    func write(_ rows: ClosedRange<Int>, keys: Bool = false, clicked: ChatDiffAnswers? = nil) {
        keyed = keys
        let answers = clicked ?? answers
        ChatNoteEarly.begin(for: answers?.conversation, in: window) { answers?.write(rows) }
    }
    /// The bubble on the line that the keys chose.
    fileprivate func point(_ row: Int) { numbers.pointed = row }
    /// "Write a Note…", for the lines there.
    fileprivate func item(_ rows: ClosedRange<Int>) -> NSMenuItem { ChatMenuAction.item("Write a Note…") { [weak self] in self?.write(rows) } }

    func fitting(_ width: CGFloat?) -> CGSize {
        let own = gutter + widest + Self.end
        return CGSize(width: width.map { $0.isFinite ? $0 : own } ?? own, height: measures.height(content.lines.count) + rooms.total)
    }

    override func layout() {
        super.layout()
        let height = CGFloat(content.lines.count) * measures.line + rooms.total, across = side.contentView.bounds.minX
        grounds.frame = NSRect(x: 0, y: Self.pad, width: bounds.width, height: height)
        numbers.frame = NSRect(x: 0, y: Self.pad, width: gutter, height: height)
        side.frame = NSRect(x: gutter, y: Self.pad, width: max(0, bounds.width - gutter), height: height)
        side.show(CGSize(width: widest + Self.end, height: height))
        // Another height takes AppKit back to where the lines begin: they stay where they were.
        let far = max(0, side.documentView!.frame.width - side.contentView.bounds.width)
        if across > 0, side.contentView.bounds.minX != min(across, far) {
            side.contentView.scroll(to: NSPoint(x: min(across, far), y: 0))
            side.reflectScrolledClipView(side.contentView)
        }
    }

    // MARK: VoiceOver

    // Each line is one element, which says what became of it, its number and its code. They are made when somebody asks.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Changed lines" }
    override func accessibilityChildren() -> [Any]? {
        if let rows { return rows }
        let line = measures.line, rooms = rooms, made = content.lines.enumerated().map { index, shown in
            let row = ChatDiffRowElement()
            row.setAccessibilityRole(.staticText)
            row.setAccessibilityParent(self)
            row.setAccessibilityValue(Self.said(shown) + (answers?.said[index].map { ", has a note: " + $0 } ?? ""))
            row.box = self
            row.place = NSRect(x: 0, y: Self.pad + rooms.top(index, line), width: 0, height: line)
            if answers != nil, shown.line != nil {
                row.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Write a Note") { [weak self] in self?.write(index ... index, keys: true); return true }])
            }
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

    func show(_ lines: [ChatDiffLine], line: CGFloat, _ rooms: ChatDiffRooms) {
        for run in runs { run.layer.removeFromSuperlayer() }
        runs = []
        var row = 0
        while row < lines.count {
            let kind = lines[row].line?.kind
            var next = row + 1
            // What is said of a line stands on the box's own ground.
            while next < lines.count, lines[next].line?.kind == kind, rooms.under(next - 1) == 0 { next += 1 }
            if let kind, kind != .context {
                let layer = CALayer()
                self.layer?.addSublayer(layer)
                runs.append((kind, rooms.top(row, line), CGFloat(next - row) * line, layer))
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
    weak var box: ChatDiffBox?
    /// The row under the pointer: the bubble there stands in the sign's place, and the ground still says which it was.
    var pointed: Int? {
        didSet {
            guard pointed != oldValue, let box else { return }
            for row in [pointed, oldValue].compactMap(\.self) { setNeedsDisplay(NSRect(x: 0, y: box.rooms.top(row, measures.line), width: bounds.width, height: measures.line)) }
            toolTip = pointed.flatMap { row in box.answers?.help(box.rows(row).count) }
        }
    }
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
        let rooms = box?.rooms ?? ChatDiffRooms()
        let first = max(0, rooms.near(dirty.minY, line)), last = min(content.lines.count - 1, rooms.near(dirty.maxY, line))
        guard first <= last else { return }
        #if TESTING
        drawn += last - first + 1
        #endif
        func put(_ words: String, _ colour: NSColor, row: Int, left: CGFloat) {
            (words as NSString).draw(with: NSRect(x: left, y: rooms.top(row, line) + measures.baseline, width: 1_000, height: 0),
                                     options: [], attributes: [.font: measures.font, .foregroundColor: colour], context: nil)
        }
        for row in first ... last {
            let shown = content.lines[row]
            guard let code = shown.line else { put("⋯", ChatInk.numberColor, row: row, left: content.numbered ? 30 : 12); continue }
            if content.numbered, let number = shown.number {
                put("\(number)", ChatInk.numberColor, row: row, left: right - CGFloat(String(number).count) * measures.letter)
            }
            if row == pointed, box?.answers != nil {
                bubble(in: NSRect(x: bounds.width - Self.sign - 1, y: rooms.top(row, line), width: Self.sign, height: line))
                continue
            }
            switch code.kind {
            case .added: put("+", ChatColumn.addedColor, row: row, left: bounds.width - Self.sign)
            case .removed: put("−", ChatColumn.removedColor, row: row, left: bounds.width - Self.sign)
            case .context: break
            }
        }
    }
    private func bubble(in place: NSRect) {
        let look = NSImage.SymbolConfiguration(pointSize: content.size - 2, weight: .medium).applying(.init(paletteColors: [ChatInk.chosenColor]))
        guard let image = NSImage(systemSymbolName: "text.bubble", accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
        let size = image.size
        image.draw(in: NSRect(x: place.midX - size.width / 2, y: place.midY - size.height / 2, width: size.width, height: size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // A click on a number, or on the bubble, waits for no second one: there is no word to select.
    override func mouseDown(with event: NSEvent) {
        guard let box, let row = box.row(at: event) else { return super.mouseDown(with: event) }
        box.write(box.rows(row))
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let box, let row = box.row(at: event) else { return super.menu(for: event) }
        let menu = NSMenu()
        menu.addItem(box.item(box.rows(row)))
        return menu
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
    fileprivate weak var box: ChatDiffBox?
    private var rooms = ChatDiffRooms()
    /// Where each line begins in the text.
    private var starts: [Int] = [0]
    /// How wide the longest line is.
    private(set) var widest: CGFloat = 0
    #if TESTING
    private(set) var drawn: CGFloat = 0
    override func draw(_ dirty: NSRect) { drawn += dirty.intersection(bounds).height; super.draw(dirty) }
    #endif

    static func make() -> ChatDiffTextView {
        let layout = ChatDiffLayout(), view = NSTextView.chatCode(layout) { ChatDiffTextView(frame: $0, textContainer: $1) }
        view.layoutManager?.delegate = view
        layout.lines = { [weak view] rect in view?.lines(in: rect) ?? [rect] }
        return view
    }

    func show(_ content: ChatDiffText.Content, _ measures: ChatDiffBox.Measures, _ rooms: ChatDiffRooms = ChatDiffRooms()) {
        let moved = rooms != self.rooms
        (self.measures, self.rooms) = (measures, rooms)
        let style = NSMutableParagraphStyle()
        style.alignment = .left
        style.baseWritingDirection = .leftToRight
        style.lineBreakMode = .byClipping
        style.tabStops = []
        style.defaultTabInterval = 4 * measures.letter
        let looks: [NSAttributedString.Key: Any] = [.font: measures.font, .foregroundColor: content.table.plain, .paragraphStyle: style]
        let all = NSMutableAttributedString(), language = ChatSyntax.language(path: content.path)
        (widest, starts) = (0, [])
        for (index, line) in content.lines.enumerated() {
            starts.append(all.length)
            // Every line here is one in the text, or the ones after it would stand beside other numbers.
            let code = ChatMarks.shown(line.line?.text ?? "").replacingOccurrences(of: "\n", with: "‹U+000A›")
            let words = NSMutableAttributedString(string: code + (index + 1 < content.lines.count ? "\n" : ""), attributes: looks)
            ChatSyntax.ink(words, code, language: language, content.table)
            widest = max(widest, Self.width(code, looks, letter: measures.even ? measures.letter : nil))
            all.append(words)
        }
        shown.show(all, in: self)
        if moved { layoutManager?.invalidateLayout(forCharacterRange: NSRange(location: 0, length: all.length), actualCharacterRange: nil) }
    }
    /// All letters of the font are as wide, but not those another font lends it.
    private static func width(_ code: String, _ looks: [NSAttributedString.Key: Any], letter: CGFloat?) -> CGFloat {
        guard let letter else { return ceil((code as NSString).size(withAttributes: looks).width) }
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
        rect.pointee.size.height = measures.line + (rooms.all.isEmpty ? 0 : rooms.under(row(manager.characterIndexForGlyph(at: range.location))))
        used.pointee.size.height = measures.line
        baselineOffset.pointee = measures.baseline
        return true
    }

    // MARK: What can be said of a line

    /// Makes room under the lines anew, from the first that has another one.
    fileprivate func make(_ rooms: ChatDiffRooms) {
        guard rooms != self.rooms else { return }
        let first = zip(rooms.all, self.rooms.all).first { $0 != $1 }.map { min($0.row, $1.row) } ?? (rooms.all.count > self.rooms.all.count ? rooms.all[self.rooms.all.count] : self.rooms.all[rooms.all.count]).row
        self.rooms = rooms
        guard starts.indices.contains(first), let length = textStorage?.length else { return }
        layoutManager?.invalidateLayout(forCharacterRange: NSRange(location: starts[first], length: length - starts[first]), actualCharacterRange: nil)
        needsDisplay = true
    }
    /// The line of a letter.
    private func row(_ letter: Int) -> Int {
        var low = 0, high = starts.count
        while high - low > 1 { let middle = (low + high) / 2; if starts[middle] <= letter { low = middle } else { high = middle } }
        return low
    }
    /// The parts of a rectangle that are lines, and no room under one.
    fileprivate func lines(in rect: NSRect) -> [NSRect] {
        guard !rooms.all.isEmpty else { return [rect] }
        var parts: [NSRect] = [], from = rect.minY
        for room in rooms.all {
            let top = rooms.top(room.row, measures.line) + measures.line
            guard top < rect.maxY else { break }
            if top > from { parts.append(NSRect(x: rect.minX, y: from, width: rect.width, height: top - from)) }
            from = max(from, top + room.height)
        }
        if from < rect.maxY { parts.append(NSRect(x: rect.minX, y: from, width: rect.width, height: rect.maxY - from)) }
        return parts
    }
    /// The rows of what is selected. One of which nothing but its end is selected isn't among them.
    var chosen: ClosedRange<Int>? {
        let range = selectedRange()
        guard range.length > 0, !starts.isEmpty else { return nil }
        return row(range.location) ... max(row(range.location), row(NSMaxRange(range) - 1))
    }

    /// The click that waits for a second one, and whether one has just opened the field.
    private var waiting: Task<Void, Never>?
    private var opened = false
    /// How long: shorter than the system's own time, or every note would wait half a second.
    static var patience = Duration.milliseconds(250)

    // NSTextView comes back from this once the button is up again.
    override func mouseDown(with event: NSEvent) {
        let had = selectedRange().length > 0
        super.mouseDown(with: event)
        clicked(event, had: had)
    }
    /// A click on a line opens the field under it, unless it selected something, or took a selection away.
    func clicked(_ event: NSEvent, had: Bool) {
        waiting?.cancel()
        waiting = nil
        ChatNoteEarly.release()
        guard let box, let answers = box.answers else { return }
        guard event.clickCount == 1 else {
            // Slower than that, and still a second click by the system's time.
            if opened { box.answers?.leave() }
            opened = false
            return
        }
        opened = false
        guard !had, selectedRange().length == 0, event.modifierFlags.isDisjoint(with: [.shift, .command, .option, .control]), let row = box.row(at: event) else { return }
        let open = ChatNoteEarly.hold(for: answers.conversation, in: window) { [weak self] in
            self?.waiting?.cancel()
            self?.waiting = nil
            self?.opened = true
            self?.box?.write(row ... row, clicked: ChatLineNote.lacks("clicked") ? nil : answers)
        }
        waiting = Task {
            try? await Task.sleep(for: Self.patience)
            if !Task.isCancelled { open() }
        }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let box, let row = box.row(at: event) else { return super.menu(for: event) }
        // The system's own menu selects the word under the pointer first.
        let item = box.item(box.rows(row)), menu = super.menu(for: event) ?? NSMenu()
        if menu.items.first?.title == item.title { menu.removeItem(at: 0) }
        menu.insertItem(item, at: 0)
        if menu.items.count > 1 { menu.insertItem(.separator(), at: 1) }
        return menu
    }

    // MARK: The keys

    /// Whether the system's keyboard navigation is on: Tab stops here then, and the arrows choose a line.
    static var navigates: () -> Bool = { NSApp.isFullKeyboardAccessEnabled }
    var steers: Bool { box?.answers != nil && Self.navigates() }
    // Else Tab goes on to the sheet's buttons, and a click still takes the keys here. Return is for the button that Return presses.
    override var canBecomeKeyView: Bool { steers }
    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took, steers, chosen == nil, let event = NSApp.currentEvent, event.type == .keyDown, event.keyCode == 48 { choose(first) }
        return took
    }
    private var first: Int { box?.content.lines.firstIndex { $0.line.map { $0.kind != .context } ?? false } ?? 0 }
    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        case 36 where flags.isEmpty, 76 where flags.isEmpty, 53 where flags.isEmpty:
            if box?.answers?.close(event.keyCode != 53) == true { return }
            if event.keyCode == 53 { super.keyDown(with: event) } else { nextResponder?.keyDown(with: event) }
        case 36, 76: nextResponder?.keyDown(with: event)
        case 49 where flags.isEmpty && box?.answers != nil: if let chosen { box?.write(chosen, keys: true) }
        case 125 where steers && flags.isSubset(of: .shift), 126 where steers && flags.isSubset(of: .shift): step(event.keyCode == 125 ? 1 : -1, more: flags == .shift)
        case 48 where steers: if flags == .shift { window?.selectPreviousKeyView(self) } else { window?.selectNextKeyView(self) }
        default: super.keyDown(with: event)
        }
    }
    /// The line that Shift goes on from.
    private var anchor = 0
    private var at = 0
    /// Chooses a line, as a selection of all of it, and brings it into view.
    private func choose(_ row: Int, from start: Int? = nil) {
        guard let box, starts.indices.contains(row) else { return }
        (anchor, at) = (start ?? row, row)
        let low = min(anchor, row), high = max(anchor, row), end = starts.indices.contains(high + 1) ? starts[high + 1] : textStorage?.length ?? 0
        setSelectedRange(NSRange(location: starts[low], length: end - starts[low]))
        box.point(row)
        box.scrollToVisible(NSRect(x: 0, y: ChatDiffBox.pad + box.rooms.top(row, measures.line) - measures.line, width: 1, height: 3 * measures.line))
    }
    private func step(_ by: Int, more: Bool) {
        guard let chosen else { return choose(first) }
        // Chosen with the pointer: on from its end.
        if !chosen.contains(at) || !chosen.contains(anchor) { (anchor, at) = by > 0 ? (chosen.lowerBound, chosen.upperBound) : (chosen.upperBound, chosen.lowerBound) }
        let next = min(max(0, at + by), starts.count - 1)
        choose(next, from: more ? anchor : nil)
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
    static func chatCode<View: NSTextView>(_ layout: NSLayoutManager = NSLayoutManager(), _ make: (NSRect, NSTextContainer) -> View) -> View {
        let storage = NSTextStorage()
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

/// A selection's ground is of the lines, and not of the room between two of them.
private final class ChatDiffLayout: NSLayoutManager {
    var lines: @MainActor (NSRect) -> [NSRect] = { [$0] }
    override func fillBackgroundRectArray(_ rects: UnsafePointer<NSRect>, count: Int, forCharacterRange range: NSRange, color: NSColor) {
        let all = Array(UnsafeBufferPointer(start: rects, count: count)), lines = lines, parts = MainActor.assumeIsolated { all.flatMap { lines($0) } }
        parts.withUnsafeBufferPointer { if let first = $0.baseAddress { super.fillBackgroundRectArray(first, count: $0.count, forCharacterRange: range, color: color) } }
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
