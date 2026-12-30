import AppKit
import SwiftUI

// Your Own as a file: what is read of it and what is said of a mistake, that every name in it changes what is drawn, that a theme can't hide what an agent
// asks, and the folder of them with all that Settings does there. Part of SHELLSTAR_TEST_ONLY=reading, and alone with SHELLSTAR_TEST_ONLY=themes.

extension Tests {
    @MainActor static func themes(_ root: URL) async throws {
        themeText()
        themeSays()
        themeKept()
        themeWhole()
        themeGrounds()
        themeNames()
        themeTurned()
        themePapers()
        try await themeAsks()
        try themePublished()
        try themeTakers()
        themeRows()
        try await themeFolder(root)
        try await themeWatched(root)
        try await themePage(root)
        try await themeOpen(root)
        try await themeHostile(root)
    }

    /// A colour that is hard to read has a button under it. Its row keeps the height for that, however little room the page has left.
    @MainActor private static func themeRows() {
        func height(_ ink: UInt32, room: CGFloat) -> CGFloat {
            NSHostingController(rootView: ReadingInkRow(part: .link, ink: ink, dark: false, page: ChatInks.page) { _ in }).sizeThatFits(in: CGSize(width: 480, height: room)).height
        }
        let pale = height(0x9CC9FF, room: 900), dark = height(0x000000, room: 900)
        check(pale > dark + 10, "The button takes a line of its own: \(pale) and \(dark)")
        check(height(0x9CC9FF, room: 20) == pale && height(0x000000, room: 20) == dark, "The rows don't lie on one another: \(height(0x9CC9FF, room: 20)) of \(pale)")
    }

    private static func mistake(_ text: String) -> String? {
        do throws(ThemeJSON.Mistake) { _ = try ThemeFile(text); return nil } catch { return ThemeFile.Note(line: error.line, words: error.words).text }
    }
    private static func read(_ text: String) -> ThemeFile? { try? ThemeFile(text) }

    /// What makes a file unreadable is said with its line, and what people write all the same is read.
    @MainActor private static func themeText() {
        let cases: [(String, String)] = [
            ("{\n  \"base\": \"ink\"\n  \"name\": \"A\"\n}", "Line 2: a comma is missing"),
            ("{\n  \"spacing\": {\n    \"line\": 24,\n    \"paragraph\": 10\n\n    \"listItem\": 4\n  }\n}", "Line 4: a comma is missing"),
            ("{\n  \"base\" \"ink\"\n}", "Line 2: a colon is missing after “base”"),
            ("{\n  \"name\": \"A\n}", "Line 2: a quotation mark is missing"),
            ("{\n  \"base\": ink\n}", "Line 2: “ink” has to stand in straight quotation marks"),
            ("{\n  “base”: \"ink\"\n}", "Line 2: ““base”” has to stand in straight quotation marks"),
            ("{\n  \"colours\": {\n    \"page\": #FFFFFF\n  }\n}", "Line 3: “#FFFFFF” has to stand in straight quotation marks"),
            ("{\n  \"spacing\": {\n    \"line\": 24\n", "Line 3: the “{” of line 2 is never closed: a “}” is missing"),
            ("{\n  \"sizes\": { \"headings\": [1.2, 1.1 }\n}", "Line 2: a “}” stands where a “]” has to"),
            ("{\n  \"version\": 1,,\n}", "Line 2: there is a comma too many"),
            ("{\n  \"sizes\": { \"code\": 0,9 }\n}", "Line 2: “9” has to stand in straight quotation marks"),
            ("{\n  \"sizes\": { \"code\": 1.2.3 }\n}", "Line 2: “1.2.3” isn’t a number as JSON has it"),
            ("{\n  \"base\":\n}", "Line 2: a value is missing"),
            ("[1]", "Line 1: a theme begins with “{”"), ("", "Line 1: the file is empty"), ("  \n ", "Line 1: the file is empty"),
            ("{}\n{}", "Line 2: something stands after the last “}”"),
            (String(repeating: "{\"a\":", count: 5_000), "Line 1: there are too many brackets in one another"),
        ]
        for (text, due) in cases { check(mistake(text) == due, "“\(due)”: \(mistake(text) ?? "read")") }
        // Comments, a comma after the last value, a mark some editors put first, Windows' line ends and letters by their number.
        let loose = "\u{FEFF}{\r\n  // mine\r\n  \"name\": \"\\u0160koda \\ud83c\\udf19\", /* two\r\n lines */ \"base\": \"ink\",\r\n  \"spacing\": { \"line\": 24, },\r\n}\r\n"
        check(read(loose).map { $0.name == "Škoda 🌙" && $0.values.base == .ink && $0.values.given == [.line: .number(24)] && $0.notes.isEmpty } == true, "Comments and a last comma are let through: \(String(describing: read(loose)?.values)) \(mistake(loose) ?? "")")
        check(mistake("{\n  // mine\n  /* a\n b */\n  \"name\" 1\n}") == "Line 5: a colon is missing after “name”", "And their lines are counted")
    }

    /// Whatever doesn't count, or not as it is written, is said with its line, and the rest of the file counts.
    @MainActor private static func themeSays() {
        func notes(_ lines: String) -> [String] { read("{\n" + lines + "\n}")?.notes.map(\.text) ?? ["unread: " + (mistake("{\n" + lines + "\n}") ?? "")] }
        let cases: [(String, [String])] = [
            ("\"spacing\": { \"lin\": 24 }", ["Line 2: “lin” isn’t a name that counts here. Did you mean “line”?"]),
            ("\"colours\": { \"zebra\": \"#FFF\" }", ["Line 2: “zebra” isn’t a name that counts here."]),
            ("\"page\": \"#FFFFFF\"", ["Line 2: “page” belongs in “colours”."]),
            ("\"colours\": { \"headingFont\": \"serif\" }", ["Line 2: “headingFont” isn’t a name that counts here."]),
            ("\"spacing\": { \"line\": 90 }", ["Line 2: “line” goes from 18 to 40, so 40 is used."]),
            ("\"spacing\": { \"line\": \"wide\" }", ["Line 2: “line” needs a number from 18 to 40."]),
            ("\"sizes\": { \"headings\": [1.2, 9] }", ["Line 2: “headings” goes from 0.8 to 2.5, so 2.5 is used."]),
            ("\"weights\": { \"bold\": \"fat\" }", ["Line 2: “bold” needs one of: light, regular, medium, semibold, bold, heavy."]),
            ("\"base\": \"own\"", ["Line 2: “base” needs one of: plain, colour, marker, ink, paper."]),
            ("\"headingSign\": \"star\"", ["Line 2: “headingSign” needs one of: none, bar, rule."]),
            ("\"fonts\": {\n\"words\": \"No Such Font 1\" }", ["Line 3: The font “No Such Font 1” isn’t installed here. The style’s own is used."]),
            ("\"fonts\": { \"words\": \"https://example.com/a.ttf\" }", ["Line 2: The font “https://example.com/a.ttf” isn’t installed here. The style’s own is used."]),
            ("\"colours\": { \"code\": \"green\" }", ["Line 2: “green” isn’t a colour. One is written as “#6236C9”."]),
            ("\"colours\": { \"code\": \"#11223380\" }", ["Line 2: “#11223380” isn’t a colour. One is written as “#6236C9”."]),
            ("\"colours\": { \"code\": 7 }", ["Line 2: “code” needs a colour such as “#6236C9”, or one for “light” and one for “dark”."]),
            ("\"colours\": { \"page\": \"none\" }", ["Line 2: “page” can’t be left out. It needs a colour."]),
            ("\"colours\": { \"code\": { \"light\": \"#000000\", \"night\": \"#FFFFFF\" } }", ["Line 2: “night” isn’t a name that counts here. Did you mean “light”?"]),
            ("\"colours\": { \"quote\": { \"light\": \"#EEEEEE\", \"dark\": \"#CCCCCC\" } }", ["Line 2: “quote” is hard to read in light windows."]),
            ("\"syntax\": { \"comment\": \"#808080\" }", ["Line 2: “comment” is hard to read in light and in dark windows."]),
            ("\"colours\": { \"page\": \"#777777\" }", ["Line 2: “page” is too dark for light windows: the app’s own words couldn’t be read on it. The nearest that isn’t is used.",
                                                        "Line 2: “page” is too light for dark windows: the app’s own words couldn’t be read on it. The nearest that isn’t is used."]),
            ("\"version\": 2", ["Line 2: It was made for a newer Shellstar. What this one knows of it is used."]), ("\"version\": \"1\"", ["Line 2: “version” needs the number 1."]),
            ("\"name\": 7", ["Line 2: “name” needs a name in quotation marks."]), ("\"colours\": \"#FFF\"", ["Line 2: “colours” needs its values between “{” and “}”."]),
            ("\"base\": \"ink\",\n\"base\": \"paper\"", ["Line 2: “base” is there twice. The last one counts."]),
            ("\"colors\": { \"code\": \"#000\" },\n\"colours\": { \"link\": \"#00F\" }", ["Line 2: “colors” is there twice. The last one counts.", "Line 3: “link” is hard to read"]),
        ]
        for (text, due) in cases {
            let said = notes(text)
            // The four of the rows in Settings say there that they are hard to read.
            check(due.last?.hasSuffix("hard to read") == true ? said == [due[0]] : said == due, "\(due[0]) \(said == due ? "" : "\(said)")")
        }
        let american = read("{ \"base\": \"color\", \"colors\": { \"code\": \"#0A6\", \"codeGround\": null, \"linkLine\": \"none\", \"headings\": \"auto\" } }")
        check(american?.values == ChatThemeValues(base: .colour, given: [.code: .pair(.init(light: 0x00AA66, dark: 0x00AA66)), .codeGround: .none, .linkLine: .none]) && american?.notes.isEmpty == true, "Color and colors are taken, three figures, null and auto too: \(String(describing: american?.values))")
        check(read("{ \"$schema\": 7, \"colours\": { \"code\": { \"dark\": \"#FFFFFF\" } } }").map { $0.notes.isEmpty && $0.values.given == [.code: .pair(.init(light: 0x1A7431, dark: 0xFFFFFF))] } == true, "The half that isn't there is the style's, and a schema is let through")
        let rest = read("{ \"base\": \"ink\", \"zebra\": 1, \"spacing\": { \"line\": 90, \"paragraph\": 20 } }")
        check(rest?.values == ChatThemeValues(base: .ink, given: [.line: .number(40), .paragraph: .number(20)]), "The rest of a file with mistakes counts")
        check(ThemeFile.clean("a\u{202E}b\nc\u{0}\t  d") == "a b c d" && ThemeFile.clean(String(repeating: "x", count: 90)).count == 60, "A name is a line without signs that turn it")
        // A line for each thing, also of a file that is nothing but mistakes.
        let many = "{ \"syntax\": {" + (0 ..< 900).map { "\"n\($0)\": 1" }.joined(separator: ", ") + "} }", began = Date()
        check(read(many)?.notes.count == 900 && Date().timeIntervalSince(began) < 2, "Nine hundred unknown names are said: \(Date().timeIntervalSince(began)) s")
    }

    /// Another colour is written where it stands, and all else stays as the person wrote it.
    @MainActor private static func themeKept() {
        let was = ChatInks.standard
        var next = was
        next.code = .init(light: 0x112233, dark: 0xDDEEFF)
        func put(_ text: String) -> String? { try? ThemeFile.putting(next, where: was, in: text) }
        let pair = "{ \"light\": \"#112233\", \"dark\": \"#DDEEFF\" }"
        let mine = "{\n\t// my theme\n\t\"colors\" : {\n\t\t\"code\": \"#0A6\", // green\n\t\t\"zebra\": 1.50\n\t},\n\t\"spacing\": { \"line\":24 }\n}\n"
        check(put(mine) == mine.replacingOccurrences(of: "\"#0A6\"", with: pair), "Comments, order, room and a number's own way stay: \(put(mine) ?? "nil")")
        check(put("{\n  \"colours\": {\n    \"link\": \"#00F\"\n  }\n}") == "{\n  \"colours\": {\n    \"link\": \"#00F\",\n    \"code\": \(pair)\n  }\n}", "What isn't there yet comes on a line of its own")
        check(put("{\n  \"colours\": {\n    \"link\": \"#00F\", // blue, mine\n  }\n}") == "{\n  \"colours\": {\n    \"link\": \"#00F\", // blue, mine\n    \"code\": \(pair),\n  }\n}", "Also after a last comma, and a note stays where it was")
        check(put("{\n  \"colours\": {\n    \"link\": \"#00F\" // blue\n  }\n}") == "{\n  \"colours\": {\n    \"link\": \"#00F\", // blue\n    \"code\": \(pair)\n  }\n}", "Without that comma too")
        check(put("{ \"colours\": { \"link\": \"#00F\" } }") == "{ \"colours\": { \"link\": \"#00F\", \"code\": \(pair) } }", "and in one line where the file has one")
        check(put("{\n    \"base\": \"ink\"\n}") == "{\n    \"base\": \"ink\",\n    \"colours\": {\n        \"code\": \(pair)\n    }\n}", "A group that isn't there is made: \(put("{\n    \"base\": \"ink\"\n}") ?? "nil")")
        check(put("{}") == "{\n  \"colours\": {\n    \"code\": \(pair)\n  }\n}" && put("{ \"colours\": {} }").flatMap(read)?.theme.inks.code == next.code, "And in an empty one")
        for text in [mine, "{}", "{ \"colours\": {} }", "{ \"base\": \"paper\", \"colours\": { \"code\": \"auto\" } }", ThemeFile.whole(.paper, name: "P")] { check(put(text).flatMap(read)?.theme.inks.code == next.code, "It is read as it was meant") }
        check(put("{ \"base\": }") == nil, "A file that can't be read isn't written in")
        check((try? ThemeFile.naming("A \"B\"", in: mine)).flatMap(read)?.name == "A \"B\"", "A name with quotation marks")
        let far = "{ \"$schema\": \"https://example.com/a\", \"base\": \"ink\", \"$schema\": \"http://example.com/b\" }"
        check((try? ThemeFile.pointing(far)).map { !$0.contains("example.com") && $0.components(separatedBy: ThemeFile.schema).count == 3 } == true, "No address in it leads anywhere but to the app's own")
    }

    /// The file with everything in it says what the style is, and changes nothing of it.
    @MainActor private static func themeWhole() {
        for reading in ThemeFile.bases {
            let ready = ChatTheme.ready(reading), text = ThemeFile.whole(ready, name: "All of it"), file = read(text)
            check(file.map { $0.notes.isEmpty && $0.name == "All of it" && $0.values.base == reading } == true, "\(reading.name), written whole, is read without a word: \(file?.notes.map(\.text) ?? [mistake(text) ?? ""])")
            // Three go with other colours until they have their own.
            check(file.map { $0.values.given.count == ChatThemePart.allCases.count - 3 } == true && text.utf8.count < 8_000, "Everything there is stands in it: \(file?.values.given.count ?? 0) of \(ChatThemePart.allCases.count)")
            guard let theme = file?.theme else { continue }
            for dark in [false, true] { check(themeDrawn(ChatType(theme: theme), dark) == themeDrawn(ChatType(theme: ready), dark), "\(reading.name) by its file is drawn as the style itself, to the pixel\(dark ? ", dark" : "")") }
            check(ThemeFile.whole(theme, name: "All of it") == text, "And written again as it was")
        }
        var inks = ChatInks.standard
        inks.heading = ChatInks.row[3].pair
        let own = ChatTheme.own(inks)
        check(read(ThemeFile.whole(own, name: "A"))?.theme.inks == inks && read(ThemeFile.whole(own, name: "A"))?.values.base == .colour, "The four colours go into the file")
        check(own == .own(inks) && own != .standard && ChatTheme.own(own.values).look.heading === own.look.heading, "The same values are the same theme, whose text isn't laid out again")
        for step in 0 ..< 200 {
            var other = inks
            other.code.light = UInt32(step)
            _ = ChatTheme.own(other)
            if ChatTheme.own(inks) !== own { check(false, "The one in use stays while the picker goes through others: \(step)"); break }
        }
        check(own.values.with(.standard, where: inks) == ChatTheme.standard.values, "And one colour changed is one value changed")
    }

    /// A page that is neither light nor dark becomes one that is, and what the app itself says can be read on every ground a theme gives.
    @MainActor private static func themeGrounds() {
        func light(_ parts: [Double]) -> Double { zip(parts, [0.2126, 0.7152, 0.0722]).reduce(0) { $0 + ($1.0 <= 0.04045 ? $1.0 / 12.92 : pow(($1.0 + 0.055) / 1.055, 2.4)) * $1.1 } }
        func drawn(_ colour: NSColor, _ dark: Bool, over ground: [Double]) -> [Double] {
            var parts = ground
            NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                guard let own = colour.usingColorSpace(.sRGB) else { return }
                parts = zip([own.redComponent, own.greenComponent, own.blueComponent], ground).map { Double($0) * Double(own.alphaComponent) + $1 * (1 - Double(own.alphaComponent)) }
            }
            return parts
        }
        func ratio(_ one: [Double], _ other: [Double]) -> Double { let (a, b) = (light(one), light(other)); return (max(a, b) + 0.05) / (min(a, b) + 0.05) }
        let inks: [(String, NSColor)] = [("words", .labelColor), ("secondary", ChatInk.secondaryColor), ("warning", ChatInk.warningColor), ("critical", ChatInk.criticalColor), ("chosen", ChatInk.chosenColor)]
        let hues = [("page", ChatColumn.page), ("card", ChatColumn.card), ("output", ChatColumn.inset), ("popover", ChatLift.ground)]
        var seed: UInt64 = 7
        func any() -> UInt32 { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return UInt32(seed >> 40) & 0xFFFFFF }
        var weak: [String] = [], asked = 0
        for at in 0 ..< 60 {
            // At the ends and in the middle too, and each of them alone.
            let pick: () -> ChatThemeValues.Value = { .pair(.init(light: at == 0 ? 0 : at == 1 ? 0x808080 : any(), dark: at == 0 ? 0xFFFFFF : at == 1 ? 0x808080 : any())) }
            let grounds: [ChatThemePart] = at % 3 == 0 ? [.page] : at % 3 == 1 ? [.card, .output] : [.page, .card, .output, .bubble]
            var given = Dictionary(uniqueKeysWithValues: grounds.map { ($0, pick()) })
            // All else would hide what is asked, if it could.
            for part in ChatThemePart.allCases where part.isColour && !part.isGround { given[part] = given[grounds[0]] }
            (given[.wordsSize], given[.blockSize], given[.codeFont]) = (.number(0.7), .number(0.7), .face(.family("Zapfino")))
            let theme = ChatTheme.own(ChatThemeValues(base: ThemeFile.bases[at % ThemeFile.bases.count], given: given)), card = theme.asked
            for dark in [false, true] {
                let page = drawn(ChatColumn.page.on(theme), dark, over: [0, 0, 0]), type = ChatType(theme: card)
                for (name, hue) in hues {
                    let ground = drawn(hue.on(theme), dark, over: page)
                    for under in [ground, drawn(NSColor(ChatColumn.askingGround), dark, over: ground)] { for (ink, colour) in inks where ratio(drawn(colour, dark, over: under), under) < 4.5 { weak.append("\(ink) on \(name) \(at) \(dark)") } }
                    // What is asked: the words of a plan, a command, and the lines of a change.
                    let own: [NSColor?] = [card.look.words, card.look.line.title, card.look.heading, card.look.back] + [card.look.line.code.ink, card.look.line.link.ink, card.syntax.plain]
                    for colour in own.compactMap(\.self) where ratio(drawn(colour, dark, over: ground), ground) < 3 { weak.append("asked on \(name) \(at) \(dark): \(ratio(drawn(colour, dark, over: ground), ground))") }
                }
                if type.said == 14 && type.code == 12 && card.syntax.face == .mono && card.look.line.face == .system { asked += 1 }
                if drawn(ChatColumn.page.on(card), dark, over: [0, 0, 0]) != page { weak.append("another page \(at)") }
                let bubble = drawn(ChatColumn.bubble.on(theme), dark, over: page)
                if ratio(drawn(.labelColor, dark, over: bubble), bubble) < 4.5 || ratio(drawn(ChatInk.secondaryColor, dark, over: bubble), bubble) < 4.5 { weak.append("bubble \(at) \(dark)") }
            }
        }
        check(weak.isEmpty, "The app's words can be read on every page, card and output that a theme gives: \(weak.prefix(5))")
        check(asked == 120, "And what is asked has the app's own letters in their own sizes: \(asked)")
        let fine = ChatTheme.own(ChatThemeValues(given: [.page: .pair(.init(light: 0xFDF6E3, dark: 0x002B36))]))
        check(fine.page == .init(light: 0xFDF6E3, dark: 0x002B36) && fine.mended.isEmpty, "A page that is light and dark enough is as it was given")
        check(ChatReading.allCases.filter { $0 != .own }.allSatisfy { ChatTheme.ready($0).asked === ChatTheme.ready($0) }, "The ready styles' cards are as they were")
    }

    // MARK: Every name

    /// Words with everything in them that a theme has a name for, on its page and beside what stands there.
    private struct ThemeSample: View {
        static let words = """
            # A title

            ## A heading

            Words with **bold ones**, `code` and [a link](https://example.com), long enough that they go on in a second line of the column, however wide it is made here, and a little further than that so that it shows.

            **Bold at the start** of a second paragraph.

            - An item
              - One in it
              - Another
            - The next

            > Quoted words

            ### Another heading

            | Head | Other |
            |---|---|
            | cell `a` | **b** |

            ```swift
            @objc let name: String = call(1) // comment
            ```

            ```html
            <p class="a">b</p>
            ```

            ```json
            { "key": 1 }
            ```

            ```diff
            @@ -1 +1 @@
            -was
            +is
            ```
            """
        let type: ChatType

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                ChatMarkdownView(text: Self.words)
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 8).fill(ChatColumn.card).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(ChatColumn.line)).frame(width: 90, height: 40)
                    RoundedRectangle(cornerRadius: 8).fill(ChatColumn.bubble).frame(width: 90, height: 40)
                    Rectangle().fill(ChatLift.ground).frame(width: 90, height: 40)
                }
            }
            .frame(maxWidth: type.theme.column).frame(width: 900).padding(16).background(ChatColumn.page).environment(\.chatType, type)
        }
    }
    @MainActor private static func themeDrawn(_ type: ChatType, _ dark: Bool) -> Data? {
        let host = NSHostingView(rootView: ThemeSample(type: type).environment(\.colorScheme, dark ? .dark : .light)), appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        (window.appearance, window.isReleasedWhenClosed, window.contentView) = (appearance, false, host)
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        appearance?.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        return rep.tiffRepresentation
    }

    /// Each name of the file, changed alone, changes what is drawn, in light and in dark. A name that is forgotten somewhere falls here.
    @MainActor private static func themeNames() {
        func other(_ part: ChatThemePart) -> String {
            switch part.kind {
            case .font: "\"serif\""
            case .weight: part == .boldWeight ? "\"heavy\"" : part == .wordsWeight ? "\"medium\"" : "\"light\""
            case .sign: "\"rule\""
            case .number(let range, _): ThemeFile.figure(part == .columnWidth ? 700 : range.upperBound)
            case .numbers: "[1.6, 1.3, 1.2]"
            // Seen on both pages, as an ink and as a ground: near the page for grounds, which have to stay light and dark.
            case .colour: part.isGround || [.codeGround, .boldGround].contains(part) ? "{ \"light\": \"#F6E8D0\", \"dark\": \"#1A2C22\" }" : "{ \"light\": \"#B00040\", \"dark\": \"#FF80A0\" }"
            }
        }
        // These need another name to be there: the bar for its colour, and a wide column for the drawing that shows it.
        for part in ChatThemePart.allCases {
            func text(_ value: String?) -> String {
                var groups: [String: [String]] = [:]
                if part == .headingSignColour { groups[""] = ["\"headingSign\": \"bar\""] }
                if let value { groups[part.group ?? "", default: []].append("\"\(part.name)\": \(value)") }
                return "{ " + (groups[""] ?? []).joined() + (groups[""] != nil && groups.count > 1 ? ", " : "") + groups.filter { $0.key != "" }.map { "\"\($0.key)\": { \($0.value.joined(separator: ", ")) }" }.joined(separator: ", ") + " }"
            }
            guard let usual = read(text(nil)), let changed = read(text(other(part))) else { check(false, "\(part.rawValue) can be read: \(mistake(text(other(part))) ?? "")"); continue }
            check(changed.values.given[part] != nil && changed.notes.isEmpty, "\(part.rawValue) counts: \(changed.notes.map(\.text))")
            for dark in [false, true] {
                let was = themeDrawn(ChatType(theme: usual.theme), dark), now = themeDrawn(ChatType(theme: changed.theme), dark)
                check(was != nil && now != nil && was != now, "\(part.rawValue) alone changes what is drawn\(dark ? ", dark" : "")")
            }
            // The guess at a row, the text that is laid out and the colours of code are kept by the theme.
            check(usual.theme != changed.theme && ChatType(theme: usual.theme) != ChatType(theme: changed.theme) && (part.group != "syntax" && part != .codeFont || usual.theme.syntax != changed.theme.syntax), "\(part.rawValue) is told apart in what is kept")
        }
        // A title is as the headings are until a file says it, and then stays as it is said. The sizes of headings begin with the second level.
        func look(_ text: String) -> ChatLook { read(text)?.theme.look ?? .plain }
        let both = look("{ \"fonts\": { \"headings\": \"serif\" }, \"sizes\": { \"headings\": [1.5, 1.2] }, \"weights\": { \"headings\": \"heavy\" }, \"colours\": { \"headings\": \"#B00040\" } }")
        check(both.letters(20, title: true) == both.letters(20) && both.face == .serif && both.headings == [21, 21, 16.75] && both.headed == .heavy && both.title.ink == nil, "A title goes with the headings: \(both.headings)")
        let alone = look("{ \"fonts\": { \"title\": \"serif\" }, \"sizes\": { \"title\": 2 }, \"weights\": { \"title\": \"light\" }, \"colours\": { \"title\": \"#B00040\" } }")
        check(alone.face == .system && alone.title.face == .serif && alone.headings == [28, 15, 15, 14] && alone.headed == .bold && alone.title.weight == .light && alone.heading === ChatLook.colour.heading && alone.title.ink != nil, "One of its own leaves them as they are: \(alone.headings)")
        let said = look("{ \"fonts\": { \"title\": \"system\", \"headings\": \"serif\" }, \"sizes\": { \"title\": 1.07, \"headings\": [2] }, \"weights\": { \"title\": \"bold\", \"headings\": \"light\" } }")
        check(said.title.face == .system && said.headings == [15, 28] && said.title.weight == .bold, "Said as the style has it, it stays so when the headings change: \(said.headings)")
        check(alone.titled && said.titled && !both.titled && ThemeFile.bases.allSatisfy { !$0.look.titled }, "The preview in Settings has a title where it is otherwise than the headings")
        for base in ThemeFile.bases {
            let link = look("{ \"base\": \"\(base.rawValue)\", \"colours\": { \"link\": \"#0B6E75\" } }").line.link, page = ChatInks.page
            check(ChatTheme.flat(link.line, over: page) == ChatTheme.flat(ChatLook.soft(ChatInks.shade(0x0B6E75)), over: page), "The line under a link goes with the link in \(base.name) too")
        }
        var blue = ChatInks.standard
        blue.heading = ChatInks.row[2].pair
        let whole = ThemeFile.whole(.standard, name: "A"), moved = (try? ThemeFile.putting(blue, where: .standard, in: whole)).flatMap(read)
        check(moved?.theme.inks == blue && moved?.theme.look.title.ink == nil, "The row Headings in Settings takes the title along, also in a file with everything in it")
        // A family that is installed, found also by another way of writing it, and its bold letters.
        let family = ChatFace("georgia")
        check(family == .family("Georgia") && family?.font(14).familyName == "Georgia" && family.map { NSFontManager.shared.weight(of: $0.font(14, .bold)) > NSFontManager.shared.weight(of: $0.font(14)) } == true, "An installed family has its own letters, bold ones too")
        check(ChatFace("No Such Font 1") == nil && ChatFace("Mono") == .mono, "And one that isn't there is none")
        // ⌘+ goes on working.
        let large = ChatTheme.own(ChatThemeValues(given: [.wordsSize: .number(1.5), .blockSize: .number(1.25)]))
        check(ChatType(theme: large).said == 21 && ChatType(words: 16, theme: large).said == 24 && ChatType(theme: large).step == 12 && ChatType(theme: large).block == 15 && ChatType(theme: large).code == 12 && ChatType(theme: .plain).said == 14, "The words' size goes with Text Size, and the rest keeps its own")
    }

    /// In words that go from right to left the ground behind bold ones and the line under a link are where those stand.
    @MainActor private static func themeTurned() {
        for (words, what) in [("**שלום עולם** וזה טקסט ארוך", "bold"), ("וזה טקסט [קישור אחד](https://example.com) ארוך", "link"), ("וזה טקסט `cart.js` ארוך", "code"), ("**Hello** and שלום, then more", "bold")] {
            let blocks = ChatMarkdown.blocks(words), style = ChatProse.Style(reading: .marker), look = style.look, storage = NSTextStorage(attributedString: ChatProse.attributed(blocks, style: style)), layout = ChatProseLayout(), container = NSTextContainer(size: NSSize(width: 400, height: 200))
            layout.usesFontLeading = false
            storage.addLayoutManager(layout)
            layout.addTextContainer(container)
            let view = ChatProseTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 60), textContainer: container)
            view.drawsBackground = false
            view.appearance = NSAppearance(named: .aqua)
            view.show(look.line, sign: nil, size: 14)
            layout.ensureLayout(for: container)
            /// From where to where something is drawn.
            func drawn() -> (first: CGFloat, last: CGFloat)? {
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
                view.appearance?.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
                let scale = CGFloat(rep.pixelsWide) / view.bounds.width, seen = (0 ..< rep.pixelsWide).filter { x in (0 ..< rep.pixelsHigh).contains { (rep.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.05 } }
                return seen.first.flatMap { first in seen.last.map { (CGFloat(first) / scale, CGFloat($0 + 1) / scale) } }
            }
            // First these letters alone, then what is under them alone.
            let whole = NSRange(location: 0, length: storage.length), key: NSAttributedString.Key = what == "bold" ? .chatStrong : what == "code" ? .chatCode : .link
            var due: [NSRange] = [], bare = look.line
            storage.enumerateAttribute(key, in: whole) { value, range, _ in if value != nil { due.append(range) } }
            (bare.marker, bare.code.ground, bare.link.line) = (nil, nil, .clear)
            storage.addAttribute(.foregroundColor, value: NSColor.clear, range: whole)
            for range in due { storage.addAttribute(.foregroundColor, value: NSColor.black, range: range) }
            view.show(bare, sign: nil, size: 14)
            let letters = drawn()
            storage.addAttribute(.foregroundColor, value: NSColor.clear, range: whole)
            view.show(look.line, sign: nil, size: 14)
            guard let letters, let under = drawn() else { check(false, "\(words) has \(what)"); continue }
            check(under.first <= letters.first + 1.5 && under.first >= letters.first - 6 && under.last >= letters.last - 1.5 && under.last <= letters.last + 6, "\(what) in “\(words)” has its ground or line where its letters are: \(under), they \(letters)")
        }
    }

    /// Paper's code can be read on its diffs, light and dark, and no other ready style has another table.
    @MainActor private static func themePapers() {
        let page = ChatTheme.paper.page, inset = ChatTheme.flat(ChatPaper.inset, over: page)
        var weak: [String] = []
        for ground in [inset, ChatTheme.flat(ChatColumn.addedGroundColor, over: inset), ChatTheme.flat(ChatColumn.removedGroundColor, over: inset)] {
            for (kind, ink) in ChatTheme.paper.syntax.inks {
                let own = ChatTheme.flat(ink, over: ground)
                for dark in [false, true] where ChatInks.ratio(own[dark: dark], dark: dark, on: ground) < 4.5 { weak.append("\(kind) \(dark) \(ChatInks.ratio(own[dark: dark], dark: dark, on: ground))") }
            }
        }
        check(weak.isEmpty, "Paper's code has at least 4.5 to 1 on output and on both grounds of a diff: \(weak)")
        check(ThemeFile.bases.filter { $0 != .paper }.allSatisfy { ChatTheme.ready($0).syntax == .usual } && ChatTheme.paper.syntax != .usual, "Every other style has the usual colours")
        let one = ChatSyntax.highlighted("let a = 1", language: "swift"), other = ChatSyntax.highlighted("let a = 1", language: "swift", .paper), again = ChatSyntax.highlighted("let a = 1", language: "swift")
        check(one != other && one == again, "What is kept of coloured code is kept for each table")
    }

    // MARK: What asks

    /// A card that asks has the app's own look inside, in a chat with any theme.
    @MainActor private static func themeAsks() async throws {
        final class Box { var type: ChatType? }
        struct Probe: View {
            @Environment(\.chatType) private var type
            let box: Box
            var body: some View { let _ = box.type = type; Color.clear.frame(width: 10, height: 10) }
        }
        let hostile = ChatTheme.own(ChatThemeValues(base: .ink, given: Dictionary(uniqueKeysWithValues: ChatThemePart.allCases.filter(\.isColour).map { ($0, .pair(.init(light: 0xFFFFFF, dark: 0x1E1E1E))) } + [(.wordsSize, .number(0.7))])))
        let box = Box(), host = NSHostingView(rootView: ChatAskingCard(symbol: "terminal", title: "Run it?", content: { Probe(box: box) }, leading: { EmptyView() }, trailing: { EmptyView() }).environment(\.chatType, ChatType(theme: hostile)))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        host.layoutSubtreeIfNeeded()
        check(box.type?.theme == hostile.asked && box.type?.theme.look.words === ChatLook.plain.words && box.type?.said == 14, "What a card asks isn't in the theme's inks")
        // The lines of a change and the words of a plan, as the card has them, stand off their ground.
        func strongest(_ view: some View, _ dark: Bool) -> Double {
            let host = NSHostingView(rootView: ChatAskingCard(symbol: "terminal", title: "Run it?", content: { view }, leading: { EmptyView() }, trailing: { EmptyView() }).frame(width: 400).background(ChatColumn.page)
                .environment(\.chatType, ChatType(theme: hostile)).environment(\.colorScheme, dark ? .dark : .light)), appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            (window.appearance, window.isReleasedWhenClosed, window.contentView) = (appearance, false, host)
            defer { window.contentView = nil; window.close() }
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 0 }
            appearance?.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
            // Under the title, whose words are the app's anyway.
            var dim = 1.0, bright = 0.0
            for y in rep.pixelsHigh / 2 ..< rep.pixelsHigh { for x in rep.pixelsWide / 12 ..< rep.pixelsWide / 2 {
                guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let light = [colour.redComponent, colour.greenComponent, colour.blueComponent].map { Double($0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)) }, all = 0.2126 * light[0] + 0.7152 * light[1] + 0.0722 * light[2]
                (dim, bright) = (min(dim, all), max(bright, all))
            } }
            return (bright + 0.05) / (dim + 0.05)
        }
        for dark in [false, true] {
            let plan = strongest(ChatMarkdownView(text: "Words of the plan, which go on\n\nand on\n\nand on"), dark), change = strongest(ChatDiffRow(row: ChatDiffLine.lines(readingChange(1), limit: 9).lines[0], path: "/a.ts", numbered: false), dark)
            check(plan >= 4.5 && change >= 4.5, "A plan and a change can be read in a theme that would hide them\(dark ? ", dark" : ""): \(plan), \(change)")
        }
    }

    // MARK: Published

    /// Which views draw in a theme's letters and colours. Everything else in the app has its own, and a view that is new here has to be one that asks for
    /// nothing: a card that takes a command's font from the theme can be made unreadable by it.
    private static func themeTakers() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        let given: Set<String> = ["ChatTheme.swift", "ChatThemeParts.swift", "ThemeFile.swift", "ThemeFolder.swift", "ChatStyle.swift", "ReadingSettings.swift", "ThemeSettings.swift", "PickerState+Themes.swift"]
        var takers: Set<String> = [], read = 0
        for file in try fm.contentsOfDirectory(atPath: sources.path) where file.hasSuffix(".swift") && !given.contains(file) {
            var now = file
            read += 1
            // Not \b after the name: for Swift "look.cells" is one word.
            for line in try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8).split(separator: "\n") {
                if let found = line.firstMatch(of: /^(?:private |fileprivate |final )*(?:struct|class|enum|extension) (\w+)/) { now = String(found.1) }
                if line.contains(/(?:\.blockFont|type\.block|type\.said|theme\.syntax|type\.look|theme\.look)(?!\w)/) { takers.insert(now) }
            }
        }
        check(read > 300 && takers == ["ChatMarkdownView", "ChatCodeBlock", "ChatProse", "ChatTableText", "ChatRowGuess", "ChatOutputView", "ChatWholeCommand", "ChatDiffView", "ChatDiffRow", "ChatNotePanel"], "Only the model's words, code, diffs and output are drawn as a theme has them: \(takers.sorted())")
    }

    /// The schema in the repository is the one the code makes, and the guide names everything. SHELLSTAR_WRITE_SCHEMA=1 writes it.
    private static func themePublished() throws {
        let docs = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs"), file = docs.appendingPathComponent("theme.schema.json"), text = ThemeFile.schemaText
        if ProcessInfo.processInfo.environment["SHELLSTAR_WRITE_SCHEMA"] != nil { try Data(text.utf8).write(to: file) }
        check((try? String(contentsOf: file, encoding: .utf8)) == text && OrderedJSON.parse(text) != nil, "docs/theme.schema.json is what the code reads. SHELLSTAR_WRITE_SCHEMA=1 with SHELLSTAR_TEST_ONLY=themes writes it anew")
        check(ThemeFile.schema.hasSuffix("/docs/theme.schema.json"), "And where the files say it is")
        let guide = (try? String(contentsOf: docs.appendingPathComponent("guide.md"), encoding: .utf8)) ?? ""
        let missing = ChatThemePart.allCases.filter { part in !guide.contains("`\(part.name)`") }.map(\.rawValue)
        check(missing.isEmpty, "The guide has every name: \(missing)")
        // The limits it gives are the code's.
        let wrong = ChatThemePart.allCases.filter { part in
            guard case .number(let range, _) = part.kind else { return false }
            return !guide.split(separator: "\n").contains { $0.contains("`\(part.name)`") && $0.contains("\(ThemeFile.figure(range.lowerBound)) to \(ThemeFile.figure(range.upperBound))") }
        }.map(\.rawValue)
        check(wrong.isEmpty, "With the limits that count: \(wrong)")
        let example = guide.components(separatedBy: "```json").dropFirst().first { $0.contains("\"base\"") }?.components(separatedBy: "```").first ?? ""
        check(read(example).map { $0.known && $0.notes.isEmpty } == true, "And its example is read without a word: \(read(example)?.notes.map(\.text) ?? [mistake(example) ?? "none"])")
    }
}
