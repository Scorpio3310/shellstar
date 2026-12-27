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
        ([view.star, view.number] + view.small).enumerated().flatMap { index, layer in (layer.animationKeys() ?? []).filter { view.plays($0, on: layer) }.map { "\(index) \($0)" } } + (view.layer?.animationKeys() ?? [])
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
        check(view.act == .rests && bench.moving.isEmpty && view.star.contents != nil, "A chat at rest comes into view: one still picture, and no animation on any layer: \(bench.moving)")
        let reads = stage.reads
        try await Task.sleep(for: .milliseconds(600))
        check(stage.reads == reads, "Nothing is read while nothing changes")

        // At work: one animation, given once.
        stage.acts(.dots)
        check(await until { view.act == .dots }, "It begins to work")
        let round = view.star.animation(forKey: AsterView.round) as? CAKeyframeAnimation
        let hands = view.star.animation(forKey: AsterView.hands) as? CAKeyframeAnimation
        check(round?.calculationMode == .discrete && round?.repeatCount == .infinity && abs((round?.duration ?? 0) - 9.6) < 0.001 && (round?.values?.count ?? 0) + 1 == round?.keyTimes?.count,
              "Core Animation has its calm round, picture by picture: \(round?.values?.count ?? 0) of them")
        check(hands?.calculationMode == .discrete && hands?.repeatCount == 1 && abs((hands?.duration ?? 0) - 19.2) < 0.001 && abs((hands?.beginTime ?? 0) - (round?.beginTime ?? 0) - 9.6) < 0.001,
              "And over it the first two rounds with hands, for \(hands?.duration ?? 0) seconds: \(hands?.values?.count ?? 0) pictures")
        let comes = view.star.animation(forKey: AsterView.once)
        check(comes != nil && abs((comes?.beginTime ?? 0) + (comes?.duration ?? 0) - (hands?.beginTime ?? 0)) < 0.001, "They begin as what comes is over: \(comes?.duration ?? 0) seconds")
        check(await until(.seconds(2)) { !view.plays(AsterView.once) }, "What came once is over")
        let (before, looks) = (view.pictures, view.looks)
        try await Task.sleep(for: .milliseconds(1500))
        check(view.pictures == before && view.looks == looks && view.wakes == 0, "While it goes round the app has nothing to do: \(view.looks - looks) looks, \(view.wakes) times awake")

        // It asks: two hops, and then nothing moves.
        stage.acts(.asks)
        check(await until { view.act == .asks }, "It asks")
        let hops = view.star.animation(forKey: AsterView.once) as? CAKeyframeAnimation
        check(hops?.duration == 1.5 && view.star.animation(forKey: AsterView.round) == nil, "It hops for 1.5 seconds")
        check(await until(.seconds(4)) { bench.moving.isEmpty }, "And then stands, with no animation on any layer: \(bench.moving)")

        // It has finished: the tick waits for the person, and is seen after four seconds.
        var seen: [String] = []
        view.seen = { seen.append($0); stage.acts(.rests) }
        stage.acts(.finished)
        check(await until { view.act == .finished } && view.plays(AsterView.once) && abs((view.star.animation(forKey: AsterView.once)?.duration ?? 0) - 1.8) < 0.001, "It has finished, and hops with its sparks")
        check(await until(.seconds(4)) { bench.moving.isEmpty }, "The tick stands still: \(bench.moving)")
        try await Task.sleep(for: .seconds(3))
        check(seen.isEmpty && view.act == .finished, "With the app behind, it stays")
        bench.front = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        let since = ContinuousClock.now
        check(await until(.seconds(6)) { !seen.isEmpty } && seen == ["t"] && since.duration(to: .now) > .seconds(3.9) && since.duration(to: .now) < .seconds(5), "In front it is seen after four seconds: \(since.duration(to: .now))")
        check(await until { view.act == .rests } && view.plays(AsterView.once), "Then it rests, and blinks once")
        check(await until(.seconds(6)) { bench.moving.isEmpty }, "And stands still: \(bench.moving)")

        // The other acts that stand still.
        var restless: [String] = []
        for act in [AsterAct.wentWrong, .waitsForCrew] {
            stage.acts(act)
            _ = await until(.seconds(3)) { view.act == act }
            if await !until(.seconds(5), { bench.moving.isEmpty }) || view.act != act { restless.append("\(act): \(bench.moving)") }
        }
        check(restless.isEmpty, "Gone wrong and waiting for its subagents: once they are there nothing moves: \(restless)")
        stage.acts(.asleep)
        check(await until(.seconds(3)) { view.act == .asleep }, "It falls asleep")
        let breath = view.star.animation(forKey: AsterView.once)
        check(bench.moving == ["0 once"] && (60 ... 63).contains(breath?.duration ?? 0), "It breathes for a minute, by one animation that ends: \(breath?.duration ?? 0), \(bench.moving)")

        // The window is hidden: nothing runs, and nothing is read but whether it still is.
        stage.look?.crew = AsterCrew(agents: (0 ..< 7).map { .init(id: "a\($0)", state: .works) })
        stage.acts(.uses(.editing))
        check(await until(.seconds(12)) { view.row.shown.allSatisfy { $0 != nil } } && view.row.more == 2 && bench.moving.contains("0 round") && bench.moving.contains("0 hands"), "At work with seven subagents: \(bench.moving) +\(view.row.more)")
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
        check(view.star.animation(forKey: AsterView.round) == nil && bench.moving.allSatisfy { $0.hasSuffix("round") }, "The small ones stand there, and lift in turn: \(bench.moving)")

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
        check((weights.max() ?? 0) < 1_200_000, "Through all acts the view keeps the pictures of two at a time: \((weights.max() ?? 0) / 1000) KB at the most")
        print("NOTE  Aster's pictures in the view, act by act: \(weights.map { $0 / 1000 }) KB")
        bench.wishes.still = true
        view.redraw()
        view.show(.uses(.editing), .straight)
        bench.wishes.still = false
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        check(bench.moving.contains("0 round"), "And off again it moves: \(bench.moving)")
        // Another look: the same act in its colours, with no coming.
        stage.acts(.dots)
        _ = await until { view.act == .dots }
        let night = view.star.contents as! CGImage
        let phase = view.star.animation(forKey: AsterView.round)?.beginTime
        bench.window.appearance = NSAppearance(named: .aqua)
        check(await until { (view.star.contents as! CGImage) !== night } && view.star.animation(forKey: AsterView.round)?.beginTime == phase && phase != nil, "In light it is drawn in light, and goes on where it was")
        // Out of the window, and in one of another look.
        view.removeFromSuperview()
        check(bench.moving.isEmpty, "Out of its window nothing is left: \(bench.moving)")
        let day = bench.picture().tiffRepresentation
        bench.window.appearance = NSAppearance(named: .darkAqua)
        bench.window.contentView?.addSubview(view)
        view.star.removeAllAnimations()
        check(view.act == .dots && bench.picture().tiffRepresentation != day && (view.star.contents as! CGImage).dataProvider?.data == night.dataProvider?.data, "Back in a window that is dark by now it is drawn in dark")

    }

    /// What the acts change, and how fast.
    private static func asterFilm() {
        /// How many pictures lie between two changes, at the least. A round goes on from its end to its beginning.
        func least(_ film: [AsterCells], round: Bool) -> Int {
            let changes = film.indices.filter { film[$0] != film[($0 + film.count - 1) % film.count] && (round || $0 > 0) }
            let gaps = zip(changes.dropFirst(), changes).map { $0 - $1 } + (round && changes.count > 1 ? [changes[0] + film.count - changes[changes.count - 1]] : [])
            return gaps.min() ?? .max
        }
        /// How high the star stands on its feet, by its top. Nil where it isn't the star as it is drawn, looking ahead.
        func lift(_ cells: AsterCells) -> Int? {
            (-3 ... 1).first { lift in
                (0 ..< 9).allSatisfy { row in (6 ..< 13).allSatisfy { column in
                    let letter = Character(Unicode.Scalar(AsterPieces.trunk.cells[row * AsterPieces.trunk.wide + column])), y = AsterArt.high - AsterArt.starHigh - lift + row
                    return cells[5 + column, y] == letter
                } }
            }
        }
        var fast: [String] = [], turned: [String] = [], hopped: [String] = [], restless: [String] = [], long: [String] = []
        for act in AsterAct.all where act.moves {
            let hands = AsterFilm.hands(act), calm = AsterFilm.calm(act)
            if min(least(hands, round: false), least(calm, round: true)) < 2 { fast.append("\(act)") }
            if !(hands + calm).allSatisfy({ lift($0) != nil }) { turned.append("\(act)") }
            // Its left foot is on the card's edge in every picture: it doesn't hop.
            if !(hands + calm).allSatisfy({ cells in (9 ..< 14).allSatisfy { cells[$0, AsterArt.high - 1] == "f" } }) { hopped.append("\(act)") }
            // Left of what its thing covers.
            let star = Set(calm.map { $0.part(0, AsterArt.high - AsterArt.starHigh, 19, AsterArt.starHigh) })
            if star.count != 1 { restless.append("\(act) \(star.count)") }
            let seconds = Double(hands.count) * AsterFilm.picture
            if !(16 ... 24).contains(seconds) || hands.count % calm.count != 0 { long.append("\(act) \(seconds)") }
        }
        check(fast.isEmpty, "Nothing at work changes faster than every 0.3 seconds: \(fast)")
        check(turned.isEmpty && hopped.isEmpty, "At work it never turns and never hops: \(turned) \(hopped)")
        check(long.isEmpty, "Hands, mouth and knees play along for about 20 seconds, whole rounds of it: \(long)")
        check(restless.isEmpty, "And then the star stands, and its thing alone goes on: \(restless)")
        check(AsterAct.all.filter { !$0.moves }.allSatisfy { AsterFilm.calm($0).isEmpty && AsterFilm.hands($0).isEmpty } && AsterAct.waitsTurn.moves, "The other acts have no round")
        // It hops as it asks and as it has finished, and for nothing else.
        let hops = AsterAct.all.filter { act in
            let films = AsterFilm.entrance(act, from: .dots, hops: true) { _ in AsterFilm.still(.dots) }
            return films.contains { cells in !(9 ..< 14).contains { cells[$0, AsterArt.high - 1] == "f" || cells[$0, AsterArt.high - 1] == "4" } }
        }
        check(hops == [.asks, .finished], "It hops as it asks and as it has finished: \(hops)")
        check([AsterExtra.wave, .idle(.round), .idle(.shooting), .idle(.stretch), .idle(.blink)].allSatisfy { extra in
            let film = AsterFilm.extra(extra), base = AsterFilm.still(extra == .wave ? .asks : .rests)
            return film.count > 1 && Double(film.count) * AsterFilm.picture < 4 && (extra == .idle(.blink) || film.last == base)
        }, "What it does of its own accord takes no more than four seconds, and ends as it stands")
        check(AsterFilm.entrance(.asleep, from: .rests, hops: false) { _ in AsterFilm.still(.rests) }.last == AsterFilm.still(.asleep), "Its last breath leaves it as it sleeps on")
        // How many pictures there are, and what the largest act weighs.
        var all: Set<AsterCells> = [], most = 0
        for act in AsterAct.all {
            let one = Set([AsterFilm.still(act)] + AsterFilm.hands(act) + AsterFilm.calm(act) + AsterFilm.entrance(act, from: nil, hops: true) { _ in AsterFilm.still(act) })
            most = max(most, one.count)
            all.formUnion(one)
        }
        let weight = AsterArt.wide * AsterArt.high * 4
        check(all.count < 420 && most * weight < 700_000, "All acts together are \(all.count) pictures, and one act \(most) at the most, \(most * weight / 1000) KB")
        print("NOTE  All of Aster's pictures would weigh \(all.count * weight / 1000) KB in one look; the view keeps those of two acts")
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
        let acts: [(String, AsterAct)] = [("dots", .dots), ("reading", .uses(.reading)), ("editing", .uses(.editing)), ("command", .uses(.command)), ("browser", .uses(.browser)), ("compacts", .compacts), ("waitsTurn", .waitsTurn)]
        for (name, act) in acts {
            for t in 0 ..< AsterFilm.round(act) { same(name, t, AsterFilm.hands(act)[t]) }
            for (n, cells) in AsterFilm.entrance(act, from: nil, hops: false, sinks: { _ in AsterFilm.still(act) }).enumerated() { same(name + "-comes", n, cells) }
            for (n, sunk) in AsterFilm.going.enumerated() { same(name + "-goes", n, AsterArt.big(act, 5, sunk: sunk)) }
        }
        for t in 0 ..< 64 { same("writes", t, AsterFilm.hands(.writes)[t]) }
        same("writes-comes", 0, AsterArt.big(.writes, 0, sunk: 1))
        for (name, thing) in [("command", AsterThing.command), ("reading", .reading), ("browser", .browser)] { for n in 0 ..< 10 { same("failed-" + name, n, AsterArt.big(.failed(thing), n)) } }
        for t in 0 ..< 72 { same("asks", t, AsterArt.big(.asks, t)) }
        for t in 0 ..< 40 { same("finished", t, AsterArt.big(.finished, t)) }
        same("wentWrong", 0, AsterFilm.still(.wentWrong))
        for t in 0 ..< 18 { same("rests", t, AsterArt.big(.rests, t)) }
        for t in 0 ..< 128 { same("asleep", t, AsterArt.big(.asleep, t)) }
        for idle in AsterIdle.allCases { for (n, cells) in AsterFilm.extra(.idle(idle)).enumerated() { same("idle-\(idle)", n, cells) } }
        same("small-works", 0, AsterFilm.stands(.works))
        same("small-works", 1, AsterArt.small(.works, 1))
        same("small-asks", 0, AsterFilm.stands(.asks))
        same("small-failed", 0, AsterFilm.stands(.failed))
        for (n, cells) in AsterFilm.wave.enumerated() { same("small-through", n, cells) }
        for n in 12 ... 13 { same("small-through", n, AsterFilm.stands(.through)) }
        for (n, sunk) in AsterFilm.sinks.enumerated() { same("small-through", 14 + n, AsterFilm.stands(.through, sunk: sunk)) }
        for (n, sunk) in AsterFilm.rises.enumerated() { same("small-comes", n, AsterFilm.stands(.works, sunk: sunk)) }
        for more in [5, 10, 36, 48, 72, 99] { same("count", more, AsterArt.count(more)) }
        var colours = 0
        for (name, dark) in [("ink-night", true), ("ink-day", false)] {
            for (key, colour) in asterPage where key.hasPrefix(name + " ") {
                seen.insert(key)
                colours += 1
                if AsterInk(dark: dark).colour(key.last!) != UInt32(colour, radix: 16) { apart.append(key) }
            }
        }
        let missed = Set(asterPage.keys).subtracting(seen)
        check(apart.isEmpty && missed.isEmpty && colours > 80, "Aster in the app is the page's drawing, cell by cell: \(seen.count - colours) pictures and \(colours) colours: \(Array(apart.prefix(12))) \(Array(missed.prefix(8)))")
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
            check(view.star.animation(forKey: AsterView.once) == nil && view.act == .rests, "What is over is on no layer after the next look")
            await look(.waiting, at: 50)
            _ = await until(.seconds(5)) { !view.plays(AsterView.once) }
            await look(.waiting, at: 71)
            check(view.act == .asks && view.plays(AsterView.once) == !still, still ? "And waves to nobody" : "It asks, and after 20 seconds it waves")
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
                func values(_ key: String) -> [Any] { (bench.view.star.animation(forKey: key) as? CAKeyframeAnimation)?.values ?? [] }
                let some = values(AsterView.once).prefix(act.moves ? 5 : 16) + values(AsterView.hands).prefix(9) + values(AsterView.round).prefix(3)
                bench.view.star.removeAllAnimations()
                films.append(some.map { value in
                    bench.view.star.contents = value
                    return image(bench.picture())
                })
            }
            let line = high + 12, size = CGSize(width: 190 + 17 * (wide + 6), height: line * CGFloat(AsterAct.all.count) + 10)
            try write(asterSheet(size, dark) {
                for (index, act) in AsterAct.all.enumerated() {
                    let y = size.height - line * CGFloat(index + 1)
                    asterSay(asterName(act), 8, y + 14, dark)
                    stills[index].draw(in: NSRect(x: 112, y: y, width: wide, height: high), from: box, operation: .copy, fraction: 1)
                    for (place, one) in films[index].enumerated() { one.draw(in: NSRect(x: 190 + CGFloat(place) * (wide + 6), y: y, width: wide, height: high), from: box, operation: .copy, fraction: 1) }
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
                            let wrong = apart(picture, AsterFilm.stands(state), ink, x: size.box.width - CGFloat(AsterArt.wide + (place + 1) * AsterArt.apart) * size.cell, size)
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
        try asterBeside(folder)
    }

    /// The acts as they move, 27 seconds of them: 20 with hands, and then calm.
    private static func asterMoving(_ file: URL, dark: Bool) throws {
        let ink = AsterInk(dark: dark), acts: [AsterAct] = [.dots, .uses(.reading), .uses(.editing), .uses(.command), .uses(.browser), .writes, .compacts, .waitsTurn, .failed(.command), .asks, .finished, .wentWrong, .rests, .asleep, .waitsForCrew]
        let films = acts.map { act -> [AsterCells] in
            let comes = AsterFilm.entrance(act, from: nil, hops: true) { _ in AsterFilm.still(act) }
            if act.moves { return comes + AsterFilm.hands(act) + AsterFilm.calm(act) + AsterFilm.calm(act) }
            if act == .rests { return [AsterIdle.round, .stretch, .shooting].flatMap { Array(repeating: AsterFilm.still(.rests), count: 24) + AsterFilm.extra(.idle($0)) } }
            return comes + Array(repeating: AsterFilm.still(act), count: 60) + (act == .asks ? AsterFilm.extra(.wave) : [])
        }
        let scale = 3, columns = 5, wide = AsterArt.wide * scale + 20, high = AsterArt.high * scale + 34, size = (wide * columns, high * ((acts.count + columns - 1) / columns))
        guard let to = CGImageDestinationCreateWithURL(file as CFURL, "com.compuserve.gif" as CFString, 180, nil) else { return check(false, "The film can be written") }
        CGImageDestinationSetProperties(to, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for t in 0 ..< 180 {
            let context = CGContext(data: nil, width: size.0, height: size.1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(asterColour(dark).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: size.0, height: size.1))
            context.interpolationQuality = .none
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            for (index, act) in acts.enumerated() {
                let x = index % columns * wide + 10, y = size.1 - (index / columns + 1) * high + 24, film = films[index]
                if let one = film[t % film.count].image(ink) { context.draw(one, in: CGRect(x: x, y: y, width: AsterArt.wide * scale, height: AsterArt.high * scale)) }
                asterSay(asterName(act), CGFloat(x), CGFloat(y) - 18, dark)
            }
            NSGraphicsContext.restoreGraphicsState()
            if let frame = context.makeImage() { CGImageDestinationAddImage(to, frame, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: AsterFilm.picture]] as CFDictionary) }
        }
        check(CGImageDestinationFinalize(to), "Drew the acts as they move: \(file.lastPathComponent)")
    }

    /// The page's still pictures and the app's, one beside the other.
    private static func asterBeside(_ folder: URL) throws {
        let acts: [(String, AsterAct)] = [("dots", .dots), ("reading", .uses(.reading)), ("editing", .uses(.editing)), ("command", .uses(.command)), ("browser", .uses(.browser)), ("writes", .writes), ("compacts", .compacts), ("failed-command", .failed(.command)),
                                          ("asks", .asks), ("finished", .finished), ("wentWrong", .wentWrong), ("waitsTurn", .waitsTurn), ("rests", .rests), ("asleep", .asleep)]
        guard !asterPage.isEmpty else { return print("NOTE  The page was not given (SHELLSTAR_ASTER_DRAWING): nothing to put beside it") }
        for dark in [true, false] {
            let ink = AsterInk(dark: dark), scale: CGFloat = 3, wide = CGFloat(AsterArt.wide) * scale, high = CGFloat(AsterArt.high) * scale, size = CGSize(width: (wide * 2 + 60) * 2, height: (high + 26) * 7 + 24)
            let bench = AsterBench(dark: dark, still: true)
            bench.follow()
            let sheet = asterSheet(size, dark) {
                for column in 0 ..< 2 {
                    asterSay("The page", CGFloat(column) * (wide * 2 + 60) + 20, size.height - 18, dark)
                    asterSay("The app", CGFloat(column) * (wide * 2 + 60) + wide + 30, size.height - 18, dark)
                }
                for (index, (name, act)) in acts.enumerated() {
                    let x = CGFloat(index / 7) * (wide * 2 + 60) + 20, y = size.height - 24 - CGFloat(index % 7 + 1) * (high + 26) + 20
                    if let letters = asterPage["\(name) \(AsterFilm.stands(act))"], let page = AsterCells(letters: letters, wide: AsterArt.wide)?.image(ink) {
                        NSImage(cgImage: page, size: CGSize(width: wide, height: high)).draw(in: NSRect(x: x, y: y, width: wide, height: high))
                    }
                    bench.view.show(act, .straight)
                    let picture = bench.picture(), app = NSImage(size: AsterSize.small.box)
                    picture.size = AsterSize.small.box
                    app.addRepresentation(picture)
                    app.draw(in: NSRect(x: x + wide + 10, y: y, width: wide, height: high), from: NSRect(x: AsterSize.small.box.width - wide / scale, y: 0, width: wide / scale, height: high / scale), operation: .copy, fraction: 1)
                    asterSay(asterName(act), x, y - 15, dark)
                }
            }
            bench.end()
            try sheet.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("beside-\(dark ? "dark" : "light").png"))
            check(true, "Drew the page and the app beside each other: \(dark ? "dark" : "light")")
        }
    }
}

private extension AsterCells {
    /// From the page's letters.
    init?(letters: String, wide: Int) {
        let all = Array(letters.unicodeScalars)
        guard all.count % wide == 0 else { return nil }
        self.init(wide, all.count / wide)
        for (index, letter) in all.enumerated() { dot(index % wide, index / wide, letter) }
    }
}
