import SwiftUI
import AppKit

/// The pictures of the model's words in both styles of Settings › Chats › Reading: SHELLSTAR_RENDER_ONLY=styles Tests/render.sh puts
/// them in build/styles. A report, lists with code, a table and a quote in them, words that stand back in a smaller size, both styles
/// over each other to see that nothing moves, and the pane in Settings. All of it is made up.
extension Tests {
    @MainActor static func renderStyles(_ store: Store) throws {
        _ = NSApplication.shared
        // SHELLSTAR_STYLES=long draws only those of the long reply.
        let part = ProcessInfo.processInfo.environment["SHELLSTAR_STYLES"]
        for dark in [true, false] {
            let end = dark ? "dark" : "light"
            for reading in ChatReading.allCases { try stylesPicture(StylePage(text: stylesReply, reading: reading, width: 608), "long-\(reading.rawValue)-\(end)", dark) }
            if part == "long" { continue }
            try stylesPicture(beside { StylePage(text: report, reading: $0) }, "report-\(end)", dark)
            try stylesPicture(beside { StylePage(text: stylesNested, reading: $0) }, "lists-\(end)", dark)
            try stylesPicture(beside { StylePage(text: Self.readingAnswer, reading: $0, width: 420) }, "narrow-\(end)", dark)
            try stylesPicture(beside { StyleQuiet(reading: $0) }, "smaller-\(end)", dark)
            try stylesPicture(beside { StylePage(text: stylesNested, reading: $0, width: 560, points: 18) }, "larger-\(end)", dark)
            // One over the other, each at half: where they part, both can be seen.
            try stylesPicture(ZStack(alignment: .topLeading) { StylePage(text: report, reading: .plain); StylePage(text: report, reading: .colour).opacity(0.5) }, "over-each-other-\(end)", dark)
            let before = ChatColumn.strong
            ChatColumn.strong = true
            try stylesPicture(beside { StylePage(text: stylesNested, reading: $0) }, "contrast-\(end)", dark)
            ChatColumn.strong = before
            for reading in ChatReading.allCases {
                let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
                state.setReading(reading)
                state.settingsNavigation.show(.chats)
                try stylesPicture(SettingsPaneView(state: state, pane: .chats).frame(width: LauncherLayout.settings.width - LauncherLayout.settingsSidebar, height: LauncherLayout.settings.height), "settings-\(reading.rawValue)-\(end)", dark, ground: Color(nsColor: .windowBackgroundColor))
            }
        }
    }

    private static func beside(@ViewBuilder _ page: (ChatReading) -> some View) -> some View {
        HStack(alignment: .top, spacing: 0) { page(.plain); Divider(); page(.colour) }
    }

    /// A long reply with all that a style sets apart, as the drafts of the styles have it.
    static let stylesReply = """
        Only [~/Sites/coffee-store](https://example.com/a) was changed; `~/Sites/roastery` is as it was. Nothing is committed.

        ### Mistakes, causes and mends

        - **The total was a cent too high.**
          In `orderTotal` each line was rounded and then the sum, so the receipt had another number than the cart. Now it is rounded once, at the end.
        - **The switch to English went elsewhere.**
          The Slovenian page linked to `/shop/demo-en`. It goes to `/shop/coffee-en` now.
        - **More mistakes in the English texts:**
          - `ROAST3` was the wrong name; it is `ROAST5` now, as in Slovenian.
          - The scale of the roasts was the other way round.

        ### Stock and prices

        - **Ethiopia 250 g**, light roast, 12.45 €, is new.
        - **Colombia 1 kg**, dark roast, 34.90 €, is new, with the mark of a special price.
        - The numbers in `stock.json` are right: 8 kinds of coffee, 4 cups and 3 notebooks.

        ### How to mend the rest

        1. **Round once.**
           In [src/cart.js](https://example.com/b) add the lines up as they are:
           ```js
           export const orderTotal = lines =>
             round(lines.reduce((all, line) => all + line.count * line.price, 0))
           ```
        2. **Add a test with three lines.**
           The tests have two at most, so they didn't see it.
        3. **Run** `npm test`.

        ### Before and after

        | Order | Before | Now |
        |---|---|---|
        | Three lines with a discount | 12.46 € | 12.45 € |
        | Two lines | 8.30 € | 8.30 € |

        Shall I mend the orders from before too?
        """

    static let stylesNested = """
        The mistake is in the rounding. The mend goes in three steps:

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
             - also with `SPRING10`

           A paragraph of its own under them, which goes on for more than a line of the column, so that one sees where it begins again.
        3. **Run `npm test`.**

        ## Before and after

        | Order | Before | Now |
        |---|---|---|
        | Three lines with a discount | 12.46 € | `12.45 €` |
        | Two lines | 8.30 € | 8.30 € |

        > Round at the end, not on the way. Then the receipt and the **cart** always say the same, as `orderTotal` does.
        >
        > - the receipt
        > - the cart

        ### What is left

        - [x] The total
        - [ ] The orders from before, which have to be looked at one by one, as two kinds of coffee had one name for a while
        - [ ] The export
          | Column | Now |
          |---|---|
          | `net_price` | in cents |

        8. Eight
        9. Nine
        10. Ten, and *slanted words*, ***both***, ~~struck out~~ and `code at the end of a line that breaks where it stands`

        If you like I can mend the orders from before too. The page is http://localhost:5173/cart.
        """

    @MainActor private static func stylesPicture(_ view: some View, _ name: String, _ dark: Bool, ground: Color = ChatColumn.page) throws {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.fixedSize().background(ground).environment(\.appearsActive, true).environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 2_400, height: 3_000), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        window.contentView = host
        var size = CGSize.zero
        for _ in 0 ..< 4 { size = host.fittingSize; window.setContentSize(size); host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15)); window.displayIfNeeded() }
        try stylesPicture(host, size, name, appearance)
        window.contentView = nil
        window.close()
    }
    @MainActor private static func stylesPicture(_ host: NSView, _ size: CGSize, _ name: String, _ appearance: NSAppearance?) throws {
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return check(false, "A picture has room") }
        appearance?.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        let folder = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build/styles")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        check(size.height > 100, "Drew \(name): \(Int(size.width)) x \(Int(size.height))")
    }
}

private struct StylePage: View {
    let text: String
    let reading: ChatReading
    var width: CGFloat = 640
    var points = TerminalFont.standard

    var body: some View {
        ChatMarkdownView(text: text).environment(\.chatType, .beside(terminal: points, reading: reading))
            .frame(width: width, alignment: .leading).padding(.horizontal, ChatColumn.margin).padding(.vertical, 28)
    }
}

/// A thought and an agent's report, in the steps' size.
private struct StyleQuiet: View {
    let reading: ChatReading
    private let words = "### Where it is rounded\n\nI looked at `src/cart.js` first.\n\n- **Each line** is rounded in `orderTotal`\n  and then the sum.\n  - So three lines can be a cent off.\n- The test has two.\n\n```js\nround(12.455)\n```\n\n1. Round once\n2. Test with three"

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ChatThoughtText(thinking: ChatThinking(text: words, streaming: false))
            ChatReportView(text: "## Report\n\n" + words)
        }
        .environment(\.chatType, ChatType(reading: reading)).frame(width: 460, alignment: .leading).padding(24)
    }
}
