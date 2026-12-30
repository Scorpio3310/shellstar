import AppKit
import SwiftUI

/// How large Aster stands over a chat's composer: half as large again where there is room for it. That goes by the room the window
/// gives the chat alone, never by what Aster does or how many agents are at work, so that its size stays while something goes on.
enum AsterSize: CaseIterable, Sendable {
    case small, large
    /// A cell's width in points: two pixels of a Retina screen, or three.
    var cell: CGFloat { self == .large ? 1.5 : 1 }
    /// Room for the big star's box, five small ones and "+99".
    var box: CGSize { CGSize(width: CGFloat(AsterArt.wide + AsterRow.places * AsterArt.apart + AsterArt.gap + 3 * AsterArt.digit) * cell, height: CGFloat(AsterArt.high) * cell) }

    /// The large one comes in a column so wide, where five small ones and "+5" have their place beside the button to its end, and in a
    /// chat so high. Once there it stays to a little under that: a window's edge held at the border doesn't move the words back and forth.
    static let comes = CGSize(width: 640, height: 500), stays = CGSize(width: 620, height: 480)
    /// The size in so much room for a chat. `scale`: the screen's pixels to a point. Where three pixels don't make a cell, as on one that
    /// isn't Retina, a large one's cells would be uneven.
    func fitting(_ room: CGSize, scale: CGFloat, most: CGFloat = ChatColumn.width) -> AsterSize {
        let least = self == .large ? Self.stays : Self.comes, pixels = AsterSize.large.cell * scale
        let column = min(room.width - 2 * ChatColumn.margin, most)
        return pixels == pixels.rounded() && column >= least.width && room.height >= least.height ? .large : .small
    }
}

/// The big star and the small ones, over the composer. Core Animation is given each act's pictures once and shows them without the
/// app: SwiftUI's own animations, and any timer, would have the window laid out for each picture, for as long as a model is at
/// work, on the GPU it works with (see Breathing.swift). What stands still has no animation at all.
final class AsterView: NSView {
    /// What a chat says at one look.
    struct Look {
        var mood: SidebarMood
        var turn: AsterTurn
        var crew = AsterCrew()

        /// `begun`: not before the first message, on a page, where the chat only seems to be starting.
        @MainActor static func of(_ chat: OpenChat, _ conversation: ChatSessionController, begun: Bool = true) -> Look {
            let open = conversation.transcript.openTurn, agents = ChatAgents.of(open, told: conversation.agents, folder: conversation.folder)
            return Look(mood: begun ? .of(chat) : .running, turn: .of(conversation, activity: chat.activity), crew: AsterCrew(agents, asking: agents.isEmpty ? [] : AsterCrew.asking(in: open)))
        }
    }
    /// How the Mac wants things to move and to look. The checks set it.
    struct Wishes: Equatable {
        var still = false, strong = false
        @MainActor static var now: Wishes {
            var strong = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            #if TESTING
            strong = strong || ChatColumn.strong
            #endif
            return Wishes(still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled, strong: strong)
        }
    }
    /// How long after a change the chat is read: a transcript changes up to 25 times a second.
    static let pause = Duration.milliseconds(400)
    /// How the animations' names begin: what is shown once, and under it the round that goes on.
    static let once = "once", round = "round"

    var wishes: @MainActor () -> Wishes = { Wishes.now }
    var clock: @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }
    /// The person has scrolled up and reads: words pass under it, and nothing new flies over them.
    var reads: @MainActor () -> Bool = { false }
    /// The person has the app in front.
    var front: @MainActor () -> Bool = { NSApp.isActive }
    /// Settings › Appearance › Let Aster Move. Off, it is as with Reduce Motion.
    var moves = true { didSet { if moves != oldValue { redraw(reads: true) } } }
    /// Settings › Appearance › Show a Small Star for Each Agent. Off, there is none and no number, and the big star looks after the
    /// agents all the same.
    var agents = true {
        didSet {
            guard agents != oldValue else { return }
            row = AsterRow()
            if visible { stand(from: nil); read() }
        }
    }
    /// How large it is. Another size changes where the figures stand and nothing of what they do.
    var size = AsterSize.small {
        didSet {
            guard size != oldValue else { return }
            arrange()
            play()
            if visible { stand(from: row) }
            tell()
        }
    }
    /// The person has seen the tick of a turn.
    var seen: @MainActor (_ turn: String) -> Void = { _ in }
    /// Where figures stand has changed.
    var stands: @MainActor (_ figures: [AsterShape], _ limit: CGFloat) -> Void = { _, _ in }
    /// The two items of its menu.
    var hide: @MainActor () -> Void = {}
    var settings: @MainActor () -> Void = {}
    /// The event a click is asked about, which the checks give.
    var event: @MainActor () -> NSEvent? = { NSApp.currentEvent }

    #if TESTING
    /// What becomes of its menu: a check looks at it, and no menu opens.
    var opens: @MainActor (NSMenu) -> NSMenu? = { $0 }
    #endif

    /// The big star with its thing, in parts: each is a layer of its own in this one, which cuts them off at the card's edge. Then the
    /// small ones from it to the left, and the number.
    let star = CALayer(), small = (0 ..< AsterRow.places).map { _ in AsterView.part(clipped: false).inner }, number = CALayer()
    /// The small ones and the number are in this one, and come up from behind the card's edge as the big one's thing does.
    private let crew = CALayer()
    /// What flies over the whole row is over all of them.
    private let air = CALayer()
    private(set) var act: AsterAct?
    /// The act as it goes on: where each part of it is at any moment.
    private(set) var run: AsterRun?
    /// A part on the screen. `inner` is the part itself, and `outer` the place it is cut off at, where there is one.
    struct Part { let outer: CALayer, inner: CALayer }
    private(set) var parts: [AsterPart.Name: Part] = [:]
    private(set) var row = AsterRow()
    /// How often the chat was read, for the checks.
    private(set) var looks = 0
    /// How often time alone woke it, for the checks.
    private(set) var wakes = 0

    private var source: (@MainActor () -> Look?)?
    private var past = AsterPast(), tick = AsterTick()
    private var wish = Wishes(), ink = AsterInk(dark: false)
    private var visible = true
    private var waking: Task<Void, Never>?
    private var changing: Task<Void, Never>?
    /// Which following is the latest: an earlier one's change, still on its way, reads nothing.
    private var watching = 0
    private var watchers: [(NotificationCenter, NSObjectProtocol)] = []
    /// The pictures of this act and of the one before it, each made as it is first needed, and those of the small ones and the number.
    private var made: [AsterPicture: CGImage] = [:], last: [AsterPicture: CGImage] = [:], little: [AsterCells: CGImage] = [:]

    init() {
        super.init(frame: CGRect(origin: .zero, size: size.box))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        setAccessibilityElement(false)
        for one in [star, crew, air, number] {
            one.magnificationFilter = .nearest
            one.minificationFilter = .nearest
            one.contentsGravity = .resize
            // A new picture is there at once.
            one.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
            (one === number ? crew : layer)?.addSublayer(one)
        }
        for one in small { crew.addSublayer(one) }
        (star.masksToBounds, crew.masksToBounds, air.masksToBounds) = (true, true, true)
        number.anchorPoint = .zero
        arrange()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }
    /// Where each figure stands in the view.
    private func arrange() {
        let cell = size.cell, right = size.box.width
        setFrameSize(size.box)
        invalidateIntrinsicContentSize()
        star.frame = CGRect(x: right - CGFloat(AsterArt.wide) * cell, y: 0, width: CGFloat(AsterArt.wide) * cell, height: CGFloat(AsterArt.high) * cell)
        for one in [crew, air] { one.frame = CGRect(origin: .zero, size: size.box) }
        number.frame = numberFrame
    }

    /// Where a small one stands, with room for its sign.
    func room(_ place: Int) -> CGRect {
        CGRect(x: star.frame.minX - CGFloat((place + 1) * AsterArt.apart) * size.cell, y: 0, width: CGFloat(AsterArt.smallWide) * size.cell, height: CGFloat(AsterArt.smallHigh) * size.cell)
    }

    override var intrinsicContentSize: NSSize { size.box }
    override func isAccessibilityElement() -> Bool { false }

    // MARK: Following a chat

    /// Whether it may stand there now. It goes at once, and comes back as things are then.
    var shown = true {
        didSet {
            guard shown != oldValue else { return }
            isHidden = !shown
            read()
        }
    }
    /// Follows a chat from here on: `source` reads it, and says nil while nothing of the window can be seen, without a look at
    /// anything else. Another chat comes straight to its state.
    func follow(_ source: @escaping @MainActor () -> Look?) {
        self.source = source
        (past, tick, row) = (AsterPast(), AsterTick(), AsterRow())
        act = nil
        visible = false
        read()
    }
    /// Nothing of it goes on after this.
    func leave() {
        watching += 1
        source = nil
        for task in [waking, changing] { task?.cancel() }
        (waking, changing) = (nil, nil)
        still()
    }

    private func read() {
        guard let source else { return }
        changing?.cancel()
        waking?.cancel()
        (changing, waking) = (nil, nil)
        watching += 1
        looks += 1
        let latest = watching
        guard shown else { return take(nil) }
        let look = withObservationTracking { source() } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.watching == latest, self.changing == nil else { return }
                self.changing = Task { [weak self] in
                    try? await Task.sleep(for: Self.pause, tolerance: .milliseconds(50))
                    if !Task.isCancelled { self?.read() }
                }
            }
        }
        take(look)
    }
    /// Shows what a look says.
    private func take(_ look: Look?) {
        guard let look, window != nil else {
            // Nothing runs behind another window, and what happens there is not made up for.
            if visible { still() }
            visible = false
            past.away()
            row.away()
            _ = tick.look(nil, before: false, now: clock())
            return tell()
        }
        let back = !visible, now = clock()
        visible = true
        settle()
        let show = asterAct(look.mood, look.turn, look.crew, moves: !wish.still, now: now, &past)
        if back || show.way != .stays { self.show(show.act, show.way, steps: look.turn.steps) } else if let extra = show.extra {
            // A star that falls would fall through those of the turn.
            let scene = extra.scene == .shooting && run?.sky != nil ? AsterScene.round : extra.scene
            run?.extra = (scene, CACurrentMediaTime())
            play()
        }
        let before = row, next = row.look(agents ? look.crew : AsterCrew(), waves: !wish.still, gives: catches && !reads(), falls: !wish.still && !yielded && !reads() && act != .asks && act != .wentWrong, now: now)
        if back || before != row { stand(from: back ? nil : before) }
        // One comes as a shooting star: the big one looks after it where its eyes are free.
        if !back, !yielded, let place = row.shown.indices.first(where: { row.shown[$0]?.fell == true && before.shown[$0]?.id != row.shown[$0]?.id }) {
            let now = CACurrentMediaTime()
            let fallen = (run?.falls ?? []).filter { now < $0.at + AsterRun.falling($0.greets) }
            run?.falls = fallen + [(place, now, act == .waitsForCrew || act == .dots || act == .rests)]
            play()
        }
        // One throws its spark: the big one is to catch it.
        if !back, !yielded, let place = row.shown.indices.first(where: { row.shown[$0]?.gives == true && before.shown[$0]?.gives != true }) {
            let now = CACurrentMediaTime()
            let given = (run?.gifts ?? []).filter { now < $0.at + AsterMotion.catching }
            run?.gifts = given + [(place, now)]
            play()
        }
        tell()
        let turn = show.act == .finished ? look.turn.finished : nil
        let looked = tick.look(turn, before: front(), now: now)
        wake(at: [show.again, next, looked.again].compactMap { $0 }.min())
        if looked.seen, let turn { seen(turn) }
    }
    /// Its left hand is free, and nothing of more weight goes on.
    private var catches: Bool {
        guard !yielded, let act else { return false }
        return switch act {
        case .waitsForCrew, .rests, .dots, .uses: true
        case .asks, .wentWrong, .waitsTurn, .compacts, .failed, .writes, .finished, .asleep: false
        }
    }
    /// One wait at the most, for what time alone changes.
    private func wake(at moment: ContinuousClock.Instant?) {
        guard let moment else { return }
        let wait = clock().duration(to: moment)
        waking = Task { [weak self] in
            try? await Task.sleep(for: max(wait, .milliseconds(20)), tolerance: wait > .seconds(15) ? .seconds(5) : .milliseconds(50))
            guard !Task.isCancelled, let self else { return }
            self.wakes += 1
            self.read()
        }
    }

    // A layer that leaves its window drops its animations. The appearance and the wishes are looked at anew as well.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for (center, watcher) in watchers { center.removeObserver(watcher) }
        watchers = []
        guard window != nil else {
            for task in [waking, changing] { task?.cancel() }
            (waking, changing) = (nil, nil)
            watching += 1
            visible = false
            return still()
        }
        let changed: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.redraw(reads: true) } }
        for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification),
                               (NotificationCenter.default, Notification.Name.NSProcessInfoPowerStateDidChange)] {
            watchers.append((center, center.addObserver(forName: name, object: nil, queue: .main, using: changed)))
        }
        // The tick waits for the person.
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            watchers.append((.default, NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if self?.visible == true { self?.read() } }
            }))
        }
        dress()
        visible = false
        past.away()
        row.away()
        if source != nil { read() }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redraw()
    }
    /// The Mac's wishes or the look have changed: the same acts in the new ones, at the picture they were at, and nothing comes or hops
    /// for it. `reads`: whether it may move decides when it wakes, so the chat is looked at as well.
    func redraw(reads: Bool = false) {
        guard dress(), visible, act != nil else { return }
        play()
        stand(from: row)
        if reads { read() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        play()
        if visible { stand(from: row) }
    }

    /// Takes the wishes and the look as they are now. Returns whether anything is another than before.
    @discardableResult private func dress() -> Bool {
        var wish = wishes()
        wish.still = wish.still || !moves
        let ink = AsterInk.of(effectiveAppearance, strong: wish.strong)
        guard wish != self.wish || ink != self.ink else { return false }
        if ink != self.ink { (made, last, little) = ([:], [:], [:]) }
        (self.wish, self.ink) = (wish, ink)
        return true
    }

    // MARK: What the layers show

    private func image(_ cells: AsterCells) -> CGImage? {
        if little[cells] == nil { little[cells] = cells.image(ink) }
        return little[cells]
    }
    func image(_ picture: AsterPicture) -> CGImage? {
        if made[picture] == nil { made[picture] = last[picture] ?? AsterArt.cells(picture).image(ink) }
        return made[picture]
    }
    /// What is left of this isn't Aster's now: the button to the column's end is there. The small ones and the number give way where
    /// they would reach into it, all of them, and are back as it goes. The big star stays.
    var limit = -CGFloat.infinity {
        didSet {
            guard limit != oldValue else { return }
            if visible, yields != yielded { stand(from: nil) }
            tell()
        }
    }
    private(set) var yielded = false
    private var yields: Bool {
        guard limit > -.infinity, row.end > 0 || row.more > 0 else { return false }
        return numberFrame.minX < limit
    }
    /// Where the number is, or would be: the far left of the row.
    private var numberFrame: CGRect {
        let cells = row.more > 0 ? AsterArt.count(row.more).wide : -AsterArt.gap, cell = size.cell
        return CGRect(x: star.frame.minX - CGFloat(row.end * AsterArt.apart + AsterArt.gap + cells) * cell, y: 0, width: CGFloat(max(cells, 0)) * cell, height: CGFloat(AsterArt.smallHigh) * cell)
    }
    /// The figures that stand there now, the big star and its thing as one, each with all that it has something in during its act.
    var figures: [AsterShape] {
        guard shown, let act else { return [] }
        let own = outlines[act] ?? AsterFilm.outline(act), sky = run?.sky.map { AsterArt.flat(AsterMotion.sky($0.steps, 9)) }
        let big = AsterShape(frame: star.frame, cells: sky.map(own.with) ?? own)
        guard !yields else { return [big] }
        let little = row.shown.enumerated().compactMap { place, one in one.map { AsterShape(frame: room(place), cells: AsterArt.cells(AsterMotion.still(place, $0.state).picture).outline, close: true) } }
        return [big] + little + (row.more > 0 ? [AsterShape(frame: numberFrame, cells: AsterArt.count(row.more).outline, close: true)] : [])
    }
    private var outlines: [AsterAct: AsterCells] = [:]
    private func tell() {
        if let act, outlines[act] == nil { outlines[act] = AsterFilm.outline(act) }
        stands(figures, limit)
    }

    /// How many pictures it has made, for the checks.
    var pictures: Int { made.count + last.count + little.count }
    /// Of these, how many bytes. For the checks as well.
    var weight: Int { (Array(made.values) + Array(last.values) + Array(little.values)).reduce(0) { $0 + $1.bytesPerRow * $1.height } }

    /// Every layer that may move.
    var layers: [CALayer] { parts.values.flatMap { $0.outer === $0.inner ? [$0.inner] : [$0.outer, $0.inner] } + small + [number] }
    /// Everything stands as it is.
    private func still() {
        for one in layers { one.removeAllAnimations() }
    }
    /// What was shown once and is over stays on no layer. Core Animation takes it away by itself where the window is on a display, so
    /// nothing wakes for this.
    private func settle() {
        for one in layers { for key in one.animationKeys() ?? [] where key.hasPrefix(Self.once) && !plays(key, on: one) { one.removeAnimation(forKey: key) } }
    }
    /// Whether an animation goes on, on a layer: one that is over may still be there.
    func plays(_ key: String, on layer: CALayer) -> Bool {
        guard let one = layer.animation(forKey: key) else { return false }
        return one.repeatCount == .infinity || one.beginTime + one.duration > CACurrentMediaTime()
    }
    /// `steps`: how many the turn had that is done.
    func show(_ next: AsterAct, _ way: AsterShow.Way, steps: Int = 0) {
        let scene = AsterScene(next), now = CACurrentMediaTime()
        // Only this act's pictures are kept, and those of the one before, which may be back at once.
        if next != act { (last, made) = (made, [:]) }
        switch way {
        case .comes, .hops:
            // It asks again soon after it has hopped for a question: then its arm goes up, and it stays on the ground.
            let skips = next == .asks && way == .comes ? scene.times.once ?? 0 : 0
            run = run.map { AsterRun(scene, after: $0, now: now, skips: skips) } ?? AsterRun(scene, begun: now, skips: skips)
        case .straight, .stays:
            // Back in view the same act goes on at its own time. Another one stands there as if it had come long ago.
            if next == act, run != nil { (run!.before, run!.extra) = (nil, nil) } else { run = AsterRun(scene, begun: now, skips: scene.goesOn ? 0 : scene.times.once ?? 60.5) }
        }
        act = next
        let begun = run?.begun ?? now
        if next == .finished, way == .hops, steps >= AsterMotion.fewest { run?.sky = (steps, begun) }
        play()
    }
    /// How many pixels of the screen a cell is wide.
    var pixels: Int { max(1, Int((size.cell * dense).rounded())) }
    private var dense: CGFloat { window?.backingScaleFactor ?? 2 }

    /// Gives Core Animation the act as it goes on from now: all of it once until it is calm, and under that the calm round, for ever. So
    /// nothing wakes for a step or for the change, and a long command is quiet.
    private func play() {
        guard let run, let act else { return }
        guard !wish.still else { return lay([], AsterFilm.tracks(from: 0, to: 0, pixels: pixels) { _ in
            // Only the whole sign, and nothing of fewer steps.
            AsterMotion.still(AsterScene(act)) + (run.sky.map { $0.steps < 7 ? [] : AsterMotion.sky($0.steps, 9) } ?? [])
        }.map { ($0, 0) }, run.begun) }
        let reel = AsterFilm.reel(run, from: CACurrentMediaTime(), pixels: pixels)
        lay(reel.once, reel.after, reel.ends)
    }
    /// Puts the parts there. `once`: what is played until `ends`; `after`: how each stands or goes on from then, and how long its round is.
    private func lay(_ once: [AsterTrack], _ after: [(track: AsterTrack, long: Double)], _ ends: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let next = Self.lay(once, after, ends, on: parts, cell: size.cell, dense: dense, from: { [star] in $0.flies ? star.frame.minX : 0 }) { image($0) }
        parts = next.parts
        star.sublayers = next.order.filter { !$0.flies }.compactMap { next.parts[$0]?.outer }
        air.sublayers = next.order.filter(\.flies).compactMap { next.parts[$0]?.outer }
    }
    /// `on`: the layers there are. `cell` in points, `dense` the screen's pixels to a point, and `from`: how far from its layer's left edge a part's places are counted. Returns
    /// the layers, and which is behind which.
    static func lay(_ once: [AsterTrack], _ after: [(track: AsterTrack, long: Double)], _ ends: Double, on old: [AsterPart.Name: Part], cell: CGFloat, dense: CGFloat,
                    from left: (AsterPart.Name) -> CGFloat, _ image: (AsterPicture) -> CGImage?) -> (parts: [AsterPart.Name: Part], order: [AsterPart.Name]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let first = Dictionary(once.map { ($0.name, $0) }) { $1 }, then = Dictionary(after.map { ($0.track.name, $0) }) { $1 }
        // The ones behind first. What comes only later stands where the round has it.
        var order = once.map(\.name)
        for (index, one) in after.enumerated() where first[one.track.name] == nil { order.insert(one.track.name, at: index == 0 ? 0 : (order.firstIndex(of: after[index - 1].track.name) ?? -1) + 1) }
        var parts: [AsterPart.Name: Part] = [:]
        for name in order {
            let clip = first[name]?.clip ?? then[name]?.track.clip
            var part = old[name] ?? Self.part(clipped: clip != nil)
            if (part.outer !== part.inner) != (clip != nil) { part = Self.part(clipped: clip != nil) }
            for one in [part.outer, part.inner] { one.removeAllAnimations() }
            parts[name] = part
            func drawn(_ pictures: [(at: Double, picture: AsterPicture)]) -> [(Double, CGImage)] { pictures.compactMap { one in image(one.picture).map { (one.at, $0) } } }
            let before = first[name].map { drawn($0.pictures) }, later = then[name].map { drawn($0.track.pictures) }, pictures = ((before ?? []) + (later ?? [])).map(\.1)
            part.inner.contentsScale = 1 / cell
            part.inner.bounds.size = CGSize(width: CGFloat(pictures.map(\.width).max() ?? 0) * cell, height: CGFloat(pictures.map(\.height).max() ?? 0) * cell)
            let high = CGFloat(clip?.high ?? AsterArt.high) * cell
            film("contents", part.inner, before, later.map { ($0, then[name]?.long ?? 0) }, ends)
            let away = [(at: ends, x: AsterTrack.away.x, y: AsterTrack.away.y)]
            func points(_ places: [(at: Double, x: Int, y: Int)], _ high: CGFloat) -> [(Double, Any)] { places.map { ($0.at, NSValue(point: CGPoint(x: left(name) + CGFloat($0.x) / dense, y: high - CGFloat($0.y) / dense))) } }
            film("position", part.inner, first[name].map { points($0.places, high) }, (points(then[name]?.track.places ?? away, high), then[name]?.long ?? 0), ends)
            guard let clip else { continue }
            part.outer.bounds.size = CGSize(width: CGFloat(clip.wide) * cell, height: high)
            let box = CGFloat(AsterArt.high) * cell
            film("position", part.outer, first[name].map { points($0.clips, box) }, then[name].map { (points($0.track.clips, box), $0.long) }, ends)
        }
        return (parts, order)
    }
    private static func part(clipped: Bool) -> Part {
        let inner = CALayer(), outer = clipped ? CALayer() : inner
        for one in clipped ? [outer, inner] : [inner] {
            one.anchorPoint = CGPoint(x: 0, y: 1)
            // A cell is as many whole pixels everywhere, and a new picture is there at once.
            (one.magnificationFilter, one.minificationFilter, one.contentsGravity) = (.nearest, .nearest, .topLeft)
            one.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        }
        if clipped {
            outer.masksToBounds = true
            outer.addSublayer(inner)
        }
        return Part(outer: outer, inner: inner)
    }
    /// One property of a layer: how it goes once until `ends`, and from then on, round after round where it is long. The steps are whole pixels:
    /// a way that Core Animation worked out itself would stand between them, and a cell of three pixels would have two or four.
    private static func film(_ path: String, _ layer: CALayer, _ once: [(Double, Any)]?, _ then: ([(Double, Any)], Double)?, _ ends: Double) {
        guard let last = then?.0.first?.1 ?? once?.last?.1 else { return }
        layer.setValue(last, forKey: path)
        func film(_ values: [(Double, Any)], from: Double, long: Double, again: Bool) -> CAKeyframeAnimation {
            let film = CAKeyframeAnimation(keyPath: path)
            film.values = values.map(\.1)
            film.keyTimes = values.map { NSNumber(value: ($0.0 - from) / long) } + [1]
            film.calculationMode = .discrete
            film.duration = long
            // The round begins a whole one before, under what is played once: no moment is without it.
            film.beginTime = again ? from - long : from
            film.repeatCount = again ? .infinity : 1
            film.isRemovedOnCompletion = !again
            film.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            return film
        }
        let goes = then.map { $0.1 > 0 && $0.0.count > 1 } ?? false
        if goes, let then { layer.add(film(then.0, from: ends, long: then.1, again: true), forKey: Self.round + " " + path) }
        if let once, let from = once.first?.0, from < ends, goes || once.count > 1 || !(once[0].1 as AnyObject).isEqual(last) {
            layer.add(film(once, from: from, long: ends - from, again: false), forKey: Self.once + " " + path)
        }
    }
    /// The small ones as the row has them. `from`: how they stood, for what goes. Where one stands on as it was, nothing is given anew,
    /// unless the row is the same: then all of it is, with another look, size or wish. Nil puts them there.
    private func stand(from before: AsterRow?) {
        let was = yielded
        yielded = yields
        guard !yielded else {
            for one in small + [number] { one.removeAllAnimations(); one.contents = nil }
            return
        }
        // Back after the button they stand there, as they would by now.
        let before = was ? nil : before, anew = before == nil || before == row
        let here = CACurrentMediaTime(), now = clock()
        /// The clock's moments on Core Animation's.
        func media(_ moment: ContinuousClock.Instant) -> Double { here + now.duration(to: moment) / .seconds(1) }
        for (index, one) in small.enumerated() {
            let old = before?.shown[index], new = row.shown[index]
            if !anew, old == new { continue }
            one.removeAllAnimations()
            guard let new else {
                if anew || wish.still { one.contents = nil } else if let old {
                    play(AsterFilm.Small(place: index, state: old.state, came: media(old.since), turned: media(old.turned), leaves: old.state == .through || old.state == .failed ? nil : here, gives: old.gives, fell: old.fell), on: one, from: here)
                }
                continue
            }
            if wish.still { stand(AsterMotion.still(index, new.state), on: one) } else {
                play(AsterFilm.Small(place: index, state: new.state, came: media(new.since), turned: media(new.turned), gives: new.gives, fell: new.fell), on: one, from: here)
            }
        }
        guard row.more > 0 else { number.contents = nil; return }
        number.contents = image(AsterArt.count(row.more))
        number.frame = numberFrame
    }
    /// Gives Core Animation what a small one does from now on.
    func play(_ little: AsterFilm.Small, on layer: CALayer, from now: Double) {
        let ends = max(little.ends, now), goes = little.state == .works && little.leaves == nil
        let once = now < ends ? AsterFilm.tracks(from: now, to: ends, pixels: pixels, little.parts).first : nil
        let then = AsterFilm.tracks(from: ends, to: goes ? ends + AsterFilm.Small.round : ends, pixels: pixels, little.parts).first
        lay(once, then, goes ? AsterFilm.Small.round : 0, on: layer, ends)
    }
    private func stand(_ part: AsterPart, on layer: CALayer) {
        var part = part
        part.x -= 3
        lay(nil, AsterFilm.tracks(from: 0, to: 0, pixels: pixels) { _ in [part] }.first, 0, on: layer, 0)
    }
    private func lay(_ once: AsterTrack?, _ then: AsterTrack?, _ long: Double, on layer: CALayer, _ ends: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.contentsScale = 1 / size.cell
        layer.bounds.size = CGSize(width: CGFloat(AsterArt.smallWide) * size.cell, height: CGFloat(AsterArt.smallHigh) * size.cell)
        func drawn(_ track: AsterTrack) -> [(Double, Any)] { track.pictures.compactMap { one in image(AsterArt.cells(one.picture)).map { (one.at, $0) } } }
        func points(_ places: [(at: Double, x: Int, y: Int)]) -> [(Double, Any)] {
            places.map { ($0.at, NSValue(point: CGPoint(x: star.frame.minX + CGFloat($0.x) / dense, y: size.box.height - CGFloat($0.y) / dense))) }
        }
        let away = [(at: ends, x: AsterTrack.away.x, y: AsterTrack.away.y)]
        Self.film("contents", layer, once.map(drawn), then.map { (drawn($0), long) }, ends)
        Self.film("position", layer, once.map { points($0.places) }, (points(then?.places ?? away), long), ends)
    }

    // MARK: Its menu

    /// Whether a figure stands there, in the view's own points.
    func covers(_ point: CGPoint) -> Bool {
        guard let act else { return false }
        // Where it has nothing at its right, there is only the star.
        let alone = act == .rests || act == .waitsForCrew, big = alone ? CGRect(x: star.frame.minX, y: 0, width: CGFloat(AsterArt.starWide) * size.cell, height: star.frame.height) : star.frame
        return big.contains(point) || !yielded && small.indices.contains { row.shown[$0] != nil && room($0).contains(point) } || !yielded && row.more > 0 && number.frame.contains(point)
    }
    /// Only a click for a menu is its own. Every other one goes to what is under it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = event(), Self.asks(event), covers(convert(point, from: superview)) else { return nil }
        return self
    }
    static func asks(_ event: NSEvent) -> Bool {
        event.type == .rightMouseDown || event.type == .leftMouseDown && event.modifierFlags.contains(.control)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard Self.asks(event) else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: "Hide Aster", action: #selector(hideAster), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Aster Settings…", action: #selector(openSettings), keyEquivalent: "").target = self
        #if TESTING
        return opens(menu)
        #else
        return menu
        #endif
    }
    @objc private func hideAster() { hide() }
    @objc private func openSettings() { settings() }
}

/// Aster in a window of SwiftUI's.
struct AsterFigure: NSViewRepresentable {
    /// Which chat it is: another one begins anew.
    var chat: UUID
    var source: @MainActor () -> AsterView.Look?
    var shown = true
    var agents = true, moves = true
    var size = AsterSize.small
    var limit = -CGFloat.infinity
    var stands: @MainActor ([AsterShape], CGFloat) -> Void = { _, _ in }
    var reads: @MainActor () -> Bool = { false }
    var seen: @MainActor (_ turn: String) -> Void = { _ in }
    var hide: @MainActor () -> Void = {}
    var settings: @MainActor () -> Void = {}

    final class Coordinator { var chat: UUID? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> AsterView { AsterView() }
    func updateNSView(_ view: AsterView, context: Context) {
        (view.seen, view.hide, view.settings, view.stands) = (seen, hide, settings, stands)
        (view.agents, view.moves, view.reads) = (agents, moves, reads)
        view.size = size
        view.limit = limit
        view.shown = shown
        guard context.coordinator.chat != chat else { return }
        context.coordinator.chat = chat
        view.follow(source)
    }
    static func dismantleNSView(_ view: AsterView, coordinator: Coordinator) {
        view.leave()
        view.stands([], -.infinity)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AsterView, context: Context) -> CGSize? { size.box }
}

/// Where Aster stands: on the edge of the dock's topmost card, before the round of its end. The composer has it, over its card and
/// under its lists: so it is the same view while strips come and go over the composer, and a hop goes on. It stands out over the
/// dock and changes nothing of its height.
struct AsterPlace: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let scroll: ChatScroll
    var begun = true
    /// A list or a panel hangs over the composer. It lies over Aster, whose feet would show in the gap between the two.
    var covered = false
    func covered(_ now: Bool) -> AsterPlace {
        var place = self
        place.covered = now
        return place
    }
    /// How far before the card's end the room for its thing ends.
    static let end: CGFloat = 18

    var body: some View {
        if state.aster {
            GeometryReader { composer in
                // The card over the composer, where there is one, begins the dock.
                let box = state.asterSize.box, edge = -composer.frame(in: .named(ChatDock.space)).minY, left = composer.size.width - box.width - Self.end
                // The button to the column's end, in Aster's own room, with the air there has to be between them.
                let limit = scroll.ground.button.map { $0 + Self.air - composer.frame(in: .named(Self.chat)).minX - left } ?? -.infinity
                figure(limit: limit).offset(x: left, y: edge - box.height)
            }
        }
    }
    /// The chat's room, in which the composer and the button to the column's end find each other.
    static let chat = "chat"
    static let air: CGFloat = 8

    private func figure(limit: CGFloat) -> some View {
        let ground = scroll.ground
        return AsterFigure(chat: chat.id, source: { [weak state, weak chat, weak conversation, begun] in
            // Behind other windows only that is asked.
            guard let state, let chat, let conversation, state.onScreen else { return nil }
            return .of(chat, conversation, begun: begun)
        }, shown: scroll.roomy && !covered, agents: state.asterAgents, moves: state.asterMoves, size: state.asterSize, limit: limit, stands: { [weak ground] in ground?.stand($0, limit: $1) }, reads: { [weak ground] in (ground?.away ?? 0) > 0 }, seen: { [weak conversation] turn in conversation?.tickSeen = AsterSeen(turn: turn, at: .now) },
                    hide: { [weak state] in state?.setAster(false) }, settings: { [weak state] in state?.openSettings(pane: .appearance, section: AsterSettings.section) })
            .accessibilityHidden(true)
    }
}

/// Tells the app how much room the window gives a chat, for Aster's size (`AsterSize`). It hears of it only as the size changes.
struct AsterRoom: ViewModifier {
    let state: PickerState
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        let scale = scale, size = state.asterSize, most = state.theme.column
        content.onGeometryChange(for: AsterSize.self) { size.fitting($0.size, scale: scale, most: most) } action: { state.asterSize = $0 }
    }
}
