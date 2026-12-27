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

    enum Look: Sendable { case ahead, right, downRight, upRight, left, shut, sleeps, happy, winces }
    enum Mouth: Sendable { case small, flat, round, talks, laugh }
    enum Hand: Sendable { case rest, up, reach }
    /// How the star stands. It never turns.
    struct Pose: Sendable {
        var look = Look.ahead, mouth = Mouth.small
        /// It hops so many cells, feet and all.
        var up = 0
        /// It rises on its feet by so many cells, or bends its knees.
        var lift = 0
        var right = Hand.rest, left = Hand.rest
        var dim = false
        /// It taps with one foot.
        var taps = false
    }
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
    private static func star(_ pose: Pose) -> AsterCells {
        var all = AsterCells(wide, high)
        let ground = high - starHigh - pose.up, y = ground - pose.lift, swap = pose.dim ? dimmed : nil
        all.put(pose.taps ? P.tapping : P.feet, 9, ground + 27, swap)
        if pose.lift > 0 { all.put(P.feet, 9, ground + 26, swap, rows: 0 ..< 1) }
        all.put(P.trunk, 5, y, swap)
        if pose.lift < 0 { all.put(P.feet, 9, ground + 27, swap, rows: 1 ..< 3) }
        all.put(P.lowerLeft, 0, y + 15, swap)
        all.put(P.lowerRight, 18, y + 15, swap)
        switch pose.left {
        case .rest: all.put(P.leftRest, 0, y + 4, swap)
        case .up: all.put(P.leftUp, 1, y, swap)
        case .reach: all.put(P.leftReach, 0, y + 8, swap)
        }
        switch pose.right {
        case .rest: all.put(P.rightRest, 18, y + 4, swap)
        case .up: all.put(P.rightUp, 18, y, swap)
        case .reach: all.put(P.rightReach, 18, y + 8, swap)
        }
        func eyes(_ x: Int, _ down: Int, _ left: AsterPiece, _ right: AsterPiece? = nil) {
            all.put(left, 7 + x, y + down)
            all.put(right ?? left, 18 + x, y + down)
        }
        switch pose.look {
        case .ahead: eyes(0, 10, P.eye)
        case .right: eyes(1, 10, P.eye)
        case .downRight: eyes(1, 11, P.eye)
        case .upRight: eyes(1, 9, P.eye)
        case .left: eyes(-1, 10, P.eye)
        case .shut: eyes(0, 13, P.eyesShut)
        case .sleeps: eyes(0, 13, P.eyesSleeps)
        case .happy: eyes(0, 11, P.eyesHappy)
        case .winces: eyes(0, 10, P.winceLeft, P.winceRight)
        }
        let mouth = mouth(pose.mouth)
        all.put(mouth, 14 - (mouth.wide - 1) / 2, y + (pose.mouth == .laugh ? 15 : 17))
        return all
    }

    // MARK: The acts

    /// How high it stands in each picture of its two hops.
    static let hops = [0, 4, 6, 4, 0, 0, 4, 6, 4, 0]

    /// The big star in an act. `t` counts pictures of `AsterFilm.picture`. `sunk`: how many rows of its thing are still behind the
    /// card's edge; of a bubble only the tail shows then. `calm`: its thing alone goes on, and it stands there and looks at it. `hand`: its
    /// right hand is there, whatever the act wants of it.
    static func big(_ act: AsterAct, _ t: Int, sunk: Int = 0, calm: Bool = false, hand: Hand? = nil) -> AsterCells {
        /// `quiet`: how it stands once it is calm. The two are the same where it doesn't move in the act.
        func stands(_ pose: Pose, calm quiet: Pose? = nil) -> AsterCells {
            var pose = calm ? quiet ?? pose : pose
            if let hand { pose.right = hand }
            return star(pose)
        }
        switch act {
        case .dots: return thinks(t, sunk, stands)
        case .uses(.reading): return reads(t, sunk, calm, stands)
        case .uses(.editing): return edits(t, sunk, stands)
        case .uses(.command): return runs(t, sunk, stands)
        case .uses(.browser): return browses(t, sunk, stands)
        case .writes: return writes(t, sunk, first: !calm, stands)
        case .compacts: return compacts(t, sunk, stands)
        case .failed(let thing): return fails(thing, t, sunk, stands)
        case .asks: return asks(t, stands)
        case .finished: return finishes(t, sunk, stands)
        case .wentWrong:
            var all = stands(Pose(look: .downRight, mouth: .flat, lift: -2, right: .reach, left: .reach, dim: true))
            all.put(P.sign, 38, 18)
            all.put(P.cross, 43, 23, "Rw")
            return all
        case .waitsTurn: return waits(t, sunk, stands)
        case .waitsForCrew: return stands(Pose(look: .left))
        case .rests: return stands(Pose(look: blink(t, 16, .ahead)))
        case .asleep: return sleeps(t, stands)
        }
    }
    private typealias Stands = (_ pose: Pose, _ calm: Pose?) -> AsterCells
    private static func blink(_ t: Int, _ at: Int, _ look: Look) -> Look { t == at || t == at + 1 ? .shut : look }

    /// Small stars light up in a bubble and join to a picture in the sky: two of them in turn.
    static let skies: [(at: [(x: Int, y: Int)], lines: [(Int, Int)])] = [
        ([(6, 9), (12, 5), (17, 10), (23, 5), (28, 9)], [(0, 1), (1, 2), (2, 3), (3, 4)]),
        ([(7, 7), (14, 3), (21, 7), (14, 11), (28, 8)], [(0, 1), (1, 2), (2, 3), (3, 0), (2, 4)])]
    private static func thinks(_ t: Int, _ sunk: Int, _ stands: Stands) -> AsterCells {
        let u = t % 64, sky = skies[u / 32], s = u % 32, on = min(5, s / 4 + 1), whole = s >= 20 && s < 28
        var all = stands(Pose(look: blink(u, 14, .upRight), lift: whole ? 1 : 0), Pose(look: .upRight))
        all.line(19, 16, 2, "a", rows: 2)
        all.put(P.puff, 22, 12)
        guard sunk == 0 else { return all }
        all.put(P.cloud, 25, 0)
        guard s < 28 else {
            for (x, y) in sky.at { all.dot(25 + x, y, "d") }
            return all
        }
        for (a, b) in sky.lines where max(a, b) < on { all.join((25 + sky.at[a].x, sky.at[a].y), (25 + sky.at[b].x, sky.at[b].y), "d") }
        for (n, (x, y)) in sky.at.enumerated() {
            if n >= on { all.dot(25 + x, y, "d") } else if whole, n % 2 == 0 { all.put(P.bright, 23 + x, y - 2) } else { all.put(P.lit, 24 + x, y - 1) }
        }
        return all
    }

    /// It holds a magnifier and moves it down three lines; then there is a new page. Once it is calm its hand holds the glass still, and
    /// the lines go by under it.
    static let lines = [(6, 4), (9, 7), (5, 11), (12, 4), (8, 8), (10, 5), (4, 12), (7, 6), (11, 5)]
    private static func reads(_ t: Int, _ sunk: Int, _ calm: Bool, _ stands: Stands) -> AsterCells {
        let u = t % 54, k = calm ? 1 : u % 18 / 6, first = calm ? u / 6 : u / 18 * 3
        var all = stands(Pose(look: blink(u, 26, [.upRight, .right, .downRight][k]), right: [.up, .rest, .reach][k]), Pose(look: .right))
        let row = 17 + k * 4 + sunk, x = [26, 27, 29][k]
        all.put(P.page, 37, 14 + sunk)
        all.line(38, row - 1, k == 0 ? 15 : 20, "Z", rows: 4)
        for n in 0 ..< 6 {
            let (p, q) = lines[(first + n) % 9], ink: Unicode.Scalar = n == k ? "n" : "l"
            all.words(40, 17 + n * 4 + sunk, n == 5 ? [(p, ink)] : [(p, ink), (min(q, (n == 0 ? 11 : 15) - p), ink)])
        }
        all.put(P.lens, x, row - 6)
        all.words(x + 8, row - 1, [(3, "n"), (4, "n")], most: 8, rows: 3)
        return all
    }

    /// It points at a line: that stands there in red, a green one is written under it, and the red one goes.
    static let code: [Words] = [[(6, "n"), (9, "l")], [(4, "l"), (7, "C"), (3, "l")], [(8, "l"), (5, "l")], [(3, "n"), (11, "l")], [(6, "l"), (4, "C")], [(9, "l")]]
    private static func edits(_ t: Int, _ sunk: Int, _ stands: Stands) -> AsterCells {
        let u = t % 40, s = u / 2, red = s > 1 && s < 15, green = s > 4, fresh = green && s < 18, written = max(0, min(17, (s - 5) * 3)), writing = s > 5 && s < 11
        let points = s == 2 || s == 3 || s == 14 || writing && s % 2 == 1
        var all = stands(Pose(look: blink(u, 24, .right), mouth: writing ? .flat : .small, lift: s == 17 ? 1 : 0, right: points ? .reach : .rest), Pose(look: .right))
        let x = 32, y = 17 + sunk
        all.put(P.sheet, x, y)
        enum Row { case red, green, code(Words) }
        // The lines as they stand now: the red one goes out as the green one has come.
        var rows: [Row] = [.code(code[0])]
        if red { rows.append(.red) } else if !green { rows.append(.code(code[1])) }
        if green { rows.append(.green) }
        rows += code.dropFirst(2).map { Row.code($0) }
        for (n, row) in rows.prefix(6).enumerated() {
            let at = y + 2 + n * 4
            switch row {
            case .red:
                all.line(x + 1, at - 1, 26, "x", rows: 4)
                all.line(x + 2, at, 3, "r")
                all.words(x + 7, at, [(4, "r"), (7, "r"), (3, "r")])
            case .green:
                if fresh {
                    all.line(x + 1, at - 1, 26, "u", rows: 4)
                    all.line(x + 2, at, 3, "G")
                    all.dot(x + 3, at - 1, "G")
                    all.dot(x + 3, at + 1, "G")
                } else {
                    all.line(x + 2, at, 2, "l")
                }
                all.words(x + 7, at, fresh ? [(4, "G"), (6, "G"), (5, "G")] : [(4, "l"), (6, "C"), (5, "l")], most: written)
                if writing { all.line(x + 8 + written, at - 1, 2, "G", rows: 4) }
            case .code(let words):
                all.line(x + 2, at, 2, "l")
                all.words(x + 7, at, words)
            }
        }
        return all
    }

    /// It types a command, a tap for each word. Then lines come and scroll by, and its eyes follow.
    static let output: [Words] = [[(2, "E"), (9, "l"), (5, "c")], [(6, "l"), (4, "Y"), (7, "l")], [(7, "C"), (6, "l")], [(2, "E"), (12, "l")], [(5, "l"), (8, "c")], [(2, "E"), (6, "l"), (7, "Y")]]
    private static func runs(_ t: Int, _ sunk: Int, _ stands: Stands) -> AsterCells {
        let u = t % 64, s = u % 32 / 2, typed = s < 8 ? [0, 3, 3, 6, 6, 10, 10, 13][s] : 13, come = max(0, min(6, s - 7)), rows = 5
        var all = stands(Pose(look: blink(u, 60, u % 32 > 17 ? .downRight : .right), right: s < 8 && s % 2 == 1 ? .reach : .rest), Pose(look: .right))
        let x = 32, y = 22 + sunk
        all.put(P.screen, x, y)
        if come < rows {
            all.put(P.prompt, x + 3, y + 2)
            all.words(x + 8, y + 3, [(6, "W"), (6, "W")], most: typed)
            if s < 8 { all.line(x + 8 + typed + (typed > 0 ? 1 : 0), y + 2, 2, "E", rows: 5) }
        }
        let seen = come < rows ? output[max(0, come - 3) ..< come] : output[come - rows ..< come]
        for (n, words) in seen.enumerated() { all.words(x + 3, y + (come < rows ? 9 : 2) + n * 3, words, most: 20) }
        return all
    }

    /// The bar, the title, a picture, words; and its hand scrolls the page.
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
    private static func browses(_ t: Int, _ sunk: Int, _ stands: Stands) -> AsterCells {
        let u = t % 40, s = u / 2, moved = s < 10 ? 0 : [4, 8, 8, 12, 16, 16, 21, 21, 21, 21][s - 10]
        let hand: Hand = s > 8 && s < 17 ? [.rest, .up, .up, .rest, .up, .up, .rest, .up][s - 9] : .rest
        var all = stands(Pose(look: blink(u, 36, s > 9 && s < 17 ? .downRight : .right), right: hand), Pose(look: .right))
        let y = 19 + sunk
        all.put(P.browser, 32, y)
        all.line(46, y + 2, 7, "l", rows: 2)
        if s > 3 { all.put(web, 33, y + 5, from: moved, rows: s < 5 ? 5 : s < 6 ? 17 : 19) }
        if moved > 0 { all.line(57, y + 6 + (moved * 10 * 2 + 21) / 42, 1, "b", rows: 7) }
        if s < 5 { all.line(33, y + 5, min(26, (s + 1) * 6), "m", rows: 2) }
        return all
    }

    /// It talks, and its left hand goes up at every second line. `first`: from an empty bubble; else lines stand over the first one.
    static let talk = [[8, 5, 9, 3], [4, 9, 6, 6], [6, 6, 4, 9], [9, 4, 8, 4], [5, 8, 5, 7], [7, 7, 6, 5]]
    private static func writes(_ t: Int, _ sunk: Int, first: Bool, _ stands: Stands) -> AsterCells {
        let s = t / 2, row = s / 4, word = s % 4
        var all = stands(Pose(look: blink(t % 48, 28, .ahead), mouth: word % 2 == 1 ? .small : .talks, left: row % 2 == 0 && word < 2 ? .up : .rest), Pose())
        all.put(P.tail, 20, 13)
        guard sunk == 0 else { return all }
        all.put(P.speech, 23, 0)
        all.put(P.tail, 20, 13, rows: 0 ..< 1)
        let from = first ? max(0, row - 2) : row - 2
        for n in 0 ..< 3 where from + n <= row {
            let at = (from + n + 6) % 6
            let words: Words = talk[at].enumerated().map { ($1, $0 == 1 && at % 3 == 1 ? "m" : "v") }
            all.words(27, 2 + n * 4, from + n < row ? words : Array(words.prefix(word + 1)))
        }
        return all
    }

    /// Its hand and its knees press the lines to one block.
    static let stack = [26, 19, 23, 16, 24, 20]
    private static func compacts(_ t: Int, _ sunk: Int, _ stands: Stands) -> AsterCells {
        let u = t % 36, s = u / 2, k = s < 3 ? 0 : s < 4 ? 1 : s < 5 ? 2 : s < 9 ? 3 : s < 10 ? 2 : s < 11 ? 1 : 0, press = k == 3 && s < 7
        let block = s > 6 && s < 15, count = s > 14 ? (s - 15) * 3 : 6, tall = [24, 20, 16, 13][k]
        var all = stands(Pose(look: press ? .shut : blink(u, 26, k > 1 || block ? .downRight : .right), mouth: press ? .flat : .small, lift: k == 3 ? -3 : 0, right: [.up, .rest, .reach, .reach][k]), Pose(look: .right))
        let plate = 44 - tall - 4 + sunk
        if block {
            let y = 32 + (s == 14 ? 7 : 0) + sunk
            all.line(34, y, 24, "h")
            all.line(33, y + 1, 26, "M", rows: 11)
            all.line(33, y + 1, 1, "h", rows: 10)
            all.line(58, y + 1, 1, "m", rows: 11)
            all.words(36, y + 3, [(8, "h"), (11, "h")], rows: 1)
            all.words(36, y + 6, [(12, "h"), (6, "h")], rows: 1)
            all.words(36, y + 9, [(5, "h"), (9, "h")], rows: 1)
        } else {
            for n in 6 - count ..< 6 {
                let ink: Unicode.Scalar = n % 2 == 1 ? "U" : "V"
                all.words(33, plate + 4 + (n * (tall - 2) * 2 + 5) / 10, [(stack[n] - 6, ink), (5, ink)])
            }
        }
        all.put(P.slab, 30, plate - 1)
        return all
    }

    /// The thing of the step that failed, with a red frame and a cross. It winces, and looks at it.
    static let reddened: AsterSwap = "iRbRjrqx", reddenedBar: AsterSwap = "iRbRjrYRER"
    private static func fails(_ thing: AsterThing, _ t: Int, _ sunk: Int, _ stands: Stands) -> AsterCells {
        var all = stands(t < AsterFilm.winces ? Pose(look: .winces, mouth: .flat, lift: -1, left: .up) : Pose(look: .downRight, mouth: .flat), nil)
        switch thing {
        case .reading:
            all.put(P.page, 37, 14 + sunk, reddened)
            all.put(P.cross, 43, 25 + sunk, "Rr")
        case .editing:
            all.put(P.sheet, 32, 17 + sunk, reddened)
            all.put(P.cross, 43, 26 + sunk, "Rr")
        case .browser:
            all.put(P.browser, 32, 19 + sunk, reddenedBar)
            all.put(P.cross, 41, 29 + sunk, "Rr")
        case .command:
            all.put(P.screen, 32, 22 + sunk, reddened)
            all.put(P.cross, 41, 27 + sunk)
        }
        return all
    }

    /// Two hops, and its hand stays up. The wave it gives once in a while begins with picture `AsterFilm.waves`.
    private static func asks(_ t: Int, _ stands: Stands) -> AsterCells {
        let u = t % 72, up = u < hops.count ? hops[u] : 0, waves = u > 40 && u < 49 && (u - 41) / 2 % 2 == 0
        var all = stands(Pose(look: blink(u, 60, blink(u, 30, .ahead)), up: up, right: waves ? .rest : .up), nil)
        all.put(P.mark, 38, 14 - min(2, up))
        return all
    }

    /// Two hops with sparks and a laugh, and the tick comes up.
    private static let sparks = [(31, 12, false), (22, 3, true), (37, 5, true), (33, 22, true), (43, 13, true), (29, 2, false), (47, 5, false)]
    private static func finishes(_ t: Int, _ sunk: Int, _ stands: Stands) -> AsterCells {
        let hop = t < hops.count, hands: Hand = hop ? .up : .rest
        var all = stands(Pose(look: hop ? .happy : .ahead, mouth: hop ? .laugh : .small, up: hop ? hops[t] : 0, right: hands, left: hands), nil)
        all.put(P.tick, 34, 27 + (t < 3 ? [12, 6, 2][t] : 0) + sunk)
        if t > 1, t < 12 {
            for (n, (x, y, big)) in sparks.enumerated() {
                let age = t - 2 - n % 3 * 2
                guard age >= 0, age < 5 else { continue }
                if big, age > 0, age < 4 { all.put(P.spark, x, y) } else { all.put(P.glint, x + 1, y + 1) }
            }
        }
        return all
    }

    /// It looks at a clock, taps a foot three times and looks up.
    private static func waits(_ t: Int, _ sunk: Int, _ stands: Stands) -> AsterCells {
        let u = t % 64, x = 36, y = 21 + sunk
        var all = stands(Pose(look: blink(u, 12, u > 34 && u < 52 ? .ahead : .right), mouth: .flat, taps: [18, 19, 22, 23, 26, 27].contains(u)), Pose(look: .right, mouth: .flat))
        all.put(P.bell, x, y - 3)
        all.put(P.bell, x + 14, y - 3)
        all.line(x + 9, y - 2, 3, "j", rows: 2)
        all.line(x + 2, y + 19, 3, "j", rows: 4)
        all.line(x + 16, y + 19, 3, "j", rows: 4)
        all.put(P.clock, x, y)
        for (i, j) in [(10, 3), (17, 10), (10, 17), (3, 10)] { all.dot(x + i, y + j, "n") }
        all.line(x + 10, y + 5, 2, "K", rows: 7)
        all.line(x + 10, y + 10, 5, "K", rows: 2)
        let (i, j) = [(0, -1), (1, 0), (0, 1), (-1, 0)][u / 16]
        for n in 1 ..< 7 { all.dot(x + 10 + i * n, y + 10 + j * n, "R") }
        all.line(x + 10, y + 10, 2, "R", rows: 2)
        return all
    }

    /// It sits down, breathes, and the z come.
    private static func sleeps(_ t: Int, _ stands: Stands) -> AsterCells {
        guard t >= 5 else { return stands(Pose(look: t < 3 ? .ahead : .shut), nil) }
        let breath = (t - 5) / 10 % 2
        var all = stands(Pose(look: .sleeps, mouth: .round, lift: breath == 1 ? -2 : -3, right: .reach, left: .reach), nil)
        if t > 12 { all.put(P.zSmall, 26, 14 - breath) }
        if t > 20 { all.put(P.zBig, 35, 2 - breath) }
        return all
    }

    /// A small thing that it does while it rests, picture by picture.
    static func idle(_ idle: AsterIdle, _ n: Int) -> AsterCells {
        switch idle {
        case .blink: return star(Pose(look: .shut))
        case .round: return star(Pose(look: n < 6 ? .left : n < 8 ? .ahead : n < 14 ? .right : .ahead))
        case .stretch:
            let long = n > 1 && n < 10, hands: Hand = n > 0 && n < 11 ? .up : .rest
            return star(Pose(look: long ? .shut : .ahead, mouth: long ? .round : .small, lift: long ? 1 : 0, right: hands, left: hands))
        case .shooting:
            var all = star(Pose(look: n < 2 ? .ahead : n < 6 ? .upRight : n < 12 ? .right : .ahead, mouth: n > 2 && n < 12 ? .round : .small))
            guard n > 0, n < 10 else { return all }
            let x = 29 + n * 3, y = 1 + n * 2
            // Its tail, a cell and a half to the left for each one up.
            for i in 1 ..< 9 where Double(x) - Double(i) * 1.5 > 20 { all.dot(Int((Double(x + 1) - Double(i) * 1.5 + 0.5).rounded(.down)), y + 1 - i, i < 4 ? "Y" : "g") }
            all.put(P.glint, x, y)
            return all
        }
    }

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
