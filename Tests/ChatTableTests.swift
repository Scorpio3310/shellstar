import SwiftUI
import AppKit

// Markdown tables in the Chat view: how wide their columns are, also while they are written, what is selected, copied and found in
// them, and what VoiceOver hears. SHELLSTAR_TEST_ONLY=chattables runs these alone; ChatTablesRenderTests.swift draws them.
extension Tests {
    @MainActor static func chatTables() async throws {
        chatTableColumns()
        chatTableWords()
        chatTableRows()
        chatTableWritten()
        chatTableCopied()
        chatTableWide()
        chatTableAtItsEnd()
        chatTableButton()
        chatTableInOtherRoom()
        chatTableSpoken()
        chatTableOdd()
        chatTableMany()
        chatTableHeld()
        chatTableChosen()
        chatTableBreaks()
        try await chatTableInColumn()
    }

    @MainActor private static func table(_ content: ChatTableText.Content, room: CGFloat = 680) -> (view: ChatTableTextView, scroll: ChatTableScroll, size: CGSize) {
        let scroll = ChatTableScroll()
        scroll.text.show(content)
        return (scroll.text, scroll, scroll.fit(room))
    }
    private static let findings = ChatTableText.Content(header: MadeTables.findings.header, rows: MadeTables.findings.rows)
    private static let places = ChatTableText.Content(header: MadeTables.places.header, rows: MadeTables.places.rows)

    // MARK: Columns

    private static func chatTableColumns() {
        typealias Need = ChatTableColumns.Need
        func sum(_ widths: [CGFloat]) -> CGFloat { widths.reduce(0, +) }
        check(ChatTableColumns.shares([Need(whole: 90, least: 40), Need(whole: 260, least: 80)], room: 600) == [90, 260], "Where all fits, each column is as wide as its words")
        let long = ChatTableColumns.shares([Need(whole: 12, least: 8), Need(whole: 1_600, least: 110), Need(whole: 400, least: 90)], room: 600)
        check(long[0] == 12 && sum(long) <= 600 && sum(long) > 596 && abs(long[1] / long[2] - 2) < 0.05, "A short column stays short, and the long ones share the rest: \(long)")
        let word = ChatTableColumns.shares([Need(whole: 1_600, least: 60), Need(whole: 300, least: 140)], room: 300)
        check(word[1] == 140 && sum(word) <= 300, "None is under its longest word where there is room for all of them: \(word)")
        check(ChatTableColumns.shares([Need(whole: 400, least: 140), Need(whole: 90, least: 90), Need(whole: 500, least: 130)], room: 300) == [140, 90, 130], "Where there is none, the table is wider than its room")

        // Written word by word.
        var columns = ChatTableColumns(), widths: [[CGFloat]] = [], changes = 0
        for step in 0 ..< 400 {
            let rows = step / 100, first = CGFloat(min(step, 60)) * 20, second = step > 60 ? CGFloat(min(step - 60, 340)) * 4 : 60
            if columns.fit([Need(whole: 12, least: 12), Need(whole: 40 + first, least: 80), Need(whole: second, least: 70)], room: 600, live: true, rows: rows, held: false) { changes += 1 }
            widths.append(columns.widths)
            check(sum(columns.widths) <= 600, "It never leaves its room while it is written")
        }
        let filled = widths[205]
        check(changes < 40 && widths[205...].allSatisfy { $0 == filled } && zip(widths, widths.dropFirst()).prefix(60).allSatisfy { zip($0, $1).allSatisfy { $0 <= $1 } },
              "The columns grow in steps, \(changes) for 400 words, and stay once the room is full: \(filled)")
        let needs = [Need(whole: 12, least: 12), Need(whole: 1_240, least: 80), Need(whole: 1_360, least: 70)]
        var (held, free) = (columns, columns)
        check(!held.fit(needs, room: 600, live: false, rows: 4, held: true) && held.widths == filled, "Nothing moves under someone who reads the middle of it")
        check(!held.fit(needs, room: 600, live: false, rows: 4, held: false), "nor later, when find marks a word in it")
        let settled = free.fit(needs, room: 600, live: false, rows: 4, held: false)
        check(free.widths == (settled ? ChatTableColumns.shares(needs, room: 600) : filled) && !free.fit(needs, room: 600, live: false, rows: 4, held: false), "Once it is written the columns are set right, one time: \(free.widths)")
        check(free.fit(needs, room: 340, live: false, rows: 4, held: false) && sum(free.widths) <= 340, "In another room they are others")
        var short = ChatTableColumns()
        _ = short.fit([Need(whole: 50, least: 30), Need(whole: 100, least: 60)], room: 600, live: true, rows: 3, held: false)
        check(short.widths == [72, 120] && short.fit([Need(whole: 50, least: 30), Need(whole: 100, least: 60)], room: 600, live: false, rows: 3, held: true) && short.widths == [50, 100], "A table of single lines ends as wide as its words: \(short.widths)")
    }

    // MARK: Words

    @MainActor private static func chatTableWords() {
        check(ChatMarkdown.blocks("| a | b |\n|---|---|\n| `x \\| y` | z |") == [.table(["a", "b"], [["`x | y`", "z"]])], "A bar with a backslash is a cell's own")
        let (view, _, size) = table(findings), string = ChatTable.string(findings.header, findings.rows)
        check(view.string == string && ChatMarkdown.Segment.alone(.table(findings.header, findings.rows)).searchable == string, "Find looks through what the table shows")
        check(size.width == 680 || size.width > 660 && size.width < 680, "A long table is as wide as the column: \(size.width)")
        // A query over all of a message, words and tables.
        let text = "Prices first.\n\n" + MadeTables.markdown(MadeTables.findings) + "\n\nThen the prices again."
        let counts = ChatMarkdown.segments(text).map { segment in segment.searchable.map { ChatFinding.ranges(of: "prices", in: $0).count } ?? 0 }
        var marked = findings
        (marked.mark, marked.first) = (ChatFindMark(query: "prices", current: 2), counts[0])
        view.show(marked)
        var grounds: [NSColor] = []
        view.textStorage!.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: view.textStorage!.length)) { value, _, _ in if let value = value as? NSColor { grounds.append(value) } }
        check(counts == [1, 3, 1] && grounds.count == 3 && grounds.firstIndex(of: ChatFinding.chosenGround) == 1, "Its matches are counted between those of the words, and marked: \(counts)")
        // The search over all chats has a table once.
        let pieces = ChatPiece.texts(.text(ChatItem(id: "a", content: .assistant(ChatText(text: text, streaming: false))), ChatText(text: text, streaming: false)))
        check(pieces.count == 3 && pieces.reduce(0) { $0 + ChatFinding.ranges(of: "Italian texts", in: $1).count } == 1, "and the index has each of its words once")
        view.show(findings)
        check(view.attributedString().attribute(.backgroundColor, at: string.distance(from: string.startIndex, to: string.range(of: "prices")!.lowerBound), effectiveRange: nil) == nil, "Without a query nothing is marked")
    }

    // MARK: Rows

    @MainActor private static func chatTableRows() {
        let (view, _, size) = table(places)
        let heights = zip(view.tops, view.tops.dropFirst()).map { $1 - $0 }
        check(heights.count == 19 && Set(heights.dropFirst()).count == 1 && abs(size.height - view.tops.last!) < 1, "Rows of a single line are all alike, the last one too: \(heights)")
        check(size.width < 420, "A short table is only as wide as its words: \(size.width)")
        let (close, _, _) = table(places, room: 300), rows = zip(close.tops, close.tops.dropFirst()).map { $1 - $0 }.dropFirst(), least = rows.min()!
        check(rows.filter { $0 == least }.count > 10 && rows.contains { $0 > least + 16 }, "A row that wraps has more room, and the others keep theirs: \(rows)")
        // The words stand in the middle of their row, whichever it is.
        let layout = view.layoutManager!
        func middle(_ row: Int, _ words: String) -> CGFloat {
            let place = (view.string as NSString).range(of: words), glyph = layout.glyphIndexForCharacter(at: place.location), font = NSFont.systemFont(ofSize: 13)
            let base = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + layout.location(forGlyphAt: glyph).y
            return base - font.capHeight / 2 - (view.tops[row] + view.tops[row + 1]) / 2
        }
        check(abs(middle(1, "Tab 1 R4")) <= 1.5 && middle(1, "Tab 1 R4") == middle(18, "Tab 6 R12"), "The words are in the middle of their row, in the last as in the first: \(middle(1, "Tab 1 R4")), \(middle(18, "Tab 6 R12"))")
        // Each cell is where its column is, also in a table that fills the column and in one that is too wide.
        for (content, room) in [(findings, 680), (findings, 366), (places, 680), (MadeTables.export, 680)] as [(ChatTableText.Content, CGFloat)] {
            let (view, _, _) = table(content, room: room), side = room < ChatTable.narrow ? ChatTable.close : ChatTable.side, layout = view.layoutManager!, string = view.string as NSString
            var left: CGFloat = 0, off: CGFloat = 0, at = 0
            for (column, words) in content.header.enumerated() {
                let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: at, length: (ChatTable.plain(words) as NSString).length + 1), actualCharacterRange: nil)
                let block = (view.textStorage!.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.first
                let bounds = block.map { layout.boundsRect(for: $0, glyphRange: glyphs) } ?? .zero
                off = max(off, abs(bounds.minX - ChatProse.codeEdge - left), abs(bounds.width - view.columns.widths[column] - 2 * side))
                left += view.columns.widths[column] + 2 * side
                at += string.lineRange(for: NSRange(location: at, length: 0)).length
            }
            check(off < 1 && abs(left - view.frame.width) < 1.5, "The columns stand where they are counted, \(content.header.count) in \(Int(room)) points: \(off) off")
        }
        // Figures at the right.
        let (figures, _, _) = table(ChatTableText.Content(header: ["Part", "Tokens"], rows: [["System prompt", "1.9k"], ["Messages", "12"], ["Free", "~480"]]))
        let style = figures.textStorage!.attribute(.paragraphStyle, at: (figures.string as NSString).range(of: "1.9k").location, effectiveRange: nil) as? NSParagraphStyle
        check(style?.alignment == .right && !ChatTableView.figures([["3 of the shops close before the import has run"]], 0), "Figures stand at the right; words that begin with one don't")
        for reading in ChatReading.allCases {
            // Also in a table that is there as the style changes.
            let (coded, _, _) = table(ChatTableText.Content(header: ["Column"], rows: [["`net_price`"]], theme: reading == .plain ? .colour : .plain))
            coded.show(ChatTableText.Content(header: ["Column"], rows: [["`net_price`"]], theme: .ready(reading)))
            let at = (coded.string as NSString).range(of: "net_price").location
            let ink = coded.textStorage!.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor, ground = (coded.layoutManager as? ChatProseLayout)?.look.code.ground != nil
            let own = reading.look.line.code
            check(ink == own.ink ?? .labelColor && ground == (own.ground != nil), "Code in a cell is as in the text around the table, \(reading): \(String(describing: ink)) \(ground)")
        }
    }

    // MARK: Written

    @MainActor private static func chatTableWritten() {
        let whole = MadeTables.markdown(MadeTables.findings), ends = whole.indices.filter { whole[$0] == " " }
        let (view, scroll) = { ($0.text, $0) }(ChatTableScroll())
        var tops: [CGFloat] = [], moved = 0, before = 0, most = 0, words = 0
        for end in ends {
            guard case .table(let header, let rows, _)? = ChatMarkdown.blocks(String(whole[..<end])).last?.kind else { continue }
            view.show(ChatTableText.Content(header: header, rows: rows, live: true))
            _ = scroll.fit(680)
            words += 1
            if rows.count > 2 {
                // All rows but the one that is written stay where they were.
                let stay = min(tops.count - 1, view.tops.count - 1)
                if stay > 0, tops.prefix(stay) != view.tops.prefix(stay) { moved += 1 }
                most = max(most, view.made - before)
            }
            (tops, before) = (view.tops, view.made)
        }
        check(words > 150 && moved == 0 && most <= 2, "A word moves nothing over its own row, and only that row is made again: \(moved) of \(words) moved, at most \(most) rows")
        check(view.shifted < 30, "The columns change in few steps: \(view.shifted)")
        let live = view.columns.widths
        view.away = { true }
        view.show(findings)
        _ = scroll.fit(680)
        let (fresh, _, size) = table(findings)
        check(view.string == fresh.string && scroll.fit(680).width <= 680 && size.width <= 680, "Written, it is the same table: \(live) \(view.columns.widths) \(fresh.columns.widths)")
        // The same words again cost nothing.
        let made = view.made
        view.show(findings)
        check(view.made == made, "and is not made again")
        // A selection outlives the words that come.
        let (kept, bench) = { ($0.text, $0) }(ChatTableScroll())
        kept.show(ChatTableText.Content(header: ["A", "B"], rows: [["one", "two"], ["three", "fo"]], live: true))
        _ = bench.fit(680)
        kept.setSelectedRange(NSRange(location: 4, length: 7))
        kept.show(ChatTableText.Content(header: ["A", "B"], rows: [["one", "two"], ["three", "four and more"]], live: true))
        _ = bench.fit(680)
        check(kept.selectedRange() == NSRange(location: 4, length: 7), "A selection outlives the words that come")
    }

    // MARK: Copied

    @MainActor private static func chatTableCopied() {
        let content = ChatTableText.Content(header: ["Place", "Word", "Count"], rows: [["Tab 1", "`recieve` <b>", "2"], ["Tab 2", "**see** [the shop](https://shop.example/?a=1&b=2)", "14"], ["Tab 3", "", "1"]])
        let (view, _, _) = table(content), string = view.string as NSString
        func select(_ from: String, _ to: String) -> ChatTable.Copied? {
            let start = string.range(of: from).location, end = NSMaxRange(string.range(of: to))
            return view.copied(NSRange(location: start, length: end - start))
        }
        check(select("ecie", "ecie") == ChatTable.Copied(text: "ecie"), "Words of one cell are copied as words")
        check(select("ecieve", "Tab 2")?.text == "\tecieve <b>\t2\nTab 2\t\t", "Cells of several rows are lines with tabs, each in its own column: \(select("ecieve", "Tab 2")?.text.debugDescription ?? "-")")
        check(select("recieve", "2")?.text == "recieve <b>\t2", "Of one row only what is selected")
        let all = view.copied(NSRange(location: 0, length: string.length)), whole = ChatTable.whole(content)
        check(all?.text == "Place\tWord\tCount\nTab 1\trecieve <b>\t2\nTab 2\tsee the shop\t14\nTab 3\t\t1" && whole.text == all?.text, "All of it, as Copy Table does: \(whole.text.debugDescription)")
        let html = whole.html ?? ""
        check(html.contains("<th>Place</th>") && html.contains("<td><code>recieve</code> &lt;b&gt;</td>") && html.contains("<b>see</b>") && html.contains("<a href=\"https://shop.example/?a=1&amp;b=2\">the shop</a>") && html.contains("<td></td>"),
              "with a table beside it that keeps code, bold and links: \(html)")
        let board = NSPasteboard(name: NSPasteboard.Name("shellstar.check.table"))
        defer { board.releaseGlobally() }
        view.setSelectedRange(NSRange(location: 0, length: string.length))
        check(view.writablePasteboardTypes == [.html, .tabularText, .string] && view.writeSelection(to: board, types: view.writablePasteboardTypes) && board.string(forType: .string) == whole.text && board.string(forType: .html) == whole.html,
              "⌘C puts both on the pasteboard")
        view.setSelectedRange(string.range(of: "ecie"))
        check(view.writablePasteboardTypes == [.string] && view.writeSelection(to: board, types: [.string]) && board.string(forType: .string) == "ecie" && board.string(forType: .html) == nil, "and only the words of a part of a cell")
        ChatCopy.put(whole, on: board)
        check(board.string(forType: .tabularText) == whole.text, "Copy Table too")
        // Rich text in the clipboard's table: as a spreadsheet or a letter reads it.
        let read = html.data(using: .utf8).flatMap { try? NSAttributedString(data: $0, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil) }
        let blocks = read.flatMap { $0.length > 0 ? ($0.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks : nil }
        check(blocks?.first is NSTextTableBlock, "macOS reads a table in it")
    }

    // MARK: Too wide

    @MainActor private static func chatTableWide() {
        guard case .table(let header, let rows, _)? = ChatMarkdown.blocks(MadeTables.codes).map(\.kind).first(where: { if case .table = $0 { true } else { false } }) else { return check(false, "A wide table is a table") }
        for room in [366, 680] as [CGFloat] {
            let (view, scroll, size) = table(ChatTableText.Content(header: header, rows: rows), room: room)
            scroll.frame = NSRect(origin: .zero, size: size)
            scroll.layoutSubtreeIfNeeded()
            check(size.width == room && view.frame.width > room && scroll.wide && view.columns.widths.allSatisfy { $0 <= ChatTable.word }, "A table too wide for \(Int(room)) points keeps to them and goes sideways: \(Int(view.frame.width)), \(view.columns.widths)")
        }
        let (_, scroll, size) = table(places)
        scroll.frame = NSRect(origin: .zero, size: size)
        check(!scroll.wide, "One that fits doesn't")
        // The copy button has its place beside the last header.
        let (view, _, _) = table(ChatTableText.Content(header: ["A", "A long header"], rows: [["x", "y"]])), words = ceil(("A long header" as NSString).size(withAttributes: [.font: ChatTable.headFont(13)]).width)
        check(view.columns.widths[1] >= words + ChatTable.button && ChatTable.beside(places) == 3 && ChatTable.beside(ChatTableText.Content(header: ["A", "Tokens"], rows: [["x", "12"]])) > ChatTable.side + 20,
              "The copy button covers no header's words, nor those of figures at the right")
    }

    /// Scrolled to its end, a wide table shows its last column whole and the room after it, and fades at the left alone.
    @MainActor private static func chatTableAtItsEnd() {
        let lasts: [(name: String, header: String, cells: [String])] = [
            ("code", "payment_provider", ["`bank-transfer`", "`card`"]), ("bold words", "State", ["**not delivered**", "**paid**"]), ("links", "Page", ["[orders/2027-03](https://shop.example/a)", "[x](https://shop.example)"]),
            ("figures", "Total", ["1,234.50", "7"]), ("plain words", "Remark", ["unmistakably", "no"]), ("code of more than one line", "Key", ["`customer_reference_of_the_shop`", "y"]),
        ]
        let wide = MadeTables.export
        for (name, header, cells) in lasts {
            let content = ChatTableText.Content(header: wide.header.dropLast() + [header], rows: wide.rows.enumerated().map { $1.dropLast() + [cells[$0 % cells.count]] })
            var wrong: [String] = []
            for room in [320, 366, 480, 565, 680] as [CGFloat] {
                for (look, scrollers) in [(NSAppearance.Name.aqua, NSScroller.Style.overlay), (.aqua, .legacy), (.darkAqua, .overlay), (.darkAqua, .legacy)] {
                    let (view, scroll, size) = table(content, room: room), clip = scroll.contentView
                    let side = room < ChatTable.narrow ? ChatTable.close : ChatTable.side
                    (scroll.scrollerStyle, scroll.appearance) = (scrollers, NSAppearance(named: look))
                    scroll.frame = NSRect(origin: .zero, size: size)
                    scroll.layoutSubtreeIfNeeded()
                    let start = tableFades(scroll)
                    clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: NSPoint(x: 5_000, y: 0), size: clip.bounds.size)).origin)
                    let end = tableFades(scroll)
                    if clip.bounds.width != room || start != [false, true] || end != [true, false] { wrong.append("\(Int(room)): fades \(start) \(end), \(clip.bounds.width) wide") }
                    guard let rep = scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds) else { return check(false, "A picture has room") }
                    scroll.cacheDisplay(in: scroll.bounds, to: rep)
                    for row in 1 ... 2 {
                        let words = ChatTable.plain(cells[row - 1]), from = (view.string as NSString).range(of: "\n" + words + "\n").location + 1
                        let glyphs = view.layoutManager!.glyphRange(forCharacterRange: NSRange(location: from, length: (words as NSString).length), actualCharacterRange: nil)
                        // Where the words end as they are laid out, in what is seen, and where their last letter was drawn.
                        var laid: CGFloat = 0
                        view.layoutManager!.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in laid = max(laid, used.maxX - ChatProse.codeEdge + view.textContainerOrigin.x - clip.bounds.minX) }
                        let drawn = tableInk(rep, room, from: view.tops[row] + 2, to: view.tops[row + 1] - 2)
                        if laid > room - side + 0.5 || drawn > room - side + 0.5 || drawn < laid - 6 { wrong.append("\(Int(room)), row \(row): laid out to \(laid), drawn to \(drawn)") }
                    }
                }
            }
            check(wrong.isEmpty, "At the end of the scroll a last column of \(name) is whole, with its room: \(wrong.prefix(4))")
        }
    }
    /// The copy button stands over the last header's cell: never over its words, however narrow the column is.
    @MainActor private static func chatTableButton() {
        let wide = MadeTables.export
        for (header, cells) in [("payment_provider", ["`bank-transfer`"]), ("Way the customer has paid for the whole order", ["card"]), ("Kind", ["a cell with a good many words in it, so that the column is long"]), ("Total", ["1,234.50"]), ("Total of all the orders", ["7"])] {
            for (name, content) in [("wide", ChatTableText.Content(header: wide.header.dropLast() + [header], rows: wide.rows.map { $0.dropLast() + cells })), ("small", ChatTableText.Content(header: ["A", header], rows: [["x"] + cells, ["y"] + cells]))] {
                for room in [320, 480, 680] as [CGFloat] {
                    let (view, _, _) = table(content, room: room), string = view.string as NSString, words = string.range(of: "\n" + header + "\n")
                    let glyphs = view.layoutManager!.glyphRange(forCharacterRange: NSRange(location: words.location + 1, length: (header as NSString).length), actualCharacterRange: nil)
                    var lines: [CGRect] = []
                    view.layoutManager!.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in lines.append(used) }
                    // The button is 24 points wide.
                    let right = view.frame.width - ChatTable.beside(content), left = right - 24, column = view.frame.width - (view.columns.widths.last ?? 0) - 2 * (room < ChatTable.narrow ? ChatTable.close : ChatTable.side), first = lines.first ?? .zero, from = first.minX + ChatProse.codeEdge + view.textContainerOrigin.x, to = first.maxX - ChatProse.codeEdge + view.textContainerOrigin.x
                    check(!lines.isEmpty && (to <= left || from >= right) && left >= column, "The copy button is beside \(header) in a \(name) table of \(Int(room)) points: \(left)–\(right), the words \(from)–\(to) on \(lines.count) lines")
                }
            }
        }
    }
    /// Whether it fades at the left and at the right.
    @MainActor private static func tableFades(_ scroll: ChatTableScroll) -> [Bool] {
        guard let colours = (scroll.contentView.layer?.mask as? CAGradientLayer)?.colors as? [CGColor], let first = colours.first, let last = colours.last else { return [false, false] }
        return [first.alpha < 0.9, last.alpha < 0.9]
    }
    /// The right end of the letters between two heights. Code's ground is too faint to count.
    private static func tableInk(_ rep: NSBitmapImageRep, _ width: CGFloat, from top: CGFloat, to bottom: CGFloat) -> CGFloat {
        let scale = CGFloat(rep.pixelsWide) / width
        for x in stride(from: rep.pixelsWide - 1, through: 0, by: -1) where (Int(top * scale) ..< Int(bottom * scale)).contains(where: { (rep.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.35 }) { return CGFloat(x + 1) / scale }
        return 0
    }

    /// The window is made wider and narrower: who has scrolled to the end stays there, and any other place stays too.
    @MainActor private static func chatTableInOtherRoom() {
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        func tables(_ view: NSView) -> [ChatTableTextView] { ((view as? ChatTableTextView).map { [$0] } ?? []) + view.subviews.flatMap(tables) }
        func show(_ width: CGFloat) -> (view: ChatTableTextView, scroll: ChatTableScroll)? {
            host.rootView = AnyView(ChatMarkdownView(text: MadeTables.codes).frame(width: width))
            window.setContentSize(NSSize(width: width, height: 400))
            host.layoutSubtreeIfNeeded()
            return tables(host).first.flatMap { view in (view.enclosingScrollView as? ChatTableScroll).map { (view, $0) } }
        }
        for (name, place) in [("the end", 5_000), ("the middle", 90), ("the start", 0)] as [(String, CGFloat)] {
            guard let first = show(680) else { return check(false, "A wide table is there") }
            let clip = first.scroll.contentView
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: NSPoint(x: place, y: 0), size: clip.bounds.size)).origin)
            var places: [String] = [], right = true
            for width in [565, 680, 366, 600, 640] as [CGFloat] {
                guard let now = show(width) else { return check(false, "It is still there") }
                let most = now.view.frame.width - now.scroll.contentView.bounds.width, x = now.scroll.contentView.bounds.minX
                right = right && now.view === first.view && most > 100 && abs(x - (place > most ? most : place)) < 1
                right = right && tableFades(now.scroll) == [place > 0, place < 5_000]
                places.append("\(Int(width)): \(Int(x)) of \(Int(most))")
            }
            check(right, "In another room a table stays scrolled to \(name): \(places)")
        }
    }

    // MARK: For VoiceOver

    @MainActor private static func chatTableSpoken() {
        let (view, _, _) = table(findings), cells = view.accessibilityChildren() as? [ChatTableCell] ?? []
        let said = cells.compactMap { $0.accessibilityValue() as? String }
        check(view.accessibilityLabel() == "Table, 8 rows, 3 columns" && cells.count == 27 && said[1] == "Finding" && said[3] == "1" && said[4].hasPrefix("Finding: Prices come from two places, shop/prices.csv"),
              "VoiceOver hears each cell with its header: \(said.prefix(5))")
    }

    // MARK: Of every shape

    @MainActor private static func chatTableOdd() {
        let long = String(repeating: "word ", count: 400), word = String(repeating: "abcdefghij", count: 30)
        let odd: [(name: String, header: [String], rows: [[String]])] = [
            ("a header alone", ["A", "B"], []), ("one column", ["Names"], [["Ana"], ["Bo"]]), ("rows shorter and longer than the header", ["A", "B"], [["1"], ["1", "2", "3", "4"], []]),
            ("empty cells", ["", ""], [["", ""], ["", "x"]]), ("a cell of 2,000 letters", ["A", "B"], [["x", long], ["y", "z"]]), ("a word of 300 letters", ["A", "B", "C"], [[word, word, "`" + word + "`"]]),
            ("other scripts", ["名前", "الاسم", "👩‍💻"], [["日本語の長い文章がここにあります", "مرحبا بالعالم", "👨‍👩‍👧‍👦 **b** `c`"]]), ("Markdown that isn't closed", ["A"], [["**bold and `code"]]),
        ]
        for (name, header, rows) in odd {
            for room in [120, 366, 680] as [CGFloat] {
                for live in [true, false] {
                    let (view, _, size) = table(ChatTableText.Content(header: header, rows: rows, live: live), room: room), ups = zip(view.tops, view.tops.dropFirst()).allSatisfy { $1 - $0 >= 20 }
                    let count = max(header.count, rows.map(\.count).max() ?? 0)
                    guard view.tops.count == rows.count + 2, ups, size.width <= room, size.height == view.tops.last?.rounded(.up), view.string == ChatTable.string(header, rows), view.columns.widths.count == count, view.accessibilityChildren() != nil,
                          view.copied(NSRange(location: 0, length: (view.string as NSString).length))?.text != nil || view.string.allSatisfy(\.isNewline) else {
                        check(false, "\(name) in \(Int(room)) points: \(view.tops), \(size), \(view.columns.widths)")
                        continue
                    }
                }
            }
            check(true, "A table with \(name) is a table")
        }
        // Each step of a table as it comes in, letter by letter.
        let whole = MadeTables.markdown((["A", "`B`"], [["one \\| two", "**three**"], ["`four", "5"]])), (view, scroll) = { ($0.text, $0) }(ChatTableScroll())
        var steps = 0
        for end in whole.indices {
            guard case .table(let header, let rows, _)? = ChatMarkdown.blocks(String(whole[..<end])).last?.kind else { continue }
            view.show(ChatTableText.Content(header: header, rows: rows, live: true))
            let size = scroll.fit(366)
            if view.string == ChatTable.string(header, rows), size.height > 20, size.width <= 366 { steps += 1 } else { check(false, "At \(whole[..<end].suffix(12)): \(view.string)") }
        }
        check(steps > 40, "Letter by letter it is always the table so far: \(steps)")
    }

    /// More columns than have room beside each other, from the header's first letter on: none is ever narrower than nothing.
    @MainActor private static func chatTableMany() {
        var wrong: [String] = []
        for count in [12, 18, 24, 30, 45, 60] {
            for room in [320, 366, 680] as [CGFloat] {
                let header = (1 ... count).map { "Column \($0)" }, (view, scroll) = { ($0.text, $0) }(ChatTableScroll())
                for rows in 0 ... 3 {
                    view.show(ChatTableText.Content(header: header, rows: Array(repeating: header, count: rows), live: rows < 3))
                    let size = scroll.fit(room), least = view.columns.widths.min() ?? 0
                    if least < ChatTableColumns.step || size.width > room { wrong.append("\(count) in \(Int(room)) with \(rows): \(least), \(size)") }
                }
            }
        }
        check(wrong.isEmpty, "A table with more columns than there is room for has room for words in each while it is written: \(wrong.count) \(wrong.prefix(3))")
    }

    // MARK: Found by the tester of 1.0.4

    private final class Page: NSView { override var isFlipped: Bool { true } }

    /// Somebody reads in a long table while it is written: no row moves under their eyes, also not at the moment it is finished. While it
    /// comes its columns grow in steps, which can leave a remark on two lines that fits on one. (Set right at the end, rows 48 to 62 were
    /// 58 to 75.)
    @MainActor private static func chatTableHeld() {
        var moved: [String] = [], met = 0, few = 0
        let rows = (1 ... 60).map { at in
            ["\(at)", "Person \(at)", ["Koper", "Ljubljana", "Maribor"][at % 3], "\(at * 137 % 9 + 1),\(100 + at * 7).82",
             ["`ref-00\(10 + at)`", "", "paid", "a remark that takes a little more room than the others do"][at % 4]]
        }
        for room in stride(from: CGFloat(560), through: 760, by: 10) {
            for reads in [CGFloat(900), 0, nil] {
                let outer = NSScrollView(frame: NSRect(x: 0, y: 0, width: room, height: 500)), page = Page(frame: outer.bounds), inner = ChatTableScroll(), view = inner.text
                let window = NSWindow(contentRect: outer.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = outer
                outer.documentView = page
                page.addSubview(inner)
                view.away = { reads != nil }
                func show(_ count: Int, live: Bool) {
                    view.show(ChatTableText.Content(header: ["#", "Name", "Town", "Sum", "Remark"], rows: Array(rows.prefix(count)), live: live))
                    let size = inner.fit(room)
                    inner.frame = NSRect(origin: .zero, size: size)
                    page.setFrameSize(NSSize(width: room, height: size.height))
                    inner.layoutSubtreeIfNeeded()
                }
                for count in 1 ... 60 {
                    show(count, live: true)
                    if count == 45, let reads { page.scroll(NSPoint(x: 0, y: reads)) }
                }
                let before = view.tops, widths = view.columns.widths
                show(60, live: false)
                if let reads {
                    if before != view.tops { moved.append("\(Int(room)) points, from \(Int(reads)): \(widths) to \(view.columns.widths), row 30 from \(before[30]) to \(view.tops[30])") }
                    if view.columns.widths != widths { few += 1 }
                } else if before != view.tops {
                    met += 1
                }
                window.contentView = nil
                window.close()
            }
        }
        check(met > 0, "At the chat's end the rows do move as the table ends, in some of the widths: \(met)")
        check(moved.isEmpty, "They stay where they are for one who reads there: \(moved.count) \(moved.prefix(2))")
        check(few > 0, "Where no row moves by it, the frame still ends with the words: \(few)")
        // Nobody reads there: it is set right, once.
        var columns = ChatTableColumns()
        typealias Need = ChatTableColumns.Need
        let needs = [Need(whole: 30, least: 30), Need(whole: 200, least: 60), Need(whole: 370, least: 60)]
        for rows in 1 ... 4 { _ = columns.fit(needs, room: 608, live: true, rows: rows, held: false) }
        var held = columns, free = columns
        _ = held.fit(needs, room: 608, live: false, rows: 4, held: true)
        _ = free.fit(needs, room: 608, live: false, rows: 4, held: false)
        check(held.widths == columns.widths && free.widths == [30, 200, 370], "At the chat's end it is set right: \(columns.widths), held \(held.widths), free \(free.widths)")
    }

    /// The chosen match can be seen, also where something was selected: in a table and in running text.
    @MainActor private static func chatTableChosen() {
        let (view, _, _) = table(findings), string = view.string as NSString, words = string.range(of: "prices.csv")
        func show(_ current: Int?) {
            var content = findings
            content.mark = ChatFindMark(query: "prices", current: current)
            view.show(content)
        }
        show(nil)
        let all = NSRange(location: 0, length: string.length)
        view.setSelectedRange(all)
        show(nil)
        check(view.selectedRange() == all, "Marks alone take no selection away")
        show(1)
        check(view.selectedRange().length == 0, "The chosen match is not under a selection: \(view.selectedRange())")
        let far = NSRange(location: string.length - 40, length: 20)
        view.setSelectedRange(far)
        show(0)
        check(view.selectedRange() == far && words.location < far.location, "A selection beside it stays")
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 200)
        func prose(_ mark: ChatFindMark?) -> ChatProseTextView? {
            host.rootView = AnyView(ChatMarkdownView(text: "The prices are in one file, and the other prices too.").environment(\.chatFindMark, mark).frame(width: 600))
            host.layoutSubtreeIfNeeded()
            func find(_ view: NSView) -> ChatProseTextView? { view as? ChatProseTextView ?? view.subviews.lazy.compactMap(find).first }
            return find(host)
        }
        let running = prose(nil)
        running?.setSelectedRange(NSRange(location: 0, length: 20))
        _ = prose(ChatFindMark(query: "prices", current: 0))
        check(running != nil && running?.selectedRange().length == 0, "Nor in running text: \(running?.selectedRange().length ?? -1)")
    }

    /// "<br>" is a cell's break, and ":-:" sets a column to the middle.
    @MainActor private static func chatTableBreaks() {
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        host.frame = NSRect(x: 0, y: 0, width: 680, height: 400)
        func shown(_ text: String) -> ChatTableTextView? {
            host.rootView = AnyView(ChatMarkdownView(text: text).frame(width: 680))
            host.layoutSubtreeIfNeeded()
            func find(_ view: NSView) -> ChatTableTextView? { view as? ChatTableTextView ?? view.subviews.lazy.compactMap(find).first }
            return find(host)
        }
        guard let view = shown("| Name | State | Total | Note |\n|:---|:-:|--:|---|\n| a<br>b | done | x | one <BR/> **two**<br />three |\n| c | open | y | `a<br>b` and 1 < 2 |") else { return check(false, "A table is there") }
        let string = view.string, note = "one\u{2028}two\u{2028}three"
        check(string.contains("a\u{2028}b\n") && string.contains(note + "\n") && string.contains("a<br>b and 1 < 2\n"), "A break is one, and in code it is written: \(string.debugDescription)")
        check(view.tops.count > 3 && view.tops[2] - view.tops[1] > view.tops[3] - view.tops[2] + 12, "The row is as tall as its lines: \(view.tops)")
        let all = NSRange(location: 0, length: (string as NSString).length), copied = view.copied(all)
        check(copied?.text.contains("a b\tdone\tx\tone two three\n") == true && copied?.html?.contains("<td>a<br>b</td>") == true && copied?.html?.contains("<td>one<br><b>two</b><br>three</td>") == true
              && copied?.html?.contains("<code>a&lt;br&gt;b</code>") == true, "Copied it is a blank between tabs and a break in the table: \(copied?.text.debugDescription ?? "-") \(copied?.html ?? "-")")
        check(view.copied((string as NSString).range(of: note))?.text == "one\ntwo\nthree", "and a new line in a cell's own words")
        func side(_ words: String) -> NSTextAlignment? { (view.textStorage?.attribute(.paragraphStyle, at: (string as NSString).range(of: words).location, effectiveRange: nil) as? NSParagraphStyle)?.alignment }
        check([side("State"), side("done"), side("Total"), side("x\n"), side("Name"), side("c\n")] == [.center, .center, .right, .right, .natural, .natural],
              "A column stands where the line under the header says: \([side("State"), side("done"), side("Total"), side("x\n"), side("Name"), side("c\n")].map { $0?.rawValue ?? -1 })")
        // Figures stand at the right by themselves, also where the model wrote ":--" for every column; the last header in the middle keeps clear of the button.
        guard let last = shown("| Item | Count | State of it |\n|:--|:--|:-:|\n| a | 12 | yes |") else { return check(false, "A table is there") }
        let words = last.string as NSString, layout = last.layoutManager!, head = words.range(of: "State of it"), cell = words.range(of: "yes")
        func middle(_ range: NSRange) -> CGFloat { layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: last.textContainer!).midX }
        let end = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: head, actualCharacterRange: nil), in: last.textContainer!).maxX + last.textContainerOrigin.x
        check((last.textStorage?.attribute(.paragraphStyle, at: words.range(of: "12").location, effectiveRange: nil) as? NSParagraphStyle)?.alignment == .right, "Figures are at the right where nothing else is said")
        check(abs(middle(head) - middle(cell)) < 2 && end <= last.frame.width - 27, "A header in the middle stands over its cells and beside the button: \(middle(head)), \(middle(cell)), \(end) of \(last.frame.width)")
        check(ChatBlock.of([ChatTurn(id: "t", items: [ChatItem(id: "u", content: .user(ChatUserMessage(text: "x"))), ChatItem(id: "a", content: .assistant(ChatText(text: "| A |\n|---|\n| one<br>two |", streaming: false)))])]).flatMap { ChatPiece.texts($0) }.joined().contains("one two"), "Search over all chats finds the words on both sides of a break")
    }

    // MARK: In the column

    @MainActor private static func chatTableInColumn() async throws {
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        host.frame = NSRect(x: 0, y: 0, width: 680, height: 400)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        func height(_ text: String, live: Bool, width: CGFloat = 680) -> CGFloat {
            host.rootView = AnyView(ChatMarkdownView(text: text, streaming: live).frame(width: width))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }
        func tables(_ view: NSView) -> [ChatTableTextView] { ((view as? ChatTableTextView).map { [$0] } ?? []) + view.subviews.flatMap(tables) }
        let whole = height(MadeTables.answer, live: false), shown = tables(host)
        check(shown.count == 2 && whole > 900 && whole < 1_300, "An answer with two tables has two text views for them: \(whole)")
        check(shown.allSatisfy { $0.frame.height > 100 && abs($0.frame.height - ($0.tops.last ?? 0)) < 1 && ($0.enclosingScrollView?.frame.height ?? 0) >= $0.frame.height - 0.5 }, "each as tall as its rows")
        let close = height(MadeTables.answer, live: false, width: 366)
        check(close > whole + 200, "In a narrow column it is laid out anew: \(close)")
        // The words around it say how it is: a report's are smaller, and those of a thought grey.
        host.rootView = AnyView(ChatMarkdownView(text: MadeTables.markdown(MadeTables.places), secondary: true, size: 12).frame(width: 680))
        host.layoutSubtreeIfNeeded()
        let quiet = tables(host).first?.textStorage, at = (quiet?.string as NSString?)?.range(of: "Tab 1").location ?? 0
        check((quiet?.attribute(.font, at: at, effectiveRange: nil) as? NSFont)?.pointSize == 11 && quiet?.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor == ChatInk.secondaryColor, "A table in a thought is as quiet as its words")
        // SwiftUI builds its tree of elements once something asks for it, as VoiceOver does. The copy button is in it, though it isn't to be seen.
        func asked(_ on: Bool) { _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: on), with: "AXEnhancedUserInterface") }
        asked(true)
        defer { asked(false) }
        func labels(_ object: NSObject, depth: Int = 0) -> [String] {
            guard depth < 60 else { return [] }
            let node = unsafeBitCast(object, to: TableAccessibility.self)
            let children = object.responds(to: #selector(TableAccessibility.accessibilityChildren)) ? (node.accessibilityChildren?() ?? []).compactMap { $0 as? NSObject } : []
            return [object.responds(to: #selector(TableAccessibility.accessibilityLabel)) ? node.accessibilityLabel?() ?? "" : ""] + children.flatMap { labels($0, depth: depth + 1) }
        }
        var found: [String] = []
        for _ in 0 ..< 40 where found.filter({ $0 == "Copy Table" }).count != 2 {
            _ = height(MadeTables.answer, live: false)
            try await Task.sleep(for: .milliseconds(50))
            found = labels(window)
        }
        check(found.filter { $0 == "Copy Table" }.count == 2, "VoiceOver finds the copy button of each table: \(found.filter { !$0.isEmpty })")
    }
}

/// What the check asks of an element of the accessibility tree that SwiftUI builds.
@objc private protocol TableAccessibility {
    @objc optional func accessibilityChildren() -> [Any]?
    @objc optional func accessibilityLabel() -> String?
}
