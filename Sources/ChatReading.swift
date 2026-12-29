import SwiftUI
import AppKit

// The two styles of the model's words, chosen in Settings › Chats › Reading, and all that they are made of: the room and the
// indents, which are the same in both, and the inks and letters, which are not. ChatProse.swift sets the words by them.

/// How the model's words are set in the Chat view.
enum ChatReading: String, CaseIterable, Sendable {
    /// One ink, bold and headings in full, and code on a soft ground.
    case plain
    /// Headings, marks and code in colours, as in a terminal.
    case colour

    var look: ChatLook { self == .plain ? .plain : .colour }
}

/// The room between the words and the indents of lists, for text of 14 points: all of it goes with the text's size (`at`).
/// Both styles stand on these, so that nothing moves as one is chosen for the other.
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
    /// What is said, a heading, and the marks of lists.
    var words: NSColor, heading: NSColor, mark: NSColor
    var line: Line

    /// What is set apart within a line.
    struct Line: Sendable {
        /// Bold words: their weight, or the font's own bold, and their ink, or that of the words around them.
        var strong: NSFont.Weight?
        var title: NSColor?
        var code: Code
        var link = Link(ink: .linkColor, line: ChatLook.soft(.linkColor))

        /// In a table's cells in Plain, and wherever no style is.
        static let standard = Line(code: Code(size: 0.92, weight: .regular, ground: Ground(edge: 3, over: 0.5, radius: 4, colour: ChatColumn.wellColor)))
        /// In a table's cells in Colour: code as in the text around the table.
        static let coloured = Line(code: ChatLook.colour.line.code)
        /// For running text of this size.
        func at(_ size: CGFloat) -> Line {
            var line = self
            if let edge = code.ground?.edge { line.code.ground?.edge = ChatMeasure.at(size, edge) }
            return line
        }
        /// The same in one ink, for words that stand back, such as thinking.
        var quiet: Line {
            var line = self
            (line.title, line.code.ink) = (nil, nil)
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
    }
    /// A link: its ink, and the line under it. By its colour alone a link stands off the words by 2.2:1 in dark and 2.8:1 in light, where 3:1
    /// is asked of one that has nothing else.
    struct Link: Sendable {
        var ink: NSColor
        var line: NSColor
        var thick: CGFloat = 1
    }
    /// What inline code stands on: how far it reaches past the letters beside them, and over and under them.
    struct Ground: Sendable {
        var edge: CGFloat, over: CGFloat, radius: CGFloat
        var colour: NSColor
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
                                 line: Line(strong: .semibold, title: full, code: Code(size: 0.92, weight: .medium, ink: green)))
}
