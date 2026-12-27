import Foundation

// How Aster moves (AsterMotion.swift): the same as on the page it is translated from (aster4.html), every part of every scene, sixty
// times a second; and the rules that hold whatever the page says. Part of SHELLSTAR_TEST_ONLY=aster. The page's numbers are written by
// a script of its own and given by SHELLSTAR_ASTER_MOTION.

extension AsterScene {
    static let all: [AsterScene] = [.rest, .thinks, .reads, .edits, .runs, .browses, .writes, .compacts, .waits, .asks, .wave, .done] + AsterThing.allCases.map(fails) + [.wrong, .round, .stretch, .shooting, .sleeps]
    /// At work, and for as long as the chat is.
    static let atWork: [AsterScene] = [.thinks, .reads, .edits, .runs, .browses, .writes, .compacts, .waits]
    /// As the page calls it: "runs", or "fails reads".
    init?(page words: [Substring]) {
        let things: [Substring: AsterThing] = ["runs": .command, "reads": .reading, "edits": .editing, "browses": .browser]
        if words.first == "fails" { self = .fails(things[words.last ?? ""] ?? .command); return }
        guard let one = Self.all.first(where: { "\($0)" == words.first ?? "" }) else { return nil }
        self = one
    }
}

extension Tests {
    static func asterMotion() throws {
        asterMotionRules()
        asterGives()
        asterFalls()
        asterSky()
        guard let path = ProcessInfo.processInfo.environment["SHELLSTAR_ASTER_MOTION"], let text = try? String(contentsOfFile: path + ".txt", encoding: .utf8),
              let data = FileManager.default.contents(atPath: path + ".bin") else { return print("NOTE  How Aster moves on the page was not given (SHELLSTAR_ASTER_MOTION)") }
        let numbers = data.withUnsafeBytes { Array($0.bindMemory(to: Double.self)) }
        var names: [String] = [], pictures: [String: Int] = [:], runs: [(name: String, begin: Int, frames: Int)] = [], waits: [String: [String]] = [:]
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ", maxSplits: 3)
            switch words[0] {
            case "N": names.append(String(words[2]))
            case "P": pictures["\(words[2]) \(words[3])"] = Int(words[1])
            case "R": runs.append((String(words[3]), Int(words[1]) ?? 0, Int(words[2]) ?? 0))
            default: waits[String(words[1])] = line.split(separator: " ").dropFirst(2).map(String.init)
            }
        }
        var known: [AsterPicture: Int] = [:], drawn: Set<Int> = [], apart: [String] = [], wrong = 0, frames = 0, parts = 0
        for run in runs {
            let words = run.name.split(separator: " ")
            guard let at = asterRun(words) else { apart.append("\(run.name): no such scene"); continue }
            var here = run.begin, bad = 0
            for frame in 0 ..< run.frames {
                let s = Double(frame) / 60, mine = at(s), count = Int(numbers[here])
                here += 1
                frames += 1
                var off: String? = mine.count == count ? nil : "\(mine.map(\.name.rawValue)) and not \(count)"
                for index in 0 ..< count {
                    let of = Array(numbers[here ..< here + 6]), clipped = of[5] == 1, clip = clipped ? Array(numbers[here + 6 ..< here + 10]) : []
                    here += clipped ? 10 : 6
                    guard off == nil else { continue }
                    let part = mine[index]
                    parts += 1
                    if known[part.picture] == nil { let cells = AsterArt.cells(part.picture); known[part.picture] = pictures["\(cells.wide) \(cells.letters)"] ?? -1 }
                    drawn.insert(known[part.picture]!)
                    let edge = part.clip.map { [$0.x, $0.y, $0.wide, $0.high] } ?? []
                    if part.name.rawValue != names[Int(of[0])] { off = "\(part.name.rawValue) and not \(names[Int(of[0])])" }
                    else if known[part.picture] != Int(of[1]) { off = "\(part.name.rawValue) looks another way: \(part.picture)" }
                    else if abs(part.x - of[2]) > 1e-9 || abs(part.y - of[3]) > 1e-9 { off = "\(part.name.rawValue) at \(part.x), \(part.y) and not \(of[2]), \(of[3])" }
                    else if part.behind != (of[4] == 1) || edge.count != clip.count || zip(edge, clip).contains(where: { abs($0 - $1) > 1e-9 }) { off = "\(part.name.rawValue) is cut off at \(edge) and not \(clip)" }
                }
                if let off {
                    bad += 1
                    if bad == 1 { apart.append("\(run.name) at \(String(format: "%.3f", s)): \(off)") }
                }
            }
            wrong += bad
        }
        for (name, list) in waits {
            guard let scene = AsterScene(page: [Substring(name)]) else { continue }
            let mine = list.indices.map { String(format: "%.3f", AsterMotion.waits(scene, Double($0) / 10)) }
            if mine != list { apart.append("\(name) waits another time") }
        }
        let missed = pictures.values.filter { !drawn.contains($0) }.count
        check(apart.isEmpty && missed == 0 && runs.count > 190 && !waits.isEmpty, "Aster in the app moves as on the page: \(runs.count) runs, \(frames) moments, \(parts) parts at their places, \(pictures.count) pictures; \(wrong) moments are another: \(apart.prefix(12)), \(missed) pictures were never seen")
    }

    /// A small one that is through throws its spark, and the big one catches it.
    private static func asterGives() {
        let at = AsterRig.at
        func crew(_ ids: [Int], through: Set<String> = []) -> AsterCrew { AsterCrew(agents: ids.map { .init(id: "a\($0)", state: .works) }, through: through) }
        var row = AsterRow()
        _ = row.look(crew([0, 1, 2]), now: at(0))
        let again = row.look(crew([0, 2], through: ["a1"]), gives: true, now: at(5))
        check(row.shown[1]?.gives == true && again == at(7.83), "One that is through throws its spark, and stays until that is caught: \(String(describing: again.map { AsterRig.start.duration(to: $0) }))")
        _ = row.look(crew([0, 2], through: ["a1"]), gives: true, now: at(7.2))
        check(row.shown[1]?.gives == true, "It is still there while its spark is being caught")
        _ = row.look(crew([0, 2], through: ["a1"]), gives: true, now: at(7.83))
        check(row.shown[1] == nil, "Then it goes")
        // Several at once: one after the other, a second apart or more. With others waiting for a place none.
        row = AsterRow()
        _ = row.look(crew(Array(0 ..< 5)), now: at(0))
        var threw: [Double] = []
        for step in 0 ... 200 {
            let before = row, time = 5 + Double(step) / 20
            _ = row.look(crew([], through: ["a0", "a1", "a2", "a3", "a4"]), gives: true, now: at(time))
            if row.shown.indices.contains(where: { row.shown[$0]?.gives == true && before.shown[$0]?.gives != true }) { threw.append(time) }
        }
        check(threw.count == 5 && zip(threw, threw.dropFirst()).allSatisfy { $1 - $0 >= 1 }, "Five that are through at once throw one after the other, a second apart at least: \(threw)")
        row = AsterRow()
        _ = row.look(crew(Array(0 ..< 8)), now: at(0))
        _ = row.look(crew(Array(1 ..< 8), through: ["a0"]), gives: true, now: at(5))
        check(!row.shown.contains { $0?.gives == true }, "Where others wait for its place it throws none")

        // The spark flies from its place into the big one's hand, over the others, and never out of the row.
        var off: [String] = [], long = 0
        for place in 0 ..< AsterRow.places {
            let ways = stride(from: 0.0, through: 2.7, by: 1 / 60.0).compactMap { AsterMotion.gives([], from: place, $0).first { $0.name == .gift } }
            long = ways.count
            let left = Double(-AsterArt.apart * (place + 1))
            if let first = ways.first, let last = ways.last, !(left ... left + 17).contains(first.x) || !(-2 ... 6).contains(last.x) || ways.contains(where: { $0.y < 0 || $0.y > 39 }) { off.append("\(place): \(first.x) \(last.x)") }
        }
        check(off.isEmpty && (40 ... 50).contains(long), "Its spark flies from its place to the big one's hand in \(long) steps: \(off)")
        // As the big one catches, what its right hand holds goes on, and all is as before once it has.
        var run = AsterRun(.runs, begun: 0)
        let alone = [23.0, 24.5, 25.8].map(run.parts)
        run.gifts = [(0, 23)]
        let own = Set(AsterStance().parts.map(\.name))
        check(zip([23.0, 24.5, 25.8], alone).allSatisfy { t, parts in parts.filter { !own.contains($0.name) } == run.parts(t).filter { !own.contains($0.name) && $0.name != .gift && !AsterPart.Name.rays.contains($0.name) } }, "The command goes on behind it")
        check(run.parts(24.5).contains { if case .glows = $0.picture { true } else { false } } && run.parts(25.8) == alone[2] && run.ends >= 25.7, "It glows as it has it, and then stands as before")
        // Two shortly after each other: both fly, and its hand is still up for the second.
        run.gifts = [(0, 23), (2, 24.2)]
        let sparks = stride(from: 23.0, to: 27, by: 1 / 60.0).map { run.parts($0).count { $0.name == .gift } }, hand = stride(from: 24.0, to: 26.1, by: 1 / 60.0).map { run.stance($0).left }
        check(sparks.max() == 1 && (80 ... 100).contains(sparks.reduce(0, +)) && hand.allSatisfy { $0 < 0.01 }, "Two that are through shortly after each other: both sparks fly, one after the other, and its hand stays up for the second: \(sparks.reduce(0, +)), \(hand.max() ?? 9)")
        // Another act begins meanwhile: the spark is still caught. A question has no time for it.
        run.gifts = [(0, 23)]
        let next = AsterRun(.thinks, after: run, now: 23.8), asks = AsterRun(.asks, after: run, now: 23.8)
        check(next.parts(24.1).contains { $0.name == .gift } && next.ends >= 25.7 && asks.gifts.isEmpty, "A spark that is on its way is caught in the next act too, but not as it asks")
        check(run.stance(24.4).left < 0.1 && run.stance(24.4).up == 0, "It catches it with its left hand, and stays on the ground")
    }

    /// A helper comes as a shooting star.
    private static func asterFalls() {
        let at = AsterRig.at
        func crew(_ count: Int) -> AsterCrew { AsterCrew(agents: (0 ..< count).map { .init(id: "a\($0)", state: .works) }) }
        var row = AsterRow()
        _ = row.look(crew(0), now: at(0))
        _ = row.look(crew(3), falls: true, now: at(2))
        check(row.shown.compactMap { $0?.fell } == [true, false, false] && row.shown.compactMap { $0?.since } == [at(2.75), at(2.91), at(3.07)], "Of three that come together the first falls, and the others rise right after it has landed")
        row = AsterRow()
        _ = row.look(crew(3), falls: true, now: at(0))
        check(!row.shown.contains { $0?.fell == true }, "Those that are there as the chat comes into view don't fall")
        row = AsterRow()
        _ = row.look(crew(0), now: at(0))
        _ = row.look(crew(1), now: at(2))
        check(row.shown[0]?.fell == false && row.shown[0]?.since == at(2), "Without that one rises at once")

        // It falls on its own place, stays within the row's height, and is over soon.
        var off: [String] = []
        for place in 0 ..< AsterRow.places {
            let all = stride(from: 0.0, through: 2, by: 1 / 60.0).map { AsterMotion.fall(to: place, $0) }, ways = all.flatMap { $0.filter { $0.name == .fall } }, left = Double(-AsterArt.apart * (place + 1))
            guard let last = ways.last, (left ... left + 17).contains(last.x + 2), last.y > 30, ways.allSatisfy({ $0.y >= 0 }) else { off.append("\(place)"); continue }
            if !(all.last?.isEmpty ?? false) || all.contains(where: { $0.count > 6 }) { off.append("\(place) goes on") }
            // Then it stands there and waves, and from then on does as the others do.
            let stands = AsterFilm.Small(place: place, state: .works, came: 0.75, turned: 0.75, fell: true)
            let jumps = stride(from: 0.75, to: 6, by: 1 / 60.0).compactMap { stands.parts($0).first?.y }
            if zip(jumps, jumps.dropFirst()).contains(where: { abs($0 - $1) > 5 }) || !stands.parts(0.7).isEmpty { off.append("\(place) jumps") }
        }
        check(off.isEmpty, "It falls to its own place, sparks fly up there, and it stands: \(off)")
        var run = AsterRun(.watches, begun: -30)
        run.falls = [(1, 0, true)]
        check(run.stance(0.25).lookY < -1 && run.stance(0.25).lookX < -1 && run.stance(1.4).eyes == .happy && run.stance(3) == AsterRun(.watches, begun: -30).stance(3), "The big one looks up to it, is glad, and then looks at them all again")
        run.falls = [(1, 0, false)]
        check(run.stance(0.5) == AsterRun(.watches, begun: -30).stance(0.5) && run.parts(0.5).contains { $0.name == .fall }, "Where its eyes are at work they stay there")
    }

    /// A turn's steps as stars over its tick.
    private static func asterSky() {
        func lit(_ steps: Int, _ s: Double) -> (Int, Int, Int)? { if case .sky(let lit, let joined, let bright, _)? = AsterMotion.sky(steps, s).first?.picture { (lit, joined, bright) } else { nil } }
        check((0 ..< 3).allSatisfy { lit($0, 9) == nil }, "A turn of fewer than three steps has no sky: its tick is enough")
        check((3 ... 6).allSatisfy { lit($0, 9).map { [$0.0, $0.1, $0.2] } == [$0, 0, 0] }, "Three to six are so many stars, and not joined")
        check(lit(7, 9).map { [$0.0, $0.1, $0.2] } == [7, 6, 0] && lit(10, 9).map { [$0.0, $0.1, $0.2] } == [7, 6, 3] && lit(90, 9).map { [$0.0, $0.1, $0.2] } == [7, 6, 7], "From seven on they are Aster's sign, and more steps let more of them shine")
        // All of it within a second and a half, and then it stands.
        for steps in [3, 7, 20] {
            let end = AsterMotion.sky(steps, AsterMotion.lighting)
            check(AsterMotion.sky(steps, 0.5).isEmpty && !end.isEmpty && stride(from: AsterMotion.lighting, through: 9, by: 0.05).allSatisfy { AsterMotion.sky(steps, $0) == end }, "The sky of \(steps) steps is there after a second and a half, and stands still")
        }
        // Only the main conversation's own calls that went well are steps.
        let turn = AsterRig.open(AsterRig.call("a", .edit, .done), AsterRig.call("b", .execute, .failed), AsterRig.call("c", .read, .done), AsterRig.words)
        var inside = turn
        if let first = inside.items.firstIndex(where: { $0.id == "a" }) { inside.items[first].parent = "agent" }
        check(AsterTurn.steps(turn) == 2 && AsterTurn.steps(inside) == 1, "Its steps are the calls of its own that went well: \(AsterTurn.steps(turn)), \(AsterTurn.steps(inside))")
        // The tick and the star stay clear of it.
        let sky = AsterArt.flat(AsterMotion.sky(20, 9)), under = AsterArt.flat(AsterMotion.still(.done))
        check(!(0 ..< AsterArt.high).contains { y in (0 ..< AsterArt.wide).contains { sky.has($0, y) && under.has($0, y) } }, "It stands over the tick and beside the star, and on neither")
        // It stays as the chat rests, and goes with what comes next; what comes into view later has none.
        var done = AsterRun(.done, after: AsterRun(.writes, begun: 0), now: 10)
        done.sky = (9, done.begun)
        let rests = AsterRun(.rest, after: done, now: 20), next = AsterRun(.thinks, after: rests, now: 40)
        func has(_ run: AsterRun, _ t: Double) -> Bool { run.parts(t).contains { $0.name == .sky } }
        check(has(done, 12) && has(rests, 30) && has(next, next.begun + 0.2) && !has(next, next.begun + 0.5) && next.sky == nil && !has(AsterRun(.rest, begun: 0), 9), "It stays while the chat rests and goes out with the next message")
    }

    /// What a run of the page's is in the app.
    private static func asterRun(_ words: [Substring]) -> ((Double) -> [AsterPart])? {
        let rest = Array(words.dropFirst())
        switch words[0] {
        case "act":
            guard let scene = AsterScene(page: rest.last == "later" ? [rest[0]] : rest) else { return nil }
            let later = rest.last == "later" ? 57.0 : 0
            return { AsterMotion.parts(scene, later + $0, calms: true) }
        case "lively":
            guard let scene = AsterScene(page: rest) else { return nil }
            return { AsterMotion.parts(scene, $0 + scene.times.lively - 1, calms: false) }
        case "still":
            guard let scene = AsterScene(page: rest) else { return nil }
            return { _ in AsterMotion.still(scene) }
        case "from":
            guard let last = AsterScene(page: [rest[0]]), let at = Double(rest[1]), let scene = AsterScene(page: Array(rest.dropFirst(2))) else { return nil }
            let stood = AsterMotion.stance(last, at, calms: true)
            return { AsterMotion.parts(scene, $0, from: stood, after: last, at, calms: true) }
        case "idea":
            switch rest[0] {
            // Until it sleeps. On the page it wakes soon after.
            case "bud": return { AsterMotion.parts(.sleeps, 0.65 + $0, calms: true) }
            // It is caught by a star that does nothing else.
            case "spark": return { s in
                let at = s + 0.4031
                return AsterMotion.gives(AsterMotion.catches(AsterStance(), at).parts, from: 0, at) + [AsterMotion.small(0, 9, .through, since: at, gives: true)].compactMap { $0 }
            }
            case "falls": return { s in
                let at = s + 0.0031, stands = at - AsterMotion.falling
                return AsterMotion.fall(to: 0, at) + (stands > 0 ? [AsterMotion.small(0, stands, since: stands, fell: true)].compactMap { $0 } : [])
            }
            case "sky": return { s in AsterMotion.sky(7, 9, gone: s + 5.0031 > 6.7 ? s + 5.0031 - 6.7 : nil) }
            default: return nil
            }
        case "small":
            guard let place = Int(rest[0]) else { return nil }
            let states: [Substring: AsterCrew.State] = ["asks": .asks, "through": .through, "failed": .failed]
            guard let state = states[rest[1]] else { return { [AsterMotion.small(place, $0)].compactMap { $0 } } }
            return { [AsterMotion.small(place, 5 + $0, state, since: $0)].compactMap { $0 } }
        default: return nil
        }
    }

    /// What holds whatever the page says.
    private static func asterMotionRules() {
        /// Where everything is on the screen, in pixels.
        func seen(_ parts: [AsterPart], _ pixels: Double = 3) -> [String] {
            parts.map { "\($0.name.rawValue) \($0.picture) \(AsterMotion.near($0.x * pixels)) \(AsterMotion.near($0.y * pixels)) \($0.clip.map { "\(AsterMotion.near($0.y * pixels))" } ?? "")" }
        }
        /// When something changes in a stretch of time.
        func changes(_ scene: AsterScene, _ from: Double, _ to: Double) -> [Double] {
            var last: [String] = [], all: [Double] = []
            for frame in Int(from * 60) ... Int(to * 60) {
                let now = seen(AsterMotion.parts(scene, Double(frame) / 60, calms: true))
                if frame > Int(from * 60), now != last { all.append(Double(frame) / 60) }
                last = now
            }
            return all
        }
        var busy: [String] = [], restless: [String] = [], often: [String] = []
        for scene in AsterScene.atWork {
            let times = scene.times, from = times.lively + 1, all = changes(scene, from, from + times.calmLong), rate = Double(all.count) / times.calmLong
            often.append("\(scene) \(String(format: "%.1f", rate))")
            if rate > 7 { busy.append("\(scene): \(rate)") }
            if (zip(all, all.dropFirst()).map { $1 - $0 }.max() ?? 0) < 0.8 { restless.append("\(scene)") }
        }
        check(busy.isEmpty && restless.isEmpty, "After 20 seconds no scene at work changes more than 7 times a second, and each stands still for 0.8 seconds or more in every round: \(often.joined(separator: ", ")) \(busy) \(restless)")
        check(changes(.rest, 60.5, 75).isEmpty && changes(.sleeps, 60.5, 75).isEmpty, "A minute after an act nothing moves at rest, and a minute after it has fallen asleep nothing moves in its sleep")
        check([AsterScene.asks, .wave, .done, .wrong].allSatisfy { changes($0, $0.times.once ?? 0, 8).isEmpty || $0 == .wave }, "What came once stands still after that")

        // Every calm round is like the one before: looked at between the steps, where nothing lies on an edge.
        var apart: [String] = []
        for scene in AsterScene.atWork {
            let from = scene.times.lively + AsterMotion.turns, long = scene.times.calmLong
            for step in 0 ..< Int(long * 20) {
                let s = from + Double(step) / 20 + 0.0031
                func things(_ s: Double) -> [AsterPart] { AsterMotion.parts(scene, s, calms: true).filter { $0.name != .eyes } }
                let one = things(s), next = things(s + long)
                if one.map(\.picture) != next.map(\.picture) || zip(one, next).contains(where: { abs($0.x - $1.x) > 1e-6 || abs($0.y - $1.y) > 1e-6 }) { apart.append("\(scene) \(step)") }
            }
        }
        check(apart.isEmpty, "Every calm round is like the one before: \(apart.prefix(6))")

        // At work it never leaves the ground, and in no scene does it leave its box, but for what the card's edge cuts off.
        var hops: [AsterScene] = [], out: [String] = []
        for scene in AsterScene.all {
            let long = (scene.times.once ?? scene.times.lively) + scene.times.calmLong
            for frame in 0 ... Int(long * 30) {
                let s = Double(frame) / 30
                if AsterScene.atWork.contains(scene), AsterMotion.stance(scene, s, calms: true).up != 0 { hops.append(scene) }
                for part in AsterMotion.parts(scene, s, calms: true) where part.clip == nil {
                    if part.y < 0 || part.x < 0 || part.x + Double(AsterArt.cells(part.picture).wide) > 60.34 { out.append("\(scene) \(part.name.rawValue) \(part.x) \(part.y)") }
                }
            }
        }
        check(hops.isEmpty, "At work it never hops: \(Set(hops))")
        check(out.isEmpty, "Nothing leaves its box: \(out.prefix(6))")

        // Where it may not move everything stands on whole cells.
        let between = (AsterScene.all + [.watches]).filter { ![.wave, .round, .stretch, .shooting].contains($0) }.filter { scene in AsterMotion.still(scene).contains { $0.x != $0.x.rounded() || $0.y != $0.y.rounded() } }
        check(between.isEmpty, "Every still picture stands on whole cells: \(between)")

        // Each act cut off by the next at any moment: the star goes on from where it is, and jumps nowhere.
        var jumps: [String] = []
        for last in [AsterScene.runs, .compacts, .done, .asks, .reads, .sleeps] {
            for scene in AsterScene.atWork + [.rest, .fails(.command)] {
                for at in stride(from: 0.0, through: 6, by: 0.37) {
                    let from = AsterMotion.stance(last, at, calms: true), now = AsterMotion.passing(from, scene, 0, calms: true)
                    if AsterStance.glides.contains(where: { abs(from[keyPath: $0] - now[keyPath: $0]) > 0.001 }) { jumps.append("\(last) \(at) \(scene)") }
                }
            }
        }
        // It wakes: its arms open, and once they have it is as any other.
        let folded = AsterMotion.stance(.sleeps, 70, calms: true)
        let opens = stride(from: 0.0, through: 1.1, by: 1 / 60.0).map { AsterMotion.passing(folded, .thinks, $0, calms: true).folds }
        check(folded.folds == .shut && opens[0] == .shut && opens.last == AsterStance.Folds() && zip(opens, opens.dropFirst()).allSatisfy { abs($0.right - $1.right) < 0.3 }, "Asleep its arms are folded, and as it wakes they open")
        check(jumps.isEmpty, "Another act takes the star over as it stands: \(jumps.prefix(6))")

        // Shown at once while it still waited for the act before it: it begins, and asks for no time before that.
        var run = AsterRun(.thinks, after: AsterRun(.runs, begun: 0), now: 1.72)
        let waited = run.begun > 1.72 && run.begun <= 2.22
        run.before = nil
        check(waited && run.parts(1.72) == AsterMotion.parts(.thinks, 0), "An act that waits for the one before begins with its first picture where that one is gone")

        // From one act into the next, as the view plays it: no part of the star jumps, wherever the first one is cut off.
        var leaps: [String] = []
        for at in stride(from: 0.6, to: 24, by: 0.41) {
            for scene in [AsterScene.thinks, .edits, .rest, .asks] {
                let next = AsterRun(scene, after: AsterRun(.runs, begun: 0), now: at)
                let (last, first) = (next.stance(next.begun - 0.001), next.stance(next.begun + 0.001))
                if AsterStance.glides.contains(where: { abs(last[keyPath: $0] - first[keyPath: $0]) > 0.35 }) { leaps.append("\(scene) \(at)") }
                if scene == .asks, next.begun != at { leaps.append("it asks late, at \(at)") }
            }
        }
        check(leaps.isEmpty, "Each act goes on from where the one before it stands, and a question waits for nothing: \(leaps.prefix(6))")
        // A step that fails shows that on its own thing, which stays where it is; any other thing goes down first.
        func rises(_ scene: AsterScene, _ name: String) -> Double {
            let next = AsterRun(scene, after: AsterRun(.runs, begun: 0), now: 9)
            func top(_ t: Double) -> Double { next.parts(next.begun + t).first { $0.name.rawValue == name }?.y ?? 99 }
            return top(0.02) - top(0.6)
        }
        let fails = AsterRun(.fails(.command), after: AsterRun(.runs, begun: 0), now: 9)
        check(!stride(from: 0.0, to: 0.5, by: 0.02).contains { t in fails.parts(fails.begun + t).contains { ["runs.screen", "runs.text"].contains($0.name.rawValue) } }, "From the first moment there is one screen, the one that failed, and none sinks behind it")
        check(abs(rises(.fails(.command), "runs.failed")) < 1.01 && rises(.edits, "edits.sheet") > 20, "A step that fails keeps its thing where it is, and another thing comes up from below: \(rises(.fails(.command), "runs.failed")), \(rises(.edits, "edits.sheet"))")

        let began = ContinuousClock.now
        var parts = 0
        for frame in 0 ..< 1200 { parts += AsterMotion.parts(.runs, Double(frame) / 60, calms: true).count }
        print(String(format: "NOTE  Twenty seconds of an act, looked at 60 times a second, take %.1f ms (%d parts)", began.duration(to: .now) / .milliseconds(1), parts))
    }
}
