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
        var theme = ChatTheme.plain
        var reading: ChatReading { theme.reading }

        init(size: CGFloat = ChatType.standard.words, secondary: Bool = false, theme: ChatTheme = .plain) { (self.size, self.secondary, self.theme) = (size, secondary, theme) }
        init(size: CGFloat = ChatType.standard.words, secondary: Bool = false, reading: ChatReading) { self.init(size: size, secondary: secondary, theme: .ready(reading)) }
        /// Its look at this size.
        var look: ChatLook {
            var look = theme.look
            if secondary { (look.line, look.sign) = (look.line.quiet, nil) }
            look.line = look.line.at(size)
            return look
        }
    }

    /// How far the ground of inline code in a table reaches past its letters on each side.
    static let codeEdge: CGFloat = 3
    /// How wide the bar of a quote is.
    static let bar: CGFloat = 3
    /// The room that the text view has at both sides, for what reaches past the words: the ground of code and of bold words, and the bar
    /// beside a heading.
    static func edge(_ style: Style) -> CGFloat {
        let look = style.look
        return max(look.line.code.ground?.edge ?? 0, look.line.marker?.edge ?? 0, look.barred ? bar(style.size) : 0)
    }
    /// How far a heading's bar stands to the left of its words. Larger words have it no further out, as a card has no more room there.
    static func bar(_ size: CGFloat) -> CGFloat { min(ChatMeasure.standard.bar, ChatMeasure.at(size, ChatMeasure.standard.bar)) }

    /// The room that the text view has under its last line for what reaches lower than the letters: the ground of code, the line under a link and
    /// the rule under a heading. The column takes it back: nothing stands lower for it.
    static func foot(_ size: CGFloat) -> CGFloat { max(4, ChatMeasure.at(size, 6)) }

    /// How tall a line of `font` is by itself, and the room under it that makes it `ChatType.leading` times its size.
    static func line(_ font: NSFont) -> (height: CGFloat, spacing: CGFloat) {
        let height = (font.ascender - font.descender + font.leading).rounded(.up)
        return (height, max(2, (font.pointSize * ChatType.leading).rounded() - height))
    }
    /// A line of running text: how tall its letters' part is, and the room under it. `own`: letters of a theme's own, which may be taller.
    private static func line(_ size: CGFloat, letters: CGFloat, _ measure: CGFloat, own: NSFont? = nil) -> (height: CGFloat, spacing: CGFloat) {
        func tall(_ font: NSFont) -> CGFloat { (font.ascender - font.descender + font.leading).rounded(.up) }
        let height = max(tall(.systemFont(ofSize: letters)), own.map(tall) ?? 0), whole = max(ChatMeasure.at(size, measure), own.map { ($0.pointSize * 1.3).rounded() } ?? 0)
        return (height, max(1, whole - height))
    }

    // MARK: Where a block stands

    /// The most that one list or quote stands in, however large its text is.
    private static let furthest: CGFloat = 40

    /// How far in the words of what stands in these items and quotes begin.
    static func indent(_ place: [ChatMarkdown.Level], size: CGFloat, _ theme: ChatTheme = .plain) -> CGFloat {
        place.isEmpty ? 0 : place.reduce(0) { $0 + indent($1, size: size, theme) }
    }
    private static func indent(_ level: ChatMarkdown.Level, size: CGFloat, _ theme: ChatTheme) -> CGFloat {
        let measure = theme.measure, usual = ChatMeasure.standard
        /// A theme may have them stand in further, but not so far that six lists in one another leave no room for words in a narrow column.
        func far(_ own: CGFloat, _ usual: CGFloat) -> CGFloat { min(ChatMeasure.at(size, own), max(ChatMeasure.at(size, usual), furthest)) }
        switch level {
        case .quote: return far(measure.quote, usual.quote)
        case .item(let list) where list.figures < 2: return list.figures == 0 ? far(measure.bullet, usual.bullet) : far(measure.number, usual.number)
        case .item(let list):
            let label = NSAttributedString(string: String(repeating: "0", count: list.figures) + ".", attributes: [.font: theme.look.line.face.figures(size, .medium)])
            return max(far(measure.number, usual.number), ceil(label.size().width) + ChatMeasure.at(size, measure.gap))
        }
    }
    /// Where the bars of the quotes among them stand.
    static func bars(_ place: [ChatMarkdown.Level], size: CGFloat, _ theme: ChatTheme = .plain) -> [CGFloat] {
        place.indices.filter { place[$0] == .quote }.map { indent(Array(place[..<$0]), size: size, theme) }
    }
    /// The room over a part that comes after another. Running text ends with the letters of its last line and begins with those of its
    /// first: beside code or a table it has half of what a line is taller than they are, as if they stood in the line's middle.
    static func room(_ above: ChatMarkdown.Segment, _ below: ChatMarkdown.Segment, size: CGFloat, _ measure: ChatMeasure = .standard) -> CGFloat {
        guard let last = above.last, let first = below.first else { return 0 }
        let words = [above, below].count { if case .prose = $0 { true } else { false } }
        return ChatMeasure.at(size, measure.room(last, first) + CGFloat(words) * 2.5)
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
        let look = style.look, theme = style.theme, measure = theme.measure, set = look.line
        let base = set.face.font(size, set.weight), plain = line(size, letters: size, measure.line, own: look.grown ? base : nil)
        for (index, block) in blocks.enumerated() {
            let last = index == blocks.count - 1, quoted = block.place.contains(.quote)
            let colour = style.secondary || quoted ? look.back : look.words
            let paragraph = NSMutableParagraphStyle(), left = indent(block.place, size: size, theme)
            (paragraph.firstLineHeadIndent, paragraph.headIndent) = (left, left)
            // A line that is all code, or has a taller letter in it, is as tall as the others.
            (paragraph.minimumLineHeight, paragraph.maximumLineHeight, paragraph.lineSpacing) = (plain.height, plain.height, plain.spacing)
            var words: NSMutableAttributedString
            switch block.kind {
            case .paragraph(let said):
                words = inline(said, font: base, colour: colour, folder: folder, look: set)
            case .heading(let level, let said):
                func font(_ look: ChatLook) -> NSFont { look.letters(look.heading(level, size), title: level == 1) }
                // A heading's line is as tall in every ready style, as the letters of the largest need it.
                let headline = line(size, letters: size * 16.5 / ChatMeasure.size, measure.headline, own: look.grown ? font(look) : nil)
                (paragraph.minimumLineHeight, paragraph.maximumLineHeight, paragraph.lineSpacing) = (headline.height, headline.height, headline.spacing)
                // All of it is bold: what is so in it has the heading's own ink and weight, and no ground.
                var own = set
                (own.strong, own.title, own.marker) = (nil, nil, nil)
                words = inline(said, font: font(look), as: look.fitted ? font(.plain) : nil, colour: style.secondary ? colour : level == 1 ? look.title.ink ?? look.heading : look.heading, folder: folder, look: own)
                // A quote has a bar already.
                if look.sign != nil, !quoted || !look.barred { words.addAttribute(.chatHead, value: left, range: NSRange(location: 0, length: words.length)) }
            case .item(let item):
                let text = left + indent(.item(item.list), size: size, theme), ink = style.secondary ? colour : look.mark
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
                    words = NSMutableAttributedString(string: number + ".\t", attributes: [.font: set.face.figures(size, .medium), .foregroundColor: ink])
                }
                words.append(inline(item.words, font: base, colour: colour, folder: folder, look: set))
            case .code, .table, .rule:
                continue
            }
            if !last { words.append(NSAttributedString(string: "\n", attributes: [.font: base, .foregroundColor: colour])) }
            let all = NSRange(location: 0, length: words.length)
            if quoted {
                for (key, bar) in zip([NSAttributedString.Key.chatQuote, .chatQuoteInner], bars(block.place, size: size, theme)) { words.addAttribute(key, value: bar, range: all) }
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
    /// font as the style has it, links as links. Code that names a file in `folder` links to it. With `as` the words are as wide as they
    /// would be in that font.
    static func inline(_ words: String, font: NSFont, as other: NSFont? = nil, colour: NSColor, folder: String? = nil, look: ChatLook.Line = .standard) -> NSMutableAttributedString {
        let parsed = ChatMarkdown.parsed(words), edge = look.code.ground?.edge ?? 0
        let out = NSMutableAttributedString()
        /// Where the bold words that go on began.
        var bold: Int?
        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            let intent = run.inlinePresentationIntent ?? [], strong = intent.contains(.stronglyEmphasized), coded = intent.contains(.code)
            /// The letters of these words, with this weight for bold ones, or the font's own bold.
            func letters(_ font: NSFont, _ weight: NSFont.Weight?) -> NSFont {
                var used = font, traits: NSFontDescriptor.SymbolicTraits = []
                if strong, let weight { used = look.face.font(used.pointSize, weight) } else if strong { traits.insert(.bold) }
                if coded { used = look.code.face.font((other ?? font).pointSize * look.code.size, strong ? weight ?? look.code.weight : look.code.weight) }
                if intent.contains(.emphasized) { traits.insert(.italic) }
                guard !traits.isEmpty else { return used }
                return NSFont(descriptor: used.fontDescriptor.withSymbolicTraits(used.fontDescriptor.symbolicTraits.union(traits)), size: used.pointSize) ?? used
            }
            let used = letters(font, look.strong)
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: strong ? look.title ?? colour : colour]
            bold = strong ? bold ?? out.length : nil
            // Marker's ground is for what begins an item, a paragraph or a line of it. Small models set half their words in bold, and a
            // ground behind them all is patches.
            if look.marker != nil, let bold, bold == 0 || [10, 0x2028].contains(out.mutableString.character(at: bold - 1)) { attributes[.chatStrong] = bold }
            if !coded, other != nil || strong && look.wide != nil, !text.isEmpty { attributes[.kern] = room(text, used, as: letters(other ?? font, look.wide ?? look.strong)) }
            if coded {
                if let ink = look.code.ink { attributes[.foregroundColor] = ink }
                attributes[.chatCode] = out.length
                // Room for the ground's edges, before the code and after it, without a character of its own.
                if edge > 0, out.length > 0 {
                    let last = NSRange(location: out.length - 1, length: 1), was = out.attribute(.kern, at: last.location, effectiveRange: nil) as? CGFloat ?? 0
                    out.addAttribute(.kern, value: was + edge, range: last)
                }
            }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link { attributes[.link] = link }
            if coded, run.link == nil, let url = ChatProse.address(text) {
                attributes[.link] = url
            } else if coded, run.link == nil, let folder, ChatFiles.looksLikePath(text) {
                let (path, line) = ChatFiles.located(text)
                if let url = ChatFiles.resolve(path, folder: folder) { attributes[.link] = ChatFiles.link(url, line: line) }
            }
            if attributes[.link] != nil, let ink = look.link.ink { attributes[.foregroundColor] = ink }
            attributes[.font] = used
            out.append(NSAttributedString(string: text, attributes: attributes))
            if edge > 0, coded, !text.isEmpty {
                out.addAttribute(.kern, value: edge, range: NSRange(location: out.length - 1, length: 1))
            }
        }
        return out
    }

    /// What goes beside each letter, so that the text is as wide in this font as in the other.
    private static func room(_ text: String, _ font: NSFont, as other: NSFont) -> CGFloat {
        guard font != other else { return 0 }
        let key = "\(font.fontName) \(font.pointSize) \(other.fontName) \(other.pointSize) \(text)" as NSString
        if let known = rooms.object(forKey: key) { return CGFloat(known.doubleValue) }
        func wide(_ font: NSFont) -> CGFloat { NSAttributedString(string: text, attributes: [.font: font]).size().width }
        let found = (wide(other) - wide(font)) / CGFloat(max(1, text.count))
        rooms.setObject(NSNumber(value: Double(found)), forKey: key)
        return found
    }
    /// A reply that comes is set again at every word. NSCache takes care of threads itself.
    nonisolated(unsafe) private static let rooms = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 2_048
        return cache
    }()

    /// How a text view draws its links. The line under them is `ChatProseLayout`'s. Their ink is the text's own (`inline`): one that is
    /// given here would go before the black of a match that find has chosen.
    static func links(_ link: ChatLook.Link) -> [NSAttributedString.Key: Any] {
        [.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: link.line, .cursor: NSCursor.pointingHand]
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
    /// Bold words that stand on a ground, by where they begin in their paragraph.
    static let chatStrong = NSAttributedString.Key("shellstar.strong")
    /// A heading that has a bar or a rule, by how far in its words begin.
    static let chatHead = NSAttributedString.Key("shellstar.head")
    /// The letter that stands for a task's box, by the size of the text beside it.
    static let chatBox = NSAttributedString.Key("shellstar.box")
    /// Quoted words, by where the bar stands that they are behind, and those of a quote in a quote by their own bar too.
    static let chatQuote = NSAttributedString.Key("shellstar.quote"), chatQuoteInner = NSAttributedString.Key("shellstar.quote.inner")
}

/// Draws what running text has under its letters: the ground of inline code and of bold words, rounded, a little wider than the letters and
/// a little taller, but not as tall as the line; the bar beside a heading or the rule under it; the bar beside a quote; the line under a link; and the boxes of tasks. Only what is on the lines that are drawn is worked
/// out, but by where it is in the whole text: a part that is drawn again looks as it did.
final class ChatProseLayout: NSLayoutManager {
    /// What code and bold words stand on, if on anything, and how links are drawn.
    var look = ChatLook.Line.standard
    /// What headings have, in text of this size.
    var sign: ChatLook.Sign?, size = ChatMeasure.size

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
            if let sign { each(.chatHead) { draw(sign, $0, of: storage, in: container, at: origin) } }
            if let ground = look.marker { each(.chatStrong) { draw(ground, $0, of: storage, in: container, drawing: glyphs, at: origin, around: .backgroundColor) } }
            if let ground = look.code.ground { each(.chatCode) { draw(ground, $0, of: storage, in: container, drawing: glyphs, at: origin) } }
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
        let side = size * 0.82, middle = start.y - look.face.font(size).capHeight / 2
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
        look.page.setStroke()
        tick.stroke()
    }

    /// Whether something on this line goes from right to left. Then a word's place isn't told by where the one after it begins.
    private func turned(_ line: NSRange) -> Bool {
        guard line.length > 0 else { return false }
        var levels = [UInt8](repeating: 0, count: line.length)
        getGlyphs(in: line, glyphs: nil, properties: nil, characterIndexes: nil, bidiLevels: &levels)
        return levels.contains { $0 != 0 }
    }
    /// Where these letters of one line are, in as many parts as they stand in, without the room that was given to the last one.
    private func places(_ glyphs: NSRange, in container: NSTextContainer, beside: CGFloat) -> [NSRect] {
        var found: [NSRect] = [], level = [UInt8(0)]
        enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in found.append(rect) }
        guard beside > 0, let last = found.indices.last, glyphs.length > 0 else { return found }
        getGlyphs(in: NSRange(location: NSMaxRange(glyphs) - 1, length: 1), glyphs: nil, properties: nil, characterIndexes: nil, bidiLevels: &level)
        if level[0] & 1 == 1 { found[last].origin.x += beside }
        found[last].size.width -= beside
        return found
    }

    /// The line under a link is as thick as the style has it, and lower than the font's own, so that it stands clear of the letters. Where one
    /// comes down to it, it leaves room.
    override func underlineGlyphRange(_ glyphs: NSRange, underlineType: NSUnderlineStyle, lineFragmentRect line: NSRect, lineFragmentGlyphRange: NSRange, containerOrigin origin: NSPoint) {
        guard let storage = textStorage else { return }
        let words = storage.string as NSString
        if let container = textContainers.first, turned(lineFragmentGlyphRange) {
            var letters = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            while letters.length > 1, words.character(at: NSMaxRange(letters) - 1) == 32 { letters.length -= 1 }
            let size = (storage.attribute(.font, at: letters.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 0, top = origin.y + line.minY + location(forGlyphAt: glyphs.location).y + size * Self.drop
            look.link.line.setFill()
            for place in places(glyphRange(forCharacterRange: letters, actualCharacterRange: nil), in: container, beside: 0) {
                let rect = NSRect(x: origin.x + place.minX, y: top, width: place.width, height: look.link.thick)
                (firstTextView?.backingAlignedRect(rect, options: .alignAllEdgesNearest) ?? rect).fill(using: .sourceOver)
            }
            return
        }
        var pieces: [ClosedRange<CGFloat>] = [], first: CGFloat?, last: CGFloat = 0, size: CGFloat = 0
        for glyph in glyphs.location ..< NSMaxRange(glyphs) {
            let at = characterIndexForGlyph(at: glyph)
            // Not under the space that a line ends with.
            guard at < storage.length, let font = storage.attribute(.font, at: at, effectiveRange: nil) as? NSFont, words.character(at: at) != 32 || glyph < NSMaxRange(glyphs) - 1 else { continue }
            let letter = cgGlyph(at: glyph), left = line.minX + location(forGlyphAt: glyph).x
            if first == nil { (first, size) = (left, font.pointSize) }
            // Without the room that a letter has beside code.
            let right = max(last, left + font.advancement(forCGGlyph: letter).width)
            if let through = Self.through(letter, font, from: size * Self.drop, thick: look.link.thick) {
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
        look.link.line.setFill()
        for piece in pieces where piece.upperBound - piece.lowerBound >= 1 {
            let rect = NSRect(x: origin.x + piece.lowerBound, y: top, width: piece.upperBound - piece.lowerBound, height: look.link.thick)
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

    /// The bar beside a heading, along all its lines, or the rule under the last one.
    private func draw(_ sign: ChatLook.Sign, _ range: NSRange, of storage: NSTextStorage, in container: NSTextContainer, at origin: NSPoint) {
        let head = glyphRange(forCharacterRange: range, actualCharacterRange: nil), measure = ChatMeasure.standard, indent = storage.attribute(.chatHead, at: range.location, effectiveRange: nil) as? CGFloat ?? 0
        guard head.length > 0 else { return }
        let first = lineFragmentRect(forGlyphAt: head.location, effectiveRange: nil).minY, last = lineFragmentRect(forGlyphAt: NSMaxRange(head) - 1, effectiveRange: nil).minY
        let left = origin.x + container.lineFragmentPadding + indent
        switch sign {
        case .bar(let colour):
            let part = ChatProse.bar(size) / measure.bar, wide = measure.thick * part
            colour.setFill()
            // Beside letters larger than any of a ready style it is as much taller.
            let letters = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 0, more = letters / (size * 16.5 / ChatMeasure.size), taller = more > 1.01 ? more : 1
            NSBezierPath(roundedRect: NSRect(x: left - ChatProse.bar(size), y: origin.y + first + size * measure.drop / ChatMeasure.size, width: wide, height: last - first + size * measure.tall * taller / ChatMeasure.size), xRadius: wide / 2, yRadius: wide / 2).fill()
        case .rule(let colour):
            colour.setFill()
            let own = storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle, line = own.map { $0.minimumLineHeight + $0.lineSpacing } ?? ChatMeasure.at(size, measure.headline)
            let rect = NSRect(x: left, y: origin.y + last + line, width: origin.x + container.size.width - container.lineFragmentPadding - left, height: 1)
            (firstTextView?.backingAlignedRect(rect, options: .alignAllEdgesNearest) ?? rect).fill(using: .sourceOver)
        }
    }

    /// `around`: where the words have this, the ground is left out, as under find's marks, which are read on the page and not on two colours.
    private func draw(_ ground: ChatLook.Ground, _ range: NSRange, of storage: NSTextStorage, in container: NSTextContainer, drawing glyphs: NSRange, at origin: NSPoint, around: NSAttributedString.Key? = nil) {
        guard let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
        let words = storage.string as NSString, code = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        enumerateLineFragments(forGlyphRange: code) { [self] fragment, used, _, line, _ in
            guard let part = code.intersection(line), line.intersection(glyphs) != nil else { return }
            // What goes on in the next line has its ground end with its letters, not with the space after them.
            let letters = characterRange(forGlyphRange: part, actualGlyphRange: nil), ended = NSMaxRange(letters) == NSMaxRange(range)
            var end = NSMaxRange(letters)
            if !ended { while end > letters.location + 1, words.character(at: end - 1) == 32 { end -= 1 } }
            let first = location(forGlyphAt: part.location), after = glyphIndexForCharacter(at: end)
            // A last letter may have room after it, as code has for the ground's edge (see `ChatProse.inline`).
            let beside = ended ? storage.attribute(.kern, at: end - 1, effectiveRange: nil) as? CGFloat ?? 0 : 0
            let right = (end < storage.length && after < NSMaxRange(line) ? fragment.minX + location(forGlyphAt: after).x
                         : used.maxX - container.lineFragmentPadding) - beside + ground.edge - ground.less
            let left = fragment.minX + first.x - ground.edge
            let rect = NSRect(x: left, y: fragment.minY + first.y - font.ascender - ground.over, width: right - left, height: font.ascender - font.descender + 2 * ground.over)
            guard turned(line) else { return fill(ground, rect.offsetBy(dx: origin.x, dy: origin.y), letters, of: storage, in: container, at: origin, around: around) }
            let shown = glyphRange(forCharacterRange: NSRange(location: letters.location, length: end - letters.location), actualCharacterRange: nil)
            for place in places(shown, in: container, beside: beside) {
                fill(ground, NSRect(x: origin.x + place.minX - ground.edge, y: origin.y + rect.minY, width: place.width + 2 * ground.edge - ground.less, height: rect.height), letters, of: storage, in: container, at: origin, around: around)
            }
        }
    }
    private func fill(_ ground: ChatLook.Ground, _ place: NSRect, _ letters: NSRange, of storage: NSTextStorage, in container: NSTextContainer, at origin: NSPoint, around: NSAttributedString.Key?) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if let around {
            let free = NSBezierPath(rect: place)
            storage.enumerateAttribute(around, in: letters) { value, range, _ in
                guard value != nil else { return }
                let marked = boundingRect(forGlyphRange: glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: container).offsetBy(dx: origin.x, dy: origin.y)
                free.append(NSBezierPath(rect: NSRect(x: marked.minX, y: place.minY, width: marked.width, height: place.height)))
            }
            free.windingRule = .evenOdd
            free.addClip()
        }
        if let colour = ground.colour {
            colour.setFill()
            NSBezierPath(roundedRect: place, xRadius: ground.radius, yRadius: ground.radius).fill()
        }
        if let frame = ground.frame {
            frame.setStroke()
            let edge = NSBezierPath(roundedRect: place.insetBy(dx: 0.5, dy: 0.5), xRadius: ground.radius - 0.5, yRadius: ground.radius - 0.5)
            edge.lineWidth = 1
            edge.stroke()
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
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: ChatProseTextView, context: Context) {
        view.markdown = markdown
        view.conversation = conversation
        view.links = links
        context.coordinator.links = links
        guard view.content != content else { return }
        let marked = view.content?.mark != content.mark, style = content.style, other = view.content?.style != style
        view.content = content
        if other {
            // Room for the grounds at a line's ends; the column draws the text that much wider.
            view.textContainer?.lineFragmentPadding = ChatProse.edge(style)
            view.show(style.look.line, sign: style.look.sign, size: style.size)
        }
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
        let size = CGSize(width: width, height: ceil(layout.usedRect(for: container).height) + ChatProse.foot(view.content?.style.size ?? ChatMeasure.size))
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

    /// What is drawn under its letters, and its links.
    func show(_ look: ChatLook.Line, sign: ChatLook.Sign? = nil, size: CGFloat) {
        if let layout = layoutManager as? ChatProseLayout { (layout.look, layout.sign, layout.size) = (look, sign, size) }
        linkTextAttributes = ChatProse.links(look.link)
        needsDisplay = true
    }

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

    /// A text view that gets another width scrolls what it is in, by itself. Here the column says what stays in view: the styles have
    /// other widths and the same heights, and the choice between them moves nothing.
    private var sizing = false
    override func setFrameSize(_ size: NSSize) {
        sizing = true
        super.setFrameSize(size)
        sizing = false
    }
    override func scrollToVisible(_ rect: NSRect) -> Bool { sizing ? false : super.scrollToVisible(rect) }

    /// A line draws a little over and under its letters: the line under a link, the ground of code. When the text under it changes, as while
    /// a reply comes, only that text's own place is asked to be drawn again, and what reached into it from the line before would be gone.
    func reach(_ rect: NSRect) -> NSRect { rect.isEmpty ? rect : rect.insetBy(dx: 0, dy: -ChatProse.foot(content?.style.size ?? ChatMeasure.size) - 2) }
    override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout flag: Bool) { super.setNeedsDisplay(reach(rect), avoidAdditionalLayout: flag) }
    override func setNeedsDisplay(_ rect: NSRect) { super.setNeedsDisplay(reach(rect)) }

    /// Beside another view SwiftUI may ask how tall the text would be at widths it doesn't get in the end.
    override func viewWillDraw() {
        if let container = textContainer, container.widthTracksTextView, abs(container.size.width - bounds.width) > 0.5 { container.size.width = bounds.width }
        super.viewWillDraw()
    }

    // The column scrolls, not the text.
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
}
