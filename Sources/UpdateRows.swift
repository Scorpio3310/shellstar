import AppKit
import SwiftUI

/// A release's notes as rows that open: what is new, one row for each item, and one for all that was mended. Only notes that
/// have that shape have rows: a heading "New", a heading "Mended" or both, and bullets under them. Any others are shown as
/// the text they are (`ReleaseNotesView`).
struct ReleaseRows: Equatable {
    struct Row: Equatable, Identifiable {
        /// Its place among the rows.
        let id: Int
        /// The item's bold lead or its first sentence, on one row.
        let title: AttributedString
        /// What a click opens under it. Nothing where the row says all there is.
        var text: AttributedString?
        /// The items that the row stands for: all that was mended.
        var items: [AttributedString] = []
        /// An SF Symbol that this macOS has. Nil for a plain dot.
        var symbol: String?

        var opens: Bool { text != nil || !items.isEmpty }
    }
    let rows: [Row]
    /// What the notes say after the last item, such as that the rest is on the release's page.
    let foot: [AttributedString]

    /// Nil where the notes have another shape. What stands before the first heading, the release's picture, isn't shown.
    init?(_ notes: String, page: URL? = nil) {
        let blocks = ReleaseNotes.blocks(notes, page: page)
        guard let first = blocks.firstIndex(where: { if case .heading = $0 { true } else { false } }) else { return nil }
        var parts: [Part: [AttributedString]] = [:], part = Part.new, foot: [AttributedString] = []
        for block in blocks[first...] {
            switch block {
            case .heading(let text):
                // A heading twice, or any other one, and words between two parts are something else.
                guard let next = Part(rawValue: String(text.characters).lowercased()), parts[next] == nil, foot.isEmpty else { return nil }
                part = next
                parts[part] = []
            case .bullet(let text):
                guard foot.isEmpty else { return nil }
                parts[part]?.append(text)
            case .paragraph(let text):
                // A picture among the items isn't shown either.
                if text.runs.allSatisfy({ $0.imageURL != nil }) { continue }
                guard parts[part]?.isEmpty == false else { return nil }
                foot.append(text)
            case .numbered: return nil
            }
        }
        let symbols = Self.symbols(notes)
        var rows = (parts[.new] ?? []).enumerated().map { index, item in
            let (title, text) = Self.split(item)
            return Row(id: index, title: title, text: text, symbol: index < symbols.count ? symbols[index] : nil)
        }
        if let mended = parts[.mended], !mended.isEmpty {
            rows.append(Row(id: rows.count, title: AttributedString(mended.count == 1 ? "1 thing mended" : "\(mended.count) things mended"), items: mended, symbol: "checkmark"))
        }
        guard !rows.isEmpty else { return nil }
        (self.rows, self.foot) = (rows, foot)
    }
    private enum Part: String { case new, mended }

    /// The rows of the notes that were read last: the window is drawn again and again as a download goes on.
    @MainActor private static var last: (notes: String, page: URL?, rows: ReleaseRows?)?
    @MainActor static func shown(_ notes: String, page: URL? = nil) -> ReleaseRows? {
        if let last, last.notes == notes, last.page == page { return last.rows }
        let made = ReleaseRows(notes, page: page)
        last = (notes, page, made)
        return made
    }

    /// An item as its row's title and what opens under it. The title is its bold lead, without the comma or full stop it ends with;
    /// what comes after that begins anew. Where the sentence goes on through the lead, "**Undo** no longer writes …", the item opens
    /// whole. One without a bold lead has its first sentence as the title.
    static func split(_ item: AttributedString) -> (title: AttributedString, text: AttributedString?) {
        func strong(_ run: AttributedString.Runs.Run) -> Bool { run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
        var end = item.startIndex
        for run in item.runs { if strong(run) { end = run.range.upperBound } else { break } }
        let led = end > item.startIndex
        if !led {
            let words = String(item.characters)
            var length = words.count
            words.enumerateSubstrings(in: words.startIndex..., options: [.bySentences, .substringNotRequired]) { _, range, _, stop in
                length = words.distance(from: words.startIndex, to: range.upperBound)
                stop = true
            }
            end = item.index(item.startIndex, offsetByCharacters: length)
        }
        var title = AttributedString(item[..<end]), rest = AttributedString(item[end...])
        let stops: Set<Character> = [".", ",", ":", ";"], blank = { (one: Character) in one.isWhitespace }
        func trim(_ holds: (Character) -> Bool) { while let last = title.characters.last, holds(last) { title.characters.removeLast() } }
        trim(blank)
        var ended = !led || title.characters.last.map { stops.contains($0) || $0 == "!" || $0 == "?" } ?? false
        trim { stops.contains($0) || blank($0) }
        while let next = rest.characters.first, blank(next) || led && stops.contains(next) {
            ended = ended || !blank(next)
            rest.characters.removeFirst()
        }
        // A row is a button: a link in it couldn't be clicked, and all of it in bold would say nothing.
        for run in title.runs {
            title[run.range].link = nil
            if var intent = run.inlinePresentationIntent {
                intent.remove(.stronglyEmphasized)
                title[run.range].inlinePresentationIntent = intent.isEmpty ? nil : intent
            }
        }
        guard !rest.characters.isEmpty else { return (title, nil) }
        guard ended else { return (title, item) }
        // A name written small or a command keeps its letters.
        if let run = rest.runs.first, run.inlinePresentationIntent?.contains(.code) != true, let next = rest.characters.first, next.isLowercase {
            let second = rest.characters.index(after: rest.startIndex)
            rest.characters.replaceSubrange(rest.startIndex ..< second, with: String(next).uppercased())
        }
        return (title, rest)
    }

    /// The rows' icons. GitHub shows nothing of them, nor does an older Shellstar: they are after the `#` of the picture's address,
    /// as SF Symbols' names in the order of the items under "New": `…/1.0.4.png#list.bullet,clock,terminal`. Nil in the place of
    /// one that this macOS doesn't have.
    static func symbols(_ notes: String) -> [String?] {
        let head = ReleaseNotes.pictures(String(notes.prefix(ReleaseNotes.most))).split(separator: "\n", omittingEmptySubsequences: false).prefix { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }.joined(separator: "\n")
        guard let picture = head.firstMatch(of: /!\[[^\]]*\]\(\s*<?[^)\s>#]*#([^)\s>"]+)/) else { return [] }
        return picture.1.split(separator: ",", omittingEmptySubsequences: false).prefix(100).map { part in
            let name = part.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.count < 80, name.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == ".") }) else { return nil }
            return NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil ? nil : name
        }
    }
}

/// The rows, as many as fit, and the others by scrolling. Nothing opens by itself.
struct ReleaseRowsView: View {
    let notes: ReleaseRows
    /// The most room for them, so that the buttons under them stay in view.
    var most: CGFloat
    /// Whether one of them has the keyboard's ring.
    @Binding var ringed: Bool
    @State private var open: Set<Int> = []
    @FocusState private var ring: Int?
    /// Room at both sides for the ring, which goes around what is in line with the text over the rows.
    static let room: CGFloat = 10
    @State private var more = [false, false]
    /// The row that was just opened, until its new height is known.
    @State private var opened: Int?
    private static let space = "releaseRows"
    private static var line: some View { Rectangle().fill(ChatColumn.line).frame(height: 0.5).allowsHitTesting(false).accessibilityHidden(true) }

    /// For a picture of the window with some rows open.
    init(notes: ReleaseRows, most: CGFloat, ringed: Binding<Bool> = .constant(false), open: Set<Int> = []) {
        (self.notes, self.most) = (notes, most)
        _ringed = ringed
        _open = State(initialValue: open)
    }

    var body: some View {
        ScrollViewReader { reader in
            rows(reader)
        }
    }

    /// Where a row that was opened goes when it reaches under the edge: up until all of it is in view, or, with more than there
    /// is room for, to the top, so that it begins with its own words.
    static func goal(_ row: CGRect, most: CGFloat) -> UnitPoint? { row.maxY <= most ? nil : row.height > most ? .top : .bottom }

    private func rows(_ reader: ScrollViewProxy) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(notes.rows) { row in
                    // The lines take no room, so that the window is a whole number of points high and nothing moves by half a one.
                    ReleaseRowView(row: row, open: open.contains(row.id), ringed: ring == row.id) {
                        if open.remove(row.id) == nil { open.insert(row.id); opened = row.id }
                    }
                        .id(row.id)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { place in
                            guard opened == row.id else { return }
                            opened = nil
                            // Once the rows have the room that they grow to.
                            if let goal = Self.goal(place, most: most) { Task { reader.scrollTo(row.id, anchor: goal) } }
                        }
                        .focused($ring, equals: row.id)
                        .overlay(alignment: .top) { if row.id > 0 { Self.line } }
                }
                ForEach(Array(notes.foot.enumerated()), id: \.offset) { _, text in
                    Text(text).foregroundStyle(ChatInk.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Self.room)
        }
        .coordinateSpace(.named(Self.space))
        .scrollBounceBehavior(.basedOnSize)
        // Where there is more above or below, a line says so.
        .onScrollGeometryChange(for: [Bool].self) { room in
            [room.contentOffset.y > 0.5, room.contentOffset.y + room.containerSize.height < room.contentSize.height - 0.5]
        } action: { more = $1 }
        .overlay(alignment: .top) { if more[0] { Self.line.padding(.horizontal, Self.room) } }
        .overlay(alignment: .bottom) { if more[1] { Self.line.padding(.horizontal, Self.room) } }
        // As tall as what is open, up to the most.
        .frame(maxHeight: most)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, -Self.room)
        .onChange(of: ring) { ringed = $1 != nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Release Notes")
    }
}

/// The keyboard's ring around a row, a little wider than it and less high. The system's goes around the outside, and the rows'
/// edges cut it off above the first one and under the last.
struct RowRing: View {
    static let line: CGFloat = 3, wider: CGFloat = 7, lower: CGFloat = 2.5
    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous).inset(by: Self.line / 2).stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: Self.line)
            .padding(.horizontal, -Self.wider).padding(.vertical, Self.lower)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct ReleaseRowView: View {
    let row: ReleaseRows.Row
    let open: Bool
    var ringed = false
    let toggle: () -> Void
    @State private var over = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if row.opens {
                Button(action: toggle) { line }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .overlay { if ringed { RowRing() } }
                    // As Space does. Without it Return would be the blue button's.
                    .onKeyPress(.return) { toggle(); return .handled }
                    .onHover { over = $0 }
                    .accessibilityValue(open ? "Expanded" : "Collapsed")
                    .accessibilityHint(open ? "Hides more about it" : "Shows more about it")
            } else {
                line.accessibilityElement(children: .combine)
            }
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    if let text = row.text { Text(text) }
                    ForEach(Array(row.items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("•").foregroundStyle(.tertiary).accessibilityHidden(true)
                            Text(item)
                        }
                    }
                }
                .foregroundStyle(ChatInk.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, Self.indent).padding(.trailing, 24).padding(.top, 1).padding(.bottom, 12)
            }
        }
    }
    /// Where the words begin: after the icon and its gap.
    private static let icon: CGFloat = 18, gap: CGFloat = 9
    private static var indent: CGFloat { icon + gap }

    private var line: some View {
        HStack(spacing: Self.gap) {
            Group {
                if let symbol = row.symbol { Image(systemName: symbol).font(.system(size: 13)) } else { Circle().frame(width: 4, height: 4) }
            }
            .foregroundStyle(ChatInk.secondary)
            .frame(width: Self.icon)
            .accessibilityHidden(true)
            Text(row.title).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if row.opens {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(over ? AnyShapeStyle(ChatInk.secondary) : AnyShapeStyle(.tertiary))
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 7)
        .frame(minHeight: 32)
        .contentShape(Rectangle())
    }
}
