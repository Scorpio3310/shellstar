import AppKit

// The names of a theme's file: what each is, how far it goes, and what it is in the style the theme stands on. The file that Settings writes, what it says
// of a mistake (ThemeFile.swift), docs/theme.schema.json and the checks all go by this one list.

/// A name of the file, as `group.name`.
enum ChatThemePart: String, CaseIterable, Sendable {
    case wordsFont = "fonts.words", titleFont = "fonts.title", headingsFont = "fonts.headings", codeFont = "fonts.code"

    case wordsSize = "sizes.words", titleSize = "sizes.title", headingSizes = "sizes.headings", codeSize = "sizes.code", blockSize = "sizes.codeBlocks"

    case wordsWeight = "weights.words", titleWeight = "weights.title", headingsWeight = "weights.headings", boldWeight = "weights.bold", codeWeight = "weights.code"

    case line = "spacing.line", paragraph = "spacing.paragraph", beforeHeading = "spacing.beforeHeading", afterHeading = "spacing.afterHeading"
    case listItem = "spacing.listItem", nestedItem = "spacing.nestedItem", listIndent = "spacing.listIndent", quoteIndent = "spacing.quoteIndent"
    case columnWidth = "spacing.columnWidth"

    case page = "colours.page", card = "colours.card", bubble = "colours.bubble", output = "colours.output", edges = "colours.line"
    case words = "colours.words", bold = "colours.bold", boldGround = "colours.boldGround"
    case title = "colours.title", headings = "colours.headings", headingSignColour = "colours.headingSign", marks = "colours.marks", quote = "colours.quote"
    case code = "colours.code", codeGround = "colours.codeGround", codeFrame = "colours.codeFrame"
    case link = "colours.link", linkLine = "colours.linkLine"

    case plainCode = "syntax.plain", keyword = "syntax.keyword", type = "syntax.type", call = "syntax.call", string = "syntax.string", number = "syntax.number"
    case comment = "syntax.comment", attribute = "syntax.attribute", tag = "syntax.tag", key = "syntax.key"
    case added = "syntax.added", removed = "syntax.removed", hunk = "syntax.hunk"

    /// The one that stands in no group.
    case headingSign

    enum Kind: Equatable, Sendable {
        case font, weight, sign
        /// Between two limits; a whole number, or one with two decimals.
        case number(ClosedRange<Double>, whole: Bool)
        /// One for each level of heading, the last for all after it.
        case numbers(ClosedRange<Double>, most: Int)
        /// `none`: it can be left out altogether.
        case colour(none: Bool)
    }

    static let groups = ["fonts", "sizes", "weights", "spacing", "colours", "syntax"]
    var group: String? { rawValue.firstIndex(of: ".").map { String(rawValue[..<$0]) } }
    var name: String { rawValue.firstIndex(of: ".").map { String(rawValue[rawValue.index(after: $0)...]) } ?? rawValue }
    static func named(_ name: String, in group: String?) -> ChatThemePart? { ChatThemePart(rawValue: (group.map { $0 + "." } ?? "") + name) }

    /// What the app's own words stand on.
    var isGround: Bool { [.page, .card, .bubble, .output, .edges].contains(self) }
    var isColour: Bool { if case .colour = kind { true } else { false } }
    /// What it goes with where a file doesn't say it: a title with the headings, a link's line with the link, and every colour with the page. Said, it stays
    /// as it is said when those change.
    var follows: [ChatThemePart] {
        switch self {
        case .page: []
        case .titleFont: [.headingsFont]
        case .titleSize: [.headingSizes]
        case .titleWeight: [.headingsWeight]
        case .title: [.headings, .page]
        case .headingSignColour: [.headings, .headingSign, .page]
        case .linkLine: [.link, .page]
        default: isColour ? [.page] : []
        }
    }
    /// An ink of the words, read on the page.
    var isInk: Bool { [.words, .bold, .title, .headings, .marks, .quote, .code, .link].contains(self) }

    var kind: Kind {
        switch self {
        case .wordsFont, .titleFont, .headingsFont, .codeFont: .font
        case .wordsWeight, .titleWeight, .headingsWeight, .boldWeight, .codeWeight: .weight
        case .headingSign: .sign
        case .wordsSize: .number(0.7 ... 1.6, whole: false)
        case .titleSize: .number(0.8 ... 3, whole: false)
        case .headingSizes: .numbers(0.8 ... 2.5, most: 5)
        case .codeSize: .number(0.7 ... 1.2, whole: false)
        case .blockSize: .number(0.7 ... 1.5, whole: false)
        case .line: .number(18 ... 40, whole: true)
        case .paragraph: .number(0 ... 60, whole: true)
        case .beforeHeading: .number(0 ... 80, whole: true)
        case .afterHeading, .listItem, .nestedItem: .number(0 ... 40, whole: true)
        case .listIndent: .number(12 ... 40, whole: true)
        case .quoteIndent: .number(8 ... 40, whole: true)
        case .columnWidth: .number(480 ... 1600, whole: true)
        case .boldGround, .codeGround, .codeFrame, .linkLine: .colour(none: true)
        default: .colour(none: false)
        }
    }
    /// What it is, for an editor's completions and for the guide.
    var says: String {
        switch self {
        case .wordsFont: "The letters of the model's words"
        case .titleFont: "The letters of a title, which is a heading of the first level"
        case .headingsFont: "The letters of the other headings"
        case .codeFont: "The letters of code: in the words, in blocks, in diffs and output"
        case .wordsSize: "The model's words, so many times Text Size"
        case .titleSize: "A title, so many times the words"
        case .headingSizes: "The other headings, so many times the words: one number for each level from the second on, and the last for all after it"
        case .codeSize: "Code in the words, so many times the words around it"
        case .blockSize: "Blocks of code, diffs and output, so many times their usual size"
        case .wordsWeight: "How heavy the words are"
        case .titleWeight: "How heavy a title is"
        case .headingsWeight: "How heavy the other headings are"
        case .boldWeight: "How heavy bold words are"
        case .codeWeight: "How heavy code in the words is"
        case .line: "From one line to the next, in points for text of 14 points, as all of these"
        case .paragraph: "Between two paragraphs"
        case .beforeHeading: "Over a heading"
        case .afterHeading: "Under a heading"
        case .listItem: "Between two items of a list"
        case .nestedItem: "Between two items of a list in another"
        case .listIndent: "How far the words of an item stand in"
        case .quoteIndent: "How far quoted words stand in"
        case .columnWidth: "How wide the chat's column is at most, in points of the screen"
        case .page: "The page. Light for light windows and dark for dark ones"
        case .card: "Cards on the page, and the field you write in"
        case .bubble: "Behind your own messages"
        case .output: "Behind blocks of code, diffs and output"
        case .edges: "Lines around cards and in tables"
        case .words: "The model's words"
        case .bold: "Bold words"
        case .boldGround: "Behind bold words that begin a line"
        case .title: "A title"
        case .headings: "The other headings"
        case .headingSign: "What a heading has besides its letters: a bar at its left, or a rule under it"
        case .headingSignColour: "That bar or rule"
        case .marks: "The bullets, numbers and boxes of lists"
        case .quote: "Words that stand back: quotes, thinking and the headers of tables"
        case .code: "Code in the words"
        case .codeGround: "Behind code in the words"
        case .codeFrame: "The line around code"
        case .link: "Links"
        case .linkLine: "The line under a link"
        case .plainCode: "Blocks of code: all that has no colour of its own"
        case .keyword: "Keywords"
        case .type: "Types"
        case .call: "Calls"
        case .string: "Strings"
        case .number: "Numbers"
        case .comment: "Comments"
        case .attribute: "Attributes"
        case .tag: "Tags of HTML"
        case .key: "Keys of JSON and the like"
        case .added: "Added lines of a block that shows a diff"
        case .removed: "Removed lines there"
        case .hunk: "The line there that says which lines follow"
        }
    }
}

extension ChatSyntax.Kind {
    /// Its name in a theme.
    var named: ChatThemePart {
        switch self {
        case .keyword: .keyword
        case .type: .type
        case .call: .call
        case .string: .string
        case .number: .number
        case .comment: .comment
        case .attribute: .attribute
        case .tag: .tag
        case .key: .key
        case .added: .added
        case .removed: .removed
        case .hunk: .hunk
        }
    }
}

extension ChatTheme {
    /// What a name has here, as a file says it: colours without transparency on their page, and numbers with two decimals.
    func written(_ part: ChatThemePart) -> ChatThemeValues.Value {
        func number(_ value: CGFloat) -> ChatThemeValues.Value { .number((Double(value) * 100).rounded() / 100) }
        func flat(_ colour: NSColor?) -> ChatThemeValues.Value { colour.map { .pair(Self.flat($0, over: page)) } ?? .none }
        func syntax(_ kind: ChatSyntax.Kind) -> ChatThemeValues.Value { flat(self.syntax.inks[kind]) }
        return switch part {
        case .wordsFont: .face(look.line.face)
        case .titleFont: .face(look.title.face ?? look.face)
        case .headingsFont: .face(look.face)
        case .codeFont: .face(look.line.code.face)
        case .wordsSize: number(words)
        case .titleSize: number(look.headings[0] / ChatMeasure.size)
        case .headingSizes: .numbers((look.headings.count > 1 ? Array(look.headings.dropFirst()) : look.headings).map { (Double($0 / ChatMeasure.size) * 100).rounded() / 100 })
        case .codeSize: number(look.line.code.size)
        case .blockSize: number(blocks)
        case .wordsWeight: .weight(ChatWeight(look.line.weight))
        case .titleWeight: .weight(ChatWeight(look.title.weight ?? look.headed))
        case .headingsWeight: .weight(ChatWeight(look.headed))
        case .boldWeight: .weight(ChatWeight(look.line.strong ?? .bold))
        case .codeWeight: .weight(ChatWeight(look.line.code.weight))
        case .line: number(measure.line)
        case .paragraph: number(measure.paragraph)
        case .beforeHeading: number(measure.before)
        case .afterHeading: number(measure.after)
        case .listItem: number(measure.item)
        case .nestedItem: number(measure.nested)
        case .listIndent: number(measure.bullet)
        case .quoteIndent: number(measure.quote)
        case .columnWidth: number(column)
        case .page: .pair(page)
        case .card: flat(ChatColumn.card.on(self))
        case .bubble: flat(ChatColumn.bubble.on(self))
        case .output: flat(ChatColumn.inset.on(self))
        case .edges: flat(ChatColumn.line.on(self))
        case .words: flat(look.words)
        case .bold: flat(look.line.title ?? look.words)
        case .boldGround: flat(look.line.marker?.colour)
        case .title: flat(look.title.ink ?? look.heading)
        case .headings: flat(look.heading)
        case .headingSign: .sign(look.signed.kind)
        case .headingSignColour: flat(look.signed.colour ?? look.heading)
        case .marks: flat(look.mark)
        case .quote: flat(look.back)
        case .code: flat(look.line.code.ink ?? look.words)
        case .codeGround: flat(look.line.code.ground?.colour)
        case .codeFrame: flat(look.line.code.ground?.frame)
        case .link: flat(look.line.link.ink ?? look.words)
        case .linkLine: look.line.link.line == .clear ? .none : flat(look.line.link.line)
        case .plainCode: flat(self.syntax.plain)
        case .keyword: syntax(.keyword)
        case .type: syntax(.type)
        case .call: syntax(.call)
        case .string: syntax(.string)
        case .number: syntax(.number)
        case .comment: syntax(.comment)
        case .attribute: syntax(.attribute)
        case .tag: syntax(.tag)
        case .key: syntax(.key)
        case .added: syntax(.added)
        case .removed: syntax(.removed)
        case .hunk: syntax(.hunk)
        }
    }
}
