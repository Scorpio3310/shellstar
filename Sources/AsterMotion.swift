import Foundation

// How Aster moves. The big star and its thing are a few parts each. A part's picture changes in steps, and its place is a formula of the
// time since the act began: no chance, nothing added up from picture to picture. So every place is known for every moment, an act can
// be cut off anywhere, and the next one goes on from there. On the screen a place is rounded to a whole pixel. This is a translation
// of the page aster4.html, and a check holds the two together.

/// A part at a moment: its picture, and where its top left cell is in the big star's box of 60 by 44 cells.
struct AsterPart: Equatable, Sendable {
    enum Name: String, CaseIterable, Sendable {
        case body, left, right, feet, eyes
        /// The body in two pieces more, as its arms fold.
        case trunk, lowerLeft, lowerRight
        case puffs = "thinks.puffs", cloud = "thinks.cloud"
        case page = "reads.page", lines = "reads.lines", marked = "reads.marked", lens = "reads.lens"
        case sheet = "edits.sheet", fresh = "edits.new", old = "edits.old", below = "edits.below"
        case screen = "runs.screen", text = "runs.text"
        case window = "browses.window", web = "browses.page", thumb = "browses.thumb", bar = "browses.bar"
        case tail = "writes.tail", bubble = "writes.bubble", said = "writes.lines"
        case block = "compacts.block", stack = "compacts.stack", press = "compacts.press"
        case clock = "waits.clock", mark = "asks.mark", tick = "done.tick", sign = "wrong.sign"
        case spark0 = "done.spark0", spark1 = "done.spark1", spark2 = "done.spark2", spark3 = "done.spark3", spark4 = "done.spark4"
        case spark5 = "done.spark5", spark6 = "done.spark6", spark7 = "done.spark7", spark8 = "done.spark8"
        case failedCommand = "runs.failed", failedPage = "reads.failed", failedSheet = "edits.failed", failedWindow = "browses.failed"
        case streak1 = "shooting.tail1", streak2 = "shooting.tail2", streak3 = "shooting.tail3", streak4 = "shooting.tail4", falling = "shooting.star"
        case z0 = "sleeps.z0", z1 = "sleeps.z1"
        case small0, small1, small2, small3, small4
        /// What flies from a small one to the big one, and shines as it is caught.
        case sky
        case gift, ray0, ray1, ray2
        /// A helper as it falls, with its tail, and what flies up where it lands.
        case fall, trail1, trail2, trail3, trail4, trail5, bit0, bit1, bit2, bit3

        static let sparks: [Name] = [.spark0, .spark1, .spark2, .spark3, .spark4, .spark5, .spark6, .spark7, .spark8]
        static let streaks: [Name] = [.streak1, .streak2, .streak3, .streak4]
        static let smalls: [Name] = [.small0, .small1, .small2, .small3, .small4]
        static let rays: [Name] = [.ray0, .ray1, .ray2]
        /// It flies over the whole row, and not in the big star's box.
        static let trails: [Name] = [.trail1, .trail2, .trail3, .trail4, .trail5], bits: [Name] = [.bit0, .bit1, .bit2, .bit3]
        var flies: Bool { self == .gift || self == .fall || Self.trails.contains(self) || Self.bits.contains(self) }
    }
    /// Where a part is cut off, in cells of the box: text runs inside its screen.
    struct Clip: Equatable, Sendable { var x: Double, y: Double, wide: Double, high: Double }

    var name: Name, picture: AsterPicture
    var x: Double, y: Double
    var clip: Clip?
    /// It flies behind the star.
    var behind = false
    init(_ name: Name, _ picture: AsterPicture, _ x: Double, _ y: Double, clip: Clip? = nil, behind: Bool = false) {
        (self.name, self.picture, self.x, self.y, self.clip, self.behind) = (name, picture, x, y, clip, behind)
    }
}

/// How the star stands at a moment, in numbers. It never turns.
struct AsterStance: Equatable, Sendable {
    var x = 0.0
    /// So many cells off the ground. `hang`: its feet are let down in the air.
    var up = 0.0, hang = 0.0
    /// The body so much lower on its feet; below nought it rises from them, by two cells at the most.
    var dip = 0.0
    /// Its hands, from 0, up, to 4, forward; `sag`: how far they are behind the body's move.
    var right = 2.0, left = 2.0, sag = 0.0
    var lookX = 0.0, lookY = 0.0
    /// 0 open, 1 half shut, 2 shut.
    var lid = 0
    var eyes = AsterPicture.Eyes.open, mouth = AsterArt.Mouth.small
    var dim = false, taps = false
    /// How far each arm is folded in, like a flower's leaves as it shuts: from nought to one.
    struct Folds: Equatable, Sendable {
        var right = 0.0, left = 0.0, lowerRight = 0.0, lowerLeft = 0.0
        static let shut = Folds(right: 1, left: 1, lowerRight: 1, lowerLeft: 1)
    }
    var folds = Folds()

    /// The numbers that glide from one stance to another. The rest is another picture, and there at once.
    static let glides: [WritableKeyPath<AsterStance, Double> & Sendable] = [\.x, \.up, \.dip, \.right, \.left, \.sag, \.lookX, \.lookY]
    func gliding(to other: AsterStance, _ part: Double) -> AsterStance {
        var now = other
        for number in Self.glides { now[keyPath: number] = AsterMotion.mix(self[keyPath: number], other[keyPath: number], part) }
        return now
    }
    /// Where its right hand ends, for what it holds: the magnifier hangs on it.
    var grip: (x: Double, y: Double) {
        (x + AsterMotion.track(right, [.init(0, 26), .init(1, 26, .even), .init(2, 27, .even), .init(3, 28, .even), .init(4, 29, .even)]), 17 + 2 * right + dip + sag)
    }
    /// Its five parts, the ones behind first.
    var parts: [AsterPart] {
        let ground = 14 - up, y = ground + dip
        func hand(_ place: Double) -> (Int, Double) { let near = max(0, min(4, Int(AsterMotion.near(place)))); return (near, (place - Double(near)) * 2 + sag) }
        let (l, leftOff) = hand(left), (r, rightOff) = hand(right)
        let shown: AsterPicture.Eyes = eyes != .open || lid == 0 ? eyes : lid == 1 ? .half : .shut
        if folds != Folds() {
            // An arm that is folded more than half is one that is up: it lies closer.
            let up = (left: folds.left > 0.5, right: folds.right > 0.5)
            return [AsterPart(.lowerLeft, .lowerLeft(dim: dim), x + folds.lowerLeft * 7, y + 15 - folds.lowerLeft * 4),
                    AsterPart(.lowerRight, .lowerRight(dim: dim), x + 18 - folds.lowerRight * 7, y + 15 - folds.lowerRight * 4),
                    AsterPart(.left, .left(up.left ? 0 : l, dim: dim), x + (up.left || l == 0 ? 1 : 0) + folds.left * 6, y + (up.left ? 0 : Double(l * 2) + leftOff) + folds.left * 4),
                    AsterPart(.right, .right(up.right ? 0 : r, dim: dim), x + 18 - folds.right * 6, y + (up.right ? 0 : Double(r * 2) + rightOff) + folds.right * 4),
                    AsterPart(.trunk, .trunk(mouth, dim: dim), x + 5, y),
                    AsterPart(.feet, .feet(taps: taps, dim: dim), x + 9, ground + 25 + hang),
                    AsterPart(.eyes, .eyes(shown), x + 7 + lookX, y + 10 + lookY)]
        }
        return [AsterPart(.body, .body(mouth, dim: dim), x, y),
                AsterPart(.left, .left(l, dim: dim), x + (l == 0 ? 1 : 0), y + Double(l * 2) + leftOff),
                AsterPart(.right, .right(r, dim: dim), x + 18, y + Double(r * 2) + rightOff),
                AsterPart(.feet, .feet(taps: taps, dim: dim), x + 9, ground + 25 + hang),
                AsterPart(.eyes, .eyes(shown), x + 7 + lookX, y + 10 + lookY)]
    }
}

/// What goes on for a while: an act of the chat, or something that comes once in between.
enum AsterScene: Hashable, Sendable {
    case rest, thinks, reads, edits, runs, browses, writes, compacts, waits, asks, wave, done, fails(AsterThing), wrong, round, stretch, shooting, sleeps
    /// It waits for its agents, and looks at them.
    case watches
    /// It greets a new version in the Software Update window: its hand is up, and waves now and then.
    case hello

    enum Bubble: Sendable { case cloud, speech }
    struct Times: Sendable {
        /// After so long its thing begins again. For so long hands, eyes and mouth play along: whole rounds, about 20 seconds.
        var round = 0.0, lively = 0.0
        /// Once the star is calm its thing stands still at these times of its round, each for so long: short glides and long pauses.
        var rests: [(at: Double, long: Double)] = []
        /// How the star stands once it is calm. Nil where nothing gets calm.
        var calm: AsterStance?
        /// How long a round is then, where `rests` doesn't say it.
        var calmRound: Double?
        /// How long it takes where it comes once.
        var once: Double?
        /// It has a thing that comes up from behind the card's edge, or a bubble that grows.
        var holds = false, bubble: Bubble?
        /// The person has to know: it doesn't wait for anything.
        var urgent = false

        var calmLong: Double { calmRound ?? round + rests.reduce(0) { $0 + $1.long } }
    }
    private static func looking(_ x: Double, _ y: Double = 0, mouth: AsterArt.Mouth = .small) -> AsterStance {
        var one = AsterStance()
        (one.lookX, one.lookY, one.mouth) = (x, y, mouth)
        return one
    }
    var times: Times {
        switch self {
        case .rest: Times(round: 11.4, lively: 22.8, calm: AsterStance())
        case .thinks: Times(round: 9.6, lively: 19.2, rests: [(3.9, 3), (8.7, 3)], calm: Self.looking(1, -1), holds: true, bubble: .cloud)
        case .reads: Times(round: 10.8, lively: 21.6, calm: Self.looking(1), calmRound: 18, holds: true)
        case .edits: Times(round: 12, lively: 24, rests: [(0.2, 1.2), (3.3, 1.8), (5.2, 1.2), (6.2, 1.2), (9.3, 1.8), (11.2, 1.2)], calm: Self.looking(1), holds: true)
        case .runs: Times(round: 4.8, lively: 19.2, rests: [(1.6, 1.6), (4, 5)], calm: Self.looking(1), holds: true)
        case .browses: Times(round: 7, lively: 21, rests: [(1.5, 3), (2.6, 2.4), (3.6, 2.4), (4.6, 3)], calm: Self.looking(1), holds: true)
        case .writes: Times(round: 7.2, lively: 21.6, rests: (1 ... 6).map { (Double($0) * 1.2 - 0.1, 2) }, calm: AsterStance(), holds: true, bubble: .speech)
        case .compacts: Times(round: 5.4, lively: 21.6, rests: [(0.2, 4), (1.99, 1.2), (3.3, 7)], calm: Self.looking(1), holds: true)
        case .waits: Times(round: 9.6, lively: 19.2, calm: Self.looking(1, mouth: .flat), holds: true)
        case .hello: Times(round: 4.8, lively: 19.2, calm: { var one = AsterStance(); one.right = 0; return one }())
        case .watches: Times(round: 24, lively: 24, calm: Self.looking(-1, 0.67))
        case .asks: Times(once: 1.6, urgent: true)
        case .wave: Times(once: 2.4)
        case .done: Times(once: 1.9, holds: true, urgent: true)
        case .fails: Times(once: 1.5)
        case .wrong: Times(once: 0.5, urgent: true)
        case .round, .shooting: Times(once: 3)
        case .stretch: Times(once: 2.6)
        case .sleeps: Times(round: 3.8, lively: 60, calm: { var one = AsterStance(); (one.dip, one.folds, one.eyes, one.mouth) = (2, .shut, .sleeps, .round); return one }())
        }
    }
}

enum AsterMotion {
    /// A thing comes up in front in this time, and goes down behind the one that comes in that; and the star glides from one stance to
    /// the next.
    static let rises = 0.46, goes = 0.3, turns = 0.3
    /// By then all of that is over; and where it wakes, once its arms have opened too.
    static func passes(_ from: AsterStance) -> Double { from.folds == AsterStance.Folds() ? 0.5 : 1.1 }
    /// After the first 20 seconds it is calm. The one place that decides it: false, and hands and eyes play for as long as an act lasts.
    static let calms = true

    // MARK: Curves

    enum Curve: Sendable {
        /// Begins and ends softly; begins fast; begins slowly and speeds up; goes 4 in 100 over its place and comes back; and none.
        case soft, quick, heavy, settle, even
        func callAsFunction(_ p: Double) -> Double {
            switch self {
            case .soft: p * p * (3 - 2 * p)
            case .quick: 1 - (1 - p) * (1 - p) * (1 - p)
            case .heavy: p * p
            case .settle: p >= 1 ? 1 : p <= 0 ? 0 : 1 - exp(-7 * p) * cos(6 * p)
            case .even: p
            }
        }
    }
    /// At a time a value, and the curve into it.
    struct Key: Sendable {
        var at: Double, value: Double, curve: Curve
        init(_ at: Double, _ value: Double, _ curve: Curve = .soft) { (self.at, self.value, self.curve) = (at, value, curve) }
    }
    static func track(_ s: Double, _ keys: [Key]) -> Double {
        var last = keys[0]
        if s <= last.at { return last.value }
        for key in keys.dropFirst() {
            if s < key.at { return mix(last.value, key.value, key.curve((s - last.at) / (key.at - last.at))) }
            last = key
        }
        return last.value
    }
    static func mix(_ a: Double, _ b: Double, _ p: Double) -> Double { a + (b - a) * p }
    static func clamp(_ p: Double) -> Double { p < 0 ? 0 : p > 1 ? 1 : p }
    private static func between(_ s: Double, _ from: Double, _ to: Double) -> Bool { s >= from && s < to }
    private static func rest(_ s: Double, _ of: Double) -> Double { s.truncatingRemainder(dividingBy: of) }
    /// The nearest whole one, a half up.
    static func near(_ value: Double) -> Double { (value + 0.5).rounded(.down) }
    private static func whole(_ value: Double) -> Int { Int(value.rounded(.down)) }
    /// How many steps of so long have begun, `most` of them at the most.
    private static func steps(_ s: Double, _ each: Double, most: Int) -> Int { min(most, max(0, Int((s / each).rounded(.up)))) }
    /// Up by so many cells and back, on a way like a thrown ball's.
    private static func arc(_ s: Double, _ from: Double, _ long: Double, _ high: Double) -> Double {
        between(s, from, from + long) ? high * 4 * ((s - from) / long) * (1 - (s - from) / long) : 0
    }
    /// One breath is a whole cell up and back. A round holds a whole number of them.
    private static func breath(_ s: Double, _ round: Double) -> Double { 0.5 - 0.5 * cos(s / (round / max(1, near(round / 3.8))) * 2 * .pi) }
    /// It blinks at times of its own, sometimes twice, and the list begins again after 24 seconds.
    static let blinks = [1.9, 5.3, 5.62, 10.1, 13.4, 17.9, 20.6, 20.92]
    static func lid(_ s: Double, _ shift: Double = 0) -> Int {
        let u = rest(rest(s + shift, 24) + 24, 24)
        for at in blinks where between(u, at, at + 0.2) { return u - at < 0.05 || u - at >= 0.15 ? 1 : 2 }
        return 0
    }

    // MARK: The star in each scene

    private static let keysAt: [(at: Double, count: Int)] = [(0.2, 3), (0.52, 3), (0.8, 2), (1.1, 3), (1.36, 2)], sends = 1.75, comesAt = [2.1, 2.34, 2.5, 2.9, 3.06, 3.36]
    private static let swipes = [2.0, 3, 4]
    private static let mouths: [AsterArt.Mouth] = [.talks, .round, .small, .talks, .small, .round, .talks, .small]

    /// A crouch, a jump, a landing that gives, a smaller jump. Its hands come behind the body.
    private static func hop(_ s: Double, _ high: Double) -> AsterStance {
        var one = AsterStance()
        one.up = arc(s, 0.2, 0.44, high) + arc(s, 0.9, 0.3, high * 0.45)
        one.hang = between(s, 0.24, 0.6) || between(s, 0.94, 1.16) ? 1 : 0
        one.dip = track(s, [.init(0, 0), .init(0.14, 3), .init(0.2, -1, .heavy), .init(0.62, -1), .init(0.7, 2, .quick), .init(0.84, 1), .init(0.9, -1, .heavy), .init(1.18, 0), .init(1.26, 1, .quick), .init(1.5, 0)])
        one.sag = track(s, [.init(0.18, 0), .init(0.28, 1.34), .init(0.44, 0), .init(0.62, -1.34), .init(0.72, 1.34, .quick), .init(0.9, 0), .init(1, 0.67), .init(1.18, -1), .init(1.3, 1, .quick), .init(1.55, 0)])
        return one
    }

    /// How the star stands in a scene, as it plays.
    private static func plays(_ scene: AsterScene, _ s: Double) -> AsterStance {
        var one = AsterStance()
        switch scene {
        case .rest:
            one.dip = -breath(s, 11.4)
            one.lid = lid(s)

        case .thinks:
            // Its eyes go from star to star as they light up.
            let v = rest(s, 4.8), sky = AsterArt.skies[whole(rest(s, 9.6) / 4.8)], n = max(0, min(4, whole((v - 0.3) / 0.55)))
            func x(_ star: Int) -> Double { 0.34 + Double(sky.at[star].x) / 28 }
            one.lookX = v > 4.3 ? mix(x(4), x(0), Curve.soft(clamp((v - 4.3) / 0.4))) : mix(x(max(0, n - 1)), x(n), Curve.soft(clamp((v - 0.3 - Double(n) * 0.55) / 0.25)))
            one.lookY = -1
            one.lid = lid(s, 2)
            one.dip = -track(v, [.init(2.95, 0), .init(3.2, 1), .init(4, 1), .init(4.3, 0)]) - breath(s, 19.2)
            one.mouth = between(v, 3.05, 3.7) ? .round : .small

        case .reads:
            // The hand glides with the magnifier from line to line.
            let u = rest(s, 3.6), run = u < 3 ? clamp(rest(u, 1.1) / 0.8) : 0
            one.right = track(u, [.init(0.8, 0), .init(1.1, 2), .init(1.9, 2), .init(2.2, 4), .init(3, 4), .init(3.45, 0)])
            one.lookX = 0.67 + run * 0.67
            one.lookY = -1 + one.right / 2
            one.lid = lid(s, 7)
            one.dip = -breath(s, 21.6)

        case .edits:
            // It points at the old line, and taps as the new one is written.
            let u = rest(s, 6), writing = between(u, 1.25, 2.85), tap = writing ? abs(sin((u - 1.25) / 1.6 * .pi * 5)) : 0
            one.right = (u < 2.85 ? track(u, [.init(0, 2), .init(0.3, 4, .quick), .init(0.85, 4), .init(1.2, 3)])
                : track(u, [.init(2.85, 3), .init(3.15, 2), .init(3.4, 2), .init(3.6, 4, .quick), .init(3.75, 4), .init(4.1, 2)])) + tap
            one.lookX = writing ? 0.5 + clamp((u - 1.25) / 1.6) * 0.84 : 1
            one.lookY = track(u, [.init(1, 0), .init(1.25, 0.34), .init(3, 0.34), .init(3.3, 0)])
            one.lid = lid(s, 4)
            one.mouth = writing ? .flat : .small
            one.dip = track(u, [.init(2.9, 0), .init(3.05, 1), .init(3.35, 0)]) - breath(s, 24)

        case .runs:
            // Five taps, and a heavier one that sends the command.
            let u = rest(s, 4.8), typed = Double(keysAt.count { u > $0.at }) / 5
            one.right = track(u, [.init(0, 2), .init(0.08, 3), .init(1.5, 3), .init(1.62, 2), .init(sends, 4, .heavy), .init(sends + 0.08, 4), .init(sends + 0.4, 2)])
            for (at, _) in keysAt where between(u, at - 0.06, at + 0.2) { one.right = track(u, [.init(at - 0.06, 3), .init(at, 4, .heavy), .init(at + 0.04, 4), .init(at + 0.2, 3)]) }
            one.lookX = track(u, [.init(2, 0.5 + typed * 0.84), .init(2.3, 0.67), .init(4.4, 0.67), .init(4.7, 0.5)])
            one.lookY = track(u, [.init(1.9, 0), .init(2.3, 1), .init(4.3, 1), .init(4.6, 0)])
            one.lid = lid(s, 11)
            one.dip = track(u, [.init(sends - 0.1, 0), .init(sends, 1, .heavy), .init(sends + 0.25, 0)]) - breath(s, 19.2)

        case .browses:
            // It takes hold of the page and pushes it up, three times.
            let u = rest(s, 7)
            for at in swipes where between(u, at - 0.3, at + 0.7) { one.right = track(u, [.init(at - 0.3, 2), .init(at - 0.04, 3.7), .init(at + 0.36, 0.2), .init(at + 0.7, 2)]) }
            one.lookX = 1
            one.lookY = (one.right - 2) * 0.67
            one.lid = lid(s, 16)
            one.dip = (one.right - 2) * 0.4 - breath(s, 21)
            one.mouth = between(u, 0.75, 1.3) ? .round : .small

        case .writes:
            // It speaks in syllables, and rests between two lines.
            let v = rest(s, 1.2), row = whole(s / 1.2)
            one.left = row % 2 == 1 ? 2 : track(v, [.init(0, 2), .init(0.22, 0), .init(0.5, 0.6), .init(0.66, 0), .init(1, 2)])
            one.mouth = v < 0.95 ? mouths[whole(v / 0.12)] : .small
            one.lid = lid(s, 20)
            one.lookX = track(rest(s, 7.2), [.init(1.1, 0), .init(1.4, 0.67), .init(2.3, 0.67), .init(2.6, 0), .init(4.7, 0), .init(5, -0.67), .init(5.9, -0.67), .init(6.2, 0)])
            one.dip = -track(v, [.init(0, 0), .init(0.14, 1), .init(0.5, 0)])

        case .compacts:
            // It pulls the press down, leans on it with its knees, and lets go.
            let u = rest(s, 5.4), pressing = between(u, 1.3, 2)
            one.x = between(u, 1.5, 1.98) ? 0.34 * Double(whole((u - 1.5) / 0.06) % 2) : 0
            one.right = track(u, [.init(0.5, 0), .init(1, 3), .init(1.2, 4), .init(2.15, 4), .init(2.6, 0, .settle)])
            one.dip = track(u, [.init(1.2, 0), .init(1.45, 2), .init(1.95, 3), .init(2.15, 3), .init(2.5, 0, .settle)])
            one.eyes = pressing ? .winces : .open
            one.mouth = pressing ? .flat : .small
            one.lookX = 1
            one.lookY = track(u, [.init(0.5, 0), .init(1, 1), .init(3.6, 1), .init(4, 0)])
            one.lid = lid(s, 9)
            one.sag = track(u, [.init(2.15, 0), .init(2.35, -1), .init(2.7, 0)])

        case .waits:
            // It looks at the clock, taps a foot three times and looks up.
            let u = rest(s, 9.6)
            one.mouth = .flat
            one.taps = [2.7, 3.15, 3.6].contains { between(u, $0, $0 + 0.2) }
            one.lookX = track(u, [.init(4.8, 1), .init(5.1, 0), .init(7.4, 0), .init(7.7, 1)])
            one.lid = lid(s, 13)
            one.dip = -breath(s, 19.2)

        case .hello:
            let u = rest(s, 4.8)
            one.right = track(u, [.init(0.6, 0), .init(0.82, 1.8), .init(1.04, 0), .init(1.26, 1.8), .init(1.48, 0), .init(1.7, 1.8), .init(1.94, 0)])
            if between(u, 0.6, 2.4) { (one.eyes, one.mouth) = (.happy, .laugh) }
            one.lid = lid(s, 3)
            one.dip = -track(u, [.init(0.5, 0), .init(0.7, 1), .init(1.9, 1), .init(2.2, 0)]) - breath(s, 19.2)

        case .watches:
            (one.lookX, one.lookY, one.lid) = (-1, 0.67, lid(s, 2))
            one.dip = -breath(s, 24)

        case .asks:
            one = hop(s, 7)
            one.right = track(s, [.init(0.1, 2), .init(0.32, 0, .quick)])

        case .wave:
            one.right = track(s, [.init(0, 0), .init(0.22, 1.8), .init(0.44, 0), .init(0.66, 1.8), .init(0.9, 0)])
            one.lid = lid(s, 0.1)
            one.dip = -track(s, [.init(0, 0), .init(0.2, 1), .init(0.8, 1), .init(1.1, 0)])

        case .done:
            one = hop(s, 8)
            one.right = track(s, [.init(0.1, 2), .init(0.3, 0, .quick), .init(1.3, 0), .init(1.6, 2)])
            one.left = track(s, [.init(0.1, 2), .init(0.3, 0, .quick), .init(1.35, 0), .init(1.65, 2)])
            if between(s, 0.1, 1.6) { (one.eyes, one.mouth) = (.happy, .laugh) }

        case .fails:
            // Star and thing shiver; it looks, and breathes out.
            one.x = shivers(s, 1)
            one.eyes = s < 0.4 ? .winces : .open
            one.mouth = .flat
            one.left = track(s, [.init(0, 2), .init(0.1, 0.6, .quick), .init(0.5, 0.8), .init(0.85, 2)])
            one.right = track(s, [.init(0, 2), .init(0.1, 1, .quick), .init(0.4, 1), .init(0.8, 2)])
            one.dip = track(s, [.init(0, 0), .init(0.08, 2, .quick), .init(0.5, 1), .init(1, 1), .init(1.15, 2), .init(1.45, 0)])
            (one.lookX, one.lookY) = (1, 1)

        case .wrong:
            one.dip = track(s, [.init(0, 0), .init(0.5, 2)])
            (one.right, one.left, one.dim, one.mouth, one.lookX, one.lookY) = (4, 4, true, .flat, 1, 1)

        case .round:
            one.lookX = track(s, [.init(0, 0), .init(0.25, -1), .init(1, -1), .init(1.4, 1), .init(2.3, 1), .init(2.6, 0)])
            one.lid = between(s, 1.12, 1.3) ? 2 : between(s, 1.06, 1.36) ? 1 : 0

        case .stretch:
            one.dip = track(s, [.init(0, 0), .init(0.3, 1), .init(0.75, -2), .init(1.7, -2), .init(2, 1, .quick), .init(2.3, 0)])
            one.right = track(s, [.init(0.2, 2), .init(0.75, 0), .init(1.7, 0), .init(2.2, 2)])
            one.left = track(s, [.init(0.25, 2), .init(0.8, 0), .init(1.75, 0), .init(2.25, 2)])
            one.sag = between(s, 1, 1.6) ? 0.34 * Double(whole(s / 0.08) % 2) : 0
            one.lid = between(s, 0.5, 1.85) ? 2 : between(s, 0.4, 1.95) ? 1 : 0
            one.mouth = between(s, 0.6, 1.7) ? .round : .small

        case .shooting:
            one.lookX = track(s, [.init(0.1, 0), .init(0.35, 0.34), .init(1.3, 1.34), .init(2.2, 1.34), .init(2.5, 0)])
            one.lookY = track(s, [.init(0.1, 0), .init(0.35, -1.34), .init(1.3, 0.67), .init(2.2, 0.67), .init(2.5, 0)])
            one.mouth = between(s, 0.3, 1.7) ? .round : .small
            one.lid = between(s, 2.24, 2.4) ? 2 : 0
            one.dip = -track(s, [.init(0.2, 0), .init(0.5, 1), .init(2, 1), .init(2.4, 0)])

        case .sleeps:
            // It is a flower too: its arms fold in, one after another, and then it breathes.
            func fold(_ nth: Double) -> Double { track(s, [.init(0.6 + nth * 0.22, 0), .init(1.5 + nth * 0.22, 1)]) }
            one.folds = AsterStance.Folds(right: fold(3), left: fold(2), lowerRight: fold(1), lowerLeft: fold(0))
            one.dip = track(s, [.init(1.2, 0), .init(2.4, 2)]) - (s < 2.2 || s > 59.2 ? 0 : breath(s - 2.2, 3.8))
            one.eyes = s >= 2.2 ? .sleeps : .open
            one.mouth = s >= 2.2 ? .round : .small
            one.lid = s >= 1.5 ? 2 : s >= 1.2 ? 1 : 0
        }
        return one
    }
    /// For 0.4 seconds to and fro, first by a cell and then by a pixel. `turn`: which of the two times it is away.
    private static func shivers(_ s: Double, _ turn: Int) -> Double { between(s, 0, 0.4) && whole(s / 0.05) % 2 == turn ? (s < 0.2 ? 1 : 0.34) : 0 }

    /// Whether the star is calm by now, and only its thing goes on.
    static func isCalm(_ scene: AsterScene, _ s: Double, calms: Bool = calms) -> Bool { calms && scene.times.calm != nil && s >= scene.times.lively }

    /// How the star stands. Once it is calm its hands rest and it only blinks; it glides there from where it was. At rest it blinks for a
    /// minute, and then nothing moves.
    static func stance(_ scene: AsterScene, _ s: Double, calms: Bool = calms) -> AsterStance {
        let times = scene.times
        guard let quiet = times.calm, isCalm(scene, s, calms: calms) else { return plays(scene, !calms && times.lively > 0 && scene != .writes ? rest(s, times.lively) : s) }
        var calm = quiet
        calm.lid = quiet.eyes != .open || scene == .rest && s > 60 || lid(s) != 2 ? 0 : 2
        let since = s - times.lively
        return since >= turns ? calm : plays(scene, times.lively - 0.001).gliding(to: calm, Curve.soft(since / turns))
    }
    /// The thing's own clock. Once the star is calm it stands still for a while at the times in `rests`.
    static func thingTime(_ scene: AsterScene, _ s: Double, calms: Bool = calms) -> Double {
        let times = scene.times
        guard isCalm(scene, s, calms: calms) else { return !calms && times.lively > 0 && scene != .writes ? rest(s, times.lively) : s }
        let since = s - times.lively
        guard !times.rests.isEmpty else { return scene == .waits ? s : since }
        let rounds = (since / times.calmLong).rounded(.down)
        var u = since - rounds * times.calmLong
        for (at, long) in times.rests {
            if u < at { break }
            u = max(at, u - long)
        }
        return times.lively + rounds * times.round + u
    }

    // MARK: Its things

    /// The parts of a scene's thing. `down`: how far under its place it is; `size`: of a bubble, its two sizes and 2 for the whole one, and below
    /// nought only what it grows from; `stance`: how the star stands, for what it holds.
    private static func things(_ scene: AsterScene, _ s: Double, _ down: Double, _ size: Int, _ stance: AsterStance, calm: Bool) -> [AsterPart] {
        switch scene {
        case .rest, .round, .stretch, .watches, .hello: return []
        case .thinks: return thinks(s, size, calm)
        case .reads: return reads(s, down, stance, calm)
        case .edits: return edits(s, down)
        case .runs: return runs(s, down)
        case .browses: return browses(s, down)
        case .writes: return writes(s, size, calm)
        case .compacts: return compacts(s, down, calm ? plays(.compacts, s) : stance)
        case .waits: return [AsterPart(.clock, .clock(whole(rest(s, 9.6) / 0.8)), 36, 18 + down)]
        case .asks: return [AsterPart(.mark, .mark, 38, track(s, [.init(0, 30), .init(0.3, 12, .quick), .init(0.44, 14), .init(0.64, 14), .init(0.71, 15, .quick), .init(0.84, 14)]) + down)]
        case .wave: return [AsterPart(.mark, .mark, 38, 14)]
        case .done: return finishes(s, down)
        case .fails(let thing):
            let (name, x, y): (AsterPart.Name, Double, Double) = switch thing {
            case .command: (.failedCommand, 32, 22)
            case .reading: (.failedPage, 37, 14)
            case .editing: (.failedSheet, 32, 17)
            case .browser: (.failedWindow, 32, 19)
            }
            return [AsterPart(name, .failed(thing, s < 0.1 ? 0 : s < 0.2 ? 1 : 2), x - shivers(s, 0), y + down)]
        case .wrong: return [AsterPart(.sign, .sign, 38, 18)]
        case .shooting: return falls(s)
        case .sleeps: return dreams(s, calm)
        }
    }

    /// Stars light up one after the other: a point, a flash, a star; they join, flash again and go out.
    private static func thinks(_ s: Double, _ size: Int, _ calm: Bool) -> [AsterPart] {
        let v = rest(s, 4.8), sky = whole(rest(s, 9.6) / 4.8), float = calm ? 0 : breath(s, 9.6), puffs = AsterPart(.puffs, .puffs, 19, 12 + float)
        if size < 0 { return [puffs] }
        if size < 2 { return [puffs, AsterPart(.cloud, .smallCloud(size), 27, [6, 2][size] + float)] }
        let stars = (0 ..< 5).map { n -> Int in
            let n = Double(n), age = v - 0.3 - n * 0.55, end = v - 4.15 - n * 0.09
            return end > 0.1 ? 0 : end > 0.04 ? 1 : age < 0 ? 0 : age < 0.06 ? 1 : age < 0.2 ? 2 : between(v, 3.05 + n * 0.14, 3.05 + n * 0.14 + 0.22) ? 2 : 3
        }
        let joins = AsterArt.skies[sky].lines.map { a, b in v > 4.15 + 0.09 * Double(min(a, b)) ? 0 : steps(v - 0.3 - Double(max(a, b)) * 0.55, 0.08, most: 3) }
        return [puffs, AsterPart(.cloud, .cloud(sky: sky, stars: stars, joins: joins), 25, float)]
    }

    /// Words run under the glass, and then the page goes up. Once it is calm the glass stands, and the lines go by under it.
    private static func reads(_ s: Double, _ down: Double, _ stance: AsterStance, _ calm: Bool) -> [AsterPart] {
        let u = calm ? rest(s, 2) : rest(s, 3.6)
        let up = calm ? 4 * ((rest(s, 18) / 2).rounded(.down) + Curve.soft(clamp((u - 1.7) / 0.3))) : 12 * ((rest(s, 10.8) / 3.6).rounded(.down) + Curve.soft(clamp((u - 3) / 0.45)))
        let run = calm ? 1 : u < 3 ? clamp(rest(u, 1.1) / 0.85) : 1, grip = stance.grip, y = 14 + down, row = grip.y + down
        let nth = ((Int(near((row - down - 17 + up) / 4)) % 9) + 9) % 9, clip = AsterPart.Clip(x: 38, y: y + 1, wide: 15, high: 28)
        return [AsterPart(.page, .page, 37, y), AsterPart(.lines, .lines, 40, 17 + down - up, clip: clip), AsterPart(.marked, .marked(nth), 38, row - 1, clip: clip),
                AsterPart(.lens, .lens(whole(run * 8)), grip.x, row - 6)]
    }

    /// The line it points at turns red. The ones below make room, the new one is written, the red one is wiped out, and the rest closes up.
    private static func edits(_ s: Double, _ down: Double) -> [AsterPart] {
        let u = rest(s, 6), turn = whole(rest(s, 12) / 6), y = 17 + down, clip = AsterPart.Clip(x: 33, y: y + 1, wide: 26, high: 25)
        let closes = Curve.soft(clamp((u - 3.84) / 0.22)), room = 4 * (Curve.soft(clamp((u - 0.95) / 0.22)) - closes)
        let caret = between(u, 1.05, 3.1) && (between(u, 1.25, 2.85) || rest(u, 0.5) < 0.3)
        var all = [AsterPart(.sheet, .sheet, 32, y)]
        if u > 0.95 {
            all.append(AsterPart(.fresh, .fresh(version: 1 - turn, typed: whole(clamp((u - 1.25) / 1.6) * 17), plain: steps(u - 4.8, 0.05, most: 4), caret: caret), 33, y + 9 - 4 * closes, clip: clip))
        }
        if u < 3.84 { all.append(AsterPart(.old, .old(version: turn, red: steps(u - 0.36, 0.05, most: 4), away: steps(u - 3.62, 0.05, most: 4)), 33, y + 5, clip: clip)) }
        return all + [AsterPart(.below, .below, 33, y + 9 + room, clip: clip)]
    }

    /// Two or three letters with each tap. Lines come at uneven times and push the others up.
    private static func runs(_ s: Double, _ down: Double) -> [AsterPart] {
        let u = rest(s, 4.8), y = 22 + down
        let typed = keysAt.reduce(0) { $0 + min($1.count, max(0, whole((u - $1.at) / 0.04))) }, caret = u < sends && (u < 1.5 || rest(u, 0.5) < 0.3)
        let shown = comesAt.map { u < $0 ? 0 : min(3, 1 + whole((u - $0) / 0.04)) }
        let scroll = comesAt.dropFirst(3).reduce(0.0) { $0 + 3 * Curve.soft(clamp((u - $1 + 0.02) / 0.14)) } + 18 * Curve.soft(clamp((u - 4.3) / 0.32))
        return [AsterPart(.screen, .screen, 32, y), AsterPart(.text, .text(typed: typed, caret: caret, shown: shown), 33, y - scroll, clip: .init(x: 33, y: y + 1, wide: 26, high: 17))]
    }

    /// The bar runs unevenly, the page comes from its top, and then it is pushed up.
    private static func browses(_ s: Double, _ down: Double) -> [AsterPart] {
        let u = rest(s, 7), y = 19 + down, old = u < 0.55, clip = AsterPart.Clip(x: 33, y: y + 5, wide: 26, high: 19)
        let moved = old ? 21 : swipes.reduce(0.0) { $0 + 7 * Curve.soft(clamp((u - $1) / 0.36)) }, part = old ? (s < 1 ? 0 : 3) : u < 0.67 ? 1 : u < 0.79 ? 2 : 3
        var all = [AsterPart(.window, .window, 32, y)]
        if part > 0 { all.append(AsterPart(.web, .web(part), 33, y + 5 - moved, clip: clip)) }
        if part == 3 { all.append(AsterPart(.thumb, .thumb, 57, y + 6 + moved / 21 * 10, clip: clip)) }
        if u < 1.05 { all.append(AsterPart(.bar, .bar, 33 - 26 + track(u, [.init(0, 0), .init(0.25, 10, .quick), .init(0.5, 12), .init(0.75, 22), .init(0.95, 26)]), y + 5, clip: clip)) }
        return all
    }

    /// A line is written while it speaks, and the older ones glide up.
    private static func writes(_ s: Double, _ size: Int, _ calm: Bool) -> [AsterPart] {
        let v = rest(s, 1.2), row = whole(s / 1.2), float = calm ? 0 : breath(s, 7.2)
        if size < 2 {
            let tail = AsterPart(.tail, .tail, 20, 13 + float)
            return size < 0 ? [tail] : [tail, AsterPart(.bubble, .smallBubble(size), [25, 24][size], [7, 3][size] + float)]
        }
        return [AsterPart(.bubble, .bubble, 20, float),
                AsterPart(.said, .said(row: row < 3 ? row : 3 + (row - 3) % 6, step: min(8, whole(v / 0.95 * 8) + 1)), 27, 2 + float - (row > 2 ? 4 * Curve.soft(clamp(v / 0.2)) : 0),
                          clip: .init(x: 24, y: 1 + float, wide: 34, high: 12))]
    }

    /// The lines give, and are one block. It drops behind the edge, and new lines fall in.
    private static func compacts(_ s: Double, _ down: Double, _ stance: AsterStance) -> [AsterPart] {
        let u = rest(s, 5.4), press = 15 + 2 * max(0, stance.right) + max(0, stance.dip) + down, tall = max(13, min(24, whole(44 + down - press - 5)))
        let load = between(u, 2, 4.1)
            ? AsterPart(.block, .block, 33, 32 + down + 13 * Curve.heavy(clamp((u - 3.8) / 0.28)) - track(u, [.init(2.15, 0), .init(2.3, 2, .quick), .init(2.46, 0, .heavy), .init(2.53, 1, .quick), .init(2.6, 0, .heavy)]))
            : AsterPart(.stack, .stack(tall), 33 + stance.x, 44 + down - Double(tall) - (u > 4 ? track(u, [.init(4.2, 25), .init(4.55, 0, .heavy), .init(4.63, 1, .quick), .init(4.7, 0, .heavy)]) : 0),
                        clip: .init(x: 32, y: press + 4, wide: 28, high: 40))
        return [load, AsterPart(.press, .press, 30, press)]
    }

    /// Six sparks fly from it on arcs, and three more as it lands. A spark goes out by getting smaller.
    private static let flights: [(at: Double, x: Double, y: Double, life: Double)] = [
        (0.22, -14, -44, 0.8), (0.2, -6, -51, 0.95), (0.21, 12, -52, 1), (0.23, 24, -49, 1), (0.2, 36, -44, 1), (0.24, 47, -34, 0.9), (0.66, 16, -36, 0.6), (0.68, 29, -40, 0.7), (0.66, 42, -28, 0.6)]
    private static func finishes(_ s: Double, _ down: Double) -> [AsterPart] {
        var all: [AsterPart] = []
        if s >= 0.62 { all.append(AsterPart(.tick, .tick(s < 0.8 ? min(3, whole((s - 0.62) / 0.045)) : 3), 34, 27 + down - arc(s, 0.8, 0.18, 2))) }
        for (name, flight) in zip(AsterPart.Name.sparks, flights) {
            let a = s - flight.at, left = 1 - a / flight.life
            if a >= 0, left > 0 { all.append(AsterPart(name, .spark(left > 0.55 ? 0 : left > 0.22 ? 1 : 2), 12 + flight.x * a, 14 + flight.y * a + 56 * a * a, behind: true)) }
        }
        return all
    }

    /// A star falls on a curve, with a short tail.
    private static func falls(_ s: Double) -> [AsterPart] {
        let p = (s - 0.25) / 1.15
        guard p >= 0, p <= 1 else { return [] }
        func at(_ p: Double) -> (x: Double, y: Double) { (mix(18, 57, p), mix(1, 5, p) + 22 * p * p) }
        var all: [AsterPart] = []
        for (index, name) in AsterPart.Name.streaks.enumerated() {
            let q = p - Double(index + 1) * 0.045
            if q >= 0 { all.append(AsterPart(name, .streak(index < 2 ? 2 : 1), at(q).x + 1, at(q).y + 1)) }
        }
        return all + [AsterPart(.falling, p > 0.93 ? .dot : .glint, at(p).x, at(p).y)]
    }

    /// Two z rise on a curve, a point first, then small, then large: in whole cells, five times a second.
    private static func dreams(_ s: Double, _ calm: Bool) -> [AsterPart] {
        if calm { return [AsterPart(.z0, .z(1), 26, 14), AsterPart(.z1, .z(2), 35, 2)] }
        guard s >= 2.8 else { return [] }
        return [AsterPart.Name.z0, .z1].enumerated().compactMap { n, name in
            let a = ((s - 2.8 - Double(n) * 2.3) * 5).rounded(.down) / 5
            guard a >= 0 else { return nil }
            let p = rest(a, 4.6) / 4.6, big = p > 0.5 && p < 0.88
            return AsterPart(name, .z(p < 0.07 || p > 0.95 ? 0 : big ? 2 : 1), near(24 + 23 * p + 1.5 * sin(p * 8)) - (big ? 1 : 0), near(15 - 15 * p))
        }
    }

    // MARK: A scene, and from one to the next

    private static func ordered(_ parts: [AsterPart]) -> [AsterPart] { parts.contains(where: \.behind) ? parts.filter(\.behind) + parts.filter { !$0.behind } : parts }

    /// All the parts of a scene so long after it began, the ones behind first.
    static func parts(_ scene: AsterScene, _ s: Double, calms: Bool = calms) -> [AsterPart] {
        let stance = stance(scene, s, calms: calms)
        return ordered(stance.parts + things(scene, thingTime(scene, s, calms: calms), 0, 2, stance, calm: isCalm(scene, s, calms: calms)))
    }
    /// The one picture a scene stands in where it may not move: the star calm, and the thing where it says most. All on whole cells.
    static func still(_ scene: AsterScene) -> [AsterPart] {
        let at = switch scene {
        case .thinks: 3.9
        case .edits, .compacts: 3.3
        case .runs: 4.1
        case .browses: 1.5
        case .writes: 3.55
        case .asks: 1.6
        case .done: 1.9
        case .fails: 0.9
        case .wrong: 0.5
        case .rest, .reads, .waits, .wave, .round, .stretch, .shooting, .sleeps, .watches, .hello: 0.0
        }
        var stance = scene.times.calm ?? plays(scene, at)
        stance.lid = 0
        // Its eyes too are on whole cells there.
        (stance.lookX, stance.lookY) = (stance.lookX.rounded(), stance.lookY.rounded())
        return ordered(stance.parts + things(scene, at, 0, 2, stance, calm: scene.times.calm != nil))
    }
    /// How long a scene should still go on before another takes its place, half a second at the most: until its hands and knees rest. Never
    /// for what the person has to know.
    static func waits(_ scene: AsterScene, _ s: Double, calms: Bool = calms) -> Double {
        var more = 0.0
        while more <= 0.5 {
            let one = stance(scene, s + more, calms: calms)
            if abs(one.right - 2) < 0.5, abs(one.left - 2) < 0.5, abs(one.dip) < 1.01, one.up == 0 { return more }
            more += 0.05
        }
        return 0
    }
    /// How the star stands in a scene that began so long ago while it stood as `from`: it glides from there, and its hand pulls up what
    /// comes. `skips`: the scene itself is so much further on.
    static func passing(_ from: AsterStance, _ scene: AsterScene, _ s: Double, skips: Double = 0, pulls: Bool = true, calms: Bool = calms) -> AsterStance {
        let times = scene.times
        var now = stance(scene, s + skips, calms: calms)
        if s < turns { now = from.gliding(to: now, Curve.soft(s / turns)) }
        if from.folds != AsterStance.Folds(), now.folds != from.folds {
            // The arm that pulls up what comes opens first.
            func opens(_ fold: Double, _ nth: Double) -> Double { fold * (1 - Curve.settle(clamp((s - nth * 0.12) / 0.5))) }
            now.folds = AsterStance.Folds(right: opens(from.folds.right, 0), left: opens(from.folds.left, 1), lowerRight: opens(from.folds.lowerRight, 2), lowerLeft: opens(from.folds.lowerLeft, 3))
        }
        if pulls, times.holds, times.bubble == nil, !times.urgent, s < rises { now.right = track(s, [.init(0, from.right), .init(0.1, 4), .init(rises, stance(scene, rises, calms: calms).right)]) }
        return now
    }
    /// How far a scene's thing is still under its place as it comes up.
    static func under(_ scene: AsterScene, _ s: Double) -> Double { scene.times.holds && scene.times.bubble == nil && !scene.times.urgent ? 32 * (1 - Curve.settle(s / rises)) : 0 }
    /// What is left of a scene's thing so long after the next scene began. `at`: how long that one had gone on; `from`: how the star stood
    /// then; `down`: how far under its place the thing was.
    static func leaves(_ scene: AsterScene, _ at: Double, _ from: AsterStance, _ s: Double, down: Double = 0, calms: Bool = calms) -> [AsterPart] {
        guard s < goes else { return [] }
        if scene.times.bubble != nil { return s < 0.16 ? things(scene, at, 0, s < 0.06 ? 1 : s < 0.11 ? 0 : -1, from, calm: false) : [] }
        return things(scene, thingTime(scene, at, calms: calms), down + (44 - down) * Curve.heavy(s / goes), 2, from, calm: isCalm(scene, at, calms: calms)).filter { !AsterPart.Name.sparks.contains($0.name) }
    }
    /// A scene's thing as it comes: up from behind the card's edge, or a bubble as it grows.
    static func comes(_ scene: AsterScene, _ s: Double, _ stance: AsterStance, skips: Double = 0, calms: Bool = calms) -> [AsterPart] {
        let times = scene.times, calm = isCalm(scene, s + skips, calms: calms), at = thingTime(scene, s + skips, calms: calms)
        if times.bubble != nil { return things(scene, at, 0, s < 0.1 ? -1 : s < 0.17 ? 0 : s < 0.24 ? 1 : 2, stance, calm: calm) }
        return things(scene, at, under(scene, s), 2, stance, calm: calm)
    }
    /// A scene as it takes the place of another, so long after it began.
    static func parts(_ scene: AsterScene, _ s: Double, skips: Double = 0, from: AsterStance, after last: AsterScene, _ at: Double, down: Double = 0, stays: Bool = false, calms: Bool = calms) -> [AsterPart] {
        let now = passing(from, scene, s, skips: skips, pulls: !stays, calms: calms)
        if stays { return ordered(now.parts + things(scene, thingTime(scene, s + skips, calms: calms), 0, 2, now, calm: isCalm(scene, s + skips, calms: calms))) }
        return ordered(now.parts + leaves(last, at, from, s, down: down, calms: calms) + comes(scene, s, now, skips: skips, calms: calms))
    }

    // MARK: The sky of a turn

    /// A turn of fewer steps has none: its tick is enough. All of it is there after so long, and it goes out in that.
    static let fewest = 3, lighting = 1.5, darkening = 0.4
    /// From so many steps on the stars are joined to Aster's own sign.
    static let sign = 7
    /// So many steps as stars, `s` since the turn's tick began to come. They light up one after the other as it lands; seven join to Aster's own sign, and with more steps so many
    /// more of them shine. `gone`: since when they go out.
    static func sky(_ steps: Int, _ s: Double, gone: Double? = nil) -> [AsterPart] {
        let lit = min(7, steps), out = gone.map { min(3, max(0, Int(($0 / darkening * 3).rounded(.up)))) } ?? 0
        guard steps >= fewest, out < 3 else { return [] }
        let shown = min(lit, max(0, whole((s - 0.66) / 0.09) + 1)), joined = lit == 7 ? min(6, max(0, whole((s - 1.25) / 0.04))) : 0
        let flash = lit == 7 && between(s, 1.3, 1.48)
        return shown == 0 ? [] : [AsterPart(.sky, .sky(lit: shown, joined: joined, bright: flash ? 7 : s < 1.25 ? 0 : min(7, max(0, steps - 7)), goes: out), 30, 0)]
    }

    // MARK: A small one's spark

    /// A small one that is through throws its spark to the big one so long after it has begun to wave, and the big one looks at it, catches it with its left hand
    /// and glows for a moment. All of it together takes so long.
    static let catching = 2.7
    /// The big star as it catches: what else it does goes on, but its left hand and its eyes are there for this. `s`: since the small one began.
    static func catches(_ stance: AsterStance, _ s: Double) -> AsterStance {
        let u = s + 0.5
        guard u >= 0.5, u < 0.5 + catching else { return stance }
        var one = stance
        one.left = track(u, [.init(0.9, stance.left), .init(1.4, 0), .init(2.6, 0), .init(3, stance.left)])
        one.lookX = track(u, [.init(0.5, stance.lookX), .init(0.8, -1), .init(2.6, -1), .init(3, stance.lookX)])
        one.lookY = track(u, [.init(0.5, stance.lookY), .init(0.9, 0.67), .init(1.5, -0.67), .init(1.9, 0), .init(2.6, 0), .init(3, stance.lookY)])
        one.dip = stance.dip + track(u, [.init(1.8, 0), .init(1.9, 1, .quick), .init(2.1, -1), .init(2.5, 0)])
        if between(u, 1.9, 3.1) { (one.eyes, one.mouth) = (.happy, .laugh) }
        return one
    }
    /// The parts of a star that glows, and what flies to it from the small one in its place.
    static func gives(_ parts: [AsterPart], from place: Int, _ s: Double) -> [AsterPart] {
        let u = s + 0.5, a = clamp((u - 1.1) / 0.75)
        var all = parts
        if between(u, 1.85, 2.35) {
            all = parts.map { part in
                guard [.body, .left, .right, .feet].contains(part.name) else { return part }
                var one = part
                one.picture = .glows(part.picture)
                return one
            }
            for (name, ray) in zip(AsterPart.Name.rays, [(-3.0, -4.0, 1), (6, -6, 0), (10, 0, 1)]) { all.append(AsterPart(name, .spark(u > 2.15 ? 2 : ray.2), 1 + ray.0, 10 + ray.1 - (u - 1.85) * 6)) }
        }
        // Three cells further to the left than on the page, as the small ones stand.
        if u > 1.1, a < 1 { all.append(AsterPart(.gift, .spark(0), mix(-17 - 20 * Double(place), 3, a) - 2, 22 - 9 * a - 26 * 4 * a * (1 - a) * 0.5 - 2)) }
        return all
    }

    // MARK: A helper that falls from the sky

    /// It falls so long before it stands there, and by then what flew up where it landed is over as well.
    static let falling = 0.75, landing = 1.35
    /// The big star as it looks after one that falls, `s` since that began, and is glad of it.
    static func greets(_ stance: AsterStance, _ s: Double) -> AsterStance {
        let u = s + 0.3
        guard u >= 0.3, u < 2.8 else { return stance }
        var one = stance
        one.lookX = track(u, [.init(0.3, stance.lookX), .init(0.5, -1.34), .init(2.4, -1.34), .init(2.8, stance.lookX)])
        one.lookY = track(u, [.init(0.3, stance.lookY), .init(0.5, -1.34), .init(1.05, 0.67), .init(2.4, 0.67), .init(2.8, stance.lookY)])
        if between(u, 0.4, 1.1) { one.mouth = .round }
        if between(u, 1.45, 2.4) { (one.eyes, one.mouth) = (.happy, .laugh) }
        return one
    }
    /// What there is to see of the fall to a place, `s` since it began: it falls on the card's edge, and sparks fly up there.
    static func fall(to place: Int, _ s: Double) -> [AsterPart] {
        let p = s / falling, left = -3 - 20 * Double(place)
        var all: [AsterPart] = []
        if p >= 0, p < 1 {
            for (index, name) in AsterPart.Name.trails.enumerated() {
                let q = p - Double(index + 1) * 0.04
                if q > 0 { all.append(AsterPart(name, .streak(index < 2 ? 2 : 1), left + mix(-52, -12, q) + 1, 3 + 34 * q * q)) }
            }
            all.append(AsterPart(.fall, .spark(0), left + mix(-52, -12, p) - 1, 2 + 34 * p * p - 1))
        }
        let a = s - falling
        if a > 0, a < 0.6 {
            for (name, (x, y)) in zip(AsterPart.Name.bits, [(-16.0, -34.0), (-6, -44), (8, -42), (18, -30)]) { all.append(AsterPart(name, .spark(a < 0.25 ? 1 : 2), left - 12 + x * a, 34 + y * a + 60 * a * a)) }
        }
        return all
    }

    // MARK: The small ones

    /// How a small one stands where nothing may move. All on whole cells.
    static func still(_ place: Int, _ state: AsterCrew.State) -> AsterPart {
        let look: AsterPicture.Small = switch state {
        case .works, .through: .init()
        case .asks: .init(body: .waves, sign: true)
        case .failed: .init(body: .hangs, dim: true, cross: 2)
        }
        return AsterPart(AsterPart.Name.smalls[place], .small(look), -20 * Double(place + 1) + 3, state == .failed ? 15 : 14)
    }
    /// How far one sinks behind the card's edge that goes without a word. After `goes` it is gone.
    static func sinks(_ s: Double) -> Double { 20 * Curve.heavy(clamp(s / goes)) }

    /// A small star in its place so long after it came, and what it does since `at`. For 20 seconds each moves in a time of its own; after
    /// that it has one small hop, a look and a blink every 12 seconds, one after another. Nil once it has gone.
    /// `gives`: as it is through it throws its spark, and stays until that has been caught. `fell`: it came as a shooting star, and waves.
    static func small(_ place: Int, _ s: Double, _ state: AsterCrew.State = .works, since at: Double = 0, gives: Bool = false, fell: Bool = false) -> AsterPart? {
        let n = Double(place)
        var y = 14 + 18 * (1 - Curve.settle(s / 0.5)), x = -20 * (n + 1) + 3
        var look = AsterPicture.Small(lid: s > 0.6 && s < 20 ? lid(s, 3 + n * 5) : 0)
        switch state {
        case .works where fell && s < 1.6:
            y = 14 + 18 * (1 - Curve.settle(s / 0.45)) - arc(s, 0.5, 0.28, 3)
            look = .init(body: s > 0.5 && s < 1.2 && whole(s / 0.17) % 2 == 1 ? .waves : .rests, glad: s > 0.4 && s < 1.3)
        case .works:
            let beat = s < 20 ? rest(s + n * 0.7, 3.6) : rest(s - 20 + (5 - n) * 2.4, 12)
            y -= arc(beat, 0.5, 0.28, 2)
            look.look = beat > 1.4 && beat < 2.6 ? (place % 2 == 1 ? 1 : -1) : 0
            if s >= 20, between(beat, 2.6, 2.75) { look.lid = 2 }
        case .asks:
            look = .init(body: at > 0.08 ? .waves : .rests, lid: look.lid, sign: at > 0.12)
            y -= arc(at, 0.05, 0.3, 4) + arc(at, 0.4, 0.22, 2)
        case .through where gives:
            let u = at + 0.5
            guard u <= 3.33 else { return nil }
            look = .init(body: between(u, 0.85, 1.3) || between(u, 2.2, 2.9) && whole(u / 0.17) % 2 == 1 ? .waves : .rests, glad: true)
            y += 20 * Curve.heavy(clamp((u - 3) / 0.33)) - arc(u, 0.8, 0.36, 5) - arc(u, 1.9, 0.26, 2)
        case .through:
            guard at <= 1.75 else { return nil }
            look = .init(body: at < 1.2 && whole(at / 0.17) % 2 == 0 ? .waves : .rests, glad: at < 1.4)
            y += 20 * Curve.heavy(clamp((at - 1.42) / 0.33)) - arc(at, 0, 0.3, 4) - arc(at, 0.34, 0.24, 2)
        case .failed:
            guard at <= 5.6 else { return nil }
            look = .init(body: .hangs, dim: true, cross: at < 0.12 ? 0 : at < 0.22 ? 1 : 2)
            x += shivers(at, 1)
            y += Curve.soft(clamp(at / 0.5)) + 20 * Curve.soft(clamp((at - 4.9) / 0.7))
        }
        return AsterPart(AsterPart.Name.smalls[place], .small(look), x, y)
    }
}
