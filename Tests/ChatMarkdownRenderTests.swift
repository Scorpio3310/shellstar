import SwiftUI
import AppKit

/// The pictures of the model's words in both styles of Settings › Appearance › Reading: SHELLSTAR_RENDER_ONLY=styles Tests/render.sh puts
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
            try stylesPicture(HStack(alignment: .top, spacing: 0) { ForEach(stylesBold, id: \.self) { StylePage(text: $0, reading: .marker, width: 480) } }, "bold-\(end)", dark)
            if part == "bold" { continue }
            try stylesPictures("report-\(end)", dark) { StylePage(text: report, reading: $0) }
            try stylesPictures("lists-\(end)", dark) { StylePage(text: stylesNested, reading: $0) }
            try stylesPictures("narrow-\(end)", dark) { StylePage(text: Self.readingAnswer, reading: $0, width: 420) }
            try stylesPictures("smaller-\(end)", dark) { StyleQuiet(reading: $0) }
            try stylesPictures("larger-\(end)", dark) { StylePage(text: stylesNested, reading: $0, width: 560, points: 18) }
            // One over the other, each at half: where they part, both can be seen.
            try stylesPicture(ZStack(alignment: .topLeading) { StylePage(text: report, reading: .plain); StylePage(text: report, reading: .colour).opacity(0.5) }, "over-each-other-\(end)", dark)
            let before = ChatColumn.strong
            ChatColumn.strong = true
            try stylesPictures("contrast-\(end)", dark) { StylePage(text: stylesNested, reading: $0) }
            ChatColumn.strong = before
            for reading in ChatReading.allCases {
                let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
                state.setReading(reading)
                state.settingsNavigation.show(.appearance)
                try stylesPicture(SettingsPaneView(state: state, pane: .appearance).frame(width: LauncherLayout.settings.width - LauncherLayout.settingsSidebar, height: LauncherLayout.settings.height), "settings-\(reading.rawValue)-\(end)", dark, ground: Color(nsColor: .windowBackgroundColor))
            }
        }
    }

    /// The styles two beside each other in each picture.
    @MainActor private static func stylesPictures(_ name: String, _ dark: Bool, @ViewBuilder _ page: (ChatReading) -> some View) throws {
        let all = ChatReading.allCases
        for at in stride(from: 0, to: all.count, by: 2) {
            try stylesPicture(HStack(alignment: .top, spacing: 0) { page(all[at]); if at + 1 < all.count { Divider(); page(all[at + 1]) } }, "\(name)-\(at / 2 + 1)", dark)
        }
    }

    /// Three replies as small models that run on a Mac write them, with very much in bold. Made up.
    static let stylesBold = ["""
        **Great question!** Let's look at **why the total is a cent too high** and **how to fix it**.

        ### **1. The Problem**

        The function `orderTotal` **rounds every line** and then **rounds the sum again**. This means that:

        - **Rounding error:** Each line can be **up to half a cent** off.
        - **Accumulation:** With **three or more lines**, the errors **add up**.
        - **Result:** The **receipt** and the **cart** show **different totals**.

        ### **2. The Solution**

        **Round only once**, at the **very end**. In `src/cart.js`, change the **return statement** so that the **raw values** are summed first.

        **Important:** Don't forget to **run the tests** after the change!
        """, """
        ## **Summary of Changes**

        1. **File:** `src/cart.js`
           - **Change:** **Removed** the inner `round()` call
           - **Reason:** It caused **double rounding**
           - **Impact:** **Low risk**, only the total changes
        2. **File:** `src/receipt.js`
           - **Change:** **Uses** `orderTotal()` instead of **its own sum**
           - **Reason:** **Consistency** between **cart** and **receipt**

        **Key takeaway:** **Always round at the end**, never **in between**. This is a **common mistake** in **financial calculations**.

        **Next steps:** **Review** the change, **run** `npm test`, and **commit** when you are **ready**.
        """, """
        **To answer your question directly:** yes, the discount **is applied twice**, and **here is exactly where it happens**.

        **First**, `applyCode()` takes **10 %** off **each line**. **Then**, `cartTotal()` takes **another 10 %** off **the whole order**. So a customer with **three items** and the code **SPRING10** pays **19 % less** instead of **10 %**.

        **What I recommend:**

        - **Keep** the discount in `cartTotal()` — **one place**, easy to test
        - **Remove** it from `applyCode()`, which should **only validate** the code
        - **Add a test** with **three lines** and **one code**

        **Note:** Orders **before March** may have been **affected**. **Would you like me to check them?**
        """]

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

    @MainActor private static func stylesPicture(_ view: some View, _ name: String, _ dark: Bool, ground: Color = Color(nsColor: ChatColumn.page.usual)) throws {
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
        ChatMarkdownView(text: text)
            .frame(width: width, alignment: .leading).padding(.horizontal, ChatColumn.margin).padding(.vertical, 28)
            .background(ChatColumn.page).environment(\.chatType, .beside(terminal: points, reading: reading))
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
        .frame(width: 460, alignment: .leading).padding(24).background(ChatColumn.page).environment(\.chatType, ChatType(reading: reading))
    }
}
