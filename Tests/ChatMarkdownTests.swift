import AppKit
import SwiftUI

// How the model's Markdown is read and set: what stands under a list's item stays in it, and its styles stand on the same
// measures. SHELLSTAR_TEST_ONLY=reading. All texts are made up.

extension Tests {
    @MainActor static func chatMarkdown(_ root: URL) async throws {
        markdownItems()
        markdownKeeps()
        markdownComes()
        markdownReport()
        markdownSpeed()
        readingMeasures()
        readingInks()
        readingLinks()
        readingHeights()
        readingGrounds()
        try await readingStream()
        readingAgain()
        readingPage()
        try readingCopies()
        readingOwn()
        try await readingOwnKept(root)
        try await readingSetting(root)
        try await readingPlace(root)
        try await themes(root)
    }

    /// The blocks a line each, as they would be written: what they stand in before them, and the lines of one with " / " between them.
    static func outline(_ blocks: [ChatMarkdown.Block]) -> [String] {
        blocks.map { block in
            let place = block.place.map { $0 == .quote ? "> " : "  " }.joined()
            let words = switch block.kind {
            case .paragraph(let words): words
            case .heading(let level, let words): String(repeating: "#", count: level) + " " + words
            case .item(let item):
                switch item.mark {
                case .bullet: "- " + item.words
                case .number(let number): number + ". " + item.words
                case .task(let done): (done ? "[x] " : "[ ] ") + item.words
                }
            case .code(let code, let language): "```" + language + " " + code
            case .rule: "---"
            case .table(let header, let rows, _): ([header] + rows).map { $0.joined(separator: " | ") }.joined(separator: " // ")
            }
            return place + words.replacingOccurrences(of: "\n", with: " / ")
        }
    }
    private static func reads(_ text: String, _ lines: [String], _ what: String) {
        let read = outline(ChatMarkdown.blocks(text))
        check(read == lines, what + (read == lines ? "" : ": \(read)"))
    }

    // MARK: What belongs to an item

    private static func markdownItems() {
        reads("- **The total was too high.**\n  Each line was rounded.\n- Next", ["- **The total was too high.** / Each line was rounded.", "- Next"], "What goes on under an item's title is a line of the item")
        reads("- One\nand on\n- Two", ["- One / and on", "- Two"], "So is what follows right under it without an indent")
        reads("- One\n\n  Its own paragraph.\n\n  Another\n  in two lines\n- Two", ["- One", "  Its own paragraph.", "  Another / in two lines", "- Two"], "After an empty line what is indented to it is a paragraph of the item")
        reads("- One\n\nNot in it", ["- One", "Not in it"], "What isn't indented after an empty line is not in the list")
        reads("1. One\n\n  Two columns in\n\n10. Ten\n\n   Three columns in", ["1. One", "  Two columns in", "10. Ten", "  Three columns in"], "Under a number less of an indent than its words have is one too, as models count it")
        reads("- One\n  ```sh\n  npm test\n    -- cart\n  ```\n  Then", ["- One", "  ```sh npm test /   -- cart", "  Then"], "Code in an item loses the item's indent and keeps its own")
        reads("1. ```sh\n   npm test\n   ```\n2. Next", ["1. ", "  ```sh npm test", "2. Next"], "Code may begin on the item's own line")
        reads("- One\n  | A | B |\n  |---|---|\n  | 1 | 2 |\n- Two", ["- One", "  A | B // 1 | 2", "- Two"], "A table in an item is the item's")
        reads("- One\n  > Said so\n  > and so\n- Two", ["- One", "  > Said so / and so", "- Two"], "And so is a quote")
        reads("- One\n\n  ## Part\n- Two", ["- One", "  ## Part", "- Two"], "And a heading")

        // Lists in lists.
        reads("- a\n  - b\n    - c\n  - d\n- e", ["- a", "  - b", "    - c", "  - d", "- e"], "Lists in lists by two columns")
        reads("- a\n    - b\n        - c\n    - d", ["- a", "  - b", "    - c", "  - d"], "By four they are as deep, not twice")
        reads("- a\n\t- b\n\t\t- c\n-\td", ["- a", "  - b", "    - c", "- d"], "And by tabs")
        reads("1. a\n   - b\n     - c\n2. d", ["1. a", "  - b", "    - c", "2. d"], "Under a number by three")
        reads("1. a\n  - b\n10. c\n   - d", ["1. a", "  - b", "10. c", "  - d"], "And by less than its words")
        reads("1. a\n   1. b\n   2. c\n2. d\n\n   Then:\n\n   1. e\n7. f", ["1. a", "  1. b", "  2. c", "2. d", "  Then:", "  1. e", "7. f"], "Numbered lists in others keep their depth, and every number is as it was written")
        reads("1. a\n  2. b", ["1. a", "2. b"], "A number a little further in is the next, not one under it")
        reads("  - a\n  - b", ["- a", "- b"], "A list that is indented and stands in nothing is no deeper")
        reads("- a\n\n- b\n\n\n- c", ["- a", "- b", "- c"], "Empty lines between items part no list")
        let deep = ChatMarkdown.blocks((0 ..< 40).map { String(repeating: "  ", count: $0) + "- x" }.joined(separator: "\n"))
        check(deep.count == 40 && deep.map(\.place.count).max() == 5, "However deep a list goes, it leaves room for words")

        // Tasks and quotes.
        reads("- [ ] Rounding\n- [x] Test\n* [X] Export\n- [a](https://example.com)\n- [ ]", ["[ ] Rounding", "[x] Test", "[x] Export", "- [a](https://example.com)", "[ ] "], "Tasks have a box, and a link is none")
        reads("> One\n> two\n>\n> - a\n>   - b\n>\n> 1. c\nOut", ["> One / two", "> - a", ">   - b", "> 1. c", "Out"], "Lines of a quote are one quote, with the lists in it")
        reads("> a\n> > b\n\n> c", ["> a", "> > b", "> c"], "A quote in a quote")
        reads("> ```js\n> a\n>   b\n> ```", ["> ```js a /   b"], "And code in one")

        // How the items stand.
        func lists(_ text: String) -> [ChatMarkdown.List] { ChatMarkdown.blocks(text).compactMap { if case .item(let item) = $0.kind { item.list } else { nil } } }
        func rooms(_ text: String) -> [CGFloat] { let all = ChatMarkdown.blocks(text); return zip(all, all.dropFirst()).map { ChatMeasure.standard.room($0, $1) } }
        check(rooms("- **One**\n  - a\n  - b\n- **Two**") == [4, 3, 14] && rooms("- a\n- b") == [6] && rooms("- **One**\n  - a\n    under\n  - b") == [4, 6] && rooms("## A\n- a\n\nB") == [8, 13],
              "What is listed under an item stands closer than the items do: \(rooms("- **One**\n  - a\n  - b\n- **Two**"))")
        check(lists("- a\n- b\n  under\n- c").allSatisfy(\.roomy) && lists("- a\n- b").allSatisfy { !$0.roomy }, "A list with more than a line in one item stands further apart, all of it")
        check(lists("9. a\n10. b").map(\.figures) == [2, 2], "The words after 9 and 10 begin at one place")
        // As they come in, a letter at a time: the next number stands alone for a moment, and the list stays as it is.
        let coming = (1 ... 12).map { "\($0). Item" }.joined(separator: "\n"), jumps = coming.indices.filter { rooms(String(coming[...$0])).contains(ChatMeasure.standard.roomy) }.map { String(coming[...$0].suffix(8)) }
        check(jumps.isEmpty, "A list that is written keeps the room between its items: \(jumps)")
        check(ChatMarkdown.blocks("- a\n- b\n\nWords\n\n- c").compactMap { if case .item(let item) = $0.kind { item.first } else { nil } } == [true, false, true], "After words a list is another")
    }

    // MARK: What was right stays

    private static func markdownKeeps() {
        reads("12.5 kg is enough\n-5 degrees\n1.0.5 is out\n#5 and 3) and -", ["12.5 kg is enough / -5 degrees / 1.0.5 is out / #5 and 3) and -"], "A number or a dash at a line's start that is no mark is a word")
        reads("It opened in\n2024. A year later\n- it closed in\n  2025. So", ["It opened in / 2024. A year later", "- it closed in / 2025. So"], "Nor is a year that ends a sentence")
        reads("Steps:\n1. a\n2) b", ["Steps:", "1. a", "2. b"], "A list may follow right after words")
        reads("999. a\n1000. b", ["999. a", "1000. b"], "And be long")
        reads("```\n- a\n    - b\n\n1. c\n> d\n| e |\n```", ["``` - a /     - b /  / 1. c / > d / | e |"], "What is in code is code, with its indent")
        reads("Do this:\n```sh\nnpm i\n```\n1. a\n```\nb\n```\n2. c", ["Do this:", "```sh npm i", "1. a", "``` b", "2. c"], "Code at the edge is in no item, and the list goes on with its number")
        reads("1. ```npm install``` puts them in place.\n2. Then:\n   ```sh\n   npm test\n   ```\n\n```npm ci``` is quicker\nWords", ["1. ```npm install``` puts them in place.", "2. Then:", "  ```sh npm test", "```npm ci``` is quicker / Words"], "Three backticks that end on their line are code among words, and take nothing that comes after")
        reads("a\n\n---\n\n***\nb\n- c\n---", ["a", "---", "---", "b", "- c", "---"], "Rules")
        reads("| a\nb", ["| a", "b"], "A bar that begins no table")
        reads("| a | b |\n|---|:-:|\n| 1 | 2 |\nAfter", ["a | b // 1 | 2", "After"], "A table ends with its last bar")
        reads("One  \ntwo\n\n\n\nthree\n", ["One / two", "three"], "Lines of a paragraph stay lines")
        reads("- a\r\n  b\r\n\r\nc", ["- a / b", "c"], "Lines that end as on Windows")
        reads("", [], "Nothing is nothing")
    }

    // MARK: Words that still come

    /// Every beginning of a reply is read: nothing said before is lost, and what is there keeps its place.
    private static func markdownComes() {
        reads("- One\n-", ["- One", "- "], "A mark whose words haven't come is an item")
        reads("- One\n  -", ["- One", "  - "], "Also one deeper")
        reads("1. One\n2.", ["1. One", "2. "], "And a number")
        reads("Words\n-", ["Words / -"], "Where there is no list it is a word")
        reads("- One\n  ```js\n  let a", ["- One", "  ```js let a"], "Code that is open is in its item from its first line")
        reads("- One\n  | A | B |\n  |--", ["- One", "  A | B"], "And so is a table")
        let whole = Self.report, letters = Array(whole)
        var lost: [String] = []
        for end in stride(from: 1, through: letters.count, by: 3) {
            let text = String(letters[..<end]), read = ChatMarkdown.blocks(text)
            // Every word that has come whole is there.
            let said = outline(read).joined(separator: " "), words = text.split(whereSeparator: { $0 == " " || $0 == "\n" }).dropLast().filter { !$0.allSatisfy { "#->|:`1234567890.[]x".contains($0) } }
            for word in words where !said.contains(word.trimmingCharacters(in: CharacterSet(charactersIn: "`"))) { lost.append("\(end): \(word)") }
        }
        check(lost.isEmpty, "No word of a reply that comes is lost: \(lost.prefix(5))")
    }

    // MARK: A whole report

    /// Built as agents write them: titles with what stands under them, lists in lists, code, a table and a quote.
    static let report = """
        Only [`~/Sites/coffee-store`](https://example.com/a) was changed; `~/Sites/roastery` is as it was. Nothing is committed.

        ## Mistakes, causes and mends

        - **The total was a cent too high.**
          In `orderTotal` each line was rounded and then the sum `cart-sum-jan27` instead of `cart-total-jan27`. So the receipt had another number than the cart. Now it is rounded once, at the end.
        - **The switch to English went elsewhere.**
          The Slovenian page linked to `/shop/demo-en`. It goes to `/shop/coffee-en` now.
        - **The notebook wasn't in the list.**
          It had `stock => 'yes'` instead of `'1'`. The condition `inStock` holds now.
        - **More mistakes in the English texts:**
          - `ROAST3` was the wrong name; it is `ROAST5` now, as in Slovenian.
          - The scale of the roasts was the other way round. It is `Light → Medium → Dark`.
          - One text still had the old name `Demo`; it says `Coffee Store` now.

        ## Stock and prices

        - The old cup is off the list.
        - **Ethiopia 250 g**, light roast, 12.45 €, is new.
        - **Colombia 1 kg**, dark roast, 34.90 €, is new, with the mark of a special price.
        - The numbers in `stock.json` are right: 8 kinds of coffee, 4 cups and 3 notebooks.

        The products keep their names, and no order was deleted or written over.

        ### How to mend the rest

        1. **Round once.**
           In [`src/cart.js`](https://example.com/b) add the lines up as they are:

           ```js
           export const orderTotal = lines =>
             round(lines.reduce((all, line) => all + line.count * line.price, 0))
           ```
        2. **Add a test with three lines.**
           The tests have two at most, so they didn't see it.
           - three different prices
           - a discount on one of them
        3. **Run `npm test`.**

        ### Before and after

        | Order | Before | Now |
        |---|---|---|
        | Three lines with a discount | 12.46 € | 12.45 € |
        | Two lines | 8.30 € | 8.30 € |

        > Round at the end, not on the way. Then the receipt and the cart always say the same.

        - [x] The total
        - [ ] The orders from before

        Shall I mend the orders from before too?
        """

    private static func markdownReport() {
        let blocks = ChatMarkdown.blocks(report), read = outline(blocks)
        check(read.count == 28 && read[2].hasPrefix("- **The total was a cent too high.** / In `orderTotal` each line") && read[6] == "  - `ROAST3` was the wrong name; it is `ROAST5` now, as in Slovenian."
              && read[16] == "1. **Round once.** / In [`src/cart.js`](https://example.com/b) add the lines up as they are:"
              && read[17] == "  ```js export const orderTotal = lines => /   round(lines.reduce((all, line) => all + line.count * line.price, 0))"
              && read[19] == "  - three different prices" && read[21] == "3. **Run `npm test`.**" && read[23].hasPrefix("Order | Before | Now // Three lines"),
              "A whole report: \(read.count) blocks, \(read)")
        let segments = ChatMarkdown.segments(report)
        check(segments.count == 5 && segments.compactMap(\.searchable).joined(separator: "\n").contains("2.\tAdd a test with three lines.\nThe tests have two at most, so they didn't see it.\n◦\tthree different prices"),
              "It is drawn in five parts, running text between code and the table: \(segments.count)")
        var ordered = segments.compactMap(\.searchable).joined(separator: "\n")[...]
        let marks = ["•\tThe total was", "◦\tROAST3", "•\tThe old cup", "1.\tRound once.", "2.\tAdd a test", "3.\tRun npm test.", "☑\tThe total", "☐\tThe orders"]
        check(marks.allSatisfy { mark in ordered.range(of: mark).map { ordered = ordered[$0.upperBound...]; return true } ?? false }, "Find and the index have the words with their marks, in order")
    }

    // MARK: How long it takes

    /// A reply of `count` lines with nested lists, as an agent's long report has them.
    static func longReport(_ count: Int) -> String {
        let part = """
            ### Orders, part %d

            Only `~/Sites/coffee-store` was changed; nothing is committed.

            1. **The total was a cent too high.**
               `orderTotal` rounded each line and then the sum in `cart-total`, so the receipt and the cart didn't agree.
               - Three lines with a discount came to 12.46 € instead of 12.45 €.
               - Two lines were right.
                 - Also with the code `SPRING10`.
            2. **The switch to English went elsewhere.**
               The page linked to `/shop/demo-en`. It goes to `/shop/coffee-en` now.

            - The old cup is off the list.
            - **Ethiopia 250 g**, light roast, 12.45 €, is new.
            - More mistakes in the English texts:
              - `ROAST3` was the wrong name.
              - The scale of the roasts was the other way round.
            - Numbers in `stock.json`: 8 kinds of coffee, 4 cups and 3 notebooks.

            The orders that were kept are as they were.

            """.components(separatedBy: "\n")
        var lines: [String] = []
        while lines.count < count { lines += part.map { $0.replacingOccurrences(of: "%d", with: "\(lines.count / part.count + 1)") } }
        return lines.prefix(count).joined(separator: "\n")
    }

    /// A reply is read again at every word that comes. What a long one takes on this thread, in thousandths of a second.
    @MainActor private static func markdownSpeed() {
        func spent(_ work: () -> Void) -> Double {
            let from = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            work()
            return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - from) / 1_000_000
        }
        func read(_ text: String) -> Double { (0 ..< 15).map { _ in spent { _ = ChatMarkdown.segments(text) } }.min() ?? 0 }
        let short = read(longReport(250)), long = read(longReport(2_000))
        let segments = ChatMarkdown.segments(longReport(2_000)), set = (0 ..< 5).map { _ in spent { for segment in segments { _ = segment.searchable } } }.min() ?? 0
        print("LONG REPORT 250 lines \(short) ms, 2,000 lines \(long) ms, and \(set) ms to set them")
        check(long < short * 24, "Eight times the lines take about eight times as long to read: \(short) ms and \(long) ms")

        // Set and laid out as a chat has it, and a window's height of it drawn: no style takes a tenth longer than Plain. Taken in turns, the least
        // of each, and again while one seems to, as the Mac may be busy with something else for a while.
        let blocks = ChatMarkdown.segments(longReport(2_000)).flatMap { segment -> [ChatMarkdown.Block] in if case .prose(let blocks) = segment { blocks } else { [] } }
        var least = [ChatReading: Double]()
        let (host, window) = stand("Words", .standard)
        defer { window.contentView = nil; window.close() }
        guard let view = parts(host, ChatProseTextView.self).first, let layout = view.layoutManager as? ChatProseLayout, let container = view.textContainer else { return check(false, "It is drawn by a text view") }
        for round in 0 ..< 60 where round < 6 || least.values.contains(where: { $0 > (least[.plain] ?? 0) * 1.1 }) {
            for reading in ChatReading.allCases {
                let style = ChatProse.Style(reading: reading)
                let took = spent {
                    container.lineFragmentPadding = ChatProse.edge(style)
                    view.show(style.look.line, sign: style.look.sign, size: style.size)
                    view.textStorage?.setAttributedString(ChatProse.attributed(blocks, style: style))
                    layout.ensureLayout(for: container)
                    view.setFrameSize(NSSize(width: 640, height: 1_000))
                    if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: rep) }
                }
                least[reading] = min(least[reading] ?? .infinity, took)
            }
        }
        let plain = least[.plain] ?? 0
        print("LONG REPORT in each style: " + ChatReading.allCases.map { "\($0.name) \(((least[$0] ?? 0) * 10).rounded() / 10) ms" }.joined(separator: ", "))
        check(least.values.allSatisfy { $0 <= plain * 1.1 }, "No style takes a tenth longer than Plain")
    }

    // MARK: The styles

    @MainActor private static func stand(_ text: String, _ type: ChatType, width: CGFloat = 640, contrast: Bool = false) -> (host: NSHostingView<AnyView>, window: NSWindow) {
        let host = NSHostingView(rootView: AnyView(ChatMarkdownView(text: text).environment(\.chatType, type).frame(width: width)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 4_000), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return (host, window)
    }
    @MainActor private static func parts<Kind: NSView>(_ view: NSView, _ kind: Kind.Type) -> [Kind] { ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap { parts($0, kind) } }

    /// Where the lines of running text stand, from its view's top.
    @MainActor private static func lines(_ view: NSTextView) -> [(words: String, top: CGFloat, left: CGFloat, tall: CGFloat)] {
        guard let layout = view.layoutManager, let container = view.textContainer else { return [] }
        layout.ensureLayout(for: container)
        var all: [(String, CGFloat, CGFloat, CGFloat)] = []
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { rect, used, _, glyphs, _ in
            let words = (view.string as NSString).substring(with: layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
            all.append((words.trimmingCharacters(in: .newlines), rect.minY + layout.location(forGlyphAt: glyphs.location).y, used.minX, rect.height))
        }
        return all
    }

    @MainActor private static func readingMeasures() {
        let short = "# Head\n\nWords.\n\n- One\n- Two with `code`\n\n## Part\n\n- **Title**\n  under it\n- Other\n  - deep\n  - deeper\n\n1. First\n2. Second\n\n> Quoted"
        var tops: [[CGFloat]] = []
        for reading in ChatReading.allCases {
            let (host, window) = stand(short, ChatType(reading: reading))
            defer { window.contentView = nil; window.close() }
            guard let view = parts(host, ChatProseTextView.self).first else { return check(false, "Running text is drawn by a text view") }
            let all = lines(view), top = all.map(\.top)
            func at(_ end: String) -> CGFloat { all.first { $0.words.hasSuffix(end) }?.top ?? 0 }
            func from(_ one: String, _ other: String) -> CGFloat { at(other) - at(one) }
            let rooms = [from("Words.", "One"), from("One", "Two with code"), from("Title", "under it"), from("under it", "Other"), from("Other", "deep"), from("deep", "deeper"), from("deeper", "First"), from("First", "Second")]
            let due: [CGFloat] = [35, 28, 23, 36, 26, 25, 35, 28]
            check(rooms == due, "The room between the parts, \(reading.rawValue): \(rooms)")
            let left = Dictionary(all.map { ($0.words, $0.left) }) { one, _ in one }
            let edge = left["Words."] ?? 0
            check(left["under it"] == edge + 19 && left["◦\tdeep"] == edge + 21, "What goes on in an item begins where its words do, and a list in it too: \(left)")
            tops.append(top)
        }
        check(tops.count == ChatReading.allCases.count && zip(ChatReading.allCases, tops).allSatisfy { reading, own in zip(own, tops[0]).allSatisfy { reading.look.serif ? abs($0 - $1) <= 1 : $0 == $1 } }, "Every line stands at the same place in all, but for a point of headings with serifs: \(tops)")

        // Wide enough that no line breaks: then all breaks alike, and one text is as tall in all, at every size.
        var uneven: [String] = []
        for text in [report, Self.readingAnswer, longReport(200)] {
            for points in [11, 13, 16, 22] {
                let tall = ChatReading.allCases.map { reading -> CGFloat in
                    let (host, window) = stand(text, .beside(terminal: points, reading: reading), width: 6_000)
                    defer { window.contentView = nil; window.close() }
                    return host.fittingSize.height
                }
                if Set(tall).count > 1 { uneven.append("\(points) pt: \(tall)") }
            }
        }
        check(uneven.isEmpty, "A text whose lines break alike is as tall in every style: \(uneven)")

        // Code, a table and a quote stand in the item they belong to.
        let inside = "- One\n  ```sh\n  npm test\n  ```\n  | A | B |\n  |---|---|\n  | 1 | 2 |\n  > Quoted\n\n10. Ten\n    ```sh\n    npm i\n    ```"
        let (host, window) = stand(inside, .standard)
        defer { window.contentView = nil; window.close() }
        let code = parts(host, ChatCodeTextView.self).map { $0.convert($0.bounds, to: host).minX }, table = parts(host, ChatTableTextView.self).map { $0.convert($0.bounds, to: host).minX }
        check(code.count == 2 && code[0] == 19 + 12 && code[1] > 24 + 12 && code[1] < 34 + 12 && (table.first ?? 0) >= 19 && (table.first ?? 0) < 24, "Code and a table begin where the item's words do: \(code), \(table)")

        // Taller letters make no line taller.
        let (mixed, other) = stand("Words and more\n\nWords 👩‍🚀 and `code` ไทย หนังสือ", .standard)
        defer { other.contentView = nil; other.close() }
        let heights = Set(parts(mixed, ChatProseTextView.self).flatMap { lines($0).map(\.tall) }.map { $0 > 30 ? $0 - 13 : $0 })
        // The last one ends with its letters.
        check(heights == [22, 17], "Every line is as tall as the others, with code or other letters in it: \(heights)")
    }

    /// The inks read on the page and on a card, in light and dark, and with Increase Contrast each is as strong as the system's text was.
    @MainActor private static func readingInks() {
        func shade(_ colour: NSColor, _ dark: Bool) -> (Double, Double, Double, Double) {
            var found = (0.0, 0.0, 0.0, 0.0)
            NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                let own = colour.usingColorSpace(.sRGB) ?? .black
                found = (own.redComponent, own.greenComponent, own.blueComponent, own.alphaComponent)
            }
            return found
        }
        func light(_ colour: (Double, Double, Double)) -> Double {
            func part(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return 0.2126 * part(colour.0) + 0.7152 * part(colour.1) + 0.0722 * part(colour.2)
        }
        func ratio(_ ink: NSColor, on ground: NSColor, _ dark: Bool) -> Double {
            let (i, g) = (shade(ink, dark), shade(ground, dark))
            func over(_ one: Double, _ under: Double) -> Double { one * i.3 + under * (1 - i.3) }
            let (a, b) = (light((over(i.0, g.0), over(i.1, g.1), over(i.2, g.2))), light((g.0, g.1, g.2)))
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        let before = ChatColumn.strong
        defer { ChatColumn.strong = before }
        for strong in [false, true] {
            ChatColumn.strong = strong
            for dark in [false, true] {
                for (reading, look) in ChatReading.allCases.map({ ($0, $0.look) }) {
                    let page = ChatColumn.page.on(reading)
                    let inks: [(String, NSColor?)] = [("words", look.words), ("heading", look.heading), ("title", look.line.title), ("mark", look.mark), ("code", look.line.code.ink), ("link", look.line.link.ink),
                                                      ("cell", look.cells.words), ("head", look.cells.head)]
                    var found = inks.compactMap { name, ink in ink.map { ink in (name, min(ratio(ink, on: page, dark), ratio(ink, on: ChatColumn.card.on(reading), dark))) } }
                    if let ground = look.line.marker?.colour, let title = look.line.title { found.append(("title on its ground", ratio(title, on: ground, dark))) }
                    if reading == .paper, let ground = look.line.code.ground?.colour, let code = look.line.code.ink { found.append(("code on its ground", ratio(code, on: ground, dark))); found.append(("quiet", ratio(look.back, on: page, dark))) }
                    // The system's own blue is as strong as it is.
                    check(found.allSatisfy { $0.1 >= (strong && $0.0 != "link" ? 7 : 4.5) }, "The inks of \(reading.rawValue) read in \(dark ? "dark" : "light")\(strong ? " with Increase Contrast" : ""): \(found.map { "\($0.0) \(($0.1 * 10).rounded() / 10)" })")
                    // What is no letter: 3:1, as a sign.
                    let bar: NSColor? = switch look.sign { case .bar(let one), .rule(let one): one; case nil: nil }
                    let signs = [bar, look.line.code.ground?.frame, look.frame, look.cells.under, reading == .marker || reading == .ink ? look.line.link.line : nil].compactMap { $0.map { ratio($0, on: page, dark) } }
                    check(signs.allSatisfy { $0 >= 3 }, "So do its bars, rules, frames and lines: \(signs)")
                    if strong { check(ratio(look.words, on: page, dark) >= ratio(.labelColor, on: page, dark), "The words are at least as strong as the system's") }
                }
            }
        }
    }

    // MARK: One height, whatever the style

    /// The lines of the long reply break in every style where they do in Plain, but in those whose code has no ground, as it is narrower there.
    @MainActor private static func readingHeights() {
        let widths = Array(stride(from: 360, through: 680, by: 8)).map { CGFloat($0) }
        for text in [stylesReply, readingAnswer, stylesBold.joined(separator: "\n\n")] {
            for points in [TerminalFont.standard, 17] {
                let tall = ChatReading.allCases.map { reading -> [CGFloat] in
                    let (host, window) = stand(text, .beside(terminal: points, reading: reading), width: 360)
                    defer { window.contentView = nil; window.close() }
                    return widths.map { width in
                        host.rootView = AnyView(ChatMarkdownView(text: text).environment(\.chatType, .beside(terminal: points, reading: reading)).frame(width: width))
                        host.layoutSubtreeIfNeeded()
                        return host.fittingSize.height
                    }
                }
                for (reading, own) in zip(ChatReading.allCases, tall) {
                    let same = zip(own, tall[0]).count { $0 == $1 }, narrower = reading.look.line.code.ground == nil
                    check(same == widths.count || narrower, "\(reading.name) is as tall as Plain at \(same) of \(widths.count) widths, \(points) pt, \(Int(own[0])) to \(Int(own[own.count - 1])) points")
                }
            }
        }
    }

    // MARK: Grounds, bars and frames

    /// What the styles draw besides letters is where it belongs, and find's marks and a selection are the same over it as on the page.
    @MainActor private static func readingGrounds() {
        let text = "### Head\n\n**bold words** and `code` here\n\nMore **than these** there"
        func at(_ rep: NSBitmapImageRep, _ view: NSView, _ x: CGFloat, _ y: CGFloat) -> [Int] {
            let scale = CGFloat(rep.pixelsWide) / view.bounds.width, found = rep.colorAt(x: Int(x * scale), y: Int(y * scale))
            return [found?.redComponent, found?.greenComponent, found?.blueComponent, found?.alphaComponent].map { Int((($0 ?? 0) * 255).rounded()) }
        }
        for dark in [false, true] {
            /// A colour at a few places: over the words' own height beside "bold", at the bar, at the rule and at the frame of "code"; then beside a match and in a selection.
            func colours(_ reading: ChatReading, mark: ChatFindMark? = nil, selected: Bool = false) -> [String: [Int]] {
                let host = NSHostingView(rootView: AnyView(ChatMarkdownView(text: text).environment(\.chatType, ChatType(reading: reading)).environment(\.chatFindMark, mark).frame(width: 400)))
                host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
                let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                defer { window.contentView = nil; window.close() }
                host.layoutSubtreeIfNeeded()
                guard let view = parts(host, ChatProseTextView.self).first, let layout = view.layoutManager, let container = view.textContainer else { return [:] }
                func box(_ words: String) -> NSRect { layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: (view.string as NSString).range(of: words), actualCharacterRange: nil), in: container) }
                let bold = box("bold words"), code = box("code"), head = box("Head"), left = container.lineFragmentPadding
                if selected { view.setSelectedRange((view.string as NSString).range(of: "bold words and")) }
                guard let rep = drawn(view, dark) else { return [:] }
                let letter = layout.glyphIndexForCharacter(at: (view.string as NSString).range(of: "code").location), font = view.textStorage?.attribute(.font, at: (view.string as NSString).range(of: "code").location, effectiveRange: nil) as? NSFont
                // Where the ground of code begins.
                let top = layout.lineFragmentRect(forGlyphAt: letter, effectiveRange: nil).minY + layout.location(forGlyphAt: letter).y - (font?.ascender ?? 0) - 2
                // Between the two words, over the small letters.
                let middle = box("bold").maxX + 2, later = box("than these")
                return ["ground": at(rep, view, middle, bold.minY + 3), "later": at(rep, view, box("than").maxX + 2, later.minY + 3), "before": at(rep, view, bold.minX - 5, bold.minY + 3), "edge": at(rep, view, bold.minX - 1.5, bold.minY + 3),
                        "bar": left >= 12 ? at(rep, view, left - 10, head.minY + 10) : [0, 0, 0, 0], "rule": at(rep, view, 300, head.minY + 24.4), "frame": at(rep, view, code.midX, top + 0.6)]
            }
            let all = Dictionary(uniqueKeysWithValues: ChatReading.allCases.map { ($0, colours($0)) }), none = [0, 0, 0, 0]
            for (reading, found) in all {
                let look = reading.look
                check((found["ground"] != none) == (look.line.marker != nil) && (found["edge"] != none) == (look.line.marker != nil) && found["before"] == none, "Bold words stand on a ground in Marker, a little wider than they are, \(reading.name): \(found)")
                check(found["later"] == none, "but not those within a line: a small model has many, \(reading.name): \(found["later"] ?? [])")
                check((found["bar"] != none) == look.barred && (found["rule"] != none) == (reading == .ink), "A bar beside a heading in Marker, a rule under it in Ink, \(reading.name)")
            }
            check(all[.ink]?["frame"] != none && all[.ink]?["frame"] != all[.plain]?["frame"], "Code in Ink has a frame: \(all[.ink] ?? [:])")
            // The first match is "words", the chosen one or not.
            for chosen in [0, nil] {
                let mark = ChatFindMark(query: "bold words", current: chosen), plain = colours(.plain, mark: mark)
                for reading in ChatReading.allCases where reading.look.line.marker != nil {
                    let found = colours(reading, mark: mark)
                    check(found["ground"] == plain["ground"] && plain["ground"] != none && plain["ground"] != all[reading]?["ground"], "A match stands on find's own colour alone, \(reading.name)\(dark ? ", dark" : ""): \(found["ground"] ?? []) \(plain["ground"] ?? [])")
                }
            }
            // A chosen match is black on yellow, in a link too, whose ink is the style's otherwise.
            for reading in ChatReading.allCases {
                func ink(_ mark: ChatFindMark?) -> NSColor? {
                    let host = NSHostingView(rootView: AnyView(ChatMarkdownView(text: "See [cart.js](https://example.com/cart.js) now").environment(\.chatType, ChatType(reading: reading)).environment(\.chatFindMark, mark).frame(width: 400)))
                    host.frame = NSRect(x: 0, y: 0, width: 400, height: 100)
                    let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false
                    window.contentView = host
                    defer { window.contentView = nil; window.close() }
                    host.layoutSubtreeIfNeeded()
                    guard let view = parts(host, ChatProseTextView.self).first, let storage = view.textStorage else { return nil }
                    // What a text view draws a link with goes before what the text says.
                    return view.linkTextAttributes?[.foregroundColor] as? NSColor ?? storage.attribute(.foregroundColor, at: (view.string as NSString).range(of: "cart").location, effectiveRange: nil) as? NSColor
                }
                let chosen = ink(ChatFindMark(query: "cart", current: 0)), usual = ink(nil), look = reading.look
                check(chosen == .black && usual == (look.line.link.ink ?? look.words), "A chosen match in a link is black, and the link has its ink otherwise, \(reading.name): \(String(describing: chosen)) \(String(describing: usual))")
            }
            let plain = colours(.plain, selected: true), marker = colours(.marker, selected: true)
            check(plain["ground"] == marker["ground"] && plain["ground"] != none, "And a selection hides the ground\(dark ? ", dark" : ""): \(plain["ground"] ?? []) \(marker["ground"] ?? [])")
        }
    }

    // MARK: The page

    /// A reply that came word by word looks as one that was there at once. What is drawn below a line's letters, the line under a link and the
    /// ground of code, must not go as the text under it does: half a fence is words first, and then a block of its own.
    @MainActor private static func readingStream() async throws {
        let text = "First a line.\n\nSee [the docs](https://example.com/docs) and `code`:\n\n```swift\nlet total = 1\n```\n"
        func page(_ text: String, _ reading: ChatReading) -> AnyView {
            AnyView(ChatMarkdownView(text: text, streaming: true).environment(\.chatType, ChatType(reading: reading)).frame(width: 400, height: 220, alignment: .topLeading).background(Color.white))
        }
        /// What stands in the view's layers now, drawn by nobody anew.
        func stands(_ host: NSView) -> [UInt8] {
            let wide = 800, high = 440
            var bytes = [UInt8](repeating: 0, count: wide * high * 4)
            guard let layer = host.layer, let context = CGContext(data: &bytes, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
            context.scaleBy(x: 2, y: 2)
            layer.render(in: context)
            return bytes
        }
        for reading in [ChatReading.ink, .plain, .marker] {
            func window(_ first: String) -> (NSWindow, NSHostingView<AnyView>) {
                let host = NSHostingView(rootView: page(first, reading))
                host.frame = NSRect(x: 0, y: 0, width: 400, height: 220)
                host.appearance = NSAppearance(named: .aqua)
                host.wantsLayer = true
                let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                return (window, host)
            }
            func rest(_ window: NSWindow, _ host: NSView) async throws {
                for _ in 0 ..< 3 { host.layoutSubtreeIfNeeded(); window.displayIfNeeded(); CATransaction.flush(); try await Task.sleep(for: .milliseconds(6)) }
            }
            let (streamed, one) = window("First"), (whole, other) = window(text)
            defer { for window in [streamed, whole] { window.contentView = nil; window.close() } }
            try await rest(streamed, one)
            for end in stride(from: 8, to: text.count, by: 3) { one.rootView = page(String(text.prefix(end)), reading); try await rest(streamed, one) }
            one.rootView = page(text, reading)
            for _ in 0 ..< 10 { try await rest(streamed, one); try await rest(whole, other) }
            let came = stands(one), once = stands(other), ink = once.enumerated().filter { $0.offset % 4 != 3 && $0.element < 200 }.count
            let off = zip(came, once).filter { abs(Int($0) - Int($1)) > 40 }.count
            check(ink > 500 && came.count == once.count && off == 0, "A reply that streamed stands there as one that came at once, \(reading.name): \(off) of \(ink) differ")
        }
    }

    /// Half a fence is a line of words until its third mark comes, and then it goes. AppKit asks for that line's place alone to be drawn again,
    /// where the line under the link before it reaches in, and so the view asks for a little more.
    @MainActor private static func readingAgain() {
        // A text view of macOS's own, to hear what it is asked for before ours asks for more.
        final class Watched: NSTextView {
            var asked: [NSRect] = []
            override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout flag: Bool) { asked.append(rect); super.setNeedsDisplay(rect, avoidAdditionalLayout: flag) }
        }
        let storage = NSTextStorage(), layout = ChatProseLayout(), container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let view = Watched(frame: NSRect(x: 0, y: 0, width: 400, height: 120), textContainer: container), look = ChatReading.ink.look.line
        (layout.look, layout.size) = (look, 14)
        var shown = ChatShownText()
        let ours = ChatProseTextView(frame: view.frame), first = ChatProse.inline("See [the docs](https://example.com/docs) and `code`:", font: .systemFont(ofSize: 14), colour: .black, look: look), both = NSMutableAttributedString(attributedString: first)
        both.append(ChatProse.inline("\n``", font: .systemFont(ofSize: 14), colour: .black, look: look))
        shown.show(both, in: view)
        layout.ensureLayout(for: container)
        let line = layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        view.asked = []
        shown.show(first, in: view)
        layout.ensureLayout(for: container)
        let raw = view.asked.filter { !$0.isEmpty }.map(\.minY).min() ?? .greatestFiniteMagnitude, drawn = view.asked.filter { !$0.isEmpty }.map { ours.reach($0).minY }.min() ?? .greatestFiniteMagnitude
        check(view.string.hasSuffix("code:") && raw < .greatestFiniteMagnitude, "The half fence goes, and its place is to be drawn again: from \(raw), the line before it ends at \(line.maxY)")
        check(drawn <= line.maxY - 4, "and with it what the line before it draws under its letters: from \(drawn)")
    }

    /// In a chat in Paper what stands on the page is warm, and the same views anywhere else are as usual.
    @MainActor private static func readingPage() {
        let hues: [(String, ChatHue)] = [("page", ChatColumn.page), ("card", ChatColumn.card), ("inset", ChatColumn.inset), ("bubble", ChatColumn.bubble), ("over the page", ChatLift.ground)]
        for dark in [false, true] {
            func drawn(_ type: ChatType?) -> [[Int]] {
                let row = HStack(spacing: 0) { ForEach(hues.indices, id: \.self) { Rectangle().fill(hues[$0].1).frame(width: 20, height: 20) } }.background(ChatColumn.page)
                let host = NSHostingView(rootView: type.map { AnyView(row.environment(\.chatType, $0)) } ?? AnyView(row))
                host.frame = NSRect(x: 0, y: 0, width: 100, height: 20)
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                defer { window.contentView = nil; window.close() }
                host.layoutSubtreeIfNeeded()
                guard let rep = Self.drawn(host, dark) else { return [] }
                return hues.indices.map { at in
                    let found = rep.colorAt(x: Int((Double(at) + 0.5) / Double(hues.count) * Double(rep.pixelsWide)), y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB)
                    return [found?.redComponent, found?.greenComponent, found?.blueComponent].map { Int((($0 ?? 0) * 255).rounded()) }
                }
            }
            let usual = drawn(nil), paper = drawn(ChatType(reading: .paper))
            check(usual.count == hues.count && ChatReading.allCases.filter { $0 != .paper }.allSatisfy { drawn(ChatType(reading: $0)) == usual }, "Only Paper has another page\(dark ? ", dark" : ""): \(usual)")
            check(usual.allSatisfy { abs($0[0] - $0[2]) <= 4 } && paper.count == hues.count && paper.allSatisfy { $0[0] > $0[1] && $0[1] > $0[2] && $0[0] - $0[2] >= 6 }, "Its grounds are all warm\(dark ? ", dark" : ""): \(paper)")
            // They keep their order: a card and what lies over the page are lighter than it, and what is set into it is darker on a light page.
            let tones = paper.map { $0.reduce(0, +) }
            check(tones[1] > tones[0] && tones[4] >= tones[1] && (dark ? tones[2] > tones[0] && tones[3] > tones[2] : tones[2] < tones[0] && tones[3] < tones[2]), "And stand to each other as the usual ones do\(dark ? ", dark" : ""): \(tones)")
        }
    }

    // MARK: Links

    /// A view's own drawing, dark or light, on nothing.
    @MainActor private static func drawn(_ view: NSView, _ dark: Bool) -> NSBitmapImageRep? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.appearance?.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
        return rep
    }
    /// How much of a line across the view from `left` to `right` is drawn, with `y` from its top.
    @MainActor private static func filled(_ rep: NSBitmapImageRep, _ view: NSView, y: CGFloat, from left: CGFloat, to right: CGFloat) -> [Bool] {
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        return (Int((left * scale).rounded(.up)) ..< Int(right * scale)).map { (rep.colorAt(x: $0, y: Int((y * scale).rounded()))?.alphaComponent ?? 0) > 0.3 }
    }

    /// A link has a line under it wherever the model's words are drawn, so that it never hangs on its colour alone.
    @MainActor private static func readingLinks() {
        for reading in ChatReading.allCases {
            for secondary in [false, true] {
                let type = ChatType(reading: reading), words = "Now [cart.main](https://example.com/c) and on\n\n| A |\n|---|\n| [cart.main](https://example.com/c) |"
                let host = NSHostingView(rootView: AnyView(ChatMarkdownView(text: words, secondary: secondary).environment(\.chatType, type).frame(width: 400)))
                host.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
                let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                defer { window.contentView = nil; window.close() }
                host.layoutSubtreeIfNeeded()
                let views = parts(host, ChatProseTextView.self)
                check(views.count == 2, "The words and a table")
                for (view, dark) in views.flatMap({ [($0, false), ($0, true)] }) {
                    guard let rep = drawn(view, dark), let layout = view.layoutManager, let container = view.textContainer else { return check(false, "It draws") }
                    let link = (view.string as NSString).range(of: "cart.main"), glyphs = layout.glyphRange(forCharacterRange: link, actualCharacterRange: nil)
                    let box = layout.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
                    let line = layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil), base = view.textContainerOrigin.y + line.minY + layout.location(forGlyphAt: glyphs.location).y
                    let size = (view.textStorage?.attribute(.font, at: link.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 14, y = base + size * 3 / 14 + 0.4
                    let under = filled(rep, view, y: y, from: box.minX + 1, to: box.maxX - 1), before = filled(rep, view, y: y, from: box.minX - 3, to: box.minX - 1)
                    check(under.allSatisfy { $0 } && !before.contains(true), "A line under a link and no further, \(reading.name)\(secondary ? ", words that stand back" : "")\(view is ChatTableTextView ? ", in a table" : "")\(dark ? ", dark" : ""): \(under.filter { $0 }.count) of \(under.count)")
                }
            }
        }
        // Where a letter comes down to it, it leaves room.
        let (host, window) = stand("[pppp](https://example.com/c)", .standard)
        defer { window.contentView = nil; window.close() }
        guard let view = parts(host, ChatProseTextView.self).first, let rep = drawn(view, false), let layout = view.layoutManager else { return check(false, "It draws") }
        let base = layout.location(forGlyphAt: 0).y, across = filled(rep, view, y: base + 3.4, from: ChatProse.edge(ChatProse.Style()), to: ChatProse.edge(ChatProse.Style()) + layout.location(forGlyphAt: 3).x)
        let turns = zip(across, across.dropFirst()).count { $0 != $1 }
        check(turns >= 6 && across.contains(true), "It leaves room for the letters that come down to it: \(turns)")
    }

    // MARK: Copied and found

    @MainActor private static func readingCopies() throws {
        let text = "- **One**\n  under it\n  - deep\n- [x] Done\n\n9. Nine\n10. Ten\n\n> Said\n> - so"
        let (host, window) = stand(text, ChatType(reading: .colour))
        defer { window.contentView = nil; window.close() }
        guard let view = parts(host, ChatProseTextView.self).first else { return check(false, "Running text is drawn by a text view") }
        view.setSelectedRange(NSRange(location: 0, length: (view.string as NSString).length))
        let board = NSPasteboard(name: NSPasteboard.Name("shellstar-checks-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        let copied = view.writeSelection(to: board, types: view.writablePasteboardTypes)
        check(copied && board.string(forType: .string) == "•\tOne\nunder it\n◦\tdeep\n☑\tDone\n9.\tNine\n10.\tTen\nSaid\n•\tso", "A selection across lists has the words with their marks, in order: \(board.string(forType: .string) ?? "")")
        check(ChatMarkdown.segments(text).compactMap(\.searchable) == [view.string], "Find and the index have the same words")
    }
}

/// Blocks that stand in nothing, as the checks write them.
extension ChatMarkdown.Block {
    static func paragraph(_ words: String) -> Self { Self(kind: .paragraph(words)) }
    static func heading(_ level: Int, _ words: String) -> Self { Self(kind: .heading(level, words)) }
    static func code(_ code: String) -> Self { Self(kind: .code(code)) }
    static func table(_ header: [String], _ rows: [[String]]) -> Self { Self(kind: .table(header, rows)) }
}
