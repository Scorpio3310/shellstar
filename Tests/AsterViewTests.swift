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
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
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
    /// Every animation on any of its layers.
    var moving: [String] {
        ([view.star, view.number] + view.small).enumerated().flatMap { index, layer in (layer.animationKeys() ?? []).map { "\(index) \($0)" } } + (view.layer?.animationKeys() ?? [])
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
        // The film: what an act at work changes, and how fast.
        var fast: [String] = [], moves: [String] = []
        for act in AsterAct.all where act.moves {
            let round = AsterFilm.round(act), changes = round.indices.filter { round[$0] != round[($0 + round.count - 1) % round.count] }
            let gaps = changes.indices.map { (changes[($0 + 1) % changes.count] - changes[$0] + round.count - 1) % round.count + 1 }
            if (gaps.min() ?? 0) < 2 { fast.append("\(act) \(gaps.min() ?? 0)") }
            // Its arms and feet: the outer cells of the star, which no thing covers.
            let body = Set(round.map { cells in (0 ..< 4).flatMap { x in (7 ..< 22).map { cells[x, $0] } } + (5 ..< 10).map { cells[$0, 21] } })
            if body.count != 1 { moves.append("\(act)") }
        }
        check(fast.isEmpty && moves.isEmpty, "Nothing at work changes faster than every 0.3 seconds, and its body stands: \(fast) \(moves)")
        check(AsterAct.all.filter { !$0.moves }.allSatisfy { AsterFilm.round($0).isEmpty }, "The other acts have no round")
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
        check(round?.calculationMode == .discrete && round?.repeatCount == .infinity && abs((round?.duration ?? 0) - 7.2) < 0.001 && (round?.values?.count ?? 0) + 1 == round?.keyTimes?.count,
              "Core Animation has its round, picture by picture: \(round?.values?.count ?? 0) of them")
        check(await until(.seconds(2)) { view.star.animation(forKey: AsterView.once) == nil }, "What came once is gone")
        let (before, looks) = (view.pictures, view.looks)
        try await Task.sleep(for: .milliseconds(1500))
        check(view.pictures == before && view.looks == looks, "While it goes round the app has nothing to do: \(view.looks - looks) looks")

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
        check(await until { view.act == .finished } && view.star.animation(forKey: AsterView.once) != nil, "It has finished, and hops")
        check(await until(.seconds(4)) { bench.moving.isEmpty }, "The tick stands still: \(bench.moving)")
        try await Task.sleep(for: .seconds(3))
        check(seen.isEmpty && view.act == .finished, "With the app behind, it stays")
        bench.front = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        let since = ContinuousClock.now
        check(await until(.seconds(6)) { !seen.isEmpty } && seen == ["t"] && since.duration(to: .now) > .seconds(3.9) && since.duration(to: .now) < .seconds(5), "In front it is seen after four seconds: \(since.duration(to: .now))")
        check(await until { view.act == .rests } && view.star.animation(forKey: AsterView.once) != nil, "Then it rests, and blinks once")
        check(await until(.seconds(6)) { bench.moving.isEmpty }, "And stands still: \(bench.moving)")

        // The other acts that stand still.
        var restless: [String] = []
        for act in [AsterAct.asleep, .waitsTurn, .wentWrong, .waitsForCrew] {
            stage.acts(act)
            _ = await until(.seconds(3)) { view.act == act }
            if await !until(.seconds(5), { bench.moving.isEmpty }) || view.act != act { restless.append("\(act): \(bench.moving)") }
        }
        check(restless.isEmpty, "Asleep, waiting its turn, gone wrong and waiting for its subagents: once they are there nothing moves: \(restless)")

        // The window is hidden: nothing runs, and nothing is read but whether it still is.
        stage.look?.crew = AsterCrew(agents: (0 ..< 7).map { .init(id: "a\($0)", state: .works) })
        stage.acts(.uses(.editing))
        check(await until(.seconds(12)) { view.row.shown.allSatisfy { $0 != nil } } && view.row.more == 2 && bench.moving.contains("0 round"), "At work with seven subagents: \(bench.moving) +\(view.row.more)")
        let kept = stage.look
        stage.look = nil
        check(await until { bench.moving.isEmpty }, "Behind another window nothing moves: \(bench.moving)")
        bench.front = false
        stage.look = AsterView.Look(mood: .running, turn: AsterStage.of(.finished).1)
        check(await until { view.act == .finished } && view.star.animation(forKey: AsterView.once) == nil && bench.moving.isEmpty, "It finished meanwhile: back in view it has its tick, and doesn't hop for it: \(bench.moving)")
        stage.look = nil
        try await Task.sleep(for: .milliseconds(600))
        stage.look = kept
        stage.acts(.asks)
        check(await until { view.act == .asks } && view.star.animation(forKey: AsterView.once) == nil && view.row.shown.allSatisfy { $0 != nil } && view.row.more == 2, "And all its subagents stand there at once")
        check(view.star.animation(forKey: AsterView.round) == nil && bench.moving.allSatisfy { $0.hasSuffix("round") }, "The small ones stand there, and blink in turn: \(bench.moving)")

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
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        check(!bench.moving.isEmpty == view.act!.moves || view.act == .asleep, "And off again: \(bench.moving)")
        // Another look: the same act in its colours, with no coming.
        stage.acts(.dots)
        _ = await until { view.act == .dots }
        let night = view.star.contents as! CGImage
        bench.window.appearance = NSAppearance(named: .aqua)
        check(await until { (view.star.contents as! CGImage) !== night } && view.star.animation(forKey: AsterView.once) == nil && view.star.animation(forKey: AsterView.round) != nil, "In light it is drawn in light, and goes on")
        // Out of the window, and in one of another look.
        view.removeFromSuperview()
        check(bench.moving.isEmpty, "Out of its window nothing is left: \(bench.moving)")
        let day = bench.picture().tiffRepresentation
        bench.window.appearance = NSAppearance(named: .darkAqua)
        bench.window.contentView?.addSubview(view)
        view.star.removeAllAnimations()
        check(view.act == .dots && bench.picture().tiffRepresentation != day && (view.star.contents as! CGImage).dataProvider?.data == night.dataProvider?.data, "Back in a window that is dark by now it is drawn in dark")

        // How many pictures there are in all.
        var all: Set<AsterCells> = []
        for act in AsterAct.all {
            all.insert(AsterFilm.still(act))
            all.formUnion(AsterFilm.round(act))
            all.formUnion(AsterFilm.entrance(act, from: nil, hops: true))
        }
        let bytes = all.reduce(0) { $0 + $1.wide * $1.high * 4 }
        check(bytes < 400_000, "All acts together are \(all.count) pictures, \(bytes / 1000) KB")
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
        check(place.size == AsterView.size && place.maxX == 640 - 24 - 18 && place.minY == 14 + 90, "It stands on the dock's edge, 18 points before its end: \(place)")
        func event(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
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

    /// Every act from the app's own view, in dark, light and with Increase Contrast, and the row: into build/aster.
    static func renderAster() throws {
        let folder = URL(fileURLWithPath: "build/aster")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func turn(_ seconds: Double = 0.01) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        func write(_ size: CGSize, _ dark: Bool, _ name: String, _ draw: () -> Void) throws {
            let sheet = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            sheet.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
            NSColor(srgbRed: dark ? 0x1E / 255.0 : 1, green: dark ? 0x1E / 255.0 : 1, blue: dark ? 0x1E / 255.0 : 1, alpha: 1).setFill()
            NSRect(origin: .zero, size: size).fill()
            NSGraphicsContext.current?.imageInterpolation = .none
            draw()
            NSGraphicsContext.restoreGraphicsState()
            try sheet.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        }
        func say(_ words: String, _ x: CGFloat, _ y: CGFloat, _ dark: Bool) {
            (words as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: dark ? NSColor(white: 0.75, alpha: 1) : NSColor(white: 0.3, alpha: 1)])
        }
        let reference = ProcessInfo.processInfo.environment["SHELLSTAR_ASTER_DRAWING"].flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }.flatMap(NSBitmapImageRep.init(data:))
        /// How many pixels of a picture from the view, from its `cut`th cell on, differ from the drawing's at a place.
        /// `words`: the drawing has a row's words at its top left.
        func apart(_ picture: NSBitmapImageRep, _ x: Int, _ y: Int, cut: Int, wide: Int, words: Bool = false) -> Int {
            guard let reference else { return 0 }
            var count = 0
            for j in 0 ..< picture.pixelsHigh {
                for i in 0 ..< wide * 4 where !words || i > 72 || j > 34 {
                    var a = [Int](repeating: 0, count: 5), b = a
                    picture.getPixel(&a, atX: cut * 4 + i, y: j)
                    reference.getPixel(&b, atX: x + i, y: y + j)
                    if (0 ..< 3).contains(where: { abs(a[$0] - b[$0]) > 1 }) { count += 1 }
                }
            }
            return count
        }
        let left = Int(AsterView.size.width) / 2 - AsterArt.wide
        let tiles: [AsterAct] = [.dots, .uses(.reading), .uses(.editing), .uses(.command), .uses(.browser), .writes, .compacts, .failed(.command), .asks, .finished, .wentWrong, .waitsTurn, .rests, .asleep]
        let lights: [AsterAct] = [.dots, .uses(.reading), .uses(.editing), .uses(.command), .writes, .asks, .finished, .wentWrong]
        var off: [String] = []

        for (name, dark, strong) in [("dark", true, false), ("light", false, false), ("dark-contrast", true, true), ("light-contrast", false, true)] {
            let bench = AsterBench(dark: dark, still: true, strong: strong)
            defer { bench.end() }
            bench.follow()
            turn()
            // Each act as it stands with Reduce Motion, which is what the drawing shows, and the pictures of its round beside it.
            var stills: [NSImage] = [], films: [[NSImage]] = []
            func image(_ picture: NSBitmapImageRep) -> NSImage {
                let image = NSImage(size: AsterView.size)
                picture.size = AsterView.size
                image.addRepresentation(picture)
                return image
            }
            for act in AsterAct.all {
                bench.wishes.still = true
                bench.view.redraw()
                bench.view.show(act, .straight)
                turn()
                let picture = bench.picture()
                stills.append(image(picture))
                if !strong, dark, let place = tiles.firstIndex(of: act) {
                    let count = apart(picture, 20 + place % 3 * 350 + 340 - 106, 84 + place / 3 * 286 + 70 + 88, cut: left, wide: AsterArt.wide)
                    if count > 0 { off.append("\(act) \(count)") }
                }
                if !strong, !dark, let place = lights.firstIndex(of: act) {
                    let count = apart(picture, 176 + place * 111, 2394 + 34, cut: left, wide: AsterArt.wide)
                    if count > 0 { off.append("light \(act) \(count)") }
                }
                // Now with what Core Animation has been given for it, coming after the dots.
                bench.wishes.still = false
                bench.view.redraw()
                bench.view.show(act == .dots ? .rests : .dots, .straight)
                bench.view.show(act, .hops)
                var values: [Any] = []
                for key in [AsterView.once, AsterView.round] { values += (bench.view.star.animation(forKey: key) as? CAKeyframeAnimation)?.values ?? [] }
                bench.view.star.removeAllAnimations()
                films.append(values.prefix(16).map { value in
                    bench.view.star.contents = value
                    return image(bench.picture())
                })
            }
            let row: CGFloat = 58, size = CGSize(width: 150 + 17 * 56, height: row * CGFloat(AsterAct.all.count) + 10)
            try write(size, dark, "acts-" + name) {
                for (index, act) in AsterAct.all.enumerated() {
                    let y = size.height - row * CGFloat(index + 1), box = NSRect(x: AsterView.size.width - 48, y: 0, width: 48, height: 44)
                    say("\(act)".replacingOccurrences(of: "SwiftTests.AsterThing.", with: ""), 8, y + 14, dark)
                    stills[index].draw(in: NSRect(x: 130, y: y, width: 48, height: 44), from: box, operation: .copy, fraction: 1)
                    for (place, one) in films[index].enumerated() { one.draw(in: NSRect(x: 194 + CGFloat(place) * 56, y: y, width: 48, height: 44), from: box, operation: .copy, fraction: 1) }
                }
            }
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
                    // The drawing's rows of 1, 3, 5 and 10. The view has two cells more at its left.
                    if !strong, dark, let place = [1, 3, 5, 10].firstIndex(of: count), signs == (count >= 5) {
                        let wide = 90, count = apart(picture, 20 + place % 2 * 530 + 510 - 360 - 36, 1790 + 60 + place / 2 * 174, cut: Int(AsterView.size.width) / 2 - wide, wide: wide, words: true)
                        if count > 0 { off.append("row \(rows.last!.0) \(count)") }
                    }
                    one.end()
                }
            }
            let wide = AsterView.size.width
            try write(CGSize(width: wide + 190, height: CGFloat(rows.count) * 54 + 8), dark, "row-" + name) {
                for (index, one) in rows.enumerated() {
                    let y = CGFloat(rows.count - index - 1) * 54 + 4
                    say(one.0, 8, y + 6, dark)
                    one.1.draw(in: NSRect(x: 170, y: y, width: wide, height: 44))
                }
            }
        }
        check(off.isEmpty, reference == nil ? "Aster is drawn; the drawing to compare it with was not given (SHELLSTAR_ASTER_DRAWING)" : "Aster in the app is the drawing, pixel by pixel: \(tiles.count) acts in dark, \(lights.count) in light, four rows: \(off.joined(separator: ", "))")
    }
}
