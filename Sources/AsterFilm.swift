import Foundation

// Aster's motion as Core Animation gets it: each part's pictures and its places in whole pixels, with the moment each begins. The app
// makes these lists once as an act begins, and sleeps while they are played.

/// A small thing that Aster does while it rests.
enum AsterIdle: CaseIterable, Sendable { case round, shooting, stretch }

/// What it does once in a while without anything new from the chat.
enum AsterExtra: Hashable, Sendable {
    case idle(AsterIdle)
    /// It still waits for the person, and waves.
    case wave

    var scene: AsterScene {
        switch self {
        case .idle(.round): .round
        case .idle(.shooting): .shooting
        case .idle(.stretch): .stretch
        case .wave: .wave
        }
    }
}

extension AsterScene {
    init(_ act: AsterAct) {
        self = switch act {
        case .asks: .asks
        case .wentWrong: .wrong
        case .waitsTurn: .waits
        case .compacts: .compacts
        case .failed(let thing): .fails(thing)
        case .uses(.reading): .reads
        case .uses(.editing): .edits
        case .uses(.command): .runs
        case .uses(.browser): .browses
        case .writes: .writes
        case .waitsForCrew: .watches
        case .dots: .thinks
        case .finished: .done
        case .rests: .rest
        case .asleep: .sleeps
        }
    }
    /// It goes on for as long as the act holds. The others end, and stand still.
    var goesOn: Bool { times.calm != nil && self != .rest && self != .sleeps }
    /// What it has beside it. A step and its failure have the same.
    fileprivate var thing: AsterThing? {
        switch self {
        case .reads: .reading
        case .edits: .editing
        case .runs: .command
        case .browses: .browser
        case .fails(let thing): thing
        default: nil
        }
    }
}

/// An act from the moment it began: where everything is, whenever one asks.
struct AsterRun: Sendable {
    /// What it took the place of: how long that had gone on, how the star stood then, and how far its thing was still under its place.
    struct Before: Sendable {
        var scene: AsterScene, at: Double, stance: AsterStance, down = 0.0
        /// The thing is the same and stays where it is.
        var stays = false
        /// The stars of its turn, which go out now.
        var sky = 0
    }
    let scene: AsterScene
    /// On Core Animation's clock.
    let begun: Double
    /// It begins so far on: its hops are left out.
    var skips = 0.0
    var before: Before?
    /// Something small once in between, and since when.
    var extra: (scene: AsterScene, at: Double)?
    /// The turn that is done had so many steps: since when they stand over its tick. They stay as it rests, until something new begins.
    var sky: (steps: Int, at: Double)?
    /// Small ones in these places give it their sparks, each since then.
    var gifts: [(place: Int, at: Double)] = []
    /// Ones come to these places as shooting stars, each since then. `greets`: the big one looks after it.
    var falls: [(place: Int, at: Double, greets: Bool)] = []
    /// How long that takes.
    static func falling(_ greets: Bool) -> Double { greets ? 2.5 : AsterMotion.landing }

    init(_ scene: AsterScene, begun: Double, skips: Double = 0) { (self.scene, self.begun, self.skips) = (scene, begun, skips) }
    /// The next act after another. It waits half a second at the most, until that one's hands and knees rest: no gesture is cut off. What
    /// the person has to know doesn't wait.
    init(_ scene: AsterScene, after last: AsterRun, now: Double, skips: Double = 0) {
        let age = max(0, now - last.begun) + last.skips, wait = scene.times.urgent || age < AsterMotion.rises || last.extra != nil ? 0 : AsterMotion.waits(last.scene, age)
        self.init(scene, begun: now + wait, skips: skips)
        let stays = scene.thing != nil && scene.thing == last.scene.thing
        // What is on its way goes on into this act.
        falls = last.falls.filter { now < $0.at + Self.falling($0.greets) }.map { ($0.place, $0.at, $0.greets && !scene.times.urgent) }
        if !scene.times.urgent { gifts = last.gifts.filter { now < $0.at + AsterMotion.catching } }
        before = Before(scene: last.scene, at: age + wait, stance: last.stance(now + wait), down: last.before.map { $0.stays ? 0 : AsterMotion.under(last.scene, age) } ?? 0, stays: stays)
        if let stars = last.sky { if scene == .rest { sky = stars } else { before?.sky = stars.steps } }
    }

    private func plays(_ t: Double) -> (scene: AsterScene, at: Double)? {
        extra.flatMap { t >= $0.at && t < $0.at + ($0.scene.times.once ?? 0) ? ($0.scene, t - $0.at) : nil }
    }
    func stance(_ t: Double) -> AsterStance {
        // One after the other, so that a hand that is still up for the one before stays up.
        gifts.reduce(falls.filter(\.greets).reduce(alone(t)) { AsterMotion.greets($0, t - $1.at) }) { AsterMotion.catches($0, t - $1.at) }
    }
    func parts(_ t: Double) -> [AsterPart] {
        var own = beside(t)
        if let sky { own += AsterMotion.sky(sky.steps, t - sky.at) } else if let before, before.sky > 0, t >= begun { own += AsterMotion.sky(before.sky, 9, gone: t - begun) }
        return falls.isEmpty ? own : own + falls.flatMap { AsterMotion.fall(to: $0.place, t - $0.at) }
    }
    /// Without what falls from the sky.
    private func beside(_ t: Double) -> [AsterPart] {
        let all = without(t), given = gifts.filter { t >= $0.at && t < $0.at + AsterMotion.catching }
        guard !given.isEmpty || falls.contains(where: { $0.greets && t >= $0.at && t < $0.at + Self.falling(true) }) else { return all }
        // Its thing stays as it is: the right hand holds it.
        let star = stance(t).parts, own = Set(star.map(\.name))
        return given.reduce(all.filter { !own.contains($0.name) && $0.behind } + star + all.filter { !own.contains($0.name) && !$0.behind }) { AsterMotion.gives($0, from: $1.place, t - $1.at) }
    }
    /// Without what a small one gives it.
    private func alone(_ t: Double) -> AsterStance {
        // Where it took the place of nothing there is no time before it began.
        let s = before == nil ? max(0, t - begun) : t - begun
        if s < 0, let before { return AsterMotion.stance(before.scene, before.at + s) }
        if let (scene, at) = plays(t) { return AsterMotion.stance(scene, at) }
        guard let before, s < AsterMotion.passes(before.stance) else { return AsterMotion.stance(scene, s + skips) }
        return AsterMotion.passing(before.stance, scene, s, skips: skips, pulls: !before.stays)
    }
    private func without(_ t: Double) -> [AsterPart] {
        // Where it took the place of nothing there is no time before it began.
        let s = before == nil ? max(0, t - begun) : t - begun
        if s < 0, let before { return AsterMotion.parts(before.scene, before.at + s) }
        if let (scene, at) = plays(t) { return AsterMotion.parts(scene, at) }
        guard let before, s < AsterMotion.passes(before.stance) else { return AsterMotion.parts(scene, s + skips) }
        return AsterMotion.parts(scene, s, skips: skips, from: before.stance, after: before.scene, before.at, down: before.down, stays: before.stays)
    }
    /// Until then all is played once. After it a calm round goes on for ever, or everything stands.
    var ends: Double {
        let times = scene.times, own = times.once ?? (scene.goesOn ? times.lively + AsterMotion.turns : 60.5)
        return max(sky.map { $0.at + AsterMotion.lighting } ?? 0, begun + max(own - skips, before.map { AsterMotion.passes($0.stance) } ?? 0), extra.map { $0.at + ($0.scene.times.once ?? 0) } ?? 0, gifts.map { $0.at + AsterMotion.catching }.max() ?? 0, falls.map { $0.at + Self.falling($0.greets) }.max() ?? 0)
    }
}

/// A part's pictures and places in a stretch of time, each from its moment on.
struct AsterTrack: Sendable {
    let name: AsterPart.Name
    fileprivate(set) var pictures: [(at: Double, picture: AsterPicture)] = []
    /// Its upper left corner in pixels from the box's, to the right and down; of what is cut off, from the corner of that place.
    fileprivate(set) var places: [(at: Double, x: Int, y: Int)] = []
    /// The place it is cut off at: how large that is, in cells, and where its corner is.
    fileprivate(set) var clip: (wide: Int, high: Int)?
    fileprivate(set) var clips: [(at: Double, x: Int, y: Int)] = []
    /// Where a part is while it isn't there: far out of the box, which cuts it off.
    static let away = (x: -4096, y: 0)

    fileprivate init(_ name: AsterPart.Name) { self.name = name }
}

enum AsterFilm {
    /// How often a second something may move.
    static let rate = 60.0

    /// Every part of a stretch of time, the ones behind first. `pixels`: how many a cell is wide.
    static func tracks(from: Double, to: Double, pixels: Int, _ parts: (Double) -> [AsterPart]) -> [AsterTrack] {
        var all: [AsterTrack] = [], order: [AsterPart.Name] = [], at: [AsterPart.Name: Int] = [:]
        func pixel(_ cells: Double) -> Int { Int(AsterMotion.near(cells * Double(pixels))) }
        let count = max(0, Int(((to - from) * rate).rounded(.up)))
        for step in 0 ... count {
            let t = min(to, from + Double(step) / rate), now = parts(t)
            var before: AsterPart.Name?
            var here: Set<AsterPart.Name> = []
            for part in now {
                let index = at[part.name] ?? all.count
                if index == all.count {
                    var track = AsterTrack(part.name)
                    // It wasn't there until now.
                    if step > 0 { (track.pictures, track.places) = ([(from, part.picture)], [(from, AsterTrack.away.x, AsterTrack.away.y)]) }
                    all.append(track)
                    at[part.name] = index
                    order.insert(part.name, at: before.flatMap { name in order.firstIndex(of: name).map { $0 + 1 } } ?? 0)
                }
                before = part.name
                here.insert(part.name)
                var x = pixel(part.x), y = pixel(part.y)
                if let clip = part.clip {
                    let (left, top) = (pixel(clip.x), pixel(clip.y))
                    (x, y) = (x - left, y - top)
                    all[index].clip = (Int(clip.wide), Int(clip.high))
                    if all[index].clips.last.map({ $0.x != left || $0.y != top }) ?? true { all[index].clips.append((all[index].clips.isEmpty ? from : t, left, top)) }
                }
                if all[index].pictures.last?.picture != part.picture { all[index].pictures.append((t, part.picture)) }
                if all[index].places.last.map({ $0.x != x || $0.y != y }) ?? true { all[index].places.append((t, x, y)) }
            }
            for index in all.indices where !here.contains(all[index].name) && all[index].places.last?.x != AsterTrack.away.x { all[index].places.append((t, AsterTrack.away.x, AsterTrack.away.y)) }
        }
        return order.compactMap { name in at[name].map { all[$0] } }
    }
    /// How an act goes on from a moment: what is played once until `ends`, and after that each part's round, or how it stands.
    static func reel(_ run: AsterRun, from now: Double, pixels: Int) -> (once: [AsterTrack], after: [(track: AsterTrack, long: Double)], ends: Double) {
        let ends = max(run.ends, run.begun), scene = run.scene, once = now < ends ? tracks(from: now, to: ends, pixels: pixels, run.parts) : []
        guard scene.goesOn else { return (once, tracks(from: ends, to: ends, pixels: pixels, run.parts).map { ($0, 0) }, ends) }
        let long = scene.times.calmLong
        return (once, tracks(from: ends, to: ends + long, pixels: pixels, run.parts).map { track in
            let own = round(track.name, scene)
            guard own != long, let alone = tracks(from: ends, to: ends + own, pixels: pixels, { run.parts($0).filter { $0.name == track.name } }).first else { return (track, long) }
            return (alone, own)
        }, ends)
    }
    /// After how long a part goes round again once its act is calm. It blinks in a round of its own.
    static func round(_ name: AsterPart.Name, _ scene: AsterScene) -> Double { !AsterMotion.calms ? scene.times.lively : name == .eyes ? 24 : scene.times.calmLong }

    // MARK: Standing still

    /// The one picture of an act where it may not move, in cells.
    static func still(_ act: AsterAct) -> AsterCells { AsterArt.flat(AsterMotion.still(AsterScene(act))) }

    /// Where an act has something once it is calm, all of its round together: hops and waves are not in it, they are over soon.
    static func outline(_ act: AsterAct) -> AsterCells { outline(AsterScene(act)) }
    static func outline(_ scene: AsterScene) -> AsterCells {
        let still = AsterArt.flat(AsterMotion.still(scene)).outline
        guard scene.goesOn else { return still }
        let from = scene.times.lively + AsterMotion.turns
        return stride(from: from, to: from + scene.times.calmLong, by: 0.2).reduce(still) { $0.with(AsterArt.flat(AsterMotion.parts(scene, $1))) }
    }

    // MARK: The small ones

    /// A small one from the moment it came: what it does, and since when. `leaves`: since when it goes without a word, as its place is wanted.
    struct Small: Equatable, Sendable {
        var place: Int, state: AsterCrew.State
        /// On Core Animation's clock.
        var came: Double, turned: Double
        var leaves: Double?
        /// It is through and throws its spark.
        var gives = false
        /// It came as a shooting star.
        var fell = false

        /// A cell and more to the left of where the page has it: there is air between it and the big one.
        func parts(_ t: Double) -> [AsterPart] {
            guard t >= came, var one = AsterMotion.small(place, t - came, state, since: t - turned, gives: gives, fell: fell) else { return [] }
            if let leaves {
                guard t < leaves + AsterMotion.goes else { return [] }
                one.y += AsterMotion.sinks(t - leaves)
            }
            one.x -= 3
            return [one]
        }
        /// Until then it is played once. At work it goes round after that, twelve seconds each.
        var ends: Double {
            if let leaves { return leaves + AsterMotion.goes + 0.05 }
            return switch state {
            case .works: came + 20
            case .asks: max(came + 20, turned + 0.7)
            case .through: turned + (gives ? 2.9 : 1.8)
            case .failed: turned + 5.7
            }
        }
        static let round = 12.0
    }
}
