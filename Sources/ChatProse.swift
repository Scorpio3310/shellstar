import SwiftUI
import AppKit

// The model's words as the column draws them. Running text (paragraphs, headings, lists and quotes one after another)
// is one text view, so that a selection goes across its paragraphs as in a document, and ⌘C, Look Up and the
// services work on it as anywhere in macOS; a code block and a table, which keep their own layout, come between.

extension ChatMarkdown.Segment {
    /// What find looks through in it, as it is drawn. A rule has nothing.
    var searchable: String? {
        switch self {
        case .prose(let blocks): ChatProse.string(blocks)
        case .alone(let block):
            switch block.kind {
            case .code(let code, _): code
            case .table(let header, let rows, _): ChatTable.string(header, rows)
            default: nil
            }
        }
    }
}

extension ChatMarkdown {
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
/// hanging indents, quotes behind a bar. Its measures and inks are ChatReading.swift's.
enum ChatProse {
    struct Style: Equatable, Sendable {
        /// The size of the text, the words' by default; all else goes with it.
        var size: CGFloat = ChatType.standard.words
        /// Words that stand back, such as thinking, are in one quiet ink.
        var secondary = false
        var reading = ChatReading.plain
    }

    /// How far the ground of inline code in a table reaches past its letters on each side.
    static let codeEdge: CGFloat = 3
    /// How wide the bar of a quote is.
    static let bar: CGFloat = 3
    /// The same in running text: so much room its text view has at both sides.
    static func edge(_ size: CGFloat, _ reading: ChatReading) -> CGFloat { reading.look.line.at(size).code.ground?.edge ?? 0 }

    /// The room that the text view has under its last line for the ground of code there, which reaches a little lower than the letters. The
    /// column takes it back: nothing stands lower for it.
    static let foot: CGFloat = 4

    /// How tall a line of `font` is by itself, and the room under it that makes it `ChatType.leading` times its size.
    static func line(_ font: NSFont) -> (height: CGFloat, spacing: CGFloat) {
        let height = (font.ascender - font.descender + font.leading).rounded(.up)
        return (height, max(2, (font.pointSize * ChatType.leading).rounded() - height))
    }
    /// A line of running text: how tall its letters' part is, and the room under it.
    private static func line(_ size: CGFloat, letters: CGFloat, _ measure: CGFloat) -> (height: CGFloat, spacing: CGFloat) {
        let font = NSFont.systemFont(ofSize: letters), height = (font.ascender - font.descender + font.leading).rounded(.up)
        return (height, max(1, ChatMeasure.at(size, measure) - height))
    }

    // MARK: Where a block stands

    /// How far in the words of what stands in these items and quotes begin.
    static func indent(_ place: [ChatMarkdown.Level], size: CGFloat) -> CGFloat {
        place.isEmpty ? 0 : place.reduce(0) { $0 + indent($1, size: size) }
    }
    private static func indent(_ level: ChatMarkdown.Level, size: CGFloat) -> CGFloat {
        let measure = ChatMeasure.standard
        switch level {
        case .quote: return ChatMeasure.at(size, measure.quote)
        case .item(let list) where list.figures < 2: return ChatMeasure.at(size, list.figures == 0 ? measure.bullet : measure.number)
        case .item(let list):
            let label = NSAttributedString(string: String(repeating: "0", count: list.figures) + ".", attributes: [.font: numbers(size)])
            return max(ChatMeasure.at(size, measure.number), ceil(label.size().width) + ChatMeasure.at(size, measure.gap))
        }
    }
    private static func numbers(_ size: CGFloat) -> NSFont { .monospacedDigitSystemFont(ofSize: size, weight: .medium) }
    /// Where the bars of the quotes among them stand.
    static func bars(_ place: [ChatMarkdown.Level], size: CGFloat) -> [CGFloat] {
        place.indices.filter { place[$0] == .quote }.map { indent(Array(place[..<$0]), size: size) }
    }
    /// The room over a part that comes after another. Running text ends with the letters of its last line and begins with those of its
    /// first: beside code or a table it has half of what a line is taller than they are, as if they stood in the line's middle.
    static func room(_ above: ChatMarkdown.Segment, _ below: ChatMarkdown.Segment, size: CGFloat) -> CGFloat {
        guard let last = above.last, let first = below.first else { return 0 }
        let words = [above, below].count { if case .prose = $0 { true } else { false } }
        return ChatMeasure.at(size, ChatMeasure.standard.room(last, first) + CGFloat(words) * 2.5)
    }

    // MARK: The text

    /// The text that `attributed` draws, without its styles: what find looks through.
    static func string(_ blocks: [ChatMarkdown.Block]) -> String { attributed(blocks, style: Style()).string }

    /// `caret` puts a thin caret after the last word, for words that still come. `mark` puts find's matches on a ground
    /// of their own; `first` is the number of the message's matches before this text.
    /// With `folder`, inline code that names a file there is a link to it (see `ChatFiles`).
    static func attributed(_ blocks: [ChatMarkdown.Block], style: Style, caret: Bool = false, mark: ChatFindMark? = nil,
                           first: Int = 0, folder: String? = nil) -> NSAttributedString {
        let out = NSMutableAttributedString(), size = style.size
        let look = style.reading.look, measure = ChatMeasure.standard, set = (style.secondary ? look.line.quiet : look.line).at(size)
        let base = NSFont.systemFont(ofSize: size), plain = line(size, letters: size, measure.line)
        // A heading's line is as tall in every style, as the letters of the largest need it.
        let headline = line(size, letters: size * 16.5 / ChatMeasure.size, measure.headline)
        for (index, block) in blocks.enumerated() {
            let last = index == blocks.count - 1, quoted = block.place.contains(.quote)
            let colour = style.secondary || quoted ? ChatInk.secondaryColor : look.words
            let paragraph = NSMutableParagraphStyle(), left = indent(block.place, size: size)
            (paragraph.firstLineHeadIndent, paragraph.headIndent) = (left, left)
            // A line that is all code, or has a taller letter in it, is as tall as the others.
            (paragraph.minimumLineHeight, paragraph.maximumLineHeight, paragraph.lineSpacing) = (plain.height, plain.height, plain.spacing)
            var words: NSMutableAttributedString
            switch block.kind {
            case .paragraph(let said):
                words = inline(said, font: base, colour: colour, folder: folder, look: set)
            case .heading(let level, let said):
                (paragraph.minimumLineHeight, paragraph.maximumLineHeight, paragraph.lineSpacing) = (headline.height, headline.height, headline.spacing)
                let font = NSFont.systemFont(ofSize: look.headings[min(level, look.headings.count) - 1] * size / ChatMeasure.size, weight: look.headed)
                // All of it is bold: what is so in it has the heading's own ink and weight.
                var own = set
                (own.strong, own.title) = (nil, nil)
                words = inline(said, font: font, colour: style.secondary ? colour : look.heading, folder: folder, look: own)
            case .item(let item):
                let text = left + indent(.item(item.list), size: size), ink = style.secondary ? colour : look.mark
                paragraph.headIndent = text
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: text)]
                switch item.mark {
                case .bullet:
                    paragraph.firstLineHeadIndent = left + ChatMeasure.at(size, measure.mark)
                    words = NSMutableAttributedString(string: (block.place.contains { $0 != .quote } ? "◦" : "•") + "\t",
                                                      attributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: ink])
                case .task(let done):
                    // The letter is there to be copied and read out. The box is drawn in its place, as fonts draw the two in two sizes.
                    paragraph.firstLineHeadIndent = left + ChatMeasure.at(size, measure.mark) - 1
                    words = NSMutableAttributedString(string: (done ? "☑" : "☐") + "\t", attributes: [.font: NSFont.systemFont(ofSize: size * 0.7), .foregroundColor: ink])
                    words.addAttribute(.chatBox, value: size, range: NSRange(location: 0, length: 1))
                case .number(let number):
                    words = NSMutableAttributedString(string: number + ".\t", attributes: [.font: numbers(size), .foregroundColor: ink])
                }
                words.append(inline(item.words, font: base, colour: colour, folder: folder, look: set))
            case .code, .table, .rule:
                continue
            }
            if !last { words.append(NSAttributedString(string: "\n", attributes: [.font: base, .foregroundColor: colour])) }
            let all = NSRange(location: 0, length: words.length)
            if quoted {
                for (key, bar) in zip([NSAttributedString.Key.chatQuote, .chatQuoteInner], bars(block.place, size: size)) { words.addAttribute(key, value: bar, range: all) }
            }
            paragraph.paragraphSpacing = last ? 0 : ChatMeasure.at(size, measure.room(block, blocks[index + 1]))
            words.addAttribute(.paragraphStyle, value: paragraph, range: all)
            lines(of: words, paragraph, under: ChatMeasure.at(size, measure.under))
            out.append(words)
        }
        if caret {
            out.append(NSAttributedString(string: "\u{2060}▏", attributes: [.font: base, .foregroundColor: NSColor.controlAccentColor]))
        }
        ChatFinding.mark(out, mark, first: first)
        return out
    }

    /// The lines of one block are close together, and those of an item after its first begin where its words do.
    private static func lines(of words: NSMutableAttributedString, _ paragraph: NSParagraphStyle, under: CGFloat) {
        let text = words.string as NSString
        var start = 0
        while true {
            let end = text.range(of: "\n", range: NSRange(location: start, length: text.length - start)).location
            let only = end == NSNotFound || end == text.length - 1
            guard !(only && start == 0), start < text.length else { return }
            let line = paragraph.mutableCopy() as! NSMutableParagraphStyle
            if start > 0 { line.firstLineHeadIndent = line.headIndent }
            if !only { line.paragraphSpacing = under }
            let stop = only ? text.length : end + 1
            words.addAttribute(.paragraphStyle, value: line, range: NSRange(location: start, length: stop - start))
            start = stop
        }
    }

    /// A paragraph's inline Markdown in fonts and colours: bold and italics in the font's own, code in the monospaced
    /// font as the style has it, links as links. Code that names a file in `folder` links to it.
    static func inline(_ words: String, font: NSFont, colour: NSColor, folder: String? = nil, look: ChatLook.Line = .standard) -> NSMutableAttributedString {
        let parsed = ChatMarkdown.parsed(words), edge = look.code.ground?.edge ?? 0
        let out = NSMutableAttributedString()
        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            let intent = run.inlinePresentationIntent ?? [], strong = intent.contains(.stronglyEmphasized), coded = intent.contains(.code)
            var used = font
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: strong ? look.title ?? colour : colour]
            if coded {
                used = NSFont.monospacedSystemFont(ofSize: font.pointSize * look.code.size, weight: look.code.weight)
                if let ink = look.code.ink { attributes[.foregroundColor] = ink }
                attributes[.chatCode] = out.length
                // Room for the ground's edges, before the code and after it, without a character of its own.
                if edge > 0, out.length > 0 { out.addAttribute(.kern, value: edge, range: NSRange(location: out.length - 1, length: 1)) }
            }
            var traits: NSFontDescriptor.SymbolicTraits = []
            if strong, let weight = look.strong {
                used = coded ? .monospacedSystemFont(ofSize: used.pointSize, weight: weight) : .systemFont(ofSize: used.pointSize, weight: weight)
            } else if strong { traits.insert(.bold) }
            if intent.contains(.emphasized) { traits.insert(.italic) }
            if !traits.isEmpty {
                let descriptor = used.fontDescriptor.withSymbolicTraits(used.fontDescriptor.symbolicTraits.union(traits))
                used = NSFont(descriptor: descriptor, size: used.pointSize) ?? used
            }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link { attributes[.link] = link }
            if coded, run.link == nil, let url = ChatProse.address(text) {
                attributes[.link] = url
            } else if coded, run.link == nil, let folder, ChatFiles.looksLikePath(text) {
                let (path, line) = ChatFiles.located(text)
                if let url = ChatFiles.resolve(path, folder: folder) { attributes[.link] = ChatFiles.link(url, line: line) }
            }
            attributes[.font] = used
            out.append(NSAttributedString(string: text, attributes: attributes))
            if edge > 0, coded, !text.isEmpty {
                out.addAttribute(.kern, value: edge, range: NSRange(location: out.length - 1, length: 1))
            }
        }
        return out
    }

    /// How a text view draws its links. The line under them is `ChatProseLayout`'s.
    static func links(_ link: ChatLook.Link) -> [NSAttributedString.Key: Any] {
        [.foregroundColor: link.ink, .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: link.line, .cursor: NSCursor.pointingHand]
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
    /// The letter that stands for a task's box, by the size of the text beside it.
    static let chatBox = NSAttributedString.Key("shellstar.box")
    /// Quoted words, by where the bar stands that they are behind, and those of a quote in a quote by their own bar too.
    static let chatQuote = NSAttributedString.Key("shellstar.quote"), chatQuoteInner = NSAttributedString.Key("shellstar.quote.inner")
}

/// Draws what running text has under its letters: the ground of inline code, rounded, a little wider than the letters and
/// a little taller, but not as tall as the line; the bar beside a quote; the line under a link; and the boxes of tasks. Only what is on the lines that are drawn is worked
/// out, but by where it is in the whole text: a part that is drawn again looks as it did.
final class ChatProseLayout: NSLayoutManager {
    /// What inline code stands on, if on anything.
    var ground = ChatLook.Line.standard.code.ground
    /// How its links are drawn.
    var link = ChatLook.Line.standard.link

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
            if let ground { each(.chatCode) { draw(ground, $0, of: storage, in: container, drawing: glyphs, at: origin) } }
            for key in [NSAttributedString.Key.chatQuote, .chatQuoteInner] { each(key) { range in
                let quoted = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                let first = lineFragmentUsedRect(forGlyphAt: quoted.location, effectiveRange: nil)
                let last = lineFragmentUsedRect(forGlyphAt: max(quoted.location, NSMaxRange(quoted) - 1), effectiveRange: nil)
                ChatColumn.barColor.setFill()
                let left = storage.attribute(key, at: range.location, effectiveRange: nil) as? CGFloat ?? 0
                NSBezierPath(roundedRect: NSRect(x: origin.x + container.lineFragmentPadding + left, y: origin.y + first.minY, width: ChatProse.bar, height: last.maxY - first.minY),
                             xRadius: ChatProse.bar / 2, yRadius: ChatProse.bar / 2).fill()
            } }
        }
        super.drawBackground(forGlyphRange: glyphs, at: origin)
    }

    override func drawGlyphs(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        var from = glyphs.location
        let shown = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        textStorage?.enumerateAttribute(.chatBox, in: shown) { value, range, _ in
            guard let size = value as? CGFloat, let storage = textStorage else { return }
            let box = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            if box.location > from { super.drawGlyphs(forGlyphRange: NSRange(location: from, length: box.location - from), at: origin) }
            from = NSMaxRange(box)
            let fragment = lineFragmentRect(forGlyphAt: box.location, effectiveRange: nil), place = location(forGlyphAt: box.location)
            draw(box: (storage.string as NSString).substring(with: range) == "☑", size, storage.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor ?? .labelColor,
                 at: NSPoint(x: origin.x + fragment.minX + place.x, y: origin.y + fragment.minY + place.y))
        }
        if NSMaxRange(glyphs) > from { super.drawGlyphs(forGlyphRange: NSRange(location: from, length: NSMaxRange(glyphs) - from), at: origin) }
    }
    /// A box in the middle of the capitals beside it, whose line begins at `start`: an edge, or filled with a tick in it.
    private func draw(box ticked: Bool, _ size: CGFloat, _ ink: NSColor, at start: NSPoint) {
        let side = size * 0.82, middle = start.y - NSFont.systemFont(ofSize: size).capHeight / 2
        let rect = NSRect(x: start.x, y: middle - side / 2, width: side, height: side)
        guard ticked else {
            ink.setStroke()
            let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.6, dy: 0.6), xRadius: side * 0.24, yRadius: side * 0.24)
            edge.lineWidth = 1.2
            return edge.stroke()
        }
        ink.setFill()
        NSBezierPath(roundedRect: rect, xRadius: side * 0.26, yRadius: side * 0.26).fill()
        let tick = NSBezierPath()
        tick.move(to: NSPoint(x: rect.minX + side * 0.26, y: rect.minY + side * 0.53))
        tick.line(to: NSPoint(x: rect.minX + side * 0.43, y: rect.minY + side * 0.7))
        tick.line(to: NSPoint(x: rect.minX + side * 0.75, y: rect.minY + side * 0.32))
        (tick.lineWidth, tick.lineCapStyle, tick.lineJoinStyle) = (side * 0.13, .round, .round)
        NSColor.textBackgroundColor.setStroke()
        tick.stroke()
    }

    /// The line under a link is as thick as the style has it, and lower than the font's own, so that it stands clear of the letters. Where one
    /// comes down to it, it leaves room.
    override func underlineGlyphRange(_ glyphs: NSRange, underlineType: NSUnderlineStyle, lineFragmentRect line: NSRect, lineFragmentGlyphRange: NSRange, containerOrigin origin: NSPoint) {
        guard let storage = textStorage else { return }
        let words = storage.string as NSString
        var pieces: [ClosedRange<CGFloat>] = [], first: CGFloat?, last: CGFloat = 0, size: CGFloat = 0
        for glyph in glyphs.location ..< NSMaxRange(glyphs) {
            let at = characterIndexForGlyph(at: glyph)
            // Not under the space that a line ends with.
            guard at < storage.length, let font = storage.attribute(.font, at: at, effectiveRange: nil) as? NSFont, words.character(at: at) != 32 || glyph < NSMaxRange(glyphs) - 1 else { continue }
            let letter = cgGlyph(at: glyph), left = line.minX + location(forGlyphAt: glyph).x
            if first == nil { (first, size) = (left, font.pointSize) }
            // Without the room that a letter has beside code.
            let right = max(last, left + font.advancement(forCGGlyph: letter).width)
            if let through = Self.through(letter, font, from: size * Self.drop, thick: link.thick) {
                let start = pieces.last?.upperBound ?? first ?? left, stop = left + through.lowerBound
                if start < stop { pieces.append(start ... stop) }
                pieces.append(left + through.upperBound ... left + through.upperBound)
            }
            last = right
        }
        guard let first else { return }
        let from = pieces.last?.upperBound ?? first
        if from < last { pieces.append(from ... last) }
        let top = origin.y + line.minY + location(forGlyphAt: glyphs.location).y + size * Self.drop
        link.line.setFill()
        for piece in pieces where piece.upperBound - piece.lowerBound >= 1 {
            let rect = NSRect(x: origin.x + piece.lowerBound, y: top, width: piece.upperBound - piece.lowerBound, height: link.thick)
            (firstTextView?.backingAlignedRect(rect, options: .alignAllEdgesNearest) ?? rect).fill(using: .sourceOver)
        }
    }
    /// How far under the letters' line it begins, of their size.
    private static let drop: CGFloat = 3 / 14
    /// Where a letter goes through the line or comes as close as a point to it, from its own left edge, with a little room on both sides.
    private static func through(_ letter: CGGlyph, _ font: NSFont, from drop: CGFloat, thick: CGFloat) -> ClosedRange<CGFloat>? {
        guard font.boundingRect(forCGGlyph: letter).minY < 1 - drop else { return nil }
        let key = "\(font.fontName) \(font.pointSize) \(drop) \(thick) \(letter)" as NSString
        if let known = crossed.object(forKey: key) { return known.range }
        let band = CGPath(rect: CGRect(x: -500, y: -drop - thick, width: 1_000, height: thick + 1), transform: nil)
        let box = CTFontCreatePathForGlyph(font, letter, nil)?.intersection(band).boundingBoxOfPath ?? .null
        let found = Crossed(box.isNull || box.width <= 0 ? nil : box.minX - 1 ... box.maxX + 1)
        crossed.setObject(found, forKey: key)
        return found.range
    }
    private final class Crossed {
        let range: ClosedRange<CGFloat>?
        init(_ range: ClosedRange<CGFloat>?) { self.range = range }
    }
    /// NSCache takes care of threads itself.
    nonisolated(unsafe) private static let crossed = NSCache<NSString, Crossed>()

    private func draw(_ ground: ChatLook.Ground, _ range: NSRange, of storage: NSTextStorage, in container: NSTextContainer, drawing glyphs: NSRange, at origin: NSPoint) {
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
                         : used.maxX - container.lineFragmentPadding) + (ended ? 0 : ground.edge)
            let left = fragment.minX + first.x - ground.edge
            let rect = NSRect(x: left, y: fragment.minY + first.y - font.ascender - ground.over, width: right - left, height: font.ascender - font.descender + 2 * ground.over)
            ground.colour.setFill()
            NSBezierPath(roundedRect: rect.offsetBy(dx: origin.x, dy: origin.y), xRadius: ground.radius, yRadius: ground.radius).fill()
        }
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
    /// Words that can't be selected, nor come to by Tab (`chatPictured`).
    var pictured = false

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
        // The room under a line is the style's, not that of whichever font has a letter in it.
        layout.usesFontLeading = false
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: ChatColumn.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let view = ChatProseTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = !pictured
        view.isRichText = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.usesFindBar = false
        view.linkTextAttributes = ChatProse.links(ChatLook.Line.standard.link)
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: ChatProseTextView, context: Context) {
        view.markdown = markdown
        view.conversation = conversation
        view.links = links
        context.coordinator.links = links
        guard view.content != content else { return }
        let marked = view.content?.mark != content.mark, style = content.style
        view.content = content
        // Room for the ground of code that begins or ends a line; the column draws the text that much wider.
        view.textContainer?.lineFragmentPadding = ChatProse.edge(style.size, style.reading)
        (view.layoutManager as? ChatProseLayout)?.ground = style.reading.look.line.at(style.size).code.ground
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
        let size = CGSize(width: width, height: ceil(layout.usedRect(for: container).height) + ChatProse.foot)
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

    /// A text view that gets another width scrolls what it is in, by itself. Here the column says what stays in view: the two styles have
    /// other widths and the same heights, and the choice between them moves nothing.
    private var sizing = false
    override func setFrameSize(_ size: NSSize) {
        sizing = true
        super.setFrameSize(size)
        sizing = false
    }
    override func scrollToVisible(_ rect: NSRect) -> Bool { sizing ? false : super.scrollToVisible(rect) }

    /// Beside another view SwiftUI may ask how tall the text would be at widths it doesn't get in the end.
    override func viewWillDraw() {
        if let container = textContainer, container.widthTracksTextView, abs(container.size.width - bounds.width) > 0.5 { container.size.width = bounds.width }
        super.viewWillDraw()
    }

    // The column scrolls, not the text.
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
}
