import SwiftUI
import AppKit

// The Chat view's shared measures: four corner radii, the ink of quiet text, and how a popover or the composer lifts
// off the page. Every shape of the Chat view takes one of these, so that cards, rows and chips agree.

/// The four corner radii. A shape inside another has the outer radius less the padding between them.
enum ChatRadius {
    /// The composer.
    static let composer: CGFloat = 18
    /// The person's message bubble.
    static let bubble: CGFloat = 18
    /// Cards in the conversation, and popovers and panels over the composer.
    static let card: CGFloat = 12
    /// What is set into a card: wells, insets, code, and pictures and thumbnails.
    static let well: CGFloat = 8
    /// Rows of a list, chips, tags and key caps.
    static let row: CGFloat = 6
}

/// The inks of what is not the model's or the person's own words: one grey, one warning colour, one red, for the whole
/// window. Each reads as text (4.5:1) on the page, a card, a well and a popover, in light and in dark, and on those of Paper as well; the
/// system's secondary label, orange and red do not in light. With Increase Contrast each is stronger.
enum ChatInk {
    /// Quiet text: hints, notes, descriptions and meta lines. Black at 58% in light (about 5.3:1 on white); white at 62%
    /// in dark (about 6:1 on a popover's ground).
    static let secondary = Color(nsColor: secondaryColor)
    static let secondaryColor = ChatColumn.shade(NSColor(white: 0, alpha: 0.58), NSColor(white: 1, alpha: 0.62),
                                                 contrast: (NSColor(white: 0, alpha: 0.75), NSColor(white: 1, alpha: 0.8)))
    /// The words of a warning and the sign beside them: a deep orange in light (5.7:1 on white, where the system's has
    /// 2.2:1), the system's bright one in dark. A bar or a wash, which nobody reads, keeps `Color.orange`.
    static let warning = Color(nsColor: warningColor)
    static let warningColor = ChatColumn.shade(NSColor(srgbRed: 0.64, green: 0.308, blue: 0, alpha: 1), NSColor(srgbRed: 1, green: 0.62, blue: 0.04, alpha: 1),
                                               contrast: (NSColor(srgbRed: 0.52, green: 0.24, blue: 0, alpha: 1), NSColor(srgbRed: 1, green: 0.7, blue: 0.25, alpha: 1)))
    /// The words of what has failed or run out, and the sign beside them.
    static let critical = Color(nsColor: criticalColor)
    static let criticalColor = ChatColumn.shade(NSColor(srgbRed: 0.78, green: 0.125, blue: 0.095, alpha: 1), NSColor(srgbRed: 1, green: 0.43, blue: 0.4, alpha: 1),
                                                contrast: (NSColor(srgbRed: 0.65, green: 0.08, blue: 0.06, alpha: 1), NSColor(srgbRed: 1, green: 0.55, blue: 0.52, alpha: 1)))
    /// Words that say what was chosen otherwise than usual, such as a new worktree: a deeper blue than the system's in light
    /// and a paler one in dark, as its own has 4:1 on either page.
    static let chosen = Color(nsColor: chosenColor)
    static let chosenColor = ChatColumn.shade(NSColor(srgbRed: 0, green: 0.375, blue: 0.85, alpha: 1), NSColor(srgbRed: 0.36, green: 0.66, blue: 1, alpha: 1),
                                              contrast: (NSColor(srgbRed: 0, green: 0.28, blue: 0.68, alpha: 1), NSColor(srgbRed: 0.56, green: 0.78, blue: 1, alpha: 1)))
    /// The numbers beside a diff's lines, which are looked up and not read: 3:1, as a sign.
    static let number = Color(nsColor: numberColor)
    static let numberColor = ChatColumn.shade(NSColor(white: 0, alpha: 0.48), NSColor(white: 1, alpha: 0.45),
                                              contrast: (NSColor(white: 0, alpha: 0.7), NSColor(white: 1, alpha: 0.75)))
}

/// How a popover, a panel or the composer stands off the page: in dark a lighter ground, a light edge and a deeper
/// shadow, which a dark page needs to show it at all; in light the page's white with a thin line and a soft shadow.
enum ChatLift {
    /// The ground: white in light, #2C2C2E in dark (the system's popover grey).
    static let ground = ChatHue(usual: ChatColumn.shade(.white, NSColor(srgbRed: 0x2C / 255, green: 0x2C / 255, blue: 0x2E / 255, alpha: 1)), paper: ChatPaper.lift, own: .lift)
    /// Its edge: the cards' line in light, white at 14% in dark.
    static let edge = ChatColumn.tone(NSColor(white: 0, alpha: 0.11), NSColor(white: 1, alpha: 0.14),
                                      contrast: (NSColor(white: 0, alpha: 0.5), NSColor(white: 1, alpha: 0.55)))
}

private struct ChatLifted: ViewModifier {
    let radius: CGFloat
    /// An edge of the view's own instead of `ChatLift.edge`, as the composer's, which shows where the keys go.
    let edge: Color?
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(ChatLift.ground, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(edge ?? ChatLift.edge, lineWidth: scheme == .dark ? 0.5 : 1))
            .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.12), radius: scheme == .dark ? 20 : 14, y: scheme == .dark ? 8 : 4)
    }
}

extension View {
    /// Lifts the view off the page as a popover is (`ChatLift`), in a shape of `radius`.
    func chatLifted(radius: CGFloat = ChatRadius.card, edge: Color? = nil) -> some View {
        modifier(ChatLifted(radius: radius, edge: edge))
    }
}

/// The sizes of the Chat view's text, in one place: what is said, what was done, and figures and hints. Steps and hints
/// are smaller than the words, so that the eye finds the answer between them. The conversation and the composer grow and
/// shrink together, with the terminal's text: ⌘+, ⌘− and ⌘0, and the size in Settings, are of both views of a chat.
struct ChatType: Equatable, Sendable {
    /// The size of what is said: the model's words, the person's bubbles, and the composer's field, which becomes one.
    var words: CGFloat = 14
    /// What the model's words and the page are made of: the style, or the person's own theme.
    var theme = ChatTheme.plain
    var reading: ChatReading {
        get { theme.reading }
        set { theme = .ready(newValue) }
    }
    var look: ChatLook { theme.look }
    /// The size of the model's words, which a theme may have larger or smaller than what is around them. In half points.
    var said: CGFloat { theme.words == 1 ? words : (words * theme.words * 2).rounded() / 2 }
    /// A step, a card's text, a message that waits.
    var step: CGFloat { max(10, words - 2) }
    /// A command, an address, a path, and whatever else of code the app itself says or asks with. Never a theme's: what an agent asks for has to be
    /// read, in every view, also in one that is still to be written.
    var code: CGFloat { max(10, words - 2) }
    /// Blocks of code in a reply, and a step's diff and output, as a theme has them. Only the views of these ask for it (`blockFont` too), and in a
    /// card that asks it is the app's own (`ChatTheme.asked`).
    var block: CGFloat { theme.blocks == 1 ? code : max(7, (code * theme.blocks * 2).rounded() / 2) }
    /// Figures, times and hints.
    var meta: CGFloat { max(9, words - 3) }

    static let standard = ChatType()
    /// A line in a table's cell is this many times its size. The model's words have their own (`ChatMeasure`).
    static let leading: CGFloat = 1.45

    init(words: CGFloat = 14, theme: ChatTheme = .plain) { (self.words, self.theme) = (words, theme) }
    init(words: CGFloat = 14, reading: ChatReading) { self.init(words: words, theme: .ready(reading)) }

    /// The sizes that go with a terminal's text of `points`: the standard ones with the terminal's standard size, and a
    /// point more or less for each of the terminal's.
    static func beside(terminal points: Int, theme: ChatTheme = .plain) -> ChatType {
        ChatType(words: standard.words + CGFloat(TerminalFont.clamped(points) - TerminalFont.standard), theme: theme)
    }
    static func beside(terminal points: Int, reading: ChatReading, own: ChatInks = .standard) -> ChatType { beside(terminal: points, theme: .of(reading, own: .own(own))) }
}

extension ChatType {
    var wordsFont: Font { .system(size: words) }
    /// A card's own words, a step under what is said: its question and its buttons.
    var cardFont: Font { .system(size: words - 1) }
    var stepFont: Font { .system(size: step) }
    var codeFont: Font { .system(size: code, design: .monospaced) }
    /// Commands in a line, and the change that a card asks about: half a point smaller than code in a reply.
    var outputFont: Font { .system(size: code - 0.5, design: .monospaced) }
    /// Output and diffs, of which there is much: as small, and in a theme's letters.
    var blockFont: Font { theme.syntax.face == .mono ? .system(size: block - 0.5, design: .monospaced) : Font(theme.syntax.face.font(block - 0.5)) }
    var metaFont: Font { .system(size: meta) }
}

extension EnvironmentValues {
    /// The sizes the Chat view is drawn at (`ChatType.beside`).
    @Entry var chatType = ChatType.standard
}
