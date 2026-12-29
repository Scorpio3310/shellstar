import SwiftUI
import AppKit

/// Keeps the Chat view's column at its end while it grows, until the person scrolls away from it.
///
/// It works on the scroll view AppKit has under SwiftUI's, for two reasons, both seen in the logs of a check that failed
/// every other time. SwiftUI says that the column moved only with its next update, and a move to the end asked before
/// that took the person's scroll back. And SwiftUI keeps to an edge it was sent to (`ScrollPosition.scrollTo(edge:)`),
/// or begun at (`defaultScrollAnchor(_:for: .initialOffset)`): it goes there again with a later update, wherever the
/// column has been scrolled since. Here a move of the column is known in the moment it is made, and so is whose it is,
/// and a move to the end is over once it is made.
///
/// `pinned` changes only by what the person does, by the button to the latest, a message sent and find: a move of the
/// column's own never counts, wherever it lands.
///
/// Away from the end it keeps the row that is read in its place: where the rows above it come out taller or shorter than
/// they were known to be (`ChatRowTable`), the column is moved by as much, in the same frame. It is moved by the difference
/// and never back to a place, as the first thing told of the person's scroll can be the column's new length.
///
/// A card that asks the person is never pushed out of view by what comes after it, as thirty-nine more of them: a column
/// that keeps to its end stays with the first one instead, and goes on to its end once all are answered (`question`).
@MainActor @Observable final class ChatScroll {
    /// The column's rows, which begin `ChatColumn.over` under its top.
    @ObservationIgnored let rows: ChatRowTable

    init(rows: ChatRowTable = ChatRowTable()) {
        self.rows = rows
    }

    /// The column keeps to its end. While it does not, the button to the latest shows.
    private(set) var pinned = true
    /// The same, for what is decided here. SwiftUI lays the column out in the middle of a change of `pinned`, before the
    /// new value is there to read, and what it tells of the column then must not be judged by the old one.
    @ObservationIgnored private var keeps = true

    @ObservationIgnored private weak var view: NSScrollView?
    @ObservationIgnored private var watches: [any NSObjectProtocol] = []
    @ObservationIgnored private var insets: [NSKeyValueObservation] = []
    /// Where the column was when it was last looked at.
    @ObservationIgnored private var last = ChatScrollEnd(length: 0, room: 0, offset: 0)
    /// The column is being moved to its end by this.
    @ObservationIgnored private var moving = false
    /// A look at whether the column must go to its end is on its way.
    @ObservationIgnored private var asked = false
    /// The person's hand is on the column: a trackpad's gesture with its momentum, or the scroll bar's knob.
    @ObservationIgnored private var scrolling = false
    /// The person has begun to scroll up from the end, and is still near it: nothing takes the column back meanwhile.
    @ObservationIgnored private var leaving = false
    /// Until when a move of the column is find's, which takes it to a match over many frames, some of them back and forth
    /// by a hair. SwiftUI does not say reliably when that is over: each move puts it off, and a rest ends it.
    @ObservationIgnored private var finding: ContinuousClock.Instant?
    /// The column has just been opened at the start of a turn, which it keeps at its top while it is laid out (see `open`),
    /// and the turn's first row, with the room over it.
    @ObservationIgnored private var opening = false
    @ObservationIgnored private var head: (row: String, above: CGFloat, by: CGFloat?)?
    /// The row that find takes the column to, until it is there.
    @ObservationIgnored private var wanted: (row: String, part: CGFloat)?
    /// The column let go of its end for something that is to open or has opened, and nobody has moved it since.
    @ObservationIgnored private var unfolded = Unfolded.no
    private enum Unfolded: Equatable {
        case no
        /// The column was so tall before.
        case asked(CGFloat)
        /// It has been laid out anew since. It takes many frames to its new length, and one that shows whole in the first of
        /// them may not in the last.
        case open
    }
    /// The column moves for a bar that comes over it or goes, or for another width, and how many times it has (see `bar`).
    @ObservationIgnored private var bars = false
    @ObservationIgnored private var barred = 0
    /// How wide what shows was when it was last looked at.
    @ObservationIgnored private var width: CGFloat = 0
    /// The column was moved up while it was laid out: by SwiftUI, unless a wheel says that it was the person's.
    @ObservationIgnored private var doubted = false
    /// The card the person is asked with, the first where several wait: its row, and the room over it.
    @ObservationIgnored private var question: (row: String, above: CGFloat)?
    /// The person has moved the column since they were asked, or sent it to its end: it is where they want it.
    @ObservationIgnored private var placed = false
    /// The column is with a question and not at its end, and nobody has moved it since.
    @ObservationIgnored private var stays = false
    /// The next one asks, and the column has not been looked at for it.
    @ObservationIgnored private var fresh = false
    /// Where the question stands to what shows of the column. The button over the composer goes by it.
    private(set) var standing = Standing.none
    enum Standing: Equatable { case none, inView, above, below }

    /// What shows of the column is tall enough for Aster to stand at its foot (`AsterPlace`).
    private(set) var roomy = false
    /// For Aster on a page that has no column (StartPage.swift): there is always the room over the field.
    static let page: ChatScroll = { let page = ChatScroll(); page.roomy = true; return page }()
    /// What lies behind Aster is told how far the column is from its end: words pass there then.
    @ObservationIgnored let ground = AsterGround()
    /// So tall what shows of the column has to be.
    static let tall: CGFloat = 200

    /// Begins to follow the scroll view, which is at its end or on its way there.
    func watch(_ scroll: NSScrollView) {
        guard scroll !== view else { return settle() }
        stop(view)
        view = scroll
        last = ChatScrollEnd(scroll)
        rows.begin { [weak self] in self?.look() }
        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        scroll.documentView?.postsFrameChangedNotifications = true
        on(NSView.boundsDidChangeNotification, clip) { $0.moved() }
        on(NSView.frameDidChangeNotification, clip) { $0.resized() }
        on(NSView.frameDidChangeNotification, scroll.documentView) { $0.resized() }
        on(NSScrollView.willStartLiveScrollNotification, scroll) { $0.scrolling = true }
        // A wheel without a gesture says only this.
        on(NSScrollView.didLiveScrollNotification, scroll) { $0.scrolled() }
        on(NSScrollView.didEndLiveScrollNotification, scroll) { $0.ended() }
        // The composer and the bars over it grow, which no notification tells of. SwiftUI says so before the scroll view
        // has the new inset, and a look at once finds the column still at its end.
        insets = [follow(scroll, \.contentInsets), follow(clip, \.contentInsets)]
        // The column can have its length by now, and the first frame shows its end then.
        look()
        settle()
    }
    /// The scroll view has gone, unless another took its place already.
    func stop(_ scroll: NSScrollView?) {
        guard scroll === view else { return }
        for watch in watches { NotificationCenter.default.removeObserver(watch) }
        (watches, insets) = ([], [])
        view = nil
        scrolling = false
        leaving = false
    }
    private func follow<View: NSView>(_ view: View, _ insets: KeyPath<View, NSEdgeInsets>) -> NSKeyValueObservation {
        // Not at once: whoever sets the inset puts the column back to where it was after it.
        view.observe(insets) { [weak self] _, _ in MainActor.assumeIsolated { self?.settle() } }
    }
    private func on(_ name: Notification.Name, _ object: NSObject?, _ work: @escaping @MainActor (ChatScroll) -> Void) {
        guard let object else { return }
        watches.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { if let self { work(self) } }
        })
    }

    // MARK: To the end, and away from it

    /// The person opens something in the column, or closes it. What opens is read from its header on, which stays under the
    /// pointer: the column lets go of its end. Closed again, with the end where it was, the column keeps to it as before.
    func fold(opens: Bool, _ change: () -> Void) {
        if opens, keeps {
            keep(false)
            unfolded = .asked(rows.heights.column)
            // Where there was nothing to open after all.
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(700)) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, case .asked(let before) = self.unfolded, self.rows.heights.column == before else { return }
                    self.unfolded = .open
                    self.look()
                }
            }
        }
        withAnimation(ChatMotion.snappy, change)
    }
    /// To the end, and keeping to it from then on: the button to the latest, a message sent, turns that were read.
    func toEnd() {
        finding = nil
        wanted = nil
        keep(true)
        placed = true
        settle()
    }

    // MARK: To the question

    /// The person is asked with this row's card now, or with none.
    func asks(_ row: String?, above: CGFloat = 0) {
        guard row != question?.row else { return }
        question = row.map { ($0, above) }
        placed = false
        fresh = row != nil
        // The last one is answered: on with what comes.
        if row == nil, stays { toEnd() }
        settle()
    }
    /// To the card that asks, from its first line on, or to the column's end where all of it shows there.
    func toQuestion() {
        guard let question else { return toEnd() }
        open(at: question.row, above: question.above)
        stays = true
        fresh = false
        settle()
    }
    /// Where the question's card is, and what of it shows with the column at `offset`.
    private func card(at offset: CGFloat, whole: Bool = false) -> Standing {
        guard let view, let question, let top = rows.heights.top(question.row), let height = rows.heights.height(question.row) else { return .none }
        let first = ChatColumn.over + top + question.above, last = ChatColumn.over + top + height
        let from = offset + self.last.top, to = offset + self.last.room - view.contentView.contentInsets.bottom
        guard min(last, to) - max(first, from) < min(last - first, whole ? to - from - Self.over : Self.glimpse) - 1 else { return .inView }
        return last - from < to - first ? .above : .below
    }
    /// So much of a card in view is enough to know that one is asked: its headline, or its buttons.
    static let glimpse: CGFloat = 44
    private func note() {
        let now = card(at: last.offset)
        if standing != now { standing = now }
        // A column that keeps to its end is on its way there; with a hand on it, it may be a little off.
        let end = keeps ? !leaving || last.gap <= 1 : last.short || last.gap <= 1
        ground.away = end ? 0 : last.gap
        let tall = last.room - last.top - (view?.contentView.contentInsets.bottom ?? 0) >= Self.tall
        if roomy != tall { roomy = tall }
    }

    /// Find takes the column to a match: it lets go of its end, and where the match is says nothing of the person.
    func find() {
        finding = .now + .seconds(1)
        keep(false)
    }
    /// A bar comes over the column or goes, as find's does: SwiftUI moves the column by its height, frame by frame, and
    /// says of the new inset before some of these moves and after others. None of them is the person's scroll. Nor are those
    /// AppKit makes as the column gets another width, when the browser or the Network page opens beside it and the window
    /// grows for it: it was moved up by the toolbar's height then, and its last lines were left behind the composer.
    /// The time for that begins once the layout is through, and ends between two of them: on a busy Mac one alone takes longer.
    func bar() {
        bars = true
        barred += 1
        let count = barred
        DispatchQueue.main.async {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self] in
                MainActor.assumeIsolated { if let self, count == self.barred { self.bars = false } }
            }
        }
    }
    /// Find takes the column to this row, into the middle of what shows, as soon as the row is among the column's. In one
    /// go: the rows on the way are not built. `part`: about where in the row the match is, from its top to its end.
    func find(_ row: String, part: CGFloat = 0.5) {
        find()
        wanted = (row, part)
        look()
        settle()
    }
    private func seek() {
        guard let view, let (row, part) = wanted, let top = rows.heights.top(row), let height = rows.heights.height(row) else { return }
        wanted = nil
        let now = last, middle = ChatColumn.over + top + height * part
        rows.hold(row, part: part)
        go(min(max(-now.top, middle - (now.top + now.room - view.contentView.contentInsets.bottom) / 2), max(-now.top, now.length - now.room)))
    }

    private func keep(_ now: Bool) {
        leaving = false
        opening = false
        stays = false
        unfolded = .no
        set(now)
    }
    /// The person has taken the column somewhere.
    private func place(_ now: Bool) {
        keep(now)
        placed = true
    }
    private func set(_ now: Bool) {
        keeps = now
        if pinned != now { pinned = now }
    }

    /// A chat opens at the start of its last turn: what was asked at the top, and the answer from its first word. A turn
    /// that shows whole is at the column's end, which the column then keeps to. That is kept so for as long as the column
    /// is laid out, as some of its rows are a guess at first. After that nothing holds it: an open chat never moves by
    /// itself.
    /// `by`: not its start but where the person was, so far below the row's top.
    func open(at row: String, above: CGFloat = 0, by: CGFloat? = nil) {
        finding = nil
        wanted = nil
        keep(false)
        opening = true
        head = (row, above, by)
        opens += 1
        let count = opens
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            MainActor.assumeIsolated { if let self, count == self.opens { self.opened() } }
        }
        settle()
    }
    @ObservationIgnored private var opens = 0
    static let patience: TimeInterval = 0.6
    /// How far under the toolbar the turn begins.
    static let over: CGFloat = 16

    private func opened() {
        guard opening else { return }
        opening = false
        head = nil
        settle()
    }
    /// To the turn's start, or to the column's end where that is nearer.
    private func begin() {
        guard view != nil, let head, let top = rows.heights.top(head.row) else { return }
        let now = last, end = max(-now.top, now.length - now.room)
        let place = max(-now.top, ChatColumn.over + top + (head.by ?? head.above - now.top - Self.over))
        set(place >= end - 1)
        rows.hold(head.row)
        guard abs(now.offset - min(place, end)) > 1 else { return }
        go(min(place, end))
        settle()
    }

    /// Something changed that moves the end: the column goes to it if it keeps to it, once the changes of this moment
    /// are all made.
    func settle() {
        guard !asked, view != nil else { return }
        asked = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.asked = false
                self?.laying = false
                self?.look()
            }
        }
    }

    private func look() {
        guard view != nil, !moving else { return }
        see()
        doubted = false
        if opening { return begin() }
        if wanted != nil { seek() }
        let now = last
        if leaving {
            // More came in under someone who had begun to scroll up: they are away from the end now.
            guard !now.reached else { return }
            place(false)
        }
        // Something was opened. While it is not laid out yet, or the column is on its way to another length, nothing is
        // decided by the length of the moment.
        if case .asked(let before) = unfolded, rows.heights.column != before { unfolded = .open }
        if unfolded != .no {
            guard unfolded == .open, abs((view?.documentView?.frame.height ?? 0) - rows.heights.column) < 1 else { return }
            // It is closed again, and the end is where it was.
            if now.gap <= 1 { keep(true) }
        }
        // All of it shows: that is its end, and there is nothing for the button to go to.
        if now.short, !keeps { keep(true) }
        // The end would take a question out of view: the column goes to that instead. Where it stays with the questions, the
        // next one comes in whole.
        if keeps || stays, !placed, !scrolling {
            let there = card(at: keeps ? max(-now.top, now.length - now.room) : now.offset, whole: !keeps && fresh)
            if there != .none { fresh = false }
            if there == .above || there == .below { return toQuestion() }
        }
        // Past the end, with nothing under the last lines, the column goes back to it whether it keeps to it or not, as
        // when it was guessed longer than it is; not while the person pulls it there.
        guard keeps ? !now.exact : now.gap < -1 && !now.short, !(scrolling && now.gap < 0) else { return }
        go(now.length - now.room)
        // SwiftUI lays out what came into view while it is moved, and the column can be longer then.
        if !last.exact, last.offset != now.offset { settle() }
    }

    private func go(_ offset: CGFloat) {
        guard let view else { return }
        let clip = view.contentView
        moving = true
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: offset))
        view.reflectScrolledClipView(clip)
        moving = false
        last = ChatScrollEnd(view)
        stand(moved: false)
    }
    /// Tells the rows what shows of them. The last thing done, as SwiftUI may lay the column out in it.
    private func stand(moved: Bool, owed: Bool = false) {
        let now = last
        note()
        rows.stand(top: now.offset - ChatColumn.over, room: now.room, over: now.top, ended: keeps, moved: moved, owed: owed)
    }
    /// The rows above the one that is read came out taller or shorter, or were folded: the column goes with it. `old` is
    /// where the column was, and is moved with it, so that only what the person did is left between the two. Nil while the
    /// column is pulled past an edge: it springs back first.
    private func follow(_ old: inout ChatScrollEnd, _ now: ChatScrollEnd) -> ChatScrollEnd? {
        let shift = rows.shift
        guard let view, shift != 0, !opening else { return now }
        if scrolling, now.gap < 0 || now.offset < -now.top { return nil }
        // AppKit has put a column that got shorter to its end before it says that it did.
        let cut = now.length < old.length && now.offset < old.offset && now.gap <= 1
        let place = min((cut ? old.offset : now.offset) + shift, max(-now.top, now.length - now.room))
        old.offset += shift
        let clip = view.contentView
        moving = true
        // Only the origin: this is nobody's scroll.
        clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: max(-now.top, place)))
        view.reflectScrolledClipView(clip)
        moving = false
        return ChatScrollEnd(view)
    }

    // MARK: What moved

    /// Looks at where the column is now, and whose move brought it there from where it was last. The person moves it with
    /// the trackpad, a wheel, the scroll bar, the keys, or a selection dragged past the edge. The system moves it too.
    /// AppKit keeps it from standing past its end, as it gets shorter and as the bars under it go, and leaves it at its
    /// end with that. SwiftUI can move it in a layout, in one go with the column's new length (see `laying`).
    ///
    /// Everything that is told of the column looks first: another that hears of the scroll before this does, as SwiftUI
    /// may, can have made the column longer by then, and the first thing told here of the person's scroll is its length.
    private func see() {
        guard let view else { return }
        var old = last
        let place = ChatScrollEnd(view), now = follow(&old, place)
        last = now ?? place
        judge(old, last)
        // Told again, as the column may have been laid out in the middle of that.
        last = ChatScrollEnd(view)
        stand(moved: last.offset != old.offset && !opening, owed: now == nil)
    }
    private func judge(_ old: ChatScrollEnd, _ now: ChatScrollEnd) {
        // While a chat opens, this moves the column. The person's hand on it says so itself (see `scrolled`).
        if opening { return }
        // The room over the column is another one, and moved it.
        // Less than a point is nobody's: AppKit puts the column on whole pixels, and rows that came out shorter move it by parts of one.
        guard abs(now.offset - old.offset) >= 1, now.top == old.top, !bars || scrolling else { return }
        if let until = finding { finding = .now < until ? max(until, .now + .milliseconds(500)) : nil }
        if now.offset < old.offset, now.gap > 1 {
            // Up, and the end does not show. With a hand on the column, the first points are not yet away.
            if scrolling, now.reached { leaving = keeps } else if !scrolling, laying { doubted = keeps } else { place(false) }
        } else if now.offset > old.offset, now.reached, now.gap >= -1 || scrolling, finding == nil {
            // Down, near the end again: the column keeps to it.
            place(true)
        } else if now.offset > old.offset, scrolling || !laying {
            (placed, stays) = (true, false)
        }
    }

    /// Whether SwiftUI is laying the column out now, and has changed its length: a mark in the transaction of Core
    /// Animation's that is open then. SwiftUI opens one for a layout and closes it after, and the mark goes with it, so
    /// that a scroll right after a layout is the person's.
    private var laying: Bool {
        get { CATransaction.value(forKey: Self.mark) != nil }
        set { CATransaction.setValue(newValue ? true : nil, forKey: Self.mark) }
    }
    private static let mark = "chat.scroll.laying"

    /// A wheel or a gesture has moved the column.
    private func scrolled() {
        if doubted || opening || bars { place(false) }
        // Moved a little, within what is read: nothing takes the person away from there.
        (placed, stays) = (true, false)
        doubted = false
        finding = nil
        wanted = nil
        bars = false
    }

    /// The column was moved. It goes the rest of the way to its end once no hand is on it.
    private func moved() {
        guard !moving else { return }
        see()
        if !scrolling { settle() }
    }

    /// The column is longer or shorter, or what shows of it is. It goes to its end at once, as AppKit keeps it from
    /// standing past its end at once: no frame shows new words under the composer, or a chat that opens at its top.
    private func resized() {
        let now = view?.contentView.bounds.width ?? 0
        if now != width {
            if width > 0 { bar() }
            width = now
        }
        look()
        laying = true
        settle()
    }

    /// The person's scroll has ended: near the end the column keeps to it again, and goes the rest of the way.
    private func ended() {
        scrolling = false
        guard let view else { return }
        if ChatScrollEnd(view).reached { place(true) }
        settle()
    }
}

/// Where the column is scrolled to, as far as keeping it at its end needs: how long it is with the room under it, how
/// much of it shows, and how far its end is from the bottom of what shows.
struct ChatScrollEnd: Equatable {
    /// The column with what it is inset by at the bottom: it passes under the composer and the bars docked over it.
    var length: CGFloat
    /// What shows, the part under the composer and under the toolbar with it.
    var room: CGFloat
    var offset: CGFloat
    /// What it is inset by at the top, under the toolbar.
    var top: CGFloat = 0

    @MainActor init(_ scroll: NSScrollView) {
        let clip = scroll.contentView, insets = clip.contentInsets
        length = (scroll.documentView?.frame.height ?? 0) + insets.bottom
        room = clip.bounds.height
        offset = clip.bounds.minY
        top = insets.top
    }
    init(length: CGFloat, room: CGFloat, offset: CGFloat) {
        self.length = length
        self.room = room
        self.offset = offset
    }
    /// What of the column is under the bottom of what shows: less than nothing when it is scrolled past its end.
    var gap: CGFloat { length - (offset + room) }
    /// All of it shows at once.
    var short: Bool { length <= room - top }
    /// Its end shows, or nearly: close enough to keep to it.
    var reached: Bool { gap <= 24 || short }
    /// Its end is at the bottom of what shows, to the point.
    var exact: Bool { abs(gap) <= 1 || short }
}

/// Finds the scroll view under SwiftUI's, from inside what it scrolls, for `ChatScroll`.
struct ChatScrollWatch: NSViewRepresentable {
    let scroll: ChatScroll

    final class Finder: NSView {
        var scroll: ChatScroll?
        weak var found: NSScrollView?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, let view = enclosingScrollView else { return }
            found = view
            scroll?.watch(view)
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Finder {
        let finder = Finder()
        finder.scroll = scroll
        return finder
    }
    func updateNSView(_ finder: Finder, context: Context) {}
    static func dismantleNSView(_ finder: Finder, coordinator: ()) { finder.scroll?.stop(finder.found) }
}

extension EnvironmentValues {
    /// What keeps the column that a view stands in. Nil anywhere else.
    @Entry var chatScroll: ChatScroll?
}

extension Optional<ChatScroll> {
    /// See `ChatScroll.fold`. Outside a column nothing has to be let go of.
    @MainActor func fold(opens: Bool, _ change: () -> Void) {
        if let self { self.fold(opens: opens, change) } else { withAnimation(ChatMotion.snappy, change) }
    }
}
