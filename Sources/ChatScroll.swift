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
@MainActor @Observable final class ChatScroll {
    /// The column keeps to its end. While it does not, the button to the latest shows.
    private(set) var pinned = true
    /// The same, for what is decided here. SwiftUI lays the column out in the middle of a change of `pinned`, before the
    /// new value is there to read, and what it tells of the column then must not be judged by the old one.
    @ObservationIgnored private var keeps = true

    @ObservationIgnored private weak var view: NSScrollView?
    @ObservationIgnored private var watches: [any NSObjectProtocol] = []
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
    /// The column has just been opened at the start of a turn, which it keeps at its top while it is laid out, and where
    /// that is once it has come into the column (see `open`).
    @ObservationIgnored private var opening = false
    @ObservationIgnored private weak var head: NSView?
    /// The column was moved up while it was laid out: by SwiftUI, unless a wheel says that it was the person's.
    @ObservationIgnored private var doubted = false

    /// Begins to follow the scroll view, which is at its end or on its way there.
    func watch(_ scroll: NSScrollView) {
        guard scroll !== view else { return settle() }
        stop(view)
        view = scroll
        last = ChatScrollEnd(scroll)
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
        settle()
    }
    /// The scroll view has gone, unless another took its place already.
    func stop(_ scroll: NSScrollView?) {
        guard scroll === view else { return }
        for watch in watches { NotificationCenter.default.removeObserver(watch) }
        watches = []
        view = nil
        scrolling = false
        leaving = false
    }
    private func on(_ name: Notification.Name, _ object: NSObject?, _ work: @escaping @MainActor (ChatScroll) -> Void) {
        guard let object else { return }
        watches.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { if let self { work(self) } }
        })
    }

    // MARK: To the end, and away from it

    /// Away from the end, for something that is not the person's scroll, as a part of the column that is opened.
    func letGo() { keep(false) }
    /// To the end, and keeping to it from then on: the button to the latest, a message sent, turns that were read.
    func toEnd() {
        finding = nil
        keep(true)
        settle()
    }
    /// Find takes the column to a match: it lets go of its end, and where the match is says nothing of the person.
    func find() {
        finding = .now + .seconds(1)
        letGo()
    }

    /// Find's move is not over, and the person has not scrolled since.
    var finds: Bool { finding.map { .now < $0 } ?? false }

    private func keep(_ now: Bool) {
        leaving = false
        opening = false
        set(now)
    }
    private func set(_ now: Bool) {
        keeps = now
        if pinned != now { pinned = now }
    }

    /// A chat opens at the start of its last turn: what was asked at the top, and the answer from its first word. A turn
    /// that shows whole is at the column's end, which the column then keeps to. SwiftUI goes to the block, which a lazy
    /// column makes only then; from when it is there (`starts`) its place is kept here for as long as the column is laid
    /// out, as its length is a guess at first. After that nothing holds it: an open chat never moves by itself.
    func open() {
        finding = nil
        keep(false)
        opening = true
        head = nil
        opens += 1
        let count = opens
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            MainActor.assumeIsolated { if let self, count == self.opens { self.opened() } }
        }
    }
    @ObservationIgnored private var opens = 0
    static let patience: TimeInterval = 0.6
    /// How far under the toolbar the turn begins.
    static let over: CGFloat = 16

    /// The block that the turn begins with is in the column.
    func starts(at block: NSView) {
        guard opening else { return }
        head = block
        settle()
    }
    private func opened() {
        guard opening else { return }
        opening = false
        head = nil
        settle()
    }
    /// To the turn's start, or to the column's end where that is nearer.
    private func begin() {
        guard let view, let head, let column = view.documentView, head.isDescendant(of: column) else { return }
        let now = last, end = max(-now.top, now.length - now.room)
        let place = max(-now.top, head.convert(head.bounds, to: column).minY - now.top - Self.over)
        set(place >= end - 1)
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
        let now = last
        if leaving {
            // More came in under someone who had begun to scroll up: they are away from the end now.
            guard !now.reached else { return }
            keep(false)
        }
        // All of it shows: that is its end, and there is nothing for the button to go to.
        if now.short, !keeps { keep(true) }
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
    }

    // MARK: What moved

    /// Looks at where the column is now, and whose move brought it there from where it was last. The person moves it with
    /// the trackpad, a wheel, the scroll bar, the keys, or a selection dragged past the edge. The system moves it too.
    /// AppKit keeps it from standing past its end, as it gets shorter and as the bars under it go, and leaves it at its
    /// end with that. SwiftUI moves it by what the rows above came out taller or shorter, as in a window of another
    /// width: always in one go with the column's new length (see `laying`).
    ///
    /// Everything that is told of the column looks first: another that hears of the scroll before this does, as SwiftUI
    /// may, can have made the column longer by then, and the first thing told here of the person's scroll is its length.
    private func see() {
        guard let view else { return }
        let old = last, now = ChatScrollEnd(view)
        last = now
        // While a chat opens, SwiftUI moves the column. The person's hand on it says so itself (see `scrolled`).
        if opening { return }
        guard now.offset != old.offset else { return }
        if let until = finding { finding = .now < until ? max(until, .now + .milliseconds(500)) : nil }
        if now.offset < old.offset, now.gap > 1 {
            // Up, and the end does not show. With a hand on the column, the first points are not yet away.
            if scrolling, now.reached { leaving = keeps } else if !scrolling, laying { doubted = keeps } else { keep(false) }
        } else if now.offset > old.offset, now.reached, now.gap >= -1 || scrolling, finding == nil {
            // Down, near the end again: the column keeps to it.
            keep(true)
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
        if doubted || opening { keep(false) }
        doubted = false
        finding = nil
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
        look()
        laying = true
        settle()
    }

    /// The person's scroll has ended: near the end the column keeps to it again, and goes the rest of the way.
    private func ended() {
        scrolling = false
        guard let view else { return }
        if ChatScrollEnd(view).reached { keep(true) }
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

/// Stands in the block that the column opens at, for `ChatScroll.open`.
struct ChatScrollStart: NSViewRepresentable {
    let scroll: ChatScroll

    final class Mark: NSView {
        var scroll: ChatScroll?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { scroll?.starts(at: self) }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Mark {
        let mark = Mark()
        mark.scroll = scroll
        return mark
    }
    func updateNSView(_ mark: Mark, context: Context) {}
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
