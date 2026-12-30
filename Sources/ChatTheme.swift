import AppKit
import SwiftUI
import Synchronization

// What a chat's words and its page are made of, as one value that `ChatType` carries to every view: a ready style as it is, or one with what a theme
// of one's own changes in it. ChatThemeParts.swift has the names of a theme's file, ThemeFile.swift reads and writes it, and PickerState+Themes.swift
// says which one is chosen. A theme has the words and their page. All else is the app's, above all the cards that ask something (`asked`).

/// Letters as a theme names them: one of the Mac's own four kinds, or a family that is installed.
enum ChatFace: Hashable, Sendable {
    case system, serif, rounded, mono
    case family(String)

    static let own: [(name: String, face: ChatFace)] = [("system", .system), ("serif", .serif), ("rounded", .rounded), ("mono", .mono)]
    var name: String {
        if case .family(let name) = self { return name }
        return Self.own.first { $0.face == self }?.name ?? "system"
    }
    /// The one of this name, a family's by the name it is installed under. Nil where there is none.
    init?(_ name: String) {
        if let own = Self.own.first(where: { $0.name == name.lowercased() }) { self = own.face; return }
        let families = CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []
        guard let found = families.first(where: { $0 == name }) ?? families.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        self = .family(found)
    }

    func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        func designed(_ design: NSFontDescriptor.SystemDesign) -> NSFont {
            let font = NSFont.systemFont(ofSize: size, weight: weight)
            return font.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? font
        }
        return switch self {
        case .system: weight == .regular ? .systemFont(ofSize: size) : .systemFont(ofSize: size, weight: weight)
        case .mono: .monospacedSystemFont(ofSize: size, weight: weight)
        case .serif: designed(.serif)
        case .rounded: designed(.rounded)
        case .family(let name): Self.installed(name, size, weight)
        }
    }
    /// With figures that are all as wide, for the numbers of a list and a column of figures.
    func figures(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        guard self != .system else { return .monospacedDigitSystemFont(ofSize: size, weight: weight) }
        let font = font(size, weight), even = [NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]
        return NSFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [even]]), size: size) ?? font
    }

    /// Whether one can write with it. In a font of signs, such as Webdings, every letter is a picture, and in some there is nothing to see at all.
    var lettered: Bool {
        guard case .family(let name) = self else { return true }
        let font = Self.installed(name, 14, .regular) as CTFont
        // The class that a font gives itself is in the last four bits: 12 is for signs.
        guard CTFontGetSymbolicTraits(font).rawValue >> 28 != 12, !Self.symbols(font) else { return false }
        let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ".utf16)
        var glyphs = [CGGlyph](repeating: 0, count: letters.count)
        CTFontGetGlyphsForCharacters(font, letters, &glyphs, letters.count)
        let own = glyphs.filter { $0 != 0 }
        // One for another script has letters of that, as those for Arabic and Hebrew, and these come from the system's.
        guard !own.isEmpty else { return !(CTFontCopyCharacterSet(font) as NSCharacterSet as CharacterSet).isDisjoint(with: .letters) }
        // Capitals may stand for the small ones, but not one shape for all, and each is to be seen.
        return Set(own).count * 2 >= own.count && own.allSatisfy { glyph in
            var glyph = glyph
            return !CTFontGetBoundingRectsForGlyphs(font, .default, &glyph, nil, 1).isEmpty
        }
    }
    /// Whether the font says of itself that its places are signs' and not letters': a table for symbols among those of its characters.
    private static func symbols(_ font: CTFont) -> Bool {
        guard let table = CTFontCopyTable(font, CTFontTableTag(kCTFontTableCmap), []) as Data?, table.count >= 4 else { return false }
        func number(_ at: Int) -> Int { at + 1 < table.count ? Int(table[table.startIndex + at]) << 8 | Int(table[table.startIndex + at + 1]) : -1 }
        return (0 ..< max(0, min(number(2), 64))).contains { number(4 + $0 * 8) == 3 && number(6 + $0 * 8) == 0 }
    }

    /// The upright letters of a family whose weight is the nearest. A reply that comes asks for them at every word.
    private static func installed(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let key = "\(name) \(size) \(weight.rawValue)" as NSString
        if let known = fonts.object(forKey: key) { return known }
        let family = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: name] as CFDictionary)
        let all = CTFontDescriptorCreateMatchingFontDescriptors(family, NSSet(object: kCTFontFamilyNameAttribute) as CFSet) as? [CTFontDescriptor] ?? []
        func off(_ one: CTFontDescriptor) -> Double {
            let traits = CTFontDescriptorCopyAttribute(one, kCTFontTraitsAttribute) as? [CFString: Any] ?? [:]
            let own = (traits[kCTFontWeightTrait] as? NSNumber)?.doubleValue ?? 0, wide = (traits[kCTFontWidthTrait] as? NSNumber)?.doubleValue ?? 0, slant = (traits[kCTFontSlantTrait] as? NSNumber)?.doubleValue ?? 0
            // Between two that are as near the heavier one for bold words, and the lighter one for the others.
            return abs(own - weight.rawValue) + (slant == 0 ? 0 : 10) + abs(wide) * 5 + ((own > weight.rawValue) == (weight.rawValue > 0) ? 0 : 0.001)
        }
        let font = all.min { off($0) < off($1) }.map { CTFontCreateWithFontDescriptor($0, size, nil) as NSFont } ?? .systemFont(ofSize: size, weight: weight)
        fonts.setObject(font, forKey: key)
        return font
    }
    /// NSCache takes care of threads itself.
    nonisolated(unsafe) private static let fonts = NSCache<NSString, NSFont>()
}

/// A weight as a theme names it.
enum ChatWeight: String, CaseIterable, Sendable {
    case light, regular, medium, semibold, bold, heavy

    var weight: NSFont.Weight {
        switch self {
        case .light: .light
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        }
    }
    init(_ weight: NSFont.Weight) { self = Self.allCases.first { $0.weight == weight } ?? .regular }
}

/// What a heading has besides its letters, as a theme names it.
enum ChatSignKind: String, CaseIterable, Sendable { case none, bar, rule }

/// The grounds and the line on a chat's page that a theme may have its own of (see `ChatHue`).
enum ChatGround: CaseIterable, Sendable { case page, card, lift, line, inset, bubble }

/// What a theme says: the ready style it stands on, and what is otherwise than there.
struct ChatThemeValues: Hashable, Sendable {
    enum Value: Hashable, Sendable {
        case face(ChatFace), weight(ChatWeight), sign(ChatSignKind), number(Double), numbers([Double]), pair(ChatInks.Pair)
        /// No ground, no frame, no line.
        case none
    }
    var base = ChatReading.colour
    var given: [ChatThemePart: Value] = [:]

    init(base: ChatReading = .colour, given: [ChatThemePart: Value] = [:]) { (self.base, self.given) = (base, given) }
    /// Colour with these four colours: Your Own without a file.
    init(_ inks: ChatInks) { self.init(given: Dictionary(uniqueKeysWithValues: ChatInks.Part.allCases.map { ($0.named, .pair(inks[$0])) })) }

    /// The same with other colours for some of the four.
    func with(_ inks: ChatInks, where was: ChatInks) -> ChatThemeValues {
        var next = self
        for part in ChatInks.Part.allCases where inks[part] != was[part] { next.given[part.named] = .pair(inks[part]) }
        return next
    }
}

final class ChatTheme: Sendable, Equatable {
    let reading: ChatReading
    /// The ready style it is, or stands on.
    let base: ChatReading
    let values: ChatThemeValues
    let look: ChatLook
    let measure: ChatMeasure
    /// So many times the usual size are the model's words, and blocks of code with output and diffs.
    let words: CGFloat, blocks: CGFloat
    /// How wide the reading column is at most.
    let column: CGFloat
    /// The grounds that aren't the ready style's.
    let grounds: [ChatGround: NSColor]
    /// The colours and the letters of blocks of code.
    let syntax: ChatSyntax.Table
    /// The page for light windows and for dark ones, on which its inks are read.
    let page: ChatInks.Pair
    /// The four that have rows of their own in Settings.
    let inks: ChatInks
    /// The grounds that would hide the app's own words, and in which windows: the nearest that doesn't stands in for each.
    let mended: [(part: ChatThemePart, dark: Bool)]

    static func == (one: ChatTheme, other: ChatTheme) -> Bool { one === other || one.reading == other.reading && one.values == other.values }

    /// Whether the words and code take as much room as with this one, but for a line that breaks elsewhere.
    func stands(as other: ChatTheme) -> Bool {
        self === other || measure == other.measure && words == other.words && blocks == other.blocks && column == other.column && !look.grown && !other.look.grown
    }

    // MARK: The ready ones

    static let plain = ChatTheme(.plain), colour = ChatTheme(.colour), marker = ChatTheme(.marker), ink = ChatTheme(.ink), paper = ChatTheme(.paper)
    /// Your Own as it is at first.
    static let standard = own(ChatInks.standard)

    static func ready(_ reading: ChatReading) -> ChatTheme {
        switch reading {
        case .plain: plain
        case .colour: colour
        case .marker: marker
        case .ink: ink
        case .paper: paper
        case .own: standard
        }
    }
    /// The one that a chat has whose style is this, with this theme for Your Own.
    static func of(_ reading: ChatReading, own: ChatTheme) -> ChatTheme { reading == .own ? own : ready(reading) }

    private init(_ reading: ChatReading) {
        (self.reading, base, values) = (reading, reading, ChatThemeValues(base: reading))
        let look: ChatLook = switch reading {
        case .marker: .marker
        case .ink: .ink
        case .paper: .paper
        case .colour, .own: .colour
        case .plain: .plain
        }
        (self.look, measure, words, blocks, column, grounds, mended) = (look, .standard, 1, 1, ChatColumn.width, [:], [])
        syntax = reading == .paper ? .paper : .usual
        page = Self.flat(ChatColumn.page.on(reading), over: ChatInks.page)
        inks = Self.inks(look, page)
    }

    /// For a card that asks something. A theme may be somebody else's, and what an agent asks for has to be read: so its words, its code and its sizes are
    /// the app's own there, on a page that is always light or dark enough for them (`Grounds`).
    var asked: ChatTheme {
        guard reading == .own else { return self }
        return Self.own(ChatThemeValues(base: base == .paper && values.given[.page] == nil ? .paper : .plain, given: values.given.filter { $0.key.isGround }))
    }

    // MARK: One's own

    static func own(_ inks: ChatInks) -> ChatTheme { own(ChatThemeValues(inks)) }
    /// Always the same for the same values: text that has its inks stays as it is laid out.
    static func own(_ values: ChatThemeValues) -> ChatTheme {
        // Asked for here and not in the lock.
        let base = ready(values.base == .own ? .colour : values.base)
        return made.withLock { made in
            if let known = made.now[values] { return known }
            let theme = made.before[values] ?? ChatTheme(values, on: base)
            // The picker goes through many. Those that are still asked for stay.
            if made.now.count >= 24 { made = Made(before: made.now) }
            made.now[values] = theme
            return theme
        }
    }
    private struct Made { var now: [ChatThemeValues: ChatTheme] = [:], before: [ChatThemeValues: ChatTheme] = [:] }
    private static let made = Mutex(Made())

    private init(_ values: ChatThemeValues, on base: ChatTheme) {
        (reading, self.base, self.values) = (.own, base.base, values)
        // A file that says all there is says of most what the style has anyway. That stays the style's own, with its shades for Increase Contrast. Where
        // what it goes with is changed, it is meant as it is written.
        let changed = Set(values.given.filter { $0.value != base.written($0.key) }.keys), paged = changed.contains(.page)
        let given = values.given.filter { part, _ in changed.contains(part) || !changed.isDisjoint(with: part.follows) }
        func number(_ part: ChatThemePart) -> CGFloat? { if case .number(let value) = given[part] { CGFloat(value) } else { nil } }
        func face(_ part: ChatThemePart) -> ChatFace? { if case .face(let value) = given[part] { value } else { nil } }
        func weight(_ part: ChatThemePart) -> NSFont.Weight? { if case .weight(let value) = given[part] { value.weight } else { nil } }
        func pair(_ part: ChatThemePart) -> ChatInks.Pair? { if case .pair(let value) = given[part] { value } else { nil } }

        // The room.
        var measure = ChatMeasure.standard
        if let line = number(.line) { (measure.line, measure.headline) = (line, line + 2) }
        if let paragraph = number(.paragraph) { measure.paragraph = paragraph }
        if let before = number(.beforeHeading) { measure.before = before }
        if let after = number(.afterHeading) { measure.after = after }
        if let item = number(.listItem) { (measure.item, measure.roomy) = (item, item + 8) }
        if let nested = number(.nestedItem) { (measure.nested, measure.opens, measure.body) = (nested, nested + 1, nested + 4) }
        if let indent = number(.listIndent) { (measure.bullet, measure.number) = (indent, indent + 5) }
        if let quote = number(.quoteIndent) { measure.quote = quote }
        self.measure = measure
        (words, blocks, column) = (number(.wordsSize) ?? 1, number(.blockSize) ?? 1, number(.columnWidth) ?? ChatColumn.width)

        // The letters.
        var look = base.look
        if let face = face(.wordsFont) { (look.line.face, look.cells.line.face) = (face, face) }
        if let face = face(.headingsFont) { look.face = face }
        look.title = ChatLook.Title(face: face(.titleFont), weight: weight(.titleWeight))
        if let face = face(.codeFont) { (look.line.code.face, look.cells.line.code.face) = (face, face) }
        if let weight = weight(.wordsWeight) { (look.line.weight, look.cells.line.weight) = (weight, weight) }
        if let weight = weight(.headingsWeight) { look.headed = weight }
        if let weight = weight(.boldWeight) { (look.line.strong, look.cells.line.strong) = (weight, weight) }
        if let weight = weight(.codeWeight) { (look.line.code.weight, look.cells.line.code.weight) = (weight, weight) }
        /// In quarter points, for text of 14.
        func points(_ size: CGFloat) -> CGFloat { (size * ChatMeasure.size * 4).rounded() / 4 }
        if case .numbers(let sizes) = given[.headingSizes] {
            let others = sizes.map { points(CGFloat($0)) }
            look.headings = [others[0]] + others
        }
        if let size = number(.titleSize) { look.headings[0] = points(size) }
        if let size = number(.codeSize) { (look.line.code.size, look.cells.line.code.size) = (size, size) }
        // Ink and Paper keep the widths of other letters, so that a line breaks as in Plain. Not with letters of one's own.
        if !Set(given.keys).isDisjoint(with: [.titleFont, .titleWeight, .titleSize, .headingsFont, .headingsWeight, .headingSizes]) { look.fitted = false }
        if !Set(given.keys).isDisjoint(with: [.wordsFont, .wordsWeight, .boldWeight]) { look.line.wide = nil }
        look.grown = !Set(given.keys).isDisjoint(with: [.wordsFont, .titleFont, .titleSize, .headingsFont, .headingSizes])

        // The page and what stands on it.
        var grounds: [ChatGround: NSColor] = [:], mended: [(part: ChatThemePart, dark: Bool)] = []
        /// `said`: what the theme calls it, where it has its own.
        @discardableResult func ground(_ kind: ChatGround, _ pair: ChatInks.Pair, said: ChatThemePart?) -> ChatInks.Pair {
            var kept = pair
            for dark in [false, true] {
                kept[dark: dark] = Grounds.mended(pair[dark: dark], dark: dark, bubble: kind == .bubble)
                if kept[dark: dark] != pair[dark: dark], let said, given[said] != nil { mended.append((said, dark)) }
            }
            grounds[kind] = Self.shade(kept)
            return kept
        }
        let page = pair(.page).map { ground(.page, $0, said: .page) } ?? base.page
        self.page = page
        /// Its own, or on another page one that goes with it: so much towards black in light and towards white in dark.
        @discardableResult func over(_ part: ChatThemePart, _ kind: ChatGround, light: (UInt32, Double), dark: Double) -> ChatInks.Pair? {
            let own = pair(part) ?? (paged ? ChatInks.Pair(light: ChatInks.mixed(page.light, light.0, light.1), dark: ChatInks.mixed(page.dark, 0xFFFFFF, dark)) : nil)
            return own.map { ground(kind, $0, said: part) }
        }
        if let card = over(.card, .card, light: (0xFFFFFF, 0.45), dark: 0.022) {
            // A popover and the composer lie over the page like a card, and a little lighter in dark.
            ground(.lift, ChatInks.Pair(light: card.light, dark: ChatInks.mixed(card.dark, 0xFFFFFF, 0.04)), said: nil)
        }
        over(.output, .inset, light: (0, 0.045), dark: 0.05)
        over(.bubble, .bubble, light: (0, 0.075), dark: 0.095)
        if let line = pair(.edges) {
            grounds[.line] = ChatColumn.shade(ChatInks.shade(line.light), ChatInks.shade(line.dark), contrast: (NSColor(white: 0, alpha: 0.5), NSColor(white: 1, alpha: 0.55)))
        }
        (self.grounds, self.mended) = (grounds, mended)
        if let own = grounds[.page] { (look.line.page, look.cells.line.page) = (own, own) }

        // The inks. With Increase Contrast each is the nearest of its hue that has 7:1.
        func ink(_ part: ChatThemePart) -> NSColor? {
            pair(part).map { pair in
                ChatColumn.shade(ChatInks.shade(pair.light), ChatInks.shade(pair.dark), contrast: (ChatInks.shade(ChatInks.mended(pair.light, dark: false, to: 7.1, on: page)),
                                                                                                    ChatInks.shade(ChatInks.mended(pair.dark, dark: true, to: 7.1, on: page))))
            }
        }
        if let words = ink(.words) { (look.words, look.cells.words) = (words, words) }
        if let bold = ink(.bold) { (look.line.title, look.cells.line.title) = (bold, bold) }
        if let headings = ink(.headings) { look.heading = headings }
        look.title.ink = ink(.title)
        if let marks = ink(.marks) { look.mark = marks }
        if let quote = ink(.quote) {
            (look.back, look.cells.back) = (quote, quote)
            // Ink's tables have a header in full.
            if base.base != .ink { look.cells.head = quote }
        }
        if let code = ink(.code) { (look.line.code.ink, look.cells.line.code.ink) = (code, code) }
        if let link = ink(.link) {
            let line = ChatLook.soft(link)
            (look.line.link.ink, look.cells.line.link.ink, look.line.link.line, look.cells.line.link.line) = (link, link, line, line)
        }
        if let line = given[.linkLine] == ChatThemeValues.Value.none ? NSColor.clear : ink(.linkLine) { (look.line.link.line, look.cells.line.link.line) = (line, line) }
        /// The ground of code in the words and in cells, whose is a little smaller, with another colour or another frame.
        func under(_ part: ChatThemePart, _ take: (inout ChatLook.Ground, NSColor?) -> Void) {
            guard given[part] != nil else { return }
            let colour = pair(part).map(Self.shade)
            for (line, usual) in [(\ChatLook.line, ChatLook.Ground(edge: 4, over: 2, radius: 5)), (\ChatLook.cells.line, ChatLook.Ground(edge: 3, over: 0.5, radius: 4))] {
                var ground = look[keyPath: line].code.ground ?? usual
                take(&ground, colour)
                look[keyPath: line].code.ground = ground.colour == nil && ground.frame == nil ? nil : ground
            }
        }
        under(.codeGround) { $0.colour = $1 }
        under(.codeFrame) { $0.frame = $1 }
        if given[.codeFrame] != nil { look.frame = pair(.codeFrame).map(Self.shade) }
        if given[.boldGround] != nil {
            let marker = pair(.boldGround).map { ChatLook.Ground(edge: 3, over: 1, radius: 4, colour: Self.shade($0), less: 1) }
            (look.line.marker, look.cells.line.marker) = (marker, marker)
        }
        var (kind, line) = base.look.signed
        if case .sign(let own) = given[.headingSign] { kind = own }
        line = ink(.headingSignColour) ?? line
        look.sign = switch kind {
        case .none: nil
        case .bar: .bar(line ?? look.heading)
        case .rule: .rule(line ?? look.heading)
        }
        self.look = look
        inks = Self.inks(look, page)

        // Blocks of code.
        let kinds = ChatSyntax.Kind.allCases.compactMap { kind in pair(kind.named).map { (kind, $0) } }
        syntax = kinds.isEmpty && given[.plainCode] == nil && look.line.code.face == .mono ? base.syntax : ChatSyntax.Table(base.syntax, Dictionary(uniqueKeysWithValues: kinds), plain: pair(.plainCode), face: look.line.code.face)
    }

    private static func shade(_ pair: ChatInks.Pair) -> NSColor { ChatColumn.shade(ChatInks.shade(pair.light), ChatInks.shade(pair.dark)) }
    private static func inks(_ look: ChatLook, _ page: ChatInks.Pair) -> ChatInks {
        ChatInks(heading: flat(look.heading, over: page), code: flat(look.line.code.ink ?? look.words, over: page), mark: flat(look.mark, over: page), link: flat(look.line.link.ink ?? look.words, over: page))
    }

    /// A colour as it is on this page in a light and in a dark window, without its transparency.
    static func flat(_ colour: NSColor, over page: ChatInks.Pair) -> ChatInks.Pair {
        func on(_ dark: Bool) -> UInt32 {
            var found = page[dark: dark]
            NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                guard let own = colour.usingColorSpace(.sRGB), let hex = ChatInks.hex(own) else { return }
                found = ChatInks.mixed(page[dark: dark], hex, Double(own.alphaComponent))
            }
            return found
        }
        return ChatInks.Pair(light: on(false), dark: on(true))
    }

    /// Which grounds the app's own words can be read on.
    ///
    /// The grey hints, the signs of warnings and errors and all that a card asks with are the app's: black, white and a few colours, made for a light page
    /// and for a dark one. So a page for light windows has to be light, and one for dark windows dark.
    enum Grounds {
        /// An ink, and what may lie between it and the ground, such as the orange of a card that asks.
        private struct Pair { var ink: [Double], alpha: Double, wash: [Double], share: Double }

        static func mended(_ ground: UInt32, dark: Bool, bubble: Bool) -> UInt32 {
            for step in 0 ... 100 {
                let mixed = ChatInks.mixed(ground, dark ? 0 : 0xFFFFFF, Double(step) / 100)
                if reads(mixed, dark: dark, bubble: bubble) { return mixed }
            }
            return dark ? 0 : 0xFFFFFF
        }
        static func reads(_ ground: UInt32, dark: Bool, bubble: Bool) -> Bool {
            let own = [16, 8, 0].map { Double(ground >> UInt32($0) & 0xFF) / 255 }
            return (dark ? self.dark : light)[bubble ? 1 : 0].allSatisfy { pair in
                let under = zip(own, pair.wash).map { $0 * (1 - pair.share) + $1 * pair.share }, ink = zip(under, pair.ink).map { $0 * (1 - pair.alpha) + $1 * pair.alpha }
                return ratio(ink, under) >= 4.5
            }
        }
        private static func ratio(_ one: [Double], _ other: [Double]) -> Double {
            func light(_ parts: [Double]) -> Double { zip(parts, [0.2126, 0.7152, 0.0722]).reduce(0) { $0 + ($1.0 <= 0.04045 ? $1.0 / 12.92 : pow(($1.0 + 0.055) / 1.055, 2.4)) * $1.1 } }
            let (a, b) = (light(one), light(other))
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        /// For the page, a card and output, and for the person's bubble, which has their words and a hint alone.
        private static let light = pairs(dark: false), dark = pairs(dark: true)
        private static func pairs(dark: Bool) -> [[Pair]] {
            func parts(_ colour: NSColor) -> (rgb: [Double], alpha: Double) {
                var found = ([0.0, 0, 0], 1.0)
                NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                    guard let own = colour.usingColorSpace(.sRGB) else { return }
                    found = ([own.redComponent, own.greenComponent, own.blueComponent].map(Double.init), Double(own.alphaComponent))
                }
                return found
            }
            func pair(_ ink: NSColor, over wash: NSColor = .clear) -> Pair {
                let (ink, wash) = (parts(ink), parts(wash))
                return Pair(ink: ink.rgb, alpha: ink.alpha, wash: wash.rgb, share: wash.alpha)
            }
            let asking = NSColor(ChatColumn.askingGround), signs = [NSColor.labelColor, ChatInk.secondaryColor, ChatInk.warningColor, ChatInk.criticalColor, ChatInk.chosenColor]
            return [signs.flatMap { [pair($0), pair($0, over: asking)] } + [pair(ChatColumn.addedColor, over: ChatColumn.addedGroundColor), pair(ChatColumn.removedColor, over: ChatColumn.removedGroundColor)],
                    [pair(.labelColor), pair(ChatInk.secondaryColor)]]
        }
    }
}

extension ChatInks.Part {
    /// Its name in a theme.
    var named: ChatThemePart {
        switch self {
        case .heading: .headings
        case .code: .code
        case .mark: .marks
        case .link: .link
        }
    }
}
extension ChatLook {
    /// What its headings have, by the name a theme has for it, and its colour.
    var signed: (kind: ChatSignKind, colour: NSColor?) {
        switch sign {
        case nil: (.none, nil)
        case .bar(let colour): (.bar, colour)
        case .rule(let colour): (.rule, colour)
        }
    }
}
