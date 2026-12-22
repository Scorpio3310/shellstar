import AppKit
import SwiftUI

// How long Search Inside Chats takes with 100,000 turns, and its pictures. Both are asked for by name and are no part of
// the whole run: a time depends on what else the Mac does.

extension Tests {
    // MARK: Times

    /// SHELLSTAR_TEST_ONLY=search-speed
    static func chatIndexSpeed(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("search-speed", isDirectory: true), folder = root.appendingPathComponent("Search")
        var acp = AcpHistory.Places()
        (acp.copilot, acp.qwen, acp.vibe, acp.omp) = (root, root, root, root)
        (acp.hermes, acp.goose, acp.opencode, acp.fence) = (root.appendingPathComponent("a"), root.appendingPathComponent("b"), root.appendingPathComponent("c"), root.appendingPathComponent("d"))
        let places = ChatRecords.Places(claude: root, codex: root, pi: root, acp: acp, home: root.path)
        let index = ChatIndex(folder: folder, places: places, free: { _ in .max })
        index.look([], views: [], make: true)
        await index.settled()
        // Words as often as words are: the first of the list in almost every piece, the last hardly ever.
        var state: UInt64 = 88172645463325252
        func random() -> Double { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return Double(state % 1_000_000) / 1_000_000 }
        var generator = SearchDice(state: 42)
        let known = ["the", "to", "a", "of", "and", "is", "in", "it", "for", "that", "file", "test", "with", "checkout", "coupon", "expired"]
        let list = known + (0 ..< 30_000).map { number in String((0 ..< 3 + number % 7).map { _ in "etaoinshrdlucmfwypvbgkqjxz".randomElement(using: &generator)! }) + "\(number % 10 == 0 ? "\(number)" : "")" }
        func text(_ words: Int) -> String { (0 ..< words).map { _ in list[min(list.count - 1, Int(pow(Double(list.count), random())) - 1)] }.joined(separator: " ") }
        let clock = ContinuousClock(), chats = 200, turns = 500
        let filled = await clock.measure {
            for chat in 0 ..< chats {
                let at = 1_790_000_000 + Double(chat) * 30_000
                let pieces = (0 ..< turns).map { ChatPiece(place: "b\($0)", who: $0 % 2 == 0 ? .person : .model, text: text($0 % 2 == 0 ? 12 : 80), time: Date(timeIntervalSince1970: at + Double($0) * 40)) }
                _ = await index.put([(ChatRecord(harness: "claude", session: "s\(chat)", stamp: "1", time: Date(timeIntervalSince1970: at + 20_000), folder: "/p"), "Chat \(chat)", pieces)])
            }
        }
        print("TIME  \(chats * turns) turns put in: \(filled), \(index.standing.bytes / 1_000_000) MB")
        var worst = Duration.zero
        for typed in ["the", "th", "t e", "to the file", "coupon", "expired coupon", "ex", "checkout test with", "zzzz", "\"the*\" OR a"] {
            var times: [Duration] = []
            for _ in 0 ..< 20 { times.append(await clock.measure { _ = await index.find(typed, in: ["/p"]) }) }
            times.sort()
            worst = max(worst, times[10])
            print("TIME  \(typed): median \(times[10]), longest \(times[19]), \(await index.find(typed, in: ["/p"])?.chats ?? -1) chats")
        }
        print("TIME  one chat taken out and cleaned up: \(await clock.measure { index.forget(harness: "claude", session: "s7"); await index.settled() })")
        let secrets = text(30_000)
        print("TIME  a text of \(secrets.utf8.count / 1000) KB looked through for secrets: \(clock.measure { _ = ChatSecrets.masked(secrets) }), written: \(clock.measure { _ = ChatWords.written(secrets) }), its row: \(clock.measure { _ = ChatSnippet.of(secrets, for: "zzzzqq coupon") })")
        print("TIME  the slowest median: \(worst)")
        index.stop()
    }

    // MARK: Pictures

    /// SHELLSTAR_TEST_ONLY=search-pictures draws build/Preview-Search-….png, light and dark. No window is shown.
    static func chatIndexPictures(_ temp: URL) async throws {
        _ = NSApplication.shared
        guard let defaults = LooseDefaults(suiteName: nil) else { return }
        let now = Date(), day = 86_400.0
        func hit(_ number: Int, _ title: String, _ before: String, _ match: String, _ after: String, _ folder: String, _ harness: String, _ back: Double, who: ChatSaid = .model, cut: Bool = false) -> ChatHit {
            ChatHit(harness: harness, session: "s\(number)", folder: temp.appendingPathComponent("Sites").path + "/" + folder, title: title, time: now.addingTimeInterval(-back * day), cut: cut, who: who,
                    snippet: ChatSnippet(before: before, match: match, after: after, find: match), place: ChatSpot(block: "b"))
        }
        let hits = [
            hit(1, "Add product reviews", "…so an ", "expired coupon", " returns 410 and the cart keeps its items.", "coffee-store", "claude", 0),
            hit(2, "Checkout totals", "What should happen with an ", "expired coupon", " when the cart is already paid?", "coffee-store", "codex", 9, who: .person),
            hit(3, "Emails for orders", "…the mail says that the ", "expired coupon", " was not applied, with a link to the shop.", "studio-site", "opencode", 12),
            hit(4, "Import last year's codes", "…drops every ", "expired coupon", " before the import.", "coffee-store", "claude", 21, cut: true),
            hit(5, "Rules for discounts", "An ", "expired coupon", " never counts against the limit.", "old-shop", "pi", 30),
        ]
        func search(_ on: Bool, typed: String = "expired coupon", hits: [ChatHit] = [], chats: Int? = nil, _ standing: ChatIndex.Standing = .init(chats: 1930, bytes: 107_000_000, made: true),
                    all: ChatIndex.Answer? = nil, chosen: String? = nil) -> ChatSearch {
            let none = temp.appendingPathComponent("nothing")
            var acp = AcpHistory.Places()
            (acp.copilot, acp.qwen, acp.vibe, acp.omp, acp.hermes, acp.goose, acp.opencode, acp.fence) = (none, none, none, none, none, none, none, none)
            let search = ChatSearch(folder: none, places: .init(claude: none, codex: none, pi: none, acp: acp, home: none.path), defaults: defaults)
            search.pretend(on: on, typed: typed, answer: on ? .init(typed: typed, hits: hits, chats: chats ?? hits.count) : nil, standing: standing, all: all, chosen: chosen)
            return search
        }
        // Three projects, one of them without its folder.
        let store = Store(temp.appendingPathComponent("picture-settings")), sites = temp.appendingPathComponent("Sites").path
        try fm.createDirectory(at: store.dir, withIntermediateDirectories: true)
        for (number, name) in ["coffee-store", "studio-site", "old-shop"].enumerated() {
            try fm.createDirectory(atPath: sites + "/" + name, withIntermediateDirectories: true)
            try store.record(sites + "/" + name, time: 1000 - number, limit: 50)
        }
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        state.quit = {}
        try fm.removeItem(atPath: sites + "/old-shop")
        state.reload()
        await state.settled()
        for _ in 0 ..< 400 where state.available(sites + "/old-shop") { try await Task.sleep(for: .milliseconds(5)) }
        let making = ChatIndex.Standing(chats: 214, bytes: 9_000_000, made: false, done: 214, of: 1930)
        let row = SettingText(id: "search-inside-chats", pane: .chats, section: "Search", title: "Search Inside Chats", detail: "Keeps an index of what was said, on this Mac only.")
        for dark in [false, true] {
            // The window's own sidebar, as wide as it begins, or as narrow as it can be.
            func side(_ name: String, _ search: ChatSearch, _ height: CGFloat, width: CGFloat = SidebarRoom.sidebar.ideal) throws {
                state.inside = search
                state.search = search.typed
                try searchPicture(SidebarList(state: state, selection: Binding(get: { state.listSelection }, set: { _ in })), "Sidebar-" + name, CGSize(width: width, height: height + 60), dark: dark)
            }
            // Its search finds the project by the word too.
            try side("Offer", search(false, typed: "coffee"), 130)
            for (width, name) in [(SidebarRoom.sidebar.least, "Narrow"), (SidebarRoom.sidebar.most, "Wide")] {
                try side("Offer-" + name, search(false, typed: "coffee"), 130, width: width)
                try side("Damaged-" + name, search(true, .init(trouble: .damaged)), 130, width: width)
                try side("LowDisk-" + name, search(true, .init(chats: 214, made: false, done: 214, of: 1930, trouble: .lowDisk)), 130, width: width)
            }
            try side("Results", search(true, hits: hits, chats: 23, chosen: hits[0].id), 560)
            try side("Results-Project", search(true, typed: "coffee", hits: Array(hits.prefix(2))), 300)
            try side("Making", search(true, hits: Array(hits.prefix(2)), making), 300)
            try side("Waiting", search(true, .init()), 110)
            try side("Nothing", search(true, typed: "expired voucher"), 90)
            try side("Damaged", search(true, .init(trouble: .damaged)), 100)
            try side("LowDisk", search(true, hits: Array(hits.prefix(1)), .init(chats: 214, made: false, done: 214, of: 1930, trouble: .lowDisk)), 170)
            try side("FolderGone", search(true, hits: Array(hits.suffix(1))), 130)
            try searchPicture(ChatSearchBeside(found: search(true, hits: hits, chats: 23).found ?? "", clear: {}), "Beside", CGSize(width: 600, height: 300), dark: dark)
            try searchPicture(ChatFolderGone(folder: homeURL.appendingPathComponent("Sites/old-shop").path, look: {}).padding(20), "Chat-FolderGone", CGSize(width: 700, height: 110), dark: dark)
            // What a page or a model planted stays plain text: no link, no bold, no picture of its own.
            let planted = hit(9, "**Free** [vouchers](https://example.com)", "…![x](https://example.com/p.png) and an ", "expired coupon", " <a href='https://example.com'>here</a> `now`", "coffee-store", "claude", 1)
            try side("Planted", search(true, hits: [planted]), 130)
            func settings(_ name: String, _ search: ChatSearch) throws {
                try searchPicture(Form { Section("Search") { ChatSearchSetting(search: search, text: row) } }.formStyle(.grouped), "Settings-" + name, CGSize(width: 560, height: 150), dark: dark)
            }
            try settings("Off", search(false, .init()))
            try settings("On", search(true))
            try searchPicture(ChatSearchAll(search: search(true, hits: hits, chats: 23, all: .init(typed: "expired coupon", hits: hits + hits.enumerated().map { hit(10 + $0.offset, $0.element.title, $0.element.snippet.before, $0.element.snippet.match, $0.element.snippet.after, "coffee-store", "claude", 40 + Double($0.offset)) }, chats: 10), chosen: hits[1].id), open: { _ in }, close: {}),
                              "All", CGSize(width: 560, height: 420), dark: dark)
            try searchAlert("Question", ChatSearchQuestion.title, ChatSearchQuestion.message, ["Make the Index", "Not Now"], dark: dark)
            try searchAlert("Delete", ChatSearchSetting.title, ChatSearchSetting.message, ["Delete", "Cancel"], destructive: 0, dark: dark)
        }
    }

    /// What SwiftUI's alert makes of the same words and buttons, laid out and drawn without being shown.
    private static func searchAlert(_ name: String, _ title: String, _ message: String, _ buttons: [String], destructive: Int? = nil, dark: Bool) throws {
        let alert = NSAlert()
        (alert.messageText, alert.informativeText) = (title, message)
        for (index, button) in buttons.enumerated() { alert.addButton(withTitle: button).hasDestructiveAction = index == destructive }
        alert.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        alert.layout()
        guard let view = alert.window.contentView else { return }
        try searchDraw(view, in: alert.window, name, dark: dark)
    }

    private static func searchPicture<Content: View>(_ content: Content, _ name: String, _ size: CGSize, dark: Bool) throws {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        defer { window.contentView = nil; window.close() }
        guard let view = window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.4))
        window.displayIfNeeded()
        try searchDraw(view, in: window, name, dark: dark)
    }

    private static func searchDraw(_ view: NSView, in window: NSWindow, _ name: String, dark: Bool) throws {
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds), let graphics = NSGraphicsContext(bitmapImageRep: rep) else { return }
        func tables(_ view: NSView) -> [NSTableView] { ((view as? NSTableView).map { [$0] } ?? []) + view.subviews.flatMap(tables) }
        let list = tables(view).first
        // Off screen a selected row comes out as a black block: it is drawn unselected, over the ground a selection has.
        // The window's sidebar draws the ground of its row itself.
        let chosen = list.flatMap { $0.selectedRow >= 0 && $0.selectionHighlightStyle != .none ? $0.rowView(atRow: $0.selectedRow, makeIfNecessary: false) : nil }
        chosen?.isSelected = false
        window.appearance?.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: bounds, to: rep)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            // Without a display the glass leaves the sidebar's list out: it is drawn by itself.
            if name.hasPrefix("Sidebar"), let list, let rows = list.bitmapImageRepForCachingDisplay(in: list.bounds) {
                list.cacheDisplay(in: list.bounds, to: rows)
                var place = list.convert(list.bounds, to: view)
                if view.isFlipped { place.origin.y = bounds.height - place.maxY }
                rows.draw(in: place, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            }
            graphics.compositingOperation = .destinationOver
            if let chosen {
                NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
                // The picture counts from the bottom, a SwiftUI view from the top.
                var row = chosen.convert(chosen.bounds, to: view)
                if view.isFlipped { row.origin.y = bounds.height - row.maxY }
                NSBezierPath(roundedRect: row.insetBy(dx: 10, dy: 0), xRadius: 8, yRadius: 8).fill()
            }
            (name.hasPrefix("Sidebar") ? NSColor(white: dark ? 0.15 : 0.95, alpha: 1) : NSColor.windowBackgroundColor).setFill()
            bounds.fill(using: .destinationOver)
            NSGraphicsContext.restoreGraphicsState()
        }
        chosen?.isSelected = true
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try data.write(to: URL(fileURLWithPath: "build/Preview-Search-\(name)-\(dark ? "Dark" : "Light").png"))
    }
}

/// The same made-up words in every run.
private struct SearchDice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state }
}
