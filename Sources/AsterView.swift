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
    func fitting(_ room: CGSize, scale: CGFloat) -> AsterSize {
        let least = self == .large ? Self.stays : Self.comes, pixels = AsterSize.large.cell * scale
        let column = min(room.width - 2 * ChatColumn.margin, ChatColumn.width)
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

        @MainActor static func of(_ chat: OpenChat, _ conversation: ChatSessionController) -> Look {
            let open = conversation.transcript.openTurn, agents = ChatAgents.of(open, told: conversation.agents, folder: conversation.folder)
            return Look(mood: .of(chat), turn: .of(conversation, activity: chat.activity), crew: AsterCrew(agents, asking: agents.isEmpty ? [] : AsterCrew.asking(in: open)))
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
    /// The animations' names: what is shown once; under it the act's first rounds, in which hands play along; and under those the round
    /// that goes on.
    static let once = "once", hands = "hands", round = "round"

    var wishes: @MainActor () -> Wishes = { Wishes.now }
    var clock: @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }
    /// The person has the app in front.
    var front: @MainActor () -> Bool = { NSApp.isActive }
    /// Settings › Chats › Let Aster Move. Off, it is as with Reduce Motion.
    var moves = true { didSet { if moves != oldValue { redraw(reads: true) } } }
    /// Settings › Chats › Show a Small Star for Each Agent. Off, there is none and no number, and the big star looks after the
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
            if visible, yields != yielded { stand(from: nil) }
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

    /// The big star, the small ones from it to the left, and the number.
    let star = CALayer(), small = (0 ..< AsterRow.places).map { _ in CALayer() }, number = CALayer()
    private(set) var act: AsterAct?
    private(set) var row = AsterRow()
    /// How often the chat was read, for the checks.
    private(set) var looks = 0
    /// How often time alone woke it, for the checks.
    private(set) var wakes = 0

    private var source: (@MainActor () -> Look?)?
    private var past = AsterPast(), tick = AsterTick()
    private var wish = Wishes(), ink = AsterInk(dark: false)
    private var visible = true
    /// When the act's first round began, and the moment all the figures count their pictures from.
    private var begun: CFTimeInterval = 0
    private let start = CACurrentMediaTime()
    private var waking: Task<Void, Never>?
    private var changing: Task<Void, Never>?
    /// Which following is the latest: an earlier one's change, still on its way, reads nothing.
    private var watching = 0
    private var watchers: [(NotificationCenter, NSObjectProtocol)] = []
    /// The pictures of this act and of the one before it, each made as it is first needed, and those of the small ones and the number.
    private var made: [AsterCells: CGImage] = [:], last: [AsterCells: CGImage] = [:], little: [AsterCells: CGImage] = [:]

    init() {
        super.init(frame: CGRect(origin: .zero, size: size.box))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        setAccessibilityElement(false)
        for one in [star, number] + small {
            one.magnificationFilter = .nearest
            one.minificationFilter = .nearest
            one.contentsGravity = .resize
            // A new picture is there at once.
            one.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
            layer?.addSublayer(one)
        }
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
        for (place, one) in small.enumerated() {
            one.frame = CGRect(x: star.frame.minX - CGFloat((place + 1) * AsterArt.apart) * cell, y: 0, width: CGFloat(AsterArt.smallWide) * cell, height: CGFloat(AsterArt.smallHigh) * cell)
        }
        number.frame = numberFrame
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
        if back || show.way != .stays { self.show(show.act, show.way) } else if let extra = show.extra { add(AsterFilm.extra(extra), to: star, from: moment()) }
        let before = row, next = row.look(agents ? look.crew : AsterCrew(), waves: !wish.still, now: now)
        if back || before != row { stand(from: back ? nil : before) }
        tell()
        let turn = show.act == .finished ? look.turn.finished : nil
        let looked = tick.look(turn, before: front(), now: now)
        wake(at: [show.again, next, looked.again].compactMap { $0 }.min())
        if looked.seen, let turn { seen(turn) }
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
        guard dress(), visible, let act else { return }
        star.removeAllAnimations()
        star.contents = image(AsterFilm.still(act))
        play(act)
        stand(from: nil)
        if reads { read() }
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
        if cells.wide != AsterArt.wide {
            if little[cells] == nil { little[cells] = cells.image(ink) }
            return little[cells]
        }
        if made[cells] == nil { made[cells] = last[cells] ?? cells.image(ink) }
        return made[cells]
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
        let big = AsterShape(frame: star.frame, cells: outlines[act] ?? AsterFilm.outline(act))
        guard !yields else { return [big] }
        let little = zip(small, row.shown).compactMap { one, place in place.map { AsterShape(frame: one.frame, cells: AsterArt.small($0.state).outline, close: true) } }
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
    var weight: Int { [made, last, little].flatMap(\.values).reduce(0) { $0 + $1.bytesPerRow * $1.height } }

    /// Everything stands as it is.
    private func still() {
        for one in [star, number] + small { one.removeAllAnimations() }
    }
    /// What was shown once and is over stays on no layer. Core Animation takes it away by itself where the window is on a display, so
    /// nothing wakes for this.
    private func settle() {
        for one in [star] + small { for key in [Self.once, Self.hands] where one.animation(forKey: key) != nil && !plays(key, on: one) { one.removeAnimation(forKey: key) } }
    }
    /// Whether an animation goes on, on the big star or on another layer: one that is over may still be there.
    func plays(_ key: String, on layer: CALayer? = nil) -> Bool {
        guard let one = (layer ?? star).animation(forKey: key) else { return false }
        return one.repeatCount == .infinity || one.beginTime + one.duration > CACurrentMediaTime()
    }
    private func add(_ once: [AsterCells], to layer: CALayer, from begin: CFTimeInterval) {
        if let film = Self.film(once.map(image), from: begin, again: false) { layer.add(film, forKey: Self.once) }
    }

    /// How the act before stands now, with its thing so many rows behind the edge.
    private func sinking(_ act: AsterAct) -> (Int) -> AsterCells {
        guard act.moves, star.animation(forKey: Self.round) != nil else { return { AsterArt.big(act, AsterFilm.stands(act), sunk: $0) } }
        let t = max(0, Int((CACurrentMediaTime() - begun) / AsterFilm.picture)), calm = t >= AsterFilm.round(act) * AsterFilm.rounds(act)
        return { AsterArt.big(act, t, sunk: $0, calm: calm) }
    }

    func show(_ next: AsterAct, _ way: AsterShow.Way) {
        let before = act, sinks = before.map(sinking)
        act = next
        // Only this act's pictures are kept, and those of the one before, which may be back at once.
        if next != before { (last, made) = (made, [:]) }
        star.removeAllAnimations()
        star.contents = image(AsterFilm.still(next))
        // Every figure changes at the same moments: counted from one, a whole number of pictures on.
        let now = moment(), comes = way == .comes || way == .hops
        begun = now
        guard !wish.still else { return }
        let entrance = comes ? AsterFilm.entrance(next, from: before, hops: way == .hops) { sinks?($0) ?? AsterFilm.still(next) } : []
        begun = now + Double(entrance.count) * AsterFilm.picture
        play(next)
        add(entrance, to: star, from: now)
    }
    /// Gives Core Animation an act's rounds, from the moment it began: once with hands, for about 20 seconds, and under them the calm one that
    /// goes on. So nothing wakes for the change, and a long command is quiet.
    private func play(_ act: AsterAct) {
        guard act.moves, !wish.still else { return }
        // The calm one begins a whole round before, under what comes: no moment is without it.
        let long = Double(AsterFilm.round(act)) * AsterFilm.picture
        if let round = Self.film(AsterFilm.calm(act).map(image), from: begun - long, again: true) { star.add(round, forKey: Self.round) }
        guard CACurrentMediaTime() < begun + long * Double(AsterFilm.rounds(act)), let hands = Self.film(AsterFilm.hands(act).map(image), from: begun, again: false) else { return }
        star.add(hands, forKey: Self.hands)
    }
    private func moment() -> CFTimeInterval {
        start + ((CACurrentMediaTime() - start) / AsterFilm.picture).rounded(.down) * AsterFilm.picture
    }

    /// The small ones as the row has them. `from`: how they stood, for what comes and goes; nil puts them there.
    private func stand(from before: AsterRow?) {
        let was = yielded
        yielded = yields
        guard !yielded else {
            for one in small + [number] { one.removeAllAnimations(); one.contents = nil }
            return
        }
        // Back after the button they stand there, and don't come.
        let before = was ? nil : before
        for (index, one) in small.enumerated() {
            let was = before?.shown[index], now = row.shown[index]
            if let was, let now, was.id == now.id, was.state == now.state, one.contents != nil { continue }
            one.removeAllAnimations()
            one.contents = now.flatMap { image(AsterFilm.stands($0.state)) }
            guard !wish.still else { continue }
            if now?.state == .works, let round = Self.film(AsterFilm.lift(place: index).map(image), from: start, again: true) { one.add(round, forKey: Self.round) }
            guard before != nil else { continue }
            let once: [AsterCells] = switch (was, now) {
            case (nil, let now?): AsterFilm.rises.map { AsterFilm.stands(now.state, sunk: $0) }
            case (let was?, nil): AsterFilm.sinks.map { AsterFilm.stands(was.state, sunk: $0) }
            case (_?, let now?) where now.state == .through: AsterFilm.wave
            default: []
            }
            add(once, to: one, from: moment())
        }
        guard row.more > 0 else { number.contents = nil; return }
        number.contents = image(AsterArt.count(row.more))
        number.frame = numberFrame
    }

    /// Pictures one after the other, each as long as `AsterFilm.picture`; those that are the same are one. Nil where nothing changes.
    private static func film(_ pictures: [CGImage?], from begin: CFTimeInterval, again: Bool) -> CAKeyframeAnimation? {
        var values: [CGImage] = [], times: [NSNumber] = []
        for (index, picture) in pictures.enumerated() {
            guard let picture, picture !== values.last else { continue }
            values.append(picture)
            times.append(NSNumber(value: Double(index) / Double(pictures.count)))
        }
        guard values.count > (again ? 1 : 0) else { return nil }
        let film = CAKeyframeAnimation(keyPath: "contents")
        film.values = values
        film.keyTimes = times + [1]
        film.calculationMode = .discrete
        film.duration = Double(pictures.count) * AsterFilm.picture
        film.beginTime = begin
        film.repeatCount = again ? .infinity : 1
        film.isRemovedOnCompletion = !again
        // Seven pictures a second at the most: no display has to run fast for it.
        film.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 15)
        return film
    }

    // MARK: Its menu

    /// Whether a figure stands there, in the view's own points.
    func covers(_ point: CGPoint) -> Bool {
        guard let act else { return false }
        // Where it has nothing at its right, there is only the star.
        let alone = act == .rests || act == .waitsForCrew, big = alone ? CGRect(x: star.frame.minX, y: 0, width: CGFloat(AsterArt.starWide) * size.cell, height: star.frame.height) : star.frame
        return big.contains(point) || !yielded && small.indices.contains { row.shown[$0] != nil && small[$0].frame.contains(point) } || !yielded && row.more > 0 && number.frame.contains(point)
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
    var seen: @MainActor (_ turn: String) -> Void = { _ in }
    var hide: @MainActor () -> Void = {}
    var settings: @MainActor () -> Void = {}

    final class Coordinator { var chat: UUID? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> AsterView { AsterView() }
    func updateNSView(_ view: AsterView, context: Context) {
        (view.seen, view.hide, view.settings, view.stands) = (seen, hide, settings, stands)
        (view.agents, view.moves) = (agents, moves)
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
        return AsterFigure(chat: chat.id, source: { [weak state, weak chat, weak conversation] in
            // Behind other windows only that is asked.
            guard let state, let chat, let conversation, state.onScreen else { return nil }
            return .of(chat, conversation)
        }, shown: scroll.roomy && !covered, agents: state.asterAgents, moves: state.asterMoves, size: state.asterSize, limit: limit, stands: { [weak ground] in ground?.stand($0, limit: $1) }, seen: { [weak conversation] turn in conversation?.tickSeen = AsterSeen(turn: turn, at: .now) },
                    hide: { [weak state] in state?.setAster(false) }, settings: { [weak state] in state?.openSettings(pane: .chats, section: AsterSettings.section) })
            .accessibilityHidden(true)
    }
}

/// Tells the app how much room the window gives a chat, for Aster's size (`AsterSize`). It hears of it only as the size changes.
struct AsterRoom: ViewModifier {
    let state: PickerState
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        let scale = scale, size = state.asterSize
        content.onGeometryChange(for: AsterSize.self) { size.fitting($0.size, scale: scale) } action: { state.asterSize = $0 }
    }
}
