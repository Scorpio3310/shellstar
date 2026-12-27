import AppKit

// Aster, the star over the composer, as it is drawn: from letters, one for each cell. A cell is two points wide. The figure and
// its things are drawn at one size, and the small ones anew at the same cell: nothing is ever scaled down. Light comes from the
// top left. What each act means and how it moves: AsterActs.swift and `AsterFilm`.

/// What Aster is drawn in. The letters are the same in every one.
struct AsterInk: Hashable, Sendable {
    /// The ground it stands on is dark.
    var dark: Bool
    /// Increase Contrast is on: the outlines and the count are stronger, and the thought bubble gets an outline.
    var strong = false

    /// h M m f: the star, from its light edge to its feet; 1 2 3 4: the same, dimmed. K the face; b the outline of things.
    private static let night: [Character: UInt32] = [
        "h": 0xCBBBFF, "M": 0xA78BFA, "m": 0x7F60E3, "f": 0x6A4BD0, "1": 0x9A95AB, "2": 0x7E788F, "3": 0x625D73, "4": 0x544F63,
        "K": 0x1B1530, "w": 0xFFFFFF, "b": 0x9299A8, "k": 0x101114, "W": 0xF1F1F5, "l": 0xA3A8B5, "n": 0x565C6B, "E": 0x52CF6B,
        "R": 0xFF6259, "r": 0xC93B36, "O": 0xFD9A1E, "o": 0xD9760A, "Y": 0xFFD166, "y": 0xE0A93A, "P": 0xFF9FB2, "C": 0x3E93FF,
        "c": 0x9ECBFF, "B": 0x2467CC, "D": 0x706888, "a": 0x706888, "d": 0x9F98B8, "L": 0xFFFFFF, "V": 0xF1F1F5, "v": 0x565C6B, "g": 0xB9B9C2]
    /// Where a light ground wants another one. What is said to the person is always the opposite of the ground.
    private static let day: [Character: UInt32] = [
        "h": 0xA48BF7, "M": 0x8161EC, "m": 0x6242CC, "f": 0x4E31AE, "1": 0xACA8BA, "2": 0x8F8AA0, "3": 0x726D84, "4": 0x5F5A70,
        "b": 0x6F7685, "k": 0x1B1C21, "W": 0xFAFAFC, "l": 0x9AA0AE, "E": 0x23A447, "R": 0xE5382F, "O": 0xDB6B00, "o": 0xB85500,
        "Y": 0xF0AE1C, "D": 0x7A6FA5, "a": 0x7A6FA5, "d": 0xA79DCB, "V": 0x3F424E, "v": 0xE6E7EC, "g": 0x6B6B75]
    private static let strongNight: [Character: UInt32] = ["b": 0xC6CCD8, "a": 0xC6CCD8, "g": 0xE8E8EE]
    private static let strongDay: [Character: UInt32] = ["b": 0x474D5B, "a": 0x474D5B, "g": 0x3B3B44]

    /// The colour of a cell. Nil for one that is clear.
    func colour(_ letter: Character) -> UInt32? {
        if strong, let one = (dark ? Self.strongNight : Self.strongDay)[letter] { return one }
        if !dark, let one = Self.day[letter] { return one }
        return Self.night[letter]
    }
    /// By the look of the view it stands in, which is the app's own and not always the Mac's.
    static func of(_ appearance: NSAppearance, strong: Bool) -> AsterInk {
        AsterInk(dark: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, strong: strong)
    }
}

/// A picture in cells. "." is a clear one.
struct AsterCells: Hashable, Sendable {
    let wide: Int, high: Int
    private(set) var cells: [Character]

    init(_ wide: Int, _ high: Int) {
        (self.wide, self.high) = (wide, high)
        cells = Array(repeating: ".", count: wide * high)
    }
    subscript(x: Int, y: Int) -> Character { cells[y * wide + x] }
    /// Nothing is drawn outside: what is still behind the card's edge is cut off there.
    mutating func dot(_ x: Int, _ y: Int, _ letter: Character) {
        if x >= 0, y >= 0, x < wide, y < high, letter != "." { cells[y * wide + x] = letter }
    }
    mutating func line(_ x: Int, _ y: Int, _ count: Int, _ letter: Character) {
        for i in 0 ..< max(0, count) { dot(x + i, y, letter) }
    }
    mutating func put(_ art: [String], _ x: Int, _ y: Int, in other: [Character: Character] = [:]) {
        for (j, row) in art.enumerated() { for (i, letter) in row.enumerated() { dot(x + i, y + j, other[letter] ?? letter) } }
    }

    /// Only where something is.
    var outline: AsterCells {
        var all = self
        for index in all.cells.indices where all.cells[index] != "." { all.cells[index] = "M" }
        return all
    }
    func with(_ other: AsterCells) -> AsterCells {
        var all = self
        for (index, letter) in other.cells.enumerated() where letter != "." { all.cells[index] = "M" }
        return all
    }
    func part(_ x: Int, _ y: Int, _ wide: Int, _ high: Int) -> AsterCells {
        var all = AsterCells(wide, high)
        for j in 0 ..< high { for i in 0 ..< wide where has(x + i, y + j) { all.dot(i, j, self[x + i, y + j]) } }
        return all
    }
    func has(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < wide && y < high && self[x, y] != "." }

    /// The picture, a pixel for each cell.
    func image(_ ink: AsterInk) -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: wide * high * 4)
        for (index, letter) in cells.enumerated() {
            guard let colour = ink.colour(letter) else { continue }
            for part in 0 ..< 3 { bytes[index * 4 + part] = UInt8(colour >> UInt32(16 - part * 8) & 255) }
            bytes[index * 4 + 3] = 255
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let data = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: wide, height: high, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: wide * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// The figure, its things and the small ones.
enum AsterArt {
    /// A cell's width in points.
    static let cell: CGFloat = 2
    /// The big star's box in cells: the star at its left, always in one place, and the thing in the rest.
    static let wide = 24, high = 22
    /// A small one's: nine cells, with room for its sign over it, and how far one stands from the next.
    static let smallWide = 9, smallHigh = 15, apart = 11

    // The icon's asterisk upright, on two feet.
    private static let body = ["......hhM......",
                               "......hMM......",
                               "......hMM......",
                               ".hh...hMM...hh.",
                               "hhMM..MMM..hMMM",
                               "hMMMMMMMMMMMMMM",
                               ".mMMMMMMMMMMMm.",
                               "...MMMMMMMMM...",
                               "...MMMMMMMMM...",
                               ".hMMMMMMMMMMMM.",
                               "hMMMMMMMMMMMMMM",
                               "mMMm..MMM..mMMm",
                               ".mm...MMM...mm.",
                               "......mmm......",
                               ".....ff.ff....."]
    private static let little = ["...hMM...",
                                 "...hMM...",
                                 "hh.MMM.hM",
                                 "hMMMMMMMM",
                                 "..MMMMM..",
                                 "..MMMMM..",
                                 "hMMMMMMMM",
                                 "mm.MMM.mm",
                                 "...f.f..."]
    private static let dimmed: [Character: Character] = ["h": "1", "M": "2", "m": "3", "f": "4"]

    private static let screen = [".bbbbbbbb."] + Array(repeating: "bkkkkkkkkb", count: 7) + [".bbbbbbbb.", "...nnnn..."]
    private static let page = ["bbbbbbb..", "bWWWWWbb.", "bWWWWWWbb"] + Array(repeating: "bWWWWWWWb", count: 8) + ["bbbbbbbbb"]
    private static let lens = [".CCC..", "CcccC.", "CcccC.", "CcccC.", ".CCCy.", "....yy", ".....y"]
    private static let pencil = ["...PP", "..YYP", ".YYy.", "WYy..", "KW..."]
    private static let window = ["bbbbbbbbbb", "bRbYbEbbbb"] + Array(repeating: "bWWWWWWWWb", count: 6) + ["bbbbbbbbbb"]
    private static let speech = [".VVVVVVVVVVVV."] + Array(repeating: "VVVVVVVVVVVVVV", count: 5) + [".VVVVVVVVVVVV.", "..VVV.........", "..V..........."]
    /// Its edge has a letter of its own: with Increase Contrast it is an outline.
    private static let cloud = ["..aaaaaaaaa..", "aaDDDDDDDDDaa", "aDDDDDDDDDDDa", "aDDDDDDDDDDDa", "aaDDDDDDDDDaa", "..aaaaaaaaa.."]
    private static let prompt = ["E..", ".E.", "..E", ".E.", "E.."]
    private static let mark = ["OOO", "OOo", "OOo", "OOo", "OOo", "OOo", ".O.", "...", "OOo", "OOo"]
    private static let tick = [".......EE", "......EEE", "EE...EEE.", "EEE.EEE..", ".EEEEE...", "..EEE....", "...E....."]
    private static let cross = ["R...R", ".R.R.", "..R..", ".R.R.", "R...R"]
    private static let sign = ["..RRRRR..", ".RRRRRRR.", "RRwRRRwRR", "RRRwRwRRR", "RRRRwRRRR", "RRRwRwRRR", "RRwRRRwRr", ".RRRRRRr.",
                               "..rrrrr..", "....b....", "....b....", "....b...."]
    private static let clock = ["bb.....bb", "b.bbbbb.b", ".bWWWWWb.", "bWWWKWWWb", "bWWWKWWWb", "bWWWKKKWb", "bWWWWWWWb", "bWWWWWWWb",
                                ".bWWWWWb.", "..bbbbb..", ".b.....b."]
    private static let zBig = ["ggggg", "...g.", "..g..", ".g...", "ggggg"], zSmall = ["ggg", ".g.", "ggg"]
    private static let smallMark = ["OO", "OO", "OO", "..", "OO"]
    private static let digits: [Character: [String]] = [
        "+": ["...", ".g.", "ggg", ".g.", "..."],
        "0": ["ggg", "g.g", "g.g", "g.g", "ggg"], "1": [".g.", "gg.", ".g.", ".g.", "ggg"], "2": ["ggg", "..g", "ggg", "g..", "ggg"],
        "3": ["ggg", "..g", "ggg", "..g", "ggg"], "4": ["g.g", "g.g", "ggg", "..g", "..g"], "5": ["ggg", "g..", "ggg", "..g", "ggg"],
        "6": ["ggg", "g..", "ggg", "g.g", "ggg"], "7": ["ggg", "..g", "..g", "..g", "..g"], "8": ["ggg", "g.g", "ggg", "g.g", "ggg"],
        "9": ["ggg", "g.g", "ggg", "..g", "ggg"]]

    enum Eyes { case ahead, right, downRight, left, shut, happy }
    enum Mouth { case small, flat, round, laugh }

    /// The same star in each act: only its face, a dimmed colour, and a step up or down differ. No arm ever moves.
    private static func star(_ all: inout AsterCells, _ eyes: Eyes, _ mouth: Mouth, up: Int = 0, dim: Bool = false) {
        let y = 7 - up
        all.put(body, 0, y, in: dim ? dimmed : [:])
        func dots(_ places: [(Int, Int)]) { for (i, j) in places { all.dot(i, y + j, "K") } }
        switch eyes {
        case .ahead: dots([(5, 6), (5, 7), (9, 6), (9, 7)])
        case .right: dots([(6, 6), (6, 7), (10, 6), (10, 7)])
        case .downRight: dots([(6, 7), (6, 8), (10, 7), (10, 8)])
        case .left: dots([(4, 6), (4, 7), (8, 6), (8, 7)])
        case .shut: dots([(4, 7), (5, 7), (9, 7), (10, 7)])
        case .happy: dots([(4, 7), (5, 6), (6, 7), (8, 7), (9, 6), (10, 7)])
        }
        switch mouth {
        case .small: dots([(6, 9), (7, 10), (8, 9)])
        case .flat: dots([(6, 10), (7, 10), (8, 10)])
        case .round: dots([(7, 9), (7, 10)])
        case .laugh:
            dots([(5, 9), (6, 9), (7, 9), (8, 9), (9, 9), (6, 10), (8, 10)])
            all.dot(7, y + 10, "P")
        }
    }

    /// How high it stands in each picture of its two hops.
    static let hops = [0, 2, 3, 2, 0, 0, 2, 3, 2, 0]

    /// The big star in an act. `t` counts pictures of `AsterFilm.picture`; a round is over after 48. `sunk`: how many rows of
    /// the thing are still behind the card's edge. Of a bubble only the tail shows then.
    static func big(_ act: AsterAct, _ t: Int, sunk: Int = 0) -> AsterCells {
        var all = AsterCells(wide, high)
        let u = t % 48
        func blink(_ at: Int, _ eyes: Eyes) -> Eyes { u == at || u == at + 1 ? .shut : eyes }
        switch act {
        case .dots:
            if sunk == 0 {
                all.put(cloud, 11, 0)
                for i in 0 ..< 3 { for row in 2 ... 3 { all.line(13 + i * 3, row, 2, t / 4 % 4 == i ? "L" : "d") } }
            }
            for row in 7 ... 8 { all.line(11, row, 2, "a") }
            star(&all, blink(36, .right), .small)
        case .uses(.reading):
            let down = [0, 1, 2, 1][t / 4 % 4]
            star(&all, blink(40, down == 2 ? .downRight : .right), down == 2 ? .flat : .small)
            all.put(page, 15, 10 + sunk)
            for (row, count) in [(3, 5), (5, 5), (7, 5), (9, 3)] { all.line(17, 10 + row + sunk, count, "l") }
            all.put(lens, 17, 11 + down * 2 + sunk)
            all.line(18, 13 + down * 2 + sunk, 3, "B")
        case .uses(.editing):
            let s = t % 24, old = min(5, (s / 2 + 1) * 2), new = s < 8 ? 0 : min(5, ((s - 8) / 2 + 1) * 2)
            star(&all, blink(40, .right), .small)
            all.put(page, 15, 10 + sunk)
            all.line(17, 12 + sunk, 3, "l")
            all.line(17, 20 + sunk, 4, "l")
            if s < 6 || s > 21 { all.line(17, 14 + sunk, 5, "l") }
            if s < 22 { for row in 0 ..< 2 { all.line(17, 14 + row + sunk, old, "R"); all.line(17, 17 + row + sunk, new, "E") } }
            if s < 14 { all.put(pencil, 17 + min(3, s < 8 ? old : new), (s < 8 ? 11 : 14) + sunk) }
        case .uses(.command):
            star(&all, blink(32, .right), .small)
            all.put(screen, 14, 12 + sunk)
            all.put(prompt, 16, 14 + sunk)
            let typed = [0, 1, 1, 2, 2, 3, 3, 3][t % 16 / 2]
            all.line(19, 18 + sunk, typed, "W")
            if t % 8 < 4, typed < 3 { all.dot(19 + typed, 18 + sunk, "E") }
        case .uses(.browser):
            let s = t % 24, first = u < 24, picture = first ? 16 : 20, words = first ? 20 : 16
            star(&all, blink(40, .right), .small)
            all.put(window, 14, 13 + sunk)
            if s < 8 { all.line(15, 15 + sunk, (s / 2 + 1) * 2, "m") }
            if s > 7 { for row in 0 ..< 3 { all.line(picture, 17 + row + sunk, first ? 3 : 2, row == 2 ? (first ? "E" : "O") : (first ? "C" : "Y")) } }
            if s > 9 { all.line(words, 17 + sunk, first ? 2 : 3, "l") }
            if s > 11 { all.line(words, 19 + sunk, first ? 2 : 3, "l") }
        case .failed(let thing):
            // The thing that failed has the frame and the cross. The star does nothing.
            star(&all, .right, .small)
            let red: [Character: Character] = ["b": "R"], dark: [Character: Character] = ["R": "r"]
            switch thing {
            case .reading, .editing:
                all.put(page, 15, 10 + sunk, in: red)
                all.put(cross, 17, 14 + sunk, in: dark)
            case .browser:
                all.put(window, 14, 13 + sunk, in: red)
                all.line(14, 14 + sunk, 10, "R")
                all.put(cross, 16, 15 + sunk, in: dark)
            case .command:
                all.put(screen, 14, 12 + sunk, in: red)
                all.put(cross, 16, 14 + sunk)
            }
        case .writes:
            let count = min(26, t % 24 / 2 * 3)
            if sunk == 0 {
                all.put(speech, 10, 0)
                for (row, most) in [10, 10, 6].enumerated() { all.line(12, 1 + row * 2, max(0, min(most, count - row * 10)), "v") }
            } else {
                all.line(12, 7, 3, "V")
                all.dot(12, 8, "V")
            }
            star(&all, blink(28, .ahead), .flat)
        case .compacts:
            let s = (t + 10) % 24, tall = s < 6 ? 9 : s < 8 ? 7 : s < 10 ? 5 : 3
            star(&all, blink(40, s < 6 || s > 19 ? .right : .downRight), s > 5 && s < 20 ? .flat : .small)
            let rows = switch tall {
            case 9: [9, 0, 7, 0, 9, 0, 6, 0, 8]
            case 7: [9, 0, 8, 9, 0, 7, 9]
            case 5: [9, 9, 8, 9, 9]
            default: [9, 9, 9]
            }
            for (row, count) in rows.enumerated() { all.line(15, 22 - tall + row + sunk, count, tall == 3 ? "h" : "V") }
            let top = 22 - (s > 19 ? 9 : s > 17 ? 6 : tall) - 2 + sunk
            all.line(15, top, 9, "b")
            all.line(15, top + 1, 9, "n")
            for up in 1 ... 3 { all.dot(19, top - up, "b") }
            all.line(17, top - 4, 5, "b")
        case .asks:
            let up = t < hops.count ? hops[t] : 0
            star(&all, .ahead, .small, up: up)
            all.put(mark, 17, 4 - min(1, up))
        case .finished:
            let hopping = t < hops.count
            star(&all, hopping ? .happy : .ahead, hopping ? .laugh : .small, up: hopping ? hops[t] : 0)
            all.put(tick, 15, 15 + sunk)
        case .wentWrong:
            star(&all, .right, .flat, up: -1, dim: true)
            all.put(sign, 15, 10 + sunk)
        case .waitsTurn:
            star(&all, .right, .flat)
            all.put(clock, 15, 11 + sunk)
        case .waitsForCrew:
            star(&all, .left, .small)
        case .rests:
            star(&all, blink(22, .ahead), .small)
        case .asleep:
            guard t >= 6 else { star(&all, .ahead, .small); break }
            star(&all, .shut, t < 10 ? .small : .round, up: t < 10 ? 0 : -1)
            if t >= 14 { all.put(zSmall, 12, 7) }
            if t >= 20 { all.put(zBig, 16, 1) }
        }
        return all
    }

    /// A small one, with its sign over it. `sunk`: how many rows of it are still behind the card's edge.
    static func small(_ state: AsterCrew.State, shut: Bool = false, sunk: Int = 0) -> AsterCells {
        var all = AsterCells(smallWide, smallHigh)
        let y = 6 + sunk, failed = state == .failed
        all.put(little, 0, y, in: failed ? dimmed : [:])
        for x in [3, 5] {
            if !shut, !failed { all.dot(x, y + 4, "K") }
            all.dot(x, y + 5, "K")
        }
        if state == .asks { all.put(smallMark, 4, 0) }
        if failed { all.put(cross, 2, 0) }
        return all
    }

    /// How many more are at work: "+5", and "+99" at the most.
    static func count(_ more: Int) -> AsterCells {
        let letters = Array("+\(min(more, 99))")
        var all = AsterCells(letters.count * 4 - 1, smallHigh)
        for (place, letter) in letters.enumerated() { all.put(digits[letter] ?? [], place * 4, 9) }
        return all
    }
}

/// How an act is told in time. Every picture stands for `picture` seconds at least; what is the same as the one before it is no
/// new picture. Nothing at work changes faster than every second one.
enum AsterFilm {
    static let picture: TimeInterval = 0.15
    /// The picture an act stands still in: for Reduce Motion, and once it has moved.
    static let still = 21
    /// A round of an act at work, in pictures, the blink in it.
    static let round = 48
    /// The rows of a thing that are still behind the card's edge as it comes up, and as it goes back.
    static let coming = [8, 4], going = 6
    /// The same for a small one, which goes back as it came.
    static let rises = [6, 3]
    /// The picture a round begins with: the press begins open.
    static func first(_ act: AsterAct) -> Int { act == .compacts ? 14 : 0 }

    static func still(_ act: AsterAct) -> AsterCells { AsterArt.big(act, still) }

    /// The round of an act at work, from the picture it begins with. Empty for an act that stands still.
    static func round(_ act: AsterAct) -> [AsterCells] {
        guard act.moves else { return [] }
        return (0 ..< round).map { AsterArt.big(act, first(act) + $0) }
    }

    /// Whether the thing of the act before goes back first. What the person has to know doesn't wait for it, and a step's thing
    /// stays where it is as its frame turns red.
    static func goes(_ before: AsterAct?, for act: AsterAct) -> Bool {
        guard let before, before.holds, !act.urgent else { return false }
        return before.thing == nil || before.thing != act.thing
    }

    /// What is shown once as an act takes the place of another, before it stands still or its round goes on. `from`: the act
    /// before it, and the picture that one was at. The pictures of the coming are the round's own, so that it goes on from them.
    static func entrance(_ act: AsterAct, from before: (act: AsterAct, picture: Int)?, hops: Bool) -> [AsterCells] {
        // What the person has to know is there at once.
        if act == .asks { return hops ? AsterArt.hops.indices.map { AsterArt.big(act, $0) } : [] }
        if act == .wentWrong { return [] }
        let same = before?.act.thing != nil && before?.act.thing == act.thing
        var pictures: [AsterCells] = []
        if let before, goes(before.act, for: act) { pictures.append(AsterArt.big(before.act, before.picture, sunk: going)) }
        let comes = act.holds && !same ? coming : []
        let own = switch act {
        case .finished: hops ? AsterArt.hops.count : 0
        case .rests: 24
        case .asleep: still + 1
        default: 0
        }
        for t in 0 ..< max(comes.count, own) {
            pictures.append(AsterArt.big(act, own > 0 || act.moves ? first(act) + t : still, sunk: t < comes.count ? comes[t] : 0))
        }
        return pictures
    }

    /// Where an act's pictures have something, all of its round together. Its two hops are not in it: they are over soon.
    static func outline(_ act: AsterAct) -> AsterCells { round(act).reduce(still(act).outline) { $0.with($1) } }

    /// The round in which one small star after the other blinks, `every` pictures apart: this one at its place's turn.
    static let every = 16, blinks = 96
    static func blink(place: Int) -> [AsterCells] {
        (0 ..< blinks).map { AsterArt.small(.works, shut: $0 / 2 == place * every / 2 + 3) }
    }
}
