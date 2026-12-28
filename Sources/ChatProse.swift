import SwiftUI
import AppKit

// The model's words as the column draws them. Running text (paragraphs, headings, lists and quotes one after another)
// is one text view, so that a selection goes across its paragraphs as in a document, and ⌘C, Look Up and the
// services work on it as anywhere in macOS; a code block and a table, which keep their own layout, come between.

extension ChatMarkdown {
    /// A part of a message that is drawn by itself.
    enum Segment: Equatable {
        /// Blocks of running text.
        case prose([Block])
        case code(String)
        case table([String], [[String]], [NSTextAlignment] = [])
        case rule

        /// What find looks through in it, as it is drawn. A rule has nothing.
        var searchable: String? {
            switch self {
            case .prose(let blocks): ChatProse.string(blocks)
            case .code(let code): code
            case .table(let header, let rows, _): ChatTable.string(header, rows)
            case .rule: nil
            }
        }
    }

    /// The message's blocks, running text gathered.
    static func segments(_ text: String) -> [Segment] {
        var segments: [Segment] = [], prose: [Block] = []
        func flush() {
            if !prose.isEmpty { segments.append(.prose(prose)) }
            prose = []
        }
        for block in blocks(text) {
            switch block {
            case .code(let code): flush(); segments.append(.code(code))
            case .table(let header, let rows, let sides): flush(); segments.append(.table(header, rows, sides))
            case .rule: flush(); segments.append(.rule)
            default: prose.append(block)
            }
        }
        flush()
        return segments
    }

    /// A paragraph's inline Markdown as it was read: bold, italics, code, links and struck-out words as presentation
    /// intents and links, without fonts. A reply's paragraphs are asked for again at every word that comes after them.
    static func parsed(_ text: String) -> AttributedString {
        if let known = read.object(forKey: text as NSString) { return known.text }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        let parsed = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        read.setObject(Read(parsed), forKey: text as NSString)
        return parsed
    }
    private final class Read {
        let text: AttributedString
        init(_ text: AttributedString) { self.text = text }
    }
    /// NSCache takes care of threads itself.
    nonisolated(unsafe) private static let read: NSCache<NSString, Read> = {
        let cache = NSCache<NSString, Read>()
        cache.countLimit = 512
        return cache
    }()
}

/// Running text as one attributed string, with the paragraph styles of a document: room between paragraphs, lists with
/// hanging indents, quotes behind a bar.
enum ChatProse {
    struct Style: Equatable, Sendable {
        /// The size of the text, the words' by default; headings are larger.
        var size: CGFloat = ChatType.standard.words
        var secondary = false
        /// Headings a step smaller, as in a report inside the column.
        var compact = false
    }

    /// Between paragraphs, on top of a line's own room. The text is a size larger than the system's and an answer of
    /// words alone still no more than a tenth taller than it was at that size.
    static let paragraphSpacing: CGFloat = 8
    static let itemSpacing: CGFloat = 4
    /// Between running text and the code or the table after it.
    static let partSpacing: CGFloat = 10
    /// How far the ground of inline code reaches past its letters on each side.
    static let codeEdge: CGFloat = 3
    /// How far quoted words stand in from their bar's left edge.
    static let quoteIndent: CGFloat = 14

    /// How tall a line of `font` is by itself, and the room under it that makes it `ChatType.leading` times its size.
    static func line(_ font: NSFont) -> (height: CGFloat, spacing: CGFloat) {
        let height = (font.ascender - font.descender + font.leading).rounded(.up)
        return (height, max(2, (font.pointSize * ChatType.leading).rounded() - height))
    }

    /// The text that `attributed` draws, without its styles: what find looks through.
    static func string(_ blocks: [ChatMarkdown.Block]) -> String { attributed(blocks, style: Style()).string }

    /// `caret` puts a thin caret after the last word, for words that still come. `mark` puts find's matches on a ground
    /// of their own; `first` is the number of the message's matches before this text.
    /// With `folder`, inline code that names a file there is a link to it (see `ChatFiles`).
    static func attributed(_ blocks: [ChatMarkdown.Block], style: Style, caret: Bool = false, mark: ChatFindMark? = nil,
                           first: Int = 0, folder: String? = nil) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let base = NSFont.systemFont(ofSize: style.size)
        let colour: NSColor = style.secondary ? ChatInk.secondaryColor : .labelColor
        let (height, spacing) = line(base)
        var quote: Int?
        for (index, block) in blocks.enumerated() {
            let last = index == blocks.count - 1
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = spacing
            // A line that is all code is as tall as the others.
            paragraph.minimumLineHeight = height
            let listed = isItem(block) && !last && isItem(blocks[index + 1])
            paragraph.paragraphSpacing = last ? 0 : listed ? itemSpacing : paragraphSpacing
            var line = NSMutableAttributedString()
            if case .quote = block {} else { quote = nil }
            switch block {
            case .paragraph(let words):
                line = inline(words, font: base, colour: colour, folder: folder)
            case .heading(let level, let words):
                let size = style.size + (style.compact ? (level <= 2 ? 0 : -1) : level == 1 ? 5 : level == 2 ? 3 : level == 3 ? 1 : 0)
                // A heading stands apart from what is before it and close to what it heads.
                if index > 0 { paragraph.paragraphSpacingBefore = style.compact ? 4 : level <= 2 ? 12 : 8 }
                if !last { paragraph.paragraphSpacing = 4 }
                line = inline(words, font: NSFont.systemFont(ofSize: size, weight: .semibold), colour: colour, folder: folder)
            case .bullet(let words, let depth):
                let indent = CGFloat(depth) * 18 + 2, text = indent + 16
                paragraph.firstLineHeadIndent = indent
                paragraph.headIndent = text
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: text)]
                line = NSMutableAttributedString(string: (depth == 0 ? "•" : "◦") + "\t",
                                                 attributes: [.font: NSFont.systemFont(ofSize: style.size, weight: .bold), .foregroundColor: ChatInk.secondaryColor])
                line.append(inline(words, font: base, colour: colour, folder: folder))
            case .numbered(let number, let words):
                let label = number + "."
                let width = (label as NSString).size(withAttributes: [.font: base.withMonospacedDigits]).width
                let text = max(20, ceil(width) + 8)
                paragraph.headIndent = text
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: text)]
                line = NSMutableAttributedString(string: label + "\t",
                                                 attributes: [.font: base.withMonospacedDigits, .foregroundColor: ChatInk.secondaryColor])
                line.append(inline(words, font: base, colour: colour, folder: folder))
            case .quote(let words):
                // Quotes one after another share their bar.
                quote = quote ?? index
                paragraph.firstLineHeadIndent = quoteIndent
                paragraph.headIndent = quoteIndent
                line = inline(words, font: base, colour: ChatInk.secondaryColor, folder: folder)
            case .code, .table, .rule:
                continue
            }
            if !last { line.append(NSAttributedString(string: "\n", attributes: [.font: base, .foregroundColor: colour])) }
            if let quote { line.addAttribute(.chatQuote, value: quote, range: NSRange(location: 0, length: line.length)) }
            line.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: line.length))
            out.append(line)
        }
        if caret {
            out.append(NSAttributedString(string: "\u{2060}▏", attributes: [.font: base, .foregroundColor: NSColor.controlAccentColor]))
        }
        ChatFinding.mark(out, mark, first: first)
        return out
    }

    private static func isItem(_ block: ChatMarkdown.Block) -> Bool {
        switch block {
        case .bullet, .numbered: true
        default: false
        }
    }

    /// A paragraph's inline Markdown in fonts and colours: bold and italics in the font's own, code in the monospaced
    /// font on a well, links as links. Code that names a file in `folder` links to it.
    static func inline(_ words: String, font: NSFont, colour: NSColor, folder: String? = nil) -> NSMutableAttributedString {
        let parsed = ChatMarkdown.parsed(words)
        let out = NSMutableAttributedString()
        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            let intent = run.inlinePresentationIntent ?? []
            var used = font
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: colour]
            if intent.contains(.code) {
                used = NSFont.monospacedSystemFont(ofSize: font.pointSize * 0.92, weight: .regular)
                attributes[.chatCode] = out.length
                // Room for the ground's edges, before the code and after it, without a character of its own.
                if out.length > 0 { out.addAttribute(.kern, value: codeEdge, range: NSRange(location: out.length - 1, length: 1)) }
            }
            var traits: NSFontDescriptor.SymbolicTraits = []
            if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
            if intent.contains(.emphasized) { traits.insert(.italic) }
            if !traits.isEmpty {
                let descriptor = used.fontDescriptor.withSymbolicTraits(used.fontDescriptor.symbolicTraits.union(traits))
                used = NSFont(descriptor: descriptor, size: used.pointSize) ?? used
            }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link { attributes[.link] = link }
            if intent.contains(.code), run.link == nil, let url = ChatProse.address(text) {
                attributes[.link] = url
            } else if intent.contains(.code), run.link == nil, let folder, ChatFiles.looksLikePath(text) {
                let (path, line) = ChatFiles.located(text)
                if let url = ChatFiles.resolve(path, folder: folder) { attributes[.link] = ChatFiles.link(url, line: line) }
            }
            attributes[.font] = used
            out.append(NSAttributedString(string: text, attributes: attributes))
            if intent.contains(.code), !text.isEmpty {
                out.addAttribute(.kern, value: codeEdge, range: NSRange(location: out.length - 1, length: 1))
            }
        }
        return out
    }

    /// A web address that is the whole of the text, as code that names one is. One in the words is a link already: the
    /// Markdown reader links addresses as it reads them.
    static func address(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"), !trimmed.contains(" "),
              let url = URL(string: trimmed), url.host() != nil else { return nil }
        return url
    }
}

extension NSAttributedString.Key {
    /// Inline code, by where it begins in its paragraph: `ChatProseLayout` draws its ground.
    static let chatCode = NSAttributedString.Key("shellstar.code")
    /// Quoted words, by the number of their quote: they stand behind a bar.
    static let chatQuote = NSAttributedString.Key("shellstar.quote")
}

/// Draws what running text has under its letters: the ground of inline code, rounded, a little wider than the letters and
/// as tall as they are, not as the line; and the bar beside a quote. Only what is on the lines that are drawn is worked
/// out, but by where it is in the whole text: a part that is drawn again looks as it did.
final class ChatProseLayout: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        if let storage = textStorage, let container = textContainers.first, storage.length > 0 {
            let all = NSRange(location: 0, length: storage.length), shown = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            /// The whole stretch that has the attribute, for each stretch that is drawn.
            func each(_ key: NSAttributedString.Key, _ body: (NSRange) -> Void) {
                storage.enumerateAttribute(key, in: shown) { value, range, _ in
                    guard value != nil else { return }
                    var whole = range
                    _ = storage.attribute(key, at: range.location, longestEffectiveRange: &whole, in: all)
                    body(whole)
                }
            }
            each(.chatCode) { ground($0, of: storage, in: container, drawing: glyphs, at: origin) }
            each(.chatQuote) { range in
                let quoted = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                let first = lineFragmentUsedRect(forGlyphAt: quoted.location, effectiveRange: nil)
                let last = lineFragmentUsedRect(forGlyphAt: max(quoted.location, NSMaxRange(quoted) - 1), effectiveRange: nil)
                ChatColumn.barColor.setFill()
                NSBezierPath(roundedRect: NSRect(x: origin.x + container.lineFragmentPadding, y: origin.y + first.minY, width: 3, height: last.maxY - first.minY),
                             xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
        super.drawBackground(forGlyphRange: glyphs, at: origin)
    }

    private func ground(_ range: NSRange, of storage: NSTextStorage, in container: NSTextContainer, drawing glyphs: NSRange, at origin: NSPoint) {
        guard let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
        let words = storage.string as NSString, code = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        enumerateLineFragments(forGlyphRange: code) { [self] fragment, used, _, line, _ in
            guard let part = code.intersection(line), line.intersection(glyphs) != nil else { return }
            // Code that goes on in the next line has its ground end with its letters, not with the space after them.
            let letters = characterRange(forGlyphRange: part, actualGlyphRange: nil), ended = NSMaxRange(letters) == NSMaxRange(range)
            var end = NSMaxRange(letters)
            if !ended { while end > letters.location + 1, words.character(at: end - 1) == 32 { end -= 1 } }
            let first = location(forGlyphAt: part.location), after = glyphIndexForCharacter(at: end)
            // The code's last letter has the edge's room after it (see `ChatProse.inline`).
            let right = (end < storage.length && after < NSMaxRange(line) ? fragment.minX + location(forGlyphAt: after).x
                         : used.maxX - container.lineFragmentPadding) + (ended ? 0 : ChatProse.codeEdge)
            let left = fragment.minX + first.x - ChatProse.codeEdge
            let rect = NSRect(x: left, y: fragment.minY + first.y - font.ascender - 0.5, width: right - left, height: font.ascender - font.descender + 1)
            ChatColumn.wellColor.setFill()
            NSBezierPath(roundedRect: rect.offsetBy(dx: origin.x, dy: origin.y), xRadius: 4, yRadius: 4).fill()
        }
    }
}

private extension NSFont {
    var withMonospacedDigits: NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: pointSize, weight: .regular)
    }
}

/// Running text, drawn by a text view that cannot be edited: selected across its paragraphs, with the menu of any text in
/// macOS and Copy as Markdown.
struct ChatProseText: NSViewRepresentable {
    struct Content: Equatable {
        var blocks: [ChatMarkdown.Block]
        var style: ChatProse.Style
        var caret = false
        var mark: ChatFindMark?
        var first = 0
        /// The project's folder, for code that names its files.
        var folder: String?
    }
    let content: Content
    /// The whole message as the model wrote it, for Copy as Markdown.
    let markdown: String
    /// The whole conversation, for Copy Conversation, when the column offers it.
    var conversation: (@MainActor () -> String)? = nil
    /// What a click on a link does.
    var links: ChatLinks? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Opens the column's links as the conversation does, and the rest as any text view does.
    final class Coordinator: NSObject, NSTextViewDelegate {
        var links: ChatLinks?
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
            guard let url, let links else { return false }
            return MainActor.assumeIsolated { links.open(url) }
        }
    }

    func makeNSView(context: Context) -> ChatProseTextView {
        let storage = NSTextStorage(), layout = ChatProseLayout()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: ChatColumn.width, height: .greatestFiniteMagnitude))
        // Room for the ground of code that begins or ends a line; the column draws the text that much wider.
        container.lineFragmentPadding = ChatProse.codeEdge
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let view = ChatProseTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.usesFindBar = false
        view.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .cursor: NSCursor.pointingHand]
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: ChatProseTextView, context: Context) {
        view.markdown = markdown
        view.conversation = conversation
        view.links = links
        context.coordinator.links = links
        guard view.content != content else { return }
        let marked = view.content?.mark != content.mark
        view.content = content
        view.shown.show(ChatProse.attributed(content.blocks, style: content.style, caret: content.caret, mark: content.mark,
                                             first: content.first, folder: content.folder), in: view)
        if marked { ChatFinding.clear(view, content.mark, first: content.first) }
        view.measured = nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: ChatProseTextView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? ChatColumn.width
        if let measured = view.measured, measured.width == width { return measured }
        guard let container = view.textContainer, let layout = view.layoutManager else { return nil }
        container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let size = CGSize(width: width, height: ceil(layout.usedRect(for: container).height))
        view.measured = size
        return size
    }
}

class ChatProseTextView: NSTextView {
    var content: ChatProseText.Content?
    var shown = ChatShownText()
    var markdown = ""
    var conversation: (@MainActor () -> String)?
    var links: ChatLinks?
    /// The height for the width it was last laid out at.
    var measured: CGSize?

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        var place = 0
        func add(_ title: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: place)
            place += 1
        }
        // A file's own items come first, over a link to it.
        if let links, let found = file(at: event) {
            for item in links.items(found.0, line: found.1) {
                menu.insertItem(item, at: place)
                place += 1
            }
            menu.insertItem(.separator(), at: place)
            place += 1
        }
        add("Copy Message as Markdown", #selector(copyMarkdown(_:)))
        if conversation != nil { add("Copy Conversation as Markdown", #selector(copyConversation(_:))) }
        menu.insertItem(.separator(), at: place)
        return menu
    }

    /// The file of the link under the pointer.
    private func file(at event: NSEvent) -> (URL, Int?)? {
        guard let storage = textStorage, let links, storage.length > 0 else { return nil }
        let index = character(at: convert(event.locationInWindow, from: nil))
        guard index >= 0, index < storage.length, let link = storage.attribute(.link, at: index, effectiveRange: nil) else { return nil }
        let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
        return url.flatMap { ChatFiles.file($0, folder: links.folder) }.map { ($0.url, $0.line) }
    }

    /// The character under a point of the view, or -1 where there is none.
    private func character(at point: NSPoint) -> Int {
        guard let layout = layoutManager, let container = textContainer else { return -1 }
        var fraction: CGFloat = 0
        let glyph = layout.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: &fraction)
        guard layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(point) else { return -1 }
        return layout.characterIndexForGlyph(at: glyph)
    }

    @objc func copyMarkdown(_ sender: Any?) { ChatCopy.put(markdown) }
    @objc func copyConversation(_ sender: Any?) { if let conversation { ChatCopy.put(conversation()) } }

    // The column scrolls, not the text.
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
}
