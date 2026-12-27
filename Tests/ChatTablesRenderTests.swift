import SwiftUI
import AppKit

/// The pictures of Markdown tables in the column, with made-up words: SHELLSTAR_RENDER_ONLY=tables Tests/render.sh puts them in
/// build/tables. Two in an answer, at the column's width and in a narrow one; one while it is written; one too wide for its
/// column; and cells that are selected.
extension Tests {
    @MainActor static func renderTables() throws {
        _ = NSApplication.shared
        for end in ["dark", "light"] {
            try tablesPicture(HStack(alignment: .top, spacing: 0) { TablePage(width: 680); Divider(); TablePage(width: 366) }, "answer-\(end)", end)
            try tablesPicture(TablePage(width: 680, text: MadeTables.half, live: true), "written-\(end)", end)
            try tablesPicture(HStack(alignment: .top, spacing: 0) { TablePage(width: 680, text: MadeTables.codes); Divider(); TablePage(width: 366, text: MadeTables.codes) }, "wide-\(end)", end)
            try tablesPicture(TablePage(width: 680, text: MadeTables.half), "selected-\(end)", end) { view in view.setSelectedRange(NSRange(location: 40, length: 260)) }
        }
    }

    @MainActor private static func tablesPicture(_ view: some View, _ name: String, _ end: String, _ then: (ChatTableTextView) -> Void = { _ in }) throws {
        let appearance = NSAppearance(named: end == "dark" ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.fixedSize().background(ChatColumn.page).environment(\.appearsActive, true).environment(\.colorScheme, end == "dark" ? .dark : .light))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 2_400, height: 3_000), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        window.contentView = host
        var size = CGSize.zero
        for _ in 0 ..< 4 { size = host.fittingSize; window.setContentSize(size); host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1)); window.displayIfNeeded() }
        func tables(_ view: NSView) -> [ChatTableTextView] { ((view as? ChatTableTextView).map { [$0] } ?? []) + view.subviews.flatMap(tables) }
        tables(host).forEach(then)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return check(false, "A picture has room") }
        rep.size = size
        appearance?.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        let folder = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build/tables")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        check(!tables(host).isEmpty, "Drew \(name): \(Int(size.width)) x \(Int(size.height))")
        window.contentView = nil
        window.close()
    }
}

/// An answer with tables between its words.
private struct TablePage: View {
    let width: CGFloat
    var text = MadeTables.answer
    var live = false

    var body: some View {
        ChatMarkdownView(text: text, streaming: live).frame(width: width, alignment: .leading).padding(.horizontal, ChatColumn.margin).padding(.vertical, 28)
    }
}

/// Made-up tables in the shape of real ones: many short rows, and few with several lines and much code.
enum MadeTables {
    typealias Table = (header: [String], rows: [[String]])
    static func markdown(_ table: Table) -> String {
        ([table.header, table.header.map { _ in "---" }] + table.rows).map { "| " + $0.joined(separator: " | ") + " |" }.joined(separator: "\n")
    }
    static let answer = "I went through the six tabs. These are the words that are **misspelt**, with the place of each:\n\n" + markdown(places)
        + "\n\nBeside the spelling I found eight things in the data itself. The first two change what a customer pays, so I would mend those today.\n\n" + markdown(findings)
        + "\n\nShall I put the first five right in `shop/prices.csv` and leave the rest to you?"
    /// The second table as far as its fourth row.
    static let half = "Beside the spelling I found eight things in the data itself:\n\n" + markdown((findings.header, Array(findings.rows.prefix(3)))) + "\n| 4 | **Names of the beans** are written in three ways: `Yirgacheffe`, `Yirga"
    static let export = ChatTableText.Content(header: wide.header, rows: wide.rows)
    static let codes = "The columns of the export, as the shop has them:\n\n" + markdown(wide) + "\n\nThe last one is new."
    private static let wide: Table = (["order_number", "customer_reference", "delivery_postcode", "net_total_cents", "discount_code", "roasting_date", "payment_provider"],
        (1 ... 5).map { ["`SHOP-2027-00\($0)`", "`CUST-88\($0)-LJUBLJANA`", "`SI-1\($0)00`", "\(1_245 * $0)", "`SPRING10`", "`2027-03-0\($0)`", "`bank-transfer`"] })

    static let places: (header: [String], rows: [[String]]) = (["Where", "Problem"], [
        ["Tab 1 R4 EN", "`recieve`"], ["Tab 1 R7 EN", "`seperate`, twice"], ["Tab 1 R9 DE", "`Kaffe`"], ["Tab 2 R2 EN", "`roastery's`, where several are meant"],
        ["Tab 2 R3 FR", "`cafe` without its accent"], ["Tab 2 R11 EN", "`definately`"], ["Tab 3 R1 IT", "`capuccino`"], ["Tab 3 R5 EN", "`occured`, also in the title"],
        ["Tab 3 R6 EN", "`grinded`"], ["Tab 3 R8 DE", "`Strasse`, or does the brand write it so?"], ["Tab 4 R2 EN", "`accomodate`"], ["Tab 4 R3 EN", "`expresso`"],
        ["Tab 4 R10 FR", "`dégustation ` with a space at its end"], ["Tab 5 R1 EN", "`wich`"], ["Tab 5 R4 IT", "`perchè`"], ["Tab 5 R6 EN", "`untill`, in both lines"],
        ["Tab 6 R2 EN", "`calender`"], ["Tab 6 R12 DE", "`Rösterei` is right, the file's name isn't"],
    ])
    static let findings: (header: [String], rows: [[String]]) = (["#", "Finding", "Proposal"], [
        ["1", "**Prices** come from two places, `shop/prices.csv` and the column `net_price` of the order sheet. They differ in `Tab 2 R14`.", "Keep `prices.csv` as the only source → the sheet looks the price up by `sku`."],
        ["2", "**Delivery note** has `Kg` in its heading and grams in the cells, so `250` reads as 250 kg.", "`Weight (kg)` → `Weight (g)`. The numbers stay."],
        ["3", "**Opening hours** end at `24:00` on Sundays, which the import takes for `00:00` of the same day: the shop is closed before it opens.", "`24:00` → `23:59`. For a shop that is closed on Sundays leave the cell empty, as the import understands that."],
        ["4", "**Names of the beans** are written in three ways: `Yirgacheffe`, `Yirga Cheffe` and `YIRGACHEFFE G1 washed`. A label takes the first that it finds.", "One name in `beans.name` → the other two as `alias`. The labels then agree without a new print."],
        ["5", "**Discount** `SPRING10` has no end: `ends_at` is empty.", "Set `ends_at` to `2027-03-31`."],
        ["6", "**Links to photos** from `Tab 4 R2` to `Tab 4 R9` begin with `http://old-shop.example/img/large`, which sends each visitor on to the new address.", "`http://old-shop.example` → `https://shop.example` in the whole column. Nothing else in the links changes."],
        ["7", "**Italian texts** lack the line about allergens: `allergeni` is empty in 12 of 40 rows.", "Take it from `Tab 3 EN`, have it translated, and mark those rows with `check` until somebody has read them."],
        ["8", "**Totals** are rounded in each line and once more at the end, so `3 × €4.15` makes `€12.46`.", "Round once, at the end → `€12.45`. The receipt and the page then say the same."],
    ])
}
