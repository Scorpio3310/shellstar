import AppKit
import SwiftUI

// Aster's view (AsterView.swift) in windows that are never shown: what its layers hold and when nothing moves on them, whether a
// click for its menu reaches it, and its pictures. Part of SHELLSTAR_TEST_ONLY=aster; SHELLSTAR_RENDER_ONLY=aster draws it.

/// A chat that a check changes, as a view follows it.
@MainActor @Observable
final class AsterStage {
    var look: AsterView.Look? = AsterView.Look(mood: .running, turn: AsterTurn(quiet: .now))
    /// What it was read for.
    @ObservationIgnored var reads = 0

    func acts(_ act: AsterAct) {
        let (mood, turn) = Self.of(act)
        look = AsterView.Look(mood: mood, turn: turn, crew: look?.crew ?? AsterCrew())
    }
    /// A chat in which an act holds.
    static func of(_ act: AsterAct) -> (SidebarMood, AsterTurn) {
        var turn = AsterTurn(quiet: .now), mood = SidebarMood.working
        func call(_ thing: AsterThing, _ status: ChatToolCall.Status) -> ChatTurn {
            let kind: ChatToolCall.Kind = switch thing { case .browser: .other; case .editing: .edit; case .command: .execute; case .reading: .read }
            return AsterRig.open(AsterRig.call("\(thing) \(status)", kind, status, name: thing == .browser ? AsterRig.browser : "tool"))
        }
        switch act {
        case .asks: mood = .waiting
        case .wentWrong: mood = .stopped
        case .waitsTurn: turn.held = true
        case .compacts: turn.open = AsterRig.open(AsterRig.press)
        case .failed(let thing): turn.open = call(thing, .failed)
        case .uses(let thing): turn.open = call(thing, .running)
        case .writes: turn.open = AsterRig.open(AsterRig.words)
        case .waitsForCrew: turn.open = AsterRig.open(); turn.awaits = true
        case .dots: turn.open = AsterRig.open()
        case .finished: mood = .running; turn.finished = "t"
        case .rests: mood = .running
        case .asleep: mood = .dormant
        }
        return (mood, turn)
    }
}

extension AsterView {
    /// The layers of the big star's parts.
    private var own: [CALayer] { parts.values.flatMap { $0.outer === $0.inner ? [$0.inner] : [$0.outer, $0.inner] } }
    /// The longest animation of the big star's parts whose name begins so.
    func goes(_ key: String) -> CAKeyframeAnimation? {
        own.flatMap { layer in (layer.animationKeys() ?? []).filter { $0.hasPrefix(key) }.compactMap { layer.animation(forKey: $0) as? CAKeyframeAnimation } }.max { $0.duration < $1.duration }
    }
    /// Whether a part of the big star plays one that begins so.
    func plays(_ key: String) -> Bool { own.contains { layer in (layer.animationKeys() ?? []).contains { $0.hasPrefix(key) && plays($0, on: layer) } } }
    /// An act is taking the place of another just now.
    var comes: Bool { run.map { CACurrentMediaTime() < $0.begun + AsterMotion.passes(AsterStance()) } ?? false }
    /// It stands there: every part has its picture.
    var drawn: Bool { !parts.isEmpty && parts.values.allSatisfy { $0.inner.contents != nil } }

    /// What a layer shows at a moment by what it was given, as Core Animation plays it: what comes once over the round, and else its own.
    private static func value(_ path: String, _ layer: CALayer, _ t: CFTimeInterval) -> Any? {
        for key in [once, round] {
            guard let film = layer.animation(forKey: key + " " + path) as? CAKeyframeAnimation, let values = film.values, let times = film.keyTimes, t >= film.beginTime else { continue }
            let since = (t - film.beginTime) / film.duration
            guard film.repeatCount == .infinity || since < 1 else { continue }
            let part = since - since.rounded(.down)
            return values[max(0, (times.lastIndex { $0.doubleValue <= part + 1e-9 } ?? 0)) % values.count]
        }
        return layer.value(forKey: path)
    }
    /// Where a small one is at a moment, in pixels from the big one's box. Nil where it isn't there.
    func little(_ place: Int, _ t: CFTimeInterval) -> (x: Int, y: Int)? {
        guard let point = (Self.value("position", small[place], t) as? NSValue)?.pointValue, small[place].contents != nil else { return nil }
        let dense = CGFloat(pixels) / size.cell, x = Int(((point.x - star.frame.minX) * dense).rounded())
        return x > AsterTrack.away.x / 2 ? (x, Int(((size.box.height - point.y) * dense).rounded())) : nil
    }
    /// Every part that can be seen at a moment: its picture, and its upper left corner in pixels from the box's.
    func shown(_ t: CFTimeInterval) -> [AsterPart.Name: (picture: CGImage, x: Int, y: Int, left: Int, top: Int)] {
        let dense = CGFloat(pixels) / size.cell
        func corner(_ layer: CALayer, _ high: CGFloat) -> (Int, Int)? {
            guard let point = (Self.value("position", layer, t) as? NSValue)?.pointValue else { return nil }
            return (Int((point.x * dense).rounded()), Int(((high - point.y) * dense).rounded()))
        }
        var all: [AsterPart.Name: (picture: CGImage, x: Int, y: Int, left: Int, top: Int)] = [:]
        for (name, part) in parts {
            let clipped = part.outer !== part.inner, high = CGFloat(AsterArt.high) * size.cell
            guard let picture = Self.value("contents", part.inner, t), let (x, y) = corner(part.inner, clipped ? part.outer.bounds.height : high), x > AsterTrack.away.x / 2 else { continue }
            let (left, top) = clipped ? corner(part.outer, high) ?? (0, 0) : (0, 0)
            all[name] = (picture as! CGImage, x, y, left, top)
        }
        return all
    }
}

/// The view in a window of its own, as a check has it.
@MainActor
final class AsterBench {
    let window: NSWindow, view = AsterView(), stage = AsterStage()
    var wishes = AsterView.Wishes(), front = false

    init(dark: Bool = true, still: Bool = false, strong: Bool = false) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 110), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView?.wantsLayer = true
        wishes = .init(still: still, strong: strong)
        view.wishes = { [unowned self] in wishes }
        view.front = { [unowned self] in front }
        view.setFrameOrigin(NSPoint(x: 20, y: 20))
        window.contentView?.addSubview(view)
    }
    func follow() { view.follow { [stage] in stage.reads += 1; return stage.look } }
    func end() { view.leave(); view.removeFromSuperview(); window.close() }
    /// Every animation that goes on, on any of its layers. One that is over may still be there, as no display shows this window.
    var moving: [String] {
        let own = view.parts.flatMap { name, part in [part.outer, part.inner].flatMap { layer in (layer.animationKeys() ?? []).filter { view.plays($0, on: layer) }.map { "star \($0) \(name)" } } }
        return own + view.small.enumerated().flatMap { index, layer in (layer.animationKeys() ?? []).filter { view.plays($0, on: layer) }.map { "\(index + 1) \($0)" } } + (view.star.animationKeys() ?? []) + (view.layer?.animationKeys() ?? [])
    }
    /// What it looks like, `scale` pixels to a point, on the ground of a chat.
    func picture(scale: Int = 2) -> NSBitmapImageRep {
        CATransaction.flush()
        let size = view.bounds.size, wide = Int(size.width) * scale, high = Int(size.height) * scale
        let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: high, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: wide * 4, bitsPerPixel: 32)!
        let context = CGContext(data: picture.bitmapData, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let dark = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        context.setFillColor(red: dark ? 0x1E / 255.0 : 1, green: dark ? 0x1E / 255.0 : 1, blue: dark ? 0x1E / 255.0 : 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: wide, height: high))
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        // A context goes by its own setting, not by the layers' filter.
        context.interpolationQuality = .none
        view.layer?.render(in: context)
        return picture
    }
}

extension Tests {
    private static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func light(_ colour: UInt32) -> Double {
            func part(_ shift: UInt32) -> Double { let x = Double(colour >> shift & 255) / 255; return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
        }
        let (x, y) = (light(a), light(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    static func asterView() async throws {
        asterFilm()
        await asterIdles()
        asterGiven()
        await asterThrows()
        await asterFalling()
        try asterDrawing()
        // Colours: the outlines and the number with Increase Contrast, and every sign without it.
        for dark in [true, false] {
            let ground: UInt32 = dark ? 0x1E1E1E : 0xFFFFFF, strong = AsterInk(dark: dark, strong: true), plain = AsterInk(dark: dark)
            let lines = ["b", "a", "g"].map { contrast(strong.colour($0)!, ground) }, signs = ["O", "E", "R", "M", "b", "g"].map { contrast(plain.colour($0)!, ground) }
            check((lines.min() ?? 0) >= 4.5 && (signs.min() ?? 0) >= 3, "Aster \(dark ? "on dark" : "on light"): outlines and number at least 4.5 to 1 with Increase Contrast, signs 3 to 1: \(lines.map { ($0 * 10).rounded() / 10 }) \(signs.map { ($0 * 10).rounded() / 10 })")
        }

        let bench = AsterBench(), view = bench.view, stage = bench.stage
        defer { bench.end() }
        check(view.hitTest(NSPoint(x: 200, y: 30)) == nil && !view.isAccessibilityElement() && view.accessibilityChildren()?.isEmpty != false, "Aster takes no click and is nothing to VoiceOver")
        bench.follow()
        check(view.act == .rests && bench.moving.isEmpty && view.drawn, "A chat at rest comes into view: one still picture, and no animation on any layer: \(bench.moving)")
        let reads = stage.reads
        try await Task.sleep(for: .milliseconds(600))
        check(stage.reads == reads, "Nothing is read while nothing changes")

        // At work: given once, and then it goes on by itself.
        stage.acts(.dots)
        check(await until { view.act == .dots }, "It begins to work")
        let round = view.goes(AsterView.round), once = view.goes(AsterView.once), ends = view.run?.ends ?? 0
        check(round?.calculationMode == .discrete && round?.repeatCount == .infinity && (round?.values?.count ?? 0) + 1 == round?.keyTimes?.count, "Core Animation has its calm round, step by step: \(round?.values?.count ?? 0) of them in \(round?.duration ?? 0) seconds")
        check(once?.calculationMode == .discrete && once?.repeatCount == 1 && (19 ... 21).contains(once?.duration ?? 0) && abs((once?.beginTime ?? 0) + (once?.duration ?? 0) - ends) < 0.001,
              "And over it what is played once until it is calm, for \(once?.duration ?? 0) seconds: \(once?.values?.count ?? 0) steps")
        check(abs((round?.beginTime ?? 0) + (round?.duration ?? 0) - ends) < 0.001, "The round is there from a whole one before: no moment is without it")
        let (before, looks) = (view.pictures, view.looks)
        try await Task.sleep(for: .milliseconds(1500))
        check(view.pictures == before && view.looks == looks && view.wakes == 0, "While it goes round the app has nothing to do: \(view.looks - looks) looks, \(view.wakes) times awake")

        // It asks: two hops, and then nothing moves.
        stage.acts(.asks)
        check(await until { view.act == .asks }, "It asks")
        let hops = view.goes(AsterView.once)
        check(abs((hops?.duration ?? 0) - 1.6) < 0.05 && view.goes(AsterView.round) == nil, "It hops for 1.6 seconds: \(hops?.duration ?? 0)")
        check(await until(.seconds(4)) { bench.moving.isEmpty }, "And then stands, with no animation on any layer: \(bench.moving)")

        // It has finished: the tick waits for the person, and is seen after four seconds.
        var seen: [String] = []
        view.seen = { seen.append($0); stage.acts(.rests) }
        stage.acts(.finished)
        check(await until { view.act == .finished } && view.plays(AsterView.once) && abs((view.goes(AsterView.once)?.duration ?? 0) - 1.9) < 0.05, "It has finished, and hops with its sparks")
        check(await until(.seconds(4)) { bench.moving.isEmpty }, "The tick stands still: \(bench.moving)")
        try await Task.sleep(for: .seconds(3))
        check(seen.isEmpty && view.act == .finished, "With the app behind, it stays")
        bench.front = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        let since = ContinuousClock.now
        check(await until(.seconds(6)) { !seen.isEmpty } && seen == ["t"] && since.duration(to: .now) > .seconds(3.9) && since.duration(to: .now) < .seconds(5), "In front it is seen after four seconds: \(since.duration(to: .now))")
        check(await until { view.act == .rests } && (58 ... 62).contains(view.goes(AsterView.once)?.duration ?? 0) && view.goes(AsterView.round) == nil, "Then it rests, and breathes and blinks for a minute, and then no more: \(view.goes(AsterView.once)?.duration ?? 0)")

        // The other acts that stand still.
        var restless: [String] = []
        for act in [AsterAct.wentWrong] {
            stage.acts(act)
            _ = await until(.seconds(3)) { view.act == act }
            if await !until(.seconds(5), { bench.moving.isEmpty }) || view.act != act { restless.append("\(act): \(bench.moving)") }
        }
        check(restless.isEmpty, "Gone wrong: once it stands so nothing moves: \(restless)")
        stage.acts(.asleep)
        check(await until(.seconds(3)) { view.act == .asleep }, "It falls asleep")
        let breath = view.goes(AsterView.once)
        check(bench.moving.allSatisfy { $0.hasPrefix("star once") } && !bench.moving.isEmpty && (58 ... 62).contains(breath?.duration ?? 0), "It breathes for a minute, and that ends: \(breath?.duration ?? 0), \(bench.moving)")

        // A turn of nine steps is done: its sky comes with the tick, and not where that was there before anybody looked.
        func nine() -> AsterView.Look {
            var turn = AsterStage.of(.finished).1
            turn.steps = 9
            return AsterView.Look(mood: .running, turn: turn)
        }
        stage.acts(.writes)
        _ = await until(.seconds(3)) { view.act == .writes }
        bench.front = false
        stage.look = nine()
        check(await until(.seconds(3)) { view.act == .finished } && view.run?.sky?.steps == 9 && view.parts[.sky] != nil && view.figures.first?.cells.has(45, 4) == true, "Nine steps are done: they stand over the tick, and the ground is behind them as well")
        stage.look = nil
        try await Task.sleep(for: .milliseconds(600))
        view.follow { [stage] in stage.reads += 1; return stage.look }
        stage.look = nine()
        check(await until(.seconds(3)) { view.act == .finished } && view.run?.sky == nil && view.parts[.sky] == nil, "In a chat that is opened later there is the tick alone")

        // With Reduce Motion there is only the whole sign.
        for (steps, there) in [(9, true), (5, false)] {
            let still = AsterBench(still: true)
            defer { still.end() }
            still.stage.acts(.writes)
            still.follow()
            _ = await until(.seconds(3)) { still.view.act == .writes }
            var turn = AsterStage.of(.finished).1
            turn.steps = steps
            still.stage.look = AsterView.Look(mood: .running, turn: turn)
            check(await until(.seconds(3)) { still.view.act == .finished } && (still.view.parts[.sky] != nil) == there && still.moving.isEmpty, "Where nothing may move \(steps) steps \(there ? "are Aster's sign, at once" : "are nothing but the tick")")
        }

        // The window is hidden: nothing runs, and nothing is read but whether it still is.
        stage.look?.crew = AsterCrew(agents: (0 ..< 7).map { .init(id: "a\($0)", state: .works) })
        stage.acts(.uses(.editing))
        check(await until(.seconds(12)) { view.row.shown.allSatisfy { $0 != nil } } && view.row.more == 2 && bench.moving.contains { $0.hasPrefix("star round") } && bench.moving.contains { $0.hasPrefix("star once") }, "At work with seven subagents: \(bench.moving) +\(view.row.more)")
        let kept = stage.look
        stage.look = nil
        check(await until { bench.moving.isEmpty }, "Behind another window nothing moves: \(bench.moving)")
        bench.front = false
        stage.look = AsterView.Look(mood: .running, turn: AsterStage.of(.finished).1)
        check(await until { view.act == .finished } && !view.plays(AsterView.once) && bench.moving.isEmpty, "It finished meanwhile: back in view it has its tick, and doesn't hop for it: \(bench.moving)")
        stage.look = nil
        try await Task.sleep(for: .milliseconds(600))
        stage.look = kept
        stage.acts(.asks)
        check(await until { view.act == .asks } && !view.plays(AsterView.once) && view.row.shown.allSatisfy { $0 != nil } && view.row.more == 2, "And all its subagents stand there at once")
        check(view.goes(AsterView.round) == nil && bench.moving.allSatisfy { $0.contains("round") }, "The small ones stand there, and hop in turn: \(bench.moving)")

        // Reduce Motion and Low Power Mode, live.
        stage.acts(.uses(.command))
        _ = await until { view.act == .uses(.command) }
        bench.wishes.still = true
        NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        check(bench.moving.isEmpty, "Low Power Mode is switched on: nothing moves from then: \(bench.moving)")
        var moving: [String] = []
        for act in AsterAct.all {
            view.show(act, .hops)
            if !bench.moving.isEmpty { moving.append("\(act)") }
        }
        check(moving.isEmpty, "With Reduce Motion no act moves: \(moving)")
        bench.wishes.still = false
        view.redraw()
        var weights: [Int] = []
        for act in AsterAct.all { view.show(act, .hops); weights.append(view.weight) }
        check((weights.max() ?? 0) < 700_000, "Through all acts the view keeps the pictures of two at a time: \((weights.max() ?? 0) / 1000) KB at the most")
        print("NOTE  Aster's pictures in the view, act by act: \(weights.map { $0 / 1000 }) KB")
        bench.wishes.still = true
        view.redraw()
        view.show(.uses(.editing), .straight)
        bench.wishes.still = false
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        check(bench.moving.contains { $0.hasPrefix("star round") }, "And off again it moves: \(bench.moving)")
        // Another look: the same act in its colours, with no coming.
        stage.acts(.dots)
        _ = await until { view.act == .dots }
        func body() -> CGImage? { view.parts[.body].flatMap { $0.inner.contents }.map { $0 as! CGImage } }
        let night = body(), phase = view.goes(AsterView.round)?.beginTime
        bench.window.appearance = NSAppearance(named: .aqua)
        check(await until { body() !== night } && view.goes(AsterView.round)?.beginTime == phase && phase != nil, "In light it is drawn in light, and goes on where it was")
        // Out of the window, and in one of another look.
        view.removeFromSuperview()
        check(bench.moving.isEmpty, "Out of its window nothing is left: \(bench.moving)")
        let day = bench.picture().tiffRepresentation
        bench.window.appearance = NSAppearance(named: .darkAqua)
        bench.window.contentView?.addSubview(view)
        check(view.act == .dots && bench.picture().tiffRepresentation != day && body()?.dataProvider?.data == night?.dataProvider?.data && night != nil, "Back in a window that is dark by now it is drawn in dark")

    }

    /// What the acts are made of, and what of it leaves the ground.
    private static func asterFilm() {
        // It hops as it asks and as it has finished, and for nothing else.
        let hops = AsterAct.all.filter { act in (0 ..< 400).contains { AsterMotion.stance(AsterScene(act), Double($0) / 20).up > 0 } }
        check(hops == [.asks, .finished], "It hops as it asks and as it has finished: \(hops)")
        check(AsterAct.waitsTurn.moves && AsterAct.waitsForCrew.moves && ![AsterAct.asks, .wentWrong, .finished, .rests, .asleep].contains(where: \.moves), "What waits for the person, has ended or rests has no round that goes on")
        check([AsterExtra.wave, .idle(.round), .idle(.shooting), .idle(.stretch)].allSatisfy { extra in
            let once = extra.scene.times.once ?? 9
            return once < 4 && AsterArt.flat(AsterMotion.parts(extra.scene, once)) == AsterFilm.still(extra == .wave ? .asks : .rests)
        }, "What it does of its own accord takes no more than four seconds, and ends as it stands")
        // How many pictures there are, and what the largest act weighs.
        var all: Set<AsterPicture> = [], most = 0
        func weight(_ pictures: Set<AsterPicture>) -> Int { pictures.reduce(0) { let cells = AsterArt.cells($1); return $0 + cells.wide * cells.high * 4 } }
        for act in AsterAct.all {
            let scene = AsterScene(act), run = AsterRun(scene, begun: 0)
            let one = Set(AsterFilm.tracks(from: 0, to: run.ends + (scene.goesOn ? scene.times.calmLong : 0), pixels: 3, run.parts).flatMap { $0.pictures.map(\.picture) })
            most = max(most, weight(one))
            all.formUnion(one)
        }
        check(all.count < 460 && most < 260_000, "All acts together are \(all.count) pictures of \(weight(all) / 1000) KB, and one act \(most / 1000) KB at the most")
        let began = ContinuousClock.now, run = AsterRun(.writes, begun: 0)
        let tracks = AsterFilm.tracks(from: 0, to: run.ends, pixels: 3, run.parts)
        print(String(format: "NOTE  The lists of an act until it is calm take %.1f ms: %d parts, %d steps", began.duration(to: .now) / .milliseconds(1), tracks.count, tracks.reduce(0) { $0 + $1.places.count + $1.pictures.count }))
    }

    /// What Core Animation is given is what the motion says, at every step: from one act to the next, with hands, calm, and in the second
    /// round of that, in both sizes.
    private static func asterGiven() {
        let bench = AsterBench(), view = bench.view
        defer { bench.end() }
        bench.follow()
        func hops(_ way: AsterShow.Way) -> Bool? {
            view.show(.dots, .straight)
            view.show(.asks, way)
            return view.run.map { run in stride(from: 0.0, to: 2, by: 0.02).contains { run.stance(run.begun + $0).up > 0 } }
        }
        check(hops(.hops) == true && hops(.comes) == false, "It hops as it asks, and not as it asks again soon after")
        var apart: [String] = [], looked = 0
        let pairs: [(AsterAct, AsterAct)] = [(.rests, .dots), (.dots, .uses(.reading)), (.uses(.reading), .uses(.editing)), (.uses(.editing), .uses(.command)), (.uses(.command), .failed(.command)), (.failed(.command), .uses(.command)),
                                             (.uses(.command), .uses(.browser)), (.uses(.browser), .compacts), (.compacts, .writes), (.writes, .asks), (.asks, .waitsTurn), (.waitsTurn, .waitsForCrew), (.waitsForCrew, .finished), (.finished, .rests),
                                             (.rests, .asleep), (.asleep, .wentWrong), (.wentWrong, .dots)]
        for size in AsterSize.allCases {
            view.size = size
            for (last, act) in pairs {
                view.show(last, .straight)
                view.show(act, .hops)
                guard let run = view.run else { apart.append("\(act): no run"); continue }
                let from = view.goes(AsterView.once)?.beginTime ?? run.begun, until = run.ends + (act.moves ? 40 : 1), pixels = Double(view.pixels)
                func check(_ t: Double, at: Double) {
                    let shown = view.shown(t)
                    // Once it is calm each part plays its round again, and that is what its list says: the same step of the first one.
                    func again(_ long: Double) -> [AsterPart] { run.parts(run.ends + Double(Int(((at - run.ends) * 60).rounded()) % Int((long * 60).rounded())) / 60) }
                    let calm = at > run.ends && act.moves
                    let parts = calm ? again(run.scene.times.calmLong).filter { $0.name != .eyes } + again(24).filter { $0.name == .eyes } : run.parts(at)
                    looked += 1
                    var off = Set(shown.keys) != Set(parts.map(\.name)) ? "\(shown.keys.map(\.rawValue).sorted()) and not \(parts.map(\.name.rawValue).sorted())" : ""
                    for part in parts where off.isEmpty {
                        guard let one = shown[part.name] else { continue }
                        let left = part.clip.map { Int(AsterMotion.near($0.x * pixels)) } ?? 0, top = part.clip.map { Int(AsterMotion.near($0.y * pixels)) } ?? 0
                        let x = Int(AsterMotion.near(part.x * pixels)), y = Int(AsterMotion.near(part.y * pixels))
                        if one.picture !== view.image(part.picture) { off = "\(part.name.rawValue) has another picture" }
                        else if one.x + one.left != x || one.y + one.top != y || one.left != left || one.top != top { off = "\(part.name.rawValue) at \(one.x + one.left), \(one.y + one.top) and not \(x), \(y)" }
                    }
                    if !off.isEmpty { apart.append("\(size) \(last) to \(act), \(String(format: "%.2f", at - run.begun)): \(off)") }
                }
                // A step holds until the next: looked at a little after each.
                for step in stride(from: 0, to: Int((run.ends - from) * 60) - 1, by: 7) { check(from + Double(step) / 60 + 0.004, at: from + Double(step) / 60) }
                for step in stride(from: 0, to: Int((until - run.ends) * 60), by: 11) { check(run.ends + Double(step) / 60 + 0.004, at: run.ends + Double(step) / 60) }
            }
        }
        asterLittle(view, &apart, &looked)
        check(apart.isEmpty && looked > 5000, "What Core Animation plays is where the motion has every part, in \(looked) moments of \(pairs.count) changes in both sizes: \(apart.count) apart \(apart.prefix(8))")
    }

    /// The same for the small ones: as they come, ask, fail, finish and make way, and at work for ever.
    private static func asterLittle(_ view: AsterView, _ apart: inout [String], _ looked: inout Int) {
        let now = CACurrentMediaTime()
        var ones: [(String, AsterFilm.Small)] = []
        for place in 0 ..< AsterRow.places {
            ones.append(("comes", AsterFilm.Small(place: place, state: .works, came: now + 0.16 * Double(place), turned: now)))
            ones.append(("works", AsterFilm.Small(place: place, state: .works, came: now - 31, turned: now - 31)))
            ones.append(("asks", AsterFilm.Small(place: place, state: .asks, came: now - 3, turned: now)))
            ones.append(("fails", AsterFilm.Small(place: place, state: .failed, came: now - 3, turned: now)))
            ones.append(("is through", AsterFilm.Small(place: place, state: .through, came: now - 9, turned: now)))
            ones.append(("makes way", AsterFilm.Small(place: place, state: .works, came: now - 3, turned: now - 3, leaves: now)))
        }
        for size in AsterSize.allCases {
            view.size = size
            for (what, one) in ones {
                let layer = view.small[one.place]
                layer.removeAllAnimations()
                view.play(one, on: layer, from: now)
                for step in stride(from: 0, to: 60 * 50, by: 7) {
                    let at = now + Double(step) / 60, pixels = Double(view.pixels)
                    // The round has steps of its own, from when it begins.
                    let since: Double = ((at + 0.004 - one.ends) * 60).rounded(.down) / 60
                    let time: Double = at < one.ends ? at : one.ends + since
                    let shown = view.little(one.place, at + 0.004)
                    var expected: (x: Int, y: Int)?
                    if let part = one.parts(time).first { expected = (Int(AsterMotion.near(part.x * pixels)), Int(AsterMotion.near(part.y * pixels))) }
                    looked += 1
                    if shown == nil && expected == nil { continue }
                    guard let shown, let expected, shown.x == expected.x, shown.y == expected.y else { apart.append("\(size) small \(one.place) \(what) at \(String(format: "%.2f", at - now)): \(String(describing: shown)) and not \(String(describing: expected))"); break }
                }
            }
        }
    }

    private static func asterCrew(_ here: Range<Int>, through: Set<String> = []) -> AsterCrew { AsterCrew(agents: here.map { .init(id: "a\($0)", state: .works) }, through: through) }
    /// Several chats at once, as an act holds in each. `read`: the person has scrolled up in it.
    private static func asterBenches(_ acts: [(act: AsterAct, read: Bool, still: Bool)], _ crew: AsterCrew) -> [AsterBench] {
        acts.map { act, read, still in
            let bench = AsterBench(still: still)
            bench.view.reads = { read }
            bench.stage.acts(act)
            bench.stage.look?.crew = crew
            bench.follow()
            return bench
        }
    }

    /// In the view: small ones that are through throw their sparks, where the big one's hand is free and nobody reads above.
    private static func asterThrows() async {
        let benches = asterBenches([(.waitsForCrew, false, false), (.dots, true, false), (.asks, false, false), (.waitsForCrew, false, true)], asterCrew(0 ..< 4))
        defer { for one in benches { one.end() } }
        for one in benches { one.stage.look?.crew = asterCrew(2 ..< 4, through: ["a0", "a1"]) }
        var threw = [[Int]](repeating: [], count: benches.count), most = 0, flew = false
        for _ in 0 ..< 70 {
            try? await Task.sleep(for: .milliseconds(50))
            for (index, one) in benches.enumerated() { for gift in one.view.run?.gifts ?? [] where !threw[index].contains(gift.place) { threw[index].append(gift.place) } }
            most = max(most, benches[0].view.run?.gifts.count ?? 0)
            flew = flew || benches[0].view.shown(CACurrentMediaTime())[.gift] != nil
        }
        check(threw == [[0, 1], [], [], []], "Two that are through throw their sparks one after the other; none does while the person reads above, as it asks, or where nothing may move: \(threw)")
        check(most == 2 && flew, "The second one flies while the first is still being caught")
    }

    /// In the view: the first of those that come falls, where nobody reads above and nothing weightier goes on.
    private static func asterFalling() async {
        let benches = asterBenches([(.waitsForCrew, false, false), (.uses(.command), false, false), (.dots, true, false), (.asks, false, false), (.waitsForCrew, false, true)], AsterCrew())
        defer { for one in benches { one.end() } }
        for one in benches { one.stage.look?.crew = asterCrew(0 ..< 3) }
        var fell = [[String]](repeating: [], count: benches.count), flew = false
        for _ in 0 ..< 60 {
            try? await Task.sleep(for: .milliseconds(50))
            for (index, one) in benches.enumerated() where fell[index].isEmpty { fell[index] = (one.view.run?.falls ?? []).map { "\($0.place)\($0.greets ? " and it looks" : "")" } }
            flew = flew || benches[0].view.shown(CACurrentMediaTime())[.fall] != nil
        }
        check(fell == [["0 and it looks"], ["0"], [], [], []] && flew, "Of three the first falls, and the big one looks after it where its eyes are free; none falls while the person reads above, as it asks, or where nothing may move: \(fell)")
        check(benches.allSatisfy { $0.view.row.shown.count { $0 != nil } == 3 }, "And all of them stand there")
    }

    /// The page of the drawing, as letters: `drawing.js` writes them.
    static let asterPage: [String: String] = {
        guard let path = ProcessInfo.processInfo.environment["SHELLSTAR_ASTER_DRAWING"], let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [:] }
        var all: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2)
            if parts.count == 3 { all[parts[0] + " " + parts[1]] = String(parts[2]) }
        }
        return all
    }()
    /// Every picture of the page is the app's, cell by cell, and every colour.
    private static func asterDrawing() throws {
        guard !asterPage.isEmpty else { return print("NOTE  The drawing to compare Aster with was not given (SHELLSTAR_ASTER_DRAWING)") }
        var apart: [String] = [], seen: Set<String> = []
        func same(_ name: String, _ n: Int, _ cells: AsterCells) {
            seen.insert("\(name) \(n)")
            if asterPage["\(name) \(n)"] != cells.letters { apart.append("\(name) \(n)" + (asterPage["\(name) \(n)"] == nil ? " (none)" : "")) }
        }
        for more in [5, 10, 36, 48, 72, 99] { same("count", more, AsterArt.count(more)) }
        var colours = 0
        for (name, dark) in [("ink-night", true), ("ink-day", false)] {
            for (key, colour) in asterPage where key.hasPrefix(name + " ") {
                seen.insert(key)
                colours += 1
                if AsterInk(dark: dark).colour(key.last!) != UInt32(colour, radix: 16) { apart.append(key) }
            }
        }
        let missed = Set(asterPage.keys.filter { $0.hasPrefix("count") || $0.hasPrefix("ink-") }).subtracting(seen)
        check(apart.isEmpty && missed.isEmpty && colours > 80, "The number and the colours are the page's, cell by cell: \(seen.count - colours) pictures and \(colours) colours: \(Array(apart.prefix(12))) \(Array(missed.prefix(8)))")
    }

    // MARK: Its menu

    /// A window with a scrolled column and a dock under it, put together as the Chat view does it, with Aster on the dock's edge.
    private struct Scene: View {
        let stage: AsterStage
        var body: some View {
            ScrollView { Text(String(repeating: "The column's words. ", count: 600)).padding(24) }
                .defaultScrollAnchor(.top, for: .alignment)
                .overlay(alignment: .bottom) { Color.clear.frame(height: 40).allowsHitTesting(false) }
                .scrollEdgeEffectStyle(.hard, for: .top)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 8) { RoundedRectangle(cornerRadius: 18).fill(.gray).frame(height: 90).overlay { Button("Send") {} } }
                        .background(alignment: .topTrailing) {
                            AsterFigure(chat: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!, source: { stage.look })
                                .padding(.trailing, 18)
                                .alignmentGuide(.top) { $0[.bottom] }
                        }
                        .frame(maxWidth: 680).padding(.horizontal, 24).padding(.top, 4).padding(.bottom, 14).frame(maxWidth: .infinity)
                        .background(alignment: .top) { LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.25)) }
                }
        }
    }

    /// The small things it does of itself are played by its view, and none of them where it may not move.
    private static func asterIdles() async {
        for still in [false, true] {
            let bench = AsterBench(still: still), view = bench.view
            defer { bench.end() }
            var now = AsterRig.start
            view.clock = { now }
            func look(_ mood: SidebarMood, at seconds: Double) async {
                now = AsterRig.at(seconds)
                let reads = bench.stage.reads
                bench.stage.look = AsterView.Look(mood: mood, turn: AsterTurn(quiet: AsterRig.start))
                _ = await until { bench.stage.reads > reads }
            }
            bench.stage.look = AsterView.Look(mood: .running, turn: AsterTurn(quiet: AsterRig.start))
            bench.follow()
            check(view.act == .rests && !view.plays(AsterView.once), "It comes to a chat at rest and only stands there")
            await look(.running, at: 41)
            check(view.act == .rests && view.plays(AsterView.once) == !still, still ? "With Reduce Motion it does nothing of itself at rest" : "After 40 seconds at rest it does a small thing")
            // Once that is over, the next look leaves nothing of it on the layer.
            _ = await until(.seconds(5)) { !view.plays(AsterView.once) }
            await look(.running, at: 45)
            check(view.goes(AsterView.once) == nil && view.act == .rests, "What is over is on no layer after the next look")
            await look(.waiting, at: 50)
            _ = await until(.seconds(5)) { !view.plays(AsterView.once) }
            await look(.waiting, at: 71)
            check(view.act == .asks && view.plays(AsterView.once) == !still, still ? "And waves to nobody" : "It asks, and after 20 seconds it waves")
            guard !still else { continue }
            // The next small thing at rest would be a star that falls. Over a turn's own stars it is another.
            now = AsterRig.at(73)
            var turn = AsterTurn(quiet: AsterRig.start)
            (turn.finished, turn.steps) = ("t", 9)
            bench.stage.look = AsterView.Look(mood: .running, turn: turn)
            _ = await until { view.act == .finished }
            await look(.running, at: 75)
            check(view.act == .rests && view.run?.sky?.steps == 9, "The stars of a turn stay as its tick goes and the chat rests")
            await look(.running, at: 121)
            check(view.act == .rests && view.run?.extra?.scene == .round, "While the stars of a turn stand there none falls through them: \(String(describing: view.run?.extra?.scene))")
        }
    }

    /// Whether a view that stands out over the dock's frame gets a click for a menu, and no other.
    static func asterMenu() async throws {
        let stage = AsterStage(), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Scene(stage: stage))
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> AsterView? { view as? AsterView ?? view.subviews.lazy.compactMap(find).first }
        check(await until { host.layoutSubtreeIfNeeded(); return find(host)?.act != nil }, "Aster is in the window")
        guard let view = find(host) else { return }
        let place = view.convert(view.bounds, to: nil), star = view.convert(CGPoint(x: view.star.frame.minX + 15, y: 15), to: nil)
        check(place.size == AsterSize.small.box && place.maxX == 640 - 24 - 18 && place.minY == 14 + 90, "It stands on the dock's edge, 18 points before its end: \(place)")
        func event(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        // A large one takes its clicks where it is seen, and no more: at rest the star alone, half as wide again.
        view.size = .large
        let large = view.star.frame
        check(large.size == CGSize(width: 90, height: 66) && view.covers(CGPoint(x: large.minX + 43, y: 40)) && !view.covers(CGPoint(x: large.minX + 45, y: 40)) && !view.covers(CGPoint(x: large.minX - 1, y: 40)), "The large star has the clicks that fall on it, and none beside it")
        view.size = .small
        var opened: [NSMenu] = []
        view.opens = { opened.append($0); return nil }
        let frame = window.contentView?.superview
        /// A click as AppKit takes it from its queue: whether the view at its point is Aster, and its menu then. In a window that is
        /// never shown AppKit asks for that view and goes no further, with any view: what follows is done here.
        func click(_ type: NSEvent.EventType, _ point: CGPoint) -> Bool {
            NSApp.postEvent(event(type, point), atStart: true)
            guard let next = NSApp.nextEvent(matching: [.leftMouseDown, .rightMouseDown], until: Date(timeIntervalSinceNow: 1), inMode: .default, dequeue: true),
                  NSApp.currentEvent === next, let taker = frame?.hitTest(point) as? AsterView else { return false }
            taker.rightMouseDown(with: next)
            return true
        }
        let right = click(.rightMouseDown, star)
        check(right && opened.count == 1 && opened.last?.items.map(\.title) == ["Hide Aster", "Aster Settings…"],
              "A right-click on Aster, which stands out over the dock's frame, reaches it and asks for its menu: \(right), \(opened.last?.items.map(\.title) ?? [])")
        check(!click(.leftMouseDown, star) && opened.count == 1, "A click doesn't")
        // Which views a click is for, by what AppKit asks.
        func taker(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) -> NSView? {
            view.event = { event(type, point, flags) }
            defer { view.event = { NSApp.currentEvent } }
            return frame?.hitTest(point)
        }
        check(taker(.rightMouseDown, star) === view && taker(.leftMouseDown, star, .control) === view, "It takes a right-click and a Control-click")
        let others: [(NSEvent.EventType, CGPoint)] = [(.leftMouseDown, star), (.otherMouseDown, star), (.mouseMoved, star), (.rightMouseDown, CGPoint(x: place.minX + 10, y: star.y)), (.rightMouseDown, CGPoint(x: place.maxX - 8, y: star.y)), (.rightMouseDown, CGPoint(x: 60, y: 300)), (.rightMouseDown, CGPoint(x: star.x, y: 60))]
        let taken = others.filter { taker($0.0, $0.1) === view }
        check(taken.isEmpty && taker(.leftMouseDown, star) != nil, "Every other click goes to what is under it: \(taken)")
        check(!click(.rightMouseDown, CGPoint(x: 60, y: 300)) && opened.count == 1, "A right-click on the column's words has no menu of Aster's")
        var said: [String] = []
        view.hide = { said.append("hide") }
        view.settings = { said.append("settings") }
        for item in opened.last?.items ?? [] { _ = item.target?.perform(item.action, with: item) }
        check(said == ["hide", "settings"], "Its two items do what they say: \(said)")
    }

    // MARK: Pictures

    private static func asterColour(_ dark: Bool) -> NSColor { NSColor(srgbRed: dark ? 0x1E / 255.0 : 1, green: dark ? 0x1E / 255.0 : 1, blue: dark ? 0x1E / 255.0 : 1, alpha: 1) }
    /// A sheet of `size` points at two pixels each, on the ground of a chat.
    private static func asterSheet(_ size: CGSize, _ dark: Bool, _ draw: () -> Void) -> NSBitmapImageRep {
        let sheet = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        sheet.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
        asterColour(dark).setFill()
        NSRect(origin: .zero, size: size).fill()
        NSGraphicsContext.current?.imageInterpolation = .none
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return sheet
    }
    private static func asterSay(_ words: String, _ x: CGFloat, _ y: CGFloat, _ dark: Bool) {
        (words as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: dark ? NSColor(white: 0.75, alpha: 1) : NSColor(white: 0.3, alpha: 1)])
    }
    private static func asterName(_ act: AsterAct) -> String {
        switch act {
        case .uses(let thing): "\(thing)"
        case .failed(let thing): "\(thing) failed"
        default: "\(act)"
        }
    }

    /// Every act from the app's own view, in dark, light and with Increase Contrast, the row, and the acts as they move: into build/aster.
    static func renderAster() throws {
        let folder = URL(fileURLWithPath: "build/aster")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func turn(_ seconds: Double = 0.01) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        func write(_ sheet: NSBitmapImageRep, _ name: String) throws { try sheet.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png")) }
        /// How many pixels of the view's picture, from a place on, aren't what the cells say.
        func apart(_ picture: NSBitmapImageRep, _ cells: AsterCells, _ ink: AsterInk, x: CGFloat, _ size: AsterSize = .small) -> Int {
            let side = Int(size.cell * 2)
            var count = 0
            for row in 0 ..< cells.high {
                for column in 0 ..< cells.wide {
                    let colour = ink.colour(cells[column, row]) ?? (ink.dark ? 0x1E1E1E : 0xFFFFFF)
                    for (i, j) in [(0, 0), (side - 1, side - 1)] {
                        var pixel = [Int](repeating: 0, count: 5)
                        picture.getPixel(&pixel, atX: Int(x * 2) + column * side + i, y: picture.pixelsHigh - (cells.high - row) * side + j)
                        if (0 ..< 3).contains(where: { abs(pixel[$0] - Int(colour >> UInt32(16 - $0 * 8) & 255)) > 1 }) { count += 1 }
                    }
                }
            }
            return count
        }
        func image(_ picture: NSBitmapImageRep) -> NSImage {
            let image = NSImage(size: AsterSize.small.box)
            picture.size = AsterSize.small.box
            image.addRepresentation(picture)
            return image
        }
        let wide = CGFloat(AsterArt.wide), high = CGFloat(AsterArt.high), whole = AsterSize.small.box.width, box = NSRect(x: whole - wide, y: 0, width: wide, height: high)
        var off: [String] = []

        for (name, dark, strong) in [("dark", true, false), ("light", false, false), ("dark-contrast", true, true), ("light-contrast", false, true)] {
            let bench = AsterBench(dark: dark, still: true, strong: strong), ink = AsterInk(dark: dark, strong: strong)
            defer { bench.end() }
            bench.follow()
            turn()
            // Each act as it stands with Reduce Motion, and beside it the pictures that Core Animation is given: as it comes, with hands, and calm.
            var stills: [NSImage] = [], films: [[NSImage]] = []
            for act in AsterAct.all {
                bench.wishes.still = true
                bench.view.redraw()
                bench.view.show(act, .straight)
                turn()
                let picture = bench.picture(), count = apart(picture, AsterFilm.still(act), ink, x: whole - wide)
                stills.append(image(picture))
                if count > 0 { off.append("\(asterName(act)) \(name) \(count)") }
                bench.view.size = .large
                let large = apart(bench.picture(), AsterFilm.still(act), ink, x: AsterSize.large.box.width - bench.view.star.frame.width, .large)
                if large > 0 { off.append("\(asterName(act)) \(name), large: \(large)") }
                bench.view.size = .small
                bench.wishes.still = false
                bench.view.redraw()
                bench.view.show(act == .dots ? .rests : .dots, .straight)
                bench.view.show(act, .hops)
                let run = bench.view.run ?? AsterRun(.rest, begun: 0)
                let times = [0.03, 0.08, 0.15, 0.22, 0.3, 0.38, 0.46] + (act.moves ? [1.2, 2, 2.9, 3.7, 4.6, 5.5, 24.5, 27, 29, 31] : [0.55, 0.65, 0.75, 0.9, 1, 1.15, 1.3, 1.5, 1.8, 2.5])
                films.append(times.compactMap { asterPaint(run.parts(run.begun + $0), ink, 3) }.map { NSImage(cgImage: $0, size: CGSize(width: wide, height: high)) })
            }
            let line = high + 12, size = CGSize(width: 190 + 17 * (wide + 6), height: line * CGFloat(AsterAct.all.count) + 10)
            try write(asterSheet(size, dark) {
                for (index, act) in AsterAct.all.enumerated() {
                    let y = size.height - line * CGFloat(index + 1)
                    asterSay(asterName(act), 8, y + 14, dark)
                    stills[index].draw(in: NSRect(x: 112, y: y, width: wide, height: high), from: box, operation: .copy, fraction: 1)
                    for (place, one) in films[index].enumerated() { one.draw(in: NSRect(x: 190 + CGFloat(place) * (wide + 6), y: y, width: wide, height: high)) }
                }
            }, "acts-" + name)
            // The row: from the view with so many subagents, one asking and one failed where there are five.
            var rows: [(String, NSImage)] = []
            for count in [0, 1, 3, 5, 6, 10, 50, 120] {
                for signs in [false, true] where !signs || count >= 5 {
                    let one = AsterBench(dark: dark, still: true, strong: strong)
                    var now = AsterRig.start
                    one.view.clock = { now }
                    func crew(_ signs: Bool) -> AsterCrew { AsterCrew(agents: (0 ..< count).map { .init(id: "a\($0)", state: !signs ? .works : $0 == 1 ? .asks : $0 == 3 ? .failed : .works) }) }
                    one.stage.acts(count == 0 ? .rests : .waitsForCrew)
                    one.stage.look?.crew = crew(false)
                    one.follow()
                    if signs {
                        now = AsterRig.at(2)
                        one.stage.look?.crew = crew(true)
                        turn(0.6)
                    }
                    let picture = one.picture()
                    rows.append(("\(count)" + (signs ? ", one asks, one failed" : ""), image(picture)))
                    for size in AsterSize.allCases {
                        one.view.size = size
                        let picture = size == .small ? picture : one.picture()
                        for place in 0 ..< min(count, AsterRow.places) {
                            let state: AsterCrew.State = !signs ? .works : place == 1 ? .asks : place == 3 ? .failed : .works
                            var stands = AsterCells(AsterArt.smallWide, AsterArt.smallHigh)
                            let still = AsterMotion.still(place, state)
                            stands.put(AsterArt.cells(still.picture), 0, Int(still.y) - 14)
                            let wrong = apart(picture, stands, ink, x: size.box.width - CGFloat(AsterArt.wide + (place + 1) * AsterArt.apart) * size.cell, size)
                            if wrong > 0 { off.append("small one \(place) of \(rows.last!.0), \(name), \(size): \(wrong)") }
                        }
                        if count > AsterRow.places {
                            let more = AsterArt.count(count - AsterRow.places), x = one.view.number.frame.minX
                            let wrong = apart(picture, more, ink, x: x, size)
                            if wrong > 0 || x < 0 { off.append("number of \(rows.last!.0), \(name), \(size): \(wrong) at \(x)") }
                        }
                    }
                    one.end()
                }
            }
            try write(asterSheet(CGSize(width: whole + 190, height: CGFloat(rows.count) * 54 + 8), dark) {
                for (index, one) in rows.enumerated() {
                    let y = CGFloat(rows.count - index - 1) * 54 + 4
                    asterSay(one.0, 8, y + 6, dark)
                    one.1.draw(in: NSRect(x: 170, y: y, width: whole, height: high))
                }
            }, "row-" + name)
            if !strong { try asterMoving(folder.appendingPathComponent("moving-\(name).gif"), dark: dark) }
        }
        check(off.isEmpty, "The view shows every act, small one and number cell by cell, in each look and in both sizes: \(off.prefix(10).joined(separator: ", "))")
    }

    /// Parts at their places in whole pixels, as the layers have them.
    static func asterPaint(_ parts: [AsterPart], _ ink: AsterInk, _ pixels: Int) -> CGImage? {
        let (wide, high) = (AsterArt.wide * pixels, AsterArt.high * pixels)
        guard let context = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .none
        func near(_ cells: Double) -> Int { Int(AsterMotion.near(cells * Double(pixels))) }
        for part in parts {
            guard let picture = AsterArt.cells(part.picture).image(ink) else { continue }
            context.saveGState()
            if let clip = part.clip { context.clip(to: CGRect(x: near(clip.x), y: high - near(clip.y) - Int(clip.high) * pixels, width: Int(clip.wide) * pixels, height: Int(clip.high) * pixels)) }
            context.draw(picture, in: CGRect(x: near(part.x), y: high - near(part.y) - picture.height * pixels, width: picture.width * pixels, height: picture.height * pixels))
            context.restoreGState()
        }
        return context.makeImage()
    }

    /// The acts as they move, 12 seconds of them, 25 pictures a second: one after the other, as in a chat, and each by itself.
    private static func asterMoving(_ file: URL, dark: Bool) throws {
        let ink = AsterInk(dark: dark), acts: [AsterAct] = [.dots, .uses(.reading), .uses(.editing), .uses(.command), .uses(.browser), .writes, .compacts, .waitsTurn, .failed(.command), .asks, .finished, .wentWrong, .rests, .asleep, .waitsForCrew]
        let films = acts.map { act -> [CGImage?] in
            let rests = AsterRun(.rest, begun: -100)
            var run = AsterRun(AsterScene(act), after: rests, now: 0.6)
            if act == .rests { run.extra = (.shooting, 4) }
            return (0 ..< 300).map { let t = Double($0) / 25; return asterPaint(t < 0.6 ? rests.parts(t) : run.parts(t), ink, 3) }
        }
        let scale = 3, columns = 5, wide = AsterArt.wide * scale + 20, high = AsterArt.high * scale + 34, size = (wide * columns, high * ((acts.count + columns - 1) / columns))
        guard let to = CGImageDestinationCreateWithURL(file as CFURL, "com.compuserve.gif" as CFString, 300, nil) else { return check(false, "The film can be written") }
        CGImageDestinationSetProperties(to, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for t in 0 ..< 300 {
            let context = CGContext(data: nil, width: size.0, height: size.1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(asterColour(dark).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: size.0, height: size.1))
            context.interpolationQuality = .none
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            for (index, act) in acts.enumerated() {
                let x = index % columns * wide + 10, y = size.1 - (index / columns + 1) * high + 24, film = films[index]
                if let one = film[t % film.count] { context.draw(one, in: CGRect(x: x, y: y, width: AsterArt.wide * scale, height: AsterArt.high * scale)) }
                asterSay(asterName(act), CGFloat(x), CGFloat(y) - 18, dark)
            }
            NSGraphicsContext.restoreGraphicsState()
            if let frame = context.makeImage() { CGImageDestinationAddImage(to, frame, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.04]] as CFDictionary) }
        }
        check(CGImageDestinationFinalize(to), "Drew the acts as they move: \(file.lastPathComponent)")
    }
}
