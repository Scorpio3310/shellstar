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
        case table([String], [[String]])
        case rule

        /// What find looks through in it, as it is drawn. Tables and rules have nothing.
        var searchable: String? {
            switch self {
            case .prose(let blocks): ChatProse.string(blocks)
            case .code(let code): code
            case .table, .rule: nil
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
            case .table(let header, let rows): flush(); segments.append(.table(header, rows))
            case .rule: flush(); segments.append(.rule)
            default: prose.append(block)
            }
        }
        flush()
        return segments
    }

    /// A paragraph's inline Markdown as it was read: bold, italics, code, links and struck-out words as presentation
    /// intents and links, without fonts.
    static func parsed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// Running text as one attributed string, with the paragraph styles of a document: room between paragraphs, lists with
/// hanging indents, quotes behind a bar.
enum ChatProse {
    struct Style: Equatable, Sendable {
        /// The size of the text, the body's by default; headings are larger.
        var size: CGFloat = 13
        var secondary = false
        /// Headings a step smaller, as in a report inside the column.
        var compact = false
    }

    static let lineSpacing: CGFloat = 2.5
    static let paragraphSpacing: CGFloat = 9
    static let itemSpacing: CGFloat = 4

    /// The text that `attributed` draws, without its styles: what find looks through.
    static func string(_ blocks: [ChatMarkdown.Block]) -> String { attributed(blocks, style: Style()).string }

    /// `caret` puts a thin caret after the last word, for words that still come. `mark` puts find's matches on a ground
    /// of their own; `first` is the number of the message's matches before this text.
    /// With `folder`, inline code that names a file there is a link to it (see `ChatFiles`).
    static func attributed(_ blocks: [ChatMarkdown.Block], style: Style, caret: Bool = false, mark: ChatFindMark? = nil,
                           first: Int = 0, folder: String? = nil) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let base = NSFont.systemFont(ofSize: style.size)
        let colour: NSColor = style.secondary ? .secondaryLabelColor : .labelColor
        var quote: NSTextBlock?
        for (index, block) in blocks.enumerated() {
            let last = index == blocks.count - 1
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = lineSpacing
            let listed = isItem(block) && !last && isItem(blocks[index + 1])
            paragraph.paragraphSpacing = last ? 0 : listed ? itemSpacing : paragraphSpacing
            var line = NSMutableAttributedString()
            if case .quote = block {} else { quote = nil }
            switch block {
            case .paragraph(let words):
                line = inline(words, font: base, colour: colour, folder: folder)
            case .heading(let level, let words):
                let size = style.compact ? (level <= 2 ? style.size : style.size - 1) : level == 1 ? style.size + 4 : level == 2 ? style.size + 2 : style.size
                if index > 0 { paragraph.paragraphSpacingBefore = 4 }
                line = inline(words, font: NSFont.systemFont(ofSize: size, weight: level <= 2 || style.compact ? .bold : .semibold), colour: colour, folder: folder)
            case .bullet(let words, let depth):
                let indent = CGFloat(depth) * 16 + 2, text = indent + 14
                paragraph.firstLineHeadIndent = indent
                paragraph.headIndent = text
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: text)]
                line = NSMutableAttributedString(string: (depth == 0 ? "•" : "◦") + "\t",
                                                 attributes: [.font: base, .foregroundColor: NSColor.secondaryLabelColor])
                line.append(inline(words, font: base, colour: colour, folder: folder))
            case .numbered(let number, let words):
                let label = number + "."
                let width = (label as NSString).size(withAttributes: [.font: base.withMonospacedDigits]).width
                let text = max(18, ceil(width) + 6)
                paragraph.headIndent = text
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: text)]
                line = NSMutableAttributedString(string: label + "\t",
                                                 attributes: [.font: base.withMonospacedDigits, .foregroundColor: NSColor.secondaryLabelColor])
                line.append(inline(words, font: base, colour: colour, folder: folder))
            case .quote(let words):
                // Quotes one after another share their bar.
                let bar = quote ?? {
                    let made = NSTextBlock()
                    made.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
                    made.setBorderColor(ChatColumn.lineColor, for: .minX)
                    made.setWidth(10, type: .absoluteValueType, for: .padding, edge: .minX)
                    return made
                }()
                quote = bar
                paragraph.textBlocks = [bar]
                line = inline(words, font: base, colour: .secondaryLabelColor, folder: folder)
            case .code, .table, .rule:
                continue
            }
            if !last { line.append(NSAttributedString(string: "\n", attributes: [.font: base, .foregroundColor: colour])) }
            line.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: line.length))
            out.append(line)
        }
        if caret {
            out.append(NSAttributedString(string: "\u{2060}▏", attributes: [.font: base, .foregroundColor: NSColor.controlAccentColor]))
        }
        if let mark { self.mark(out, mark, first: first) }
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
                attributes[.backgroundColor] = ChatColumn.wellColor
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

    /// Find's matches on the system's find colour, the chosen one brighter and in black.
    private static func mark(_ text: NSMutableAttributedString, _ mark: ChatFindMark, first: Int) {
        let plain = text.string
        for (number, range) in ChatFinding.ranges(of: mark.query, in: plain).enumerated() {
            let found = NSRange(range, in: plain)
            let chosen = mark.current == first + number
            text.addAttribute(.backgroundColor, value: chosen ? ChatFinding.chosenGround : ChatFinding.ground, range: found)
            if chosen { text.addAttribute(.foregroundColor, value: NSColor.black, range: found) }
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
        let storage = NSTextStorage(), layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: ChatColumn.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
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
        guard view.content != content, let storage = view.textStorage else { return }
        view.content = content
        let selected = view.selectedRanges
        storage.setAttributedString(ChatProse.attributed(content.blocks, style: content.style, caret: content.caret,
                                                         mark: content.mark, first: content.first, folder: content.folder))
        view.measured = nil
        // A selection outlives words that keep coming, where it still fits.
        if selected.allSatisfy({ NSMaxRange($0.rangeValue) <= storage.length }) { view.selectedRanges = selected }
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

final class ChatProseTextView: NSTextView {
    var content: ChatProseText.Content?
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
