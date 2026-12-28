import AppKit
import SwiftUI

// The Software Update window as it offers a new version: the notes made into rows, Aster's act for each version, the window itself, and its pictures. Part of
// SHELLSTAR_TEST_ONLY=updater; SHELLSTAR_RENDER_ONLY=update draws it into build/update.

extension Tests {
    /// A release's notes as they are on GitHub.
    static func releaseNotes(_ version: String) throws -> String { try String(contentsOfFile: "Tests/Fixtures/ReleaseNotes/\(version).md", encoding: .utf8) }
    private static func greetingViews(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + greetingViews($0) } }
    private static func words(_ text: AttributedString?) -> String { text.map { String($0.characters) } ?? "" }

    static func updateWindow(_ root: URL) async throws {
        updateBetween()
        try updateRows()
        updateIcons()
        updateGreetings()
        try await updateGreeting()
        try await updateWindowShown(root)
    }

    /// Somebody who is more than one version behind hears of those between, from the list that was asked for anyway.
    private static func updateBetween() {
        func release(_ version: String, _ prerelease: Bool = false) -> UpdateRelease { var one = updateRelease(version, ""); one.prerelease = prerelease; return one }
        let list = ["1.0.6-beta.1", "1.0.5", "1.0.4", "1.0.4-beta.2", "1.0.3", "1.0.2"].map { release($0, $0.contains("beta")) }
        func between(_ running: String, _ newest: String, _ channel: UpdateChannel = .stable) -> [String] { UpdateFeed.between(list, running, release(newest), channel: channel) }
        check(between("1.0.3", "1.0.5") == ["1.0.4"] && between("1.0.4", "1.0.5") == [] && between("1.0.2", "1.0.5") == ["1.0.3", "1.0.4"] && between("1.0.5", "1.0.5") == [] && between("dev", "1.0.5") == [],
              "The versions between are those that came out after the one that runs, the oldest first")
        check(between("1.0.3", "1.0.6-beta.1", .beta) == ["1.0.4-beta.2", "1.0.4", "1.0.5"], "On Beta the betas are among them, on Stable they are not")
        var offered = list[1]
        offered.between = ["1.0.4"]
        check(UpdateFeed.offer(list, running: "1.0.3") == .found(offered) && UpdateFeed.offer(list, running: "1.0.5") == .none, "What GitHub's list has to offer comes with them")
        func says(_ versions: [String]) -> (words: String, links: [String]) {
            var one = release("1.2.0")
            one.between = versions
            return (one.alsoNew.map { String($0.characters) } ?? "nothing", one.alsoNew?.runs.filter { $0.link == UpdateFeed.page }.map { String(one.alsoNew![$0.range].characters) } ?? [])
        }
        check(says([]).words == "nothing" && says(["1.0.4"]) == ("1.0.4 is new to you too.", ["1.0.4"]) && says(["1.0.4", "1.0.5"]).words == "1.0.4 and 1.0.5 are new to you too."
              && says(["1.0.4", "1.0.5", "1.0.6"]).words == "1.0.4, 1.0.5 and 1.0.6 are new to you too." && says(["1.0.4", "1.0.5", "1.0.6", "1.1.0"]) == ("4 versions before it are new to you too.", ["4 versions before it"]),
              "One line names them, with a link to the releases' page, and many by their number: \(says(["1.0.4", "1.0.5"]).words)")
    }

    // MARK: Rows

    private static func updateRows() throws {
        // The app's own notes, as they are.
        let three = ReleaseRows(try releaseNotes("1.0.3"))
        check(three?.rows.map { words($0.title) } == ["The agent's steps take one line", "What the agent does now is said once", "Commands read as what they do", "You see what each agent does",
                                                      "Aster, a small star over the composer, shows what the chat is doing", "18 things mended"],
              "The notes of 1.0.3 are five rows for what is new, by each item's bold lead, and one for 18 things mended: \(three?.rows.map { words($0.title) } ?? [])")
        let opened = three?.rows.map { words($0.text) } ?? []
        check(opened.first?.hasPrefix("In every harness. Between two texts all that went well is one,") == true && opened[2].hasPrefix("The way into the project's folder is left out") && opened[4].hasPrefix("Thinking, reading, editing"),
              "What opens under a row goes on after its lead, and begins as a sentence does: \(opened.map { $0.prefix(40) })")
        check(three?.rows.last?.items.count == 18 && words(three?.rows.last?.items[1]) == "A custom endpoint's key goes only to the address it belongs to." && three?.rows.last?.text == nil && three?.foot == [],
              "All that was mended opens whole, each with its lead")
        check(three?.rows.last?.symbol == "checkmark" && three?.rows.dropLast().allSatisfy { $0.symbol == nil && $0.opens } == true, "Without icons in the notes the rows have a dot, and what was mended a tick")
        let shown = three.map { one in one.rows.flatMap { [words($0.title), words($0.text)] + $0.items.map(words) } } ?? []
        check(!shown.contains { $0.contains("raw.githubusercontent") || $0.contains("Shellstar 1.0.3:") || $0.contains("**") }, "The picture before the first heading isn't shown, nor any of the Markdown")

        let one = ReleaseRows(try releaseNotes("1.0.1"))
        check(one?.rows.count == 12 && words(one?.rows.last?.title) == "13 things mended" && one?.rows.allSatisfy { $0.opens && !words($0.title).isEmpty } == true, "Those of 1.0.1 are eleven rows and 13 things mended: \(one?.rows.map { words($0.title) } ?? [])")
        check(words(one?.rows[1].title) == "Harness, model and mode are three buttons" && words(one?.rows[1].text).hasPrefix("Harness, model and mode are three buttons in the field"),
              "Where the sentence goes on through its lead, the item opens whole")
        let two = ReleaseRows(try releaseNotes("1.0.2"))
        check(two?.rows.map { words($0.title) } == ["1 thing mended"] && two?.rows.first?.items.count == 1, "Those of 1.0.2 are one row: 1 thing mended")
        let first = try releaseNotes("1.0.0")
        check(ReleaseRows(first) == nil && !ReleaseNotes.blocks(first).isEmpty, "Those of 1.0.0 have headings of their own and are shown as text")

        // Items of other shapes.
        func rows(_ items: String) -> [ReleaseRows.Row] { ReleaseRows("### New\n" + items)?.rows ?? [] }
        func both(_ item: String) -> [String] { rows("- " + item).first.map { [words($0.title), words($0.text)] } ?? [] }
        check(both("The bar fills. It said nothing before.") == ["The bar fills", "It said nothing before."], "An item without a lead has its first sentence on the row, and the others under it")
        check(both("The bar fills.") == ["The bar fills", ""] && rows("- The bar fills.").first?.opens == false && both("**The bar fills.**") == ["The bar fills", ""], "One of a single sentence opens nothing")
        check(both("**Undo** no longer writes over it.") == ["Undo", "Undo no longer writes over it."] && both("**Undo a turn.** `git` stays out of it.") == ["Undo a turn", "git stays out of it."], "What opens is a sentence, and a command keeps its letters")
        check(both("**Which one suits you?** The benchmark says.") == ["Which one suits you?", "The benchmark says."] && both("**Quicker**: long chats keep up.") == ["Quicker", "Long chats keep up."], "A question keeps its mark, and a colon may stand after the lead")
        let mixed = rows("- **After `/clear` a chat is [idle](https://github.com/x).** So is its row.").first
        check(mixed.map { words($0.title) } == "After /clear a chat is idle" && mixed?.title.runs.allSatisfy { $0.link == nil && $0.inlinePresentationIntent?.contains(.stronglyEmphasized) != true } == true
              && mixed?.title.runs.contains { $0.inlinePresentationIntent == .code } == true, "A row's title is neither bold nor a link, and a command in it still looks like one")
        check(rows("- **A page.** See [it](https://github.com/x) or [this](file:///etc/hosts).").first?.text?.runs.compactMap(\.link).map(\.absoluteString) == ["https://github.com/x"], "Links that open are links to web pages over https alone")

        // A picture as GitHub writes it when it is dropped into the notes.
        let dropped = "<img width=\"1360\" height=\"533\" alt=\"Image\" src=\"https://github.com/user-attachments/assets/1a2b#clock,hare\" />"
        let pictured = ReleaseRows(dropped + "\n\n### New\n\n- **One.** First.\n- **Two.** Second. " + dropped + "\n\n" + dropped + "\n\n### Mended\n\n- Three")
        check(pictured?.rows.map { words($0.title) } == ["One", "Two", "1 thing mended"] && words(pictured?.rows[1].text).trimmingCharacters(in: .whitespaces) == "Second." && pictured?.foot == [] && pictured?.rows.map(\.symbol) == ["clock", "hare", "checkmark"],
              "A picture that was dropped into the notes stands nowhere as HTML, and carries the icons as well: \(pictured?.rows.map { [words($0.title), words($0.text)] } ?? [])")
        check(ReleaseRows("### New\n- One\n\n![A look](https://example.com/a.png)\n\n### Mended\n- Two")?.rows.count == 2, "Nor does one of Markdown's among the items turn the rows into text")
        let said = ReleaseNotes.blocks("<!-- For\nthe next one -->\n<p align=\"center\">\n<IMG src='https://example.com/a b.png' alt='The [new] window'>\n</p>\n\nWords, 1 < 2.\n\n<https://example.com>")
        check(said.count == 3 && said[0] == .paragraph(ReleaseNotes.inline("![The new window](https://example.com/a%20b.png)")) && said[1] == .paragraph(ReleaseNotes.inline("Words, 1 < 2.")) && said[2] == .paragraph(ReleaseNotes.inline("<https://example.com>")),
              "In notes that are shown as text it says what the picture shows, and lines of nothing but tags go: \(said)")
        check(ReleaseNotes.blocks(dropped + "\n\nWords") == [.paragraph(ReleaseNotes.inline("Words"))], "One without words leaves no empty line there")

        // Notes of other shapes are text.
        for (notes, what) in [("", "none"), ("Fixes", "words alone"), ("- One\n- Two", "no heading"), ("## New\n- One\n## Good to know\n- Two", "another heading"), ("## New\nWords first.\n- One", "words before the items"),
                              ("## New\n- One\n\nWords.\n\n## Mended\n- Two", "words between"), ("## New\n1. One", "numbers"), ("## New\n- One\n1. Two", "numbers after the items"), ("## Mended\n- Two\n## New\nWords alone.", "words in the place of items"), ("## New\n## Mended", "no item"), ("## New\n- One\n## New\n- Two", "a heading twice")] {
            check(ReleaseRows(notes) == nil, "Notes with \(what) are shown as text")
        }
        let turned = ReleaseRows("# mended\n- One\n- Two\n# NEW\n- Three")
        check(turned?.rows.map { words($0.title) } == ["Three", "2 things mended"] && turned?.rows.map(\.id) == [0, 1], "What is new comes first, however the headings are written")
        let end = ReleaseRows("## New\n- One\n\n[Every change](https://github.com/x) has the rest.")
        check(end?.foot.map(words) == ["Every change has the rest."], "A line after the last item stands under the rows")
        let long = ReleaseRows("## New\n" + String(repeating: "- **An item.** Of the notes\n", count: 10_000))
        let home = URL(string: "https://github.com/Scorpio3310/shellstar/releases/tag/v1.0.4")!, linked = ReleaseRows("### New\n" + String(repeating: "- **One item.** More.\n", count: 10_000), page: home)
        check(linked?.foot.count == 1 && words(linked?.foot.first) == ReleaseNotes.rest && linked?.foot.first?.runs.compactMap(\.link) == [home]
              && ReleaseNotes.blocks(String(repeating: "Words\n\n", count: 10_000), page: home).last == .paragraph(ReleaseNotes.rest(on: home)) && ReleaseNotes.rest(on: URL(string: "http://example.com")).runs.allSatisfy { $0.link == nil },
              "Where they are cut there is a link to the release's page")
        check((long?.rows.count ?? 0) < 1000 && long?.foot.map(words) == [ReleaseNotes.rest], "Notes of 270,000 characters are cut after 20,000 here too, and say so under the rows")
    }

    private static func updateIcons() {
        func symbols(_ address: String, _ after: String = "\n\n### New\n- One") -> [String?] { ReleaseRows.symbols("![Shellstar 1.0.4: the window.](\(address))" + after) }
        check(symbols("https://example.com/1.0.4.png#list.bullet,clock,terminal") == ["list.bullet", "clock", "terminal"], "The icons' names are after the # of the picture's address")
        check(symbols("https://example.com/1.0.4.png") == [] && symbols("https://example.com/1.0.4.png#") == [] && ReleaseRows.symbols("### New\n- One ![x](https://example.com/a.png#clock)") == [],
              "Without them there are none, and a picture under a heading has none for the rows")
        check(symbols("https://example.com/1.0.4.png#list.bullet,no.such.symbol,,CLOCK,../clock,clock") == ["list.bullet", nil, nil, nil, nil, "clock"], "A name that this macOS doesn't have is a dot, and the others keep their places")
        let rows = ReleaseRows("![x](https://example.com/a.png#clock,no.such.symbol)\n### New\n- One\n- Two\n- Three\n### Mended\n- Four")?.rows
        check(rows?.map(\.symbol) == ["clock", nil, nil, "checkmark"], "They go to the items under New in their order")
        check(ReleaseNotes.blocks("![Shellstar 1.0.4: the window.](https://example.com/1.0.4.png#clock)").count == 1, "The picture's line is one paragraph for a version that shows the notes as text")
    }

    // MARK: Aster's act

    private static func updateGreetings() {
        /// The versions one after another, as releases follow: patches, and at any of them a new number in front.
        var twice: [String] = [], seen: Set<AsterScene> = []
        func follow(_ one: String, _ next: String) { if AsterScene.greeting(one) == AsterScene.greeting(next) { twice.append("\(one) and \(next)") } }
        for major in 1 ... 3 { for minor in 0 ... 12 { for patch in 0 ... 23 {
            let version = "\(major).\(minor).\(patch)"
            seen.insert(AsterScene.greeting(version))
            follow(version, "\(major).\(minor).\(patch + 1)")
            follow(version, "\(major).\(minor + 1).0")
            if minor + patch > 0 { follow(version, "\(major + 1).0.0") }
            for stage in ["alpha", "beta", "rc"] {
                follow(version, "\(major).\(minor).\(patch + 1)-\(stage).1")
                for number in 1 ... 6 { follow("\(version)-\(stage).\(number)", "\(version)-\(stage).\(number + 1)"); follow("\(version)-\(stage).\(number)", version) }
            }
        } } }
        check(twice.isEmpty, "No two versions in a row have the same act, also from 1.0.9 to 1.1.0 and from a beta to its final version: \(twice.prefix(6))")
        check(seen == [.hello, .reads, .thinks, .runs, .sleeps, .writes, .browses, .done], "Final versions have eight acts in all")
        check(AsterScene.greeting("1.0.4") == .hello && AsterScene.greeting("1.0.5") == .reads && AsterScene.greeting("1.0.6") == .thinks && AsterScene.greeting("1.1.0") == .writes && AsterScene.greeting("2.0.0") == .done,
              "It waves for 1.0.4, reads for 1.0.5, thinks for 1.0.6, has something to say for 1.1.0, and its tick for 2.0.0")
        check(AsterScene.greeting("dev") == .hello, "And waves for what is no version")

        // It waves with its hand up, and stands with it up once it is calm. It stays on the ground, in its box.
        let stances = stride(from: 0.0, to: 30, by: 1 / 30.0).map { AsterMotion.stance(.hello, $0) }
        check(stances.contains { $0.right > 1.5 } && stances.allSatisfy { $0.up == 0 } && AsterMotion.stance(.hello, 25).right == 0 && AsterMotion.stance(.hello, 25).eyes == .open, "It waves, and after 20 seconds only holds its hand up")
        check(AsterMotion.still(.hello).allSatisfy { $0.x == $0.x.rounded() && $0.y == $0.y.rounded() }, "Standing still it is on whole cells")
    }

    /// The figure in a window that is never shown. `seen`: as if it were.
    private static func updateGreeting() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 160), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView?.wantsLayer = true
        let view = AsterGreeting(scene: .reads)
        var seen = true, wishes = AsterView.Wishes()
        view.wishes = { wishes }
        view.seen = { _ in seen }
        window.contentView?.addSubview(view)
        defer { view.removeFromSuperview(); window.close() }
        func moving() -> [String] { view.layers.flatMap { $0.animationKeys() ?? [] } }
        func again() { NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window) }
        check(view.run?.scene == .reads && !moving().isEmpty && view.others.count == 2 && view.others.allSatisfy { $0.count == 1 }, "It reads, with two small ones beside it: \(moving().count) animations")
        check(view.layers.allSatisfy { layer in (layer.animationKeys() ?? []).allSatisfy { (layer.animation(forKey: $0) as? CAKeyframeAnimation)?.calculationMode == .discrete } }, "In steps of whole pixels")
        let once = view.layers.flatMap { layer in (layer.animationKeys() ?? []).filter { $0.hasPrefix(AsterView.once) }.compactMap { layer.animation(forKey: $0)?.duration } }
        check((20 ... 23).contains(once.max() ?? 0) && moving().contains { $0.hasPrefix(AsterView.round) }, "It plays for about twenty seconds, and then a calm round goes on: \(once.max() ?? 0)")
        let begun = view.run?.begun
        seen = false
        again()
        check(moving().isEmpty && view.parts.values.allSatisfy { $0.inner.contents != nil }, "Where nobody sees its window nothing goes on, and it stands there")
        seen = true
        again()
        check(!moving().isEmpty && (view.run?.begun == begun || !window.isVisible), "Seen again it goes on")
        view.moves = false
        check(moving().isEmpty, "With Let Aster Move off it stands still")
        view.moves = true
        wishes.still = true
        NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        check(moving().isEmpty, "So it does with Reduce Motion and in Low Power Mode")
        wishes.still = false
        NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        check(!moving().isEmpty, "And moves again without")
        // Each act as wide as it needs, and never wider than the head has room for.
        var wide: [String] = []
        for scene in [AsterScene.hello, .reads, .thinks, .runs, .sleeps, .writes, .browses, .done, .edits, .watches] {
            view.scene = scene
            if view.run?.scene != scene || view.frame.width > 262 || view.frame.width < 165 || view.frame.height > UpdateHead.height - 10 || view.isAccessibilityElement() { wide.append("\(scene) \(view.frame.size)") }
        }
        check(wide.isEmpty && AsterGreeting.room(.hello) < AsterGreeting.room(.reads), "Every act has its room at the head's end, and one without a thing stands at the very end: \(wide)")
    }

    // MARK: The window

    static func updateRelease(_ version: String, _ notes: String) -> UpdateRelease {
        UpdateRelease(version: version, notes: notes, page: UpdateFeed.page, asset: URL(string: "https://example.com/Shellstar-\(version).dmg")!, size: 31_457_280, digest: nil)
    }
    private static func updateWindowShown(_ root: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let updates = SoftwareUpdate(store: Store(root.appendingPathComponent("update-window")), running: "1.0.3")
        updates.place = .installable
        updates.phase = .checking
        var aster = (shown: true, moves: true)
        let window = UpdateWindow.make(updates: updates, aster: { aster }, delegate: nil)
        defer { window.contentViewController = nil; window.close() }
        try await settle(window)
        check(window.title == "Software Update" && window.titleVisibility == .visible && !window.styleMask.contains(.fullSizeContentView) && !window.titlebarAppearsTransparent, "As it asks GitHub it has a title bar as before")
        let low = window.frame.height, top = window.frame.maxY

        let notes = try releaseNotes("1.0.3").replacingOccurrences(of: "1.0.3.png", with: "1.0.3.png#list.bullet,clock,terminal,person.2,asterisk")
        updates.phase = .available(updateRelease("1.0.4", notes))
        try await settle(window)
        try await settle(window)
        var shown = elements(window)
        func button(_ title: String) -> Element? { shown.first { $0.role == "AXButton" && $0.text == title } }
        check(window.styleMask.contains(.fullSizeContentView) && window.titlebarAppearsTransparent && window.titleVisibility == .hidden && window.title == "Software Update" && window.styleMask.contains(.closable),
              "A new version's head takes the title bar's place, and the window keeps its name and its close button")
        check(shown.contains { $0.text == "Shellstar 1.0.4" } && shown.contains { $0.text == "A new version is out. You have 1.0.3." }, "It says what is out, and what one has")
        let titles = ["The agent's steps take one line", "What the agent does now is said once", "Commands read as what they do", "You see what each agent does", "Aster, a small star over the composer, shows what the chat is doing", "18 things mended"]
        check(titles.allSatisfy { button($0)?.value == "Collapsed" }, "Every row is a button and closed: \(shown.filter { $0.role == "AXButton" }.map { "\($0.text) \($0.value)" })")
        check(!shown.contains { $0.text.contains("The way into the project's folder") }, "Nothing opens by itself")
        check(["Skip This Version", "Later", "Install and Relaunch"].allSatisfy { button($0) != nil }, "With the buttons under them")
        let closed = window.frame
        check(abs(closed.maxY - top) < 0.5, "Its top edge stays where it was as the title bar goes: \(top) and \(closed.maxY)")
        let places = titles.compactMap { button($0)?.frame.minY }
        check(places.count == titles.count && zip(places, places.dropFirst()).allSatisfy { $0 - $1 == 32 }, "The rows stand a whole number of points under each other, the lines between them taking no room: \(places)")
        check(closed.width == 560 && closed.height > 400 && closed.height < 570 && abs(window.contentView!.frame.height - closed.height) < 1, "The window is as high as that needs, and its content goes to its top edge: \(closed.size), \(window.contentView!.frame.size)")

        check(button(titles[2])?.press() == true, "A row can be pressed")
        try await settle(window)
        shown = elements(window)
        check(button(titles[2])?.value == "Expanded" && shown.contains { $0.text.hasPrefix("The way into the project's folder is left out") } && button(titles[1])?.value == "Collapsed", "It opens what it has, and no other")
        check(window.frame.height > closed.height + 20 && abs(window.frame.maxY - closed.maxY) < 1, "The window grows downwards with it: \(closed.height) to \(window.frame.height)")
        check(button(titles[5])?.press() == true, "All that was mended opens too")
        try await settle(window)
        shown = elements(window)
        check(shown.contains { $0.text.hasPrefix("A chat goes on on its own engine.") } && window.frame.height <= 575 && button("Install and Relaunch") != nil, "Then the rows scroll, the window is no higher than about 560, and the buttons stay: \(window.frame.height)")
        let line = shown.first { $0.text == "A new version is out. You have 1.0.3." }, head = button(titles[5])
        check(line.flatMap { line in head.map { (0 ... 14).contains(line.frame.minY - $0.frame.maxY) } } == true, "All of it has no room, so it begins at the top with its own words: \(line?.frame ?? .zero), \(head?.frame ?? .zero)")
        check(ReleaseRowsView.goal(CGRect(x: 0, y: 40, width: 500, height: 100), most: 308) == nil && ReleaseRowsView.goal(CGRect(x: 0, y: 260, width: 500, height: 100), most: 308) == .bottom
              && ReleaseRowsView.goal(CGRect(x: 0, y: 160, width: 500, height: 900), most: 308) == .top, "A row that is opened and all in view stays where it is, and one at the foot comes up as far as it needs")
        for row in [2, 5] { _ = button(titles[row])?.press() }
        try await settle(window)
        shown = elements(window)
        check(button(titles[2])?.value == "Collapsed" && abs(window.frame.height - closed.height) < 1 && abs(window.frame.maxY - closed.maxY) < 1, "Closed again it is as it was")

        // Aster, as Settings says.
        func greeting() -> AsterGreeting? { greetingViews(window.contentView!).compactMap { $0 as? AsterGreeting }.first }
        check(greeting()?.scene == .hello && greeting()?.moves == true, "Aster waves for 1.0.4")
        aster = (true, false)
        updates.progress = .downloading(received: 1000, total: 31_457_280)
        try await settle(window)
        shown = elements(window)
        check(greeting()?.moves == false && button("Cancel") != nil && button("Later") == nil && button(titles[0]) != nil, "Downloading, the bar takes the buttons' place, and the rows stay")
        check(shown.contains { $0.text.hasPrefix("Downloading… 1 KB of ") }, "It says how much has come: \(shown.filter { $0.text.hasPrefix("Downloading") }.map(\.text))")
        updates.progress = .downloading(received: 0, total: 31_457_280)
        let much = "31.5 MB".replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".") // as this Mac's region writes it
        check(updates.progressLine == "Downloading… \(much)", "And before anything has, only how much it is: \(updates.progressLine)")
        aster = (false, false)
        updates.progress = .failed("The download is damaged.")
        try await settle(window)
        shown = elements(window)
        check(greeting() == nil && shown.contains { $0.text == "Shellstar 1.0.4" } && shown.contains { $0.text == "The download is damaged." } && button("Install and Relaunch") != nil, "With Aster switched off the head has the name alone; and an error stands over the buttons")
        aster = (true, true)
        updates.progress = .none
        updates.place = .translocated
        try await settle(window)
        shown = elements(window)
        check(button("Download") != nil && button("Install and Relaunch") == nil && shown.contains { $0.text == UpdatePlace.translocated.reason }, "A copy that can't replace itself says why, and offers Download")

        // Two versions behind.
        check(!shown.contains { $0.text.contains("new to you too") }, "Of versions between nothing is said where there is none")
        let one = window.frame.height
        var second = updateRelease("1.0.5", notes)
        second.between = ["1.0.4"]
        updates.phase = .available(second)
        try await settle(window)
        shown = elements(window)
        let too = shown.first { $0.text == "1.0.4 is new to you too." }, download = button("Download")
        check(too != nil && window.frame.height > one && download.flatMap { button in too.map { $0.frame.minY >= button.frame.maxY && $0.frame.maxY <= (shown.first { $0.text == titles[5] }?.frame.minY ?? 0) } } == true,
              "One is named under the rows and over the buttons: \(too?.frame ?? .zero)")

        // Another version: nothing of the last one's stays open.
        _ = button(titles[0])?.press()
        updates.place = .installable
        updates.phase = .available(updateRelease("1.1.0", try releaseNotes("1.0.1")))
        try await settle(window)
        shown = elements(window)
        check(greeting()?.scene == .writes && shown.contains { $0.text == "Shellstar 1.1.0" } && !shown.contains { $0.value == "Expanded" } && window.frame.height <= 575, "Another version has another act, its own rows, and none of them open: \(window.frame.height)")
        // Notes of another shape.
        updates.phase = .available(updateRelease("1.0.5", try releaseNotes("1.0.0")))
        try await settle(window)
        shown = elements(window)
        check(shown.contains { $0.text == "What it does" } && shown.contains { $0.text.hasPrefix("Any harness, any model. Open a folder") } && !shown.contains { $0.value == "Collapsed" }, "Notes of another shape are shown as text, as before")
        try await updateReturn(root)
        check(RowRing.wider <= ReleaseRowsView.room && RowRing.lower >= 0, "The keyboard's ring is drawn within what the rows show, so that no edge cuts it")
        updates.phase = .current
        try await settle(window)
        try await settle(window)
        check(!window.styleMask.contains(.fullSizeContentView) && window.titleVisibility == .visible && !window.titlebarAppearsTransparent && window.frame.height < 260 && low < 260, "Up to date, the window has its title bar again: \(window.frame.height)")
        check(abs(window.frame.maxY - top) < 0.5 && abs(window.contentLayoutRect.height - (window.contentView?.fittingSize.height ?? 0)) < 1, "Its top edge is where it was then too, and it is as high as what it says: \(top) and \(window.frame.maxY), \(window.contentLayoutRect.height)")
    }

    /// Return is the blue button's, but not while a row has the keyboard's ring. Nothing answers at the disk image's address.
    private static func updateReturn(_ root: URL) async throws {
        for ringed in [true, false] {
            let updates = SoftwareUpdate(store: Store(root.appendingPathComponent("update-return")), running: "1.0.3")
            updates.setup = UpdateSetup(feed: URL(string: "http://127.0.0.1:1/releases")!, identity: UpdateIdentity(identifier: "io.github.example", team: nil), trust: .adhoc, app: root, log: UpdateLog(url: nil))
            updates.place = .installable
            updates.phase = .available(UpdateRelease(version: "1.0.4", notes: try releaseNotes("1.0.3"), page: UpdateFeed.page, asset: URL(string: "http://127.0.0.1:1/Shellstar-1.0.4.dmg")!, size: 1000, digest: nil))
            let host = NSHostingView(rootView: UpdateView(updates: updates, ringed: ringed)), window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.contentView = nil; window.close() }
            try await settle(window)
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                         characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
            _ = host.performKeyEquivalent(with: event)
            let begun = updates.progress != .none
            updates.cancel()
            check(begun == !ringed, ringed ? "With the ring on a row, Return installs nothing" : "Without it, Return is Install and Relaunch")
        }
    }

    // MARK: Pictures

    static func renderUpdateWindow(_ store: Store) throws {
        let folder = URL(fileURLWithPath: "build/update")
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let icons = "#list.bullet,clock,terminal,person.2,asterisk", notes = try releaseNotes("1.0.3").replacingOccurrences(of: "1.0.3.png", with: "1.0.3.png" + icons)
        func draw(_ name: String, dark: Bool, _ version: String, _ notes: String, open: Set<Int> = [], aster: Bool = true, moment: Double? = nil, _ change: (SoftwareUpdate) -> Void = { _ in }) throws {
            let updates = SoftwareUpdate(store: store, running: "1.0.3")
            updates.place = .installable
            updates.phase = .available(updateRelease(version, notes))
            change(updates)
            let host = NSHostingView(rootView: UpdateView(updates: updates, aster: { (aster, true) }, open: open)), window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            defer { window.contentView = nil; window.close() }
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
            window.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            let size = host.bounds.size, rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = size
            let context = NSGraphicsContext(bitmapImageRep: rep)!
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = context
                NSColor.windowBackgroundColor.setFill()
                NSRect(origin: .zero, size: size).fill()
                NSGraphicsContext.restoreGraphicsState()
                for view in greetingViews(host) where view is AsterGreeting { view.alphaValue = 0 }
                host.cacheDisplay(in: host.bounds, to: rep)
                for view in greetingViews(host) where view is AsterGreeting { view.alphaValue = 1 }
            }
            // What Core Animation shows isn't in that.
            for view in greetingViews(host).compactMap({ $0 as? AsterGreeting }) {
                let place = view.convert(view.bounds, to: host), cg = context.cgContext
                cg.saveGState()
                cg.interpolationQuality = .none
                cg.translateBy(x: place.minX, y: host.isFlipped ? size.height - place.maxY : place.minY)
                view.layer?.render(in: cg)
                cg.restoreGState()
            }
            guard let png = rep.representation(using: .png, properties: [:]) else { return check(false, "No picture of \(name)") }
            try png.write(to: folder.appendingPathComponent(name + ".png"))
            check(size.width == UpdateView.width && size.height < 640, "Drew the update window: \(name), \(Int(size.width)) × \(Int(size.height))")
        }
        for dark in [true, false] {
            let look = dark ? "dark" : "light"
            try draw("closed-\(look)", dark: dark, "1.0.4", notes)
            try draw("open-\(look)", dark: dark, "1.0.4", notes, open: [0])
            try draw("mended-\(look)", dark: dark, "1.0.4", notes, open: [5])
            for version in ["1.0.5", "1.0.6", "1.0.7", "1.0.8", "1.1.0", "1.2.0", "2.0.0", "1.0.4-beta.1", "1.0.4-beta.2"] { try draw("version-\(version)-\(look)", dark: dark, version, notes) }
            try draw("many-\(look)", dark: dark, "1.0.5", try releaseNotes("1.0.1"))
            try draw("text-\(look)", dark: dark, "1.0.5", try releaseNotes("1.0.0"))
            try draw("alone-\(look)", dark: dark, "1.0.4", notes, aster: false)
            try draw("downloading-\(look)", dark: dark, "1.0.4", notes) { $0.progress = .downloading(received: 12_582_912, total: 31_457_280) }
            try draw("failed-\(look)", dark: dark, "1.0.4", notes) { $0.progress = .failed(UpdateFailure.worker.text) }
            try draw("download-\(look)", dark: dark, "1.0.4", notes) { $0.place = .translocated }
        }
    }
}
