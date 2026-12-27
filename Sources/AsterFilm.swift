import Foundation

// How Aster's acts go in time. Every picture stands for `picture` seconds at least; what is the same as the one before it is no new
// picture. At work nothing changes faster than every second one, and nothing turns.

/// A small thing that Aster does while it rests.
enum AsterIdle: CaseIterable, Sendable { case round, shooting, stretch, blink }

/// What it does once in a while without anything new from the chat.
enum AsterExtra: Hashable, Sendable {
    case idle(AsterIdle)
    /// It still waits for the person, and waves.
    case wave
}

enum AsterFilm {
    static let picture: TimeInterval = 0.15

    // MARK: An act at work

    /// A round of an act, in pictures. Nought for one that stands still.
    static func round(_ act: AsterAct) -> Int {
        switch act {
        case .dots, .uses(.command), .waitsTurn: 64
        case .uses(.reading): 54
        case .uses(.editing), .uses(.browser): 40
        case .writes: 48
        case .compacts: 36
        case .asks, .wentWrong, .failed, .waitsForCrew, .finished, .rests, .asleep: 0
        }
    }
    /// For about so long hands, mouth and knees play along. Then its thing alone goes on and the star stands there, until the act
    /// changes: a long command or a long reply is quiet.
    static let lively: TimeInterval = 20
    static func rounds(_ act: AsterAct) -> Int { act.moves ? max(1, Int((lively / (Double(round(act)) * picture)).rounded())) : 0 }
    static func hands(_ act: AsterAct) -> [AsterCells] { (0 ..< round(act) * rounds(act)).map { AsterArt.big(act, $0) } }
    static func calm(_ act: AsterAct) -> [AsterCells] { (0 ..< round(act)).map { AsterArt.big(act, $0, calm: true) } }

    /// The picture an act stands still in: with Reduce Motion, with Let Aster Move off, and once it has moved.
    static func stands(_ act: AsterAct) -> Int {
        switch act {
        case .dots, .uses(.editing), .writes: 22
        case .uses(.reading): 8
        case .uses(.command): 28
        case .uses(.browser): 16
        case .compacts, .asks, .finished: 20
        case .waitsTurn: 30
        case .asleep: 40
        case .failed: winces
        case .wentWrong, .waitsForCrew, .rests: 0
        }
    }
    static func still(_ act: AsterAct) -> AsterCells { AsterArt.big(act, stands(act)) }

    // MARK: From one act to the next

    /// The rows of a thing that are still behind the card's edge as it comes up, and as it goes back.
    static let coming = [20, 10, 3], going = [9, 20]
    /// It winces for so many pictures as a step fails, and hops with its sparks for so many as it has finished.
    static let winces = 3, sparks = 12
    /// It breathes for a minute as it has fallen asleep, and then no more.
    static let breath = 405

    /// Whether the thing of the act before goes back first. What the person has to know doesn't wait for it, and a step's thing
    /// stays where it is as its frame turns red.
    static func goes(_ before: AsterAct?, for act: AsterAct) -> Bool {
        guard let before, before.holds, !act.urgent else { return false }
        return before.thing == nil || before.thing != act.thing
    }

    /// What is shown once as an act takes the place of another, before it stands still or its round begins. `before`: how the act
    /// before it stands now, with its thing so many rows behind the edge.
    static func entrance(_ act: AsterAct, from before: AsterAct?, hops: Bool, sinks: (Int) -> AsterCells) -> [AsterCells] {
        // What the person has to know is there at once.
        if act == .asks { return hops ? AsterArt.hops.indices.map { AsterArt.big(act, $0) } : [] }
        if act == .wentWrong { return [] }
        var pictures = goes(before, for: act) ? going.map(sinks) : []
        switch act {
        case .finished: pictures += hops ? (0 ..< sparks).map { AsterArt.big(act, $0) } : []
        // It winces at once, and the thing stands there in red.
        case .failed: pictures += (0 ..< winces).map { AsterArt.big(act, $0) }
        // A blink as it comes to rest.
        case .rests: pictures += (0 ..< 18).map { AsterArt.big(act, $0) }
        case .asleep: pictures += (0 ..< breath).map { AsterArt.big(act, $0) }
        default:
            // It pulls its thing up from behind the edge. A bubble grows from its tail.
            guard act.holds, before?.thing == nil || before?.thing != act.thing else { break }
            let bubble = act == .dots || act == .writes
            for (number, sunk) in coming.enumerated() {
                let hand: AsterArt.Hand = number < 2 ? .reach : .rest
                pictures.append(AsterArt.big(act, 0, sunk: sunk, hand: bubble ? nil : hand))
            }
        }
        return pictures
    }

    static func extra(_ extra: AsterExtra) -> [AsterCells] {
        switch extra {
        case .idle(let idle):
            let long = switch idle { case .blink: 2; case .round: 16; case .stretch: 12; case .shooting: 14 }
            return (0 ..< long).map { AsterArt.idle(idle, $0) }
        // Its hand goes down and up twice, and then it blinks.
        case .wave: return (41 ..< 63).map { AsterArt.big(.asks, $0) }
        }
    }

    /// Where an act has something once it is calm, all of its round together: hops and waves are not in it, they are over soon.
    static func outline(_ act: AsterAct) -> AsterCells { calm(act).reduce(still(act).outline) { $0.with($1) } }

    // MARK: The small ones

    /// The same for a small one as it comes and as it goes, and how long one that is through waves.
    static let rises = [14, 8, 3], sinks = [6, 12], waving = 12
    /// The round in which one small star after the other lifts on its feet: this one at its place's turn.
    static let lifts = 96
    static func lift(place: Int) -> [AsterCells] { (0 ..< lifts).map { AsterArt.small(.works, $0 / 3 == place * 4 + 2 ? 1 : 0) } }
    static let wave: [AsterCells] = (0 ..< waving).map { AsterArt.small(.through, $0) }
    /// A small one as it stands still, so many rows of it behind the edge.
    static func stands(_ state: AsterCrew.State, sunk: Int = 0) -> AsterCells { AsterArt.small(state, state == .through ? waving : 0, sunk: sunk) }
}
