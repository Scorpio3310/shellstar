import AppKit
import SwiftUI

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
    /// Room for the big star's box, five small ones and "+99".
    static let size = CGSize(width: CGFloat(AsterArt.wide + AsterRow.places * AsterArt.apart + 13) * AsterArt.cell, height: CGFloat(AsterArt.high) * AsterArt.cell)
    /// The animations' names: what is shown once, and what goes round under it.
    static let once = "once", round = "round"

    var wishes: @MainActor () -> Wishes = { Wishes.now }
    var clock: @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }
    /// The person has the app in front.
    var front: @MainActor () -> Bool = { NSApp.isActive }
    /// Settings › Chats › Let Aster Move. Off, it is as with Reduce Motion.
    var moves = true { didSet { if moves != oldValue { redraw() } } }
    /// Settings › Chats › Show a Small Star for Each Agent. Off, there is none and no number, and the big star looks after the
    /// agents all the same.
    var agents = true {
        didSet {
            guard agents != oldValue else { return }
            row = AsterRow()
            if visible { stand(from: nil); read() }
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

    private var source: (@MainActor () -> Look?)?
    private var past = AsterPast(), tick = AsterTick()
    private var wish = Wishes(), ink = AsterInk(dark: false)
    private var visible = true
    /// When the act's first picture was due, and the moment all the figures count their pictures from.
    private var begun: CFTimeInterval = 0
    private let start = CACurrentMediaTime()
    /// When the last of what is shown once is over.
    private var settles: ContinuousClock.Instant?
    private var waking: Task<Void, Never>?
    private var changing: Task<Void, Never>?
    /// Which following is the latest: an earlier one's change, still on its way, reads nothing.
    private var watching = 0
    private var watchers: [(NotificationCenter, NSObjectProtocol)] = []
    /// The pictures, each made once.
    private var made: [AsterCells: CGImage] = [:]

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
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
        let cell = AsterArt.cell, right = Self.size.width
        star.frame = CGRect(x: right - CGFloat(AsterArt.wide) * cell, y: 0, width: CGFloat(AsterArt.wide) * cell, height: CGFloat(AsterArt.high) * cell)
        for (place, one) in small.enumerated() {
            one.frame = CGRect(x: star.frame.minX - CGFloat((place + 1) * AsterArt.apart) * cell, y: 0, width: CGFloat(AsterArt.smallWide) * cell, height: CGFloat(AsterArt.smallHigh) * cell)
        }
        number.anchorPoint = .zero
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }

    override var intrinsicContentSize: NSSize { Self.size }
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
        let show = asterAct(look.mood, look.turn, look.crew, now: now, &past)
        if back || show.way != .stays { self.show(show.act, show.way) }
        let before = row, next = row.look(agents ? look.crew : AsterCrew(), now: now)
        if back || before != row { stand(from: back ? nil : before) }
        tell()
        let turn = show.act == .finished ? look.turn.finished : nil
        let looked = tick.look(turn, before: front(), now: now)
        wake(at: [show.again, next, looked.again, settles].compactMap { $0 }.min())
        if looked.seen, let turn { seen(turn) }
    }
    /// One wait at the most, for what time alone changes.
    private func wake(at moment: ContinuousClock.Instant?) {
        guard let moment else { return }
        let wait = clock().duration(to: moment)
        waking = Task { [weak self] in
            try? await Task.sleep(for: max(wait, .milliseconds(20)), tolerance: wait > .seconds(20) ? .seconds(5) : .milliseconds(50))
            if !Task.isCancelled { self?.read() }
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
        let changed: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.redraw() } }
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
    /// The Mac's wishes or the look have changed: the same acts in the new ones, and nothing comes or hops for it.
    func redraw() {
        guard dress(), visible, let act else { return }
        show(act, .straight)
        stand(from: nil)
    }

    /// Takes the wishes and the look as they are now. Returns whether anything is another than before.
    @discardableResult private func dress() -> Bool {
        var wish = wishes()
        wish.still = wish.still || !moves
        let ink = AsterInk.of(effectiveAppearance, strong: wish.strong)
        guard wish != self.wish || ink != self.ink else { return false }
        if ink != self.ink { made = [:] }
        (self.wish, self.ink) = (wish, ink)
        return true
    }

    // MARK: What the layers show

    private func image(_ cells: AsterCells) -> CGImage? {
        if let one = made[cells] { return one }
        let one = cells.image(ink)
        made[cells] = one
        return one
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
        let cells = row.more > 0 ? AsterArt.count(row.more).wide : -2, cell = AsterArt.cell
        return CGRect(x: star.frame.minX - CGFloat(row.end * AsterArt.apart + 2 + cells) * cell, y: 0, width: CGFloat(max(cells, 0)) * cell, height: CGFloat(AsterArt.smallHigh) * cell)
    }
    /// The figures that stand there now, the big star and its thing as one, each with all that it has something in during its act.
    var figures: [AsterShape] {
        guard shown, let act else { return [] }
        let big = AsterShape(frame: star.frame, cells: outlines[act] ?? AsterFilm.outline(act))
        guard !yields else { return [big] }
        let little = zip(small, row.shown).compactMap { one, place in place.map { AsterShape(frame: one.frame, cells: AsterArt.small($0.state).outline) } }
        return [big] + little + (row.more > 0 ? [AsterShape(frame: numberFrame, cells: AsterArt.count(row.more).outline, read: true)] : [])
    }
    private var outlines: [AsterAct: AsterCells] = [:]
    private func tell() {
        if let act, outlines[act] == nil { outlines[act] = AsterFilm.outline(act) }
        stands(figures, limit)
    }

    /// How many pictures it has made, for the checks.
    var pictures: Int { made.count }

    /// Everything stands as it is.
    private func still() {
        for one in [star, number] + small { one.removeAllAnimations() }
        settles = nil
    }
    /// What was shown once is over: nothing of it stays on a layer. Core Animation takes it away by itself only where the window
    /// is on a display.
    private func settle() {
        guard let moment = settles, clock() >= moment else { return }
        settles = nil
        for one in [star] + small { one.removeAnimation(forKey: Self.once) }
    }
    private func add(_ once: [AsterCells], to layer: CALayer, from begin: CFTimeInterval) {
        guard let film = Self.film(once.map(image), from: begin, again: false) else { return }
        layer.add(film, forKey: Self.once)
        // Those that began before are over by then as well.
        let over = clock() + .seconds(film.duration + 0.05)
        settles = settles.map { max($0, over) } ?? over
    }

    /// The picture the act is at now.
    private func picture(of act: AsterAct) -> Int {
        guard act.moves, star.animation(forKey: Self.round) != nil else { return AsterFilm.still }
        return AsterFilm.first(act) + max(0, Int((CACurrentMediaTime() - begun) / AsterFilm.picture))
    }

    func show(_ next: AsterAct, _ way: AsterShow.Way) {
        let before = act.map { ($0, picture(of: $0)) }
        act = next
        star.removeAllAnimations()
        star.contents = image(AsterFilm.still(next))
        guard !wish.still else { return }
        // Every figure changes at the same moments: counted from one, a whole number of pictures on.
        let now = moment()
        let entrance = way == .comes || way == .hops ? AsterFilm.entrance(next, from: before, hops: way == .hops) : []
        // The round goes on under what is shown once, so that it is where that leaves off.
        let goes = !entrance.isEmpty && AsterFilm.goes(before?.0, for: next)
        begun = now + (goes ? AsterFilm.picture : 0)
        if let round = Self.film(AsterFilm.round(next).map(image), from: begun, again: true) { star.add(round, forKey: Self.round) }
        add(entrance, to: star, from: now)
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
            one.contents = now.flatMap { image(AsterArt.small($0.state)) }
            guard !wish.still else { continue }
            if now?.state == .works, let round = Self.film(AsterFilm.blink(place: index).map(image), from: start, again: true) { one.add(round, forKey: Self.round) }
            guard before != nil else { continue }
            let once: [AsterCells] = switch (was, now) {
            case (nil, let now?): AsterFilm.rises.map { AsterArt.small(now.state, sunk: $0) }
            case (let was?, nil): AsterFilm.rises.reversed().map { AsterArt.small(was.state, sunk: $0) }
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
        // Six or seven pictures a second at the most: no display has to run fast for it.
        film.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 15)
        return film
    }

    // MARK: Its menu

    /// Whether a figure stands there, in the view's own points.
    func covers(_ point: CGPoint) -> Bool {
        guard let act else { return false }
        // Where it has nothing at its right, there is only the star.
        let alone = act == .rests || act == .waitsForCrew, big = alone ? CGRect(x: star.frame.minX, y: 0, width: 15 * AsterArt.cell, height: star.frame.height) : star.frame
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
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AsterView, context: Context) -> CGSize? { AsterView.size }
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
                let edge = -composer.frame(in: .named(ChatDock.space)).minY, left = composer.size.width - AsterView.size.width - Self.end
                // The button to the column's end, in Aster's own room, with the air there has to be between them.
                let limit = scroll.ground.button.map { $0 + Self.air - composer.frame(in: .named(Self.chat)).minX - left } ?? -.infinity
                figure(limit: limit).offset(x: left, y: edge - AsterView.size.height)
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
        }, shown: scroll.roomy && !covered, agents: state.asterAgents, moves: state.asterMoves, limit: limit, stands: { [weak ground] in ground?.stand($0, limit: $1) }, seen: { [weak conversation] turn in conversation?.tickSeen = AsterSeen(turn: turn, at: .now) },
                    hide: { [weak state] in state?.setAster(false) }, settings: { [weak state] in state?.openSettings(pane: .chats, section: AsterSettings.section) })
            .accessibilityHidden(true)
    }
}
