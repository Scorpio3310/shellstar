import SwiftUI
import AppKit

/// Code, drawn by a text view as the running text is (see `ChatProseText`). SwiftUI's own text measures and draws a
/// whole block again at every word that comes, and from a few hundred lines on it falls behind the model; here a word
/// that comes is coloured, laid out and drawn with its own line alone.
struct ChatCodeText: NSViewRepresentable {
    struct Content: Equatable {
        var code: String
        /// The language whose rules colour it, or nil for plain.
        var language: String?
        var mark: ChatFindMark?
        /// The message's matches before this block.
        var first = 0
        var size: CGFloat = ChatType.standard.code
    }
    let content: Content

    func makeNSView(context: Context) -> ChatCodeTextView { ChatCodeTextView.make() }
    func updateNSView(_ view: ChatCodeTextView, context: Context) { view.show(content) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: ChatCodeTextView, context: Context) -> CGSize? { view.fitting() }
}

/// The text view of a code block: as wide as its longest line, selected and copied as plain text.
final class ChatCodeTextView: NSTextView {
    private(set) var content: ChatCodeText.Content?
    private var ink = ChatSyntax.Ink()
    private var shown = ChatShownText()
    private var measured: CGSize?

    static func make() -> ChatCodeTextView {
        let storage = NSTextStorage(), layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        // The lines are as long as they are: the block scrolls sideways.
        let endless = CGFloat.greatestFiniteMagnitude
        let container = NSTextContainer(size: NSSize(width: endless, height: endless))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layout.addTextContainer(container)
        let view = ChatCodeTextView(frame: .zero, textContainer: container)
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

    func show(_ new: ChatCodeText.Content) {
        guard content != new else { return }
        // A match of find's may be anywhere in the code: marked, all of it is gone through.
        if content?.mark != nil || new.mark != nil { ink = ChatSyntax.Ink() }
        content = new
        let (place, end) = ink.take(new.code, language: new.language, size: new.size)
        ChatFinding.mark(end, new.mark, first: new.first)
        shown.show(end, from: place, in: self)
        measured = nil
    }

    func fitting() -> CGSize? {
        if let measured { return measured }
        guard let container = textContainer, let layout = layoutManager else { return nil }
        layout.ensureLayout(for: container)
        // The width of the lines themselves: once text is added in a text view, AppKit says that all of it is as wide as
        // its endless container.
        var widest: CGFloat = 0
        layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { _, used, _, _, _ in widest = max(widest, used.maxX) }
        let size = CGSize(width: ceil(widest), height: ceil(layout.usedRect(for: container).height))
        measured = size
        return size
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let item = NSMenuItem(title: "Copy Code", action: #selector(copyCode(_:)), keyEquivalent: "")
        item.target = self
        menu.insertItem(item, at: 0)
        menu.insertItem(.separator(), at: 1)
        return menu
    }
    @objc func copyCode(_ sender: Any?) { if let content { ChatCopy.put(content.code) } }

    // The column scrolls, not the text.
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
}

/// The text a text view shows, as it was made: the view's own storage has other fonts in it where a font lacks a letter.
struct ChatShownText {
    private var text = NSMutableAttributedString()

    /// Shows `new` in place of all from `start` on. Only what is not as it was is put in the view, so that the paragraphs
    /// before it stay laid out and drawn while words come at the end. A selection outlives them, where it still fits.
    @MainActor mutating func show(_ new: NSAttributedString, from start: Int = 0, in view: NSTextView) {
        guard let storage = view.textStorage else { return }
        let same = alike(new, from: start), old = NSRange(location: start + same, length: text.length - start - same)
        guard old.length > 0 || same < new.length else { return }
        let end = new.attributedSubstring(from: NSRange(location: same, length: new.length - same)), selected = view.selectedRanges
        storage.replaceCharacters(in: old, with: end)
        text.replaceCharacters(in: old, with: end)
        if selected != view.selectedRanges, selected.allSatisfy({ NSMaxRange($0.rangeValue) <= storage.length }) { view.selectedRanges = selected }
    }

    /// How much of `new` is the same as what is shown from `start` on, letters and looks.
    private func alike(_ new: NSAttributedString, from start: Int) -> Int {
        let old = text.string as NSString, next = new.string as NSString
        let most = min(old.length - start, next.length)
        var a = [unichar](repeating: 0, count: 2048), b = a, same = 0
        search: while same < most {
            let count = min(a.count, most - same)
            old.getCharacters(&a, range: NSRange(location: start + same, length: count))
            next.getCharacters(&b, range: NSRange(location: same, length: count))
            for index in 0 ..< count where a[index] != b[index] { same += index; break search }
            same += count
        }
        // A letter of several parts is one.
        if same < next.length { same = next.rangeOfComposedCharacterSequence(at: same).location }
        var place = 0
        while place < same {
            var one = NSRange(), other = NSRange()
            let was = text.attributes(at: start + place, effectiveRange: &one), now = new.attributes(at: place, effectiveRange: &other)
            guard (was as NSDictionary).isEqual(to: now) else { return place }
            place = min(NSMaxRange(one) - start, NSMaxRange(other))
        }
        return same
    }
}
