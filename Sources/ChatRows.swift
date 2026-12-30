import SwiftUI
import Synchronization
import os

// The rows of the reading column: how tall each is, and which of them are built.
//
// SwiftUI's `LazyVStack` can't be trusted with them. On macOS 26 it guesses the length of what is out of view anew from the
// rows it has at hand, and at some places two guesses call each other up: with every row quiet the column's length went
// 1939, 1960, 1939 … inside one update, and the app hung for good. So the column has a layout of its own. It never forgets
// a height it has measured and never guesses one twice, and what it is long is the sum of what it knows. A row that comes
// into view can change that once, by its own measurement; one that goes out of view changes nothing.

/// How tall the rows are. It is asked in the middle of a layout, which SwiftUI may do off the main thread, so what it knows
/// is behind a lock.
final class ChatRowHeights: Sendable {
    fileprivate struct Known {
        var ids: [String] = []
        var places: [String: Int] = [:]
        /// What each row measured last, or the one guess at it. Kept for rows that are folded away too.
        var heights: [String: CGFloat] = [:]
        var measured: Set<String> = []
        /// The guesses of a list that says each time how tall a row should be (see `LongRows`).
        var guesses: [String: CGFloat] = [:]
        /// Where each row begins, and after the last one the length of all. Right up to `sound`.
        var tops: [CGFloat] = [0]
        var sound = 0
        /// How tall the whole column came out in the last layout: with an animation it takes a while to be so.
        var column: CGFloat = 0
        /// The width the rows were last measured at.
        var width: CGFloat = ChatColumn.width
        #if TESTING
        var again: [String] = []
        #endif
        /// Something changed that has not been told yet.
        var telling = false
        /// How often the rows were laid out in this turn of the run loop, and whether that was too often (see `most`).
        var passes = 0
        var stopped = false

        mutating func add() {
            guard sound < ids.count else { return }
            for place in sound ..< ids.count { tops[place + 1] = tops[place] + (heights[ids[place]] ?? 0) }
            sound = ids.count
        }
    }
    private let known = Mutex(Known())
    /// Told on the main queue, once the layout is over, when a height or the list has changed.
    private let changed: @Sendable () -> Void

    init(changed: @escaping @Sendable () -> Void) { self.changed = changed }

    fileprivate func with<Value>(_ work: (inout Known) -> Value) -> Value where Value: Sendable {
        known.withLock { known in
            known.add()
            return work(&known)
        }
    }

    // MARK: What a layout asks

    /// More layouts than this in one turn of the run loop are one that goes round: the rows then keep the heights they
    /// have until something else changes, and the app goes on.
    static let most = 400

    /// Before a layout: whether the rows may be measured in it.
    func begin(_ width: CGFloat) -> Bool {
        let (first, stops) = known.withLock { known -> (Bool, Bool) in
            if known.width != width { (known.width, known.stopped) = (width, false) }
            known.passes += 1
            guard known.passes > Self.most, !known.stopped else { return (known.passes == 1, false) }
            known.stopped = true
            return (false, true)
        }
        if first { DispatchQueue.main.async { self.known.withLock { $0.passes = 0 } } }
        if stops { Self.log.error("The chat's rows were laid out more than \(Self.most) times at once; they keep the heights they have") }
        return !known.withLock { $0.stopped }
    }
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Shellstar", category: "chat")

    /// A built row has been measured.
    func measured(_ id: String, _ height: CGFloat) {
        let tells = known.withLock { known -> Bool in
            let new = known.measured.insert(id).inserted
            guard known.heights[id] != height else { return false }
            #if TESTING
            if !new { known.again.append("\(id) \(known.heights[id] ?? 0) to \(height) at \(known.width)") }
            #else
            _ = new
            #endif
            known.heights[id] = height
            if let place = known.places[id] { known.sound = min(known.sound, place) }
            defer { known.telling = true }
            return !known.telling
        }
        if tells { tell() }
    }
    private func tell() {
        DispatchQueue.main.async {
            self.known.withLock { $0.telling = false }
            self.changed()
        }
    }

    var length: CGFloat { with { $0.tops[$0.ids.count] } }
    fileprivate func top(at place: Int) -> CGFloat { with { $0.tops[min(place, $0.ids.count)] } }

    /// What a row measured is what it measures under its other name.
    fileprivate func follow(_ row: String, as id: String) {
        known.withLock { known in
            guard let height = known.heights[row] else { return }
            known.heights[id] = height
            if known.measured.contains(row) { known.measured.insert(id) } else { known.measured.remove(id) }
            // A program that started again may give an id that another row had until now.
            if let place = known.places[id] { known.sound = min(known.sound, place) }
        }
    }

    // MARK: What the column asks

    /// Where a row begins, from the first row's top.
    func top(_ id: String) -> CGFloat? { with { known in known.places[id].map { known.tops[$0] } } }
    func height(_ id: String) -> CGFloat? { with { known in known.places[id].flatMap { _ in known.heights[id] } } }
    func measured(_ id: String) -> Bool { with { $0.measured.contains(id) } }
    var width: CGFloat { with { $0.width } }
    var column: CGFloat {
        get { with { $0.column } }
        set { with { $0.column = newValue } }
    }
    #if TESTING
    /// All that is known, for a check to say which row it was, and each row that came out other than it had been measured.
    var all: [String: CGFloat] { with { $0.heights } }
    var again: [String] {
        get { with { $0.again } }
        set { with { $0.again = newValue } }
    }
    #endif
    /// Whether the net has caught a layout that went round.
    var stopped: Bool { with { $0.stopped } }

    /// The column's rows are these now. A row that was never there gets its one guess. Says which ids took another's place:
    /// a harness that starts again may give its turns new ids, and the rows are the same ones all the same.
    fileprivate func take(_ ids: [String], guess: (Int) -> CGFloat) -> [String: String]? {
        guard with({ $0.ids != ids }) else { return nil }
        return known.withLock { known in
            var places: [String: Int] = [:]
            places.reserveCapacity(ids.count)
            for (place, id) in ids.enumerated() where places[id] == nil { places[id] = place }
            var renamed: [String: String] = [:]
            for (place, id) in ids.enumerated() where known.heights[id] == nil {
                if known.ids.count == ids.count, case let old = known.ids[place], places[old] == nil, let height = known.heights[old] {
                    known.heights[id] = height
                    renamed[old] = id
                } else {
                    known.heights[id] = guess(place)
                }
            }
            known.ids = ids
            known.places = places
            known.tops = Array(repeating: 0, count: ids.count + 1)
            known.sound = 0
            known.stopped = false
            return renamed
        }
    }
    /// A row whose guess is another than before has changed, as one that was folded: what it measured then is not true any
    /// more, also where it is not built. Says whether there was one.
    fileprivate func guess(_ ids: [String], _ guesses: [CGFloat]) -> Bool {
        known.withLock { known in
            var changed = false
            for (place, id) in ids.enumerated() where known.guesses.updateValue(guesses[place], forKey: id).map({ $0 != guesses[place] }) == true {
                known.heights[id] = guesses[place]
                known.measured.remove(id)
                known.sound = min(known.sound, known.places[id] ?? 0)
                known.stopped = false
                changed = true
            }
            return changed
        }
    }
    /// Rows of other measures take so many times the room they had, until they are built and measured again.
    fileprivate func grow(_ rows: [(id: String, share: CGFloat)]) {
        known.withLock { known in
            for (id, share) in rows {
                guard let height = known.heights[id], let place = known.places[id] else { continue }
                known.heights[id] = (height * share).rounded()
                known.measured.remove(id)
                known.sound = min(known.sound, place)
            }
            known.stopped = false
        }
    }
    /// Something moved the column: what was stopped may be laid out again.
    fileprivate func go() { known.withLock { $0.stopped = false } }

    /// The rows that stand between two places, from the first row's top. At least one, where there is one.
    fileprivate func places(from top: CGFloat, to bottom: CGFloat) -> Range<Int> {
        with { known in
            guard !known.ids.isEmpty else { return 0 ..< 0 }
            func place(at y: CGFloat) -> Int {
                var (low, high) = (0, known.ids.count - 1)
                while low < high {
                    let middle = (low + high + 1) / 2
                    if known.tops[middle] <= y { low = middle } else { high = middle - 1 }
                }
                return low
            }
            let first = place(at: top)
            return first ..< max(first, place(at: bottom)) + 1
        }
    }
}

/// The rows of one conversation: their heights, which of them are built, and the one that holds the column in its place.
/// The conversation keeps it, so a chat that is come back to knows its rows.
@MainActor @Observable final class ChatRowTable {
    @ObservationIgnored private(set) lazy var heights = ChatRowHeights { [weak self] in
        MainActor.assumeIsolated { self?.changed() }
    }
    /// What is told when a height or the list has changed, a turn of the run loop after the layout that found it out.
    @ObservationIgnored private var told: () -> Void = {}

    /// Other rows are to be built: all that the column looks at of this.
    private(set) var choice = 0
    @ObservationIgnored private(set) var built = 0 ..< 0
    /// Rows that are built wherever the column stands: a card that waits for an answer has a half-written one in it.
    @ObservationIgnored private var waiting: [Int] = []

    /// What shows of the rows, from the first one's top, once it is known. Until then it is their end, or their start.
    @ObservationIgnored private var shows: (top: CGFloat, room: CGFloat)?
    @ObservationIgnored private var ended: Bool
    /// The row that keeps its place in the view, and where it began when the column was last put right by it.
    @ObservationIgnored private(set) var anchor: (id: String, top: CGFloat, height: CGFloat)?
    /// What of the anchor stands in its place: its top, or about where in it find's match is, from 0 to 1.
    @ObservationIgnored private var part: CGFloat = 0
    /// How the words were set as the rows were last asked for.
    @ObservationIgnored private var type: ChatType?

    init(ended: Bool = true) { self.ended = ended }

    // MARK: Rows that keep their place under another name

    /// The row that an item stands in, where that isn't its own: a message has one from the moment it is sent, before its harness has given
    /// it an id (ChatWay.swift).
    @ObservationIgnored private var names: [String: String] = [:]
    @ObservationIgnored private var made = 0
    func row(of id: String) -> String { names[id] ?? id }
    func next() -> String { made += 1; return "sent-\(made)" }
    /// What stood in `row` is called `id` from now on. It is the same row to SwiftUI, as tall as it was, and the column doesn't move for it.
    func follow(_ row: String, as id: String) {
        names[id] = row
        heights.follow(row, as: id)
        if let anchor, anchor.id == row { self.anchor = (id, anchor.top, anchor.height) }
    }

    private func changed() { told() }
    /// The rows are in another scroll view now, and stand at their end until it says otherwise.
    func begin(_ told: @escaping () -> Void) {
        self.told = told
        (shows, ended, anchor) = (nil, true, nil)
    }

    // MARK: What the column draws

    /// Of `placed`, the rows to build now, each with its place.
    func rows(of placed: [ChatBlock.Placed], type: ChatType) -> [Row] {
        let width = heights.width
        // Another size makes every row another height, and so does a theme with a room of its own. In a long one it isn't its top that is read, but what stands at the view's. The
        // ready styles are as tall as each other but for a line that breaks elsewhere, and a reply that is still written grows meanwhile: a part of it would be further down each time.
        if let old = self.type, old.words != type.words || !old.theme.stands(as: type.theme), part == 0, let anchor, let shows, anchor.height > 0 { part = min(max((shows.top - anchor.top) / anchor.height, 0), 1) }
        if let old = self.type, !old.theme.stands(as: type.theme) {
            // What isn't built has the height it had with the other theme. It would be found out row by row, and the column jump with each.
            let rows = placed.indices.filter { !built.contains($0) }.compactMap { at -> (id: String, share: CGFloat)? in
                let was = ChatRowGuess.height(placed[at], width: width, type: old), now = ChatRowGuess.height(placed[at], width: width, type: type)
                return was > 0 && was != now ? (placed[at].id, now / was) : nil
            }
            if !rows.isEmpty {
                heights.grow(rows)
                choose()
                DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.changed() } }
            }
        }
        self.type = type
        waiting = placed.indices.filter { placed[$0].block.waits }
        return places(of: placed.map(\.id)) { ChatRowGuess.height(placed[$0], width: width, type: type) }.map { Row(place: $0, entry: placed[$0], id: row(of: placed[$0].id)) }
    }
    struct Row: Identifiable {
        let place: Int
        let entry: ChatBlock.Placed
        let id: String
    }
    /// The places of the rows to build now. `guess` is asked once for each row that has not been there before.
    func places(of ids: [String], guess: (Int) -> CGFloat) -> [Int] {
        _ = choice
        // The row that keeps its place has gone, folded away: the next one that is still there does, from where it was.
        if let anchor, !ids.isEmpty {
            let kept = Set(ids)
            if !kept.contains(anchor.id) {
                let (old, tops) = heights.with { ($0.ids, $0.tops) }, owed = shift, from = old.firstIndex(of: anchor.id) ?? 0
                if let next = old[from...].firstIndex(where: kept.contains) ?? old[..<from].lastIndex(where: kept.contains) {
                    self.anchor = (old[next], tops[next] - owed, heights.height(old[next]) ?? 0)
                    part = 0
                }
            }
        }
        if let renamed = heights.take(ids, guess: guess) {
            if let anchor, let id = renamed[anchor.id] { self.anchor = (id, anchor.top, anchor.height) }
            choose()
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.changed() } }
        }
        return ids.indices.filter { built.contains($0) || waiting.contains($0) }
    }

    /// The same for a list that says at each change how tall every row should be.
    func places(of ids: [String], guesses: [CGFloat]) -> [Int] {
        // Before the rows are drawn: where some were folded, others are in view with them, and not one look later.
        if heights.guess(ids, guesses) { choose() }
        return places(of: ids) { guesses[$0] }
    }

    /// The rows from a screen over what shows to a screen under it.
    private func choose() {
        let room = shows?.room ?? 1_000, length = heights.length
        let top = ended ? length - room : shows.map { $0.top + shift } ?? 0
        built = heights.places(from: top - room, to: top + room * 2)
    }

    /// Where the column stands: at its end, or this far below the top of a row.
    enum Place: Equatable { case end, row(String, by: CGFloat) }
    var place: Place? {
        if ended { return .end }
        guard let anchor, let shows, let top = heights.top(anchor.id) else { return nil }
        return .row(anchor.id, by: shows.top - top)
    }

    // MARK: What the column's scroll says

    /// How far the row that holds its place has been moved by what is above it, since the column was last put right.
    var shift: CGFloat {
        guard let anchor, let top = heights.top(anchor.id) else { return 0 }
        return top - anchor.top + part * ((heights.height(anchor.id) ?? anchor.height) - anchor.height)
    }

    /// The column shows this much of the rows now, from `top` on. `moved`: the person moved it, and the row that keeps its
    /// place is the first they see that is known for what it is; else it is the one it was. Builds other rows once less
    /// than half a screen is left on a side. `owed`: the column has not gone with the rows yet, and will.
    func stand(top: CGFloat, room: CGFloat, over: CGFloat, ended: Bool, moved: Bool, owed: Bool = false) {
        shows = (top, room)
        self.ended = ended
        if owed {
            // The row that keeps its place stays the one it was, from where it was.
        } else if moved || anchor.flatMap({ heights.top($0.id) }) == nil {
            let seen = heights.places(from: top + over, to: top + room)
            part = 0
            anchor = heights.with { known in
                (seen.first { known.measured.contains(known.ids[$0]) } ?? seen.first).map { (known.ids[$0], known.tops[$0], known.heights[known.ids[$0]] ?? 0) }
            }
        } else if let anchor {
            self.anchor = (anchor.id, heights.top(anchor.id) ?? anchor.top, heights.height(anchor.id) ?? anchor.height)
        }
        if moved { heights.go() }
        // Last: SwiftUI may lay the column out in the middle of this.
        cover(top: top, room: room)
    }
    /// This row keeps its place from now on, by its top or by a part of it further down.
    func hold(_ id: String, part: CGFloat = 0) {
        guard let top = heights.top(id) else { return }
        self.part = part
        anchor = (id, top, heights.height(id) ?? 0)
    }

    private func cover(top: CGFloat, room: CGFloat) {
        guard room > 0 else { return }
        let needed = heights.places(from: top - room / 2, to: top + room * 1.5)
        guard needed.lowerBound < built.lowerBound || needed.upperBound > built.upperBound else { return }
        built = heights.places(from: top - room, to: top + room * 2)
        choice += 1
    }
}

extension ChatBlock {
    /// It waits for the person's answer.
    var waits: Bool {
        switch self {
        case .approval(_, let approval): approval.pending
        case .question(_, let question): question.pending
        default: false
        }
    }
}

/// The one guess at a row that has not been measured: near enough that the scroll bar's knob says how long the chat is.
/// Nothing is placed by it that shows, as a row is measured a screen before it comes into view.
enum ChatRowGuess {
    static func height(_ row: ChatBlock.Placed, width: CGFloat, type: ChatType) -> CGFloat { row.above + own(row.block, width: width, type: type) }

    private static func own(_ block: ChatBlock, width: CGFloat, type: ChatType) -> CGFloat {
        switch block {
        case .user(_, let message): lines(message.text, width: width * 0.8 - 24, size: type.words) + 16 + (message.attachments.isEmpty ? 0 : 60)
        case .text(_, let text): said(text.text, width: width, type)
        case .footer: 22
        case .thinking, .work, .notice, .compaction, .check: 24
        case .tools(let items): CGFloat(ChatRuns.rows(items, ChatRuns.Look()).count) * 26
        case .changes(_, let files): 48 + CGFloat(min(files.count, 6)) * 20
        case .plan(_, let steps): 48 + CGFloat(steps.count) * 22
        case .proposal(_, let plan, _): said(plan, width: width - 24, type) + 60
        case .planned(_, let text): said(text.text, width: width - 24, type) + 40
        case .approval, .question, .problem: 120
        }
    }
    /// The model's words, in their own measures.
    private static func said(_ text: String, width: CGFloat, _ type: ChatType) -> CGFloat {
        lines(text, width: width, size: type.said, line: type.theme.measure.line / ChatMeasure.size, between: type.theme.measure.paragraph / ChatMeasure.size)
    }
    /// A letter of the system's font is about half as wide as it is tall. An empty line parts two paragraphs.
    private static func lines(_ text: String, width: CGFloat, size: CGFloat, line: CGFloat = ChatType.leading, between: CGFloat = 0.7) -> CGFloat {
        let room = max(10, Int(width / (size * 0.5)))
        var (all, empty, own) = (0, 0, 0)
        func end() { if own == 0 { empty += 1 } else { all += (own + room - 1) / room }; own = 0 }
        for letter in text.utf8 {
            if letter == 10 { end() } else if letter & 0xC0 != 0x80 { own += 1 }
        }
        end()
        return CGFloat(max(1, all)) * size * line + CGFloat(empty) * size * between
    }
}

/// Where a row stands among all of the column's.
struct ChatRowPlace: LayoutValueKey, Equatable {
    static let defaultValue: ChatRowPlace? = nil
    var id: String
    var place: Int
}

/// Puts the rows that are built where they stand among all of them, and is as tall as all of them.
struct ChatRows: Layout {
    let heights: ChatRowHeights

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let width = proposal.width, width.isFinite, width > 1 else { return CGSize(width: heights.width, height: heights.length) }
        measure(subviews, width: width)
        return CGSize(width: width, height: heights.length)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if bounds.width != heights.width { measure(subviews, width: bounds.width) }
        for row in subviews {
            guard let place = row[ChatRowPlace.self]?.place else { continue }
            row.place(at: CGPoint(x: bounds.minX, y: bounds.minY + heights.top(at: place)), anchor: .topLeading,
                      proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func measure(_ subviews: Subviews, width: CGFloat) {
        guard heights.begin(width) else { return }
        for row in subviews {
            guard let id = row[ChatRowPlace.self]?.id else { continue }
            heights.measured(id, row.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
        }
    }

    // The rows have nothing to line up with outside the column.
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
}

/// Many rows of different heights in a scroll view, as the files of a review: `LazyVStack` for them, which can hang the app.
/// Only the rows near what shows are built, and each is measured once. A list outside of a scroll view is built whole.
struct LongRows<Item, Row: View>: View {
    let items: [Item]
    let id: (Item) -> String
    /// About how tall a row is, before it is known, and another number once the row has changed: a file that was folded.
    let guess: (Item) -> CGFloat
    @ViewBuilder let row: (Item) -> Row
    @State private var table = ChatRowTable(ended: false)
    @State private var scrolls = true

    private struct Built: Identifiable { let place: Int; let id: String }
    private struct Stand: Equatable { let shown: CGRect?; let length: CGFloat }

    var body: some View {
        let ids = items.map(id), places = table.places(of: ids, guesses: items.map(guess))
        ChatRows(heights: table.heights) {
            ForEach((scrolls ? places : Array(ids.indices)).map { Built(place: $0, id: ids[$0]) }) { built in
                row(items[built.place]).layoutValue(key: ChatRowPlace.self, value: ChatRowPlace(id: built.id, place: built.place))
            }
        }
        // Its length too: where a row gets shorter, others come into view with nothing scrolled.
        .onGeometryChange(for: Stand.self) { Stand(shown: $0.bounds(of: .scrollView(axis: .vertical)), length: $0.size.height) } action: { now in
            scrolls = now.shown != nil
            if let shown = now.shown { table.stand(top: shown.minY, room: shown.height, over: 0, ended: false, moved: true) }
        }
    }
}

/// The column in the middle of its scroll view, with the room around it.
///
/// SwiftUI also asks how wide all of this would like to be, or could be. `.frame(maxWidth:)` puts that question to the rows as
/// one at the column's full width, and in a narrower window a long message then was 339 points tall and 439 by turns. Only
/// the width that there is measures the rows.
private struct ChatColumnFrame: Layout {
    let heights: ChatRowHeights
    /// The room under the last row.
    let under: CGFloat
    /// How wide it is at most.
    let most: CGFloat

    private func inner(_ width: CGFloat) -> ProposedViewSize { ProposedViewSize(width: max(1, min(width - 2 * ChatColumn.margin, most)), height: nil) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let width = proposal.width, width.isFinite, width > 1 else {
            return CGSize(width: most + 2 * ChatColumn.margin, height: heights.length + ChatColumn.over + under)
        }
        let height = subviews.reduce(0) { max($0, $1.sizeThatFits(inner(width)).height) } + ChatColumn.over + under
        heights.column = height
        return CGSize(width: width, height: height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let own = inner(bounds.width)
        for column in subviews { column.place(at: CGPoint(x: bounds.minX + (bounds.width - own.width!) / 2, y: bounds.minY + ChatColumn.over), anchor: .topLeading, proposal: own) }
    }
}

extension View {
    /// As the reading column stands in its scroll view.
    func chatColumn(_ heights: ChatRowHeights, under: CGFloat, most: CGFloat) -> some View {
        ChatColumnFrame(heights: heights, under: under, most: most) { frame(maxWidth: .infinity, alignment: .leading) }
    }
}
