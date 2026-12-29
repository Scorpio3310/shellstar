import AppKit

/// One's own colours for the model's words, the style Your Own: of headings, code, the marks of lists and links, each for a light page and
/// for a dark one. Everything else is as in Colour, whose inks they are at first. As values, so that open chats follow a change at once.
struct ChatInks: Hashable, Sendable {
    enum Part: String, CaseIterable, Identifiable, Sendable {
        case heading, code, mark, link

        var id: Self { self }
        var name: String {
            switch self {
            case .heading: "Headings"
            case .code: "Code"
            case .mark: "Marks"
            case .link: "Links"
            }
        }
    }
    /// A colour as 0xRRGGBB on a light page, and the one in its place on a dark one.
    struct Pair: Hashable, Sendable {
        var light: UInt32, dark: UInt32
        subscript(dark isDark: Bool) -> UInt32 {
            get { isDark ? dark : light }
            set { if isDark { dark = newValue } else { light = newValue } }
        }
    }
    var heading: Pair, code: Pair, mark: Pair, link: Pair

    subscript(part: Part) -> Pair {
        get {
            switch part {
            case .heading: heading
            case .code: code
            case .mark: mark
            case .link: link
            }
        }
        set {
            switch part {
            case .heading: heading = newValue
            case .code: code = newValue
            case .mark: mark = newValue
            case .link: link = newValue
            }
        }
    }

    /// The colours to choose from. All are easy to read on both pages: the least has 5.9:1.
    static let row: [(name: String, pair: Pair)] = [
        ("Text", Pair(light: 0x0C0C0D, dark: 0xFFFFFF)), ("Violet", Pair(light: 0x6236C9, dark: 0xB8A1FF)),
        ("Blue", Pair(light: 0x0B5CD6, dark: 0x6CB2FF)), ("Teal", Pair(light: 0x0B6E75, dark: 0x4FC7CF)),
        ("Green", Pair(light: 0x1A7431, dark: 0x5FD37A)), ("Gold", Pair(light: 0x7A5200, dark: 0xE3B341)),
        ("Rust", Pair(light: 0x9A4412, dark: 0xFF9E64)), ("Rose", Pair(light: 0xA8235B, dark: 0xFF8FB1)),
    ]
    /// Those of Colour, from which one starts and to which Reset goes back. Its links have the system's blue, which is close to the row's.
    static let standard = ChatInks(heading: row[1].pair, code: row[4].pair, mark: row[1].pair, link: row[2].pair)
    /// Those of Plain, for what a file doesn't say so that one can read it.
    static let plain = ChatInks(heading: row[0].pair, code: Pair(light: 0x292929, dark: 0xE2E2E2), mark: Pair(light: 0x6B6B6B, dark: 0xAAAAAA), link: Pair(light: 0x0068DA, dark: 0x419CFF))

    // MARK: On the page

    static let page = Pair(light: 0xFFFFFF, dark: 0x1E1E1E)
    /// How far a colour stands off the page, as WCAG counts it. Text is easy to read from 4.5 on.
    static func ratio(_ ink: UInt32, dark: Bool, on page: Pair = page) -> Double { TerminalTheme.contrast(ink, page[dark: dark]) }
    static func reads(_ ink: UInt32, dark: Bool, on page: Pair = page) -> Bool { ratio(ink, dark: dark, on: page) >= 4.5 }
    /// The nearest colour of the same hue that has this ratio: as much darker on a light page, or lighter on a dark one, as it takes.
    static func mended(_ ink: UInt32, dark: Bool, to least: Double = 4.6, on page: Pair = page) -> UInt32 {
        for step in 0 ... 100 {
            let mixed = mixed(ink, dark ? 0xFFFFFF : 0, Double(step) / 100)
            if ratio(mixed, dark: dark, on: page) >= least { return mixed }
        }
        return dark ? 0xFFFFFF : 0x000000
    }
    /// So much of the way from one colour to another.
    static func mixed(_ from: UInt32, _ to: UInt32, _ share: Double) -> UInt32 {
        [16, 8, 0].reduce(UInt32(0)) { all, shift in
            let one = Double((from >> UInt32(shift)) & 0xFF), other = Double((to >> UInt32(shift)) & 0xFF)
            return all | UInt32((one + (other - one) * share).rounded()) << UInt32(shift)
        }
    }

    // MARK: Kept

    /// The file: a line for each, with its colours for light and for dark, "heading #6236C9 #B8A1FF".
    var text: String {
        Part.allCases.map { part in String(format: "%@ #%06X #%06X\n", part.rawValue, self[part].light, self[part].dark) }.joined()
    }
    /// What a file says. What it doesn't say, or not so that one can read it, is as in Plain.
    init(text: String) {
        self = .plain
        for line in text.split(whereSeparator: \.isNewline).prefix(64) {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.count == 3, let part = Part(rawValue: String(words[0])), let light = Self.colour(words[1]), let dark = Self.colour(words[2]) else { continue }
            self[part] = Pair(light: light, dark: dark)
        }
    }
    private static func colour(_ word: Substring) -> UInt32? {
        let hex = word.hasPrefix("#") ? word.dropFirst() : word
        return hex.count == 6 && hex.allSatisfy(\.isHexDigit) ? UInt32(hex, radix: 16) : nil
    }
    init(heading: Pair, code: Pair, mark: Pair, link: Pair) {
        (self.heading, self.code, self.mark, self.link) = (heading, code, mark, link)
    }

    // MARK: As colours

    static func shade(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    /// What the Mac's picker gives, as it is on a screen: without transparency and within sRGB.
    static func hex(_ colour: NSColor) -> UInt32? {
        guard let own = colour.usingColorSpace(.sRGB) else { return nil }
        return [own.redComponent, own.greenComponent, own.blueComponent].reduce(0) { $0 << 8 | UInt32((min(max($1, 0), 1) * 255).rounded()) }
    }
    /// The colour of a part. With Increase Contrast it is the nearest of its hue that has 7:1.
    func shade(_ part: Part) -> NSColor {
        let pair = self[part]
        return ChatColumn.shade(Self.shade(pair.light), Self.shade(pair.dark),
                                contrast: (Self.shade(Self.mended(pair.light, dark: false, to: 7.1)), Self.shade(Self.mended(pair.dark, dark: true, to: 7.1))))
    }
}
