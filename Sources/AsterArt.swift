import AppKit

// Aster, the star over the composer, as it is put together: from letters (AsterPieces.swift), one for each cell. A cell is one
// point wide. The figure and its things are drawn at one size, and the small ones anew at the same cell: nothing is ever scaled
// down. Light comes from the top left. What each act means and when it holds: AsterActs.swift; how it goes in time: AsterFilm.swift.

/// What Aster is drawn in. The letters are the same in every one.
struct AsterInk: Hashable, Sendable {
    /// The ground it stands on is dark.
    var dark: Bool
    /// Increase Contrast is on: the outlines, the thought bubble's edge and the count are stronger.
    var strong = false

    /// H h M m f: the star, from its glint to its feet; 1 2 3 4: the same, dimmed. K the face. i b j: the outline of things, from its
    /// light side to its dark one. W q l n: paper, its shade, and what is written on it. e E G, X R r, S O o, Y y Z: green, red, orange
    /// and yellow, from light to dark, Z a marked line; x u: the grounds of a line that goes and of one that comes. U V v: the speech
    /// bubble; a D d L: the thought bubble with its stars; g: the number and the z.
    private static let night: [Character: UInt32] = [
        "H": 0xEDE7FF, "h": 0xCBBBFF, "M": 0xA78BFA, "m": 0x7F60E3, "f": 0x6A4BD0, "1": 0x9A95AB, "2": 0x7E788F, "3": 0x625D73, "4": 0x544F63,
        "K": 0x1B1530, "w": 0xFFFFFF, "i": 0xC3C8D4, "b": 0x9299A8, "j": 0x6B7282, "k": 0x101114, "W": 0xF1F1F5, "q": 0xCDD0DB, "l": 0xA3A8B5, "n": 0x565C6B,
        "e": 0xA5EDB1, "E": 0x52CF6B, "G": 0x1F8A3A, "X": 0xFFA39C, "R": 0xFF6259, "r": 0xC93B36, "S": 0xFFCB80, "O": 0xFD9A1E, "o": 0xD9760A,
        "Y": 0xFFD166, "y": 0xE0A93A, "Z": 0xFFE9A6, "P": 0xFF9FB2, "C": 0x3E93FF, "c": 0x9ECBFF, "x": 0xFFDCD9, "u": 0xD3F5DA,
        "D": 0x544C6C, "a": 0x8A81A8, "d": 0x8F87AC, "L": 0xFFFFFF, "V": 0xF1F1F5, "U": 0xC4C7D3, "v": 0x565C6B, "g": 0xB9B9C2]
    /// Where a light ground wants another one. What is said to the person is always the opposite of the ground.
    private static let day: [Character: UInt32] = [
        "H": 0xD3C6FF, "h": 0xA48BF7, "M": 0x8161EC, "m": 0x6242CC, "f": 0x4E31AE, "1": 0xACA8BA, "2": 0x8F8AA0, "3": 0x726D84, "4": 0x5F5A70,
        "i": 0x8D94A3, "b": 0x6F7685, "j": 0x4F5564, "k": 0x1B1C21, "W": 0xFAFAFC, "q": 0xD5D8E2, "l": 0x9AA0AE,
        "e": 0x6FD08A, "E": 0x23A447, "G": 0x157A31, "X": 0xFF8A82, "R": 0xE5382F, "r": 0xB3241D, "S": 0xF5A24A, "O": 0xDB6B00, "o": 0xB85500, "Y": 0xF0AE1C,
        "D": 0x5D5287, "a": 0x7A6FA5, "d": 0xA79DCB, "V": 0x3F424E, "U": 0x2A2C35, "v": 0xE6E7EC, "g": 0x6B6B75]
    private static let strongNight: [Character: UInt32] = ["i": 0xE4E7EE, "b": 0xC6CCD8, "j": 0xA6ADBC, "a": 0xC6CCD8, "g": 0xE8E8EE]
    private static let strongDay: [Character: UInt32] = ["i": 0x5B6273, "b": 0x474D5B, "j": 0x343947, "a": 0x474D5B, "g": 0x3B3B44]

    /// By the letter's number. Nought for a clear cell: no colour is quite black.
    private static let tables: [AsterInk: [UInt32]] = {
        var all: [AsterInk: [UInt32]] = [:]
        for (dark, strong) in [(true, false), (false, false), (true, true), (false, true)] {
            var table = [UInt32](repeating: 0, count: 256)
            var layers = [night]
            if !dark { layers.append(day) }
            if strong { layers.append(dark ? strongNight : strongDay) }
            for (letter, colour) in layers.joined() { table[Int(letter.asciiValue ?? 0)] = colour }
            all[AsterInk(dark: dark, strong: strong)] = table
        }
        return all
    }()
    fileprivate var table: [UInt32] { Self.tables[self] ?? [] }
    /// The colour of a letter. Nil for a clear cell.
    func colour(_ letter: Character) -> UInt32? { letter.asciiValue.flatMap { table[Int($0)] == 0 ? nil : table[Int($0)] } }
    /// By the look of the view it stands in, which is the app's own and not always the Mac's.
    static func of(_ appearance: NSAppearance, strong: Bool) -> AsterInk {
        AsterInk(dark: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, strong: strong)
    }
}

/// Letters in place of others: "RrKw" draws r for R and w for K.
struct AsterSwap: Sendable, ExpressibleByStringLiteral {
    fileprivate let table: [UInt8]
    init(stringLiteral pairs: String) {
        var table = (0 ... 255).map { UInt8($0) }
        let letters = Array(pairs.utf8)
        for at in stride(from: 0, to: letters.count - 1, by: 2) { table[Int(letters[at])] = letters[at + 1] }
        self.table = table
    }
}

/// A picture in cells, a letter each. "." is a clear one.
struct AsterCells: Hashable, Sendable {
    let wide: Int, high: Int
    private(set) var cells: [UInt8]
    private static let clear = UInt8(ascii: ".")

    init(_ wide: Int, _ high: Int) {
        (self.wide, self.high) = (wide, high)
        cells = Array(repeating: Self.clear, count: wide * high)
    }
    subscript(x: Int, y: Int) -> Character { Character(Unicode.Scalar(cells[y * wide + x])) }
    func has(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < wide && y < high && cells[y * wide + x] != Self.clear }

    /// Nothing is drawn outside: what is still behind the card's edge is cut off there.
    private mutating func set(_ x: Int, _ y: Int, _ letter: UInt8) {
        if letter != Self.clear, x >= 0, y >= 0, x < wide, y < high { cells[y * wide + x] = letter }
    }
    mutating func dot(_ x: Int, _ y: Int, _ letter: Unicode.Scalar) { set(x, y, UInt8(ascii: letter)) }
    /// A row of cells, or several under one another.
    mutating func line(_ x: Int, _ y: Int, _ count: Int, _ letter: Unicode.Scalar, rows: Int = 1) {
        for row in 0 ..< rows { for column in 0 ..< max(0, count) { set(x + column, y + row, UInt8(ascii: letter)) } }
    }
    /// `rows`: only these of the piece's, each where it would stand in the whole.
    mutating func put(_ piece: AsterPiece, _ x: Int, _ y: Int, _ swap: AsterSwap? = nil, rows: Range<Int>? = nil) {
        for row in rows ?? 0 ..< piece.high {
            for column in 0 ..< piece.wide {
                let letter = piece.cells[row * piece.wide + column]
                set(x + column, y + row, swap.map { $0.table[Int(letter)] } ?? letter)
            }
        }
    }
    /// Only the cells of the piece that `shows` lets through.
    mutating func put(_ piece: AsterPiece, _ x: Int, _ y: Int, _ swap: AsterSwap? = nil, where shows: (Int, Int) -> Bool) {
        for row in 0 ..< piece.high {
            for column in 0 ..< piece.wide where shows(column, row) {
                let letter = piece.cells[row * piece.wide + column]
                set(x + column, y + row, swap.map { $0.table[Int(letter)] } ?? letter)
            }
        }
    }
    /// Another picture on this one, where `inside` lets it be seen.
    mutating func put(_ other: AsterCells, _ x: Int, _ y: Int, inside: (x: Int, y: Int, wide: Int, high: Int)? = nil) {
        for row in 0 ..< other.high where inside.map({ y + row >= $0.y && y + row < $0.y + $0.high }) ?? true {
            for column in 0 ..< other.wide where inside.map({ x + column >= $0.x && x + column < $0.x + $0.wide }) ?? true { set(x + column, y + row, other.cells[row * other.wide + column]) }
        }
    }
    /// The rows of another picture from one on.
    mutating func put(_ other: AsterCells, _ x: Int, _ y: Int, from first: Int, rows: Int) {
        for row in 0 ..< rows where first + row < other.high { for column in 0 ..< other.wide { set(x + column, y + row, other.cells[(first + row) * other.wide + column]) } }
    }
    /// From one cell to another, both of them left out.
    mutating func join(_ from: (x: Int, y: Int), _ to: (x: Int, y: Int), _ letter: Unicode.Scalar) {
        let steps = max(abs(to.x - from.x), abs(to.y - from.y))
        for step in 1 ..< max(1, steps) {
            func at(_ from: Int, _ to: Int) -> Int { Int((Double(from) + Double((to - from) * step) / Double(steps) + 0.5).rounded(.down)) }
            dot(at(from.x, to.x), at(from.y, to.y), letter)
        }
    }
    /// Words on a line, two cells high: how long each is, and its letter. One clear cell is between them, and no more than `most` of it all shows.
    mutating func words(_ x: Int, _ y: Int, _ list: [(Int, Unicode.Scalar)], most: Int = .max, rows: Int = 2) {
        var at = 0
        for (count, letter) in list {
            line(x + at, y, min(count, most - at), letter, rows: rows)
            at += count + 1
        }
    }

    /// Only where something is.
    var outline: AsterCells { AsterCells(wide, high).with(self) }
    func with(_ other: AsterCells) -> AsterCells {
        var all = self
        for index in all.cells.indices where other.cells[index] != Self.clear { all.cells[index] = UInt8(ascii: "M") }
        return all
    }
    func part(_ x: Int, _ y: Int, _ wide: Int, _ high: Int) -> AsterCells {
        var all = AsterCells(wide, high)
        for row in 0 ..< high { for column in 0 ..< wide where has(x + column, y + row) { all.cells[row * wide + column] = cells[(y + row) * self.wide + x + column] } }
        return all
    }
    /// Row after row, as the page of the drawing says it.
    var letters: String { String(decoding: cells, as: UTF8.self) }

    /// The picture, a pixel for each cell.
    func image(_ ink: AsterInk) -> CGImage? {
        let table = ink.table
        var bytes = [UInt8](repeating: 0, count: wide * high * 4)
        for (index, letter) in cells.enumerated() {
            let colour = table[Int(letter)]
            guard colour != 0 else { continue }
            (bytes[index * 4], bytes[index * 4 + 1], bytes[index * 4 + 2], bytes[index * 4 + 3]) = (UInt8(colour >> 16 & 255), UInt8(colour >> 8 & 255), UInt8(colour & 255), 255)
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let data = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: wide, height: high, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: wide * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// The figure, its things and the small ones.
enum AsterArt {
    typealias Words = [(Int, Unicode.Scalar)]
    private typealias P = AsterPieces

    /// The big star's box in cells: the star at its left, always in one place, and its thing in the rest. The star alone.
    static let wide = 60, high = 44, starWide = 29, starHigh = 30
    /// A small one's: 18 cells high, with room for its sign over it, and how far one stands from the next.
    static let smallWide = 17, smallHigh = 30, apart = 20
    /// From one digit of the number to the next, and from the number to the last small one.
    static let digit = 7, gap = 3

    // MARK: The star

    enum Mouth: Sendable { case small, flat, round, talks, laugh }
    static let dimmed: AsterSwap = "H1h1M2m3f4"

    static func mouth(_ mouth: Mouth) -> AsterPiece {
        switch mouth {
        case .small: P.mouthSmall
        case .flat: P.mouthFlat
        case .round: P.mouthRound
        case .talks: P.mouthTalks
        case .laugh: P.mouthLaugh
        }
    }
    // MARK: What its things show

    /// Two pictures in the sky, and which of their stars join.
    static let skies: [(at: [(x: Int, y: Int)], lines: [(Int, Int)])] = [
        ([(6, 9), (12, 5), (17, 10), (23, 5), (28, 9)], [(0, 1), (1, 2), (2, 3), (3, 4)]),
        ([(7, 7), (14, 3), (21, 7), (14, 11), (28, 8)], [(0, 1), (1, 2), (2, 3), (3, 0), (2, 4)])]
    /// How long the two words of each line on the page are.
    static let lines = [(6, 4), (9, 7), (5, 11), (12, 4), (8, 8), (10, 5), (4, 12), (7, 6), (11, 5)]
    /// The lines of the sheet, what comes in the terminal, and what it says in its reply.
    static let code: [Words] = [[(6, "n"), (9, "l")], [(4, "l"), (7, "C"), (3, "l")], [(8, "l"), (5, "l")], [(3, "n"), (11, "l")], [(6, "l"), (4, "C")], [(9, "l")]]
    static let output: [Words] = [[(2, "E"), (9, "l"), (5, "c")], [(6, "l"), (4, "Y"), (7, "l")], [(7, "C"), (6, "l")], [(2, "E"), (12, "l")], [(5, "l"), (8, "c")], [(2, "E"), (6, "l"), (7, "Y")]]
    static let talk = [[8, 5, 9, 3], [4, 9, 6, 6], [6, 6, 4, 9], [9, 4, 8, 4], [5, 8, 5, 7], [7, 7, 6, 5]]
    /// How wide the lines are that it presses to one block.
    static let stack = [26, 19, 23, 16, 24, 20]
    /// The outline of a thing whose step failed, and with the bar of a window.
    static let reddened: AsterSwap = "iRbRjrqx", reddenedBar: AsterSwap = "iRbRjrYRER"
    /// The page in the browser: a title, a picture, words.
    static let web: AsterCells = {
        var all = AsterCells(26, 40)
        all.line(0, 0, 26, "W", rows: 40)
        all.words(2, 2, [(7, "n"), (5, "n")])
        all.put(P.landscape, 2, 6)
        all.words(2, 18, [(5, "l"), (9, "l"), (4, "l")])
        all.words(2, 21, [(8, "l"), (6, "l")])
        all.line(2, 25, 10, "O", rows: 6)
        all.line(2, 25, 10, "S")
        all.line(14, 25, 10, "C", rows: 6)
        all.line(14, 25, 10, "c")
        all.words(2, 33, [(7, "l")])
        all.words(14, 33, [(8, "l")])
        all.line(8, 37, 10, "m", rows: 3)
        return all
    }()

    // MARK: The small ones, and the number

    /// A small one, with its sign over it. `n`: at work whether it lifts just now; of one that is through, the picture of its wave.
    /// `sunk`: how many rows of it are still behind the card's edge.
    static func small(_ state: AsterCrew.State, _ n: Int = 0, sunk: Int = 0) -> AsterCells {
        var all = AsterCells(smallWide, smallHigh)
        let failed = state == .failed, glad = state == .through && n < AsterFilm.waving, lift = state == .works ? n : 0, y = smallHigh - 18 + sunk - lift
        all.put(failed ? P.littleHangs : state == .asks || glad && n / 3 % 2 == 0 ? P.littleWaves : P.littleRest, 0, y, failed ? dimmed : nil)
        if lift > 0 {
            all.line(4, smallHigh - 1, 4, "f")
            all.line(9, smallHigh - 1, 4, "f")
        }
        for x in [5, 10] { if glad { all.line(x, y + 7, 2, "K") } else { all.put(P.littleEye, x, y + (failed ? 7 : 6), failed ? "wK" : nil) } }
        if failed {
            all.line(7, y + 11, 3, "K")
        } else {
            for (x, down) in [(7, 10), (9, 10), (8, 11)] { all.dot(x, y + down, "K") }
        }
        if state == .asks { all.put(P.littleMark, 7, y - 10) }
        if failed { all.put(P.littleCross, 5, y - 7) }
        return all
    }

    /// How many more are at work: "+5", and "+99" at the most.
    static func count(_ more: Int) -> AsterCells {
        let letters = Array("+\(min(more, 99))")
        var all = AsterCells(letters.count * digit, smallHigh)
        for (place, letter) in letters.enumerated() { if let one = P.digits[letter] { all.put(one, place * digit, smallHigh - 10) } }
        return all
    }
}
