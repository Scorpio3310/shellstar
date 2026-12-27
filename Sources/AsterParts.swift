import Foundation

// The big star, its things and the small ones as they move: in parts, each at a place of its own (AsterMotion.swift). A part's pictures
// are put together here from the letters (AsterPieces.swift). None is ever turned or scaled: what a part does, its place does.

/// What a part looks like. Whoever shows it draws it once, when it is first needed.
enum AsterPicture: Hashable, Sendable {
    enum Eyes: Sendable { case open, half, shut, happy, sleeps, winces }
    /// A small star. `cross`: how much of the cross of a failed one is struck, two strokes in all.
    struct Small: Hashable, Sendable {
        enum Body: Sendable { case rests, waves, hangs }
        var body = Body.rests, lid = 0, look = 0, glad = false, dim = false, sign = false, cross = 0
    }

    /// The trunk with its lower arms and mouth. A hand's place goes from 0, up, to 4, forward. The feet carry the last two rows of the
    /// trunk, so that the body can rise from them.
    case body(AsterArt.Mouth, dim: Bool), left(Int, dim: Bool), right(Int, dim: Bool), feet(taps: Bool, dim: Bool), eyes(Eyes)
    /// The same as it glows for a moment: a shade lighter everywhere.
    indirect case glows(AsterPicture)
    /// The body in pieces, as its arms fold.
    case trunk(AsterArt.Mouth, dim: Bool), lowerLeft(dim: Bool), lowerRight(dim: Bool)
    /// The thought bubble grows from its puffs in two sizes. `stars`: none yet, a point, a flash or a star, each of five; `joins`: how many
    /// thirds of a line are there.
    case puffs, smallCloud(Int), cloud(sky: Int, stars: [Int], joins: [Int])
    case page, lines, marked(Int), lens(Int)
    /// `typed` cells of the new line are written, and it is plain up to so many quarters; the old one is red and wiped out so far.
    case sheet, fresh(version: Int, typed: Int, plain: Int, caret: Bool), old(version: Int, red: Int, away: Int), below
    case screen, text(typed: Int, caret: Bool, shown: [Int])
    case window, web(Int), thumb, bar
    case tail, smallBubble(Int), bubble, said(row: Int, step: Int)
    case block, stack(Int), press
    /// It is so many twelfths past.
    case clock(Int)
    case mark, tick(Int), spark(Int)
    case failed(AsterThing, Int), sign
    case streak(Int), dot, glint
    /// The stars of a turn's steps over the tick. `joined`: so many of the outer six are joined to the one in the middle; `bright`: so many shine more; `goes`: how far they
    /// have gone out, two steps in all.
    case sky(lit: Int, joined: Int, bright: Int, goes: Int)
    case z(Int)
    case small(Small)
}

extension AsterArt {
    private typealias P = AsterPieces

    /// Aster's own sign in the sky: one in the middle, and six around it.
    static let sevenStars: [(x: Int, y: Int)] = [(45, 15), (45, 4), (55, 9), (55, 21), (45, 26), (35, 21), (35, 9)]
    /// A part of the way across a line, in quarters.
    private static func quarters(_ count: Int) -> Int { [0, 7, 13, 20, 26][count] }
    private static let versions: [[Int]] = [[4, 7, 3], [4, 6, 5]]
    private static func bubble(_ wide: Int, _ high: Int, edge: Unicode.Scalar, fill: Unicode.Scalar, foot: Unicode.Scalar? = nil) -> AsterCells {
        var all = AsterCells(wide, high)
        for row in 0 ..< high {
            let near = min(row, high - 1 - row), inset = near == 0 ? 3 : near == 1 ? 1 : 0
            all.line(inset, row, wide - 2 * inset, near > 0 || row == 0 ? edge : foot ?? edge)
            if near > 0 { all.line(inset + 1, row, wide - 2 * inset - 2, fill) }
        }
        return all
    }
    private static func one(_ piece: AsterPiece, _ swap: AsterSwap? = nil) -> AsterCells {
        var all = AsterCells(piece.wide, piece.high)
        all.put(piece, 0, 0, swap)
        return all
    }
    private static func whole(_ wide: Int, _ high: Int, _ draw: (inout AsterCells) -> Void) -> AsterCells {
        var all = AsterCells(wide, high)
        draw(&all)
        return all
    }

    /// Parts put together to one picture of the box, each at its nearest whole cell.
    static func flat(_ parts: [AsterPart]) -> AsterCells {
        var all = AsterCells(wide, high)
        func near(_ value: Double) -> Int { Int(AsterMotion.near(value)) }
        for part in parts { all.put(cells(part.picture), near(part.x), near(part.y), inside: part.clip.map { (near($0.x), near($0.y), Int($0.wide), Int($0.high)) }) }
        return all
    }

    static func cells(_ picture: AsterPicture) -> AsterCells {
        switch picture {
        case .body(let mouth, let dim):
            return whole(starWide, 27) { all in
                let swap = dim ? dimmed : nil, piece = AsterArt.mouth(mouth)
                all.put(P.trunk, 5, 0, swap)
                all.put(P.lowerLeft, 0, 15, swap)
                all.put(P.lowerRight, 18, 15, swap)
                all.put(piece, 14 - (piece.wide - 1) / 2, mouth == .laugh ? 15 : 17)
            }
        case .glows(let picture):
            var all = AsterCells(cells(picture).wide, cells(picture).high)
            all.put(cells(picture), 0, 0, swap: "MhhHmM")
            return all
        case .trunk(let mouth, let dim):
            return whole(P.trunk.wide, P.trunk.high) { all in
                let piece = AsterArt.mouth(mouth)
                all.put(P.trunk, 0, 0, dim ? dimmed : nil)
                all.put(piece, 9 - (piece.wide - 1) / 2, mouth == .laugh ? 15 : 17)
            }
        case .lowerLeft(let dim): return one(P.lowerLeft, dim ? dimmed : nil)
        case .lowerRight(let dim): return one(P.lowerRight, dim ? dimmed : nil)
        case .left(let place, let dim): return one([P.leftUp, P.leftUpper, P.leftRest, P.leftLower, P.leftReach][place], dim ? dimmed : nil)
        case .right(let place, let dim): return one([P.rightUp, P.rightUpper, P.rightRest, P.rightLower, P.rightReach][place], dim ? dimmed : nil)
        case .feet(let taps, let dim):
            return whole(11, 5) { all in
                all.put(P.ankles, 0, 0, dim ? dimmed : nil)
                all.put(taps ? P.tapping : P.feet, 0, 2, dim ? dimmed : nil)
            }
        case .eyes(let eyes):
            let (left, right, down) = switch eyes {
            case .open: (P.eye, P.eye, 0)
            case .half: (P.eyesHalf, P.eyesHalf, 2)
            case .shut: (P.eyesShut, P.eyesShut, 3)
            case .happy: (P.eyesHappy, P.eyesHappy, 1)
            case .sleeps: (P.eyesSleeps, P.eyesSleeps, 3)
            case .winces: (P.winceLeft, P.winceRight, 0)
            }
            return whole(15, 5) { all in
                all.put(left, 0, down)
                all.put(right, 11, down)
            }

        case .puffs:
            return whole(7, 6) { all in
                all.line(0, 4, 2, "a", rows: 2)
                all.put(P.puff, 3, 0)
            }
        case .smallCloud(let size): return size == 0 ? bubble(12, 7, edge: "a", fill: "D") : bubble(23, 11, edge: "a", fill: "D")
        case .cloud(let sky, let stars, let joins):
            return whole(34, 15) { all in
                let sky = skies[sky]
                all.put(P.cloud, 0, 0)
                for (line, thirds) in zip(sky.lines, joins) {
                    let from = sky.at[line.0], to = sky.at[line.1], steps = max(abs(to.x - from.x), abs(to.y - from.y))
                    func at(_ from: Int, _ to: Int, _ step: Int) -> Int { Int((Double(from) + Double((to - from) * step) / Double(steps) + 0.5).rounded(.down)) }
                    for step in 1 ..< max(1, steps) where Double(step) < Double(steps * thirds) / 3 { all.dot(at(from.x, to.x, step), at(from.y, to.y, step), "d") }
                }
                for ((x, y), state) in zip(sky.at, stars) {
                    switch state {
                    case 0: all.dot(x, y, "d")
                    case 1: all.dot(x, y, "L")
                    case 2: all.put(P.bright, x - 2, y - 2)
                    default: all.put(P.lit, x - 1, y - 1)
                    }
                }
            }

        case .page: return one(P.page)
        case .lines:
            return whole(14, 72) { all in
                for row in 0 ..< 18 { all.words(0, row * 4, [(lines[row % 9].0, "l"), (min(lines[row % 9].1, 13 - lines[row % 9].0), "l")], most: 13) }
            }
        case .marked(let row):
            return whole(15, 4) { all in
                all.line(0, 0, 15, "Z", rows: 4)
                all.words(2, 1, [(lines[row].0, "n"), (min(lines[row].1, 13 - lines[row].0), "n")], most: 13)
            }
        case .lens(let step):
            return whole(18, 13) { all in
                let under = whole(18, 13) { $0.words(16 - step * 2, 5, [(3, "n"), (5, "n"), (2, "n"), (4, "n")], rows: 3) }
                all.put(P.lens, 0, 0)
                all.put(under.part(7, 5, 9, 3), 7, 5, from: 0, rows: 3)
            }

        case .sheet:
            return whole(28, 27) { all in
                all.put(P.sheet, 0, 0)
                for row in 0 ..< 6 { all.line(2, 2 + row * 4, 2, "l") }
                all.words(7, 2, code[0])
            }
        case .fresh(let version, let typed, let plain, let caret):
            return whole(26, 4) { all in
                let words = versions[version], from = quarters(plain)
                paper(&all, words)
                let green = whole(26, 4) { all in
                    all.line(0, 0, 26, "u", rows: 4)
                    all.line(1, 1, 3, "G")
                    all.line(2, 0, 1, "G", rows: 3)
                    all.words(6, 1, words.map { ($0, "G") }, most: typed)
                    if caret { all.line(7 + typed, 0, 2, "G", rows: 4) }
                }
                all.put(green.part(from, 0, 26 - from, 4), from, 0, from: 0, rows: 4)
            }
        case .old(let version, let red, let away):
            return whole(26, 4) { all in
                let words = versions[version], from = quarters(away), to = quarters(red)
                paper(&all, away < 4 ? words : [])
                let marked = whole(26, 4) { all in
                    all.line(0, 0, 26, "x", rows: 4)
                    all.line(1, 1, 3, "r")
                    all.words(6, 1, words.map { ($0, "r") })
                }
                if to > from { all.put(marked.part(from, 0, to - from, 4), from, 0, from: 0, rows: 4) }
                all.line(0, 0, from, "W", rows: 4)
                all.line(0, 0, min(4, from), "q", rows: 4)
            }
        case .below:
            return whole(26, 17) { all in
                all.line(0, 0, 26, "W", rows: 17)
                all.line(0, 0, 4, "q", rows: 17)
                for row in 0 ..< 4 {
                    all.line(1, 1 + row * 4, 2, "l")
                    all.words(6, 1 + row * 4, code[row + 2])
                }
            }

        case .screen: return one(P.screen)
        case .text(let typed, let caret, let shown):
            return whole(26, 36) { all in
                all.put(P.prompt, 2, 2)
                all.words(7, 3, [(6, "W"), (6, "W")], most: typed)
                if caret { all.line(7 + typed + (typed > 0 ? 1 : 0), 2, 2, "E", rows: 5) }
                for (row, thirds) in shown.enumerated() { all.words(2, 9 + row * 3, output[row], most: thirds * 8) }
                all.put(P.prompt, 2, 29)
                all.line(7, 29, 2, "E", rows: 5)
            }

        case .window:
            return whole(28, 25) { all in
                all.put(P.browser, 0, 0)
                all.line(14, 2, 7, "l", rows: 2)
            }
        case .web(let part): return whole(26, 40) { $0.put(web, 0, 0, from: 0, rows: [5, 16, 40][part - 1]) }
        case .thumb: return whole(1, 7) { $0.line(0, 0, 1, "b", rows: 7) }
        case .bar: return whole(26, 2) { $0.line(0, 0, 26, "m", rows: 2) }

        case .tail: return one(P.tail)
        case .smallBubble(let size): return size == 0 ? bubble(12, 6, edge: "V", fill: "V") : bubble(24, 10, edge: "V", fill: "V", foot: "U")
        case .bubble:
            return whole(39, 17) { all in
                all.put(P.tail, 0, 13)
                all.put(P.speech, 3, 0)
                all.put(P.tail, 0, 13, rows: 0 ..< 1)
            }
        case .said(let row, let step):
            return whole(30, 14) { all in
                let first = max(0, row - 3)
                for n in first ... row {
                    let words: Words = talk[n % 6].enumerated().map { ($1, $0 == 1 && n % 3 == 1 ? "m" : "v") }
                    all.words(0, (n - first) * 4, words, most: n < row ? .max : (29 * step * 2 + 8) / 16)
                }
            }

        case .block:
            return whole(26, 12) { all in
                all.line(1, 0, 24, "h")
                all.line(0, 1, 26, "M", rows: 11)
                all.line(0, 1, 1, "h", rows: 10)
                all.line(25, 1, 1, "m", rows: 11)
                all.words(3, 3, [(8, "h"), (11, "h")], rows: 1)
                all.words(3, 6, [(12, "h"), (6, "h")], rows: 1)
                all.words(3, 9, [(5, "h"), (9, "h")], rows: 1)
            }
        case .stack(let tall):
            return whole(26, tall) { all in
                for n in 0 ..< 6 {
                    let ink: Unicode.Scalar = n % 2 == 1 ? "U" : "V"
                    all.words(0, (n * (tall - 2) * 2 + 5) / 10, [(stack[n] - 6, ink), (5, ink)])
                }
            }
        case .press: return one(P.slab)

        case .clock(let twelfths):
            return whole(21, 27) { all in
                all.put(P.bell, 0, 0)
                all.put(P.bell, 14, 0)
                all.line(9, 1, 3, "j", rows: 2)
                all.line(2, 22, 3, "j", rows: 4)
                all.line(16, 22, 3, "j", rows: 4)
                all.put(P.clock, 0, 3)
                for (x, y) in [(10, 6), (17, 13), (10, 20), (3, 13)] { all.dot(x, y, "n") }
                all.line(10, 8, 2, "K", rows: 7)
                all.line(10, 13, 5, "K", rows: 2)
                let angle = Double(twelfths) * .pi / 6
                for n in 1 ..< 7 { all.dot(Int((10.3 + sin(angle) * Double(n) + 0.5).rounded(.down)), Int((13.3 - cos(angle) * Double(n) + 0.5).rounded(.down)), "R") }
                all.line(10, 13, 2, "R", rows: 2)
            }

        case .mark: return one(P.mark)
        case .tick(let part): return whole(P.tick.wide, P.tick.high) { $0.put(P.tick, 0, 0) { x, _ in x < [5, 9, 15, 22][part] } }
        case .spark(let size):
            return whole(5, 5) { all in
                switch size {
                case 0: all.put(P.spark, 0, 0)
                case 1: all.put(P.glint, 1, 1)
                default: all.dot(2, 2, "Y")
                }
            }
        case .failed(let thing, let strokes):
            let (piece, x, y) = switch thing {
            case .command: (P.screen, 9, 5)
            case .reading: (P.page, 6, 11)
            case .editing: (P.sheet, 11, 9)
            case .browser: (P.browser, 9, 10)
            }
            return whole(piece.wide, piece.high) { all in
                all.put(piece, 0, 0, thing == .reading || thing == .editing ? reddened : reddenedBar)
                all.put(P.cross, x, y, thing == .command ? nil : "Rr") { x, y in strokes > 0 && abs(x - y) < 2 || strokes > 1 && abs(8 - x - y) < 2 }
            }
        case .sign:
            return whole(P.sign.wide, P.sign.high) { all in
                all.put(P.sign, 0, 0)
                all.put(P.cross, 5, 5, "Rw")
            }

        case .streak(let wide): return whole(wide, 1) { $0.line(0, 0, wide, wide > 1 ? "Y" : "g") }
        case .sky(let lit, let joined, let bright, let goes):
            return whole(30, 32) { all in
                for n in 1 ..< 7 where n <= joined && goes == 0 { all.join((15, 15), (sevenStars[n].x - 30, sevenStars[n].y), "M") }
                for (n, (x, y)) in sevenStars.enumerated() where n < lit {
                    if goes > 1 { all.dot(x - 30, y, "Y") } else if n < bright, goes == 0 { all.put(P.bright, x - 32, y - 2, "LY") } else { all.put(P.lit, x - 31, y - 1, "LY") }
                }
            }
        case .dot: return whole(3, 3) { $0.dot(1, 1, "Y") }
        case .glint: return one(P.glint)
        case .z(let size): return size == 0 ? whole(P.zSmall.wide, P.zSmall.high) { $0.line(2, 2, 2, "g", rows: 2) } : one(size == 1 ? P.zSmall : P.zBig)

        case .small(let small):
            return whole(smallWide, smallHigh) { all in
                let head = 12 + (small.dim ? 7 : 6)
                all.put(small.body == .rests ? P.littleRest : small.body == .waves ? P.littleWaves : P.littleHangs, 0, 12, small.dim ? dimmed : nil)
                for x in [5, 10] {
                    if small.glad { all.line(x, head + 1, 2, "K") } else if small.lid == 2 { all.line(x + small.look, head + 2, 2, "K") } else if small.lid == 1 {
                        all.line(x + small.look, head + 1, 2, "K", rows: 2)
                    } else { all.put(P.littleEye, x + small.look, head, small.dim ? "wK" : nil) }
                }
                if small.dim { all.line(7, 23, 3, "K") } else { for (x, y) in [(7, 22), (9, 22), (8, 23)] { all.dot(x, y, "K") } }
                if small.sign { all.put(P.littleMark, 7, 2) }
                if small.cross > 0 { all.put(P.littleCross, 5, 5) { x, y in small.cross > 1 || abs(Double(x - y) - 0.5) < 1.6 } }
            }
        }
    }
    /// A line of the sheet as it stands when it is neither old nor new.
    private static func paper(_ all: inout AsterCells, _ words: [Int]) {
        all.line(0, 0, 26, "W", rows: 4)
        all.line(0, 0, 4, "q", rows: 4)
        all.line(1, 1, 2, "l")
        all.words(6, 1, zip(words, ["l", "C", "l"] as [Unicode.Scalar]).map { ($0, $1) })
    }
}
