import SwiftUI
import AppKit
import Synchronization

// The styles of the model's words, chosen in Settings › Appearance › Reading, and all that they are made of: the room and the
// indents, which are the same in all, and the inks and letters, which are not. ChatProse.swift sets the words by them, and ChatTheme.swift makes one's own of them.

/// How the model's words are set in the Chat view.
enum ChatReading: String, CaseIterable, Sendable {
    /// One ink, bold and headings in full, and code on a soft ground.
    case plain
    /// Headings, marks and code in colours, as in a terminal.
    case colour
    /// One ink, and violet behind bold words, beside headings and under links.
    case marker
    /// No colour: weight, a rule under headings, and a frame around code. Running text steps back a little.
    case ink
    /// A warm page with brown inks, and headings with serifs. The page is `ChatPaper`'s.
    case paper
    /// The person's own: as Colour with other colours, or what a file says (`ChatTheme`).
    case own

    /// Its letters and inks, with these for Your Own.
    func look(_ own: ChatInks) -> ChatLook { ChatTheme.of(self, own: .own(own)).look }
    var look: ChatLook { ChatTheme.ready(self).look }
}

/// The room between the words and the indents of lists, for text of 14 points: all of it goes with the text's size (`at`).
/// All ready styles stand on these, so that nothing moves as one is chosen for another. A theme of one's own may have others.
struct ChatMeasure: Equatable, Sendable {
    /// From one line to the next, in a paragraph and in a heading.
    var line: CGFloat = 22, headline: CGFloat = 24
    /// Between two paragraphs, and between a paragraph and a list, code or a table.
    var paragraph: CGFloat = 13
    /// Over a heading and under it.
    var before: CGFloat = 28, after: CGFloat = 8
    /// Between two items of a list, between two of one in no other where some have more than their line, and between two lines
    /// of a paragraph or an item, as an item's title and what stands under it.
    var item: CGFloat = 6, roomy: CGFloat = 14, under: CGFloat = 1
    /// A list in an item: over its first, and between two. Closer than items that stand for themselves, so that one sees whose they are.
    var opens: CGFloat = 4, nested: CGFloat = 3
    /// In an item, over a paragraph of its own, code or a table.
    var body: CGFloat = 7
    /// From an item's left edge to its bullet, and to its words after a bullet or a number of one figure.
    var mark: CGFloat = 2, bullet: CGFloat = 19, number: CGFloat = 24
    /// Between a longer number and the words.
    var gap: CGFloat = 6
    /// How far quoted words stand in from their bar's left edge.
    var quote: CGFloat = 14
    /// The bar that Marker has beside a heading: how far to the left of the words it begins, and its own measures, with its room from the
    /// letters' top.
    var bar: CGFloat = 12, thick: CGFloat = 4, tall: CGFloat = 16, drop: CGFloat = 2

    static let standard = ChatMeasure()
    static let size: CGFloat = 14
    /// A measure for text of another size, in whole points.
    static func at(_ size: CGFloat, _ measure: CGFloat) -> CGFloat { (measure * size / Self.size).rounded() }

    /// The room between two blocks, the second right after the first.
    func room(_ above: ChatMarkdown.Block, _ below: ChatMarkdown.Block) -> CGFloat {
        if below.heads { return above.heads || !below.place.isEmpty ? paragraph : before }
        if above.heads { return after }
        let inItem = if case .item = below.place.last { true } else { false }
        guard case .item(let own) = below.kind else { return inItem ? body : paragraph }
        if own.first { return inItem ? opens : paragraph }
        if inItem { return own.list.roomy ? item : nested }
        return own.list.roomy ? roomy : item
    }
}

/// The letters and inks of a style.
struct ChatLook: Sendable {
    /// The size of each level's heading beside text of 14 points; those after the last are as the last.
    var headings: [CGFloat]
    var headed: NSFont.Weight
    /// They are as wide as Plain's, whose letters they aren't, so that a long one breaks in both at the same word.
    var fitted = false
    /// The letters of headings.
    var face = ChatFace.system
    /// What a title, a heading of the first level, has otherwise than the others. The ready styles have nothing.
    var title = Title()
    /// The words or the headings have letters that may be taller than the ready styles', and their lines the room for them.
    var grown = false
    /// What is said, a heading, and the marks of lists.
    var words: NSColor, heading: NSColor, mark: NSColor
    var line: Line
    /// What a heading has besides its letters.
    var sign: Sign? = nil
    var cells = Cells()
    /// The line around a block of code, where it isn't the usual one.
    var frame: NSColor? = nil
    /// Words that stand back, as in a quote.
    var back = ChatInk.secondaryColor

    struct Title: Sendable { var face: ChatFace?, weight: NSFont.Weight?, ink: NSColor? }

    /// The letters of a heading of this size, or of a title.
    func letters(_ size: CGFloat, title: Bool = false) -> NSFont { title ? (self.title.face ?? face).font(size, self.title.weight ?? headed) : face.font(size, headed) }
    /// How large a heading of this level is in text of this size.
    func heading(_ level: Int, _ size: CGFloat) -> CGFloat { headings[min(level, headings.count) - 1] * size / ChatMeasure.size }

    /// A title is otherwise than the heading under it.
    var titled: Bool { title.face != nil || title.weight != nil || title.ink != nil || headings.count > 1 && headings[0] != headings[1] }
    /// Its headings have serifs.
    var serif: Bool { face == .serif }
    /// Its headings have a bar.
    var barred: Bool { if case .bar = sign { true } else { false } }
    enum Sign: Sendable {
        /// A bar at its left, in the margin.
        case bar(NSColor)
        /// A rule under it, as wide as the column.
        case rule(NSColor)
    }
    /// A table: its words, those of its header, what is set apart in both, and the line under the header, where it isn't the usual one.
    struct Cells: Sendable {
        var words: NSColor = .labelColor, head: NSColor = ChatInk.secondaryColor
        var line = Line.standard
        var under: NSColor? = nil
        var back = ChatInk.secondaryColor
        /// The same for words that stand back, in one ink.
        var quiet: Cells { Cells(words: back, head: back, line: line.quiet, back: back) }
    }

    /// What is set apart within a line.
    struct Line: Sendable {
        /// The letters of the words, and how heavy they are.
        var face = ChatFace.system, weight = NSFont.Weight.regular
        /// Bold words: their weight, or the font's own bold, their ink, or that of the words around them, and what they stand on.
        var strong: NSFont.Weight?
        /// The weight whose width they keep, where another style has one: so a line breaks in both at the same word.
        var wide: NSFont.Weight? = nil
        var title: NSColor?
        var marker: Ground? = nil
        var code: Code
        /// The page's own colour, for the tick in a task's box.
        var page = NSColor.textBackgroundColor
        var link = Link(ink: .linkColor, line: ChatLook.soft(.linkColor))

        /// In a table's cells in Plain, and wherever no style is.
        static let standard = Line(code: Code(size: 0.92, weight: .regular, ground: Ground(edge: 3, over: 0.5, radius: 4, colour: ChatColumn.wellColor)))
        /// For running text of this size.
        func at(_ size: CGFloat) -> Line {
            var line = self
            if let edge = code.ground?.edge { line.code.ground?.edge = ChatMeasure.at(size, edge) }
            if let edge = marker?.edge { line.marker?.edge = ChatMeasure.at(size, edge) }
            return line
        }
        /// The same in one ink, for words that stand back, such as thinking.
        var quiet: Line {
            var line = self
            (line.title, line.marker, line.code.ink) = (nil, nil, nil)
            return line
        }
    }
    struct Code: Sendable {
        /// Its size, of the text's around it.
        var size: CGFloat
        var weight: NSFont.Weight
        /// Its ink, or that of the words around it.
        var ink: NSColor?
        var ground: Ground?
        var face = ChatFace.mono
    }
    /// A link: its ink, and the line under it. By its colour alone a link stands off the words by 2.2:1 in dark and 2.8:1 in light, where 3:1
    /// is asked of one that has nothing else.
    struct Link: Sendable {
        /// Its ink, or that of the words around it.
        var ink: NSColor?
        var line: NSColor
        var thick: CGFloat = 1
    }
    /// What inline code and bold words stand on: how far it reaches past the letters beside them, and over and under them. It is drawn,
    /// and widens nothing: only code has room for its edges.
    struct Ground: Sendable {
        var edge: CGFloat, over: CGFloat, radius: CGFloat
        var colour: NSColor?
        /// A thin line around it.
        var frame: NSColor? = nil
        /// How much less it reaches past the last letter than past the first.
        var less: CGFloat = 0
    }

    /// What is said is a hair softer than bold words and headings, which stand out by that. With Increase Contrast all of it is as
    /// strong as the system's text.
    private static let soft = ChatColumn.shade(NSColor(white: 0, alpha: 0.84), NSColor(white: 1, alpha: 0.87), contrast: (.black, .white))
    private static let full = ChatColumn.shade(NSColor(srgbRed: 0x0C / 255, green: 0x0C / 255, blue: 0x0D / 255, alpha: 1), .white, contrast: (.black, .white))
    /// Violet and green, as the terminal's: 7:1 and 5.9:1 on a light page, 7.7:1 and 8.6:1 on a dark one.
    private static let violet = ChatColumn.shade(NSColor(srgbRed: 0x62 / 255, green: 0x36 / 255, blue: 0xC9 / 255, alpha: 1), NSColor(srgbRed: 0xB8 / 255, green: 0xA1 / 255, blue: 1, alpha: 1),
                                                 contrast: (NSColor(srgbRed: 0.27, green: 0.1, blue: 0.62, alpha: 1), NSColor(srgbRed: 0.84, green: 0.78, blue: 1, alpha: 1)))
    private static let green = ChatColumn.shade(NSColor(srgbRed: 0x1A / 255, green: 0x74 / 255, blue: 0x31 / 255, alpha: 1), NSColor(srgbRed: 0x5F / 255, green: 0xD3 / 255, blue: 0x7A / 255, alpha: 1),
                                                contrast: (NSColor(srgbRed: 0.04, green: 0.33, blue: 0.12, alpha: 1), NSColor(srgbRed: 0.6, green: 0.94, blue: 0.68, alpha: 1)))
    /// A line in this ink that stands back from the letters over it. With Increase Contrast it is as strong as they are.
    static func soft(_ ink: NSColor) -> NSColor {
        func shade(_ alpha: CGFloat) -> NSColor {
            NSColor(name: nil) { appearance in
                var found = ink
                appearance.performAsCurrentDrawingAppearance { found = ink.usingColorSpace(.sRGB) ?? ink }
                return found.withAlphaComponent(found.alphaComponent * alpha)
            }
        }
        let (some, all) = (shade(0.55), shade(1))
        return ChatColumn.shade(some, some, contrast: (all, all))
    }
    private static let well = ChatColumn.shade(NSColor(white: 0, alpha: 0.05), NSColor(white: 1, alpha: 0.075), contrast: (NSColor(white: 0, alpha: 0.055), NSColor(white: 1, alpha: 0.09)))

    static let plain = ChatLook(headings: [16.5, 16.5, 15.5, 14.5], headed: .semibold, words: soft, heading: full, mark: ChatInk.secondaryColor,
                                line: Line(strong: .semibold, title: full, code: Code(size: 0.9, weight: .regular, ground: Ground(edge: 4, over: 2, radius: 5, colour: well))))
    static let colour = ChatLook(headings: [15, 15, 15, 14], headed: .bold, words: soft, heading: violet, mark: violet,
                                 line: Line(strong: .semibold, title: full, code: Code(size: 0.92, weight: .medium, ink: green)),
                                 // Code in a cell is as in the text around the table.
                                 cells: Cells(line: Line(code: Code(size: 0.92, weight: .medium, ink: green))))

    /// The ground behind bold words, on which they have 11:1 in dark and 15:1 in light, and the violet of the bar and of a link's line.
    private static let lilac = ChatColumn.shade(NSColor(srgbRed: 0xEA / 255, green: 0xE3 / 255, blue: 0xFC / 255, alpha: 1), NSColor(srgbRed: 0x3D / 255, green: 0x34 / 255, blue: 0x5C / 255, alpha: 1))
    private static let accent = ChatColumn.shade(NSColor(srgbRed: 0x7A / 255, green: 0x4F / 255, blue: 0xE0 / 255, alpha: 1), NSColor(srgbRed: 0xA7 / 255, green: 0x8B / 255, blue: 0xFA / 255, alpha: 1),
                                                 contrast: (NSColor(srgbRed: 0.27, green: 0.1, blue: 0.62, alpha: 1), NSColor(srgbRed: 0.84, green: 0.78, blue: 1, alpha: 1)))
    private static let highlight = Ground(edge: 3, over: 1, radius: 4, colour: lilac, less: 1), violetLine = Link(ink: nil, line: accent, thick: 1.5)
    static let marker = {
        var look = plain
        (look.mark, look.sign, look.line.marker, look.line.link) = (violet, .bar(accent), highlight, violetLine)
        (look.cells.line.marker, look.cells.line.link) = (highlight, violetLine)
        return look
    }()

    /// Ink's words: 9.2:1 in dark and 8.5:1 in light, a step quieter than what is bold, which has all there is.
    private static let back = ChatColumn.shade(NSColor(white: 0, alpha: 0.7), NSColor(white: 1, alpha: 0.72), contrast: (.black, .white))
    private static let whole = ChatColumn.shade(.black, .white)
    private static let rule = ChatColumn.shade(NSColor(white: 0, alpha: 0.85), NSColor(white: 1, alpha: 0.85), contrast: (.black, .white))
    private static let framed = ChatColumn.shade(NSColor(white: 0, alpha: 0.45), NSColor(white: 1, alpha: 0.45), contrast: (NSColor(white: 0, alpha: 0.75), NSColor(white: 1, alpha: 0.8)))
    private static let inkLine = Link(ink: whole, line: ChatColumn.shade(NSColor(white: 0, alpha: 0.55), NSColor(white: 1, alpha: 0.6), contrast: (.black, .white)), thick: 1.5)
    static let ink = ChatLook(headings: plain.headings, headed: .bold, fitted: true, words: back, heading: whole, mark: whole,
                              line: Line(strong: .bold, wide: .semibold, title: whole, code: Code(size: 0.9, weight: .regular, ink: whole, ground: Ground(edge: 4, over: 2, radius: 5, frame: framed)), link: inkLine),
                              sign: .rule(rule),
                              cells: Cells(words: back, head: whole, line: Line(title: whole, code: Code(size: 0.92, weight: .regular, ink: whole, ground: Ground(edge: 3, over: 0.5, radius: 4, frame: framed)), link: inkLine), under: rule),
                              frame: framed)

    /// Paper's inks: brown on its light page and cream on its dark one, all over 5:1 there.
    private static func brown(_ light: UInt32, _ dark: UInt32, _ contrast: (UInt32, UInt32)) -> NSColor {
        ChatColumn.shade(ChatInks.shade(light), ChatInks.shade(dark), contrast: (ChatInks.shade(contrast.0), ChatInks.shade(contrast.1)))
    }
    static let paper = {
        let words = brown(0x3B3128, 0xDCD1BF, (0x000000, 0xFFFFFF)), full = brown(0x1F1812, 0xF7ECDA, (0x000000, 0xFFFFFF)), quiet = brown(0x6A5C4B, 0xAA9D8A, (0x40372C, 0xD6CAB8))
        let code = brown(0x7D3C14, 0xF0B585, (0x59280A, 0xFFD7B5)), blue = brown(0x1D5C8F, 0x8DBDE8, (0x0E3E66, 0xBADBF7)), link = Link(ink: blue, line: soft(blue))
        return ChatLook(headings: plain.headings, headed: .semibold, fitted: true, face: .serif, words: words, heading: full, mark: brown(0x8A5A2B, 0xD0A070, (0x593613, 0xEBCDAA)),
                        line: Line(strong: .semibold, title: full, code: Code(size: 0.9, weight: .regular, ink: code, ground: Ground(edge: 4, over: 2, radius: 5, colour: ChatPaper.code)), page: ChatPaper.page, link: link),
                        cells: Cells(words: words, head: quiet, line: Line(title: full, code: Code(size: 0.92, weight: .regular, ink: code, ground: Ground(edge: 3, over: 0.5, radius: 4, colour: ChatPaper.code)), page: ChatPaper.page, link: link), back: quiet),
                        back: quiet)
    }()
}
